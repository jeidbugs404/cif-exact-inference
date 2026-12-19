#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Generate (or check) the QVM v2 conformance vectors from the author's reference, qvm2.py.

Writes only ``../vectors/qvm2-vectors.json`` and ``../vectors/qvm2-vectors-columns.json`` (relative to this
directory); the second is the first rearranged, one array per field, for Solidity tests (which can read a whole array
in one cheatcode call but run out of gas reading the file entry by entry); decoded fields are not in it. With ``--check`` it regenerates in memory
and compares, writing nothing. The vectors are what a second implementation of QVM-SPEC.md (written from the
specification alone) is compared with:
  decode    instruction words, the verdict, and the fields of a valid word
  exec      one instruction on explicit operand words: the written word C', or a trap
  positive  (x, y) pairs verifyStep must accept: every step of four traces, terminal states included
  negative  (x, y) pairs verifyStep must refuse, each built to be wrong in one named way
  initial   initialState for each trace, with zero and nonzero request ids and parameter digests (both unused)
  output    outputCommitmentOf on a HALTED, a TRAP, a FAULT, a RUNNING and an INIT state
Every exec vector's instruction uses addresses a = 1, b = 2, c = 3, p = 4 for the fields its opcode uses, and 0 for
the others; operands are given as words, so no memory is involved.

Usage:  python3 -B gen_qvm2_vectors.py [--check]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import qvm2 as Q  # noqa: E402
import qvm as v1  # noqa: E402  (qvm2 put ../qvm on sys.path)
from qvm_mlp import compile_mlp, pack_int8  # noqa: E402

SPEC_PATH = os.path.normpath(os.path.join(HERE, "..", "qvm2", "QVM-SPEC.md"))
VECTORS_PATH = os.path.normpath(os.path.join(HERE, "..", "vectors", "qvm2-vectors.json"))
COLUMNS_PATH = os.path.normpath(os.path.join(HERE, "..", "vectors", "qvm2-vectors-columns.json"))
V1_VECTORS = os.path.normpath(os.path.join(HERE, "..", "vectors", "qvm-vectors.json"))

S64_MIN, S64_MAX = -(1 << 63), (1 << 63) - 1
R = Q.REQUEST_BASE
E = Q.encode_instruction


def hx(b: bytes) -> str:
    return "0x" + bytes(b).hex()


def splat(v):
    return Q.word64([v] * 4)


# ------------------------------------------------------------------ decode

# How many leading immediate bytes each row of section 4.2 names; every later immediate byte is reserved (rule 3).
NAMED_IMM = {Q.OP_HALT: 1, Q.OP_DOT: 5, Q.OP_REQUANT: 10, Q.OP_WIDEN: 2, Q.OP_NARROW: 2, Q.OP_SHR: 1, Q.OP_RECIP: 1}


def build_decode():
    out = []

    def add(word, why):
        d = Q.decode(word)
        e = {"word": hx(word), "valid": d is not None, "why": why}
        if d is not None:
            e["fields"] = d
        out.append(e)

    with open(V1_VECTORS) as f:
        for d in json.load(f)["decode"]:
            add(bytes.fromhex(d["word"].removeprefix("0x")), "v1: " + d["why"])
    for op in sorted(Q.USES):
        if op == Q.OP_HALT:
            continue
        uses = Q.USES[op]
        args = {k: (0x00ABCDEF if k in uses else 0) for k in "abcp"}
        imm = b""
        if op in (Q.OP_WIDEN, Q.OP_NARROW):
            imm = bytes([1, 4])
        elif op in (Q.OP_SHR, Q.OP_RECIP):
            imm = bytes([63])
        elif op == Q.OP_DOT:
            imm = bytes([7, 0x80, 0x00, 0x7f, 0xff])
        elif op == Q.OP_REQUANT:
            imm = bytes([3]) + (1 << 30).to_bytes(4, "big") + bytes([0xe1, 0, 5, 0x80, 0x7f])
        add(E(op, imm=imm, **args), "%s: valid, fields at their maxima" % Q.NAMES[op])
        for k in "abcp":
            if k in uses:
                bad = dict(args, **{k: 1 << 24})
                add(E(op, imm=imm, **bad), "%s: %s = 2^24" % (Q.NAMES[op], k))
            else:
                bad = dict(args, **{k: 1})
                add(E(op, imm=imm, **bad), "%s: unused %s nonzero" % (Q.NAMES[op], k))
        w = bytearray(E(op, imm=imm, **args))
        w[27] = 1
        add(bytes(w), "%s: last immediate byte nonzero" % Q.NAMES[op])
        # The first reserved immediate byte, right after the bytes the row names: an off-by-one in a reserved-byte
        # mask leaves exactly this byte unchecked (the spec-only Solidity verifier did so for WIDEN and NARROW).
        named = NAMED_IMM.get(op, 0)
        w = bytearray(E(op, imm=imm, **args))
        w[13 + named] = 1
        add(bytes(w), "%s: first reserved immediate byte imm[%d] nonzero" % (Q.NAMES[op], named))
    add(E(Q.OP_HALT, a=0x00ABCDEF, imm=bytes([32])), "HALT: valid, L = 32")
    rq = bytes([0]) + (1 << 30).to_bytes(4, "big") + bytes([0xFF, 0, 0])
    add(E(Q.OP_REQUANT, a=1, c=2, imm=rq + bytes([1, 0])), "REQUANT lo = 1 > hi = 0")
    add(E(Q.OP_REQUANT, a=1, c=2, imm=rq + bytes([0x80, 0x80])), "REQUANT lo = hi = -128")
    add(E(Q.OP_HALT, a=0x00ABCDEF, imm=bytes([32, 1])), "HALT: first reserved immediate byte imm[1] nonzero")
    for v, st, why in ((0, 0, "WIDEN v=0 st=0"), (0, 28, "WIDEN v=0 st=28"), (0, 32, "WIDEN v=0 st=32"),
                       (0, 2, "WIDEN st=2"), (1, 4, "WIDEN v=1 st=4"), (1, 8, "WIDEN v=1 st=8"),
                       (2, 0, "WIDEN v=2")):
        add(E(Q.OP_WIDEN, a=1, c=2, imm=bytes([v, st])), why)
        add(E(Q.OP_NARROW, a=1, c=2, imm=bytes([v, st])), why.replace("WIDEN", "NARROW"))
    for k in (0, 63, 64, 255):
        add(E(Q.OP_SHR, a=1, c=2, imm=bytes([k])), "SHR k=%d" % k)
        add(E(Q.OP_RECIP, a=1, c=2, imm=bytes([k])), "RECIP k=%d" % k)
    for op in (0x00, 0x05, 0x0f, 0x1d, 0x20, 0xff):
        add(bytes([op]) + bytes(31), "opcode 0x%02x" % op)
    return out


# ------------------------------------------------------------------ exec

EDGE64 = [0, 1, -1, 2, -2, 3, 5, 127, -128, 128, 255, (1 << 31) - 1, -(1 << 31), 1 << 31, (1 << 32) - 1,
          1 << 32, 3037000499, 3037000500, (1 << 62) - 1, 1 << 62, S64_MAX - 1, S64_MAX, S64_MIN, S64_MIN + 1]


def exec_vec(op, A, B=bytes(32), C=bytes(32), P=bytes(32), imm=b"", why=""):
    uses = Q.USES[op]
    word = E(op, a=1 if "a" in uses else 0, b=2 if "b" in uses else 0, c=3 if "c" in uses else 0,
             p=4 if "p" in uses else 0, imm=imm)
    dec = Q.decode(word)
    assert dec is not None, why
    e = {"word": hx(word), "a_word": hx(A), "b_word": hx(B), "c_word": hx(C), "p_word": hx(P), "why": why}
    try:
        e["result_word"] = hx(Q.execute(dec, A, B, C, P))
        e["trap"] = False
    except Q.Trap:
        e["result_word"] = hx(bytes(32))
        e["trap"] = True
    return e


def build_exec():
    rng = random.Random(19)
    out = []

    def w64(xs):
        return Q.word64(xs)

    def pick():
        r = rng.random()
        if r < 0.5:
            return rng.choice(EDGE64)
        if r < 0.75:
            return rng.randint(-(1 << 40), 1 << 40)
        return rng.randint(S64_MIN, S64_MAX)

    def rword():
        return bytes(rng.getrandbits(8) for _ in range(32))

    # WIDEN / NARROW at every legal offset
    for v, top in ((0, 28), (1, 4)):
        for st in range(0, top + 1, 4):
            out.append(exec_vec(Q.OP_WIDEN, rword(), imm=bytes([v, st]), why="WIDEN v=%d st=%d" % (v, st)))
            lim = (-128, 127) if v == 0 else (-(1 << 31), (1 << 31) - 1)
            xs = [lim[0], lim[1], -1, 7]
            out.append(exec_vec(Q.OP_NARROW, w64(xs), C=rword(), imm=bytes([v, st]),
                                why="NARROW v=%d st=%d at the bounds" % (v, st)))
            out.append(exec_vec(Q.OP_NARROW, w64([0, 0, 0, lim[1] + 1]), C=rword(), imm=bytes([v, st]),
                                why="NARROW v=%d st=%d lane 3 one above the bound" % (v, st)))
            out.append(exec_vec(Q.OP_NARROW, w64([lim[0] - 1, 0, 0, 0]), C=rword(), imm=bytes([v, st]),
                                why="NARROW v=%d st=%d lane 0 one below the bound" % (v, st)))
    # lane-wise binary and unary operations on edge values and random values
    for op in (Q.OP_ADD, Q.OP_MUL, Q.OP_SHLV, Q.OP_CLAMP, Q.OP_SHR, Q.OP_ISQRT, Q.OP_RECIP, Q.OP_RMAX,
               Q.OP_RSUM, Q.OP_SPLAT):
        for i in range(24):
            xs = [pick() for _ in range(4)]
            ys = [pick() for _ in range(4)]
            cs = [pick() for _ in range(4)]
            ps = [pick() for _ in range(4)]
            imm = b""
            if op == Q.OP_SHLV:
                ys = [rng.choice([0, 1, 31, 62, 63, -1, rng.randint(0, 62)]) for _ in range(4)]
                if i % 2:
                    xs = [rng.randint(-8, 8) for _ in range(4)]
            elif op == Q.OP_CLAMP and i % 2:
                ys, ps = [min(a, b) for a, b in zip(ys, ps)], [max(a, b) for a, b in zip(ys, ps)]
            elif op in (Q.OP_SHR, Q.OP_RECIP):
                imm = bytes([rng.choice([0, 1, 31, 32, 62, 63, rng.randint(0, 63)])])
                if op == Q.OP_RECIP and i % 2:
                    xs = [min(abs(v), S64_MAX) or 1 for v in xs]
            elif op == Q.OP_ISQRT and i % 2:
                xs = [abs(v) if v != S64_MIN else S64_MAX for v in xs]
            elif op == Q.OP_RSUM and i % 3 == 0:
                xs = [rng.randint(-(1 << 61), 1 << 61) for _ in range(4)]
                cs[0] = rng.choice([S64_MAX, S64_MIN, 0])
            out.append(exec_vec(op, w64(xs), w64(ys), w64(cs), w64(ps), imm=imm, why="%s #%d" % (Q.NAMES[op], i)))
    # section 8's rows, so the second implementation meets them as whole instructions too
    rows = [
        (Q.OP_ADD, S64_MAX, 1, 0, b""), (Q.OP_ADD, S64_MIN, -1, 0, b""), (Q.OP_MUL, 1 << 32, -(1 << 31), 0, b""),
        (Q.OP_MUL, 1 << 32, 1 << 31, 0, b""), (Q.OP_SHR, -5, 0, 0, bytes([1])), (Q.OP_SHR, -1, 0, 0, bytes([63])),
        (Q.OP_SHLV, -2, 62, 0, b""), (Q.OP_SHLV, 2, 62, 0, b""), (Q.OP_SHLV, 1, 63, 0, b""),
        (Q.OP_SHLV, 0, 63, 0, b""), (Q.OP_SHLV, 0, -1, 0, b""),
        (Q.OP_CLAMP, 5, 0, 1, b""), (Q.OP_CLAMP, 0, 2, 1, b""), (Q.OP_ISQRT, S64_MAX, 0, 0, b""),
        (Q.OP_ISQRT, (1 << 62) - 1, 0, 0, b""), (Q.OP_ISQRT, -1, 0, 0, b""),
        (Q.OP_RECIP, 89, 0, 0, bytes([32])), (Q.OP_RECIP, 1, 0, 0, bytes([63])), (Q.OP_RECIP, 2, 0, 0, bytes([63])),
        (Q.OP_RECIP, 0, 0, 0, bytes([5])),
        (Q.OP_MUL, 1 << 32, (1 << 31) - 1, 0, b""), (Q.OP_MUL, S64_MIN, -1, 0, b""), (Q.OP_SHLV, -1, 62, 0, b""),
        (Q.OP_SHLV, S64_MIN, 1, 0, b""), (Q.OP_CLAMP, 4, 4, 4, b""), (Q.OP_RECIP, S64_MAX, 0, 0, bytes([63])),
        (Q.OP_RECIP, S64_MAX, 0, 0, bytes([62])), (Q.OP_RECIP, 1, 0, 0, bytes([0])),
    ]
    for op, x, y, p, imm in rows:
        out.append(exec_vec(op, splat(x), splat(y), P=splat(p), imm=imm,
                            why="section 8: %s x=%d y=%d p=%d" % (Q.NAMES[op], x, y, p)))
    out.append(exec_vec(Q.OP_RSUM, w64([1, -1, 0, 0]), C=w64([S64_MAX, 5, 6, 7]),
                        why="RSUM: only the total is checked"))
    out.append(exec_vec(Q.OP_RMAX, w64([S64_MIN] * 4), C=w64([S64_MIN, 1, 2, 3]), why="RMAX of minima"))
    out.append(exec_vec(Q.OP_RSUM, w64([-1, 0, 0, 0]), C=w64([S64_MIN, 5, 6, 7]), why="RSUM total below -2^63"))
    out.append(exec_vec(Q.OP_RSUM, w64([0, 0, 0, 0]), C=w64([S64_MIN, 5, 6, 7]), why="RSUM total -2^63"))
    # ADDRQ
    base = dict(M1=1 << 30, M2=1 << 30, Mo=1 << 30, sh1=0, sh2=0, sho=0, ls=0, o1=0, o2=0, oo=0, lo=-128, hi=127)
    tfl = dict(M1=1073741824, M2=1518500250, Mo=1859775393, sh1=-1, sh2=-2, sho=-19, ls=20, o1=128, o2=-5,
               oo=-3, lo=-128, hi=127)
    big = dict(base, M1=-(1 << 31), Mo=(1 << 31) - 1, ls=16, o1=-32640)
    cases = [
        (base, "unit multipliers"), (tfl, "TFLite-like parameters"),
        (dict(base, oo=5, hi=6), "upper activation bound"), (dict(base, ls=20, o1=1, sho=-20), "left shift 20"),
        (dict(base, ls=24, o1=1), "shifted input reaches 2^31 for 127"), (dict(base, sh1=1), "sh1 = 1: invalid P"),
        (dict(base, ls=31), "ls = 31: invalid P"), (dict(base, ls=30), "ls = 30"),
        (dict(base, lo=1, hi=0), "lo > hi: invalid P"), (dict(base, lo=3, hi=3), "lo = hi"),
        (dict(big, oo=1), "output offset to 2^31 - 1"), (dict(big, oo=2), "output offset to 2^31: trap"),
        (dict(base, M1=(1 << 31) - 1, M2=(1 << 31) - 1, ls=23, o1=128, o2=128), "sum outside s32"),
        (dict(base, sh1=-31, sh2=-31, sho=-31, M1=-(1 << 31), M2=-(1 << 31)), "shifts -31, negative multipliers"),
        (dict(base, o1=-32768, o2=32767, oo=-32768), "s16 offset extremes"),
        (dict(base, sho=-31, ls=23, o1=1, o2=1), "sho = -31 rounds 2^29 down"),
        (dict(base, ls=24, o2=1), "second shifted input reaches 2^31 for 127"),
        (dict(base, ls=16, o1=-32768), "first shifted input below -2^31 for -128"),
        (dict(big, Mo=-(1 << 31), oo=-1), "output offset to -2^31"), (dict(big, Mo=-(1 << 31), oo=-2),
                                                                         "output offset to -2^31 - 1: trap"),
        (dict(big, Mo=1 << 30, sho=-31), "sho = -31 rounds 2^30 up"),
        (dict(base, M1=(1 << 31) - 1, M2=(1 << 31) - 1, ls=16, o1=-32640, o2=-32640), "sum below -2^31"),
    ]
    for f, why in cases:
        P = Q.encode_addrq_params(**f)
        for t in range(2):
            A = bytes([0x80, 0x7f, 0x00, 0xff]) + bytes(rng.getrandbits(8) for _ in range(28))
            B = bytes([0x00, 0x7f, 0x80, 0x01]) + bytes(rng.getrandbits(8) for _ in range(28))
            out.append(exec_vec(Q.OP_ADDRQ, A, B, rword(), P, why="ADDRQ %s #%d" % (why, t)))
    P = bytearray(Q.encode_addrq_params(**base))
    for k in (24, 25, 31):
        Pk = bytearray(P)
        Pk[k] = 1
        out.append(exec_vec(Q.OP_ADDRQ, rword(), rword(), rword(), bytes(Pk), why="ADDRQ reserved P byte %d" % k))
    for k in (12, 13, 14):
        Pk = bytearray(P)
        Pk[k] = 0xe0  # -32
        out.append(exec_vec(Q.OP_ADDRQ, rword(), rword(), rword(), bytes(Pk), why="ADDRQ P byte %d = -32" % k))
    Pk = bytearray(P)
    Pk[14] = 1
    out.append(exec_vec(Q.OP_ADDRQ, rword(), rword(), rword(), bytes(Pk), why="ADDRQ sho = 1"))
    # ls = 31 is an invalid P even when every shifted input is 0 (no lane overflows, so only the P check traps)
    out.append(exec_vec(Q.OP_ADDRQ, bytes(32), bytes(32), rword(), Q.encode_addrq_params(**dict(base, ls=31)),
                        why="ADDRQ ls = 31 on zero inputs: invalid P"))
    for a, b, f, why in ((bytes([0x81]) * 32, bytes(32), dict(base, ls=16, o1=-32768), "-127 everywhere, u1 in range"),
                         (bytes([0x80]) * 32, bytes(32), dict(base, ls=16, o1=-32768), "-128 everywhere, u1 below"),
                         (bytes([0x80]) * 32, bytes(32), dict(big, Mo=-(1 << 31), oo=-1), "every lane to -2^31"),
                         (bytes([0x80]) * 32, bytes(32), dict(big, Mo=-(1 << 31), oo=-2), "every lane traps")):
        out.append(exec_vec(Q.OP_ADDRQ, a, b, rword(), Q.encode_addrq_params(**f), why="ADDRQ splat: " + why))
    # v1's DOT and REQUANT, unchanged in v2 (section 4.5): every DOT lane and REQUANT block, nonzero offsets and zero
    # points, accumulation into C's lane past 2^31 - 1, and the fixed-point extremes. The traces alone never give
    # REQUANT a zero point other than 0, so an implementation that dropped it passed (the Solidity mutation probe).
    def s16b(v):
        return (v & 0xFFFF).to_bytes(2, "big")

    def s32b(v):
        return (v & 0xFFFFFFFF).to_bytes(4, "big")

    for lane, (xoff, woff) in enumerate(((0, 0), (-128, 127), (5, -3), (32767, -32768), (128, 0), (-1, 1),
                                         (200, -200), (-32768, 32767))):
        out.append(exec_vec(Q.OP_DOT, rword(), rword(), rword(), imm=bytes([lane]) + s16b(xoff) + s16b(woff),
                            why="DOT lane %d xoff %d woff %d" % (lane, xoff, woff)))
    C = bytearray(rword())
    C[0:4] = s32b((1 << 31) - 1)
    out.append(exec_vec(Q.OP_DOT, bytes([1]) * 32, bytes([1]) * 32, bytes(C), imm=bytes([0]) + s16b(0) + s16b(0),
                        why="DOT accumulates past 2^31 - 1 and wraps"))
    for blk in range(4):
        for m, sh, zp, lo, hi in ((1 << 30, -1, 5, -128, 127), ((1 << 31) - 1, 0, -7, -20, 20),
                                  (-(1 << 31), 0, 0, -128, 127), (1 << 30, 30, 3, -128, 127),
                                  (1518500250, -31, -100, -128, 127)):
            A = s32b(-(1 << 31)) + s32b((1 << 31) - 1) + s32b(0) + s32b(-1) + rword()[:16]
            imm = bytes([blk]) + s32b(m) + bytes([sh & 0xFF]) + s16b(zp) + bytes([lo & 0xFF, hi & 0xFF])
            out.append(exec_vec(Q.OP_REQUANT, A, C=rword(), imm=imm,
                                why="REQUANT blk %d m %d sh %d zp %d [%d, %d]" % (blk, m, sh, zp, lo, hi)))
    return out


# ------------------------------------------------------------------ traces

def rowmax_machine():
    C_MIN, C_M1, C_LO, C_HI = 100, 101, 102, 103
    consts = {C_MIN: Q.word64([S64_MIN, 0, 0, 0]), C_M1: splat(-1), C_LO: splat(-100), C_HI: splat(0)}
    X, W0, W1, ACC, NEG, Y0, Y1, OUT = range(R, R + 8)
    instrs = [
        E(Q.OP_WIDEN, a=X, c=W0, imm=bytes([0, 0])), E(Q.OP_WIDEN, a=X, c=W1, imm=bytes([0, 4])),
        E(Q.OP_COPY, a=C_MIN, c=ACC), E(Q.OP_RMAX, a=W0, c=ACC), E(Q.OP_RMAX, a=W1, c=ACC),
        E(Q.OP_SPLAT, a=ACC, c=ACC), E(Q.OP_MUL, a=ACC, b=C_M1, c=NEG), E(Q.OP_ADD, a=W0, b=NEG, c=Y0),
        E(Q.OP_ADD, a=W1, b=NEG, c=Y1), E(Q.OP_CLAMP, a=Y0, b=C_LO, c=Y0, p=C_HI),
        E(Q.OP_CLAMP, a=Y1, b=C_LO, c=Y1, p=C_HI), E(Q.OP_NARROW, a=Y0, c=OUT, imm=bytes([0, 0])),
        E(Q.OP_NARROW, a=Y1, c=OUT, imm=bytes([0, 4])), E(Q.OP_HALT, a=OUT, imm=bytes([8])),
    ]
    words = dict(enumerate(instrs))
    words.update(consts)
    xs = [5, -120, 17, 0, 90, -3, 89, 100]
    return Q.Machine(words, [bytes(v & 0xff for v in xs) + bytes(24)]), len(instrs)


def trap_machine():
    instrs = [E(Q.OP_WIDEN, a=R, c=R + 1, imm=bytes([0, 0])), E(Q.OP_RECIP, a=R + 1, c=R + 2, imm=bytes([8])),
              E(Q.OP_HALT, a=R + 2, imm=bytes([8]))]
    return Q.Machine(dict(enumerate(instrs)), [bytes([4, 2, 0, 1]) + bytes(28), bytes(32), b"\x09" * 32]), 3


def addrq_machine(valid=True):
    P = Q.encode_addrq_params(1073741824, 1518500250, 1859775393, -1, -2, -19, 20, 128, -5, -3, -128, 127)
    if not valid:
        P = P[:24] + b"\x01" + P[25:]
    instrs = [E(Q.OP_ADDRQ, a=R, b=R + 1, c=R + 2, p=50), E(Q.OP_HALT, a=R + 2, imm=bytes([32]))]
    words = dict(enumerate(instrs))
    words[50] = P
    rng = random.Random(5)
    A = bytes(rng.getrandbits(8) for _ in range(32))
    B = bytes(rng.getrandbits(8) for _ in range(32))
    return Q.Machine(words, [A, B]), 2


def mlp_machine():
    with open(V1_VECTORS) as f:
        mlp = json.load(f)["mlp"]
    words, _ = compile_mlp(mlp["layers"], len(mlp["input"]))
    return Q.Machine(words, pack_int8(mlp["input"], mlp["layers"][0]["zx"])), mlp["steps"]


def build_traces():
    traces = {}
    for name, (m, n) in (("rowmax", rowmax_machine()), ("trap", trap_machine()), ("addrq", addrq_machine()),
                         ("addrq_bad_p", addrq_machine(False)), ("mlp", mlp_machine())):
        states = m.trace(n + 2)
        for i in range(len(states) - 1):
            assert Q.verify_step(i, states[i], states[i + 1]), (name, i)
        traces[name] = (m, states)
    return traces


def build_positive(traces):
    pos = []
    for name, (_, states) in traces.items():
        for i in range(len(states) - 1):
            pos.append({"index": i, "x": hx(states[i]), "y": hx(states[i + 1]),
                        "why": "%s step %d (%s)" % (name, i, ["INIT", "RUNNING", "HALTED", "FAULT", "TRAP"][states[i][0]])})
    s = traces["rowmax"][1]
    pos.append({"index": 2 ** 32 - 1, "x": hx(s[1]), "y": hx(s[2]), "why": "rowmax step 1, index ignored"})
    x, y, _ = wrap_step()
    pos.append({"index": 0, "x": hx(x), "y": hx(y), "why": "COPY at pc 2^24 - 1: the successor is at pc 0 (a FAULT)"})
    return pos


def wrap_step():
    """A COPY in the last word of memory: its successor is classify(0, R'), where address 0 is empty (FAULT)."""
    m = Q.Memory({})
    m.write((1 << 24) - 1, E(Q.OP_COPY, a=5, c=6))
    m.write(5, bytes(range(32)))
    x = Q.classify(m, (1 << 24) - 1)
    r_before = m.root()
    m.write(6, bytes(range(32)))
    y = Q.classify(m, 0)
    assert y[0] == Q.STATUS_FAULT and Q.verify_step(0, x, y)
    return x, y, r_before


def build_negative(traces):
    neg = []

    def add(x, y, why):
        assert not Q.verify_step(0, x, y), why
        neg.append({"x": hx(x), "y": hx(y), "why": why})

    def hdr(s):
        return int.from_bytes(s[1:5], "big"), s[5:37]

    s = traces["rowmax"][1]
    x, y = s[10], s[11]  # CLAMP (uses p) -> next
    assert x[0] == Q.STATUS_RUNNING and Q.decode(x[37:69])["op"] == Q.OP_CLAMP
    px, rx = hdr(x)
    py, ry = hdr(y)
    add(x, Q.trap_state(px, rx), "TRAP at x's pc after a step that does not trap")
    add(x, Q.trap_state(py, ry), "TRAP at y's pc and root after a step that does not trap")
    add(x, x, "running stutter")
    add(x, s[12], "skipped step")
    for off, why in ((0, "status"), (5, "root"), (37 + 800 * 4, "p-slot word"), (37 + 800 * 4 + 32, "p-slot path"),
                     (37 + 800 * 3, "c-slot word")):
        t = bytearray(y)
        t[off] ^= 1
        add(x, bytes(t), "y with its %s byte flipped" % why)
        t = bytearray(x)
        t[off] ^= 1
        add(bytes(t), y, "x with its %s byte flipped" % why)
    add(x, y[:-1], "y truncated")
    add(x, y + b"\x00", "y extended")
    # Every slot's word and path, in both states; status bytes that are not RUNNING's (the Solidity mutation probe found
    # a verifier that skipped slot b's proof, or took status 5 for RUNNING, passed every earlier vector).
    for k, slot in enumerate(("pc", "a", "b", "c", "p")):
        for off, part in ((37 + 800 * k, "word"), (37 + 800 * k + 32 + 31, "path")):
            if (slot, part) in (("p", "word"), ("p", "path"), ("c", "word")):
                continue  # already above
            t = bytearray(y)
            t[off] ^= 1
            add(x, bytes(t), "y with its %s-slot %s flipped" % (slot, part))
            t = bytearray(x)
            t[off] ^= 1
            add(bytes(t), y, "x with its %s-slot %s flipped" % (slot, part))
    for st in (Q.STATUS_HALTED, Q.STATUS_FAULT, 5, 255):
        add(x, bytes([st]) + y[1:], "y, a RUNNING state, with status byte %d" % st)
        add(bytes([st]) + x[1:], y, "x, a RUNNING state, with status byte %d" % st)
    add(x, bytes([Q.STATUS_FAULT]) + y[1:837], "FAULT at a word that decodes")
    h = next(i for i, st in enumerate(s) if st[0] == Q.STATUS_HALTED)
    add(s[h - 1], bytes([Q.STATUS_RUNNING]) + s[h][1:], "RUNNING at a HALT word")
    # a successor at the right pc whose root is the one before the write
    m1 = rowmax_machine()[0]
    m1.step()
    assert m1.state() == s[1]
    add(s[1], Q.classify(m1.mem, 1), "y at the next pc with the root before the write")
    # INIT: only pc 0 and the same root
    add(s[0], Q.classify(m1.mem, 1), "INIT to the state at pc 1")
    add(bytes([Q.STATUS_INIT]) + (1).to_bytes(4, "big") + s[0][5:37], s[1], "INIT with pc 1")
    # the pc wrap: pc 2^24 is not a state, and the write still moves the root
    wx, wy, r_before = wrap_step()
    add(wx, bytes([Q.STATUS_FAULT]) + (1 << 24).to_bytes(4, "big") + wy[5:], "successor of pc 2^24 - 1 at pc 2^24")
    mw = Q.Memory({})
    mw.write((1 << 24) - 1, E(Q.OP_COPY, a=5, c=6))
    mw.write(5, bytes(range(32)))
    assert mw.root() == r_before
    add(wx, Q.classify(mw, 0), "successor at pc 0 with the root before the write")
    # the trap trace
    s = traces["trap"][1]
    x, T = s[2], s[3]
    assert T[0] == Q.STATUS_TRAP
    p, r = hdr(x)
    m = Q.Memory(traces["trap"][0].mem._words)
    add(x, Q.classify(m, p + 1), "a trapping step answered by the next instruction, nothing written")
    add(x, Q.trap_state(p + 1, r), "TRAP with the next pc")
    t = bytearray(T)
    t[5] ^= 1
    add(x, bytes(t), "TRAP with its root flipped")
    add(x, T + bytes(800), "TRAP padded to 837 bytes")
    add(x, bytes([Q.STATUS_FAULT]) + T[1:], "header-only FAULT")
    add(T, Q.trap_state(p + 1, r), "TRAP not absorbing: pc moves")
    add(T, bytes([Q.STATUS_HALTED]) + T[1:], "TRAP followed by a header-only HALTED")
    add(Q.trap_state(1 << 24, r), Q.trap_state(1 << 24, r), "TRAP with pc 2^24")
    # INIT never steps to TRAP
    s0 = s[0]
    add(s0, Q.trap_state(0, s0[5:37]), "INIT to TRAP")
    # the bad-P ADDRQ trace traps; the good one does not
    s = traces["addrq_bad_p"][1]
    assert s[2][0] == Q.STATUS_TRAP
    m = Q.Memory(traces["addrq_bad_p"][0].mem._words)
    add(s[1], Q.classify(m, 1), "ADDRQ with a reserved P byte set, answered as if it did not trap")
    g = traces["addrq"][1]
    p, r = hdr(g[1])
    add(g[1], Q.trap_state(p, r), "ADDRQ with a valid P answered by TRAP")
    return neg


def build_output(traces):
    rid = bytes(range(32))
    out = []
    for name, i, why in (("rowmax", -1, "HALTED"), ("trap", -1, "TRAP"), ("rowmax", 1, "RUNNING"),
                         ("rowmax", 0, "INIT")):
        st = traces[name][1][i]
        out.append({"request_id": hx(rid), "state": hx(st), "commitment": hx(Q.output_commitment_of(rid, st)),
                    "why": why})
    fault = Q.Machine({0: bytes([0x05]) + bytes(31)}, [bytes(32)]).trace(2)[-1]
    assert fault[0] == Q.STATUS_FAULT
    out.append({"request_id": hx(rid), "state": hx(fault), "commitment": hx(Q.output_commitment_of(rid, fault)),
                "why": "FAULT"})
    return out


def build_initial(traces):
    out = []
    for name, (m, states) in traces.items():
        for rid, pd in ((bytes(32), bytes(32)), (bytes([0xa5]) * 32, bytes([0x5a]) * 32)):
            st = Q.initial_state(rid, m.query_commitment, pd, m.model_root)
            assert st == states[0], name
            out.append({"request_id": hx(rid), "query_commitment": hx(m.query_commitment), "params_digest": hx(pd),
                        "model_root": hx(m.model_root), "state": hx(st), "why": name})
    return out


def build_all():
    with open(SPEC_PATH, "rb") as f:
        spec_sha = hashlib.sha256(f.read()).hexdigest()
    traces = build_traces()
    return {
        "spec_sha256": spec_sha,
        "spec_id": hx(Q.spec_id()),
        "decode": build_decode(),
        "exec": build_exec(),
        "initial": build_initial(traces),
        "positive": build_positive(traces),
        "negative": build_negative(traces),
        "output": build_output(traces),
    }


def columns(d):
    out = {"spec_sha256": d["spec_sha256"], "spec_id": d["spec_id"]}
    for sec in ("decode", "exec", "initial", "positive", "negative", "output"):
        rows = d[sec]
        keys = sorted({k for r in rows for k in r} - {"fields"})
        assert all(set(r) - {"fields"} == set(keys) for r in rows), sec
        out[sec] = {k: [r[k] for r in rows] for k in keys}
    return out


def summary(d):
    traps = sum(e["trap"] for e in d["exec"])
    return "%d decode, %d exec (%d trap), %d initial, %d positive, %d negative, %d output" % (
        len(d["decode"]), len(d["exec"]), traps, len(d["initial"]), len(d["positive"]), len(d["negative"]),
        len(d["output"]))


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args(argv)
    data = build_all()
    files = ((VECTORS_PATH, json.dumps(data, indent=1, sort_keys=True) + "\n"),
             (COLUMNS_PATH, json.dumps(columns(data), indent=1, sort_keys=True) + "\n"))
    if args.check:
        bad = []
        for path, text in files:
            with open(path, encoding="utf-8") as f:
                if f.read() != text:
                    bad.append(os.path.basename(path))
        if bad:
            print("FAILED:", ", ".join(bad))
            return 1
        print("qvm2-vectors.json and qvm2-vectors-columns.json: OK (%s)" % summary(data))
        return 0
    os.makedirs(os.path.dirname(VECTORS_PATH), exist_ok=True)
    for path, text in files:
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
    print("wrote %s and its columns file (%s)" % (VECTORS_PATH, summary(data)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
