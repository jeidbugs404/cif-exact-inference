# S2 verified by the lead: the two-block small transformer, compiled and checked three ways

## The model (author A, `small/A2/`)

- **Configuration** (`SMALL-INT-SPEC.md` section 1): n = 16, d = 64, f = 256, V = 32, K = 8, L = 2. Trained in
  CPU-only integer-friendly form on the same token task family as the tiny transformer; quantised to int8 weights with
  s32 biases and per-block requantisation records.
- **Files.** `model/model-int.json` (343,496 B, sha256
  `6984779313c51d99d849684d3d7a7078645f1380cfa491d20e40401497c0709e`), `model/int-outputs-test.json` (2,000 × 8 int8
  logits, sha256 `9949f5367507cdd8a03c6ad29f8b4c7b13d3753014e44f29ceda68fbdc37485b`), and the integer reference
  `small/A2/int_ref.py`, whose `forward` agrees element for element with the contract author's independent
  `spec_oracle.forward` on the trained model.
- **Test inputs.** The third return value of `small/A2/task.py` `datasets()`; pure Python, no numpy.

## The compiler (author B, `small/B2/`)

- `compile_small.compile_model(model)` returns the QVM v2 image and its phase table; `run_small.run_fast(image, inputs)`
  runs it on the Python QVM v2 reference.
- **Trace:** 101,619 steps per input, one step count for every input, 105,334 image words, terminal HALT. The program is
  14.24× the tiny transformer's 7,135 steps.
- **The bug found and fixed in this release.** `add_constants` registered the feed-forward up-projection's weights and
  biases (`f1.W.*`, `f1.bias.*`) under names without a block index, inside the per-block loop, and `Assembler.const`
  silently replaced an existing name. With two blocks, block 0 therefore ran block 1's `f1`: the program disagreed with
  its own oracle on all 2,000 sequences. The fix gives every such constant a `b%d.` prefix and makes `Assembler.const`
  raise when a name is re-registered with different bytes.
- **Why the random-model acceptance missed it.** In the random models the feed-forward path does not reach the output:
  swapping `f1` between blocks changed 0 of 60 oracle outputs at L = 2 and at L = 4. `accept_random.py` now reports
  that count per configuration and includes a configuration where the path is live (`f2live`: 200/200 changed).
  Random rows after the fix: L = 2 (101,619 steps), L = 4 (201,939), n=32/d=128/f=512/L=3 (902,885) and the `f2live`
  row, all PASS at 200 inputs, 0 mismatches, 0 traps, 0 faults.
- **Tiny configuration unchanged.** `accept_tiny.py`: 2,000 inputs, 0 mismatches, 0 traps, 0 faults, 7,135 steps,
  7,583 image words — the v19 outputs exactly.

## The three-way check (`small/three-way-r2/`)

Run by the lead on B2's fixed compiler, image sha256 `c3024419119a69f4cd66558a5deee9161f05edab349469f41ac5fbdb4087c4bc`:

| pair | result |
|---|---|
| B2's program on the Python QVM v2 reference vs A2's `int-outputs-test.json` | **2,000 / 2,000**, 0 traps, 0 faults, 2,000 classified correctly (597 s, 6 workers) |
| native engine `qvm2 batch` vs A2's outputs | **2,000 / 2,000** (34 s) |
| native engine vs the Python reference | **2,000 / 2,000** (52 s) |

Verdict PASS (`results/three-way-result-r2.json`). Three implementations written by different authors — A2's integer
model code, B2's compiler with the Python reference, and the native Rust engine — agree on every input, so the image
really is the trained model's computation.

## What this release does and does not claim

- **Does:** a two-block, width-64 integer transformer compiles to QVM v2 and executes in 101,619 steps; three
  implementations agree on all 2,000 test inputs; the tiny configuration's behaviour is unchanged.
- **Does not:** scale. This is still a small model on a toy task; nothing here is evidence about a production-size
  transformer, and the trace length grows linearly with parameters under this straight-line encoding.
- **Known gap, not in this release:** the compiler refuses, rather than supports, widths that are multiples of 4 but not
  of 8 (`d % 8 != 0`), and some of its own unit-test harnesses decode words with the wrong lane width; both are recorded
  in `results/B2-RESULTS-B2.md` ("Left for the continuation") and must be fixed before the compiler's configuration
  range can be claimed as complete.
