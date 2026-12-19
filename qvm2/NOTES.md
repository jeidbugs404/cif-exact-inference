# v19 design notes: exact integer transformer operations for QVM (working notes, 2026-11-03)

Status: research notes for the step after v18. Nothing here is built. Tags: `[V]` verified by the author against the
pinned source or by a script in this directory; `[C]` a claim not yet checked; `[I]` the author's inference.

## Sources

- **I-BERT** (Kim, Gholami, Yao, Mahoney, Keutzer; ICML 2021; arXiv 2101.01321). The reference implementation is
  `kssteven418/I-BERT` (the first author's repository, MIT), branch `ibert` at
  `1b09c759d6aeb71312df9c6ef74fa268a87c934e` (2021-05-08). A copy is in `upstream/ibert-quant_modules.py`, sha256
  `68911894e974f8a64b0ce320b65e438637c44037f18c6aff8db676ea75f24391`. Fetched through the lab's read-only GitHub path.
  - `IntGELU` (lines 501-575): erf by the second-order polynomial `a(x+b)^2 + c` with `a = -0.2888`, `b = -1.769`, the
    input clipped at `-b`, sign restored, then a right shift by `n = 14` `[V]`.
  - `IntSoftmax` (lines 578-659): the row maximum subtracted; `exp` by the decomposition `x = q·(-ln 2) + r`, with
    `q ≤ n = 30`, a second-order polynomial in `r` (coefficients 0.35815147, 0.96963238, 1), and a shift by `n - q`; the
    sum is divided once as `floor(2^32 / sum)` and each term scaled to `output_bit` bits `[V]`.
  - `IntLayerNorm` (lines 385-498): integer mean (rounded), squared deviations summed (the reference asserts the sum is
    below 2^32, line 482), `std = floor(sqrt(var))`, `factor = floor(2^31 / std)`, `y = floor(y·factor / 2)` `[V]`.
    Lines 484-485 say: "To be replaced with integer-sqrt kernel that produces the same output" above a `torch.sqrt`
    `[V]`.

## Finding 1: the reference is not a bit-exact oracle `[V]`

The PyTorch reference holds its "integers" in floating-point tensors: `x_int = x / scaling_factor`, then `torch.floor`,
`torch.sqrt` and floating division on them. Float32 represents every integer only up to 2^24, and the products and sums
above exceed that.

`fp32_vs_int_layernorm.py` repeats the reference's normalisation (lines 471-487, shift 0) in numpy float32 and compares it
with exact integer arithmetic (`math.isqrt`, floor division). It uses synthetic rows, 768 wide, kept inside the
reference's own 2^32 variance bound, with seed 19. The output sha256 is `d7c96d79…`.

| input range | rows that differ | elements that differ | largest difference |
|---|---|---|---|
| ±2^8 | 179 of 200 | 68,884 of 153,600 | 134 |
| ±2^10 | 176 of 200 | 61,929 of 153,600 | 521 |
| ±2^11 | 182 of 200 | 63,881 of 153,600 | 1,053 |

Most of the difference comes from summing the variance in float32: `std` moves, so `factor` moves, so every output in
the row moves `[I]`.

**Consequence.** A QVM v2 specification can take I-BERT's *algorithms* and constants, but it must define its own integer
semantics: widths, rounding, the integer square root, and overflow. It cannot cite I-BERT's outputs as ground truth. The
oracle is QVM's own second implementation, as in v18.

## Finding 2: integer accumulation is order-independent `[I]`, which is the bridge to real hardware

QVM's `DOT` adds modulo 2^32. Addition modulo 2^32 is associative and commutative, so every reduction order (tiling,
split-K, warp shuffles) gives the same bits, unlike a float reduction.

An int8 GEMM on an accelerator therefore matches `DOT` exactly if the following hold:
1. it accumulates in 32 bits and wraps rather than saturates;
2. it applies the offsets as the specification does;
3. it does not requantize inside the kernel with different rounding.

None of these had been checked on any vendor kernel when this was written; Finding 3 checks them on one CPU.

## Finding 3: on this CPU, three of four int8 engines are not exact; the fourth is `[V]`

`cpu_int8_gemm_vs_dot.py` (sha256 `af2be18ae5058d24…`, output `cpu_int8_gemm_vs_dot.out.txt`, whose last line is the
sha256 `555ffcee8c6280fd…` of the lines above it) ran on a CPU host (AMD Ryzen 7 7730U, AVX2, no VNNI) with the lab's
CPU wheel of torch 2.14.0. Deterministic, seed 18.

- `torch._int_mm` (int8 × int8 → int32) equals the exact sum reduced modulo 2^32 on every element: random operands,
  -128 × -128 at K = 4,096, and K = 131,200, where every exact sum exceeds 2^31 and the kernel wraps as `DOT` does.
- `torch.ops.quantized.linear` (uint8 activations, symmetric int8 weights, float requantization) on the `x86`, `fbgemm`
  and `onednn` engines does **not** accumulate exactly. With x = 255 and w = 127 everywhere (K = 64) the exact output is
  250 and the kernels give 126. On random operands 199 of 512 outputs differ, by up to 28. On all three engines, in every
  case, all 512 outputs equal a model in which adjacent products are summed in saturating int16 (x86 `vpmaddubsw`)
  before the 32-bit sum. With 7-bit weights (in [-64, 63], PyTorch's `reduce_range`) no pair can saturate and every
  output is exact.
- The `qnnpack` engine is exact in every case.

**Consequences for QVM `[I]`.**
1. "int8 inference" does not name one function. The same model and inputs give different integers on different engines
   of the same library on the same machine. A trace producer must name its kernel, and the kernel must be one that is
   exact for the whole operand range, or the compiler must restrict the operands (7-bit weights) to a range where that
   kernel is exact.
2. The saturating kernels are deterministic. They are consistent but not exact: a verifier that checks exact arithmetic
   would rule against an honest executor that used one. An honest executor must use an exact kernel.
3. Exactness is cheap to test and to falsify: a model of the kernel's arithmetic (here, saturating pairs) predicts every
   output bit for bit, and one adversarial input distinguishes it from the exact sum. A conformance suite for trace
   producers should include such inputs.
4. This is one CPU and one library. It says nothing about GPU int8 tensor cores (CUTLASS, cuBLASLt) or Intel XMX
   `[C]`; that check needs an accelerator and a booked window.

## Finding 4: exact integer GELU, softmax and LayerNorm, and what they need from the machine

`ibert_int.py` (sha256 `9f3745d6825b156b…`) restates I-BERT's `IntGELU`, `IntSoftmax` and `IntLayerNorm` in Python
integers only, with every constant derived in float64 and floored to an integer immediate. `check_ibert_int.py` (sha256
`3befc11f6c7f6558…`) checks it; its output is quoted verbatim in `INT-OPS-RESULTS.md`, and its last
line is the sha256 `0e6e88ce4df2e57c…` of the 133 lines above it. Written by a DeepSeek V4.1 worker (`V19IntOps`); the lead
re-ran it (exit 0, 3 s) and got the same hash, and checked that every output line appears in the results file.

- `[V]` The integer path has no float literal, `/` or `**` (an AST scan). Replayed line by line in float64 it gives the
  same integers on every element tested (GELU 614,400, softmax 102,400, LayerNorm 460,800), because every intermediate
  stays below 2^53; the largest is 4,289,655,495,196,672, a margin of about 2.1.
- `[V]` Replayed in float32, LayerNorm reproduces Finding 1's differences exactly (up to 134, 521 and 1,053); GELU at
  int16 scales differs on 150,114 of 153,600 elements; softmax differs by one whole output level on 180 of 200 rows
  wherever the float32 sum crosses 2^32.
- `[V]` 9 of 34 constant sets come out different when derived in float32 instead of float64 (GELU `c_int` -7,435,288,576
  against -7,435,288,753 at sf = 1/32767).
- `[V]` 8 of 32 intermediates exceed 31 bits: softmax's row sum needs 53, its `exp_int` 47, GELU's product 36. DOT can
  keep 32-bit lanes; GELU and softmax cannot.
- `[V]` Floor and truncation differ on 307,274 of 614,400 GELU elements, and LayerNorm's mean rounds half to even
  (`torch.round`'s rule; half-up differs on 3 of 6 constructed ties). The rounding of negatives is ordinary, not an edge
  case.
- `[V]` Without the 16-bit requantization I-BERT inserts between `int_exp` and the normalization, the softmax's factor
  `floor(2^32 / sum)` is 0 for every row at int8's usual scale (sf = 1/127), and `c_int` is 0 above sf = 1.671. GELU's
  erf has a resolution of 2.31 output units at sf = 1/32 and collapses to 2 values at sf = 1/8.

**Consequences for QVM v2 `[I]`.**
1. The machine's integer semantics, not any float replay, is the definition: float32 fails, and float64 holds only below
   2^53, which int16 scales can exceed.
2. Constants are immediates fixed by an exact rule (float64, then floor), stated in the model image, and the same for
   every implementation. A float32-derived constant is a different model.
3. The instruction set needs a 64-bit lane for multiply and shift, an arithmetic shift right that floors, an integer
   square root, a row maximum, a row sum into 64 bits, a clamp, and one exact division `floor(2^k / x)`.
4. Softmax's requantization must be a fixed integer step of the specification, and each operation's constant set is
   valid only in a stated range of scaling factors, refused outside it.

## Open design questions (for QVM v2; see also PQ-0234)

- **Instruction set.** Should GELU, exp and the integer square root be fused instructions (each verified as one step), or
  sequences of a few primitive integer instructions (MUL, ADD, SHIFT, CLAMP, MAX, ISQRT)? Fused instructions mean fewer
  steps and more verifier code; primitives mean a smaller trust root and longer traces.
- **Row reductions.** Softmax and LayerNorm need a whole row: its maximum, its sum, its variance. Over 32-byte words that
  is either many steps (one word at a time, carrying an accumulator) or a wider operand with longer proofs.
- **Trace length and memory.** QVM v1 has 2^24 words (512 MiB) and at most 2^32 - 1 steps. A model of n parameters needs
  about n/32 DOT steps per token at 32 pairs a step, plus the nonlinear steps `[I]`. A 1-billion-parameter model is about
  3·10^7 steps per token and does not fit in memory. A larger tree (depth 30 or more) costs about 32 more bytes of proof
  per level per operand `[I]`.
- **What to claim first.** A tiny transformer (one or two layers, a few thousand parameters) runs end to end with exact
  traces and whole disputes, as v18 did for the digit classifier. Scale is a separate result.
