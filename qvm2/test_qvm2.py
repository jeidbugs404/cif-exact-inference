# SPDX-License-Identifier: MIT
"""Tests of qvm2.py against QVM-SPEC.md: section 8's vectors, decoding, states and traces.

Run: python3 -B test_qvm2.py
"""

from __future__ import annotations

import hashlib
import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import qvm2 as Q  # noqa: E402
import qvm as v1  # noqa: E402  (qvm2 put ../qvm on sys.path)
from qvm_mlp import compile_mlp, pack_int8  # noqa: E402

V15 = os.path.normpath(os.path.join(HERE, ".."))
with open(os.path.join(V15, "vectors", "qvm-vectors.json")) as f:
    V1VEC = json.load(f)

S64_MAX, S64_MIN = (1 << 63) - 1, -(1 << 63)
Z = bytes(32)

# Section 4.2's "Uses" column, copied by hand from the specification: the tests must not borrow the reference's table.
SPEC_USES = {0x01: "a", 0x02: "ac", 0x03: "abc", 0x04: "ac", 0x10: "ac", 0x11: "ac", 0x12: "abc", 0x13: "abc",
             0x14: "ac", 0x15: "abc", 0x16: "abcp", 0x17: "ac", 0x18: "ac", 0x19: "ac", 0x1A: "ac", 0x1B: "ac",
             0x1C: "abcp"}


def splat(v):
    return Q.word64([v] * 4)


def run(op, A=Z, B=Z, C=Z, P=Z, **imm):
    """Execute one instruction on explicit operand words; returns C' or 'T'."""
    raw = bytearray(15)
    if op in (Q.OP_WIDEN, Q.OP_NARROW):
        raw[0], raw[1] = imm["v"], imm["st"]
    elif op in (Q.OP_SHR, Q.OP_RECIP):
        raw[0] = imm["k"]
    uses = SPEC_USES[op]
    word = Q.encode_instruction(op, a=1 if "a" in uses else 0, b=2 if "b" in uses else 0,
                                c=3 if "c" in uses else 0, p=4 if "p" in uses else 0, imm=bytes(raw))
    dec = Q.decode(word)
    assert dec is not None, Q.NAMES[op]
    try:
        return Q.execute(dec, A, B, C, P)
    except Q.Trap:
        return "T"


def lane_result(op, x, y=0, p=0, **imm):
    out = run(op, A=splat(x), B=splat(y), P=splat(p), **imm)
    if out == "T":
        return "T"
    lanes = Q.lanes64(out)
    assert len(set(lanes)) == 1, lanes
    return lanes[0]


class TestLanes(unittest.TestCase):
    def test_views(self):
        w = bytes.fromhex("ff" * 7 + "fe") + bytes.fromhex("00" * 6 + "0100") + bytes(16)
        self.assertEqual([Q.i64(w, 0), Q.i64(w, 1)], [-2, 256])
        self.assertEqual([Q.i32(w, j) for j in range(4)], [-1, -2, 0, 256])


class TestSection8(unittest.TestCase):
    def test_widen(self):
        A = bytearray(32)
        A[4:8] = bytes.fromhex("807fff00")
        self.assertEqual(Q.lanes64(run(Q.OP_WIDEN, A=bytes(A), v=0, st=4)), [-128, 127, -1, 0])
        A = bytearray(32)
        for j, v in zip(range(4, 8), (-(1 << 31), (1 << 31) - 1, -1, 5)):
            A[4 * j:4 * j + 4] = v.to_bytes(4, "big", signed=True)
        self.assertEqual(Q.lanes64(run(Q.OP_WIDEN, A=bytes(A), v=1, st=4)),
                         [-(1 << 31), (1 << 31) - 1, -1, 5])

    def test_narrow(self):
        C = bytes(range(32))
        out = run(Q.OP_NARROW, A=Q.word64([5, -1, 0, 1]), C=C, v=0, st=28)
        self.assertEqual(out, C[:28] + bytes.fromhex("05ff0001"))
        self.assertEqual(run(Q.OP_NARROW, A=Q.word64([127, -128, 128, 0]), v=0, st=0), "T")
        out = run(Q.OP_NARROW, A=Q.word64([(1 << 31) - 1, -(1 << 31), 0, 0]), C=C, v=1, st=0)
        self.assertEqual([Q.i32(out, j) for j in range(4)], [(1 << 31) - 1, -(1 << 31), 0, 0])
        self.assertEqual(out[16:], C[16:])
        self.assertEqual(run(Q.OP_NARROW, A=Q.word64([1 << 31, 0, 0, 0]), v=1, st=4), "T")
        self.assertEqual(run(Q.OP_NARROW, A=Q.word64([-129, 0, 0, 0]), v=0, st=0), "T")
        self.assertEqual(run(Q.OP_NARROW, A=Q.word64([-(1 << 31) - 1, 0, 0, 0]), v=1, st=0), "T")
        out = run(Q.OP_NARROW, A=Q.word64([1, -2, 3, -4]), C=C, v=1, st=4)
        self.assertEqual(out[:16], C[:16])
        self.assertEqual(out[16:].hex(), "00000001" "fffffffe" "00000003" "fffffffc")

    def test_lane_table(self):
        T = "T"
        rows = [
            (Q.OP_ADD, dict(x=3, y=-5), -2),
            (Q.OP_ADD, dict(x=S64_MAX, y=1), T),
            (Q.OP_ADD, dict(x=S64_MIN, y=-1), T),
            (Q.OP_MUL, dict(x=-3, y=5), -15),
            (Q.OP_MUL, dict(x=1 << 32, y=-(1 << 31)), S64_MIN),
            (Q.OP_MUL, dict(x=1 << 32, y=1 << 31), T),
            (Q.OP_MUL, dict(x=1 << 32, y=(1 << 31) - 1), (1 << 63) - (1 << 32)),
            (Q.OP_MUL, dict(x=S64_MIN, y=-1), T),
            (Q.OP_SHR, dict(x=-5, k=1), -3),
            (Q.OP_SHR, dict(x=5, k=1), 2),
            (Q.OP_SHR, dict(x=-1, k=63), -1),
            (Q.OP_SHR, dict(x=S64_MAX, k=63), 0),
            (Q.OP_SHR, dict(x=-7, k=0), -7),
            (Q.OP_SHLV, dict(x=1, y=62), 1 << 62),
            (Q.OP_SHLV, dict(x=-2, y=62), S64_MIN),
            (Q.OP_SHLV, dict(x=2, y=62), T),
            (Q.OP_SHLV, dict(x=1, y=63), T),
            (Q.OP_SHLV, dict(x=0, y=63), T),
            (Q.OP_SHLV, dict(x=0, y=-1), T),
            (Q.OP_SHLV, dict(x=0, y=62), 0),
            (Q.OP_SHLV, dict(x=-1, y=62), -(1 << 62)),
            (Q.OP_SHLV, dict(x=S64_MIN, y=1), T),
            (Q.OP_CLAMP, dict(x=5, y=0, p=1), 1),
            (Q.OP_CLAMP, dict(x=-7, y=-3, p=3), -3),
            (Q.OP_CLAMP, dict(x=0, y=2, p=1), T),
            (Q.OP_CLAMP, dict(x=4, y=4, p=4), 4),
            (Q.OP_ISQRT, dict(x=0), 0), (Q.OP_ISQRT, dict(x=1), 1), (Q.OP_ISQRT, dict(x=3), 1),
            (Q.OP_ISQRT, dict(x=4), 2), (Q.OP_ISQRT, dict(x=1 << 62), 1 << 31),
            (Q.OP_ISQRT, dict(x=(1 << 62) - 1), (1 << 31) - 1),
            (Q.OP_ISQRT, dict(x=S64_MAX), 3037000499),
            (Q.OP_ISQRT, dict(x=-1), T),
            (Q.OP_RECIP, dict(x=89, k=32), 48258059),
            (Q.OP_RECIP, dict(x=2, k=63), 1 << 62),
            (Q.OP_RECIP, dict(x=1, k=63), T),
            (Q.OP_RECIP, dict(x=0, k=5), T),
            (Q.OP_RECIP, dict(x=-1, k=5), T),
            (Q.OP_RECIP, dict(x=S64_MAX, k=63), 1),
            (Q.OP_RECIP, dict(x=S64_MAX, k=62), 0),
            (Q.OP_RECIP, dict(x=1, k=0), 1),
        ]
        for op, args, want in rows:
            with self.subTest(op=Q.NAMES[op], **args):
                self.assertEqual(lane_result(op, **args), want)

    def test_whole_word_trap(self):
        self.assertEqual(run(Q.OP_ADD, A=Q.word64([0, 0, 0, S64_MAX]), B=Q.word64([0, 0, 0, 1])), "T")

    def test_reductions_and_splat(self):
        out = run(Q.OP_RMAX, A=Q.word64([-5, -9, -1, S64_MIN]), C=Q.word64([S64_MIN, 7, 8, 9]))
        self.assertEqual(Q.lanes64(out), [-1, 7, 8, 9])
        out = run(Q.OP_RMAX, A=Q.word64([-5, -9, -1, S64_MIN]), C=Q.word64([10, 7, 8, 9]))
        self.assertEqual(Q.lanes64(out), [10, 7, 8, 9])
        out = run(Q.OP_RSUM, A=Q.word64([1, 1, 1, 0]), C=Q.word64([S64_MAX - 3, 5, 6, 7]))
        self.assertEqual(Q.lanes64(out), [S64_MAX, 5, 6, 7])
        self.assertEqual(run(Q.OP_RSUM, A=Q.word64([1, 1, 1, 1]), C=Q.word64([S64_MAX - 3, 0, 0, 0])), "T")
        out = run(Q.OP_RSUM, A=Q.word64([1, -1, 0, 0]), C=Q.word64([S64_MAX, 0, 0, 0]))
        self.assertEqual(Q.lanes64(out)[0], S64_MAX)
        self.assertEqual(run(Q.OP_RSUM, A=Q.word64([-1, 0, 0, 0]), C=Q.word64([S64_MIN, 0, 0, 0])), "T")
        out = run(Q.OP_RSUM, A=Q.word64([0, 0, 0, 0]), C=Q.word64([S64_MIN, 5, 6, 7]))
        self.assertEqual(Q.lanes64(out), [S64_MIN, 5, 6, 7])
        self.assertEqual(Q.lanes64(run(Q.OP_SPLAT, A=Q.word64([-7, 1, 2, 3]))), [-7] * 4)

    def test_addrq(self):
        base = dict(M1=1 << 30, M2=1 << 30, Mo=1 << 30, sh1=0, sh2=0, sho=0, ls=0, o1=0, o2=0, oo=0,
                    lo=-128, hi=127)

        def one(a, b, **over):
            P = Q.encode_addrq_params(**{**base, **over})
            A, B = bytes([a & 0xff]) * 32, bytes([b & 0xff]) * 32
            out = run(Q.OP_ADDRQ, A=A, B=B, P=P)
            if out == "T":
                return "T"
            self.assertEqual(len(set(out)), 1)
            return Q.i8(out, 0)

        self.assertEqual(one(10, 6), 4)
        self.assertEqual(one(3, 3), 2)
        self.assertEqual(one(-3, -3), -1)
        self.assertEqual(one(10, 6, oo=5, hi=6), 6)
        self.assertEqual(one(127, 0, ls=20, o1=1, sho=-20), 32)
        self.assertEqual(one(1, 0, ls=30), 127)
        self.assertEqual(one(127, 127, sho=-31, ls=23, o1=1, o2=1), 0)
        self.assertEqual(one(127, 0, ls=24, o1=1), "T")
        self.assertEqual(one(0, 127, ls=24, o2=1), "T")
        self.assertEqual(one(-128, 0, ls=16, o1=-32768), "T")
        self.assertEqual(one(0, 0, sh1=1), "T")
        self.assertEqual(one(0, 0, sh2=-32), "T")
        self.assertEqual(one(0, 0, sho=1), "T")
        self.assertEqual(one(0, 0, ls=31), "T")
        big = dict(M1=-(1 << 31), Mo=(1 << 31) - 1, ls=16, o1=-32640)
        self.assertEqual(one(-128, 0, oo=1, **big), 127)
        self.assertEqual(one(-128, 0, oo=2, **big), "T")
        self.assertEqual(one(-128, 0, **{**big, "Mo": -(1 << 31), "oo": -1}), -128)
        self.assertEqual(one(-128, 0, **{**big, "Mo": -(1 << 31), "oo": -2}), "T")
        self.assertEqual(one(-128, 0, **{**big, "Mo": 1 << 30, "sho": -31}), 1)
        self.assertEqual(one(-128, -128, M1=(1 << 31) - 1, M2=(1 << 31) - 1, ls=16, o1=-32640, o2=-32640), "T")
        self.assertEqual(one(0, 0, lo=1, hi=0), "T")
        self.assertEqual(one(127, 127, M1=(1 << 31) - 1, M2=(1 << 31) - 1, ls=23, o1=128, o2=128), "T")
        P = bytearray(Q.encode_addrq_params(**base))
        P[24] = 1
        self.assertEqual(run(Q.OP_ADDRQ, A=Z, B=Z, P=bytes(P)), "T")
        P[24], P[25] = 0, 1
        self.assertEqual(run(Q.OP_ADDRQ, A=Z, B=Z, P=bytes(P)), "T")
        # intermediate values stated in section 8
        f = Q.addrq_params(Q.encode_addrq_params(**base))
        self.assertEqual([v1.mbqm(10, f["M1"], 0), v1.mbqm(6, f["M2"], 0)], [5, 3])
        self.assertEqual([v1.mbqm(-3, 1 << 30, 0), v1.mbqm(-2, 1 << 30, 0)], [-1, -1])
        self.assertEqual([v1.srdhm(1 << 27, 1 << 30), v1.srdhm(0, 1 << 30), v1.srdhm(1 << 26, 1 << 30),
                          v1.rdbpot(1 << 25, 20)], [1 << 26, 0, 1 << 25, 32])
        self.assertEqual([v1.srdhm(1 << 30, 1 << 30), v1.rdbpot(1 << 29, 31), v1.srdhm((1 << 31) - 1, 1 << 30),
                          v1.rdbpot(1 << 30, 31)], [1 << 29, 0, 1 << 30, 1])
        self.assertEqual([v1.srdhm(-(1 << 31), (1 << 31) - 1), v1.srdhm((1 << 31) - 1, -(1 << 31))],
                         [-(1 << 31) + 1, -(1 << 31) + 1])

    def test_addrq_lanes_independent(self):
        P = Q.encode_addrq_params(1 << 30, 1 << 30, 1 << 30, 0, 0, 0, 0, 0, 0, 0, -128, 127)
        A = bytes((k * 7 - 100) & 0xff for k in range(32))
        B = bytes((50 - k * 3) & 0xff for k in range(32))
        out = run(Q.OP_ADDRQ, A=A, B=B, P=P)
        f = Q.addrq_params(P)
        self.assertEqual([Q.i8(out, k) for k in range(32)],
                         [Q.addrq_lane(Q.i8(A, k), Q.i8(B, k), f) for k in range(32)])


class TestDecoding(unittest.TestCase):
    def word(self, op, **kw):
        return Q.encode_instruction(op, **kw)

    def test_failures(self):
        W = Q.encode_instruction
        bad = [
            W(Q.OP_WIDEN, a=1, c=2, imm=bytes([0, 2])),
            W(Q.OP_WIDEN, a=1, c=2, imm=bytes([1, 8])),
            W(Q.OP_NARROW, a=1, c=2, imm=bytes([2, 0])),
            W(Q.OP_SHR, a=1, c=2, imm=bytes([64])),
            W(Q.OP_RECIP, a=1, c=2, imm=bytes([64])),
            W(Q.OP_ADD, a=1, b=2, c=3, p=1),
            W(Q.OP_CLAMP, a=1, b=2, c=3, p=1 << 24),
            W(Q.OP_RMAX, a=1, b=1, c=3),
            W(Q.OP_SPLAT, a=1, c=3, imm=bytes([1])),
            bytes([0x05]) + bytes(31), bytes([0x0f]) + bytes(31), bytes([0x1d]) + bytes(31),
            bytes([0xff]) + bytes(31),
            W(Q.OP_DOT, a=1, b=2, c=3)[:31] + b"\x01",
            W(Q.OP_ADDRQ, a=1, b=2, c=3, p=1 << 24),
        ]
        for i, w in enumerate(bad):
            with self.subTest(i=i):
                self.assertIsNone(Q.decode(w))

    def test_uses_table(self):
        self.assertEqual(Q.USES, SPEC_USES)

    def test_successes(self):
        d = Q.decode(Q.encode_instruction(Q.OP_ADDRQ, a=1, b=2, c=3, p=5))
        self.assertEqual((d["a"], d["b"], d["c"], d["p"]), (1, 2, 3, 5))
        self.assertIsNotNone(Q.decode(Q.encode_instruction(Q.OP_CLAMP, a=1, b=2, c=3, p=(1 << 24) - 1)))
        for v, top in ((0, 28), (1, 4)):
            for st in range(0, top + 1, 4):
                self.assertIsNotNone(Q.decode(Q.encode_instruction(Q.OP_WIDEN, a=1, c=2, imm=bytes([v, st]))))

    def test_v1_decode_vectors_same_verdict(self):
        n = 0
        for d in V1VEC["decode"]:
            w = bytes.fromhex(d["word"].removeprefix("0x"))
            self.assertEqual(Q.decode(w) is not None, v1.decode(w) is not None, d.get("why"))
            self.assertEqual(Q.decode(w) is not None, d["valid"], d.get("why"))
            n += 1
        self.assertEqual(n, 33)

    def test_v1_words_same_fields(self):
        for d in V1VEC["decode"]:
            w = bytes.fromhex(d["word"].removeprefix("0x"))
            a, b = v1.decode(w), Q.decode(w)
            if a is not None:
                self.assertEqual({**a, "p": 0}, b)


class TestStates(unittest.TestCase):
    def test_sizes_and_spec_id(self):
        self.assertEqual(Q.STATE_LEN, {0: 37, 1: 4037, 2: 4037, 3: 837, 4: 37})
        self.assertEqual(len(Q.SPEC_ID_TEXT), 17)

    def test_trap_state_is_well_formed_for_any_root(self):
        self.assertTrue(Q.well_formed(Q.trap_state(5, b"\x11" * 32)))
        self.assertFalse(Q.well_formed(Q.trap_state(5, b"\x11" * 32) + b"\x00"))
        self.assertFalse(Q.well_formed(bytes([4]) + (1 << 24).to_bytes(4, "big") + bytes(32)))


def program(instrs, consts, inputs):
    """Model image: instructions from 0, then constants at their given addresses."""
    words = {i: w for i, w in enumerate(instrs)}
    words.update(consts)
    return Q.Machine(words, inputs)


R = Q.REQUEST_BASE


class TestTraces(unittest.TestCase):
    def check_trace(self, states):
        for i in range(len(states) - 1):
            self.assertTrue(Q.well_formed(states[i]), i)
            self.assertTrue(Q.verify_step(i, states[i], states[i + 1]), i)

    def test_row_max_program(self):
        """x - max(x) over 8 int8 inputs, clamped to [-100, 0], narrowed back to int8."""
        E = Q.encode_instruction
        C_MIN, C_M1, C_LO, C_HI = 100, 101, 102, 103
        consts = {C_MIN: Q.word64([S64_MIN, 0, 0, 0]), C_M1: splat(-1), C_LO: splat(-100), C_HI: splat(0)}
        X, W0, W1, ACC, NEG, Y0, Y1, OUT = R, R + 1, R + 2, R + 3, R + 4, R + 5, R + 6, R + 7
        instrs = [
            E(Q.OP_WIDEN, a=X, c=W0, imm=bytes([0, 0])),
            E(Q.OP_WIDEN, a=X, c=W1, imm=bytes([0, 4])),
            E(Q.OP_COPY, a=C_MIN, c=ACC),
            E(Q.OP_RMAX, a=W0, c=ACC),
            E(Q.OP_RMAX, a=W1, c=ACC),
            E(Q.OP_SPLAT, a=ACC, c=ACC),
            E(Q.OP_MUL, a=ACC, b=C_M1, c=NEG),
            E(Q.OP_ADD, a=W0, b=NEG, c=Y0),
            E(Q.OP_ADD, a=W1, b=NEG, c=Y1),
            E(Q.OP_CLAMP, a=Y0, b=C_LO, c=Y0, p=C_HI),
            E(Q.OP_CLAMP, a=Y1, b=C_LO, c=Y1, p=C_HI),
            E(Q.OP_NARROW, a=Y0, c=OUT, imm=bytes([0, 0])),
            E(Q.OP_NARROW, a=Y1, c=OUT, imm=bytes([0, 4])),
            E(Q.OP_HALT, a=OUT, imm=bytes([8])),
        ]
        xs = [5, -120, 17, 0, 90, -3, 89, 100]
        m = program(instrs, consts, [bytes(v & 0xff for v in xs) + bytes(24)])
        states = m.trace(len(instrs) + 2)
        self.check_trace(states)
        self.assertEqual(states[len(instrs)][0], Q.STATUS_HALTED)
        out = [Q.i8(Q.halt_output(states[-1]), k) for k in range(8)]
        self.assertEqual(out, [max(-100, min(0, v - max(xs))) for v in xs])
        self.assertNotEqual(Q.output_commitment_of(b"\x07" * 32, states[-1]), bytes(32))
        # every wrong kind of successor is refused
        for i in range(1, len(instrs)):
            x, y = states[i], states[i + 1]
            self.assertFalse(Q.verify_step(i, x, Q.trap_state(int.from_bytes(x[1:5], "big"), x[5:37])))
            self.assertFalse(Q.verify_step(i, x, x))
            if y[0] == Q.STATUS_RUNNING:
                self.assertFalse(Q.verify_step(i, x, states[i + 2] if i + 2 < len(states) else x))

    def test_trap_ends_the_run(self):
        E = Q.encode_instruction
        instrs = [E(Q.OP_WIDEN, a=R, c=R + 1, imm=bytes([0, 0])),
                  E(Q.OP_RECIP, a=R + 1, c=R + 2, imm=bytes([8])),
                  E(Q.OP_HALT, a=R + 2, imm=bytes([8]))]
        # lane 2 is 0: RECIP traps; RECIP's target R + 2 starts nonzero, so writing it before trapping moves the root
        m = program(instrs, {}, [bytes([4, 2, 0, 1]) + bytes(28), bytes(32), b"\x09" * 32])
        states = m.trace(5)
        self.check_trace(states)
        x = states[2]
        self.assertEqual(x[0], Q.STATUS_RUNNING)
        self.assertEqual(states[3], Q.trap_state(1, x[5:37]))
        self.assertEqual(states[4], states[3])
        self.assertEqual(Q.output_commitment_of(b"\x07" * 32, states[3]), bytes(32))
        # the non-trapping successor a liar would claim: write nothing, move on
        mem = Q.Memory(m.mem._words)
        liar = Q.classify(mem, 2)
        self.assertTrue(Q.well_formed(liar))
        self.assertFalse(Q.verify_step(2, x, liar))
        # a TRAP after a step that does not trap
        self.assertFalse(Q.verify_step(1, states[1], Q.trap_state(0, states[1][5:37])))
        self.assertFalse(Q.verify_step(1, states[1], Q.trap_state(1, states[2][5:37])))

    def test_init_never_accepts_trap(self):
        m = program([Q.encode_instruction(Q.OP_HALT, a=R, imm=bytes([1]))], {}, [bytes(32)])
        s0 = m.state()
        self.assertTrue(Q.verify_step(0, s0, Q.classify(m.mem, 0)))
        self.assertFalse(Q.verify_step(0, s0, Q.trap_state(0, s0[5:37])))
        self.assertFalse(Q.verify_step(0, s0, s0))

    def test_v1_mlp_runs_unchanged(self):
        mlp = V1VEC["mlp"]
        words, layout = compile_mlp(mlp["layers"], len(mlp["input"]))
        inputs = pack_int8(mlp["input"], mlp["layers"][0]["zx"])
        m = Q.Machine(words, inputs)
        states = m.trace(mlp["steps"])
        self.check_trace(states)
        out = Q.halt_output(states[-1])
        self.assertEqual([b - 256 if b >= 128 else b for b in out], mlp["forward"])
        self.assertEqual(m.model_root.hex(), mlp["model_root"].removeprefix("0x"))
        # same roots as v1, step by step; only the state bytes differ (five slots)
        self.assertEqual([s[5:37].hex() for s in states[1:]],
                         [v1.Machine(words, inputs).trace(mlp["steps"])[i][5:37].hex()
                          for i in range(1, mlp["steps"] + 1)])


if __name__ == "__main__":
    unittest.main()
