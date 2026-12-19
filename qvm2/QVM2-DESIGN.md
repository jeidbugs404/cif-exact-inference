# QVM v2: exact integer transformer operations (design, 2026-11-03)

Status: design. It turns `NOTES.md` (Findings 1 to 4) into a concrete instruction set and a build plan. Step 1 of the
plan, a prototype of the primitives, is built (`qvm2-proto/`, results in `qvm2-proto/QVM2-PRIMITIVES-RESULTS.md`), and
sections 4 and 5 were revised from its measurements on 2026-11-03. Step 2, the specification, is drafted as
`QVM-SPEC-rev5.md` (not reviewed yet); where it departs from this design, section 4 says so.
Labels: `[V]` checked by a script in this directory or against a pinned source named in `NOTES.md`; `[M]` holds by a
short argument given in place; `[I]` the author's inference, not measured; **[design]** a choice, not a fact.

## 1. Goal and non-goals

**Goal.** A tier-3 receipt can commit to the exact execution of a small transformer (embedding lookup, attention with an
integer softmax, LayerNorm, a GELU feed-forward block, residual adds), and a dispute over it ends, as in v1, in an
on-chain check of one step. First target: a one- or two-layer model of width 64, sequence 16, trained for the purpose
and run end to end with whole disputes, as v18 did for the digit classifier.

**Non-goals for v2.** Scale (a 1-billion-parameter model is about 3·10^7 DOT steps per token and does not fit v1's 2^24
words `[I]`, `NOTES.md`); encrypted execution; agreement with any float model beyond a measured accuracy figure; a GPU
engine (Finding 3: "int8 inference" names no single function, so a trace producer must name an exact kernel).

## 2. What carries over from v1

The 32-byte word, the Merkle memory (model image on the left, request on the right), the state format (the instruction
and the words it names, each with its proof), the one-encoding rule, `DOT` and `REQUANT` with TensorFlow Lite's
rounding, `COPY`, `HALT`, and `FAULT` for anything undefined. The verifier interface (`ITraceSpec`) and the game do not
change, so v2 is a new trace specification, not a new protocol.

## 3. Lane views

An instruction reads each operand word in one of three views **[design]**:

| view | lanes | lane type | used by |
| --- | --- | --- | --- |
| `s8x32` | 32 | int8 | activations and weights, as in v1 `DOT` |
| `s32x8` | 8 | int32 | accumulators, as in v1 `DOT` and `REQUANT` |
| `s64x4` | 4 | int64 | the intermediates Finding 4 found above 31 bits |

Finding 4 `[V]`: 8 of 32 intermediates of the integer GELU, softmax and LayerNorm exceed 31 bits (softmax's row sum needs
53, its `exp` 47, GELU's product 36), so a 64-bit lane is needed; nothing measured needs more than 63 bits plus sign.

**Why 64-bit lanes cost the verifier nothing extra per lane `[M]`.** The EVM computes in 256-bit words. A product of two
int64 values fits in 127 bits and a sum of four such products in 129, so the verifier evaluates every 64-bit lane
operation in one native word with no overflow handling, then checks the result's range. What 64-bit lanes cost is
steps: 4 lanes per word instead of 8 or 32, so an element-wise pass over a row of width `d` takes `d/4` steps.

## 4. Instructions

v1's four, plus these **[design]**. Every arithmetic result outside its lane's range is a fault, not a wrap: an honest
compiler never produces one, and a fault is as checkable as any other step. (The specification calls it TRAP, a fifth
status, because v1's FAULT means the word at the program counter is not an instruction.)

| opcode | view | effect (per lane `i`, `p` = the parameter word) |
| --- | --- | --- |
| `WIDEN` | `s8x32` or `s32x8` to `s64x4` | sign-extend four consecutive source lanes (which four is an immediate), so an `s8x32` word takes 8 steps and an `s32x8` word 2 |
| `ADDP` | `s64x4` | `x_i + p_i` (dropped in revision 5: it is `ADD` with `b` naming a constant word) |
| `ADD` | `s64x4` | `x_i + y_i` |
| `MULP` | `s64x4` | `x_i · p_i` (dropped in revision 5, as `ADDP`) |
| `MUL` | `s64x4` | `x_i · y_i` |
| `SHR` | `s64x4` | `floor(x_i / 2^k)`, `k` an immediate (arithmetic shift right; floors, not truncates) |
| `CLAMP` | `s64x4` | `min(max(x_i, p_lo), p_hi)` |
| `RMAX` | `s64x4` into one lane | `acc = max(acc, x_0, x_1, x_2, x_3)` |
| `RSUM` | `s64x4` into one lane | `acc = acc + x_0 + x_1 + x_2 + x_3` |
| `SPLAT` | `s64x4` | every lane becomes `x_0` (a reduced scalar is used by every lane after `RMAX`/`RSUM`; added after the prototype) |
| `SHLV` | `s64x4` | `x_i · 2^(y_i)` for `0 ≤ y_i ≤ 62`; `FAULT` if `y_i` is outside that range or the result leaves int64 (a per-lane shift count; added after the prototype) |
| `ISQRT` | `s64x4` | `r_i` with `r_i ≥ 0` and `r_i^2 ≤ x_i < (r_i + 1)^2`; `FAULT` if `x_i < 0` |
| `RECIP` | `s64x4` | `q_i = floor(2^k / x_i)` for `x_i > 0`, `k` an immediate; `FAULT` if `x_i ≤ 0` |
| `NARROW` | `s64x4` to `s8x32` or `s32x8` | write the four lanes into four consecutive lanes of the destination view (which four is an immediate), `FAULT` if out of range |
| `ADDRQ` | `s8x32` | TensorFlow Lite's quantized residual add: both inputs rescaled by `p`'s multipliers and shifts, summed, requantized |

Three properties of this list:

1. **Floor is the rounding everywhere except where a pinned source says otherwise.** Finding 4 `[V]`: floor and
   truncation differ on 307,274 of 614,400 GELU elements, and LayerNorm's mean rounds half to even. So `SHR` floors,
   and the one half-to-even rounding (the LayerNorm mean) is a short sequence the compiler emits, stated in the
   specification, not an instruction. `REQUANT` keeps gemmlowp's rounding from v1.
2. **`ISQRT` and `RECIP` are defined by inequalities `[M]`.** `r ≥ 0`, `r·r ≤ x < (r + 1)·(r + 1)` and
   `q·x ≤ 2^k < (q + 1)·x` each hold for exactly one value, so any algorithm that meets them gives the same trace.
   **Corrected while writing the specification:** this item first said the successor state carries `r` and the verifier
   only checks it. In v1's state format, kept in v2, the result reaches the successor only through its root, so the
   verifier must compute it: `RECIP` is one 256-bit division per lane, and `ISQRT` a few Newton iterations followed by the
   inequality check `[I]` (`QVM-SPEC-rev5.md` section 10).
3. **Multi-immediate operations read a parameter word from the model image.** TensorFlow Lite's residual add needs two
   input multipliers, two shifts, an output multiplier and shift and two offsets; GELU and the softmax `exp` need three
   polynomial constants each. A v1 instruction has room for one immediate. v2 names a fourth word, the parameter word,
   proven like any operand, so constants live in the model image under the model root, and a constant derived another
   way is a different model (Finding 4 `[V]`: 9 of 34 constant sets differ when derived in float32 instead of float64).
   A state then carries five words with their proofs instead of v1's four (the instruction and three operands; 3,237
   bytes): 4,037 bytes, a quarter more calldata `[M]`.

## 5. Fused or primitive

The open question in `NOTES.md`: GELU, `exp` and LayerNorm as single verified instructions, or as sequences of the
primitives above. **[design] Primitives, with `ISQRT` and `RECIP` checked by certificate, plus `SPLAT` and a per-lane
shift `SHLV`, both added after the prototype.**

**Measured (step 1 of section 7) `[V]`.** `qvm2-proto/` writes I-BERT's integer GELU, softmax and LayerNorm as sequences
of the section-4 opcodes over 4-lane int64 words and compares them with `ibert_int.py` at row widths 64, 128 and 768:
1,061,760 elements, 0 mismatches, including softmax's and LayerNorm's scale factors and 18 constructed exact-tie rows for
the half-to-even mean. Its check, `check_qvm2_proto.py`, runs in under 10 seconds and ends in the sha256 of its own
output; the lead reran it twice after each change, with identical output, and the results file records the last line.
Steps per row, primitive against fused (one step per word, one per row reduction, one per certificate; generous to
fusion), with the instruction list before `SHLV`:

| function | width 64 | width 128 | width 768 | per word at 768 |
| --- | --- | --- | --- | --- |
| GELU | 176 / 16 | 352 / 32 | 2,112 / 192 | 11.0 |
| softmax | 727 / 19 | 1,447 / 35 | 8,647 / 195 | 45.0 |
| LayerNorm | 137 / 20 | 249 / 36 | 1,373 / 196 | 7.15 |

One transformer block at `d = 64`, sequence 16, 4d feed-forward: 25,600 DOT steps and 18,640 nonlinear steps (GELU
11,264, LayerNorm 4,384, softmax 2,992), 44,240 in all; the nonlinear share is 42.1%, and the same block with fused
instructions would be 27,376 steps, so primitives cost 1.62 times as many. At `d = 768` the nonlinear part is 4.9% of a
token's steps (11,381 against 221,952 DOT steps). The section's earlier estimate (about 40% at `d = 64`, about 3% at
`d = 768`) was close in total but wrong in its parts: GELU is cheaper than estimated (2.75 primitives per element, not
about 10), and softmax is much dearer (about 11 per element).

**What the prototype changed in section 4 `[V]`.**
- Softmax's `exp` needs `poly · 2^(n − q)` with a different `q` in each lane. With only an immediate `SHR`, the prototype
  built `2^q` from `q`'s five bits: 26 of softmax's 45 steps per word. Section 4 now has `SHLV`, and the prototype rerun
  with it (bit-equal again over the same 384,000 elements) counts softmax at 311, 615 and 3,655 steps per row at widths
  64, 128 and 768, 19 per word instead of 45. The `d = 64` block falls to 42,576 steps, a nonlinear share of 39.9% and
  1.56 times the fused count; the largest remaining part of softmax is the division by `x0_int` (5 steps per word).
- A reduced scalar sits in one lane and every elementwise use needs it in four; no opcode moved one lane to four, so
  section 4 now has `SPLAT` (3 per softmax row and 3 per LayerNorm row in the prototype).
- `WIDEN`'s wording ("a quarter of the source's lanes") did not match its 4-lane destination; it now says four
  consecutive lanes.
- Division by a constant that is not a power of two (softmax's `x0_int`, 89 at the usual scale, and LayerNorm's mean
  over 768 = 3·256) is a multiply by a `RECIP` constant and a shift, exact when `N·(D − 1) < 2^k`; the prototype checked
  every `N` that can occur. The compiler folds the constant into the model image, and the condition joins the range
  header (section 6).
- GELU's widest product is 36 bits at the usual scale, so `NARROW` to int32 faults on every row: GELU's output stays in
  `s64x4` lanes until a requantization.
- A row must be a multiple of 4 lanes; padding is refused because a padded lane would enter `RMAX`/`RSUM`.

Reasons for primitives:

- The trust root is the verifier. Seven small arithmetic opcodes and two certificate checks are fewer lines to get exactly
  right, and to compare with a second implementation, than three fused nonlinear functions with their range rules.
- The step cost of primitives is modest where it matters: 1.62 times the fused count for a whole block at `d = 64`, and
  under 5% of a token's steps at `d = 768`, where the matrices dominate (measured above). Per token, a layer has
  `(12·d^2 + 2·s·d)/32` DOT steps (four `d×d` projections, two `d×4d` matrices, then the attention scores and their
  weighted sum over a sequence of `s`; the prototype asserts this formula against its block).
- A longer trace costs little in a dispute: the game takes `ceil(log2(steps))` rounds, so doubling the trace adds one
  round (about 0.3 million gas at v1's QVM state size, from `GAS-RECEIPT-QVM.txt`'s seven rounds `[I]`).

A fused instruction stays an option for a later revision if a measured trace shows one dominating.

## 6. Range rules

Each nonlinear operation's constant set is valid only for a stated range of the input scale; the specification states
the range and the compiler refuses a model outside it **[design]**. Finding 4 `[V]`: without I-BERT's 16-bit requantization
between `exp` and the normalization, `floor(2^32 / sum)` is 0 for every row at int8's usual scale (1/127), and the
softmax `exp`'s `c_int` is 0 from a scale of about 1.671 (every `exp_int` is then 0); GELU's erf collapses to 2 values at
a scale of 1/8. (Corrected 2026-11-03: this sentence first gave the `c_int` threshold to GELU; `INT-OPS-RESULTS.md`
measured it for the softmax.) So the softmax's requantization is a
fixed step of the program, not an option, and the ranges are part of the model image's checked header. The header also
carries, for each division by a constant `D` that is not a power of two, the largest numerator `N` the program can
produce, and the compiler refuses a model unless `N·(D − 1) < 2^k` for the shift `k` it uses (section 5).

## 7. Build plan, each step with its acceptance

1. **Prototype of the primitives** (Python integers): GELU, softmax and LayerNorm written as primitive sequences over
   4-lane int64 words, bit-equal to `ibert_int.py` at row widths 64, 128 and 768, with step counts, primitive against
   fused; then one transformer block at `d = 64`, sequence 16. Accept: a deterministic check under 120 s that ends in the
   sha256 of its own output, rerun by the lead. **Done** (section 5), including the rerun of softmax with `SHLV`.
2. **Specification** (`QVM-SPEC` revision 5, normative): the views, the opcodes of section 4 with exact semantics and
   `FAULT` conditions, the parameter-word format, the range header, the compiler's half-to-even mean. Accept: a read-only
   review by two model families finds no HOLD. **Drafted** as `QVM-SPEC-rev5.md` on 2026-11-03; its conformance vectors
   were derived by hand and cross-checked by the author with a one-off computation over v1's `qvm.py` primitives.
   **Reviewed** (status 2026-11-03, 18:29 UTC): four slices, three of them read by both families; no HOLD stands,
   and every finding is disposed in `review-rev5/REV5-DISPOSITIONS.md`.
3. **Second implementation**, written from the specification alone by a different author, and test vectors from it.
   Accept: every arithmetic row, decoding verdict, state and wrong successor agrees with the reference.
   **Status 2026-11-03:** the reference is `qvm2/qvm2.py` (19 tests; its mutation probe kills 45 of 45, receipt
   `qvm2/mutation/QVM2-REF-RECEIPT-run4.json`). The implementation written from the specification alone by a different
   author is the Solidity verifier of step 4. The vectors are `vectors/qvm2-vectors*.json` (716).
4. **Solidity verifier** (`Qvm2TraceSpec.sol`), with mutants of every opcode and certificate check. Accept: all vectors
   agree, all mutants killed, a review round. **Status 2026-11-03:** all 716 vectors agree after one divergence, which
   the text settled for the reference; 93 of 93 mutants are killed, each by the vectors alone
   (`qvm2sol-compare/COMPARE.md`, `qvm2sol-mutation/QVM2SOL-MUT-RECEIPT-run2.json`). The review round is not done yet.
5. **A tiny transformer**, trained for the purpose and run on the machine end to end, with whole disputes through the hub
   and the gas measured. Accept: the machine's output equals the integer reference on every test input; a lying receipt
   is tainted and an honest one stands. **Status 2026-11-03:** the first half holds. On all 2,000 test inputs, three
   things agree: A's integer model, B's compiled program on the reference machine, and B's reading of the contract.
   One input was run through the Merkle machine with every step checked (`tiny/COMPARE.md`). The second half also
   holds, in `paper/v19-work` (a copy of the release with QVM v2 added; `V19-WORK.md` there). Whole disputes through
   v18.1's hub over that input's trace taint a lying receipt and slash its attester, and let an honest receipt stand.
   This holds for two lies, one at the last write of the answer and one at a softmax reciprocal mid-trace. A whole
   dispute over 7,135 steps takes 13 rounds, 32 transactions and about 6.6 million gas
   (`contracts/bench/GAS-RECEIPT-QVM2.txt`).

## 8. What v2 will not show

That a real accelerator computes these integers (Finding 3; untested on any GPU); that integer GELU and softmax keep a
useful model's accuracy beyond the one model measured; anything about encryption; that a large model fits the memory
or the step bound.
