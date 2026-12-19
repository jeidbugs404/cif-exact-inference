# CIF-QVM v2: an exact integer machine for transformer traces

Status: draft specification, revision 7 of the QVM specification and the third of v2 (2026-11-04), written for CIF v20.
Revision 7 changes wording only, from the independent native trace engine's report (`v20-design/S1-ENGINE-VERIFIED.md`,
finding F1). It changes no verdict, no state and no vector case:
- section 1 states the value of `D_OUTPUT`, which section 7 used without stating it;
- section 7's `outputCommitmentOf` refers to section 1 for `D_OUTPUT`; its formula is unchanged;
- section 12, question 4, no longer names revision 6 as the place for a rounding shift, and states that neither the
  prototype nor CIF v19's tiny trained transformer needed round-to-nearest in the 64-bit lanes.

Revision 6 (2026-11-03, CIF v19) was written from `QVM2-DESIGN.md` and the prototype in `qvm2-proto/`. It changed wording
only, from the review of the Solidity verifier (`review-sol/SOL-DISPOSITIONS.md`), and no verdict, state or vector case:
- section 4.4 names which DOT addition wraps;
- section 4.5 states SHLV's trap rule without a dead clause;
- section 7 allows equality of byte strings to be decided by keccak256, and says that "never reverts" is about byte
  strings.

Revision 5's reviews are in `review-rev5/REV5-DISPOSITIONS.md`, which lists what the reports changed. The arithmetic
review made ADDRQ trap on an output-offset overflow and refuse `ls = 31`; the decoding review made the v1 compatibility
premise, path uniqueness and the TRAP state's role explicit. Revisions 1 to 4 specify v1 (`v15-draft/qvm/QVM-SPEC.md`,
sha256 `8425248493233b3e179b7ffc0b2f67f340b4fb82d16be4b2f9348e471589f6ad`), which stays as published; v1's verifier is
unchanged by this document.

Normative text is in sections 1 to 8; sections 9 to 12 are not normative. This document is the only input an
implementation may use. Where two readings are possible, that is a defect of this document: report it and do not choose
silently.

**What changes from v1.** Thirteen opcodes over a third lane view of 4 signed 64-bit lanes (section 4.5); a fifth
operand, the parameter word, named by a new address field that v1 kept reserved (section 4.1); a fifth slot in RUNNING and
HALTED states (section 5); a new terminal status, TRAP, for an instruction that decodes but whose arithmetic is undefined
on its operands (sections 5 and 6). Every instruction word that v1 accepts is a v2 instruction word with the same effect,
so a v1 program and model image run unchanged; their traces differ, because a v2 state carries five slots.

## 0. Purpose

CIF v17's tier 3 decides disputes over an execution trace with a one-step verifier (`ITraceSpec`). QVM v1 made the
arithmetic of an int8 multilayer perceptron checkable step by step. v2 adds what a small transformer needs beyond that:
integer GELU, softmax and LayerNorm as written by I-BERT (Kim et al., 2021), built from short elementwise and
row-reduction steps over 64-bit lanes, two operations whose results are defined by an inequality (an integer square root
and a reciprocal), and TensorFlow Lite's int8 residual add.

The design rule of v1 holds: **a state is a short header plus the deterministic witness for its next instruction**, so each
state has exactly one encoding, and the verifier sees only two states of bounded size.

## 1. Notation and integers

- Bytes are numbered from 0. `x[i..j)` is bytes `i` to `j-1`. `||` is concatenation. All multi-byte integers are
  **big-endian**.
- `u8`, `u32`, `u64`: unsigned. `s8`, `s16`, `s32`, `s64`: two's complement, of 1, 2, 4 and 8 bytes.
- `S32 = [-2^31, 2^31)` and `S64 = [-2^63, 2^63)` are the ranges of `s32` and `s64`.
- Arithmetic in this document is on unbounded mathematical integers unless a function says otherwise.
- `wrap32(x) = ((x + 2^31) mod 2^32) - 2^31`, where `mod` returns a value in `[0, 2^32)`. It maps any integer to the
  `s32` with the same low 32 bits.
- `tdiv(x, y)` for `y > 0`: the quotient `x / y` rounded toward zero.
- `floordiv(x, y)` for `y > 0`: the quotient rounded toward minus infinity. `asr(x, e) = floordiv(x, 2^e)`.
- `x mod 2^e` is always in `[0, 2^e)`.
- `isqrt(x)` for `x >= 0`: the integer `r` with `r >= 0` and `r^2 <= x < (r + 1)^2`. Exactly one such `r` exists.
- `keccak256` is the Ethereum Keccak-256 (not FIPS SHA3-256).
- `D_OUTPUT = keccak256("cif15/output")`: the Keccak-256 of the 12 ASCII bytes `cif15/output`, the same domain tag as
  `CifTypes.D_OUTPUT`. Section 7 uses it.

## 2. Words and lanes

A **word** is 32 bytes. Three views of a word `w` are used:

- **int8 lanes** (`s8x32`): `i8(w, k) = s8(w[k])` for `k` in `[0, 32)`.
- **int32 lanes** (`s32x8`): `i32(w, j) = s32(w[4j .. 4j+4))` for `j` in `[0, 8)`.
- **int64 lanes** (`s64x4`): `i64(w, j) = s64(w[8j .. 8j+8))` for `j` in `[0, 4)`.

Writing a value `v` into lane `j` of a view sets that lane's bytes to the two's complement encoding of `v` (1, 4 or 8
bytes) and leaves every other byte unchanged; `v` is always in the lane's range when this document writes it.
`word64(v0, v1, v2, v3)` is the word whose int64 lanes are `v0` to `v3`.

## 3. Memory and its commitment

Unchanged from v1:

- Depth `D = 24`. Memory is `2^24` words, at **addresses** `0 .. 2^24 - 1`.
- `leaf(w) = keccak256(0x00 || w)` (33 bytes hashed).
- `node(l, r) = keccak256(0x01 || l || r)` (65 bytes hashed).
- The tree has the leaves at height 0 and the root at height 24. The node at height `h + 1` above an aligned block is
  `node(left, right)` of the two height-`h` nodes below it. The leaf for address `A` is at position `A` of height 0.
- **Empty subtrees**: `Z[0] = leaf(0^32)` (the leaf of an all-zero word), `Z[h+1] = node(Z[h], Z[h])`. The root of
  all-zero memory is `Z[24]`.
- A **Merkle path** for address `A` is the list of 24 sibling hashes `s[0], …, s[23]`, where `s[0]` is the sibling of the
  leaf and `s[23]` is the sibling of the height-23 node directly below the root. It is encoded as their concatenation, 768
  bytes, `s[0]` first.
- **Path check** `rootOf(A, w, s)`: `h := leaf(w)`; for `i = 0 .. 23`: if bit `i` of `A` (bit 0 = least significant) is 0
  then `h := node(h, s[i])` else `h := node(s[i], h)`. Return `h`. A path is **valid** for root `R` when
  `rootOf(A, w, s) = R`.
- **Write** `write(A, w', s)`: the root of the memory after replacing the word at `A` by `w'`, computed as
  `rootOf(A, w', s)` with the path `s` of `A` taken *before* the write.
- **Regions.** The left height-23 subtree (addresses `0 .. 2^23 - 1`) is the **model image**; the right one (addresses
  `2^23 .. 2^24 - 1`) is the **request region**. The root of the initial memory is `node(modelRoot, queryCommitment)`
  (section 7): `modelRoot` is the height-23 root of the model image, and `queryCommitment` the height-23 root of the
  request region, which holds the request's input words from its first address onward, then zeros. The request region of
  a request with no input has root `Z[23]`.

## 4. Instructions

### 4.1 Encoding

An instruction is one word `I`:

| Bytes | Field | Meaning |
|---|---|---|
| `I[0]` | `op` | opcode |
| `I[1..5)` | `a` | `u32` address (first source) |
| `I[5..9)` | `b` | `u32` address (second source) |
| `I[9..13)` | `c` | `u32` address (destination) |
| `I[13..28)` | `imm[0..15)` | immediates; `imm[k] = I[13 + k]` |
| `I[28..32)` | `p` | `u32` address (parameter word) |

In v1, `I[28..32)` were the immediate bytes `imm[15..19)`, reserved for every opcode.

### 4.2 Validity (decoding)

`decode(I)` either fails or returns `(op, a, b, c, p, imm)`. It fails unless **all** of the following hold:

1. `op` is one of the seventeen opcodes in the table below. Every other value, including `0x00`, fails.
2. Each address field the opcode **uses** is less than `2^24` (its first byte is `0x00`). Each address field the opcode
   does **not** use is exactly zero (all four bytes `0x00`).
3. The immediates satisfy the opcode's rule in the table below, and every immediate byte its row does not name is
   *reserved* and is `0x00`.

| Opcode | Name | Uses | Immediates (all bytes not named are reserved) |
|---|---|---|---|
| `0x01` | HALT | `a` | `L = u8(imm[0])` with `1 <= L <= 32` |
| `0x02` | COPY | `a, c` | none |
| `0x03` | DOT | `a, b, c` | `lane = u8(imm[0])` with `lane <= 7`; `xoff = s16(imm[1..3))`; `woff = s16(imm[3..5))` |
| `0x04` | REQUANT | `a, c` | `blk = u8(imm[0])` with `blk <= 3`; `M = s32(imm[1..5))`; `sh = s8(imm[5])` with `-31 <= sh <= 30`; `zp = s16(imm[6..8))`; `lo = s8(imm[8])`; `hi = s8(imm[9])` with `lo <= hi` |
| `0x10` | WIDEN | `a, c` | `v = u8(imm[0])` with `v <= 1`; `st = u8(imm[1])`, a multiple of 4, with `st <= 28` if `v = 0` and `st <= 4` if `v = 1` |
| `0x11` | NARROW | `a, c` | `v` and `st` as for WIDEN |
| `0x12` | ADD | `a, b, c` | none |
| `0x13` | MUL | `a, b, c` | none |
| `0x14` | SHR | `a, c` | `k = u8(imm[0])` with `k <= 63` |
| `0x15` | SHLV | `a, b, c` | none |
| `0x16` | CLAMP | `a, b, c, p` | none |
| `0x17` | RMAX | `a, c` | none |
| `0x18` | RSUM | `a, c` | none |
| `0x19` | SPLAT | `a, c` | none |
| `0x1A` | ISQRT | `a, c` | none |
| `0x1B` | RECIP | `a, c` | `k = u8(imm[0])` with `k <= 63` |
| `0x1C` | ADDRQ | `a, b, c, p` | none |

`v` names a narrow view: `0` is `s8x32`, `1` is `s32x8`. `st` is a lane index in that view: the first of the four lanes
that WIDEN reads and NARROW writes (section 4.5).

A row of 32-bit lanes that WIDEN consumes has a width that is a multiple of 8: WIDEN moves whole `s32x8` words, and no
opcode masks the lanes of a partial one.

**Compatibility with v1.** For opcodes `0x01` to `0x04`, rules 2 and 3 accept exactly the words v1's decoding accepts,
with the same fields: v1 required `imm[15..19)`, now `p`, to be zero for all four, and none of them uses `p`. Their
rows above are v1's (section 4.2 of `v15-draft/qvm/QVM-SPEC.md`): v1 named the same immediate bytes with the same rules
(HALT `imm[0]`, COPY none, DOT `imm[0..5)`, REQUANT `imm[0..10)`) and reserved every other one up to `imm[19)`.

### 4.3 Fixed-point primitives

Unchanged from v1. These follow gemmlowp's `SaturatingRoundingDoublingHighMul` and `RoundingDivideByPOT` and TensorFlow
Lite's `MultiplyByQuantizedMultiplier` (the double-rounding reference, not the `TFLITE_SINGLE_ROUNDING` variant). Where the
C++ code has undefined behaviour (signed overflow), this specification defines the result, as stated.

- `SRDHM(x, y)` for `s32` `x, y`: if `x = y = -2^31` return `2^31 - 1`. Otherwise let `p = x * y` and
  `n = 2^30` if `p >= 0`, else `n = 1 - 2^30`; return `tdiv(p + n, 2^31)`.
- `RDBPOT(x, e)` for `s32` `x` and `0 <= e <= 31`: let `m = 2^e - 1`, `r = x mod 2^e`, `t = floordiv(m, 2) + (1 if x < 0
  else 0)`; return `asr(x, e) + (1 if r > t else 0)`.
- `MBQM(x, M, sh)` for `s32` `x, M` and `-31 <= sh <= 30`: let `l = max(sh, 0)` and `r = max(-sh, 0)`; return
  `RDBPOT(SRDHM(wrap32(x * 2^l), M), r)`.

Each returns a value in `S32`.

### 4.4 Execution and TRAP

An instruction executes against four operand words read from memory **before** the step: `A` (the word at `a`), `B` (at
`b`), `C` (at `c`) and `P` (at `p`). For an address field that the opcode does not use, the field is 0 and the operand is
the word at address 0, which is read and proven but not used. Aliased addresses are allowed; all reads precede the write.

Executing a non-HALT instruction either **traps** or produces a word `C'`, written at address `c`. It traps when a
condition marked **TRAP** below holds for any lane; a trapping step writes nothing (section 6). No arithmetic wraps
except where v1 defined it to (`DOT`'s addition of `S` to the accumulator lane, and `MBQM`'s left shift). Opcodes
`0x01` to `0x04` never trap.

### 4.5 Semantics

v1's four, unchanged:

- **COPY**: `C' = A`.
- **DOT**: `S = sum over k in [0, 32) of (i8(A, k) + xoff) * (i8(B, k) + woff)`, computed exactly. `C'` is `C` with int32
  lane `lane` set to `wrap32(i32(C, lane) + S)`.
- **REQUANT**: for each `j` in `[0, 8)`: `q_j = MBQM(i32(A, j), M, sh) + zp`, computed exactly, then
  `q_j := min(max(q_j, lo), hi)`. `C'` is `C` with byte `8 * blk + j` set to `q_j` for each `j`.
- **HALT** writes nothing; it ends the run (section 6). Its output is the first `L` bytes of `A`.

The v2 opcodes. Their immediates (`v`, `st`, `k`) are the fields decoding returns, so they are within the ranges section
4.2 checks; in particular the four lanes `st` to `st + 3` exist in view `v`. In this list `x_j = i64(A, j)`,
`y_j = i64(B, j)`, `c_j = i64(C, j)` and `p_j = i64(P, j)` for `j` in `[0, 4)`; "`C' = (e_j)`" means
`C' = word64(e_0, e_1, e_2, e_3)`, which replaces all 32 bytes.

- **WIDEN**: `C' = (u_j)` with `u_j = i8(A, st + j)` if `v = 0` and `u_j = i32(A, st + j)` if `v = 1`. It never traps.
- **NARROW**: `C'` is `C` with lane `st + j` of view `v` set to `x_j`, for each `j` in `[0, 4)`. The source is always
  `A`'s int64 lanes 0 to 3, whatever `st` is. **TRAP** if some `x_j` is outside `[-128, 127]` (`v = 0`) or outside
  `S32` (`v = 1`).
- **ADD**: `C' = (x_j + y_j)`. **TRAP** if some `x_j + y_j` is outside `S64`.
- **MUL**: `C' = (x_j * y_j)`. **TRAP** if some `x_j * y_j` is outside `S64`.
- **SHR**: `C' = (asr(x_j, k))`. It never traps. (It rounds toward minus infinity: `asr(-5, 1) = -3`.)
- **SHLV**: `C' = (x_j * 2^(y_j))`. **TRAP** if some `y_j` is outside `[0, 62]`; otherwise **TRAP** if some
  `x_j * 2^(y_j)` is outside `S64`.
- **CLAMP**: `C' = (min(max(x_j, y_j), p_j))`: the lower bound is `B`'s lane, the upper bound `P`'s. **TRAP** if some
  `y_j > p_j`.
- **RMAX**: `C'` is `C` with int64 lane 0 set to `max(c_0, x_0, x_1, x_2, x_3)`; lanes 1 to 3 keep `C`'s. It never traps.
- **RSUM**: `C'` is `C` with int64 lane 0 set to `t = c_0 + x_0 + x_1 + x_2 + x_3`, computed exactly; lanes 1 to 3 keep
  `C`'s. **TRAP** if `t` is outside `S64`. (Only the total is checked, not partial sums.)
- **SPLAT**: `C' = (x_0)`, four copies of `A`'s lane 0. It never traps.
- **ISQRT**: `C' = (isqrt(x_j))`. **TRAP** if some `x_j < 0`.
- **RECIP**: `C' = (q_j)` with `q_j = floordiv(2^k, x_j)`, for `x_j > 0` the integer with
  `q_j * x_j <= 2^k < (q_j + 1) * x_j`.
  **TRAP** if some `x_j <= 0`, or some `q_j >= 2^63` (which happens only for `k = 63` and `x_j = 1`).
- **ADDRQ**: TensorFlow Lite's int8 elementwise add (section 11), on all 32 int8 lanes of `A` and `B`, with its parameters
  in `P` (section 4.6). For each `k` in `[0, 32)`:
  1. `u1 = (i8(A, k) + o1) * 2^ls` and `u2 = (i8(B, k) + o2) * 2^ls`. **TRAP** if either is outside `S32`.
  2. `s1 = MBQM(u1, M1, sh1)`, `s2 = MBQM(u2, M2, sh2)` and `t = s1 + s2`. **TRAP** if `t` is outside `S32`.
  3. `q_k = MBQM(t, Mo, sho) + oo`. **TRAP** if `q_k` is outside `S32`. Then `q_k := min(max(q_k, lo), hi)`.

  `C'` is the word whose int8 lane `k` is `q_k`, for every `k` in `[0, 32)`; it replaces all 32 bytes. It also
  **TRAPs** if `P` is not a valid ADDRQ parameter word (section 4.6), whatever `A` and `B` hold.

### 4.6 The ADDRQ parameter word

`P` is a word of memory, not part of the instruction, so an invalid `P` traps instead of failing to decode.

| Bytes of `P` | Field | Rule |
|---|---|---|
| `[0..4)` | `M1`, `s32` | |
| `[4..8)` | `M2`, `s32` | |
| `[8..12)` | `Mo`, `s32` | |
| `[12]` | `sh1`, `s8` | `-31 <= sh1 <= 0` |
| `[13]` | `sh2`, `s8` | `-31 <= sh2 <= 0` |
| `[14]` | `sho`, `s8` | `-31 <= sho <= 0` |
| `[15]` | `ls`, `u8` | `ls <= 30` |
| `[16..18)` | `o1`, `s16` | |
| `[18..20)` | `o2`, `s16` | |
| `[20..22)` | `oo`, `s16` | |
| `[22]` | `lo`, `s8` | |
| `[23]` | `hi`, `s8` | `lo <= hi` |
| `[24..32)` | reserved | all `0x00` |

`P` is **valid** when every rule holds. The shifts are at most 0 because TensorFlow Lite's add calls
`MultiplyByQuantizedMultiplierSmallerThanOneExp`, which is `MBQM` restricted to `sh <= 0` (section 11). `lo` and `hi`
are TensorFlow Lite's activation bounds; `o1`, `o2` and `oo` are its input and output offsets. `ls` is at most 30
because the C++ computes `1 << left_shift` in a 32-bit `int`, which overflows at 31.

## 5. States

### 5.1 Encoding

A state is a byte string. Its first 37 bytes are the **header**:

| Bytes | Field |
|---|---|
| `[0]` | `status`: `0x00` INIT, `0x01` RUNNING, `0x02` HALTED, `0x03` FAULT, `0x04` TRAP |
| `[1..5)` | `pc`, `u32`, less than `2^24` |
| `[5..37)` | `root`, the memory root |

A **slot** for address `A` is `word || path`, 800 bytes: the word at `A` and its 768-byte Merkle path. After the header:

| Status | Rest of the state | Total length |
|---|---|---|
| INIT | nothing | 37 |
| RUNNING | `slot(pc) || slot(a) || slot(b) || slot(c) || slot(p)` | 4037 |
| HALTED | `slot(pc) || slot(a) || slot(b) || slot(c) || slot(p)` | 4037 |
| FAULT | `slot(pc)` | 837 |
| TRAP | nothing | 37 |

Here `a, b, c, p` are the address fields of the instruction in `slot(pc)`. FAULT means the word at `pc` is not an
instruction; TRAP means the instruction at `pc` decoded but its execution trapped (section 6).

### 5.2 Well-formedness

A byte string `x` is a **well-formed** state when all of the following hold:

1. Its length is at least 37, `status` is one of the five values, and `pc < 2^24`.
2. Its length is exactly the one the table gives for its status.
3. INIT: `pc = 0`.
4. RUNNING, HALTED, FAULT: the path in `slot(pc)` is valid for `root` at address `pc`. Let `I` be that slot's word.
   - FAULT: `decode(I)` fails.
   - RUNNING: `decode(I)` succeeds and `op` is not HALT.
   - HALTED: `decode(I)` succeeds and `op` is HALT.
5. RUNNING, HALTED: the paths in `slot(a)`, `slot(b)`, `slot(c)` and `slot(p)` are valid for `root` at the addresses `a`,
   `b`, `c` and `p` decoded from `I`.

A TRAP state has no further condition: any `pc < 2^24` and any root. It carries no evidence of its own: section 7
accepts a TRAP state only as the successor of a RUNNING state whose own execution traps, at that state's pc and root,
or of the same TRAP state.

**Uniqueness.** For a given `(pc, root)` there is at most one well-formed state whose status is RUNNING, HALTED or FAULT:
the words and paths are fixed by the root unless keccak256 has a collision (a path is exactly 24 sibling hashes, section
3, so two different words or paths for one address under one root give a collision), and they fix the status. That
state is written `classify(pc, root)`. The INIT state (with `pc = 0`) and the TRAP state with the same `(pc, root)` are different byte
strings, so a check on `(pc, root)` alone must also exclude INIT and TRAP.

## 6. Transition

The successor `T(x)` of a well-formed state `x`:

- INIT with root `R`: `T(x) = classify(0, R)`.
- RUNNING with `pc`, root `R` and decoded `(op, a, b, c, p, imm)`: execute the instruction (section 4.4) on the slot words
  `A`, `B`, `C`, `P`.
  - If it traps: `T(x) = 0x04 || pc || R`, the TRAP state at the same `pc` and root (37 bytes).
  - Otherwise let `R' = write(c, C', path of slot(c))`; then `T(x) = classify((pc + 1) mod 2^24, R')`.
- HALTED, FAULT or TRAP: `T(x) = x`.

A **trace** of `n` steps is the sequence of states `x_0, …, x_n` with `x_0` the initial state (section 7) and
`x_{i+1} = T(x_i)`. The machine has no branches; HALTED, FAULT and TRAP repeat forever.

## 7. The trace-specification functions (`ITraceSpec`)

- `specId() = keccak256("cif19/spec/qvm/v2")` (the 17 ASCII bytes, no terminator).
- `maxStateBytes() = 4037`.
- `initialState(requestId, queryCommitment, paramsDigest, modelRoot) = 0x00 || 0x00000000 || node(modelRoot,
  queryCommitment)` (37 bytes). `requestId` and `paramsDigest` are not used.
- `verifyStep(index, x, y)` returns true exactly when `x` and `y` are both well-formed and:
  - if `x` is HALTED, FAULT or TRAP: `y = x`, byte for byte;
  - if `x` is RUNNING and its instruction traps on its slot words: `y = 0x04 || x.pc || x.root`, byte for byte;
  - otherwise: `y` is neither INIT nor TRAP, and `y.pc` and `y.root` equal the `pc` and root of `T(x)` (section 6). By
    uniqueness this is the same as `y = T(x)`.

  `index` is not used. It returns false, never reverts, for any byte strings `x` and `y`. An implementation may decide
  that two byte strings are equal by comparing their lengths and their keccak256 hashes. The two tests differ only on
  a keccak256 collision, which the uniqueness argument of section 5 already excludes.
- `outputCommitmentOf(requestId, f)`: if `f` is well-formed and HALTED, with HALT immediate `L` and `A` the word in
  `slot(a)`, return `keccak256(abi.encode(D_OUTPUT, requestId, keccak256(A[0..L))))`, which is
  `CifTypes.outputCommitment(requestId, A[0..L))` with `D_OUTPUT` as in section 1. Otherwise (including TRAP) return
  `0x00…00` (32 zero bytes). It never reverts.

## 8. Conformance vectors (derived by hand from sections 1, 2, 4.3, 4.5 and 4.6)

Every implementation must reproduce these exactly, in addition to v1's section 8 (`SRDHM`, `RDBPOT`, `MBQM` and `DOT`,
unchanged). They were computed from the definitions above, not from any program. `T` means the step traps. A vector
stated for one lane (the lane table and the ADDRQ paragraph) holds as a whole instruction with its operands in every lane:
each lane of `C'` is then the stated result, or the step traps.

**Lanes.** A word whose bytes `[0..8)` are `ff ff ff ff ff ff ff fe` and `[8..16)` are `00 00 00 00 00 00 01 00` has
`i64` lanes 0 and 1 equal to `-2` and `256`, and `i32` lanes 0 to 3 equal to `-1`, `-2`, `0` and `256`.

**WIDEN.** `A` with bytes 4 to 7 equal to `80 7f ff 00`: `v = 0, st = 4` gives `(-128, 127, -1, 0)`. `A` with int32 lanes
4 to 7 equal to `-2^31, 2^31 - 1, -1, 5`: `v = 1, st = 4` gives `(-2^31, 2^31 - 1, -1, 5)`.

**NARROW.** `x = (5, -1, 0, 1)`, `v = 0, st = 28`: `C'` is `C` with bytes 28 to 31 set to `05 ff 00 01`. `x = (127, -128,
128, 0)`, `v = 0`: T (lane 2). `x = (2^31 - 1, -2^31, 0, 0)`, `v = 1`: no trap. `x = (2^31, 0, 0, 0)`, `v = 1`: T.
`x = (-129, 0, 0, 0)`, `v = 0`: T. `x = (-2^31 - 1, 0, 0, 0)`, `v = 1`: T.
`x = (1, -2, 3, -4)`, `v = 1, st = 4`: `C'` is `C` with bytes 16 to 31 set to `00000001 fffffffe 00000003 fffffffc`
(int32 lanes 4 to 7; bytes 0 to 15 keep `C`'s).

| Opcode | Lane operands | Lane result | Note |
|---|---|---|---|
| ADD | `3, -5` | `-2` | |
| ADD | `2^63 - 1, 1` | T | |
| ADD | `-2^63, -1` | T | |
| MUL | `-3, 5` | `-15` | |
| MUL | `2^32, -2^31` | `-2^63` | the most negative `s64` is in range |
| MUL | `2^32, 2^31` | T | |
| MUL | `2^32, 2^31 - 1` | `2^63 - 2^32` | |
| MUL | `-2^63, -1` | T | `2^63` is out of range |
| SHR | `-5`, `k = 1` | `-3` | floors; truncation would give -2 |
| SHR | `5`, `k = 1` | `2` | |
| SHR | `-1`, `k = 63` | `-1` | |
| SHR | `2^63 - 1`, `k = 63` | `0` | |
| SHR | `-7`, `k = 0` | `-7` | |
| SHLV | `1, 62` | `2^62` | |
| SHLV | `-2, 62` | `-2^63` | |
| SHLV | `2, 62` | T | `2^63` is out of range |
| SHLV | `1, 63` | T | count out of range |
| SHLV | `0, 63` | T | count out of range, even for 0 |
| SHLV | `0, -1` | T | count out of range, even for 0 |
| SHLV | `0, 62` | `0` | |
| SHLV | `-1, 62` | `-2^62` | |
| SHLV | `-2^63, 1` | T | `-2^64` is out of range |
| CLAMP | `x = 5, lo = 0, hi = 1` | `1` | |
| CLAMP | `x = -7, lo = -3, hi = 3` | `-3` | |
| CLAMP | `x = 0, lo = 2, hi = 1` | T | `lo > hi`, whatever `x` is |
| CLAMP | `x = 4, lo = 4, hi = 4` | `4` | `lo = hi` is allowed |
| ISQRT | `0` / `1` / `3` / `4` | `0` / `1` / `1` / `2` | |
| ISQRT | `2^62` | `2^31` | |
| ISQRT | `2^62 - 1` | `2^31 - 1` | a float square root rounds this up to `2^31` |
| ISQRT | `2^63 - 1` | `3037000499` | `3037000499^2 = 9223372030926249001 <= 2^63 - 1 < 3037000500^2 = 9223372037000250000` |
| ISQRT | `-1` | T | |
| RECIP | `89`, `k = 32` | `48258059` | `89 * 48258059 = 4294967251 <= 2^32 < 4294967340` |
| RECIP | `2`, `k = 63` | `2^62` | |
| RECIP | `1`, `k = 63` | T | `2^63` is out of range |
| RECIP | `0` / `-1`, `k = 5` | T / T | |
| RECIP | `2^63 - 1`, `k = 63` / `k = 62` | `1` / `0` | |
| RECIP | `1`, `k = 0` | `1` | |

A whole-word instruction traps if any lane traps: ADD with `x = (0, 0, 0, 2^63 - 1)` and `y = (0, 0, 0, 1)` traps.

**RMAX, RSUM, SPLAT.** RMAX with `C = (-2^63, 7, 8, 9)` and `A = (-5, -9, -1, -2^63)` gives `(-1, 7, 8, 9)`; with
`C = (10, 7, 8, 9)` and the same `A` it gives `(10, 7, 8, 9)`. RSUM with
`c_0 = 2^63 - 4` and `A = (1, 1, 1, 0)` gives lane 0 equal to `2^63 - 1`; with `A = (1, 1, 1, 1)` it traps; with
`c_0 = 2^63 - 1` and `A = (1, -1, 0, 0)` it gives `2^63 - 1` (a partial sum leaves `S64`, the total does not); with
`c_0 = -2^63`, `A = (-1, 0, 0, 0)` traps and `A = (0, 0, 0, 0)` gives `-2^63`. SPLAT of `A = (-7, 1, 2, 3)` gives
`(-7, -7, -7, -7)`.

**ADDRQ**, one lane, from v1's `SRDHM` vectors. With `M1 = M2 = Mo = 2^30`, all shifts 0, `ls = 0`, all offsets 0,
`lo = -128`, `hi = 127`:

| `i8(A, k)` | `i8(B, k)` | `s1`, `s2` | `t` | `q` |
|---|---|---|---|---|
| 10 | 6 | 5, 3 | 8 | 4 |
| 3 | 3 | 2, 2 | 4 | 2 |
| -3 | -3 | -1, -1 | -2 | -1 (`SRDHM(-2, 2^30)` truncates `-1.5 + 2^-31` toward zero) |

With the same `P` but `oo = 5` and `hi = 6`, `(10, 6)` gives `min(4 + 5, 6) = 6`. With `ls = 20`, `o1 = 1`,
`sho = -20` and the rest as first stated, `(127, 0)` gives `u1 = 2^27`, `s1 = 2^26`, `s2 = SRDHM(0, 2^30) = 0`,
`t = 2^26`, `SRDHM(2^26, 2^30) = 2^25` and `RDBPOT(2^25, 20) = 32`, so `q = 32`. With `ls = 30` and the rest
as first stated, `(1, 0)` gives `u1 = 2^30` and `q = 2^28`, clamped to 127. With `sho = -31`, `ls = 23`, `o1 = o2 = 1`
and the rest as first stated, `(127, 127)` gives `u1 = u2 = 2^30`, `s1 = s2 = 2^29`, `t = 2^30`,
`SRDHM(2^30, 2^30) = 2^29` and `q = RDBPOT(2^29, 31) = 0`.

TRAPs, each with the rest as first stated: `ls = 24` and `o1 = 1` with `i8(A, k) = 127` (`u1 = 2^31`); `ls = 24` and
`o2 = 1` with `i8(B, k) = 127` (`u2 = 2^31`); `ls = 16` and `o1 = -32768` with `i8(A, k) = -128` (`u1 = -32896 * 2^16`,
below `-2^31`); `sh1 = 1`; `sh2 = -32`; `sho = 1`; `ls = 31`; `P[24] = 0x01`; `P[25] = 0x01`; `lo = 1`, `hi = 0`;
`M1 = M2 = 2^31 - 1`, `ls = 23`, `o1 = o2 = 128` with `i8(A, k) = i8(B, k) = 127` (`u1 = u2 = 255 * 2^23`, each `s`
above `2^30`, so `t >= 2^31`); `M1 = M2 = 2^31 - 1`, `ls = 16`, `o1 = o2 = -32640` with `i8(A, k) = i8(B, k) = -128`
(`u1 = u2 = -2^31`, `s1 = s2 = -(2^31 - 1)`, so `t = -2^32 + 2`).

The output offset: with `M1 = -2^31`, `M2 = 2^30`, `Mo = 2^31 - 1`, all shifts 0, `ls = 16`, `o1 = -32640`, `o2 = 0`,
`lo = -128`, `hi = 127` and `(i8(A, k), i8(B, k)) = (-128, 0)`: `u1 = -2^31`, `s1 = SRDHM(-2^31, -2^31) = 2^31 - 1`,
`s2 = 0`, `t = 2^31 - 1` and `MBQM(t, Mo, 0) = 2^31 - 2`; with `oo = 1`, `q = 2^31 - 1`, clamped to 127; with `oo = 2`,
`q = 2^31`: T. With `Mo = -2^31` instead, `MBQM(t, Mo, 0) = -(2^31 - 1)`: `oo = -1` gives `q = -2^31`, clamped to
-128; `oo = -2` gives `q = -2^31 - 1`: T. With `Mo = 2^30`, `sho = -31` and `oo = 0`, `SRDHM(t, 2^30) = 2^30` and
`q = RDBPOT(2^30, 31) = 1` (the half rounds up).

**Decoding.** Fail: WIDEN with `st = 2`; WIDEN with `v = 1, st = 8`; NARROW with `v = 2`; SHR or RECIP with `k = 64`; ADD
with `p = 1`; CLAMP with `p = 2^24` (first byte `0x01`); RMAX with `b = 1`; SPLAT with `imm[0] = 1`; opcodes `0x05`,
`0x0f`, `0x1d` and `0xff`; a DOT word with `I[31] = 0x01` (now `p`, unused by DOT); ADDRQ with `p = 2^24`. Succeed:
CLAMP with `p = 2^24 - 1`; ADDRQ with `p = 5`;
every v1 vector word of `vectors/qvm-vectors.json`'s decode set, with the same verdict.

**State sizes.** RUNNING and HALTED: 4037 bytes; FAULT: 837; INIT and TRAP: 37.

## 9. Compiling a transformer block (not normative)

A program is part of the model image, so everything here is a convention: a different compiler produces a different
`modelRoot`, and the verifier checks steps the same way. The prototype (`qvm2-proto/programs.py`) is the reference for
the sequences; its check compares them with I-BERT's integer functions bit for bit (`qvm2-proto/QVM2-PRIMITIVES-RESULTS.md`).
The v1 layout of section 9 of v1 still applies to the dense layers.

- **Constants are words of the model image.** Adding or multiplying by a constant is ADD or MUL with `b` naming a constant
  word; v2 has no separate immediate-operand forms (the design's `ADDP` and `MULP`), because every operand is proven
  anyway. CLAMP takes both bounds from words, so a ReLU in 64-bit lanes is CLAMP with `b` a zero word and `p` a word of
  `2^63 - 1`.
- **Rows are a whole number of words.** A row occupies whole 32-byte words, so a row of 64-bit lanes has a width that is
  a multiple of 4, and a row of 32-bit lanes (as the compiler holds it before WIDEN) a width that is a multiple of 8;
  `s32_words` in the prototype refuses any other. Padding is refused, because a padded lane would enter RMAX or RSUM.
- **Row reductions.** The accumulator word is first set by COPY from a constant: lane 0 equal to `-2^63` for a maximum,
  0 for a sum. Then one RMAX or RSUM per word of the row, then SPLAT, so the result is in all four lanes for the
  elementwise steps that use it.
- **Division by a constant `D` that is not a power of two** (softmax's `-x0_int`, LayerNorm's mean over a width such as
  `768 = 3 * 256`): for a numerator `N >= 0`, `q = asr(N * m, k)` with the constant `m = floordiv(2^k, D) + 1`. It equals
  `floordiv(N, D)` whenever `N * (D - 1) < 2^k` and `N * m < 2^63`. (Write `N = aD + r` and `2^k = gD + s`; `D` is not a
  power of two, so `1 <= s < D`. Then `N * m / 2^k = N/D + N(D - s)/(D 2^k)`, and the floor stays `a` when
  `r 2^k + N(D - s) < D 2^k`, which `N(D - 1) < 2^k` guarantees for every `r <= D - 1`.) The compiler computes `m` and
  stores it. A numerator that can be negative is first shifted up by a constant multiple `cD` of `D`, divided, and the
  quotient lowered by `c` (`floordiv(N + cD, D) = floordiv(N, D) + c`); the bound above applies to `N + cD`. A power of
  two is divided by SHR, which is exact for every `N`.
- **LayerNorm's mean rounds half to even** (I-BERT's `torch.round`), which no single opcode does. With `qf = floor(total /
  d)` and `rem = total - qf d`: `up1 = CLAMP(2 rem - d, 0, 1)` (1 exactly when `2 rem > d`); `tie = CLAMP(1 - |2 rem - d|,
  0, 1)` (1 exactly when `2 rem = d`), with `|z| = z * CLAMP(z, -1, 1)`; `par = qf - 2 asr(qf, 1)`; and
  `mean = qf + up1 + tie * par`. The prototype checks it on 18 constructed exact ties.
- **Softmax** uses SHLV for `poly * 2^(n - q)`, whose count differs per lane. Before the sum it narrows each `exp` to 16
  bits with SHR by a constant `ke = max(0, bitlength(int_exp(0)) - 16)` (`int_exp(0) = c_int * 2^30`, so
  `ke = bitlength(c_int) + 14` when `c_int >= 1`), where I-BERT requantizes with a `QuantAct`:
  without that step `int_exp(0) >= 2^31` at every input scale up to 1, so `floor(2^32 / sum)` is 0 and every
  probability is 0. Then RECIP with `k = 32` gives I-BERT's `floor(2^32 / sum)`; SPLAT puts the sum in all four lanes
  first, so no lane divides by zero. LayerNorm uses ISQRT for its standard deviation and RECIP with `k = 31`.
- **Steps per row** (prototype, at widths 64, 128 and 768): GELU 176, 352 and 2,112; softmax 311, 615 and 3,655; LayerNorm
  137, 249 and 1,373. One block at `d = 64`, sequence 16: 42,576 steps.

### 9.1 The range record

Each nonlinear function's integer constants are valid only for a range of its input scale, and each division by a
constant is exact only below a numerator bound (`QVM2-DESIGN.md` section 6). The machine never reads these facts: a model
outside its range either traps (for example a zero softmax sum reaches RECIP) or computes a different but exact result.
They are claims about the model's accuracy, not about the trace, so the compiler states them where a reader can check
them, in words of the model image (bound by `modelRoot`), and refuses a model whose record fails its own checks.

- **Directory**: the word at address `2^23 - 1`, the last of the model image. Bytes `[0..8)` are the ASCII `QVM2RNG1`;
  `[8..12)` is the `u32` address of the first record word; `[12..16)` the `u32` number of record words; the rest zero.
  Every integer field here is big-endian (section 1).
- **Division record** (one word): `[0] = 0x01`; `[1..9)` `D`, `u64`; `[9]` `k`, `u8`; `[10..18)` `Nmax`, `u64`, the
  largest numerator the program can produce there (after any shift up); `[18..26)` `m`, `s64`; `[26..30)` the `u32`
  address of the constant word whose four `s64` lanes are `m`, which the program's MUL for this division reads; the rest
  zero. A reader checks that this word lies below the directory and holds `m` in every lane, that `D >= 3` and `D` is
  not a power of two (section 9's argument needs `1 <= s < D`: with `D = 2`, `k = 31` and `Nmax = m = 2^30 + 1` the next
  three checks pass, yet `asr(Nmax * m, 31) = 2^29 + 1` while `floordiv(Nmax, 2) = 2^29`), then, for such a `D` only,
  `m = floordiv(2^k, D) + 1`, and `Nmax * (D - 1) < 2^k` and `Nmax * m < 2^63`. The `D >= 3` check is not implied by the
  next one: 0 is not a power of two.
- **Nonlinear record** (two words): the first has `[0] = 0x02`; `[1]` the function (`1` GELU, `2` softmax's `exp`, `3`
  LayerNorm); `[2..10)` the input scale as an IEEE 754 binary64, big-endian, finite and above 0; the rest zero. The
  second word, which must also lie among the record words, holds the function's integer constants as `s64` lanes
  (GELU `b_int, c_int, 0, 0`; `exp` `x0_int, b_int, c_int, ke`; LayerNorm all 0). A reader refuses any other function
  byte, recomputes the constants from the scale in binary64 and compares. I-BERT's formulas (section 11), each operation
  rounded to binary64 and the result floored: GELU, with `sf = scale / 1.4142`, `b_int = floor(-1.769 / sf)` and
  `c_int = floor((1 / -0.2888) / (sf * sf))`; `exp`, `x0_int = floor(-0.6931 / scale)`,
  `b_int = floor((0.96963238 / 0.35815147) / scale)`, `c_int = floor((1 / 0.35815147) / (scale * scale))`, and `ke` as
  in section 9 with `int_exp` at `n = 30`. A scale for which a formula leaves the finite binary64 range is refused. A
  reader also refuses an `exp` record whose `c_int` is 0 (from a scale of about 1.671; every `int_exp` is then 0).

`Nmax` is the compiler's claim; a reader checks it by the same interval analysis at the MULs that read the record's
constant word, not by the machine. Accuracy over a range of input scales is also a claim (section 12). A reader also
checks the layout: the directory's tag, that its records lie below its own address, every record's kind byte (byte 0 of
its first word; a record of any other kind refuses the range record as a whole, because its length is unknown), and that
every byte marked "the rest zero" is zero.

## 10. What the verifier computes (not normative)

The successor of a step is checked through its root: `T(x)`'s root is `write(c, C', …)`, so the verifier must have `C'`
itself, and a later state carries only the witness for its own next instruction, never `C'`. An earlier design draft
(`QVM2-DESIGN.md` section 4, property 2, before this revision) said the verifier would check an ISQRT or RECIP result
carried by the successor; in this state format there is no such field, so the verifier computes both. RECIP is one 256-bit
division per lane. ISQRT can be computed by any method and then checked against its definition, `r^2 <= x < (r + 1)^2`,
which needs two multiplications and two comparisons; a few Newton iterations from a power-of-two start suffice for a
63-bit `x` `[I]`. Every v2 lane operation fits a 256-bit word without overflow: the largest intermediate is a product of
two `s64` values, at most `2^126` in magnitude (SHLV's `x * 2^y` with `y <= 62` is one), a sum of five `s64` values in
RSUM, or RECIP's `2^k` with `k <= 63`. These bounds are for the verifier's arithmetic before the range checks of
section 4.5, which then trap a result outside `S64`.

A RUNNING or HALTED state is 800 bytes longer than v1's (4037 against 3237), about 25% more calldata per state; v1's
measured QVM dispute cost is in `v15-draft/contracts/bench/GAS-RECEIPT-QVM.txt`.

## 11. Sources

The pinned sources of v1 (`v15-draft/research/QVM-SOURCES.md`: gemmlowp `fixedpoint.h`, TensorFlow Lite `common.cc` and
the int8 fully-connected kernel) define sections 4.3 and DOT/REQUANT. v2 adds, fetched on 2026-11-03 with curl from
`raw.githubusercontent.com` at tensorflow/tensorflow commit `c6e3c645e7d5f93e4832d05c568e26e52c5c02fb` (the same commit
v1's TensorFlow files were taken at), and kept in `upstream/`:

| File | sha256 | Used for |
|---|---|---|
| `tensorflow/lite/kernels/internal/reference/integer_ops/add.h` (`tflite-integer_ops-add.h`) | `42f62cedd15d4f092b379fc2d9d5a3e628ab7aa5e3b8e4bf0e7574fb2d853a53` | ADDRQ: `AddFunc`, lines 104 to 124 |
| `tensorflow/lite/kernels/internal/common.h` (`tflite-internal-common.h`) | `876b1468f46754c212d4ff64b87289e987afcf8b32c1504781f7870da0e6ba77` | `MultiplyByQuantizedMultiplierSmallerThanOneExp`, double-rounding form, lines 397 to 403 |
| I-BERT `quant_modules.py` (`ibert-quant_modules.py`, see `NOTES.md`) | `68911894e974f8a64b0ce320b65e438637c44037f18c6aff8db676ea75f24391` | the integer GELU, softmax and LayerNorm that section 9 compiles |

`AddFunc` computes, per element: `input_val = offset + x`; `shifted = input_val * (1 << left_shift)`; each input through
`MultiplyByQuantizedMultiplierSmallerThanOneExp`; their sum; that sum through the same function with the output
multiplier, plus the output offset; then clamped to the activation bounds. In the double-rounding build the function is
`RoundingDivideByPOT(SaturatingRoundingDoublingHighMul(x, M), -shift)` with `shift <= 0`, which is `MBQM(x, M, shift)`.
Where the C++ overflows (undefined behaviour in `1 << left_shift`, in `shifted`, in the sum or in adding the output
offset), ADDRQ traps: the first through `ls <= 30` (section 4.6), the others through the three TRAP conditions of
section 4.5. The parameter word covers part of the C++'s parameter space, not all of it: the offsets are `s16` and the
activation bounds `s8`, where `ArithmeticParams` holds `int32`. Every valid `P` is a C++ parameter set with the same
values, and on it the two agree wherever the C++ is defined. Two of the conditions that make `P` invalid have no
overflow behind them: `lo > hi` (the C++ clamp then returns `hi`) and nonzero reserved bytes (which have no C++
counterpart). ADDRQ traps on them by choice, so that one parameter set has one encoding and the bounds are ordered.

## 12. Open questions for the review

1. CLAMP takes its bounds from `B` and `P`. A single parameter word holding both bounds would free `b`, at the cost of
   one bound pair for all four lanes.
2. TRAP is header-only, like INIT: the verifier re-executes the RUNNING predecessor to see that it traps. Is any path left
   by which a well-formed TRAP state is accepted after a step that does not trap, or the reverse?
3. ADDRQ's shifts are restricted to `[-31, 0]`, TensorFlow Lite's range, rather than `MBQM`'s `[-31, 30]`.
4. Inter-layer requantization in 64-bit lanes is MUL, SHR (which floors), CLAMP and NARROW. Neither the prototype nor
   CIF v19's tiny trained transformer needed round-to-nearest there. If a later model does, a rounding shift is a
   candidate opcode for a later revision.
5. The range record (section 9.1) is a convention the machine never reads. Should the hub or the receipt name it?
6. A nonlinear record states one input scale, but each function's constants approximate well only over a range of
   scales: GELU's erf has a resolution of 2.31 output units at a scale of 1/32 and collapses to 2 values at 1/8
   (`INT-OPS-RESULTS.md`). Should the record carry an accuracy range for a reader to check the scale against?
