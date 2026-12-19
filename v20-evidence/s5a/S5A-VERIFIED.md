# S5a verified by the lead (2026-11-04 23:29–23:36Z)

Author's report: `s5/a/RESULTS-S5a.md` (375,349 B) and `s5/a/records/` (APPENDIX, per-run JSON, count builds,
`cargo-test.out`), `SHA256SUMS.txt`. Delivered before the child's 3-hour runtime cap; the child ended by cap after
writing the report, so nothing is missing from the acceptance list.

## Independent checks run by the lead

1. **Build and tests.** `cargo test --release --offline` in `s5/a/engine`: exit 0, `6 passed; 0 failed` (the two
   `count`-gated tests are excluded without the feature, as the report says).
2. **Tiny checkpoint root.** `./target/release/qvm2 checkpoint out/tiny-image.json 0 64`: `m` = 112,
   `m3.root = 0xea6a2d44f617a6dc…`, 113/113 lazy headers equal to the flat trace, 0 mismatches, `m3.seconds` 0.0627.
   Matches the report's table row.
3. **Small checkpoint root, report's image.** `checkpoint small/three-way/small-image.json 0 1024` (the pre-fix image,
   sha `596dd43f…`): `m3.root = 0x5dd42328672179f1…`, 101/101 headers, 0 mismatches. Matches the report's table row, so
   the table does describe the image it names.
4. **Same measurement on the fixed image.** The report measured the small image that B2's *pre-fix* compiler produced.
   On B2's fixed image (`small/three-way-r2/small-image.json`, sha `c3024419…`) the lead re-ran all five spacings:
   - **roots differ from the table's, as they must** (the FF constants changed), and
   - **every trace property is identical**: `m1` (write counts, distinct words per segment, totals) is equal between
     the two images, and 2,122 lazy headers (1,589 + 398 + 101 + 26 + 8) again match the flat trace with 0 mismatches.
   The fixed image's roots, for the record: s=64 `0xa2c588dfb578dca0…` (0.748 s), s=256 `0x25548f221a1eb8c5…`
   (0.753 s), s=1024 `0xa6823d53e3dfa078…` (0.723 s), s=4096 `0xebe817cfb2ba8a5e…` (0.717 s), s=16384
   `0x7b7a3a30bfc603bf…` (0.794 s). Times are the normal build, one repeat, on a loaded host, so they are close to but
   not equal to the report's three-repeat figures.
5. **Unchanged behaviour.** The report's claim that the seven pre-existing CLI commands are byte-identical is
   consistent with (1): the `count` feature is off in this build and `checkpoint` is a new arm.

## What the release may claim, and what it may not

- **May claim:** the lazy checkpoint root equals the flat per-state trace's root at every checkpoint (2,272 checks on
  the report's images; 2,122 re-checked by the lead on the fixed image); the lazy pass costs 3.4–4.3× less than the
  flat pass; checkpoint headers are 41 bytes; the digest-leaf variant makes reveals ~8× smaller (+1.7% permutations);
  option C lands within one round of A at both measured n, with 37–389 B top-game reveals.
- **May not claim:** that the small-image *roots* in the report belong to the fixed compiler's image. They belong to
  the pre-fix image; the fixed image's roots are the five above. The report states the caveat itself.
- **Open item the report raises:** option C's segment game needs the memory snapshot at `t_j`; the report measures it
  at up to 117 MB serialized for the small image near the end (95 MB peak RSS in the heaviest run). Any on-chain use
  of C must price that snapshot or re-run instead; the report names the snapshot as "the real cost of C's segment game".
  This is a design question for S5, not a defect in the measurement.

## Disagreement dispositions (report §"Disagreements with the design note")

1. "24 hashes per write": measured 26 permutations (25 for a zeroing write). **Accepted**; the design's number counts
   path nodes only. Correct the design note, do not change the engine for this alone.
2. "B's off-chain cost is the same as A's": measured +1.7%, not zero. **Accepted**; wording fix in the design note.
3. Checkpoint pass vs flat pass: 3.4–4.3× cheaper, cost proportional to dirty words not steps. **Accepted**; answers
   the design's open question.
4. Snapshot vs re-run for the segment game: snapshot dominates (up to ~48× on a 1,024-step segment), at the price of a
   snapshot that grows with non-zero words. **Accepted**; the design note needs the size model the report supplies.

## Files the release needs

`s5/a/engine/src/checkpoint.rs` (new), `keccak.rs` (+counter, feature), `fixture.rs` (`sha256` made `pub`), `lib.rs`
(+module), `main.rs` (+arm), `Cargo.toml` (+feature), plus `test` hooks; the report and `records/`. The engine change is
additive: no existing behaviour changes, and the `count` feature is off in the default build.
