#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Conformance tests for the QVM v1 Python reference.

Run from this directory:
    timeout 900 python3 -B -m unittest test_qvm -v

Reads ``../vectors/qvm-vectors.json`` (generate it with ``gen_qvm_vectors.py``).
"""

from __future__ import annotations

import copy
import hashlib
import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import qvm  # noqa: E402
import cif15  # noqa: E402  (qvm put ../ref on sys.path)
from qvm_mlp import compile_mlp, forward_int8, generate_layers, pack_int8  # noqa: E402

VECTORS_PATH = os.path.normpath(os.path.join(HERE, "..", "vectors", "qvm-vectors.json"))
SPEC_PATH = os.path.join(HERE, "QVM-SPEC.md")

with open(VECTORS_PATH, "r", encoding="utf-8") as _f:
    VECTORS = json.load(_f)


def hx(s: str) -> bytes:
    if s.startswith("0x"):
        s = s[2:]
    return bytes.fromhex(s)


def h(b: bytes) -> str:
    return "0x" + b.hex()


def brute_root(words, depth=qvm.D):
    """Independent bottom-up Merkle root over a sparse word dict."""
    nodes = {a: qvm.leaf(w) for a, w in words.items()}
    for height in range(depth):
        parents = {}
        for idx in {i >> 1 for i in nodes}:
            left = nodes.get(2 * idx, qvm.Z[height])
            right = nodes.get(2 * idx + 1, qvm.Z[height])
            parents[idx] = qvm.node(left, right)
        nodes = parents
    return nodes.get(0, qvm.Z[depth])


class TestArith(unittest.TestCase):
    def test_section8_rows(self):
        self.assertGreaterEqual(len(VECTORS["arith"]), 24)
        for v in VECTORS["arith"]:
            fn, args, result = v["fn"], v["args"], v["result"]
            if fn == "SRDHM":
                self.assertEqual(qvm.srdhm(args[0], args[1]), result, v)
            elif fn == "RDBPOT":
                self.assertEqual(qvm.rdbpot(args[0], args[1]), result, v)
            elif fn == "MBQM":
                self.assertEqual(qvm.mbqm(args[0], args[1], args[2]), result, v)
            elif fn == "DOT":
                A = bytes(x & 0xff for x in v["a_lanes"])
                B = bytes(x & 0xff for x in v["b_lanes"])
                dec = {"op": qvm.OP_DOT, "lane": 0,
                       "xoff": args[0], "woff": args[1]}
                out = qvm.execute(dec, A, B, qvm.ZERO_WORD)
                lane = int.from_bytes(out[0:4], "big", signed=True)
                self.assertEqual(lane, result, v)
            elif fn == "DOT_LANE":
                A = bytes(x & 0xff for x in v["a_lanes"])
                B = bytes(x & 0xff for x in v["b_lanes"])
                C = bytearray(qvm.ZERO_WORD)
                C[0:4] = args[0].to_bytes(4, "big", signed=True)
                dec = {"op": qvm.OP_DOT, "lane": 0, "xoff": 0, "woff": 0}
                out = qvm.execute(dec, A, B, bytes(C))
                lane = int.from_bytes(out[0:4], "big", signed=True)
                self.assertEqual(lane, result, v)
            elif fn == "REQUANT":
                dec = qvm.decode(hx(v["word"]))
                self.assertEqual([dec[k] for k in ("M", "sh", "zp", "lo", "hi", "blk")], args, v)
                A = hx(v["a_word"])
                self.assertEqual(A, b"".join(x.to_bytes(4, "big", signed=True) for x in v["a_lanes32"]), v)
                out = qvm.execute(dec, A, qvm.ZERO_WORD, hx(v["c_word"]))
                self.assertEqual(out, hx(v["result_word"]), v)
                blk = args[5]
                self.assertEqual([b - 256 if b >= 128 else b for b in out[8 * blk:8 * blk + 8]], result, v)
            else:
                self.fail("unknown arith fn %r" % fn)

    def test_wrap32_and_tdiv(self):
        self.assertEqual(qvm.wrap32(0), 0)
        self.assertEqual(qvm.wrap32(1 << 31), -(1 << 31))
        self.assertEqual(qvm.wrap32((1 << 32) - 1), -1)
        self.assertEqual(qvm.tdiv(-7, 2), -3)
        self.assertEqual(qvm.tdiv(7, 2), 3)

    def test_dot_lane_wrap_is_defined(self):
        # SPEC 4.4: a DOT sets int32 lane `lane` to wrap32(i32(C, lane) + S), with S computed exactly and no bound on
        # the offsets at decoding (4.2), so a lane near 2**31 - 1 wraps. The word is the one both compilers' `emit_dot`
        # produce: imm = lane (u8), xoff (s16), woff (s16); 128 is the envelope's largest offset.
        lane, xoff, woff = 5, 128, 0
        A, B = bytes([127]) * 32, bytes([127]) * 32
        S = sum((127 + xoff) * (127 + woff) for _ in range(32))     # the 4.4 sum, over known lanes
        self.assertEqual(S, 1_036_320)
        C = bytearray(b"".join((-7).to_bytes(4, "big", signed=True) for _ in range(8)))
        C[4 * lane:4 * lane + 4] = (2 ** 31 - 1).to_bytes(4, "big", signed=True)
        word = qvm.encode_instruction(qvm.OP_DOT, a=1, b=2, c=3,
                                      imm=bytes([lane]) + xoff.to_bytes(2, "big", signed=True)
                                      + woff.to_bytes(2, "big", signed=True))
        dec = qvm.decode(word)
        self.assertIsNotNone(dec)
        out = qvm.execute(dec, A, B, bytes(C))
        want = (2 ** 31 - 1 + S + 2 ** 31) % 2 ** 32 - 2 ** 31
        self.assertEqual(want, -2_146_447_329)                       # the sum crossed int32
        self.assertEqual(int.from_bytes(out[4 * lane:4 * lane + 4], "big", signed=True), want)
        self.assertEqual(out[:4 * lane], bytes(C)[:4 * lane])        # only `lane` is written
        self.assertEqual(out[4 * lane + 4:], bytes(C)[4 * lane + 4:])


class TestZ(unittest.TestCase):
    def test_z_matches_vectors(self):
        self.assertEqual(len(VECTORS["Z"]), 25)
        self.assertEqual(VECTORS["Z"], [h(z) for z in qvm.Z])


class TestDecode(unittest.TestCase):
    def test_vectors(self):
        seen_valid = seen_invalid = 0
        for e in VECTORS["decode"]:
            word = hx(e["word"])
            d = qvm.decode(word)
            if e["valid"]:
                seen_valid += 1
                self.assertIsNotNone(d, e["why"])
                self.assertEqual(d, e["fields"], e["why"])
            else:
                seen_invalid += 1
                self.assertIsNone(d, e["why"])
        self.assertGreaterEqual(seen_valid, 5)
        self.assertGreaterEqual(seen_invalid, 10)

    def test_length_and_type_checks(self):
        self.assertIsNone(qvm.decode(b""))
        self.assertIsNone(qvm.decode(bytes(31)))
        self.assertIsNone(qvm.decode(bytes(33)))
        self.assertIsNone(qvm.decode(None))
        self.assertIsNone(qvm.decode(b"\x00" * 32))


class TestMemory(unittest.TestCase):
    def test_brute_force_four_words(self):
        words = {
            0: bytes([1]) * 32,
            5: bytes(range(32)),
            1 << 20: qvm.keccak256(b"qvm/mem/two"),
            1 << 23: qvm.keccak256(b"qvm/mem/three"),
        }
        mem = qvm.Memory()
        for addr, w in words.items():
            mem.write(addr, w)
        self.assertEqual(mem.root(), brute_root(words))
        self.assertEqual(mem.root(), mem.subtree_root(qvm.D, 0))
        for addr, w in words.items():
            self.assertEqual(mem.word(addr), w)
            path = mem.path(addr)
            self.assertEqual(len(path), 768)
            self.assertEqual(qvm.root_of(addr, w, path), mem.root())

        words[5] = qvm.keccak256(b"qvm/mem/rewrite")
        mem.write(5, words[5])
        self.assertEqual(mem.root(), brute_root(words))

        del words[1 << 20]
        mem.write(1 << 20, qvm.ZERO_WORD)
        self.assertEqual(mem.root(), brute_root(words))

        self.assertEqual(qvm.Memory().root(), qvm.Z[24])

    def test_write_updates_only_path_nodes(self):
        words = {0: bytes([1]) * 32, 5: bytes(range(32)),
                 1 << 20: qvm.keccak256(b"qvm/mem/two")}
        mem = qvm.Memory(words)
        mem.root()  # populate caches
        before = dict(mem._nodes)
        addr = 777
        mem.write(addr, qvm.keccak256(b"qvm/mem/write"))
        path_keys = {(height, addr >> height) for height in range(1, qvm.D + 1)}
        changed = {k for k in set(before) | set(mem._nodes)
                   if before.get(k) != mem._nodes.get(k)}
        self.assertTrue(changed)
        self.assertLessEqual(changed, path_keys)
        self.assertLessEqual(len(changed), 24)

    def test_model_and_query_regions(self):
        model = {0: qvm.keccak256(b"m0"), 1: qvm.keccak256(b"m1")}
        self.assertEqual(qvm.model_root(model), brute_root(model, depth=23))
        self.assertEqual(qvm.model_root({}), qvm.Z[23])
        inputs = [qvm.keccak256(b"i0"), qvm.keccak256(b"i1")]
        # The request region's local addresses start at 0 for input word 0.
        self.assertEqual(qvm.query_commitment(inputs),
                         brute_root({i: w for i, w in enumerate(inputs)}, depth=23))
        self.assertEqual(qvm.query_commitment([]), qvm.Z[23])

    def test_initial_state(self):
        mr = qvm.keccak256(b"mr")
        qc = qvm.keccak256(b"qc")
        init = qvm.initial_state(b"r" * 32, qc, b"p" * 32, mr)
        self.assertEqual(len(init), 37)
        self.assertEqual(init[0], qvm.STATUS_INIT)
        self.assertEqual(init[1:5], bytes(4))
        self.assertEqual(init[5:37], qvm.node(mr, qc))
        self.assertTrue(qvm.well_formed(init))


class TestMlp(unittest.TestCase):
    def test_compile_trace_and_output(self):
        mlp = VECTORS["mlp"]
        layers = mlp["layers"]
        inp = mlp["input"]
        model_words, layout = compile_mlp(layers, len(inp))
        self.assertEqual(layout["program_len"], mlp["program_len"])
        input_words = pack_int8(inp, layers[0]["zx"])
        self.assertEqual([h(w) for w in input_words], mlp["input_words"])
        self.assertEqual(h(qvm.model_root(model_words)), mlp["model_root"])
        self.assertEqual(h(qvm.query_commitment(input_words)),
                         mlp["query_commitment"])

        m = qvm.Machine(model_words, input_words)
        states = m.trace(mlp["steps"])
        self.assertEqual(len(states) - 1, mlp["steps"])
        self.assertEqual([h(s) for s in states], mlp["states"])
        for s in states:
            self.assertTrue(qvm.well_formed(s))
        for i in range(len(states) - 1):
            self.assertTrue(qvm.verify_step(i, states[i], states[i + 1]), i)

        out = qvm.halt_output(states[-1])
        self.assertIsNotNone(out)
        self.assertEqual(h(out), mlp["output"])
        signed = [b - 256 if b >= 128 else b for b in out]
        self.assertEqual(signed, mlp["forward"])
        self.assertEqual(forward_int8(layers, inp), mlp["forward"])

        request_id = hx(mlp["request_id"])
        self.assertEqual(qvm.output_commitment_of(request_id, states[-1]),
                         cif15.output_commitment(request_id, out))
        self.assertEqual(h(qvm.output_commitment_of(request_id, states[-1])),
                         mlp["output_commitment"])
        self.assertEqual(qvm.output_commitment_of(request_id, states[1]),
                         bytes(32))
        self.assertIsNone(qvm.halt_output(states[1]))

    def test_forward_and_compiler_refuse_the_same_layer_lists(self):
        mlp = VECTORS["mlp"]
        x = mlp["input"]

        def changed(f):
            layers = copy.deepcopy(mlp["layers"])
            f(layers)
            return layers

        def wide_final(layers):
            layers[1]["W"] = [[0] * len(layers[1]["W"][0])] * 33
            layers[1]["bias"] = [0] * 33

        bad = [
            [],
            changed(lambda L: L[1].__setitem__("zx", L[0]["zy"] + 1)),
            changed(lambda L: L[0]["W"][0].__setitem__(0, 128)),
            changed(lambda L: L[0]["W"][0].pop()),
            changed(lambda L: L[0]["bias"].__setitem__(0, 1 << 31)),
            changed(lambda L: L[0].__setitem__("sh", 31)),
            changed(lambda L: L[0].__setitem__("relu", 1)),
            changed(wide_final),
        ]
        for i, layers in enumerate(bad):
            with self.assertRaises(ValueError, msg="compile_mlp %d" % i):
                compile_mlp(layers, len(x))
            with self.assertRaises(ValueError, msg="forward_int8 %d" % i):
                forward_int8(layers, x)
        # one layer is a valid list for both, and the machine agrees with the forward pass on it
        one = changed(lambda L: L.pop())
        words, layout = compile_mlp(one, len(x))
        states = qvm.Machine(words, pack_int8(x, one[0]["zx"])).trace(layout["program_len"])
        out = qvm.halt_output(states[-1])
        self.assertIsNotNone(out)
        self.assertEqual([b - 256 if b >= 128 else b for b in out], forward_int8(one, x))

    def test_forward_refuses_an_input_that_is_not_int8(self):
        mlp = VECTORS["mlp"]
        x = mlp["input"]
        for bad in (bytes(len(x)), [128] + x[1:], [-129] + x[1:], [True] + x[1:], [0.0] + x[1:], None):
            with self.assertRaises(ValueError):
                forward_int8(mlp["layers"], bad)
        self.assertEqual(forward_int8(mlp["layers"], tuple(x)), mlp["forward"])

    def test_generator_is_deterministic(self):
        layers, inp = generate_layers(40, 12, 3)
        self.assertEqual(layers, VECTORS["mlp"]["layers"])
        self.assertEqual(inp, VECTORS["mlp"]["input"])

    def test_padding_is_exercised(self):
        mlp = VECTORS["mlp"]
        self.assertNotEqual(mlp["layers"][0]["zx"], 0)
        self.assertEqual(len(mlp["input"]), 40)
        self.assertEqual(len(mlp["input_words"]), 2)
        self.assertEqual(len(mlp["layers"][1]["W"]), 3)
        self.assertEqual(len(mlp["layers"][0]["W"]), 12)


class TestLiar(unittest.TestCase):
    def test_liar_trace(self):
        mlp = VECTORS["mlp"]
        liar = VECTORS["mlp_liar"]
        honest = [hx(s) for s in mlp["states"]]
        states = [hx(s) for s in liar["states"]]
        k = liar["k"]
        self.assertEqual(liar["steps"], mlp["steps"])
        self.assertEqual(len(states), len(honest))
        self.assertEqual(states[:k + 1], honest[:k + 1])
        self.assertNotEqual(states[k + 1], honest[k + 1])
        self.assertNotEqual(hx(liar["output"]), hx(mlp["output"]))
        self.assertFalse(qvm.verify_step(k, honest[k], states[k + 1]))
        self.assertFalse(qvm.verify_step(k, states[k], states[k + 1]))
        for i in range(len(states) - 1):
            if i == k:
                continue
            self.assertTrue(qvm.verify_step(i, states[i], states[i + 1]), i)
        for s in states:
            self.assertTrue(qvm.well_formed(s))

        lout = hx(liar["output"])
        self.assertEqual(qvm.halt_output(states[-1]), lout)
        request_id = hx(liar["request_id"])
        self.assertEqual(qvm.output_commitment_of(request_id, states[-1]),
                         cif15.output_commitment(request_id, lout))
        self.assertEqual(h(qvm.output_commitment_of(request_id, states[-1])),
                         liar["output_commitment"])


class TestFault(unittest.TestCase):
    def test_fault_trace(self):
        fault = VECTORS["fault"]
        program = [hx(w) for w in fault["program"]]
        model_words = {i: w for i, w in enumerate(program)}
        m = qvm.Machine(model_words, [])
        states = m.trace(fault["steps"])
        self.assertEqual([h(s) for s in states], fault["states"])
        self.assertEqual(len(states), 4)
        self.assertEqual(states[2][0], qvm.STATUS_FAULT)
        self.assertEqual(states[3], states[2])
        for s in states:
            self.assertTrue(qvm.well_formed(s))
        for i in range(len(states) - 1):
            self.assertTrue(qvm.verify_step(i, states[i], states[i + 1]), i)
        self.assertFalse(qvm.verify_step(2, states[2], states[2][:836]))
        self.assertIsNone(qvm.halt_output(states[2]))
        self.assertEqual(qvm.output_commitment_of(bytes(32), states[2]),
                         bytes(32))


class TestNegative(unittest.TestCase):
    def test_every_negative_is_rejected(self):
        self.assertGreaterEqual(len(VECTORS["negative"]), 30)
        for e in VECTORS["negative"]:
            x, y = hx(e["x"]), hx(e["y"])
            self.assertFalse(qvm.verify_step(0, x, y), e["why"])
            self.assertFalse(qvm.verify_step(987654, x, y), e["why"])

    def test_positive_index_is_ignored(self):
        self.assertTrue(VECTORS["positive"])
        self.assertEqual([e["why"] for e in VECTORS["positive"]], ["positive_index_ignored", "positive_pc_wraps_to_zero"])
        for e in VECTORS["positive"]:
            self.assertTrue(qvm.verify_step(e["index"], hx(e["x"]), hx(e["y"])))


class TestRobustness(unittest.TestCase):
    def test_malformed_never_raises(self):
        bad = [None, 0, "x", b"", b"\x00" * 36, b"\x00" * 38,
               b"\x04" + bytes(36), bytes([0]) + (1 << 24).to_bytes(4, "big") + bytes(32),
               bytes([1]) + bytes(36)]
        for b in bad:
            self.assertFalse(qvm.well_formed(b))
            self.assertFalse(qvm.verify_step(0, b, b))
            self.assertFalse(qvm.verify_step(0, b, bytes(37)))
            self.assertFalse(qvm.verify_step(0, bytes(37), b))
            self.assertEqual(qvm.output_commitment_of(bytes(32), b), bytes(32))
            self.assertIsNone(qvm.halt_output(b))
        good = hx(VECTORS["mlp"]["states"][1])
        self.assertFalse(qvm.verify_step(0, good, None))
        self.assertEqual(qvm.output_commitment_of(b"short", good), bytes(32))
        self.assertEqual(qvm.output_commitment_of(None, good), bytes(32))

    def test_spec_sha256(self):
        with open(SPEC_PATH, "rb") as f:
            digest = hashlib.sha256(f.read()).hexdigest()
        self.assertEqual(digest, VECTORS["spec_sha256"])


if __name__ == "__main__":
    unittest.main()
