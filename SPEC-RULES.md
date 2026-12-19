# CIF v15 normative rules (reference deployment)

Every rule has an id. A conforming implementation refuses (reverts) whenever a rule is violated. Rules are about observable
behaviour of the contracts: `AnchorSetRegistry` (REG) and `InferenceHub` (HUB), with `AttesterBond` (HUB-X, v16), the
bisection game `DisputeBisection` (RE, v16) and `ReceiptDispute` (T3, v17); since v21 (D14) they also bind
  `WatcherRegistry` (T3-16 to T3-19, and since v22 T3-24 to T3-26), which since v22 (S1) holds the watch's seat money
  (`claimSeat`, `closeWatch`) and the watchers' bounty credits (`withdrawCredit`). Since r70 they also bind the optional
ERC-8004 adapter `Erc8004CifValidator` (ADP), which no other contract calls.
Since r71 they also cover the optional T4 contract `T4Settlement` (T4), which no other contract calls and which the hub
does not know. This edition ships that contract and its tests (`t4/src/T4Settlement.sol`, `t4/test/`): the 1-of-1
deployment is TESTED, and a genuine RISC Zero seal has settled against the vendored Groth16 verifier on a local EVM
(VERIFICATION §r73). Where a T4 rule names an error, the name is normative and a conforming implementation declares it. Encodings are in `contracts/src/CifTypes.sol`
and `contracts/src/ReportLib.sol` (v22: the three the T3 rules use without spelling them out are
a trace leaf's hash, `keccak256(abi.encode(D_LEAF_TRACE, traceRoot, steps, specId, finalStateHash))`, proved into
`evidenceRoot` by `Merkle.verify` with sorted-pair keccak; the receipt digest, `keccak256(abi.encode(D_RECEIPT,
receipt))`; and the domain tags `D_LEAF_TRACE`, `D_RECEIPT` and `D_T3_CLAIM`, the `keccak256` of "cif17/leaf/trace",
"cif15/receipt-v2" (r67, when the receipt gained `payeesDigest`; "cif15/receipt" before) and "cif17/t3-claim"; T3-21 spells out the prefix claims' own tag, `D_T3_PREFIX`); the report framing is the Chainlink KeystoneForwarder's (109-byte header, signatures over
`keccak256(abi.encodePacked(keccak256(rawReport), reportContext))`).

Errors (v22): where a rule names an error, a refusal under that rule reverts with that error, and the
error's arguments mean what its declaration in `contracts/src` names them (`DrawExpired(uint64 lastBlock)` carries the
draw window's last block). Where a rule names no error, any revert conforms: the reference contracts' own error for
such a refusal is in their declarations, and a test that expects it tests the reference deployment, not conformance.
A call that breaks more than one rule may revert with the error of any of them, except where the rules order the
checks ("in this order", or "before", "after" or "first" said of a check). Events are read the same way: an event
a rule names is required, with the fields its declaration names; an event no rule names is the reference's own.
(r67) The hub's `BadRequest` and `BadReceipt` carry a `uint8` code, not a reason string: SPEC.md's table (Section 4.4,
`contracts/src/CifErrorCodes.sol`) makes the numbers normative, and a refusal written here as `BadRequest(2)` or
`BadReceipt(29)` is that code.

Scope (v23). These rules constrain transitions and their guards, plus the few views a rule names by hand (`claimOf`,
`deadlineOf`, `midOf`, `maxDuration`, and since r70 the adapter's `requestHashOf` and `verdictOf`). The rest of the ABI's
view surface is out of scope: a getter no rule names may exist, may be called anything, and its correctness is not claimed
here - it follows, if at all, from the storage layout these rules constrain. A conformance suite that requires one
particular unnamed getter tests the reference deployment, not these rules.

Words: *roster* = the oracle network's signer addresses in order; *f* = fault bound; *quorum* = at least f+1 DISTINCT roster
signers; *head* = newest accepted anchor set; *bundle* = `(rawReport, context, sigs[])`.
*the margin* (T3-25) = the gas the registry keeps beyond `requestGas` so that its one VRF request is always
forwarded the full `requestGas` (EIP-150 lets a call forward at most 63/64 of the gas left). What conforms is that
guarantee: `InsufficientRequestGas` rather than a starved request. The threshold is the reference's own
(`VRF_GAS_MARGIN` = 20,000), so a test that pins it tests the reference deployment.

## Signatures (SIG)

- SIG-1 Every signature is exactly 65 bytes; `v` is 0/1 or 27/28. Anything else reverts.
- SIG-2 A signature that recovers to the zero address, or to an address outside the roster being checked, reverts (no "count only
  the valid ones" mode).
- SIG-3 The same roster member twice reverts, even with different signature bytes.
- SIG-4 A raw report shorter than 109 bytes reverts.
- SIG-5 The 109-byte header is `version(1) execId(32) timestamp(4) donId(4) configVersion(4) workflowId(32) workflowName(10)
  workflowOwner(20) reportId(2)`; the payload follows.

## Registry (REG)

- REG-1 (v20.1) A registry needs at least one entrypoint (forwarder or direct). A forwarder needs a workflow owner.
  The constructor refuses an `equivocationBurnBps` of zero or above 10,000 (`BadBurn`).
- REG-2 A body is accepted only if: `schema == 15`; `1 <= roster.length <= 31`; roster has no zero and no repeated address; `f >= 1`
  and `roster.length > 3f`; `validFrom < validUntil`; `maxReceiptAge > 0`.
- REG-3 Genesis (the constructor body) must have `supersedes == 0` and `validFrom <= now < validUntil`. The genesis body, the
  chain id and the registry address are the trust root; nothing signs them.
- REG-4 `publish` (direct mode) requires the payload to be an `AnchorReport` with `kind == 1`, `chainId == block.chainid`,
  `registry == address(this)`.
- REG-5 The body's `sequence` strictly exceeds the head's; `supersedes` equals the head's digest; `validFrom <= now < validUntil`.
- REG-5a (r45) Collateral continuity: when a bond is attached and its `liveFreeFloor()` is nonzero, every roster member of
  an admitted body must hold at least that floor as `slashableOf` (`MemberBelowFloor`), the body's window may not end more
  than `MAX_SET_WINDOW` (30 days) after its acceptance (`SetWindowTooLong`), and `_accept` extends
  `lockUntil(member, validUntil)` for each member. A lock keeps the floor slashable, not merely unwithdrawn:
  `requiredFreeFloor` returns the floor while `block.timestamp < lockedUntil`, so `requestUnbond` cannot take a locked
  member's slashable stake below the floor. Genesis (REG-3) is exempt, because it is published before any deposit exists;
  at a floor of zero both rules are off and the pre-r45 behaviour stands. A deployment with a nonzero floor must name the
  registry a slasher, or its first rotation reverts `NotSlasher`.
- REG-5b (r69) Hand-over lock: under the same conditions as REG-5a, accepting a body whose publishers differ from the
  head's (by either entrypoint; a change of `donId`, `configVersion` or `f` alone counts, as in REG-7) also extends
  `lockUntil(member, now + EVIDENCE_WINDOW)` for every member of the outgoing (head's) roster, so none of them can unbond
  below the floor while that roster's evidence can freeze (REG-10c). A lock restores nothing: a member whose slashable
  stake is already below the floor stays below it, and the lock does not stop another slasher from taking the floor. A
  body with the head's publishers places no such lock.
- REG-6 The `prev` bundle's header `donId` and `configVersion` equal the head's, and it carries at least `f_head + 1` distinct
  signers of the head's roster.
- REG-7 If the body's publishers (donId, configVersion, f, roster) differ from the head's, a `next` bundle is also required: same
  payload bytes as `prev`, header donId/configVersion equal to the body's, at least `f_body + 1` distinct signers of the body's
  roster. If they do not differ, `next` must be entirely empty.
- REG-8 A report's `workflowId` is not checked in direct mode (the quorum is the authority).
- REG-9 Forwarder mode (`onReport`): only the pinned forwarder may call; the metadata's workflow owner must equal the pinned
  owner; the payload's workflow leaf must have role 2 (anchor publisher), `sha == workflowId`, `validFrom <= now < validUntil`,
  and a Merkle proof into the HEAD's `verifiersRoot`. Body rules REG-2, REG-4, REG-5 apply. Rotation (REG-6/7) is NOT checked in
  this mode: signing-set membership is Chainlink's to govern.
- REG-10 `reportEquivocation(bundle)`: the payload body has the sequence of an accepted non-genesis set, a different digest, and
  the same `supersedes`; the bundle carries a quorum of the roster of the set that governed that sequence (the predecessor), under
  that set's donId/configVersion. On success, if the evidence is timely (REG-10c), the registry is frozen: `frozen() == true`, `live() == false`, and every later
  `publish`/`onReport` reverts (`Frozen`); `reportEquivocation` does not, and later evidence still slashes (REG-10a).
  Genesis cannot be challenged.
- REG-10a (v16) Evidence stays admissible after the registry is frozen: the freeze happens once and emits one
  `AnchorEquivocation`; a later evidence bundle with a different conflicting body is still verified and still slashes
  the signers of both sets whose offence at that sequence is not yet settled (REG-10b, r69), and never unfreezes.
- REG-10b (v20.1) An accepted record carries the bitmap of roster indices that signed the bundle it was accepted
  from (zero in forwarder mode). `reportEquivocation` slashes the publishers whose bit is set in **both** the accepted
  record's bitmap and the evidence bundle's bitmap, each for its whole free stake split as HUB-X5 with the registry's own
  `equivocationBurnBps`: `free - pay` to the burn address first, then `pay` to the caller. With no bond contract it
  freezes only (and late evidence, REG-10c, then changes no state). (r69) Each slash first claims the
  offence (sequence, signer) in the bond (`claimOffence`, the hub's V20-O4 record) under the key
  `keccak256(abi.encode(keccak256("cif15/anchor-offence"), chainid, registry, sequence))`: the first filing that finds
  free stake settles it, and a later filing about that sequence, the same evidence or another conflicting body, takes
  nothing from that signer, whatever it has deposited since; a filing that finds nothing slashable leaves it open.
- REG-10c (r69) Timeliness: evidence freezes only if the publishers of the predecessor that governed the challenged
  sequence are the head's, or `block.timestamp < tenureEnd(their publishersDigest) + EVIDENCE_WINDOW` (30 days).
  `tenureEnd` is set to the block time for the head's (outgoing) publishers whenever a body whose publishers differ from
  the head's is accepted, by either entrypoint; it is zero for publishers that never stopped governing. Late evidence
  emits `LateAnchorEquivocation(sequence, acceptedDigest, otherDigest, tenureEnd)`, does not freeze, and still slashes
  as REG-10b does: nobody about a record accepted in forwarder mode, whose bitmap is zero, and nobody with no bond
  contract, so in either case late evidence changes no state: it emits `LateAnchorEquivocation`, and any other event
  is the reference's own (with a bond contract, its slash summary with zero signers and a zero total).
- REG-11 `live()` is true iff not frozen and `validFrom <= now < validUntil` of the head.
- REG-12 A set is never accepted twice, never out of order, and a rejected call leaves state unchanged.

## Hub: request (HUB-R)

- HUB-R1 `request` reverts unless the registry is live.
- HUB-R2 `tier` is 1, 2 or (v17, T3-2) 3. `k >= 1`; tiers 1 and 3 need `k == 1`; tier 2 needs `k <=` the head's roster size.
- HUB-R3 `modelRoot`, `queryCommitment`, `paramsDigest` are non-zero; `maxUnits > 0`; `unitPrice > 0`.
- HUB-R4 `now < deadline <= now + 30 days`; `finalityWindow <= 7 days`; `callbackGas <= 2,000,000`.
- HUB-R5 The hub pulls exactly `unitPrice * maxUnits` of the token; a token that moves a different amount, or returns false,
  reverts. `callback == 0` means the requester.
- HUB-R6 The request id is `keccak256(abi.encode(tag, chainid, hub, requester, nonce))` with a per-requester counter.

## Hub: settle (HUB-S) — all of these must hold, otherwise the call reverts and nothing changes

- HUB-S1 Payload `kind == 2`; `receipt.chainId == block.chainid`; `receipt.hub == address(hub)`.
- HUB-S2 The request exists and is Open; `now <= deadline`; the registry is not frozen.
- HUB-S3 The receipt's anchor sequence is an accepted record, its digest equals the receipt's `anchorDigest`, and
  `0 <= head.sequence - receipt.anchorSequence <= request.maxAnchorLag`.
- HUB-S4 `record.validFrom <= executedAt < record.validUntil`; `executedAt <= now`; `now - executedAt <= record.maxReceiptAge`.
- HUB-S5 The producing workflow: leaf role 1 (appraisal), `sha == workflowId` from the signed/forwarded header, `validFrom <= now <
  validUntil`, Merkle proof into the record's `verifiersRoot`.
- HUB-S6 Weights: `receipt.modelRoot == request.modelRoot == leaf.modelRoot`; `leaf.manifestDigest == receipt.manifestDigest`;
  proof into the record's `modelsRoot`.
- HUB-S7 Runtime: `leaf.runtimeClass == receipt.runtimeClass`; leaf status is admitted (1); request's class is 0 or equal; proof
  into the record's `runtimeClassesRoot`.
- HUB-S8 Tier: `receipt.tier == request.tier`, `receipt.k == request.k`; the attester bitmap has no bit at or above the record's
  roster size; tiers 1 and 3 have exactly one attester; tier 2 has at least `max(k, t)`, where `t = floor((n + f_record) / 2)
  + 1` for a direct-mode settle (r40; `n` is the record's roster size) and `t = f_record + 1` through the forwarder; a tier-3
  report also passes T3-3.
- HUB-S9 Binding: `queryCommitment`, `recipientsDigest`, `paramsDigest` equal the request's; `units <= maxUnits`.
- HUB-S10 Output: if the request asked to reveal, `output.length <= 8192` and `outputCommitment == keccak256(abi.encode(tag,
  requestId, keccak256(output)))`; otherwise `output` is empty.
- HUB-S11 Direct mode only: the header `donId`/`configVersion` equal the anchor record's; the bundle carries at least `f_record + 1`
  distinct signers of the record's roster, and (r40) every attester the receipt's bitmap names is one of them, at every tier
  (`AttesterDidNotSign`). Forwarder mode only: the caller is the pinned forwarder, the header owner equals the pinned
  owner.
- HUB-S12 A settled request cannot be settled again; an expired or voided request cannot be settled.

## Hub: money (HUB-M)

- HUB-M1 `charge = unitPrice * units`; `fee = charge * feeBps / 10000`; `payout = charge - fee`; `refund = escrow - charge`.
- HUB-M2 The payout is split equally among the attesters in ascending roster index; the remainder goes to the lowest index. The fee
  is credited to the treasury, the refund to the requester. `charge + refund == escrow` and the three credits sum to the escrow.
  (r67, V15-O4) A tier-1 or tier-2 receipt may name its payees instead: with a nonzero `payeesDigest` the report's `payees`
  must hash to it (`keccak256`, else `BadReceipt(30)`) and be `n` records of 22 bytes, a 20-byte address then a 2-byte
  big-endian basis-point share, with `1 <= n <= 16` (`BadReceipt(31)`); record by record, a zero address or a zero share is
  refused (`BadReceipt(32)`), and so is a running sum above 10,000 (`BadReceipt(33)`); the shares must end at exactly
  10,000 (`BadReceipt(33)`). Each record after the first is credited `floor(payout * share / 10,000)` and the first the
  rest, in place of the attesters' split. A zero `payeesDigest` requires `payees` empty (`BadReceipt(31)`). These checks are
  made in this order, after HUB-S, even when the payout is zero; a tier-3 receipt names no payees (T3-3).
- HUB-M3 Credits are pulled with `withdraw(to)`; a second withdrawal reverts `NothingToWithdraw` at zero credit; the transfer happens after the balance is zeroed.
- HUB-M4 `refund(id)`: only for an Open request strictly after its deadline; credits the whole escrow; the request becomes Expired.
- HUB-M5 The hub's token balance always equals the sum of open escrows plus unclaimed credits.

## Hub: delivery (HUB-D)

- HUB-D1 If `callbackGas > 0` the hub calls the consumer's `onCertifiedInference(result, output)` with exactly that gas; the
  consumer reverting or burning its gas does not revert settlement (a `CallbackFailed` event is emitted and the result stays readable).
- HUB-D2 If less than `callbackGas * 64/63 + 60000` gas remains, settlement reverts, so a relayer cannot starve a consumer.
- HUB-D3 `result.final_` is true at settlement iff `finalityWindow == 0`. `finalize(id)` after `settledAt + finalityWindow` marks it
  final once, calls `onInferenceFinal` best effort; before that it reverts; twice reverts; on a tainted request it reverts; on a
  tier-3 request with a live challenge it reverts (T3-8).
- HUB-D4 `isFinal` is true only for a settled, untainted request whose window has elapsed and, for tier 3, that has no live
  challenge (T3-8).

## Hub: evidence (HUB-E)

- HUB-E1 `reportEquivocation(a, b)`: both payloads are receipts (payload kind = receipt) for the same request id with different receipt digests, both for
  this hub and chain, and both authenticated as in HUB-S11. (r68) The evidence binds the request only when each receipt
  meets a necessary condition for its anchor set to have settled the request (the set's validity window and the request's deadline are
  not checked): its `anchorSequence` is at least the request's `anchorFloor` (the head when the request was made, less its `maxAnchorLag`, or zero)
  and, for a Settled request, at most its `settledHead` (the head the settling transaction's anchor check read). Evidence that binds: an Open
  request becomes Voided and its whole escrow is credited to the requester; a Settled one becomes tainted (never final, `result.final_` false, and `finalized`
  cleared), except that since v21 (D15a) a Settled tier-3 request is tainted only when some address is a roster signer
  of both bundles: evidence from disjoint quorums leaves it as it is and its game decides it; the call emits
  `ReceiptEquivocation`. Evidence that does not bind leaves the request as it is and emits `EquivocationNotBinding`
  instead; HUB-E3 applies to both. An Expired one
  reverts, as does an unknown request id (`UnknownRequest`); an already-Voided one is accepted and HUB-E3 applies again,
  where a key whose offence on this request is already settled loses nothing more (V20-O4), but no second refund is
  credited. Evidence stays admissible
  after the request has been consumed, so a first report whose quorums do not intersect cannot foreclose a later one.
  Two different digests are evidence even when their outputs agree, so an honest signer signs at most one receipt
  digest per request id, whatever the retries, duplicate triggers or roster changes (v21, PQ-0298 W2).
- HUB-E2 Two identical receipts, or receipts for different requests, revert.
- HUB-E3 (v20) When HUB-E1 holds and the hub has a bond contract, every address that is a roster signer of **both**
  bundles loses its whole free stake (`slashableOf`, HUB-X1), split as HUB-X5: `pay` to the requester if the request had
  Settled and to the caller otherwise (Open, or already Voided: its requester was refunded on the first report, r51),
  the rest to the burn address; whether the evidence binds (r68) changes neither. Addresses that signed
  only one bundle keep their stake, and reserved and pending stake are out of reach. With no bond contract the call
  behaves exactly as in v15. D15a's taint rule (HUB-E1) assumes T3-1: a hub without a bond contract never accepts tier 3,
  so there every Settled request is tainted on any evidence that binds. If the tier-3 adjudicator binding changes, D15a's 28-row
  mutation run is repeated (its one surviving mutant is equivalent only under T3-1).

## Hub: stake (HUB-X, v16)

- HUB-X1 (v20) `slashableOf(who) = bondOf(who) - pendingOf(who) - reservedOf(who)`: the free part, and a slasher may
  take at most that. Neither a hold (HUB-X6) nor a lock (HUB-X7) widens it, and a reservation (HUB-X8) is never within
  its reach. Every entry point preserves `bondOf >= pendingOf + reservedOf`.
- HUB-X2 Only an address named by the deployer before the slasher set was frozen may slash; `deposit` reverts until the
  set is frozen; after freezing no slasher can be added or removed and the set cannot be frozen again.
- HUB-X3 (v20) `slash(who, amount, beneficiary)` pays the beneficiary and returns the amount actually taken (at most
  the amount asked for). It applies no test that the beneficiary is the signer, and refuses only a zero-address
  beneficiary (`ZeroAddress`): it pays exactly the beneficiary it is given, and transfers nothing when the free part is
  zero.
- HUB-X5 (v20, replaces the v16 self-report rule) The bond contract has no "the beneficiary is the signer" test. On
  the hub's equivocation path, for each signer of both bundles, `pay = free * (10_000 - equivocationBurnBps) / 10_000`
  rounded down and `burn = free - pay`; the burn share goes to the burn address and `pay` to the beneficiary. Something
  therefore burns whenever anything is taken, and a signer that reports itself, from its own address or another it
  controls, keeps at most the unburned fraction. The hub's constructor refuses `equivocationBurnBps == 0` or above
  10,000 (`BadBurn`).
- HUB-X4 (v20) `requestUnbond(amount)` requires `amount > 0`, no pending request already (`PendingExists`) and
  `amount <= slashableOf` (`ExceedsSlashable`) and, since v20.1, `slashableOf - amount >= requiredFreeFloor(caller)`
  (`BelowFreeFloor(who, left, floor)`, HUB-X9), and sets `readyAt = now + unbondingPeriod`; `cancelUnbond` clears both;
  `withdraw` refuses `NoPending`, then `OnHold`, then `StillLocked`, then `NotReady`, and pays at most
  `bondOf - reservedOf` of the pending amount (reverting `BelowReserved(pending, 0)` when that cap is zero), clearing what
  it paid.
- HUB-X6 (v20) A slasher may `hold(who)`, counted in `holdsOf(who)` and per slasher in `holdsBy(slasher, who)`, and
  may `release(who)` only a hold it placed (`NotHeld` when its own count is zero). While `holdsOf(who) > 0`, `withdraw`
  refuses `OnHold`; `slashableOf` is unchanged. A hold on an address with no bond is allowed and does nothing until it
  deposits. No contract in this release places one since v20: tier 3 uses a reservation (HUB-X8).
- HUB-X7 (v20) A slasher may `lockUntil(who, until)` for any `who` and any `until`: `lockedUntil(who)` becomes
  `until` only if that is later (`LockExtended`), so an earlier time changes nothing and emits nothing, and the lock ends
  by itself. While `block.timestamp < lockedUntil(who)`, `withdraw` refuses `StillLocked`; `slashableOf` is unchanged.
  No contract in this release sets one since v20: tier 3 uses a reservation (HUB-X8).
- HUB-X8 (v20, new) Reservations. `setReserver(who)` is deployer-only, before the freeze, once
  (`ReserverAlreadySet`); naming the reserver adds nothing to the slasher set, and `slash`, `hold`, `release` and
  `lockUntil` check only that set. Since v20.1 the tier-3 dispute contract is the reserver and not a slasher (T3-1).
  Only the reserver may call `reserve`, `discharge` and `releaseReservation` (`NotReserver`). `reserve(id, who, amount)`
  requires, in this order, a nonzero `who` (`ZeroAddress`), a nonzero `amount` (`ZeroAmount`), no existing reservation
  on `id` (`ReservationClosed`), `amount <= bondOf - pendingOf - reservedOf` (`BelowReserved(amount, free)`) and, since
  v20.1, that `liveFreeFloor` stays free (`BelowFreeFloor`, HUB-X9); it records `{who, amount, LIVE}`, adds to
  `reservedOf(who)` and emits `Reserved`. `discharge(id, payees, amounts)` requires a live reservation, equal lengths
  and a sum equal to the reserved amount (`BadAmounts`), refuses a zero payee (`ZeroAddress`), and marks the reservation
  DISCHARGED, subtracts the amount from `reservedOf` and `bondOf` and pays each nonzero amount. `releaseReservation(id)`
  requires a live reservation, marks it RELEASED and subtracts the amount from `reservedOf` only. Both are terminal and
  exactly once. `reservationOf(id)` returns `(who, amount, status)`, with status 1 live, 2 discharged, 3 released.
  `withdraw` is capped as in HUB-X4, and HUB-X3 can never reach a reservation.
- HUB-X9 (v20.1, new) Bounds and the floor. No account's `bondOf` exceeds `CifTypes.MAX_AMOUNT = (2^256 - 1) /
  10,000`: `deposit(amount)` refuses `amount > MAX_AMOUNT - bondOf(caller)` (`BondCap(who, bond, amount)`) before it
  pulls. `liveFreeFloor` is immutable; `requiredFreeFloor(who)` is `liveFreeFloor` while `reservedOf(who) > 0` or
  `block.timestamp < lockedUntil(who)` (the lock of REG-5a, r45, and REG-5b, r69), else 0. `reserve` requires
  `free - amount >= liveFreeFloor` and `requestUnbond` requires `slashableOf - amount >= requiredFreeFloor(caller)`,
  each refusing `BelowFreeFloor(who, left, floor)`. No other entry point reads the floor: `slash`, `discharge`,
  `releaseReservation`, `cancelUnbond` and `withdraw` behave as without it.

## Dispute bisection (RE, T3 reference)

- RE-1 `open(claimId, respondent, rootChallenger, outputHash, steps, bond, first, last)`: the caller is the game's `opener` when
  one is set (`NotOpener`; v17, zero means anyone); the claim id is unused; `steps >= 1`;
  the respondent is neither zero nor the challenger; `0 < bond <= type(uint256).max / 2` (so `2 x bond` cannot overflow at payout);
  `first` and `last` prove the challenger's states 0 and `steps` against `rootChallenger`; the challenger's final state differs
  from `outputHash` (`SameOutput`). State 0's hash becomes `startHash`. The claim is written before the bond is pulled, and the
  contract's balance delta must equal the bond.
- RE-2 `answer(claimId, rootRespondent, first, last)`: only the named respondent, by its hard deadline (RE-10: `answerWindow`
  after the opening plus the respondent's remaining overtime, the deadline second itself included); `first` and `last` prove the respondent's states 0 and `steps` against `rootRespondent`; state 0 hashes to
  `startHash` (`StartMismatch`) and state `steps` to `outputHash` (`OutputMismatch`). The stage is written before the bond is
  pulled, with the same delta check. On a prefix claim (v22 M2) the answer proves the respondent's states 0 and `h`
  instead; a state at `h` that is final loses at once with `CAUSE_PADDED` (6), both bonds to the challenger, and
  otherwise the two states at `h` differ and the ordinary bisection continues over `[0, h]` (T3-21).
- RE-3 The interval `(lo, hi)` starts at `(0, steps)`. While `hi > lo + 1`, the respondent reveals its state at
  `mid = lo + (hi-lo)/2` with a proof against its own root (turn 0), then the challenger reveals its own with a proof against its
  own root (turn 1); each reveal must come by its hard deadline (RE-10), from the right party, and at the expected
  index (`ProofMismatch(party, index)` otherwise), and starts the next move's
  ordinary window: `decisionWindow` when it converges the game, `turnWindow` otherwise. Equal states set
  `lo = mid`; different ones set `hi = mid` and record both sides' states there. The interval strictly shrinks and at least halves
  (rounded up). A respondent reveal when `hi == lo + 1` reverts `Converged`; the challenger is then never on turn. Every state
  proven in `open`, `answer` or a reveal is emitted in `StateShown(claimId, party, index, state)`, except the respondent's
  state 0, whose hash equals the challenger's state 0 already emitted by `open`.
- RE-4 Invariant from the answer on: both roots hold the same state at `lo` (its hash is stored) and different states at `hi`
  (both hashes stored). `decide(claimId, stateLo, stateHiChallenger, stateHiRespondent)` requires `hi == lo + 1`, its hard deadline not
  passed (RE-10; deciding spends neither reserve), and each argument to hash to its stored value (`StateMismatch`). The verifier is asked about both transitions out of
  `stateLo`. Exactly one valid transition wins and pays the winner `2 x bond`; two valid or zero valid revert
  `Undecidable(bothValid)` and change nothing. Callable by anyone. The verifier must accept exactly the correct successor,
  compared byte for byte, and must return rather than revert (`IStepVerifier`); one that accepts a wrong successor cannot be
  detected by the game.
- RE-5 `forfeit(claimId)` after the hard deadline (RE-10; earlier, `DeadlineNotPassed(claimId, deadline)`), so never while the side that must move has overtime left,
  callable by anyone, recording the cause (RE-12): a claim never answered returns the challenger's own bond
  (`1 x bond`, winner = challenger); mid-bisection, the side whose turn it was loses and the other takes `2 x bond`; a converged
  claim not settled in time returns each side its own bond and names no winner (`Unresolved`).
- RE-6 A claim id is single-use: a finished claim cannot be reopened, answered, revealed on, decided or forfeited again.
- RE-7 The game moves only its own bonds; it never touches a hub's escrow, a receipt's status or a consumer's refund. It does
  not check the claim's terms (`startHash`, `outputHash`, `steps`) against any job or receipt; that is an integration's job.
- RE-8 Every token movement, in and out, is checked by balance delta; a token that reports success without moving the exact
  amount reverts `TokenMisbehaved`. A transfer call that reverts, or answers anything but no data or a first word equal to 1
  (a return shorter than a word, or a first word other than 1), reverts `TransferFailed` (r4.2).
- RE-9 Every state proven in `open`, `answer` or a reveal is at most `maxStateBytes` long, a nonzero constructor parameter
  (`ZeroStateSize`); a longer one reverts `StateTooLarge(length, max)` whatever its proof. `decide` takes only states whose
  hashes were stored from proven states, so it carries at most three of that size (r4.3).
- RE-10 (v21, D16) Timing. The constructor takes `Timing(answerWindow, turnWindow, decisionWindow, respondentOvertime,
  challengerOvertime)`, all `uint32`; `answerWindow` and `turnWindow` are non-zero (`ZeroWindow`) and
  `decisionWindow >= turnWindow` (`DecisionWindowTooShort`). `open` gives the claim `respondentReserve =
  respondentOvertime` and `challengerReserve = challengerOvertime`, and no call refills them. A move's ordinary deadline
  is `answerWindow` after the opening for the answer, `decisionWindow` after the converging move for `decide` (the answer
  itself when `steps == 1`), and `turnWindow` after the previous move otherwise. Its hard deadline is the ordinary one
  plus the remaining reserve of the side that must move (the respondent before the answer and on turn 0, the challenger
  on turn 1), and for `decide` plus the larger of the two. A move made after its ordinary deadline and by its hard
  deadline (that second included) takes exactly its lateness from that side's reserve; `decide` takes nothing, and a
  reverting call changes nothing.
- RE-11 (v21, D16) Views. `deadlineOf(claimId)` is the current hard deadline and reverts `UnknownClaim` or
  `AlreadyDecided`; `claimOf(claimId)` is the claim itself: its `lo` and `hi`, both reserves, its stage and its winner.
  `midOf(claimId)` is RE-3's `mid`, `lo + (hi - lo) / 2` (0 for an unknown claim, the last midpoint once finished).
  `maxDuration(steps) = answerWindow + 2 * ceil(log2(steps)) *
  turnWindow + decisionWindow + respondentOvertime + challengerOvertime` bounds every hard deadline of a claim over
  `steps` transitions, measured from its opening: a side's late moves spend at most its own reserve, and the decision's
  grace is at most the larger reserve left.
- RE-12 (v21, D16) Causes. A claim ends with one cause, set once and read with its stage and winner through
  `outcomeOf(claimId)`: `CAUSE_STEP` (1, `decide`), `CAUSE_ANSWER_TIMEOUT` (2, never answered),
  `CAUSE_RESPONDENT_TIMEOUT` (3) and `CAUSE_CHALLENGER_TIMEOUT` (4, the side on turn missed its hard deadline), and
  `CAUSE_NO_DECISION` (5, converged and not decided in time; no winner), and `CAUSE_PADDED` (6, v22 M2: a prefix
  claim the respondent answered with a trace final at `h`, T3-21); `CAUSE_NONE` (0) while live. A timeout cause
  asserts no censorship, dishonesty or wrong computation, and `NO_DECISION` no verifier failure.

## Tier 3 bound to receipts (T3, v17)

Contracts: `ReceiptDispute.sol` (with `DefenderSeat`), `DisputeBisection.sol`, `InferenceHub.sol`, `AttesterBond.sol`,
`ITraceSpec.sol`, `IReceiptDisputes.sol`. Every term of a dispute is derived from the receipt the hub stored and the request it
answers (SPEC Section 8.2).

- T3-1 (v20.1) Construction. `ReceiptDispute` refuses `NotWired` unless `hub.disputes()` is itself; `BadParams` for a
  zero runtime class, a challenge window of zero or longer than the hub's `MAX_FINALITY`, a `minBond` of zero or above
  `CifTypes.MAX_AMOUNT` (`"bond"`), `defendBps >= 10_000` (`"defend share"`), `indemnityBps > 10_000` or
  `penaltyBps > 10_000` (`"indemnity or penalty"`), a `minPenalty` of zero or above `MAX_AMOUNT` (`"minimum penalty"`),
  `settleGrace == 0` (`"settle grace"`), a hub with no bond contract (`"no bond"`), a bond contract whose token is not
  the hub's (`"stake token"`), a bond contract that names it a slasher (`"slasher"`) and a bond contract whose
  `reserver()` is not this contract (`"not the reserver"`). It reads `spec.specId()` and `spec.stepsPerUnit()` once each (T3-20), builds the game with the
  hub's token, `spec.maxStateBytes()` as the game's
  state cap (zero reverts `ZeroStateSize`) and itself as the game's `opener`, and deploys one `DefenderSeat`. Since v22 (L6) the constructor emits its terms once, `Terms(bondBps, watchers, k, w,
  drawDelay, drawSpan, commitWindow)`, in place of six getters that are gone (`watchK`, `watchW`, `drawDelay`,
  `drawSpan`, `commitWindow`, `bondBps`); `bondFor(p)` gives the bond and `watchers()` stays public. The game
  refuses `NotOpener` to anyone else who opens a claim; the seat refuses `NotAdapter` to any caller but the adapter.
  The contract never slashes, holds or locks, and since v20.1 it must not hold the slasher role. Since v21 (D14) it takes
  `Watchers{registry, k, w, drawDelay, blockSeconds, commitWindow}`, and since v22 (3D) a last `bytes32 deferredSpecId`
  argument, refused `BadParams("deferred spec")` when it is nonzero and equals the eager `specId` (T3-22); a zero
  `registry` turns assigned watchers off, leaving T3-16 to T3-19, T3-24 and T3-25 inert (T3-26: such a deployment is
  otherwise unchanged). With a registry it refuses `BadParams` for `k` of 0 or above 3
  (`"watch seats"`), a `w` of zero or above `MAX_AMOUNT` (`"watch bounty"`), `k * w` above `MAX_AMOUNT`
  (`"watch capacity"`), a `drawDelay` below 2 (`"draw delay"`), `blockSeconds` (`"block time"`), `commitWindow`
  (`"commitment window"`) or `watchers.cMin() >= commitWindow` (`"cMin"`; T3-26), a registry whose token is not the hub's (`"watch token"`), `minChallengeWindow <=
  drawSpan + commitWindow` with `drawSpan = (drawDelay + 256) * blockSeconds` (`"horizon"`), and a registry already
  wired to another dispute contract (`"watchers"`).
- T3-2 Request (hub). `tier == 3` is accepted only if the hub names a dispute contract (else `BadRequest(2)`), the
  request's `runtimeClass` equals `disputes.runtimeClass()` and its `finalityWindow` is at least
  `disputes.minChallengeWindow()`; `k` must be 1. A hub built with `disputes == address(0)` behaves as v16.
- T3-3 (v20) Settlement (hub). A tier-3 receipt has exactly one attester bit (`BadReceipt`), and passes every tier-1
  check; in Mode D that bit must be among the recovered signers (`AttesterDidNotSign`, which r40 applies at every tier,
  HUB-S11). (r67) It names no payees: its `payeesDigest` is zero and its report's `payees` empty, else `BadReceipt(29)`,
  checked after `checkTrace` below. Its report
  payload is a `TraceReport`: the receipt report's fields, then a `TraceLeaf{traceRoot, steps, specId,
  finalStateHash}` and its Merkle path into `receipt.evidenceRoot`. Before any money moves the hub calls
  `disputes.checkTrace(payload, consentBySignature)`, which only the hub may call (`NotHub`) and which refuses
  `EmptyTrace` (zero steps), `UnitsOverTrace` (more units than the trace meters, T3-20), `WrongSpec` (another
  specification), `BadTraceRoot` (a trace root that does not match the leaf's specification, T3-22) and
  `TraceNotInEvidence`, then records the leaf hash as
  `settledTraceOf(requestId)` and emits `TraceCommitted(requestId, traceRoot, steps, finalStateHash)`. In Mode F
  (`consentBySignature`) the payload's last 65 bytes must be the named attester's signature over the receipt digest,
  with a recovery byte of 0 or 1 (`BadConsent` otherwise, including for any other recovery byte). The contract then
  reads the request's terms, computes `I`, `K = max(minPenalty, escrow * penaltyBps / 10_000)`, `R = bondFor(p)` and
  `L = I + R + K`, reserves `L` (HUB-X8: a shortfall reverts `BelowReserved`, and a reservation that would leave less
  than the bond contract's `liveFreeFloor` free reverts `BelowFreeFloor`, HUB-X9, so settlement reverts), and writes the
  book: status LIVE, `tStar = block.timestamp + finalityWindow + _horizon(steps)`, `liability`, `indemnity`,
  `recovery`, `penalty`, attester and requester, with `ReceiptStatus(id, LIVE)`. With assigned watchers (v21 D14) the
  same call opens the receipt's watch, `registry.open(requestId, block.number, block.number + drawDelay, tStar,
  block.timestamp + drawSpan + commitWindow, w, steps, k, attester)` (v22 S1: the attester is the new last argument,
  which `closeWatch` pays the pool's remainder to, T3-19), and reserves `w` for each seat `i < k` under
  `wid_i = keccak256(abi.encode(requestId, "watch", i))` (T3-19), each reservation checked as `L`'s is (HUB-X8,
  HUB-X9). It places no hold and no lock. A tier-3 receipt that no game could be played over, or whose attester has
  less than `L` (with watchers, `L + k * w`) of free stake or would keep less than `liveFreeFloor` free after it, is
  never settled.
- T3-4 (v20) `challenge(o)`. `o.receipt` must be the stored receipt (`WrongReceipt`), `o.trace` the settled leaf
  (`NotTheSettledTrace`), `o.first` state 0 equal to `spec.initialState(requestId, queryCommitment, paramsDigest,
  modelRoot)` (`BadStart`), the book LIVE or, with assigned watchers (v21 D14), INVALID with the caller a drawn watch seat of the receipt
  (`NotChallengeable`; the hub's taint is not tested),
  `block.timestamp < settledAt + finalityWindow` (`WindowClosed`) and, with assigned watchers (v21 D14), `block.timestamp
  >= T_c`, the watch's `commitDeadlineOf(requestId)` (`CommitPhase(requestId, T_c)`, checked with the receipt and the
  trace, before the start state), whoever calls. The claim id is
  `claimIdOf(requestId, rootChallenger, msg.sender)`, the bond `B = bondFor(p)`; the call records the claim (request,
  output commitment, defending root, challenger, attester, bond, and since v21 the challenging root and `won`, false), raises `liveChallenges`, pulls `2B`, emits
  `ChallengeOpened` and opens the game with the adapter as challenger and the seat as respondent,
  `outputHash = finalStateHash` and `steps` from the leaf, so RE-1 applies: a second challenge with the same root and
  challenger is `ClaimExists`, and a challenger whose final state equals the receipt's is `SameOutput`. Another
  challenger opens its own claim.
- T3-5 `defend(claimId, first, last)`: anyone may call while the challenge is live (`AlreadySettled`, `UnknownChallenge`).
  `spec.outputCommitmentOf(requestId, last.state)` must equal the receipt's `outputCommitment` (`OutputNotCommitted`);
  a prefix claim has no output term and skips this check (T3-21). The
  adapter sends `B` to the seat, which answers with the root the claim fixes, so RE-2 applies: the receipt's trace
  root, or on a deferred (tier 3D) receipt the root the attester bound with its first answer (T3-23); while a deferred
  claim has no bound root, `defend` reverts and only `bindAndDefend` can answer (v22, 3D). A receipt whose output
  commitment is not its own trace's final state therefore cannot be defended. A watcher that finds one (v21, PQ-0298 W1)
  challenges with any trace from the specified start whose last state differs from the receipt trace's last state: a
  trace that ends where the receipt's ends is refused (`SameOutput`), and the claim is then won by
  `CAUSE_ANSWER_TIMEOUT`. When the receipt's trace is the honest one and only its commitment is false, the watcher's
  honest trace ends where the receipt's does, so it opens with that trace's last state rewritten; the move is safe
  only because the commitment is false, since against a receipt that opens to its commitment the bisection reaches
  the last step and `decide` rules for the receipt.
- T3-6 `revealDefender` and `revealChallenger`: anyone may call; the move goes to the game through the seat or the adapter,
  and RE-3 proves the state against the root the claim fixed at its opening, or on a deferred (tier 3D) claim at its
  first answer (T3-23), so a caller can make only the move that root allows.
- T3-7 (v20) `settle(claimId)`. Anyone may call; the claim must be live (`UnknownChallenge`, `AlreadySettled`) and
  the game finished (`NotFinished`). First, if the book is LIVE and `block.timestamp >= tStar`, it becomes INDETERMINATE
  (T3-13) while the claim is still counted live. Then: the adapter won → if the book is LIVE it becomes INVALID
  (`ReceiptStatus`), the hub is tainted, `L` is discharged once into this contract (T3-14), which credits `I + R` to
  the book's requester and `K` to the burn address, the whole held charge is credited to the requester, and
  `RequesterRecovered(requestId, requester, refund, indemnity, recovery)` is emitted with the held charge as `refund`; a
  win on a book that is not LIVE (INVALID, or INDETERMINATE from `T*`) does none of that; every winning challenger is
  credited `2B`, and the claim is marked `won` (v21 D14; v22 S1: only `WatcherRegistry.claimSeat`, T3-18, reads it). The seat won → the seat pays `2B`, the challenger is credited `B`, the attester
  `B * defendBps / 10_000` and the burn address `B - share`. No winner → `unsafe` if the book is LIVE, the seat pays
  `B`, the challenger is credited `2B`. The token balance must have risen by exactly the inflow (`TokenMisbehaved`):
  `2B` when the seat won, `B` with no winner, `L` on the win that discharged it and nothing on any other
  win; `liveChallenges` drops last, after the taint;
  `ChallengeSettled(claimId, requestId, outcome, slashed, cause)` reports `L` as `slashed` on the win that discharged
  it, 0 otherwise, and the game's cause (RE-12). The money does not depend on the cause: a win on time pays exactly as a
  `STEP` win (v21 D16). `withdraw` pays the caller's credit and `burn` the burn address's, each refusing zero credit with
  `NothingToWithdraw(who)`; since v22 (S1) the
  registry's bounty credits are paid by its own `withdrawCredit` (T3-16), not by `withdraw`.
- T3-8 (v20) Hub. `finalize` refuses `NotSettled(id)` on a request that is not settled or is tainted, `AlreadyFinal`
  on a request already finalized, and `FinalityPending(readyAt)` before the window has passed; only then, for tier 3,
  `DisputeLive(n)` while claims are live and `NotFinalizable(id)` when `canFinalize` is false. Otherwise it calls
  `onFinal` before the consumer callback. `isFinal` is false for a tainted request and, for tier 3, requires
  `canFinalize`. `taint(id)` is the dispute contract's alone (`NotDisputes`), only on a settled request (`NotSettled`);
  it sets `tainted` and emits `ReceiptDisproven`, and is idempotent. `taintedOf(id)` is the one-slot view of that flag.
- T3-9 (v20.1) Payouts and tokens. Every payout of the adapter, the discharged liability included (T3-14), is a
  credit paid only to its owner, by the owner's `withdraw` (the burn address's by `burn`, which anyone may call), so a
  recipient the token refuses blocks only its own payout; a token that refuses the bond contract's transfer of `L` into
  the adapter makes the winning `settle` revert. The adapter reads the hub's token as the hub does (a plain ERC-20: no
  data or `true`), checks every pull and payout, and what the seat and the bond contract pay in at `settle`, by balance
  (`TokenMisbehaved`), and names a refused transfer
  (`TransferFailed`); the bond contract refuses a failed transfer as `TokenMisbehaved`; the game's own rule is RE-8.
- T3-10 (v20, new) Claim id. `claimIdOf(requestId, rootChallenger, challenger) = keccak256(abi.encode(D_T3_CLAIM,
  hub, requestId, rootChallenger, challenger))`, with the caller of `challenge` as `challenger`.
- T3-11 (v20, new) Statuses and finality. Status 0 none, 1 LIVE, 2 VALID, 3 INVALID, 4 INDETERMINATE; `statusOf`,
  `unsafeOf`, `tStarOf` and `heldOf` expose them and the held charge. `canFinalize(id)` is true for VALID; for any other status
  it is false unless the status is LIVE, `unsafe` is false, no claim is live, the request is untainted,
  `block.timestamp >= settledAt + finalityWindow` and, with assigned watchers, the receipt's watch is complete
  (`WatcherRegistry.complete`; v22 S5, T3-26). `onFinal(id)` is hub-only, leaves a VALID receipt alone, refuses
  `NotFinalizable` otherwise, and finalises: status VALID, `releaseReservation`, the held `fee` to the treasury and
  `payout` to the attester (`EscrowPaid(id, 0, fee, payout)`).
- T3-12 (v20, new) The held charge. `creditFee(id, escrow, fee, payout)` is hub-only and the hub calls it once per
  receipt; once the receipt holds a non-zero escrow any further call is `BadSum` (a call after a zero escrow is accepted
  and overwrites it), as is a split whose parts do not add up (`fee + payout != escrow`), and an unknown receipt is
  `WrongStatus`. It stores the three amounts. The charge is paid out only at VALID (T3-11) and returned whole to the
  requester on INVALID or INDETERMINATE (`_refundEscrow`, `EscrowPaid(id, escrow, 0, 0)`); it is never paid before
  either.
- T3-13 (v20, new) Horizon and close.
  `T* = settledAt + finalityWindow + game.maxDuration(steps) + settleGrace` (RE-11; v21 D16), frozen at
  settlement and read through `tStarOf`. `close(id)` is open to anyone and accepts only a LIVE book: any other status,
  an unknown id included, is `WrongStatus(id, status)`, and a LIVE book before `T*` is `TooEarly`. LIVE becomes
  INDETERMINATE if it is unsafe, has a live claim, answers a tainted request or, with assigned watchers, its watch is
  incomplete (v22 S5, T3-26), and VALID otherwise. `_indeterminate`
  sets INDETERMINATE, calls `releaseReservation` and refunds the charge; `_finalize` is T3-11's.
- T3-14 (v20, new) Reservation lifecycle (the liability's; each watch seat's is T3-19). At settlement, one
  reservation of `L` per receipt (T3-3); on the first
  winning claim settled while the book is LIVE (so before `T*`), one `discharge` of exactly `L` to one payee, the
  dispute contract itself, which credits it (T3-7);
  on VALID or INDETERMINATE, one `releaseReservation` (T3-11, T3-13). No other call touches it and none can be
  repeated. Since v22 (S1) the registry reaches seat reservations only through `seatMoney(id, i, take)`, and the
  contract derives `wid_i` from `id` and `i < watchK` itself, so no other reservation can be discharged or released
  (T3-19). Tier 3 never runs without a bond contract (T3-1).
- T3-15 (v21, D16; PQ-0294) Deployment. A deployment that claims censorship tolerance publishes its chain and
  canonicality assumptions, its normal and fallback submission paths, how long a defense takes to prepare, its timing
  parameters (RE-10), its concurrency assumption and its failure budget, and says whether its bound is per move or
  cumulative. Its finality window covers discovery and opening, its `settleGrace` covers settling, and its watchers
  submit promptly and switch to a fallback path with headroom. Where these are not established it claims no finite
  censorship tolerance and no full recovery.
- T3-16 (v21, D14) Watcher registry. `WatcherRegistry(token, unbondingPeriod, minFirstBond, cMin)` refuses a zero token (`ZeroAddress`), a zero
  cooldown (`BadCooldown`), a zero minimum (`ZeroAmount`) and a zero `cMin` (`BadCMin`; T3-26); `setDisputes(who)` is the deployer's alone (`NotDeployer`), once
  (`AlreadyWired`), never zero. `deposit(amount)` refuses zero (`ZeroAmount`), a first deposit below `minFirstBond` (`BondBelowMinimum(amount)`)
  and a bond above `MAX_AMOUNT` (`BondCap`), and pulls `amount`, checked by balance (`TokenMisbehaved`). A watcher's
  weight is `bondOf - pendingOf`. Since v22 (ZS) a watcher without a slot takes one at its first weight write: a freed
  slot if any, else the next unopened one of the 65,536 (`TooManyWatchers` when all are open and none is free),
  emitting `SlotTaken`.
  Every change of it writes a checkpoint `(block, sum)` to the leaf of the watcher's slot and each ancestor of a sum
  tree of 2^16 leaves (within one block the last write wins), so `weightAt(who, b)` reads the checkpoint of the slot
  `slotAt(who, b)` held at block `b` and `totalWeightAt(b)` reads the root at block `b`; a first deposit counts from its
  own block. A slot's checkpoints are never reset when it changes hands, so a previous holder's weight stays readable at
  past blocks (v22, ZS). `slotAt(who, b)` returns the slot `who` held at block `b` (0 for none) and `occupantAt(slot, b)`
  the slot's holder (zero when free or never used); both histories record the change at the block it happened, and their
  searches widen the stored block number, so a block of 2^64 or more is after every entry (v22 N2, ZS-6). `freeSlotCount()`
  is the free list's length.
  `requestUnbond(amount)` refuses `Locked(lockedUntil)` before the latest `T*` of a receipt the watcher is seated in,
  `PendingExists` while a request is pending, `ExceedsBond` above the weight and, unless it is a full exit, a bond left
  above zero but below `minFirstBond` (`BondBelowMinimum(left)`, the bond left behind, `bondOf - amount`; v22, ZS); it drops the weight at once and sets
  `readyAt = now + unbondingPeriod`. `cancelUnbond` restores the weight. `withdraw` refuses `NoPending`, `NotReady`
  and `Locked`, then pays the pending amount, checked by balance; a payment that takes the bond to zero frees the
  watcher's slot (`SlotFreed`: `slotOf` and `watcherAt` are cleared, both histories record the change at this block and
  the slot joins the free list) (v22, ZS). Since v22 (S1) the registry also holds watchers' bounty credits in its own
  `claimable` ledger, paid only by `withdrawCredit` (`NothingToWithdraw` at zero); `withdraw` never reads `claimable`,
  and the registry's balance covers Σ bonds + Σ credits. The registry slashes nobody.
- T3-17 (v21, D14) Watch and draw. `open` is the dispute contract's alone (`NotDisputes`), once per request
  (`WatchExists`), with `1 <= k <= 3` (`BadK`), `steps >= 1` (`BadSteps`), `drawBlock > settleBlock` (`DrawTooEarly`; header mode
  only: with the VRF beacon the two block arguments are ignored and the snapshot is the request block, T3-25) and
  `commitDeadline < tStar` (`TooEarly`). `draw(requestId)` is open to anyone, once (`AlreadyDrawn`), on a known
  (`UnknownWatch`) and unclosed (`WatchIsClosed`) watch, never later than T3-26's `C_min` cut-off (`DrawTooLate`),
  and in header mode only when `drawBlock < block.number <= drawBlock + 256`, or `<= drawBlock + 8191` when the
  EIP-2935 history contract is accepted (`DrawTooEarly`, `DrawExpired`; T3-24), with `draw(requestId, header)`:
  `header` must
  hash to block `drawBlock`'s hash, `blockhash(drawBlock)` or on the late path the history contract's stored hash
  (T3-24), and be one RLP list whose first 13 items are strings followed by a 32-byte string
  (`BadHeader` otherwise), and that 14th item, `prevRandao`, is the beacon (zero is `NoBeacon`). Seat `i` tries
  attempts `a` from 0 below `MAX_ATTEMPTS = 16`: the point `keccak256(abi.encode(beacon, requestId, i, a)) %
  totalWeightAt(settleBlock)` picks the leaf whose interval of the tree at `settleBlock` holds it, and the seat goes to
  that leaf's holder as of `settleBlock` (`occupantAt(leaf, settleBlock)`), even if the slot has changed hands since
  (v22, ZS); a watcher already seated for the receipt is passed over. A filled seat emits `SeatDrawn` and raises the watcher's
  `lockedUntil` to at least `tStar`; a seat still empty after the cap, or every seat when the total weight is zero,
  emits `SeatEmpty` and stays empty. `seatIndexOf(requestId, who)` is the 1-based seat, 0 for none.
  `checkpointIndex(requestId, i)` is `1 + keccak256(abi.encode(beacon, requestId, i, "checkpoint")) % (steps - 1)`
  when `steps >= 2`; with `steps = 1` there is none.
- T3-18 (v21, D14) Commitment phase and the watch seat's bounty. `commit(requestId, i, c)` is seat `i`'s alone
  (`NotSeat`, `EmptySeat`), after the draw (`NotDrawn`), before `T_c` (`CommitClosed`), once (`AlreadyCommitted`) and
  nonzero (`ZeroCommitment`); `c = keccak256(abi.encode(seat, requestId, rootChallenger, leaf, salt))`, with `leaf`
  the game's leaf at the seat's checkpoint index, or zero when `steps = 1`. No claim opens before `T_c` (T3-4).
  `WatcherRegistry.claimSeat(claimId, salt, state, path)` (v22 S1: it moved here from the dispute contract) is open to
  anyone and refuses `SeatNotPayable(claimId)` unless the claim is `won` (T3-7), the book is INVALID,
  `block.timestamp < tStar`, the claim's challenger holds a seat of the receipt and the registry's own `_paySeat`
  returns nonzero; it reads the claim and the book through the dispute contract's `challengeOf` and `statusOf`, and
  `tStar` from its own watch. `_paySeat` is private and reads only the registry's watch; it refuses, in this order, an
  undrawn watch (`NotDrawn`), a closed one (`WatchIsClosed`), an index at or above `k` (`NotSeat`), a paid seat
  (`SeatAlreadyPaid`) and an empty seat (`EmptySeat`); an unknown watch fails `claimSeat`'s own guard first, as
  `SeatNotPayable`. It computes `leaf = keccak256(abi.encodePacked(j, state))`
  at `j = checkpointIndex(requestId, i)` when `steps >= 2`, and `leaf = 0` otherwise, so the index is bound by the
  hash. It returns 0 when the seat has no commitment, when the commitment does not open to the seat, the request, the
  claim's challenging root, that `leaf` and `salt`, or, with `steps >= 2`, when `leaf` is not in that root under
  `path`; otherwise it marks the seat paid, emits `SeatPaid`
  and returns `w`. `claimSeat` then credits `w` to the seat's watcher in the registry's `claimable` ledger and calls
  `seatMoney(requestId, i - 1, true)` on the dispute contract, which discharges `wid_i` to the registry alone and
  refuses `TokenMisbehaved` unless the registry's balance rose by exactly `w` (the call reverts whole); the seat's one
  `SeatPaid` is `_paySeat`'s. The game's cause does not matter.
  `settle` never pays a watch seat, so settling first cannot void a bounty.
- T3-19 (v21, D14) Watch seat reservations. At settlement, one reservation of `w` per seat under `wid_i` (T3-3),
  whether or not anyone calls the draw. Before `T*` only `claimSeat` ends a reservation: it discharges exactly `w`
  (T3-18) and marks seat `i` paid. `WatcherRegistry.closeWatch(requestId)` (v22 S1: it moved here) is open to anyone
  at or after `T*` (`TooEarly(tStar)`; an unknown watch is `UnknownWatch`, and a deployment without watchers has no
  registry to call), is idempotent, closes the registry's watch (no commitment or payout follows), ends every
  reservation `claimSeat` did not, according to `n`, the number of paid seats (v22, pool): with `n = 0` it releases
  each unpaid seat's reservation, as in v21; with `n >= 1` it discharges each unpaid seat's `w` into the registry under
  the same MF1 balance check as `claimSeat` (`TokenMisbehaved`, the call reverts whole), credits each paid seat's
  watcher `floor((k - n) * w / n)`, and credits the receipt's attester the remainder `(k - n) * w - n * floor((k - n) *
  w / n)`, which is below `n`. It emits `WatchClosed`; a second call pays nothing. Each paid seat ends with
  `w + floor((k - n) * w / n)`, between `w` and `k * w`; a seat whose claim won but whose commitment does not open, or
  which stayed silent or claimed at or after `T*`, gets nothing from the pool. `close`, `_indeterminate` and `onFinal` release only `L`, so a VALID receipt keeps `k * w`
  reserved until `closeWatch`. No seat is paid by `claimSeat` at or after `T*`, and every seat's reservation is its
  own and never `L`'s, so `closeWatch` and a late `settle` never touch the same reservation, in either order (MF2).

- T3-20 (v22, M1) Metered units. A trace specification reports `stepsPerUnit()`, the steps one unit buys, fixed for the
  specification's life; both QVM specifications report 1000. `ReceiptDispute` reads it once at construction, and
  `checkTrace` refuses a receipt whose `units` exceed `ceil(steps / stepsPerUnit())` (`UnitsOverTrace(requestId)`), after
  `EmptyTrace` and before any money moves. Rounding is up, so a one-step trace buys one unit; an attester may charge less
  than its trace allows and never more. A specification that reports zero leaves units unbound, as in v21, and a tier-3D
  receipt is bounded the same way when its trace is supplied. The bound limits what a trace can charge; it does not prove
  that the trace was the work the requester wanted, which is the game's job (T3-21).

- T3-21 (v22, M2) The prefix claim. Each trace specification gains `isFinal(state)`, true exactly for its final
  statuses (QVM v1 HALTED and FAULT; QVM v2 HALTED, TRAP and FAULT), false for a malformed state and never reverting. A
  conforming attester's `steps` is the index of its trace's first final state; settlement does not test it (T3-3), and
  the game voids a padded trace. `ReceiptDispute.challengePrefix(o, h)` requires `0 < h < o.trace.steps`
  (`BadPrefix(h, steps)`), passes `challenge`'s receipt, window, book and commit-phase checks and charges its bond, and
  derives its claim id from `CifTypes.D_T3_PREFIX = keccak256("cif17/t3-prefix")`, the hub, the receipt, the root, the
  challenger and `h`, so a prefix claim never collides with an output claim and claims at different `h` are distinct.
  `DisputeBisection.openPrefix` proves the challenger's states 0 and `h` against its own root and requires its state at
  `h` to be final (`NotFinal`; `h < 1` is `BadTrace(h)`), with no output term. The respondent answers with its own states
  0 and `h` (`defend`: the output-commitment check is skipped because `h != 0`): if its state at `h` is final it loses at
  once with `CAUSE_PADDED` (6, RE-12), both bonds go to the challenger and the game ends at `h`; the receipt is voided as
  on any won claim. Otherwise exactly one state at `h` is final and the ordinary bisection decides over `[0, h]`;
  silence concedes through `forfeit`. Output claims never call `isFinal`, and an honest receipt (its first final state at
  `steps`) beats any prefix claim, because a final state at `h < steps` cannot follow from honest steps.

- T3-22 (v22, 3D) The deferred trace. The dispute contract's last constructor argument is `bytes32 deferredSpecId`
  (T3-1); a nonzero value equal to the eager `specId` is `BadParams("deferred spec")`. `checkTrace` accepts the leaf's
  `specId`, or `deferredSpecId` when it is nonzero, and then refuses `BadTraceRoot(id)` unless a zero trace root comes
  exactly with the deferred id and a nonzero root exactly with the eager one; with `deferredSpecId == 0` the check is
  inert and the deployment behaves exactly as before. A claim is on a deferred receipt exactly when `deferredSpecId !=
  0` and the claim's `rootDefender` is zero (T3-23): a zero root is the deferred profile's and nothing else, so the
  attester binds it with its first answer.

- T3-23 (v22, 3D) Root binding. `bindAndDefend(claimId, root, first, last)` answers a claim with a root the caller
  supplies; `defend(claimId, first, last)` is the same call with a zero root. The checks of `defend` apply
  (`AlreadySettled`, `UnknownChallenge`, and `OutputNotCommitted` for an output claim). An eager claim (its
  `rootDefender` nonzero, or `deferredSpecId == 0`) answers with its committed root, and a nonzero `root` argument
  reverts `AlreadyBound(claimId)`. A deferred claim answers with the root bound for its request once one is
  (`AlreadyBound` on a nonzero argument); while none is bound, only the receipt's attester may answer and `root` must be
  nonzero (`NotAttester(claimId)`, `NotBound(claimId)` otherwise), and the call stores `boundRoot[requestId]`, emits
  `RootBound(requestId, root)` and answers with it. Binding and answering are one call, so a revert in the game's
  `answer` undoes the binding, and a bound root is never replaced. A deferred claim whose binding is never made is
  forfeited to the challenger at its hard deadline (RE-5); a `settle` at or after `T*` ends a LIVE book INDETERMINATE
  first (T3-7), so a missed binding is never paid as VALID.

- T3-24 (v22, S4) The EIP-2935 late beacon path. In header mode, when `blockhash(drawBlock)` is zero and the history
  contract is accepted, `_beacon` reads block `drawBlock`'s hash from it at the fixed address
  `0x0000F90827F1C53a10cb7A02335B175320002935`, with a static call whose calldata is exactly the 32-byte block number;
  when the contract is not accepted a zero `blockhash` is `NoBeacon(drawBlock)`. A call that reverts, returns other than
  32 bytes or returns zero is `BadHeader(drawBlock)`, so a draw block the contract has not filled cannot be drawn on the
  late path. The contract is accepted only when the `EXTCODEHASH` of that address equals
  `0x6e49e66782037c0555897870e29fa5e552daf4719552131a0abce779daec0a5d`; neither the address nor the hash is
  configurable. The window ends at `drawBlock + 8191` when it is accepted and at `drawBlock + 256` otherwise
  (`DrawExpired`); the header must still hash to the hash and carry a nonzero 14th item (`BadHeader`, `NoBeacon`). The
  beacon's bias is unchanged: the same header is proved against the same hash.

- T3-25 (v22, S4) The VRF beacon variant. `setBeacon(coordinator, keyHash, confirmations, callbackGas, requestGas,
  vrfLead, arbClock)` is the deployer's alone (`NotDeployer`), once (`AlreadyBeacon`), before `setDisputes`
  (`AlreadyWired`), and refuses a zero coordinator (`ZeroAddress`), `vrfLead <= cMin` (`BadVrfLead`),
  `requestGas < 100,000` (`BadRequestGas`) and `callbackGas == 0` (`BadCallbackGas`); it creates a subscription the
  registry owns, adds the registry as its only consumer and leaves no function that cancels, transfers or removes
  anything on it. With the beacon set, `open` makes exactly one request (`requestRandomWords`), skipped with
  `VrfUnavailable` when the commit deadline is not more than `vrfLead` seconds away, and a reverted request also leaves
  `VrfUnavailable`; no function re-requests (a second `open` is `WatchExists`), so a withheld word ends the watch with
  no seats, never a re-roll, and a request that cannot be forwarded `requestGas` plus the margin is
  `InsufficientRequestGas`. `drawBlock` becomes the request block and `drawDeadline` is `T_c - vrfLead` (zero when
  `T_c <= vrfLead`, a case whose request is always skipped); `rawFulfillRandomWords` stores
  `keccak256(abi.encode(words[0]))` as the beacon only from the fixed coordinator (`NotCoordinator`) and only by
  `drawDeadline`, and is otherwise ignored without a revert (unknown id, beacon set, closed watch, late word, empty
  array). In this mode `draw` reads the stored word (zero is `NoBeacon`), ignores `header`, has no block bounds and
  fills the seats from the word; with `arbClock` set, every checkpoint write (the weight sums and both holder
  histories) and the stake snapshot are keyed to `ArbSys(100).arbBlockNumber()` instead of `block.number`, so a
  snapshot cannot take stake bonded after settlement.

- T3-26 (v22, S5) Watch completeness and the `C_min` cut-off. The registry's `cMin`, a fourth constructor argument
  (zero is `BadCMin(cMin)`), is the least commitment time a draw must leave; `ReceiptDispute` refuses
  `BadParams("cMin")` when `watchers.cMin() >= commitWindow`. `draw` refuses `DrawTooLate(commitDeadline - cMin)` when
  `block.timestamp + cMin > commitDeadline`, before any mode check, so no seat is drawn with less than `cMin` left to
  commit. `WatcherRegistry.complete(requestId)` is true when the receipt has no watch (`tStar == 0`) or its watch filled
  all `k` seats (`filled == k`). A receipt whose deployment has a registry is VALID only if its watch is complete:
  `canFinalize` requires it (T3-11), and at `T*` `close` sends an incomplete watch INDETERMINATE, releasing the
  liability, refunding the charge and burning nothing (T3-13); the hub's `finalize` then refuses `NotFinalizable` (or
  `DisputeLive(live)` while a claim is still live), and the consumer reads `statusOf` or the `ReceiptStatus` event. A
  deployment with no registry is unchanged. `closeWatch` is unchanged: no seat can be paid on an INDETERMINATE receipt
  (T3-18), so `n = 0` and every reservation is released.

## ERC-8004 adapter (ADP, r70)

`Erc8004CifValidator` (SPEC Section 11.2) is optional: no other contract calls it, and the hub is unchanged by it. Below,
`q` is the hub's `requestOf(cifRequestId)`, `<t>` is `q.p.tier` as one decimal digit, and an *entry* is the ERC-8004
validation registry's record for a request hash.

- ADP-1 (r70) Construction. The constructor refuses `NotAContract(hub)` when the hub's address holds no code and
  `NotAContract(registry)` when the registry's holds none. Both are fixed for good: the adapter has no owner, no payable
  function and no function that changes either.
- ADP-2 (r70) Request hash. `requestHashOf(cifRequestId, outputHash, salt)` is
  `keccak256(abi.encode(D_ERC8004_REQUEST, block.chainid, hub, cifRequestId, outputHash, salt))`, where
  `D_ERC8004_REQUEST` is the `keccak256` of "cif15/erc8004-request" and `outputHash` the `keccak256` of the output bytes.
- ADP-3 (r70) Verdict. `verdictOf(cifRequestId, outputHash)` returns `(response, tag, responseHash)`, decided in this
  order: (1) `q.status` is `None`: it refuses `UnknownRequest(cifRequestId)`; (2) `Voided`: `(0, "cif-voided-t<t>", 0)`;
  (3) `Open` while `block.timestamp <= q.p.deadline`: it refuses `Undecided(cifRequestId)`; `Open` after the deadline,
  or `Expired`: `(0, "cif-expired-t<t>", 0)`; (4) settled and tainted: `(0, "cif-tainted-t<t>", q.receiptDigest)`;
  (5) tier 3, `block.timestamp` at or after `hub.disputes().tStarOf(cifRequestId)`, and `isFinal(cifRequestId)`
  false: `(0, "cif-indeterminate-t3", q.receiptDigest)`; (6) `q.p.revealOutput` false: it refuses
  `OutputSealed(cifRequestId)`; (7) `keccak256(abi.encode(D_OUTPUT, cifRequestId, outputHash))` is not the result's
  `outputCommitment`: `(0, "cif-mismatch-t<t>", q.receiptDigest)`; (8) otherwise `(100, "cif-final-t<t>",
  q.receiptDigest)` when `isFinal(cifRequestId)` holds, and `(100, "cif-settled-t<t>", q.receiptDigest)` before.
- ADP-4 (r70) Post. `post(cifRequestId, outputHash, salt)`, with `h = requestHashOf(cifRequestId, outputHash, salt)`,
  acts in this order: (1) it reads the entry for `h` (`getValidationStatus`) before it reads the hub, and refuses
  `NotThisValidator(validator)` when the entry names another validator (a registry that refuses an unfiled hash, as the
  ERC's reference registry does, refuses the call); (2) it takes ADP-3's verdict, refusing where ADP-3 refuses; (3) when
  the response is not 0 and the entry's current response is not 100, it refuses `NotAgentsRequest(agentId, requester)`
  unless `q.requester` is the entry's agent's owner (`ownerOf`) or agent wallet (`getAgentWallet`) in the registry's
  `getIdentityRegistry()`, so an ERC-721 approval does not count; (4) when the response, the response hash and the tag
  all equal the entry's, it writes nothing and returns false; (5) otherwise it calls
  `validationResponse(h, response, "", responseHash, tag)`, emits `Posted(h, cifRequestId, response, tag)` and returns
  true. `post` has no caller check: anyone may call it.

## Properties (checked by fuzz / invariants)

- P1 No sequence of calls creates tokens: hub balance == open escrows + unclaimed credits.
- P2 Every signature check is bound to one roster: a quorum of a different roster never settles.
- P3 Replaying any accepted report reverts.
- P4 Flipping any single byte of a signed raw report makes the call revert: the signatures cover every byte of the raw report (header and
  payload), so a changed byte recovers to a foreign signer.
- SP-1 (v22, pool) A lone winning seat ends with `k * W`: the unpaid seats' `(k - 1) * W` leaves the attester's bond and
  arrives in the registry in full (MF1), and nothing stays reserved.
- SP-2 (v22, pool) When every seat wins, `closeWatch` moves nothing.
- SP-3 (v22, pool) With two winners of three, each gets `W + floor(W / 2)` and the attester gets the odd unit.
- SP-4 (v22, pool) A seat whose claim won but whose commitment does not open shares nothing, and the paid seat takes
  both unpaid seats' `W`.
- SP-5 (v22, pool) With no paid seat, every reservation is released, as in v21; a non-seat claimant gets only its `2B`.
- SP-6 (v22, pool) A second `closeWatch` pays nothing.
- ZS-1 (v22, ZS) No deposit below the minimum opens a slot, and a zero minimum is refused at construction.
- ZS-2 (v22, ZS) An unbond leaves zero or at least the minimum; a partial withdrawal keeps the slot.
- ZS-3 (v22, ZS) A full withdrawal frees the slot, and the next newcomer reuses it, also at the 65,536 cap.
- ZS-4 (v22, ZS) A draw for settle block `B` seats `B`'s holder of a slot that has changed hands since, and never the
  newcomer.
- ZS-5 (v22, ZS) A recycled slot's new holder is drawn at its own weight from its own block on.
- ZS-6 (v22, ZS) The holder histories and weight views are correct at blocks of 2^64 and above.
- ZS-7 (v22, ZS) With no reuse, the pool and per-watcher checkpoints equal the frozen v21 registry's at every block of a
  mixed deposit, unbond, cancel and withdraw script.

- **T4-1 (r71) The fourth tier is not the hub's.** `InferenceHub.request` refuses any tier but 1, 2 and 3, and this edition
  changes neither the hub's bytes nor its tiers. A T4 request is a `T4Settlement.request` with its own escrow, and its id is
  `keccak256(abi.encode(D_REQUEST, block.chainid, address(this), requester, nonce))`, derived exactly as
  `CifTypes.requestId` derives the hub's. The escrow is exactly `unitPrice * maxUnits`, pulled and checked by balance
  delta; `maxUnits`, `unitPrice` and `deadline` follow the hub's bounds (`CIF_REQ_PRICE`, `CIF_REQ_DEADLINE`).
- **T4-2 (r71) The journal binds the request.** Settlement refuses (`BadJournal`, `WrongChain`, `WrongSettlement`,
  `UnknownRequest`, `WrongSpec`, `RequestMismatch`) unless every journal word equals its counterpart as Section 8.5.3
  lists, and unless the request is Open, inside its deadline and inside `validUntil`. A journal from another chain, another
  settlement, another request, another specification, another model or another query never settles.
- **T4-3 (r71) Canonical journal only.** The journal is 320 bytes, `abi.encode` of the ten static values of Section 8.5.2;
  settlement decodes it, re-encodes it and refuses (`BadJournal`) unless the bytes are identical, so non-canonical padding
  in `settlement` or `steps` cannot be hidden behind a decode.
- **T4-4 (r71) The verifier is pinned by code.** Settlement refuses (`WrongVerifier`) unless `EXTCODEHASH(verifier)` equals
  the immutable `verifierCodehash`, and refuses (`BadProof`) unless a `staticcall` of `verify(seal, imageId,
  journalDigest)` succeeds with no return data, where `journalDigest = sha256(journal)` (SHA-256; erratum 36). A
  verifier that reverts, returns data or answers false refuses the
  settlement; the settlement's own error names the failure. No router, proxy or upgradeable verifier is accepted.
- **T4-5 (r71) The output is the journal's.** Settlement refuses (`EmptyOutput`) unless `output` is non-empty and
  (`OutputMismatch`) unless `keccak256(output)` equals the journal's `outputDigest`; the stored `outputCommitment` is
  `keccak256(abi.encode(D_OUTPUT, requestId, keccak256(output)))`, the hub's own encoding.
- **T4-6 (r71) Metering.** `steps` is at least 1; `units = ceil(steps / stepsPerUnit)` with `stepsPerUnit` the specification's
  fixed count (1000 for both QVM specifications, T3-20); settlement refuses (`OverBudget`) unless `units <= maxUnits`; the
  charge is `units * unitPrice`, the remainder of the escrow returns to the requester.
- **T4-7 (r71) The window.** Settlement refuses (`Expired`) when `block.timestamp > validUntil`, and (`PastDeadline`) when
  `block.timestamp > deadline`. A receipt inside its deadline but past the pin's window does not settle, whatever the proof
  says.
- **T4-8 (r71) One settlement, and the refund path.** A request settles once: a second settlement of the same id, a settled
  or expired request, refuses (`NotOpen`). After `deadline` anyone may refund the escrow to the requester and mark the
  request Expired; a refund cannot follow a settlement. The payee is the `prover` the request named, and a settlement
  pays exactly one address.
- **T4-9 (r71) `k`-of-`m` without a journal change.** A deployment may require `k` of `m` independent `(verifier, codehash,
