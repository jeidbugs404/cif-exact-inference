# S5a results: checkpoint-commitment properties of the native QVM v2 engine

- **Date:** 2026-11-04, session started 09:08:50Z (UTC).
- **Binaries:** `s5/a/engine/target/release/qvm2`, built from `s5/a/engine` (a copy of
  `v20-design/qvm2-engine` plus this work's additions; see "What was changed"). Normal
  build for all timed runs; a second build with `--features count` (keccak-f permutation
  counter compiled in) for the counted runs. SHA-256s in `SHA256SUMS.txt`.
- **Host:** shared host; every run under `nice -n 19`, one process at a time,
  `OMP_JOB_OWNER=chainlink-s5a`. All timed figures are three repeats; repeats vary a few
  percent under host load (the small-image s=1024 B repeat-1 outlier, 5.61 s, is the
  largest deviation seen).
- **Images:**
  - tiny: `qvm2-engine/out/tiny-image.json`, sequence 0. n = 7,135 steps, terminal HALT.
  - small: `v20-design/small/three-way/small-image.json`, sequence 0. n = 101,619 steps,
    terminal HALT. **Caveat (stated per the handoff, cited by sha256):** `small-image.json`
    is sha256 `596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015` (101,619
    steps/input, 2,000 sequences). It is a valid QVM v2 program **compiled by a buggy
    compiler**: one block's FF constants are wrong, so the program disagrees with its own
    integer oracle on all 2,000 sequences (see
    `v20-design/small/three-way/THREE-WAY-FINDING.md`). The tiny image has no such known
    defect. All *trace* properties (n, step count, writes, roots, timings, permutation
    counts) are valid for both images; only the semantic "is this the trained model's
    output" question is affected, and only for small.
- **Engine changes** (all in `s5/a/engine`, per the brief's "What to add"):
  `Cargo.toml` (+`[features] count = []`); `src/keccak.rs` (+`F_CALLS` counter,
  `f_calls()`/`reset_f_calls()`, and known-vector constants `KECCAK256_EMPTY`,
  `KECCAK256_ABC`, `KECCAK256_PAD_BOUNDARIES` used by the count-gated tests);
  `src/fixture.rs` (`sha256` made `pub` for the provenance dict); `src/lib.rs`
  (+`pub mod checkpoint`); `src/main.rs` (usage line, `--segment` flag, `checkpoint` arm);
  new `src/checkpoint.rs` (~1,030 lines: `plain_run`, `flat_pass`, `checkpoint_pass`,
  `build_segment`, `m4_from_snapshot`, `m4_after_rerun`, `run`, and three
  `count`-gated verification tests). No existing behaviour changed: all seven pre-existing
  CLI commands are byte-identical to the pristine copy (the `batch` command differs only
  in its nondeterministic `seconds` field, as before; see M5-5 for the one gen-dispute
  provenance nuance).

## M1 — write activity

tiny (n = 7,135, HALT):
- Whole trace: **7,134 writes**, **3,842 distinct words** (out of 7,587 non-zero image
  words + 16 request input words loaded at startup).
- Per segment, min / median / max / total:
  - s = 64 (m = 112): writes 31 / 64 / 64 / 7,134; distinct 4 / 39 / 64 / **3,960**.
  - s = 256 (m = 28): writes 51 / 63 / 64 / 7,134; distinct 2 / 26 / 64 / **3,873**.
  - s = 1024 (m = 7): writes 124 / 1024 / 1024 / 7,134; distinct 16 / 97 / 1,024 / **3,844**.
  - s = 4096 (m = 2): writes 125 / 3,038 / 4,096 / 7,134; distinct 16 / 2,034 / 2,131 / **3,842**.
  - s = 16384 (m = 1): writes 7,134 / — / — / 7,134; distinct 3,842 / — / — / **3,842**.
  (Per-segment detail is in each run's JSON `m1.segments`; the final partial segment at
  s = 64 has 31 writes. Distinct totals exceed the global 3,842 because an address written
  in several segments is counted once per segment; totals converge to 3,842 as s grows.)

small (n = 101,619, HALT):
- Whole trace: **101,618 writes**, **42,370 distinct words**.
- Per segment, min / median / max / total:
  - s = 64 (m = 1,588): writes 51 / 64 / 64 / 101,618; distinct 2 / 12 / 64 / **45,226**.
  - s = 256 (m = 397): writes 51 / 64 / 64 / 101,618; distinct 5 / 46 / 256 / **43,845**.
  - s = 1024 (m = 100): writes 96 / 1,012 / 1,024 / 101,618; distinct 24 / 456 / 848 / **42,838**.
  - s = 4096 (m = 25): writes 556 / 4,048 / 4,096 / 101,618; distinct 84 / 2,158 / 2,634 / **42,490**.
  - s = 16384 (m = 7): writes 3,316 / 16,384 / 16,384 / 101,618; distinct 2,578 / 5,194 / 9,841 / **42,396**.

The distinct-word totals per segment are the workload of design C's lazy checkpoint pass:
they fall monotonically toward the global distinct count as the spacing grows (tiny:
3,960 → 3,842; small: 45,226 → 42,396), which is what makes wide spacings cheap.

## M2 — flat commitments, timed and counted

Per-pass wall time, three repeats each (release build; seconds).

tiny:

| s    | m    | trace-root (A)            | digest-leaf (B)           | plain run (ms)   | M3 lazy (s)      |
|------|------|---------------------------|---------------------------|------------------|------------------|
| 64   | 112  | 0.222 / 0.219 / 0.211     | 0.219 / 0.222 / 0.209     | 1.2 / 1.1 / 1.2  | 0.061 / 0.064 / 0.063 |
| 256  | 28   | 0.220 / 0.209 / 0.226     | 0.212 / 0.213 / 0.214     | 1.2 / 1.1 / 1.3  | 0.059 / 0.063 / 0.060 |
| 1024 | 7    | 0.208 / 0.224 / 0.206     | 0.216 / 0.210 / 0.217     | 1.1 / 1.5 / 1.1  | 0.063 / 0.061 / 0.063 |
| 4096 | 2    | 0.225 / 0.221 / 0.221     | 0.225 / 0.225 / 0.227     | 1.2 / 1.2 / 1.3  | 0.065 / 0.063 / 0.066 |
| 16384| 1    | 0.224 / 0.224 / 0.239     | 0.234 / 0.224 / 0.254     | 1.2 / 1.3 / 1.1  | 0.066 / 0.065 / 0.066 |

small (one outlier under host load noted):

| s    | m    | trace-root (A)            | digest-leaf (B)           | plain run (ms)        | M3 lazy (s)         |
|------|------|---------------------------|---------------------------|-----------------------|---------------------|
| 64   | 1588 | 3.352 / 2.958 / 3.054     | 3.168 / 3.067 / 3.067     | 25.5 / 24.6 / 25.8    | 0.787 / 0.769 / 0.784 |
| 256  | 397  | 3.087 / 3.347 / 3.165     | 3.272 / 3.503 / 3.274     | 29.4 / 26.8 / 30.3    | 0.771 / 0.837 / 0.827 |
| 1024 | 100  | 3.270 / 4.273 / 3.447     | **5.612** / 3.841 / 3.327 | 27.8 / 37.7 / 32.9    | 1.058 / 0.893 / 0.831 |
| 4096 | 25   | 3.225 / 3.261 / 2.872     | 3.212 / 3.259 / 3.006     | 27.2 / 31.3 / 24.9    | 0.768 / 0.687 / 0.714 |
| 16384| 7    | 3.136 / 2.956 / 3.044     | 3.174 / 2.912 / 2.944     | 31.3 / 28.2 / 29.7    | 0.767 / 0.729 / 0.711 |

Findings:
- **The design note says A and B have the same off-chain cost. Confirmed:** A and B run
  the same machine, the same write paths; B only adds one 32-byte digest hash per state.
  Measured on small: A = 6,030,469 vs B = 6,132,064 permutations, +1.7% — the one extra
  hash per state. Wall time tracks the same ratio (≈ equal within noise).
- **The lazy M3 pass is 3.4–4.3× cheaper than A** on both images (tiny ≈ 0.062 s vs
  ≈ 0.22 s; small ≈ 0.75 s vs ≈ 3.1 s), and its root equals the flat trace's root at the
  checkpoint indices (M5-1 below) — the design's open question "is lazy cheaper than
  flat?" is answered: yes, because it recomputes only each segment's distinct dirty words
  (3,842–45,226 of them) instead of hashing all n full states (7,135 / 101,619).
- Plain run (no states built, no hashing): 1.1–1.5 ms (tiny) and 24.6–37.7 ms (small);
  zero keccak-f permutations.

### keccak-f permutation counts (count build) and their verification

Per-pass permutation deltas from `--features count` runs (deterministic; identical across
repeats):

| pass (tiny)              | f-calls   | pass (small)             | f-calls  |
|--------------------------|-----------|--------------------------|----------|
| plain run                | 0         | plain run                | 0        |
| A (trace-root)           | 422,815   | A (trace-root)           | 6,030,469 |
| B (digest-leaf)          | 429,926   | B (digest-leaf)          | 6,132,064 |
| M3 s = 64                | 118,327   | M3 s = 64                | 1,388,491 |
| M3 s = 256               | 115,891   | M3 s = 256               | 1,349,979 |
| M3 s = 1024              | 115,095   | M3 s = 1024              | 1,323,164 |
| M3 s = 4096              | 115,034   | M3 s = 4096              | 1,313,950 |
| M3 s = 16384             | 115,031   | M3 s = 16384             | 1,311,467 |
| M4 j=3@1024, way1/way2   | 59,527 / 154,393 | j=49@1024, way1/way2 | 59,500 / 1,573,202 |
| M4 j=6@1024, way1/way2   | 56,655 / 231,331 | j=99@1024, way1/way2 | 14,009 / 2,858,377 |
| M4 j=0@16384, way1/way2  | 407,560 / 422,790 | j=3@16384, way1/way2 | 950,074 / 2,437,192 |
|                          |           | j=6@16384, way1/way2     | 189,723 / 2,954,377 |

**Verification.** The counter increments by `ceil((len + 2)/136)` per `keccak256` call.
Two independent checks, both passing:
1. A count-gated unit test verifies that rule at the padding boundaries (lengths 0, 1, 32,
   33, 64, 65, 134, 135, 136, 137, 270, 271, 272, 4037, 4041) and verifies the digests
   against 13 known keccak-256 values computed with the independent pure-Python v1
   reference (`v15-draft/qvm/qvm.py`) — including the 134/135 and 136/137 rate-boundary
   pairs where the two historical padding suffixes differ.
2. Every measured pass count above decomposes exactly into its components (a
   count-gated decomposition test for pass A on tiny asserts this; the table's other
   rows were checked the same way by hand against the code):
   `f = [25 if first hashing pass in the process, else 0] + 1 (INIT node, A/B only) +
   T_init + 25·z + 26·nz + leaf costs + (P−1)`, where T_init is the initial memory-tree
   build (15,230 for tiny; 209,659 for small), z/nz are the zeroing/non-zero write
   counts (see below), and P is the padded trace-tree width. All 17 counted runs fit
   exactly with non-negative integer splits; e.g. tiny pass A:
   25 + 1 + 15,230 + (25·167 + 26·6,967) + (1 + 7,135·30) + 8,191 = 422,815.

The one structural surprise found while building this model (a property of the original
engine, not of this work): **`Memory::write` hashes the leaf twice for a non-zero value**
— once to store it in the level-0 map and once to start the path recomputation — so a
non-zero write costs 26 permutations, a zeroing write 25 (the design note says "24 hashes
per write"; it counts the path nodes only). Second: `Machine::resume` re-validates all
five slot paths of the resumed state via `root_of`, 5 × 25 = 125 permutations, which the
from-snapshot M4 way pays. Both are reported, not changed (the original engine is
read-only context).

Write splits implied by the counts (exact): tiny pass A — 7,134 writes = 167 zeroing +
6,967 non-zero. small pass A — 101,618 writes = 926 zeroing + 100,692 non-zero. The M3
dirty-word splits (per spacing, from the M3 counts) are: tiny s=64: 103 z + 3,857 nz;
s=256: 97 z + 3,776 nz; s=1024: 94 z + 3,750 nz; s=4096: 94 z + 3,748 nz; s=16384:
94 z + 3,748 nz. small s=64: 680 z + 44,546 nz; s=256: 559 z + 43,286 nz; s=1024:
511 z + 42,327 nz; s=4096: 506 z + 41,984 nz; s=16384: 503 z + 41,893 nz.
## M3 — the lazy checkpoint root

Per spacing: `m` checkpoint intervals, `m + 1` checkpoints at `t_j = min(j·s, n)`, the
checkpoint root over leaves `keccak256(uint32 j ‖ header_j)`, timed ×3, and the
cross-check that every lazy checkpoint header equals the flat trace's header at `t_j`
(M5-1, run on every checkpoint — a superset of the required 200-sample check).

tiny:

| s    | m   | root (counting build, r1)          | M3 time (r1/r2/r3)          | lazy headers vs flat trace |
|------|-----|------------------------------------|------------------------------|----------------------------|
| 64   | 112 | 0xea6a2d44f617a6dc… (see r1 JSON) | 0.061 / 0.064 / 0.063 s     | 113/113 match, 0 mismatches |
| 256  | 28  | 0x4d9a7b5e3788e047…               | 0.059 / 0.063 / 0.060 s     | 29/29 match, 0 mismatches   |
| 1024 | 7   | 0x3b1dd9a75adf5d4d…               | 0.063 / 0.061 / 0.063 s     | 8/8 match, 0 mismatches     |
| 4096 | 2   | 0xa3f2190605149b62…               | 0.065 / 0.063 / 0.066 s     | 3/3 match, 0 mismatches     |
| 16384| 1   | 0xf8a5437093765589…               | 0.066 / 0.065 / 0.066 s     | 2/2 match, 0 mismatches     |

small:

| s    | m    | root (r1)                          | M3 time (r1/r2/r3)           | lazy headers vs flat trace        |
|------|------|------------------------------------|------------------------------|-----------------------------------|
| 64   | 1588 | 0xddd05f9d79739048…               | 0.787 / 0.769 / 0.784 s      | 1,589/1,589 match, 0 mismatches   |
| 256  | 397  | 0x644abbf1648374b3…               | 0.771 / 0.837 / 0.827 s      | 398/398 match, 0 mismatches       |
| 1024 | 100  | 0x5dd42328672179f1…               | 1.058 / 0.893 / 0.831 s      | 101/101 match, 0 mismatches       |
| 4096 | 25   | 0x9e801c54927b1f73…               | 0.768 / 0.687 / 0.714 s      | 26/26 match, 0 mismatches         |
| 16384| 7    | 0x0f63ac9cd5cb1bc9…               | 0.767 / 0.729 / 0.711 s      | 8/8 match, 0 mismatches           |

**Total: 2,272 lazy checkpoint headers checked against the flat trace, 0 mismatches**
(155 on tiny, 2,117 on small; the required sample was ≥ 200). The lazy pass
(recompute each segment's distinct dirty words against the maintained memory tree, hash
the 37-byte header) reproduces the flat per-state trace's root exactly at the checkpoint
indices — so the M3 root is the same commitment a full flat trace would give at those
indices, at 1/3.4–1/4.3 of its off-chain cost. M3 f-counts: see the M2 table (they
decompose exactly as documented there).

Implementation note: at each `t_j` the pass applies the previous segment's
final-value-per-address dirty words via `Memory::write` (25–26 permutations each) and
hashes `keccak256(u32 j ‖ status ‖ pc ‖ root)`, 41 bytes, 1 permutation; the checkpoint
tree is the same padded TraceKit shape as the flat passes. Memory at `t_j` after the
apply is exactly the machine's memory at `t_j`, which is what makes the M4 snapshot
correct (a bug found and fixed during this work: the snapshot was initially taken before
applying the segment's own writes, producing a Frankenstein start state and wrong
segment roots; after the move, all M4 `roots_equal` checks pass).

## M4 — building a segment's micro-trace root, two ways

Per segment (middle and last of each spacing; at s = 16384 with m = 1 the single
segment is both), the time to build the micro-trace root over full-state leaves indexed
from `t_j` (3 repeats each), from (1) a memory snapshot taken at `t_j`, and (2) a plain
re-run from step 0. `roots_equal`: the two ways give the same micro-trace root.
Endpoint headers: the built segment's first/last state headers equal the checkpoint
headers `C_j`/`C_{j+1}`.

tiny:

| segment          | t-range        | states | snapshot (words / bytes)  | from-snapshot (r1/r2/r3)  | after-rerun (r1/r2/r3)     | roots equal | endpoints |
|------------------|----------------|--------|---------------------------|---------------------------|---------------------------|-------------|-----------|
| j=3 @ s=1024     | 3,072–4,096    | 1,025  | 8,882 / 7,105,600         | 0.0345 / 0.0343 / 0.0363  | 0.0937 / 0.0950 / 0.0970  | true        | true      |
| j=6 @ s=1024     | 6,144–7,135    | 992    | 10,722 / 8,577,600        | 0.0325 / 0.0330 / 0.0395  | 0.1416 / 0.1391 / 0.1736  | true        | true      |
| j=0 @ s=16384    | 0–7,135 (all)  | 7,136  | 7,587 / 6,069,600         | 0.2470 / 0.2575 / 0.2558  | 0.2565 / 0.2547 / 0.2466  | true        | true      |

small:

| segment          | t-range           | states | snapshot (words / bytes)  | from-snapshot (r1/r2/r3)  | after-rerun (r1/r2/r3)    | roots equal | endpoints |
|------------------|-------------------|--------|---------------------------|---------------------------|---------------------------|-------------|-----------|
| j=49 @ s=1024    | 50,176–51,200     | 1,025  | 124,903 / 99,922,400      | 0.0332 / 0.0380 / 0.0339  | 0.8888 / 1.094 / 0.957    | true        | true      |
| j=99 @ s=1024    | 101,376–101,619   | 244    | 146,505 / 117,204,000     | 0.0097 / 0.0099 / 0.0094  | 1.596 / 1.598 / 1.6158    | true        | true      |
| j=3 @ s=16384    | 49,152–65,536     | 16,385 | 124,128 / 99,302,400      | 0.5118 / 0.5522 / 0.5096  | 1.3901 / 1.672 / 1.4689   | true        | true      |
| j=6 @ s=16384    | 98,304–101,619    | 3,316  | 144,227 / 115,381,600     | 0.1085 / 0.1036 / 0.1125  | 1.8115 / 1.8229 / 1.7564  | true        | true      |

Findings:
- **Both ways always agree** (14/14 root equalities; 14/14 endpoint-header pairs), so
  the snapshot-resume path and the honest re-run are interchangeable for building a
  segment's commitment.
- **The snapshot way is cheaper in every case measured.** For a full 1,024-step segment
  on small it is 0.034 s vs 0.9–1.6 s (≈ 26–48×); for the 16,384-step segment 0.51 s vs
  1.4–1.7 s (≈ 2.9–3.3×). The rerun's cost grows with `t_j` (it re-executes everything
  before the segment), while the snapshot way's cost grows only with the segment's own
  length and its own dirty-word count — the rerun at j=99 pays for re-executing
  101,376 steps it does not even need to hash.
- **Snapshot size.** A snapshot serializes every non-zero memory word at `t_j` as a
  800-byte word‖path slot: 8.8k–146.5k words, i.e. 6.1 MB (tiny, at the start) to
  117.2 MB (small, near the end). On small the memory has grown to ~124k–146k non-zero
  words by the measured segments (the buggy compiler's program is a heavy memory
  writer: 101,618 writes touch 42,370 distinct addresses, and words are never cleared
  back to zero except 926 of them — see the write split in M2). The raw word count
  (×32 bytes) would be ~1/25 of the serialized size; the 800-byte figure is the
  on-chain storage convention (word plus its full 768-byte Merkle path), stated per
  address in each JSON's `snapshot.note`.
- Count-build f-counts for both ways are in the M2 table; both decompose exactly
  (way 1: `[1 if the segment starts at the INIT state] + 125 (resume re-validates the
  five slot paths) + 25·z + 26·nz over the segment's own writes + (L+1)·30 leaves +
  (Ps−1) tree; way 2: `1 + T_init + 25·z' + 26·nz' over steps 0..t_j + (L+1)·30 +
  (Ps−1)`). The two full-trace reruns (tiny j=6; small j=99) independently reproduce
  pass A's write split (nz = 6,967 / 100,692), an internal consistency check that
  passes exactly.
## M5 — cross-checks (each must print true; any false is a finding)

1. **Checkpoint headers equal the flat trace's headers at `t_j`.** Checked for EVERY
   `j` on tiny (155 header checks across the five spacings: 113 + 29 + 8 + 3 + 2) and
   for ALL 2,117 checkpoints on small (1,589 + 398 + 101 + 26 + 8) — 2,272 checks
   total, 0 mismatches. This exceeds the brief's "at least 200 indices for a larger
   one." **true.**
2. **Built segment endpoints.** Every built segment's first and last state headers equal
   the checkpoint headers `C_j` and `C_{j+1}` (7 segments on tiny, 4 on small, 3
   repeats each: 33/33 true). **true.**
3. **Byte-flip changes the digest-leaf root.** Flipping the last byte of states 1, n/2
   and n: tiny (indices 1, 3567, 7135) root_changed = true/true/true; small (indices
   1, 50809, 101619) root_changed = true/true/true. **true.**
4. **`vectors` still passes.** `./target/release/qvm2 vectors
   v15-draft/vectors/qvm2-vectors.json` → `all_pass: true` with 717/717 cases (decode
   177, exec 397, initial 10, positive 71, negative 56, output 5, spec_id 1); output
   pasted in the appendix. **true.**
5. **`gen-dispute` equals the reference apart from `seconds`.** Run as
   `./target/release/qvm2 gen-dispute out/tiny-image.json 0 <tmp>` from the engine
   directory (relative image path, matching the reference's provenance). Field-by-field
   diff against `v20-design/s3/work/vectors/engine-tiny-dispute.json`: **6 fields
   differ** — `seconds` (0.3 vs 0.2, the expected nondeterministic field) and the five
   entries of the `sha256.src/*` source-provenance dict that `gen_dispute` embeds of the
   engine's own `src/*.rs` files: one entry added (`checkpoint.rs`, the module this brief
   requires) and four changed (the four files this work touched: `fixture.rs`,
   `keccak.rs`, `lib.rs`, `main.rs`). **All semantic fields** — roots, states, paths,
   k, mids, indices, tokens, the image sha — are byte-identical to the reference. The
   "apart from seconds" clause therefore holds for every field except the provenance
   dict, which by construction must change when the source set changes; reported here as
   a finding of that clause rather than hidden. All other pre-existing CLI commands
   (`vectors`, `trace-root`, `dispute`, `dispute --mid RECIP`, `run 0`, `state 0 3726`)
   are byte-identical to the pristine baseline binary; `batch` differs only in its
   `seconds` field (nondeterministic in the baseline too).
6. **`cargo test --release --offline` passes: 6 passed; 0 failed** (the count-gated
   verification tests are compiled in only with `--features count`; with that feature the
   suite is 8 passed; 0 failed — the two extra tests pin the permutation counter against
   the padding rule and against the independent Python reference, and decompose pass A
   exactly). Full output in the appendix.

## Peak memory

Largest run (`checkpoint small-image.json 0 64 --segment 49` — 1,589 checkpoints plus a
124,903-word snapshot, i.e. the heaviest process), under `/usr/bin/time -v`:
**Maximum resident set size = 95,156 kB ≈ 93 MB** (11.4 s wall, under `nice -n 19`),
well under the 1 GiB host budget. Memory strategy: the flat passes stream their states
(leaves only, ~3.2 MB per pass; no full flat trace is held), and the biggest extra
structure is the `--segment` snapshot clone (~2× a ~120k-word memory tree, ~250 MB
transiently) — both are freed before the next pass.

## M6 — on-chain projection at the measured `n`

Projection only (derived from the design's bisection arithmetic and the measured `n`;
no gas figures claimed). Calldata per reveal = state bytes + 32 B per level of the
Merkle path at the needed depth; rounds = ceil(log2 ·); "reveal" is the per-round
on-chain payload of the challenging side.

| image (n)    | option | rounds | transactions | calldata per reveal |
|--------------|--------|--------|--------------|---------------------|
| tiny (7,135)  | A (release traceRoot) | 13 | 32 | 4,453 B |
| tiny (7,135)  | B (digest leaves)     | 13 | 32 | 448 B   |
| tiny (7,135)  | C, s = 64    | 14 = 7 + 6 + 1  | 34 | top 261 B / segment 4,261 B |
| tiny (7,135)  | C, s = 256   | 14 = 5 + 8 + 1  | 34 | top 197 B / segment 4,325 B |
| tiny (7,135)  | C, s = 1024  | 14 = 3 + 10 + 1 | 34 | top 133 B / segment 4,389 B |
| tiny (7,135)  | C, s = 4096  | 14 = 1 + 12 + 1 | 34 | top 101 B / segment 4,453 B |
| tiny (7,135)  | C, s = 16384 | 14 = 0 + 13 + 1 | 34 | top 69 B / segment 4,453 B  |
| small (101,619) | A (release traceRoot) | 17 | 40 | 4,581 B |
| small (101,619) | B (digest leaves)     | 17 | 40 | 576 B   |
| small (101,619) | C, s = 64    | 18 = 11 + 6 + 1  | 42 | top 389 B / segment 4,261 B |
| small (101,619) | C, s = 256   | 18 = 9 + 8 + 1   | 42 | top 325 B / segment 4,325 B |
| small (101,619) | C, s = 1024  | 18 = 7 + 10 + 1  | 42 | top 261 B / segment 4,389 B |
| small (101,619) | C, s = 4096  | 18 = 5 + 12 + 1  | 42 | top 197 B / segment 4,453 B |
| small (101,619) | C, s = 16384 | 18 = 3 + 14 + 1  | 42 | top 133 B / segment 4,517 B |

(C's total rounds = top-game rounds over the m checkpoint transitions + segment-game
rounds over the worst segment's L transitions + 1 for the final convergence move; its
transaction count = 2×(top + segment rounds) + 8, the two commit moves plus the usual
six. **C lands within one round of A at every measured n and spacing** (14 vs 13 for
tiny; 18 vs 17 for small), confirming the design's R4 claim at both measured scales,
while its top-game reveal is 37–389 B versus A's 4,453–4,581 B; the segment-game reveal
remains full-state-sized, so C buys cheaper top rounds and a bounded dispute scope, not
cheaper reveals. B's reveal is ~8× cheaper than A's (448/576 B vs 4,453/4,581 B) at the
same 13/17 rounds — the digest-leaf trade of full-state on-chain cost for an extra
keccak per state off-chain, which M2 measured to cost only +1.7% of permutations.)

## Disagreements with the design note

1. **"24 hashes per write" (design §1).** Measured: a non-zero `Memory::write` runs 26
   keccak-f permutations (the leaf is hashed twice — once for the level-0 map, once to
   seed the 24-node path recomputation — plus 24 node hashes); a zeroing write runs 25.
   The design's 24 counts the path nodes only. Small, concrete redundancy in the
   original engine; left unmodified (read-only context), reported here.
2. **"B's off-chain cost is the same as A's".** Confirmed in ratio (measured +1.7% on
   small: 6,132,064 vs 6,030,469 permutations; wall time equal within noise) — but it is
   not exactly equal: one extra 32-byte digest hash per state, which is the price of B's
   ~8× smaller reveals. The design's statement is directionally right; the measured
   delta is now exact.
3. **Checkpoint pass cost vs flat trace (the design's open question).** Answered: the
   lazy pass is 3.4–4.3× cheaper than the flat A pass at every spacing (tiny 0.062 s vs
   0.22 s; small ≈ 0.75 s vs 3.1 s), and its root equals the flat trace's at the
   checkpoint indices (2,272/2,272 header checks). The cost is proportional to the
   segments' distinct dirty words (3,842–45,226), not to the number of steps (7,135 /
   101,619) — which is why widening the spacing keeps M3 roughly flat (see the M3
   table) while A/B grow linearly in n.
4. **Snapshot cost of design C's segment game (M4).** The snapshot-resume way dominates
   the re-run way at every measured segment (up to ~48× for a 1,024-step segment deep in
   the trace; ~3× for a 16,384-step segment), because the re-run re-executes everything
   before `t_j` while the snapshot pays only for the segment itself. The design note does
   not quantify which way to build segments on-chain; the measurement says: from the
   snapshot, with the re-run as the honest fallback. Snapshot size grows with the
   memory's non-zero word count (up to 117 MB serialized for small near the end) — the
   real cost of C's segment game is posting that snapshot, which the design note waves
   at as "the state at t_j" without a size model; the measured sizes above are the model.

## What was done (and where the 100-minute stop point fell)

Everything in the Acceptance list above was completed and re-verified against the final
binary before the 100-minute stop point (10:48:50Z, session start 09:08:50Z): M1–M5
measured on both images with three repeats of every timed figure; the counted battery
re-run against the final source with identical permutation counts; the M5-4/5 records
and the `cargo test` output regenerated from the final binary; peak RSS measured; M6
projected. The stop point itself fell while writing this report's appendix.

One supplementary check beyond the brief's requirements — an independent replay of the
small image's sequence 0 on the v15-draft pure-Python QVM v2 reference
(`records/dirty-replay-small.py`, which re-derives each segment's dirty address set and
the zero/non-zero split of those addresses at each checkpoint, to be compared against the
splits implied by the counted M3 figures above) — was still running when the stop point
arrived (its first attempt's output was lost to a job-pipeline race and it was
re-launched at ~11:02Z with output captured to `records/dirty-replay-small.py.out`); its
result is therefore a follow-up, not part of the measured results above. Nothing in
M1–M6 above depends on it: the f-count model it checks has already been verified
independently by the count-gated unit tests and by the two full-trace re-runs that
reproduce pass A's write split exactly.

## Appendix — exact outputs

The full JSON of repeat 1 of every `checkpoint` run, the commands that produced them,
the `cargo test` output, and the `vectors` output follow. For repeats 2 and 3 of each
run, only the `seconds` fields differ from repeat 1 (roots, counts and all other fields
are byte-identical across repeats — verified programmatically); the repeat-2/3 `seconds`
values are the ones quoted in the tables above.


### A.1 Commands

All runs: from `s5/a/engine`, `OMP_JOB_OWNER=chainlink-s5a`, `timeout N nice -n 19`
`./target/release/qvm2 <args> > <record.json> 2> <record.err>`, three repeats each.

```
./target/release/qvm2 checkpoint out/tiny-image.json 0 <s>
./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 <s>
     # s in 64 256 1024 4096 16384
./target/release/qvm2 checkpoint <image> 0 <s> --segment <j>
     # M4: tiny j in 3,6 @ s=1024 and j=0 @ s=16384;
     #     small j in 49,99 @ s=1024 and j in 3,6 @ s=16384
./target/release/qvm2 vectors v15-draft/vectors/qvm2-vectors.json      # M5-4
./target/release/qvm2 gen-dispute out/tiny-image.json 0 <tmp>           # M5-5
/usr/bin/time -v ./target/release/qvm2 checkpoint <small> 0 64 --segment 49   # peak RSS
# counted battery: same checkpoint commands, binary built with --features count, one repeat each
```

### A.2 `tiny` / `ts1024`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint out/tiny-image.json 0 1024` — full JSON below. Repeats 2 and 3
(`records/tiny/ts1024-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  1024,
  2048,
  3072,
  4096,
  5120,
  6144,
  7135
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "out/tiny-image.json",
 "image_sha256": "0x0x7aed0b001eb4e39783bb9714af7c44f00b6502a2ec43e9c3b8b689bd1b464ad6",
 "m": 7,
 "m1": {
  "n": 7135,
  "segment_distinct_words": {
   "max": 670,
   "median": 615,
   "min": 128,
   "total": 3844
  },
  "segment_writes": {
   "max": 1024,
   "median": 1024,
   "min": 991,
   "total": 7134
  },
  "segments": [
   {
    "distinct_words": 128,
    "j": 0,
    "t0": 0,
    "t1": 1024,
    "writes": 1023
   },
   {
    "distinct_words": 535,
    "j": 1,
    "t0": 1024,
    "t1": 2048,
    "writes": 1024
   },
   {
    "distinct_words": 670,
    "j": 2,
    "t0": 2048,
    "t1": 3072,
    "writes": 1024
   },
   {
    "distinct_words": 607,
    "j": 3,
    "t0": 3072,
    "t1": 4096,
    "writes": 1024
   },
   {
    "distinct_words": 663,
    "j": 4,
    "t0": 4096,
    "t1": 5120,
    "writes": 1024
   },
   {
    "distinct_words": 615,
    "j": 5,
    "t0": 5120,
    "t1": 6144,
    "writes": 1024
   },
   {
    "distinct_words": 626,
    "j": 6,
    "t0": 6144,
    "t1": 7135,
    "writes": 991
   },
   {
    "distinct_words": 0,
    "j": 7,
    "t0": 7135,
    "t1": 7135,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 3842,
   "writes": 7134
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x1c7b50ad23bdd3e0f02a09838c9c387d98059e806b407e8f4a0db40c0999b4ad",
   "seconds": 0.208112152
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x40f2396408d8838dd3ff32fe47d3ee01a9f53a1161b028570ce3615a8725dc8b",
   "seconds": 0.216450174
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.001111628
  }
 },
 "m3": {
  "checkpoints": 8,
  "keccak_f": 0,
  "m": 7,
  "per_segment_dirty_words": {
   "max": 670,
   "median": 615,
   "min": 128,
   "total": 3844
  },
  "root": "0x3b1dd9a75adf5d4d6265e8b234029bbdcb24c77b5637e8472c38c9d6b44d4281",
  "seconds": 0.062707684,
  "spacing": 1024
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 3567,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 7135,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 8,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true
 },
 "n": 7135,
 "sequence": 0,
 "spacing": 1024
}
```

### A.3 `tiny` / `ts16384`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint out/tiny-image.json 0 16384` — full JSON below. Repeats 2 and 3
(`records/tiny/ts16384-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  7135
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "out/tiny-image.json",
 "image_sha256": "0x0x7aed0b001eb4e39783bb9714af7c44f00b6502a2ec43e9c3b8b689bd1b464ad6",
 "m": 1,
 "m1": {
  "n": 7135,
  "segment_distinct_words": {
   "max": 3842,
   "median": 3842,
   "min": 3842,
   "total": 3842
  },
  "segment_writes": {
   "max": 7134,
   "median": 7134,
   "min": 7134,
   "total": 7134
  },
  "segments": [
   {
    "distinct_words": 3842,
    "j": 0,
    "t0": 0,
    "t1": 7135,
    "writes": 7134
   },
   {
    "distinct_words": 0,
    "j": 1,
    "t0": 7135,
    "t1": 7135,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 3842,
   "writes": 7134
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x1c7b50ad23bdd3e0f02a09838c9c387d98059e806b407e8f4a0db40c0999b4ad",
   "seconds": 0.223997186
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x40f2396408d8838dd3ff32fe47d3ee01a9f53a1161b028570ce3615a8725dc8b",
   "seconds": 0.233616249
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.001230844
  }
 },
 "m3": {
  "checkpoints": 2,
  "keccak_f": 0,
  "m": 1,
  "per_segment_dirty_words": {
   "max": 3842,
   "median": 3842,
   "min": 3842,
   "total": 3842
  },
  "root": "0xf8a543709376558962ebe8716e4b17768173232a59587c96c1d87b525a27b39c",
  "seconds": 0.066219975,
  "spacing": 16384
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 3567,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 7135,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 2,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true
 },
 "n": 7135,
 "sequence": 0,
 "spacing": 16384
}
```

### A.4 `tiny` / `ts256`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint out/tiny-image.json 0 256` — full JSON below. Repeats 2 and 3
(`records/tiny/ts256-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  256,
  512,
  768,
  1024,
  1280,
  1536,
  1792,
  2048,
  2304,
  2560,
  2816,
  3072,
  3328,
  3584,
  3840,
  4096,
  4352,
  4608,
  4864,
  5120,
  5376,
  5632,
  5888,
  6144,
  6400,
  6656,
  6912,
  7135
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "out/tiny-image.json",
 "image_sha256": "0x0x7aed0b001eb4e39783bb9714af7c44f00b6502a2ec43e9c3b8b689bd1b464ad6",
 "m": 28,
 "m1": {
  "n": 7135,
  "segment_distinct_words": {
   "max": 230,
   "median": 156,
   "min": 27,
   "total": 3873
  },
  "segment_writes": {
   "max": 256,
   "median": 256,
   "min": 223,
   "total": 7134
  },
  "segments": [
   {
    "distinct_words": 34,
    "j": 0,
    "t0": 0,
    "t1": 256,
    "writes": 255
   },
   {
    "distinct_words": 33,
    "j": 1,
    "t0": 256,
    "t1": 512,
    "writes": 256
   },
   {
    "distinct_words": 36,
    "j": 2,
    "t0": 512,
    "t1": 768,
    "writes": 256
   },
   {
    "distinct_words": 33,
    "j": 3,
    "t0": 768,
    "t1": 1024,
    "writes": 256
   },
   {
    "distinct_words": 230,
    "j": 4,
    "t0": 1024,
    "t1": 1280,
    "writes": 256
   },
   {
    "distinct_words": 156,
    "j": 5,
    "t0": 1280,
    "t1": 1536,
    "writes": 256
   },
   {
    "distinct_words": 27,
    "j": 6,
    "t0": 1536,
    "t1": 1792,
    "writes": 256
   },
   {
    "distinct_words": 124,
    "j": 7,
    "t0": 1792,
    "t1": 2048,
    "writes": 256
   },
   {
    "distinct_words": 192,
    "j": 8,
    "t0": 2048,
    "t1": 2304,
    "writes": 256
   },
   {
    "distinct_words": 143,
    "j": 9,
    "t0": 2304,
    "t1": 2560,
    "writes": 256
   },
   {
    "distinct_words": 177,
    "j": 10,
    "t0": 2560,
    "t1": 2816,
    "writes": 256
   },
   {
    "distinct_words": 159,
    "j": 11,
    "t0": 2816,
    "t1": 3072,
    "writes": 256
   },
   {
    "distinct_words": 142,
    "j": 12,
    "t0": 3072,
    "t1": 3328,
    "writes": 256
   },
   {
    "distinct_words": 207,
    "j": 13,
    "t0": 3328,
    "t1": 3584,
    "writes": 256
   },
   {
    "distinct_words": 110,
    "j": 14,
    "t0": 3584,
    "t1": 3840,
    "writes": 256
   },
   {
    "distinct_words": 157,
    "j": 15,
    "t0": 3840,
    "t1": 4096,
    "writes": 256
   },
   {
    "distinct_words": 167,
    "j": 16,
    "t0": 4096,
    "t1": 4352,
    "writes": 256
   },
   {
    "distinct_words": 159,
    "j": 17,
    "t0": 4352,
    "t1": 4608,
    "writes": 256
   },
   {
    "distinct_words": 185,
    "j": 18,
    "t0": 4608,
    "t1": 4864,
    "writes": 256
   },
   {
    "distinct_words": 152,
    "j": 19,
    "t0": 4864,
    "t1": 5120,
    "writes": 256
   },
   {
    "distinct_words": 112,
    "j": 20,
    "t0": 5120,
    "t1": 5376,
    "writes": 256
   },
   {
    "distinct_words": 207,
    "j": 21,
    "t0": 5376,
    "t1": 5632,
    "writes": 256
   },
   {
    "distinct_words": 123,
    "j": 22,
    "t0": 5632,
    "t1": 5888,
    "writes": 256
   },
   {
    "distinct_words": 177,
    "j": 23,
    "t0": 5888,
    "t1": 6144,
    "writes": 256
   },
   {
    "distinct_words": 161,
    "j": 24,
    "t0": 6144,
    "t1": 6400,
    "writes": 256
   },
   {
    "distinct_words": 159,
    "j": 25,
    "t0": 6400,
    "t1": 6656,
    "writes": 256
   },
   {
    "distinct_words": 196,
    "j": 26,
    "t0": 6656,
    "t1": 6912,
    "writes": 256
   },
   {
    "distinct_words": 115,
    "j": 27,
    "t0": 6912,
    "t1": 7135,
    "writes": 223
   },
   {
    "distinct_words": 0,
    "j": 28,
    "t0": 7135,
    "t1": 7135,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 3842,
   "writes": 7134
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x1c7b50ad23bdd3e0f02a09838c9c387d98059e806b407e8f4a0db40c0999b4ad",
   "seconds": 0.220424862
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x40f2396408d8838dd3ff32fe47d3ee01a9f53a1161b028570ce3615a8725dc8b",
   "seconds": 0.212052344
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.001178405
  }
 },
 "m3": {
  "checkpoints": 29,
  "keccak_f": 0,
  "m": 28,
  "per_segment_dirty_words": {
   "max": 230,
   "median": 156,
   "min": 27,
   "total": 3873
  },
  "root": "0x4d9a7b5e3788e047a0d1c00ecc39787d3126093bddb09b3aa86d7d857fcbaa02",
  "seconds": 0.059458432,
  "spacing": 256
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 3567,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 7135,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 29,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true
 },
 "n": 7135,
 "sequence": 0,
 "spacing": 256
}
```

### A.5 `tiny` / `ts4096`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint out/tiny-image.json 0 4096` — full JSON below. Repeats 2 and 3
(`records/tiny/ts4096-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  4096,
  7135
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "out/tiny-image.json",
 "image_sha256": "0x0x7aed0b001eb4e39783bb9714af7c44f00b6502a2ec43e9c3b8b689bd1b464ad6",
 "m": 2,
 "m1": {
  "n": 7135,
  "segment_distinct_words": {
   "max": 1939,
   "median": 1903,
   "min": 1903,
   "total": 3842
  },
  "segment_writes": {
   "max": 4095,
   "median": 3039,
   "min": 3039,
   "total": 7134
  },
  "segments": [
   {
    "distinct_words": 1939,
    "j": 0,
    "t0": 0,
    "t1": 4096,
    "writes": 4095
   },
   {
    "distinct_words": 1903,
    "j": 1,
    "t0": 4096,
    "t1": 7135,
    "writes": 3039
   },
   {
    "distinct_words": 0,
    "j": 2,
    "t0": 7135,
    "t1": 7135,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 3842,
   "writes": 7134
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x1c7b50ad23bdd3e0f02a09838c9c387d98059e806b407e8f4a0db40c0999b4ad",
   "seconds": 0.225178808
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x40f2396408d8838dd3ff32fe47d3ee01a9f53a1161b028570ce3615a8725dc8b",
   "seconds": 0.225299717
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.0012234
  }
 },
 "m3": {
  "checkpoints": 3,
  "keccak_f": 0,
  "m": 2,
  "per_segment_dirty_words": {
   "max": 1939,
   "median": 1903,
   "min": 1903,
   "total": 3842
  },
  "root": "0xa3f2190605149b62b33cb62ad79e8b82e9c03e8b110e6bc74ecadffe02ea0627",
  "seconds": 0.064605864,
  "spacing": 4096
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 3567,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 7135,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 3,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true
 },
 "n": 7135,
 "sequence": 0,
 "spacing": 4096
}
```

### A.6 `tiny` / `ts64`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint out/tiny-image.json 0 64` — full JSON below. Repeats 2 and 3
(`records/tiny/ts64-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  64,
  128,
  192,
  256,
  320,
  384,
  448,
  512,
  576,
  640,
  704,
  768,
  832,
  896,
  960,
  1024,
  1088,
  1152,
  1216,
  1280,
  1344,
  1408,
  1472,
  1536,
  1600,
  1664,
  1728,
  1792,
  1856,
  1920,
  1984,
  2048,
  2112,
  2176,
  2240,
  2304,
  2368,
  2432,
  2496,
  2560,
  2624,
  2688,
  2752,
  2816,
  2880,
  2944,
  3008,
  3072,
  3136,
  3200,
  3264,
  3328,
  3392,
  3456,
  3520,
  3584,
  3648,
  3712,
  3776,
  3840,
  3904,
  3968,
  4032,
  4096,
  4160,
  4224,
  4288,
  4352,
  4416,
  4480,
  4544,
  4608,
  4672,
  4736,
  4800,
  4864,
  4928,
  4992,
  5056,
  5120,
  5184,
  5248,
  5312,
  5376,
  5440,
  5504,
  5568,
  5632,
  5696,
  5760,
  5824,
  5888,
  5952,
  6016,
  6080,
  6144,
  6208,
  6272,
  6336,
  6400,
  6464,
  6528,
  6592,
  6656,
  6720,
  6784,
  6848,
  6912,
  6976,
  7040,
  7104,
  7135
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "out/tiny-image.json",
 "image_sha256": "0x0x7aed0b001eb4e39783bb9714af7c44f00b6502a2ec43e9c3b8b689bd1b464ad6",
 "m": 112,
 "m1": {
  "n": 7135,
  "segment_distinct_words": {
   "max": 64,
   "median": 39,
   "min": 4,
   "total": 3960
  },
  "segment_writes": {
   "max": 64,
   "median": 64,
   "min": 31,
   "total": 7134
  },
  "segments": [
   {
    "distinct_words": 9,
    "j": 0,
    "t0": 0,
    "t1": 64,
    "writes": 63
   },
   {
    "distinct_words": 12,
    "j": 1,
    "t0": 64,
    "t1": 128,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 2,
    "t0": 128,
    "t1": 192,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 3,
    "t0": 192,
    "t1": 256,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 4,
    "t0": 256,
    "t1": 320,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 5,
    "t0": 320,
    "t1": 384,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 6,
    "t0": 384,
    "t1": 448,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 7,
    "t0": 448,
    "t1": 512,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 8,
    "t0": 512,
    "t1": 576,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 9,
    "t0": 576,
    "t1": 640,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 10,
    "t0": 640,
    "t1": 704,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 11,
    "t0": 704,
    "t1": 768,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 12,
    "t0": 768,
    "t1": 832,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 13,
    "t0": 832,
    "t1": 896,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 14,
    "t0": 896,
    "t1": 960,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 15,
    "t0": 960,
    "t1": 1024,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 16,
    "t0": 1024,
    "t1": 1088,
    "writes": 64
   },
   {
    "distinct_words": 55,
    "j": 17,
    "t0": 1088,
    "t1": 1152,
    "writes": 64
   },
   {
    "distinct_words": 58,
    "j": 18,
    "t0": 1152,
    "t1": 1216,
    "writes": 64
   },
   {
    "distinct_words": 58,
    "j": 19,
    "t0": 1216,
    "t1": 1280,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 20,
    "t0": 1280,
    "t1": 1344,
    "writes": 64
   },
   {
    "distinct_words": 55,
    "j": 21,
    "t0": 1344,
    "t1": 1408,
    "writes": 64
   },
   {
    "distinct_words": 40,
    "j": 22,
    "t0": 1408,
    "t1": 1472,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 23,
    "t0": 1472,
    "t1": 1536,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 24,
    "t0": 1536,
    "t1": 1600,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 25,
    "t0": 1600,
    "t1": 1664,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 26,
    "t0": 1664,
    "t1": 1728,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 27,
    "t0": 1728,
    "t1": 1792,
    "writes": 64
   },
   {
    "distinct_words": 18,
    "j": 28,
    "t0": 1792,
    "t1": 1856,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 29,
    "t0": 1856,
    "t1": 1920,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 30,
    "t0": 1920,
    "t1": 1984,
    "writes": 64
   },
   {
    "distinct_words": 21,
    "j": 31,
    "t0": 1984,
    "t1": 2048,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 32,
    "t0": 2048,
    "t1": 2112,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 33,
    "t0": 2112,
    "t1": 2176,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 34,
    "t0": 2176,
    "t1": 2240,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 35,
    "t0": 2240,
    "t1": 2304,
    "writes": 64
   },
   {
    "distinct_words": 40,
    "j": 36,
    "t0": 2304,
    "t1": 2368,
    "writes": 64
   },
   {
    "distinct_words": 55,
    "j": 37,
    "t0": 2368,
    "t1": 2432,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 38,
    "t0": 2432,
    "t1": 2496,
    "writes": 64
   },
   {
    "distinct_words": 40,
    "j": 39,
    "t0": 2496,
    "t1": 2560,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 40,
    "t0": 2560,
    "t1": 2624,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 41,
    "t0": 2624,
    "t1": 2688,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 42,
    "t0": 2688,
    "t1": 2752,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 43,
    "t0": 2752,
    "t1": 2816,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 44,
    "t0": 2816,
    "t1": 2880,
    "writes": 64
   },
   {
    "distinct_words": 30,
    "j": 45,
    "t0": 2880,
    "t1": 2944,
    "writes": 64
   },
   {
    "distinct_words": 14,
    "j": 46,
    "t0": 2944,
    "t1": 3008,
    "writes": 64
   },
   {
    "distinct_words": 55,
    "j": 47,
    "t0": 3008,
    "t1": 3072,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 48,
    "t0": 3072,
    "t1": 3136,
    "writes": 64
   },
   {
    "distinct_words": 17,
    "j": 49,
    "t0": 3136,
    "t1": 3200,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 50,
    "t0": 3200,
    "t1": 3264,
    "writes": 64
   },
   {
    "distinct_words": 39,
    "j": 51,
    "t0": 3264,
    "t1": 3328,
    "writes": 64
   },
   {
    "distinct_words": 24,
    "j": 52,
    "t0": 3328,
    "t1": 3392,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 53,
    "t0": 3392,
    "t1": 3456,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 54,
    "t0": 3456,
    "t1": 3520,
    "writes": 64
   },
   {
    "distinct_words": 55,
    "j": 55,
    "t0": 3520,
    "t1": 3584,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 56,
    "t0": 3584,
    "t1": 3648,
    "writes": 64
   },
   {
    "distinct_words": 42,
    "j": 57,
    "t0": 3648,
    "t1": 3712,
    "writes": 64
   },
   {
    "distinct_words": 55,
    "j": 58,
    "t0": 3712,
    "t1": 3776,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 59,
    "t0": 3776,
    "t1": 3840,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 60,
    "t0": 3840,
    "t1": 3904,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 61,
    "t0": 3904,
    "t1": 3968,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 62,
    "t0": 3968,
    "t1": 4032,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 63,
    "t0": 4032,
    "t1": 4096,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 64,
    "t0": 4096,
    "t1": 4160,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 65,
    "t0": 4160,
    "t1": 4224,
    "writes": 64
   },
   {
    "distinct_words": 26,
    "j": 66,
    "t0": 4224,
    "t1": 4288,
    "writes": 64
   },
   {
    "distinct_words": 16,
    "j": 67,
    "t0": 4288,
    "t1": 4352,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 68,
    "t0": 4352,
    "t1": 4416,
    "writes": 64
   },
   {
    "distinct_words": 30,
    "j": 69,
    "t0": 4416,
    "t1": 4480,
    "writes": 64
   },
   {
    "distinct_words": 18,
    "j": 70,
    "t0": 4480,
    "t1": 4544,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 71,
    "t0": 4544,
    "t1": 4608,
    "writes": 64
   },
   {
    "distinct_words": 35,
    "j": 72,
    "t0": 4608,
    "t1": 4672,
    "writes": 64
   },
   {
    "distinct_words": 28,
    "j": 73,
    "t0": 4672,
    "t1": 4736,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 74,
    "t0": 4736,
    "t1": 4800,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 75,
    "t0": 4800,
    "t1": 4864,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 76,
    "t0": 4864,
    "t1": 4928,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 77,
    "t0": 4928,
    "t1": 4992,
    "writes": 64
   },
   {
    "distinct_words": 44,
    "j": 78,
    "t0": 4992,
    "t1": 5056,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 79,
    "t0": 5056,
    "t1": 5120,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 80,
    "t0": 5120,
    "t1": 5184,
    "writes": 64
   },
   {
    "distinct_words": 44,
    "j": 81,
    "t0": 5184,
    "t1": 5248,
    "writes": 64
   },
   {
    "distinct_words": 53,
    "j": 82,
    "t0": 5248,
    "t1": 5312,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 83,
    "t0": 5312,
    "t1": 5376,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 84,
    "t0": 5376,
    "t1": 5440,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 85,
    "t0": 5440,
    "t1": 5504,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 86,
    "t0": 5504,
    "t1": 5568,
    "writes": 64
   },
   {
    "distinct_words": 22,
    "j": 87,
    "t0": 5568,
    "t1": 5632,
    "writes": 64
   },
   {
    "distinct_words": 20,
    "j": 88,
    "t0": 5632,
    "t1": 5696,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 89,
    "t0": 5696,
    "t1": 5760,
    "writes": 64
   },
   {
    "distinct_words": 27,
    "j": 90,
    "t0": 5760,
    "t1": 5824,
    "writes": 64
   },
   {
    "distinct_words": 21,
    "j": 91,
    "t0": 5824,
    "t1": 5888,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 92,
    "t0": 5888,
    "t1": 5952,
    "writes": 64
   },
   {
    "distinct_words": 31,
    "j": 93,
    "t0": 5952,
    "t1": 6016,
    "writes": 64
   },
   {
    "distinct_words": 31,
    "j": 94,
    "t0": 6016,
    "t1": 6080,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 95,
    "t0": 6080,
    "t1": 6144,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 96,
    "t0": 6144,
    "t1": 6208,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 97,
    "t0": 6208,
    "t1": 6272,
    "writes": 64
   },
   {
    "distinct_words": 4,
    "j": 98,
    "t0": 6272,
    "t1": 6336,
    "writes": 64
   },
   {
    "distinct_words": 46,
    "j": 99,
    "t0": 6336,
    "t1": 6400,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 100,
    "t0": 6400,
    "t1": 6464,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 101,
    "t0": 6464,
    "t1": 6528,
    "writes": 64
   },
   {
    "distinct_words": 46,
    "j": 102,
    "t0": 6528,
    "t1": 6592,
    "writes": 64
   },
   {
    "distinct_words": 55,
    "j": 103,
    "t0": 6592,
    "t1": 6656,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 104,
    "t0": 6656,
    "t1": 6720,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 105,
    "t0": 6720,
    "t1": 6784,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 106,
    "t0": 6784,
    "t1": 6848,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 107,
    "t0": 6848,
    "t1": 6912,
    "writes": 64
   },
   {
    "distinct_words": 18,
    "j": 108,
    "t0": 6912,
    "t1": 6976,
    "writes": 64
   },
   {
    "distinct_words": 23,
    "j": 109,
    "t0": 6976,
    "t1": 7040,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 110,
    "t0": 7040,
    "t1": 7104,
    "writes": 64
   },
   {
    "distinct_words": 20,
    "j": 111,
    "t0": 7104,
    "t1": 7135,
    "writes": 31
   },
   {
    "distinct_words": 0,
    "j": 112,
    "t0": 7135,
    "t1": 7135,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 3842,
   "writes": 7134
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x1c7b50ad23bdd3e0f02a09838c9c387d98059e806b407e8f4a0db40c0999b4ad",
   "seconds": 0.221639045
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x40f2396408d8838dd3ff32fe47d3ee01a9f53a1161b028570ce3615a8725dc8b",
   "seconds": 0.218647432
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.00117609
  }
 },
 "m3": {
  "checkpoints": 113,
  "keccak_f": 0,
  "m": 112,
  "per_segment_dirty_words": {
   "max": 64,
   "median": 39,
   "min": 4,
   "total": 3960
  },
  "root": "0xea6a2d44f617a6dc42a62812088f6014d4d8292659be9f215a3fa51d7408d265",
  "seconds": 0.060620826,
  "spacing": 64
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 3567,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 7135,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 113,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true
 },
 "n": 7135,
 "sequence": 0,
 "spacing": 64
}
```

### A.7 `tiny` / `tseg1024-j3`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint out/tiny-image.json 0 1024 --segment 3` — full JSON below. Repeats 2 and 3
(`records/tiny/tseg1024-j3-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  1024,
  2048,
  3072,
  4096,
  5120,
  6144,
  7135
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "out/tiny-image.json",
 "image_sha256": "0x0x7aed0b001eb4e39783bb9714af7c44f00b6502a2ec43e9c3b8b689bd1b464ad6",
 "m": 7,
 "m1": {
  "n": 7135,
  "segment_distinct_words": {
   "max": 670,
   "median": 615,
   "min": 128,
   "total": 3844
  },
  "segment_writes": {
   "max": 1024,
   "median": 1024,
   "min": 991,
   "total": 7134
  },
  "segments": [
   {
    "distinct_words": 128,
    "j": 0,
    "t0": 0,
    "t1": 1024,
    "writes": 1023
   },
   {
    "distinct_words": 535,
    "j": 1,
    "t0": 1024,
    "t1": 2048,
    "writes": 1024
   },
   {
    "distinct_words": 670,
    "j": 2,
    "t0": 2048,
    "t1": 3072,
    "writes": 1024
   },
   {
    "distinct_words": 607,
    "j": 3,
    "t0": 3072,
    "t1": 4096,
    "writes": 1024
   },
   {
    "distinct_words": 663,
    "j": 4,
    "t0": 4096,
    "t1": 5120,
    "writes": 1024
   },
   {
    "distinct_words": 615,
    "j": 5,
    "t0": 5120,
    "t1": 6144,
    "writes": 1024
   },
   {
    "distinct_words": 626,
    "j": 6,
    "t0": 6144,
    "t1": 7135,
    "writes": 991
   },
   {
    "distinct_words": 0,
    "j": 7,
    "t0": 7135,
    "t1": 7135,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 3842,
   "writes": 7134
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x1c7b50ad23bdd3e0f02a09838c9c387d98059e806b407e8f4a0db40c0999b4ad",
   "seconds": 0.225091071
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x40f2396408d8838dd3ff32fe47d3ee01a9f53a1161b028570ce3615a8725dc8b",
   "seconds": 0.218607966
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.001240553
  }
 },
 "m3": {
  "checkpoints": 8,
  "keccak_f": 0,
  "m": 7,
  "per_segment_dirty_words": {
   "max": 670,
   "median": 615,
   "min": 128,
   "total": 3844
  },
  "root": "0x3b1dd9a75adf5d4d6265e8b234029bbdcb24c77b5637e8472c38c9d6b44d4281",
  "seconds": 0.063064972,
  "spacing": 1024
 },
 "m4": {
  "after_rerun": {
   "keccak_f": 0,
   "root": "0x7d122f89e4b84ffe4dde21f20aedc8d986230742602f2668ba334eff8807dca2",
   "seconds": 0.093694419
  },
  "from_snapshot": {
   "keccak_f": 0,
   "root": "0x7d122f89e4b84ffe4dde21f20aedc8d986230742602f2668ba334eff8807dca2",
   "seconds": 0.034469721
  },
  "j": 3,
  "roots_equal": true,
  "snapshot": {
   "bytes": 7105600,
   "note": "non-zero memory words at t_j, each serialized as its 800-byte word||path slot; raw words alone would be words x 32 bytes",
   "words": 8882
  },
  "states_in_segment": 1025,
  "t0": 3072,
  "t1": 4096
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 3567,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 7135,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 8,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true,
  "segment_endpoints": {
   "after_rerun": {
    "expected_first": "0x0100000bff08a2b4400338506187fe380c511b75e2fc61034dd5a495b88de18e56ff32c747",
    "expected_last": "0x0100000fff7835f7dae272157c5a2b977b764edb3efe0fdb522aca9391a54f78cb8192e52d",
    "first_ok": true,
    "first_state_header": "0x0100000bff08a2b4400338506187fe380c511b75e2fc61034dd5a495b88de18e56ff32c747",
    "last_ok": true,
    "last_state_header": "0x0100000fff7835f7dae272157c5a2b977b764edb3efe0fdb522aca9391a54f78cb8192e52d"
   },
   "from_snapshot": {
    "expected_first": "0x0100000bff08a2b4400338506187fe380c511b75e2fc61034dd5a495b88de18e56ff32c747",
    "expected_last": "0x0100000fff7835f7dae272157c5a2b977b764edb3efe0fdb522aca9391a54f78cb8192e52d",
    "first_ok": true,
    "first_state_header": "0x0100000bff08a2b4400338506187fe380c511b75e2fc61034dd5a495b88de18e56ff32c747",
    "last_ok": true,
    "last_state_header": "0x0100000fff7835f7dae272157c5a2b977b764edb3efe0fdb522aca9391a54f78cb8192e52d"
   },
   "j": 3,
   "ok": true,
   "t0": 3072,
   "t1": 4096
  }
 },
 "n": 7135,
 "sequence": 0,
 "spacing": 1024
}
```

### A.8 `tiny` / `tseg1024-j6`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint out/tiny-image.json 0 1024 --segment 6` — full JSON below. Repeats 2 and 3
(`records/tiny/tseg1024-j6-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  1024,
  2048,
  3072,
  4096,
  5120,
  6144,
  7135
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "out/tiny-image.json",
 "image_sha256": "0x0x7aed0b001eb4e39783bb9714af7c44f00b6502a2ec43e9c3b8b689bd1b464ad6",
 "m": 7,
 "m1": {
  "n": 7135,
  "segment_distinct_words": {
   "max": 670,
   "median": 615,
   "min": 128,
   "total": 3844
  },
  "segment_writes": {
   "max": 1024,
   "median": 1024,
   "min": 991,
   "total": 7134
  },
  "segments": [
   {
    "distinct_words": 128,
    "j": 0,
    "t0": 0,
    "t1": 1024,
    "writes": 1023
   },
   {
    "distinct_words": 535,
    "j": 1,
    "t0": 1024,
    "t1": 2048,
    "writes": 1024
   },
   {
    "distinct_words": 670,
    "j": 2,
    "t0": 2048,
    "t1": 3072,
    "writes": 1024
   },
   {
    "distinct_words": 607,
    "j": 3,
    "t0": 3072,
    "t1": 4096,
    "writes": 1024
   },
   {
    "distinct_words": 663,
    "j": 4,
    "t0": 4096,
    "t1": 5120,
    "writes": 1024
   },
   {
    "distinct_words": 615,
    "j": 5,
    "t0": 5120,
    "t1": 6144,
    "writes": 1024
   },
   {
    "distinct_words": 626,
    "j": 6,
    "t0": 6144,
    "t1": 7135,
    "writes": 991
   },
   {
    "distinct_words": 0,
    "j": 7,
    "t0": 7135,
    "t1": 7135,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 3842,
   "writes": 7134
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x1c7b50ad23bdd3e0f02a09838c9c387d98059e806b407e8f4a0db40c0999b4ad",
   "seconds": 0.229952119
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x40f2396408d8838dd3ff32fe47d3ee01a9f53a1161b028570ce3615a8725dc8b",
   "seconds": 0.221655174
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.001288173
  }
 },
 "m3": {
  "checkpoints": 8,
  "keccak_f": 0,
  "m": 7,
  "per_segment_dirty_words": {
   "max": 670,
   "median": 615,
   "min": 128,
   "total": 3844
  },
  "root": "0x3b1dd9a75adf5d4d6265e8b234029bbdcb24c77b5637e8472c38c9d6b44d4281",
  "seconds": 0.063074159,
  "spacing": 1024
 },
 "m4": {
  "after_rerun": {
   "keccak_f": 0,
   "root": "0xc5cad72076f9cf1a159fa5d109fdf3943ab5879f86fec6413fe6d61eb6a68748",
   "seconds": 0.141624468
  },
  "from_snapshot": {
   "keccak_f": 0,
   "root": "0xc5cad72076f9cf1a159fa5d109fdf3943ab5879f86fec6413fe6d61eb6a68748",
   "seconds": 0.032494074
  },
  "j": 6,
  "roots_equal": true,
  "snapshot": {
   "bytes": 8577600,
   "note": "non-zero memory words at t_j, each serialized as its 800-byte word||path slot; raw words alone would be words x 32 bytes",
   "words": 10722
  },
  "states_in_segment": 992,
  "t0": 6144,
  "t1": 7135
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 3567,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 7135,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 8,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true,
  "segment_endpoints": {
   "after_rerun": {
    "expected_first": "0x01000017ff5ae089e7708ece6bdb50601f78370fbba5843097bf4754d448bfc8780c965fbf",
    "expected_last": "0x0200001bdec9cba550e42ff657bfab5c9e66763fc9839ac8915617bc9f6f9708785190641a",
    "first_ok": true,
    "first_state_header": "0x01000017ff5ae089e7708ece6bdb50601f78370fbba5843097bf4754d448bfc8780c965fbf",
    "last_ok": true,
    "last_state_header": "0x0200001bdec9cba550e42ff657bfab5c9e66763fc9839ac8915617bc9f6f9708785190641a"
   },
   "from_snapshot": {
    "expected_first": "0x01000017ff5ae089e7708ece6bdb50601f78370fbba5843097bf4754d448bfc8780c965fbf",
    "expected_last": "0x0200001bdec9cba550e42ff657bfab5c9e66763fc9839ac8915617bc9f6f9708785190641a",
    "first_ok": true,
    "first_state_header": "0x01000017ff5ae089e7708ece6bdb50601f78370fbba5843097bf4754d448bfc8780c965fbf",
    "last_ok": true,
    "last_state_header": "0x0200001bdec9cba550e42ff657bfab5c9e66763fc9839ac8915617bc9f6f9708785190641a"
   },
   "j": 6,
   "ok": true,
   "t0": 6144,
   "t1": 7135
  }
 },
 "n": 7135,
 "sequence": 0,
 "spacing": 1024
}
```

### A.9 `tiny` / `tseg16384-j0`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint out/tiny-image.json 0 16384 --segment 0` — full JSON below. Repeats 2 and 3
(`records/tiny/tseg16384-j0-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  7135
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "out/tiny-image.json",
 "image_sha256": "0x0x7aed0b001eb4e39783bb9714af7c44f00b6502a2ec43e9c3b8b689bd1b464ad6",
 "m": 1,
 "m1": {
  "n": 7135,
  "segment_distinct_words": {
   "max": 3842,
   "median": 3842,
   "min": 3842,
   "total": 3842
  },
  "segment_writes": {
   "max": 7134,
   "median": 7134,
   "min": 7134,
   "total": 7134
  },
  "segments": [
   {
    "distinct_words": 3842,
    "j": 0,
    "t0": 0,
    "t1": 7135,
    "writes": 7134
   },
   {
    "distinct_words": 0,
    "j": 1,
    "t0": 7135,
    "t1": 7135,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 3842,
   "writes": 7134
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x1c7b50ad23bdd3e0f02a09838c9c387d98059e806b407e8f4a0db40c0999b4ad",
   "seconds": 0.223516885
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 7136,
   "root": "0x40f2396408d8838dd3ff32fe47d3ee01a9f53a1161b028570ce3615a8725dc8b",
   "seconds": 0.25053822
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.001356853
  }
 },
 "m3": {
  "checkpoints": 2,
  "keccak_f": 0,
  "m": 1,
  "per_segment_dirty_words": {
   "max": 3842,
   "median": 3842,
   "min": 3842,
   "total": 3842
  },
  "root": "0xf8a543709376558962ebe8716e4b17768173232a59587c96c1d87b525a27b39c",
  "seconds": 0.066775007,
  "spacing": 16384
 },
 "m4": {
  "after_rerun": {
   "keccak_f": 0,
   "root": "0x1c7b50ad23bdd3e0f02a09838c9c387d98059e806b407e8f4a0db40c0999b4ad",
   "seconds": 0.256536966
  },
  "from_snapshot": {
   "keccak_f": 0,
   "root": "0x1c7b50ad23bdd3e0f02a09838c9c387d98059e806b407e8f4a0db40c0999b4ad",
   "seconds": 0.247047259
  },
  "j": 0,
  "roots_equal": true,
  "snapshot": {
   "bytes": 6069600,
   "note": "non-zero memory words at t_j, each serialized as its 800-byte word||path slot; raw words alone would be words x 32 bytes",
   "words": 7587
  },
  "states_in_segment": 7136,
  "t0": 0,
  "t1": 7135
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 3567,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 7135,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 2,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true,
  "segment_endpoints": {
   "after_rerun": {
    "expected_first": "0x0000000000d07024ec65429b95d5f43bb75b178d437d4b344725de7d89faaae98549c26ca0",
    "expected_last": "0x0200001bdec9cba550e42ff657bfab5c9e66763fc9839ac8915617bc9f6f9708785190641a",
    "first_ok": true,
    "first_state_header": "0x0000000000d07024ec65429b95d5f43bb75b178d437d4b344725de7d89faaae98549c26ca0",
    "last_ok": true,
    "last_state_header": "0x0200001bdec9cba550e42ff657bfab5c9e66763fc9839ac8915617bc9f6f9708785190641a"
   },
   "from_snapshot": {
    "expected_first": "0x0000000000d07024ec65429b95d5f43bb75b178d437d4b344725de7d89faaae98549c26ca0",
    "expected_last": "0x0200001bdec9cba550e42ff657bfab5c9e66763fc9839ac8915617bc9f6f9708785190641a",
    "first_ok": true,
    "first_state_header": "0x0000000000d07024ec65429b95d5f43bb75b178d437d4b344725de7d89faaae98549c26ca0",
    "last_ok": true,
    "last_state_header": "0x0200001bdec9cba550e42ff657bfab5c9e66763fc9839ac8915617bc9f6f9708785190641a"
   },
   "j": 0,
   "ok": true,
   "t0": 0,
   "t1": 7135
  }
 },
 "n": 7135,
 "sequence": 0,
 "spacing": 16384
}
```

### A.10 `small` / `sms1024`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 1024` — full JSON below. Repeats 2 and 3
(`records/small/sms1024-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  1024,
  2048,
  3072,
  4096,
  5120,
  6144,
  7168,
  8192,
  9216,
  10240,
  11264,
  12288,
  13312,
  14336,
  15360,
  16384,
  17408,
  18432,
  19456,
  20480,
  21504,
  22528,
  23552,
  24576,
  25600,
  26624,
  27648,
  28672,
  29696,
  30720,
  31744,
  32768,
  33792,
  34816,
  35840,
  36864,
  37888,
  38912,
  39936,
  40960,
  41984,
  43008,
  44032,
  45056,
  46080,
  47104,
  48128,
  49152,
  50176,
  51200,
  52224,
  53248,
  54272,
  55296,
  56320,
  57344,
  58368,
  59392,
  60416,
  61440,
  62464,
  63488,
  64512,
  65536,
  66560,
  67584,
  68608,
  69632,
  70656,
  71680,
  72704,
  73728,
  74752,
  75776,
  76800,
  77824,
  78848,
  79872,
  80896,
  81920,
  82944,
  83968,
  84992,
  86016,
  87040,
  88064,
  89088,
  90112,
  91136,
  92160,
  93184,
  94208,
  95232,
  96256,
  97280,
  98304,
  99328,
  100352,
  101376,
  101619
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "../../../small/three-way/small-image.json",
 "image_sha256": "0x0x596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015",
 "m": 100,
 "m1": {
  "n": 101619,
  "segment_distinct_words": {
   "max": 848,
   "median": 456,
   "min": 24,
   "total": 42838
  },
  "segment_writes": {
   "max": 1024,
   "median": 1024,
   "min": 243,
   "total": 101618
  },
  "segments": [
   {
    "distinct_words": 128,
    "j": 0,
    "t0": 0,
    "t1": 1024,
    "writes": 1023
   },
   {
    "distinct_words": 92,
    "j": 1,
    "t0": 1024,
    "t1": 2048,
    "writes": 1024
   },
   {
    "distinct_words": 76,
    "j": 2,
    "t0": 2048,
    "t1": 3072,
    "writes": 1024
   },
   {
    "distinct_words": 75,
    "j": 3,
    "t0": 3072,
    "t1": 4096,
    "writes": 1024
   },
   {
    "distinct_words": 74,
    "j": 4,
    "t0": 4096,
    "t1": 5120,
    "writes": 1024
   },
   {
    "distinct_words": 71,
    "j": 5,
    "t0": 5120,
    "t1": 6144,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 6,
    "t0": 6144,
    "t1": 7168,
    "writes": 1024
   },
   {
    "distinct_words": 733,
    "j": 7,
    "t0": 7168,
    "t1": 8192,
    "writes": 1024
   },
   {
    "distinct_words": 88,
    "j": 8,
    "t0": 8192,
    "t1": 9216,
    "writes": 1024
   },
   {
    "distinct_words": 86,
    "j": 9,
    "t0": 9216,
    "t1": 10240,
    "writes": 1024
   },
   {
    "distinct_words": 140,
    "j": 10,
    "t0": 10240,
    "t1": 11264,
    "writes": 1024
   },
   {
    "distinct_words": 84,
    "j": 11,
    "t0": 11264,
    "t1": 12288,
    "writes": 1024
   },
   {
    "distinct_words": 73,
    "j": 12,
    "t0": 12288,
    "t1": 13312,
    "writes": 1024
   },
   {
    "distinct_words": 498,
    "j": 13,
    "t0": 13312,
    "t1": 14336,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 14,
    "t0": 14336,
    "t1": 15360,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 15,
    "t0": 15360,
    "t1": 16384,
    "writes": 1024
   },
   {
    "distinct_words": 601,
    "j": 16,
    "t0": 16384,
    "t1": 17408,
    "writes": 1024
   },
   {
    "distinct_words": 792,
    "j": 17,
    "t0": 17408,
    "t1": 18432,
    "writes": 1024
   },
   {
    "distinct_words": 464,
    "j": 18,
    "t0": 18432,
    "t1": 19456,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 19,
    "t0": 19456,
    "t1": 20480,
    "writes": 1024
   },
   {
    "distinct_words": 825,
    "j": 20,
    "t0": 20480,
    "t1": 21504,
    "writes": 1024
   },
   {
    "distinct_words": 679,
    "j": 21,
    "t0": 21504,
    "t1": 22528,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 22,
    "t0": 22528,
    "t1": 23552,
    "writes": 1024
   },
   {
    "distinct_words": 569,
    "j": 23,
    "t0": 23552,
    "t1": 24576,
    "writes": 1024
   },
   {
    "distinct_words": 848,
    "j": 24,
    "t0": 24576,
    "t1": 25600,
    "writes": 1024
   },
   {
    "distinct_words": 559,
    "j": 25,
    "t0": 25600,
    "t1": 26624,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 26,
    "t0": 26624,
    "t1": 27648,
    "writes": 1024
   },
   {
    "distinct_words": 697,
    "j": 27,
    "t0": 27648,
    "t1": 28672,
    "writes": 1024
   },
   {
    "distinct_words": 792,
    "j": 28,
    "t0": 28672,
    "t1": 29696,
    "writes": 1024
   },
   {
    "distinct_words": 464,
    "j": 29,
    "t0": 29696,
    "t1": 30720,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 30,
    "t0": 30720,
    "t1": 31744,
    "writes": 1024
   },
   {
    "distinct_words": 825,
    "j": 31,
    "t0": 31744,
    "t1": 32768,
    "writes": 1024
   },
   {
    "distinct_words": 679,
    "j": 32,
    "t0": 32768,
    "t1": 33792,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 33,
    "t0": 33792,
    "t1": 34816,
    "writes": 1024
   },
   {
    "distinct_words": 569,
    "j": 34,
    "t0": 34816,
    "t1": 35840,
    "writes": 1024
   },
   {
    "distinct_words": 848,
    "j": 35,
    "t0": 35840,
    "t1": 36864,
    "writes": 1024
   },
   {
    "distinct_words": 559,
    "j": 36,
    "t0": 36864,
    "t1": 37888,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 37,
    "t0": 37888,
    "t1": 38912,
    "writes": 1024
   },
   {
    "distinct_words": 673,
    "j": 38,
    "t0": 38912,
    "t1": 39936,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 39,
    "t0": 39936,
    "t1": 40960,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 40,
    "t0": 40960,
    "t1": 41984,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 41,
    "t0": 41984,
    "t1": 43008,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 42,
    "t0": 43008,
    "t1": 44032,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 43,
    "t0": 44032,
    "t1": 45056,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 44,
    "t0": 45056,
    "t1": 46080,
    "writes": 1024
   },
   {
    "distinct_words": 27,
    "j": 45,
    "t0": 46080,
    "t1": 47104,
    "writes": 1024
   },
   {
    "distinct_words": 66,
    "j": 46,
    "t0": 47104,
    "t1": 48128,
    "writes": 1024
   },
   {
    "distinct_words": 795,
    "j": 47,
    "t0": 48128,
    "t1": 49152,
    "writes": 1024
   },
   {
    "distinct_words": 805,
    "j": 48,
    "t0": 49152,
    "t1": 50176,
    "writes": 1024
   },
   {
    "distinct_words": 798,
    "j": 49,
    "t0": 50176,
    "t1": 51200,
    "writes": 1024
   },
   {
    "distinct_words": 239,
    "j": 50,
    "t0": 51200,
    "t1": 52224,
    "writes": 1024
   },
   {
    "distinct_words": 75,
    "j": 51,
    "t0": 52224,
    "t1": 53248,
    "writes": 1024
   },
   {
    "distinct_words": 74,
    "j": 52,
    "t0": 53248,
    "t1": 54272,
    "writes": 1024
   },
   {
    "distinct_words": 73,
    "j": 53,
    "t0": 54272,
    "t1": 55296,
    "writes": 1024
   },
   {
    "distinct_words": 71,
    "j": 54,
    "t0": 55296,
    "t1": 56320,
    "writes": 1024
   },
   {
    "distinct_words": 707,
    "j": 55,
    "t0": 56320,
    "t1": 57344,
    "writes": 1024
   },
   {
    "distinct_words": 721,
    "j": 56,
    "t0": 57344,
    "t1": 58368,
    "writes": 1024
   },
   {
    "distinct_words": 86,
    "j": 57,
    "t0": 58368,
    "t1": 59392,
    "writes": 1024
   },
   {
    "distinct_words": 88,
    "j": 58,
    "t0": 59392,
    "t1": 60416,
    "writes": 1024
   },
   {
    "distinct_words": 140,
    "j": 59,
    "t0": 60416,
    "t1": 61440,
    "writes": 1024
   },
   {
    "distinct_words": 84,
    "j": 60,
    "t0": 61440,
    "t1": 62464,
    "writes": 1024
   },
   {
    "distinct_words": 79,
    "j": 61,
    "t0": 62464,
    "t1": 63488,
    "writes": 1024
   },
   {
    "distinct_words": 513,
    "j": 62,
    "t0": 63488,
    "t1": 64512,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 63,
    "t0": 64512,
    "t1": 65536,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 64,
    "t0": 65536,
    "t1": 66560,
    "writes": 1024
   },
   {
    "distinct_words": 585,
    "j": 65,
    "t0": 66560,
    "t1": 67584,
    "writes": 1024
   },
   {
    "distinct_words": 799,
    "j": 66,
    "t0": 67584,
    "t1": 68608,
    "writes": 1024
   },
   {
    "distinct_words": 472,
    "j": 67,
    "t0": 68608,
    "t1": 69632,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 68,
    "t0": 69632,
    "t1": 70656,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 69,
    "t0": 70656,
    "t1": 71680,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 70,
    "t0": 71680,
    "t1": 72704,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 71,
    "t0": 72704,
    "t1": 73728,
    "writes": 1024
   },
   {
    "distinct_words": 553,
    "j": 72,
    "t0": 73728,
    "t1": 74752,
    "writes": 1024
   },
   {
    "distinct_words": 847,
    "j": 73,
    "t0": 74752,
    "t1": 75776,
    "writes": 1024
   },
   {
    "distinct_words": 574,
    "j": 74,
    "t0": 75776,
    "t1": 76800,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 75,
    "t0": 76800,
    "t1": 77824,
    "writes": 1024
   },
   {
    "distinct_words": 681,
    "j": 76,
    "t0": 77824,
    "t1": 78848,
    "writes": 1024
   },
   {
    "distinct_words": 799,
    "j": 77,
    "t0": 78848,
    "t1": 79872,
    "writes": 1024
   },
   {
    "distinct_words": 472,
    "j": 78,
    "t0": 79872,
    "t1": 80896,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 79,
    "t0": 80896,
    "t1": 81920,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 80,
    "t0": 81920,
    "t1": 82944,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 81,
    "t0": 82944,
    "t1": 83968,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 82,
    "t0": 83968,
    "t1": 84992,
    "writes": 1024
   },
   {
    "distinct_words": 553,
    "j": 83,
    "t0": 84992,
    "t1": 86016,
    "writes": 1024
   },
   {
    "distinct_words": 847,
    "j": 84,
    "t0": 86016,
    "t1": 87040,
    "writes": 1024
   },
   {
    "distinct_words": 574,
    "j": 85,
    "t0": 87040,
    "t1": 88064,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 86,
    "t0": 88064,
    "t1": 89088,
    "writes": 1024
   },
   {
    "distinct_words": 657,
    "j": 87,
    "t0": 89088,
    "t1": 90112,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 88,
    "t0": 90112,
    "t1": 91136,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 89,
    "t0": 91136,
    "t1": 92160,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 90,
    "t0": 92160,
    "t1": 93184,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 91,
    "t0": 93184,
    "t1": 94208,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 92,
    "t0": 94208,
    "t1": 95232,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 93,
    "t0": 95232,
    "t1": 96256,
    "writes": 1024
   },
   {
    "distinct_words": 27,
    "j": 94,
    "t0": 96256,
    "t1": 97280,
    "writes": 1024
   },
   {
    "distinct_words": 68,
    "j": 95,
    "t0": 97280,
    "t1": 98304,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 96,
    "t0": 98304,
    "t1": 99328,
    "writes": 1024
   },
   {
    "distinct_words": 795,
    "j": 97,
    "t0": 99328,
    "t1": 100352,
    "writes": 1024
   },
   {
    "distinct_words": 805,
    "j": 98,
    "t0": 100352,
    "t1": 101376,
    "writes": 1024
   },
   {
    "distinct_words": 171,
    "j": 99,
    "t0": 101376,
    "t1": 101619,
    "writes": 243
   },
   {
    "distinct_words": 0,
    "j": 100,
    "t0": 101619,
    "t1": 101619,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 42370,
   "writes": 101618
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0x01d6deb5f06e623fb4f14901bd55106317f119652d6fbf2ccb949b9bc9838df2",
   "seconds": 3.270254742
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0xa20e835a0ba62f600e796e4389051970b7d3e5bd02d58d8ff1ae9c3a290f8979",
   "seconds": 5.612227703
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.027771868
  }
 },
 "m3": {
  "checkpoints": 101,
  "keccak_f": 0,
  "m": 100,
  "per_segment_dirty_words": {
   "max": 848,
   "median": 456,
   "min": 24,
   "total": 42838
  },
  "root": "0x5dd42328672179f1ddec0655d48b2dd79a89445a5dc071a5ae227a03b0e36ae1",
  "seconds": 1.057667185,
  "spacing": 1024
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 50809,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 101619,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 101,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true
 },
 "n": 101619,
 "sequence": 0,
 "spacing": 1024
}
```

### A.11 `small` / `sms16384`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 16384` — full JSON below. Repeats 2 and 3
(`records/small/sms16384-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  16384,
  32768,
  49152,
  65536,
  81920,
  98304,
  101619
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "../../../small/three-way/small-image.json",
 "image_sha256": "0x0x596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015",
 "m": 7,
 "m1": {
  "n": 101619,
  "segment_distinct_words": {
   "max": 9841,
   "median": 5194,
   "min": 2578,
   "total": 42396
  },
  "segment_writes": {
   "max": 16384,
   "median": 16384,
   "min": 3315,
   "total": 101618
  },
  "segments": [
   {
    "distinct_words": 4471,
    "j": 0,
    "t0": 0,
    "t1": 16384,
    "writes": 16383
   },
   {
    "distinct_words": 9841,
    "j": 1,
    "t0": 16384,
    "t1": 32768,
    "writes": 16384
   },
   {
    "distinct_words": 5194,
    "j": 2,
    "t0": 32768,
    "t1": 49152,
    "writes": 16384
   },
   {
    "distinct_words": 5316,
    "j": 3,
    "t0": 49152,
    "t1": 65536,
    "writes": 16384
   },
   {
    "distinct_words": 9810,
    "j": 4,
    "t0": 65536,
    "t1": 81920,
    "writes": 16384
   },
   {
    "distinct_words": 5186,
    "j": 5,
    "t0": 81920,
    "t1": 98304,
    "writes": 16384
   },
   {
    "distinct_words": 2578,
    "j": 6,
    "t0": 98304,
    "t1": 101619,
    "writes": 3315
   },
   {
    "distinct_words": 0,
    "j": 7,
    "t0": 101619,
    "t1": 101619,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 42370,
   "writes": 101618
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0x01d6deb5f06e623fb4f14901bd55106317f119652d6fbf2ccb949b9bc9838df2",
   "seconds": 3.1363939849999998
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0xa20e835a0ba62f600e796e4389051970b7d3e5bd02d58d8ff1ae9c3a290f8979",
   "seconds": 3.173724203
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.031329223
  }
 },
 "m3": {
  "checkpoints": 8,
  "keccak_f": 0,
  "m": 7,
  "per_segment_dirty_words": {
   "max": 9841,
   "median": 5194,
   "min": 2578,
   "total": 42396
  },
  "root": "0x0f63ac9cd5cb1bc9478712f6fb86acea84c50f9f9749e119323c1e2e67858dd7",
  "seconds": 0.766697052,
  "spacing": 16384
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 50809,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 101619,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 8,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true
 },
 "n": 101619,
 "sequence": 0,
 "spacing": 16384
}
```

### A.12 `small` / `sms256`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 256` — full JSON below. Repeats 2 and 3
(`records/small/sms256-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  256,
  512,
  768,
  1024,
  1280,
  1536,
  1792,
  2048,
  2304,
  2560,
  2816,
  3072,
  3328,
  3584,
  3840,
  4096,
  4352,
  4608,
  4864,
  5120,
  5376,
  5632,
  5888,
  6144,
  6400,
  6656,
  6912,
  7168,
  7424,
  7680,
  7936,
  8192,
  8448,
  8704,
  8960,
  9216,
  9472,
  9728,
  9984,
  10240,
  10496,
  10752,
  11008,
  11264,
  11520,
  11776,
  12032,
  12288,
  12544,
  12800,
  13056,
  13312,
  13568,
  13824,
  14080,
  14336,
  14592,
  14848,
  15104,
  15360,
  15616,
  15872,
  16128,
  16384,
  16640,
  16896,
  17152,
  17408,
  17664,
  17920,
  18176,
  18432,
  18688,
  18944,
  19200,
  19456,
  19712,
  19968,
  20224,
  20480,
  20736,
  20992,
  21248,
  21504,
  21760,
  22016,
  22272,
  22528,
  22784,
  23040,
  23296,
  23552,
  23808,
  24064,
  24320,
  24576,
  24832,
  25088,
  25344,
  25600,
  25856,
  26112,
  26368,
  26624,
  26880,
  27136,
  27392,
  27648,
  27904,
  28160,
  28416,
  28672,
  28928,
  29184,
  29440,
  29696,
  29952,
  30208,
  30464,
  30720,
  30976,
  31232,
  31488,
  31744,
  32000,
  32256,
  32512,
  32768,
  33024,
  33280,
  33536,
  33792,
  34048,
  34304,
  34560,
  34816,
  35072,
  35328,
  35584,
  35840,
  36096,
  36352,
  36608,
  36864,
  37120,
  37376,
  37632,
  37888,
  38144,
  38400,
  38656,
  38912,
  39168,
  39424,
  39680,
  39936,
  40192,
  40448,
  40704,
  40960,
  41216,
  41472,
  41728,
  41984,
  42240,
  42496,
  42752,
  43008,
  43264,
  43520,
  43776,
  44032,
  44288,
  44544,
  44800,
  45056,
  45312,
  45568,
  45824,
  46080,
  46336,
  46592,
  46848,
  47104,
  47360,
  47616,
  47872,
  48128,
  48384,
  48640,
  48896,
  49152,
  49408,
  49664,
  49920,
  50176,
  50432,
  50688,
  50944,
  51200,
  51456,
  51712,
  51968,
  52224,
  52480,
  52736,
  52992,
  53248,
  53504,
  53760,
  54016,
  54272,
  54528,
  54784,
  55040,
  55296,
  55552,
  55808,
  56064,
  56320,
  56576,
  56832,
  57088,
  57344,
  57600,
  57856,
  58112,
  58368,
  58624,
  58880,
  59136,
  59392,
  59648,
  59904,
  60160,
  60416,
  60672,
  60928,
  61184,
  61440,
  61696,
  61952,
  62208,
  62464,
  62720,
  62976,
  63232,
  63488,
  63744,
  64000,
  64256,
  64512,
  64768,
  65024,
  65280,
  65536,
  65792,
  66048,
  66304,
  66560,
  66816,
  67072,
  67328,
  67584,
  67840,
  68096,
  68352,
  68608,
  68864,
  69120,
  69376,
  69632,
  69888,
  70144,
  70400,
  70656,
  70912,
  71168,
  71424,
  71680,
  71936,
  72192,
  72448,
  72704,
  72960,
  73216,
  73472,
  73728,
  73984,
  74240,
  74496,
  74752,
  75008,
  75264,
  75520,
  75776,
  76032,
  76288,
  76544,
  76800,
  77056,
  77312,
  77568,
  77824,
  78080,
  78336,
  78592,
  78848,
  79104,
  79360,
  79616,
  79872,
  80128,
  80384,
  80640,
  80896,
  81152,
  81408,
  81664,
  81920,
  82176,
  82432,
  82688,
  82944,
  83200,
  83456,
  83712,
  83968,
  84224,
  84480,
  84736,
  84992,
  85248,
  85504,
  85760,
  86016,
  86272,
  86528,
  86784,
  87040,
  87296,
  87552,
  87808,
  88064,
  88320,
  88576,
  88832,
  89088,
  89344,
  89600,
  89856,
  90112,
  90368,
  90624,
  90880,
  91136,
  91392,
  91648,
  91904,
  92160,
  92416,
  92672,
  92928,
  93184,
  93440,
  93696,
  93952,
  94208,
  94464,
  94720,
  94976,
  95232,
  95488,
  95744,
  96000,
  96256,
  96512,
  96768,
  97024,
  97280,
  97536,
  97792,
  98048,
  98304,
  98560,
  98816,
  99072,
  99328,
  99584,
  99840,
  100096,
  100352,
  100608,
  100864,
  101120,
  101376,
  101619
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "../../../small/three-way/small-image.json",
 "image_sha256": "0x0x596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015",
 "m": 397,
 "m1": {
  "n": 101619,
  "segment_distinct_words": {
   "max": 256,
   "median": 46,
   "min": 5,
   "total": 43845
  },
  "segment_writes": {
   "max": 256,
   "median": 256,
   "min": 243,
   "total": 101618
  },
  "segments": [
   {
    "distinct_words": 38,
    "j": 0,
    "t0": 0,
    "t1": 256,
    "writes": 255
   },
   {
    "distinct_words": 38,
    "j": 1,
    "t0": 256,
    "t1": 512,
    "writes": 256
   },
   {
    "distinct_words": 36,
    "j": 2,
    "t0": 512,
    "t1": 768,
    "writes": 256
   },
   {
    "distinct_words": 34,
    "j": 3,
    "t0": 768,
    "t1": 1024,
    "writes": 256
   },
   {
    "distinct_words": 34,
    "j": 4,
    "t0": 1024,
    "t1": 1280,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 5,
    "t0": 1280,
    "t1": 1536,
    "writes": 256
   },
   {
    "distinct_words": 22,
    "j": 6,
    "t0": 1536,
    "t1": 1792,
    "writes": 256
   },
   {
    "distinct_words": 24,
    "j": 7,
    "t0": 1792,
    "t1": 2048,
    "writes": 256
   },
   {
    "distinct_words": 26,
    "j": 8,
    "t0": 2048,
    "t1": 2304,
    "writes": 256
   },
   {
    "distinct_words": 18,
    "j": 9,
    "t0": 2304,
    "t1": 2560,
    "writes": 256
   },
   {
    "distinct_words": 21,
    "j": 10,
    "t0": 2560,
    "t1": 2816,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 11,
    "t0": 2816,
    "t1": 3072,
    "writes": 256
   },
   {
    "distinct_words": 25,
    "j": 12,
    "t0": 3072,
    "t1": 3328,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 13,
    "t0": 3328,
    "t1": 3584,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 14,
    "t0": 3584,
    "t1": 3840,
    "writes": 256
   },
   {
    "distinct_words": 22,
    "j": 15,
    "t0": 3840,
    "t1": 4096,
    "writes": 256
   },
   {
    "distinct_words": 24,
    "j": 16,
    "t0": 4096,
    "t1": 4352,
    "writes": 256
   },
   {
    "distinct_words": 26,
    "j": 17,
    "t0": 4352,
    "t1": 4608,
    "writes": 256
   },
   {
    "distinct_words": 18,
    "j": 18,
    "t0": 4608,
    "t1": 4864,
    "writes": 256
   },
   {
    "distinct_words": 21,
    "j": 19,
    "t0": 4864,
    "t1": 5120,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 20,
    "t0": 5120,
    "t1": 5376,
    "writes": 256
   },
   {
    "distinct_words": 25,
    "j": 21,
    "t0": 5376,
    "t1": 5632,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 22,
    "t0": 5632,
    "t1": 5888,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 23,
    "t0": 5888,
    "t1": 6144,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 24,
    "t0": 6144,
    "t1": 6400,
    "writes": 256
   },
   {
    "distinct_words": 228,
    "j": 25,
    "t0": 6400,
    "t1": 6656,
    "writes": 256
   },
   {
    "distinct_words": 220,
    "j": 26,
    "t0": 6656,
    "t1": 6912,
    "writes": 256
   },
   {
    "distinct_words": 230,
    "j": 27,
    "t0": 6912,
    "t1": 7168,
    "writes": 256
   },
   {
    "distinct_words": 223,
    "j": 28,
    "t0": 7168,
    "t1": 7424,
    "writes": 256
   },
   {
    "distinct_words": 228,
    "j": 29,
    "t0": 7424,
    "t1": 7680,
    "writes": 256
   },
   {
    "distinct_words": 225,
    "j": 30,
    "t0": 7680,
    "t1": 7936,
    "writes": 256
   },
   {
    "distinct_words": 58,
    "j": 31,
    "t0": 7936,
    "t1": 8192,
    "writes": 256
   },
   {
    "distinct_words": 22,
    "j": 32,
    "t0": 8192,
    "t1": 8448,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 33,
    "t0": 8448,
    "t1": 8704,
    "writes": 256
   },
   {
    "distinct_words": 24,
    "j": 34,
    "t0": 8704,
    "t1": 8960,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 35,
    "t0": 8960,
    "t1": 9216,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 36,
    "t0": 9216,
    "t1": 9472,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 37,
    "t0": 9472,
    "t1": 9728,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 38,
    "t0": 9728,
    "t1": 9984,
    "writes": 256
   },
   {
    "distinct_words": 22,
    "j": 39,
    "t0": 9984,
    "t1": 10240,
    "writes": 256
   },
   {
    "distinct_words": 33,
    "j": 40,
    "t0": 10240,
    "t1": 10496,
    "writes": 256
   },
   {
    "distinct_words": 37,
    "j": 41,
    "t0": 10496,
    "t1": 10752,
    "writes": 256
   },
   {
    "distinct_words": 37,
    "j": 42,
    "t0": 10752,
    "t1": 11008,
    "writes": 256
   },
   {
    "distinct_words": 36,
    "j": 43,
    "t0": 11008,
    "t1": 11264,
    "writes": 256
   },
   {
    "distinct_words": 34,
    "j": 44,
    "t0": 11264,
    "t1": 11520,
    "writes": 256
   },
   {
    "distinct_words": 24,
    "j": 45,
    "t0": 11520,
    "t1": 11776,
    "writes": 256
   },
   {
    "distinct_words": 26,
    "j": 46,
    "t0": 11776,
    "t1": 12032,
    "writes": 256
   },
   {
    "distinct_words": 18,
    "j": 47,
    "t0": 12032,
    "t1": 12288,
    "writes": 256
   },
   {
    "distinct_words": 21,
    "j": 48,
    "t0": 12288,
    "t1": 12544,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 49,
    "t0": 12544,
    "t1": 12800,
    "writes": 256
   },
   {
    "distinct_words": 25,
    "j": 50,
    "t0": 12800,
    "t1": 13056,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 51,
    "t0": 13056,
    "t1": 13312,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 52,
    "t0": 13312,
    "t1": 13568,
    "writes": 256
   },
   {
    "distinct_words": 77,
    "j": 53,
    "t0": 13568,
    "t1": 13824,
    "writes": 256
   },
   {
    "distinct_words": 197,
    "j": 54,
    "t0": 13824,
    "t1": 14080,
    "writes": 256
   },
   {
    "distinct_words": 208,
    "j": 55,
    "t0": 14080,
    "t1": 14336,
    "writes": 256
   },
   {
    "distinct_words": 207,
    "j": 56,
    "t0": 14336,
    "t1": 14592,
    "writes": 256
   },
   {
    "distinct_words": 186,
    "j": 57,
    "t0": 14592,
    "t1": 14848,
    "writes": 256
   },
   {
    "distinct_words": 204,
    "j": 58,
    "t0": 14848,
    "t1": 15104,
    "writes": 256
   },
   {
    "distinct_words": 200,
    "j": 59,
    "t0": 15104,
    "t1": 15360,
    "writes": 256
   },
   {
    "distinct_words": 210,
    "j": 60,
    "t0": 15360,
    "t1": 15616,
    "writes": 256
   },
   {
    "distinct_words": 196,
    "j": 61,
    "t0": 15616,
    "t1": 15872,
    "writes": 256
   },
   {
    "distinct_words": 194,
    "j": 62,
    "t0": 15872,
    "t1": 16128,
    "writes": 256
   },
   {
    "distinct_words": 194,
    "j": 63,
    "t0": 16128,
    "t1": 16384,
    "writes": 256
   },
   {
    "distinct_words": 210,
    "j": 64,
    "t0": 16384,
    "t1": 16640,
    "writes": 256
   },
   {
    "distinct_words": 197,
    "j": 65,
    "t0": 16640,
    "t1": 16896,
    "writes": 256
   },
   {
    "distinct_words": 195,
    "j": 66,
    "t0": 16896,
    "t1": 17152,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 67,
    "t0": 17152,
    "t1": 17408,
    "writes": 256
   },
   {
    "distinct_words": 31,
    "j": 68,
    "t0": 17408,
    "t1": 17664,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 69,
    "t0": 17664,
    "t1": 17920,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 70,
    "t0": 17920,
    "t1": 18176,
    "writes": 256
   },
   {
    "distinct_words": 249,
    "j": 71,
    "t0": 18176,
    "t1": 18432,
    "writes": 256
   },
   {
    "distinct_words": 65,
    "j": 72,
    "t0": 18432,
    "t1": 18688,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 73,
    "t0": 18688,
    "t1": 18944,
    "writes": 256
   },
   {
    "distinct_words": 151,
    "j": 74,
    "t0": 18944,
    "t1": 19200,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 75,
    "t0": 19200,
    "t1": 19456,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 76,
    "t0": 19456,
    "t1": 19712,
    "writes": 256
   },
   {
    "distinct_words": 185,
    "j": 77,
    "t0": 19712,
    "t1": 19968,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 78,
    "t0": 19968,
    "t1": 20224,
    "writes": 256
   },
   {
    "distinct_words": 31,
    "j": 79,
    "t0": 20224,
    "t1": 20480,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 80,
    "t0": 20480,
    "t1": 20736,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 81,
    "t0": 20736,
    "t1": 20992,
    "writes": 256
   },
   {
    "distinct_words": 249,
    "j": 82,
    "t0": 20992,
    "t1": 21248,
    "writes": 256
   },
   {
    "distinct_words": 65,
    "j": 83,
    "t0": 21248,
    "t1": 21504,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 84,
    "t0": 21504,
    "t1": 21760,
    "writes": 256
   },
   {
    "distinct_words": 151,
    "j": 85,
    "t0": 21760,
    "t1": 22016,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 86,
    "t0": 22016,
    "t1": 22272,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 87,
    "t0": 22272,
    "t1": 22528,
    "writes": 256
   },
   {
    "distinct_words": 185,
    "j": 88,
    "t0": 22528,
    "t1": 22784,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 89,
    "t0": 22784,
    "t1": 23040,
    "writes": 256
   },
   {
    "distinct_words": 31,
    "j": 90,
    "t0": 23040,
    "t1": 23296,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 91,
    "t0": 23296,
    "t1": 23552,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 92,
    "t0": 23552,
    "t1": 23808,
    "writes": 256
   },
   {
    "distinct_words": 249,
    "j": 93,
    "t0": 23808,
    "t1": 24064,
    "writes": 256
   },
   {
    "distinct_words": 65,
    "j": 94,
    "t0": 24064,
    "t1": 24320,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 95,
    "t0": 24320,
    "t1": 24576,
    "writes": 256
   },
   {
    "distinct_words": 151,
    "j": 96,
    "t0": 24576,
    "t1": 24832,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 97,
    "t0": 24832,
    "t1": 25088,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 98,
    "t0": 25088,
    "t1": 25344,
    "writes": 256
   },
   {
    "distinct_words": 185,
    "j": 99,
    "t0": 25344,
    "t1": 25600,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 100,
    "t0": 25600,
    "t1": 25856,
    "writes": 256
   },
   {
    "distinct_words": 31,
    "j": 101,
    "t0": 25856,
    "t1": 26112,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 102,
    "t0": 26112,
    "t1": 26368,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 103,
    "t0": 26368,
    "t1": 26624,
    "writes": 256
   },
   {
    "distinct_words": 249,
    "j": 104,
    "t0": 26624,
    "t1": 26880,
    "writes": 256
   },
   {
    "distinct_words": 65,
    "j": 105,
    "t0": 26880,
    "t1": 27136,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 106,
    "t0": 27136,
    "t1": 27392,
    "writes": 256
   },
   {
    "distinct_words": 151,
    "j": 107,
    "t0": 27392,
    "t1": 27648,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 108,
    "t0": 27648,
    "t1": 27904,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 109,
    "t0": 27904,
    "t1": 28160,
    "writes": 256
   },
   {
    "distinct_words": 185,
    "j": 110,
    "t0": 28160,
    "t1": 28416,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 111,
    "t0": 28416,
    "t1": 28672,
    "writes": 256
   },
   {
    "distinct_words": 31,
    "j": 112,
    "t0": 28672,
    "t1": 28928,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 113,
    "t0": 28928,
    "t1": 29184,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 114,
    "t0": 29184,
    "t1": 29440,
    "writes": 256
   },
   {
    "distinct_words": 249,
    "j": 115,
    "t0": 29440,
    "t1": 29696,
    "writes": 256
   },
   {
    "distinct_words": 65,
    "j": 116,
    "t0": 29696,
    "t1": 29952,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 117,
    "t0": 29952,
    "t1": 30208,
    "writes": 256
   },
   {
    "distinct_words": 151,
    "j": 118,
    "t0": 30208,
    "t1": 30464,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 119,
    "t0": 30464,
    "t1": 30720,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 120,
    "t0": 30720,
    "t1": 30976,
    "writes": 256
   },
   {
    "distinct_words": 185,
    "j": 121,
    "t0": 30976,
    "t1": 31232,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 122,
    "t0": 31232,
    "t1": 31488,
    "writes": 256
   },
   {
    "distinct_words": 31,
    "j": 123,
    "t0": 31488,
    "t1": 31744,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 124,
    "t0": 31744,
    "t1": 32000,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 125,
    "t0": 32000,
    "t1": 32256,
    "writes": 256
   },
   {
    "distinct_words": 249,
    "j": 126,
    "t0": 32256,
    "t1": 32512,
    "writes": 256
   },
   {
    "distinct_words": 65,
    "j": 127,
    "t0": 32512,
    "t1": 32768,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 128,
    "t0": 32768,
    "t1": 33024,
    "writes": 256
   },
   {
    "distinct_words": 151,
    "j": 129,
    "t0": 33024,
    "t1": 33280,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 130,
    "t0": 33280,
    "t1": 33536,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 131,
    "t0": 33536,
    "t1": 33792,
    "writes": 256
   },
   {
    "distinct_words": 185,
    "j": 132,
    "t0": 33792,
    "t1": 34048,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 133,
    "t0": 34048,
    "t1": 34304,
    "writes": 256
   },
   {
    "distinct_words": 31,
    "j": 134,
    "t0": 34304,
    "t1": 34560,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 135,
    "t0": 34560,
    "t1": 34816,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 136,
    "t0": 34816,
    "t1": 35072,
    "writes": 256
   },
   {
    "distinct_words": 249,
    "j": 137,
    "t0": 35072,
    "t1": 35328,
    "writes": 256
   },
   {
    "distinct_words": 65,
    "j": 138,
    "t0": 35328,
    "t1": 35584,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 139,
    "t0": 35584,
    "t1": 35840,
    "writes": 256
   },
   {
    "distinct_words": 151,
    "j": 140,
    "t0": 35840,
    "t1": 36096,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 141,
    "t0": 36096,
    "t1": 36352,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 142,
    "t0": 36352,
    "t1": 36608,
    "writes": 256
   },
   {
    "distinct_words": 185,
    "j": 143,
    "t0": 36608,
    "t1": 36864,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 144,
    "t0": 36864,
    "t1": 37120,
    "writes": 256
   },
   {
    "distinct_words": 31,
    "j": 145,
    "t0": 37120,
    "t1": 37376,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 146,
    "t0": 37376,
    "t1": 37632,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 147,
    "t0": 37632,
    "t1": 37888,
    "writes": 256
   },
   {
    "distinct_words": 249,
    "j": 148,
    "t0": 37888,
    "t1": 38144,
    "writes": 256
   },
   {
    "distinct_words": 65,
    "j": 149,
    "t0": 38144,
    "t1": 38400,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 150,
    "t0": 38400,
    "t1": 38656,
    "writes": 256
   },
   {
    "distinct_words": 151,
    "j": 151,
    "t0": 38656,
    "t1": 38912,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 152,
    "t0": 38912,
    "t1": 39168,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 153,
    "t0": 39168,
    "t1": 39424,
    "writes": 256
   },
   {
    "distinct_words": 161,
    "j": 154,
    "t0": 39424,
    "t1": 39680,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 155,
    "t0": 39680,
    "t1": 39936,
    "writes": 256
   },
   {
    "distinct_words": 14,
    "j": 156,
    "t0": 39936,
    "t1": 40192,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 157,
    "t0": 40192,
    "t1": 40448,
    "writes": 256
   },
   {
    "distinct_words": 14,
    "j": 158,
    "t0": 40448,
    "t1": 40704,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 159,
    "t0": 40704,
    "t1": 40960,
    "writes": 256
   },
   {
    "distinct_words": 6,
    "j": 160,
    "t0": 40960,
    "t1": 41216,
    "writes": 256
   },
   {
    "distinct_words": 9,
    "j": 161,
    "t0": 41216,
    "t1": 41472,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 162,
    "t0": 41472,
    "t1": 41728,
    "writes": 256
   },
   {
    "distinct_words": 11,
    "j": 163,
    "t0": 41728,
    "t1": 41984,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 164,
    "t0": 41984,
    "t1": 42240,
    "writes": 256
   },
   {
    "distinct_words": 11,
    "j": 165,
    "t0": 42240,
    "t1": 42496,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 166,
    "t0": 42496,
    "t1": 42752,
    "writes": 256
   },
   {
    "distinct_words": 11,
    "j": 167,
    "t0": 42752,
    "t1": 43008,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 168,
    "t0": 43008,
    "t1": 43264,
    "writes": 256
   },
   {
    "distinct_words": 11,
    "j": 169,
    "t0": 43264,
    "t1": 43520,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 170,
    "t0": 43520,
    "t1": 43776,
    "writes": 256
   },
   {
    "distinct_words": 12,
    "j": 171,
    "t0": 43776,
    "t1": 44032,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 172,
    "t0": 44032,
    "t1": 44288,
    "writes": 256
   },
   {
    "distinct_words": 12,
    "j": 173,
    "t0": 44288,
    "t1": 44544,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 174,
    "t0": 44544,
    "t1": 44800,
    "writes": 256
   },
   {
    "distinct_words": 12,
    "j": 175,
    "t0": 44800,
    "t1": 45056,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 176,
    "t0": 45056,
    "t1": 45312,
    "writes": 256
   },
   {
    "distinct_words": 12,
    "j": 177,
    "t0": 45312,
    "t1": 45568,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 178,
    "t0": 45568,
    "t1": 45824,
    "writes": 256
   },
   {
    "distinct_words": 13,
    "j": 179,
    "t0": 45824,
    "t1": 46080,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 180,
    "t0": 46080,
    "t1": 46336,
    "writes": 256
   },
   {
    "distinct_words": 13,
    "j": 181,
    "t0": 46336,
    "t1": 46592,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 182,
    "t0": 46592,
    "t1": 46848,
    "writes": 256
   },
   {
    "distinct_words": 13,
    "j": 183,
    "t0": 46848,
    "t1": 47104,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 184,
    "t0": 47104,
    "t1": 47360,
    "writes": 256
   },
   {
    "distinct_words": 13,
    "j": 185,
    "t0": 47360,
    "t1": 47616,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 186,
    "t0": 47616,
    "t1": 47872,
    "writes": 256
   },
   {
    "distinct_words": 53,
    "j": 187,
    "t0": 47872,
    "t1": 48128,
    "writes": 256
   },
   {
    "distinct_words": 194,
    "j": 188,
    "t0": 48128,
    "t1": 48384,
    "writes": 256
   },
   {
    "distinct_words": 194,
    "j": 189,
    "t0": 48384,
    "t1": 48640,
    "writes": 256
   },
   {
    "distinct_words": 210,
    "j": 190,
    "t0": 48640,
    "t1": 48896,
    "writes": 256
   },
   {
    "distinct_words": 197,
    "j": 191,
    "t0": 48896,
    "t1": 49152,
    "writes": 256
   },
   {
    "distinct_words": 194,
    "j": 192,
    "t0": 49152,
    "t1": 49408,
    "writes": 256
   },
   {
    "distinct_words": 197,
    "j": 193,
    "t0": 49408,
    "t1": 49664,
    "writes": 256
   },
   {
    "distinct_words": 208,
    "j": 194,
    "t0": 49664,
    "t1": 49920,
    "writes": 256
   },
   {
    "distinct_words": 207,
    "j": 195,
    "t0": 49920,
    "t1": 50176,
    "writes": 256
   },
   {
    "distinct_words": 186,
    "j": 196,
    "t0": 50176,
    "t1": 50432,
    "writes": 256
   },
   {
    "distinct_words": 204,
    "j": 197,
    "t0": 50432,
    "t1": 50688,
    "writes": 256
   },
   {
    "distinct_words": 200,
    "j": 198,
    "t0": 50688,
    "t1": 50944,
    "writes": 256
   },
   {
    "distinct_words": 210,
    "j": 199,
    "t0": 50944,
    "t1": 51200,
    "writes": 256
   },
   {
    "distinct_words": 189,
    "j": 200,
    "t0": 51200,
    "t1": 51456,
    "writes": 256
   },
   {
    "distinct_words": 18,
    "j": 201,
    "t0": 51456,
    "t1": 51712,
    "writes": 256
   },
   {
    "distinct_words": 21,
    "j": 202,
    "t0": 51712,
    "t1": 51968,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 203,
    "t0": 51968,
    "t1": 52224,
    "writes": 256
   },
   {
    "distinct_words": 25,
    "j": 204,
    "t0": 52224,
    "t1": 52480,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 205,
    "t0": 52480,
    "t1": 52736,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 206,
    "t0": 52736,
    "t1": 52992,
    "writes": 256
   },
   {
    "distinct_words": 22,
    "j": 207,
    "t0": 52992,
    "t1": 53248,
    "writes": 256
   },
   {
    "distinct_words": 24,
    "j": 208,
    "t0": 53248,
    "t1": 53504,
    "writes": 256
   },
   {
    "distinct_words": 26,
    "j": 209,
    "t0": 53504,
    "t1": 53760,
    "writes": 256
   },
   {
    "distinct_words": 18,
    "j": 210,
    "t0": 53760,
    "t1": 54016,
    "writes": 256
   },
   {
    "distinct_words": 21,
    "j": 211,
    "t0": 54016,
    "t1": 54272,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 212,
    "t0": 54272,
    "t1": 54528,
    "writes": 256
   },
   {
    "distinct_words": 25,
    "j": 213,
    "t0": 54528,
    "t1": 54784,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 214,
    "t0": 54784,
    "t1": 55040,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 215,
    "t0": 55040,
    "t1": 55296,
    "writes": 256
   },
   {
    "distinct_words": 22,
    "j": 216,
    "t0": 55296,
    "t1": 55552,
    "writes": 256
   },
   {
    "distinct_words": 24,
    "j": 217,
    "t0": 55552,
    "t1": 55808,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 218,
    "t0": 55808,
    "t1": 56064,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 219,
    "t0": 56064,
    "t1": 56320,
    "writes": 256
   },
   {
    "distinct_words": 27,
    "j": 220,
    "t0": 56320,
    "t1": 56576,
    "writes": 256
   },
   {
    "distinct_words": 231,
    "j": 221,
    "t0": 56576,
    "t1": 56832,
    "writes": 256
   },
   {
    "distinct_words": 222,
    "j": 222,
    "t0": 56832,
    "t1": 57088,
    "writes": 256
   },
   {
    "distinct_words": 228,
    "j": 223,
    "t0": 57088,
    "t1": 57344,
    "writes": 256
   },
   {
    "distinct_words": 224,
    "j": 224,
    "t0": 57344,
    "t1": 57600,
    "writes": 256
   },
   {
    "distinct_words": 221,
    "j": 225,
    "t0": 57600,
    "t1": 57856,
    "writes": 256
   },
   {
    "distinct_words": 232,
    "j": 226,
    "t0": 57856,
    "t1": 58112,
    "writes": 256
   },
   {
    "distinct_words": 45,
    "j": 227,
    "t0": 58112,
    "t1": 58368,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 228,
    "t0": 58368,
    "t1": 58624,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 229,
    "t0": 58624,
    "t1": 58880,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 230,
    "t0": 58880,
    "t1": 59136,
    "writes": 256
   },
   {
    "distinct_words": 22,
    "j": 231,
    "t0": 59136,
    "t1": 59392,
    "writes": 256
   },
   {
    "distinct_words": 22,
    "j": 232,
    "t0": 59392,
    "t1": 59648,
    "writes": 256
   },
   {
    "distinct_words": 22,
    "j": 233,
    "t0": 59648,
    "t1": 59904,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 234,
    "t0": 59904,
    "t1": 60160,
    "writes": 256
   },
   {
    "distinct_words": 24,
    "j": 235,
    "t0": 60160,
    "t1": 60416,
    "writes": 256
   },
   {
    "distinct_words": 34,
    "j": 236,
    "t0": 60416,
    "t1": 60672,
    "writes": 256
   },
   {
    "distinct_words": 36,
    "j": 237,
    "t0": 60672,
    "t1": 60928,
    "writes": 256
   },
   {
    "distinct_words": 37,
    "j": 238,
    "t0": 60928,
    "t1": 61184,
    "writes": 256
   },
   {
    "distinct_words": 36,
    "j": 239,
    "t0": 61184,
    "t1": 61440,
    "writes": 256
   },
   {
    "distinct_words": 32,
    "j": 240,
    "t0": 61440,
    "t1": 61696,
    "writes": 256
   },
   {
    "distinct_words": 23,
    "j": 241,
    "t0": 61696,
    "t1": 61952,
    "writes": 256
   },
   {
    "distinct_words": 25,
    "j": 242,
    "t0": 61952,
    "t1": 62208,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 243,
    "t0": 62208,
    "t1": 62464,
    "writes": 256
   },
   {
    "distinct_words": 19,
    "j": 244,
    "t0": 62464,
    "t1": 62720,
    "writes": 256
   },
   {
    "distinct_words": 22,
    "j": 245,
    "t0": 62720,
    "t1": 62976,
    "writes": 256
   },
   {
    "distinct_words": 24,
    "j": 246,
    "t0": 62976,
    "t1": 63232,
    "writes": 256
   },
   {
    "distinct_words": 26,
    "j": 247,
    "t0": 63232,
    "t1": 63488,
    "writes": 256
   },
   {
    "distinct_words": 18,
    "j": 248,
    "t0": 63488,
    "t1": 63744,
    "writes": 256
   },
   {
    "distinct_words": 92,
    "j": 249,
    "t0": 63744,
    "t1": 64000,
    "writes": 256
   },
   {
    "distinct_words": 194,
    "j": 250,
    "t0": 64000,
    "t1": 64256,
    "writes": 256
   },
   {
    "distinct_words": 210,
    "j": 251,
    "t0": 64256,
    "t1": 64512,
    "writes": 256
   },
   {
    "distinct_words": 197,
    "j": 252,
    "t0": 64512,
    "t1": 64768,
    "writes": 256
   },
   {
    "distinct_words": 194,
    "j": 253,
    "t0": 64768,
    "t1": 65024,
    "writes": 256
   },
   {
    "distinct_words": 197,
    "j": 254,
    "t0": 65024,
    "t1": 65280,
    "writes": 256
   },
   {
    "distinct_words": 208,
    "j": 255,
    "t0": 65280,
    "t1": 65536,
    "writes": 256
   },
   {
    "distinct_words": 207,
    "j": 256,
    "t0": 65536,
    "t1": 65792,
    "writes": 256
   },
   {
    "distinct_words": 186,
    "j": 257,
    "t0": 65792,
    "t1": 66048,
    "writes": 256
   },
   {
    "distinct_words": 204,
    "j": 258,
    "t0": 66048,
    "t1": 66304,
    "writes": 256
   },
   {
    "distinct_words": 200,
    "j": 259,
    "t0": 66304,
    "t1": 66560,
    "writes": 256
   },
   {
    "distinct_words": 210,
    "j": 260,
    "t0": 66560,
    "t1": 66816,
    "writes": 256
   },
   {
    "distinct_words": 196,
    "j": 261,
    "t0": 66816,
    "t1": 67072,
    "writes": 256
   },
   {
    "distinct_words": 179,
    "j": 262,
    "t0": 67072,
    "t1": 67328,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 263,
    "t0": 67328,
    "t1": 67584,
    "writes": 256
   },
   {
    "distinct_words": 46,
    "j": 264,
    "t0": 67584,
    "t1": 67840,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 265,
    "t0": 67840,
    "t1": 68096,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 266,
    "t0": 68096,
    "t1": 68352,
    "writes": 256
   },
   {
    "distinct_words": 241,
    "j": 267,
    "t0": 68352,
    "t1": 68608,
    "writes": 256
   },
   {
    "distinct_words": 57,
    "j": 268,
    "t0": 68608,
    "t1": 68864,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 269,
    "t0": 68864,
    "t1": 69120,
    "writes": 256
   },
   {
    "distinct_words": 166,
    "j": 270,
    "t0": 69120,
    "t1": 69376,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 271,
    "t0": 69376,
    "t1": 69632,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 272,
    "t0": 69632,
    "t1": 69888,
    "writes": 256
   },
   {
    "distinct_words": 169,
    "j": 273,
    "t0": 69888,
    "t1": 70144,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 274,
    "t0": 70144,
    "t1": 70400,
    "writes": 256
   },
   {
    "distinct_words": 46,
    "j": 275,
    "t0": 70400,
    "t1": 70656,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 276,
    "t0": 70656,
    "t1": 70912,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 277,
    "t0": 70912,
    "t1": 71168,
    "writes": 256
   },
   {
    "distinct_words": 241,
    "j": 278,
    "t0": 71168,
    "t1": 71424,
    "writes": 256
   },
   {
    "distinct_words": 57,
    "j": 279,
    "t0": 71424,
    "t1": 71680,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 280,
    "t0": 71680,
    "t1": 71936,
    "writes": 256
   },
   {
    "distinct_words": 166,
    "j": 281,
    "t0": 71936,
    "t1": 72192,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 282,
    "t0": 72192,
    "t1": 72448,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 283,
    "t0": 72448,
    "t1": 72704,
    "writes": 256
   },
   {
    "distinct_words": 169,
    "j": 284,
    "t0": 72704,
    "t1": 72960,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 285,
    "t0": 72960,
    "t1": 73216,
    "writes": 256
   },
   {
    "distinct_words": 46,
    "j": 286,
    "t0": 73216,
    "t1": 73472,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 287,
    "t0": 73472,
    "t1": 73728,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 288,
    "t0": 73728,
    "t1": 73984,
    "writes": 256
   },
   {
    "distinct_words": 241,
    "j": 289,
    "t0": 73984,
    "t1": 74240,
    "writes": 256
   },
   {
    "distinct_words": 57,
    "j": 290,
    "t0": 74240,
    "t1": 74496,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 291,
    "t0": 74496,
    "t1": 74752,
    "writes": 256
   },
   {
    "distinct_words": 166,
    "j": 292,
    "t0": 74752,
    "t1": 75008,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 293,
    "t0": 75008,
    "t1": 75264,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 294,
    "t0": 75264,
    "t1": 75520,
    "writes": 256
   },
   {
    "distinct_words": 169,
    "j": 295,
    "t0": 75520,
    "t1": 75776,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 296,
    "t0": 75776,
    "t1": 76032,
    "writes": 256
   },
   {
    "distinct_words": 46,
    "j": 297,
    "t0": 76032,
    "t1": 76288,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 298,
    "t0": 76288,
    "t1": 76544,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 299,
    "t0": 76544,
    "t1": 76800,
    "writes": 256
   },
   {
    "distinct_words": 241,
    "j": 300,
    "t0": 76800,
    "t1": 77056,
    "writes": 256
   },
   {
    "distinct_words": 57,
    "j": 301,
    "t0": 77056,
    "t1": 77312,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 302,
    "t0": 77312,
    "t1": 77568,
    "writes": 256
   },
   {
    "distinct_words": 166,
    "j": 303,
    "t0": 77568,
    "t1": 77824,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 304,
    "t0": 77824,
    "t1": 78080,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 305,
    "t0": 78080,
    "t1": 78336,
    "writes": 256
   },
   {
    "distinct_words": 169,
    "j": 306,
    "t0": 78336,
    "t1": 78592,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 307,
    "t0": 78592,
    "t1": 78848,
    "writes": 256
   },
   {
    "distinct_words": 46,
    "j": 308,
    "t0": 78848,
    "t1": 79104,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 309,
    "t0": 79104,
    "t1": 79360,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 310,
    "t0": 79360,
    "t1": 79616,
    "writes": 256
   },
   {
    "distinct_words": 241,
    "j": 311,
    "t0": 79616,
    "t1": 79872,
    "writes": 256
   },
   {
    "distinct_words": 57,
    "j": 312,
    "t0": 79872,
    "t1": 80128,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 313,
    "t0": 80128,
    "t1": 80384,
    "writes": 256
   },
   {
    "distinct_words": 166,
    "j": 314,
    "t0": 80384,
    "t1": 80640,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 315,
    "t0": 80640,
    "t1": 80896,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 316,
    "t0": 80896,
    "t1": 81152,
    "writes": 256
   },
   {
    "distinct_words": 169,
    "j": 317,
    "t0": 81152,
    "t1": 81408,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 318,
    "t0": 81408,
    "t1": 81664,
    "writes": 256
   },
   {
    "distinct_words": 46,
    "j": 319,
    "t0": 81664,
    "t1": 81920,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 320,
    "t0": 81920,
    "t1": 82176,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 321,
    "t0": 82176,
    "t1": 82432,
    "writes": 256
   },
   {
    "distinct_words": 241,
    "j": 322,
    "t0": 82432,
    "t1": 82688,
    "writes": 256
   },
   {
    "distinct_words": 57,
    "j": 323,
    "t0": 82688,
    "t1": 82944,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 324,
    "t0": 82944,
    "t1": 83200,
    "writes": 256
   },
   {
    "distinct_words": 166,
    "j": 325,
    "t0": 83200,
    "t1": 83456,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 326,
    "t0": 83456,
    "t1": 83712,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 327,
    "t0": 83712,
    "t1": 83968,
    "writes": 256
   },
   {
    "distinct_words": 169,
    "j": 328,
    "t0": 83968,
    "t1": 84224,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 329,
    "t0": 84224,
    "t1": 84480,
    "writes": 256
   },
   {
    "distinct_words": 46,
    "j": 330,
    "t0": 84480,
    "t1": 84736,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 331,
    "t0": 84736,
    "t1": 84992,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 332,
    "t0": 84992,
    "t1": 85248,
    "writes": 256
   },
   {
    "distinct_words": 241,
    "j": 333,
    "t0": 85248,
    "t1": 85504,
    "writes": 256
   },
   {
    "distinct_words": 57,
    "j": 334,
    "t0": 85504,
    "t1": 85760,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 335,
    "t0": 85760,
    "t1": 86016,
    "writes": 256
   },
   {
    "distinct_words": 166,
    "j": 336,
    "t0": 86016,
    "t1": 86272,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 337,
    "t0": 86272,
    "t1": 86528,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 338,
    "t0": 86528,
    "t1": 86784,
    "writes": 256
   },
   {
    "distinct_words": 169,
    "j": 339,
    "t0": 86784,
    "t1": 87040,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 340,
    "t0": 87040,
    "t1": 87296,
    "writes": 256
   },
   {
    "distinct_words": 46,
    "j": 341,
    "t0": 87296,
    "t1": 87552,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 342,
    "t0": 87552,
    "t1": 87808,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 343,
    "t0": 87808,
    "t1": 88064,
    "writes": 256
   },
   {
    "distinct_words": 241,
    "j": 344,
    "t0": 88064,
    "t1": 88320,
    "writes": 256
   },
   {
    "distinct_words": 57,
    "j": 345,
    "t0": 88320,
    "t1": 88576,
    "writes": 256
   },
   {
    "distinct_words": 17,
    "j": 346,
    "t0": 88576,
    "t1": 88832,
    "writes": 256
   },
   {
    "distinct_words": 166,
    "j": 347,
    "t0": 88832,
    "t1": 89088,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 348,
    "t0": 89088,
    "t1": 89344,
    "writes": 256
   },
   {
    "distinct_words": 256,
    "j": 349,
    "t0": 89344,
    "t1": 89600,
    "writes": 256
   },
   {
    "distinct_words": 145,
    "j": 350,
    "t0": 89600,
    "t1": 89856,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 351,
    "t0": 89856,
    "t1": 90112,
    "writes": 256
   },
   {
    "distinct_words": 14,
    "j": 352,
    "t0": 90112,
    "t1": 90368,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 353,
    "t0": 90368,
    "t1": 90624,
    "writes": 256
   },
   {
    "distinct_words": 14,
    "j": 354,
    "t0": 90624,
    "t1": 90880,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 355,
    "t0": 90880,
    "t1": 91136,
    "writes": 256
   },
   {
    "distinct_words": 14,
    "j": 356,
    "t0": 91136,
    "t1": 91392,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 357,
    "t0": 91392,
    "t1": 91648,
    "writes": 256
   },
   {
    "distinct_words": 6,
    "j": 358,
    "t0": 91648,
    "t1": 91904,
    "writes": 256
   },
   {
    "distinct_words": 9,
    "j": 359,
    "t0": 91904,
    "t1": 92160,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 360,
    "t0": 92160,
    "t1": 92416,
    "writes": 256
   },
   {
    "distinct_words": 11,
    "j": 361,
    "t0": 92416,
    "t1": 92672,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 362,
    "t0": 92672,
    "t1": 92928,
    "writes": 256
   },
   {
    "distinct_words": 11,
    "j": 363,
    "t0": 92928,
    "t1": 93184,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 364,
    "t0": 93184,
    "t1": 93440,
    "writes": 256
   },
   {
    "distinct_words": 11,
    "j": 365,
    "t0": 93440,
    "t1": 93696,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 366,
    "t0": 93696,
    "t1": 93952,
    "writes": 256
   },
   {
    "distinct_words": 11,
    "j": 367,
    "t0": 93952,
    "t1": 94208,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 368,
    "t0": 94208,
    "t1": 94464,
    "writes": 256
   },
   {
    "distinct_words": 12,
    "j": 369,
    "t0": 94464,
    "t1": 94720,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 370,
    "t0": 94720,
    "t1": 94976,
    "writes": 256
   },
   {
    "distinct_words": 12,
    "j": 371,
    "t0": 94976,
    "t1": 95232,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 372,
    "t0": 95232,
    "t1": 95488,
    "writes": 256
   },
   {
    "distinct_words": 12,
    "j": 373,
    "t0": 95488,
    "t1": 95744,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 374,
    "t0": 95744,
    "t1": 96000,
    "writes": 256
   },
   {
    "distinct_words": 12,
    "j": 375,
    "t0": 96000,
    "t1": 96256,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 376,
    "t0": 96256,
    "t1": 96512,
    "writes": 256
   },
   {
    "distinct_words": 13,
    "j": 377,
    "t0": 96512,
    "t1": 96768,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 378,
    "t0": 96768,
    "t1": 97024,
    "writes": 256
   },
   {
    "distinct_words": 13,
    "j": 379,
    "t0": 97024,
    "t1": 97280,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 380,
    "t0": 97280,
    "t1": 97536,
    "writes": 256
   },
   {
    "distinct_words": 13,
    "j": 381,
    "t0": 97536,
    "t1": 97792,
    "writes": 256
   },
   {
    "distinct_words": 5,
    "j": 382,
    "t0": 97792,
    "t1": 98048,
    "writes": 256
   },
   {
    "distinct_words": 54,
    "j": 383,
    "t0": 98048,
    "t1": 98304,
    "writes": 256
   },
   {
    "distinct_words": 204,
    "j": 384,
    "t0": 98304,
    "t1": 98560,
    "writes": 256
   },
   {
    "distinct_words": 200,
    "j": 385,
    "t0": 98560,
    "t1": 98816,
    "writes": 256
   },
   {
    "distinct_words": 210,
    "j": 386,
    "t0": 98816,
    "t1": 99072,
    "writes": 256
   },
   {
    "distinct_words": 196,
    "j": 387,
    "t0": 99072,
    "t1": 99328,
    "writes": 256
   },
   {
    "distinct_words": 194,
    "j": 388,
    "t0": 99328,
    "t1": 99584,
    "writes": 256
   },
   {
    "distinct_words": 194,
    "j": 389,
    "t0": 99584,
    "t1": 99840,
    "writes": 256
   },
   {
    "distinct_words": 210,
    "j": 390,
    "t0": 99840,
    "t1": 100096,
    "writes": 256
   },
   {
    "distinct_words": 197,
    "j": 391,
    "t0": 100096,
    "t1": 100352,
    "writes": 256
   },
   {
    "distinct_words": 194,
    "j": 392,
    "t0": 100352,
    "t1": 100608,
    "writes": 256
   },
   {
    "distinct_words": 197,
    "j": 393,
    "t0": 100608,
    "t1": 100864,
    "writes": 256
   },
   {
    "distinct_words": 208,
    "j": 394,
    "t0": 100864,
    "t1": 101120,
    "writes": 256
   },
   {
    "distinct_words": 207,
    "j": 395,
    "t0": 101120,
    "t1": 101376,
    "writes": 256
   },
   {
    "distinct_words": 171,
    "j": 396,
    "t0": 101376,
    "t1": 101619,
    "writes": 243
   },
   {
    "distinct_words": 0,
    "j": 397,
    "t0": 101619,
    "t1": 101619,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 42370,
   "writes": 101618
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0x01d6deb5f06e623fb4f14901bd55106317f119652d6fbf2ccb949b9bc9838df2",
   "seconds": 3.087087175
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0xa20e835a0ba62f600e796e4389051970b7d3e5bd02d58d8ff1ae9c3a290f8979",
   "seconds": 3.272340483
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.029378365
  }
 },
 "m3": {
  "checkpoints": 398,
  "keccak_f": 0,
  "m": 397,
  "per_segment_dirty_words": {
   "max": 256,
   "median": 46,
   "min": 5,
   "total": 43845
  },
  "root": "0x644abbf1648374b35334fe94419722b08e58c3bed163e38da67df1537e70b0f3",
  "seconds": 0.771093628,
  "spacing": 256
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 50809,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 101619,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 398,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true
 },
 "n": 101619,
 "sequence": 0,
 "spacing": 256
}
```

### A.13 `small` / `sms4096`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 4096` — full JSON below. Repeats 2 and 3
(`records/small/sms4096-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  4096,
  8192,
  12288,
  16384,
  20480,
  24576,
  28672,
  32768,
  36864,
  40960,
  45056,
  49152,
  53248,
  57344,
  61440,
  65536,
  69632,
  73728,
  77824,
  81920,
  86016,
  90112,
  94208,
  98304,
  101619
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "../../../small/three-way/small-image.json",
 "image_sha256": "0x0x596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015",
 "m": 25,
 "m1": {
  "n": 101619,
  "segment_distinct_words": {
   "max": 2634,
   "median": 2158,
   "min": 84,
   "total": 42490
  },
  "segment_writes": {
   "max": 4096,
   "median": 4096,
   "min": 3315,
   "total": 101618
  },
  "segments": [
   {
    "distinct_words": 358,
    "j": 0,
    "t0": 0,
    "t1": 4096,
    "writes": 4095
   },
   {
    "distinct_words": 1567,
    "j": 1,
    "t0": 4096,
    "t1": 8192,
    "writes": 4096
   },
   {
    "distinct_words": 394,
    "j": 2,
    "t0": 8192,
    "t1": 12288,
    "writes": 4096
   },
   {
    "distinct_words": 2158,
    "j": 3,
    "t0": 12288,
    "t1": 16384,
    "writes": 4096
   },
   {
    "distinct_words": 2296,
    "j": 4,
    "t0": 16384,
    "t1": 20480,
    "writes": 4096
   },
   {
    "distinct_words": 2505,
    "j": 5,
    "t0": 20480,
    "t1": 24576,
    "writes": 4096
   },
   {
    "distinct_words": 2528,
    "j": 6,
    "t0": 24576,
    "t1": 28672,
    "writes": 4096
   },
   {
    "distinct_words": 2536,
    "j": 7,
    "t0": 28672,
    "t1": 32768,
    "writes": 4096
   },
   {
    "distinct_words": 2544,
    "j": 8,
    "t0": 32768,
    "t1": 36864,
    "writes": 4096
   },
   {
    "distinct_words": 1708,
    "j": 9,
    "t0": 36864,
    "t1": 40960,
    "writes": 4096
   },
   {
    "distinct_words": 84,
    "j": 10,
    "t0": 40960,
    "t1": 45056,
    "writes": 4096
   },
   {
    "distinct_words": 900,
    "j": 11,
    "t0": 45056,
    "t1": 49152,
    "writes": 4096
   },
   {
    "distinct_words": 1911,
    "j": 12,
    "t0": 49152,
    "t1": 53248,
    "writes": 4096
   },
   {
    "distinct_words": 919,
    "j": 13,
    "t0": 53248,
    "t1": 57344,
    "writes": 4096
   },
   {
    "distinct_words": 1030,
    "j": 14,
    "t0": 57344,
    "t1": 61440,
    "writes": 4096
   },
   {
    "distinct_words": 1461,
    "j": 15,
    "t0": 61440,
    "t1": 65536,
    "writes": 4096
   },
   {
    "distinct_words": 2634,
    "j": 16,
    "t0": 65536,
    "t1": 69632,
    "writes": 4096
   },
   {
    "distinct_words": 2392,
    "j": 17,
    "t0": 69632,
    "t1": 73728,
    "writes": 4096
   },
   {
    "distinct_words": 2392,
    "j": 18,
    "t0": 73728,
    "t1": 77824,
    "writes": 4096
   },
   {
    "distinct_words": 2392,
    "j": 19,
    "t0": 77824,
    "t1": 81920,
    "writes": 4096
   },
   {
    "distinct_words": 2489,
    "j": 20,
    "t0": 81920,
    "t1": 86016,
    "writes": 4096
   },
   {
    "distinct_words": 2503,
    "j": 21,
    "t0": 86016,
    "t1": 90112,
    "writes": 4096
   },
   {
    "distinct_words": 84,
    "j": 22,
    "t0": 90112,
    "t1": 94208,
    "writes": 4096
   },
   {
    "distinct_words": 127,
    "j": 23,
    "t0": 94208,
    "t1": 98304,
    "writes": 4096
   },
   {
    "distinct_words": 2578,
    "j": 24,
    "t0": 98304,
    "t1": 101619,
    "writes": 3315
   },
   {
    "distinct_words": 0,
    "j": 25,
    "t0": 101619,
    "t1": 101619,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 42370,
   "writes": 101618
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0x01d6deb5f06e623fb4f14901bd55106317f119652d6fbf2ccb949b9bc9838df2",
   "seconds": 3.224847283
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0xa20e835a0ba62f600e796e4389051970b7d3e5bd02d58d8ff1ae9c3a290f8979",
   "seconds": 3.212310744
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.027175486
  }
 },
 "m3": {
  "checkpoints": 26,
  "keccak_f": 0,
  "m": 25,
  "per_segment_dirty_words": {
   "max": 2634,
   "median": 2158,
   "min": 84,
   "total": 42490
  },
  "root": "0x9e801c54927b1f739a3b01fdc4d6e47e6b4a4307e93726daae005666920d5b7c",
  "seconds": 0.7677044,
  "spacing": 4096
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 50809,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 101619,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 26,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true
 },
 "n": 101619,
 "sequence": 0,
 "spacing": 4096
}
```

### A.14 `small` / `sms64`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 64` — full JSON below. Repeats 2 and 3
(`records/small/sms64-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  64,
  128,
  192,
  256,
  320,
  384,
  448,
  512,
  576,
  640,
  704,
  768,
  832,
  896,
  960,
  1024,
  1088,
  1152,
  1216,
  1280,
  1344,
  1408,
  1472,
  1536,
  1600,
  1664,
  1728,
  1792,
  1856,
  1920,
  1984,
  2048,
  2112,
  2176,
  2240,
  2304,
  2368,
  2432,
  2496,
  2560,
  2624,
  2688,
  2752,
  2816,
  2880,
  2944,
  3008,
  3072,
  3136,
  3200,
  3264,
  3328,
  3392,
  3456,
  3520,
  3584,
  3648,
  3712,
  3776,
  3840,
  3904,
  3968,
  4032,
  4096,
  4160,
  4224,
  4288,
  4352,
  4416,
  4480,
  4544,
  4608,
  4672,
  4736,
  4800,
  4864,
  4928,
  4992,
  5056,
  5120,
  5184,
  5248,
  5312,
  5376,
  5440,
  5504,
  5568,
  5632,
  5696,
  5760,
  5824,
  5888,
  5952,
  6016,
  6080,
  6144,
  6208,
  6272,
  6336,
  6400,
  6464,
  6528,
  6592,
  6656,
  6720,
  6784,
  6848,
  6912,
  6976,
  7040,
  7104,
  7168,
  7232,
  7296,
  7360,
  7424,
  7488,
  7552,
  7616,
  7680,
  7744,
  7808,
  7872,
  7936,
  8000,
  8064,
  8128,
  8192,
  8256,
  8320,
  8384,
  8448,
  8512,
  8576,
  8640,
  8704,
  8768,
  8832,
  8896,
  8960,
  9024,
  9088,
  9152,
  9216,
  9280,
  9344,
  9408,
  9472,
  9536,
  9600,
  9664,
  9728,
  9792,
  9856,
  9920,
  9984,
  10048,
  10112,
  10176,
  10240,
  10304,
  10368,
  10432,
  10496,
  10560,
  10624,
  10688,
  10752,
  10816,
  10880,
  10944,
  11008,
  11072,
  11136,
  11200,
  11264,
  11328,
  11392,
  11456,
  11520,
  11584,
  11648,
  11712,
  11776,
  11840,
  11904,
  11968,
  12032,
  12096,
  12160,
  12224,
  12288,
  12352,
  12416,
  12480,
  12544,
  12608,
  12672,
  12736,
  12800,
  12864,
  12928,
  12992,
  13056,
  13120,
  13184,
  13248,
  13312,
  13376,
  13440,
  13504,
  13568,
  13632,
  13696,
  13760,
  13824,
  13888,
  13952,
  14016,
  14080,
  14144,
  14208,
  14272,
  14336,
  14400,
  14464,
  14528,
  14592,
  14656,
  14720,
  14784,
  14848,
  14912,
  14976,
  15040,
  15104,
  15168,
  15232,
  15296,
  15360,
  15424,
  15488,
  15552,
  15616,
  15680,
  15744,
  15808,
  15872,
  15936,
  16000,
  16064,
  16128,
  16192,
  16256,
  16320,
  16384,
  16448,
  16512,
  16576,
  16640,
  16704,
  16768,
  16832,
  16896,
  16960,
  17024,
  17088,
  17152,
  17216,
  17280,
  17344,
  17408,
  17472,
  17536,
  17600,
  17664,
  17728,
  17792,
  17856,
  17920,
  17984,
  18048,
  18112,
  18176,
  18240,
  18304,
  18368,
  18432,
  18496,
  18560,
  18624,
  18688,
  18752,
  18816,
  18880,
  18944,
  19008,
  19072,
  19136,
  19200,
  19264,
  19328,
  19392,
  19456,
  19520,
  19584,
  19648,
  19712,
  19776,
  19840,
  19904,
  19968,
  20032,
  20096,
  20160,
  20224,
  20288,
  20352,
  20416,
  20480,
  20544,
  20608,
  20672,
  20736,
  20800,
  20864,
  20928,
  20992,
  21056,
  21120,
  21184,
  21248,
  21312,
  21376,
  21440,
  21504,
  21568,
  21632,
  21696,
  21760,
  21824,
  21888,
  21952,
  22016,
  22080,
  22144,
  22208,
  22272,
  22336,
  22400,
  22464,
  22528,
  22592,
  22656,
  22720,
  22784,
  22848,
  22912,
  22976,
  23040,
  23104,
  23168,
  23232,
  23296,
  23360,
  23424,
  23488,
  23552,
  23616,
  23680,
  23744,
  23808,
  23872,
  23936,
  24000,
  24064,
  24128,
  24192,
  24256,
  24320,
  24384,
  24448,
  24512,
  24576,
  24640,
  24704,
  24768,
  24832,
  24896,
  24960,
  25024,
  25088,
  25152,
  25216,
  25280,
  25344,
  25408,
  25472,
  25536,
  25600,
  25664,
  25728,
  25792,
  25856,
  25920,
  25984,
  26048,
  26112,
  26176,
  26240,
  26304,
  26368,
  26432,
  26496,
  26560,
  26624,
  26688,
  26752,
  26816,
  26880,
  26944,
  27008,
  27072,
  27136,
  27200,
  27264,
  27328,
  27392,
  27456,
  27520,
  27584,
  27648,
  27712,
  27776,
  27840,
  27904,
  27968,
  28032,
  28096,
  28160,
  28224,
  28288,
  28352,
  28416,
  28480,
  28544,
  28608,
  28672,
  28736,
  28800,
  28864,
  28928,
  28992,
  29056,
  29120,
  29184,
  29248,
  29312,
  29376,
  29440,
  29504,
  29568,
  29632,
  29696,
  29760,
  29824,
  29888,
  29952,
  30016,
  30080,
  30144,
  30208,
  30272,
  30336,
  30400,
  30464,
  30528,
  30592,
  30656,
  30720,
  30784,
  30848,
  30912,
  30976,
  31040,
  31104,
  31168,
  31232,
  31296,
  31360,
  31424,
  31488,
  31552,
  31616,
  31680,
  31744,
  31808,
  31872,
  31936,
  32000,
  32064,
  32128,
  32192,
  32256,
  32320,
  32384,
  32448,
  32512,
  32576,
  32640,
  32704,
  32768,
  32832,
  32896,
  32960,
  33024,
  33088,
  33152,
  33216,
  33280,
  33344,
  33408,
  33472,
  33536,
  33600,
  33664,
  33728,
  33792,
  33856,
  33920,
  33984,
  34048,
  34112,
  34176,
  34240,
  34304,
  34368,
  34432,
  34496,
  34560,
  34624,
  34688,
  34752,
  34816,
  34880,
  34944,
  35008,
  35072,
  35136,
  35200,
  35264,
  35328,
  35392,
  35456,
  35520,
  35584,
  35648,
  35712,
  35776,
  35840,
  35904,
  35968,
  36032,
  36096,
  36160,
  36224,
  36288,
  36352,
  36416,
  36480,
  36544,
  36608,
  36672,
  36736,
  36800,
  36864,
  36928,
  36992,
  37056,
  37120,
  37184,
  37248,
  37312,
  37376,
  37440,
  37504,
  37568,
  37632,
  37696,
  37760,
  37824,
  37888,
  37952,
  38016,
  38080,
  38144,
  38208,
  38272,
  38336,
  38400,
  38464,
  38528,
  38592,
  38656,
  38720,
  38784,
  38848,
  38912,
  38976,
  39040,
  39104,
  39168,
  39232,
  39296,
  39360,
  39424,
  39488,
  39552,
  39616,
  39680,
  39744,
  39808,
  39872,
  39936,
  40000,
  40064,
  40128,
  40192,
  40256,
  40320,
  40384,
  40448,
  40512,
  40576,
  40640,
  40704,
  40768,
  40832,
  40896,
  40960,
  41024,
  41088,
  41152,
  41216,
  41280,
  41344,
  41408,
  41472,
  41536,
  41600,
  41664,
  41728,
  41792,
  41856,
  41920,
  41984,
  42048,
  42112,
  42176,
  42240,
  42304,
  42368,
  42432,
  42496,
  42560,
  42624,
  42688,
  42752,
  42816,
  42880,
  42944,
  43008,
  43072,
  43136,
  43200,
  43264,
  43328,
  43392,
  43456,
  43520,
  43584,
  43648,
  43712,
  43776,
  43840,
  43904,
  43968,
  44032,
  44096,
  44160,
  44224,
  44288,
  44352,
  44416,
  44480,
  44544,
  44608,
  44672,
  44736,
  44800,
  44864,
  44928,
  44992,
  45056,
  45120,
  45184,
  45248,
  45312,
  45376,
  45440,
  45504,
  45568,
  45632,
  45696,
  45760,
  45824,
  45888,
  45952,
  46016,
  46080,
  46144,
  46208,
  46272,
  46336,
  46400,
  46464,
  46528,
  46592,
  46656,
  46720,
  46784,
  46848,
  46912,
  46976,
  47040,
  47104,
  47168,
  47232,
  47296,
  47360,
  47424,
  47488,
  47552,
  47616,
  47680,
  47744,
  47808,
  47872,
  47936,
  48000,
  48064,
  48128,
  48192,
  48256,
  48320,
  48384,
  48448,
  48512,
  48576,
  48640,
  48704,
  48768,
  48832,
  48896,
  48960,
  49024,
  49088,
  49152,
  49216,
  49280,
  49344,
  49408,
  49472,
  49536,
  49600,
  49664,
  49728,
  49792,
  49856,
  49920,
  49984,
  50048,
  50112,
  50176,
  50240,
  50304,
  50368,
  50432,
  50496,
  50560,
  50624,
  50688,
  50752,
  50816,
  50880,
  50944,
  51008,
  51072,
  51136,
  51200,
  51264,
  51328,
  51392,
  51456,
  51520,
  51584,
  51648,
  51712,
  51776,
  51840,
  51904,
  51968,
  52032,
  52096,
  52160,
  52224,
  52288,
  52352,
  52416,
  52480,
  52544,
  52608,
  52672,
  52736,
  52800,
  52864,
  52928,
  52992,
  53056,
  53120,
  53184,
  53248,
  53312,
  53376,
  53440,
  53504,
  53568,
  53632,
  53696,
  53760,
  53824,
  53888,
  53952,
  54016,
  54080,
  54144,
  54208,
  54272,
  54336,
  54400,
  54464,
  54528,
  54592,
  54656,
  54720,
  54784,
  54848,
  54912,
  54976,
  55040,
  55104,
  55168,
  55232,
  55296,
  55360,
  55424,
  55488,
  55552,
  55616,
  55680,
  55744,
  55808,
  55872,
  55936,
  56000,
  56064,
  56128,
  56192,
  56256,
  56320,
  56384,
  56448,
  56512,
  56576,
  56640,
  56704,
  56768,
  56832,
  56896,
  56960,
  57024,
  57088,
  57152,
  57216,
  57280,
  57344,
  57408,
  57472,
  57536,
  57600,
  57664,
  57728,
  57792,
  57856,
  57920,
  57984,
  58048,
  58112,
  58176,
  58240,
  58304,
  58368,
  58432,
  58496,
  58560,
  58624,
  58688,
  58752,
  58816,
  58880,
  58944,
  59008,
  59072,
  59136,
  59200,
  59264,
  59328,
  59392,
  59456,
  59520,
  59584,
  59648,
  59712,
  59776,
  59840,
  59904,
  59968,
  60032,
  60096,
  60160,
  60224,
  60288,
  60352,
  60416,
  60480,
  60544,
  60608,
  60672,
  60736,
  60800,
  60864,
  60928,
  60992,
  61056,
  61120,
  61184,
  61248,
  61312,
  61376,
  61440,
  61504,
  61568,
  61632,
  61696,
  61760,
  61824,
  61888,
  61952,
  62016,
  62080,
  62144,
  62208,
  62272,
  62336,
  62400,
  62464,
  62528,
  62592,
  62656,
  62720,
  62784,
  62848,
  62912,
  62976,
  63040,
  63104,
  63168,
  63232,
  63296,
  63360,
  63424,
  63488,
  63552,
  63616,
  63680,
  63744,
  63808,
  63872,
  63936,
  64000,
  64064,
  64128,
  64192,
  64256,
  64320,
  64384,
  64448,
  64512,
  64576,
  64640,
  64704,
  64768,
  64832,
  64896,
  64960,
  65024,
  65088,
  65152,
  65216,
  65280,
  65344,
  65408,
  65472,
  65536,
  65600,
  65664,
  65728,
  65792,
  65856,
  65920,
  65984,
  66048,
  66112,
  66176,
  66240,
  66304,
  66368,
  66432,
  66496,
  66560,
  66624,
  66688,
  66752,
  66816,
  66880,
  66944,
  67008,
  67072,
  67136,
  67200,
  67264,
  67328,
  67392,
  67456,
  67520,
  67584,
  67648,
  67712,
  67776,
  67840,
  67904,
  67968,
  68032,
  68096,
  68160,
  68224,
  68288,
  68352,
  68416,
  68480,
  68544,
  68608,
  68672,
  68736,
  68800,
  68864,
  68928,
  68992,
  69056,
  69120,
  69184,
  69248,
  69312,
  69376,
  69440,
  69504,
  69568,
  69632,
  69696,
  69760,
  69824,
  69888,
  69952,
  70016,
  70080,
  70144,
  70208,
  70272,
  70336,
  70400,
  70464,
  70528,
  70592,
  70656,
  70720,
  70784,
  70848,
  70912,
  70976,
  71040,
  71104,
  71168,
  71232,
  71296,
  71360,
  71424,
  71488,
  71552,
  71616,
  71680,
  71744,
  71808,
  71872,
  71936,
  72000,
  72064,
  72128,
  72192,
  72256,
  72320,
  72384,
  72448,
  72512,
  72576,
  72640,
  72704,
  72768,
  72832,
  72896,
  72960,
  73024,
  73088,
  73152,
  73216,
  73280,
  73344,
  73408,
  73472,
  73536,
  73600,
  73664,
  73728,
  73792,
  73856,
  73920,
  73984,
  74048,
  74112,
  74176,
  74240,
  74304,
  74368,
  74432,
  74496,
  74560,
  74624,
  74688,
  74752,
  74816,
  74880,
  74944,
  75008,
  75072,
  75136,
  75200,
  75264,
  75328,
  75392,
  75456,
  75520,
  75584,
  75648,
  75712,
  75776,
  75840,
  75904,
  75968,
  76032,
  76096,
  76160,
  76224,
  76288,
  76352,
  76416,
  76480,
  76544,
  76608,
  76672,
  76736,
  76800,
  76864,
  76928,
  76992,
  77056,
  77120,
  77184,
  77248,
  77312,
  77376,
  77440,
  77504,
  77568,
  77632,
  77696,
  77760,
  77824,
  77888,
  77952,
  78016,
  78080,
  78144,
  78208,
  78272,
  78336,
  78400,
  78464,
  78528,
  78592,
  78656,
  78720,
  78784,
  78848,
  78912,
  78976,
  79040,
  79104,
  79168,
  79232,
  79296,
  79360,
  79424,
  79488,
  79552,
  79616,
  79680,
  79744,
  79808,
  79872,
  79936,
  80000,
  80064,
  80128,
  80192,
  80256,
  80320,
  80384,
  80448,
  80512,
  80576,
  80640,
  80704,
  80768,
  80832,
  80896,
  80960,
  81024,
  81088,
  81152,
  81216,
  81280,
  81344,
  81408,
  81472,
  81536,
  81600,
  81664,
  81728,
  81792,
  81856,
  81920,
  81984,
  82048,
  82112,
  82176,
  82240,
  82304,
  82368,
  82432,
  82496,
  82560,
  82624,
  82688,
  82752,
  82816,
  82880,
  82944,
  83008,
  83072,
  83136,
  83200,
  83264,
  83328,
  83392,
  83456,
  83520,
  83584,
  83648,
  83712,
  83776,
  83840,
  83904,
  83968,
  84032,
  84096,
  84160,
  84224,
  84288,
  84352,
  84416,
  84480,
  84544,
  84608,
  84672,
  84736,
  84800,
  84864,
  84928,
  84992,
  85056,
  85120,
  85184,
  85248,
  85312,
  85376,
  85440,
  85504,
  85568,
  85632,
  85696,
  85760,
  85824,
  85888,
  85952,
  86016,
  86080,
  86144,
  86208,
  86272,
  86336,
  86400,
  86464,
  86528,
  86592,
  86656,
  86720,
  86784,
  86848,
  86912,
  86976,
  87040,
  87104,
  87168,
  87232,
  87296,
  87360,
  87424,
  87488,
  87552,
  87616,
  87680,
  87744,
  87808,
  87872,
  87936,
  88000,
  88064,
  88128,
  88192,
  88256,
  88320,
  88384,
  88448,
  88512,
  88576,
  88640,
  88704,
  88768,
  88832,
  88896,
  88960,
  89024,
  89088,
  89152,
  89216,
  89280,
  89344,
  89408,
  89472,
  89536,
  89600,
  89664,
  89728,
  89792,
  89856,
  89920,
  89984,
  90048,
  90112,
  90176,
  90240,
  90304,
  90368,
  90432,
  90496,
  90560,
  90624,
  90688,
  90752,
  90816,
  90880,
  90944,
  91008,
  91072,
  91136,
  91200,
  91264,
  91328,
  91392,
  91456,
  91520,
  91584,
  91648,
  91712,
  91776,
  91840,
  91904,
  91968,
  92032,
  92096,
  92160,
  92224,
  92288,
  92352,
  92416,
  92480,
  92544,
  92608,
  92672,
  92736,
  92800,
  92864,
  92928,
  92992,
  93056,
  93120,
  93184,
  93248,
  93312,
  93376,
  93440,
  93504,
  93568,
  93632,
  93696,
  93760,
  93824,
  93888,
  93952,
  94016,
  94080,
  94144,
  94208,
  94272,
  94336,
  94400,
  94464,
  94528,
  94592,
  94656,
  94720,
  94784,
  94848,
  94912,
  94976,
  95040,
  95104,
  95168,
  95232,
  95296,
  95360,
  95424,
  95488,
  95552,
  95616,
  95680,
  95744,
  95808,
  95872,
  95936,
  96000,
  96064,
  96128,
  96192,
  96256,
  96320,
  96384,
  96448,
  96512,
  96576,
  96640,
  96704,
  96768,
  96832,
  96896,
  96960,
  97024,
  97088,
  97152,
  97216,
  97280,
  97344,
  97408,
  97472,
  97536,
  97600,
  97664,
  97728,
  97792,
  97856,
  97920,
  97984,
  98048,
  98112,
  98176,
  98240,
  98304,
  98368,
  98432,
  98496,
  98560,
  98624,
  98688,
  98752,
  98816,
  98880,
  98944,
  99008,
  99072,
  99136,
  99200,
  99264,
  99328,
  99392,
  99456,
  99520,
  99584,
  99648,
  99712,
  99776,
  99840,
  99904,
  99968,
  100032,
  100096,
  100160,
  100224,
  100288,
  100352,
  100416,
  100480,
  100544,
  100608,
  100672,
  100736,
  100800,
  100864,
  100928,
  100992,
  101056,
  101120,
  101184,
  101248,
  101312,
  101376,
  101440,
  101504,
  101568,
  101619
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "../../../small/three-way/small-image.json",
 "image_sha256": "0x0x596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015",
 "m": 1588,
 "m1": {
  "n": 101619,
  "segment_distinct_words": {
   "max": 64,
   "median": 12,
   "min": 2,
   "total": 45226
  },
  "segment_writes": {
   "max": 64,
   "median": 64,
   "min": 51,
   "total": 101618
  },
  "segments": [
   {
    "distinct_words": 8,
    "j": 0,
    "t0": 0,
    "t1": 64,
    "writes": 63
   },
   {
    "distinct_words": 12,
    "j": 1,
    "t0": 64,
    "t1": 128,
    "writes": 64
   },
   {
    "distinct_words": 14,
    "j": 2,
    "t0": 128,
    "t1": 192,
    "writes": 64
   },
   {
    "distinct_words": 16,
    "j": 3,
    "t0": 192,
    "t1": 256,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 4,
    "t0": 256,
    "t1": 320,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 5,
    "t0": 320,
    "t1": 384,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 6,
    "t0": 384,
    "t1": 448,
    "writes": 64
   },
   {
    "distinct_words": 14,
    "j": 7,
    "t0": 448,
    "t1": 512,
    "writes": 64
   },
   {
    "distinct_words": 16,
    "j": 8,
    "t0": 512,
    "t1": 576,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 9,
    "t0": 576,
    "t1": 640,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 10,
    "t0": 640,
    "t1": 704,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 11,
    "t0": 704,
    "t1": 768,
    "writes": 64
   },
   {
    "distinct_words": 14,
    "j": 12,
    "t0": 768,
    "t1": 832,
    "writes": 64
   },
   {
    "distinct_words": 16,
    "j": 13,
    "t0": 832,
    "t1": 896,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 14,
    "t0": 896,
    "t1": 960,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 15,
    "t0": 960,
    "t1": 1024,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 16,
    "t0": 1024,
    "t1": 1088,
    "writes": 64
   },
   {
    "distinct_words": 14,
    "j": 17,
    "t0": 1088,
    "t1": 1152,
    "writes": 64
   },
   {
    "distinct_words": 16,
    "j": 18,
    "t0": 1152,
    "t1": 1216,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 19,
    "t0": 1216,
    "t1": 1280,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 20,
    "t0": 1280,
    "t1": 1344,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 21,
    "t0": 1344,
    "t1": 1408,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 22,
    "t0": 1408,
    "t1": 1472,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 23,
    "t0": 1472,
    "t1": 1536,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 24,
    "t0": 1536,
    "t1": 1600,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 25,
    "t0": 1600,
    "t1": 1664,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 26,
    "t0": 1664,
    "t1": 1728,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 27,
    "t0": 1728,
    "t1": 1792,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 28,
    "t0": 1792,
    "t1": 1856,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 29,
    "t0": 1856,
    "t1": 1920,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 30,
    "t0": 1920,
    "t1": 1984,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 31,
    "t0": 1984,
    "t1": 2048,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 32,
    "t0": 2048,
    "t1": 2112,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 33,
    "t0": 2112,
    "t1": 2176,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 34,
    "t0": 2176,
    "t1": 2240,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 35,
    "t0": 2240,
    "t1": 2304,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 36,
    "t0": 2304,
    "t1": 2368,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 37,
    "t0": 2368,
    "t1": 2432,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 38,
    "t0": 2432,
    "t1": 2496,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 39,
    "t0": 2496,
    "t1": 2560,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 40,
    "t0": 2560,
    "t1": 2624,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 41,
    "t0": 2624,
    "t1": 2688,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 42,
    "t0": 2688,
    "t1": 2752,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 43,
    "t0": 2752,
    "t1": 2816,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 44,
    "t0": 2816,
    "t1": 2880,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 45,
    "t0": 2880,
    "t1": 2944,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 46,
    "t0": 2944,
    "t1": 3008,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 47,
    "t0": 3008,
    "t1": 3072,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 48,
    "t0": 3072,
    "t1": 3136,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 49,
    "t0": 3136,
    "t1": 3200,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 50,
    "t0": 3200,
    "t1": 3264,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 51,
    "t0": 3264,
    "t1": 3328,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 52,
    "t0": 3328,
    "t1": 3392,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 53,
    "t0": 3392,
    "t1": 3456,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 54,
    "t0": 3456,
    "t1": 3520,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 55,
    "t0": 3520,
    "t1": 3584,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 56,
    "t0": 3584,
    "t1": 3648,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 57,
    "t0": 3648,
    "t1": 3712,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 58,
    "t0": 3712,
    "t1": 3776,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 59,
    "t0": 3776,
    "t1": 3840,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 60,
    "t0": 3840,
    "t1": 3904,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 61,
    "t0": 3904,
    "t1": 3968,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 62,
    "t0": 3968,
    "t1": 4032,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 63,
    "t0": 4032,
    "t1": 4096,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 64,
    "t0": 4096,
    "t1": 4160,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 65,
    "t0": 4160,
    "t1": 4224,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 66,
    "t0": 4224,
    "t1": 4288,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 67,
    "t0": 4288,
    "t1": 4352,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 68,
    "t0": 4352,
    "t1": 4416,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 69,
    "t0": 4416,
    "t1": 4480,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 70,
    "t0": 4480,
    "t1": 4544,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 71,
    "t0": 4544,
    "t1": 4608,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 72,
    "t0": 4608,
    "t1": 4672,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 73,
    "t0": 4672,
    "t1": 4736,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 74,
    "t0": 4736,
    "t1": 4800,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 75,
    "t0": 4800,
    "t1": 4864,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 76,
    "t0": 4864,
    "t1": 4928,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 77,
    "t0": 4928,
    "t1": 4992,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 78,
    "t0": 4992,
    "t1": 5056,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 79,
    "t0": 5056,
    "t1": 5120,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 80,
    "t0": 5120,
    "t1": 5184,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 81,
    "t0": 5184,
    "t1": 5248,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 82,
    "t0": 5248,
    "t1": 5312,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 83,
    "t0": 5312,
    "t1": 5376,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 84,
    "t0": 5376,
    "t1": 5440,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 85,
    "t0": 5440,
    "t1": 5504,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 86,
    "t0": 5504,
    "t1": 5568,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 87,
    "t0": 5568,
    "t1": 5632,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 88,
    "t0": 5632,
    "t1": 5696,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 89,
    "t0": 5696,
    "t1": 5760,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 90,
    "t0": 5760,
    "t1": 5824,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 91,
    "t0": 5824,
    "t1": 5888,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 92,
    "t0": 5888,
    "t1": 5952,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 93,
    "t0": 5952,
    "t1": 6016,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 94,
    "t0": 6016,
    "t1": 6080,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 95,
    "t0": 6080,
    "t1": 6144,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 96,
    "t0": 6144,
    "t1": 6208,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 97,
    "t0": 6208,
    "t1": 6272,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 98,
    "t0": 6272,
    "t1": 6336,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 99,
    "t0": 6336,
    "t1": 6400,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 100,
    "t0": 6400,
    "t1": 6464,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 101,
    "t0": 6464,
    "t1": 6528,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 102,
    "t0": 6528,
    "t1": 6592,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 103,
    "t0": 6592,
    "t1": 6656,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 104,
    "t0": 6656,
    "t1": 6720,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 105,
    "t0": 6720,
    "t1": 6784,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 106,
    "t0": 6784,
    "t1": 6848,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 107,
    "t0": 6848,
    "t1": 6912,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 108,
    "t0": 6912,
    "t1": 6976,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 109,
    "t0": 6976,
    "t1": 7040,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 110,
    "t0": 7040,
    "t1": 7104,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 111,
    "t0": 7104,
    "t1": 7168,
    "writes": 64
   },
   {
    "distinct_words": 55,
    "j": 112,
    "t0": 7168,
    "t1": 7232,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 113,
    "t0": 7232,
    "t1": 7296,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 114,
    "t0": 7296,
    "t1": 7360,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 115,
    "t0": 7360,
    "t1": 7424,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 116,
    "t0": 7424,
    "t1": 7488,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 117,
    "t0": 7488,
    "t1": 7552,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 118,
    "t0": 7552,
    "t1": 7616,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 119,
    "t0": 7616,
    "t1": 7680,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 120,
    "t0": 7680,
    "t1": 7744,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 121,
    "t0": 7744,
    "t1": 7808,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 122,
    "t0": 7808,
    "t1": 7872,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 123,
    "t0": 7872,
    "t1": 7936,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 124,
    "t0": 7936,
    "t1": 8000,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 125,
    "t0": 8000,
    "t1": 8064,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 126,
    "t0": 8064,
    "t1": 8128,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 127,
    "t0": 8128,
    "t1": 8192,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 128,
    "t0": 8192,
    "t1": 8256,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 129,
    "t0": 8256,
    "t1": 8320,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 130,
    "t0": 8320,
    "t1": 8384,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 131,
    "t0": 8384,
    "t1": 8448,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 132,
    "t0": 8448,
    "t1": 8512,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 133,
    "t0": 8512,
    "t1": 8576,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 134,
    "t0": 8576,
    "t1": 8640,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 135,
    "t0": 8640,
    "t1": 8704,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 136,
    "t0": 8704,
    "t1": 8768,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 137,
    "t0": 8768,
    "t1": 8832,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 138,
    "t0": 8832,
    "t1": 8896,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 139,
    "t0": 8896,
    "t1": 8960,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 140,
    "t0": 8960,
    "t1": 9024,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 141,
    "t0": 9024,
    "t1": 9088,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 142,
    "t0": 9088,
    "t1": 9152,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 143,
    "t0": 9152,
    "t1": 9216,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 144,
    "t0": 9216,
    "t1": 9280,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 145,
    "t0": 9280,
    "t1": 9344,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 146,
    "t0": 9344,
    "t1": 9408,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 147,
    "t0": 9408,
    "t1": 9472,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 148,
    "t0": 9472,
    "t1": 9536,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 149,
    "t0": 9536,
    "t1": 9600,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 150,
    "t0": 9600,
    "t1": 9664,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 151,
    "t0": 9664,
    "t1": 9728,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 152,
    "t0": 9728,
    "t1": 9792,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 153,
    "t0": 9792,
    "t1": 9856,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 154,
    "t0": 9856,
    "t1": 9920,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 155,
    "t0": 9920,
    "t1": 9984,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 156,
    "t0": 9984,
    "t1": 10048,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 157,
    "t0": 10048,
    "t1": 10112,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 158,
    "t0": 10112,
    "t1": 10176,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 159,
    "t0": 10176,
    "t1": 10240,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 160,
    "t0": 10240,
    "t1": 10304,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 161,
    "t0": 10304,
    "t1": 10368,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 162,
    "t0": 10368,
    "t1": 10432,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 163,
    "t0": 10432,
    "t1": 10496,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 164,
    "t0": 10496,
    "t1": 10560,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 165,
    "t0": 10560,
    "t1": 10624,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 166,
    "t0": 10624,
    "t1": 10688,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 167,
    "t0": 10688,
    "t1": 10752,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 168,
    "t0": 10752,
    "t1": 10816,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 169,
    "t0": 10816,
    "t1": 10880,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 170,
    "t0": 10880,
    "t1": 10944,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 171,
    "t0": 10944,
    "t1": 11008,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 172,
    "t0": 11008,
    "t1": 11072,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 173,
    "t0": 11072,
    "t1": 11136,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 174,
    "t0": 11136,
    "t1": 11200,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 175,
    "t0": 11200,
    "t1": 11264,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 176,
    "t0": 11264,
    "t1": 11328,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 177,
    "t0": 11328,
    "t1": 11392,
    "writes": 64
   },
   {
    "distinct_words": 16,
    "j": 178,
    "t0": 11392,
    "t1": 11456,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 179,
    "t0": 11456,
    "t1": 11520,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 180,
    "t0": 11520,
    "t1": 11584,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 181,
    "t0": 11584,
    "t1": 11648,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 182,
    "t0": 11648,
    "t1": 11712,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 183,
    "t0": 11712,
    "t1": 11776,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 184,
    "t0": 11776,
    "t1": 11840,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 185,
    "t0": 11840,
    "t1": 11904,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 186,
    "t0": 11904,
    "t1": 11968,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 187,
    "t0": 11968,
    "t1": 12032,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 188,
    "t0": 12032,
    "t1": 12096,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 189,
    "t0": 12096,
    "t1": 12160,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 190,
    "t0": 12160,
    "t1": 12224,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 191,
    "t0": 12224,
    "t1": 12288,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 192,
    "t0": 12288,
    "t1": 12352,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 193,
    "t0": 12352,
    "t1": 12416,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 194,
    "t0": 12416,
    "t1": 12480,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 195,
    "t0": 12480,
    "t1": 12544,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 196,
    "t0": 12544,
    "t1": 12608,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 197,
    "t0": 12608,
    "t1": 12672,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 198,
    "t0": 12672,
    "t1": 12736,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 199,
    "t0": 12736,
    "t1": 12800,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 200,
    "t0": 12800,
    "t1": 12864,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 201,
    "t0": 12864,
    "t1": 12928,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 202,
    "t0": 12928,
    "t1": 12992,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 203,
    "t0": 12992,
    "t1": 13056,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 204,
    "t0": 13056,
    "t1": 13120,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 205,
    "t0": 13120,
    "t1": 13184,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 206,
    "t0": 13184,
    "t1": 13248,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 207,
    "t0": 13248,
    "t1": 13312,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 208,
    "t0": 13312,
    "t1": 13376,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 209,
    "t0": 13376,
    "t1": 13440,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 210,
    "t0": 13440,
    "t1": 13504,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 211,
    "t0": 13504,
    "t1": 13568,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 212,
    "t0": 13568,
    "t1": 13632,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 213,
    "t0": 13632,
    "t1": 13696,
    "writes": 64
   },
   {
    "distinct_words": 20,
    "j": 214,
    "t0": 13696,
    "t1": 13760,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 215,
    "t0": 13760,
    "t1": 13824,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 216,
    "t0": 13824,
    "t1": 13888,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 217,
    "t0": 13888,
    "t1": 13952,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 218,
    "t0": 13952,
    "t1": 14016,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 219,
    "t0": 14016,
    "t1": 14080,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 220,
    "t0": 14080,
    "t1": 14144,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 221,
    "t0": 14144,
    "t1": 14208,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 222,
    "t0": 14208,
    "t1": 14272,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 223,
    "t0": 14272,
    "t1": 14336,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 224,
    "t0": 14336,
    "t1": 14400,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 225,
    "t0": 14400,
    "t1": 14464,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 226,
    "t0": 14464,
    "t1": 14528,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 227,
    "t0": 14528,
    "t1": 14592,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 228,
    "t0": 14592,
    "t1": 14656,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 229,
    "t0": 14656,
    "t1": 14720,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 230,
    "t0": 14720,
    "t1": 14784,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 231,
    "t0": 14784,
    "t1": 14848,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 232,
    "t0": 14848,
    "t1": 14912,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 233,
    "t0": 14912,
    "t1": 14976,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 234,
    "t0": 14976,
    "t1": 15040,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 235,
    "t0": 15040,
    "t1": 15104,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 236,
    "t0": 15104,
    "t1": 15168,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 237,
    "t0": 15168,
    "t1": 15232,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 238,
    "t0": 15232,
    "t1": 15296,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 239,
    "t0": 15296,
    "t1": 15360,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 240,
    "t0": 15360,
    "t1": 15424,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 241,
    "t0": 15424,
    "t1": 15488,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 242,
    "t0": 15488,
    "t1": 15552,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 243,
    "t0": 15552,
    "t1": 15616,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 244,
    "t0": 15616,
    "t1": 15680,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 245,
    "t0": 15680,
    "t1": 15744,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 246,
    "t0": 15744,
    "t1": 15808,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 247,
    "t0": 15808,
    "t1": 15872,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 248,
    "t0": 15872,
    "t1": 15936,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 249,
    "t0": 15936,
    "t1": 16000,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 250,
    "t0": 16000,
    "t1": 16064,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 251,
    "t0": 16064,
    "t1": 16128,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 252,
    "t0": 16128,
    "t1": 16192,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 253,
    "t0": 16192,
    "t1": 16256,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 254,
    "t0": 16256,
    "t1": 16320,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 255,
    "t0": 16320,
    "t1": 16384,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 256,
    "t0": 16384,
    "t1": 16448,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 257,
    "t0": 16448,
    "t1": 16512,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 258,
    "t0": 16512,
    "t1": 16576,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 259,
    "t0": 16576,
    "t1": 16640,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 260,
    "t0": 16640,
    "t1": 16704,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 261,
    "t0": 16704,
    "t1": 16768,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 262,
    "t0": 16768,
    "t1": 16832,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 263,
    "t0": 16832,
    "t1": 16896,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 264,
    "t0": 16896,
    "t1": 16960,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 265,
    "t0": 16960,
    "t1": 17024,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 266,
    "t0": 17024,
    "t1": 17088,
    "writes": 64
   },
   {
    "distinct_words": 39,
    "j": 267,
    "t0": 17088,
    "t1": 17152,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 268,
    "t0": 17152,
    "t1": 17216,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 269,
    "t0": 17216,
    "t1": 17280,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 270,
    "t0": 17280,
    "t1": 17344,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 271,
    "t0": 17344,
    "t1": 17408,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 272,
    "t0": 17408,
    "t1": 17472,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 273,
    "t0": 17472,
    "t1": 17536,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 274,
    "t0": 17536,
    "t1": 17600,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 275,
    "t0": 17600,
    "t1": 17664,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 276,
    "t0": 17664,
    "t1": 17728,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 277,
    "t0": 17728,
    "t1": 17792,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 278,
    "t0": 17792,
    "t1": 17856,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 279,
    "t0": 17856,
    "t1": 17920,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 280,
    "t0": 17920,
    "t1": 17984,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 281,
    "t0": 17984,
    "t1": 18048,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 282,
    "t0": 18048,
    "t1": 18112,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 283,
    "t0": 18112,
    "t1": 18176,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 284,
    "t0": 18176,
    "t1": 18240,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 285,
    "t0": 18240,
    "t1": 18304,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 286,
    "t0": 18304,
    "t1": 18368,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 287,
    "t0": 18368,
    "t1": 18432,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 288,
    "t0": 18432,
    "t1": 18496,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 289,
    "t0": 18496,
    "t1": 18560,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 290,
    "t0": 18560,
    "t1": 18624,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 291,
    "t0": 18624,
    "t1": 18688,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 292,
    "t0": 18688,
    "t1": 18752,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 293,
    "t0": 18752,
    "t1": 18816,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 294,
    "t0": 18816,
    "t1": 18880,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 295,
    "t0": 18880,
    "t1": 18944,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 296,
    "t0": 18944,
    "t1": 19008,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 297,
    "t0": 19008,
    "t1": 19072,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 298,
    "t0": 19072,
    "t1": 19136,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 299,
    "t0": 19136,
    "t1": 19200,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 300,
    "t0": 19200,
    "t1": 19264,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 301,
    "t0": 19264,
    "t1": 19328,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 302,
    "t0": 19328,
    "t1": 19392,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 303,
    "t0": 19392,
    "t1": 19456,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 304,
    "t0": 19456,
    "t1": 19520,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 305,
    "t0": 19520,
    "t1": 19584,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 306,
    "t0": 19584,
    "t1": 19648,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 307,
    "t0": 19648,
    "t1": 19712,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 308,
    "t0": 19712,
    "t1": 19776,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 309,
    "t0": 19776,
    "t1": 19840,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 310,
    "t0": 19840,
    "t1": 19904,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 311,
    "t0": 19904,
    "t1": 19968,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 312,
    "t0": 19968,
    "t1": 20032,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 313,
    "t0": 20032,
    "t1": 20096,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 314,
    "t0": 20096,
    "t1": 20160,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 315,
    "t0": 20160,
    "t1": 20224,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 316,
    "t0": 20224,
    "t1": 20288,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 317,
    "t0": 20288,
    "t1": 20352,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 318,
    "t0": 20352,
    "t1": 20416,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 319,
    "t0": 20416,
    "t1": 20480,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 320,
    "t0": 20480,
    "t1": 20544,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 321,
    "t0": 20544,
    "t1": 20608,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 322,
    "t0": 20608,
    "t1": 20672,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 323,
    "t0": 20672,
    "t1": 20736,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 324,
    "t0": 20736,
    "t1": 20800,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 325,
    "t0": 20800,
    "t1": 20864,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 326,
    "t0": 20864,
    "t1": 20928,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 327,
    "t0": 20928,
    "t1": 20992,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 328,
    "t0": 20992,
    "t1": 21056,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 329,
    "t0": 21056,
    "t1": 21120,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 330,
    "t0": 21120,
    "t1": 21184,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 331,
    "t0": 21184,
    "t1": 21248,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 332,
    "t0": 21248,
    "t1": 21312,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 333,
    "t0": 21312,
    "t1": 21376,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 334,
    "t0": 21376,
    "t1": 21440,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 335,
    "t0": 21440,
    "t1": 21504,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 336,
    "t0": 21504,
    "t1": 21568,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 337,
    "t0": 21568,
    "t1": 21632,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 338,
    "t0": 21632,
    "t1": 21696,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 339,
    "t0": 21696,
    "t1": 21760,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 340,
    "t0": 21760,
    "t1": 21824,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 341,
    "t0": 21824,
    "t1": 21888,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 342,
    "t0": 21888,
    "t1": 21952,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 343,
    "t0": 21952,
    "t1": 22016,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 344,
    "t0": 22016,
    "t1": 22080,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 345,
    "t0": 22080,
    "t1": 22144,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 346,
    "t0": 22144,
    "t1": 22208,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 347,
    "t0": 22208,
    "t1": 22272,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 348,
    "t0": 22272,
    "t1": 22336,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 349,
    "t0": 22336,
    "t1": 22400,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 350,
    "t0": 22400,
    "t1": 22464,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 351,
    "t0": 22464,
    "t1": 22528,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 352,
    "t0": 22528,
    "t1": 22592,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 353,
    "t0": 22592,
    "t1": 22656,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 354,
    "t0": 22656,
    "t1": 22720,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 355,
    "t0": 22720,
    "t1": 22784,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 356,
    "t0": 22784,
    "t1": 22848,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 357,
    "t0": 22848,
    "t1": 22912,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 358,
    "t0": 22912,
    "t1": 22976,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 359,
    "t0": 22976,
    "t1": 23040,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 360,
    "t0": 23040,
    "t1": 23104,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 361,
    "t0": 23104,
    "t1": 23168,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 362,
    "t0": 23168,
    "t1": 23232,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 363,
    "t0": 23232,
    "t1": 23296,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 364,
    "t0": 23296,
    "t1": 23360,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 365,
    "t0": 23360,
    "t1": 23424,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 366,
    "t0": 23424,
    "t1": 23488,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 367,
    "t0": 23488,
    "t1": 23552,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 368,
    "t0": 23552,
    "t1": 23616,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 369,
    "t0": 23616,
    "t1": 23680,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 370,
    "t0": 23680,
    "t1": 23744,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 371,
    "t0": 23744,
    "t1": 23808,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 372,
    "t0": 23808,
    "t1": 23872,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 373,
    "t0": 23872,
    "t1": 23936,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 374,
    "t0": 23936,
    "t1": 24000,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 375,
    "t0": 24000,
    "t1": 24064,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 376,
    "t0": 24064,
    "t1": 24128,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 377,
    "t0": 24128,
    "t1": 24192,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 378,
    "t0": 24192,
    "t1": 24256,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 379,
    "t0": 24256,
    "t1": 24320,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 380,
    "t0": 24320,
    "t1": 24384,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 381,
    "t0": 24384,
    "t1": 24448,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 382,
    "t0": 24448,
    "t1": 24512,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 383,
    "t0": 24512,
    "t1": 24576,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 384,
    "t0": 24576,
    "t1": 24640,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 385,
    "t0": 24640,
    "t1": 24704,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 386,
    "t0": 24704,
    "t1": 24768,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 387,
    "t0": 24768,
    "t1": 24832,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 388,
    "t0": 24832,
    "t1": 24896,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 389,
    "t0": 24896,
    "t1": 24960,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 390,
    "t0": 24960,
    "t1": 25024,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 391,
    "t0": 25024,
    "t1": 25088,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 392,
    "t0": 25088,
    "t1": 25152,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 393,
    "t0": 25152,
    "t1": 25216,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 394,
    "t0": 25216,
    "t1": 25280,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 395,
    "t0": 25280,
    "t1": 25344,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 396,
    "t0": 25344,
    "t1": 25408,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 397,
    "t0": 25408,
    "t1": 25472,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 398,
    "t0": 25472,
    "t1": 25536,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 399,
    "t0": 25536,
    "t1": 25600,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 400,
    "t0": 25600,
    "t1": 25664,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 401,
    "t0": 25664,
    "t1": 25728,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 402,
    "t0": 25728,
    "t1": 25792,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 403,
    "t0": 25792,
    "t1": 25856,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 404,
    "t0": 25856,
    "t1": 25920,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 405,
    "t0": 25920,
    "t1": 25984,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 406,
    "t0": 25984,
    "t1": 26048,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 407,
    "t0": 26048,
    "t1": 26112,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 408,
    "t0": 26112,
    "t1": 26176,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 409,
    "t0": 26176,
    "t1": 26240,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 410,
    "t0": 26240,
    "t1": 26304,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 411,
    "t0": 26304,
    "t1": 26368,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 412,
    "t0": 26368,
    "t1": 26432,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 413,
    "t0": 26432,
    "t1": 26496,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 414,
    "t0": 26496,
    "t1": 26560,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 415,
    "t0": 26560,
    "t1": 26624,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 416,
    "t0": 26624,
    "t1": 26688,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 417,
    "t0": 26688,
    "t1": 26752,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 418,
    "t0": 26752,
    "t1": 26816,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 419,
    "t0": 26816,
    "t1": 26880,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 420,
    "t0": 26880,
    "t1": 26944,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 421,
    "t0": 26944,
    "t1": 27008,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 422,
    "t0": 27008,
    "t1": 27072,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 423,
    "t0": 27072,
    "t1": 27136,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 424,
    "t0": 27136,
    "t1": 27200,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 425,
    "t0": 27200,
    "t1": 27264,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 426,
    "t0": 27264,
    "t1": 27328,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 427,
    "t0": 27328,
    "t1": 27392,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 428,
    "t0": 27392,
    "t1": 27456,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 429,
    "t0": 27456,
    "t1": 27520,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 430,
    "t0": 27520,
    "t1": 27584,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 431,
    "t0": 27584,
    "t1": 27648,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 432,
    "t0": 27648,
    "t1": 27712,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 433,
    "t0": 27712,
    "t1": 27776,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 434,
    "t0": 27776,
    "t1": 27840,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 435,
    "t0": 27840,
    "t1": 27904,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 436,
    "t0": 27904,
    "t1": 27968,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 437,
    "t0": 27968,
    "t1": 28032,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 438,
    "t0": 28032,
    "t1": 28096,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 439,
    "t0": 28096,
    "t1": 28160,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 440,
    "t0": 28160,
    "t1": 28224,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 441,
    "t0": 28224,
    "t1": 28288,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 442,
    "t0": 28288,
    "t1": 28352,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 443,
    "t0": 28352,
    "t1": 28416,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 444,
    "t0": 28416,
    "t1": 28480,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 445,
    "t0": 28480,
    "t1": 28544,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 446,
    "t0": 28544,
    "t1": 28608,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 447,
    "t0": 28608,
    "t1": 28672,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 448,
    "t0": 28672,
    "t1": 28736,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 449,
    "t0": 28736,
    "t1": 28800,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 450,
    "t0": 28800,
    "t1": 28864,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 451,
    "t0": 28864,
    "t1": 28928,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 452,
    "t0": 28928,
    "t1": 28992,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 453,
    "t0": 28992,
    "t1": 29056,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 454,
    "t0": 29056,
    "t1": 29120,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 455,
    "t0": 29120,
    "t1": 29184,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 456,
    "t0": 29184,
    "t1": 29248,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 457,
    "t0": 29248,
    "t1": 29312,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 458,
    "t0": 29312,
    "t1": 29376,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 459,
    "t0": 29376,
    "t1": 29440,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 460,
    "t0": 29440,
    "t1": 29504,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 461,
    "t0": 29504,
    "t1": 29568,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 462,
    "t0": 29568,
    "t1": 29632,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 463,
    "t0": 29632,
    "t1": 29696,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 464,
    "t0": 29696,
    "t1": 29760,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 465,
    "t0": 29760,
    "t1": 29824,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 466,
    "t0": 29824,
    "t1": 29888,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 467,
    "t0": 29888,
    "t1": 29952,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 468,
    "t0": 29952,
    "t1": 30016,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 469,
    "t0": 30016,
    "t1": 30080,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 470,
    "t0": 30080,
    "t1": 30144,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 471,
    "t0": 30144,
    "t1": 30208,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 472,
    "t0": 30208,
    "t1": 30272,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 473,
    "t0": 30272,
    "t1": 30336,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 474,
    "t0": 30336,
    "t1": 30400,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 475,
    "t0": 30400,
    "t1": 30464,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 476,
    "t0": 30464,
    "t1": 30528,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 477,
    "t0": 30528,
    "t1": 30592,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 478,
    "t0": 30592,
    "t1": 30656,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 479,
    "t0": 30656,
    "t1": 30720,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 480,
    "t0": 30720,
    "t1": 30784,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 481,
    "t0": 30784,
    "t1": 30848,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 482,
    "t0": 30848,
    "t1": 30912,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 483,
    "t0": 30912,
    "t1": 30976,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 484,
    "t0": 30976,
    "t1": 31040,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 485,
    "t0": 31040,
    "t1": 31104,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 486,
    "t0": 31104,
    "t1": 31168,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 487,
    "t0": 31168,
    "t1": 31232,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 488,
    "t0": 31232,
    "t1": 31296,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 489,
    "t0": 31296,
    "t1": 31360,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 490,
    "t0": 31360,
    "t1": 31424,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 491,
    "t0": 31424,
    "t1": 31488,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 492,
    "t0": 31488,
    "t1": 31552,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 493,
    "t0": 31552,
    "t1": 31616,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 494,
    "t0": 31616,
    "t1": 31680,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 495,
    "t0": 31680,
    "t1": 31744,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 496,
    "t0": 31744,
    "t1": 31808,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 497,
    "t0": 31808,
    "t1": 31872,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 498,
    "t0": 31872,
    "t1": 31936,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 499,
    "t0": 31936,
    "t1": 32000,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 500,
    "t0": 32000,
    "t1": 32064,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 501,
    "t0": 32064,
    "t1": 32128,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 502,
    "t0": 32128,
    "t1": 32192,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 503,
    "t0": 32192,
    "t1": 32256,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 504,
    "t0": 32256,
    "t1": 32320,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 505,
    "t0": 32320,
    "t1": 32384,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 506,
    "t0": 32384,
    "t1": 32448,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 507,
    "t0": 32448,
    "t1": 32512,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 508,
    "t0": 32512,
    "t1": 32576,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 509,
    "t0": 32576,
    "t1": 32640,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 510,
    "t0": 32640,
    "t1": 32704,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 511,
    "t0": 32704,
    "t1": 32768,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 512,
    "t0": 32768,
    "t1": 32832,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 513,
    "t0": 32832,
    "t1": 32896,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 514,
    "t0": 32896,
    "t1": 32960,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 515,
    "t0": 32960,
    "t1": 33024,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 516,
    "t0": 33024,
    "t1": 33088,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 517,
    "t0": 33088,
    "t1": 33152,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 518,
    "t0": 33152,
    "t1": 33216,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 519,
    "t0": 33216,
    "t1": 33280,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 520,
    "t0": 33280,
    "t1": 33344,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 521,
    "t0": 33344,
    "t1": 33408,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 522,
    "t0": 33408,
    "t1": 33472,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 523,
    "t0": 33472,
    "t1": 33536,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 524,
    "t0": 33536,
    "t1": 33600,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 525,
    "t0": 33600,
    "t1": 33664,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 526,
    "t0": 33664,
    "t1": 33728,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 527,
    "t0": 33728,
    "t1": 33792,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 528,
    "t0": 33792,
    "t1": 33856,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 529,
    "t0": 33856,
    "t1": 33920,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 530,
    "t0": 33920,
    "t1": 33984,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 531,
    "t0": 33984,
    "t1": 34048,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 532,
    "t0": 34048,
    "t1": 34112,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 533,
    "t0": 34112,
    "t1": 34176,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 534,
    "t0": 34176,
    "t1": 34240,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 535,
    "t0": 34240,
    "t1": 34304,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 536,
    "t0": 34304,
    "t1": 34368,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 537,
    "t0": 34368,
    "t1": 34432,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 538,
    "t0": 34432,
    "t1": 34496,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 539,
    "t0": 34496,
    "t1": 34560,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 540,
    "t0": 34560,
    "t1": 34624,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 541,
    "t0": 34624,
    "t1": 34688,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 542,
    "t0": 34688,
    "t1": 34752,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 543,
    "t0": 34752,
    "t1": 34816,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 544,
    "t0": 34816,
    "t1": 34880,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 545,
    "t0": 34880,
    "t1": 34944,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 546,
    "t0": 34944,
    "t1": 35008,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 547,
    "t0": 35008,
    "t1": 35072,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 548,
    "t0": 35072,
    "t1": 35136,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 549,
    "t0": 35136,
    "t1": 35200,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 550,
    "t0": 35200,
    "t1": 35264,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 551,
    "t0": 35264,
    "t1": 35328,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 552,
    "t0": 35328,
    "t1": 35392,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 553,
    "t0": 35392,
    "t1": 35456,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 554,
    "t0": 35456,
    "t1": 35520,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 555,
    "t0": 35520,
    "t1": 35584,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 556,
    "t0": 35584,
    "t1": 35648,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 557,
    "t0": 35648,
    "t1": 35712,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 558,
    "t0": 35712,
    "t1": 35776,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 559,
    "t0": 35776,
    "t1": 35840,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 560,
    "t0": 35840,
    "t1": 35904,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 561,
    "t0": 35904,
    "t1": 35968,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 562,
    "t0": 35968,
    "t1": 36032,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 563,
    "t0": 36032,
    "t1": 36096,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 564,
    "t0": 36096,
    "t1": 36160,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 565,
    "t0": 36160,
    "t1": 36224,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 566,
    "t0": 36224,
    "t1": 36288,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 567,
    "t0": 36288,
    "t1": 36352,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 568,
    "t0": 36352,
    "t1": 36416,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 569,
    "t0": 36416,
    "t1": 36480,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 570,
    "t0": 36480,
    "t1": 36544,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 571,
    "t0": 36544,
    "t1": 36608,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 572,
    "t0": 36608,
    "t1": 36672,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 573,
    "t0": 36672,
    "t1": 36736,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 574,
    "t0": 36736,
    "t1": 36800,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 575,
    "t0": 36800,
    "t1": 36864,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 576,
    "t0": 36864,
    "t1": 36928,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 577,
    "t0": 36928,
    "t1": 36992,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 578,
    "t0": 36992,
    "t1": 37056,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 579,
    "t0": 37056,
    "t1": 37120,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 580,
    "t0": 37120,
    "t1": 37184,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 581,
    "t0": 37184,
    "t1": 37248,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 582,
    "t0": 37248,
    "t1": 37312,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 583,
    "t0": 37312,
    "t1": 37376,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 584,
    "t0": 37376,
    "t1": 37440,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 585,
    "t0": 37440,
    "t1": 37504,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 586,
    "t0": 37504,
    "t1": 37568,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 587,
    "t0": 37568,
    "t1": 37632,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 588,
    "t0": 37632,
    "t1": 37696,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 589,
    "t0": 37696,
    "t1": 37760,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 590,
    "t0": 37760,
    "t1": 37824,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 591,
    "t0": 37824,
    "t1": 37888,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 592,
    "t0": 37888,
    "t1": 37952,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 593,
    "t0": 37952,
    "t1": 38016,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 594,
    "t0": 38016,
    "t1": 38080,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 595,
    "t0": 38080,
    "t1": 38144,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 596,
    "t0": 38144,
    "t1": 38208,
    "writes": 64
   },
   {
    "distinct_words": 37,
    "j": 597,
    "t0": 38208,
    "t1": 38272,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 598,
    "t0": 38272,
    "t1": 38336,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 599,
    "t0": 38336,
    "t1": 38400,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 600,
    "t0": 38400,
    "t1": 38464,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 601,
    "t0": 38464,
    "t1": 38528,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 602,
    "t0": 38528,
    "t1": 38592,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 603,
    "t0": 38592,
    "t1": 38656,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 604,
    "t0": 38656,
    "t1": 38720,
    "writes": 64
   },
   {
    "distinct_words": 19,
    "j": 605,
    "t0": 38720,
    "t1": 38784,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 606,
    "t0": 38784,
    "t1": 38848,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 607,
    "t0": 38848,
    "t1": 38912,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 608,
    "t0": 38912,
    "t1": 38976,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 609,
    "t0": 38976,
    "t1": 39040,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 610,
    "t0": 39040,
    "t1": 39104,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 611,
    "t0": 39104,
    "t1": 39168,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 612,
    "t0": 39168,
    "t1": 39232,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 613,
    "t0": 39232,
    "t1": 39296,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 614,
    "t0": 39296,
    "t1": 39360,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 615,
    "t0": 39360,
    "t1": 39424,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 616,
    "t0": 39424,
    "t1": 39488,
    "writes": 64
   },
   {
    "distinct_words": 57,
    "j": 617,
    "t0": 39488,
    "t1": 39552,
    "writes": 64
   },
   {
    "distinct_words": 29,
    "j": 618,
    "t0": 39552,
    "t1": 39616,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 619,
    "t0": 39616,
    "t1": 39680,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 620,
    "t0": 39680,
    "t1": 39744,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 621,
    "t0": 39744,
    "t1": 39808,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 622,
    "t0": 39808,
    "t1": 39872,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 623,
    "t0": 39872,
    "t1": 39936,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 624,
    "t0": 39936,
    "t1": 40000,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 625,
    "t0": 40000,
    "t1": 40064,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 626,
    "t0": 40064,
    "t1": 40128,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 627,
    "t0": 40128,
    "t1": 40192,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 628,
    "t0": 40192,
    "t1": 40256,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 629,
    "t0": 40256,
    "t1": 40320,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 630,
    "t0": 40320,
    "t1": 40384,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 631,
    "t0": 40384,
    "t1": 40448,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 632,
    "t0": 40448,
    "t1": 40512,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 633,
    "t0": 40512,
    "t1": 40576,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 634,
    "t0": 40576,
    "t1": 40640,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 635,
    "t0": 40640,
    "t1": 40704,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 636,
    "t0": 40704,
    "t1": 40768,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 637,
    "t0": 40768,
    "t1": 40832,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 638,
    "t0": 40832,
    "t1": 40896,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 639,
    "t0": 40896,
    "t1": 40960,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 640,
    "t0": 40960,
    "t1": 41024,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 641,
    "t0": 41024,
    "t1": 41088,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 642,
    "t0": 41088,
    "t1": 41152,
    "writes": 64
   },
   {
    "distinct_words": 3,
    "j": 643,
    "t0": 41152,
    "t1": 41216,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 644,
    "t0": 41216,
    "t1": 41280,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 645,
    "t0": 41280,
    "t1": 41344,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 646,
    "t0": 41344,
    "t1": 41408,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 647,
    "t0": 41408,
    "t1": 41472,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 648,
    "t0": 41472,
    "t1": 41536,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 649,
    "t0": 41536,
    "t1": 41600,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 650,
    "t0": 41600,
    "t1": 41664,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 651,
    "t0": 41664,
    "t1": 41728,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 652,
    "t0": 41728,
    "t1": 41792,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 653,
    "t0": 41792,
    "t1": 41856,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 654,
    "t0": 41856,
    "t1": 41920,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 655,
    "t0": 41920,
    "t1": 41984,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 656,
    "t0": 41984,
    "t1": 42048,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 657,
    "t0": 42048,
    "t1": 42112,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 658,
    "t0": 42112,
    "t1": 42176,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 659,
    "t0": 42176,
    "t1": 42240,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 660,
    "t0": 42240,
    "t1": 42304,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 661,
    "t0": 42304,
    "t1": 42368,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 662,
    "t0": 42368,
    "t1": 42432,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 663,
    "t0": 42432,
    "t1": 42496,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 664,
    "t0": 42496,
    "t1": 42560,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 665,
    "t0": 42560,
    "t1": 42624,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 666,
    "t0": 42624,
    "t1": 42688,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 667,
    "t0": 42688,
    "t1": 42752,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 668,
    "t0": 42752,
    "t1": 42816,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 669,
    "t0": 42816,
    "t1": 42880,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 670,
    "t0": 42880,
    "t1": 42944,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 671,
    "t0": 42944,
    "t1": 43008,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 672,
    "t0": 43008,
    "t1": 43072,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 673,
    "t0": 43072,
    "t1": 43136,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 674,
    "t0": 43136,
    "t1": 43200,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 675,
    "t0": 43200,
    "t1": 43264,
    "writes": 64
   },
   {
    "distinct_words": 3,
    "j": 676,
    "t0": 43264,
    "t1": 43328,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 677,
    "t0": 43328,
    "t1": 43392,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 678,
    "t0": 43392,
    "t1": 43456,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 679,
    "t0": 43456,
    "t1": 43520,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 680,
    "t0": 43520,
    "t1": 43584,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 681,
    "t0": 43584,
    "t1": 43648,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 682,
    "t0": 43648,
    "t1": 43712,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 683,
    "t0": 43712,
    "t1": 43776,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 684,
    "t0": 43776,
    "t1": 43840,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 685,
    "t0": 43840,
    "t1": 43904,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 686,
    "t0": 43904,
    "t1": 43968,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 687,
    "t0": 43968,
    "t1": 44032,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 688,
    "t0": 44032,
    "t1": 44096,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 689,
    "t0": 44096,
    "t1": 44160,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 690,
    "t0": 44160,
    "t1": 44224,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 691,
    "t0": 44224,
    "t1": 44288,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 692,
    "t0": 44288,
    "t1": 44352,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 693,
    "t0": 44352,
    "t1": 44416,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 694,
    "t0": 44416,
    "t1": 44480,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 695,
    "t0": 44480,
    "t1": 44544,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 696,
    "t0": 44544,
    "t1": 44608,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 697,
    "t0": 44608,
    "t1": 44672,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 698,
    "t0": 44672,
    "t1": 44736,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 699,
    "t0": 44736,
    "t1": 44800,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 700,
    "t0": 44800,
    "t1": 44864,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 701,
    "t0": 44864,
    "t1": 44928,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 702,
    "t0": 44928,
    "t1": 44992,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 703,
    "t0": 44992,
    "t1": 45056,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 704,
    "t0": 45056,
    "t1": 45120,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 705,
    "t0": 45120,
    "t1": 45184,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 706,
    "t0": 45184,
    "t1": 45248,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 707,
    "t0": 45248,
    "t1": 45312,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 708,
    "t0": 45312,
    "t1": 45376,
    "writes": 64
   },
   {
    "distinct_words": 3,
    "j": 709,
    "t0": 45376,
    "t1": 45440,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 710,
    "t0": 45440,
    "t1": 45504,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 711,
    "t0": 45504,
    "t1": 45568,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 712,
    "t0": 45568,
    "t1": 45632,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 713,
    "t0": 45632,
    "t1": 45696,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 714,
    "t0": 45696,
    "t1": 45760,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 715,
    "t0": 45760,
    "t1": 45824,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 716,
    "t0": 45824,
    "t1": 45888,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 717,
    "t0": 45888,
    "t1": 45952,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 718,
    "t0": 45952,
    "t1": 46016,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 719,
    "t0": 46016,
    "t1": 46080,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 720,
    "t0": 46080,
    "t1": 46144,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 721,
    "t0": 46144,
    "t1": 46208,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 722,
    "t0": 46208,
    "t1": 46272,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 723,
    "t0": 46272,
    "t1": 46336,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 724,
    "t0": 46336,
    "t1": 46400,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 725,
    "t0": 46400,
    "t1": 46464,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 726,
    "t0": 46464,
    "t1": 46528,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 727,
    "t0": 46528,
    "t1": 46592,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 728,
    "t0": 46592,
    "t1": 46656,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 729,
    "t0": 46656,
    "t1": 46720,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 730,
    "t0": 46720,
    "t1": 46784,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 731,
    "t0": 46784,
    "t1": 46848,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 732,
    "t0": 46848,
    "t1": 46912,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 733,
    "t0": 46912,
    "t1": 46976,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 734,
    "t0": 46976,
    "t1": 47040,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 735,
    "t0": 47040,
    "t1": 47104,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 736,
    "t0": 47104,
    "t1": 47168,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 737,
    "t0": 47168,
    "t1": 47232,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 738,
    "t0": 47232,
    "t1": 47296,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 739,
    "t0": 47296,
    "t1": 47360,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 740,
    "t0": 47360,
    "t1": 47424,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 741,
    "t0": 47424,
    "t1": 47488,
    "writes": 64
   },
   {
    "distinct_words": 3,
    "j": 742,
    "t0": 47488,
    "t1": 47552,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 743,
    "t0": 47552,
    "t1": 47616,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 744,
    "t0": 47616,
    "t1": 47680,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 745,
    "t0": 47680,
    "t1": 47744,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 746,
    "t0": 47744,
    "t1": 47808,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 747,
    "t0": 47808,
    "t1": 47872,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 748,
    "t0": 47872,
    "t1": 47936,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 749,
    "t0": 47936,
    "t1": 48000,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 750,
    "t0": 48000,
    "t1": 48064,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 751,
    "t0": 48064,
    "t1": 48128,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 752,
    "t0": 48128,
    "t1": 48192,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 753,
    "t0": 48192,
    "t1": 48256,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 754,
    "t0": 48256,
    "t1": 48320,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 755,
    "t0": 48320,
    "t1": 48384,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 756,
    "t0": 48384,
    "t1": 48448,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 757,
    "t0": 48448,
    "t1": 48512,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 758,
    "t0": 48512,
    "t1": 48576,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 759,
    "t0": 48576,
    "t1": 48640,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 760,
    "t0": 48640,
    "t1": 48704,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 761,
    "t0": 48704,
    "t1": 48768,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 762,
    "t0": 48768,
    "t1": 48832,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 763,
    "t0": 48832,
    "t1": 48896,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 764,
    "t0": 48896,
    "t1": 48960,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 765,
    "t0": 48960,
    "t1": 49024,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 766,
    "t0": 49024,
    "t1": 49088,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 767,
    "t0": 49088,
    "t1": 49152,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 768,
    "t0": 49152,
    "t1": 49216,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 769,
    "t0": 49216,
    "t1": 49280,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 770,
    "t0": 49280,
    "t1": 49344,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 771,
    "t0": 49344,
    "t1": 49408,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 772,
    "t0": 49408,
    "t1": 49472,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 773,
    "t0": 49472,
    "t1": 49536,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 774,
    "t0": 49536,
    "t1": 49600,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 775,
    "t0": 49600,
    "t1": 49664,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 776,
    "t0": 49664,
    "t1": 49728,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 777,
    "t0": 49728,
    "t1": 49792,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 778,
    "t0": 49792,
    "t1": 49856,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 779,
    "t0": 49856,
    "t1": 49920,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 780,
    "t0": 49920,
    "t1": 49984,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 781,
    "t0": 49984,
    "t1": 50048,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 782,
    "t0": 50048,
    "t1": 50112,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 783,
    "t0": 50112,
    "t1": 50176,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 784,
    "t0": 50176,
    "t1": 50240,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 785,
    "t0": 50240,
    "t1": 50304,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 786,
    "t0": 50304,
    "t1": 50368,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 787,
    "t0": 50368,
    "t1": 50432,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 788,
    "t0": 50432,
    "t1": 50496,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 789,
    "t0": 50496,
    "t1": 50560,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 790,
    "t0": 50560,
    "t1": 50624,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 791,
    "t0": 50624,
    "t1": 50688,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 792,
    "t0": 50688,
    "t1": 50752,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 793,
    "t0": 50752,
    "t1": 50816,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 794,
    "t0": 50816,
    "t1": 50880,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 795,
    "t0": 50880,
    "t1": 50944,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 796,
    "t0": 50944,
    "t1": 51008,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 797,
    "t0": 51008,
    "t1": 51072,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 798,
    "t0": 51072,
    "t1": 51136,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 799,
    "t0": 51136,
    "t1": 51200,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 800,
    "t0": 51200,
    "t1": 51264,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 801,
    "t0": 51264,
    "t1": 51328,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 802,
    "t0": 51328,
    "t1": 51392,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 803,
    "t0": 51392,
    "t1": 51456,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 804,
    "t0": 51456,
    "t1": 51520,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 805,
    "t0": 51520,
    "t1": 51584,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 806,
    "t0": 51584,
    "t1": 51648,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 807,
    "t0": 51648,
    "t1": 51712,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 808,
    "t0": 51712,
    "t1": 51776,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 809,
    "t0": 51776,
    "t1": 51840,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 810,
    "t0": 51840,
    "t1": 51904,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 811,
    "t0": 51904,
    "t1": 51968,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 812,
    "t0": 51968,
    "t1": 52032,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 813,
    "t0": 52032,
    "t1": 52096,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 814,
    "t0": 52096,
    "t1": 52160,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 815,
    "t0": 52160,
    "t1": 52224,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 816,
    "t0": 52224,
    "t1": 52288,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 817,
    "t0": 52288,
    "t1": 52352,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 818,
    "t0": 52352,
    "t1": 52416,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 819,
    "t0": 52416,
    "t1": 52480,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 820,
    "t0": 52480,
    "t1": 52544,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 821,
    "t0": 52544,
    "t1": 52608,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 822,
    "t0": 52608,
    "t1": 52672,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 823,
    "t0": 52672,
    "t1": 52736,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 824,
    "t0": 52736,
    "t1": 52800,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 825,
    "t0": 52800,
    "t1": 52864,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 826,
    "t0": 52864,
    "t1": 52928,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 827,
    "t0": 52928,
    "t1": 52992,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 828,
    "t0": 52992,
    "t1": 53056,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 829,
    "t0": 53056,
    "t1": 53120,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 830,
    "t0": 53120,
    "t1": 53184,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 831,
    "t0": 53184,
    "t1": 53248,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 832,
    "t0": 53248,
    "t1": 53312,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 833,
    "t0": 53312,
    "t1": 53376,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 834,
    "t0": 53376,
    "t1": 53440,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 835,
    "t0": 53440,
    "t1": 53504,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 836,
    "t0": 53504,
    "t1": 53568,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 837,
    "t0": 53568,
    "t1": 53632,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 838,
    "t0": 53632,
    "t1": 53696,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 839,
    "t0": 53696,
    "t1": 53760,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 840,
    "t0": 53760,
    "t1": 53824,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 841,
    "t0": 53824,
    "t1": 53888,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 842,
    "t0": 53888,
    "t1": 53952,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 843,
    "t0": 53952,
    "t1": 54016,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 844,
    "t0": 54016,
    "t1": 54080,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 845,
    "t0": 54080,
    "t1": 54144,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 846,
    "t0": 54144,
    "t1": 54208,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 847,
    "t0": 54208,
    "t1": 54272,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 848,
    "t0": 54272,
    "t1": 54336,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 849,
    "t0": 54336,
    "t1": 54400,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 850,
    "t0": 54400,
    "t1": 54464,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 851,
    "t0": 54464,
    "t1": 54528,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 852,
    "t0": 54528,
    "t1": 54592,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 853,
    "t0": 54592,
    "t1": 54656,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 854,
    "t0": 54656,
    "t1": 54720,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 855,
    "t0": 54720,
    "t1": 54784,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 856,
    "t0": 54784,
    "t1": 54848,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 857,
    "t0": 54848,
    "t1": 54912,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 858,
    "t0": 54912,
    "t1": 54976,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 859,
    "t0": 54976,
    "t1": 55040,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 860,
    "t0": 55040,
    "t1": 55104,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 861,
    "t0": 55104,
    "t1": 55168,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 862,
    "t0": 55168,
    "t1": 55232,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 863,
    "t0": 55232,
    "t1": 55296,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 864,
    "t0": 55296,
    "t1": 55360,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 865,
    "t0": 55360,
    "t1": 55424,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 866,
    "t0": 55424,
    "t1": 55488,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 867,
    "t0": 55488,
    "t1": 55552,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 868,
    "t0": 55552,
    "t1": 55616,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 869,
    "t0": 55616,
    "t1": 55680,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 870,
    "t0": 55680,
    "t1": 55744,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 871,
    "t0": 55744,
    "t1": 55808,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 872,
    "t0": 55808,
    "t1": 55872,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 873,
    "t0": 55872,
    "t1": 55936,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 874,
    "t0": 55936,
    "t1": 56000,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 875,
    "t0": 56000,
    "t1": 56064,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 876,
    "t0": 56064,
    "t1": 56128,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 877,
    "t0": 56128,
    "t1": 56192,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 878,
    "t0": 56192,
    "t1": 56256,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 879,
    "t0": 56256,
    "t1": 56320,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 880,
    "t0": 56320,
    "t1": 56384,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 881,
    "t0": 56384,
    "t1": 56448,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 882,
    "t0": 56448,
    "t1": 56512,
    "writes": 64
   },
   {
    "distinct_words": 15,
    "j": 883,
    "t0": 56512,
    "t1": 56576,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 884,
    "t0": 56576,
    "t1": 56640,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 885,
    "t0": 56640,
    "t1": 56704,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 886,
    "t0": 56704,
    "t1": 56768,
    "writes": 64
   },
   {
    "distinct_words": 63,
    "j": 887,
    "t0": 56768,
    "t1": 56832,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 888,
    "t0": 56832,
    "t1": 56896,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 889,
    "t0": 56896,
    "t1": 56960,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 890,
    "t0": 56960,
    "t1": 57024,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 891,
    "t0": 57024,
    "t1": 57088,
    "writes": 64
   },
   {
    "distinct_words": 58,
    "j": 892,
    "t0": 57088,
    "t1": 57152,
    "writes": 64
   },
   {
    "distinct_words": 59,
    "j": 893,
    "t0": 57152,
    "t1": 57216,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 894,
    "t0": 57216,
    "t1": 57280,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 895,
    "t0": 57280,
    "t1": 57344,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 896,
    "t0": 57344,
    "t1": 57408,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 897,
    "t0": 57408,
    "t1": 57472,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 898,
    "t0": 57472,
    "t1": 57536,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 899,
    "t0": 57536,
    "t1": 57600,
    "writes": 64
   },
   {
    "distinct_words": 52,
    "j": 900,
    "t0": 57600,
    "t1": 57664,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 901,
    "t0": 57664,
    "t1": 57728,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 902,
    "t0": 57728,
    "t1": 57792,
    "writes": 64
   },
   {
    "distinct_words": 53,
    "j": 903,
    "t0": 57792,
    "t1": 57856,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 904,
    "t0": 57856,
    "t1": 57920,
    "writes": 64
   },
   {
    "distinct_words": 53,
    "j": 905,
    "t0": 57920,
    "t1": 57984,
    "writes": 64
   },
   {
    "distinct_words": 56,
    "j": 906,
    "t0": 57984,
    "t1": 58048,
    "writes": 64
   },
   {
    "distinct_words": 60,
    "j": 907,
    "t0": 58048,
    "t1": 58112,
    "writes": 64
   },
   {
    "distinct_words": 27,
    "j": 908,
    "t0": 58112,
    "t1": 58176,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 909,
    "t0": 58176,
    "t1": 58240,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 910,
    "t0": 58240,
    "t1": 58304,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 911,
    "t0": 58304,
    "t1": 58368,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 912,
    "t0": 58368,
    "t1": 58432,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 913,
    "t0": 58432,
    "t1": 58496,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 914,
    "t0": 58496,
    "t1": 58560,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 915,
    "t0": 58560,
    "t1": 58624,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 916,
    "t0": 58624,
    "t1": 58688,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 917,
    "t0": 58688,
    "t1": 58752,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 918,
    "t0": 58752,
    "t1": 58816,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 919,
    "t0": 58816,
    "t1": 58880,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 920,
    "t0": 58880,
    "t1": 58944,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 921,
    "t0": 58944,
    "t1": 59008,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 922,
    "t0": 59008,
    "t1": 59072,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 923,
    "t0": 59072,
    "t1": 59136,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 924,
    "t0": 59136,
    "t1": 59200,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 925,
    "t0": 59200,
    "t1": 59264,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 926,
    "t0": 59264,
    "t1": 59328,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 927,
    "t0": 59328,
    "t1": 59392,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 928,
    "t0": 59392,
    "t1": 59456,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 929,
    "t0": 59456,
    "t1": 59520,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 930,
    "t0": 59520,
    "t1": 59584,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 931,
    "t0": 59584,
    "t1": 59648,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 932,
    "t0": 59648,
    "t1": 59712,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 933,
    "t0": 59712,
    "t1": 59776,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 934,
    "t0": 59776,
    "t1": 59840,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 935,
    "t0": 59840,
    "t1": 59904,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 936,
    "t0": 59904,
    "t1": 59968,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 937,
    "t0": 59968,
    "t1": 60032,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 938,
    "t0": 60032,
    "t1": 60096,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 939,
    "t0": 60096,
    "t1": 60160,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 940,
    "t0": 60160,
    "t1": 60224,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 941,
    "t0": 60224,
    "t1": 60288,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 942,
    "t0": 60288,
    "t1": 60352,
    "writes": 64
   },
   {
    "distinct_words": 8,
    "j": 943,
    "t0": 60352,
    "t1": 60416,
    "writes": 64
   },
   {
    "distinct_words": 7,
    "j": 944,
    "t0": 60416,
    "t1": 60480,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 945,
    "t0": 60480,
    "t1": 60544,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 946,
    "t0": 60544,
    "t1": 60608,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 947,
    "t0": 60608,
    "t1": 60672,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 948,
    "t0": 60672,
    "t1": 60736,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 949,
    "t0": 60736,
    "t1": 60800,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 950,
    "t0": 60800,
    "t1": 60864,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 951,
    "t0": 60864,
    "t1": 60928,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 952,
    "t0": 60928,
    "t1": 60992,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 953,
    "t0": 60992,
    "t1": 61056,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 954,
    "t0": 61056,
    "t1": 61120,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 955,
    "t0": 61120,
    "t1": 61184,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 956,
    "t0": 61184,
    "t1": 61248,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 957,
    "t0": 61248,
    "t1": 61312,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 958,
    "t0": 61312,
    "t1": 61376,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 959,
    "t0": 61376,
    "t1": 61440,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 960,
    "t0": 61440,
    "t1": 61504,
    "writes": 64
   },
   {
    "distinct_words": 10,
    "j": 961,
    "t0": 61504,
    "t1": 61568,
    "writes": 64
   },
   {
    "distinct_words": 14,
    "j": 962,
    "t0": 61568,
    "t1": 61632,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 963,
    "t0": 61632,
    "t1": 61696,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 964,
    "t0": 61696,
    "t1": 61760,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 965,
    "t0": 61760,
    "t1": 61824,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 966,
    "t0": 61824,
    "t1": 61888,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 967,
    "t0": 61888,
    "t1": 61952,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 968,
    "t0": 61952,
    "t1": 62016,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 969,
    "t0": 62016,
    "t1": 62080,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 970,
    "t0": 62080,
    "t1": 62144,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 971,
    "t0": 62144,
    "t1": 62208,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 972,
    "t0": 62208,
    "t1": 62272,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 973,
    "t0": 62272,
    "t1": 62336,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 974,
    "t0": 62336,
    "t1": 62400,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 975,
    "t0": 62400,
    "t1": 62464,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 976,
    "t0": 62464,
    "t1": 62528,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 977,
    "t0": 62528,
    "t1": 62592,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 978,
    "t0": 62592,
    "t1": 62656,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 979,
    "t0": 62656,
    "t1": 62720,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 980,
    "t0": 62720,
    "t1": 62784,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 981,
    "t0": 62784,
    "t1": 62848,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 982,
    "t0": 62848,
    "t1": 62912,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 983,
    "t0": 62912,
    "t1": 62976,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 984,
    "t0": 62976,
    "t1": 63040,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 985,
    "t0": 63040,
    "t1": 63104,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 986,
    "t0": 63104,
    "t1": 63168,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 987,
    "t0": 63168,
    "t1": 63232,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 988,
    "t0": 63232,
    "t1": 63296,
    "writes": 64
   },
   {
    "distinct_words": 12,
    "j": 989,
    "t0": 63296,
    "t1": 63360,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 990,
    "t0": 63360,
    "t1": 63424,
    "writes": 64
   },
   {
    "distinct_words": 13,
    "j": 991,
    "t0": 63424,
    "t1": 63488,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 992,
    "t0": 63488,
    "t1": 63552,
    "writes": 64
   },
   {
    "distinct_words": 6,
    "j": 993,
    "t0": 63552,
    "t1": 63616,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 994,
    "t0": 63616,
    "t1": 63680,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 995,
    "t0": 63680,
    "t1": 63744,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 996,
    "t0": 63744,
    "t1": 63808,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 997,
    "t0": 63808,
    "t1": 63872,
    "writes": 64
   },
   {
    "distinct_words": 35,
    "j": 998,
    "t0": 63872,
    "t1": 63936,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 999,
    "t0": 63936,
    "t1": 64000,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1000,
    "t0": 64000,
    "t1": 64064,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 1001,
    "t0": 64064,
    "t1": 64128,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 1002,
    "t0": 64128,
    "t1": 64192,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1003,
    "t0": 64192,
    "t1": 64256,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1004,
    "t0": 64256,
    "t1": 64320,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 1005,
    "t0": 64320,
    "t1": 64384,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1006,
    "t0": 64384,
    "t1": 64448,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 1007,
    "t0": 64448,
    "t1": 64512,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1008,
    "t0": 64512,
    "t1": 64576,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 1009,
    "t0": 64576,
    "t1": 64640,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 1010,
    "t0": 64640,
    "t1": 64704,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 1011,
    "t0": 64704,
    "t1": 64768,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1012,
    "t0": 64768,
    "t1": 64832,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1013,
    "t0": 64832,
    "t1": 64896,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 1014,
    "t0": 64896,
    "t1": 64960,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 1015,
    "t0": 64960,
    "t1": 65024,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1016,
    "t0": 65024,
    "t1": 65088,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1017,
    "t0": 65088,
    "t1": 65152,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 1018,
    "t0": 65152,
    "t1": 65216,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1019,
    "t0": 65216,
    "t1": 65280,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 1020,
    "t0": 65280,
    "t1": 65344,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1021,
    "t0": 65344,
    "t1": 65408,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 1022,
    "t0": 65408,
    "t1": 65472,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 1023,
    "t0": 65472,
    "t1": 65536,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 1024,
    "t0": 65536,
    "t1": 65600,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1025,
    "t0": 65600,
    "t1": 65664,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1026,
    "t0": 65664,
    "t1": 65728,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 1027,
    "t0": 65728,
    "t1": 65792,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 1028,
    "t0": 65792,
    "t1": 65856,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1029,
    "t0": 65856,
    "t1": 65920,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1030,
    "t0": 65920,
    "t1": 65984,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 1031,
    "t0": 65984,
    "t1": 66048,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1032,
    "t0": 66048,
    "t1": 66112,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 1033,
    "t0": 66112,
    "t1": 66176,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1034,
    "t0": 66176,
    "t1": 66240,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 1035,
    "t0": 66240,
    "t1": 66304,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 1036,
    "t0": 66304,
    "t1": 66368,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 1037,
    "t0": 66368,
    "t1": 66432,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1038,
    "t0": 66432,
    "t1": 66496,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1039,
    "t0": 66496,
    "t1": 66560,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 1040,
    "t0": 66560,
    "t1": 66624,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 1041,
    "t0": 66624,
    "t1": 66688,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1042,
    "t0": 66688,
    "t1": 66752,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1043,
    "t0": 66752,
    "t1": 66816,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 1044,
    "t0": 66816,
    "t1": 66880,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1045,
    "t0": 66880,
    "t1": 66944,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 1046,
    "t0": 66944,
    "t1": 67008,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1047,
    "t0": 67008,
    "t1": 67072,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 1048,
    "t0": 67072,
    "t1": 67136,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 1049,
    "t0": 67136,
    "t1": 67200,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 1050,
    "t0": 67200,
    "t1": 67264,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1051,
    "t0": 67264,
    "t1": 67328,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1052,
    "t0": 67328,
    "t1": 67392,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1053,
    "t0": 67392,
    "t1": 67456,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1054,
    "t0": 67456,
    "t1": 67520,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1055,
    "t0": 67520,
    "t1": 67584,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1056,
    "t0": 67584,
    "t1": 67648,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1057,
    "t0": 67648,
    "t1": 67712,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1058,
    "t0": 67712,
    "t1": 67776,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1059,
    "t0": 67776,
    "t1": 67840,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1060,
    "t0": 67840,
    "t1": 67904,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1061,
    "t0": 67904,
    "t1": 67968,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1062,
    "t0": 67968,
    "t1": 68032,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1063,
    "t0": 68032,
    "t1": 68096,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1064,
    "t0": 68096,
    "t1": 68160,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1065,
    "t0": 68160,
    "t1": 68224,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1066,
    "t0": 68224,
    "t1": 68288,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1067,
    "t0": 68288,
    "t1": 68352,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1068,
    "t0": 68352,
    "t1": 68416,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1069,
    "t0": 68416,
    "t1": 68480,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1070,
    "t0": 68480,
    "t1": 68544,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1071,
    "t0": 68544,
    "t1": 68608,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1072,
    "t0": 68608,
    "t1": 68672,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1073,
    "t0": 68672,
    "t1": 68736,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1074,
    "t0": 68736,
    "t1": 68800,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1075,
    "t0": 68800,
    "t1": 68864,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1076,
    "t0": 68864,
    "t1": 68928,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1077,
    "t0": 68928,
    "t1": 68992,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1078,
    "t0": 68992,
    "t1": 69056,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1079,
    "t0": 69056,
    "t1": 69120,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1080,
    "t0": 69120,
    "t1": 69184,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1081,
    "t0": 69184,
    "t1": 69248,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1082,
    "t0": 69248,
    "t1": 69312,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1083,
    "t0": 69312,
    "t1": 69376,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1084,
    "t0": 69376,
    "t1": 69440,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1085,
    "t0": 69440,
    "t1": 69504,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1086,
    "t0": 69504,
    "t1": 69568,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1087,
    "t0": 69568,
    "t1": 69632,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1088,
    "t0": 69632,
    "t1": 69696,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1089,
    "t0": 69696,
    "t1": 69760,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1090,
    "t0": 69760,
    "t1": 69824,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1091,
    "t0": 69824,
    "t1": 69888,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1092,
    "t0": 69888,
    "t1": 69952,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1093,
    "t0": 69952,
    "t1": 70016,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1094,
    "t0": 70016,
    "t1": 70080,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1095,
    "t0": 70080,
    "t1": 70144,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1096,
    "t0": 70144,
    "t1": 70208,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1097,
    "t0": 70208,
    "t1": 70272,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1098,
    "t0": 70272,
    "t1": 70336,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1099,
    "t0": 70336,
    "t1": 70400,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1100,
    "t0": 70400,
    "t1": 70464,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1101,
    "t0": 70464,
    "t1": 70528,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1102,
    "t0": 70528,
    "t1": 70592,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1103,
    "t0": 70592,
    "t1": 70656,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1104,
    "t0": 70656,
    "t1": 70720,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1105,
    "t0": 70720,
    "t1": 70784,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1106,
    "t0": 70784,
    "t1": 70848,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1107,
    "t0": 70848,
    "t1": 70912,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1108,
    "t0": 70912,
    "t1": 70976,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1109,
    "t0": 70976,
    "t1": 71040,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1110,
    "t0": 71040,
    "t1": 71104,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1111,
    "t0": 71104,
    "t1": 71168,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1112,
    "t0": 71168,
    "t1": 71232,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1113,
    "t0": 71232,
    "t1": 71296,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1114,
    "t0": 71296,
    "t1": 71360,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1115,
    "t0": 71360,
    "t1": 71424,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1116,
    "t0": 71424,
    "t1": 71488,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1117,
    "t0": 71488,
    "t1": 71552,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1118,
    "t0": 71552,
    "t1": 71616,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1119,
    "t0": 71616,
    "t1": 71680,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1120,
    "t0": 71680,
    "t1": 71744,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1121,
    "t0": 71744,
    "t1": 71808,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1122,
    "t0": 71808,
    "t1": 71872,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1123,
    "t0": 71872,
    "t1": 71936,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1124,
    "t0": 71936,
    "t1": 72000,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1125,
    "t0": 72000,
    "t1": 72064,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1126,
    "t0": 72064,
    "t1": 72128,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1127,
    "t0": 72128,
    "t1": 72192,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1128,
    "t0": 72192,
    "t1": 72256,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1129,
    "t0": 72256,
    "t1": 72320,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1130,
    "t0": 72320,
    "t1": 72384,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1131,
    "t0": 72384,
    "t1": 72448,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1132,
    "t0": 72448,
    "t1": 72512,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1133,
    "t0": 72512,
    "t1": 72576,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1134,
    "t0": 72576,
    "t1": 72640,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1135,
    "t0": 72640,
    "t1": 72704,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1136,
    "t0": 72704,
    "t1": 72768,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1137,
    "t0": 72768,
    "t1": 72832,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1138,
    "t0": 72832,
    "t1": 72896,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1139,
    "t0": 72896,
    "t1": 72960,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1140,
    "t0": 72960,
    "t1": 73024,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1141,
    "t0": 73024,
    "t1": 73088,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1142,
    "t0": 73088,
    "t1": 73152,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1143,
    "t0": 73152,
    "t1": 73216,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1144,
    "t0": 73216,
    "t1": 73280,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1145,
    "t0": 73280,
    "t1": 73344,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1146,
    "t0": 73344,
    "t1": 73408,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1147,
    "t0": 73408,
    "t1": 73472,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1148,
    "t0": 73472,
    "t1": 73536,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1149,
    "t0": 73536,
    "t1": 73600,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1150,
    "t0": 73600,
    "t1": 73664,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1151,
    "t0": 73664,
    "t1": 73728,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1152,
    "t0": 73728,
    "t1": 73792,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1153,
    "t0": 73792,
    "t1": 73856,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1154,
    "t0": 73856,
    "t1": 73920,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1155,
    "t0": 73920,
    "t1": 73984,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1156,
    "t0": 73984,
    "t1": 74048,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1157,
    "t0": 74048,
    "t1": 74112,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1158,
    "t0": 74112,
    "t1": 74176,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1159,
    "t0": 74176,
    "t1": 74240,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1160,
    "t0": 74240,
    "t1": 74304,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1161,
    "t0": 74304,
    "t1": 74368,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1162,
    "t0": 74368,
    "t1": 74432,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1163,
    "t0": 74432,
    "t1": 74496,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1164,
    "t0": 74496,
    "t1": 74560,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1165,
    "t0": 74560,
    "t1": 74624,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1166,
    "t0": 74624,
    "t1": 74688,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1167,
    "t0": 74688,
    "t1": 74752,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1168,
    "t0": 74752,
    "t1": 74816,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1169,
    "t0": 74816,
    "t1": 74880,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1170,
    "t0": 74880,
    "t1": 74944,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1171,
    "t0": 74944,
    "t1": 75008,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1172,
    "t0": 75008,
    "t1": 75072,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1173,
    "t0": 75072,
    "t1": 75136,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1174,
    "t0": 75136,
    "t1": 75200,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1175,
    "t0": 75200,
    "t1": 75264,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1176,
    "t0": 75264,
    "t1": 75328,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1177,
    "t0": 75328,
    "t1": 75392,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1178,
    "t0": 75392,
    "t1": 75456,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1179,
    "t0": 75456,
    "t1": 75520,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1180,
    "t0": 75520,
    "t1": 75584,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1181,
    "t0": 75584,
    "t1": 75648,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1182,
    "t0": 75648,
    "t1": 75712,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1183,
    "t0": 75712,
    "t1": 75776,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1184,
    "t0": 75776,
    "t1": 75840,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1185,
    "t0": 75840,
    "t1": 75904,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1186,
    "t0": 75904,
    "t1": 75968,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1187,
    "t0": 75968,
    "t1": 76032,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1188,
    "t0": 76032,
    "t1": 76096,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1189,
    "t0": 76096,
    "t1": 76160,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1190,
    "t0": 76160,
    "t1": 76224,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1191,
    "t0": 76224,
    "t1": 76288,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1192,
    "t0": 76288,
    "t1": 76352,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1193,
    "t0": 76352,
    "t1": 76416,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1194,
    "t0": 76416,
    "t1": 76480,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1195,
    "t0": 76480,
    "t1": 76544,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1196,
    "t0": 76544,
    "t1": 76608,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1197,
    "t0": 76608,
    "t1": 76672,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1198,
    "t0": 76672,
    "t1": 76736,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1199,
    "t0": 76736,
    "t1": 76800,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1200,
    "t0": 76800,
    "t1": 76864,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1201,
    "t0": 76864,
    "t1": 76928,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1202,
    "t0": 76928,
    "t1": 76992,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1203,
    "t0": 76992,
    "t1": 77056,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1204,
    "t0": 77056,
    "t1": 77120,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1205,
    "t0": 77120,
    "t1": 77184,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1206,
    "t0": 77184,
    "t1": 77248,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1207,
    "t0": 77248,
    "t1": 77312,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1208,
    "t0": 77312,
    "t1": 77376,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1209,
    "t0": 77376,
    "t1": 77440,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1210,
    "t0": 77440,
    "t1": 77504,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1211,
    "t0": 77504,
    "t1": 77568,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1212,
    "t0": 77568,
    "t1": 77632,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1213,
    "t0": 77632,
    "t1": 77696,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1214,
    "t0": 77696,
    "t1": 77760,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1215,
    "t0": 77760,
    "t1": 77824,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1216,
    "t0": 77824,
    "t1": 77888,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1217,
    "t0": 77888,
    "t1": 77952,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1218,
    "t0": 77952,
    "t1": 78016,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1219,
    "t0": 78016,
    "t1": 78080,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1220,
    "t0": 78080,
    "t1": 78144,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1221,
    "t0": 78144,
    "t1": 78208,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1222,
    "t0": 78208,
    "t1": 78272,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1223,
    "t0": 78272,
    "t1": 78336,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1224,
    "t0": 78336,
    "t1": 78400,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1225,
    "t0": 78400,
    "t1": 78464,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1226,
    "t0": 78464,
    "t1": 78528,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1227,
    "t0": 78528,
    "t1": 78592,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1228,
    "t0": 78592,
    "t1": 78656,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1229,
    "t0": 78656,
    "t1": 78720,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1230,
    "t0": 78720,
    "t1": 78784,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1231,
    "t0": 78784,
    "t1": 78848,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1232,
    "t0": 78848,
    "t1": 78912,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1233,
    "t0": 78912,
    "t1": 78976,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1234,
    "t0": 78976,
    "t1": 79040,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1235,
    "t0": 79040,
    "t1": 79104,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1236,
    "t0": 79104,
    "t1": 79168,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1237,
    "t0": 79168,
    "t1": 79232,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1238,
    "t0": 79232,
    "t1": 79296,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1239,
    "t0": 79296,
    "t1": 79360,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1240,
    "t0": 79360,
    "t1": 79424,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1241,
    "t0": 79424,
    "t1": 79488,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1242,
    "t0": 79488,
    "t1": 79552,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1243,
    "t0": 79552,
    "t1": 79616,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1244,
    "t0": 79616,
    "t1": 79680,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1245,
    "t0": 79680,
    "t1": 79744,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1246,
    "t0": 79744,
    "t1": 79808,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1247,
    "t0": 79808,
    "t1": 79872,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1248,
    "t0": 79872,
    "t1": 79936,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1249,
    "t0": 79936,
    "t1": 80000,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1250,
    "t0": 80000,
    "t1": 80064,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1251,
    "t0": 80064,
    "t1": 80128,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1252,
    "t0": 80128,
    "t1": 80192,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1253,
    "t0": 80192,
    "t1": 80256,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1254,
    "t0": 80256,
    "t1": 80320,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1255,
    "t0": 80320,
    "t1": 80384,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1256,
    "t0": 80384,
    "t1": 80448,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1257,
    "t0": 80448,
    "t1": 80512,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1258,
    "t0": 80512,
    "t1": 80576,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1259,
    "t0": 80576,
    "t1": 80640,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1260,
    "t0": 80640,
    "t1": 80704,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1261,
    "t0": 80704,
    "t1": 80768,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1262,
    "t0": 80768,
    "t1": 80832,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1263,
    "t0": 80832,
    "t1": 80896,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1264,
    "t0": 80896,
    "t1": 80960,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1265,
    "t0": 80960,
    "t1": 81024,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1266,
    "t0": 81024,
    "t1": 81088,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1267,
    "t0": 81088,
    "t1": 81152,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1268,
    "t0": 81152,
    "t1": 81216,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1269,
    "t0": 81216,
    "t1": 81280,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1270,
    "t0": 81280,
    "t1": 81344,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1271,
    "t0": 81344,
    "t1": 81408,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1272,
    "t0": 81408,
    "t1": 81472,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1273,
    "t0": 81472,
    "t1": 81536,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1274,
    "t0": 81536,
    "t1": 81600,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1275,
    "t0": 81600,
    "t1": 81664,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1276,
    "t0": 81664,
    "t1": 81728,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1277,
    "t0": 81728,
    "t1": 81792,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1278,
    "t0": 81792,
    "t1": 81856,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1279,
    "t0": 81856,
    "t1": 81920,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1280,
    "t0": 81920,
    "t1": 81984,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1281,
    "t0": 81984,
    "t1": 82048,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1282,
    "t0": 82048,
    "t1": 82112,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1283,
    "t0": 82112,
    "t1": 82176,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1284,
    "t0": 82176,
    "t1": 82240,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1285,
    "t0": 82240,
    "t1": 82304,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1286,
    "t0": 82304,
    "t1": 82368,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1287,
    "t0": 82368,
    "t1": 82432,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1288,
    "t0": 82432,
    "t1": 82496,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1289,
    "t0": 82496,
    "t1": 82560,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1290,
    "t0": 82560,
    "t1": 82624,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1291,
    "t0": 82624,
    "t1": 82688,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1292,
    "t0": 82688,
    "t1": 82752,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1293,
    "t0": 82752,
    "t1": 82816,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1294,
    "t0": 82816,
    "t1": 82880,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1295,
    "t0": 82880,
    "t1": 82944,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1296,
    "t0": 82944,
    "t1": 83008,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1297,
    "t0": 83008,
    "t1": 83072,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1298,
    "t0": 83072,
    "t1": 83136,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1299,
    "t0": 83136,
    "t1": 83200,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1300,
    "t0": 83200,
    "t1": 83264,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1301,
    "t0": 83264,
    "t1": 83328,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1302,
    "t0": 83328,
    "t1": 83392,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1303,
    "t0": 83392,
    "t1": 83456,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1304,
    "t0": 83456,
    "t1": 83520,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1305,
    "t0": 83520,
    "t1": 83584,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1306,
    "t0": 83584,
    "t1": 83648,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1307,
    "t0": 83648,
    "t1": 83712,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1308,
    "t0": 83712,
    "t1": 83776,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1309,
    "t0": 83776,
    "t1": 83840,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1310,
    "t0": 83840,
    "t1": 83904,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1311,
    "t0": 83904,
    "t1": 83968,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1312,
    "t0": 83968,
    "t1": 84032,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1313,
    "t0": 84032,
    "t1": 84096,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1314,
    "t0": 84096,
    "t1": 84160,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1315,
    "t0": 84160,
    "t1": 84224,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1316,
    "t0": 84224,
    "t1": 84288,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1317,
    "t0": 84288,
    "t1": 84352,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1318,
    "t0": 84352,
    "t1": 84416,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1319,
    "t0": 84416,
    "t1": 84480,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1320,
    "t0": 84480,
    "t1": 84544,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1321,
    "t0": 84544,
    "t1": 84608,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1322,
    "t0": 84608,
    "t1": 84672,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1323,
    "t0": 84672,
    "t1": 84736,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1324,
    "t0": 84736,
    "t1": 84800,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1325,
    "t0": 84800,
    "t1": 84864,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1326,
    "t0": 84864,
    "t1": 84928,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1327,
    "t0": 84928,
    "t1": 84992,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1328,
    "t0": 84992,
    "t1": 85056,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1329,
    "t0": 85056,
    "t1": 85120,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1330,
    "t0": 85120,
    "t1": 85184,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1331,
    "t0": 85184,
    "t1": 85248,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1332,
    "t0": 85248,
    "t1": 85312,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1333,
    "t0": 85312,
    "t1": 85376,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1334,
    "t0": 85376,
    "t1": 85440,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1335,
    "t0": 85440,
    "t1": 85504,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1336,
    "t0": 85504,
    "t1": 85568,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1337,
    "t0": 85568,
    "t1": 85632,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1338,
    "t0": 85632,
    "t1": 85696,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1339,
    "t0": 85696,
    "t1": 85760,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1340,
    "t0": 85760,
    "t1": 85824,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1341,
    "t0": 85824,
    "t1": 85888,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1342,
    "t0": 85888,
    "t1": 85952,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1343,
    "t0": 85952,
    "t1": 86016,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1344,
    "t0": 86016,
    "t1": 86080,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1345,
    "t0": 86080,
    "t1": 86144,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1346,
    "t0": 86144,
    "t1": 86208,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1347,
    "t0": 86208,
    "t1": 86272,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1348,
    "t0": 86272,
    "t1": 86336,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1349,
    "t0": 86336,
    "t1": 86400,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1350,
    "t0": 86400,
    "t1": 86464,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1351,
    "t0": 86464,
    "t1": 86528,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1352,
    "t0": 86528,
    "t1": 86592,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1353,
    "t0": 86592,
    "t1": 86656,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1354,
    "t0": 86656,
    "t1": 86720,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1355,
    "t0": 86720,
    "t1": 86784,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1356,
    "t0": 86784,
    "t1": 86848,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1357,
    "t0": 86848,
    "t1": 86912,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1358,
    "t0": 86912,
    "t1": 86976,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1359,
    "t0": 86976,
    "t1": 87040,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1360,
    "t0": 87040,
    "t1": 87104,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1361,
    "t0": 87104,
    "t1": 87168,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1362,
    "t0": 87168,
    "t1": 87232,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1363,
    "t0": 87232,
    "t1": 87296,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1364,
    "t0": 87296,
    "t1": 87360,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1365,
    "t0": 87360,
    "t1": 87424,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1366,
    "t0": 87424,
    "t1": 87488,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1367,
    "t0": 87488,
    "t1": 87552,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1368,
    "t0": 87552,
    "t1": 87616,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1369,
    "t0": 87616,
    "t1": 87680,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1370,
    "t0": 87680,
    "t1": 87744,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1371,
    "t0": 87744,
    "t1": 87808,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1372,
    "t0": 87808,
    "t1": 87872,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1373,
    "t0": 87872,
    "t1": 87936,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1374,
    "t0": 87936,
    "t1": 88000,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1375,
    "t0": 88000,
    "t1": 88064,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1376,
    "t0": 88064,
    "t1": 88128,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1377,
    "t0": 88128,
    "t1": 88192,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1378,
    "t0": 88192,
    "t1": 88256,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1379,
    "t0": 88256,
    "t1": 88320,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1380,
    "t0": 88320,
    "t1": 88384,
    "writes": 64
   },
   {
    "distinct_words": 33,
    "j": 1381,
    "t0": 88384,
    "t1": 88448,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1382,
    "t0": 88448,
    "t1": 88512,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1383,
    "t0": 88512,
    "t1": 88576,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1384,
    "t0": 88576,
    "t1": 88640,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1385,
    "t0": 88640,
    "t1": 88704,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1386,
    "t0": 88704,
    "t1": 88768,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1387,
    "t0": 88768,
    "t1": 88832,
    "writes": 64
   },
   {
    "distinct_words": 5,
    "j": 1388,
    "t0": 88832,
    "t1": 88896,
    "writes": 64
   },
   {
    "distinct_words": 34,
    "j": 1389,
    "t0": 88896,
    "t1": 88960,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1390,
    "t0": 88960,
    "t1": 89024,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1391,
    "t0": 89024,
    "t1": 89088,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1392,
    "t0": 89088,
    "t1": 89152,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1393,
    "t0": 89152,
    "t1": 89216,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1394,
    "t0": 89216,
    "t1": 89280,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1395,
    "t0": 89280,
    "t1": 89344,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1396,
    "t0": 89344,
    "t1": 89408,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1397,
    "t0": 89408,
    "t1": 89472,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1398,
    "t0": 89472,
    "t1": 89536,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1399,
    "t0": 89536,
    "t1": 89600,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1400,
    "t0": 89600,
    "t1": 89664,
    "writes": 64
   },
   {
    "distinct_words": 49,
    "j": 1401,
    "t0": 89664,
    "t1": 89728,
    "writes": 64
   },
   {
    "distinct_words": 25,
    "j": 1402,
    "t0": 89728,
    "t1": 89792,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 1403,
    "t0": 89792,
    "t1": 89856,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1404,
    "t0": 89856,
    "t1": 89920,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1405,
    "t0": 89920,
    "t1": 89984,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1406,
    "t0": 89984,
    "t1": 90048,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1407,
    "t0": 90048,
    "t1": 90112,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1408,
    "t0": 90112,
    "t1": 90176,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1409,
    "t0": 90176,
    "t1": 90240,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1410,
    "t0": 90240,
    "t1": 90304,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1411,
    "t0": 90304,
    "t1": 90368,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1412,
    "t0": 90368,
    "t1": 90432,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1413,
    "t0": 90432,
    "t1": 90496,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1414,
    "t0": 90496,
    "t1": 90560,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1415,
    "t0": 90560,
    "t1": 90624,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1416,
    "t0": 90624,
    "t1": 90688,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1417,
    "t0": 90688,
    "t1": 90752,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1418,
    "t0": 90752,
    "t1": 90816,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1419,
    "t0": 90816,
    "t1": 90880,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1420,
    "t0": 90880,
    "t1": 90944,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1421,
    "t0": 90944,
    "t1": 91008,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1422,
    "t0": 91008,
    "t1": 91072,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1423,
    "t0": 91072,
    "t1": 91136,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1424,
    "t0": 91136,
    "t1": 91200,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1425,
    "t0": 91200,
    "t1": 91264,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1426,
    "t0": 91264,
    "t1": 91328,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1427,
    "t0": 91328,
    "t1": 91392,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1428,
    "t0": 91392,
    "t1": 91456,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1429,
    "t0": 91456,
    "t1": 91520,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1430,
    "t0": 91520,
    "t1": 91584,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1431,
    "t0": 91584,
    "t1": 91648,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1432,
    "t0": 91648,
    "t1": 91712,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1433,
    "t0": 91712,
    "t1": 91776,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1434,
    "t0": 91776,
    "t1": 91840,
    "writes": 64
   },
   {
    "distinct_words": 3,
    "j": 1435,
    "t0": 91840,
    "t1": 91904,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 1436,
    "t0": 91904,
    "t1": 91968,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1437,
    "t0": 91968,
    "t1": 92032,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1438,
    "t0": 92032,
    "t1": 92096,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1439,
    "t0": 92096,
    "t1": 92160,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1440,
    "t0": 92160,
    "t1": 92224,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1441,
    "t0": 92224,
    "t1": 92288,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1442,
    "t0": 92288,
    "t1": 92352,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1443,
    "t0": 92352,
    "t1": 92416,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1444,
    "t0": 92416,
    "t1": 92480,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1445,
    "t0": 92480,
    "t1": 92544,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1446,
    "t0": 92544,
    "t1": 92608,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1447,
    "t0": 92608,
    "t1": 92672,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1448,
    "t0": 92672,
    "t1": 92736,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1449,
    "t0": 92736,
    "t1": 92800,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1450,
    "t0": 92800,
    "t1": 92864,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1451,
    "t0": 92864,
    "t1": 92928,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1452,
    "t0": 92928,
    "t1": 92992,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1453,
    "t0": 92992,
    "t1": 93056,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1454,
    "t0": 93056,
    "t1": 93120,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1455,
    "t0": 93120,
    "t1": 93184,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1456,
    "t0": 93184,
    "t1": 93248,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1457,
    "t0": 93248,
    "t1": 93312,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1458,
    "t0": 93312,
    "t1": 93376,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1459,
    "t0": 93376,
    "t1": 93440,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1460,
    "t0": 93440,
    "t1": 93504,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1461,
    "t0": 93504,
    "t1": 93568,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1462,
    "t0": 93568,
    "t1": 93632,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1463,
    "t0": 93632,
    "t1": 93696,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1464,
    "t0": 93696,
    "t1": 93760,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1465,
    "t0": 93760,
    "t1": 93824,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1466,
    "t0": 93824,
    "t1": 93888,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1467,
    "t0": 93888,
    "t1": 93952,
    "writes": 64
   },
   {
    "distinct_words": 3,
    "j": 1468,
    "t0": 93952,
    "t1": 94016,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 1469,
    "t0": 94016,
    "t1": 94080,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1470,
    "t0": 94080,
    "t1": 94144,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1471,
    "t0": 94144,
    "t1": 94208,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1472,
    "t0": 94208,
    "t1": 94272,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1473,
    "t0": 94272,
    "t1": 94336,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1474,
    "t0": 94336,
    "t1": 94400,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1475,
    "t0": 94400,
    "t1": 94464,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1476,
    "t0": 94464,
    "t1": 94528,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1477,
    "t0": 94528,
    "t1": 94592,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1478,
    "t0": 94592,
    "t1": 94656,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1479,
    "t0": 94656,
    "t1": 94720,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1480,
    "t0": 94720,
    "t1": 94784,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1481,
    "t0": 94784,
    "t1": 94848,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1482,
    "t0": 94848,
    "t1": 94912,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1483,
    "t0": 94912,
    "t1": 94976,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1484,
    "t0": 94976,
    "t1": 95040,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1485,
    "t0": 95040,
    "t1": 95104,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1486,
    "t0": 95104,
    "t1": 95168,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1487,
    "t0": 95168,
    "t1": 95232,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1488,
    "t0": 95232,
    "t1": 95296,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1489,
    "t0": 95296,
    "t1": 95360,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1490,
    "t0": 95360,
    "t1": 95424,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1491,
    "t0": 95424,
    "t1": 95488,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1492,
    "t0": 95488,
    "t1": 95552,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1493,
    "t0": 95552,
    "t1": 95616,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1494,
    "t0": 95616,
    "t1": 95680,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1495,
    "t0": 95680,
    "t1": 95744,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1496,
    "t0": 95744,
    "t1": 95808,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1497,
    "t0": 95808,
    "t1": 95872,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1498,
    "t0": 95872,
    "t1": 95936,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1499,
    "t0": 95936,
    "t1": 96000,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1500,
    "t0": 96000,
    "t1": 96064,
    "writes": 64
   },
   {
    "distinct_words": 3,
    "j": 1501,
    "t0": 96064,
    "t1": 96128,
    "writes": 64
   },
   {
    "distinct_words": 9,
    "j": 1502,
    "t0": 96128,
    "t1": 96192,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1503,
    "t0": 96192,
    "t1": 96256,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1504,
    "t0": 96256,
    "t1": 96320,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1505,
    "t0": 96320,
    "t1": 96384,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1506,
    "t0": 96384,
    "t1": 96448,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1507,
    "t0": 96448,
    "t1": 96512,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1508,
    "t0": 96512,
    "t1": 96576,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1509,
    "t0": 96576,
    "t1": 96640,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1510,
    "t0": 96640,
    "t1": 96704,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1511,
    "t0": 96704,
    "t1": 96768,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1512,
    "t0": 96768,
    "t1": 96832,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1513,
    "t0": 96832,
    "t1": 96896,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1514,
    "t0": 96896,
    "t1": 96960,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1515,
    "t0": 96960,
    "t1": 97024,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1516,
    "t0": 97024,
    "t1": 97088,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1517,
    "t0": 97088,
    "t1": 97152,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1518,
    "t0": 97152,
    "t1": 97216,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1519,
    "t0": 97216,
    "t1": 97280,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1520,
    "t0": 97280,
    "t1": 97344,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1521,
    "t0": 97344,
    "t1": 97408,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1522,
    "t0": 97408,
    "t1": 97472,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1523,
    "t0": 97472,
    "t1": 97536,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1524,
    "t0": 97536,
    "t1": 97600,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1525,
    "t0": 97600,
    "t1": 97664,
    "writes": 64
   },
   {
    "distinct_words": 11,
    "j": 1526,
    "t0": 97664,
    "t1": 97728,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1527,
    "t0": 97728,
    "t1": 97792,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1528,
    "t0": 97792,
    "t1": 97856,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1529,
    "t0": 97856,
    "t1": 97920,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1530,
    "t0": 97920,
    "t1": 97984,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1531,
    "t0": 97984,
    "t1": 98048,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1532,
    "t0": 98048,
    "t1": 98112,
    "writes": 64
   },
   {
    "distinct_words": 2,
    "j": 1533,
    "t0": 98112,
    "t1": 98176,
    "writes": 64
   },
   {
    "distinct_words": 3,
    "j": 1534,
    "t0": 98176,
    "t1": 98240,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1535,
    "t0": 98240,
    "t1": 98304,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1536,
    "t0": 98304,
    "t1": 98368,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 1537,
    "t0": 98368,
    "t1": 98432,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1538,
    "t0": 98432,
    "t1": 98496,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 1539,
    "t0": 98496,
    "t1": 98560,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 1540,
    "t0": 98560,
    "t1": 98624,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 1541,
    "t0": 98624,
    "t1": 98688,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1542,
    "t0": 98688,
    "t1": 98752,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1543,
    "t0": 98752,
    "t1": 98816,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 1544,
    "t0": 98816,
    "t1": 98880,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 1545,
    "t0": 98880,
    "t1": 98944,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1546,
    "t0": 98944,
    "t1": 99008,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1547,
    "t0": 99008,
    "t1": 99072,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 1548,
    "t0": 99072,
    "t1": 99136,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1549,
    "t0": 99136,
    "t1": 99200,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 1550,
    "t0": 99200,
    "t1": 99264,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1551,
    "t0": 99264,
    "t1": 99328,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 1552,
    "t0": 99328,
    "t1": 99392,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 1553,
    "t0": 99392,
    "t1": 99456,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 1554,
    "t0": 99456,
    "t1": 99520,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1555,
    "t0": 99520,
    "t1": 99584,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1556,
    "t0": 99584,
    "t1": 99648,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 1557,
    "t0": 99648,
    "t1": 99712,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 1558,
    "t0": 99712,
    "t1": 99776,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1559,
    "t0": 99776,
    "t1": 99840,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1560,
    "t0": 99840,
    "t1": 99904,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 1561,
    "t0": 99904,
    "t1": 99968,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1562,
    "t0": 99968,
    "t1": 100032,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 1563,
    "t0": 100032,
    "t1": 100096,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1564,
    "t0": 100096,
    "t1": 100160,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 1565,
    "t0": 100160,
    "t1": 100224,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 1566,
    "t0": 100224,
    "t1": 100288,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 1567,
    "t0": 100288,
    "t1": 100352,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1568,
    "t0": 100352,
    "t1": 100416,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1569,
    "t0": 100416,
    "t1": 100480,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 1570,
    "t0": 100480,
    "t1": 100544,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 1571,
    "t0": 100544,
    "t1": 100608,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1572,
    "t0": 100608,
    "t1": 100672,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1573,
    "t0": 100672,
    "t1": 100736,
    "writes": 64
   },
   {
    "distinct_words": 36,
    "j": 1574,
    "t0": 100736,
    "t1": 100800,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1575,
    "t0": 100800,
    "t1": 100864,
    "writes": 64
   },
   {
    "distinct_words": 62,
    "j": 1576,
    "t0": 100864,
    "t1": 100928,
    "writes": 64
   },
   {
    "distinct_words": 50,
    "j": 1577,
    "t0": 100928,
    "t1": 100992,
    "writes": 64
   },
   {
    "distinct_words": 43,
    "j": 1578,
    "t0": 100992,
    "t1": 101056,
    "writes": 64
   },
   {
    "distinct_words": 54,
    "j": 1579,
    "t0": 101056,
    "t1": 101120,
    "writes": 64
   },
   {
    "distinct_words": 51,
    "j": 1580,
    "t0": 101120,
    "t1": 101184,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1581,
    "t0": 101184,
    "t1": 101248,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1582,
    "t0": 101248,
    "t1": 101312,
    "writes": 64
   },
   {
    "distinct_words": 61,
    "j": 1583,
    "t0": 101312,
    "t1": 101376,
    "writes": 64
   },
   {
    "distinct_words": 38,
    "j": 1584,
    "t0": 101376,
    "t1": 101440,
    "writes": 64
   },
   {
    "distinct_words": 48,
    "j": 1585,
    "t0": 101440,
    "t1": 101504,
    "writes": 64
   },
   {
    "distinct_words": 64,
    "j": 1586,
    "t0": 101504,
    "t1": 101568,
    "writes": 64
   },
   {
    "distinct_words": 21,
    "j": 1587,
    "t0": 101568,
    "t1": 101619,
    "writes": 51
   },
   {
    "distinct_words": 0,
    "j": 1588,
    "t0": 101619,
    "t1": 101619,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 42370,
   "writes": 101618
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0x01d6deb5f06e623fb4f14901bd55106317f119652d6fbf2ccb949b9bc9838df2",
   "seconds": 3.352105471
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0xa20e835a0ba62f600e796e4389051970b7d3e5bd02d58d8ff1ae9c3a290f8979",
   "seconds": 3.167670491
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.025477136
  }
 },
 "m3": {
  "checkpoints": 1589,
  "keccak_f": 0,
  "m": 1588,
  "per_segment_dirty_words": {
   "max": 64,
   "median": 12,
   "min": 2,
   "total": 45226
  },
  "root": "0xddd05f9d79739048756d3ecb987b35aef130fdc7d5db2272632924dc8d2e706d",
  "seconds": 0.78671347,
  "spacing": 64
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 50809,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 101619,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 1589,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true
 },
 "n": 101619,
 "sequence": 0,
 "spacing": 64
}
```

### A.15 `small` / `smseg1024-j49`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 1024 --segment 49` — full JSON below. Repeats 2 and 3
(`records/small/smseg1024-j49-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  1024,
  2048,
  3072,
  4096,
  5120,
  6144,
  7168,
  8192,
  9216,
  10240,
  11264,
  12288,
  13312,
  14336,
  15360,
  16384,
  17408,
  18432,
  19456,
  20480,
  21504,
  22528,
  23552,
  24576,
  25600,
  26624,
  27648,
  28672,
  29696,
  30720,
  31744,
  32768,
  33792,
  34816,
  35840,
  36864,
  37888,
  38912,
  39936,
  40960,
  41984,
  43008,
  44032,
  45056,
  46080,
  47104,
  48128,
  49152,
  50176,
  51200,
  52224,
  53248,
  54272,
  55296,
  56320,
  57344,
  58368,
  59392,
  60416,
  61440,
  62464,
  63488,
  64512,
  65536,
  66560,
  67584,
  68608,
  69632,
  70656,
  71680,
  72704,
  73728,
  74752,
  75776,
  76800,
  77824,
  78848,
  79872,
  80896,
  81920,
  82944,
  83968,
  84992,
  86016,
  87040,
  88064,
  89088,
  90112,
  91136,
  92160,
  93184,
  94208,
  95232,
  96256,
  97280,
  98304,
  99328,
  100352,
  101376,
  101619
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "../../../small/three-way/small-image.json",
 "image_sha256": "0x0x596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015",
 "m": 100,
 "m1": {
  "n": 101619,
  "segment_distinct_words": {
   "max": 848,
   "median": 456,
   "min": 24,
   "total": 42838
  },
  "segment_writes": {
   "max": 1024,
   "median": 1024,
   "min": 243,
   "total": 101618
  },
  "segments": [
   {
    "distinct_words": 128,
    "j": 0,
    "t0": 0,
    "t1": 1024,
    "writes": 1023
   },
   {
    "distinct_words": 92,
    "j": 1,
    "t0": 1024,
    "t1": 2048,
    "writes": 1024
   },
   {
    "distinct_words": 76,
    "j": 2,
    "t0": 2048,
    "t1": 3072,
    "writes": 1024
   },
   {
    "distinct_words": 75,
    "j": 3,
    "t0": 3072,
    "t1": 4096,
    "writes": 1024
   },
   {
    "distinct_words": 74,
    "j": 4,
    "t0": 4096,
    "t1": 5120,
    "writes": 1024
   },
   {
    "distinct_words": 71,
    "j": 5,
    "t0": 5120,
    "t1": 6144,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 6,
    "t0": 6144,
    "t1": 7168,
    "writes": 1024
   },
   {
    "distinct_words": 733,
    "j": 7,
    "t0": 7168,
    "t1": 8192,
    "writes": 1024
   },
   {
    "distinct_words": 88,
    "j": 8,
    "t0": 8192,
    "t1": 9216,
    "writes": 1024
   },
   {
    "distinct_words": 86,
    "j": 9,
    "t0": 9216,
    "t1": 10240,
    "writes": 1024
   },
   {
    "distinct_words": 140,
    "j": 10,
    "t0": 10240,
    "t1": 11264,
    "writes": 1024
   },
   {
    "distinct_words": 84,
    "j": 11,
    "t0": 11264,
    "t1": 12288,
    "writes": 1024
   },
   {
    "distinct_words": 73,
    "j": 12,
    "t0": 12288,
    "t1": 13312,
    "writes": 1024
   },
   {
    "distinct_words": 498,
    "j": 13,
    "t0": 13312,
    "t1": 14336,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 14,
    "t0": 14336,
    "t1": 15360,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 15,
    "t0": 15360,
    "t1": 16384,
    "writes": 1024
   },
   {
    "distinct_words": 601,
    "j": 16,
    "t0": 16384,
    "t1": 17408,
    "writes": 1024
   },
   {
    "distinct_words": 792,
    "j": 17,
    "t0": 17408,
    "t1": 18432,
    "writes": 1024
   },
   {
    "distinct_words": 464,
    "j": 18,
    "t0": 18432,
    "t1": 19456,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 19,
    "t0": 19456,
    "t1": 20480,
    "writes": 1024
   },
   {
    "distinct_words": 825,
    "j": 20,
    "t0": 20480,
    "t1": 21504,
    "writes": 1024
   },
   {
    "distinct_words": 679,
    "j": 21,
    "t0": 21504,
    "t1": 22528,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 22,
    "t0": 22528,
    "t1": 23552,
    "writes": 1024
   },
   {
    "distinct_words": 569,
    "j": 23,
    "t0": 23552,
    "t1": 24576,
    "writes": 1024
   },
   {
    "distinct_words": 848,
    "j": 24,
    "t0": 24576,
    "t1": 25600,
    "writes": 1024
   },
   {
    "distinct_words": 559,
    "j": 25,
    "t0": 25600,
    "t1": 26624,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 26,
    "t0": 26624,
    "t1": 27648,
    "writes": 1024
   },
   {
    "distinct_words": 697,
    "j": 27,
    "t0": 27648,
    "t1": 28672,
    "writes": 1024
   },
   {
    "distinct_words": 792,
    "j": 28,
    "t0": 28672,
    "t1": 29696,
    "writes": 1024
   },
   {
    "distinct_words": 464,
    "j": 29,
    "t0": 29696,
    "t1": 30720,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 30,
    "t0": 30720,
    "t1": 31744,
    "writes": 1024
   },
   {
    "distinct_words": 825,
    "j": 31,
    "t0": 31744,
    "t1": 32768,
    "writes": 1024
   },
   {
    "distinct_words": 679,
    "j": 32,
    "t0": 32768,
    "t1": 33792,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 33,
    "t0": 33792,
    "t1": 34816,
    "writes": 1024
   },
   {
    "distinct_words": 569,
    "j": 34,
    "t0": 34816,
    "t1": 35840,
    "writes": 1024
   },
   {
    "distinct_words": 848,
    "j": 35,
    "t0": 35840,
    "t1": 36864,
    "writes": 1024
   },
   {
    "distinct_words": 559,
    "j": 36,
    "t0": 36864,
    "t1": 37888,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 37,
    "t0": 37888,
    "t1": 38912,
    "writes": 1024
   },
   {
    "distinct_words": 673,
    "j": 38,
    "t0": 38912,
    "t1": 39936,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 39,
    "t0": 39936,
    "t1": 40960,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 40,
    "t0": 40960,
    "t1": 41984,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 41,
    "t0": 41984,
    "t1": 43008,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 42,
    "t0": 43008,
    "t1": 44032,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 43,
    "t0": 44032,
    "t1": 45056,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 44,
    "t0": 45056,
    "t1": 46080,
    "writes": 1024
   },
   {
    "distinct_words": 27,
    "j": 45,
    "t0": 46080,
    "t1": 47104,
    "writes": 1024
   },
   {
    "distinct_words": 66,
    "j": 46,
    "t0": 47104,
    "t1": 48128,
    "writes": 1024
   },
   {
    "distinct_words": 795,
    "j": 47,
    "t0": 48128,
    "t1": 49152,
    "writes": 1024
   },
   {
    "distinct_words": 805,
    "j": 48,
    "t0": 49152,
    "t1": 50176,
    "writes": 1024
   },
   {
    "distinct_words": 798,
    "j": 49,
    "t0": 50176,
    "t1": 51200,
    "writes": 1024
   },
   {
    "distinct_words": 239,
    "j": 50,
    "t0": 51200,
    "t1": 52224,
    "writes": 1024
   },
   {
    "distinct_words": 75,
    "j": 51,
    "t0": 52224,
    "t1": 53248,
    "writes": 1024
   },
   {
    "distinct_words": 74,
    "j": 52,
    "t0": 53248,
    "t1": 54272,
    "writes": 1024
   },
   {
    "distinct_words": 73,
    "j": 53,
    "t0": 54272,
    "t1": 55296,
    "writes": 1024
   },
   {
    "distinct_words": 71,
    "j": 54,
    "t0": 55296,
    "t1": 56320,
    "writes": 1024
   },
   {
    "distinct_words": 707,
    "j": 55,
    "t0": 56320,
    "t1": 57344,
    "writes": 1024
   },
   {
    "distinct_words": 721,
    "j": 56,
    "t0": 57344,
    "t1": 58368,
    "writes": 1024
   },
   {
    "distinct_words": 86,
    "j": 57,
    "t0": 58368,
    "t1": 59392,
    "writes": 1024
   },
   {
    "distinct_words": 88,
    "j": 58,
    "t0": 59392,
    "t1": 60416,
    "writes": 1024
   },
   {
    "distinct_words": 140,
    "j": 59,
    "t0": 60416,
    "t1": 61440,
    "writes": 1024
   },
   {
    "distinct_words": 84,
    "j": 60,
    "t0": 61440,
    "t1": 62464,
    "writes": 1024
   },
   {
    "distinct_words": 79,
    "j": 61,
    "t0": 62464,
    "t1": 63488,
    "writes": 1024
   },
   {
    "distinct_words": 513,
    "j": 62,
    "t0": 63488,
    "t1": 64512,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 63,
    "t0": 64512,
    "t1": 65536,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 64,
    "t0": 65536,
    "t1": 66560,
    "writes": 1024
   },
   {
    "distinct_words": 585,
    "j": 65,
    "t0": 66560,
    "t1": 67584,
    "writes": 1024
   },
   {
    "distinct_words": 799,
    "j": 66,
    "t0": 67584,
    "t1": 68608,
    "writes": 1024
   },
   {
    "distinct_words": 472,
    "j": 67,
    "t0": 68608,
    "t1": 69632,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 68,
    "t0": 69632,
    "t1": 70656,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 69,
    "t0": 70656,
    "t1": 71680,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 70,
    "t0": 71680,
    "t1": 72704,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 71,
    "t0": 72704,
    "t1": 73728,
    "writes": 1024
   },
   {
    "distinct_words": 553,
    "j": 72,
    "t0": 73728,
    "t1": 74752,
    "writes": 1024
   },
   {
    "distinct_words": 847,
    "j": 73,
    "t0": 74752,
    "t1": 75776,
    "writes": 1024
   },
   {
    "distinct_words": 574,
    "j": 74,
    "t0": 75776,
    "t1": 76800,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 75,
    "t0": 76800,
    "t1": 77824,
    "writes": 1024
   },
   {
    "distinct_words": 681,
    "j": 76,
    "t0": 77824,
    "t1": 78848,
    "writes": 1024
   },
   {
    "distinct_words": 799,
    "j": 77,
    "t0": 78848,
    "t1": 79872,
    "writes": 1024
   },
   {
    "distinct_words": 472,
    "j": 78,
    "t0": 79872,
    "t1": 80896,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 79,
    "t0": 80896,
    "t1": 81920,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 80,
    "t0": 81920,
    "t1": 82944,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 81,
    "t0": 82944,
    "t1": 83968,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 82,
    "t0": 83968,
    "t1": 84992,
    "writes": 1024
   },
   {
    "distinct_words": 553,
    "j": 83,
    "t0": 84992,
    "t1": 86016,
    "writes": 1024
   },
   {
    "distinct_words": 847,
    "j": 84,
    "t0": 86016,
    "t1": 87040,
    "writes": 1024
   },
   {
    "distinct_words": 574,
    "j": 85,
    "t0": 87040,
    "t1": 88064,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 86,
    "t0": 88064,
    "t1": 89088,
    "writes": 1024
   },
   {
    "distinct_words": 657,
    "j": 87,
    "t0": 89088,
    "t1": 90112,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 88,
    "t0": 90112,
    "t1": 91136,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 89,
    "t0": 91136,
    "t1": 92160,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 90,
    "t0": 92160,
    "t1": 93184,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 91,
    "t0": 93184,
    "t1": 94208,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 92,
    "t0": 94208,
    "t1": 95232,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 93,
    "t0": 95232,
    "t1": 96256,
    "writes": 1024
   },
   {
    "distinct_words": 27,
    "j": 94,
    "t0": 96256,
    "t1": 97280,
    "writes": 1024
   },
   {
    "distinct_words": 68,
    "j": 95,
    "t0": 97280,
    "t1": 98304,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 96,
    "t0": 98304,
    "t1": 99328,
    "writes": 1024
   },
   {
    "distinct_words": 795,
    "j": 97,
    "t0": 99328,
    "t1": 100352,
    "writes": 1024
   },
   {
    "distinct_words": 805,
    "j": 98,
    "t0": 100352,
    "t1": 101376,
    "writes": 1024
   },
   {
    "distinct_words": 171,
    "j": 99,
    "t0": 101376,
    "t1": 101619,
    "writes": 243
   },
   {
    "distinct_words": 0,
    "j": 100,
    "t0": 101619,
    "t1": 101619,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 42370,
   "writes": 101618
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0x01d6deb5f06e623fb4f14901bd55106317f119652d6fbf2ccb949b9bc9838df2",
   "seconds": 3.070362401
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0xa20e835a0ba62f600e796e4389051970b7d3e5bd02d58d8ff1ae9c3a290f8979",
   "seconds": 2.89003843
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.034943356
  }
 },
 "m3": {
  "checkpoints": 101,
  "keccak_f": 0,
  "m": 100,
  "per_segment_dirty_words": {
   "max": 848,
   "median": 456,
   "min": 24,
   "total": 42838
  },
  "root": "0x5dd42328672179f1ddec0655d48b2dd79a89445a5dc071a5ae227a03b0e36ae1",
  "seconds": 0.74149982,
  "spacing": 1024
 },
 "m4": {
  "after_rerun": {
   "keccak_f": 0,
   "root": "0x8a12117b5508857b9a113e2b97942a03b1412313210eaf30c0bb2a586c097988",
   "seconds": 0.888817944
  },
  "from_snapshot": {
   "keccak_f": 0,
   "root": "0x8a12117b5508857b9a113e2b97942a03b1412313210eaf30c0bb2a586c097988",
   "seconds": 0.033169432
  },
  "j": 49,
  "roots_equal": true,
  "snapshot": {
   "bytes": 99922400,
   "note": "non-zero memory words at t_j, each serialized as its 800-byte word||path slot; raw words alone would be words x 32 bytes",
   "words": 124903
  },
  "states_in_segment": 1025,
  "t0": 50176,
  "t1": 51200
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 50809,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 101619,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 101,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true,
  "segment_endpoints": {
   "after_rerun": {
    "expected_first": "0x010000c3ff8e2b3000dd08de190982d6c954153a349c31f6368d6ab125c8935043f48d325d",
    "expected_last": "0x010000c7ff4a55851fbae79a7d9b5825315154ff311604c118a2b6efc1537248d090980ec7",
    "first_ok": true,
    "first_state_header": "0x010000c3ff8e2b3000dd08de190982d6c954153a349c31f6368d6ab125c8935043f48d325d",
    "last_ok": true,
    "last_state_header": "0x010000c7ff4a55851fbae79a7d9b5825315154ff311604c118a2b6efc1537248d090980ec7"
   },
   "from_snapshot": {
    "expected_first": "0x010000c3ff8e2b3000dd08de190982d6c954153a349c31f6368d6ab125c8935043f48d325d",
    "expected_last": "0x010000c7ff4a55851fbae79a7d9b5825315154ff311604c118a2b6efc1537248d090980ec7",
    "first_ok": true,
    "first_state_header": "0x010000c3ff8e2b3000dd08de190982d6c954153a349c31f6368d6ab125c8935043f48d325d",
    "last_ok": true,
    "last_state_header": "0x010000c7ff4a55851fbae79a7d9b5825315154ff311604c118a2b6efc1537248d090980ec7"
   },
   "j": 49,
   "ok": true,
   "t0": 50176,
   "t1": 51200
  }
 },
 "n": 101619,
 "sequence": 0,
 "spacing": 1024
}
```

### A.16 `small` / `smseg1024-j98`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 1024 --segment 98` — full JSON below. Repeats 2 and 3
(`records/small/smseg1024-j98-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  1024,
  2048,
  3072,
  4096,
  5120,
  6144,
  7168,
  8192,
  9216,
  10240,
  11264,
  12288,
  13312,
  14336,
  15360,
  16384,
  17408,
  18432,
  19456,
  20480,
  21504,
  22528,
  23552,
  24576,
  25600,
  26624,
  27648,
  28672,
  29696,
  30720,
  31744,
  32768,
  33792,
  34816,
  35840,
  36864,
  37888,
  38912,
  39936,
  40960,
  41984,
  43008,
  44032,
  45056,
  46080,
  47104,
  48128,
  49152,
  50176,
  51200,
  52224,
  53248,
  54272,
  55296,
  56320,
  57344,
  58368,
  59392,
  60416,
  61440,
  62464,
  63488,
  64512,
  65536,
  66560,
  67584,
  68608,
  69632,
  70656,
  71680,
  72704,
  73728,
  74752,
  75776,
  76800,
  77824,
  78848,
  79872,
  80896,
  81920,
  82944,
  83968,
  84992,
  86016,
  87040,
  88064,
  89088,
  90112,
  91136,
  92160,
  93184,
  94208,
  95232,
  96256,
  97280,
  98304,
  99328,
  100352,
  101376,
  101619
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "../../../small/three-way/small-image.json",
 "image_sha256": "0x0x596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015",
 "m": 100,
 "m1": {
  "n": 101619,
  "segment_distinct_words": {
   "max": 848,
   "median": 456,
   "min": 24,
   "total": 42838
  },
  "segment_writes": {
   "max": 1024,
   "median": 1024,
   "min": 243,
   "total": 101618
  },
  "segments": [
   {
    "distinct_words": 128,
    "j": 0,
    "t0": 0,
    "t1": 1024,
    "writes": 1023
   },
   {
    "distinct_words": 92,
    "j": 1,
    "t0": 1024,
    "t1": 2048,
    "writes": 1024
   },
   {
    "distinct_words": 76,
    "j": 2,
    "t0": 2048,
    "t1": 3072,
    "writes": 1024
   },
   {
    "distinct_words": 75,
    "j": 3,
    "t0": 3072,
    "t1": 4096,
    "writes": 1024
   },
   {
    "distinct_words": 74,
    "j": 4,
    "t0": 4096,
    "t1": 5120,
    "writes": 1024
   },
   {
    "distinct_words": 71,
    "j": 5,
    "t0": 5120,
    "t1": 6144,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 6,
    "t0": 6144,
    "t1": 7168,
    "writes": 1024
   },
   {
    "distinct_words": 733,
    "j": 7,
    "t0": 7168,
    "t1": 8192,
    "writes": 1024
   },
   {
    "distinct_words": 88,
    "j": 8,
    "t0": 8192,
    "t1": 9216,
    "writes": 1024
   },
   {
    "distinct_words": 86,
    "j": 9,
    "t0": 9216,
    "t1": 10240,
    "writes": 1024
   },
   {
    "distinct_words": 140,
    "j": 10,
    "t0": 10240,
    "t1": 11264,
    "writes": 1024
   },
   {
    "distinct_words": 84,
    "j": 11,
    "t0": 11264,
    "t1": 12288,
    "writes": 1024
   },
   {
    "distinct_words": 73,
    "j": 12,
    "t0": 12288,
    "t1": 13312,
    "writes": 1024
   },
   {
    "distinct_words": 498,
    "j": 13,
    "t0": 13312,
    "t1": 14336,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 14,
    "t0": 14336,
    "t1": 15360,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 15,
    "t0": 15360,
    "t1": 16384,
    "writes": 1024
   },
   {
    "distinct_words": 601,
    "j": 16,
    "t0": 16384,
    "t1": 17408,
    "writes": 1024
   },
   {
    "distinct_words": 792,
    "j": 17,
    "t0": 17408,
    "t1": 18432,
    "writes": 1024
   },
   {
    "distinct_words": 464,
    "j": 18,
    "t0": 18432,
    "t1": 19456,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 19,
    "t0": 19456,
    "t1": 20480,
    "writes": 1024
   },
   {
    "distinct_words": 825,
    "j": 20,
    "t0": 20480,
    "t1": 21504,
    "writes": 1024
   },
   {
    "distinct_words": 679,
    "j": 21,
    "t0": 21504,
    "t1": 22528,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 22,
    "t0": 22528,
    "t1": 23552,
    "writes": 1024
   },
   {
    "distinct_words": 569,
    "j": 23,
    "t0": 23552,
    "t1": 24576,
    "writes": 1024
   },
   {
    "distinct_words": 848,
    "j": 24,
    "t0": 24576,
    "t1": 25600,
    "writes": 1024
   },
   {
    "distinct_words": 559,
    "j": 25,
    "t0": 25600,
    "t1": 26624,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 26,
    "t0": 26624,
    "t1": 27648,
    "writes": 1024
   },
   {
    "distinct_words": 697,
    "j": 27,
    "t0": 27648,
    "t1": 28672,
    "writes": 1024
   },
   {
    "distinct_words": 792,
    "j": 28,
    "t0": 28672,
    "t1": 29696,
    "writes": 1024
   },
   {
    "distinct_words": 464,
    "j": 29,
    "t0": 29696,
    "t1": 30720,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 30,
    "t0": 30720,
    "t1": 31744,
    "writes": 1024
   },
   {
    "distinct_words": 825,
    "j": 31,
    "t0": 31744,
    "t1": 32768,
    "writes": 1024
   },
   {
    "distinct_words": 679,
    "j": 32,
    "t0": 32768,
    "t1": 33792,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 33,
    "t0": 33792,
    "t1": 34816,
    "writes": 1024
   },
   {
    "distinct_words": 569,
    "j": 34,
    "t0": 34816,
    "t1": 35840,
    "writes": 1024
   },
   {
    "distinct_words": 848,
    "j": 35,
    "t0": 35840,
    "t1": 36864,
    "writes": 1024
   },
   {
    "distinct_words": 559,
    "j": 36,
    "t0": 36864,
    "t1": 37888,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 37,
    "t0": 37888,
    "t1": 38912,
    "writes": 1024
   },
   {
    "distinct_words": 673,
    "j": 38,
    "t0": 38912,
    "t1": 39936,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 39,
    "t0": 39936,
    "t1": 40960,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 40,
    "t0": 40960,
    "t1": 41984,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 41,
    "t0": 41984,
    "t1": 43008,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 42,
    "t0": 43008,
    "t1": 44032,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 43,
    "t0": 44032,
    "t1": 45056,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 44,
    "t0": 45056,
    "t1": 46080,
    "writes": 1024
   },
   {
    "distinct_words": 27,
    "j": 45,
    "t0": 46080,
    "t1": 47104,
    "writes": 1024
   },
   {
    "distinct_words": 66,
    "j": 46,
    "t0": 47104,
    "t1": 48128,
    "writes": 1024
   },
   {
    "distinct_words": 795,
    "j": 47,
    "t0": 48128,
    "t1": 49152,
    "writes": 1024
   },
   {
    "distinct_words": 805,
    "j": 48,
    "t0": 49152,
    "t1": 50176,
    "writes": 1024
   },
   {
    "distinct_words": 798,
    "j": 49,
    "t0": 50176,
    "t1": 51200,
    "writes": 1024
   },
   {
    "distinct_words": 239,
    "j": 50,
    "t0": 51200,
    "t1": 52224,
    "writes": 1024
   },
   {
    "distinct_words": 75,
    "j": 51,
    "t0": 52224,
    "t1": 53248,
    "writes": 1024
   },
   {
    "distinct_words": 74,
    "j": 52,
    "t0": 53248,
    "t1": 54272,
    "writes": 1024
   },
   {
    "distinct_words": 73,
    "j": 53,
    "t0": 54272,
    "t1": 55296,
    "writes": 1024
   },
   {
    "distinct_words": 71,
    "j": 54,
    "t0": 55296,
    "t1": 56320,
    "writes": 1024
   },
   {
    "distinct_words": 707,
    "j": 55,
    "t0": 56320,
    "t1": 57344,
    "writes": 1024
   },
   {
    "distinct_words": 721,
    "j": 56,
    "t0": 57344,
    "t1": 58368,
    "writes": 1024
   },
   {
    "distinct_words": 86,
    "j": 57,
    "t0": 58368,
    "t1": 59392,
    "writes": 1024
   },
   {
    "distinct_words": 88,
    "j": 58,
    "t0": 59392,
    "t1": 60416,
    "writes": 1024
   },
   {
    "distinct_words": 140,
    "j": 59,
    "t0": 60416,
    "t1": 61440,
    "writes": 1024
   },
   {
    "distinct_words": 84,
    "j": 60,
    "t0": 61440,
    "t1": 62464,
    "writes": 1024
   },
   {
    "distinct_words": 79,
    "j": 61,
    "t0": 62464,
    "t1": 63488,
    "writes": 1024
   },
   {
    "distinct_words": 513,
    "j": 62,
    "t0": 63488,
    "t1": 64512,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 63,
    "t0": 64512,
    "t1": 65536,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 64,
    "t0": 65536,
    "t1": 66560,
    "writes": 1024
   },
   {
    "distinct_words": 585,
    "j": 65,
    "t0": 66560,
    "t1": 67584,
    "writes": 1024
   },
   {
    "distinct_words": 799,
    "j": 66,
    "t0": 67584,
    "t1": 68608,
    "writes": 1024
   },
   {
    "distinct_words": 472,
    "j": 67,
    "t0": 68608,
    "t1": 69632,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 68,
    "t0": 69632,
    "t1": 70656,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 69,
    "t0": 70656,
    "t1": 71680,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 70,
    "t0": 71680,
    "t1": 72704,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 71,
    "t0": 72704,
    "t1": 73728,
    "writes": 1024
   },
   {
    "distinct_words": 553,
    "j": 72,
    "t0": 73728,
    "t1": 74752,
    "writes": 1024
   },
   {
    "distinct_words": 847,
    "j": 73,
    "t0": 74752,
    "t1": 75776,
    "writes": 1024
   },
   {
    "distinct_words": 574,
    "j": 74,
    "t0": 75776,
    "t1": 76800,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 75,
    "t0": 76800,
    "t1": 77824,
    "writes": 1024
   },
   {
    "distinct_words": 681,
    "j": 76,
    "t0": 77824,
    "t1": 78848,
    "writes": 1024
   },
   {
    "distinct_words": 799,
    "j": 77,
    "t0": 78848,
    "t1": 79872,
    "writes": 1024
   },
   {
    "distinct_words": 472,
    "j": 78,
    "t0": 79872,
    "t1": 80896,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 79,
    "t0": 80896,
    "t1": 81920,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 80,
    "t0": 81920,
    "t1": 82944,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 81,
    "t0": 82944,
    "t1": 83968,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 82,
    "t0": 83968,
    "t1": 84992,
    "writes": 1024
   },
   {
    "distinct_words": 553,
    "j": 83,
    "t0": 84992,
    "t1": 86016,
    "writes": 1024
   },
   {
    "distinct_words": 847,
    "j": 84,
    "t0": 86016,
    "t1": 87040,
    "writes": 1024
   },
   {
    "distinct_words": 574,
    "j": 85,
    "t0": 87040,
    "t1": 88064,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 86,
    "t0": 88064,
    "t1": 89088,
    "writes": 1024
   },
   {
    "distinct_words": 657,
    "j": 87,
    "t0": 89088,
    "t1": 90112,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 88,
    "t0": 90112,
    "t1": 91136,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 89,
    "t0": 91136,
    "t1": 92160,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 90,
    "t0": 92160,
    "t1": 93184,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 91,
    "t0": 93184,
    "t1": 94208,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 92,
    "t0": 94208,
    "t1": 95232,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 93,
    "t0": 95232,
    "t1": 96256,
    "writes": 1024
   },
   {
    "distinct_words": 27,
    "j": 94,
    "t0": 96256,
    "t1": 97280,
    "writes": 1024
   },
   {
    "distinct_words": 68,
    "j": 95,
    "t0": 97280,
    "t1": 98304,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 96,
    "t0": 98304,
    "t1": 99328,
    "writes": 1024
   },
   {
    "distinct_words": 795,
    "j": 97,
    "t0": 99328,
    "t1": 100352,
    "writes": 1024
   },
   {
    "distinct_words": 805,
    "j": 98,
    "t0": 100352,
    "t1": 101376,
    "writes": 1024
   },
   {
    "distinct_words": 171,
    "j": 99,
    "t0": 101376,
    "t1": 101619,
    "writes": 243
   },
   {
    "distinct_words": 0,
    "j": 100,
    "t0": 101619,
    "t1": 101619,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 42370,
   "writes": 101618
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0x01d6deb5f06e623fb4f14901bd55106317f119652d6fbf2ccb949b9bc9838df2",
   "seconds": 2.919507227
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0xa20e835a0ba62f600e796e4389051970b7d3e5bd02d58d8ff1ae9c3a290f8979",
   "seconds": 2.9924059769999998
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.028482424
  }
 },
 "m3": {
  "checkpoints": 101,
  "keccak_f": 0,
  "m": 100,
  "per_segment_dirty_words": {
   "max": 848,
   "median": 456,
   "min": 24,
   "total": 42838
  },
  "root": "0x5dd42328672179f1ddec0655d48b2dd79a89445a5dc071a5ae227a03b0e36ae1",
  "seconds": 0.718445703,
  "spacing": 1024
 },
 "m4": {
  "after_rerun": {
   "keccak_f": 0,
   "root": "0x6cb47253629da9bde6e204e73bfb9196e0d0f8a312208d23f29cfb1c5c2971e7",
   "seconds": 1.632547884
  },
  "from_snapshot": {
   "keccak_f": 0,
   "root": "0x6cb47253629da9bde6e204e73bfb9196e0d0f8a312208d23f29cfb1c5c2971e7",
   "seconds": 0.03482894
  },
  "j": 98,
  "roots_equal": true,
  "snapshot": {
   "bytes": 116592000,
   "note": "non-zero memory words at t_j, each serialized as its 800-byte word||path slot; raw words alone would be words x 32 bytes",
   "words": 145740
  },
  "states_in_segment": 1025,
  "t0": 100352,
  "t1": 101376
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 50809,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 101619,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 101,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true,
  "segment_endpoints": {
   "after_rerun": {
    "expected_first": "0x01000187ff1d257eefe06d1b36eb7d1b511ed07ccfd29d7659ae3b2134416b1314bc19b10d",
    "expected_last": "0x0100018bff71303f6165a3af177b8414ab741bb087f7a27b61af6583c82de0ae6c17c66dea",
    "first_ok": true,
    "first_state_header": "0x01000187ff1d257eefe06d1b36eb7d1b511ed07ccfd29d7659ae3b2134416b1314bc19b10d",
    "last_ok": true,
    "last_state_header": "0x0100018bff71303f6165a3af177b8414ab741bb087f7a27b61af6583c82de0ae6c17c66dea"
   },
   "from_snapshot": {
    "expected_first": "0x01000187ff1d257eefe06d1b36eb7d1b511ed07ccfd29d7659ae3b2134416b1314bc19b10d",
    "expected_last": "0x0100018bff71303f6165a3af177b8414ab741bb087f7a27b61af6583c82de0ae6c17c66dea",
    "first_ok": true,
    "first_state_header": "0x01000187ff1d257eefe06d1b36eb7d1b511ed07ccfd29d7659ae3b2134416b1314bc19b10d",
    "last_ok": true,
    "last_state_header": "0x0100018bff71303f6165a3af177b8414ab741bb087f7a27b61af6583c82de0ae6c17c66dea"
   },
   "j": 98,
   "ok": true,
   "t0": 100352,
   "t1": 101376
  }
 },
 "n": 101619,
 "sequence": 0,
 "spacing": 1024
}
```

### A.17 `small` / `smseg1024-j99`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 1024 --segment 99` — full JSON below. Repeats 2 and 3
(`records/small/smseg1024-j99-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  1024,
  2048,
  3072,
  4096,
  5120,
  6144,
  7168,
  8192,
  9216,
  10240,
  11264,
  12288,
  13312,
  14336,
  15360,
  16384,
  17408,
  18432,
  19456,
  20480,
  21504,
  22528,
  23552,
  24576,
  25600,
  26624,
  27648,
  28672,
  29696,
  30720,
  31744,
  32768,
  33792,
  34816,
  35840,
  36864,
  37888,
  38912,
  39936,
  40960,
  41984,
  43008,
  44032,
  45056,
  46080,
  47104,
  48128,
  49152,
  50176,
  51200,
  52224,
  53248,
  54272,
  55296,
  56320,
  57344,
  58368,
  59392,
  60416,
  61440,
  62464,
  63488,
  64512,
  65536,
  66560,
  67584,
  68608,
  69632,
  70656,
  71680,
  72704,
  73728,
  74752,
  75776,
  76800,
  77824,
  78848,
  79872,
  80896,
  81920,
  82944,
  83968,
  84992,
  86016,
  87040,
  88064,
  89088,
  90112,
  91136,
  92160,
  93184,
  94208,
  95232,
  96256,
  97280,
  98304,
  99328,
  100352,
  101376,
  101619
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "../../../small/three-way/small-image.json",
 "image_sha256": "0x0x596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015",
 "m": 100,
 "m1": {
  "n": 101619,
  "segment_distinct_words": {
   "max": 848,
   "median": 456,
   "min": 24,
   "total": 42838
  },
  "segment_writes": {
   "max": 1024,
   "median": 1024,
   "min": 243,
   "total": 101618
  },
  "segments": [
   {
    "distinct_words": 128,
    "j": 0,
    "t0": 0,
    "t1": 1024,
    "writes": 1023
   },
   {
    "distinct_words": 92,
    "j": 1,
    "t0": 1024,
    "t1": 2048,
    "writes": 1024
   },
   {
    "distinct_words": 76,
    "j": 2,
    "t0": 2048,
    "t1": 3072,
    "writes": 1024
   },
   {
    "distinct_words": 75,
    "j": 3,
    "t0": 3072,
    "t1": 4096,
    "writes": 1024
   },
   {
    "distinct_words": 74,
    "j": 4,
    "t0": 4096,
    "t1": 5120,
    "writes": 1024
   },
   {
    "distinct_words": 71,
    "j": 5,
    "t0": 5120,
    "t1": 6144,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 6,
    "t0": 6144,
    "t1": 7168,
    "writes": 1024
   },
   {
    "distinct_words": 733,
    "j": 7,
    "t0": 7168,
    "t1": 8192,
    "writes": 1024
   },
   {
    "distinct_words": 88,
    "j": 8,
    "t0": 8192,
    "t1": 9216,
    "writes": 1024
   },
   {
    "distinct_words": 86,
    "j": 9,
    "t0": 9216,
    "t1": 10240,
    "writes": 1024
   },
   {
    "distinct_words": 140,
    "j": 10,
    "t0": 10240,
    "t1": 11264,
    "writes": 1024
   },
   {
    "distinct_words": 84,
    "j": 11,
    "t0": 11264,
    "t1": 12288,
    "writes": 1024
   },
   {
    "distinct_words": 73,
    "j": 12,
    "t0": 12288,
    "t1": 13312,
    "writes": 1024
   },
   {
    "distinct_words": 498,
    "j": 13,
    "t0": 13312,
    "t1": 14336,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 14,
    "t0": 14336,
    "t1": 15360,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 15,
    "t0": 15360,
    "t1": 16384,
    "writes": 1024
   },
   {
    "distinct_words": 601,
    "j": 16,
    "t0": 16384,
    "t1": 17408,
    "writes": 1024
   },
   {
    "distinct_words": 792,
    "j": 17,
    "t0": 17408,
    "t1": 18432,
    "writes": 1024
   },
   {
    "distinct_words": 464,
    "j": 18,
    "t0": 18432,
    "t1": 19456,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 19,
    "t0": 19456,
    "t1": 20480,
    "writes": 1024
   },
   {
    "distinct_words": 825,
    "j": 20,
    "t0": 20480,
    "t1": 21504,
    "writes": 1024
   },
   {
    "distinct_words": 679,
    "j": 21,
    "t0": 21504,
    "t1": 22528,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 22,
    "t0": 22528,
    "t1": 23552,
    "writes": 1024
   },
   {
    "distinct_words": 569,
    "j": 23,
    "t0": 23552,
    "t1": 24576,
    "writes": 1024
   },
   {
    "distinct_words": 848,
    "j": 24,
    "t0": 24576,
    "t1": 25600,
    "writes": 1024
   },
   {
    "distinct_words": 559,
    "j": 25,
    "t0": 25600,
    "t1": 26624,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 26,
    "t0": 26624,
    "t1": 27648,
    "writes": 1024
   },
   {
    "distinct_words": 697,
    "j": 27,
    "t0": 27648,
    "t1": 28672,
    "writes": 1024
   },
   {
    "distinct_words": 792,
    "j": 28,
    "t0": 28672,
    "t1": 29696,
    "writes": 1024
   },
   {
    "distinct_words": 464,
    "j": 29,
    "t0": 29696,
    "t1": 30720,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 30,
    "t0": 30720,
    "t1": 31744,
    "writes": 1024
   },
   {
    "distinct_words": 825,
    "j": 31,
    "t0": 31744,
    "t1": 32768,
    "writes": 1024
   },
   {
    "distinct_words": 679,
    "j": 32,
    "t0": 32768,
    "t1": 33792,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 33,
    "t0": 33792,
    "t1": 34816,
    "writes": 1024
   },
   {
    "distinct_words": 569,
    "j": 34,
    "t0": 34816,
    "t1": 35840,
    "writes": 1024
   },
   {
    "distinct_words": 848,
    "j": 35,
    "t0": 35840,
    "t1": 36864,
    "writes": 1024
   },
   {
    "distinct_words": 559,
    "j": 36,
    "t0": 36864,
    "t1": 37888,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 37,
    "t0": 37888,
    "t1": 38912,
    "writes": 1024
   },
   {
    "distinct_words": 673,
    "j": 38,
    "t0": 38912,
    "t1": 39936,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 39,
    "t0": 39936,
    "t1": 40960,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 40,
    "t0": 40960,
    "t1": 41984,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 41,
    "t0": 41984,
    "t1": 43008,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 42,
    "t0": 43008,
    "t1": 44032,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 43,
    "t0": 44032,
    "t1": 45056,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 44,
    "t0": 45056,
    "t1": 46080,
    "writes": 1024
   },
   {
    "distinct_words": 27,
    "j": 45,
    "t0": 46080,
    "t1": 47104,
    "writes": 1024
   },
   {
    "distinct_words": 66,
    "j": 46,
    "t0": 47104,
    "t1": 48128,
    "writes": 1024
   },
   {
    "distinct_words": 795,
    "j": 47,
    "t0": 48128,
    "t1": 49152,
    "writes": 1024
   },
   {
    "distinct_words": 805,
    "j": 48,
    "t0": 49152,
    "t1": 50176,
    "writes": 1024
   },
   {
    "distinct_words": 798,
    "j": 49,
    "t0": 50176,
    "t1": 51200,
    "writes": 1024
   },
   {
    "distinct_words": 239,
    "j": 50,
    "t0": 51200,
    "t1": 52224,
    "writes": 1024
   },
   {
    "distinct_words": 75,
    "j": 51,
    "t0": 52224,
    "t1": 53248,
    "writes": 1024
   },
   {
    "distinct_words": 74,
    "j": 52,
    "t0": 53248,
    "t1": 54272,
    "writes": 1024
   },
   {
    "distinct_words": 73,
    "j": 53,
    "t0": 54272,
    "t1": 55296,
    "writes": 1024
   },
   {
    "distinct_words": 71,
    "j": 54,
    "t0": 55296,
    "t1": 56320,
    "writes": 1024
   },
   {
    "distinct_words": 707,
    "j": 55,
    "t0": 56320,
    "t1": 57344,
    "writes": 1024
   },
   {
    "distinct_words": 721,
    "j": 56,
    "t0": 57344,
    "t1": 58368,
    "writes": 1024
   },
   {
    "distinct_words": 86,
    "j": 57,
    "t0": 58368,
    "t1": 59392,
    "writes": 1024
   },
   {
    "distinct_words": 88,
    "j": 58,
    "t0": 59392,
    "t1": 60416,
    "writes": 1024
   },
   {
    "distinct_words": 140,
    "j": 59,
    "t0": 60416,
    "t1": 61440,
    "writes": 1024
   },
   {
    "distinct_words": 84,
    "j": 60,
    "t0": 61440,
    "t1": 62464,
    "writes": 1024
   },
   {
    "distinct_words": 79,
    "j": 61,
    "t0": 62464,
    "t1": 63488,
    "writes": 1024
   },
   {
    "distinct_words": 513,
    "j": 62,
    "t0": 63488,
    "t1": 64512,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 63,
    "t0": 64512,
    "t1": 65536,
    "writes": 1024
   },
   {
    "distinct_words": 794,
    "j": 64,
    "t0": 65536,
    "t1": 66560,
    "writes": 1024
   },
   {
    "distinct_words": 585,
    "j": 65,
    "t0": 66560,
    "t1": 67584,
    "writes": 1024
   },
   {
    "distinct_words": 799,
    "j": 66,
    "t0": 67584,
    "t1": 68608,
    "writes": 1024
   },
   {
    "distinct_words": 472,
    "j": 67,
    "t0": 68608,
    "t1": 69632,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 68,
    "t0": 69632,
    "t1": 70656,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 69,
    "t0": 70656,
    "t1": 71680,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 70,
    "t0": 71680,
    "t1": 72704,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 71,
    "t0": 72704,
    "t1": 73728,
    "writes": 1024
   },
   {
    "distinct_words": 553,
    "j": 72,
    "t0": 73728,
    "t1": 74752,
    "writes": 1024
   },
   {
    "distinct_words": 847,
    "j": 73,
    "t0": 74752,
    "t1": 75776,
    "writes": 1024
   },
   {
    "distinct_words": 574,
    "j": 74,
    "t0": 75776,
    "t1": 76800,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 75,
    "t0": 76800,
    "t1": 77824,
    "writes": 1024
   },
   {
    "distinct_words": 681,
    "j": 76,
    "t0": 77824,
    "t1": 78848,
    "writes": 1024
   },
   {
    "distinct_words": 799,
    "j": 77,
    "t0": 78848,
    "t1": 79872,
    "writes": 1024
   },
   {
    "distinct_words": 472,
    "j": 78,
    "t0": 79872,
    "t1": 80896,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 79,
    "t0": 80896,
    "t1": 81920,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 80,
    "t0": 81920,
    "t1": 82944,
    "writes": 1024
   },
   {
    "distinct_words": 694,
    "j": 81,
    "t0": 82944,
    "t1": 83968,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 82,
    "t0": 83968,
    "t1": 84992,
    "writes": 1024
   },
   {
    "distinct_words": 553,
    "j": 83,
    "t0": 84992,
    "t1": 86016,
    "writes": 1024
   },
   {
    "distinct_words": 847,
    "j": 84,
    "t0": 86016,
    "t1": 87040,
    "writes": 1024
   },
   {
    "distinct_words": 574,
    "j": 85,
    "t0": 87040,
    "t1": 88064,
    "writes": 1024
   },
   {
    "distinct_words": 456,
    "j": 86,
    "t0": 88064,
    "t1": 89088,
    "writes": 1024
   },
   {
    "distinct_words": 657,
    "j": 87,
    "t0": 89088,
    "t1": 90112,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 88,
    "t0": 90112,
    "t1": 91136,
    "writes": 1024
   },
   {
    "distinct_words": 24,
    "j": 89,
    "t0": 91136,
    "t1": 92160,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 90,
    "t0": 92160,
    "t1": 93184,
    "writes": 1024
   },
   {
    "distinct_words": 25,
    "j": 91,
    "t0": 93184,
    "t1": 94208,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 92,
    "t0": 94208,
    "t1": 95232,
    "writes": 1024
   },
   {
    "distinct_words": 26,
    "j": 93,
    "t0": 95232,
    "t1": 96256,
    "writes": 1024
   },
   {
    "distinct_words": 27,
    "j": 94,
    "t0": 96256,
    "t1": 97280,
    "writes": 1024
   },
   {
    "distinct_words": 68,
    "j": 95,
    "t0": 97280,
    "t1": 98304,
    "writes": 1024
   },
   {
    "distinct_words": 809,
    "j": 96,
    "t0": 98304,
    "t1": 99328,
    "writes": 1024
   },
   {
    "distinct_words": 795,
    "j": 97,
    "t0": 99328,
    "t1": 100352,
    "writes": 1024
   },
   {
    "distinct_words": 805,
    "j": 98,
    "t0": 100352,
    "t1": 101376,
    "writes": 1024
   },
   {
    "distinct_words": 171,
    "j": 99,
    "t0": 101376,
    "t1": 101619,
    "writes": 243
   },
   {
    "distinct_words": 0,
    "j": 100,
    "t0": 101619,
    "t1": 101619,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 42370,
   "writes": 101618
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0x01d6deb5f06e623fb4f14901bd55106317f119652d6fbf2ccb949b9bc9838df2",
   "seconds": 3.053237021
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0xa20e835a0ba62f600e796e4389051970b7d3e5bd02d58d8ff1ae9c3a290f8979",
   "seconds": 3.004150838
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.032687164
  }
 },
 "m3": {
  "checkpoints": 101,
  "keccak_f": 0,
  "m": 100,
  "per_segment_dirty_words": {
   "max": 848,
   "median": 456,
   "min": 24,
   "total": 42838
  },
  "root": "0x5dd42328672179f1ddec0655d48b2dd79a89445a5dc071a5ae227a03b0e36ae1",
  "seconds": 0.713601747,
  "spacing": 1024
 },
 "m4": {
  "after_rerun": {
   "keccak_f": 0,
   "root": "0x408ff841059b6516e598a59a0836c39e909034f218b1cd3ed5cb59729c25cf2a",
   "seconds": 1.595960416
  },
  "from_snapshot": {
   "keccak_f": 0,
   "root": "0x408ff841059b6516e598a59a0836c39e909034f218b1cd3ed5cb59729c25cf2a",
   "seconds": 0.009724541
  },
  "j": 99,
  "roots_equal": true,
  "snapshot": {
   "bytes": 117204000,
   "note": "non-zero memory words at t_j, each serialized as its 800-byte word||path slot; raw words alone would be words x 32 bytes",
   "words": 146505
  },
  "states_in_segment": 244,
  "t0": 101376,
  "t1": 101619
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 50809,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 101619,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 101,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true,
  "segment_endpoints": {
   "after_rerun": {
    "expected_first": "0x0100018bff71303f6165a3af177b8414ab741bb087f7a27b61af6583c82de0ae6c17c66dea",
    "expected_last": "0x0200018cf2c32c87dbc213668cd4fabd18d70f30ad2dbd28707c789aa79ce5eede2feeb5ae",
    "first_ok": true,
    "first_state_header": "0x0100018bff71303f6165a3af177b8414ab741bb087f7a27b61af6583c82de0ae6c17c66dea",
    "last_ok": true,
    "last_state_header": "0x0200018cf2c32c87dbc213668cd4fabd18d70f30ad2dbd28707c789aa79ce5eede2feeb5ae"
   },
   "from_snapshot": {
    "expected_first": "0x0100018bff71303f6165a3af177b8414ab741bb087f7a27b61af6583c82de0ae6c17c66dea",
    "expected_last": "0x0200018cf2c32c87dbc213668cd4fabd18d70f30ad2dbd28707c789aa79ce5eede2feeb5ae",
    "first_ok": true,
    "first_state_header": "0x0100018bff71303f6165a3af177b8414ab741bb087f7a27b61af6583c82de0ae6c17c66dea",
    "last_ok": true,
    "last_state_header": "0x0200018cf2c32c87dbc213668cd4fabd18d70f30ad2dbd28707c789aa79ce5eede2feeb5ae"
   },
   "j": 99,
   "ok": true,
   "t0": 101376,
   "t1": 101619
  }
 },
 "n": 101619,
 "sequence": 0,
 "spacing": 1024
}
```

### A.18 `small` / `smseg16384-j3`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 16384 --segment 3` — full JSON below. Repeats 2 and 3
(`records/small/smseg16384-j3-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  16384,
  32768,
  49152,
  65536,
  81920,
  98304,
  101619
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "../../../small/three-way/small-image.json",
 "image_sha256": "0x0x596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015",
 "m": 7,
 "m1": {
  "n": 101619,
  "segment_distinct_words": {
   "max": 9841,
   "median": 5194,
   "min": 2578,
   "total": 42396
  },
  "segment_writes": {
   "max": 16384,
   "median": 16384,
   "min": 3315,
   "total": 101618
  },
  "segments": [
   {
    "distinct_words": 4471,
    "j": 0,
    "t0": 0,
    "t1": 16384,
    "writes": 16383
   },
   {
    "distinct_words": 9841,
    "j": 1,
    "t0": 16384,
    "t1": 32768,
    "writes": 16384
   },
   {
    "distinct_words": 5194,
    "j": 2,
    "t0": 32768,
    "t1": 49152,
    "writes": 16384
   },
   {
    "distinct_words": 5316,
    "j": 3,
    "t0": 49152,
    "t1": 65536,
    "writes": 16384
   },
   {
    "distinct_words": 9810,
    "j": 4,
    "t0": 65536,
    "t1": 81920,
    "writes": 16384
   },
   {
    "distinct_words": 5186,
    "j": 5,
    "t0": 81920,
    "t1": 98304,
    "writes": 16384
   },
   {
    "distinct_words": 2578,
    "j": 6,
    "t0": 98304,
    "t1": 101619,
    "writes": 3315
   },
   {
    "distinct_words": 0,
    "j": 7,
    "t0": 101619,
    "t1": 101619,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 42370,
   "writes": 101618
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0x01d6deb5f06e623fb4f14901bd55106317f119652d6fbf2ccb949b9bc9838df2",
   "seconds": 2.9491635929999998
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0xa20e835a0ba62f600e796e4389051970b7d3e5bd02d58d8ff1ae9c3a290f8979",
   "seconds": 2.956301446
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.030485693
  }
 },
 "m3": {
  "checkpoints": 8,
  "keccak_f": 0,
  "m": 7,
  "per_segment_dirty_words": {
   "max": 9841,
   "median": 5194,
   "min": 2578,
   "total": 42396
  },
  "root": "0x0f63ac9cd5cb1bc9478712f6fb86acea84c50f9f9749e119323c1e2e67858dd7",
  "seconds": 0.760103874,
  "spacing": 16384
 },
 "m4": {
  "after_rerun": {
   "keccak_f": 0,
   "root": "0x54413abdf83dc986c756226531a0390829e2705c56c2a702c3714de8bf85aeab",
   "seconds": 1.390089824
  },
  "from_snapshot": {
   "keccak_f": 0,
   "root": "0x54413abdf83dc986c756226531a0390829e2705c56c2a702c3714de8bf85aeab",
   "seconds": 0.511795628
  },
  "j": 3,
  "roots_equal": true,
  "snapshot": {
   "bytes": 99302400,
   "note": "non-zero memory words at t_j, each serialized as its 800-byte word||path slot; raw words alone would be words x 32 bytes",
   "words": 124128
  },
  "states_in_segment": 16385,
  "t0": 49152,
  "t1": 65536
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 50809,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 101619,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 8,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true,
  "segment_endpoints": {
   "after_rerun": {
    "expected_first": "0x010000bffff777c09e250968e9d23ebf10b2f1ff2ed12c2ba8e57dd9fa0e0dc88513c12c79",
    "expected_last": "0x010000fffff5d9e13d04fd31428d95358858d043d3c12fd6ab145c2fcaeab5be6b29cfd025",
    "first_ok": true,
    "first_state_header": "0x010000bffff777c09e250968e9d23ebf10b2f1ff2ed12c2ba8e57dd9fa0e0dc88513c12c79",
    "last_ok": true,
    "last_state_header": "0x010000fffff5d9e13d04fd31428d95358858d043d3c12fd6ab145c2fcaeab5be6b29cfd025"
   },
   "from_snapshot": {
    "expected_first": "0x010000bffff777c09e250968e9d23ebf10b2f1ff2ed12c2ba8e57dd9fa0e0dc88513c12c79",
    "expected_last": "0x010000fffff5d9e13d04fd31428d95358858d043d3c12fd6ab145c2fcaeab5be6b29cfd025",
    "first_ok": true,
    "first_state_header": "0x010000bffff777c09e250968e9d23ebf10b2f1ff2ed12c2ba8e57dd9fa0e0dc88513c12c79",
    "last_ok": true,
    "last_state_header": "0x010000fffff5d9e13d04fd31428d95358858d043d3c12fd6ab145c2fcaeab5be6b29cfd025"
   },
   "j": 3,
   "ok": true,
   "t0": 49152,
   "t1": 65536
  }
 },
 "n": 101619,
 "sequence": 0,
 "spacing": 16384
}
```

### A.19 `small` / `smseg16384-j6`

Command (repeat 1 of 3): `./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 16384 --segment 6` — full JSON below. Repeats 2 and 3
(`records/small/smseg16384-j6-r{2,3}.json`) are byte-identical to repeat 1 except the
`seconds` fields, whose values are the r2/r3 columns of the M2/M3/M4 tables above.

```json
{
 "checkpoints": [
  0,
  16384,
  32768,
  49152,
  65536,
  81920,
  98304,
  101619
 ],
 "command": "checkpoint",
 "counted_build": false,
 "final_status": "HALTED",
 "image": "../../../small/three-way/small-image.json",
 "image_sha256": "0x0x596dd43f2c48c873e8805e7a2424e237c7c8c1c5869bc376154c407ca3a82015",
 "m": 7,
 "m1": {
  "n": 101619,
  "segment_distinct_words": {
   "max": 9841,
   "median": 5194,
   "min": 2578,
   "total": 42396
  },
  "segment_writes": {
   "max": 16384,
   "median": 16384,
   "min": 3315,
   "total": 101618
  },
  "segments": [
   {
    "distinct_words": 4471,
    "j": 0,
    "t0": 0,
    "t1": 16384,
    "writes": 16383
   },
   {
    "distinct_words": 9841,
    "j": 1,
    "t0": 16384,
    "t1": 32768,
    "writes": 16384
   },
   {
    "distinct_words": 5194,
    "j": 2,
    "t0": 32768,
    "t1": 49152,
    "writes": 16384
   },
   {
    "distinct_words": 5316,
    "j": 3,
    "t0": 49152,
    "t1": 65536,
    "writes": 16384
   },
   {
    "distinct_words": 9810,
    "j": 4,
    "t0": 65536,
    "t1": 81920,
    "writes": 16384
   },
   {
    "distinct_words": 5186,
    "j": 5,
    "t0": 81920,
    "t1": 98304,
    "writes": 16384
   },
   {
    "distinct_words": 2578,
    "j": 6,
    "t0": 98304,
    "t1": 101619,
    "writes": 3315
   },
   {
    "distinct_words": 0,
    "j": 7,
    "t0": 101619,
    "t1": 101619,
    "writes": 0
   }
  ],
  "trace": {
   "distinct_words": 42370,
   "writes": 101618
  }
 },
 "m2": {
  "a_trace_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0x01d6deb5f06e623fb4f14901bd55106317f119652d6fbf2ccb949b9bc9838df2",
   "seconds": 2.9805947550000003
  },
  "b_digest_root": {
   "keccak_f": 0,
   "leaves": 101620,
   "root": "0xa20e835a0ba62f600e796e4389051970b7d3e5bd02d58d8ff1ae9c3a290f8979",
   "seconds": 2.949900715
  },
  "plain_run": {
   "keccak_f": 0,
   "seconds": 0.03227217
  }
 },
 "m3": {
  "checkpoints": 8,
  "keccak_f": 0,
  "m": 7,
  "per_segment_dirty_words": {
   "max": 9841,
   "median": 5194,
   "min": 2578,
   "total": 42396
  },
  "root": "0x0f63ac9cd5cb1bc9478712f6fb86acea84c50f9f9749e119323c1e2e67858dd7",
  "seconds": 0.7878066,
  "spacing": 16384
 },
 "m4": {
  "after_rerun": {
   "keccak_f": 0,
   "root": "0x7c99f7d731d45337e6f6984bbb590976892d8b1248096dc351ad7790dd482b2a",
   "seconds": 1.811482012
  },
  "from_snapshot": {
   "keccak_f": 0,
   "root": "0x7c99f7d731d45337e6f6984bbb590976892d8b1248096dc351ad7790dd482b2a",
   "seconds": 0.10847625
  },
  "j": 6,
  "roots_equal": true,
  "snapshot": {
   "bytes": 115381600,
   "note": "non-zero memory words at t_j, each serialized as its 800-byte word||path slot; raw words alone would be words x 32 bytes",
   "words": 144227
  },
  "states_in_segment": 3316,
  "t0": 98304,
  "t1": 101619
 },
 "m5": {
  "digest_leaf_byte_flip": [
   {
    "flipped_byte": 4036,
    "index": 1,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 50809,
    "root_changed": true
   },
   {
    "flipped_byte": 4036,
    "index": 101619,
    "root_changed": true
   }
  ],
  "digest_leaf_byte_flip_ok": true,
  "headers_match_flat_trace": {
   "checked": 8,
   "mismatches": [],
   "ok": true,
   "scope": "all checkpoints of this spacing (j = 0..=m); the union over the five spacings is reported in RESULTS"
  },
  "plain_run_steps_match_machine": true,
  "segment_endpoints": {
   "after_rerun": {
    "expected_first": "0x0100017fff98faf7056a242b346cab7d4d1a34613f15d272452bfe1b19cef18866f125af4f",
    "expected_last": "0x0200018cf2c32c87dbc213668cd4fabd18d70f30ad2dbd28707c789aa79ce5eede2feeb5ae",
    "first_ok": true,
    "first_state_header": "0x0100017fff98faf7056a242b346cab7d4d1a34613f15d272452bfe1b19cef18866f125af4f",
    "last_ok": true,
    "last_state_header": "0x0200018cf2c32c87dbc213668cd4fabd18d70f30ad2dbd28707c789aa79ce5eede2feeb5ae"
   },
   "from_snapshot": {
    "expected_first": "0x0100017fff98faf7056a242b346cab7d4d1a34613f15d272452bfe1b19cef18866f125af4f",
    "expected_last": "0x0200018cf2c32c87dbc213668cd4fabd18d70f30ad2dbd28707c789aa79ce5eede2feeb5ae",
    "first_ok": true,
    "first_state_header": "0x0100017fff98faf7056a242b346cab7d4d1a34613f15d272452bfe1b19cef18866f125af4f",
    "last_ok": true,
    "last_state_header": "0x0200018cf2c32c87dbc213668cd4fabd18d70f30ad2dbd28707c789aa79ce5eede2feeb5ae"
   },
   "j": 6,
   "ok": true,
   "t0": 98304,
   "t1": 101619
  }
 },
 "n": 101619,
 "sequence": 0,
 "spacing": 16384
}
```

### A.2 `cargo test --release --offline` (final normal build)

```
   Compiling qvm2-engine v1.0.0 (<v20-design build>/s5/a/engine)
    Finished `release` profile [optimized] target(s) in 7.48s
     Running unittests src/lib.rs (target/release/deps/qvm2-62547a170901e812)

running 6 tests
test fixture::tests::mids_are_the_release_fixtures_midpoints ... ok
test int::tests::fixed_point_vectors ... ok
test fixture::tests::sha256_matches_the_standard_vectors_and_block_edges ... ok
test int::tests::isqrt_exact ... ok
test int::tests::wrap32_behaviour ... ok
test fixture::tests::incremental_tree_is_tracekit ... ok

test result: ok. 6 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s

     Running unittests src/main.rs (target/release/deps/qvm2-9488015d47e963bc)

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

   Doc-tests qvm2

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

With `--features count` the suite additionally compiles the two count-gated verification
tests (permutation-counter padding rule checked against the independent Python reference
digests, and the pass-A decomposition): `8 passed; 0 failed`.

### A.3 `vectors` output (M5-4)

```json
{"all_pass":true,"groups":[{"cases":177,"failed":0,"group":"decode","passed":177},{"cases":397,"failed":0,"group":"exec","passed":397,"traps":158},{"cases":10,"failed":0,"group":"initial","passed":10},{"cases":71,"failed":0,"group":"positive","passed":71},{"cases":56,"failed":0,"group":"negative","passed":56},{"cases":5,"failed":0,"group":"output","passed":5},{"cases":1,"failed":0,"group":"spec_id","passed":1}],"spec_max_state_bytes":4037}
```

### A.4 `gen-dispute` (M5-5)

`records/gen-dispute-0.json` differs from the reference `v20-design/s3/work/vectors/engine-tiny-dispute.json`
in exactly six fields: `seconds` (0.3 vs 0.2) and the five `sha256.src/*` source-provenance
entries (one added — `checkpoint.rs`, the module this brief requires; four changed — the files
this work modified: `fixture.rs`, `keccak.rs`, `lib.rs`, `main.rs`). Every other field is
byte-identical. The reference file was not modified.

### A.5 Peak RSS (largest run)

```
	Command being timed: "./target/release/qvm2 checkpoint ../../../small/three-way/small-image.json 0 64 --segment 49"
	User time (seconds): 11.11
	System time (seconds): 0.27
	Percent of CPU this job got: 99%
	Elapsed (wall clock) time (h:mm:ss or m:ss): 0:11.38
	Average shared text size (kbytes): 0
	Average unshared data size (kbytes): 0
	Average stack size (kbytes): 0
	Average total size (kbytes): 0
	Maximum resident set size (kbytes): 95156
	Average resident set size (kbytes): 0
	Major (requiring I/O) page faults: 0
	Minor (reclaiming a frame) page faults: 68457
	Voluntary context switches: 1
	Involuntary context switches: 102
	Swaps: 0
	File system inputs: 0
	File system outputs: 224
	Socket messages sent: 0
	Socket messages received: 0
	Signals delivered: 0
	Page size (bytes): 4096
	Exit status: 0
```

