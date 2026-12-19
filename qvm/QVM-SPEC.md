# CIF-QVM v1: an exact integer machine for tier-3 traces

Status: draft specification for CIF v18, revision 5 (2026-11-04). Revision 2 (2026-11-02) added the INIT exclusion in
sections 5.2 and 7, found while writing the Solidity verifier. Revision 3 rewrites only section 9 to describe the compiler
that produced the published traces; the second implementation's author found that the earlier text left the program
layout open. Revision 4 changes only section 9's wording, after the second review round: where the multiplier comes
from, which words a later layer reads, the program length, the padding lanes, and when the direct forward pass agrees
with the machine. Revision 5 changes only section 10: it corrects the largest number of multiply-accumulates
a trace's steps can perform, which an outside review found, and adds that a compiled program halts far below that
limit.
Sections 1–8 are unchanged from revision 2. Normative text is in sections 1–8; sections 9–10 are not normative.
This document is the only input an implementation may use. Where two readings are possible, that is a defect of this
document: report it and do not choose silently.

## 0. Purpose

CIF v17's tier 3 decides disputes over an execution trace with a one-step verifier (`IStepVerifier`, `ITraceSpec`), but
its only trace specification is a toy (`ToyVM`). QVM v1 is a real one: an exactly specified integer machine whose
arithmetic is that of 8-bit quantized neural-network inference (the int8 fully-connected kernel and requantization of
TensorFlow Lite, built on gemmlowp's fixed-point primitives). A quantized multilayer perceptron compiles to a QVM program,
and every step of its execution is checkable by an on-chain verifier that sees only two states of bounded size.

The design goal that drives everything else: **a state is a short header plus the deterministic witness for its next
instruction**. Memory is committed by a Merkle root; a state carries the instruction word at its program counter and the
three operand words that instruction names, each with its Merkle path. Given the root and the program counter, those
bytes are unique, so each state has exactly one encoding, and the verifier can compute the successor's root and check the
successor's own witness. No change to the dispute game or its interfaces is needed.

## 1. Notation and integers

- Bytes are numbered from 0. `x[i..j)` is bytes `i` to `j-1`. `||` is concatenation. All multi-byte integers are
  **big-endian**.
- `u8`, `u32`: unsigned. `s8`, `s16`, `s32`: two's complement, of 1, 2 and 4 bytes.
- Arithmetic in this document is on unbounded mathematical integers unless a function says otherwise.
- `wrap32(x) = ((x + 2^31) mod 2^32) - 2^31`, where `mod` returns a value in `[0, 2^32)`. It maps any integer to the
  `s32` with the same low 32 bits.
- `tdiv(x, y)` for `y > 0`: the quotient `x / y` rounded toward zero.
- `floordiv(x, y)` for `y > 0`: the quotient rounded toward minus infinity. `asr(x, e) = floordiv(x, 2^e)`.
- `x mod 2^e` is always in `[0, 2^e)`.
- `keccak256` is the Ethereum Keccak-256 (not FIPS SHA3-256).

## 2. Words and lanes

A **word** is 32 bytes. Two views of a word `w` are used:

- **int8 lanes**: `i8(w, k) = s8(w[k])` for `k` in `[0, 32)`.
- **int32 lanes**: `i32(w, j) = s32(w[4j .. 4j+4))` for `j` in `[0, 8)`.

Writing an `s32` value `v` (already in `[-2^31, 2^31)`) into lane `j` sets `w[4j .. 4j+4)` to its 4-byte two's complement
encoding and leaves every other byte unchanged. Writing an int8 value `q` (in `[-128, 127]`) at byte `k` sets `w[k]` to
`q mod 256` and leaves every other byte unchanged.

## 3. Memory and its commitment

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
  `rootOf(A, w', s)` with the path `s` of `A` taken *before* the write. Only one word changes, so the siblings are
  unchanged.
- **Regions.** The left height-23 subtree of the root (addresses `0 .. 2^23 - 1`, bit 23 clear) is the **model image**;
  the right one (addresses `2^23 .. 2^24 - 1`) is the **request region**. The root of the initial memory is
  `node(modelRoot, queryCommitment)` (section 7): `modelRoot` is the height-23 root of the model image, and
  `queryCommitment` the height-23 root of the request region, which holds the request's input words from its first
  address onward, then zeros. The request region of a request with no input has root `Z[23]`.

## 4. Instructions

### 4.1 Encoding

An instruction is one word `I`:

| Bytes | Field | Meaning |
|---|---|---|
| `I[0]` | `op` | opcode |
| `I[1..5)` | `a` | `u32` address (first source) |
| `I[5..9)` | `b` | `u32` address (second source) |
| `I[9..13)` | `c` | `u32` address (destination) |
| `I[13..32)` | `imm[0..19)` | immediates; `imm[k] = I[13 + k]` |

### 4.2 Validity (decoding)

`decode(I)` either fails or returns `(op, a, b, c, imm)`. It fails unless **all** of the following hold:

1. `op` is one of `0x01` HALT, `0x02` COPY, `0x03` DOT, `0x04` REQUANT. Every other value, including `0x00`, fails (so an
   all-zero word is not an instruction).
2. Each address field the opcode **uses** is less than `2^24` (its first byte is `0x00`). Each address field the opcode
   does **not** use is exactly zero (all four bytes `0x00`). Uses: HALT `a`; COPY `a, c`; DOT `a, b, c`; REQUANT `a, c`.
3. The immediates satisfy the opcode's rule below, and every immediate byte the rule marks *reserved* is `0x00`.

| Opcode | Immediates |
|---|---|
| HALT | `L = u8(imm[0])` with `1 <= L <= 32`; `imm[1..19)` reserved |
| COPY | `imm[0..19)` reserved |
| DOT | `lane = u8(imm[0])` with `lane <= 7`; `xoff = s16(imm[1..3))`; `woff = s16(imm[3..5))`; `imm[5..19)` reserved |
| REQUANT | `blk = u8(imm[0])` with `blk <= 3`; `M = s32(imm[1..5))`; `sh = s8(imm[5])` with `-31 <= sh <= 30`; `zp = s16(imm[6..8))`; `lo = s8(imm[8])`; `hi = s8(imm[9])` with `lo <= hi`; `imm[10..19)` reserved |

`xoff` and `woff` carry a consumer precondition that decoding does not enforce: the reference scheme emits
`|xoff| <= 128` and `|woff| <= 128`, and `emit_dot` in each reference compiler refuses a wider offset (section 4.4
defines the lane for every `s16`).

### 4.3 Fixed-point primitives

These follow gemmlowp's `SaturatingRoundingDoublingHighMul` and `RoundingDivideByPOT` and TensorFlow Lite's
`MultiplyByQuantizedMultiplier` (the double-rounding reference, not the `TFLITE_SINGLE_ROUNDING` variant). Where the C++
code has undefined behaviour (signed overflow), this specification defines the result, as stated.

- `SRDHM(x, y)` for `s32` `x, y`: if `x = y = -2^31` return `2^31 - 1`. Otherwise let `p = x * y` and
  `n = 2^30` if `p >= 0`, else `n = 1 - 2^30`; return `tdiv(p + n, 2^31)`.
- `RDBPOT(x, e)` for `s32` `x` and `0 <= e <= 31`: let `m = 2^e - 1`, `r = x mod 2^e`, `t = floordiv(m, 2) + (1 if x < 0
  else 0)`; return `asr(x, e) + (1 if r > t else 0)`.
- `MBQM(x, M, sh)` for `s32` `x, M` and `-31 <= sh <= 30`: let `l = max(sh, 0)` and `r = max(-sh, 0)`; return
  `RDBPOT(SRDHM(wrap32(x * 2^l), M), r)`.

Each returns a value in `[-2^31, 2^31)`.

### 4.4 Semantics

An instruction executes against three operand words read from memory **before** the step: `A` (the word at `a`), `B` (the
word at `b`) and `C` (the word at `c`). For an address field that the opcode does not use, the field is 0 and the
operand is the word at address 0, which is read and proven but not used. Every non-HALT instruction writes exactly one
word, `C'`, at address `c`. Aliased addresses (for example `a = c`) are allowed; all reads precede the write.

- **COPY**: `C' = A`.
- **DOT**: `S = sum over k in [0, 32) of (i8(A, k) + xoff) * (i8(B, k) + woff)`, computed exactly. `C'` is `C` with int32
  lane `lane` set to `wrap32(i32(C, lane) + S)`.
- **REQUANT**: for each `j` in `[0, 8)`: `q_j = MBQM(i32(A, j), M, sh) + zp`, computed exactly, then
  `q_j := min(max(q_j, lo), hi)`. `C'` is `C` with byte `8 * blk + j` set to `q_j` for each `j`.
- **HALT** writes nothing; it ends the run (section 6). Its output is the first `L` bytes of `A`.

## 5. States

### 5.1 Encoding

A state is a byte string. Its first 37 bytes are the **header**:

| Bytes | Field |
|---|---|
| `[0]` | `status`: `0x00` INIT, `0x01` RUNNING, `0x02` HALTED, `0x03` FAULT |
| `[1..5)` | `pc`, `u32`, less than `2^24` |
| `[5..37)` | `root`, the memory root |

A **slot** for address `A` is `word || path`, 800 bytes: the word at `A` and its 768-byte Merkle path. The address is not
encoded; it is implied by the slot's position. After the header:

| Status | Rest of the state | Total length |
|---|---|---|
| INIT | nothing | 37 |
| RUNNING | `slot(pc) || slot(a) || slot(b) || slot(c)` | 3237 |
| HALTED | `slot(pc) || slot(a) || slot(b) || slot(c)` | 3237 |
| FAULT | `slot(pc)` | 837 |

Here `a, b, c` are the address fields of the instruction in `slot(pc)`.

### 5.2 Well-formedness

A byte string `x` is a **well-formed** state when all of the following hold:

1. Its length is at least 37, `status` is one of the four values, and `pc < 2^24`.
2. Its length is exactly the one the table gives for its status.
3. INIT: `pc = 0`.
4. RUNNING, HALTED, FAULT: the path in `slot(pc)` is valid for `root` at address `pc`. Let `I` be that slot's word.
   - FAULT: `decode(I)` fails.
   - RUNNING: `decode(I)` succeeds and `op` is not HALT.
   - HALTED: `decode(I)` succeeds and `op` is HALT.
5. RUNNING, HALTED: the paths in `slot(a)`, `slot(b)` and `slot(c)` are valid for `root` at the addresses `a`, `b` and `c`
   decoded from `I`.

**Uniqueness.** For a given `(pc, root)` there is at most one well-formed state whose status is not INIT: the words and
paths are fixed by the root unless keccak256 has a collision, and they fix the status. That state is written
`classify(pc, root)`. The INIT state with `pc = 0` and the same root is a different byte string with the same `(pc,
root)`, so a check on `(pc, root)` alone must also exclude INIT.

## 6. Transition

The successor `T(x)` of a well-formed state `x`:

- INIT with root `R`: `T(x) = classify(0, R)`.
- RUNNING with `pc`, root `R` and decoded `(op, a, b, c, imm)`: compute `C'` (section 4.4) from the slot words `A`, `B`,
  `C`; let `R' = write(c, C', path of slot(c))`. Then `T(x) = classify((pc + 1) mod 2^24, R')`.
- HALTED or FAULT: `T(x) = x`.

A **trace** of `n` steps is the sequence of states `x_0, …, x_n` with `x_0` the initial state (section 7) and
`x_{i+1} = T(x_i)`. The machine has no branches; a program is straight-line code, and HALTED and FAULT repeat forever, so a
trace that has halted by step `n` ends in that HALTED state for any longer `n`.

## 7. The trace-specification functions (`ITraceSpec`)

- `specId() = keccak256("cif18/spec/qvm/v1")` (the 17 ASCII bytes, no terminator).
- `maxStateBytes() = 3237`.
- `initialState(requestId, queryCommitment, paramsDigest, modelRoot) = 0x00 || 0x00000000 || node(modelRoot,
  queryCommitment)` (37 bytes). `requestId` and `paramsDigest` are not used: a QVM v1 run depends only on the model image
  and the input.
- `verifyStep(index, x, y)` returns true exactly when `x` and `y` are both well-formed and:
  - if `x` is HALTED or FAULT: `y = x`, byte for byte;
  - otherwise: `y` is not INIT, and `y.pc` and `y.root` equal the `pc` and root of `T(x)` (section 6). By uniqueness
    this is the same as `y = T(x)`. (Without the INIT exclusion, an INIT `x` would accept itself as its successor.)
  `index` is not used. It returns false, never reverts, on any input.
- `outputCommitmentOf(requestId, f)`: if `f` is well-formed and HALTED, with HALT immediate `L` and `A` the word in
  `slot(a)`, return `keccak256(abi.encode(D_OUTPUT, requestId, keccak256(A[0..L))))`, which is
  `CifTypes.outputCommitment(requestId, A[0..L))`. Otherwise return `0x00…00` (32 zero bytes). It never reverts.
- `stepsPerUnit() = 1000` (v22 T3-20): one unit buys 1000 steps, so a receipt may charge at most
  `ceil(steps / stepsPerUnit())` units. `ReceiptDispute` reads it once when it is built.
- `isFinal(state)`: true exactly for a well-formed state whose status is `HALTED` or `FAULT` (v22 T3-21). Every other
  status (`INIT`, `RUNNING`) and every malformed state is not final. Both are absorbing, so a trace that reaches one
  stays in it, and the guest stops at the first such state.

## 8. Conformance vectors (derived by hand from sections 1 and 4.3)

Every implementation must reproduce these exactly. They were computed from the definitions above, not from any program.

| Function | Arguments | Result | Note |
|---|---|---|---|
| SRDHM | `-2^31, -2^31` | `2^31 - 1` | the saturating case |
| SRDHM | `2^30, 2^30` | `2^29` | `(2^60 + 2^30) / 2^31 = 2^29 + 1/2`, truncated |
| SRDHM | `3, 2^30` | `2` | 1.5 rounds up |
| SRDHM | `-3, 2^30` | `-1` | `(-2^32 + 1) / 2^31` truncated toward zero; floor division would give -2 |
| SRDHM | `5, 2^30` | `3` | |
| SRDHM | `-5, 2^30` | `-2` | `(-3 * 2^31 + 1) / 2^31` truncated |
| SRDHM | `-2^31, 2^31 - 1` | `-2^31 + 1` | |
| SRDHM | `-1, 2^30` | `0` | |
| SRDHM | `1, 2^30` | `1` | |
| SRDHM | `0, 12345` | `0` | |
| RDBPOT | `5, 1` | `3` | |
| RDBPOT | `-5, 1` | `-3` | `r = 1`, `t = 1`, no increment |
| RDBPOT | `-3, 1` | `-2` | |
| RDBPOT | `-7, 2` | `-2` | |
| RDBPOT | `-6, 2` | `-2` | |
| RDBPOT | `-5, 2` | `-1` | `r = 3 > t = 2` |
| RDBPOT | `6, 2` | `2` | |
| RDBPOT | `-9, 0` | `-9` | `e = 0` is the identity |
| RDBPOT | `2^31 - 1, 31` | `1` | |
| RDBPOT | `-2^31, 31` | `-1` | |
| MBQM | `100, 2^30, 0` | `50` | |
| MBQM | `1000, 2^30, -3` | `63` | `SRDHM = 500`; `500 / 8 = 62.5` rounds to 63 |
| MBQM | `-1000, 2^30, -3` | `-63` | `SRDHM = -500`; `r = 4`, `t = 4`, so `asr = -63` stands |
| MBQM | `2^30, 2^30, 1` | `-2^30` | `wrap32(2^31) = -2^31`: the left shift wraps |

DOT, for `A` with int8 lanes `1, -1, 2` at `k = 0, 1, 2` and 0 elsewhere, and `B` with `3, 4, -5` at `k = 0, 1, 2` and 0
elsewhere:

| `xoff` | `woff` | `S` | Note |
|---|---|---|---|
| 0 | 0 | -11 | `3 - 4 - 10` |
| 1 | 0 | -9 | `2*3 + 0*4 + 3*(-5)`; lanes 3..31 contribute `1 * 0` |
| 1 | 1 | 25 | `2*4 + 0*5 + 3*(-4) + 29 * (1 * 1)`: zero lanes count when both offsets are nonzero |

With `i32(C, lane) = 2^31 - 1` and `S = 1`, the new lane is `-2^31`.

## 9. Compiling a quantized multilayer perceptron (not normative)

A program is part of the model image, so the layout below is a convention, not a rule: a different compiler produces a
different `modelRoot`, and the verifier checks steps the same way. This is the layout of `qvm/qvm_mlp.py`
(`compile_mlp`), which produced the published traces.

A layer `y = act(W x + bias)` has:
- int8 activations `x` with zero point `zx`;
- int8 weights `W`, symmetric, with zero point 0;
- an int32 `bias`;
- an int8 output with zero point `zy`, and real multiplier `m = sx * sw / sy`. The compiler does not see the scales: the
  caller supplies `m` as TensorFlow Lite's quantized multiplier `(M, sh)`.

Each layer's `zx` equals the previous layer's `zy`. Rows are grouped by 8: group `g` holds rows `8g .. 8g + 7`.

**Program**, from address 0, layer by layer:
1. For each group `g`: **COPY** the layer's bias word `g` into accumulator word `g`. A bias word holds the group's 8 int32
   biases; lanes beyond the layer's last row hold 0.
2. For each output word: **COPY** the layer's pad word, all 32 bytes equal to `zy`, into it. Lanes that no REQUANT
   writes then hold the next layer's zero point, so they add nothing to its dot products. Lanes past the last row inside
   the last block that a REQUANT writes also come out as `zy`: their accumulator lanes are 0, `MBQM(0, M, sh) = 0`, and
   `lo <= zy <= hi`.
3. For each row `i`, then each input word `t` (row-major, `t` inner): **DOT** with these operands:
   - `a` = input word `t`: for the first layer, the request's input word `t`; for every later layer, the previous
     layer's output word `t`;
   - `b` = row `i`'s weight word `t`;
   - `c` = accumulator word `i / 8`;
   - `lane = i mod 8`, `xoff = -zx`, `woff = 0`.
4. For each group `g`: **REQUANT** with these operands:
   - `a` = accumulator word `g`;
   - `c` = output word `g / 4`, `blk = g mod 4`;
   - `(M, sh)` = the caller's quantized multiplier of `m`, and `zp = zy`;
   - `[lo, hi] = [zy, 127]` with ReLU, or `[-128, 127]` without.

After the last layer, **HALT** with `a` = its output word 0 and `L` = its number of outputs, at most 32.

With `G_l` groups, `O_l` output words, `R_l` rows and `I_l` input words in layer `l`, the program has
`sum over l of (2 G_l + O_l + R_l I_l)`, plus 1, instructions, and the constants start at the next address.

**Model image.** The left half of memory (addresses below `2^23`). It holds the program, then each layer's constants in
layer order: its bias words, then its pad word, then its weight words. There is one weight word per (row, input word), and
lanes beyond the layer's input length are 0. Its root is `modelRoot`.

**Request region.** It starts at `2^23`. The input words come first, padded with the first layer's `zx`. After them, each
layer has its accumulator words, then its output words. Every other word is zero, because `queryCommitment` is the root of
a region that holds only the input words (section 3); the compiler only assigns addresses.

Example: the 64-32-10 digit classifier of `qvm/gen_qvm_digit.py` compiles to 89 instructions (8 COPY, 74 DOT, 6 REQUANT,
1 HALT), and each run is a trace of 89 steps.

**The direct forward pass.** `qvm_mlp.forward_int8` computes each row's accumulator exactly and requantizes it with the
same `MBQM`. It equals the machine's output when every row's exact accumulator `bias_i + sum over k of (x_k - zx) W_ik`
lies in `[-2^31, 2^31)`. Outside that range the machine wraps (section 4.4) and `forward_int8` raises, because `MBQM`
takes only 32-bit inputs, so a comparison between them fails rather than passing. `forward_int8` refuses the same layer
chains as the compiler.

## 10. What QVM v1 is not (not normative)

- It runs multilayer perceptrons. There are no softmax, normalization, attention or lookup-table instructions, so a
  transformer does not compile to it yet.
- There is no branch instruction: control passes to `pc + 1` (section 6). A compiled program, which section 9 lays out
  from address 0 and ends in HALT, therefore runs straight through and halts after as many steps as it has
  instructions; that length is bounded by the model image's `2^23` words, which the program shares with the weights,
  so an honest run halts far below the trace limit. The `mod 2^24` in section 6 cannot arise for a compiled program:
  its last instruction is HALT, and a HALTED state is its own successor, so `pc` never moves past the HALT. Only a
  hand-built image whose every executed word decodes as a non-HALT opcode could run past its last word. A trace has at
  most `2^32 - 1` steps (the game's `uint32` index), and section 6 lets a halted trace continue in HALTED to any
  longer length. A `DOT` step does 32 multiply-accumulates and no step does more, so a trace's steps perform at most
  32 x (2^32 - 1), about 137 billion; revision 4 divided by 32 here.
- Memory is 2^24 words (512 MiB).
- No GPU kernel produces these traces. A trace producer is an interpreter of this document. Agreement between a QVM run
  and a floating-point model is approximate (quantization). Exactness holds only between the QVM and this specification.
- The model image and the input must be public, and both sides must be able to obtain them (data availability). The
  dispute game cannot be played by anyone who cannot rebuild the memory.
