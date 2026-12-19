# SPDX-License-Identifier: MIT
"""QVM v1 reference implementation (CIF v18).

The only normative source is ``QVM-SPEC.md``, sections 1-8: written against
revision 2 (sha256 886c3c31504530e8e26c15d47ddde0abc018596f604bd1cdda48eca7206efc6e);
revisions 3 (sha256 bca32191c1a71987fd2d1fe8656cee8ee6ab35723059f3e280fc462db3c8b6d0)
and 4 (sha256 8425248493233b3e179b7ffc0b2f67f340b4fb82d16be4b2f9348e471589f6ad)
change only the non-normative section 9.  Section 9 (MLP compilation) is not normative and lives in
``qvm_mlp.py``.

Only two names are imported from ``../ref/cif15.py``: Ethereum Keccak-256
(``keccak256``) and ``CifTypes.outputCommitment`` (``output_commitment``).
``../ref`` is put on ``sys.path`` here; ``cif15.py`` is not modified.

Every parser checks lengths before slicing.  ``well_formed``, ``verify_step``
and ``output_commitment_of`` never raise: malformed input yields ``False`` or
32 zero bytes.
"""

from __future__ import annotations

import bisect
import os
import sys

_REF_DIR = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                         "..", "ref"))
if _REF_DIR not in sys.path:
    sys.path.insert(0, _REF_DIR)

from cif15 import keccak256  # noqa: E402
from cif15 import output_commitment as _cif15_output_commitment  # noqa: E402

# Section 3: depth 24; the left height-23 subtree is the model image and the
# right one is the request region.
D = 24
ADDRESS_SPACE = 1 << D
REGION_SIZE = 1 << (D - 1)
REQUEST_BASE = REGION_SIZE

ZERO_WORD = b"\x00" * 32
ZERO32 = b"\x00" * 32

S32_MIN = -(1 << 31)
S32_MAX = (1 << 31) - 1

STATUS_INIT = 0x00
STATUS_RUNNING = 0x01
STATUS_HALTED = 0x02
STATUS_FAULT = 0x03

OP_HALT = 0x01
OP_COPY = 0x02
OP_DOT = 0x03
OP_REQUANT = 0x04

STATE_LEN_INIT = 37
STATE_LEN_NONINIT = 3237
STATE_LEN_FAULT = 837
SLOT_LEN = 800
PATH_LEN = D * 32


# --------------------------------------------------------------- section 1

def wrap32(x: int) -> int:
    """``((x + 2**31) mod 2**32) - 2**31`` (section 1)."""
    if not isinstance(x, int) or isinstance(x, bool):
        raise TypeError("wrap32 expects an integer")
    return ((x + (1 << 31)) % (1 << 32)) - (1 << 31)


def tdiv(x: int, y: int) -> int:
    """Quotient rounded toward zero; ``y > 0`` (section 1)."""
    if not isinstance(y, int) or isinstance(y, bool) or y <= 0:
        raise ValueError("tdiv divisor must be positive")
    q = abs(x) // y
    return q if x >= 0 else -q


def floordiv(x: int, y: int) -> int:
    """Quotient rounded toward minus infinity; ``y > 0`` (section 1)."""
    if not isinstance(y, int) or isinstance(y, bool) or y <= 0:
        raise ValueError("floordiv divisor must be positive")
    return x // y


def asr(x: int, e: int) -> int:
    """``floordiv(x, 2**e)`` (section 1)."""
    if not isinstance(e, int) or isinstance(e, bool) or e < 0:
        raise ValueError("asr exponent must be non-negative")
    return x >> e


def _check_s32(v: int, name: str) -> None:
    if not isinstance(v, int) or isinstance(v, bool) or not S32_MIN <= v <= S32_MAX:
        raise ValueError("%s must be an s32" % name)


# ------------------------------------------------------------- section 4.3

def srdhm(x: int, y: int) -> int:
    """gemmlowp ``SaturatingRoundingDoublingHighMul`` (section 4.3)."""
    _check_s32(x, "SRDHM x")
    _check_s32(y, "SRDHM y")
    if x == S32_MIN and y == S32_MIN:
        return S32_MAX
    p = x * y
    n = (1 << 30) if p >= 0 else 1 - (1 << 30)
    return tdiv(p + n, 1 << 31)


def rdbpot(x: int, e: int) -> int:
    """gemmlowp ``RoundingDivideByPOT`` (section 4.3)."""
    _check_s32(x, "RDBPOT x")
    if not isinstance(e, int) or isinstance(e, bool) or not 0 <= e <= 31:
        raise ValueError("RDBPOT exponent must be in [0, 31]")
    m = (1 << e) - 1
    r = x % (1 << e)  # Python's % is already in [0, 2**e)
    t = m // 2 + (1 if x < 0 else 0)
    return asr(x, e) + (1 if r > t else 0)


def mbqm(x: int, M: int, sh: int) -> int:
    """TensorFlow Lite ``MultiplyByQuantizedMultiplier``, double rounding."""
    _check_s32(x, "MBQM x")
    _check_s32(M, "MBQM M")
    if not isinstance(sh, int) or isinstance(sh, bool) or not -31 <= sh <= 30:
        raise ValueError("MBQM sh must be in [-31, 30]")
    l = max(sh, 0)
    r = max(-sh, 0)
    return rdbpot(srdhm(wrap32(x * (1 << l)), M), r)


# --------------------------------------------------------------- section 3

def leaf(word: bytes) -> bytes:
    """``keccak256(0x00 || w)``."""
    if not isinstance(word, (bytes, bytearray)) or len(word) != 32:
        raise ValueError("leaf: word must be 32 bytes")
    return keccak256(b"\x00" + bytes(word))


def node(left: bytes, right: bytes) -> bytes:
    """``keccak256(0x01 || l || r)``."""
    if not isinstance(left, (bytes, bytearray)) or len(left) != 32:
        raise ValueError("node: left must be 32 bytes")
    if not isinstance(right, (bytes, bytearray)) or len(right) != 32:
        raise ValueError("node: right must be 32 bytes")
    return keccak256(b"\x01" + bytes(left) + bytes(right))


Z = [leaf(ZERO_WORD)]
for _h in range(D):
    Z.append(node(Z[-1], Z[-1]))
del _h

assert len(Z) == D + 1


def root_of(addr: int, word: bytes, path: bytes) -> bytes:
    """``rootOf(A, w, s)`` of section 3."""
    if not isinstance(addr, int) or isinstance(addr, bool) or not 0 <= addr < ADDRESS_SPACE:
        raise ValueError("root_of: address out of range")
    if not isinstance(word, (bytes, bytearray)) or len(word) != 32:
        raise ValueError("root_of: word must be 32 bytes")
    if not isinstance(path, (bytes, bytearray)) or len(path) != PATH_LEN:
        raise ValueError("root_of: path must be 768 bytes")
    h = leaf(word)
    for i in range(D):
        s = bytes(path[32 * i:32 * (i + 1)])
        if (addr >> i) & 1:
            h = node(s, h)
        else:
            h = node(h, s)
    return h


class Memory:
    """Sparse committed memory with cached internal nodes.

    Only non-zero words are stored.  Reads, ``path`` and ``subtree_root`` may
    cache internal nodes; ``write`` updates exactly the 24 nodes on the
    written address's path and nothing else.
    """

    def __init__(self, words=None):
        self._words = {}
        self._nodes = {}
        if words:
            for addr, w in words.items():
                if not isinstance(addr, int) or isinstance(addr, bool) \
                        or not 0 <= addr < ADDRESS_SPACE:
                    raise ValueError("Memory: address out of range")
                if not isinstance(w, (bytes, bytearray)) or len(w) != 32:
                    raise ValueError("Memory: word must be 32 bytes")
                w = bytes(w)
                if w != ZERO_WORD:
                    self._words[addr] = w
        self._addrs = sorted(self._words)

    def _has_word(self, height: int, index: int) -> bool:
        lo = index << height
        hi = lo + (1 << height)
        j = bisect.bisect_left(self._addrs, lo)
        return j < len(self._addrs) and self._addrs[j] < hi

    def _calc(self, height: int, index: int, store: bool = True) -> bytes:
        if height == 0:
            return leaf(self.word(index))
        key = (height, index)
        cached = self._nodes.get(key)
        if cached is not None:
            return cached
        if not self._has_word(height, index):
            return Z[height]
        v = node(self._calc(height - 1, 2 * index, store=store),
                 self._calc(height - 1, 2 * index + 1, store=store))
        if store:
            self._nodes[key] = v
        return v

    def word(self, addr: int) -> bytes:
        if not isinstance(addr, int) or isinstance(addr, bool) \
                or not 0 <= addr < ADDRESS_SPACE:
            raise ValueError("word: address out of range")
        return self._words.get(addr, ZERO_WORD)

    def root(self) -> bytes:
        return self._calc(D, 0)

    def path(self, addr: int) -> bytes:
        if not isinstance(addr, int) or isinstance(addr, bool) \
                or not 0 <= addr < ADDRESS_SPACE:
            raise ValueError("path: address out of range")
        out = bytearray()
        for i in range(D):
            out += self._calc(i, (addr >> i) ^ 1)
        return bytes(out)

    def write(self, addr: int, word: bytes) -> None:
        """Replace the word at ``addr``; update only its 24 path nodes."""
        if not isinstance(addr, int) or isinstance(addr, bool) \
                or not 0 <= addr < ADDRESS_SPACE:
            raise ValueError("write: address out of range")
        if not isinstance(word, (bytes, bytearray)) or len(word) != 32:
            raise ValueError("write: word must be 32 bytes")
        word = bytes(word)
        # Siblings are read before the write (section 3); peek, do not cache.
        sibs = [self._calc(i, (addr >> i) ^ 1, store=False) for i in range(D)]
        for h in range(1, D + 1):
            self._nodes.pop((h, addr >> h), None)
        if word == ZERO_WORD:
            if addr in self._words:
                del self._words[addr]
                j = bisect.bisect_left(self._addrs, addr)
                del self._addrs[j]
        else:
            if addr not in self._words:
                bisect.insort(self._addrs, addr)
            self._words[addr] = word
        h = leaf(word)
        for i in range(D):
            if (addr >> i) & 1:
                h = node(sibs[i], h)
            else:
                h = node(h, sibs[i])
            self._nodes[(i + 1, addr >> (i + 1))] = h

    def subtree_root(self, height: int, index: int) -> bytes:
        if not isinstance(height, int) or isinstance(height, bool) \
                or not 0 <= height <= D:
            raise ValueError("subtree_root: height out of range")
        if not isinstance(index, int) or isinstance(index, bool) \
                or not 0 <= index < (1 << (D - height)):
            raise ValueError("subtree_root: index out of range")
        return self._calc(height, index)


# ------------------------------------------------------------- sections 4.1/4.2

def encode_instruction(op: int, a: int = 0, b: int = 0, c: int = 0,
                       imm: bytes = b"") -> bytes:
    """Pack one instruction word (section 4.1); used by compilers and tests."""
    if not isinstance(op, int) or not 0 <= op <= 0xff:
        raise ValueError("encode_instruction: op must be a u8")
    for name, v in (("a", a), ("b", b), ("c", c)):
        if not isinstance(v, int) or not 0 <= v <= 0xffffffff:
            raise ValueError("encode_instruction: %s must be a u32" % name)
    if not isinstance(imm, (bytes, bytearray)) or len(imm) > 19:
        raise ValueError("encode_instruction: imm must be at most 19 bytes")
    return (bytes([op]) + a.to_bytes(4, "big") + b.to_bytes(4, "big")
            + c.to_bytes(4, "big") + bytes(imm) + b"\x00" * (19 - len(imm)))


def decode(word: bytes):
    """Decode one instruction word; ``None`` when section 4.2 rejects it.

    Returns ``{"op", "a", "b", "c"}`` plus the opcode's named immediates:
    ``L`` (HALT), ``lane``/``xoff``/``woff`` (DOT), or
    ``blk``/``M``/``sh``/``zp``/``lo``/``hi`` (REQUANT).
    """
    if not isinstance(word, (bytes, bytearray)) or len(word) != 32:
        return None
    word = bytes(word)
    op = word[0]
    if op not in (OP_HALT, OP_COPY, OP_DOT, OP_REQUANT):
        return None
    a = int.from_bytes(word[1:5], "big")
    b = int.from_bytes(word[5:9], "big")
    c = int.from_bytes(word[9:13], "big")
    if op == OP_HALT:
        if a >= ADDRESS_SPACE or b != 0 or c != 0:
            return None
        L = word[13]
        if not 1 <= L <= 32:
            return None
        if any(word[14:32]):
            return None
        return {"op": op, "a": a, "b": 0, "c": 0, "L": L}
    if op == OP_COPY:
        if a >= ADDRESS_SPACE or b != 0 or c >= ADDRESS_SPACE:
            return None
        if any(word[13:32]):
            return None
        return {"op": op, "a": a, "b": 0, "c": c}
    if op == OP_DOT:
        if a >= ADDRESS_SPACE or b >= ADDRESS_SPACE or c >= ADDRESS_SPACE:
            return None
        lane = word[13]
        if lane > 7:
            return None
        xoff = int.from_bytes(word[14:16], "big", signed=True)
        woff = int.from_bytes(word[16:18], "big", signed=True)
        if any(word[18:32]):
            return None
        return {"op": op, "a": a, "b": b, "c": c,
                "lane": lane, "xoff": xoff, "woff": woff}
    # OP_REQUANT
    if a >= ADDRESS_SPACE or b != 0 or c >= ADDRESS_SPACE:
        return None
    blk = word[13]
    if blk > 3:
        return None
    M = int.from_bytes(word[14:18], "big", signed=True)
    sh = int.from_bytes(word[18:19], "big", signed=True)
    if not -31 <= sh <= 30:
        return None
    zp = int.from_bytes(word[19:21], "big", signed=True)
    lo = int.from_bytes(word[21:22], "big", signed=True)
    hi = int.from_bytes(word[22:23], "big", signed=True)
    if lo > hi:
        return None
    if any(word[23:32]):
        return None
    return {"op": op, "a": a, "b": 0, "c": c,
            "blk": blk, "M": M, "sh": sh, "zp": zp, "lo": lo, "hi": hi}


# ------------------------------------------------------------- section 4.4

def execute(dec: dict, A: bytes, B: bytes, C: bytes) -> bytes:
    """Return the destination word written by a non-HALT instruction.

    ``A``, ``B`` and ``C`` are the operand words read before the step
    (section 4.4).  HALT writes nothing; it is not passed here.
    """
    if not isinstance(dec, dict):
        raise ValueError("execute: dec must be a dict")
    for name, v in (("A", A), ("B", B), ("C", C)):
        if not isinstance(v, (bytes, bytearray)) or len(v) != 32:
            raise ValueError("execute: %s must be 32 bytes" % name)
    A, B, C = bytes(A), bytes(B), bytes(C)
    op = dec.get("op")
    if op == OP_COPY:
        return A
    if op == OP_DOT:
        lane = dec["lane"]
        xoff = dec["xoff"]
        woff = dec["woff"]
        S = 0
        for k in range(32):
            xk = A[k] - 256 if A[k] >= 128 else A[k]
            yk = B[k] - 256 if B[k] >= 128 else B[k]
            S += (xk + xoff) * (yk + woff)
        old = int.from_bytes(C[4 * lane:4 * lane + 4], "big", signed=True)
        new = wrap32(old + S)
        out = bytearray(C)
        out[4 * lane:4 * lane + 4] = new.to_bytes(4, "big", signed=True)
        return bytes(out)
    if op == OP_REQUANT:
        blk = dec["blk"]
        M = dec["M"]
        sh = dec["sh"]
        zp = dec["zp"]
        lo = dec["lo"]
        hi = dec["hi"]
        out = bytearray(C)
        for j in range(8):
            v = int.from_bytes(A[4 * j:4 * j + 4], "big", signed=True)
            q = mbqm(v, M, sh) + zp
            q = min(max(q, lo), hi)
            out[8 * blk + j] = q & 0xff
        return bytes(out)
    raise ValueError("execute: opcode %r writes nothing" % (op,))


# --------------------------------------------------------------- section 5

def _slot(x: bytes, j: int):
    start = 37 + SLOT_LEN * j
    return x[start:start + 32], x[start + 32:start + SLOT_LEN]


def _parse_state(x):
    """Parse and fully check a state (section 5.2); ``None`` when malformed."""
    try:
        if not isinstance(x, (bytes, bytearray)):
            return None
        x = bytes(x)
        if len(x) < 37:
            return None
        status = x[0]
        if status not in (STATUS_INIT, STATUS_RUNNING, STATUS_HALTED, STATUS_FAULT):
            return None
        pc = int.from_bytes(x[1:5], "big")
        if pc >= ADDRESS_SPACE:
            return None
        root = x[5:37]
        if status == STATUS_INIT:
            if len(x) != STATE_LEN_INIT or pc != 0:
                return None
            return {"status": status, "pc": pc, "root": root,
                    "dec": None, "slots": []}
        expected = STATE_LEN_FAULT if status == STATUS_FAULT else STATE_LEN_NONINIT
        if len(x) != expected:
            return None
        word, path = _slot(x, 0)
        if root_of(pc, word, path) != root:
            return None
        dec = decode(word)
        if status == STATUS_FAULT:
            if dec is not None:
                return None
            return {"status": status, "pc": pc, "root": root, "dec": None,
                    "slots": [{"addr": pc, "word": word, "path": path}]}
        if dec is None:
            return None
        if status == STATUS_HALTED and dec["op"] != OP_HALT:
            return None
        if status == STATUS_RUNNING and dec["op"] == OP_HALT:
            return None
        slots = [{"addr": pc, "word": word, "path": path}]
        for name in ("a", "b", "c"):
            addr = dec[name]
            w, p = _slot(x, len(slots))
            if root_of(addr, w, p) != root:
                return None
            slots.append({"addr": addr, "word": w, "path": p})
        return {"status": status, "pc": pc, "root": root, "dec": dec,
                "slots": slots}
    except Exception:
        return None


def well_formed(x) -> bool:
    """True exactly when ``x`` is a well-formed state (section 5.2)."""
    return _parse_state(x) is not None


def classify(mem: Memory, pc: int) -> bytes:
    """The unique well-formed non-INIT state at ``pc`` for ``mem`` (5.2)."""
    if not isinstance(mem, Memory):
        raise TypeError("classify: mem must be a Memory")
    if not isinstance(pc, int) or isinstance(pc, bool) or not 0 <= pc < ADDRESS_SPACE:
        raise ValueError("classify: pc out of range")
    root = mem.root()
    word = mem.word(pc)
    dec = decode(word)
    if dec is None:
        status = STATUS_FAULT
        addrs = (pc,)
    else:
        status = STATUS_HALTED if dec["op"] == OP_HALT else STATUS_RUNNING
        addrs = (pc, dec["a"], dec["b"], dec["c"])
    out = bytearray()
    out.append(status)
    out += pc.to_bytes(4, "big")
    out += root
    for addr in addrs:
        out += mem.word(addr)
        out += mem.path(addr)
    return bytes(out)


def halt_output(x):
    """First ``L`` bytes of ``A`` for a well-formed HALTED state, else None."""
    info = _parse_state(x)
    if info is None or info["status"] != STATUS_HALTED:
        return None
    dec = info["dec"]
    A = info["slots"][1]["word"]
    return A[:dec["L"]]


# --------------------------------------------------------------- section 7

def initial_state(request_id, query_commitment, params_digest, model_root) -> bytes:
    """``0x00 || 0x00000000 || node(modelRoot, queryCommitment)`` (37 bytes).

    ``request_id`` and ``params_digest`` are not used by QVM v1 and are
    accepted in any form; only the two roots are hashed.
    """
    if not isinstance(query_commitment, (bytes, bytearray)) or len(query_commitment) != 32:
        raise ValueError("initial_state: query_commitment must be 32 bytes")
    if not isinstance(model_root, (bytes, bytearray)) or len(model_root) != 32:
        raise ValueError("initial_state: model_root must be 32 bytes")
    return (bytes([STATUS_INIT]) + (0).to_bytes(4, "big")
            + node(bytes(model_root), bytes(query_commitment)))


def verify_step(index, x, y) -> bool:
    """Section 7 ``verifyStep``; memoryless, never raises.  ``index`` unused."""
    try:
        xi = _parse_state(x)
        yi = _parse_state(y)
        if xi is None or yi is None:
            return False
        if xi["status"] in (STATUS_HALTED, STATUS_FAULT):
            return bytes(x) == bytes(y)
        # Revision 2: an INIT y is never accepted as a successor.
        if yi["status"] == STATUS_INIT:
            return False
        if xi["status"] == STATUS_INIT:
            # T(INIT) = classify(0, root): pc 0, same root.
            return yi["pc"] == 0 and yi["root"] == xi["root"]
        dec = xi["dec"]
        A = xi["slots"][1]["word"]
        B = xi["slots"][2]["word"]
        C = xi["slots"][3]["word"]
        cprime = execute(dec, A, B, C)
        root2 = root_of(dec["c"], cprime, xi["slots"][3]["path"])
        pc2 = (xi["pc"] + 1) % ADDRESS_SPACE
        return yi["pc"] == pc2 and yi["root"] == root2
    except Exception:
        return False


def output_commitment_of(request_id, f) -> bytes:
    """Section 7 ``outputCommitmentOf``; 32 zero bytes unless HALTED."""
    try:
        if not isinstance(request_id, (bytes, bytearray)) or len(request_id) != 32:
            return ZERO32
        info = _parse_state(f)
        if info is None or info["status"] != STATUS_HALTED:
            return ZERO32
        dec = info["dec"]
        A = info["slots"][1]["word"]
        return _cif15_output_commitment(bytes(request_id), A[:dec["L"]])
    except Exception:
        return ZERO32


# --------------------------------------------------------------- section 3/6

def model_root(words) -> bytes:
    """Height-23 root of a model image held at addresses ``0..``."""
    if not isinstance(words, dict):
        raise ValueError("model_root: words must be a dict")
    clean = {}
    for addr, w in words.items():
        if not isinstance(addr, int) or isinstance(addr, bool) \
                or not 0 <= addr < REGION_SIZE:
            raise ValueError("model_root: model address out of range")
        clean[addr] = w
    return Memory(clean).subtree_root(D - 1, 0)


def query_commitment(input_words) -> bytes:
    """Height-23 root of the request region holding ``input_words`` at its start."""
    if not isinstance(input_words, (list, tuple)):
        raise ValueError("query_commitment: input_words must be a sequence")
    if len(input_words) > REGION_SIZE:
        raise ValueError("query_commitment: too many input words")
    words = {REQUEST_BASE + i: w for i, w in enumerate(input_words)}
    return Memory(words).subtree_root(D - 1, 1)


class Machine:
    """A QVM v1 machine over a model image and request input words.

    ``state()`` is INIT initially; ``step()`` applies T (section 6); ``trace(n)``
    returns the current state and its ``n`` successors.
    """

    def __init__(self, model_words: dict, input_words: list):
        if not isinstance(model_words, dict):
            raise ValueError("Machine: model_words must be a dict")
        for addr in model_words:
            if not isinstance(addr, int) or isinstance(addr, bool) \
                    or not 0 <= addr < REGION_SIZE:
                raise ValueError("Machine: model address out of range")
        if not isinstance(input_words, (list, tuple)):
            raise ValueError("Machine: input_words must be a sequence")
        if len(input_words) > REGION_SIZE:
            raise ValueError("Machine: too many input words")
        m = Memory(model_words)
        # Populate the model-side cache once; writes below then stay cheap.
        m.subtree_root(D - 1, 0)
        for i, w in enumerate(input_words):
            m.write(REQUEST_BASE + i, w)
        self.mem = m
        self._model_root = m.subtree_root(D - 1, 0)
        self._query_commitment = m.subtree_root(D - 1, 1)
        self.pc = 0
        self._state = initial_state(bytes(32), self._query_commitment,
                                    bytes(32), self._model_root)
        if self._state[5:37] != m.root():
            raise RuntimeError("Machine: initial root does not match memory")

    def state(self) -> bytes:
        return self._state

    def step(self) -> bytes:
        st = self._state
        if st[0] == STATUS_INIT:
            self.pc = 0
            self._state = classify(self.mem, 0)
            return self._state
        if st[0] == STATUS_RUNNING:
            info = _parse_state(st)
            if info is None:
                raise RuntimeError("Machine.step: current state is malformed")
            dec = info["dec"]
            A = info["slots"][1]["word"]
            B = info["slots"][2]["word"]
            C = info["slots"][3]["word"]
            self.mem.write(dec["c"], execute(dec, A, B, C))
            self.pc = (info["pc"] + 1) % ADDRESS_SPACE
            self._state = classify(self.mem, self.pc)
        return self._state

    def trace(self, n: int):
        if not isinstance(n, int) or isinstance(n, bool) or n < 0:
            raise ValueError("trace: n must be a non-negative integer")
        out = [self._state]
        for _ in range(n):
            out.append(self.step())
        return out
