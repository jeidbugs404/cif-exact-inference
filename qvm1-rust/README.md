# qvm1-rust: the QVM v1 reference machine in Rust

The machine of `../qvm/QVM-SPEC.md` (sections 1 to 8) as a Rust library, with the harness that runs every
published vector against it, and the seven input files the harness reads.

- `crate/src/lib.rs` sha256 `a0aa19c34a28d6c860add53d6ba57469a6a0e575584fb1e4b91628b4b0febbaa`, 27,017 bytes.
- `crate/tests/vectors.rs` sha256 `66e7c51681a150335cf07a256f039553e69466ce628c5e64b6e2e26c0315286f`, 15,037 bytes.
  The harness was written and sealed before any implementation existed; it was not edited afterwards.
- `crate/Cargo.toml` sha256 `d3e644dff4e6032b117816453b6afb1db4fa047a738668c756e7b1d19194716f`. The crate
  declares `rust-version = "1.83"` and has no dependencies.
- `inputs/` the seven vector files, byte-identical to the set sealed with the harness.
- `API.md` sha256 `a6e33781274feb48920ac94df19c18a77bb4ff2c40279879553432f07fc25bbf`, 5,490 bytes: the API the
  harness tests, function by function.

## Reproducing

```
cd crate && cargo test --offline
```

with Rust 1.83 or later. Ten tests run: Keccak-256 known answers, the zero-hash table, the arithmetic rows, the
decoding rows, the step pairs, the three run vectors (`run-digit`, `run-mlp`, `run-fault`), an empty image
faulting at its first step, and a junk-input sweep that must neither be accepted nor panic. Each run vector is
checked byte for byte against every published state, its `model_root` and `query_commitment`, its step count,
its status and its output commitment, and a changed model word must change `model_root`.

## Relation to the proof

The zero-knowledge guest of this edition compiles this library into its image, so the image id pins the
machine's code. The image id, the guest's journal for the digit vector, and the succinct and wrapped receipts
are recorded in `../VERIFICATION.md`, section r71. The 22 deliberately broken copies of this library, each a
one-line fault at a registered site, are recorded there too.
