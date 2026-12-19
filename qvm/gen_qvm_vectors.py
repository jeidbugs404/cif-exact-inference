#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Generate (or check) the QVM v1 conformance vectors.

Writes only ``../vectors/qvm-vectors.json`` next to this directory's parent.
With ``--check`` it regenerates in memory and compares, writing nothing.

Usage:  python3 -B gen_qvm_vectors.py [--check]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import qvm  # noqa: E402
from qvm import (  # noqa: E402
    STATUS_FAULT,
    STATUS_HALTED,
    STATUS_RUNNING,
    Machine,
    ZERO_WORD,
    classify,
    decode,
    execute,
    halt_output,
    keccak256,
    model_root,
    output_commitment_of,
    query_commitment,
    verify_step,
    well_formed,
    wrap32,
)
from qvm_mlp import (  # noqa: E402
    compile_mlp,
    forward_int8,
    generate_layers,
    pack_int8,
)

import cif15  # noqa: E402  (qvm already put ../ref on sys.path)

SPEC_PATH = os.path.join(HERE, "QVM-SPEC.md")
VECTORS_PATH = os.path.normpath(os.path.join(HERE, "..", "vectors", "qvm-vectors.json"))


def hx(b: bytes) -> str:
    return "0x" + b.hex()


def unhex(s: str) -> bytes:
    if s.startswith("0x"):
        s = s[2:]
    return bytes.fromhex(s)


# ---------------------------------------------------------------- section 8

def build_arith():
    rows = [
        ("SRDHM", [-(1 << 31), -(1 << 31)], (1 << 31) - 1, "the saturating case"),
        ("SRDHM", [1 << 30, 1 << 30], 1 << 29,
         "(2^60 + 2^30) / 2^31 = 2^29 + 1/2, truncated"),
        ("SRDHM", [3, 1 << 30], 2, "1.5 rounds up"),
        ("SRDHM", [-3, 1 << 30], -1,
         "(-2^32 + 1) / 2^31 truncated toward zero; floor division would give -2"),
        ("SRDHM", [5, 1 << 30], 3, ""),
        ("SRDHM", [-5, 1 << 30], -2, "(-3 * 2^31 + 1) / 2^31 truncated"),
        ("SRDHM", [-(1 << 31), (1 << 31) - 1], -(1 << 31) + 1, ""),
        ("SRDHM", [-1, 1 << 30], 0, ""),
        ("SRDHM", [1, 1 << 30], 1, ""),
        ("SRDHM", [0, 12345], 0, ""),
        ("RDBPOT", [5, 1], 3, ""),
        ("RDBPOT", [-5, 1], -3, "r = 1, t = 1, no increment"),
        ("RDBPOT", [-3, 1], -2, ""),
        ("RDBPOT", [-7, 2], -2, ""),
        ("RDBPOT", [-6, 2], -2, ""),
        ("RDBPOT", [-5, 2], -1, "r = 3 > t = 2"),
        ("RDBPOT", [6, 2], 2, ""),
        ("RDBPOT", [-9, 0], -9, "e = 0 is the identity"),
        ("RDBPOT", [(1 << 31) - 1, 31], 1, ""),
        ("RDBPOT", [-(1 << 31), 31], -1, ""),
        ("MBQM", [100, 1 << 30, 0], 50, ""),
        ("MBQM", [1000, 1 << 30, -3], 63,
         "SRDHM = 500; 500 / 8 = 62.5 rounds to 63"),
        ("MBQM", [-1000, 1 << 30, -3], -63,
         "SRDHM = -500; r = 4, t = 4, so asr = -63 stands"),
        ("MBQM", [1 << 30, 1 << 30, 1], -(1 << 30),
         "wrap32(2^31) = -2^31: the left shift wraps"),
    ]
    out = [{"fn": fn, "args": list(args), "result": result, "note": note}
           for fn, args, result, note in rows]

    a_lanes = [1, -1, 2] + [0] * 29
    b_lanes = [3, 4, -5] + [0] * 29
    for xoff, woff, s, note in [
        (0, 0, -11, "3 - 4 - 10"),
        (1, 0, -9, "2*3 + 0*4 + 3*(-5); lanes 3..31 contribute 1 * 0"),
        (1, 1, 25, "2*4 + 0*5 + 3*(-4) + 29 * (1 * 1): zero lanes count when both offsets are nonzero"),
    ]:
        out.append({"fn": "DOT", "args": [xoff, woff], "result": s,
                    "a_lanes": list(a_lanes), "b_lanes": list(b_lanes),
                    "note": note})
    out.append({
        "fn": "DOT_LANE",
        "args": [(1 << 31) - 1, 1],
        "result": -(1 << 31),
        "a_lanes": [1] + [0] * 31,
        "b_lanes": [1] + [0] * 31,
        "note": "i32(C, lane) = 2^31 - 1 and S = 1: the new lane is -2^31",
    })
    # REQUANT as one instruction (section 4.4), results derived by hand from section 8's MBQM: zero points other than 0,
    # clamp bounds other than the s8 extremes, every block, and the bytes outside the written block kept.
    for M, sh, zp, lo, hi, blk, a32, want, c_word, note in [
        (1 << 30, -3, 18, -128, 127, 2, [1000, -1000, 0, 2000, -2400, 7, -7, 100],
         [81, -45, 18, 127, -128, 19, 18, 24], bytes(0x40 + k for k in range(32)),
         "MBQM = 63, -63, 0, 125, -150, 1, 0, 6; plus zp 18, clamped to [-128, 127]; block 2 is bytes 16-23"),
        (1 << 30, 0, -128, -128, 127, 0, [10, -10, 300, 0, 1, -1, 255, 256],
         [-123, -128, 22, -128, -127, -128, 0, 0], b"\xff" * 32,
         "SRDHM by 1/2 = 5, -5, 150, 0, 1, 0, 128, 128; plus zp -128 (a ReLU's floor at lo = zp)"),
        (1 << 30, 1, 100, -50, 120, 3, [0, 20, 21, -150, -151, -200, 1000, -1000],
         [100, 120, 120, -50, -50, -50, 120, -50], bytes(range(32)),
         "sh = 1: MBQM(x) = x; plus zp 100, clamped to [-50, 120]; block 3 is bytes 24-31"),
    ]:
        word = qvm.encode_instruction(4, a=0, c=2, imm=bytes([blk]) + M.to_bytes(4, "big", signed=True)
                                      + sh.to_bytes(1, "big", signed=True) + zp.to_bytes(2, "big", signed=True)
                                      + lo.to_bytes(1, "big", signed=True) + hi.to_bytes(1, "big", signed=True))
        a_word = b"".join(v.to_bytes(4, "big", signed=True) for v in a32)
        res = bytearray(c_word)
        res[8 * blk:8 * blk + 8] = bytes(v & 0xff for v in want)
        got = execute(decode(word), a_word, ZERO_WORD, c_word)
        assert got == bytes(res), ("REQUANT", note, list(got), list(res))
        out.append({"fn": "REQUANT", "args": [M, sh, zp, lo, hi, blk], "result": want, "word": hx(word),
                    "a_lanes32": a32, "a_word": hx(a_word), "c_word": hx(c_word), "result_word": hx(bytes(res)),
                    "note": note})
    return out


def build_Z():
    return [hx(z) for z in qvm.Z]


# --------------------------------------------------------------- section 4.2

def _entry(word: bytes, valid: bool, fields=None, why: str = ""):
    d = decode(word)
    assert (d is not None) == valid, (why, d)
    if valid:
        assert d == fields, (why, d, fields)
    entry = {"word": hx(word), "valid": valid, "why": why}
    if valid:
        entry["fields"] = fields
    return entry


def build_decode():
    e = []
    # valid instructions
    e.append(_entry(qvm.encode_instruction(1, a=0, imm=b"\x01"), True,
                    {"op": 1, "a": 0, "b": 0, "c": 0, "L": 1}, "HALT L=1 a=0"))
    e.append(_entry(qvm.encode_instruction(1, a=123, imm=b"\x20"), True,
                    {"op": 1, "a": 123, "b": 0, "c": 0, "L": 32},
                    "HALT L=32 (upper bound)"))
    e.append(_entry(qvm.encode_instruction(2), True,
                    {"op": 2, "a": 0, "b": 0, "c": 0}, "COPY 0 -> 0"))
    e.append(_entry(qvm.encode_instruction(2, a=5, c=7), True,
                    {"op": 2, "a": 5, "b": 0, "c": 7}, "COPY a=5 c=7"))
    e.append(_entry(qvm.encode_instruction(
        3, a=1, b=2, c=3,
        imm=bytes([7]) + (-32768).to_bytes(2, "big", signed=True)
        + (32767).to_bytes(2, "big", signed=True)), True,
        {"op": 3, "a": 1, "b": 2, "c": 3, "lane": 7, "xoff": -32768,
         "woff": 32767}, "DOT lane=7 s16 extremes"))
    e.append(_entry(qvm.encode_instruction(
        3, a=0, b=0, c=0,
        imm=bytes([0]) + (0).to_bytes(2, "big", signed=True)
        + (-1).to_bytes(2, "big", signed=True)), True,
        {"op": 3, "a": 0, "b": 0, "c": 0, "lane": 0, "xoff": 0,
         "woff": -1}, "DOT lane=0 woff=-1"))
    e.append(_entry(qvm.encode_instruction(
        4, a=0, c=0,
        imm=bytes([3]) + (-(1 << 31)).to_bytes(4, "big", signed=True)
        + bytes([0xe1]) + (-32768).to_bytes(2, "big", signed=True)
        + bytes([0x80, 0x7f])), True,
        {"op": 4, "a": 0, "b": 0, "c": 0, "blk": 3, "M": -(1 << 31),
         "sh": -31, "zp": -32768, "lo": -128, "hi": 127},
        "REQUANT s32/s8/s16 extremes"))
    e.append(_entry(qvm.encode_instruction(
        4, a=7, c=9,
        imm=bytes([0]) + ((1 << 31) - 1).to_bytes(4, "big", signed=True)
        + bytes([30]) + (32767).to_bytes(2, "big", signed=True)
        + bytes([5, 5])), True,
        {"op": 4, "a": 7, "b": 0, "c": 9, "blk": 0, "M": (1 << 31) - 1,
         "sh": 30, "zp": 32767, "lo": 5, "hi": 5},
        "REQUANT upper bounds, lo=hi"))
    # invalid: rule 1 (opcode)
    e.append(_entry(bytes(32), False, why="op 0x00 (all-zero word) fails"))
    e.append(_entry(qvm.encode_instruction(5), False, why="op 0x05 fails"))
    # invalid: rule 2 (addresses)
    e.append(_entry(qvm.encode_instruction(2, b=5), False,
                    why="COPY unused b nonzero"))
    e.append(_entry(qvm.encode_instruction(1, a=1 << 24, imm=b"\x01"), False,
                    why="HALT used a = 2^24"))
    e.append(_entry(qvm.encode_instruction(2, a=1 << 24, c=0), False,
                    why="COPY used a = 2^24"))
    e.append(_entry(qvm.encode_instruction(
        3, a=0, b=0, c=1 << 24,
        imm=bytes([0]) + bytes(4)), False, why="DOT used c = 2^24"))
    e.append(_entry(qvm.encode_instruction(4, b=1), False,
                    why="REQUANT unused b nonzero"))
    e.append(_entry(qvm.encode_instruction(1, b=1, imm=b"\x01"), False,
                    why="HALT unused b nonzero"))
    e.append(_entry(qvm.encode_instruction(1, c=1, imm=b"\x01"), False,
                    why="HALT unused c nonzero"))
    e.append(_entry(qvm.encode_instruction(
        3, a=(1 << 24) + 5, imm=bytes([0]) + bytes(4)), False,
        why="DOT used a >= 2^24"))
    # invalid: rule 3 (immediates)
    e.append(_entry(qvm.encode_instruction(1, imm=b"\x00"), False,
                    why="HALT L=0"))
    e.append(_entry(qvm.encode_instruction(1, imm=b"\x21"), False,
                    why="HALT L=33"))
    e.append(_entry(qvm.encode_instruction(1, imm=b"\x01\x01"), False,
                    why="HALT reserved imm[1] set"))
    e.append(_entry(qvm.encode_instruction(2, imm=b"\x00\x01"), False,
                    why="COPY reserved imm[1] set"))
    e.append(_entry(qvm.encode_instruction(
        3, imm=bytes([8]) + bytes(4)), False, why="DOT lane=8"))
    e.append(_entry(qvm.encode_instruction(
        3, imm=bytes([0]) + bytes(4) + b"\x01"), False,
        why="DOT reserved imm[5] set"))
    e.append(_entry(qvm.encode_instruction(
        4, imm=bytes([0]) + (0).to_bytes(4, "big", signed=True)
        + bytes([31]) + bytes(4)), False, why="REQUANT sh=31"))
    e.append(_entry(qvm.encode_instruction(
        4, imm=bytes([0]) + (0).to_bytes(4, "big", signed=True)
        + bytes([0xe0]) + bytes(4)), False, why="REQUANT sh=-32"))
    e.append(_entry(qvm.encode_instruction(
        4, imm=bytes([0]) + (0).to_bytes(4, "big", signed=True)
        + bytes([0]) + bytes(4) + bytes([5, 4])), False,
        why="REQUANT lo > hi"))
    e.append(_entry(qvm.encode_instruction(
        4, imm=bytes([0]) + (0).to_bytes(4, "big", signed=True)
        + bytes([0]) + bytes(4) + bytes([0, 127]) + b"\x01"), False,
        why="REQUANT reserved imm[10] set"))
    e.append(_entry(qvm.encode_instruction(
        4, imm=bytes([4]) + (0).to_bytes(4, "big", signed=True)
        + bytes([0]) + bytes(4) + bytes([0, 127])), False,
        why="REQUANT blk=4"))
    # the last reserved byte of each opcode (byte 31): the reserved range runs to the end of the word
    e.append(_entry(qvm.encode_instruction(1, imm=b"\x01" + bytes(17) + b"\x01"), False,
                    why="HALT reserved byte 31 set"))
    e.append(_entry(qvm.encode_instruction(2, imm=bytes(18) + b"\x01"), False,
                    why="COPY reserved byte 31 set"))
    e.append(_entry(qvm.encode_instruction(3, imm=bytes(18) + b"\x01"), False,
                    why="DOT reserved byte 31 set"))
    e.append(_entry(qvm.encode_instruction(
        4, imm=bytes([0]) + (0).to_bytes(4, "big", signed=True)
        + bytes([0]) + bytes(2) + bytes([0, 127]) + bytes(8) + b"\x01"), False,
        why="REQUANT reserved byte 31 set"))
    return e


# ------------------------------------------------------------------- traces

def run_to_halted_plus(machine: Machine, repeats: int = 2):
    states = [machine.state()]
    while states[-1][0] != STATUS_HALTED:
        states.append(machine.step())
        if len(states) > 100000:
            raise AssertionError("machine did not halt")
    for _ in range(repeats):
        states.append(machine.step())
    return states


def build_fault():
    copy_word = qvm.encode_instruction(2, a=0, c=0)
    halt_word = qvm.encode_instruction(1, a=0, imm=b"\x01")
    program = [copy_word, ZERO_WORD, halt_word]
    model_words = {0: copy_word, 1: ZERO_WORD, 2: halt_word}
    m = Machine(model_words, [])
    states = m.trace(3)
    assert states[2][0] == STATUS_FAULT and states[3] == states[2]
    for i in range(len(states) - 1):
        assert verify_step(i, states[i], states[i + 1]), i
    for s in states:
        assert well_formed(s)
    mr = model_root(model_words)
    qc = query_commitment([])
    request_id = keccak256(b"cif18/qvm/vectors/fault/request/1")
    assert qvm.initial_state(request_id, qc, bytes(32), mr) == states[0]
    assert output_commitment_of(request_id, states[-1]) == bytes(32)
    return {"program": [hx(w) for w in program], "steps": 3,
            "model_root": hx(mr), "query_commitment": hx(qc), "request_id": hx(request_id),
            "states": [hx(s) for s in states]}


def build_mlp():
    layers, inp = generate_layers(40, 12, 3)
    model_words, layout = compile_mlp(layers, len(inp))
    input_words = pack_int8(inp, layers[0]["zx"])
    mr = model_root(model_words)
    qc = query_commitment(input_words)
    request_id = keccak256(b"cif18/qvm/vectors/mlp/request/1")
    m = Machine(model_words, input_words)
    states = run_to_halted_plus(m, 2)
    steps = len(states) - 1
    out = halt_output(states[-1])
    assert out is not None
    signed_out = [b - 256 if b >= 128 else b for b in out]
    fwd = forward_int8(layers, inp)
    assert signed_out == fwd, (signed_out, fwd)
    for s in states:
        assert well_formed(s)
    for i in range(steps):
        assert verify_step(i, states[i], states[i + 1]), i
    commit = output_commitment_of(request_id, states[-1])
    assert commit == cif15.output_commitment(request_id, out)
    assert output_commitment_of(request_id, states[1]) == bytes(32)
    data = {
        "layers": layers,
        "input": inp,
        "input_words": [hx(w) for w in input_words],
        "model_root": hx(mr),
        "query_commitment": hx(qc),
        "request_id": hx(request_id),
        "steps": steps,
        "states": [hx(s) for s in states],
        "output": hx(out),
        "output_commitment": hx(commit),
        "forward": fwd,
        "program_len": layout["program_len"],
    }
    return data, states, model_words, input_words, request_id


def build_liar(honest_states, model_words, input_words, request_id, steps):
    k = None
    dot_count = 0
    for idx, st in enumerate(honest_states):
        info = qvm._parse_state(st)
        if info["status"] == STATUS_RUNNING and info["dec"]["op"] == qvm.OP_DOT:
            dot_count += 1
            if dot_count == 5:
                k = idx
                break
    assert k is not None, "no fifth DOT RUNNING state"

    m = Machine(model_words, input_words)
    for _ in range(k):
        m.step()
    assert m.state() == honest_states[k]

    info = qvm._parse_state(m.state())
    dec = info["dec"]
    A = info["slots"][1]["word"]
    B = info["slots"][2]["word"]
    C = info["slots"][3]["word"]
    cprime = execute(dec, A, B, C)
    lane = dec["lane"]
    old = int.from_bytes(cprime[4 * lane:4 * lane + 4], "big", signed=True)
    new = wrap32(old + (1 << 20))
    corrupt = bytearray(cprime)
    corrupt[4 * lane:4 * lane + 4] = new.to_bytes(4, "big", signed=True)
    m.mem.write(dec["c"], bytes(corrupt))
    m.pc = (info["pc"] + 1) % qvm.ADDRESS_SPACE
    m._state = classify(m.mem, m.pc)

    liar = list(honest_states[:k + 1])
    liar.append(m._state)
    while len(liar) < steps + 1:
        liar.append(m.step())
    assert len(liar) == steps + 1
    assert liar[-1][0] == STATUS_HALTED
    assert liar[:k + 1] == list(honest_states[:k + 1])
    assert liar[k + 1] != honest_states[k + 1]
    for s in liar:
        assert well_formed(s)

    out = halt_output(liar[-1])
    honest_out = halt_output(honest_states[-1])
    assert out != honest_out, "liar output equals honest output"
    commit = output_commitment_of(request_id, liar[-1])
    assert commit == cif15.output_commitment(request_id, out)
    assert not verify_step(k, honest_states[k], liar[k + 1])
    for i in range(len(liar) - 1):
        if i == k:
            continue
        assert verify_step(i, liar[i], liar[i + 1]), i
    return {
        "k": k,
        "steps": steps,
        "model_root": hx(model_root(model_words)),
        "query_commitment": hx(query_commitment(input_words)),
        "request_id": hx(request_id),
        "states": [hx(s) for s in liar],
        "output": hx(out),
        "output_commitment": hx(commit),
    }


# --------------------------------------------------------------- negatives

def build_negative(honest, fault_states):
    neg = []
    pos = []

    def add(x: bytes, y: bytes, why: str):
        neg.append({"x": hx(x), "y": hx(y), "why": why})

    init = honest[0]
    x = honest[3]
    y = honest[4]
    assert qvm._parse_state(x)["status"] == STATUS_RUNNING
    assert qvm._parse_state(y)["status"] == STATUS_RUNNING

    t = bytearray(y)
    t[0] = STATUS_HALTED
    add(x, bytes(t), "y_status_changed")
    t = bytearray(y)
    pc = int.from_bytes(t[1:5], "big")
    t[1:5] = ((pc + 1) % qvm.ADDRESS_SPACE).to_bytes(4, "big")
    add(x, bytes(t), "y_pc_plus_one")
    t = bytearray(y)
    t[5] ^= 0x01
    add(x, bytes(t), "y_root_byte_flipped")
    t = bytearray(y)
    pc = int.from_bytes(t[1:5], "big")
    t[1:5] = ((pc - 1) % qvm.ADDRESS_SPACE).to_bytes(4, "big")
    add(x, bytes(t), "y_pc_minus_one")

    for j in range(4):
        start = 37 + qvm.SLOT_LEN * j
        t = bytearray(y)
        t[start] ^= 0xff
        add(x, bytes(t), "y_slot_word_first_byte_flipped_%d" % j)
        t = bytearray(y)
        t[start + 31] ^= 0xff
        add(x, bytes(t), "y_slot_word_last_byte_flipped_%d" % j)
        t = bytearray(y)
        t[start + 32] ^= 0xff
        add(x, bytes(t), "y_sibling_first_byte_flipped_%d" % j)
        t = bytearray(y)
        t[start + 32 + 767] ^= 0xff
        add(x, bytes(t), "y_sibling_last_byte_flipped_%d" % j)

    add(x, y[:-1], "y_truncated")
    add(x, y + b"\x00", "y_extended")
    add(x, x, "running_stutter")
    add(x, honest[5], "skipped_step_TT")

    halted = honest[-1]
    t = bytearray(halted)
    t[5] ^= 0x01
    add(halted, bytes(t), "halted_y_differs")

    t = bytearray(x)
    t[37 + qvm.SLOT_LEN] ^= 0xff
    add(bytes(t), y, "x_slot_word_flipped")

    t = bytearray(init)
    t[1:5] = (1).to_bytes(4, "big")
    add(bytes(t), honest[1], "init_x_pc_one")

    other_fault = classify(qvm.Memory({1: ZERO_WORD}), 1)
    assert well_formed(other_fault) and other_fault[0] == STATUS_FAULT
    add(fault_states[2], other_fault, "fault_x_to_other_fault")

    add(init, init, "init_stutter")

    # x at pc 2^24-1: T(x) has pc 0 and the same root; the INIT state with
    # that pc/root is well formed, so only revision 2's INIT exclusion rejects it.
    copy_word = qvm.encode_instruction(2, a=0, c=0)
    wrap_mem = qvm.Memory({qvm.ADDRESS_SPACE - 1: copy_word})
    x_wrap = classify(wrap_mem, qvm.ADDRESS_SPACE - 1)
    info = qvm._parse_state(x_wrap)
    assert info is not None and info["status"] == STATUS_RUNNING
    cprime = execute(info["dec"], info["slots"][1]["word"],
                     info["slots"][2]["word"], info["slots"][3]["word"])
    root2 = qvm.root_of(info["dec"]["c"], cprime, info["slots"][3]["path"])
    assert root2 == info["root"]
    y_init = bytes([0]) + (0).to_bytes(4, "big") + root2
    assert well_formed(y_init)
    add(x_wrap, y_init, "y_init_true_successor")

    t = bytearray(init)
    t[5] ^= 0x01
    add(bytes(t), honest[1], "init_x_wrong_root")

    t = bytearray(x)
    t[1:5] = bytes(4)
    add(bytes(t), y, "x_pc_zero")

    t = bytearray(x)
    t[0] = STATUS_FAULT
    add(bytes(t), y, "x_status_fault")

    t = bytearray(y)
    t[5:37] = bytes(32)
    add(x, bytes(t), "y_root_zero")

    t = bytearray(fault_states[2])
    t[0] = STATUS_RUNNING
    add(fault_states[1], bytes(t), "fault_successor_status_running")

    t = bytearray(y)
    t[37 + qvm.SLOT_LEN:37 + qvm.SLOT_LEN + 32] = bytes(32)
    add(x, bytes(t), "y_slot_word_zeroed")

    t = bytearray(x)
    t[5] ^= 0x01
    add(bytes(t), y, "x_header_root_flipped")

    t = bytearray(y)
    t[1:5] = bytes(4)
    add(x, bytes(t), "y_pc_zero")

    t = bytearray(y)
    t[5:37] = qvm.Z[24]
    add(x, bytes(t), "y_root_replaced_with_Z24")

    # the true successor of the last step before HALT, its status byte set to RUNNING: same pc, root and slots, but a
    # state whose word at pc is a HALT instruction is HALTED (section 5), never RUNNING
    h = next(i for i, s in enumerate(honest) if s[0] == STATUS_HALTED)
    t = bytearray(honest[h])
    t[0] = STATUS_RUNNING
    assert not well_formed(bytes(t))
    add(honest[h - 1], bytes(t), "y_running_at_halt")

    for entry in neg:
        assert not verify_step(0, unhex(entry["x"]), unhex(entry["y"])), entry["why"]
        assert not verify_step(987654, unhex(entry["x"]), unhex(entry["y"])), entry["why"]
    assert len(neg) >= 30, len(neg)

    assert verify_step(3, x, y)
    pos.append({"x": hx(x), "y": hx(y), "index": 424242,
                "why": "positive_index_ignored"})
    assert verify_step(424242, x, y)
    # pc wraps (section 6): the COPY at 2^24-1 above steps to pc 0, whose word (zero) does not decode, so FAULT
    y_wrap = classify(wrap_mem, 0)
    assert y_wrap[0] == STATUS_FAULT and y_wrap[1:5] == bytes(4)
    assert verify_step(7, x_wrap, y_wrap)
    pos.append({"x": hx(x_wrap), "y": hx(y_wrap), "index": 7, "why": "positive_pc_wraps_to_zero"})
    return neg, pos


# --------------------------------------------------------------------- main

def build_all():
    with open(SPEC_PATH, "rb") as f:
        spec_sha = hashlib.sha256(f.read()).hexdigest()
    mlp, honest_states, model_words, input_words, request_id = build_mlp()
    fault = build_fault()
    fault_states = [unhex(s) for s in fault["states"]]
    liar = build_liar(honest_states, model_words, input_words, request_id,
                      mlp["steps"])
    neg, pos = build_negative(honest_states, fault_states)
    return {
        "spec_sha256": spec_sha,
        "arith": build_arith(),
        "Z": build_Z(),
        "decode": build_decode(),
        "mlp": mlp,
        "mlp_liar": liar,
        "fault": fault,
        "negative": neg,
        "positive": pos,
    }


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args(argv)
    data = build_all()
    if args.check:
        with open(VECTORS_PATH, "r", encoding="utf-8") as f:
            have = json.load(f)
        if have != data:
            for key in sorted(set(have) | set(data)):
                if have.get(key) != data.get(key):
                    print("mismatch:", key)
            print("qvm-vectors.json: FAILED")
            return 1
        print("qvm-vectors.json: OK (%d arith, %d decode, %d negative, "
              "%d positive, %d states)"
              % (len(data["arith"]), len(data["decode"]),
                 len(data["negative"]), len(data["positive"]),
                 data["mlp"]["steps"] + 1))
        return 0
    with open(VECTORS_PATH, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1, sort_keys=True)
        f.write("\n")
    print("wrote %s (%d arith, %d decode, %d negative, %d positive, "
          "%d states)" % (VECTORS_PATH, len(data["arith"]),
                          len(data["decode"]), len(data["negative"]),
                          len(data["positive"]), data["mlp"]["steps"] + 1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
