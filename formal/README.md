# tree/formal — three model-checked machines (finality, the claim clock, the bond floor)

A bounded TLA+ model of the receipt lifecycle in `InferenceHub.sol` (tree sha
`8e99b4fce4a7e125…`) and `ReceiptDispute.sol` (tree sha `6637973b3c1b325c…`), checked by
TLC on Temurin JRE 21.0.13.1+2 (tarball sha `18f44fab9065217f…`) and tla2tools v1.7.4
(`936a262061c91469…`). Nothing here is executable on chain; it is a proof aid for the
rules the paper states in prose.

## What is modeled

| model element | source |
|---|---|
| `status ∈ {open, settled, voided}` | `InferenceHub.Status`; `refund()` L471 sets Expired, `reportEquivocation` L519 sets `Voided` on an open request |
| `Settle` | `_finish` after `_verify`; a tier-3 receipt opens the dispute book |
| `Refund`, `VoidOnEquivocation` | `refund()` L471; `reportEquivocation` open branch L535–537 |
| `Taint` (guarded by `commonSigner ∨ Tier ≠ "T3"`) | `reportEquivocation` settled branch L549–557 (v21 D15a: disjoint quorums do not taint a tier-3 receipt); sets `tainted` **and** `finalized = false` (`final_ = false`) |
| `book ∈ {none, live, valid, invalid, final}` | `ReceiptBook.status`; `onFinal` closes it for good |
| `OpenChallenge` (book live, `now ≤ settledAt+W`, at most two challengers) | `ReceiptDispute` game opening before `readyAt` (v20 D4) |
| `ResolveValid` / `ResolveInvalid` | a challenge resolved for or against the operator; `liveChallenges` decrements |
| `Watch` | v22 S5 `_watched(id)` |
| `CanFinalize` | `ReceiptDispute.canFinalize` L723–729: `VALID`, or `LIVE ∧ ¬unsafe ∧ liveChallenges = 0 ∧ ¬tainted ∧ now ≥ settledAt+W ∧ watched` |
| `Finalize` | `InferenceHub.finalize` L484–517: settled, untainted, window closed, and for tier 3 `canFinalize` then `onFinal` |

`NoEarlyFinality` states every guard that must hold in any state where `finalized = true`.
`TaintRevokesFinality` (`tainted ⇒ ¬finalized`) is the hub's own rule at L554.
`PaidAtMostOnce` abstracts escrow arithmetic to a single `paid` counter: money leaves escrow
at most once. `VoidedNeverFinal` states that a voided request can never be final.

## Configurations and results

| config | tier / W / time bound | checks | distinct states | result |
|---|---|---|---|---|
| `ReceiptFinality.cfg` | T3, W=1, 2 | invariants + `ProgressOrDecision` | 239 | no error |
| `ReceiptFinality-Safety.cfg` | T3, W=1, 5 (depth 12) | invariants | 857 | no error |
| `ReceiptFinality-NoChallenge.cfg` | T3, W=1, 3 | invariants + `FairFinalize` | 59 | no error |
| `ReceiptFinality-T1.cfg` | T1, W=0, 3 | invariants + `FairFinalize` | 47 | no error |

`ProgressOrDecision` is the adversarial liveness claim: once the window has closed with no
live challenge and the watch done, the receipt finalizes, or evidence taints it, or a verdict
closes the book, or a new challenge is live — it cannot silently stall. `FairFinalize` is the
crisp version checked with challenges and evidence switched off: absent new events, a settled
receipt finalizes when its window closes.

## The invariants bite

`mutate.py` applies four mutants and requires TLC to report a violation for each (rc 12,
module restored after every run):

| mutant | verdict |
|---|---|
| m1 remove the `now ≥ settledAt+W` window guard | KILLED — `NoEarlyFinality` |
| m2 drop the tier-3 `canFinalize` gate | KILLED — `NoEarlyFinality` |
| m3 taint without clearing `finalized` | KILLED — `NoEarlyFinality` |
| m4 let `canFinalize` ignore live challenges | KILLED — `NoEarlyFinality` |

## What is not modeled

Signatures and quorum arithmetic (`_authenticate`, `_slashIntersection` reduce to the
`commonSigner` bit); escrow amounts and the fee split (`creditFee`, `_distribute`); callbacks
and their gas; the request deadline and `PastDeadline`; registry/anchor rules; the watcher's
own internals; more than one request or one receipt candidate; more than two concurrent
challengers. The model therefore supports the finality rules the paper states, not the whole
hub.

# DisputeBisection.tla — the claim clock and the claim's money

A second module, on the same pinned tools and the same sandbox:
`DisputeBisection.tla` models one claim of `DisputeBisection.sol` — the disputed interval
`hi - lo`, whose turn it is, both overtime reserves, the clock, `decide`, `forfeit` and the four
settlement payouts. It does **not** model the verifier's answer or Merkle content; the contract's
argument for those is the root fuzzer in `test/Dispute.t.sol`.

| invariant | what it says |
|---|---|
| `DeadlinesBounded` | every live claim's hard deadline lies at most `maxDuration(STEPS)` after its opening |
| `NoLateDecision` | a `decide` never lands after the converged hard deadline |
| `ForfeitAfterDeadline` | every timeout lands strictly after the hard deadline of the move it punishes |
| `OnceSettled` | a claim settles at most once |
| `NoWinnerRefund` | the converged timeout refunds both bonds and names no winner |
| `PotConserved` | settlement pays exactly the pot taken in (one bond unanswered, two otherwise) |
| `SettledHasCause` | settled and cause are set together, never apart |
| `EventuallySettled` | under a fair clock and a fair forfeit, every claim settles (property) |

| config | STEPS / A / T / DC / RC / RR | checks | distinct states | result |
|---|---|---|---|---|
| `DisputeBisection-Steps1.cfg` | 1 / 5 / 3 / 2 / 2 / 3 | invariants | 270 | no error |
| `DisputeBisection-Safety.cfg` | 4 / 5 / 3 / 2 / 2 / 3 | invariants | 12,957 | no error |
| `DisputeBisection-Steps8.cfg` | 8 / 5 / 3 / 2 / 2 / 3 | invariants | 32,031 | no error |
| `DisputeBisection-Tight.cfg` | 4 / 5 / 1 / 6 / 1 / 1 | invariants | 3,558 | no error |
| `DisputeBisection-Live.cfg` | 4 / 5 / 3 / 2 / 2 / 3 | invariants + `EventuallySettled` | 12,957 | no error |

`MaxNow` bounds the modelled clock; each config sets it just above `MaxDuration`, so a claim that
never settles cannot hide behind a stopped clock. A settled claim stutters rather than deadlocking,
so a live state with no enabled move is still reported.

| mutant | verdict |
|---|---|
| d1 `maxDuration` keeps only half the turn windows | KILLED — `DeadlinesBounded` |
| d2 `maxDuration` drops the decision window | KILLED — `DeadlinesBounded` |
| d3 `maxDuration` drops both reserves | KILLED — `DeadlinesBounded` |
| d4 a late move leaves its reserve whole | KILLED — `DeadlinesBounded` |
| d5 `decide` ignores the hard deadline | KILLED — `NoLateDecision` |
| d6 `forfeit` fires at the last accepted second | KILLED — `ForfeitAfterDeadline` |
| d7 the converged refund pays one bond | KILLED — `PotConserved` |

# AttesterBond.tla — the bond floor

One attester's bond in `AttesterBond.sol` plus the two rules `AnchorSetRegistry.sol` imposes at set
acceptance: every member holds at least the live free floor (`MemberBelowFloor`), and the window is
bounded by `MAX_SET_WINDOW` (`SetWindowTooLong`). Actions: deposit, reserve, discharge,
releaseReservation, requestUnbond, cancelUnbond, withdraw, hold, releaseHold, lockUntil, slash, tick.

| invariant | what it says |
|---|---|
| `TypeOK` | the ranges: bond, pending and the reservation within the cap; one live reservation at a time |
| `BondCoversPending` | `pending + reserved <= bond` always — a slash or withdrawal never eats reserved money (v20 D1) |
| `GovernedKeepsFloor` | while a reservation is live or a lock runs, and until a slash happens, `slashable >= FLOOR` (r45.1) |
| `WindowBounded` | `lockedUntil <= now + W` — no lock outlives `MAX_SET_WINDOW` |

| config | FLOOR / W / MAX / U / H / MaxNow | distinct states | result |
|---|---|---|---|
| `AttesterBond-Safety.cfg` | 2 / 2 / 4 / 2 / 2 / 8 | 24,090 | no error |
| `AttesterBond-Slash.cfg` | 2 / 3 / 5 / 2 / 1 / 10 | 57,452 | no error |
| `AttesterBond-Tight.cfg` | 1 / 1 / 3 / 1 / 1 / 6 | 5,462 | no error |

| mutant | verdict |
|---|---|
| b1 `requiredFreeFloor` ignores the lock arm (the r45 F1 defect) | KILLED — `GovernedKeepsFloor` |
| b2 `reserve` ignores the floor it must leave free | KILLED — `GovernedKeepsFloor` |
| b3 `slash` takes the whole bond instead of the slashable part | KILLED — `BondCoversPending` |
| b4 a lock is placed beyond `MAX_SET_WINDOW` | KILLED — `WindowBounded` |

# HubEquivocation.tla — the beneficiary rule

`InferenceHub.reportEquivocation` moves a decisive report's money to one of two places, decided only by the
status the request had when the report landed: a settled request pays the requester that paid for the answer,
an open request is voided and refunded in the same call and pays the finder, and a voided request — already
refunded by the report that voided it — pays the finder too. The third arm is r51: before it, that case paid the
requester a second time. Actions: request, settle, void, taint, deposit, decisive report. `FINDER_ON_VOIDED` is a
constant so the pre-r51 routing can be run as a model mutant rather than described in prose.

| invariant | what it says |
|---|---|
| `TypeOK` | the ranges: status in four values, each credit within the escrow, stake within `F` |
| `MoneyConserved` | held + refunded + paid + burned + free stake = escrow + deposits, always |
| `RequesterWholeOnce` | refund plus any slashed share never exceeds the escrow the requester paid |
| `VoidedRefundedOnce` | a voided request was refunded in full by the report that voided it |
| `VoidedDecisivePaysFinder` | a decisive report on a voided request pays the finder `F - BURN` and the requester nothing |
| `SettledDecisivePaysRequester` | the request that paid for the answer receives the unburned share |
| `OpenDecisivePaysFinder` | a decisive report on an open request refunds it and pays the finder |
| `TaintedNotFinal` | a tainted request is never marked finalized (`finalized` is cleared on the spot) |
| `OffencePaidOnce` | the burn one offence takes is taken once however often the signer re-deposits (`claimOffence` records it) |

| config | E / F / BURN / FINDER_ON_VOIDED | distinct states | result |
|---|---|---|---|
| `HubEquivocation-Safety.cfg` | 5 / 3 / 1 / TRUE | 11 | no error |

| mutant | verdict |
|---|---|
| h1 the pre-r51 routing: a voided request pays its requester again | KILLED — `VoidedDecisivePaysFinder` |
| h2 a settled request pays the finder | KILLED — `SettledDecisivePaysRequester` |
| h3 a decisive report voids an open request without refunding it | KILLED — `VoidedRefundedOnce` |
| h4 the offence is not claimed once: a re-deposited stake is taken again | KILLED — `OffencePaidOnce` |
| h5 taint leaves the finalized flag standing | KILLED — `TaintedNotFinal` |

The model abstracts tokens (whole units), the burn arithmetic (a whole-unit `BURN`; the bps computation is the
contract's and is covered by tests), the `C` / `E - C` split at settlement (the escrow stays with the hub in the
model), and the tier-1/2 taint arm of a disjoint report on a settled request. It proves the routing and the
single-payment rules, not the fee arithmetic.

## Execution

The r46 repro kit ships `sandbox-tlc.sh` with these files and the seccomp blob itself
(`seccomp-standard-x86_64.bpf`, `c034a8a3…`, x86_64). Without `/usr/bin/bwrap` it exits 2 and prints the
mismatch: that refusal is the intended behaviour, not a broken row.

`run-tlc.sh` and `mutate.py` never run the JVM on the host. Each run goes through
`sandbox-tlc.sh`, which checks three pins (the JRE tarball `18f44fab…`, `tla2tools.jar`
`936a2620…`, and the seccomp blob `c034a8a3…` beside the scripts unless `SECCOMP_BLOB` names another
copy), copies every module and the named configs read-only into a fresh
scratch dir, and runs bwrap with `--unshare-all --unshare-user --disable-userns`, the required masks
(`/run`, `/tmp`, `/var/tmp`, `/var/crash`, `$HOME`), `--unshare-ipc --unshare-pid --proc /proc
--dev /dev --die-with-parent --new-session --clearenv`, and the seccomp blob, inside a
`systemd-run --user --scope` capped at `MemoryMax=1200M`/`MemoryHigh=1000M` with the JVM at
`-Xmx512m`. The JRE is extracted from the pinned tarball inside the sandbox on every run, so what
executes is always the tarball's bytes; nothing is written outside the scratch dir.

## Run

```sh
FORMAL_TOOLS=/path/holding/{jre21.tar.gz,tla2tools.jar} ./run-tlc.sh   # 13 configs, sandboxed, pins checked
FORMAL_TOOLS=… ./mutate.py                                            # 20 mutants, sandboxed, all killed
```

`FORMAL_TOOLS` defaults to `./tools` beside the scripts, `SECCOMP_BLOB` to `./seccomp-standard-x86_64.bpf`.
