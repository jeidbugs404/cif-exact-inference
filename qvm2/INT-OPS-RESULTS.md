# Exact integer restatements of I-BERT's GELU, softmax and LayerNorm

v19 design notes, 2026-11-03. Adds three files to this directory: `ibert_int.py`,
`check_ibert_int.py`, `INT-OPS-RESULTS.md`. Nothing already here was modified
(`NOTES.md`, `fp32_vs_int_layernorm.py`, `upstream/` untouched).

Tags: `[V]` printed by `check_ibert_int.py` (the run is quoted verbatim below, with its
sha256); `[I]` inference or reading of the source, not measured.

## What was built

`ibert_int.py` restates, in Python `int` arithmetic only, the inference-time integer
paths of `upstream/ibert-quant_modules.py` @1b09c759 (sha256
`68911894e974f8a64b0ce320b65e438637c44037f18c6aff8db676ea75f24391`):

| reference | function here | restates |
|---|---|---|
| `IntGELU.int_erf` (534-557) | `int_erf` | sign, clip at `-b_int`, `t**2 + c_int`, `floor(/2**14)` |
| `IntGELU.forward` (560-575) | `gelu` | `x_int * (erf_int + shift_int)` |
| `IntSoftmax.int_polynomial` (616-623) | `int_polynomial` | `r*(r + b_int) + c_int`, no rounding |
| `IntSoftmax.int_exp` (625-636) | `int_exp` | clamp at `n*x0_int`, `q = floor(x/x0_int)`, `r`, `<< 2**(n-q)`, clamp at 0 |
| `IntSoftmax.forward` (638-659) | `softmax_row` | row max, `floor(2**32/sum)`, `floor(·/2**(32-output_bit))` |
| `IntLayerNorm.forward` (471-487), `shift = 0` | `layernorm_row` | integer mean (round half to even), `y**2`, `isqrt`, `floor(2**31/std)`, `floor(y*factor/2)` |

Each op takes input integers plus integer constants. Constants are produced once, at
compile time, by `constants_gelu(scaling_factor)`, `constants_softmax(scaling_factor)`
and `constants_layernorm(feature_dim)`: the reference's own float formulas evaluated in
float64 and floored, returned as ints. `Widths` records the largest absolute value of
every intermediate so widths can be measured; it also counts elements where floor and
truncation disagree.

Excluded on purpose, and named in the module docstring: the calibration-dependent
`QuantAct(16)` requantisation that `IntSoftmax.forward` performs between `int_exp` and
the normalisation (it is a function of running activation statistics, not of the
scaling factor), and every dequantised float output.

`check_ibert_int.py` runs the three checks and two regime scans of sections 0-7 below.
Fixed seeds (11 GELU, 12 softmax, 19 LayerNorm), rows of width 768 (GELU, LayerNorm)
and 128 (softmax), 200 rows per cell; every number printed comes from the run, and the
run prints the sha256 of its own output.

## Command

```
cd <directory containing check_ibert_int.py>
timeout 120 python3 check_ibert_int.py
```

Exit status 0; about 3.3 s; peak memory well under 100 MiB (200x768 int lists).

## Output, verbatim

```text
I-BERT integer ops: exact restatement checks (v19 design, QVM v2)
python 3.12.3, numpy 2.4.3
reference upstream/ibert-quant_modules.py @1b09c759, sha256 68911894e974f8a64b0ce320b65e438637c44037f18c6aff8db676ea75f24391
integer path ibert_int.py (Python int only, no float); replay numpy float64/float32
IntGELU lines 501-575, IntSoftmax lines 578-659, IntLayerNorm lines 385-498
== 0. purity of the integer path (AST scan of ibert_int.py) ==
  functions scanned: 9 of 12 (div_floor, div_trunc, div_round_half_even, int_erf, gelu, int_polynomial, int_exp, softmax_row, layernorm_row)
  float literals: 0   '/' operators: 0   '**' operators: 0
constants: 34 (op, scaling_factor) pairs, float32 arithmetic (the reference's tensors) vs float64 then floor:
  pairs that differ: 9 of 34
  DIFFERS gelu    sf=5.96046e-08  float32=(-41971896, -1949235205373952, -118971875328) float64=(-41971894, -1949235304851819, -118971881400)
  DIFFERS softmax sf=5.96046e-08  float32=(-11628288, 45421376, 785910429908992) float64=(-11628289, 45421374, 785910432562669)
  DIFFERS gelu    sf=1.52588e-05  float32=(-163953, -29742968832, -1815367) float64=(-163953, -29742970350, -1815367)
  DIFFERS softmax sf=1.52588e-05  float32=(-45423, 177427, 11992041472) float64=(-45424, 177427, 11992041512)
  DIFFERS gelu    sf=0.000244141  float32=(-10248, -116183472, -7092) float64=(-10248, -116183478, -7092)
  DIFFERS gelu    sf=3.05185e-05  float32=(-81974, -7435288576, -453815) float64=(-81974, -7435288753, -453815)
  DIFFERS softmax sf=3.05185e-05  float32=(-22711, 88710, 2997827328) float64=(-22711, 88710, 2997827396)
  DIFFERS gelu    sf=0.000244148  float32=(-10247, -116176384, -7091) float64=(-10247, -116176387, -7091)
  DIFFERS softmax sf=0.000244148  float32=(-2839, 11088, 46841052) float64=(-2839, 11088, 46841053)
  immediates used by every check below: the float64 ones (ibert_int.constants_*)

== 1. IntGELU: exact integers vs line-by-line replay of the reference ==
rows=200 width=768 seed=11, x_int uniform on [lo,hi]; constants from constants_gelu(sf) evaluated in float64
cell                      sf   b_int       c_int    shift    erf#  y range  f64eq   f32r   f32e   f32max
g1 int8 |x|<=1    0.00787402    -318     -111695       -7      10 -1524..412    yes      0      0        0
g2 int8 |x|<=4     0.0314961     -80       -6981       -1       2 -254..127    yes      0      0        0
g3 int16 |x|<=1   3.05185e-05  -81974 -7435288753  -453815   59373 -24897775581..4980917565    yes    200 150114    33134
g4 int16 |x|<=8   0.000244148  -10247  -116176387    -7091   11493 -464701594..9732750    yes    200  59899     9609

== 2. IntSoftmax: exact integers vs the reference replay ==
rows=200 width=128 seed=12, x_int uniform on [lo,0], row max subtracted
cell names give the input range and scaling factor
cell                       x0_int   c_int     exp_int_sum range  factor zero-r  f64eq   f32r   f32e   f32max sum relerr omax
s1 int8 |x|<=127 sf=1/127     -89   45034 3601111034363904..4289655495196672    0..0      0    yes      0      0        0  0.00e+00    0
s2 int8 |x|<=127 sf=1          -1       2 2340998504..14014172482    0..1      0    yes      0      0        0  1.32e-07  128
s3 int8 |x|<=127 sf=1.5        -1       1 1170499252..7007086241     0..3      0    yes      0      0        0  1.32e-07  192
s4 int8 |x|<=127 sf=8          -1       0         n/a (sum = 0)     n/a    200    n/a    n/a    n/a      n/a       n/a    -
s5 int16 |x|<=32767 sf=1       -1       2 2147483902..4294967548     0..1      0    yes    180    182      128  1.47e-07  128
s6 int16 |x|<=32767 sf=8       -1       0         n/a (sum = 0)     n/a    200    n/a    n/a    n/a      n/a       n/a    -

== 3. IntLayerNorm (shift=0): exact integers vs the reference replay ==
rows=200 width=768 seed=19, x_int uniform on [-R,R); mean rounded half-to-even
cell            R  ties floor-moved  f64eq f32 rows  elems   f32 max notes r  notes e notes max
l1 R=2^8      256     0       18608    yes      179  68884       134     179    68884       134
l2 R=2^10    1024     1       17583    yes      176  61929       521     176    61929       521
l3 R=2^11    2048     0       16813    yes      182  63881      1053     182    63881      1053
  exact mean ties: a row of 384 k's and 384 (k+1)'s has sum 768k+384, mean k+1/2
     k  half-even torch.round      half-up     match 
     0          0          0            1       yes half-up would give +1
    -1          0          0            0       yes half-up agrees
     2          2          2            3       yes half-up would give +3
    -3         -2         -2           -2       yes half-up agrees
     5          6          6            6       yes half-up agrees
    -6         -6         -6           -5       yes half-up would give -5

float64 replay envelope: largest |intermediate| in any cell = 4289655495196672 (s1 int8 |x|<=127 sf=1/127:exp_int_sum);
  2**53 = 9007199254740992, so every float64 replay above holds integers exactly

== 4. Widths: largest |intermediate| over all inputs of sections 1-3 ==
bits = two's-complement width covering [-v,+v]; lane = 32 if bits <= 32 else 64
intermediate                        max |value|  bits  lane flag
softmax.exp_sum                4289655495196672    53    64 >31 bits
softmax.big                      48354889302016    47    64 >31 bits
softmax.exp_int                  48354889302016    47    64 >31 bits
gelu.y_int                          24897775581    36    64 >31 bits
gelu.t_squared                       6719736676    34    64 >31 bits
gelu.poly                            5013959904    34    64 >31 bits
softmax.num                          3221225472    33    64 >31 bits
ln.var                               1163316872    32    32 >31 bits
ln.y_times_factor                     144423279    29    32 
ln.out                                 72211639    28    32 
ln.y_squared                            4631104    24    32 
gelu.erf_plus_shift                      759843    21    32 
ln.factor                                552762    21    32 
gelu.shift_int                           453815    20    32 
gelu.erf_out                             306028    20    32 
ln.total                                  82672    18    32 
gelu.t                                    81974    18    32 
softmax.poly_out                          45034    17    32 
ln.std                                    34107    17    32 
gelu.abs_x                                32767    16    32 
gelu.clip                                 32767    16    32 
softmax.x_minus_max                       32749    16    32 
softmax.poly_z2                           22440    16    32 
ln.y                                       2152    13    32 
softmax.poly_z                              343    10    32 
softmax.out                                 192     9    32 
softmax.xc                                  127     8    32 
ln.mean                                     108     8    32 
softmax.r                                    88     8    32 
softmax.q                                    30     6    32 
softmax.sh                                   30     6    32 
softmax.factor                                3     3    32 
intermediates above 31 bits: 8 of 32; above 32 bits (64-bit lane): 7
  gelu     intermediates  9, widest gelu.y_int = 36 bits (24897775581)
  softmax  intermediates 14, widest softmax.exp_sum = 53 bits (4289655495196672)
  ln       intermediates  9, widest ln.var = 32 bits (1163316872)

== 5. IntGELU regime: erf grid size, |a|*(sf/k)^2*2^n value units per LSB ==
          sf      erf LSB erf_int(0)   distinct     y(127)
  0.00787402     0.146686          0         13      -1524
    0.015625     0.577611          0          4       -508
     0.03125      2.31044          0          2       -254
   0.0314961      2.34697          0          2       -254
       0.125      36.9671          0          2       -254
        0.25      147.868          0          2       -254
  an erf LSB above 1.0 cannot resolve erf at all (range [-1,1]); the op then
  saturates to a couple of values and the GELU curve is lost.

== 6. IntSoftmax regime: one division floor(2^32/sum), no QuantAct ==
peaked row = [0,-1,...,-127]; flat row = [0]*128; totals from int_exp
        sf   x0_int          c_int         peak sum     factor         flat sum   factor
0.00787402      -89          45034 3926107988426752          0 6189425830658048        0
       0.5       -2             11      38654706376          0    1511828488192        0
       0.7       -1              5      10737418720          0     687194767360        0
         1       -1              2       4294967488          0     274877906944        0
       1.5       -1              1       2147483744          1     137438953472        0
         2       -1              0                0          -                0        -
         4       -1              0                0          -                0        -
         8       -1              0                0          -                0        -
        16       -1              0                0          -                0        -
        64       -1              0                0          -                0        -
  c_int = floor(2.7923/sf^2) reaches 0 at sf > 1.6710: every exp_int is 0 and
  the reference divides 2^32 by 0.  factor = floor(2^32/sum) reaches 0 (all
  outputs 0) as soon as sum >= 2^32, which any sf below about 1 causes.

== 7. Where floor and truncation toward zero disagree (elements counted) ==
a verifier that truncates instead of flooring gets these wrong
op / rounding site           elements  of elements
gelu.floor_moved               307274       614400
ln.floor_moved                  53004       460800
softmax.floor_moved                 0       102400
softmax never differs: exp_int >= 0 and factor >= 0, so floor == truncation

sha256 of the 133 output lines / 9914 bytes above: 0e6e88ce4df2e57ca20c51a1e63389b8441a13e60706e6ead4db053f3784e959
(the hash covers every line printed before this one, each terminated by newline)
```

## Design consequences for QVM v2

**1. Which intermediates need 64-bit lanes.** `[V]` 8 of 32 measured intermediates exceed
31 bits and 7 need more than 32, all in the two nonlinear ops. Widest per op: softmax
`exp_int_sum` 53 bits, GELU `y_int` 36 bits, LayerNorm `var` 32 bits. Concretely:

| op | intermediate | bits | lane |
|---|---|---|---|
| softmax | `exp_sum` (row reduction) | 53 | 64 |
| softmax | `exp_int`, `exp_int << (n-q)` | 47 | 64 |
| softmax | `exp_int * factor` | 33 | 64 |
| GELU | `y_int = x_int*(erf+shift)` | 36 | 64 |
| GELU | `t*t`, `poly` | 34 | 64 |
| LayerNorm | `var` (sum of y²) | 32 | 32 (fits signed 32-bit; only the 31-bit flag fires) |
| LayerNorm | `y*factor` | 29 | 32 |

So QVM v2 can keep `DOT` in 32-bit lanes but its GELU and softmax steps need a 64-bit
multiply/shift lane; the softmax row sum needs a 64-bit accumulator, and at int16 input
scales even 64 bits is not implied by the algorithm — the bound depends on the scaling
factor `[V]` (`gelu.y_int` at sf = 1/32767 reaches 2.5·10^10 from a constant `shift_int`
of -453815 alone). `[I]` A QVM v2 spec should therefore bound the scaling factor, or fix
`n`, rather than let the width follow the calibration.

**2. Where rounding of negatives matters.** `[V]` floor moves the result on 307,274 of
614,400 GELU elements and 53,004 of 460,800 LayerNorm elements; on softmax, 0 of 102,400
(everything there is non-negative, so floor and truncation coincide). `[V]` LayerNorm's
mean is round-half-to-**even** (`torch.round`): a row of 384 k's and 384 (k+1)'s has
mean k+½, and the exact rule differs from round-half-up in 3 of 6 tested k. `[I]` A
verifier that implements truncation-toward-zero, or round-half-up, is wrong on ordinary
inputs, not on edge cases.

**3. Which constants become immediates.** `[V]` 9 of 34 (op, scaling_factor) pairs give
different integers when the reference's float32 tensor arithmetic is imitated instead of
float64: e.g. GELU `c_int` = -7435288576 (float32) vs -7435288753 (float64) at
sf = 1/32767, and softmax `x0_int` = -45423 vs -45424 at sf = 2^-16. `[I]` The
immediates must be defined by an exact rule (float64 then floor, as here) and baked in;
they cannot be inherited from a float32 implementation, and an off-by-one in `x0_int`
shifts every `q` in a row.

**4. The softmax's single division is load-bearing, and the excluded step is not
optional.** `[V]` With no requantisation, `c_int = floor(2.7923/sf^2)` reaches 0 at
sf > 1.6710, and then every `exp_int` is 0 and the reference divides `2**32` by 0; and
`factor = floor(2**32/sum)` reaches 0 (all outputs 0) as soon as `sum >= 2^32`, which any
sf below about 1 causes. `[V]` In the measured cells, int8-typical sf = 1/127 gives sums
around 4·10^15 and factor 0 for every row; only sf near 1 yields outputs with more than
a couple of levels (max 192 at sf = 1.5). `[I]` The reference's 16-bit `QuantAct` between
`int_exp` and the normalisation is what makes the op usable at real calibration scales;
QVM v2 must specify that rescaling as a fixed integer step of its own, since it cannot
depend on running statistics and still be checkable one step at a time.

**5. GELU's erf grid.** `[V]` One erf LSB is `|a|(sf/k)^2·2^14` in value units: 0.147 at
sf = 1/127 but 2.31 at sf = 1/32 and 36.97 at sf = 1/8, where `erf_int` collapses to 2
distinct values over the whole input range. `[I]` The op is only meaningful for
sf <= ~0.0145 (LSB <= 1); a QVM v2 constant set must be chosen per scaling factor and
rejected outside that band.

**6. float32 cannot be the oracle, and float64 only inside an envelope.** `[V]`
LayerNorm in float32 differs on 179/176/182 of 200 rows, up to 1,053 — reproducing
NOTES.md Finding 1 exactly (134, 521, 1,053), including the variant with an exact integer
mean. GELU at int16 scales differs on 150,114 of 153,600 elements, up to 33,134. Softmax
differs only where the float32 sum crosses `2**32` (180 of 200 rows, difference 128, one
whole output level), its sum's relative error being ~1.3·10^-7. `[V]` The float64 replay
holds integers exactly only because the largest intermediate, 4.29·10^15, is below 2^53
(a 2.1× margin, asserted per cell); `[I]` at int16 scales with small scaling factors even
float64 would not, so the integer path — not any float replay — has to be the definition.

**7. Consequence for the step model.** `[I]` Every op here is a short straight-line
integer program plus two row reductions (max and sum) and one integer square root; a
QVM v2 instruction set needs `MUL` in 64 bits, arithmetic `SHR` (floor, not truncate),
`ISQRT`, `MAX`/reduce-max, `CLAMP`, and one exact division `floor(2**k/x)`. The
`constants_*` outputs are the only values that must be identical across the prover, the
verifier and every implementation, so they belong in the statement, not the witness.

## Caveats

- No torch is installed here; the replays are numpy re-implementations of the
  reference's lines, faithful in dtype and operation order but not bit-identical to a
  real torch run in their summation order. `[V]` The float64 replay is order-independent
  where it matters: every intermediate stays below 2^53, so its sums are exact whatever
  the order.
- The float32 replay uses the float64-derived immediates, so the divergence measured in
  section 1-3 is divergence of the *arithmetic*, not of the constants; section 0
  measures the constants separately.
- Section 6's flat-row column is a synthetic worst case (128 equal maxima), not a
  calibrated softmax input.
- The excluded `QuantAct` step means the softmax results here are the reference's
  algorithm minus one calibration-dependent rescaling; nothing here should be read as
  I-BERT's end-to-end softmax numerics.
