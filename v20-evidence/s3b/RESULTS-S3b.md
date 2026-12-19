# S3b: the small trained transformer's trace disputed at scale (lead, 2026-11-04)

Run 23:26:44–23:27:54Z on a CPU host by the lead, with the one-command path rehearsed earlier
(`scratch-dryrun/DRYRUN.md`). Nothing here is copied from the rehearsal: every figure below comes from
`s3b-final-20261104T232644Z.log` (sha256 `bc08f5e6…`) and the two receipts it recorded.

## Inputs

- **Image.** `small/three-way-r2/small-image.json`, sha256 `c3024419119a69f4cd66558a5deee9161f05edab349469f41ac5fbdb4087c4bc`:
  A2's trained model (`model-int.json` `6984779313…`, dims n=16 d=64 f=256 V=32 K=8 L=2) compiled by B2's compiler
  (`small/B2/compile_small.py` `ded1ee14…`, the fix for the per-block `f1` name collision). 101,619 steps per input,
  105,334 image words, one step count for all 2,000 inputs.
- **Three-way agreement on that image (lead, `small/three-way-r2/three-way-result.json`):**
  - B2's program on the Python QVM v2 reference = A2's `int-outputs-test.json`: **2,000/2,000**, 0 traps, 0 faults,
    597 s with 6 workers; 2,000 classified correctly;
  - native engine `qvm2 batch` vs A2: **2,000/2,000** (34 s);
  - native engine vs the Python reference: **2,000/2,000** (52 s).
  - Verdict PASS. So the image is the trained model's computation, not merely a valid program.
- **Engine.** `qvm2-engine/target/release/qvm2` `baf69fe5…` (has `gen-dispute`).

## Fixtures

| fixture | sha256 | indices | k | true → claimed class | lie |
|---|---|---|---|---|---|
| `vectors/small-dispute.json` | `075c6458…` | 19 | 101,618 | 5 → 6 | last step, op 4 (REQUANT) |
| `vectors/small-dispute-mid-RECIP.json` | `2a162293…` | 18 | 50,920 | 5 → 5 | step 50,920, op 27 (RECIP) |

Each fixture's `sha256` records the image sha, so the provenance is checkable. Both were written by
`qvm2 gen-dispute` (3–4 s each, peak RSS 88 MB). The mid fixture's lie does not change the answer, which is the point:
the dispute checks the computation, not the class.

`vectors/small-opsteps.json` (`43b19ac5…`): the first true transition of each of the 18 state kinds, states from
`qvm2 state`, each transition checked by the Python reference's `qvm2.verify_step`. The generator
(`gen_opsteps_engine.py` `54a0308c…`) reproduces the released `tiny-opsteps.json` exactly on the tiny image (kinds,
counts, steps, all 18 transitions), so the method is pinned to a released artifact.

## Whole-suite run

`forge test --offline` in `s3/b/contracts`: **23 suites, 333 passed, 0 failed** — the release's 327 plus the six small
ones (`Qvm2SmallT3Test`, `Qvm2SmallMidT3Test`, three tests each). The released tier-3 dispute tests needed no change:
they read `../vectors/<fixture>` and a `_classes()` hook, which the S3b work copy added (behaviour-neutral on tiny,
checked in `PREP.md`).

## Gas, measured per transaction (`--isolate`)

| bench | steps | rounds | transactions | gas, all transactions | largest transaction | vs tiny |
|---|---|---|---|---|---|---|
| tiny, last-write lie | 7,135 | 13 | 32 | 6,643,623 | 841,339 | — |
| **small, last-write lie** | 101,619 | **17** | **40** | **8,122,975** | **848,045** | +22.3% gas, +0.80% largest |
| small, same, honest receipt vs lying challenger | 101,619 | 17 | 40 | 8,148,252 | 848,011 | |
| **small, mid-RECIP lie** | 101,619 | **16** | **38** | **7,809,888** | **848,033** | |
| small, mid-RECIP, honest receipt vs lying challenger | 101,619 | 16 | 38 | 7,835,609 | 847,987 | |

The trace is 14.24× longer and a whole dispute costs 22% more: rounds grow with log2 of the length
(⌈log2 101,619⌉ = 17), not with length, and the largest single transaction is nearly unchanged (+0.8%), because each
round verifies one step whatever the trace's size. Per-round detail (challenge, defend, decide, settle, withdraw) is in
the receipts, which `record_gas.py` wrote with the command, forge version and the sha256 of every file the numbers
depend on: `contracts/bench/GAS-RECEIPT-QVM2-SMALL.txt` (`435e8776…`), `-SMALL-MID.txt` (`6df8bca1…`).

**Harness note.** Both small benches hold two 101,620-state traces in the test contract's memory, which exceeds
forge's default per-test gas limit (2^30): under the default the second dispute dies with `EvmError: MemoryOOG` at
1.07e9 *test* gas. `record_gas.py` therefore passes `--gas-limit 9223372036854775807` for these two benches (a
per-bench `EXTRA` list; the receipt header records the full command). That limit is the harness's, not a transaction's:
every figure is one `--isolate` transaction, and under the same flag the two tiny benches reproduce their release
receipts exactly (`compare-gas.py`: equal, 22 figures each — checked in this run).

## What a release needs from this

1. `test/Qvm2Small.t.sol`, `bench/Qvm2SmallGas.t.sol`, the two small `record_gas.py` entries, the two fixtures, the
   opsteps file and the two receipts travel together; the receipts' provenance lists the files the numbers depend on.
2. The suite grows from 327 to 333 tests, so a release that carries this needs a fresh mutation run and its own
   §"counts" lines (the mutation scope is unchanged: these are additions, not edits to released tests).
3. `qvm/QVM-SPEC.md` and `qvm2/QVM-SPEC.md` must sit beside the contracts tree (the vector tests read them); a release
   already has them at those paths.

## Addendum (lead, 2026-11-06)

The shas above are the S3b work copy's receipts. The release tree carries the same two receipts recorded again: at
the merge (2026-11-05), and on 2026-11-06 after both verifiers' header comments changed (comments only;
`VERIFICATION.md` sections 1.5 and 9). Every logged figure equals the ones above; only forge's timings and the
hashed sources' sha256 differ. The release's receipts: `GAS-RECEIPT-QVM2-SMALL.txt` `15bda0d5…`,
`GAS-RECEIPT-QVM2-SMALL-MID.txt` `cf32a8ef…`.
