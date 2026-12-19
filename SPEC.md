# CIF v15: a usable protocol for certified inference against confidential model weights

Status: reference specification, 2026-10-31; v16 (stake, the bisection game), v17 (the game bound to receipts, Section
8.2), v18 (QVM v1, an exact integer trace specification, Section 8.3), v18.1 (a defender's share and a stake locked
through the challenge window, Section 8.2), v19 (QVM v2, a trace specification with a transformer's integer
operations, Section 8.4), v20 (a trained two-block transformer compiled to QVM v2, checked three ways and disputed
on chain at 101,619 steps, and disputes measured up to 2,099,813 steps, Section 8.4; since release r17 also the dispute's money rules: one liability per receipt, booked at settlement, that repays the requester on a fault, Sections 5.3, 8.2 and 12, designed in `design-v20/`), v21 (a finite overtime reserve for each side of a tier-3 claim, Section 8.1; staked watchers drawn for each receipt on Ethereum L1, and evidence from two disjoint quorums that no longer taints a settled tier-3 receipt, Section 8.2; a published classifier run exactly on QVM v2, Section 8.4) and v22 (units bound to trace steps and a prefix claim that voids a padded trace, a deferred second trace specification, the watchers' seat pool, a late draw through the EIP-2935 block-hash history and a VRF beacon for rollups, a receipt with a registry that finalises only when its watch is complete, and watcher slots freed when their bond goes to zero, Sections 8.2, 9 and 12; rules T3-19 to T3-26 and amendments to T3-1, T3-16 and T3-17) are folded in. Builds on the v14 paper and proof of concept (`../v14-draft`). Everything
measured in this document ran against **simulated fixtures on a local EVM (Foundry/anvil)**. No real TEE, no real GPU
attestation, no live Chainlink network and no public chain took part. Where a sentence is design intent rather than
something that ran, it is marked **[design]**; where it is guesswork about markets, **[speculation]**.

Normative rules with ids (SIG-, REG-, HUB-, P-, RE-, T3-) are in `SPEC-RULES.md`. The code is the executable form:
`contracts/src/`. This document explains it, bounds what it proves, and tells an integrator what to do.

---

## 1. What a protocol or DAO gets

A smart contract ("the consumer") can ask one question of a named, confidential model and receive an answer together with
a record it can check on chain:

* **which weights ran** (`modelRoot`, a row of an anchor set the deployment pins);
* **which measured software stack ran them** (`runtimeClass`, also a row of that anchor set);
* **what was asked and under which sampling parameters** (three commitments the consumer chose before the answer existed);
* **what came back** (the answer itself, or a commitment to a sealed answer);
* **who vouched for it** (an f+1 quorum of a named oracle roster, optionally k attested executors agreeing);
* **how long contradicting evidence can still void it** (the finality window).

It pays for the units its receipt reports, up to the maximum it set (metering is authenticated by the signing
quorum, not proven), is refunded the rest, and is called back with a result it can act on. A request
nobody answers is refundable after its deadline. A quorum that signs two different answers for one request is exposed by
anyone and the result is voided or tainted.

What it does **not** get is a succinct cryptographic proof that a model computed an answer. The weights stay confidential
because they never leave attested enclaves; "which weights" is established by hardware attestation plus a quorum that
checked it, not by a zero-knowledge proof. Section 9 states the assumptions precisely; Section 8 describes the tier
(T4) that would replace the quorum assumption with a proof, which is design only.

## 2. Architecture

```mermaid
flowchart LR
  C[Consumer contract<br/>DAO / protocol] -->|request: commitments + escrow| H[InferenceHub]
  H -->|InferenceRequested event| W[CRE appraisal workflow<br/>in the oracle DON]
  O[Operators: GPU TEE enclaves<br/>hold the confidential weights] -->|evidence bundle: quotes, key, signed statement| W
  W -->|deterministic appraisal against anchor-set tables| R[Receipt, f+1 signed report]
  R -->|via KeystoneForwarder: Mode F<br/>or direct relay: Mode D| H
  A[AnchorSetRegistry<br/>models, runtime classes,<br/>workflow ids, vendor roots] -->|Merkle roots| H
  H -->|onCertifiedInference result, output| C
```

Parties:

| Party | Role | Trusted for |
| --- | --- | --- |
| Consumer | asks, escrows, acts on the result | nothing |
| Model owner | registers a weights commitment (a leaf in the anchor set), releases keys only to admitted enclaves | the commitment being of the intended weights |
| Operator | runs the enclave that holds the weights and answers | availability only; its claims are checked |
| Oracle DON (Chainlink CRE) | runs the appraisal workflow deterministically and signs the receipt | honesty of at least n-f nodes for safety (Section 9) |
| Anchor-set publishers | the roster; publish/rotate the tables | as the oracle DON, plus the genesis |
| Hardware vendors | roots of the attestation chains (Intel, AMD, NVIDIA, AWS) | not being broken (C1 to C11 of v14) |

**The DON never runs the model.** A decentralized oracle network cannot run an 8B-parameter model per node inside the
documented workflow limits (5 minutes per run, 100 KB return, 50 KB per on-chain report; Section 7.3). Operators run the
model in GPU TEEs and publish an evidence bundle. The DON's job is the cheap, deterministic, replicable part: check the
evidence, compare its measurements to the anchor-set tables, and sign a short receipt.

## 3. The chain of evidence (v14 legs L0 to L8 and where each is checked)

| Leg | Statement | Established by | Checked in v15 by |
| --- | --- | --- | --- |
| L0 | genuine silicon and firmware | vendor certificate chains | appraisal workflow (off chain); vendor roots listed in `vendorRootsRoot` |
| L1 | launch measurement | TEE quote | appraisal workflow |
| L2 | runtime class (kernel, driver, inference stack, deterministic decoding; for tier 2 also kernels invariant to batch and layout, Section 9 assumption 5) | measurement matched to an admitted row | `HUB-S7`: runtime leaf is a Merkle member of the governing set, status admitted |
| L3 | model identity and key release | enclave attests `modelRoot` it holds; KMS released the key only to this measurement | `HUB-S6`: model leaf is a Merkle member, receipt model equals the requested model |
| L4 | request and input | commitments the consumer fixed at request time | `HUB-S9`: receipt carries the same three commitments |
| L5 | execution statement | enclave key signs (request, commitments, output commitment, units) | appraisal workflow verifies; contract checks the output against its commitment (`HUB-S10`) |
| L6 | operator bundle | evidence for each attester | appraisal workflow; hub reads the attester set from the receipt bitmap |
| L7 | agreement | k attesters agree (tier 2); abstainers = roster minus attesters | `HUB-S8`: bitmap inside roster, count thresholds, tier-2 floor (`(n+f)/2 + 1` direct, `f+1` forwarder) |
| L8 | settlement | f+1 roster signatures, workflow id pinned in the anchor set | `HUB-S5`, `HUB-S11`, `SIG-*` |

The contract verifies L2, L3, L4, L5 (output binding), L7 and L8. L0, L1, L5 (signature check) and L6 are verified by
the workflow and are vouched for by the quorum; they are not re-verified on chain, because verifying a TDX or NVIDIA
attestation chain in the EVM is orders of magnitude beyond a settlement transaction's budget **[design note: Section 8]**.

## 4. Objects and encodings

All digests are `keccak256(abi.encode(domainTag, staticWords...))`. Domain tags are `keccak256("cif15/<name>")`. Only
static ABI words enter a digest, so a non-Solidity implementation reproduces any digest by concatenating 32-byte words
(addresses and small integers left-padded). The reference is `contracts/src/CifTypes.sol`.

### 4.1 Anchor set (the trust root of a deployment)

`AnchorBody`: schema (=15), sequence, supersedes (digest of the predecessor, zero only at genesis), validFrom, validUntil,
maxReceiptAge, the publishers tuple (donId, configVersion, f, roster), five table roots, `policyDigest`,
`jsonBodyDigest`.

* `anchorDigest = keccak256(D_ANCHOR, schema, sequence, supersedes, validFrom, validUntil, maxReceiptAge, publishersDigest, runtimeClassesRoot, modelsRoot, devicesRoot, verifiersRoot, vendorRootsRoot, policyDigest, jsonBodyDigest)`, fifteen words.
* `publishersDigest = keccak256(D_PUBLISHERS, donId, configVersion, f, keccak256(abi.encodePacked(roster)))`.
* The five tables are **Merkle roots** (sorted-pair keccak, `Merkle.sol`). Three of them have typed leaves of 160-byte
  preimages, so no leaf can be read as an inner node, and the hub checks membership in them:
  * model leaf `(modelRoot, manifestDigest, manifestVersion, ownerKey)`;
  * runtime-class leaf `(runtimeClass, imageSha256, tee, status)`;
  * verifier leaf `(role, sha, validFrom, validUntil)`, role 1 = appraisal workflow id, role 2 = anchor-publishing workflow id.
  * `devicesRoot` and `vendorRootsRoot` are bound by the anchor digest for the off-chain appraisal (the vendor roots are
    leg L0's, Section 3). No contract reads them, and this specification gives no leaf format for either (R70-O1).
  * Tree shape is an off-chain convention, pinned by `vectors/vectors.json`: leaves sorted ascending, neighbours paired level
    by level, an odd last element promoted unchanged to the next level. The contract only verifies a path to a root, so a
    publisher that built another shape would still produce roots that verify; an auditor rebuilds the table from the
    canonical JSON body (bound by `jsonBodyDigest`) and compares roots.
* `jsonBodyDigest` binds the v14 canonical-JSON anchor body (which carries the full tables for humans and auditors) to the
  on-chain commitment.
* Shape rules (`REG-2`): schema 15; 1 to 31 roster members, none zero, none repeated; f >= 1 and n > 3f (the forwarder's own
  bound); a non-empty validity window; a non-zero receipt age.

### 4.2 Request

`request(RequestParams)` with: `modelRoot`, `tier` (1, 2 or 3), `k`, `maxAnchorLag`, optional `runtimeClass`,
`queryCommitment`, `recipientsDigest`, `paramsDigest`, `maxUnits`, `unitPrice`, `deadline`, `finalityWindow`,
`revealOutput`, `callbackGas`, `callback`. Escrow is exactly `unitPrice * maxUnits` of an ERC-20, measured by balance delta.
`requestId = keccak256(D_REQUEST, chainid, hub, requester, nonce)`.

* `queryCommitment` commits to the (usually encrypted) query. **Salt it**: a low-entropy query committed as a bare hash can
  be guessed offline.
* `recipientsDigest` commits to the enclave keys the query was encrypted to; zero for a public query.
* `paramsDigest` commits to the sampling parameters. A consumer that needs reproducible answers pins temperature 0 and a
  deterministic decoding policy here; a receipt for other parameters is refused.
* Tool definitions, and the tool results an agent passes back to the model, are query bytes under `queryCommitment`. A
  receipt certifies one model step on those bytes, never what a tool returned.

### 4.3 Receipt

Twenty static fields: `chainId, hub, requestId, anchorSequence, anchorDigest, modelRoot, manifestDigest, runtimeClass,
tier, k, attesterBitmap, queryCommitment, recipientsDigest, paramsDigest, outputCommitment, units, evidenceRoot,
appraisalDigest, executedAt, payeesDigest`. `receiptDigest = keccak256(D_RECEIPT, receipt)` with
`D_RECEIPT = keccak256("cif15/receipt-v2")`. `payeesDigest` is `keccak256` of the packed payee blob the report carries
(4.4); zero means the released roster split of Section 5.2.
`outputCommitment = keccak256(D_OUTPUT, requestId, keccak256(output))`: the request id is inside, so an answer cannot be
replayed to another request. With `revealOutput = false` the receipt carries whatever commitment the enclave bound to the
sealed answer and the consumer opens it off chain.

`evidenceRoot` is the Merkle root of the public evidence items the workflow appraised (quote digests, key certificates);
`appraisalDigest` is the digest of the workflow's appraisal record. Neither is interpreted on chain; they exist so an
auditor can recompute the appraisal from archived evidence and compare.

Re-running a receipt's request off chain checks it only under the runtime class the receipt names: under another class,
or on a parallel layout or device the class does not cover, the output may differ with nobody cheating (Section 9,
assumption 5). Tier 3 re-executes a QVM trace instead, which no runtime class affects (Sections 8.2 to 8.4).

### 4.4 Report framing (Chainlink CRE)

A report is a 109-byte header followed by the ABI-encoded payload; nodes sign
`keccak256(abi.encodePacked(keccak256(rawReport), reportContext))`. Header: version(1) executionId(32) timestamp(4)
donId(4) configVersion(4) workflowId(32) workflowName(10) workflowOwner(20) reportId(2). This is byte-for-byte the format
of the production `KeystoneForwarder` (source pinned at chainlink-evm `b6427ea1f4847d640abdf24dbd6c6f01d7799d59`, the
commit `contracts/fetch_libs.py` fetches it from; `contracts/LIB-SHA256SUMS.txt` lists the sha256 of each file); the
integration tests deploy that very contract.

The payload's first word is a kind: 1 = anchor set, 2 = receipt. Both carry the chain id and the deployment address; a
report is replayable across chains and after a revert in CRE, so the payload must (and does) pin its own deployment.

A receipt's report carries `ReceiptReport{kind, receipt, output, proofs, payees}`; a tier-3 report carries
`TraceReport{kind, receipt, output, proofs, payees, trace, tracePath}` plus the named attester's signature over the
receipt digest. `payees` is a packed list: `n` records of 22 bytes, a 20-byte address then a 2-byte big-endian
basis-point share; `1 <= n <= 16` and the shares sum to exactly 10,000. `keccak256(payees)` must equal the receipt's
`payeesDigest`; zero means the roster split (5.2) and requires `payees` empty. The shares are summed record by record
as they are read, so a list that over-sums is refused with `CIF_REC_PAYEES_SUM` (33) before any subtraction, never by
the rounding arithmetic; the shape and the sum are checked even when the payout is zero. The first record takes the
payout's remainder, so the floors plus that remainder always sum to the payout. No record may name the zero address or
a zero share (`CIF_REC_PAYEES_ADDRESS`, 32). A tier-3 receipt names no payees: its `payeesDigest` is zero and its report's
`payees` empty, else `CIF_REC_T3_NO_PAYEES` (29), checked when the charge is distributed, after `checkTrace`.

Errors carry a code instead of a string: `BadRequest(uint8 why)` from `request`, `BadReceipt(uint8 why)` from
settlement. The numbers are normative, and `contracts/src/CifErrorCodes.sol` is the file the tests read:

```text
BadRequest  1 CIF_REQ_K_OVER_ROSTER   2 CIF_REQ_TIER          3 CIF_REQ_RUNTIME_CLASS
            4 CIF_REQ_FINALITY_WINDOW 5 CIF_REQ_K             6 CIF_REQ_EMPTY_COMMITMENT
            7 CIF_REQ_PRICE           8 CIF_REQ_DEADLINE      9 CIF_REQ_CALLBACK_GAS
BadReceipt  1 CIF_REC_KIND            2 CIF_REC_DEPLOYMENT    3 CIF_REC_ANCHOR_DIGEST
            4 CIF_REC_ANCHOR_LAG      5 CIF_REC_OUTSIDE_ANCHOR_WINDOW  6 CIF_REC_IN_THE_FUTURE
            7 CIF_REC_TOO_OLD         8 CIF_REC_WORKFLOW_NOT_LISTED   9 CIF_REC_WORKFLOW_PROOF
           10 CIF_REC_MODEL_ROOT     11 CIF_REC_MANIFEST_DIGEST      12 CIF_REC_MODEL_PROOF
           13 CIF_REC_RUNTIME_CLASS  14 CIF_REC_RUNTIME_CLASS_NOT_ASKED 15 CIF_REC_RUNTIME_CLASS_NOT_ADMITTED
           16 CIF_REC_RUNTIME_PROOF  17 CIF_REC_TIER                18 CIF_REC_ATTESTER_OUTSIDE_ROSTER
           19 CIF_REC_T1_ONE_ATTESTER 20 CIF_REC_T3_ONE_ATTESTER    21 CIF_REC_TOO_FEW_ATTESTERS
           22 CIF_REC_QUERY_COMMITMENT 23 CIF_REC_RECIPIENTS       24 CIF_REC_PARAMETERS
           25 CIF_REC_UNITS_OVER_CAP 26 CIF_REC_OUTPUT_TOO_LONG    27 CIF_REC_OUTPUT_COMMITMENT
           28 CIF_REC_UNREQUESTED_OUTPUT 29 CIF_REC_T3_NO_PAYEES   30 CIF_REC_PAYEES_DIGEST
           31 CIF_REC_PAYEES_SHAPE   32 CIF_REC_PAYEES_ADDRESS     33 CIF_REC_PAYEES_SUM
```

## 5. Contracts

### 5.1 `AnchorSetRegistry`

Holds the hash-linked chain of anchor sets. Entry points:

* `publish(prev, next)` (**Mode D**): the registry recovers signatures itself. `prev` needs f+1 distinct signers of the head
  roster under the head's DON configuration. If the new set changes the publishers tuple, `next` is required: the same
  payload signed by f_new+1 members of the **new** roster under the new configuration (possession), otherwise it must be
  empty. Rotation therefore needs both the old quorum's authorization and the new roster's possession (v14 S4).
* `onReport(metadata, report)` (**Mode F**): called by the pinned `KeystoneForwarder`. Checks the forwarder, the workflow
  owner, and that the workflow id in the metadata is a role-2 leaf of the *head's* `verifiersRoot` with a valid window. The
  registry does not enforce the S4 rotation rule in this mode; Chainlink governs who signs (`Section 9`, tested as
  `test_forwarder_mode_does_not_enforce_rotation_rule_documented_gap`).
* `reportEquivocation(bundle)`: a report with a different body at an accepted non-genesis sequence, signed by f+1 of the
  roster that governed that sequence (the predecessor's), freezes the registry when it is timely. Frozen means
  `live() == false` and every later publication or settlement reverts. Recovery is a migration to a new deployment with
  a new pinned genesis; no recovery code exists on purpose. Since r69 evidence is timely while the publishers that
  signed it are still the head's, or until `EVIDENCE_WINDOW` (30 days, a constant equal to `MAX_SET_WINDOW`) after they
  stopped governing: `tenureEnd(publishersDigest)` holds the time of the latest hand-over away from them, written when
  either entrypoint accepts a set with other publishers, however long before their last set had expired. Later
  evidence emits `LateAnchorEquivocation`, still slashes the keys that signed both sets (once per offence, below) and
  leaves the registry live (R68-O1, closed in r69 with four residuals, Section 12). Under a nonzero bond floor a
  hand-over also locks each
  member of the outgoing roster until its window closes (Section 5.3). A record carries the bitmap of roster indices
  that signed the bundle it was accepted from, so evidence can name the publishers that signed **both** sets. Since
  v20.1 each of those loses its whole free
  stake, which the registry splits as the hub's equivocation path does (Section 5.3):
  `pay = free * (10,000 - equivocationBurnBps) / 10,000` rounded down goes to the finder and `free - pay` to the burn
  address, the burn taken first. A publisher that reports itself, through its own address or another it controls,
  therefore keeps at most the unburned fraction, and something burns whenever anything is taken (v20.1 D10; V20-O10
  closed). The registry's `equivocationBurnBps` is fixed at construction, at least 1 and at most 10,000 (`BadBurn`).
  Since r69 each such slash first records the offence `(sequence, signer)` in the bond (`claimOffence`, under the
  registry's own tag `cif15/anchor-offence`): the first filing that finds the signer's free stake settles the offence,
  and a later filing about that sequence, the same evidence or another conflicting body, takes nothing more from that
  signer (REG-10b, Section 12).
  In Mode F the forwarder does not pass the signatures on, the bitmap is zero, and no stake is slashed (V16-O2):
  timely evidence about such a record only freezes, and late evidence changes no state, as in a registry deployed
  without a bond contract (`test_r69_forwarder_mode_late_evidence_neither_freezes_nor_slashes`). It emits
  `LateAnchorEquivocation`; with a bond contract the registry also emits `EquivocationSlashed` with zero signers and a
  zero total, as it does for any filing that finds nothing to slash.

No owner, no upgrade, no pause.

### 5.2 `InferenceHub`

```mermaid
stateDiagram-v2
  [*] --> Open: request (escrow pulled)
  Open --> Settled: receipt accepted (all HUB-S checks)
  Open --> Expired: refund after deadline
  Open --> Voided: equivocation evidence that binds it (HUB-E1)
  Settled --> Settled: finalize after window (final) or binding equivocation (tainted, never final; `finalized` cleared)
  Expired --> [*]
  Voided --> [*]
```

`settle(bundle)` (Mode D) and `onReport` (Mode F) feed one `_settle`: `_verify` (a pure check, no writes) then `_finish`
(record, pay, call back). The check order is the order of Section 3. Money: `charge = unitPrice * units`; fee to the
treasury; the rest split equally among attesters, remainder to the lowest roster index; unspent escrow to the requester.
A receipt that carries a payee list (4.4) is split by it instead: each payee but the first receives
`payout * bps / 10,000`, the first takes the remainder, a repeated address is paid twice, and the roster receives
nothing; the digest binds the list, so a receipt that settles with one list cannot later be read with another.
For tier 3 the charge is not paid at settlement: the hub pushes it to the dispute contract and records the split there
with `creditFee(id, escrow, fee, payout)`, which refuses parts that do not add up (`BadSum`) and a second booking while
it still holds a charge (`BadSum`); the one-booking rule is the hub's — a request settles once (`NotOpen`) and
`creditFee` takes no other caller (`NotHub`). The treasury's fee and the attester's payout are paid
from it only when the receipt becomes VALID; on a fault or an INDETERMINATE close the whole held charge goes back to the
requester (`EscrowPaid`). All credits, in the hub and in the dispute contract, are pull-based (`withdraw`). Equivocation
evidence slashes the free stake of the signers of both conflicting receipts (Section 5.3, V16-O1). Since v20 the split
is fixed: the payee's share of each signer's free stake rounds down and the remainder is burned (`equivocationBurnBps`,
never zero), so a signer that reports itself through an address it controls keeps at most the unburned fraction.
Delivery: the consumer callback runs under the gas allowance the consumer chose, through a low-level call whose failure
is only logged, and settlement reverts rather than proceed if the relayer left less than `callbackGas * 64/63 + 60000`
gas. `finalize` after the window marks the result final and calls `onInferenceFinal`. For a tier-3 request it first asks
the dispute contract, as described under `finalize` below, and calls `onFinal` before the consumer callback.

* `finalize(id)`: it refuses `NotSettled(id)` on a request that is not settled or is tainted, `AlreadyFinal` once
  finalized and `FinalityPending(readyAt)` before the window has passed; for tier 3 the hub refuses while a claim is
  live (`DisputeLive(n)`) and when the dispute contract's `canFinalize(id)` is false (`NotFinalizable(id)`: the receipt
  is unsafe, INVALID or INDETERMINATE, or — since v22 (T3-26) — its watch is incomplete). When `canFinalize(id)` holds it calls `onFinal(id)`, which makes the receipt
  VALID, releases its liability and pays out its held charge; a receipt already closed as VALID is left alone.
* `isFinal(id)`: true only for a settled, untainted request whose finality window has elapsed and, for tier 3, only if
  `canFinalize(id)` holds — which since v22 (T3-26) also requires a complete watch where a registry is named. It therefore answers false for a receipt closed INVALID or INDETERMINATE, for an unsafe one, and — since v22 — for one whose watch is incomplete, and false for any tainted request whatever the receipt's status.
* `taint(id)`: callable only by the dispute contract (`NotDisputes`) and only on a settled request (`NotSettled`); it
  sets `tainted` and emits `ReceiptDisproven`; a second call changes no state and repeats the event. `taintedOf(id)` is a one-slot view of
  the same flag, which the dispute contract reads when it closes a receipt. The hub itself taints on equivocation
  evidence that binds the request (both receipts under anchor sets between its floor and its settled head, r68), which also
  clears `finalized` and the result's `final_`; since v21 (D15a) it leaves a settled tier-3
  request untainted when no address signed both bundles, and the receipt's game decides it (HUB-E1).
* The held charge: `heldOf(id)` on the dispute contract returns the charge it holds for the receipt;
  `EscrowPaid(id, refunded, fee, payout)` reports every payment out of it.

`request` refuses a tier-3 request (`BadRequest`) unless the hub names a dispute contract, the request's `runtimeClass`
is that contract's, and its `finalityWindow` is at least that contract's `minChallengeWindow`.

### 5.3 `AttesterBond` (v16; per-receipt reservations since v20)

The stake an attester or publisher puts behind its signatures. A deployment names its slashers **once**, before any
money can be deposited: `addSlasher` and `freezeSlashers` are callable only by the deployer, `deposit` reverts until the
set is frozen, and after freezing no address can be added or removed. The deployer also names the one `reserver` once,
before the freeze (a tier-3 dispute contract). From then on the contract has no owner, no upgrade and no pause.

* `bondOf(who)` is the whole amount held; `pendingOf(who)` is an unbond request that has not been paid out;
  `reservedOf(who)` is stake promised to live per-receipt reservations. `slashableOf(who) = bondOf - pendingOf -
  reservedOf`, the free part. Every path preserves `bondOf >= pendingOf + reservedOf`: `reserve` requires the free
  amount, `requestUnbond` allows at most it, `withdraw` caps at `bondOf - reservedOf`, and `slash` takes at most it.
  No account's bond exceeds `CifTypes.MAX_AMOUNT = (2^256 - 1) / 10,000`, rounded down: `deposit` refuses an amount
  that would take it higher (`BondCap(who, bond, amount)`), and checks that before it pulls any token (v20.1 D11).
* `reserve(id, who, amount)` is callable only by the reserver, once per request id: it refuses a zero account
  (`ZeroAddress`), a zero amount (`ZeroAmount`), a second reservation on an id (`ReservationClosed`), any amount above
  `who`'s free stake (`BelowReserved(amount, free)`) and, since v20.1, any amount that would leave less than
  `liveFreeFloor` free (`BelowFreeFloor(who, left, floor)`), then adds `amount` to `reservedOf(who)`, so
  `reservedOf(who) > 0` exactly when `who` has a live reservation. Reserved stake is never withdrawable and
  never reachable by a generic `slash`.
* `discharge(id, payees, amounts)` is callable only by the reserver on a live reservation, requires equal lengths and
  amounts that sum to the reserved amount (`BadAmounts`), and refuses a zero payee (`ZeroAddress`). It marks the
  reservation discharged, debits `reservedOf` and `bondOf` by that amount and pays each non-zero amount.
  `releaseReservation(id)` marks a live reservation released, lowering `reservedOf` and leaving `bondOf` unchanged. Both
  are terminal: a discharged or released reservation is never reopened, and a second call reverts
  `ReservationClosed(id, status)`. `reservationOf(id)` returns the account, the amount and the status (1 live, 2
  discharged, 3 released).
* `requestUnbond(amount)` marks `amount` pending and starts the cooldown (`unbondingPeriod`); one request at a time;
  the amount may not exceed `slashableOf`, so money promised to a reservation cannot be unbonded, and while the caller
  has a live reservation the request must leave `liveFreeFloor` free (`BelowFreeFloor`, v20.1 D12); `cancelUnbond()` puts
  it back under the slasher; `withdraw()` pays it out once the cooldown has elapsed, at most `bondOf - reservedOf`, and
  reverts `BelowReserved` when that cap is zero. The cooldown is otherwise unchanged.
* `liveFreeFloor` is fixed at construction (zero turns the floor off), and `requiredFreeFloor(who)` is `liveFreeFloor`
  while `reservedOf(who) > 0` or `lockedUntil(who)` is in the future, and zero otherwise (v20.1 D12, r45, r69). The floor
  binds only new encumbrances of the owner's stake, a reservation and an unbond request: `slash` ignores it and can
  take free stake below it, and `discharge`, `releaseReservation`, `cancelUnbond` and the `withdraw` of a request
  already pending never read it. After a slash only new reservations and new unbond requests are refused, until a
  deposit, a `cancelUnbond` or a released reservation frees enough stake again.
* `slash(who, amount, beneficiary)` is callable only by a named slasher, takes at most `slashableOf(who)`, pays the
  beneficiary and returns what it actually took. The caller must never assume the amount asked for was taken. It cannot
  reach a reservation or pending money; it has no test that the beneficiary is the signer, refusing only a zero-address
  beneficiary (`ZeroAddress`), and it pays exactly the beneficiary it is given.
* `hold(who)`, `release(who)` and `lockUntil(who, until)` are kept for other slashers, with their v17 and v18.1
  semantics for withdrawal: a hold blocks `withdraw` (`OnHold`) and a lock blocks it until its time (`StillLocked`), and
  a lock only ever moves later. They no longer widen `slashableOf`: the free part is `bondOf - pendingOf - reservedOf`
  under a hold or a lock too. `AnchorSetRegistry` places a lock on each roster member of an accepted set when the floor
  is nonzero (r45, bounded by `MAX_SET_WINDOW`, r45.1), and on each member of the outgoing roster at a hand-over, until
  `EVIDENCE_WINDOW` after it (r69); no contract places a hold since v20, and a per-receipt reservation does the job for
  tier 3.

The stake is a trust root of its own: a named slasher can seize any address's free bond, and hold or lock it so that
none of it can leave, a lock until any time the slasher names; so the deployer is trusted to name only the protocol
contracts that prove a fault, and nothing else. The reserver role is narrower than a slasher's: through it no stake can
be taken at all, only reserved and later discharged as the exact reservation placed, or released. The tier-3 dispute
contract is the reserver and holds no slasher role: it never slashes, holds or locks, and it refuses to be created if
the bond contract names it a slasher (v20.1 D13). A double-signer
proven by the hub's evidence is never paid its whole stake back. The bond contract has no test that the beneficiary is
the signer; on the hub's equivocation path, for each proven signer,
`pay = free * (10,000 - equivocationBurnBps) / 10,000` rounded down goes to the beneficiary and `free - pay` to the burn
address, so something burns whenever anything is taken and a signer that reports itself, through its own address or
another it controls, keeps at most `(10,000 - equivocationBurnBps) / 10,000` of it (D8; V19-O4 closed for the hub's
equivocation path). Since v20.1 the registry's publisher slash takes the same split with its own
`equivocationBurnBps` (Section 5.1; D10, V20-O10 closed). Evidence stays
admissible after the request has been consumed or the registry frozen, so a first report whose quorums do not intersect
cannot foreclose a later one that names the same key twice.

What it does not do: it books one reservation per live tier-3 receipt, `L`, and nothing per receipt beyond it. Stake
above the live reservations and the floor is free: it can be unbonded while those receipts are live, and the
equivocation slash reaches only free stake, never the reservations, so an attester's exposure to that slash is the free
stake it has when the evidence is reported, at least `liveFreeFloor` while any of its reservations is live unless a
slash already took it (V20-O2, narrowed by v20.1 D12). For tiers 1 and 2 the bond still stands behind **every**
signature its owner
makes and nothing else, and a slashed attester that was already paid for a settled request keeps that payment: the
stake, not the income, is what the protocol can take (V16-O1). For tier 3 the charge is no longer income at settlement:
it is held by the dispute contract and paid to the treasury and the attester only when the receipt becomes VALID, so a
lost game returns it to the requester (D3).

### 5.4 Consumer interface

```solidity
interface IInferenceConsumer {
    struct Result {
        bytes32 requestId; bytes32 modelRoot; bytes32 manifestDigest; bytes32 runtimeClass;
        uint64 anchorSequence; bytes32 anchorDigest; uint8 tier; uint32 attesterBitmap;
        bytes32 outputCommitment; bytes32 receiptDigest; bytes32 evidenceRoot; uint32 units; bool final_;
    }
    function onCertifiedInference(Result calldata res, bytes calldata output) external;
}
```

A consumer MUST check (`src/examples/TreasuryGuard.sol` does each in one line): (1) `msg.sender` is the hub it asked;
(2) `res.requestId` is one it issued; (3) `res.modelRoot` is the model it named; (4) `res.tier` is at least what it needs;
(5) the output matches `res.outputCommitment`. A consumer that moves value SHOULD wait for `hub.isFinal(requestId)`, except that a tier-3
requester whose loss if the result is false is at most `I + R` may act at settlement (Section 10, step 5).

## 6. Two authenticity modes

| | Mode D "sovereign" | Mode F "Chainlink-native" |
| --- | --- | --- |
| Who verifies the quorum | the registry/hub themselves (`ReportLib.quorum`, strict) | the production `KeystoneForwarder` |
| Entry | `publish`, `settle` (anyone relays a signed report) | `onReport` via the forwarder |
| Trust root | the genesis anchor set the deployer pins (chain id, registry address, roster) | the forwarder contract, its DON configuration, the pinned workflow owner, and the workflow id listed in the anchor set |
| Rotation rule (S4) | enforced: old quorum plus new roster possession | not enforced; Chainlink governs signers |
| Equivocation evidence | works (signatures are checkable by the contracts) and slashes the stake of the publishers that signed both sets | works while the signing configuration is unchanged; evidence for a set published under a new DON configuration is refused (`WrongDon`) unless the predecessor's roster also signs it (V15-O8), and a record accepted this way carries no signer bitmap so it grounds no slash (V16-O2) |
| Needs a Chainlink network | no, any roster that can produce secp256k1 signatures over the report format | yes |

One deployment can enable either or both (`directEnabled`, `forwarder != 0`). The strict signature rule of Mode D (any
foreign, duplicate or malformed signature reverts; v is 0/1 or 27/28; a high-s twin of a signature is a duplicate) is stricter
than the forwarder's and gives every input exactly one reading.

## 7. Using Chainlink CRE

### 7.1 Two workflows

1. **Anchor workflow** (role 2). Trigger: cron or an HTTP trigger from the roster's publication process. It fetches the
   canonical anchor JSON (HTTP capability), recomputes the five Merkle roots and `jsonBodyDigest` deterministically, and writes
   an `AnchorReport` to the registry. Its workflow id is listed in the genesis `verifiersRoot`, so a new anchor-publishing
   workflow needs a set the old one published.
2. **Appraisal workflow** (role 1). Trigger: EVM log trigger on `InferenceRequested`. It reads the request and the governing
   anchor set from chain, fetches each attester's evidence bundle (HTTP capability), appraises it, and writes a `ReceiptReport`
   to the hub. Its id is a role-1 leaf; the hub checks it against the id the forwarder (or the direct bundle) signed.

### 7.2 What "appraise" must be

A **pure function** of (request, anchor tables, evidence bytes, trigger block time): every node runs it and signs the same
report bytes, otherwise there is no quorum. That means: certificate validity is judged at the trigger block's time, not
a wall clock; evidence bytes are content-addressed (the operator publishes a digest on chain or in the request) so every node
fetches the same bytes or none; floating-point, unordered maps and locale-dependent parsing are excluded. Non-determinism is a
liveness failure (no quorum, refund at deadline), not a safety failure.

### 7.3 Documented limits that shape the design (child research, `[C]`)

CRE service quotas as reported by the research pass over the documentation (updated 2026-09-16 at the time read): workflow run
5 minutes; workflow return 100 KB; EVM write report at most 50 KB; HTTP response at most 250 KB per call, request at most 120 KB,
at most 15 calls; capability call 3 minutes. Confidential HTTP, as the quota page gave it when read on 2026-11-09
(last updated 2026-10-29): at most 15 calls, request 125 KB, response 500 KB, a 90 s timeout, and a 25 KB consensus
observation. Chainlink's
own Confidential Compute (invite-only, AWS Nitro at the time of reading) is a different design: enclaves chosen by the DON run
workflow code. Neither quota set nor beta status was independently re-verified by the lead; re-check before building.

A `ReceiptReport` with a three-proof bundle is on the order of 2 to 3 KB; 31 roster members fit an `AnchorReport` with room to
spare. The quotas are not binding for this design. They *are* binding for any design that ships model weights or inference
inputs through the DON, which is why this one does not.

### 7.4 Retired and moving parts

Chainlink Functions is deprecated (mainnet shutdown 2026-06-30, per the research pass); a v13-era deployment note that
assumes Functions is stale and CRE is the migration target. The forwarder is pinned by source; a deployment pins its address.

## 8. Tiers

| Tier | Meaning | Status |
| --- | --- | --- |
| T0 | v13 committee certificate (CIF-P) | superseded by the contracts of v11 to v13, not rebuilt here |
| **T1** | one attested executor, appraised and signed by the quorum; sampled audit is an off-chain policy | **implemented, tested** |
| **T2** | k attested executors with matching outputs, at least max(k, t) attesters in the receipt: t = (n+f)/2 + 1 in direct mode (r40), f+1 through the forwarder | **implemented, tested** |
| **T3** | exact encrypted execution plus optimistic bisection (public model only) | **reference game bound to receipts, tested** (v17), with exact trace specifications for small int8 networks (QVM v1, v18) and for a small integer transformer (QVM v2, v19); no engine on real hardware produces their traces, the transformer is a toy, and the execution is not encrypted |
| **T4** | a zero-knowledge proof that the output is the first final state of the machine specified by `specId` under the image committed by `modelRoot`, run on the query committed by `queryCommitment`, bound to the chain, the settlement contract, the request and the committed parameters by its journal; settles through its own contract, not the hub | **design, primary**; an independent Rust core of the machine and a prove/wrap run are recorded in VERIFICATION §r71; no verifier contract is in this tree |

T4 is the tier the design aims at: one proof replaces the quorum for the claim that the output is the committed machine's
output on the committed query. Tiers 1 and 2 are its fallback — they settle today — and T3 stays the optimistic path for
public models whose engine really produces a trace. T4 has no stub in the hub, and cannot have one: the hub refuses any
tier but 1, 2 and 3 (`T4-1`), and its bytes are frozen in this edition. T4 therefore settles through a small contract of
its own (Section 8.5.5), and the hub's tiers, encodings and escrow are unchanged. Section 8.5 states the relation, the
journal, the pin and the settlement; what the proof buys, and what it does not, is Section 8.5.7.

v14's measurement for the nearest proof it priced (a v13 certificate-check proof) was 102,961,099 zkVM cycles, about 7.5
hours of proving and 442,858 gas to verify on chain; that is a price for that circuit, not for T4, and no price for T4 was
measured.

### 8.1 The bisection game (T3 reference, `DisputeBisection.sol`)

A T3 claim is "the execution behind this output is wrong". The reference splits it into a game and a trust root:

1. **Terms.** The challenger opens with the respondent's address, the disputed output (`outputHash`, the hash of the
   respondent's final state), the trace length `steps`, its own Merkle root over the *states* of a deterministic execution, and a
   bond. It proves its own state 0 and state `steps` against that root. State 0 becomes the claim's input (`startHash`); the
   challenger's own final state must differ from the disputed output (`SameOutput`).
2. **Answer.** The respondent answers with its own root, proves that its state 0 is the claim's input and its state `steps` is the
   disputed output, and matches the bond.
3. **Invariant.** From the answer on, the game holds one invariant: *both roots contain the same state at `lo`, and different
   states at `hi`*. Every state either side shows is proven against that side's own root at an index the contract supplies (the
   leaf is `keccak256(uint32 index || state)`, so a proof cannot be moved to another position), and the contract keeps only the
   hashes of proven states. A proven state is at most `maxStateBytes` long, a constructor parameter (`StateTooLarge`), so
   `decide`, which carries three proven states, has a bounded size (r4.3). Every state `decide` needs is also published in a `StateShown` event (party, index, bytes): each
   state a side proves, except the respondent's state 0, which equals by hash the challenger's state 0 that `open` publishes.
   Anyone can therefore settle a converged game from the logs, including after a reveal made through another contract.
4. **Bisection.** The respondent reveals its proven state at `mid = lo + (hi-lo)/2`, then the challenger reveals its own; equal
   states move `lo` up, different ones move `hi` down. Once one transition is left, the respondent's reveal is refused
   (`Converged`), and the challenger is never on turn, because only a respondent reveal hands it the turn.
   At most `ceil(log2(steps))` rounds leave one transition; an interval of odd length can converge in fewer.
5. **Decision.** Anyone may call `decide` with the shared state at `lo` and each side's state at `hi`; all three are checked
   against the stored hashes, and the one-step verifier (`IStepVerifier`) is asked about both transitions out of the shared
   state. Exactly one valid transition wins and takes both bonds. Two or zero revert `Undecidable` and move nothing: the two
   states at `hi` differ, so a verifier that accepts exactly the correct successor, compared byte for byte, accepts at most
   one of them. A verifier that accepts both or neither names no winner; one that accepts a wrong successor is a wrong
   verifier, which the game cannot detect (the verifier is the trust root, below). The caller cannot choose the winner, so a
   third party cannot change the outcome and a losing side cannot block it.
6. **Timeouts (v21 D16: a finite overtime per side).** Every move has an ordinary window: `answerWindow` from the
   opening, one `turnWindow` from the previous move, and `decisionWindow` (at least `turnWindow`) once the game has
   converged. Each side also holds an overtime reserve for the claim, `respondentOvertime` and `challengerOvertime`, set
   at the opening and never refilled. A move is accepted until its ordinary deadline plus what is left of the reserve of
   the side that must make it, and only its lateness past the ordinary deadline is taken from that reserve; ordinary
   time saved is never banked. A converged game may be decided until its ordinary deadline plus the larger of the two
   reserves left, and deciding spends neither. A missed answer returns the challenger's bond and the claim stands
   unanswered (its `Forfeited` event names the respondent, which never staked, as the loser; no money of the
   respondent's moves). A missed reveal costs the side whose turn it was its bond. A converged game that nobody settles
   in time (an `Undecidable` one included) returns each side its own bond and names no winner. Each ending records its
   cause (`outcomeOf`): `STEP`, `ANSWER_TIMEOUT`, `RESPONDENT_TIMEOUT`, `CHALLENGER_TIMEOUT` or `NO_DECISION`. A timeout
   cause says only that a move was not on chain in time, not why. With both reserves zero and `decisionWindow ==
   turnWindow` the game is v20.1's exactly. `forfeit` is callable by anyone, so one side cannot freeze the other's money with a token that
   pays every recipient; a token that can refuse one recipient (a blacklist or a receive hook) could stall the refund branch,
   which pays both sides in one call (see Open). A claim id is used once.

**Why the honest side wins.** Take a side whose tree is the true execution and which moves and settles in time. Two more
hypotheses: a respondent can only answer a claim whose terms (input, output, length) match its trace (see Open), and the token
must pay every recipient (a token that refuses the winner makes `decide` revert, and one that refuses either side also blocks
the converged refund, so both bonds wait until it pays). The honest trace's states must also fit the cap. Every state the honest side
reveals is a true state, so by the invariant the shared state at `lo` is the true state there and its own state at `hi` is the
true successor. The other side's state at `hi` differs, so a verifier that accepts exactly the true successor, byte for byte,
accepts the honest side's transition and refuses the other's. This holds whatever the other side reveals, including from a
tree that holds several states per index: sorted-pair Merkle trees do not bind position, which is why the index is inside the
leaf and why the argument never needs one leaf per index. `Dispute.t.sol` fuzzes exactly that adversary in both roles (a tree
holding the honest and the corrupted state at every index from the fault on, choosing one at each reveal, trace lengths 1 to
64; in half the runs the corrupted states keep the true value and differ only in the bytes after it).

**What the r3 game got wrong (fixed in r4).** The game published on 2026-11-01 (site r3) revealed bare digests with no proof and
allowed a reveal on a converged interval. A faulty respondent could steer the interval to a step where both traces agreed and win
on the old tie rule ("two valid transitions: the challenger loses"), and a final-round reveal could empty the interval so that
`decide` reverted forever and the timeout paid whoever was not on turn. A read-only review found both; both were reproduced
before the fix (`review-t3/`), and VERIFICATION.md Section 6 lists every finding with its disposition.

**What the second review found in r4 (fixed in r4.1).** Two further read-only reviews of the fixed game (one per model family)
were requested; one was cut by a server restart and produced no report. The other found no HOLD and confirmed every r3 finding
closed, but found that the toy verifier compared
only the 16-byte value and ignored the rest of each state: two different states were then both "the successor", so a cheater
whose states differed from the true ones only in those bytes forced `Undecidable` and recovered its bond instead of losing it
(reproduced, `review-t3/repro-r4-m1-before-fix.log`). The verifier now compares whole states, `IStepVerifier` states the
requirement, and both steering fuzz tests include that adversary. The same review found that the end of the mid-game timeout
branch, the deadline second of `decide` and the token's own failure report were not pinned by any test, and that settlement
needed the opponent's state bytes, which a reveal made through another contract would leave only in an internal call; each now
has a test and a mutant, and every state `decide` needs is published in an event: `StateShown` (with the state's bytes)
replaces the digest-only `MidpointRevealed`, an ABI change. `Merkle.sol` no longer claims that every leaf is kept apart from
inner nodes; it says which leaves are and why the dispute leaves need not be.

**What the third review found in r4.1 (fixed in r4.2).** Three narrow read-only reviews of r4.1 (soundness and money, test
adequacy, and this section against the code), all on one model family, found no HOLD and confirmed every r4 finding closed or
stated. Their 15 LOW findings and one GUESS are listed in VERIFICATION.md Section 6. In the code, a token that answered a
transfer with a malformed word (shorter than 32 bytes, or a word other than 0 or 1) made the transfer revert with a bare
decoding error instead of `TransferFailed`; the answer is now read as SafeERC20 reads it (no data, or a first word equal to 1).
In the tests, five
of the seven events, the answer window, a token that returns no data, the midpoint's rounding and the toy verifier's
short-input and overflow guards were unpinned; each now has a test and a mutant, and the mutation probe now mutates the toy
verifier too. In the text: the hypotheses above, "at most" rounds, the respondent's state 0, the fuzz sentence, the decision
rule (item 5), what an unanswered claim's event says (item 6), the r4.1 summary, and two tautological fuzz assertions removed.
The GUESS (an oversized state) was measured with every reveal sent directly, and r4.2 stated that it did not hold; the next
review showed that conclusion too broad.

**What the fourth review found in r4.2 (fixed in r4.3).** A read-only review of the r4.2 changes by the other model family
found no HOLD, one MED and four LOW. The MED: the measurement behind "the GUESS does not hold" sent every reveal directly, with
the state in its calldata. A side whose moves come from a contract can build an oversized state in memory and reveal it through
an internal call, paying no calldata for it, while the `decide` that must carry it pays for every byte. Measured with the game
deployed uncapped (`review-t3/r41-a-g1-oversized-state.log`), such a reveal of a 256 KiB or 1 MiB state cost 4,693,280 or
31,195,818 gas, and the `decide` carrying it 4,511,992 or 19,430,872 under shanghai pricing but 10,510,160 or 41,967,440 under
EIP-7623's calldata floor (10 gas per calldata token, 40 per non-zero byte), 2.2 and 1.3 times the cheater's reveal. Ethereum
also caps a transaction's gas at 16,777,216 (2^24, EIP-7825, since the Fusaka upgrade), and the sizes in between show the
attack under both rules (measured for the next review, R43-3): with states of 448, 512, 576 and 640 KiB the reveal through a
contract cost 9,549,440 to 15,585,258 gas and fits that cap, while the `decide` carrying the state is charged 18,374,480 to
26,238,800 and does not (at 384 KiB both fit, at 704 KiB neither). Such a side makes settlement impossible to send, and the
game ends in refunds instead of in the loss of its bond, the outcome R4-M1 was fixed to prevent. A reveal sent directly
still cost more than the `decide` in every game measured (2 to 1,024 steps). The game now caps every proven state, so
`decide` carries at most three states of the cap's size.
The LOW findings: "ends in refunds" for a token that refuses the winner (the refund pays that side too, so it is refused as
well); the token rule written as "exactly `true`" where the code, like SafeERC20, reads the first word of a longer answer; the
decision event pinned only for a challenger's win, a refund refused for one side only, and settlement from the logs at index
0, each now tested; and an r4.2 summary that left changes out.

**What the fifth review found in r4.3 (fixed in r4.4).** A read-only review of the r4.3 changes found no HOLD, four LOW and
two GUESS, and judged the cap complete: every state `decide` can carry hashes to one that was proven, and so capped. The LOW
findings, all fixed: the contract header listed the honest side's hypotheses without the cap (a true state longer than the cap
cannot be proven, so the side whose trace holds one cannot move and loses on time); this section said the verifier's run on
three states of the cap's size was "measured above", which it was not (the toy verifier refuses any state that is not 32
bytes before doing any work); the r4.3 text said "a transaction's limit" without naming one, and its two measured sizes do not
straddle EIP-7825's cap (the sizes above were then measured); and the contract's statement that a token address without code
fails at the first balance read had no test (it now has one, and mutant D99). The GUESSes did not hold: the mutant that
deletes the cap is killed by the cap test, not by a compiler warning, and the gas table was rerun on r4.3 (its receipt names
the source's sha256). r4.4 changes only comments in the game: its deployed bytecode is byte-identical to r4.3's (the build
embeds no metadata hash). r4.4 itself has not been reviewed.

**The trust root is the verifier, not the game.** In this repository the verifier is `test/ToyVM.sol`: a 32-byte state carrying a
big-endian value, and a transition `value' = value * (1 + i % 2) + (i % 3)`. That is a real deterministic function, small enough to
read, so the tests dispute *real arithmetic* rather than a mock; it is not a model, an opcode set or an execution engine. A
production T3 deployment names a validity proof (T4) or a referee quorum. The game never decides whether the runtime or the model
is honest.

**Measured cost** (`contracts/bench/DisputeGas.t.sol`, run with `forge test --isolate` so that every call is its own
transaction; local EVM, shanghai rules, no L2 data fee). Each side commits to a tree holding every state it reveals, so the
proof depth is the real one for the trace length. A whole dispute, from `open` to `decide`:

| `steps` | proof depth | rounds | transactions | gas, all transactions | of which calldata | largest transaction |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 8 | 4 | 3 | 9 | 839,592 | 35,108 | 326,957 |
| 1,024 | 11 | 10 | 23 | 1,719,416 | 164,112 | 338,320 |
| 1,048,576 | 21 | 20 | 43 | 3,275,516 | 522,876 | 354,613 |
| 1,073,741,824 | 31 | 30 | 63 | 5,133,190 | 1,085,216 | 370,896 |
| 4,294,967,295 | 32 | 32 | 67 | 5,531,718 | 1,188,608 | 372,574 |

Measured on the v22 build (r22): 321 to 988 gas more per dispute than v21's game (r21: 839,271 to 5,530,730) and 42 gas
more in the largest transaction, with the same calldata. v21's game (r19) has the overtime reserves: 5,316 to 41,508 gas
more per dispute than v17 to v20.1's game (r18: 833,955 to 5,489,222) and 113 more in the largest transaction, with the
same calldata. v17's game differed from v16 r4.4 only by the `opener` immutable and its check in `open`; v16 measured 45
to 712 gas less per dispute than v17 and 20 less in the largest transaction.

The largest transaction is `open` (it proves two states, publishes them and writes the claim). Cost grows with the logarithm of
the trace length: from 8 to 4,294,967,295 steps the total grows by about 162 thousand gas per added round
((5,531,718 − 839,592) / 29), and a round is one reveal from each party. `steps` is a uint32, so a trace
longer than 4,294,967,295 transitions (an instruction-level trace of a large model is) needs coarser steps or a two-level game.

**Open, and not claimed:** an execution engine (the trace producer is out of scope), any cost model for producing a trace or a bond
size tied to job value, resistance to a well-funded actor opening many losing disputes (each costs a bond), and a bisection over
*encrypted* inputs (the T3 name promises it; nothing here does it). In the game alone the claim's terms are the
challenger's to choose: only an integration can check `startHash`, `outputHash` and `steps` against the job and its receipt.
Section 8.2 is that integration (v17). Without it, a claim on wrong terms is one the respondent cannot answer; it ends
unanswered, with only the challenger's own bond returned. The game alone also leaves four smaller gaps the second review named: the challenger
alone sets the bond, so a richer challenger can make a claim on correct terms too expensive to answer and stand recorded as the
winner of an unanswered claim (no money leaves the respondent); claim ids are free-form and first come, first served, so a
respondent can occupy an id before the challenger opens it; the refund branch pays both sides in one call, so with a token that
can refuse one recipient the other's refund stalls (an integration would credit balances and let each side withdraw); and a
verifier that reverts, or costs more gas than a transaction may use on some state, makes `decide` revert, which ends in
refunds. An
integration that derives the claim id from the job, sizes the bond against job value, and pays through withdrawals closes the
first three, and Section 8.2 does all three; the fourth is a requirement on the verifier (`IStepVerifier`). The state-size cap is a deployment parameter:
set too low, it refuses an honest trace whose states are longer; set too high, it lets a `decide` carrying three states of
that size, or the verifier's run on them, exceed a transaction. The calldata side is measured above; the verifier's run on
large states is not (the toy verifier refuses any state that is not 32 bytes before doing any work), so a deployment with
large states must measure its own verifier. Under Section 8.2 the cap comes from the trace specification.

### 8.2 Tier 3 bound to receipts (v20, `ReceiptDispute.sol`)

Rules T3-1 to T3-26 and HUB-X1, HUB-X4, HUB-X8, HUB-X9 in `SPEC-RULES.md`; claims C-RE-09, C-T3-01 to C-T3-22,
C-V20-09, C-V20-10, C-V20-12 to C-V20-14, C-V21-03 to C-V21-07, and the OPEN rows C-V20-02, C-V20-04 to C-V20-08 and
C-V20-11.

Section 8.1's game decides which of two committed traces takes a bad step, but every term of a claim there is the
challenger's: the input state, the disputed output, the length, the bond and the claim id. 8.2 derives every term from the
receipt the hub settled and the request it answers, binds each claim to the challenger that opens it, and applies the
outcome to the receipt, to the attester's stake and to the charge the hub holds. It closes
C-RE-09 and the second review's findings R4-L1 (refund in one call), R4-L4 (the challenger sets the bond) and R4-L5
(free-form, first-come claim ids). Since v20 it also closes V19-O4 to V19-O8 and V19-O10 to V19-O11, and since
v20.1 V20-O9 and V20-O12 (Section 12).

**Commitment.** A tier-3 request names the runtime class the dispute contract's trace specification models and
a finality window at least as long as its minimum challenge window. Its receipt has exactly one attester, the executor, and
carries, as one leaf of its `evidenceRoot`, a `TraceLeaf{traceRoot, steps, specId, finalStateHash}`: the Merkle root over
the states of its execution (the leaf of state `i` is `keccak256(uint32 i || state)`, as in 8.1), the number of steps, the
specification and the hash of the final state. The hub has the leaf and its path checked at settlement; the dispute
contract records the leaf and publishes it in `TraceCommitted`, so a receipt no game could be played over is never settled,
a challenger finds everything it needs except the trace itself, and only that leaf can be disputed, whatever else the
evidence holds.

**Units bounded by the trace (v22, M1; T3-20).** A trace specification reports `stepsPerUnit()`, read once when the
dispute contract is built. When it is nonzero, `checkTrace` refuses a receipt with `units > ceil(steps / stepsPerUnit)`
(`UnitsOverTrace(requestId)`), right after the empty-trace check and before any money moves. A specification that
reports zero leaves units unbound, as in v21.
- Both QVM specifications report 1000, so a one-step trace buys one unit: an attester may charge less than its trace
  allows, never more.
- Tier 3D (deferred trace, below) is bounded the same way when its trace is supplied.

**A prefix claim voids a padded trace (v22, M2; T3-21).** Each trace specification gains `isFinal(state)`, true
exactly for the specification's final states — QVM v1: HALTED and FAULT; QVM v2: HALTED, TRAP and FAULT — a malformed
state is not final, and the function never reverts; a tier-3 receipt's `steps` must be the index of its trace's first
final state. `challengePrefix(o, h)` requires `0 < h < steps` (`BadPrefix`), charges the same bond as `challenge`, and
derives its claim id from `D_T3_PREFIX = keccak256("cif17/t3-prefix")`, the receipt, the root, the challenger and `h`,
so a prefix claim never collides with an output claim and claims at different `h` are distinct. The game's `openPrefix`
requires the challenger's state at `h`, proven against its own root, to be final (`NotFinal`). The respondent answers
with its own states 0 and `h`, and the output-commitment check is skipped for a prefix claim: if its state at `h` is
final it loses at once with cause `CAUSE_PADDED` (6) — both bonds go to the challenger and the receipt is voided as on
any won claim — and otherwise the ordinary bisection decides over `[0, h]`, with the respondent's state at `h` as the
upper bound. Silence concedes through `forfeit`. Output claims never call `isFinal`: an honest receipt (first final
state at `steps`) beats any prefix claim, because the challenger's final state at `h < steps` cannot follow from
honest steps.

**Terms derived, not chosen.**

| Term | 8.1 (challenger chooses) | 8.2 (derived) |
| --- | --- | --- |
| claim id | any bytes32 | `keccak256(D_T3_CLAIM, hub, requestId, rootChallenger, challenger)` |
| receipt | none | the full receipt, accepted only if its digest is the one the hub stored |
| defending root, steps | the respondent's answer; the challenger's number | the trace leaf the receipt was settled with |
| input state | the challenger's bytes | `spec.initialState(requestId, queryCommitment, paramsDigest, modelRoot)` |
| disputed output | the challenger's hash | `finalStateHash`; to defend, state `steps` must also open to the receipt's `outputCommitment` |
| bond B | the challenger's number | `max(minBond, unitPrice * maxUnits * bondBps / 10_000)` of the request |
| state cap | a constructor parameter | `spec.maxStateBytes()` |

**The deferred trace (v22; T3-22).** A deployment may name a second trace specification at construction,
`deferredSpecId` (refused when it equals the eager `specId`, `BadParams("deferred spec")`); with none configured only
the eager id is accepted and the rules below are inert, so a deployment without tier 3D behaves exactly as before. When
it is nonzero, a trace leaf may name either specification, and the root is then checked against the profile it names: a
zero trace root is valid exactly on the deferred id, a nonzero root exactly on the eager one (`BadTraceRoot`). A zero
root is a leaf no game could yet be played over — the trace does not exist at settlement and is built only after a claim
exists, which is the point of tier 3D (Section 8.4 measures its cost: minutes and gigabytes per input). M1's units
bound applies to a deferred receipt the same way, when its trace is supplied.

**Binding the root (v22; T3-23).** A claim of a deferred receipt is 3D exactly while no root is bound yet
(`deferredSpecId != 0` and the claim's `rootDefender` zero). While no root is bound, only the receipt's attester may
answer such a claim, through `bindAndDefend(claimId, root, first, last)`, which refuses any other caller
(`NotAttester`) and a zero root (`NotBound`), stores `root` as the bound root for every claim of the receipt, emits
`RootBound`, and answers the game with it in the same call: an answer that reverts undoes the binding, so no outsider
can freeze a root against an honest attester. Once a root is bound, every later claim of the receipt answers with the
bound root, and any nonzero root argument is refused (`AlreadyBound`), so a bound root is never replaced. A claim whose
binding is missed settles at `T*`, and a receipt still LIVE at that point ends INDETERMINATE, never VALID: a deferred
receipt can only be defended through the bound root.

**Recovery to the requester (D5′).** `challenge(o)` opens a claim in one transaction. The claim id is
`keccak256(D_T3_CLAIM, hub, requestId, rootChallenger, challenger)` with the caller as `challenger`, so a transaction
that copies a public opening opens its own claim, funded by itself, and never takes over the honest one; two challengers
with the same root play two claims, each funded by its own opener, and the same challenger cannot open a second claim
with the same root (once the receipt and window checks pass and its `2B` is paid in, the game refuses it as
`ClaimExists` and the whole call reverts). The liability's `R`
(the request's challenge bond, `bondFor`) is the requester's **recovery bonus**. The first winning claim settled while
the receipt is LIVE and before `T*` discharges `L` once: the bond
contract pays `L` into the dispute contract, which credits `I + R` to the requester the hub recorded for the request and
`K` to the burn address (v20.1 D9), and the whole held charge `C` is credited back to that requester, which so receives
`C + I + R`; `RequesterRecovered(requestId, requester,
refund, indemnity, recovery)` is emitted once. The payee is read from the hub's request when the receipt settles, so
which address challenged, when it opened, its claim id and the order in which games finish cannot redirect any of it.
Every winning challenger, the first or a later one, gets back the `2B` it paid and no part of `R`. The receipt's money
is final at that first winning `settle`: nothing waits for the last claim or for `close`. A winning claim settled at or
after `T*` finds the receipt already INDETERMINATE (below): its challenger gets its `2B` back, the requester its charge,
and nothing is discharged or burned. A won claim shows that the defense lost the game, which includes a defense that
did not answer in time (V20-O11). What D5′ does not do is in **Open, and not claimed**.

**Statuses and the horizon (D4, D6).** A tier-3 receipt has one of four statuses — LIVE (1) from settlement, VALID (2),
INVALID (3), INDETERMINATE (4) — and an `unsafe` flag; `statusOf`, `unsafeOf` and `tStarOf` expose them, and `heldOf`
returns the charge held for the receipt. Settlement freezes the absolute horizon
`T* = settledAt + finalityWindow + G`, where `G = maxDuration(steps) + settleGrace`, the game's own bound
`maxDuration(steps) = answerWindow + 2 * rounds * turnWindow + decisionWindow + respondentOvertime + challengerOvertime`,
and `rounds = ceil(log2(steps))` for the receipt's step count; it never moves (v21 D16). `T*` lies at least
`settleGrace` after the last second at which any game of the receipt can be decided: the ordinary windows of one game
add up to `answerWindow + 2 * rounds * turnWindow + decisionWindow`, each side's late moves together spend at most its
own reserve, and a converged game's grace is the larger of the two reserves left, so lateness and grace together never
exceed both reserves (`forfeit` can end a game whose deadline has passed at any later time, but a
`settle` at or after `T*` changes no receipt state). `close(id)` is open to anyone, accepts only a LIVE receipt and reverts
`WrongStatus(id, status)` for any other status (none, VALID, INVALID or INDETERMINATE), so a second `close` reverts; on a
LIVE receipt it reverts `TooEarly` before `T*`. A LIVE receipt that is unsafe, has an unsettled claim, answers a
request the hub tainted on equivocation evidence, or — in a deployment with a registry — has an incomplete watch,
undrawn or a seat left empty (T3-26, below), becomes INDETERMINATE: its `L` is released, the held charge goes back to
the requester, and nothing is burned. A LIVE receipt that is safe, untainted, with no live claim and, where a registry
is named, a complete watch is finalised as VALID. A
`settle` at or after `T*` first ends a still-LIVE receipt the same way, while the claim is still counted live, so the
order of `settle` and `close` cannot change the result; a claim settled after that pays only its own bonds and changes
no receipt state. An INVALID receipt needs no `close`: its money moved at its first winning `settle`. A no-winner game
marks the receipt unsafe only while it is LIVE: an unsafe receipt is never final, and it closes INDETERMINATE at `T*`.

**Money.** Tier 3 runs only on a hub with a bond contract. A tier-3 receipt settles only if its attester has
`L = I + R + K` of free stake and keeps the bond contract's `liveFreeFloor` free once `L` is reserved (v20.1 D12; zero
unless the deployment sets one); the bond contract reserves `L` for this receipt alone, and the hub moves the receipt's
charge to the dispute contract, which holds it as `escrow` instead of paying it out. A deployment with
assigned watchers (v21 D14, below) also reserves `W` for each of the receipt's `k` watch seats, so its
receipts need `L + k * W` of free stake, and `liveFreeFloor` beyond it. With `E = unitPrice * maxUnits`
the request's escrow, `C = unitPrice * units` the charge
and `B` the challenge bond:

- `I = E * indemnityBps / 10_000`, credited to the requester when `L` is discharged;
- `R = B`, the recovery bonus, credited to the requester with `I`;
- `K = max(minPenalty, E * penaltyBps / 10_000)`, credited to the burn address in the same discharge and sent on by
  `burn`;
- `C` is held by the dispute contract as `escrow`, with `fee = C * feeBps / 10_000` and `payout = C - fee`.

`I` is a share of the whole escrow `E`, not of the charge, so a receipt that uses few units can carry a liability larger
than its payment. The unused part of the escrow, `E - C`, is credited to the requester by the hub at settlement, as for
every tier. The challenger pays `2B`: its own bond and the defender's, fronted, so defending needs no money of its own,
only gas.

Each row is a claim settled before `T*`. A `settle` at or after `T*` first ends a still-LIVE receipt as INDETERMINATE
(above); on a receipt that is no longer LIVE, every outcome makes only the claim's own credits, in the challenger's and
the attester's columns, and changes nothing else.

| Game outcome | Receipt | Challenger is credited | Attester | Requester |
| --- | --- | --- | --- | --- |
| the defender wins (decided, or the challenger missed a move) | a LIVE receipt stands (`L` stays reserved and the charge stays held); any other is unchanged | `B` (the front); of its own `B`, `B * defendBps / 10_000` goes to the attester the receipt names and the rest is burned | `B * defendBps / 10_000`, whatever address the challenger uses | nothing |
| the challenger wins on a LIVE receipt (decided, the defender missed a move, or nobody answered) | INVALID; `L` is discharged once and the whole held charge goes back | `2B` | loses exactly `L` from its bond | `C + I + R`, all credited here (`I + R` discharged from the bond) |
| a further challenger wins on an INVALID receipt | unchanged; one `L` per receipt | `2B` | nothing more | nothing more |
| no winner (converged and unsettled, or `Undecidable`) | a LIVE receipt stays LIVE and becomes unsafe, never final; an INVALID receipt is unchanged | `2B` | nothing | nothing |

Every credit is written here and withdrawn by its owner; `burn` pays the burn address's credit, which nobody else can
touch. Since v20.1 the discharge passes through credits too: in the winning `settle` the bond contract transfers `L`
here, `settle` counts it as arriving and reverts `TokenMisbehaved` if it did not, and the dispute contract credits
`I + R` to the requester and `K` to the burn address (D9). A credit's owner that the token refuses therefore blocks
only its own payout (its `withdraw`; the burn address's `burn`): the receipt becomes INVALID, `L` leaves the bond and
`K` is credited to the burn address at the winning `settle`, whatever the token would do with a payment to the
requester. A token that refuses the transfer of `L` into this contract still makes that `settle` revert (Section 9).
No challenger receives any part of `R`: every winning challenger is credited `2B`, however many win and in whatever
order they settle.

**Defender's share.** When the receipt stands, the attester the receipt names is paid `defendBps` of the losing
challenger's own bond, and the rest is credited to the burn address. It goes to the named attester, not to whoever made the
defending moves: moves are open to anyone, so paying the mover would let a challenger defend against itself and recover its
bond. `defendBps` is below 10,000 (the constructor refuses 10,000 or more), so a challenger that challenges its own receipt
recovers at most that share of its own bond and loses the rest, and the share is paid whatever addresses the challenger
uses: the address-equality exceptions of v17 to v19 are gone. A claim won in time (while the receipt is LIVE, before
`T*`) costs the attester exactly `L` of its bond in the same way: `I + R` is credited to the requester the hub recorded
and `K` to the burn address, whatever addresses challenge, and the held charge goes back to the requester, so the
attester is never paid
for the receipt. An attester that is also the requester gets `C + I + R` back and so loses exactly `K` per invalid
receipt, whether or not it also challenged; against any other requester it loses `L` and the payment. A defense nobody
makes loses: data availability of the trace is the attester's obligation for the window, as a rollup proposer's is.

**Finality and stake.** `finalize` refuses, and `isFinal` answers false, while a tier-3 request has a live claim: a claim
may open only inside the finality window, but a game can outlast it. `canFinalize` is true for a LIVE receipt that is not
unsafe, has no live claim, answers a request the hub has not tainted and, in a deployment with a registry, has a
complete watch (T3-26), once the window is over; it is also true for a
receipt already closed as VALID, so `finalize` succeeds after `close` finalised it, and `onFinal` leaves a VALID receipt
alone. It is false for a receipt closed INVALID or INDETERMINATE, and `isFinal` answers false for any tainted request
whatever the receipt's status. A lost game taints the request exactly as equivocation evidence does, so its result never
becomes final. A game with no winner leaves the receipt LIVE and unsafe: it can never become final, and it closes as
INDETERMINATE at `T*` (V19-O7 closed). A receipt with live claims cannot become final until each is settled, and then
only if no game left it unsafe and the hub has not tainted it; at `T*`, `close` ends a receipt that still has a live
claim as INDETERMINATE, which is never final. From `T*` anyone can close the receipt without settling every claim, so
nothing a claimant does can hold the money open past it. `T*` is a time, not a transaction, and it does not decide
validity: an integrator reads four separate things, the adjudication cutoff (`tStarOf`), the money status (`statusOf`),
validity or revocation (`isFinal`, which later equivocation evidence can turn false without moving money, V19-O9), and
the reason a claim ended (`outcomeOf`, RE-12).

The stake at risk is `L`, with assigned watchers also each watch seat's `W` (below), and nothing else. `L` is reserved
when the receipt settles and ends exactly once: `discharge` on the first winning claim settled while the receipt is
LIVE and before `T*` (one payee, the dispute contract, which credits `I + R` to the requester and `K` to the burn
address), `releaseReservation` at VALID or at INDETERMINATE. Reserved stake is never withdrawable and never reachable
by a generic slash, so a fault costs the attester at most `L + k * W` however many claims win against the receipt (`L`
without watchers), and exactly `L` when the first win is settled in time, plus `W` for each watch seat that proves its
own win. The dispute contract refuses to be created unless the hub has
a bond contract (`BadParams("no bond")`) that does not name it a slasher (`"slasher"`, v20.1 D13) and names it the
reserver (`"not the reserver"`), and unless `minBond` and `minPenalty` are positive and at most `MAX_AMOUNT` (`"bond"`,
`"minimum penalty"`, v20.1 D11) and `bondBps` at most 10,000 (`"bond share"`, v22 M2), so no deployment can accept
tier-3 receipts whose liability could not be booked or whose amounts could overflow.

**Assigned watchers (v21 D14, V20-O8).** A deployment may name a `WatcherRegistry` and fix `k` watch seats per receipt
(1 to 3), a bounty `W` per seat, a draw delay `delta` in blocks, an upper bound `blockSeconds` on its block time and a
commitment window `C` in seconds; with no registry every rule above is unchanged. Watchers bond the payment token in the registry. Their stake is kept in a checkpointed sum tree, so a receipt's draw weights only stake bonded at or
before the block the receipt settled in and not asked out (an unbond request removes the weight at once). Since v22 the
registry's constructor takes a minimum first bond (a zero minimum is refused, `ZeroAmount`): a deposit that would start
a bond from zero is refused below `minFirstBond` (`BondBelowMinimum`) — the first, and also one made while the whole
bond is asked out and its slot is still held, so a dust deposit cannot revive a slot after `withdraw` — an unbond is
refused when it would leave a bond above zero but below the minimum, while a full exit is never refused by it — and a
slot is taken at a watcher's first weight write, the most recently freed slot being reused first, last in first out (`SlotTaken`), and freed again by the `withdraw` that takes the
bond to zero (`SlotFreed`), so a full registry recovers whenever any holder exits completely and no dust holder can keep
a slot. The slot and watcher checkpoint histories are never reset across a handover: a previous holder's weight stays
readable at past blocks, and the draw for a settle block `B` seats the holder of the slot as of `B` even if the slot has
changed hands since — `slotAt(who, b)` and `occupantAt(slot, b)` read who held what when, and their searches compare at
full width, so a block number of 2^64 or above is after every entry, not a wrapped early one (T3-16, T3-17, v22). Settling the
receipt opens its watch and reserves `W` for each seat under its own id, `keccak256(abi.encode(requestId, "watch",
i))`. Anyone may call `draw(requestId, header)` after block `settleBlock + delta` and within the 256 blocks after it — or
the 8,191 blocks after it when the EIP-2935 history contract is accepted (below, T3-24) — passing that block's
RLP-encoded header; the registry checks that the header hashes to the block's `blockhash`, or to the history
contract's stored hash once `blockhash` no longer reaches the block, and takes the header's `prevRandao` field
(EIP-4399) as the beacon. Since v22 (T3-26) the draw is also refused with `DrawTooLate` when `block.timestamp + cMin >
commitDeadline` — checked before the mode-specific checks, in both modes — so no seat is drawn with less than `cMin`
of the commitment phase left. That field is the beacon chain's RANDAO mix after the previous
block: consensus fixes it, so the block's builder cannot choose it (as it could the block's hash), and each beacon
proposer before it can only propose or skip, one bit of influence each. With `delta >= 2` (the constructor refuses less)
at least one proposer's reveal falls after the stake snapshot, so the attester could not know the beacon when it
committed its trace or when the snapshot was fixed, unless it held every proposer from `settleBlock` to the block
before the draw block.
The draw fills the seats by stake-weighted sampling without replacement: a watcher already seated is redrawn, at most
16 times, and a seat still empty stays empty. Since v22 (T3-26) the watch is also a condition of the receipt's validity:
a watch is complete exactly when all of its `k` seats are filled — the registry's `complete` is `tStar == 0 || filled ==
k`, with no `drawn` conjunct, since `filled` grows only inside the draw and an opened watch has `k >= 1` — `canFinalize`
requires a complete watch, and a deployment with no registry is unchanged. The header beacon exists on Ethereum L1: an OP Stack block's field 13 is the `prev_randao` of its L1 origin, which the sequencer picks within its drift window, and an Arbitrum block's packs its send count and L1 block number, so the zero check (`NoBeacon`) does not detect a rollup. v22 gives such a chain a second beacon, the VRF variant below (T3-25), and a deployment that wants watchers on a chain without one can also turn them off, as in v20.

**The EIP-2935 late path (v22; T3-24).** The draw's 256-block window ends where `blockhash` ends: the hash of the draw block is only reachable for 256 blocks. EIP-2935 keeps the last 8,191 block hashes in a system contract at the fixed address `0x0000F90827F1C53a10cb7A02335B175320002935`. The registry accepts that address only when its code is the EIP's own runtime — a keccak check against a constant; neither the address nor the codehash is configurable, since an address one could point at an attacker's hash source would let the caller supply any header and so any beacon. With the history contract accepted, the draw window extends from `drawBlock + 256` to `drawBlock + 8191`: the registry reads the history contract only when `blockhash(drawBlock)` is zero, by a static call that must return exactly 32 bytes — a revert, a shorter return, or a zero hash is `BadHeader` — and a header that does not hash to the stored value is one too. A draw block the fork never filled (its slot still zero) gets `BadHeader` throughout the extended window, so it keeps the 256-block window. The path is a liveness margin, not a security change: the same header is proved against the same hash, so the beacon's bias is unchanged, and a draw after `T_c` is useless because no seat can commit anymore.

**The VRF beacon for rollups (v22; T3-25).** A deployment for a rollup may switch the beacon once, before any watch can exist: `setBeacon` is the deployer's alone (`NotDeployer`), refuses a registry already wired to a dispute contract (`AlreadyWired`) and a second call (`AlreadyBeacon`), names the Chainlink VRF v2.5 coordinator — fixed for the registry's life, since a coordinator that could be replaced later would let the deployer fulfil any word — and refuses a `vrfLead` at or below `cMin` (`BadVrfLead`), because a word arriving at `drawDeadline` would leave no moment at which the draw is legal. `setBeacon` creates a subscription the registry owns and adds itself as the only consumer; anyone may fund the subscription through the coordinator, nothing transfers or removes anything on it, and its owner can still drain it. At settlement the registry makes exactly one VRF request for the watch — the request is made only from `open`, and a second `open` reverts `WatchExists`, so no function can re-request — and skips it, leaving the watch terminal with no seats (`VrfUnavailable`), when the commitment deadline is too near to leave the word its `vrfLead`. `rawFulfillRandomWords` accepts only the coordinator (`NotCoordinator`) and is ignored, without a revert, when the request is unknown, the word is already set, the watch is closed, or the word is later than `drawDeadline` (`T_c - vrfLead`, or zero when `T_c <= vrfLead`, a case whose request is always skipped): a late or duplicate callback wastes gas but cannot re-roll the draw or brick the receipt. The stored beacon is `keccak256(abi.encode(word))`, `draw` ignores the header, and on Arbitrum (`arbClock` set in `setBeacon`) the registry's checkpoint keys use `arbBlockNumber`, the L2 height, because there `block.number` is the L1 height shared by many L2 blocks and a checkpoint keyed to it would take stake bonded after settlement, when the operator may already know the word. The trust assumption the rollup bound rests on becomes: the VRF operator neither withholds the word nor colludes with the sequencer — and under v22's completeness rule (T3-26) a withheld word no longer leaves the receipt unwatched and paid: it ends the receipt INDETERMINATE. The draw is one-shot, and a drawn
watcher cannot withdraw before the receipt's `T*`. A watch seat
that checks the receipt and finds a fault seals, before `T_c = settledAt + (delta + 256) * blockSeconds + C`, a
commitment to its own trace root and to that root's leaf at an index the beacon chose (none when `steps = 1`). No
claim of any kind, the requester's included, opens before `T_c` (`CommitPhase`): before `T_c` no root, path or
intermediate state is on chain to copy, and after it the commitments are closed. When a watch seat's claim is won,
anyone may call the registry's `claimSeat(claimId, salt, state, path)` while the receipt is INVALID and before `T*`, even if another
claim made it INVALID first; for that reason a drawn seat, and nobody else, may still open a claim on an INVALID
receipt, so a liar cannot shut the seats out by making its own receipt INVALID through an alias at `T_c`. Since v22 (the S1 split) `claimSeat` lives on the registry, not the dispute contract: it reads the claim's state through the dispute contract's view, and if the reveal opens the seat's commitment and the claim's root holds `state` at the seat's index (the leaf is recomputed from the index, so no other index's leaf can stand in), it credits the seat's watcher `W` in the registry's own credit ledger and discharges `W` from the attester's bond into the registry once per seat, through the dispute contract's `seatMoney(id, i, take)` — callable only by the registry (`SeatNotPayable`) and able to end that seat's reservation only, never the receipt's liability — the balance checked so the bond loses exactly what the registry's ledger gains, the call reverting `TokenMisbehaved` otherwise and changing nothing. The watcher withdraws its credits from the registry (`withdrawCredit`, `NothingToWithdraw` when they are zero); the registry's solvency is that its balance covers its bonds plus its credits. The payout is kept out of `settle`, so a won claim settles for its
`2B` without the reveal and nobody can void a seat's bounty by settling first. A claim won because the defense did not
move pays `W` like one won on a step, since a liar could otherwise strip every seat by staying absent; under censorship
an honest attester can therefore lose `L + k * W` (V20-O11). At or after `T*` anyone may call the registry's `closeWatch(requestId)` (it reverts `UnknownWatch` for a receipt the registry has no watch for and `TooEarly` before `T*`, and a second call changes nothing), which
releases every seat reservation still held when no seat was paid, and otherwise discharges each unpaid seat's `W` into the registry through `seatMoney`, as above, and shares it: each paid seat's watcher is credited `floor((k - n) * W / n)` and the attester the remainder of the division, which is below `n` (T3-19); a seat that wins alone ends with `k * W`, and a seat whose claim won but never opened its commitment shares nothing. `close` and finalisation release only `L`, so a VALID receipt keeps `k * W` reserved until `closeWatch`. No seat is paid by `claimSeat` at or after `T*`, and every seat's reservation is its own, so `closeWatch` and a late `settle` never touch the same reservation. The registry emits `WatchClosed`. A receipt whose draw nobody calls keeps no seats; since v22 (T3-26) its watch is incomplete, so it ends INDETERMINATE at `T*` — the attester is not paid, the charge is refunded and nothing is burned — and `closeWatch` with no paid seat releases every reservation, as in v21, where the same receipt became VALID and its attester was paid. A dead draw no longer falls on the requester: it gets its charge back, though no final result, and the attester loses its fee. The checkpoint proves only that the leaf is in the seat's own root, not that the seat
computed anything: its one job is to stop a seat from reusing a root it did not build. The constructor refuses a
deployment whose minimum challenge window is not longer than `(delta + 256) * blockSeconds + C`, so every receipt has
time after `T_c` to open a claim and a full game before `T*`; since v22 it also refuses a registry whose `cMin` is not
strictly below the commitment window (`BadParams("cMin")`, T3-26). `blockSeconds` must bound the real block time, or
the time left to commit shrinks. Since v22 the six term getters `watchK`, `watchW`, `drawDelay`, `drawSpan`,
`commitWindow` and `bondBps` are gone: the constructor emits them once, as `Terms(bondBps, watchers, k, w, drawDelay,
drawSpan, commitWindow)`, in the deployment's receipt; a watcher reads its terms from that event, a contract reads the
bond through `bondFor(p)`, and `watchers()` keeps its getter (T3-1, v22). The economic claim is in Section 9; what it does not do is in **Open, and not claimed**.

**Measured** (`bench/ReceiptDisputeGas.t.sol`, every call its own transaction, local EVM, shanghai rules; v22 with
assigned watchers off, forge 1.5.1, recorded 2026-11-17 against `ReceiptDispute.sol` `6637973b...`,
`DisputeBisection.sol` `c4f91636...` and `InferenceHub.sol` `719752bd...`; where a figure changed since v21, r21's
follows it): settling a tier-3 receipt costs 823,654 (r21: 823,588) gas and a tier-1 receipt 467,809 (r21: 467,857). A
dispute over an 8-step trace costs 1,557,211 (r21: 1,556,112) gas in 12 transactions when the receipt lies and 1,492,893
(r21: 1,491,820) in 12 when it is honest; its largest transaction is `challenge`, 659,053 (r21: 658,954) and 659,043
(r21: 658,902), because since v21 a claim keeps the challenger's root for the seat payout (D14). A 120-step trace costs
2,071,831 (r21: 2,070,856) and 2,007,609 (r21: 2,006,096) in 20 transactions; the 89-step QVM v1 trace 4,048,839 (r21:
4,047,731) and 3,998,871 (r21: 3,997,763) in 20; the 7,135-step QVM v2 trace 6,608,436 (r21: 6,606,994) and 6,558,480
(r21: 6,557,038) in 32. The winning `settle` of the 8-step dispute, which books the fault, costs 197,802 (r21: 197,780);
since v21 every `settle` reads the game's three-field `outcomeOf` instead of copying its whole claim. The requester then
collects `C + I + R` with one `withdraw`, 59,105 (r21: 59,095), and a challenger its bonds with one, 42,005 (r21:
41,995). The other paths: `close` on a VALID receipt nobody challenged 87,501 (r21: 87,354) and on one that stood 70,401
(r21: 70,254); `close` at `T*` with a claim still unsettled 79,854 (r21: 79,793); a `settle` after that close 76,550
(r21: 76,540); `hub.finalize` 138,296 (r21: 138,006); a no-winner `settle` 87,720 (r21: 87,710); a second winner's
`settle` 76,562 (r21: 76,540); `reportEquivocation` 258,734 (r21: 258,662) inside the window and 261,466 (r21: 261,594)
after finality. The game alone, over `bench/DisputeGas.t.sol`'s traces: 839,592 (r21: 839,271) gas at 8 steps and
5,531,718 (r21: 5,530,730) at 2^32 - 1 steps in 67 transactions, largest 372,574 (r21: 372,532). With watchers on
(`test/D14.t.sol`, `test/SeatPool.t.sol` and `test/S5D1.t.sol` under forge's gas report, the gas of the call without the
21,000 base or calldata, the largest over the suites' calls): `draw` costs up to 693,856 (r21: 408,141), `commit` up to
53,658 (r21: 53,604), the registry's `claimSeat` up to 180,948 (r21: 149,073) and its `closeWatch` up to 117,047 (r21:
82,854); a watcher's `deposit` costs 504,816 to 1,448,034 (r21: 1,352,241) and `requestUnbond` up to 1,016,499 (r21:
1,013,646), because each writes a checkpoint at the watcher's leaf and its 16 ancestors in the sum tree. Code sizes on
r69's bytes (`design-v22/SIZES-V22.txt`): `InferenceHub` 23,965 bytes, 611 under the limit (r67: 24,068; r69 changes no
hub byte); `ReceiptDispute` 23,839 (r67: 23,784), its initcode 46,932 (r67: 46,877) bytes, 2,220 under EIP-3860's
limit; `WatcherRegistry` 20,772 (r21: 12,288); `DisputeBisection` 13,386 (r21: 11,335); `DefenderSeat` 1,832;
`AttesterBond` 8,060; `AnchorSetRegistry` 13,650 (r68: 12,725), 10,926 under the limit, its initcode 17,449 (the r69
window, lock and offence record). The hub reads the registry through one private call site per view (`_anchor`, `_roster`,
`_headSequence`), 699 bytes less than the same code without them, which was 88 over the limit.

**r68's gas** (`bench/GAS-RECEIPT-T3.txt` re-recorded 2026-12-04 against `InferenceHub.sol` `3f8cf3a4...`; r67's
receipt was recorded 2026-12-03 against `28d84dca...`; `bench/HUB-GAS-REPORT.txt` and r67's figures for it were
recorded the same day on both trees). Settling a receipt costs 15,540 to 15,545 gas less at every tier: 453,364 at tier
1 (r67: 468,909), 471,281 at tier 2 (r67: 486,826) and 809,918 at tier 3 (r67: 825,458), and 16,030 less with sixteen
packed payees: 813,628 (r67: 829,658). When the head is past the request's `maxAnchorLag` (these benches use 0), `request` now stores
the anchor floor in the storage slot settlement used to create. It also reads the registry's head sequence instead of
copying its head record, which only a tier-2 request still reads, for the roster size: a tier-1 request costs 330,298
(r67: 338,097) and a tier-2 one 375,635 (r67: 351,528). `reportEquivocation` costs 1,977 more, for the two bounds it reads:
287,751 inside the window and 290,587 after finality (r67: 285,774 and 288,610). `challenge` costs 532 more (659,867
in the 8-step dispute with a lying receipt) and `hub.finalize` 970 more (139,266), because `requestOf` returns two more
fields.

**An end-to-end run on a devnet (v21, A', outside the suite).** Under a preregistration that fixed five gates
before the run (`design-v21/RESULTS-A-PRIME.md` names it and its six addenda), five roles ran this release's contracts on
a local devnet, no process serving two of them: a deployer, a static file server, the attester, a watcher and a keeper.
Of 20 tier-3 requests, 10 were honest and 10 false: 4 with a false trace, 3 whose output commitment is not their trace's
final state, and 3 that over-report their units, at positions drawn by a seeded generator before the run. Two more
requests carried an equivocation and a published output that differs from an honest trace. The watcher was given only
the published bytes and the chain. All five gates passed. The watcher challenged all 7 false receipts the contracts can
judge and none of the 10 honest ones; each of the 7 ended INVALID (4 by a played game, 3 by ANSWER_TIMEOUT) and each
honest one VALID. The 3 over-reported receipts were not challenged: in v21 no watcher could see over-reported units, because no rule bound units to work. Since v22 (T3-20, above), when the specification says so, units are bound to steps: a receipt that over-reports beyond `ceil(steps / stepsPerUnit)` is refused at settlement, so no watcher needs to see it, and A′'s three over-reported receipts would now not settle — each charged the request's cap of 200 units for a 101,619-step trace, whose bound is 102. Within the bound, units are not policed: a trace padded past its final state raises the bound, and M2's prefix claim (T3-21, above) makes that padding challengeable. The bound limits what a trace can charge; it does not prove that the trace was the work the requester wanted. That is the game's job. The
equivocation evidence tainted its request, which closed INDETERMINATE, and slashed the one signer common to both
receipts; the receipt with the different output lost by ANSWER_TIMEOUT. The run took 242 transactions; the median time
from publication to challenge was 206 s on a shared host, a process time and not a latency result. It measures no
public chain, no real enclave, no network of watchers and no adversary that delays or censors transactions.

**Open, and not claimed.** No execution engine produces a trace; the toy specification is arithmetic. The specification
must be exact (`ITraceSpec` inherits `IStepVerifier`'s requirement). Encrypted execution is not addressed: the
specification needs a public query. A defense is paid only by the defender's share, so `B * defendBps / 10_000` must
exceed the cost of a defense for griefing to cost the griefer more than the defenders. A result can be final only after
every game over it has ended; a receipt with a game still live at `T*` closes INDETERMINATE and never is. Only the
executor's stake answers for a false trace: the quorum that signed the receipt appraised attestation evidence and could
not check a trace. Since v20, stated plainly:

- no bounty for an independent discoverer: only the requester the hub recorded and, with assigned watchers (v21 D14),
  the receipt's drawn watch seats are paid when a claim is won; any other honest challenger gets its `2B` back and
  nothing more. Without watchers, watching receipts pays only through the requester, and a requester that does not
  check, and hires nobody who does, has no protection from the liability. With them, a false receipt nobody wins a
  claim against it in time still becomes VALID and its attester is paid — since v22 (T3-26) only when its watch is complete; an incomplete watch ends it INDETERMINATE and its attester unpaid: the seats bound how often lying pays (Section 9),
  not whether a given lie is caught. A liar that leaves no honest watcher seated (it holds every seat the capped draw
  fills; probability at most `s^k` for a share `s` of watcher stake, empty seats included) faces only the requester; a
  liar that controls the last `c` beacon proposers before the draw block chooses
  among `2^c` beacons, and one that controls every proposer from `settleBlock` to the block before it knows the beacon
  when the snapshot is fixed; the seats are public once drawn and can be bribed. Since v22 (T3-19) a seat that deviates alone takes the whole pool, so silencing every honest seat costs a liar with `a` seats `(k - a) * (k * W / (1 + a) - c_d - c_w)`, and with none `k * (k * W - c_d - c_w)`; that must exceed what a lie gains; a party that checked can leak the fault off chain before `T_c`; the checkpoint does not prove that a seat computed anything; and no seat is
  fined for silence (V20-O8);
- the equivocation slash reaches only free stake. While an attester has a live reservation it must keep
  `liveFreeFloor` free, so evidence reported then finds at least that much unless a slash already took it; but the floor
  is one pool per attester, not one per receipt or per offence, a first report can sweep it, and with no live
  reservation there is no floor (V20-O2, narrowed by v20.1 D12);
- an honest defense is not passive: someone must answer and make each of the defender's later moves within its ordinary
  window plus what is left of the defender's overtime, call `decide` within the decision window plus the larger reserve
  left, and call `settle` before `T*`, and claims on the same root from several addresses multiply the work (V20-O6).
  The overtime tolerates a delayed honest defense up to `respondentOvertime` in total per claim (v21 D16);
- a won claim is not proof of a wrong result: a defense that is not on chain in time loses like a wrong one, so a
  requester and a challenger who can keep every defense of an honest receipt off the chain until a deadline passes take
  `I + R` of its attester's stake, and `K` of it burns (V20-O11);
- a LIVE receipt tainted only by equivocation evidence closes INDETERMINATE at `T*`: its attester loses its fee and none
  of its stake, and the requester gets the charge back. Since v21 (D15a) only evidence in which some address signed both
  bundles taints a settled tier-3 receipt, and that address loses the free stake the first report finds, once per offence (V20-O2,
  V20-O4). Evidence from two disjoint quorums slashes nobody and leaves the receipt to its game: it can no longer deny an
  honest receipt its finality, and a false receipt contradicted only by such evidence still becomes VALID unless someone
  wins a claim against it in time (V20-O8). Disjoint evidence still voids an open request of any tier (V20-O7,
  narrowed). Evidence reported after the receipt closed VALID leaves the money where it is and, where it taints, only
  makes `isFinal` false (V19-O9);
- `indemnityBps` and `penaltyBps` are capped at 10,000, so some incentive targets are out of reach (V20-O5).

### 8.3 A real trace specification: QVM v1 (v18, `QvmTraceSpec.sol`)

Normative text: `qvm/QVM-SPEC.md`, as this tree ships it: the vectors pin it by `spec_sha256`
(`vectors/qvm-vectors.json`, `vectors/qvm-digit.json`) and a test compares that with the file. Sections 1-8 are
normative, and revision 5's status says they are unchanged from revision 2.
Revision 5 changes one non-normative paragraph of section 10: the longest trace performs at most 32 x (2^32 - 1)
multiply-accumulates, about 137 billion (revision 4 divided by 32), and a compiled trace is bounded far lower by
section 9's layout. This section summarises it. r64 added one paragraph to section 4 after revision 5's
status: `xoff` and `woff` carry a consumer precondition that decoding does not enforce, and each reference
compiler's `emit_dot` refuses a wider offset. v17's trace
specification was a toy, arithmetic over a 32-byte state. QVM v1 is an exactly specified integer machine whose
arithmetic instructions are the operations of 8-bit quantized inference, so a tier-3 receipt can now commit to the
execution of a real (small) neural network, and a dispute over it ends in an on-chain check of one real operation.
Since v22, `ITraceSpec` additionally requires `stepsPerUnit()` and `isFinal(state)` (T3-20, T3-21, Section 8.2); QVM v1 reports 1000 steps per unit, and calls a state final when its status is `HALTED` or `FAULT`. `IStepVerifier` is unchanged; the game and the dispute contract gain the units bound and the prefix claim described in Section 8.2, and the hub is unchanged.

**Machine.**

- **Memory:** 2^24 words of 32 bytes under a depth-24 positional Merkle tree (`leaf = keccak256(0x00 || w)`,
  `node = keccak256(0x01 || l || r)`). The model image is the left half and the request region the right half, so the
  initial state's root is `node(modelRoot, queryCommitment)`.
- **Instructions:** a 32-byte word holds an opcode, three address fields (each one the opcode uses is below 2^24; each
  one it does not use is zero) and immediates. There are four:

  - `HALT L`: the output is the first `L` bytes of word `a`.
  - `COPY`.
  - `DOT`: adds the exact sum over 32 signed int8 pairs of `(x + xoff)(w + woff)`, with signed 16-bit offsets, to one
    int32 lane, keeping the low 32 bits.
  - `REQUANT`: TensorFlow Lite's double-rounding `MultiplyByQuantizedMultiplier`, then a zero point and a clamp, from 8
    int32 lanes to one of the word's four 8-byte blocks.

  Every other opcode faults, and a fault is final.
- **Arithmetic:** taken from gemmlowp's `SaturatingRoundingDoublingHighMul` and `RoundingDivideByPOT`, TensorFlow
  Lite's double-rounding `MultiplyByQuantizedMultiplier` and its int8 fully-connected kernel. The sources are pinned by
  commit and sha256 in `research/QVM-SOURCES.md` (copies in `research/upstream/`).
- **States:** a 37-byte header (status, pc, root), followed by the instruction word at pc and the three operand words it
  names, each with its 24-sibling path: 3,237 bytes, or 837 for a fault, or the 37-byte header alone for INIT. For a
  fixed QVM version and a complete header `(status, pc, root)` those bytes are unique unless keccak256 has a
  collision: the length is fixed per status, and a second accepted path for one word under one root is a collision,
  so each state has one encoding and the verifier needs nothing but the two states. The status field is load bearing
  exactly once: INIT shares `(pc 0, root)` with its successor, so `verifyStep` also refuses an INIT successor;
  revision 1 missed this, and the author found it while writing the verifier.

**What runs on it.** Int8 multilayer perceptrons in TensorFlow Lite's convention. The demonstration is a 64-32-10
classifier trained on the UCI optical digits (CC BY 4.0). Its int8 version classifies 95.33% of the 1,797 test digits
correctly, against 95.10% for the float model it came from. It compiles to 89 instructions, so a run is 89 steps. On each
of the ten sample digits, the machine's output equals both an integer forward pass and the trainer's own int8 logits.

**Evidence** `[S]`.

- 17 Solidity tests whose expected values are derived by hand from the specification.
- A second implementation in Python (`qvm/qvm.py`), written from the specification alone by a different author:
  arithmetic (with three whole REQUANT instructions whose results were derived by hand), decoding, empty-subtree hashes,
  whole runs, a fault, 40 wrong successors and 2 true ones. Seven Solidity tests compare the verifier with it
  (`QvmVectors.t.sol`).
- Six tests play whole tier-3 disputes through the hub over QVM traces: the generated network, and the real digit
  (`QvmT3.t.sol`). In the digit's dispute the lying executor claims that a "0" is a "6"; the game converges on its one
  false step at index 10, taints the receipt and discharges the executor's liability (Section 8.2). A lying challenger
  against the honest receipt loses its bond. Two more tests check each liar's trace on its own: exactly one of its steps
  fails verification.
- Mutants Q01 to Q52 of the verifier in the contract mutation probe, and mutants R01 to R30 of the Python reference, each
  run through the reference's own checks and the Solidity comparison (results in `VERIFICATION.md`).

**Measured** (`bench/QvmGas.t.sol`, `bench/GAS-RECEIPT-QVM.txt`; every call its own transaction, local EVM):

| `verifyStep` out of | gas | of which calldata |
| --- | --- | --- |
| INIT | 160,690 | 51,924 |
| COPY | 317,598 | 101,900 |
| DOT | 339,616 | 103,460 |
| REQUANT | 337,588 (r21: 337,556) | 103,148 |
| HALTED (to itself) | 212,224 | 102,176 |

A whole dispute over the digit's 89-step trace takes 7 rounds, withdrawals included, under the v20 money rules
(Section 8.2):

- when the receipt lies, 20 transactions and 4,048,839 gas;
- when the challenger lies, 20 transactions and 3,998,871 gas (the attester withdraws its share).

The largest transaction is `challenge` (745,166 and 745,104), and `decide`, carrying three 3,237-byte states, costs
650,772 when the receipt lies and 667,888 when the challenger does. The toy dispute with the same number of rounds (120
steps, 20 transactions) costs 2,071,831 and 2,007,609 gas, so a QVM dispute costs about twice as much. Calldata is about
half of the difference: 1,071,760 gas against 102,200 and 102,404.

**Open, and not claimed.**

- QVM v1 runs only fully connected int8 layers with ReLU: no softmax, normalization, attention, lookup tables, loops or
  branches. It cannot run a transformer; QVM v2 (Section 8.4) can.
- Memory is 512 MiB, and a trace has at most 2^32 - 1 steps.
- The trace producer is a Python interpreter of the specification. No GPU kernel produces these traces, and whether
  an int8 GEMM on real hardware matches `DOT` bit for bit is untested.
- The model image and the input must be public.
- Agreement with the float model is approximate; exactness holds only between a trace and the specification.

### 8.4 A transformer's operations: QVM v2 (v19, `Qvm2TraceSpec.sol`)

Normative text: `qvm2/QVM-SPEC.md`, as this tree ships it: the vectors pin it by `spec_sha256` (`vectors/qvm2-vectors.json`,
`vectors/qvm2-vectors-columns.json`) and a test compares that with the file; sections 1 to 8 are normative. Revision 7 states
the value of the output domain tag `D_OUTPUT` in section 1, which section 7 used without stating it, and records in
section 12 that neither the prototype nor v19's tiny transformer needed round-to-nearest requantisation. Neither
change moves a verdict, a state or a vector case. r64 added one sentence to section 4 after revision 7's
status (its "changes wording only" describes revision 7's own change): a row of 32-bit lanes that WIDEN
consumes has a width that is a multiple of 8, and no opcode masks the lanes of a partial one. This section
summarises it. Paths inside it are relative to the design tree, `paper/v19-design`. In this tree, its `review-rev5/` is
`review-qvm2/`, its `QVM2-DESIGN.md` and `NOTES.md` are in `qvm2/`, and `qvm2-proto/` keeps its name.

QVM v1 (Section 8.3) is unchanged apart from the two functions v22 adds to `ITraceSpec`, and its verifier is unchanged. v2 is a second trace specification behind the same `ITraceSpec`, so the hub is unchanged too; the game and the dispute contract change only by v22's rules, all stated in Section 8.2, among them the game's prefix claim (T3-21) and the completeness rule (T3-26). QVM v2 also reports 1000 steps per unit, and its `isFinal` is true for a state whose status is `HALTED`, `TRAP` or `FAULT` (T3-20, T3-21).

**What v2 adds.** v1 can run an int8 multilayer perceptron, not a transformer. v2 adds what a small transformer needs:
I-BERT's integer GELU, softmax and LayerNorm (Kim et al., 2021), built from short steps over four signed 64-bit lanes,
and TensorFlow Lite's int8 residual add.

- **Thirteen new opcodes, seventeen in all.**
  - WIDEN and NARROW move values between the int8, int32 and int64 views.
  - ADD, MUL, SHR, SHLV and CLAMP work lane by lane.
  - RMAX and RSUM reduce a row into one lane, and SPLAT copies that lane into all four.
  - ISQRT and RECIP have results defined by an inequality.
  - ADDRQ is the residual add. Its parameters are in a fifth operand word, named by an address field that v1 kept
    reserved.
- **Every instruction word v1 accepts is a v2 word with the same effect**, so a v1 program and model image run
  unchanged. Their traces differ, because a v2 state carries five slots.
- **TRAP, a new final status.** An instruction that decodes, but whose arithmetic is undefined on its operands, ends the
  run in TRAP instead of wrapping silently. Examples are an overflow, a negative square root, or the reciprocal of a
  number that is not positive. FAULT still means a word that does not decode.
- **States.**
  - A RUNNING or HALTED state is a 37-byte header followed by five 800-byte slots: 4,037 bytes. The slots are the
    instruction word and the four operand words it names, each with its Merkle path.
  - FAULT is 837 bytes; INIT and TRAP are 37.
  - As in v1, given `(pc, root)` these bytes are unique unless keccak256 has a collision, and the verifier needs only
    the two states.

**What runs on it.** A transformer classifier with one block, width 32, 8 tokens and 4 classes. Its task is to name
the token, among four, that occurs most often in a seeded random sequence. It was trained and quantized to the contract
`tiny/TINY-INT-SPEC.md`. Both its float and its integer form classify all 2,000 test sequences correctly. Compiled, it is
an image of 7,582 words, and every inference takes 7,135 steps.

**Evidence** `[S]`.

- **Two implementations.**
  - The specification's author wrote a Python reference, `qvm2/qvm2.py`.
  - A different author wrote the Solidity verifier from the specification alone, seeing neither the reference nor its
    vectors. 29 Solidity tests are that author's own.
  - `Qvm2Vectors.t.sol` replays the reference's vectors against the verifier: 177 decoding cases, 397 execution cases
    (158 of which trap), 10 initial states, 71 true and 56 false transitions, and 5 outputs.
- **The tiny transformer three ways** (`tiny/COMPARE.md`). The three authors did not see each other's code.
  - The trainer's integer model, the compiler's program on the reference machine, and the compiler author's direct
    reading of the contract agree on all 2,000 test sequences, and none traps.
  - One whole run on the reference machine, with its Merkle memory, checked each of its 7,135 transitions with the
    reference's `verify_step`.
  - A fourth author's reader accepts the range record that the image carries. It refused each of 36 images in which one
    bit of that record was flipped.
- **Whole tier-3 disputes through the hub over that trace** (`Qvm2T3.t.sol`).
  - In one, the liar's trace changes the last write of the classifier's word, so its answer differs.
  - In the other, it lies at a softmax reciprocal in the middle of the trace, at step 3,726.
  - Each time the game converges on the one false step, taints the receipt and discharges the executor's liability.
  - A lying challenger against the honest receipt loses its bond.
- **Mutants.** The 93 mutants `Q2.*` of the verifier are in the contract mutation probe. 45 mutants of the Python
  reference are each run through the reference's own checks and the vector comparison. Results are in
  `VERIFICATION.md`.
- **Two read-only review rounds by two model families** (`review-qvm2/`).
  - The first read revision 5, in four slices.
  - The second read the Solidity verifier, in three slices with five reports.
  - Revision 6 rewords four places after the second round. No code changed.

**Measured** (`bench/Qvm2Gas.t.sol`, `bench/GAS-RECEIPT-QVM2.txt` and `GAS-RECEIPT-QVM2-MID.txt`; every call is its own
transaction, on a local EVM):

| `verifyStep` out of | gas | of which calldata |
| --- | --- | --- |
| INIT | 194,679 | 64,448 |
| COPY, the cheapest RUNNING step | 385,910 | 126,816 |
| DOT | 410,240 | 127,596 |
| RECIP | 389,371 | 126,756 |
| ADDRQ, the dearest | 574,298 (r21: 573,914) | 127,728 |
| HALTED (to itself) | 258,765 | 126,660 |

A whole dispute over the 7,135-step trace takes 13 rounds and 32 transactions, withdrawals included, under the v20
money rules (Section 8.2):

- when the receipt lies at the last write, 6,608,436 gas, of which 2,212,920 is calldata; when it lies at the
  reciprocal, 6,606,308;
- when the challenger lies, 6,558,480 gas (6,556,352 over the second fixture).

`decide`, carrying three 4,037-byte states, costs 770,822 when the receipt lies at the last write and 787,938 when
the challenger lies, and 740,596 and 757,712 over the second fixture. It is the largest single transaction only
when the challenger lies over the first fixture; in the other three runs `challenge` is, at 774,641, 774,641 and
774,633, because since v21 it also stores the challenger's root (Section 8.2). v1's digit dispute takes 7 rounds, 20
transactions and 4,048,839 gas, so a trace 80 times longer costs 1.6 times as much: the rounds grow with the logarithm of
the trace's length, and the states do not grow at all.

**At a larger scale (v20, measured).** A two-block integer transformer of width 64 over 16 tokens — twice the tiny
model's width, blocks and tokens, 14.24 times its trace — compiles to a 105,334-word image and runs 101,619 steps per
input. Three implementations written by different authors agree on all 2,000 test inputs (`v20-evidence/s2/`):
the model author's integer reference, the compiler author's program executed on the specification's Python reference,
and the native Rust engine. Through the hub and the dispute contract of Section 8.2, a receipt that lies at the last
write loses in 17 rounds and 40 transactions, 8,093,112 gas, the largest transaction 781,347; a lie at a softmax
reciprocal in the middle of the trace loses in 16 rounds, 38 transactions, 7,778,630 gas
(`contracts/bench/GAS-RECEIPT-QVM2-SMALL.txt` and `-SMALL-MID.txt`; on the r16 contracts, before the v20 money rules,
8,122,975 and 7,809,888, `v20-evidence/s3b/`). The trace is 14.24 times the tiny one and the whole dispute costs
22% more, because the rounds grow with the logarithm of the trace's length and
each round verifies one step whatever its size.

**At millions of steps (v20, measured outside the suite).** A random-weight model of width 128 over 32 tokens, compiled
by the same compiler, runs 902,885 steps per input with three blocks and 2,099,813 with seven. In a work copy of the
r16 contracts with six tests per length added, a receipt that lies at the last step loses in 20 rounds, 9,253,684
gas, and in 22 rounds and 50 transactions, 10,026,508 gas, the largest transaction 856,065 (`v20-evidence/s3c/`). From
7,135 steps to 2,099,813, 294 times longer, the dispute costs 51% more and its largest transaction 1.75% more. The test
harness, not the chain, set the limit at this length: forge holds whole traces in the test's memory. This measurement
ran before the v20 money rules of Section 8.2; on the 7,135-step trace the same benchmark costs 35,187 gas less on this
release's contracts when the receipt lies and 110,876 less when the challenger does.

**A two-level commitment, measured off-chain (v20).** Committing to checkpoint states and playing a second game over one
segment's steps would cut what a challenger must publish. On the same 101,619-step trace a lazy checkpoint root over
41-byte headers equals the flat per-state trace's root at every checkpoint (2,272 checks, 0 mismatches), costs 3.4 to
4.3 times less than the flat pass, and a digest-leaf variant makes each reveal about eight times smaller at +1.7% hash
cost; the two-level option lands within one round of the flat one (`v20-evidence/s5a/`). None of this is on chain yet,
and the segment game's memory snapshot must be priced before it can be.

**A published classifier, measured (v21, outside the suite).** A 4.4-million-parameter prompt-injection detector,
published with its own blocking threshold (`marklkelly/bert-tiny-injection-detector`, a BERT-tiny of two blocks of width
128 over 128 positions), was transcribed into an integer model and compiled to v2 under a preregistration that fixed
four gates before any measurement (`design-v21/RESULTS-C-PRIME.md`, `design-v21/C-PRIME-EVIDENCE-SECTION.md`). Three
hold. On a held-out set of 1,000 inputs, read once, the source blocks with a false-positive rate of 1.35% and a recall
of 94.2%; the integer model is right on 96.6% of them against the source's 96.5% (McNemar's exact p = 1.0), never
traps, and blocks slightly more at the same threshold (recall 96.25%, false-positive rate 3.08%). Its 3,054,307-word
image runs 3,040,522 steps per input and gives the integer model's exact output on all 1,038 held-out and edge inputs.
The fourth gate, a committed cost at most 10 times the native model's, fails: at the 95th percentile the native int8
model takes 2.85 ms per input, the machine 14.48 s (5,081 times) before any trace is built, and building the trace root
180.0 s (63,160 times, over five inputs) and 12.8 GiB at peak, on a shared host whose load rose during the trace runs.
The embedding lookup is input conversion, off the trace, and no dispute over this trace has been played through the
contracts. A receipt that commits its trace root at settlement therefore costs minutes and gigabytes per input on this
path; that is the measured case for answering exactly and natively at settlement and building the trace only when a
claim is opened.

**Open, and not claimed.**

- **The models are small.** The largest trained one is the BERT-tiny classifier above, two blocks of width 128, and
  the machine runs it thousands of times slower than its native model; the others are two blocks of width 64 over 16
  tokens and one block of width 32. The 2,099,813-step model has random weights and was disputed only to measure cost
  at length. A trained
  model of real size is unmeasured. The design projects
  221,952 DOT steps and 11,277 other steps per token through one block of width 768 **[design]**
  (`qvm2-proto/QVM2-PRIMITIVES-RESULTS.md`, with SHLV in the softmax).
- **Traces come from an interpreter or from a second implementation of the specification**, not from a hardware
  accelerator: the native engine (`v20-evidence/engine/`) agrees with the Python reference on every vector and on all
  2,000 small-model sequences, but whether a GPU's or an NPU's integer kernels match v2's steps bit for bit is untested.
- **The compiler supports widths that are multiples of 4 but not of 8 only partially:** it refuses `d % 8 != 0` rather
  than compiling it, and that gap is recorded, not fixed, in `v20-evidence/s2/results/B2-RESULTS-B2.md`. A later
  session compiled such widths (`d = 12` and `d = 20`, 200 inputs, 0 mismatches) and fixed a LayerNorm
  round-half-to-even defect it found on the way; neither belongs to this release's evidence, and the compiler this
  release measured is byte-unchanged.
- **The model image and the input must be public**, as in v1.
- **I-BERT's integer GELU, softmax and LayerNorm approximate their float versions.** Exactness holds only between a
  trace and the specification. The tiny model's integer and float forms agree on its test set; that is a property of
  this model, not of the method.
- **The verifier was written from revision 5.** Revisions 6 and 7 changed wording only. The source in this tree differs
  from the one reviewed (`c5744e18…`) only in its header comments: the `@notice` names revision 7, and the `@dev` no
  longer says a program is as long as its trace. No code line changed.

### 8.5 T4, a proof of the machine's output

#### 8.5.1 The statement

A T4 claim is: **`output` is the output of the machine specified by `specId`, started on the query committed by
`queryCommitment` with the image committed by `modelRoot`,
run to its first final state, and that state's status is the specification's success status (HALTED for QVM v1,
item 3 below).**

Four properties of this sentence are normative.

1. *The machine, not the engine.* The claim is about a transition function a specification defines (`ITraceSpec`), not about
   any GPU, driver or serving stack. For a transformer served by a real engine the claim says nothing; making the engine's
   arithmetic a specification is the work T4 does not do.
2. *The specId picks the machine.* The relation is parametric in `specId`: QVM v1 (`keccak256("cif18/spec/qvm/v1")`,
   `538f87c1…`) is the first instance and QVM v2 (`qvm2/`, rev 7) is the second. A proof for one specification cannot
   settle a request that names another, because `specId` is a journal word that the settlement compares with its own pin
   (`T4-2`).
3. *The first final state.* "Run to its first final state" means the machine is executed one transition at a time from the
   initial state, and the run stops the first time the specification's `isFinal(state)` (Section 8.2) answers true. A run that stops
   earlier has no output; a run that continues past the first final state proves a different statement and its step count
   gives it away (`T4-6`). The success status for QVM v1 is HALTED; a FAULT state is final but carries no output, and the
   guest produces no receipt for it (Section 8.5.6).
4. *The commitments are the protocol's own.* `modelRoot` and `queryCommitment` are the hub's and the trace specification's
   encodings (`CifTypes.requestId`, `Merkle`, the `specId`'s `initialState`); `outputDigest` is `keccak256(output)`, where `output` is
   what Section 7's `outputCommitmentOf` commits — for QVM v1, the HALT instruction's immediate slice `A[0..L)` —
   so the on-chain `outputCommitment` is `keccak256(abi.encode(D_OUTPUT, requestId, outputDigest))` — the hub's own
   `CifTypes.outputCommitment`, unchanged, `D_OUTPUT = keccak256("cif15/output")` = `dc8ddd97…`.

#### 8.5.2 The journal

The guest writes one journal, the public output of the proof. It is exactly `abi.encode` of ten static values, 320 bytes,
in this order:

| word | field | type | bound to |
| --- | --- | --- | --- |
| 0 | `tag` | `bytes32` | `keccak256("cif18/t4/journal/v1")` |
| 1 | `chainId` | `uint256` | `block.chainid` at settlement (`T4-2`) |
| 2 | `settlement` | `address` | the contract that will settle (`T4-2`) |
| 3 | `requestId` | `bytes32` | `CifTypes.requestId(settlement, requester, nonce)` (`T4-1`) |
| 4 | `specId` | `bytes32` | the settlement's immutable pin (`T4-2`) |
| 5 | `modelRoot` | `bytes32` | the request's `modelRoot` (`T4-2`) |
| 6 | `queryCommitment` | `bytes32` | the request's `queryCommitment` (`T4-2`) |
| 7 | `paramsDigest` | `bytes32` | the request's `paramsDigest` (`T4-2`) |
| 8 | `outputDigest` | `bytes32` | `keccak256(output)` (`T4-5`) |
| 9 | `steps` | `uint64` | the first final index (`T4-6`) |

`journalDigest = sha256(journal)` (SHA-256, not Keccak-256; erratum 36). The tag is versioned because the journal is the one thing that cannot be changed
without invalidating every verifier pin a deployment fixes: a v2 journal with, say, a trace root is a new tag and a new image.

Three things are deliberately **not** journal words, and each has a reason on the record:

- **The guest's own image id.** A program cannot hash its own image id into its journal: the image id is the hash of the ELF
  that would contain those bytes. The binding lives where it can be checked — the receipt's claim carries the image id
  (`ReceiptClaim` hashes `imageId` with the journal digest), the verifier's selector and verifying key fix the claim format,
  and the settlement contract compares its immutable `imageId` with the one it gives the verifier (`T4-4`).
- **The verifier's identity.** It is the contract's immutable pin, checked by `EXTCODEHASH` on every settlement (`T4-4`), and
  named in the anchor set's role-3 leaf so a consumer can compare the two before requesting.
- **An anchor-set digest.** The pin is not governance-scoped inside the settlement: the contract's immutables *are* the
  policy, and rotating them means deploying a new contract and a new leaf (Section 8.5.9). A consumer that wants a
  governance-scoped pin compares the deployed tuple with the leaf it trusts before it sends a request.

#### 8.5.3 The comparison table

Settlement decodes the journal, re-encodes it, and requires the re-encoding to equal the bytes it was given (`T4-3`), so a
word with non-canonical padding cannot be smuggled in. It then compares, in this order:

| journal word | compared with | refusal |
| --- | --- | --- |
| `tag` | `keccak256("cif18/t4/journal/v1")` | `BadJournal` |
| `chainId` | `block.chainid` | `WrongChain` |
| `settlement` | `address(this)` | `WrongSettlement` |
| `requestId` | the `requestId` the settlement derived at request time | `UnknownRequest` |
| `specId` | the settlement's immutable `specId` | `WrongSpec` |
| `modelRoot`, `queryCommitment`, `paramsDigest` | the stored request's fields | `RequestMismatch` |
| `outputDigest` | `keccak256(output)` from calldata | `OutputMismatch` |
| `steps` | metering only (`T4-6`), not compared | — |

`chainId` and `settlement` are defence in depth: `requestId` already commits to both through
`CifTypes.requestId(address(this), requester, nonce)`, but a journal that names another chain or another contract is a
proof of another settlement's statement, and the comparison is two words.

The verifier call is next: `EXTCODEHASH(verifier)` must equal the immutable `verifierCodehash`, and a `staticcall` of
`verify(seal, imageId, journalDigest)` must succeed and return no data (`T4-4`). A revert, a false answer, a wrong
codehash and a malformed return are all refusals; the settlement never lets a verifier's own revert escape as an
undifferentiated failure, because a caller must be able to tell a bad proof from an unknown request.

#### 8.5.4 The pin

A T4 deployment pins, as immutables set in the constructor:

| immutable | meaning |
| --- | --- |
| `verifier` | the Groth16 verifier contract for one proof system and one trusted setup, deployed as an immutable contract; never a router or a proxy, which can be upgraded under a pin |
| `verifierCodehash` | `EXTCODEHASH(verifier)` at deployment, re-checked at every settlement |
| `imageId` | the canonical guest image id of the `specId` interpreter: `0x93d80d3a…dc055` in VERIFICATION §r71 and §r73 |
| `specId` | the trace specification the guest implements |
| `validUntil` | the last second at which this tuple is accepted (`T4-7`) |
| `stepsPerUnit` | metering, `1000` for both QVM specifications (`T3-20`) |

Two spellings of the image id occur in the evidence, and only one verifies. The canonical id is
`0x93d80d3a668dd83bf36fcb7beced2e8e8186705940a5c53589746bf34fbdc055`. `wrap.json`'s `image_id`
`3a0dd8933bd88d667bcb6ff38e2eedec5970868135c5a540f36b748955c0bd4f` is the per-4-byte reversal that `digest_hex`
prints; it is not the value to pass to the verifier (erratum 37). `t4/test/T4OnChainVerify.t.sol` pins both: the
canonical id verifies, and the reversed spelling reverts.

The role-3 anchor-set leaf names `(verifier, verifierCodehash, imageId, specId, validUntil)`. The settlement does not read
the registry: its pin is the contract's own bytes, which is the stronger statement, and the leaf exists so that a consumer
can check the two agree before it pins the settlement address in its own logic.

`validUntil` exists because a proof system's soundness is a moving target, not a constant: RISC Zero 3.1.0 fixed five
soundness and zero-knowledge issues, including one that let a single valid receipt make an arbitrary claim acceptable
(`GHSA-g6qg-9j8p-7j87`). A receipt produced under a verifier whose window has closed is refused, whatever it proves
(`T4-7`).

#### 8.5.5 Settlement: its own contract, because the hub cannot take a fourth tier

`InferenceHub` refuses any tier but 1, 2 and 3 (`_checkParams`, `T4-1`), its initcode margin is 611 bytes, and it has no
verifier call path. Widening it would change the bytes of the contract every other tier is tested against. So T4 settles
through `T4Settlement`, a separate immutable contract with its own request and escrow, and the hub is untouched.

`request` takes `(modelRoot, queryCommitment, paramsDigest, maxUnits, unitPrice, deadline, prover)`, pulls exactly
`unitPrice * maxUnits`, and derives `id = keccak256(abi.encode(D_REQUEST, block.chainid, address(this), msg.sender, nonce))`
— the hub's own derivation, so the id space has the same shape under a different contract address. `settle(id, output,
seal, journal)` pays `min(units, maxUnits) * unitPrice` to `prover`, refunds the rest to `requester`, stores the
`outputCommitment` and the `steps`, and emits the output digest. Anyone may relay a settlement: the proof is
self-authenticating, so the relayer adds liveness, not trust. After `deadline` anyone may refund the escrow to the
requester (`T4-8`).

The economics are the hub's: the requester sets `unitPrice` and `maxUnits`, the escrow is exactly their product, and the
charge is bounded by it. The difference is what the money buys — not an attestation that someone ran something, but a
proof that the run happened, which is the only thing the contract can check by itself.

This edition ships the contract, its tests and a real verifier deployment under `t4/`: `t4/src/T4Settlement.sol`,
the 36 control-flow tests, two on-chain verifier tests and three matching-parameter settlement tests. A genuine
RISC Zero seal settled against the vendored Groth16 verifier on a local EVM, and a one-bit-corrupted seal reverted
`BadProof` (C-T4-03, VERIFICATION §r73). The deployment is 1-of-1; `k`-of-`m` remains a deployment composition
(`T4-9`). The proof is of the specified QVM's output, not of a transformer or of a TEE attestation appraisal.

#### 8.5.6 The first final state, and why a FAULT is not a deliverable

The guest runs the machine and stops at the first state where the specification's `isFinal` answers true. For QVM v1 that
is HALTED or FAULT (`T3-21`). A FAULT state carries no output, and Section 7's `outputCommitmentOf` returns 32 zero bytes
for it (the reference's `output_commitment_of`); so the guest produces a receipt only for HALTED, and reports a FAULT
run as a failed run with no receipt.
That is not a gap in the proof: it is the statement's own boundary. A requester that wanted "prove to me it failed" is
asking for a different journal (status, not output), which a later tag can carry.

`steps` is that first final index, so the step count is part of the proven statement. A prover cannot pad a short run into
a long one, or stop before the machine is final, and still settle: the settlement compares `steps` with nothing, but the
*guest* computed it, and the guest's image is pinned. The contract's only use of `steps` is metering: `units =
ceil(steps / stepsPerUnit)`, `steps >= 1`, and `units <= maxUnits` (`T4-6`). A requester who sets `maxUnits` too low gets
no settlement and a refund at the deadline; the guest will not run past the step budget it was given.

#### 8.5.7 What it does not buy

- **Nothing about a GPU engine.** The proof is about the specified machine. No engine on real hardware produces a QVM v1
  trace, so a T4 claim is about an execution the interpreter performed, and the specification is the interface.
- **No confidentiality.** The journal is public and the seal is public; with private weights the prover must run inside an
  enclave, which is where the hardware assumption moves — from "the enclave executed honestly" to "the enclave kept the
  weights and witnesses secret". Both are assumptions; they are not the same one.
- **No model quality.** The leaf's `modelRoot` commits to weights; whether they are good is not a proof question.
- **No better security than the proof system and the guest.** A soundness bug in the proof system, a wrong reading of the
  specification, or a compiler bug that changes the ELF makes a valid receipt a proof of the wrong statement. The image id
  pins the ELF, not the sentence the ELF ought to implement.
- **No trace dispute.** A T4 output is final as proven. There is no game over the run: if the guest's reading of the
  specification is wrong, the remedy is a new `specId` and a new image, not a bisection. T3 remains the only tier with a
  game, and T3 remains the only tier where a wrong answer can be punished after the fact.

#### 8.5.8 Relation to T3, and no T3 claim in this edition

T3 is optimistic: one attester runs, and anyone may dispute the committed trace. T4 is succinct: one prover proves, and
the chain checks. They are independent; a request picks one, and neither is a wrapper around the other. This edition makes
no claim that a T4 proof can be attacked by a T3 game, and it does not put the run's trace root in the journal: that would
make every step carry up to 24 hashes for a game no request in this edition can open. A later journal tag can add it, and
the guest can compute it, when a T4-plus-dispute design is priced.

#### 8.5.9 Proof systems, versions and the k-of-m extension

RISC Zero 3.1.0 is the first proof system, on its own Groth16 verifier with the trusted setup for image
`v2026-10-20.1`; SP1 v6.10.0 is the second candidate. A receipt from another version does not verify, and must not be
mistaken for one that does, so every record of a T4 proof names the proof-system version, the image id, the verifier
codehash and the trusted setup.

The journal is proof-system agnostic: `(tag, chainId, settlement, requestId, specId, modelRoot, queryCommitment,
paramsDigest, outputDigest, steps)` says nothing about how the proof was made. A `k`-of-`m` settlement over independent
proof systems therefore needs no journal change: it needs `m` `(verifier, codehash, imageId, seal)` tuples and a threshold,
and the same ten words in every journal. That is the recorded answer to a proof system's soundness failure (`T4-9`), and
the reason the tag, not the field list, is the compatibility boundary.

## 9. What is cryptographic, what is economic, what is trusted

**Cryptographic (holds against anyone who cannot break keccak-256 or secp256k1):** requests, receipts, anchor sets and
leaves are bound by digests; every field the consumer committed to is compared on chain; a quorum signature cannot be
forged, truncated, padded or re-read (`SIG-*`, byte-flip fuzz over every byte of a signed report); a report cannot be
replayed to another chain or deployment; two conflicting signed receipts or anchor sets are exposed by anyone who holds
them; money is conserved: for tiers 1 and 2 the hub's balance is open escrow plus unclaimed credits (an invariant test
fuzzes request/settle/refund/withdraw/equivocation sequences), and for tier 3 the charge the hub would have paid out is
held by the dispute contract and paid only to the treasury, the attester or the requester (Section 8.2).

**Assumptions the guarantee rests on:**

1. *Hardware/vendor:* the TEE and GPU attestation roots are honest and unbroken (v14 compromise classes C1 to C11). A single
   broken enclave key lets a malicious operator produce a validly attested wrong answer. Recent physical and interposer attacks
   on TEE memory encryption are the reason T2 and the audit policy exist; they are not a reason to ignore the assumption.
2. *Oracle quorum:* at most f of n roster members are faulty. Safety of "the evidence was valid" needs one honest signer in the
   f+1; uniqueness (that two conflicting receipts do not both reach a quorum of q signers) needs every two quorums to share an
   honest signer, `2q - n > f`, that is `q > (n+f)/2`: 2f+1 when `n = 3f+1`, more for a larger roster (with `n = 7`
   and `f = 1` two quorums of 3 can be disjoint). The forwarder uses `f+1` (v14 open item O1). Since r40, direct mode
   settles a tier-2 receipt only with at least `t = (n+f)/2 + 1` signers, so under the fault bound two conflicting tier-2
   receipts cannot both reach `t` there; tiers 1 and 3 keep `f+1`. Otherwise v15 answers with detection, not prevention:
   any pair of conflicting signed receipts voids or taints the request (since v21, a settled tier-3 request only when
   some address signed both; otherwise its game decides, D15a), and that evidence needs only `f+1` signatures a side in
   either mode (V20-O7).
3. *Anchor-set governance:* the deployer's genesis is honest (Mode D), or Chainlink's DON configuration and the workflow owner
   are honest (Mode F). Publishing a bad model leaf is an attack the consumer can only prevent by pinning `modelRoot` and
   `anchorDigest` in its own logic.
4. *Model owner:* the leaf's `modelRoot` is a commitment to the intended weights. v15 cannot tell whether the weights are *good*.
5. *Determinism (T2):* k executors return one output only if the admitted runtime class makes the output a function of
   the request: a deterministic decoding policy (pinned through `paramsDigest`), and kernels whose results depend
   neither on the batch a request shares nor on the parallel layout the class allows; a quorum whose members run
   different device models also needs results that do not depend on the device. Greedy decoding alone does not give
   this: under bfloat16 and greedy decoding, one reasoning model's accuracy varies by up to 9% and its response length
   by up to 9,000 tokens with GPU count, GPU type and batch size (Yuan et al., arXiv 2506.09501). Inference engines now
   offer batch-invariant modes and kernels invariant to the tensor-parallel degree exist, while equal outputs across
   GPU models are so far one vendor's claim (`research/RELATED-WORK.md` §3). Admitting a class to tier 2 asserts the
   property; nothing on chain checks it, and the anchor set records no device model for a class (R70-O1). A class that
   lacks it costs liveness, not safety: when fewer than k executors agree, no receipt exists and the request is
   refunded at its deadline (Section 7.2).

6. *Proof system (T4):* the receipt is only as sound as the proof system and its trusted setup. A soundness bug makes a
   valid receipt a proof of a false statement, and no on-chain check can see that. RISC Zero 3.1.0 (2026-11-10) fixed five
   soundness and zero-knowledge issues, one of which let a single valid receipt make an arbitrary claim acceptable; the
   pinned verifier therefore carries a validity window (`T4-7`), and two systems in a `k`-of-`m` settlement is the
   recorded direction (Section 8.5.9), not a nicety.
7. *Guest correctness (T4):* the image id pins the ELF, not the sentence the ELF ought to implement. A wrong reading of the
   specification, or a compiler that changes behaviour, produces a valid proof of the wrong statement. The recorded
   evidence is the vectors and mutants the guest's Rust core was tested against, and — where one exists — an independent
   implementation that agrees byte for byte.
8. *Confidentiality (T4, private weights):* the proof is public. With private weights the prover must run where the weights
   and witnesses stay secret, which is a hardware assumption about confidentiality rather than about execution. No
   enclave is part of this edition's evidence.
9. *Time (T4):* the pin is a tuple with a validity window, and a receipt after `validUntil` is refused. Rotation is a new
   contract deployment and a new leaf; a consumer that pins the settlement address inherits the window it chose.

**Economic (enforced since v16, within limits):** an attester or publisher stakes in `AttesterBond`, and equivocation
evidence seizes the free stake of a key that provably signed two conflicting payloads. The rule is deliberately narrow:
only a signer of **both** quorums is slashed, because a signer of one side alone may be honest; the two quorums may be
disjoint, and then nobody is slashed and the request is merely voided or tainted (since v21 a settled tier-3 request is
not tainted either: its game decides, D15a). Since v20 the hub's split is fixed:
the payee's share of each proven signer's free stake rounds down and the remainder burns (`equivocationBurnBps`, never
zero), so the whole stake never returns to the offender whatever address receives the rest; since v20.1 the registry's
publisher slash takes the same split (Section 5.1; V20-O10 closed). The stake stands behind every signature for
as long as it stays free, money the owner has asked to withdraw is not covered, and reserved stake is out of the
slash's reach by design, so the equivocation deterrent is the free stake the attester has when the evidence is
reported, at least the bond contract's `liveFreeFloor` while any of its reservations is live unless a slash already
took it (V20-O2, narrowed by v20.1 D12). Since v17 a tier-3
receipt also stakes its single attester behind its trace, and since v20 the stake at risk is exactly the receipt's
liability `L = I + R + K`, reserved from settlement until the receipt ends (discharged by a winning claim, released at
VALID or at INDETERMINATE): a game won against the receipt and settled while it is LIVE and before `T*` makes it
INVALID, discharges `L` once into the dispute contract (`I + R` credited to the requester the hub recorded, `K` to the
burn address), and returns the held charge to that requester (Section 8.2). So the protocol deters and detects when
someone checks in time; it does not make a loss
impossible, and a false receipt nobody wins a claim against in time costs its attester nothing — unless, since v22 (T3-26), its watch is incomplete, which ends it INDETERMINATE instead of VALID. Since v21 a deployment can pay drawn watchers for checking (D14, Section 8.2), and since v22 a receipt with a registry finalises only when its watch is complete (T3-26). What that buys is an equilibrium bound for a
one-shot receipt with risk-neutral watch seats, not a guarantee. Let `s` be the liar's share of watcher stake at
settlement, `r` the chance that the requester challenges, `G` what a lie gains if unchallenged, `L_c >= L` what it
loses when caught, `lambda = L_c / (G + L_c)`, `c_w` a seat's cost of checking, `c_d` its cost of a dispute and `ell`
the chance that a seat that did not check can still claim, through an off-chain leak. The model assumes the draw is
independent of the receipt's truth, the liar holds each seat independently with probability at most `s`, its own seats
never challenge it, a seat that checked wins its claim in time, and the requester challenges independently of the
seats. The draw's beacon is taken as uniform; a liar controlling the last `c` beacon proposers before the draw block
replaces `s^k` by at most `1 - (1 - s^k)^(2^c)` in what follows. Let `s < 1`, `ell < 1` and
`pi* = c_w / ((1 - ell) * (W - c_d)) < 1`, which needs `W > c_d`. If `(1 - r) * s^k < lambda`, the attester lies at a
rate of at most `pi*`, whatever `k`, `s`, `r`, `G` or `L` is; the equilibrium is unique except on the boundary
`1 - r = lambda`, where every lying rate up to `pi*` is one. If the requester is the only source of leaks (`ell <= r`),
lies go unchallenged at a rate of at most `c_w / (W - c_d)` in the first case, and also when `pi* >= 1`, where no seat
checks; for a fixed `L_c` the unchallenged rate in the first case is exactly `pi* * lambda`.

With the seat pool (v22, T3-19) a winning seat is paid `k * W / n` when `n` seats are paid, between `W` and `k * W`.
- The bound above still holds. With leaks, it holds provided the chance of a leak does not fall as more seats win.
- The symmetric equilibrium is unique. Its rate is `c_w / (f(q) - c_d)`, where `f(q) = W * (1 - (1 - q)^k) / q` and `q` is the seats' challenge rate at the equilibrium. For `k >= 2` this is strictly below the bound.
- When `W <= c_d + c_w < k * W`, v21's seats never check, but checking can still be an equilibrium under the pool.

If `(1 - r) * s^k > lambda`,
lying pays even when every honest seat checks, and nothing is bounded. `k` and `W` must
therefore make the condition hold for any stake share and proposer control a liar can plausibly buy, and make a bribe
to stay silent cost more than a lie gains. The all-roles coalition still loses `K`: `W` is not carved out of `L`, and a
coalition's own seats' `W` comes back to it. The derivation is lead-derived and script-checked, not machine-proved. What remains
missing for a market: no fee market, no insurance for a consumer that acted on a tier-1 or tier-2 result later tainted (a tier-3 requester is
repaid `C + I + R` when a claim against its receipt is won in time, Section 10 step 5), and, in Mode F,
no registry slash for equivocation, because an anchor record carries no signer bitmap (V16-O1; V16-O2 for the Mode F
case; V16-O3).

**Operational:** liveness depends on a quorum signing before the deadline; otherwise the consumer is refunded (`refund`), so a
dead oracle costs time, not money. A frozen registry stops new work until migration: it accepts no set, and the hub
refuses `request` (`RegistryNotLive`) and settlement by either entrypoint (`RegistryFrozen`). The hub reads the freeze
nowhere else, so `refund`, `finalize` and `withdraw` keep working, and so does equivocation evidence, on the registry
(REG-10a) and on the hub.

**Other trust notes, each pinned by a test or a source line:**

* *The attester bitmap is checked against the signers in Mode D, at every tier.* `settle` recovers the roster members
  that signed the report and refuses a bitmap naming anyone else (`AttesterDidNotSign`), so a quorum cannot put a
  non-signing member's bond at risk. In Mode F the forwarder does not pass the signatures on; at tier 3 the named
  attester must sign the receipt digest itself, which the dispute contract verifies at settlement, and a tier-1 or
  tier-2 bitmap stays the quorum's claim about who executed (V19-O11 closed).
* *The payment token is assumed to be a plain ERC-20.* It is pinned at deployment. `request` refuses a token that moves
  a different amount than asked (fee on transfer), but `withdraw` pushes with no balance check: a rebasing, fee-charging
  or hook-bearing token is out of scope and can break the balance equality of Section 9 above. Since v20.1 a token
  that can refuse a transfer (receive hooks, a blocklist) no longer blocks tier 3's discharge: the bond contract pays
  `L` to the dispute contract, which credits the requester and the burn address, so a requester the token refuses
  blocks only its own `withdraw` (V20-O9 closed). A token that refuses the transfer of `L` from the bond contract to
  the dispute contract still makes the winning `settle` revert.
* *Cross-roster equivocation is evidence by design, within the request's anchor bounds (r68).*
  `reportEquivocation` authenticates each bundle against the roster of the anchor record its own receipt names. Requiring
  one common anchor sequence would let a rotation hide an equivocation, so a pair from two rosters voids or taints a
  request when both sets are within its bounds: each receipt's sequence is at least the request's `anchorFloor` (the head
  when it was made, less its `maxAnchorLag`) and, once it has settled, at most its `settledHead` (the head its settlement's anchor check read). The
  head never moves back, so a receipt under an older set fails the lag check for the request's whole life, and a set
  accepted after settlement never governed it, however far back its window reaches. Every set that could have settled
  the request is within its bounds, but not every set within them could have: neither a set's validity window nor the
  request's deadline is checked, so a set accepted after an open request's deadline passed unanswered still voids it,
  crediting what `refund` would. A pair outside the bounds proves only that its signers signed twice: they are slashed
  (HUB-E3), the request is left as it is, and the hub emits `EquivocationNotBinding`. Until r68, f+1 of any accepted
  roster, a retired one included, could void any open request or taint any settled one, at no cost once its members
  had unbonded. The cost that remains: a request can be voided or tainted by f+1 of one roster and f+1 of another
  that could also have settled it, and the roster that governed a request can still taint it after its members have
  unbonded (C-T3-16, C-V20-02).
* *Equivocation evidence must be receipts.* Both payloads must carry the receipt kind (rule HUB-E1); a signed payload of any
  other kind is not evidence, even if it decodes to a conflicting receipt struct.

**Sub-payments are committed in the receipt.** In a Chainlink-native deployment the executors may be separate compute
providers that node operators contract with off chain, while the roster is the node's oracle signers. A tier-1 or tier-2
receipt may therefore carry a packed payee list (4.4); the list's hash is the receipt's `payeesDigest`, so the split sits
inside the receipt digest, inside the quorum's signature, and inside any equivocation evidence. The roster is paid only
when the digest is zero; tier 3 refuses a list (`BadReceipt(29)`) because the dispute book stores the split. No contract
checks that a payee is an executor — that is the quorum's claim, in the same sense as the bitmap. (V15-O4 closed in v24.)

## 10. Quick start for an integrator

1. Deploy (or pick) an `AnchorSetRegistry` with a genesis you trust and an `InferenceHub` over it. For Mode F pass the
   `KeystoneForwarder` address and the workflow owner; for Mode D set `directEnabled`.
2. Write a consumer implementing `onCertifiedInference` with the five checks of 5.4. Pin `modelRoot`, `paramsDigest`, the
   registry address and, if you want zero tolerance for newer anchor sets, `maxAnchorLag = 0`.
3. `token.approve(hub, unitPrice * maxUnits)`; `hub.request(params)`.
4. The oracle workflow settles. Your callback runs; if it cannot (gas, revert) the result is still at `hub.resultOf(requestId)`.
5. At tiers 1 and 2, act on value-moving results only after `hub.isFinal(requestId)`. At tier 3 (Section 8.2), a
   requester that is itself the consumer may act at settlement when what it would lose if the result is false is at
   most `I + R`: if any claim against the receipt is won while it is LIVE and before `T*`, whoever made it, the
   requester is credited `C + I + R`, and a taint of the request does not block that credit. The requester can make
   the claim itself, since the model image and the input are public. Above `I + R`, wait for `hub.isFinal(requestId)`,
   which at tier 3 also waits for every challenge to be settled; waiting protects only against a lie that someone
   catches, because a false result that nobody wins a claim against in time becomes final. A tier-3 consumer that is
   not the requester has no claim on `I + R` and should wait. Separately, a tier-3 deployment adds a `ReceiptDispute` that the hub names and the bond contract
   names as its reserver, and does not list as a slasher, before it is frozen
   (T3-1). `isFinal` can turn false again: equivocation evidence
   against a final request taints it (V19-O9).

A worked consumer is `src/examples/TreasuryGuard.sol`; its tests run the whole flow once through the real forwarder and once
through direct relay. Measured with `forge test --gas-report` on the reference build (solc 0.8.26, optimizer 200 runs, a
local test chain, two signatures; `contracts/bench/HUB-GAS-REPORT.txt`): `request` 330,276 gas
(`test_settle_happy_records_result`, tier 1); `settle` 517,180 for the same test with no consumer code to call, and
809,117 for `test_finality_window_and_finalize`, whose consumer records the result; at tier 2
(`test_measure_tier2_settle_one_call`, three signatures) `request` 375,613 and `settle` 569,270. These are r69's
figures. r69 changes no hub byte, and each `request` costs 22 gas less than on r68's bytes (330,298 and 375,635), a
difference in the registry code it calls; the `settle` figures are r68's. The same recorder on r67's bytes gave
338,097, 532,724 and 824,661, and 351,528 and 584,813 at tier 2
(Section 8.2, "r68's gas", says why they moved). The file r67 shipped had been recorded on 2026-11-30 against an earlier
hub (338,101, 531,692 and 823,693), and this paragraph still carried the r22 figures, the same as r18's to r21's
(338,101, 531,652 and 823,653); r17 measured 338,057, 531,564 and 823,565, v17 to r16 338,068, 531,367 and 823,368, and
v16 335,567, 527,842 and 819,875.
Consumer code adds its own cost. These are single-test figures on an unforked local node, not estimates for mainnet.

## 11. Mapping to standards

### 11.1 The earlier consumer-interface draft

The project's own draft ERC, "Verifiable inference requests (executor-neutral)" (2026-09-27, CC0, not in this archive),
was written for the v12 market. Its consumer callback is `onCertifiedInference(bytes32 key, bytes32 modelRoot, bytes32
sourceRoot, bool final_, bytes output)`, and its market interface has `evidenceScheme`, `nextKey`, `prices`,
`requestHash`, `inferenceStatus` and `claimTimeout`. v15 keeps the callback's name but passes the `Result` struct and
the output (Section 5.4), adds the optional `onInferenceFinal`, and implements none of the six market functions: a
consumer reads `resultOf`, `isFinal` and `taintedOf`, and anyone may call `refund` after an unanswered deadline. It also
departs from one of the draft's requirements on purpose. The draft makes finality monotone: "Status 4 MUST be
monotone: an answer reported final MUST
NOT later be reported 3 or 5". In v15, equivocation evidence after finality still taints the request, `isFinal` turns
false and the money already paid stays paid (V19-O9), because evidence that the quorum signed two answers says the final
one is untrustworthy, whenever it arrives. A consumer that acted on a final answer is exposed to that, not reversed by
it. The draft's idea, that verification schemes compete below a stable consumer surface, stands: a neutral market
interface over the hub would be a stateless view contract like the adapter of 11.2 (`inferenceStatus` from the hub's
views and the dispute contract's status, `claimTimeout` forwarding to `refund`), not a hub change **[design]**.

### 11.2 ERC-8004 validation (r70, `src/adapters/Erc8004CifValidator.sol`)

ERC-8004 ("Trustless Agents", a Standards Track Draft) gives agents an identity registry and a validation registry, in
which an agent names a validator contract for a request hash and the validator answers 0 to 100 with a tag. The adapter
is such a validator for one hub: no owner, no state, no funds, no upgrade; it reads the hub's views and writes only
`validationResponse`. The hub is unaware of it.

* **The claim.** An agent that answered a client with an inference it ran through CIF files
  `requestHash = keccak256(abi.encode(keccak256("cif15/erc8004-request"), chainid, hub, requestId, outputHash, salt))`,
  naming the adapter. Whoever files picks the salt, and the hash binds neither the agent nor the filer; the salt lets an
  agent file again if someone filed its hash first.
* **The verdict.** Anyone may call `post(requestId, outputHash, salt)`, which writes the hub's current verdict on that
  claim, read in this order. An unknown request has none (the call reverts). A voided request reads 0 `cif-voided`. An
  open request has none until its deadline has passed, then reads 0 `cif-expired`, as an expired one does. A tainted
  request reads 0 `cif-tainted`. A tier-3 request at or past its horizon T* that is not final reads 0
  `cif-indeterminate`: from T* nothing can make it final, so the verdict does not wait for someone to call `close`. A
  sealed answer still standing has none. A different certified output reads 0 `cif-mismatch`. Otherwise the claimed
  output is the certified one and the entry reads 100, tagged `cif-final` when the hub's `isFinal` holds and
  `cif-settled` before. Every tag ends with the requested tier (`-t1` to `-t3`). The response hash is the receipt
  digest, zero for a voided or expired request, and the response URI is empty.
* **Who is credited.** A first 100 needs the request's requester to be the agent's owner or its agent wallet. ERC-8004
  sets the wallet to the owner's address at registration, sets a new one only on that address's own signature (EIP-712,
  or ERC-1271 for a contract wallet), and clears it on `unsetAgentWallet` or a transfer, so no address but the owner's
  becomes the wallet without its own signature; an ERC-721 approval does not count. A 0 may be posted to any entry that
  names the request. An entry that holds 100 keeps following the hub whoever later holds the agent, since no 0 for a
  settled or ended request can become 100 again.
* **A copy, not the source.** The entry is as current as its last `post`, which anyone may call and nobody is paid to
  call, and `post` writes nothing when the verdict is unchanged. The reference registries are upgradeable by their
  owner, while the hub has no owner, so a contract that moves value on an answer reads the hub. The registry's summary
  averages entries, and one request may be filed under many salts, so a rate over requests counts distinct request ids
  in the adapter's `Posted` events, or reads the hub.

The adapter's tests run over registries written from the ERC text and, by inheritance, over the ERC's reference
registries (erc-8004/erc-8004-contracts at commit b9e466c2 with OpenZeppelin 5.4.0, deployed behind a proxy the way the
reference deploys them); each mutant of the adapter counts as killed only if the test written for it fails over both.
The reference sources are third-party code at that commit, checked file by file against sha256 sums before every run.
Nothing ran on a chain.

### 11.3 IETF RATS

In RFC 9334's terms, the Attester is the operator's enclave, a composite device (a CPU TEE with a GPU in confidential
mode); the Verifier is the appraisal workflow, run identically by every DON node, whose Attestation Result is the
receipt and counts only under f+1 roster signatures, a replicated Verifier for which RATS has no term; the Relying Party
is the hub, then the consumer contract; the model owner and the runtime publishers are Reference Value Providers through
the anchor set's tables; the hardware vendors are Endorsers (`vendorRootsRoot`); the anchor-set publishers are the
Verifier Owner. Freshness is explicit time (`executedAt`, bounded by the anchor window, block time and `maxReceiptAge`)
and an epoch-like anchor sequence bounded by `maxAnchorLag`; the request id is unique but predictable, so it is not a
RATS nonce.

An unsigned EAR-shaped view of a receipt is a design, not code **[design]**. It would be an EAR claims-set, not an EAT:
RFC 9711 requires an EAT to have authenticity and integrity protection, and the quorum signs the CRE report, not an EAR
encoding, so a relying party checks the view's receipt digest against the hub. It conforms to the EAR draft only with a
trustworthiness vector for each attester, which the draft requires unless the party requesting the appraisal asks for it
to be dropped; the vectors are in the archived appraisal record that `appraisalDigest` binds, not in the receipt. Its
status would be affirming for a settled, untainted receipt, contraindicated for a tainted one, and incomplete for a
tier-3 receipt that is not final at its horizon. EAR's input digest has no registered keccak-256 algorithm, so CIF
digests would ride in extension claims.

The draft Attested Inference Receipt (AIR) sorts the claims of a receipt that one workload signs into self-asserted,
externally corroborable and attestation-corroborable. A CIF receipt is signed by a quorum after appraisal and checked on
chain, which adds three classes: *chain-checked*, enforced by the hub at settlement and read from the hub;
*quorum-attested*, asserted by the appraisal workflow under f+1 roster signatures and not checkable on chain; and
*re-execution corroborable*, at tier 3, where anyone can disprove a false trace through the dispute game and the hub then
taints the request. Two fields differ from AIR's own table on purpose: AIR rates a workload-signed `model_hash`
externally corroborable, while the hub compares `modelRoot` at settlement; AIR rates `iat` self-asserted, while
`executedAt` is signed by the quorum inside bounds the hub checks.

| Receipt field | Checked at settlement | What else backs it |
| --- | --- | --- |
| `chainId`, `hub` | equal this chain and hub (HUB-S1) | — |
| `requestId` | names an open request before its deadline (HUB-S2) | the enclave signs it (L5) |
| `anchorSequence`, `anchorDigest` | an accepted record within the request's lag (HUB-S3) | — |
| `modelRoot` | equals the request's and is a leaf of the governing set (HUB-S6) | that the enclave held these weights: attestation-corroborable, by the workflow (L1, L3); at tier 3 also re-execution corroborable: a QVM trace starts from `modelRoot`, whose model image is the left half of the QVM's memory, so a step that reads other weights fails its proof against that root (Sections 8.3 and 8.4) |
| `manifestDigest` | proven with the model leaf (HUB-S6) | externally corroborable against the model owner's manifest |
| `runtimeClass` | an admitted leaf; equals the request's if it names one (HUB-S7) | that the enclave runs it: attestation-corroborable, by the workflow (L1, L2) |
| `tier`, `k` | equal the request's (HUB-S8) | — |
| `attesterBitmap` | inside the roster, counts by tier, every named attester signed (HUB-S8, HUB-S11) | that their evidence passed and agreed: quorum-attested (L6, L7) |
| `queryCommitment`, `recipientsDigest`, `paramsDigest` | equal the request's (HUB-S9) | that the enclave answered this query under these parameters: quorum-attested (L5); at tier 3 the query commitment is also re-execution corroborable, since a QVM trace starts from `node(modelRoot, queryCommitment)` and `requestId` and `paramsDigest` do not affect a QVM run (`initialState` in `QvmTraceSpec.sol` and `Qvm2TraceSpec.sol`), so the parameters stay quorum-attested there |
| `outputCommitment` | opens to the revealed output (HUB-S10) | sealed: externally corroborable by the requester; tier 3: re-execution corroborable (a defence must open the trace's final state to it) |
| `units` | at most `maxUnits` (HUB-S9); at tier 3 at most `ceil(steps / stepsPerUnit)` when the trace specification sets it (M1, Section 8.2) | quorum-attested: metering is authenticated by the signing quorum, not proven (Section 1) |
| `evidenceRoot` | at tier 3, contains the trace leaf; otherwise not interpreted | quorum-attested; an auditor can recompute it from archived evidence (Section 4.3) |
| `appraisalDigest` | not interpreted | quorum-attested; an auditor can recompute it (Section 4.3) |
| `executedAt` | inside the anchor window, not in the future, not older than `maxReceiptAge` (HUB-S4) | the value inside those bounds is quorum-attested |
| `payeesDigest` | hashes the payee blob the report carries (HUB-M2) | — |

## 12. Open items carried forward and new

Carried from v14 (numbers as in v14): O1 uniqueness needs quorums of more than (n+f)/2 signers (2f+1 when n = 3f+1); O2 rotation can lower the bar (f can fall with the roster);
O5 vendor-root timelock; O9; O25.

New in v15: V15-O1 no operator stake or slashing; V15-O2 nothing here is measured on real TEEs or a real DON;
V15-O3 in Mode F the registry does not enforce the S4 rotation rule;
V15-O5 Confidential Compute / confidential workflows were invite-only at the time read, so a Chainlink-native deployment
may need operator-run enclaves outside the DON; V15-O6 no cross-chain delivery (a CCIP leg would carry a receipt digest and the
anchor digest; **[design]**); V15-O7 no privacy for low-entropy queries unless the consumer salts the commitment;
V15-O8 in Mode F, `reportEquivocation` checks evidence against the predecessor's DON configuration and roster, so conflicting
reports for a set that was published under a changed DON configuration are refused unless the predecessor's roster signed them
(pinned by `test_forwarder_mode_equivocation_evidence_under_the_new_config_is_refused_documented_limit`; fix would be to accept
evidence under the conflicting report's own config as listed in the forwarder, at the price of trusting the forwarder config).

New in v16: V16-O1 slashing is capped at the slashable bond and is not tracked per receipt, so an attester that unbonded, or
whose stake is smaller than the payment it earned, cannot be made whole by the protocol; V16-O2 a record accepted in Mode F
stores no signer bitmap, so registry equivocation there freezes the registry (timely evidence only, since r69) but slashes nobody (and the hub's own slashing
still works in Mode F, because its evidence carries signatures); V16-O3 no insurance: a consumer that acted on a settled
result which is later tainted has no claim beyond the slashed stake, and none at all when the two quorums are disjoint.

New in v17: V17-O1 no execution engine produces a trace, and the trace specification is a toy; V17-O2 the bisection is over
public inputs, not encrypted execution; V17-O3 defending a receipt is not compensated, so the bond must exceed the cost of a
defense for griefing to cost more than it costs the defenders; V17-O4 an attester that withdrew its stake before a challenge
opened cannot be slashed (V16-O1 narrowed, not closed); V17-O5 a game that converges and is not decided within the turn
window refunds both sides and leaves the receipt standing (Section 8.1).

New in v18: V17-O1 is narrowed: QVM v1 (Section 8.3) is an exact specification of real int8 inference, but its traces
still come from an interpreter of the specification, not from an engine on real hardware. V18-O1 QVM v1 runs only fully
connected int8 layers with ReLU (no softmax, normalization, attention, lookup tables, loops or branches), so it cannot run
a transformer; V18-O2 whether an int8 matrix multiply on a real accelerator matches `DOT` bit for bit is untested;
V18-O3 the model image and the input must be public, so the model cannot be confidential at tier 3; V18-O4 a state
carries four 32-byte words with their Merkle paths (3,237 bytes), so a QVM dispute costs about twice the toy's, about
half of that difference calldata.

New in v18.1: V17-O3 is closed in part: a receipt that stands pays its attester `defendBps` of the losing challenger's
bond, below the whole bond so that a self-challenge still costs something; the share must cover a defense for griefing to
cost more than it costs the defender, and a defender other than the attester is still paid nothing. V17-O4 is closed:
settlement locks the attester's whole bond until the challenge window closes (Section 8.2), so V16-O1 is narrowed to an
attester whose bond is smaller than what its receipts are worth.

New in v19:

- **V18-O1 is narrowed.** QVM v2 (Section 8.4) runs a one-block integer transformer, with I-BERT's GELU, softmax and
  LayerNorm.
- **V19-O1:** the demonstration is a toy (one block, width 32, 8 tokens). A model of real size is unmeasured; the
  design projects about 233,000 steps per token through one block of width 768 **[design]**. Narrowed since, without
  closing: v20 disputed a trained model of two blocks of width 64 over 16 tokens, and v21 ran a published classifier of
  two blocks of width 128 outside the dispute path (Section 8.4).
- **V19-O2** widens V18-O2: whether an accelerator's integer kernels match v2's steps bit for bit is untested.
- **V19-O3:** a v2 state carries five slots (4,037 bytes). One step therefore costs 385,910 to 574,298 gas, against
  v1's 317,598 to 339,616; a dispute's cost grows with the logarithm of the trace's length.

New since the v19 release (4 November 2026). An outside review of the dispute's money rules (ChatGPT Pro), checked
against the released source by a read-only reviewer and the author, found seven gaps, and the author found an eighth
(V19-O11). v20 fixes them; the block below says how. Each is shown by a demonstration test that runs on the released
contracts unchanged and passes because the gap is real (`v20-evidence/s4a/`, listed by id in `VERIFICATION.md` section
9); those tests are not part of the release's suite:

- **V19-O4:** the payee exceptions compare addresses only. An attester that controls the challenger's and the requester's
  addresses recovers the whole slash of a lost game, and a double signer that reports itself from another address, or
  requested through one, recovers its equivocation slash (the second found by the author while checking the first).
- **V19-O5:** sharpens V16-O1. Each claim won against one receipt slashes the attester's whole slashable bond as it is at
  that moment, so a second claim on the same receipt takes stake bonded after the first; no receipt's liability is
  discharged once.
- **V19-O6:** every slasher of the bond contract can take the whole slashable bond, and the hub (equivocation) and the
  dispute contract are both slashers; a slash by one can leave nothing for the other, and the dispute's reward to an honest
  challenger is then zero.
- **V19-O7:** a game with no winner leaves the receipt standing; once no game is live it can become final although no
  game decided its trace.
- **V19-O8:** a claim's id binds the request and the challenger's trace root, not the challenger, so whoever first sends a
  copy of a public opening owns the claim and its reward.
- **V19-O9:** finality can be undone: equivocation evidence against a final request taints it and `isFinal` turns false
  (and, by V16-O3, a consumer that acted on it has no claim). Since r68 only evidence under anchor sets that could have
  settled the request does this (HUB-E1), so the rosters that can undo a request's finality are the ones that could
  have answered it; their members can still do it after unbonding (V20-O2).
- **V19-O10:** a receipt with live games becomes final only when someone closes each of them (`settle` or `forfeit`);
  nothing bounds that in time, and the work grows with the number of games opened.
- **V19-O11:** found by the author on 4 November 2026 while designing the fixes, not by the review. A tier-3 receipt's
  attester bit is never compared with the recovered signers (`_checkTier` counts bits only), so a quorum of f+1 can name a
  roster member that did not sign as the attester and put that member's bond under the settlement lock and a lost game's
  slash. The fix is a comparison: every attester bit must be a recovered signer of that receipt **[design]**.

New in v20 (release r17): v20 closes seven items, narrows two, leaves the rest as they are, and states ten new open ones
(V20-O2 and V20-O4 to V20-O12). Two more that v20's own development found, V20-O1 and V20-O3, are closed before release.

The design ids (D1 to D8, and D5′, which replaced D5) and the sources in brackets refer to v20's design record in
`design-v20/`: `S4-ECONOMICS-DESIGN.md` (D1–D8), its four addenda (`S4-ECONOMICS-ADDENDUM-1.md` to
`S4-ECONOMICS-ADDENDUM-4.md`; Addendum 4 is D5′), `MERGE-PLAN.md`, and the size and gas records `SIZES-S4c.txt` and
`GAS-S4C.md`. PQ-0273 is an outside adversarial review of D1–D8 (ChatGPT Pro, answered 6 November 2026); Addendum 3
checks each of its findings against the code and says what changed. PQ-0285 is a second outside review, of D5′ and the
S4c code's money rules (ChatGPT Pro, answered 7 November 2026); `REVIEW-PQ0285-DISPOSITIONS.md` records what this text
takes from it.

**Closed by v20 (in the code, not in a plan).**

- **V19-O4** — the exceptions that compared addresses only are gone from the dispute and from the hub. When a claim is
  won and settled while the receipt is LIVE and before `T*`, the attester loses exactly `L`, whichever addresses
  challenge and receive, and an all-role coalition loses exactly `K` in that discharge. On the hub's equivocation path
  the burn share is unconditional and the payee's share rounds down, so a self-report through another address keeps at
  most the unburned fraction. The registry's publisher slash, which V19-O4 did not name, kept the address test until
  v20.1, which gave it the hub's split with its own burn share (V20-O10).
- **V19-O5** — one `L` per receipt. The first winning claim settled while the receipt is LIVE and before `T*`
  discharges it; any other winning claim on the same receipt credits `2B` and debits nothing.
- **V19-O6** — a generic slash reaches only `bondOf - pendingOf - reservedOf`, so it cannot take a reservation, and the
  indemnity and the recovery the reservation backs are paid in full.
- **V19-O7** — a no-winner game settled while the receipt is LIVE marks it unsafe, an unsafe receipt is never final,
  and it closes INDETERMINATE at `T*`.
- **V19-O8** — a claim id binds the challenger, so a copier opens its own claim and cannot take over an honest one; and
  since D5′ no challenger is paid any part of the liability, so there is nothing a claim could take over.
- **V19-O10** — `T*` is frozen at settlement and `close` is open to anyone from it, so the number of open claims no
  longer bounds finality in time.
- **V19-O11** — a tier-3 attester bit must be a recovered signer (Mode D), and in Mode F the named attester must sign
  the receipt digest; settlement refuses otherwise.

**Narrowed, not closed.**

- **V16-O1** — for tier 3, exposure is booked per receipt and admission refuses a receipt with less than `L` of free
  stake, so "slashed only for the bond it has" no longer holds for a settled receipt. It holds in the rest: `L` is the
  whole recovery, `I` is `indemnityBps` of the escrow and may be less than the loss, and stake above the live
  reservations is free.
- **V17-O5** — a converged game that nobody decides still returns each side its bond and names no winner, but the
  receipt can no longer become final after it: it is unsafe from that settle and closes INDETERMINATE at `T*`.

**Stays open, unchanged.** O1, O2, O5, O9, O25; V15-O1 to V15-O8; V16-O2 and V16-O3; V17-O1 to V17-O4 (V17-O4 stays
closed: `L` cannot be withdrawn while the receipt is live, which is the stake a lost claim takes); V18-O1 to V18-O4;
V19-O1 to V19-O3; and **V19-O9**, which v20 documents rather than changes: equivocation evidence still taints a request
after it was final, `isFinal` turns false, and the money already paid stays paid (D7). One published claim narrows with
it: "one `L` per receipt" is a statement about execution claims, and a receipt can cost its attester one execution `L`
and, separately, free stake through the equivocation channel (V20-O4).

**Found and closed during v20 (never released).**

- **V20-O1** — D5's reward race paid `R` to the earliest committer, and that could be the liar: an attester that
  committed the true root early from an address it controlled took `R` and lost `I + K`, not `L`. D5′ removes the race:
  `R` is the requester's recovery bonus, paid with `I` at the first winning claim settled while the receipt is LIVE and
  before `T*`, so when such a claim is won against an honest requester's receipt the liar loses exactly `L` whatever
  addresses it uses. What D5′ does not claim is V20-O8 and V20-O11.
  [Addendum 1; PQ-0273 F3; Addendum 4.]
- **V20-O3** — tier 3 without a bond contract carried no liability. The constructor now refuses a hub without one
  (`BadParams("no bond")`). [Addendum 3 §A3.7; `MERGE-PLAN.md` §M1.]

**New in v20.**

- **V20-O2** — the equivocation deterrent is the free stake, and the attester controls it: everything above `ΣL` can be
  unbonded before the evidence is reported. A replay of the same evidence takes nothing once the first report settles
  that fault (V20-O4 below); what remains is that one bond answers every distinct offence of its signer. This release
  neither makes pending stake slashable for equivocation nor requires a free-stake floor while a reservation is live;
  either is a design step for a later release. [Addendum 2 §A2.3; Addendum 3 §A3.5.]
- **V20-O4 (closed in r49)** — the bond records each proved offence, keyed by request and signer (`claimOffence`,
  `offenceSettled`), so the first report takes the free stake it finds and a repeat report on the same fault takes
  nothing: a re-deposit backs the signer's later receipts instead of being swept by a stale pair. The record stays open
  when nothing was reachable, so a later `deposit`, `cancelUnbond` or `releaseReservation` still answers it (a
  reservation's discharge pays its liability out and debits the bond by the same amount, and a lock only raises the
  unbond floor, so neither makes stake reachable), and a key the first pair did not prove is still slashed by a later
  pair. `claimOffence` records the offence and returns the free stake; the tokens then move in the separate `slash`
  call the hub makes in the same transaction, so "a settled offence has paid" is the hub's call order, not the
  bond's API, and the deployer's trust in the named slasher covers that order. This replaces PQ-0273 F7's kept-as-policy form because that
  form voided the r45 floor's promise: a held-back pair could take the stake backing current receipts. What remains is
  that one bond answers every offence of its signer (V20-O2), and that one offence pays once, at its first nonzero
  report, whoever files it. A signer that equivocates can therefore file through a second address while its free stake
  sits near the floor: that settles the record for the small reachable part, and a later honest finder gets nothing
  even after the rest of the stake comes free. The floor and the burn remain the penalty and the self-report never
  recovers more than the unburned fraction, which is the price accepted for closing F7 (pinned by
  `test_a_self_report_at_the_floor_settles_the_offence_and_a_later_finder_gets_nothing`).
  The unburned share goes to the request's requester only when the request had settled, and to the finder otherwise:
  an open request is refunded when the report voids it and a voided one was refunded already, so the finder is the
  only party not yet made whole (r51; `test_a_second_report_on_a_voided_request_pays_the_finder`).
  r49 moved only the hub; since r69 the anchor registry claims its equivocation slashes the same way, keyed by sequence
  and signer under its own domain tag (REG-10b; R68-O1 in Section 12).
  [PQ-0273 F7 superseded; Addendum 3 §A3.5.]
- **V20-O5** — `indemnityBps` and `penaltyBps` are each capped at 10,000, so an indemnity larger than the escrow is
  unrepresentable, and so is the proportional part of a penalty; `minPenalty` can still raise `K` above the escrow
  (`K = max(minPenalty, escrow * penaltyBps / 10_000)`). Some incentive targets for `I` are out of reach. Kept as a
  product bound. [Addendum 3 §A3.7.]
- **V20-O6** — the defense is not passive: someone must answer and make each of the defender's later moves by its hard
  deadline (its ordinary window plus the defender's remaining overtime), call `decide` by the decision window plus the
  larger reserve left (v21 D16), and call `settle` before `T*`; a converged game nobody decides makes the receipt unsafe; and claims on the same root from
  several addresses multiply the work, each funded by its own opener and forfeiting its bond if it loses. [Addendum 2
  §A2.2; Addendum 3 §A3.6.]
- **V20-O7** (narrowed in v21 by D15a) — a signing-quorum coalition outside the fault bound can still deny a result its
  finality at little collateral cost in two places. (1) A settled tier-1 or tier-2 request: equivocation evidence from
  disjoint quorums taints a correct receipt while proving no individually slashable signer. (2) An open request of any
  tier: disjoint evidence voids it and refunds the requester in full, so `f+1` faulty members who see the honest report
  before it lands (in the mempool, say) can front-run its settlement with a conflicting bundle; nobody is slashed, and
  the requester may ask again. Evidence authenticates with `f+1` signatures a side in either mode (HUB-E1), and any `f+1`
  of a report's signatures make a side, so r40's direct-mode tier-2 floor narrows both cases but closes neither (r69
  correction). A direct-mode tier-2 report carries at least `t = (n+f)/2 + 1` signers, so when `n <= 3f+2` any `f+1`
  conflicting signers include one of them. A first report can still leave that member out and slash nobody, but anyone
  may then file the whole report against the same bundle and slash it
  (`test_tier2_evidence_below_n_equal_3f_plus_3_exposes_a_signer_of_both`). From `n = 3f+3`, at tier 1 and behind the
  forwarder, no such member need exist (`test_tier2_floor_leaves_disjoint_evidence_open_from_n_equal_3f_plus_3`,
  `test_d15a_tier1_disjoint_evidence_still_taints_a_settled_request`). A settled tier-3 receipt is no longer exposed:
  disjoint evidence neither taints it nor slashes anyone, and its game decides (a false receipt still needs a claim won
  in time, V20-O8). Evidence with a signer of both bundles taints as before and slashes that signer's free stake.
  Evidence reported after a receipt closed VALID, where it taints, leaves the money paid (V19-O9). [PQ-0273 §7.1;
  Addendum 3 §A3.6; PQ-0285 F3; v21 D15a; r69.]
- **V20-O8** (narrowed in v21 by D14, and in v22 by the seat pool, the VRF beacon and the completeness rule) — no bounty for an independent discoverer. Without assigned watchers only the requester the hub recorded is paid when a claim is won (`C + I + R`); an honest challenger with no arrangement with it gets its `2B` back and nothing more and bears its own gas, and a false receipt nobody wins a claim against in time becomes VALID, its attester is paid and its `L` released — since v22 (T3-26) only when its watch is complete, an incomplete watch ending it INDETERMINATE with the charge refunded and nothing burned. A deployment with assigned watchers pays each drawn watch seat that sealed its checkpoint before `T_c` and wins its own claim `W` from the attester's bond at once and, at `T*`, an equal share of the unpaid seats' `W` (v22; T3-19, Section 8.2), which bounds the equilibrium lying rate at `c_w / (f(q) - c_d)`, `f(q) = W * (1 - (1 - q)^k) / q` (Section 9, v22). Still open: a discoverer without a seat is paid nothing; a lie nobody wins against in time is still VALID, and a claim won only at or after `T*` still ends the receipt INDETERMINATE with nothing burned; the bound is an equilibrium of a one-shot model, not a measured rate; the seats are public after the draw and can be bribed; the beacon is L1's RANDAO, so a liar's beacon proposers bias it by one bit each, and rollups get the VRF beacon (v22; T3-25) — its operator is trusted to neither withhold the word nor collude with the sequencer, an assumption, not a bound; the checkpoint does not prove computation; no silent seat is fined (D14b); a paid seat gains when another seat's payout misses `T*`, since its share rises from `k * W / n` to `k * W / (n - 1)`, and delaying another seat's transaction needs a builder or censorship (V20-O11). Closed by v22: the registry frees a watcher slot when its bond goes to zero, and a minimum first bond keeps a 65,536-address dust flood from filling it (T3-16); `weightAt` and `totalWeightAt` no longer cut a query block above 2^64 to 64 bits (T3-17). Built and tested, not deployed. [Addendum 4 §A4.3; PQ-0285 F1; v21 D14; v22 pool, zs, s4, s5.]
- **V20-O9** — the discharge pays `I + R` to the requester and `K` to the burn address by transfer inside the winning
  `settle`. With a token that can refuse a transfer (receive hooks, a blocklist), a requester that refuses its payment
  makes every winning `settle` revert while the receipt is LIVE; the receipt then ends INDETERMINATE at `T*` with `L`
  released, and an attester that is also that requester loses nothing, not `K`. The reference assumes a plain ERC-20,
  as the hub does. If a deployment needs such a token, the fix is to discharge `I + R` into the dispute contract and
  credit the requester, as every other payment here is credited. [From the code; no test yet.]
- **V20-O10** — the registry's equivocation slash keeps v16's rule: each publisher that signed both anchor sets loses its
  whole free stake to the finder, and it burns only when the finder is that publisher's own address. A publisher that
  reports itself from another address it controls recovers its stake, the case D8 closed for the hub. D8 covered the
  hub only, and the registry has no burn rate. The fix is D8's split in the registry. [From the code, found while
  checking this text against it; no test yet.]
- **V20-O11** — a won claim is not proof of a wrong result. The game awards a claim whose defense missed a deadline as it
  awards a proven bad step, and D5′ pays the requester `I + R` either way. A requester and a challenger who can keep
  every defense of an honest receipt off the chain until a deadline passes (with a block builder that excludes it, for
  example) take `I + R` of its attester's stake, and `K` of it burns; raising `K` does not deter them, because the
  honest attester pays it. Under the unchanged game no money rule alone tells a censored honest defender from an absent
  liar (PQ-0294). Since v21 (D16) each side has a finite overtime reserve per claim, so a defense delayed by less than
  `respondentOvertime` in total still counts. Past it the protocol assumes that a defense is included, and a
  deployment that claims censorship tolerance must publish its inclusion assumptions and fallback paths (T3-15).
  No timeout rule can do better without new evidence. A decision made from the transcript, the clock and the bonds
  alone cannot tell a censored defender from an absent one, so no design has all three of: full default compensation
  in finite time, safety for an honest attester whose moves are censored for as long as the censor likes, and no
  further evidence or inclusion assumption (PQ-0294 F1). D16 keeps the first and bounds the second by the reserves.
  The guarantees need different calls included: the attester's stake needs its answer and reveals; a correct
  receipt's finality also needs `decide` and `settle`; the requester's full recovery needs a claim opened before
  `settledAt + finalityWindow` and a winning `settle` before `T*` (F2). `T*` is when `close` becomes callable, not a
  transaction: closure takes an included `close`, by `T*` plus that call's latency and the chain's finality delay.
  One fully played claim needs at most `2 * rounds + 6` calls included in time, and their failure chances add; two
  windows do not square a censor's chance. Because the requester's recovery `R` equals the claim bond `B`, a
  requester and challenger who can suppress the defense of an honest receipt with chance `p` gain at most about
  `p * (C + I + R) - (1 - p) * B` per false claim before gas: a larger `B` deters them only while `p < 1/2`, and
  `K` is not in their payoff at all (F3). [PQ-0285 F2; PQ-0294.]
- **V20-O12** — amounts are not bounded. The constructor checks only that `minBond` is non-zero, and the bond contract
  caps no deposit. A `minBond` so large that `2B` exceeds 2^256 - 1 admits receipts that no challenge can open (the pull
  of `2B` overflows); one so large that `B * defendBps` overflows makes every lost claim's `settle` revert, so that claim's
  `2B` is never paid out and the receipt, with a claim still live, closes INDETERMINATE at `T*`; and an attester whose
  free stake times `10,000 - equivocationBurnBps` exceeds it makes equivocation evidence naming it revert, so the request
  cannot be tainted. Every such amount is above 10^73 base units. None arises with a stake token whose supply stays at
  most `(2^256 - 1) / 10,000`, because a receipt is admitted only with `L`, which includes `B`, in free stake. The fix is
  that bound, on `minBond` in the constructor and on each account's bond at every deposit; the bond from the escrow
  terms (`unitPrice * maxUnits * bondBps / 10_000`, under 2^176) already fits. [PQ-0285 F6; from the code.]

New in v20.1 (release r18): v20.1 closes three of v20's open items and narrows one, by the follow-ups D9 to D13 of
`design-v20/S4-ECONOMICS-ADDENDUM-5.md`; the others stay as v20 states them. The hub's code is unchanged.

**Closed by v20.1 (in the code).**

- **V20-O9** — the discharge pays `L` into the dispute contract, which credits `I + R` to the requester and `K` to the
  burn address; `settle` counts `L` as arriving and reverts `TokenMisbehaved` if it did not. A requester the token
  refuses blocks only its own `withdraw`, and an attester that is also that requester still loses `K`. [Addendum 5
  §A5.1 (D9).]
- **V20-O10** — the registry's equivocation slash takes the hub's split with its own `equivocationBurnBps`, fixed at
  construction, at least 1 and at most 10,000 (`BadBurn`): a publisher that reports itself through any address keeps
  at most the unburned fraction of its free stake, rounded down, and something burns whenever anything is taken.
  [Addendum 5 §A5.2 (D10).]
- **V20-O12** — `MAX_AMOUNT = (2^256 - 1) / 10,000` bounds every account's bond (`deposit` refuses more, before it
  pulls any token) and the dispute contract's `minBond` and `minPenalty`, so `2B`, `B * defendBps`, `L` and the
  equivocation split's `free * (10,000 - equivocationBurnBps)` cannot overflow. [Addendum 5 §A5.3 (D11); PQ-0285 F6.]

**Narrowed, not closed.**

- **V20-O2** — while an attester has a live reservation, an unbond request must leave `F = liveFreeFloor` of free stake,
  as every new reservation must, so equivocation evidence reported while a reservation is live finds at least `F` unless
  a slash already took it, and a coalition of the signer and the payee loses at least
  `ceil(F * equivocationBurnBps / 10,000)`; a target loss `k` needs
  `F >= floor(10,000 * (k - 1) / equivocationBurnBps) + 1`. What the floor does not do: `F` is a deployment
  parameter, and zero turns it off; it is one pool per attester, not one per receipt (admission needs
  `bondOf - pendingOf >= ΣL + F`); a first report can sweep it, and the bond now answers each proved offence once, so a
  re-deposit is not swept by a stale pair but no finite floor guarantees that one bond pays for every offence of its
  signer (V20-O4, closed in r49); the equivocating signer need not be any receipt's executor and may hold no
  reservation; disjoint quorums still prove no slashable signer (V20-O7); and once its last reservation ends an
  attester has no floor and can make the rest pending at once, and pending stake is not slashable. [Addendum 5 §A5.4
  (D12).]

**Least privilege, not an item.** The dispute contract no longer holds the slasher role it never used: its constructor
refuses a bond contract that names it a slasher. [Addendum 5 §A5.5 (D13).]

**Stated bound, not an item.** `InferenceHub` is 23,965 bytes of runtime, 611 under the EIP-170 limit (r18: 24,478;
D15a adds 58; v22 was 24,536, 40 under), so any further hub change must come out of that margin or move into the
dispute contract or the bond contract (Addendum 4 §A4.4 for the margin; this edition's
`design-v22/SIZES-V22.txt`, the row Section 8.2 also quotes, for the byte count).

**New in v22.** What the v22 release leaves open: the VRF beacon's operator is trusted to neither withhold the word
nor collude with the sequencer (T3-25). Under the v22 completeness rule (T3-26) a withheld word ends the receipt
INDETERMINATE rather than unwatched-and-paid, so a deployment that cannot accept the assumption keeps watchers off on
that rollup. A fine on the operator, or a second VRF provider, would restore `L_c` as the deterrent; both are out of
scope for v22. [D1-FAIL-CLOSED-NOTE.md §7 (the withholding table and its corrections); BEACON-V22-DESIGN.md §4; v22/s4, v22/s5.]

**Stated rule, not enforced (v22, D4).** The draw weighs each watcher as it stood at the end of the block the
receipt settled in and seats a slot's holder as of that block, but it locks a watcher only once it is drawn. A watcher
that requests an unbond after settlement therefore still weighs in the draw; if its cooldown ends before the draw, it
can withdraw its whole bond and still be seated, with nothing bonded behind the seat. The registry does not refuse a
cooldown that allows this. A deployment must set `unbondingPeriod` above the longest time from settlement to the last
legal draw. Since `draw` refuses after `T_c - cMin` on every path (T3-26), `unbondingPeriod > (delta + 256) *
blockSeconds + C - cMin` covers the header path, the EIP-2935 late path and the VRF variant alike. The shorter bound
`(delta + 256) * blockSeconds` covers only the header path without the history contract, and only while
`blockSeconds` bounds the real block time. [`WatcherRegistry.sol` `draw`, `_fill`, `_pick`, `withdraw`; v22
`test/D4Snapshot.t.sol` and `test/ZombieSlots.t.sol` (`test_ShadowDraw_…`); PQ-0321 dispositions F5 and F7.]

New in r68: R68-O1 (closed in r69, with four residuals) the registry could be frozen by any roster that ever authorised
an accepted set. In r68 `reportEquivocation` accepted a body that conflicts with the accepted one at any accepted
non-genesis sequence, signed by f+1 of that set's predecessor roster under the predecessor's configuration, whatever
the sequence's age, and the freeze is permanent: a frozen registry is never live, so the hub refuses `request`
(`RegistryNotLive`) and `settle` (`RegistryFrozen`); `refund` and `withdraw` still work, and recovery is a migration to
a new deployment. Members who had rotated out and withdrawn their stake lost nothing. Since r69 such evidence freezes
only while it is timely: the signing roster's publishers are still the head's, or they stopped governing less than
`EVIDENCE_WINDOW` (30 days) ago, counted from the latest hand-over away from them (`tenureEnd`). Later evidence emits
`LateAnchorEquivocation`, still slashes the keys that signed both sets, once per offence (below), and leaves the
registry live. The window equals
`MAX_SET_WINDOW`, so under a nonzero floor every set a roster authorised, the hand-over set included, expires before
its window closes. Under a nonzero floor the hand-over also locks every member of the outgoing roster until the window
closes, so a roster that hands over before its last set expires keeps each member's floor slashable for as long as its
evidence can freeze: a key that signed both sets loses it, unless another slasher took that floor first (the floor is
one pool per attester, V20-O2). The lock deters double signing only: a conflicting quorum disjoint from the accepted
set's signers still freezes inside the window and slashes nobody, as before, so the veto below costs its signers
nothing. The window runs from the hand-over, not from the expiry of the roster's last set: `publish` does not require
the head to be live, so f+1 keys of an expired head, with a roster of their own for the possession signatures, can hand
the registry over, and for 30 days f+1 of the outgoing roster's other members can still veto that by freezing it. What
the bound gives up: a roster that equivocated, handed over and is found out more than 30 days later no longer freezes
the registry; the evidence still slashes what its signers hold, except in Mode F or with no bond contract, where it
slashes nobody (V16-O2) and changes no state. The bound is on retired rosters: the head's
own publishers are never late, as before, and a roster that governs again is timely again, whatever the age of the set.
Four residuals remain. Two are pinned by a test each: (a) the genesis set is exempt from the floor (REG-3), so a genesis
roster that never staked freezes for free inside its window; (b) a lock restores nothing, so members whose last set had
expired before a late hand-over, and who asked to unbond in between, freeze for free inside the window, and the lock
only delays their payout. Both need f+1 keys of that roster; before the hand-over the same keys could have handed the
head to a roster of their own. Two concern sets that outlast the window: (c) the window bounds the freeze, not
settlement: the hub settles a receipt up to `maxReceiptAge` after its execution (HUB-S4), and REG-2 bounds
`maxReceiptAge` only from below, so a receipt executed under a set before its `validUntil` can settle after the window
of the roster that authorised the set has closed, when evidence about that set only slashes; (d) at a zero floor
`MAX_SET_WINDOW` is off with the rest of REG-5a, so such a set can itself stay valid after that window has closed
(pinned by a test). The lock costs one bond call per outgoing member at each hand-over, and colluding keys that hand
the head away and back keep the other members' floors locked, not at risk, as republishing under r45 already can.
[`AnchorSetRegistry.sol` `reportEquivocation`, `_timely`, `_accept`, `_lockOutgoing`; `test/Registry.t.sol`
`test_r69_a_retired_roster_freezes_only_inside_the_window`,
`test_r69_a_hand_over_locks_the_outgoing_roster_through_its_window`,
`test_r69_forwarder_mode_late_evidence_neither_freezes_nor_slashes`,
`test_r69_a_late_hand_over_keeps_the_old_rosters_veto` and the three `test_r69_…_documented_limit` tests;
`test/Hub.t.sol` `test_settle_window_and_age_boundaries`; C-V16-07, C-R68-02, C-R69-01, C-R69-02.]

Also in r69, from the design review of R68-O1: the registry slashed by `slashableOf` at every filing, so one proved
double signing reached every later deposit of the same signer, by anyone who refiled the evidence or filed another
conflicting body for that sequence: r49 had closed V20-O4 at the hub only. Since r69 the registry records each proved
offence in the bond as the hub does: `_slashIntersection` claims `(sequence, signer)` with `claimOffence`, under a key
tagged with the registry's own domain (`cif15/anchor-offence`), so its keys and the hub's request ids are separate hash
domains, and the first filing that finds free stake settles the offence. A later filing about that sequence takes
nothing from that signer, whatever it has deposited since; double signing at another sequence is a new offence. The
registry inherits the hub's r50 trade-off (V20-O4 above): one offence pays once, at its first nonzero filing, whoever
files it, so a signer can settle its own offence through a second address while its free stake is low.
[`AnchorSetRegistry.sol` `_slashIntersection`; `test/Registry.t.sol` `test_r69_an_anchor_offence_is_slashed_once`;
REG-10b; C-R69-03.]

New in r70, which changes no CIF contract:

- **R70-O1** — tier 2's agreement rests on an unchecked admission. Section 9's assumption 5 says what a tier-2 runtime
  class must give (outputs that depend neither on batch, nor on parallel layout, nor, across a mixed quorum, on the
  device); admitting a class asserts it, and nothing measures it. The anchor set cannot even say which device models a
  class was admitted on: `devicesRoot` and `vendorRootsRoot` are committed but have no leaf format, and no contract reads
  them (Section 4.1). Failure costs liveness only (no receipt, refund at the deadline). A device leaf naming the device
  models a class was shown invariant on, checked by the appraisal, is the candidate fix. [`SPEC.md` §4.1, §9;
  `research/RELATED-WORK.md` §3.]
- **R70-O2** — an ERC-8004 entry is a copy of the hub's verdict as of its last `post`. Nobody is paid to post, a
  request whose evidence arrives after the last post keeps its old entry until someone posts again, and the reference
  registries can be upgraded by their owner. The hub stays the source: a contract that moves value reads it, not the
  registry. [Section 11.2; `src/adapters/Erc8004CifValidator.sol`.]
- **R70-O3** — the earlier consumer-interface draft (Section 11.1) is not implemented by v15, and its monotone finality
  contradicts V19-O9. A neutral market view over the hub is a candidate, not code.

## 13. Verification record

See `VERIFICATION.md` (test counts, mutation probe, test-vector differential, independent-test divergences, review
dispositions) for what was run and what each result does and does not show.
