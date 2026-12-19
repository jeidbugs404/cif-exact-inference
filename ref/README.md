# CIF v15 byte-format reference (Python, standard library only)

A second implementation of every byte format a non-Solidity integrator needs, written without reading the Solidity
digests' output: its own `keccak256` and `secp256k1` (pure Python, slow, not constant time: **fixtures only, never use it
to hold a key**).

| File | What it is |
| --- | --- |
| `cif15.py` | keccak256; secp256k1 sign (low-s, deterministic, v in {0,1}) and an EVM-exact `ecrecover`; static ABI words; the digests of `CifTypes.sol` (`publishers_digest`, `anchor_digest`, `receipt_digest`, `output_commitment`, `request_id`, the three leaf hashes); the reference Merkle builder and verifier; the 109-byte CRE report header and the signed digest |
| `gen_vectors.py` | writes `../vectors/vectors.json` deterministically (`--check` compares without writing) |
| `../contracts/test/Vectors.t.sol` | recomputes every vector with the Solidity libraries and requires byte equality |

```sh
python3 gen_vectors.py            # rewrite ../vectors/vectors.json
python3 gen_vectors.py --check    # exit 1 if the file differs from the generator output
cd ../contracts && forge test --offline --match-path test/Vectors.t.sol
```

## Errors found while writing it

The first draft of the Python had five errors, all in the Python (the contracts were right each time). None was caught by
the Solidity differential, which ran after they were fixed: review against `CifTypes.sol` and `test/Base.sol`, and the
generator's own checks, found them. `abi.encodePacked(address[])` pads every element to 32 bytes (the draft packed 20);
the 10-byte workflow name is left-aligned (`bytes10("cifappr")`), not right-aligned; the draft `ecrecover` added `N` to
`r` for the recovery bit instead of using it as the parity of `y` (the generator asserts that every signature recovers
to its signer); the draft Merkle builder lost sibling bookkeeping above the leaf level (the generator crashed); and the
Keccak round-constant generator and padding were wrong (checked against `cast keccak` at every rate boundary). The
sensitivity of the differential itself is measured by the `C01` to `C17` mutants in `../mutation/`: each changes one byte
format in the contracts and the vectors test must then fail.

## Pinned conventions (what the vectors fix)

* Every digest is `keccak256` over a 32-byte domain tag and **static** 32-byte words (left-padded integers and addresses).
  A roster enters only through `keccak256(abi.encodePacked(address[]))`, i.e. 32 bytes per address.
* Merkle: an inner node is `keccak256(min(a,b) || max(a,b))`; a path is the sibling list from leaf to root, at most 32
  long; the root of an empty table is zero and proves nothing. **The tree shape is an off-chain convention** (the
  contract only verifies paths): sort the leaf hashes ascending, pair neighbours level by level, promote an odd last
  node unchanged. `merkle_table` is that convention.
* A report is the 109-byte header (`version 1 | executionId 32 | timestamp 4 | donId 4 | configVersion 4 | workflowId 32 |
  workflowName 10 | workflowOwner 20 | reportId 2`) followed by the payload; nodes sign
  `keccak256(keccak256(raw) || context)`; a signature is `r || s || v` with `v` in {0,1} or {27,28}.

## Not covered (stated so nobody assumes it)

The ABI encoding of `ReceiptReport` and `AnchorReport` (the report *payloads*: dynamic structs with nested arrays) is not
reproduced in Python; an integrator outside Solidity should use an ABI library for those and check the result against the
digests above. `secp_sign` is deterministic for reproducibility and is not RFC 6979.
