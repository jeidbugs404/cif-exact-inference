# SPDX-License-Identifier: MIT
"""QVM v2 reference implementation: the specification author's (QVM-SPEC.md).

The normative source is ``QVM-SPEC.md`` sections 1-8.  Sections 3 (memory) and 4.3
(fixed-point primitives) are unchanged from v1, so their functions and the ``Memory`` class are
imported from v1's reference, ``../qvm/qvm.py``, which is not modified.  Everything that v2
changes (decoding, the opcodes, TRAP, the five-slot states, the transition and ``verifyStep``) is
written here.

This is the author's implementation, written alongside the specification.  The build plan's
second implementation must be written from the specification alone by someone else.

``well_formed``, ``verify_step`` and ``output_commitment_of`` never raise.
"""

from __future__ import annotations

import math
import os
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
_V1_QVM = os.path.normpath(os.path.join(_HERE, "..", "qvm"))
if _V1_QVM not in sys.path:
    sys.path.insert(0, _V1_QVM)

import qvm as v1  # noqa: E402  (v1's reference, from ../qvm)
from qvm import (D, ADDRESS_SPACE, REGION_SIZE, REQUEST_BASE, ZERO_WORD,  # noqa: E402
                 Memory, mbqm, model_root, node, query_commitment, root_of)
from cif15 import output_commitment as _cif15_output_commitment  # noqa: E402

SPEC_ID_TEXT = b"cif19/spec/qvm/v2"

S32_MIN, S32_MAX = -(1 << 31), (1 << 31) - 1
S64_MIN, S64_MAX = -(1 << 63), (1 << 63) - 1

STATUS_INIT, STATUS_RUNNING, STATUS_HALTED, STATUS_FAULT, STATUS_TRAP = 0, 1, 2, 3, 4
STATE_LEN = {STATUS_INIT: 37, STATUS_RUNNING: 4037, STATUS_HALTED: 4037,
             STATUS_FAULT: 837, STATUS_TRAP: 37}
MAX_STATE_BYTES = 4037
SLOT_LEN = 800

OP_HALT, OP_COPY, OP_DOT, OP_REQUANT = 0x01, 0x02, 0x03, 0x04
OP_WIDEN, OP_NARROW, OP_ADD, OP_MUL, OP_SHR, OP_SHLV, OP_CLAMP = 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16
OP_RMAX, OP_RSUM, OP_SPLAT, OP_ISQRT, OP_RECIP, OP_ADDRQ = 0x17, 0x18, 0x19, 0x1A, 0x1B, 0x1C

# Section 4.2: the address fields each opcode uses.
USES = {
    OP_HALT: "a", OP_COPY: "ac", OP_DOT: "abc", OP_REQUANT: "ac",
    OP_WIDEN: "ac", OP_NARROW: "ac", OP_ADD: "abc", OP_MUL: "abc", OP_SHR: "ac",
    OP_SHLV: "abc", OP_CLAMP: "abcp", OP_RMAX: "ac", OP_RSUM: "ac", OP_SPLAT: "ac",
    OP_ISQRT: "ac", OP_RECIP: "ac", OP_ADDRQ: "abcp",
}
NAMES = {OP_HALT: "HALT", OP_COPY: "COPY", OP_DOT: "DOT", OP_REQUANT: "REQUANT",
         OP_WIDEN: "WIDEN", OP_NARROW: "NARROW", OP_ADD: "ADD", OP_MUL: "MUL", OP_SHR: "SHR",
         OP_SHLV: "SHLV", OP_CLAMP: "CLAMP", OP_RMAX: "RMAX", OP_RSUM: "RSUM", OP_SPLAT: "SPLAT",
         OP_ISQRT: "ISQRT", OP_RECIP: "RECIP", OP_ADDRQ: "ADDRQ"}


class Trap(Exception):
    """Execution of a decoded instruction is undefined on its operands (section 4.4)."""


# ------------------------------------------------------------------ section 2

def i8(w: bytes, k: int) -> int:
    return w[k] - 256 if w[k] >= 128 else w[k]


def i32(w: bytes, j: int) -> int:
    return int.from_bytes(w[4 * j:4 * j + 4], "big", signed=True)


def i64(w: bytes, j: int) -> int:
    return int.from_bytes(w[8 * j:8 * j + 8], "big", signed=True)


def word64(lanes) -> bytes:
    lanes = list(lanes)
    if len(lanes) != 4:
        raise ValueError("word64: four lanes")
    return b"".join(int(v).to_bytes(8, "big", signed=True) for v in lanes)


def lanes64(w: bytes):
    return [i64(w, j) for j in range(4)]


# -------------------------------------------------------------- sections 4.1/4.2

def encode_instruction(op: int, a: int = 0, b: int = 0, c: int = 0, p: int = 0,
                       imm: bytes = b"") -> bytes:
    """Pack one instruction word (section 4.1); used by compilers and tests."""
    if not isinstance(op, int) or not 0 <= op <= 0xff:
        raise ValueError("encode_instruction: op must be a u8")
    for name, v in (("a", a), ("b", b), ("c", c), ("p", p)):
        if not isinstance(v, int) or not 0 <= v <= 0xffffffff:
            raise ValueError("encode_instruction: %s must be a u32" % name)
    if not isinstance(imm, (bytes, bytearray)) or len(imm) > 15:
        raise ValueError("encode_instruction: imm must be at most 15 bytes")
    return (bytes([op]) + a.to_bytes(4, "big") + b.to_bytes(4, "big") + c.to_bytes(4, "big")
            + bytes(imm) + b"\x00" * (15 - len(imm)) + p.to_bytes(4, "big"))


def decode(word):
    """Decode one instruction word; ``None`` when section 4.2 rejects it."""
    if not isinstance(word, (bytes, bytearray)) or len(word) != 32:
        return None
    word = bytes(word)
    op = word[0]
    if op not in USES:
        return None
    fields = {"a": int.from_bytes(word[1:5], "big"), "b": int.from_bytes(word[5:9], "big"),
              "c": int.from_bytes(word[9:13], "big"), "p": int.from_bytes(word[28:32], "big")}
    for name, v in fields.items():
        if name in USES[op]:
            if v >= ADDRESS_SPACE:
                return None
        elif v != 0:
            return None
    imm = word[13:28]
    dec = {"op": op, **fields}

    def reserved_from(n):
        return any(imm[n:])

    if op == OP_HALT:
        L = imm[0]
        if not 1 <= L <= 32 or reserved_from(1):
            return None
        dec["L"] = L
    elif op == OP_DOT:
        if imm[0] > 7 or reserved_from(5):
            return None
        dec.update(lane=imm[0], xoff=int.from_bytes(imm[1:3], "big", signed=True),
                   woff=int.from_bytes(imm[3:5], "big", signed=True))
    elif op == OP_REQUANT:
        sh = int.from_bytes(imm[5:6], "big", signed=True)
        lo = int.from_bytes(imm[8:9], "big", signed=True)
        hi = int.from_bytes(imm[9:10], "big", signed=True)
        if imm[0] > 3 or not -31 <= sh <= 30 or lo > hi or reserved_from(10):
            return None
        dec.update(blk=imm[0], M=int.from_bytes(imm[1:5], "big", signed=True), sh=sh,
                   zp=int.from_bytes(imm[6:8], "big", signed=True), lo=lo, hi=hi)
    elif op in (OP_WIDEN, OP_NARROW):
        v, st = imm[0], imm[1]
        if v > 1 or st % 4 or st > (28 if v == 0 else 4) or reserved_from(2):
            return None
        dec.update(v=v, st=st)
    elif op in (OP_SHR, OP_RECIP):
        if imm[0] > 63 or reserved_from(1):
            return None
        dec["k"] = imm[0]
    else:
        if reserved_from(0):
            return None
    return dec


# ------------------------------------------------------------- sections 4.4-4.6

def _s64(v):
    if not S64_MIN <= v <= S64_MAX:
        raise Trap("outside s64")
    return v


def addrq_params(P: bytes):
    """Parse an ADDRQ parameter word (section 4.6); ``Trap`` when it is not valid."""
    f = {
        "M1": int.from_bytes(P[0:4], "big", signed=True),
        "M2": int.from_bytes(P[4:8], "big", signed=True),
        "Mo": int.from_bytes(P[8:12], "big", signed=True),
        "sh1": int.from_bytes(P[12:13], "big", signed=True),
        "sh2": int.from_bytes(P[13:14], "big", signed=True),
        "sho": int.from_bytes(P[14:15], "big", signed=True),
        "ls": P[15],
        "o1": int.from_bytes(P[16:18], "big", signed=True),
        "o2": int.from_bytes(P[18:20], "big", signed=True),
        "oo": int.from_bytes(P[20:22], "big", signed=True),
        "lo": int.from_bytes(P[22:23], "big", signed=True),
        "hi": int.from_bytes(P[23:24], "big", signed=True),
    }
    if any(not -31 <= f[k] <= 0 for k in ("sh1", "sh2", "sho")) or f["ls"] > 30 \
            or f["lo"] > f["hi"] or any(P[24:32]):
        raise Trap("invalid ADDRQ parameter word")
    return f


def encode_addrq_params(M1, M2, Mo, sh1, sh2, sho, ls, o1, o2, oo, lo, hi) -> bytes:
    return (M1.to_bytes(4, "big", signed=True) + M2.to_bytes(4, "big", signed=True)
            + Mo.to_bytes(4, "big", signed=True) + sh1.to_bytes(1, "big", signed=True)
            + sh2.to_bytes(1, "big", signed=True) + sho.to_bytes(1, "big", signed=True)
            + bytes([ls]) + o1.to_bytes(2, "big", signed=True) + o2.to_bytes(2, "big", signed=True)
            + oo.to_bytes(2, "big", signed=True) + lo.to_bytes(1, "big", signed=True)
            + hi.to_bytes(1, "big", signed=True) + bytes(8))


def addrq_lane(a: int, b: int, f: dict) -> int:
    """One int8 lane of ADDRQ (section 4.5); ``Trap`` where the C++ would overflow."""
    u1 = (a + f["o1"]) * (1 << f["ls"])
    u2 = (b + f["o2"]) * (1 << f["ls"])
    if not (S32_MIN <= u1 <= S32_MAX and S32_MIN <= u2 <= S32_MAX):
        raise Trap("ADDRQ shifted input outside s32")
    t = mbqm(u1, f["M1"], f["sh1"]) + mbqm(u2, f["M2"], f["sh2"])
    if not S32_MIN <= t <= S32_MAX:
        raise Trap("ADDRQ sum outside s32")
    q = mbqm(t, f["Mo"], f["sho"]) + f["oo"]
    if not S32_MIN <= q <= S32_MAX:
        raise Trap("ADDRQ output offset sum outside s32")
    return min(max(q, f["lo"]), f["hi"])


def execute(dec: dict, A: bytes, B: bytes, C: bytes, P: bytes) -> bytes:
    """The word ``C'`` written by a non-HALT instruction; raises ``Trap`` (section 4.4)."""
    op = dec["op"]
    if op in (OP_COPY, OP_DOT, OP_REQUANT):
        return v1.execute(dec, A, B, C)
    x, y, c, p = lanes64(A), lanes64(B), lanes64(C), lanes64(P)
    if op == OP_WIDEN:
        st = dec["st"]
        return word64(i8(A, st + j) if dec["v"] == 0 else i32(A, st + j) for j in range(4))
    if op == OP_NARROW:
        st, out = dec["st"], bytearray(C)
        for j in range(4):
            if dec["v"] == 0:
                if not -128 <= x[j] <= 127:
                    raise Trap("NARROW to int8")
                out[st + j] = x[j] & 0xff
            else:
                if not S32_MIN <= x[j] <= S32_MAX:
                    raise Trap("NARROW to int32")
                out[4 * (st + j):4 * (st + j) + 4] = x[j].to_bytes(4, "big", signed=True)
        return bytes(out)
    if op == OP_ADD:
        return word64(_s64(x[j] + y[j]) for j in range(4))
    if op == OP_MUL:
        return word64(_s64(x[j] * y[j]) for j in range(4))
    if op == OP_SHR:
        return word64(x[j] >> dec["k"] for j in range(4))
    if op == OP_SHLV:
        if any(not 0 <= y[j] <= 62 for j in range(4)):
            raise Trap("SHLV count")
        return word64(_s64(x[j] * (1 << y[j])) for j in range(4))
    if op == OP_CLAMP:
        if any(y[j] > p[j] for j in range(4)):
            raise Trap("CLAMP bounds")
        return word64(min(max(x[j], y[j]), p[j]) for j in range(4))
    if op == OP_RMAX:
        return word64([max(c[0], *x)] + c[1:])
    if op == OP_RSUM:
        return word64([_s64(c[0] + sum(x))] + c[1:])
    if op == OP_SPLAT:
        return word64([x[0]] * 4)
    if op == OP_ISQRT:
        if any(v < 0 for v in x):
            raise Trap("ISQRT of a negative lane")
        return word64(math.isqrt(v) for v in x)
    if op == OP_RECIP:
        if any(v <= 0 for v in x):
            raise Trap("RECIP of a non-positive lane")
        return word64(_s64((1 << dec["k"]) // v) for v in x)
    if op == OP_ADDRQ:
        f = addrq_params(P)
        return bytes(addrq_lane(i8(A, k), i8(B, k), f) & 0xff for k in range(32))
    raise ValueError("execute: opcode %r writes nothing" % (op,))


def traps(dec: dict, A: bytes, B: bytes, C: bytes, P: bytes) -> bool:
    try:
        execute(dec, A, B, C, P)
        return False
    except Trap:
        return True


# ------------------------------------------------------------------ section 5

def _parse_state(x):
    """Parse and fully check a state (section 5.2); ``None`` when malformed."""
    try:
        if not isinstance(x, (bytes, bytearray)):
            return None
        x = bytes(x)
        if len(x) < 37:
            return None
        status, pc, root = x[0], int.from_bytes(x[1:5], "big"), x[5:37]
        if status not in STATE_LEN or pc >= ADDRESS_SPACE or len(x) != STATE_LEN[status]:
            return None
        if status == STATUS_INIT:
            return {"status": status, "pc": pc, "root": root} if pc == 0 else None
        if status == STATUS_TRAP:
            return {"status": status, "pc": pc, "root": root}
        word, path = x[37:69], x[69:837]
        if root_of(pc, word, path) != root:
            return None
        dec = decode(word)
        if status == STATUS_FAULT:
            return {"status": status, "pc": pc, "root": root} if dec is None else None
        if dec is None or (status == STATUS_HALTED) != (dec["op"] == OP_HALT):
            return None
        slots = {}
        for j, name in enumerate("abcp", start=1):
            s = 37 + SLOT_LEN * j
            w, pth = x[s:s + 32], x[s + 32:s + SLOT_LEN]
            if root_of(dec[name], w, pth) != root:
                return None
            slots[name] = (w, pth)
        return {"status": status, "pc": pc, "root": root, "dec": dec, "slots": slots}
    except Exception:
        return None


def well_formed(x) -> bool:
    return _parse_state(x) is not None


def classify(mem: Memory, pc: int) -> bytes:
    """The unique well-formed RUNNING, HALTED or FAULT state at ``pc`` (section 5.2)."""
    word = mem.word(pc)
    dec = decode(word)
    if dec is None:
        status, addrs = STATUS_FAULT, (pc,)
    else:
        status = STATUS_HALTED if dec["op"] == OP_HALT else STATUS_RUNNING
        addrs = (pc, dec["a"], dec["b"], dec["c"], dec["p"])
    out = bytearray([status]) + pc.to_bytes(4, "big") + mem.root()
    for addr in addrs:
        out += mem.word(addr) + mem.path(addr)
    return bytes(out)


def trap_state(pc: int, root: bytes) -> bytes:
    return bytes([STATUS_TRAP]) + pc.to_bytes(4, "big") + bytes(root)


def halt_output(x):
    info = _parse_state(x)
    if info is None or info["status"] != STATUS_HALTED:
        return None
    return info["slots"]["a"][0][:info["dec"]["L"]]


# ------------------------------------------------------------------ section 7

def spec_id() -> bytes:
    return v1.keccak256(SPEC_ID_TEXT)


initial_state = v1.initial_state


def verify_step(index, x, y) -> bool:
    """Section 7 ``verifyStep``; never raises; ``index`` unused."""
    try:
        xi, yi = _parse_state(x), _parse_state(y)
        if xi is None or yi is None:
            return False
        if xi["status"] in (STATUS_HALTED, STATUS_FAULT, STATUS_TRAP):
            return bytes(x) == bytes(y)
        if xi["status"] == STATUS_RUNNING:
            dec, s = xi["dec"], xi["slots"]
            try:
                cprime = execute(dec, s["a"][0], s["b"][0], s["c"][0], s["p"][0])
            except Trap:
                return bytes(y) == trap_state(xi["pc"], xi["root"])
            pc2 = (xi["pc"] + 1) % ADDRESS_SPACE
            root2 = root_of(dec["c"], cprime, s["c"][1])
        else:  # INIT: T(x) = classify(0, root)
            pc2, root2 = 0, xi["root"]
        if yi["status"] in (STATUS_INIT, STATUS_TRAP):
            return False
        return yi["pc"] == pc2 and yi["root"] == root2
    except Exception:
        return False


def output_commitment_of(request_id, f) -> bytes:
    try:
        if not isinstance(request_id, (bytes, bytearray)) or len(request_id) != 32:
            return ZERO_WORD
        out = halt_output(f)
        if out is None:
            return ZERO_WORD
        return _cif15_output_commitment(bytes(request_id), out)
    except Exception:
        return ZERO_WORD


class Machine:
    """A QVM v2 machine over a model image and request input words (section 6)."""

    def __init__(self, model_words: dict, input_words: list):
        for addr in model_words:
            if not isinstance(addr, int) or isinstance(addr, bool) or not 0 <= addr < REGION_SIZE:
                raise ValueError("Machine: model address out of range")
        m = Memory(model_words)
        m.subtree_root(D - 1, 0)
        for i, w in enumerate(input_words):
            m.write(REQUEST_BASE + i, w)
        self.mem = m
        self.model_root = m.subtree_root(D - 1, 0)
        self.query_commitment = m.subtree_root(D - 1, 1)
        self._state = initial_state(bytes(32), self.query_commitment, bytes(32), self.model_root)
        assert self._state[5:37] == m.root()

    def state(self) -> bytes:
        return self._state

    def step(self) -> bytes:
        st = self._state
        if st[0] == STATUS_INIT:
            self._state = classify(self.mem, 0)
        elif st[0] == STATUS_RUNNING:
            info = _parse_state(st)
            dec, s = info["dec"], info["slots"]
            try:
                cprime = execute(dec, s["a"][0], s["b"][0], s["c"][0], s["p"][0])
            except Trap:
                self._state = trap_state(info["pc"], info["root"])
                return self._state
            self.mem.write(dec["c"], cprime)
            self._state = classify(self.mem, (info["pc"] + 1) % ADDRESS_SPACE)
        return self._state

    def trace(self, n: int):
        out = [self._state]
        for _ in range(n):
            out.append(self.step())
        return out


__all__ = ["decode", "encode_instruction", "execute", "traps", "Trap", "Machine", "verify_step",
           "well_formed", "classify", "trap_state", "halt_output", "output_commitment_of",
           "initial_state", "spec_id", "model_root", "query_commitment", "word64", "lanes64",
           "i8", "i32", "i64", "addrq_params", "encode_addrq_params", "addrq_lane", "node"]
