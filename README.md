# CIF exact-inference

Runnable exact-inference half of the CIF “Act Now, Void Later” release: the QVM v1/v2 exact
integer machines, their Solidity settlement/dispute contracts, a Rust port, conformance vectors,
a formal model, and the paper.

## Security notice (written 2026-12-24)

Tier 4 (T4) of this release is pinned to RISC Zero 3.1.0: risc0-zkvm 3.1.0, risc0-groth16 3.0.6 and the
`RiscZeroGroth16Verifier` 3.1.0 (seal selector `0xe71e6620`) that `cif-receipt-lab` vendors under `t4/src/groth16/`.

On 2026-12-15 RISC Zero published three critical advisories on the same defects,
[GHSA-2hwm-f3w3-mqh4](https://github.com/risc0/risc0/security/advisories/GHSA-2hwm-f3w3-mqh4),
[GHSA-ch2h-hq7p-7w22](https://github.com/risc0/zirgen/security/advisories/GHSA-ch2h-hq7p-7w22) and
[GHSA-q269-jqj2-29mg](https://github.com/risc0/risc0-ethereum/security/advisories/GHSA-q269-jqj2-29mg): a prover can
forge a receipt for an arbitrary image id and journal, and every verifier of version 3.1.0 or earlier accepts it.
The advisories were public a week before we published this release on 2026-12-22. We missed them.

What follows:

- Do not deploy `T4Settlement` with the verifier vendored in `cif-receipt-lab`. It would pay for a forged seal.
- A seal that verifies under 3.1.0, ours included, does not show that the machine ran. The seal recorded under
  `t4/records/` is of a run we made ourselves. The tests show that the contract and the verifier work together, and
  nothing more.
- The fix is RISC Zero 3.2.0: new circuits, a new trusted setup, verifier selector `0x2f34b762`. Receipts must be made
  again. The next cut moves T4 to 3.2.0.
- Separately, the seal is checked on the BN254 curve, in 3.2.0 as in 3.1.0. On 2026-12-06 the Ethereum Foundation
  [warned](https://blog.ethereum.org/2026/12/06/bn254-security-warning) that BN254 "should now be treated as insecure,
  including against classical, non-quantum attackers". Until T4 has a verifier that does not rest on that curve, we
  treat its check on a chain as a demonstration: it must not secure anything of value.

The machines, the vectors, tiers 1 to 3 and the contracts outside `t4/` do not use the proof system. No contract of
this release is deployed on a public chain. The release `cif-r73` is immutable and stays as it is; this notice is a
later commit.

## What this is — and is not

- The QVM executes specified integer semantics. A valid execution is evidence about a computation,
  not proof that a model's output is true in the world.
- The companion `cif-receipt-lab` repository proves a **QVM run on a local EVM**. It is not a
  transformer proof, not an attestation appraisal, and not a production deployment. No verifier is
  deployed on a public chain.
- Consequences are bounded by the escrow/dispute design: execution ≠ truth, and the contracts
  bound what a valid or invalid execution can do.

## Verify

| Component | Command | Release-assembly result |
|---|---|---|
| QVM v1 Python | `cd qvm && python3 -B test_qvm.py` | 21 tests, `OK` |
| QVM v2 Python | `cd qvm2 && python3 -B test_qvm2.py` | 19 tests, `OK` |
| QVM v1 Rust | `cd qvm1-rust/crate && cargo test` | 10 passed, 0 failed |
| Solidity contracts | `cd contracts && forge test --offline` | 77 suites, 689 passed, 0 failed, 0 skipped |

Requirements: Python 3 (stdlib only for the tests), Rust 1.83+ for `qvm1-rust`, and Foundry with
solc 0.8.26 for `contracts` (pinned in `contracts/foundry.toml`). The tests run locally; the
contract tests use chainId 31337.

`qvm/train_optdigits.py` is the one optional numpy-dependent training helper; it is not needed to
run the tests.

## Claims and evidence

`CLAIMS.json` is the release subset of the paper's claim set: **157 claims** — ENFORCED 96,
TESTED 24, DESIGN 6, OPEN 23, ASSUMED 4, MEASURED 4. The two T4 claims (C-T4-02, C-T4-03) live in
`cif-receipt-lab`, where their `t4/` references resolve.

`EVIDENCE-MANIFEST.json` records every claim row (source, test, doc, receipt, demo): **761 rows,
0 unresolved**. Each row names a file, a literal token, and the released file's sha256/size.

One receipt (C-R23-01, `mutation/RECEIPT-indep-v22series.json`) had a host-specific build path
removed from its `tree` field. The claim keeps its original pinned sha256; the manifest records
both the pinned and released shas and verifies that only that field changed.

## Paper

`paper/cif-v22-paper-r69.md` and `paper/cif-v22-paper-r69.pdf` are the r73-built bytes (54 pages):

- md sha256 `8fd7afb9a054dbc9faef34a83b8cfdf6f963c03cb21ec5045d44174cd546c861` (271,130 B)
- pdf sha256 `aff3a01926aff7bb77255e89943fa6227f62f8c4e7b0c6a61ff242bef174f64f` (373,921 B)

## Layout

- `qvm/`, `qvm2/` — Python reference machines and vector generators.
- `qvm1-rust/` — Rust port and vector harness (`license = "MIT"`).
- `contracts/` — settlement/dispute contracts, tests, benchmarks and vendored libraries.
- `vectors/`, `conformance/`, `formal/` — conformance surface and formal model.
- `ref/` — byte-format reference used by the QVM tests.
- `SPEC.md`, `SPEC-RULES.md`, `VERIFICATION.md` — the specification and verification rules.
- `mutation/`, `tiny/`, `v20-evidence/`, `product/`, `research/` — claim-referenced evidence
  files only; the rest of those internal trees is not part of this release.

## Licences

Own code is MIT (`LICENSE`). Vendored libraries keep their own licences, reproduced in
`THIRD-PARTY-NOTICES.md`: forge-std, OpenZeppelin Contracts and Upgradeable, Chainlink EVM, and
the ERC-8004 subset. That file records an upstream ERC-8004 licence-declaration conflict rather
than hiding it. This repository contains no GPL-3.0 component; the GPL verifier boundary is in
`cif-receipt-lab`.

## Independent countersign

The counts above are from the release-assembly run on 2026-12-13, with separate independent
countersigns:

- an independent Python countersign covers the QVM v1 and QVM v2 Python reference machines,
  which are exact-integer reference implementations. In that run they pass QVM v1: 21 tests,
  `OK` and QVM v2: 19 tests, `OK`. The countersign covers these demo counts against the
  byte-identical Python input closure, sha256
  `727c0f217621e81e57ab4cededf507458a030a65f84c6e65973badf4544a08cf`;
- an independent Rust/Forge countersign covers the Rust and Solidity demo counts
  (10 passed, 0 failed; 77 suites, 689 passed, 0 failed, 0 skipped) for the exact successor
  staging.

These countersigns cover demo counts only. They are not scan or security clearances,
legal rulings, new executions, or authority for repository creation, publication or push.
