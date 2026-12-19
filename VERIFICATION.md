# CIF verification record (v15, updated for v16 on 2026-11-01, for the T3 game r4.4 and v17 on 2026-11-02, for v18 and v18.1 on 2026-11-03, for v19 the same day, for v20 and its money rules on 2026-11-07, for v20.1 on 2026-11-09, for v21 on 2026-11-12, and for v22 on 2026-11-22)

This file states what was run, with the commands, and what each result does and does not show. v15 was verified on
2026-10-31; v16 (economic enforcement: stake and slashing) and the first T3 dispute-game reference (r3) were added and verified
on 2026-11-01. A read-only review then found two HOLD defects in that game; it was rewritten on 2026-11-02 (r4). A second
review of r4 found no HOLD but one MED in the toy verifier and gaps in the tests; those were fixed the same day (r4.1). A third
review, of r4.1 in three slices, found no HOLD and 15 LOW findings and one GUESS; those were fixed or stated the same day (r4.2).
A fourth review, of the r4.2 changes by the other model family, found no HOLD, one MED (an oversized state revealed through a
contract could force refunds) and four LOW; those were fixed the same day (r4.3). A fifth review, of the r4.3 changes, found
no HOLD, four LOW and two GUESS; the LOW findings were fixed the same day in comments, one test, one mutant and the text
(r4.4, whose deployed game bytecode is identical to r4.3's), and r4.4 is what the numbers below measure unless a paragraph
says otherwise. r4.4 itself has not been reviewed.

v17, the same day, binds that game to the hub's receipts (SPEC Section 8.2). A tier-3 receipt commits to its execution trace
when it settles. A new contract, `ReceiptDispute`, derives every term of a claim from the receipt and the request. A lost
game taints the receipt and slashes the executor's bond. The game itself changed by one immutable (`opener`). Two read-only
slices reviewed the first v17 build. They found no HOLD, one MED (two payments into the dispute contract were not
balance-checked), six LOW and two GUESS. The fixes were reviewed again in two slices, which found no HOLD and no MED. The
author then found that no test pinned the trace leaf's byte format (five mutants of it survived), added it to the Python
reference and the vectors, and moved the steering adversary of the game's fuzz tests into the tier-3 fuzz tests; a third
pair of slices reviewed those changes, and a fourth slice the follow-ups of the third. Sections 1.2 and 6 give all four.

v18 (2026-11-03) adds a real trace specification, QVM v1 (SPEC Section 8.3, `qvm/QVM-SPEC.md` revision 4), with its
verifier `QvmTraceSpec.sol`: an exact integer machine for int8 multilayer perceptrons in TensorFlow Lite's convention. The
hub, the dispute contract and the game are unchanged (`DisputeBisection.sol` changed in one comment; `test/Base.sol` gained
two hooks so a fixture can substitute the specification and the model root). A second implementation in Python, written
from the specification alone by a different author, is compared with the verifier through test vectors; a real 64-32-10
digit classifier runs on the machine, and whole disputes over its trace are played through the hub. Three read-only review
rounds found no HOLD. The one MED, in round 3, was a sentence of the specification's non-normative section 9 that the
code did not meet; r8 fixes the code. Section 1.3 gives the details, and section 6 the reviews.

v18.1 (2026-11-03, site build r9) changes tier 3's money and stake in two places (SPEC Section 8.2; the design note is
`design-v181/R9-CONTRACT-CHANGES.md`). A receipt that stands pays its attester a share of the failed challenger's bond
(`defendBps`, below the whole bond), and the rest is burned. Settling a tier-3 receipt locks the attester's whole bond until
the receipt's challenge window closes (`AttesterBond.lockUntil`), so it can no longer withdraw between settlement and a
challenge. `ReceiptDispute`'s constructor gained one parameter; the hub and the game are unchanged. A first version of the
lock, a counted hold released per receipt, was built, tested and dropped the same day for its gas (section 9). The QVM
review's round-3 test suggestions are applied (section 6).

v19 (2026-11-03, site build r12) adds a second trace specification, QVM v2 (SPEC Section 8.4, `qvm2/QVM-SPEC.md`
revision 6), with its verifier `Qvm2TraceSpec.sol`. It is v1's machine with thirteen more opcodes: enough for I-BERT's
integer GELU, softmax and LayerNorm and for TensorFlow Lite's residual add, so a small transformer runs on it. The hub,
the dispute contract, the game and QVM v1 are unchanged. Two items the v18.1 and QVM reviews left for the next source
change are made: the comment at `ReceiptDispute.sol` lines 200 to 203, and a range check in `QvmT3.t.sol`.
- A different author wrote the verifier from the specification alone, and the reference's vectors are replayed against
  it.
- A one-block transformer, trained, compiled and checked by three further authors, runs on the machine. Whole disputes
  over its 7,135-step trace are played through the hub.
- Two review rounds, each by two model families, found no HOLD. Revision 6 rewords the specification after the second;
  no code changed.

Section 1.4 gives the details, and section 6 the reviews.

v20 (2026-11-07, site build r16) runs QVM v2 past the toy. A trained two-block integer transformer of width 64 compiles
to a 105,334-word image and runs 101,619 steps per input. Three implementations written by different authors, one
of them a native Rust trace engine, agree on all 2,000 test inputs, and whole disputes over its trace run through the
unchanged hub and dispute contract. No contract's code changed: both trace-specification verifiers changed in their
header comments only. Both QVM specifications changed in wording: QVM v1's revision 5 corrects a non-normative
bound an outside review found wrong, QVM v2's revision 7 clarifies what the native engine's author reported, and a
review by a second model family checked both (section 9). Their vectors changed in the specification's sha256 alone.
Six new tests run v19's tier-3 tests on the larger trace, and all four mutation probes ran again on this tree
(sections 2 to 4).
Section 1.5 gives the details.

v20's money rules (2026-11-07, site build r17) replace tier 3's stake and payments (SPEC Sections 5.3, 8.2, 9 and 12;
the design record is `design-v20/`). Settling a tier-3 receipt reserves a liability `L = I + R + K` of its attester's
free stake for that receipt alone, and the dispute contract holds the request's charge until the receipt is VALID. The
first claim won against a live receipt and settled before `T*` pays the requester `I + R` and burns `K`, whatever
addresses the parties use; a false receipt that nobody wins a claim against in time is paid as VALID. A receipt ends
VALID, INVALID or INDETERMINATE, at the latest from a time `T*` fixed when it settles. The hub's equivocation slash
burns a share whoever reports it. This closes seven of the eight gaps found after v19 (V19-O4 to V19-O8, V19-O10 and
V19-O11; V19-O9 stays open) and states ten new open items (V20-O2 and V20-O4 to V20-O12). Four
contract sources changed (`AttesterBond`, `InferenceHub`, `ReceiptDispute`, `IReceiptDisputes`); six test files
changed and four were added. The contracts' mutation probe ran again on the new sources: 675 mutants, 671 killed, and the 4 that survived cannot change any outcome (section 2).
Section 1.6 gives the details, and section 6 the reviews, which were narrower than for the earlier releases.

v20.1 (site build r18) makes five follow-ups to v20's money rules (SPEC Sections 5.1, 5.3, 8.2, 9, 10 and 12; the design
is `design-v20/S4-ECONOMICS-ADDENDUM-5.md`, D9 to D13). A won claim's discharge is paid into the dispute contract and
credited, so a token that refuses the requester no longer blocks the claim (D9, closes V20-O9). The registry's
equivocation slash burns a share fixed at construction, whoever reports it (D10, closes V20-O10). Every bond and the
dispute contract's minimum bond and penalty are at most `MAX_AMOUNT`, (2^256 - 1) / 10,000 (D11, closes V20-O12). An
attester with a live reservation must keep a floor of free stake (D12, narrows V20-O2). The dispute contract no longer
holds the slasher role (D13). Four contract sources changed (`AnchorSetRegistry`, `AttesterBond`, `CifTypes`,
`ReceiptDispute`); the hub's source did not, and its deployed bytecode is identical to r17's. Eleven test files and the
independent suite changed, and one test file was added. The contracts' mutation probe ran again on the new sources: 702
mutants, 698 killed, and the 4 that survived cannot change any outcome (section 2). Section 1.7 gives the details.

v21 (site build r19) changes tier 3 in three ways (SPEC Sections 1, 5.2, 5.4, 7.3, 8.1, 8.2, 8.4, 9, 10 and 12; the
records are in `design-v21/`). Each side of a claim has a finite overtime reserve, so a move late by less than what is
left of it still counts, and every deadline a claim can have lies within a bound fixed when the receipt settles (D16,
Design C of the outside review PQ-0294; it bounds the exposure of V20-O11). Equivocation evidence from two disjoint
quorums no longer taints a settled tier-3 receipt: its game decides it (D15a, narrows V20-O7). A deployment on Ethereum
L1 may name a `WatcherRegistry`: each receipt then draws up to three stake-weighted watch seats, no claim opens before
the seats' commitment deadline `T_c`, and a seat that sealed a checkpoint of its own trace and wins its own claim is
paid a bounty `W` from the attester's bond (D14, narrows V20-O8). Three contract sources changed (`DisputeBisection`,
`InferenceHub`, `ReceiptDispute`) and one was added (`WatcherRegistry`); seven test files changed and three were added;
the independent suite did not change. The contracts' mutation probe ran again on the new sources: 789 mutants, 783
killed, and the 6 that survived cannot change any outcome (section 2). Section 1.8 gives the details.

v22 (site build r22) changes tier 3 in eight ways (SPEC Sections 5.2, 8.2, 8.3, 8.4, 9 and 12; the records are in
`design-v22/`). The watch's money moves into the watcher registry, and the seats that win share the pool of those that
do not: a paid seat ends with between `W` and `k * W`. A trace specification bounds the units a receipt may charge (M1),
and a challenger may claim that a trace reached a final state before its last step, a claim a padded trace loses (M2).
The registry recycles freed slots and draws each seat from the settle block's history (closing v21's slot leak). A
deployment may let the attester bind the trace root with its first answer (tier 3D). The draw may read an old block's
hash from the EIP-2935 history contract on L1, or take its randomness from Chainlink VRF v2.5 on a rollup. With a
registry, a receipt whose watch is incomplete never becomes VALID (D1). Eight contract sources changed and two were
added (`src/vrf/`); nine test files changed and twelve were added. The contracts' mutation probe ran again on the new
sources: 790 mutants, 785 killed, and the 5 that survived cannot change any outcome; then v22's own 94 rows, 93 killed,
and the 1 that survived cannot change any outcome either (section 2); the independent suite, with 25 files written from
v22's rules, killed 462 of the 884, the series' and v22's own (section 4). Section 1.9 gives the details. **Unless a
paragraph says otherwise, the numbers below measure the r22 build.**

**Read this first.**

* The contracts are **unaudited**. No external auditor has read them. The review rounds listed under "Reviews" were done by
  language models with read-only tools on slices of the source; they found real defects in v16 (three HOLD findings) and in
  the first dispute game (two HOLD findings), a MED in the second (r4), LOW findings in the third (r4.1), a MED in the
  fourth (r4.2), LOW findings in the fifth (r4.3), a MED in the first v17 build, for QVM v1 one MED in three rounds
  (a non-normative sentence the r8 candidate's code did not meet), and for QVM v2 nine MED in the specification's
  first review (mostly its non-normative compiler conventions) and one in the verifier's (a wording point), all fixed
  or stated, and the fixes
  pinned by tests and mutants, which is evidence that the review is worth doing, not an audit. Both dispute-game versions
  had passed their own tests and a clean mutation run before the review that found their defects, and so had the first
  v17 build (385 of 385 mutants killed).
* v20's money rules (section 1.6) had an outside model (ChatGPT Pro) review their design twice and one sovereign model
  family (DeepSeek V4.1) review their first build; their specification text was reviewed in two slices, one by that
  family and one by a second (Qwen3.8), which also reviewed the first build's test changes. No second model family
  reviewed the money code as released (section 6).
* v20.1's follow-ups (section 1.7) were reviewed by one sovereign model family, Qwen3.8 on the Arc lane, read-only: the
  code once, on copies made before its first compile, and the specification's new text in two slices on numbered copies.
  Two outside model reviews read v20.1 after its release: ChatGPT Pro (2026-11-09) checked the dispute game's economics
  and the specification text (PQ-0294, PQ-0298; dispositions in `design-v21/REVIEW-PQ0294-DISPOSITIONS.md` and
  `design-v21/REVIEW-PQ0298-DISPOSITIONS.md`), and sovereign DeepSeek V4.1 workers reviewed v21's changes to its code
  (`design-v21/D16-OVERTIME-CLOCK.md` section 7, `design-v21/D14-REVIEW-DISPOSITIONS.md`). They are model reviews, not
  audits: no outside human or firm read the code.
* v21's changes (section 1.8) were reviewed by sovereign model families, read-only, never by an auditor. The watcher
  design (D14) went through three rounds: in the first two, DeepSeek V4.1 and Qwen3.8 found twelve blockers and majors,
  all accepted and fixed before the build, and the lead later found that one result they had passed, the beacon-bias
  bound, did not hold for the beacon then built. The watcher code was read in five narrow slices by Qwen3.8 on the Arc
  lane; one should-fix (a seat could be paid for a leaf from the wrong index) was fixed and pinned by a test and four
  mutants before the release's test run, and one (watcher slots are never freed) is stated in section 9. The timeout
  reserves (D16) were read by DeepSeek V4.1: two MINOR findings, one fixed in code and one in text. The evidence rule
  (D15a) had no model review of its code. The lab's security lane read the frozen watcher sources and accepted them.
  ChatGPT Pro reviewed the game's economics and the specification (PQ-0294, PQ-0298); D16 is its Design C (section 6).
* v22's changes (section 1.9) were reviewed by one outside model and by two sovereign model families, read-only, never
  by an auditor. ChatGPT Pro reviewed the watcher committee's design (PQ-0321); D1, completeness, builds its point that
  an unavailable watch must not become VALID. DeepSeek V4.1 read the D1 design and found one BLOCKER, a draw after
  `T_c` that completes a committee that can never commit, fixed by the `C_min` cut-off before the build; Qwen3.8 on the
  Arc lane read the D1 code in two slices and found no MUST or SHOULD. The beacon design, the metering note and the
  tier-3D tests were read before release, and the specification's v22 text was checked claim by claim against the s6
  sources: four WRONG statements, corrected before the text was sealed, and one UNSUPPORTED, which the lead's own check
  supported. The code of the money split, the metering bound, the prefix claim, the seat pool, recycled slots and the
  beacons had no model review of its own beyond those claim checks; the lead checked each build against its design
  note (section 6).
* Everything ran against **simulated fixtures on a local EVM** (Foundry 1.5.1-stable, solc 0.8.26, optimizer 200 runs). No real
  TEE quote, GPU attestation token, Chainlink node, DON or public chain took part. Every signature in the tests is made with a
  test key derived from a public label.
* The "proof" is a chain of keccak-256 digests and secp256k1 signatures. Its roots are the attestation vendors, an
  honest quorum, (in v16) a bond contract whose slasher set a deployer wrote once, and (in v17, tier 3) a trace
  specification whose one-step verifier must be exact. It is **not** a zero-knowledge proof of execution.
* Tier T4 is design only. Tier T3 is bound to receipts since v17 (`ReceiptDispute.sol` over the game
  `DisputeBisection.sol`; claim C-RE-09 is ENFORCED). Since v18 it is checked with the toy trace specification
  (arithmetic over a 32-byte state) and with QVM v1, exact int8 inference for small fully connected networks, run over a
  real digit classifier. Since v19 it is also checked with QVM v2, which adds a transformer's integer operations, run
  over a toy one-block transformer, and since v20 over a trained two-block one of width 64 (101,619 steps). QVM traces
  come from the specification's Python interpreter or, since v20, a native Rust engine on a CPU, not from an
  accelerator; no transformer of real size has run; no encryption exists; the specification's one-step verifier is a trust root; and the
  bisection runs over public inputs (claim C-RE-06 is OPEN).

## 1. Test suites

```sh
cd contracts
python3 fetch_libs.py             # writes lib/: the 367 library files, from their pinned upstreams (section "r70")
sha256sum -c LIB-SHA256SUMS.txt   # forge-std 1.9.7 (59), OpenZeppelin 4.8.3 and 5.0.2 (3), chainlink-evm b6427ea1 (8), OpenZeppelin 5.4.0 (208) and contracts-upgradeable 5.4.0 (85), erc-8004-contracts b9e466c2 (4)
forge build --offline
forge test --offline
python3 record_tests.py      # the same run with --json; writes TEST-RECEIPT.json, with the forge binary's sha256
```

`fetch_libs.py` needs HTTPS access to raw.githubusercontent.com and registry.npmjs.org, or `--mirror DIR` with copies you
already hold. It writes only under `lib/`, refuses a link or an existing file that differs, and writes nothing until
every missing file has been fetched and matches its `LIB-SHA256SUMS.txt` row.

Result: **689 tests passed, 0 failed, 77 suites**; `contracts/TEST-RECEIPT.json` holds the per-suite counts and the sha256 of every file the run compiled, both written by `record_tests.py` from the run itself, so no document carries a typed count — r21's 452, plus, among others, the 106 tests of the twelve test files v22 added and five more in `test/D14.t.sol` (section 1.9), and one in `test/Slash.t.sol` for the per-offence record, and the five stateful invariants of `contracts/test/InvariantT3.t.sol` (r56, section "r56")
(V20-O4, this file's r49 section), one for the self-report-at-the-floor trade-off (r50), and one for a voided
request's decisive pair paying the finder (r51), one in `test/ZombieSlots.t.sol` for a seated watcher's exit at
T* (r58), two in `test/SeatPoolEmptySeat.t.sol` for the empty seat's bounty and the reservation it releases (r58), and
ten in `test/Hub.t.sol` for which anchor sets' equivocation evidence binds a request (section "r68"), and r69's
twenty-one: nineteen in `test/Registry.t.sol` for the bounded registry freeze, the hand-over lock and the once-per-offence
records (twelve in `RegistryTest`, seven in `CollateralContinuityTest`), and two in `test/Hub.t.sol` for what tier-2
equivocation evidence exposes below and from n = 3f + 3 (section "r69"), and r70's fifty, in four suites over the
ERC-8004 validator adapter: `Erc8004Test` (18) and `Erc8004T3Test` (6) in `test/Erc8004.t.sol` over test-only
registries, and the same tests over the ERC-8004 reference registries in `test/Erc8004Ref.t.sol`, `Erc8004RefTest`
(20, two of them run only there) and `Erc8004RefT3Test` (6) (section "r70"). The
website reads the total from that file. The v16 run was 196 tests in 10 suites and the v15 run 129 in 7. v17 added the two
suites in `test/T3.t.sol` (section 1.2) and two vector tests (section 3; the second, for the state leaf, after
the third v17 review). v18 added four suites, 32 tests: `Qvm.t.sol`, `QvmVectors.t.sol` and the two in `QvmT3.t.sol`
(section 1.3); the r7 build had 30, and r8 added one test to `QvmT3.t.sol`, which runs in both of its suites. v18.1 added
five tests to `T3Test` (section 1.2) and gave the dispute contract's constructor calls in `test/Base.sol` and `T3.t.sol`
their new argument; after its review it added the suite `T3ShareRateTest` (one test) and strengthened four `T3Test`
tests (section 6), and `test/Base.sol` now takes the share's rate from a function a suite can override. v19 added four
suites, 45 tests: `Qvm2.t.sol`, `Qvm2Vectors.t.sol` and the two in `Qvm2T3.t.sol` (section 1.4). It also added a range
check to the lying-receipt test of `QvmT3.t.sol`, which r9's change had not reached (section 6). v20 added no test to the released suites: it added one test file, `test/Qvm2Small.t.sol`, whose two suites run the release's tier-3 QVM v2 tests on the two-block transformer's dispute fixtures (section 1.5), and it changed two verifier `@notice` headers and one `SPEC_SHA256` constant (sections 1.5 and 3). v20's money rules changed six test files and added four, with 41 tests (section 1.6). v20.1 added `test/S4dFollowups.t.sol`, 12 tests, and two `RegistryTest` tests (section 1.7). v21 changed seven test files and added four, with 62 tests in 9 suites, and one more test in `DisputeTest` (section 1.8). v22 changed nine test files and added twelve, with 106 tests in 24 suites, and five more in `test/D14.t.sol`; `test/legacy/WatcherRegistryV21.sol` keeps v21's registry for one of them (section 1.9). v17 also changed the shared fixture `test/Base.sol`,
which can now deploy the dispute contract and names it a slasher before the hub that names it exists. The hub and game
constructor calls in `Hub.t.sol`, `Slash.t.sol` and `Dispute.t.sol` gained their new argument. The v16 additions are `test/Bond.t.sol` (the stake contract on its
own, including a fuzz test of its accounting), `test/Slash.t.sol` (what an equivocation costs), two registry tests, one
bond invariant and the tests that pin each review fix. The r67 edition added twelve tests and one suite: eight in
`test/Hub.t.sol` (the payee list's binding to the digest, its refusal paths, the per-record over-sum code, and the
16-record cap's exact per-payee settlement), two in `test/T3.t.sol`, and the
two of the new `test/PayeeEncoding.t.sol` suite (the packed record shape and its errors).

**Correction.** The 2026-11-01 version of this file said 186 tests with Dispute 16. The suites then held 172 (156 + 16); the
total was typed by hand. The earlier "149" on the website was also wrong (v16 had 156). Both totals are now read from the
receipt instead of typed.

Gas, from `forge test --offline --gas-report` on single tests (not mainnet estimates; `contracts/bench/HUB-GAS-REPORT.txt`):
`request` 330,276; `settle` 517,180 (`test_settle_happy_records_result`, no consumer code to call); 809,117
(`test_finality_window_and_finalize`, a consumer that records the result); and since r68 a tier-2 `request` 375,613 and
`settle` 569,270 (`test_measure_tier2_settle_one_call`), recorded by `bench/record_hub_gas.py`, which since r18 also
pins every other source and the two test files. r69 moved both `request` figures by −22 with the hub's bytes unchanged
(r68: 330,298 and 375,635), so the difference lies in the registry code that `request` calls; the `settle` figures did
not move. r68 moved them by −7,799, −15,544 and −15,544, and the tier-2 pair by
+24,107 and −15,543, against the same recorder run on r67's bytes the same day (338,097, 532,724 and 824,661; at tier 2
351,528 and 584,813): a request whose head is past its `maxAnchorLag` now writes the anchor floor into the slot that
settlement used to create, and only a tier-2 request still copies the head record (section "r68"). Between r22 and r67
the hub changed but this paragraph kept r22's figures (338,101, 531,652 and 823,653), and the file r67 shipped was
recorded on 2026-11-30 against an earlier hub (338,101, 531,692 and 823,693). v20.1 changes them by +44, +88 and +88 gas
(r17: 338,057, 531,564 and 823,565) with the hub's bytecode unchanged, so the difference lies in the contracts it calls or
in the state the test sets up; v20's money rules changed them by −11, +197 and +197 (r16: 338,068, 531,367 and 823,368).
v16 left the v15 figures unchanged (the hub touched the bond only on the equivocation path); v17 added 2,501, 3,525 and
3,493 gas to them (v16: 335,567, 527,842 and 819,875). v21 (r19) and v22 (r22) left all three unchanged.

Dispute gas by trace length, from `contracts/bench/DisputeGas.t.sol` (not part of the test suites or of the mutation probe):

```sh
cd contracts && python3 bench/record_gas.py     # runs FOUNDRY_TEST=bench forge test --offline --isolate -vv; writes bench/GAS-RECEIPT.txt
```

A whole dispute costs 839,592 gas over 9 transactions at 8 steps and 5,531,718 gas over 67 transactions at 4,294,967,295 steps
(the largest a uint32 length allows); no transaction exceeds 372,574 (the table is in SPEC 8.1). `--isolate` makes every call
its own transaction, so these totals include the 21,000 base, calldata and cold access: a probe of an empty external call read
21,183 under `--isolate` and 119 without it. Without the flag forge reports execution on warm storage, which understates the
cost (the first r4 measurement read 1,483,253 that way against 5,402,761 isolated), so the bench refuses to report unless every
call measured at least 21,000. r4.1 publishes every state `decide` needs in an event, which added about 1.3% (72 thousand gas
at the largest size); r4.2's stricter reading of a token's answer added 6 gas per dispute, and r4.3's state-size check about
208 gas per proven state (14,166 at the largest size); r4.4 changed only comments, and the numbers were identical; v17's
`opener` check adds 45 to 712 gas per dispute and 20 to the largest transaction. The
receipt records the sha256 of the
game, its Merkle library, the bench and the toy runtime. Each side's tree holds only the states it reveals, at the real depth; the toy states are 32 bytes, so a real runtime's larger states would add
calldata.

### 1.1 The T3 dispute game (r4.4)

`DisputeBisection.sol` was rewritten on 2026-11-02 after the review in section 6 found that the first version (r3) let either
side steer the bisection with unproven digests. In r4:

* the claim fixes the input (`startHash`), the disputed output (`outputHash`) and the length, and the challenger's tree must end
  in a different output from the one it disputes; the respondent's answer must prove a trace that starts at that input and ends
  at that output;
* every reveal is a state with a Merkle proof against the revealer's own committed root, at the index the contract chooses;
* the contract keeps the invariant that the two traces agree at `lo` and differ at `hi`, and refuses any reveal once the
  interval is one transition wide;
* `decide` checks the three states it is given against the hashes stored along the way and runs the one-step verifier on both
  transitions. Exactly one valid transition names the winner; both valid or neither valid reverts `Undecidable` (with the same
  state at `lo` and different states at `hi`, a deterministic verifier cannot accept both);
* every write happens before a token call, a bond whose double would overflow is refused, and a converged game nobody settles in
  time refunds each side its own bond and names no winner;
* (r4.1) every state `decide` needs is published in a `StateShown` event, so anyone can settle from the logs, and the toy
  verifier compares whole states, so each canonical input has exactly one accepted output and any other input has none;
* (r4.2) a token's answer to a transfer is read as SafeERC20 reads it: no data or a first word equal to 1 is success, anything
  else (a `false`, a dirty or short word, a revert) is the named `TransferFailed`;
* (r4.3) every proven state is at most `maxStateBytes` long, a constructor parameter, so `decide` carries at most three
  states of that size and no side can make settlement too large to send.

The 40 tests in `Dispute.t.sol` build every trace with the toy runtime in `ToyVM.sol` (`value' = value * (1 + i % 2) + (i % 3)`
over a 32-byte state), so a wrong trace is a real arithmetic error rather than a mock. Two fuzz tests (256 runs each) check the
central property in each role: an honest party wins whatever the other side reveals. The other side commits to a tree that
holds both the honest and the corrupted state at every index from the fault on (sorted-pair trees do not bind position, so one
root can prove either) and picks, round by round, which one to reveal; in half the runs its wrong states keep the true value and
differ only in the bytes after it, the adversary the second review described. Further tests: the toy verifier accepts exactly
one output per canonical input and none for a short, non-canonical or overflowing one; a trace that differs only in those bytes
loses; a third party settles from the logs alone; every move's event is checked with its terms; a token that reports a failed
transfer, or answers with anything but no data or a first word of 1, is refused by name, and one that returns no data or a
longer answer starting with 1 works; a token address without code fails at the first balance read, before any transfer
is attempted; a refund a token refuses, for one side or both, leaves both bonds for a later `forfeit`;
a state one byte over the cap is refused at each of the six places a state is proven; the decision event names either winner;
settlement from the logs works at index 0 as well; the midpoint rounds down; the interval strictly halves and converges for
every length 1 to 64; a
one-step trace is decided with no reveal; a reveal on a converged interval reverts; a proof against the wrong root or index
reverts; `decide` refuses states that differ from what was revealed; each deadline is inclusive, with assertions that every
move refreshes the clock; a converged game nobody settles refunds each side; verifiers that accept or refuse everything decide
nothing; a token that moves nothing on deposit, or pays nothing on payout, reverts; a reentrant token meets already written
state; constructor and `open` input checks; the largest accepted bond pays out; the answer's terms; single-use, finished and
unknown claims; turn order and party checks.

This is a reference for the **game**: the runtime, the trace producer and the encryption are out of scope, and the verifier
is the trust root. SPEC Section 8.1 states the same. Section 1.2 is the integration that checks a claim's terms against a
receipt (`C-RE-09`, OPEN until v17, ENFORCED since); `C-RE-06` (no encrypted execution) is still OPEN, and `C-RE-07` (the
honest side wins) is TESTED, not proved. v17 changed the game by one immutable, `opener`: when it is set, only that address
may open claims. The game's own tests set it to zero (anyone may open, as before).

### 1.2 Tier 3 bound to receipts (v17)

`ReceiptDispute.sol` sits between the hub and the game (SPEC 8.2; rules T3-1 to T3-14, HUB-X1 and HUB-X4 to HUB-X8;
claims C-RE-09 and C-T3-01 to C-T3-22). This section describes tier 3 as v17 built it and v18.1 and v20 changed it;
section 1.6 gives v20's money rules in full:

* A tier-3 request names the runtime class of the dispute contract's trace specification and a finality window at least
  its minimum challenge window. Its receipt carries a `TraceLeaf` (trace root, steps, specification, final-state hash) as a
  leaf of its `evidenceRoot`, checked when it settles. A receipt with no trace, zero steps, another specification or a
  leaf outside its evidence does not settle. The leaf it settled with is recorded and published.
* A challenge names the receipt (its digest must be the one the hub stored), the recorded leaf (no other leaf of the
  evidence) and the challenger's own root. The claim id, the input state, the disputed output and the bond are derived,
  and the game accepts claims only from the dispute contract.
* The challenger pays both bonds (the defender's is fronted), so defending needs no money of its own, only gas. Anyone may make either side's
  moves; each is proven against the root fixed at the opening.
* Since v20, settlement reserves the receipt's liability `L` of the attester's free stake and the dispute contract
  holds the charge; while a challenge is live, `finalize` refuses and `isFinal` answers false. A lost game makes the
  receipt INVALID, taints it and discharges `L` once, `I + R` to the requester and `K` burned; the challenger gets both
  bonds back and nothing more. A lost challenge pays the attester the defender's share of the challenger's bond and
  burns the rest (v18.1); a game with no winner refunds both and leaves the receipt unsafe. Every payout of the dispute
  contract is a credit its owner withdraws, written only for money that arrived. Until v20, settlement locked the
  attester's whole bond until the window closed (v18.1), a live challenge held it, and a lost game slashed the whole
  slashable bond, at most one bond of it to the challenger and the rest to the requester.

The 53 tests in `T3.t.sol` (suites `T3Test`, 42, `T3TokenTest`, 10, and `T3ShareRateTest`, 1) drive tier 3 through the hub, playing whole
disputes and checking the refusals, roles and payments around them, over traces built with the toy specification `ToyTraceSpec.sol` (the runtime of section 1.1, with state 0 derived from the request and
an output commitment over the final state). Two fuzz tests (256 runs each, traces of 1 to 40 steps) check the central
property in each role with the adversary of section 1.1: the lying side (the receipt in one, the challenger in the other)
commits to a tree holding the true and the wrong state at every index and picks one at each reveal; in half the runs its
wrong states keep every value and differ only in the bytes after it. The honest side must win: either the receipt is
tainted and the challenger is credited `2B` (both bonds; until v20 `3B`, with a reward of `B`), or the receipt stands,
the attester's bond is untouched and the challenger is credited `B`. In the two builds reviewed first, these tests corrupted one state and played
straight. Further tests cover:

* each refusal at settlement and at challenge, including the twin leaf of the same specification that the first review
  showed could be disputed;
* an unanswered claim, a defender that stops mid-game, and a trace that does not end in the receipt's output or does not
  start at the specification's state 0;
* strangers moving for either side, and a converged game nobody settles;
* every money outcome, an attester that challenges itself or is its own requester, a credit paid once (and, until v20,
  the reward cap);
* the defender's share (v18.1): paid to the named attester and not to the stranger who made the defending moves, nor to
  the winning seat or the requester, with every credit paid out and nothing left in the contract; since v20 the share
  also to an attester that challenges its own honest receipt in its own name (none until v20), and only the share back
  to one that does it through another address; the constructor refuses a share of 10,000 and accepts 9,999; and, in
  `T3ShareRateTest`, a deployment at 7,500 pays three quarters of the bond (the main fixture's 5,000 could not tell the
  rate from a fixed half);
* the reservation (v20, in place of v18.1's lock): it lasts until the receipt closes, a challenge keeps it past the
  window, a pending unbond is no capacity, a receipt with less than `L` free does not settle, and tier 3 places no lock;
  in `T3ShareRateTest` the reservation and the share follow a request's five-hour window and the deployed rate;
* a token that refuses a payout, moves nothing, or does not deliver a payment into the dispute contract (the seat's
  payout; until v20 also the slash);
* holds, released only by the slasher that placed them (since v20 no contract in these sources places one);
* `finalize` and `isFinal` around a live and a finished game;
* the deploy-time wiring (`NotWired`, `"not a slasher"` and, since v20, `"not the reserver"` and `"no bond"`) and the
  state cap at every move.

Measured (`contracts/bench/ReceiptDisputeGas.t.sol` through `bench/record_gas.py`, every call its own transaction;
`bench/GAS-RECEIPT-T3.txt`): section 1.6 gives tier-3 settlement, the whole disputes and the code sizes under v20's
money rules. Until v20 (r16) tier-3 settlement cost 537,033 gas against 467,572 for tier 1, a whole dispute over 8
steps 1,591,202 gas in 12 transactions when the receipt lied and 1,616,999 when it was honest, at 120 steps 2,093,302
and 2,096,935 in 20, and the largest transaction was `challenge`, at 725,785. The toy trace caps the measured length at
120 steps.

What this does not show:
* that a real runtime can produce such traces, or at what cost;
* anything about encrypted execution;
* that the defender's share of a bond of `bondBps` of the escrow exceeds what a defense costs.

Since v18.1 an attester can no longer withdraw between settlement and a challenge (V17-O4 closed). Since v20 a tier-3
receipt does not settle unless its attester has `L` of free stake, which stays reserved for that receipt until it ends
(V16-O1 narrowed; section 1.6).

### 1.3 QVM v1, a real trace specification (v18)

`QvmTraceSpec.sol` (4,277 bytes deployed, `forge build --sizes`) implements `ITraceSpec` for QVM v1 (`qvm/QVM-SPEC.md`
revision 5 since v20, revision 4 before it, whose normative sections 1 to 8 are revision 2's; SPEC Section 8.3). Four suites, 32 tests:

* `Qvm.t.sol` (`QvmTest`, 17): expected words derived by hand from the specification, with the Merkle tree rebuilt in the
  test by `abi.encodePacked` hashing, independently of the verifier's assembly. Section 8's arithmetic and DOT rows, the
  decoding rules, the initial state, every step of a hand-built five-state program (COPY, DOT, REQUANT, HALT), the output
  commitment, stutters and skips, a wrong arithmetic result, every flipped byte of a successor, an invalid instruction that
  faults and stays faulted, malformed headers, sign extension of negative immediates, DOT's last reserved byte, a status
  that must match its instruction, and the program counter's wrap; two fuzz tests (256 runs each) that `verifyStep` never
  reverts, on arbitrary bytes and on a real state with one byte changed.
* `QvmVectors.t.sol` (`QvmVectorsTest`, 7): the verifier against `vectors/qvm-vectors.json`, written by
  `qvm/gen_qvm_vectors.py` from a second implementation, `qvm/qvm.py`, which a DeepSeek V4.1 worker wrote from the
  specification alone (it never saw the Solidity). The file holds 31 arithmetic rows (section 8's, DOT lanes, and three
  whole REQUANT instructions whose results were derived by hand), 33 decoding verdicts (8 valid), the 25 empty-subtree
  hashes, every state of three runs (a generated 40-12-3 network, 38 steps; the same run with one wrong DOT result at step 8;
  a fault, with its own request id and roots since r8), 40 wrong successors and 2 true ones, and the initial states and
  output commitments. The file carries the specification's sha256; a test checks it against a pinned constant and against
  the hash of `qvm/QVM-SPEC.md` itself, and checks the file's top-level keys. Every value the tests narrow to a smaller
  Solidity type is range-checked first (r8). The tests read the file into memory: held in a
  storage string it was re-read word by word on every cheatcode call, and the wrong-successor test ran out of gas.
* `QvmT3.t.sol` (`QvmT3Test` and `QvmDigitT3Test`, 4 each): whole tier-3 disputes through the hub with QVM as the dispute
  contract's specification, over the generated network and over the digit classifier. The fixture is the specification's
  state 0 and output; a lying receipt is tainted and its attester slashed, the game converging on the false step; an honest
  receipt survives a lying challenger, whose trace root differs from the receipt's, the game converging where the two
  traces part (r8). Since r8 a fourth test checks each liar's trace on its own: it equals the honest trace up to the lie,
  differs after it, and exactly one of its steps fails verification.

The digit classifier: `qvm/train_optdigits.py` trains a 64-32-10 network on the UCI optical digits (`data/optdigits/`, CC BY
4.0; provenance and file hashes in its `README.txt`) and quantizes it to int8 (`vectors/optdigits-mlp.json`; a second run
gave identical bytes). The int8 model classifies 1,713 of the 1,797 test digits correctly (95.33%), against 95.10% for the
float model; the two agree on 99.78% of them. `qvm/gen_qvm_digit.py` compiles it to 89 instructions (8 COPY, 74 DOT,
6 REQUANT, 1 HALT) and runs ten test digits: on each, the machine's output equals an integer forward pass and the trainer's
own int8 logits (8 of the 10 are classified correctly). The disputed run is test digit 0, a "0" (logits 86, -26, 18, -42,
19, -7, 7, -44, -3, 8). The liar adds 2^20 to one int32 lane of the fifth DOT's result (step 10), runs honestly from
there, and ends claiming a "6" (`vectors/qvm-digit.json`).

```sh
cd qvm && python3 -B -m unittest test_qvm      # 20 tests (the reference's own, against the hand-derived rows; 18 before r9)
python3 -B gen_qvm_vectors.py --check          # "qvm-vectors.json: OK"
python3 -B gen_qvm_digit.py --check            # "qvm-digit.json: OK" (about 90 s)
cd ../contracts && forge test --offline --match-path "test/Qvm*.t.sol"     # 32 passed
```

Measured (`bench/QvmGas.t.sol` through `bench/record_gas.py`, every call its own transaction; `bench/GAS-RECEIPT-QVM.txt`).
`verifyStep` costs 160,690 gas out of INIT, 317,598 for COPY, 339,616 for DOT, 337,588 (r21: 337,556) for REQUANT and
212,224 for a HALTED state to itself; about 102 thousand of each is calldata (52 thousand out of INIT, whose own
encoding is short; a running state is 3,237 bytes). A whole dispute over the digit's 89-step
trace takes 7 rounds: 4,048,839 gas in 20 transactions when the receipt lies (1,071,760 of it calldata), 3,998,871 in 20
when the challenger lies (the attester withdraws its share since v18.1), withdrawals included. The largest transaction is
`challenge` (745,166); `decide` costs 650,772 when the receipt lies and 667,888 when the challenger does. The toy
dispute of section 1.2 at 120 steps, also 7 rounds and 20 transactions, costs 2,071,831, so QVM costs about twice as
much, and calldata is about half of the difference. Until v20's money rules (r16) the same dispute cost 4,092,077 and
4,117,594 gas, and `challenge` 811,865.

`forge build` reports two lint warnings (`incorrect-shift`) in `QvmTraceSpec.sol`, at `(1 << e) - 1` and `1 << l`: both
compute 2^e as intended, and section 8's arithmetic vectors pin the results.

What this does not show:
* that any engine on real hardware produces these traces, or that an int8 matrix multiply on an accelerator matches `DOT`
  bit for bit;
* anything about softmax, normalization, attention or any network other than fully connected int8 layers with ReLU;
* anything about encrypted execution: the model image and the input are public.

### 1.4 QVM v2, a transformer's operations (v19)

`Qvm2TraceSpec.sol` (8,813 bytes deployed, `forge build --sizes`) implements `ITraceSpec` for QVM v2
(`qvm2/QVM-SPEC.md` revision 7, sha256 `75db74a4…`; SPEC Section 8.4). A DeepSeek V4.1 worker wrote it from revision 5
alone. Revisions 6 and 7 changed wording only. The source differs from the one reviewed (sha256 `c5744e18…`,
section 6) only in its header comments, since v20: the `@notice` names revision 7, and the `@dev` no longer says a
program is as long as its trace. No code line changed.
Four suites, 45 tests:

* `Qvm2.t.sol` (`Qvm2TraceSpecTest`, 32): the verifier author's own tests, and three fuzz tests the lead added in r12.
  - Section 8's vectors, opcode by opcode: fixed point, lanes, WIDEN, NARROW, ADD and MUL, SHR, SHLV, CLAMP, ISQRT,
    RECIP, RMAX, RSUM and SPLAT, and ADDRQ with its parameter word, its range traps and its output offset.
  - Decoding of every opcode and of invalid words.
  - The initial state, against a Merkle tree rebuilt in the test.
  - A whole program's trace; exact RUNNING and TRAP successors; HALTED and FAULT states that repeat; INIT successors;
    the program counter's wrap; well-formedness.
  - The fuzz tests (256 runs each): `verifyStep` and `outputCommitmentOf` return, never revert, on any bytes; and one
    changed byte anywhere in a true RUNNING successor (4,037 bytes) or a true TRAP successor (37 bytes) is refused.
    Section 7 of the specification has said since revision 6 that the verifier never reverts (review round 2,
    section 6); QVM v1's suite has had the same two kinds of fuzz test since v18.
* `Qvm2Vectors.t.sol` (`Qvm2VectorsTest`, 7): the verifier against `vectors/qvm2-vectors.json` and its column form.
  - They are written by `qvm2/gen_qvm2_vectors.py` from the specification author's reference, `qvm2/qvm2.py`, which
    the verifier's author never saw.
  - They hold 177 decoding verdicts, 397 execution cases (158 of which trap), 10 initial states, 71 true and 56 false
    transitions, and 5 output commitments.
  - The file carries the specification's sha256, and a test checks it against the hash of `qvm2/QVM-SPEC.md` itself.
* `Qvm2T3.t.sol` (`Qvm2T3Test` and `Qvm2MidT3Test`, 3 each): whole tier-3 disputes through the hub, with QVM v2 as the
  dispute contract's specification, over the tiny transformer's trace.
  - The fixtures are `vectors/tiny-dispute.json` and, for the second suite, `vectors/tiny-dispute-mid-RECIP.json`.
  - The first test checks that the fixture is the specification's own trace.
  - A lying receipt is tainted and its attester slashed; the game converges on the false step.
  - An honest receipt survives a lying challenger.

The tiny transformer (`tiny/`; the record is `tiny/COMPARE.md`). None of its authors saw another's code, and the lead
checked their session logs for reads.
* **The contract**, `tiny/TINY-INT-SPEC.md` v2.1, fixes the task, the shape (8 tokens, width 32, one block, 4 classes) and
  every integer step.
* **Author A** (DeepSeek V4.1) trained and quantized the model (`tiny/model/`). The float and the integer model both
  classify all 2,000 test sequences correctly. A rerun by the lead gave byte-identical outputs, and 3,000 more random
  inputs gave no trap.
* **Author B** (DeepSeek V4.1) wrote the compiler, the runner and a direct reading of the contract (`tiny/qvm/`).
  - The image is 7,582 words, and every inference takes 7,135 steps.
  - B's 16 tests pass (1,924 s). They include two full runs on random models in which every transition is checked; both
    models output zeros, so those runs check the transitions, not the output values.
* **Author Q** (Qwen3.8) wrote an independent reader of the range record that the image carries (`tiny/rangerec/`, 27
  tests).
* **`tiny/compare_three.py`**: A's integer model, B's program on the reference machine and B's reading of the contract
  agree on all 2,000 test sequences, and none traps.
  - One whole run of input 0 on the reference machine, with its Merkle memory, checked each of its 7,135 transitions with
    `qvm2.verify_step`. Its logits are `[-43, -35, 110, -34]`, equal to the fast run's.
  - Q's reader accepts B's image. It refused all 36 images in which one bit of the range record was flipped (a lead-run
    check, not saved as a file).
* **The fixtures.** `tiny/gen_tiny_dispute.py` writes them from the reference machine. The liar changes the last write of
  the classifier's word (the default) or a RECIP's result at step 3,726 (`--mid RECIP`). It then runs honestly from
  there and claims another class. `tiny/gen_tiny_opsteps.py` writes one step of each opcode for the bench.

```sh
cd qvm2 && python3 -B test_qvm2.py                    # 19 tests (the reference's own)
python3 -B gen_qvm2_vectors.py --check                # "qvm2-vectors.json and qvm2-vectors-columns.json: OK (...)"
cd ../tiny && python3 -B compare_three.py              # writes COMPARE-RESULT.json
python3 -B gen_tiny_dispute.py && python3 -B gen_tiny_dispute.py --mid RECIP && python3 -B gen_tiny_opsteps.py
cd ../contracts && forge test --offline --match-path "test/Qvm2*.t.sol"     # 45 passed
python3 bench/record_gas.py Qvm2GasBench Qvm2MidGasBench
```

Measured (`bench/Qvm2Gas.t.sol` through `bench/record_gas.py`, every call its own transaction;
`bench/GAS-RECEIPT-QVM2.txt` and `bench/GAS-RECEIPT-QVM2-MID.txt`).
* `verifyStep` costs 194,679 gas out of INIT and 258,765 for a HALTED state to itself. A RUNNING step costs from 385,910
  (COPY) to 574,298 (r21: 573,914) (ADDRQ), with DOT at 410,240. About 127 thousand of each is calldata (64 thousand out
  of INIT); a running state is 4,037 bytes.
* A whole dispute over the 7,135-step trace takes 13 rounds and 32 transactions, withdrawals included.
  - When the receipt lies at the last write: 6,608,436 gas, 2,212,920 of it calldata. At the reciprocal: 6,606,308.
  - When the challenger lies: 6,558,480 gas, and 6,556,352 over the second fixture.
  - `decide` costs 770,822 when the receipt lies and 787,938 when the challenger does, and at the reciprocal
    740,596 and 757,712. It is the largest transaction only when the challenger lies at the last write; in the
    other three runs `challenge` is, at 774,641, 774,641 and 774,633, because since v21 it also stores the
    challenger's root (section 1.8).
  - Until v20's money rules (r16): 6,643,623 and 6,641,559 gas when the receipt lied, 6,669,356 and 6,667,292 when the
    challenger did, and `challenge` (841,339) was the largest transaction.
* v1's digit dispute (section 1.3) takes 7 rounds and 4,048,839 gas. A trace 80 times longer costs 1.6 times as much.

forge's linter flags 55 typecasts in `Qvm2TraceSpec.sol` that could truncate (30 in `QvmTraceSpec.sol`). They were
not checked one by one for this record. The review in section 6 read the whole verifier, and the mutants of section 2
and the vectors above exercise its field extraction.

What this does not show:
* that a transformer of real size runs, or what its dispute costs: SPEC Section 8.4's projection is a design estimate;
* that any engine on real hardware produces these traces, or that an accelerator's integer kernels match v2's steps;
* that I-BERT's integer operations are accurate for another model: the tiny model's float and integer forms agree on
  its own test set;
* anything about encrypted execution: the model image and the input are public.

### 1.5 QVM v2 at a larger scale (v20)

`Qvm2Small.t.sol` (`Qvm2SmallT3Test` and `Qvm2SmallMidT3Test`, 3 each) runs v19's tier-3 tests of `Qvm2T3.t.sol`
(section 1.4) over a trace 14.24 times longer. Each suite inherits `Qvm2T3Test` and overrides only its fixture, the
number of classes (8) and, for the second, whether the lie changes the answer. `Qvm2T3.t.sol` gained the one hook it
lacked, `_classes()`, whose default is the tiny model's 4; its two length checks call it. Nothing else in a released
test changed: `Qvm2Vectors.t.sol` names revision 7 in a comment, and `QvmVectors.t.sol` names revision 5 and carries
the new specification's sha256 in `SPEC_SHA256` (section 3).

The model and its trace (`v20-evidence/s2/S2-VERIFIED.md`, the lead's verification of both authors' work):
* **Author A** (DeepSeek V4.1, `v20-design/small/A2-VERIFIED.md`) trained a two-block integer transformer (16 tokens, width 64, feed-forward 256, 32
  token values, 8 classes) on the tiny model's task family and quantised it to int8 weights with 32-bit biases
  (`v20-evidence/s2/model/`).
* **Author B**, a different session, wrote the compiler. The image is 105,334 words, and every input takes 101,619 steps.
  Its first version registered one block's feed-forward constants under names without the block index, so block 0
  ran block 1's weights and the program disagreed with its own oracle on all 2,000 inputs. The fix names every such
  constant per block and refuses a name registered twice with different bytes. The random models of B's acceptance
  had missed it because their feed-forward path did not reach the output; the acceptance now counts that per
  configuration and includes one where it does.
* **Three implementations agree on all 2,000 test inputs, with no trap and no fault:** A's integer reference, B's
  program on the specification's Python reference, and the native Rust trace engine (`v20-evidence/engine/`), which
  is also bit-identical to the Python reference on every vector. The lead ran the comparison
  (`v20-evidence/s3b/RESULTS-S3b.md`).
* **The fixtures.** The engine's `gen-dispute` writes `vectors/small-dispute.json` (the lie at the last step, which
  changes the class) and `vectors/small-dispute-mid-RECIP.json` (a RECIP result at step 50,920, which does not), and
  each records the image's sha256. `vectors/small-opsteps.json` holds one true transition of each of the 18 state
  kinds, each checked with the Python reference's `qvm2.verify_step`.

```sh
cd contracts && forge test --offline --match-path test/Qvm2Small.t.sol     # 6 passed
python3 bench/record_gas.py Qvm2SmallGasBench Qvm2SmallMidGasBench
```

Measured (`bench/Qvm2SmallGas.t.sol`, every call its own transaction; `bench/GAS-RECEIPT-QVM2-SMALL.txt` and
`bench/GAS-RECEIPT-QVM2-SMALL-MID.txt`):
* A receipt that lies at the last step loses in 17 rounds and 40 transactions, 8,093,112 gas; the largest transaction
  is `challenge`, 781,347. An honest receipt against a lying challenger: 17 rounds, 40 transactions, 8,043,144.
* The lie at the reciprocal: 16 rounds and 38 transactions, 7,778,630 gas (7,728,662 when the challenger lies).
* On the r16 contracts, before v20's money rules, the same benches measured 8,122,975 and 8,148,252 gas at the last
  step, 7,809,888 and 7,835,609 at the reciprocal, and a largest transaction of 848,045 (`challenge`).
* Against the tiny model's dispute (section 1.4: 13 rounds, 6,608,436 gas, largest 774,641), a trace 14.24 times
  longer costs 22% more in all and 0.9% more in its largest transaction. The rounds grow with the logarithm of the
  trace's length (⌈log2 101,619⌉ = 17), and each round verifies one step whatever the trace's size.
* Both benches hold two 101,620-state traces in the test contract's memory, more than forge's default per-test gas
  limit allows, so `record_gas.py` passes `--gas-limit 9223372036854775807` for these two (the receipts record the
  command). That limit is the harness's: every figure is one transaction. Under the same flag the tiny benches
  reproduce their receipts exactly.
* Every receipt in `bench/` was recorded again on 2026-11-17, after v22's changes (section 1.9), by r18's
  `record_gas.py` and `record_hub_gas.py`, unchanged since, in band s6gas, on a fresh copy of the s6 tree checked equal
  to it, whose sources, tests and benches are byte for byte this release's; each receipt pins the sources it measured.
  Against r19's recording (2026-11-11, after v21's changes), `GAS-RECEIPT.txt`, `GAS-RECEIPT-T3.txt`,
  `GAS-RECEIPT-QVM.txt`, `GAS-RECEIPT-QVM2.txt`, `GAS-RECEIPT-QVM2-MID.txt`, `GAS-RECEIPT-QVM2-SMALL.txt` and
  `GAS-RECEIPT-QVM2-SMALL-MID.txt` changed; the figures of `HUB-GAS-REPORT.txt` did not. For r18 every receipt had been
  recorded on 2026-11-09 after v20.1's follow-ups, for r17 on 2026-11-09 after v20's money rules, and for r16 the five
  QVM receipts on 2026-11-06, after the verifiers' header comments changed (section 9), with every gas figure identical
  to the recording before.

`v20-evidence/s5a/` measures, off chain, a two-level commitment over the same trace (SPEC Section 8.4): a lazy
checkpoint root equals the flat trace's root at every checkpoint (2,272 checks, 0 mismatches). None of it is on chain.

`v20-evidence/s3c/` measures the same dispute at millions of steps, in a work copy of the r16 contracts with six tests
per length added (not in this suite). The model is a random-weight one, width 128 over 32 tokens, compiled by the same
compiler: with three blocks every input takes 902,885 steps, with seven 2,099,813. The engine's outputs at seven blocks
equal the model's integer oracle (`spec_oracle.forward`) on 20 of 20 inputs. Its receipts (`v20-evidence/s3c/contracts/bench/GAS-RECEIPT-QVM2-LARGE.txt`
and three more):
* 902,885 steps: a receipt that lies at the last step loses in 20 rounds and 46 transactions, 9,253,684 gas, the largest
  transaction 852,868; a lie at a reciprocal in the middle also in 20 rounds, 9,276,792.
* 2,099,813 steps: 22 rounds and 50 transactions, 10,026,508 gas, the largest 856,065; the mid lie in 21 rounds,
  9,706,265.
* At all four lengths the rounds are ⌈log2 steps⌉ and the transactions `2·rounds + 6`. From 7,135 steps to 2,099,813
  (294 times longer) the dispute costs 51% more and its largest transaction 1.75% more, both against the tiny model's
  dispute on the r16 contracts (6,643,623 gas, largest 841,339).
* Each length needed the harness's limits raised (`--gas-limit`, and `--memory-limit` because forge's test frame holds
  whole traces); every figure is still one transaction. `RESULTS-S3c.md` gives every command, its peak memory and the
  lead's checks.

What this does not show: that a trained transformer of real size runs, or what its dispute costs (the trained model is
64 wide, the 2,099,813-step model has random weights, and SPEC Section 8.4's projection beyond them is a design
estimate); that an accelerator's kernels match these steps (the
engine runs on a CPU); anything about encrypted execution. The 2,000 inputs are the model's own test set.

### 1.6 Tier 3's money rules (v20, r17)

v20's money rules replace tier 3's stake and payments (SPEC Sections 5.3, 8.2, 9 and 12; rules HUB-E3, HUB-X1, HUB-X3
to HUB-X8, T3-1, T3-3, T3-4 and T3-7 to T3-14; claims C-T3-02 to C-T3-22 and C-V20-02 to C-V20-12). The design is
`design-v20/S4-ECONOMICS-DESIGN.md` (D1 to D8) with four addenda. It was built in two stages: S4b (D1 to D8) and S4c,
which replaced D5 with D5′ (Addendum 4) and made the three fixes of `design-v20/MERGE-PLAN.md`. Four sources changed:
`AttesterBond.sol`, `InferenceHub.sol`, `ReceiptDispute.sol` and `IReceiptDisputes.sol`. The game, both trace
specifications, the registry and `CifTypes.sol` did not.
* **One liability per receipt.** Settling a tier-3 receipt computes `I` (`indemnityBps` of the escrow),
  `K = max(minPenalty, escrow * penaltyBps / 10_000)` and `R = bondFor(p)`, and reserves `L = I + R + K` of the
  attester's free stake (`bondOf - pendingOf - reservedOf`). A receipt whose attester has less is not settled. Reserved
  stake cannot be withdrawn, and no slasher can reach it. Holds and locks still block withdrawal but no longer widen a
  slash, and tier 3 places neither.
* **A held charge.** The dispute contract holds the request's charge and pays the fee and the attester's payout only when
  the receipt becomes VALID. On INVALID or INDETERMINATE the requester gets it back whole.
* **Four statuses and a horizon.** A receipt is LIVE, VALID, INVALID or INDETERMINATE. `T*`, fixed at settlement, falls
  after the last second at which the longest game can be decided, plus a grace. From `T*` anyone may `close` a LIVE
  receipt: it ends INDETERMINATE if it is unsafe, has a live claim or answers a tainted request, and VALID otherwise. A
  game with no winner makes a live receipt unsafe, and an unsafe receipt is never final.
* **A won claim (D5′).** The first claim won and settled while the receipt is LIVE, before `T*`, makes it INVALID,
  taints it and discharges `L` once: the bond contract pays `I + R` to the requester the hub recorded and `K` to the
  burn address, and the requester is credited the held charge. Every winning challenger gets its `2B` back and nothing
  more, and a second win debits nothing. No address is compared anywhere on this path. A claim won but settled at or
  after `T*` finds the receipt INDETERMINATE and moves no stake.
* **A claim that fails** credits the attester `defendBps` of the challenger's bond and burns the rest, whoever
  challenged.
* **Equivocation.** The hub's slash takes each double signer's free stake and burns `equivocationBurnBps` of it (never
  zero) whoever reports it; the payee's share rounds down.
* **Settlement.** A claim's id binds its challenger. In Mode D the attester bit must be among the recovered signers, and
  in Mode F the named attester must sign the receipt digest. Tier 3 refuses a hub without a bond contract.

Together these close V19-O4 to V19-O8, V19-O10 and V19-O11 for the hub and the dispute contract (section 9's table
names the test that shows each fix). V19-O9 stays open. SPEC Section 12 states ten new open items, V20-O2 and V20-O4
to V20-O12; among them, the registry's publisher slash keeps v16's address test (V20-O10); the discharge is paid by
transfer, so with a token that can refuse a transfer, a requester it refuses blocks the settlement of a won claim
(V20-O9); a won claim is not proof of a wrong result, because a defense kept off the chain past its deadline loses like
a wrong one (V20-O11); and amounts above about 10^73 base units can overflow (V20-O12). v20.1 closes V20-O9,
V20-O10 and V20-O12 and narrows V20-O2 (section 1.7).

Six test files changed (`Base.sol`, `Hub.t.sol`, `Slash.t.sol`, `T3.t.sol`, `QvmT3.t.sol` and `Qvm2T3.t.sol`) and four
were added, with 41 tests:
* `S4Invariants.t.sol` (suites `S4InvariantsTest`, 22, and `S4HorizonTest`, 1) writes the design's eleven rows as
  tests, among them that an all-role coalition whose receipt a claim makes invalid loses at least `K`, that a second
  win debits nothing, that a generic slash leaves the reservation, that a no-winner game is never final, and that
  equivocation after finality keeps the money (row 7, V19-O9, which v20 documents rather than changes). Its other tests
  pin the horizon and the fixes made for the outside review (section 6).
* `S4Survivors.t.sol` (8) kills mutants that survived the S4b full run.
* `BondReservation.t.sol` (5) tests the bond contract's reservations on their own.
* `S4cRecovery.t.sol` (5) tests D5′ and the merge fixes.

The eleven row tests were written first and run on the v19 sources: ten failed for the gap's own reason, and row 7
passed (`design-v20/RESULTS-S4b.md`, Stage 1). Four of `S4cRecovery.t.sol`'s five tests failed on the S4b sources for
their stated reasons (`design-v20/S4C.md` section 3). Every test that changed or was deleted is listed with its reason,
S4b's in `RESULTS-S4b.md` and S4c's in `S4C.md` section 4.

Measured on the r17 build (`bench/ReceiptDisputeGas.t.sol` through `bench/record_gas.py`, every call its own
transaction; `bench/GAS-RECEIPT-T3.txt`, 11 tests; section 1.7 gives r18's):
* Tier-3 settlement costs 819,632 gas against 467,721 for tier 1 (r16: 537,033 and 467,572). It now books the
  receipt, reserves `L` and holds the charge, so every tier-3 receipt pays this whether or not anyone challenges it.
  `hub.finalize` then releases `L` and pays the held charge (137,984); `close` from `T*` does the same for a receipt
  nobody challenged (87,332).
* A whole dispute over 8 steps costs 1,561,266 gas in 12 transactions when the receipt lies and 1,509,498 when it is
  honest; at 120 steps 2,070,802 and 2,002,030 in 20. The largest transaction is `challenge`, at most 641,478 (r16:
  725,785, with the hold). A won claim's `settle` makes the discharge: 247,217 at 8 steps (r16: 163,771).
* The paths v20 adds: `close` at `T*` of a receipt that stood, 70,232; of one with an unsettled claim (INDETERMINATE),
  79,771, and that claim's later `settle`, 104,077; the `settle` of a game with no winner, 115,485, and of a second
  winning claim, 104,089; `reportEquivocation` on a settled receipt inside its window, 258,561, and after finality,
  261,293.
* Code sizes (`forge build --sizes`): `InferenceHub` 24,478 bytes, 98 under the 24,576-byte limit (r16: 23,458);
  `ReceiptDispute` 19,629 (r16: 15,243); `AttesterBond` 7,109 (r16: 4,791); `DisputeBisection` 9,484 and
  `DefenderSeat` 1,832, unchanged. A further hub change must fit in those 98 bytes or move out of the hub.
* `design-v20/GAS-S4C.md` compares each line with S4b's and explains each move.

What this does not show:
* that `L`'s parameters deter a liar at any real price: `I`, `K`, `R` and the bond are rates of the escrow chosen at
  deployment, with a floor for `K` (SPEC Section 9), and nothing here studies which values do;
* that an attester's stake suits its volume: each live tier-3 receipt holds its own `L`;
* that anyone watches: the requester is the only party paid when a claim is won (V20-O8), a false receipt that nobody
  wins a claim against in time is paid as VALID, so `K` costs a liar something only when someone checks in time, and the
  defense has to answer in time (V20-O6);
* that a won claim proves a wrong result: a defense kept off the chain until its deadline loses like a wrong one, so the
  rules assume that a defense is included in time (V20-O11);
* that every amount fits: a `minBond` or a stake above about 10^73 base units can make a challenge, a lost claim's
  `settle` or equivocation evidence overflow (V20-O12, closed in v20.1);
* that the rules hold for a token that can refuse a transfer (V20-O9) or for the registry's publishers (V20-O10);
  v20.1 closes both (section 1.7).

### 1.7 Tier 3's money follow-ups (v20.1, r18)

v20.1 makes the follow-ups D9 to D13 of `design-v20/S4-ECONOMICS-ADDENDUM-5.md`. Its text changes SPEC Sections 5.1,
5.3, 8.2, 9, 10 and 12 and rules REG-1, REG-10, REG-10b, HUB-X4, HUB-X8, HUB-X9, T3-1, T3-3, T3-7, T3-9 and T3-14, and
claims C-T3-04, C-T3-06, C-T3-11, C-T3-22, C-V20-02, C-V20-09, C-V20-10, C-V20-12, C-V20-13 and C-V20-14; one of the
rule changes, to REG-10, is a correction the specification review asked for: since v16 the rule had listed
`reportEquivocation` among the calls a frozen registry refuses, which the registry does not refuse, as REG-10a says. The
build record is `design-v20/S4D.md`. Four sources changed: `ReceiptDispute.sol`, `AttesterBond.sol`,
`AnchorSetRegistry.sol` and `CifTypes.sol`. The hub, the game, both trace specifications and `IReceiptDisputes.sol` did
not, and the hub's deployed bytecode is identical to r17's, metadata included (`S4D.md` section 2).
* **D9, the discharge is a credit (closes V20-O9).** A won claim's discharge pays `L` to one payee, the dispute
  contract, which checks that it arrived and credits `I + R` to the requester and `K` to the burn address. A requester
  the token refuses can block only its own `withdraw`, and anyone may call `burn()` to send the burn address's credit
  on. An attester that is its own requester still loses `K`.
* **D10, the registry's split (closes V20-O10).** The registry's equivocation slash pays the reporter the free stake
  times `10,000 - equivocationBurnBps`, over 10,000, rounded down, and burns the rest; `equivocationBurnBps` is fixed at
  construction, at least 1 and at most 10,000 (`BadBurn`). No address is compared, so a publisher that reports itself
  keeps at most the unburned share.
* **D11, bounded amounts (closes V20-O12).** `MAX_AMOUNT = (2^256 - 1) / 10,000` (`CifTypes.sol`). `deposit` refuses a
  bond above it before it moves any token (`BondCap`), and the dispute contract refuses a `minBond` or `minPenalty`
  above it.
* **D12, a free-stake floor (narrows V20-O2).** The bond contract takes `liveFreeFloor` at construction. A new
  reservation must leave it free, and so must an unbond request while the attester has a live reservation; a zero
  reservation is refused. Slashes, discharges, releases and withdrawals ignore the floor.
* **D13, least privilege.** The dispute contract's constructor refuses a bond contract that names it a slasher; its
  only power over stake is the reservation it places as the reserver.

`test/S4dFollowups.t.sol` adds 12 tests in four suites (`S4dDischargeTest` 3, `S4dFloorTest` 3,
`S4dBondTest` 4, `S4dWiringTest` 2), and `Registry.t.sol` gains two D10 tests. Eleven test files and the
independent suite changed, for four reasons: the bond contract's and the registry's new constructor arguments; the
dispute contract's wiring without the slasher role; `I + R` and `K` read as credits rather than as balances; and the
registry's split. `S4D.md` section 3 lists each change. One registry test now pins different behaviour: a publisher
reporting itself keeps the unburned half of its bond instead of losing all of it
(`test_registry_self_report_keeps_at_most_the_unburned_share`, renamed from `test_registry_self_report_burns_the_stake`),
which is what D10 asks for. The suite ran 389 tests in 32 suites, all passing, and the independent suite 45 of 45.

Before the build was final, 22 of the new mutants (D9 3, D10 4, D11 6, D12 8, D13 1) were each run against the tests
named for them: on the clean tree all 15 named tests pass, and under each mutant every named test fails
(`design-v20/FAILING-FIRST-S4D.json`). Several of them put back r17's code, so they show each closed gap on the r17
rules: `S4.d9.discharge_to_requester`, `S4.d10.address_test` and the D11 mutants without the bound.
`design-v20/MUTANTS-S4D.md` lists the whole catalog.

Measured on the r18 build (the r18 release's `bench/GAS-RECEIPT-T3.txt`, every call its own transaction; `S4D.md`
section 5 compares each line with r17):
* Tier-3 settlement costs 819,820 gas and tier 1 467,857 (r17: 819,632 and 467,721).
* The won claim's `settle` costs 225,342 at 8 steps (r17: 247,217): the bond contract now makes one transfer,
  into the dispute contract, where it made two. The requester then collects `C + I + R` with one `withdraw`, 59,193
  in the bench, where it collected `C` for 42,093; `[I]` the difference is the bench requester's first token
  balance, written by this `withdraw` instead of by `settle`.
* A whole dispute over 8 steps costs 1,556,393 gas when the receipt lies and 1,492,326 when it is honest (r17:
  1,561,266 and 1,509,498); `reportEquivocation` inside the window 258,621 (r17: 258,561).
* The other whole disputes, when the receipt lies and when the challenger does, with r17's in brackets: the toy game's
  at 120 steps 2,066,233 and 2,001,698 (2,070,802 and 2,002,030); the digit's QVM v1 trace 4,043,108 and 3,993,365
  (4,045,523 and 4,010,455); the tiny transformer's 6,595,014 and 6,545,283 (6,597,081 and 6,561,665); the small
  transformer's 8,074,606 and 8,024,863 (8,077,021 and 8,041,941). Sections 1.3 to 1.5 give the rest of those runs.
* Code sizes (`design-v20/SIZES-S4d.txt`): `InferenceHub` 24,478 bytes, 98 under the limit and unchanged;
  `ReceiptDispute` 19,648 (r17: 19,629); `AttesterBond` 7,638 (7,109); `AnchorSetRegistry` 11,692
  (11,402).

What this does not show:
* that the floor protects any one receipt or offence: `liveFreeFloor` is one pool per attester, set at deployment
  (zero turns it off), a first report can sweep it, and with no live reservation there is none (V20-O2, narrowed);
* that a censored defense is safe: a defense kept off the chain until its deadline still loses like a wrong one
  (V20-O11, unchanged in v20.1; v21 adds an overtime reserve per side, section 1.8);
* that money reaches the requester without its action: since D9 its `I + R` is a credit it must withdraw, as the held
  charge already was;
* that `MAX_AMOUNT` suits a real token: it bounds the arithmetic, not any supply or price.

### 1.8 Overtime reserves, the evidence rule and assigned watchers (v21, r19)

v21 makes three changes to tier 3. Its text changes SPEC Sections 1, 5.2, 5.4, 7.3, 8.1, 8.2, 8.4, 9, 10 and 12 and
rules HUB-E1, HUB-E3, RE-2, RE-3, RE-4, RE-5, RE-10, RE-11, RE-12, T3-1, T3-3, T3-4, T3-5, T3-7, T3-13, T3-14, T3-15,
T3-16, T3-17, T3-18 and T3-19 (RE-10, RE-11, RE-12, T3-15, T3-16, T3-17, T3-18 and T3-19 are new), and the claims
C-V15-39, C-V16-05, C-T3-11, C-V20-07, C-V20-08 and C-V20-11, and adds C-V21-01 to C-V21-08. The design records, the
build notes and the review dispositions are in `design-v21/`. Three sources changed, `DisputeBisection.sol`,
`InferenceHub.sol` and `ReceiptDispute.sol`, and `WatcherRegistry.sol` is new; `AttesterBond.sol`,
`AnchorSetRegistry.sol`, both trace specifications and `IReceiptDisputes.sol` did not change.
* **D16, a finite overtime per side (bounds V20-O11's exposure; PQ-0294 Design C).** The game takes `decisionWindow` (at
  least `turnWindow`), `respondentOvertime` and `challengerOvertime` at construction. A move is accepted until its
  ordinary deadline plus what is left of the moving side's reserve, which loses exactly the move's lateness and is never
  refilled; a converged game may be decided until its ordinary deadline plus the larger reserve left, and deciding
  spends neither. Every ending records its cause (`outcomeOf`). `maxDuration(steps)` bounds every deadline a claim can
  have, and a tier-3 receipt's `T*` counts it, so `T*` is still fixed at settlement. With both reserves zero and
  `decisionWindow == turnWindow` the game is v20.1's exactly.
* **D15a, the game decides (narrows V20-O7).** Equivocation evidence from two disjoint quorums no longer taints a
  settled tier-3 request and slashes nobody; evidence with a signer of both bundles still taints and slashes that
  signer. Disjoint evidence still taints a settled tier-1 or tier-2 request and voids an open request of any tier. The
  rule assumes T3-1, that tier 3 needs a bond contract: its one surviving mutant is equivalent only under it. The hub
  grows by 58 bytes, to 24,536, 40 under the EIP-170 limit.
* **D14, assigned watchers (narrows V20-O8; Ethereum L1 only).** A deployment may name a `WatcherRegistry` and fix `k`
  seats per receipt (1 to 3), a bounty `W` per seat, a draw delay `delta` of at least 2 blocks, a bound on its block
  time and a commitment window `C`; with no registry nothing changes. Watchers bond the payment token into a
  checkpointed sum tree of 65,536 slots. Settling a receipt opens its watch and reserves `W` per seat. Anyone may draw
  the seats once, within the 256 blocks after `settleBlock + delta`, from the draw block's `prevRandao`, read out of an
  RLP header that must hash to its `blockhash`, weighting only stake bonded at the settle block; a drawn watcher cannot
  withdraw before `T*`. A seat seals, before `T_c`, a commitment to its trace root and to that root's leaf at an index
  the beacon chose, and no tier-3 claim opens before `T_c`. A seat that wins its own claim while the receipt is INVALID
  and before `T*`, and whose reveal opens its commitment with the state at its index, is paid `W` once through
  `claimSeat`; `closeWatch` releases every seat reservation left at `T*`. The beacon exists only on Ethereum L1: an OP
  Stack block's field is its L1 origin's, which the sequencer picks within its drift window, and an Arbitrum block's
  packs a counter, so a deployment turns watchers on only on L1.

`test/D16.t.sol` adds 14 tests, `test/D15a.t.sol` 6 in two suites (`D15aTier1Test` 1, `D15aTier3Test` 5) and
`test/D14.t.sol` 33 in two (`D14Test` 29, `D14K1Test` 4); `DisputeTest` gains one, PQ-0306's check that a `decide`
starved of gas reverts or decides for the honest side. `test/D14Survivors.t.sol`, written after the main mutation run to kill nine of its D14 survivors (section 2), adds 9 tests in four suites (`D14DrawSurvivorsTest` 6, `D14SeatGuardSurvivorsTest` 1, `D14SeatPayoutSurvivorsTest` 1 and `D14CloseWatchSurvivorsTest` 1). Seven test files changed: `Base.sol`, `Dispute.t.sol`,
`S4Invariants.t.sol`, `S4Survivors.t.sol`, `S4cRecovery.t.sol`, `S4dFollowups.t.sol` and `T3.t.sol`. The suite ran 452 tests in 41 suites, all passing, and the independent suite 45 of 45.

Measured (`bench/GAS-RECEIPT-T3.txt` and `bench/GAS-RECEIPT.txt`, every call its own transaction, with assigned watchers
off; `test/D14.t.sol` under forge's gas report for the watchers, the gas of each call without the 21,000 base or
calldata):
* Tier-3 settlement costs 823,588 gas and tier 1 467,857 (r18: 819,820 and 467,857).
* A whole dispute over 8 steps costs 1,556,112 gas when the receipt lies and 1,491,820 when it is honest (r18: 1,556,393
  and 1,492,326). Its `challenge` costs 658,954 (r18: 636,526): a claim now keeps the challenger's root for the seat
  payout, one more storage slot, with or without watchers. The winning `settle` costs 197,780 (r18: 225,342), because
  every `settle` now reads the game's three-field `outcomeOf` instead of copying its whole claim; `reportEquivocation`
  inside the window costs 258,662 (r18: 258,621).
* The game alone, with its overtime bookkeeping: 839,271 gas over 8 steps and 5,530,730 over 2^32 - 1 (r18: 833,955 and
  5,489,222).
* The other whole disputes, when the receipt lies and when the challenger does: the toy game's at 120 steps 2,070,856
  and 2,006,096 (r18: 2,066,233 and 2,001,698); the digit's QVM v1 trace 4,047,731 and 3,997,763 (r18: 4,043,108 and
  3,993,365); the tiny transformer's 6,606,994 and 6,557,038 (r18: 6,595,014 and 6,545,283); the small transformer's
  8,091,490 and 8,041,522 (r18: 8,074,606 and 8,024,863). In every one `challenge` costs 22,428 to 22,429 gas more than
  in r18, and it is now the largest transaction of every transformer dispute but the two where the challenger lies over
  the last-write fixture (sections 1.3 to 1.5).
* With watchers on: `draw` up to 408,141 gas, `commit` up to 53,604, `claimSeat` up to 149,073 and `closeWatch` up to
  82,854. A watcher's `deposit` costs 408,962 to 1,352,241 and `requestUnbond` up to 1,013,646, because each writes a
  checkpoint at the watcher's leaf and its 16 ancestors in the sum tree.
* Code sizes (`design-v21/SIZES-V21.txt`): `InferenceHub` 24,536 bytes, 40 under the limit (r18: 24,478);
  `ReceiptDispute` 23,589 (r18: 19,648), its initcode 43,948, 5,204 under EIP-3860's limit; `WatcherRegistry` 12,288;
  `DisputeBisection` 11,335 (r18: 9,484).

What this does not show:
* that watchers protect a rollup: the draw's beacon exists on Ethereum L1 only, and its zero check does not detect a
  rollup (v22 adds a VRF beacon for rollups, section 1.9);
* that anyone watches, or that a seat cannot be bribed: the watchers' bound (SPEC Section 9) is an equilibrium of a
  one-shot model, the seats are public once drawn, and no silent seat is fined (V20-O8, narrowed);
* that a paid seat computed anything: its checkpoint proves only that the leaf is in its own root, which stops it from
  reusing a root it did not build;
* that the registry stays open: a withdrawn watcher never frees its slot, so 65,536 addresses that each deposit and
  withdraw fill it for good (v22 recycles freed slots, section 1.9);
* that a censored defense is safe: past its reserve, a defense kept off the chain still loses like a wrong one, and the
  rules assume it is included (V20-O11; PQ-0294 F1);
* that the evidence rule helps a tier-1 or tier-2 request or an open one: disjoint evidence still taints or voids them
  (V20-O7, narrowed).

### 1.9 The money split, metering, the seat pool, recycled slots, tier 3D, the beacons and completeness (v22, r22)

v22 makes eight changes to tier 3, each built and tested on its own research tree (`v22/split`, `m1`, `m2`, `pool`,
`zs`, `t3d`, `s4`, `s5`) and merged into the code of record, `v22/s6`. The text changes SPEC Sections 5.2, 8.2, 8.3,
8.4, 9 and 12 and rules RE-2, RE-12, T3-1, T3-3, T3-5, T3-6, T3-7, T3-11, T3-13, T3-14, T3-16, T3-17, T3-18 and T3-19;
T3-20 to T3-26 are new, and so are the properties SP-1 to SP-6 (the seat pool) and ZS-1 to ZS-7 (recycled slots). The
claims C-RE-09, C-T3-04, C-T3-20, C-T3-22, C-V20-08, C-V20-11, C-V21-04, C-V21-06, C-V21-07 and C-V21-08 change, and
C-V22-01 to C-V22-12 are added. C-QVM-05, C-QVM2-06 and C-QVM2-09 quote whole-dispute gas, so they carry band
s6gas's figures where those differ from r19's. The design records, the build notes, the review dispositions and the
coverage map from built behaviour to rule are in `design-v22/`.

Eight sources changed: `ReceiptDispute.sol`, `WatcherRegistry.sol`, `DisputeBisection.sol`, `CifTypes.sol`,
`IReceiptDisputes.sol`, `ITraceSpec.sol` and both trace specifications. `src/vrf/` is new: a two-file subset of
Chainlink's VRF v2.5 client and coordinator interface. `InferenceHub.sol`, `AttesterBond.sol` and
`AnchorSetRegistry.sol` did not change.

* **S1, the watch's money moves to the registry.** `claimSeat` and `closeWatch` are now `WatcherRegistry`'s. A seat's
  `W` and its pool share are credits in the registry's own `claimable` ledger, paid by `withdrawCredit`. The bond's
  `withdraw` never reads that ledger. The dispute contract keeps one entry point, `seatMoney(id, i, take)`. Only the
  registry may call it, and only for a seat below `k`. It derives the reservation id itself, so the registry can end a
  seat's reservation but never a receipt's liability `L`.
* **M1, units bound by the trace (T3-20).** A trace specification reports `stepsPerUnit()`; both QVM specifications
  report 1,000.
  - Settlement refuses a receipt charging more than `ceil(steps / stepsPerUnit)` units (`UnitsOverTrace`). The check
    runs after `EmptyTrace` and before any money moves.
  - A specification reporting zero leaves units unbound, as in v21.
* **M2, the prefix claim (T3-21, RE-12).** Each specification gains `isFinal(state)`.
  - `challengePrefix(o, h)` claims that the receipt's trace reached a final state before its last step `steps`. The
    challenger proves its own state at `h` final.
  - If the respondent's state at `h` is final too, the respondent loses at once, with cause `PADDED`.
  - Otherwise the bisection decides over `[0, h]`.
  - An honest receipt, whose first final state is at `steps`, beats any prefix claim.
  - Output claims never call `isFinal`.
* **The seat pool (T3-19).** At `T*`, with `n >= 1` paid seats, `closeWatch` discharges each unpaid seat's `W` into the
  registry. It credits each paid seat `floor((k - n) * W / n)` and the attester the remainder, which is below `n`.
  - Each paid seat therefore ends with between `W` and `k * W`.
  - With `n = 0` every reservation is released, as in v21.
  - Every discharge is balance-checked (MF1).
  - SPEC Section 9 gives the economics: the v21 bound still holds, and the symmetric equilibrium is unique and lower for
    `k >= 2`.
* **Recycled slots (T3-16, T3-17; closes the v21 slot leak).**
  - Slot reuse:
    - A first deposit below `minFirstBond` is refused, and an unbond leaves nothing or at least the minimum.
    - A withdrawal that takes a bond to zero frees its slot. The next newcomer reuses it, last in, first out.
  - Draw history:
    - A draw seats the holder of a slot as of the receipt's settle block, at that block's weight, whoever holds the slot
      now.
    - Checkpoints are never reset on handover.
    - A query block of `2^64` or more reads the latest weight, not a wrapped early one (N2).
* **Tier 3D, the deferred trace (T3-22, T3-23).**
  - A deployment may name a deferred trace profile. A receipt on it settles with a zero trace root.
  - The attester binds the root with its first answer to a claim, in the same call. Nobody else can make that answer,
    and the bound root never changes.
  - An attester that never binds loses the claim by forfeit. A missed binding settled at `T*` ends INDETERMINATE.
  - With no deferred profile nothing changes.
* **The beacon (T3-24, T3-25).**
  - **The L1 late path.** When the draw block's `blockhash` is gone, the registry reads the hash from the EIP-2935
    history contract at its fixed address. It trusts the contract only when that address's code hash is the fixed one,
    and the draw window then grows from 256 to 8,191 blocks.
  - **The VRF beacon for rollups.** A rollup deployment may switch to Chainlink VRF v2.5 once, before the registry is
    wired. Each watch makes exactly one request, and only the fixed coordinator's word counts, by `T_c - vrfLead`.
    A withheld word leaves the watch with no seats; it is never re-requested.
* **D1, fail-closed watches and the `C_min` cut-off (T3-26).** With a registry, a tier-3 receipt becomes VALID only if
  its watch is complete, with all `k` seats filled.
  - `canFinalize` waits for completion.
  - At `T*`, `close` sends an incomplete watch INDETERMINATE: the liability is released, the charge refunded and
    nothing burned.
  - No seat is drawn later than `C_min` before `T_c`, and `0 < C_min < C` is checked at construction.
  - A deployment without a registry is unchanged.

New tests, 111 in all:
- `test/S5D1.t.sol` 18;
- `test/T3D.t.sol` 14;
- `test/PrefixGuards.t.sol` 12;
- `test/M2.t.sol` 11 and `test/M1.t.sol` 10;
- `test/S4Vrf.t.sol` 11 and `test/S4Beacon.t.sol` 7;
- `test/ZombieSlots.t.sol` 10;
- `test/SeatPool.t.sol` 6;
- `test/D3RecordedHeader.t.sol` 3, two recorded Sepolia headers, of the Osaka and Glamsterdam forks, with one-byte
  corruption;
- `test/D4Snapshot.t.sol` 3;
- `test/WRN2.t.sol` 1;
- `test/D14.t.sol` gains 5.

`test/legacy/WatcherRegistryV21.sol` keeps v21's registry frozen, so that a test can compare checkpoints against it.
Nine test files changed: `Base.sol`, `D14.t.sol`, `D14Survivors.t.sol`, `QvmT3.t.sol`, `S4Survivors.t.sol`,
`S4cRecovery.t.sol`, `S4dFollowups.t.sol`, `T3.t.sol` and `ToyTraceSpec.sol`. The suite ran 563 tests in 66 suites,
all passing (`s6-full-1.out` `c185e6d0…`, 2026-11-14 13:20Z). The assembled independent suite (`contracts/test-indep`,
26 files) ran 345 tests in 31 suites on the same sources, all passing (`is9-L1.out` `6c8997f0…`, 2026-11-20 17:20Z).

Measured (`bench/`, recorded on the s6 tree by r18's recorders, unchanged since, in band s6gas, 2026-11-17; every
receipt pins the sources it measured): the watcher paths (`test/D14.t.sol`, `test/SeatPool.t.sol` and `test/S5D1.t.sol`
under forge's gas report, the gas of the call without the 21,000 base or calldata, the largest over the three suites'
calls): `draw` up to 693,856 (r21: 408,141), `commit` up to 53,658 (r21: 53,604), `claimSeat` up to 180,948 (r21:
149,073) and `closeWatch` up to 117,047 (r21: 82,854), both now the registry's; a watcher's `deposit` costs 504,816 to
1,448,034 (r21: 1,352,241) and `requestUnbond` up to 1,016,499 (r21: 1,013,646). Settling a tier-3 receipt costs 823,654
(r21: 823,588); a whole game 839,592 to 5,531,718 (r21: 839,271 to 5,530,730); the 8-step tier-3 dispute 2,071,831 (r21:
2,070,856) when the receipt lies. New on these paths: `STATUS_VALID`, `cMin`, `canFinalize`, `complete`,
`liveChallenges`, `rawFulfillRandomWords`, `seatMoney`, `setBeacon`, `vrfLead`, `withdrawCredit`.
* Code sizes (`design-v22/SIZES-V22.txt`): `InferenceHub` 24,536 bytes, 40 under the limit; `ReceiptDispute` 23,631
  (r21: 23,589), 945 under the limit, its initcode 46,656, 2,496 under EIP-3860's; `WatcherRegistry` 20,745 (r21:
  12,288); `DisputeBisection` 13,386 (r21: 11,335); `DefenderSeat` 1,832; `AttesterBond` 7,638; `AnchorSetRegistry`
  11,692.

What this does not show:
* that anyone watches, or that a seat cannot be bribed. The pool's bound (SPEC Section 9) is an equilibrium of a
  one-shot model, the seats are public once drawn, and no silent seat is fined (V20-O8, narrowed). A paid seat gains
  when another seat's payout misses `T*`.
* that the VRF beacon is safe against its operator. The operator is trusted to neither withhold the word nor collude
  with the sequencer. That is an assumption, not a bound. A withheld word ends the receipt INDETERMINATE rather than
  paid, so the failure is liveness, not safety.
* that an incomplete watch is rare. Under D1 a draw nobody calls in time, or a seat left empty, costs an honest attester
  its fee for that receipt.
* that a drawn watcher is still bonded when it is drawn. The snapshot is the settle block, and a watcher that asks out
  after it can withdraw before the draw whenever the unbonding period is shorter than the draw window
  (`test/D4Snapshot.t.sol`); it is seated all the same.
* that the metering bound proves the work. M1 limits what a trace can charge; whether the trace was the computation
  the requester wanted is the game's question, and M2 only makes a padded trace lose.
* that a paid seat computed anything. Its checkpoint proves only that the leaf is in its own root.
* that a censored defense is safe. Past its reserve, a defense kept off the chain still loses like a wrong one
  (V20-O11).

## 2. Mutation probe of the contracts

```sh
cd mutation
python3 run_v22_series.py .. ROWS-v22series.py --slice 0:790   # 757 minutes for run22, in 13 bands; writes RECEIPT-ROWS-v22series-000-790.json only on a complete run
python3 run_v22_series.py .. ROWS-v22own.py --slice 0:94   # 142 minutes for v22's own rows; writes RECEIPT-ROWS-v22own-000-094.json only on a complete run
```

The runner rebuilds one fixed scratch directory (`_mut_scratch`, or `_mut_scratch_indep` for `--indep`), so only one run of each
kind may run at a time. A first attempt at the final run on 2026-11-02 was started while a subset run was rebuilding that
directory; its results were contaminated (hub mutants reported killed by dispute tests), both were stopped, and the run was
started again alone. That rerun was itself stopped when r4.3 changed the source, and the next one when the fifth review's
fixes changed comments the receipt hashes; the final run below was started after the last source change. For v17, a run
started on the merged tree was stopped by the author after 21 mutants (all killed; `run10-stopped.log`)
because the vector test and the fuzz tests were about to change; the final v17 run was started after both.

Each mutant is one textual edit (a check removed, a comparison flipped, a tag swapped, a field dropped from a digest) applied to
a throwaway copy of `contracts/`; the suite must fail. The clean suite is run first and must pass.

* **Final run for v22 (r22): 790 mutants, 785 killed, 5 survived, each survivor a change that cannot alter an outcome
  on a chain** (`mutation/RECEIPT.json`, 757 minutes in 13 booked bands, 2026-11-14 to 2026-11-18, followed by the
  independent run of section 4). The rows are one frozen file, `mutation/ROWS-v22series.py`, run in 13 slices: for
  each, `run_v22_series_r2.py` (in `mutation/v22-parts/`, with its band script `run-v22-series-r2.sh`, or for the
  parts run last `run-v22-series-r2b.sh`, which only adds `-p MemorySwapMax=0` to the scope:
  `v22-parts/run-v22-series-r2b.from-6e2f2868.diff`) ran the slice's rows against the whole suite in a booked band, in
  its own capped scope with a time limit and a memory watchdog. Each part wrote a manifest of every source and test
  file and `foundry.toml` when it started (`v22-parts/MANIFEST-*.sha256`); the series parts' manifests are identical,
  and every file they list is byte for byte this release's. The tests also read the vectors, both QVM specifications
  and the libraries through links the manifests do not cover; their hashes, taken before the first part, while it ran
  and after the independent run (`v22-parts/linked-before-p1.sha256`, `linked-during-p1.sha256` and
  `linked-after-indep.sha256`), equal each other and this release's. `merge_v22parts_r3.py` joined the 13 part
  receipts into `RECEIPT.json` and refused unless they covered every row exactly once, in the file's order, on one
  tree, with one compiler, each part pinning at one hash the test fixtures its slice mutates; each part's band log
  (`v22-parts/band-*.log`) gives its start and end. 3 of the parts (rows 0:47, 125:178, 615:658) were stopped by their
  bands' memory watchdogs; each kept the rows it had finished, and a later part ran the rest of its slice. The catalog
  is run21's 789 with 754 unchanged, 24 moved onto v22's text (13 in `DisputeBisection.sol`, 8 in
  `ReceiptDispute.sol`, 3 in `WatcherRegistry.sol`), 11 retired and 12 added (11 in `DisputeBisection.sol`, 1 in
  `ReceiptDispute.sol`); each row's `change` says what it breaks. The retired rows are D14's seat rows in
  `ReceiptDispute.sol`, whose code v22 moved into `WatcherRegistry.sol`; `D14.RD.invalid_unchecked`, one of run21's
  survivors, is retired with the code it mutated. Every unchanged row that run21 killed is killed here. Of the 19
  source files, `CifTypes.sol`, `DisputeBisection.sol`, `IReceiptDisputes.sol`, `ITraceSpec.sol`, `Qvm2TraceSpec.sol`,
  `QvmTraceSpec.sol`, `ReceiptDispute.sol` and `WatcherRegistry.sol` changed since run21, and
  `vrf/IVRFCoordinatorV2PlusLite.sol` and `vrf/VRFV2PlusClient.sol` are new. The runner at `mutation/`'s top,
  `run_v22_series.py`, is the fourth revision of the parts' runner: every change in the third and fourth is in the
  `--indep` path or the documentation (the diffs are in `v22-parts/`). `run_mutants-run21.py` is r19's runner, kept so
  that `RECEIPT-run21.json` can be reproduced. The survivors, each because the mutated line cannot change an outcome:
  - `V27` (`AttesterBond.sol:321`), the clamp of the pending amount after a slash: `slash` takes only free stake
    (`slashableOf`, `:154`), so what is left always covers the pending amount;
  - `S4.rd.consent_len64` (`ReceiptDispute.sol:423`), the consent's length guard: the payload is decoded as a whole
    `TraceReport` first (`:394`), so no payload shorter than 65 bytes reaches it;
  - `D15a.no_bond_common` (`InferenceHub.sol:569`), the guard that reports no common signer when the hub has no bond
    contract (the mutant reports every pair as common): tier 3 never runs without a bond, since the dispute contract's
    constructor refuses a hub without one (`ReceiptDispute.sol:298`), and a tier-1 or tier-2 request is tainted by any
    evidence, so `common` decides nothing there; the argument rests on rule T3-1, so any change to that binding
    repeats the run;
  - `S4.bond.withdraw_reserved` and `S4.bond.withdraw_cap_zero` (`AttesterBond.sol:297-298`, the withdrawal's cap):
    `pendingOf + reservedOf <= bondOf` holds after every write to the three, so the cap always covers the pending
    amount and is zero only when nothing is pending, which `NoPending` refuses first (`:289`).
* **v22's own rows (r22): 94 mutants, 93 killed, 1 survived, the survivor a change that cannot alter an outcome on a
  chain** (`mutation/RECEIPT-own.json`, 142 minutes in 1 booked band, 2026-11-22). The series' rows are run21's
  catalog carried onto v22's text, with 12 added; for the code v22 added, r21 also ran rows of its own on r21's tree,
  and `mutation/ROWS-v22own.py` is those rows less the eight whose id the series holds, each with the same file,
  original text, replacement and occurrence. Its 94 rows are 52 in `WatcherRegistry.sol`, 31 in `ReceiptDispute.sol`,
  4 in `DisputeBisection.sol`, 4 in `Qvm2TraceSpec.sol`, 3 in `QvmTraceSpec.sol`. One, `D14.WR.bit_not_set`, is the
  series' `D14.W.paid_not_marked` under another id; it ran in both, with the same outcome. `run_v22_series_r4.py` (in
  `mutation/v22-parts/`, with its band script `run-v22-series-r4.sh`, here without `--indep`) ran them against the
  whole suite in 1 part; each part's manifest is the series' (`v22-parts/MANIFEST-ROWS-v22own-*.sha256`), so they ran
  on this release's tree. Each part's receipt holds the rows its run output prints; `RECEIPT-own.json` is its part
  receipt as it was written. The survivor, because the mutated line cannot change an outcome:
  - `D14.WR.invalid_unchecked` (`WatcherRegistry.sol:713`), the payout guard's INVALID check (r21's surviving
    `D14.RD.invalid_unchecked`, moved into the registry): a seat is paid only before T* (`:716`), and the registry's
    T* is the dispute contract's, written once when the watch opens (`:491`); a claim that wins before T* finds its
    receipt LIVE, which `settle` makes INVALID (`ReceiptDispute.sol:659-662`), or INVALID already, and no write takes
    a receipt out of INVALID (booking the same request again reverts in the registry, `:475`).
* The final run for v21 (r19): 789 mutants, 783 killed, 6 survived, each survivor a change that cannot alter an
  outcome on a chain (`RECEIPT-run21.json`, 459 minutes in 8 booked bands, 2026-11-11 to 2026-11-12, followed by the
  independent run of section 4). The run was split into five parts, each a list of rows
  (`mutation/v21-parts/part1.txt` to `part5.txt`) that `run_mutants-run21.py --only` ran against the whole suite; a
  part that ran out of time kept a partial receipt, and its remaining rows ran in a later band. Before the first part,
  `pin-v21-mut.sh` wrote `v21-parts/MANIFEST.sha256` over every source and test file, `foundry.toml`, both QVM
  specifications, the runner and the part lists, and every part refused to start unless the tree still matched it;
  those files were byte for byte r19's, and r19 had one test file more, `contracts/test/D14Survivors.t.sol`. The
  manifest missed the vectors, which the run's tree reached through a link to the r18 release: their hashes, taken
  while the first part ran and again after the independent run (`v21-parts/vectors-during-p1.sha256` and
  `vectors-after-pi.sha256`), equal each other, r18's and r19's. `merge-v21-mut.py` joined the 10 part receipts into
  `RECEIPT-run21.json` and refused unless they covered every row exactly once, on one tree, with one compiler.
  `D14Survivors.t.sol` was written after the main run to kill nine of its D14 survivors; all 68 D14 rows
  (`mutation/d14s/d14-only.txt`) were then run again on the manifest's tree plus that file, in one more booked band
  (`mutation/d14s/`: its receipt, manifest, band log and runner), and `merge-v21-mut.py` took those 68 rows from that
  run, refusing unless its sources were the manifest's, its tests differed by exactly that file and its band log
  matched its receipt. Each row of `RECEIPT-run21.json` names the receipt it came from, and each D14 row keeps its
  main-run outcome as `main_outcome`. The catalog is run20's 702 with 665 unchanged, 37 moved onto the new text (22 in
  `DisputeBisection.sol`, 8 in `ReceiptDispute.sol`, 7 in `InferenceHub.sol`), none retired and 87 added (39 in
  `WatcherRegistry.sol`, 29 in `ReceiptDispute.sol`, 10 in `DisputeBisection.sol`, 9 in `InferenceHub.sol`); each
  row's `change` says what it breaks. Of the 17 source files, `DisputeBisection.sol`, `InferenceHub.sol` and
  `ReceiptDispute.sol` changed since run20, and `WatcherRegistry.sol` is new. Its runner is `run_mutants-run21.py`;
  `run_mutants-run20.py` is r18's, kept so that `RECEIPT-run20.json` can be reproduced. The survivors, at r19's line
  numbers, each because the mutated line cannot change an outcome:
  - `V27` (`AttesterBond.sol:321`), the clamp of the pending amount after a slash: `slash` takes only free stake
    (`slashableOf`, `:154`), so what is left always covers the pending amount;
  - `S4.rd.consent_len64` (`ReceiptDispute.sol:374`), the consent's length guard: the payload is decoded as a whole
    `TraceReport` first (`:356`), so no payload shorter than 65 bytes reaches it;
  - `D15a.no_bond_common` (`InferenceHub.sol:569`; new in v21), the guard that reports no common signer when the hub
    has no bond contract (the mutant reports every pair as common): tier 3 never runs without a bond, since the
    dispute contract's constructor refuses a hub without one (`ReceiptDispute.sol:270`), and a tier-1 or tier-2
    request is tainted by any evidence, so `common` decides nothing there; the argument rests on rule T3-1, so any
    change to that binding repeats the run, and the D15a build's own run left the same survivor;
  - `D14.RD.invalid_unchecked` (`ReceiptDispute.sol:523`; new in v21), the seat payout's INVALID check (the mutant
    pays a won seat on a receipt of any status before T*): a claim is marked won only after it won (`:496`), which
    leaves the receipt INVALID (`:558`), and no write takes a receipt out of INVALID, so before T* a won claim's
    receipt is already INVALID; this holds under chain time, which never goes back (a test that warps back below T*
    would tell the mutant apart), and Security verified the argument on 2026-11-12 (`mutation/d14s/SURVIVORS.md`);
  - `S4.bond.withdraw_reserved` and `S4.bond.withdraw_cap_zero` (`AttesterBond.sol:297-298`, the withdrawal's cap):
    `pendingOf + reservedOf <= bondOf` holds after every write to the three, so the cap always covers the pending
    amount and is zero only when nothing is pending, which `NoPending` refuses first (`:289`).
* The final run for v20.1 (r18): 702 mutants, 698 killed, 4 survived, each survivor one that no test can kill
  (`RECEIPT-run20.json`, `run20.log`, 359 minutes, followed by the independent run of section 4 in the same booked
  window). It ran in the work tree where v20.1 was built (`v20-design/s4/d` in the design record), whose sources,
  tests, vectors and `foundry.toml` were byte for byte r18's. The catalog is run19's 675 with 663 unchanged, 11 moved
  onto the new text, 1 retired because v20.1 inverts the rule it tested (`V127` dropped r17's requirement that the
  dispute contract hold the slasher role; D13 now refuses that role, and `S4.d13.slasher_check_deleted` tests the
  refusal) and 28 added (11 in `ReceiptDispute.sol`, 10 in `AttesterBond.sol`, 7 in `AnchorSetRegistry.sol`):
  `design-v20/MUTANTS-S4D.md` gives every port, the retirement and every addition, and `FAILING-FIRST-S4D.json` the
  failing-first run of 22 of the new ones (section 1.7). Of the 16 source files, the four of section 1.7 changed since
  run19. Its runner is `run_mutants-run20.py`; `run_mutants-run19.py` is r17's, kept so that `RECEIPT-run19.json` can
  be reproduced. The survivors, at r18's line numbers and the same as run19's, each because the mutated line cannot
  change an outcome:
  - `V27` (`AttesterBond.sol:321`), the clamp of the pending amount after a slash: `slash` takes only free stake
    (`slashableOf`, `:154`), so what is left always covers the pending amount;
  - `S4.rd.consent_len64` (`ReceiptDispute.sol:308`), the consent's length guard: the payload is decoded as a whole
    `TraceReport` first (`:290`), so no payload shorter than 65 bytes reaches it;
  - `S4.bond.withdraw_reserved` and `S4.bond.withdraw_cap_zero` (`AttesterBond.sol:297-298`, the withdrawal's cap):
    `pendingOf + reservedOf <= bondOf` holds after every write to the three, so the cap always covers the pending
    amount and is zero only when nothing is pending, which `NoPending` refuses first (`:289`).
* The final run for v20's money rules (r17): 675 mutants, 671 killed, 4 survived, each survivor one that no test can
  kill (`RECEIPT-run19.json`, `run19.log`, 294 minutes, followed by the independent run of section 4 in the same
  booked window). It ran in the work tree where the money rules were built (`v20-design/s4/c` in the design record),
  whose `contracts/src` was byte for byte r17's and whose tests were r17's except
  `test/Qvm2Small.t.sol` (section 1.5), which that tree did not have; a smaller suite can only kill fewer mutants. The
  catalog is run18's 575 with 525 unchanged, 31 moved onto the new text, 19 retired with the behaviour they changed
  and 119 added (78 in `ReceiptDispute.sol`, 21 in `AttesterBond.sol`, 20 in `InferenceHub.sol`):
  `design-v20/MUTANTS-S4B.md` and `MUTANTS-S4C.md` give every port, retirement and addition, and
  `S4B-FULL-RUN-SURVIVORS.md` those added after the first build's own full run. Of the 16 source files, the four of
  section 1.6 changed since run18. Its runner is `run_mutants-run19.py`; `run_mutants-run18.py` is r16's, kept so
  that `RECEIPT-run18.json` can be reproduced. The survivors, at r17's line numbers, each because the mutated line
  cannot change an outcome:
  - `V27` (`AttesterBond.sol:293`; killed in run18, before the free-stake slash), the clamp of the pending amount
    after a slash: `slash` takes only free stake, so what is left always covers the pending amount;
  - `S4.rd.consent_len64` (`ReceiptDispute.sol:306`), the consent's length guard: the payload is decoded as a whole
    `TraceReport` first (`:288`), so no payload shorter than 65 bytes reaches it;
  - `S4.bond.withdraw_reserved` and `S4.bond.withdraw_cap_zero` (`AttesterBond.sol:269-270`, the withdrawal's cap):
    `pendingOf + reservedOf <= bondOf` holds after every write to the three, so the cap always covers the pending
    amount and is zero only when nothing is pending, which `NoPending` refuses first (`:261`).
  `design-v20/S4B-FULL-RUN-SURVIVORS.md` gives each argument, at the first build's line numbers.
* The final run for v20 (r16): 575 mutants, 575 killed (`RECEIPT-run18.json`, `run18.log`, 187
  minutes, followed by the three runs below in the same booked window): run17's 575, unchanged, on the r16 tree. Of
  the 16 source files, `QvmTraceSpec.sol` and `Qvm2TraceSpec.sol` changed since run17, in their header comments
  only (section 9). v20's six tests (section 1.5) run in the suite each mutant must fail.
* The final run for v19 (r12): 575 mutants, 575 killed (`RECEIPT-run17.json`, `run17.log`, 186
  minutes, alongside the independent run below): run16's 482 and the 93 `Q2.` mutants of `Qvm2TraceSpec.sol`,
  the same edits its design probe made (`v19-design/qvm2sol-mutation/`, section 1.4), now run against every test of
  the release. They cover decoding (19), execution (29), `ADDRQ` (14), the
  transitions (10), well-formed states and their proofs (8), the fixed-point helpers
  (4), the interface: initial root, output and state cap (4), the Merkle memory (3)
  and the lanes (2). Of the 16 source files, `Qvm2TraceSpec.sol` is new and `ReceiptDispute.sol`
  changed since run16, in one comment (section 6). A first start of run17 was stopped by the author after
  15 mutants, all killed (`run17-stopped.log`), to add the three fuzz tests of section 1.4; run17 was started
  again after them.
* The final run for v18.1 (r9): 482 mutants, 482 killed (`RECEIPT-run16.json`, `run16.log`, 142
  minutes): run14's 457, with V20, V77 and V78 re-anchored to the new code, and
  V130 to V154 for v18.1. They cover the defender's share (V130 to V138: its recipient, amount,
  self-challenge rule, burn, rate, an unset rate, the constructor's bound twice, and its event), the settlement's lock
  (V139 to V142: missing, ending at settlement, a second short, placed on the requester) and the bond contract's lock
  (V143 to V151: slashability and withdrawal, each with its boundary, a lock moving earlier, an equal time announced
  again, anyone locking, the event, the storage), and the three gaps its review found in the tests (V152: a fixed
  half instead of the rate; V153: the winning seat credited the share as well; V154: a lock of a fixed two hours; section
  6). Of the 15 source files, `AttesterBond.sol`, `ReceiptDispute.sol` and
  `IReceiptDisputes.sol` (one comment) changed since run14. Two subset runs on the working tree came first:
  `r9-new-subset.log` ran the share's 11 (V77, V78, V130 to V138) on the tree that still had the dropped hold design,
  killed all 11 and was stopped by the author before that design's own mutants when the design was dropped (section 9);
  `r9-new-subset2.log` ran the lock's 13 (V139 to V151) and the three re-anchored ones, and killed all 16. A full run
  on the tests as they were before the review (`run15-stopped.log`) killed all 307 mutants it reached and was stopped
  by the author when the review's test changes superseded it; run16 was started after them.
* The final run for v18 (r8): 457 mutants, 457 killed (`RECEIPT-run14.json`, `run14.log`): the same
  457 mutants as run13, against the r8 tests (section 1.3: the second QVM review round's assertions). Of the 15 source
  files only `QvmTraceSpec.sol` changed since run13, in one comment (the specification revision it names).
* The run for v18's r7 build: 457 mutants, 457 killed (`RECEIPT-run13.json`, `run13.log`): run12's 405
  and Q01 to Q52 for `QvmTraceSpec.sol`: its fixed-point arithmetic (Q01 to Q07), `DOT` (Q08 to Q14), `REQUANT` (Q15 to
  Q21), decoding (Q22 to Q34), the state rules, proofs and hashing (Q35 to Q46; Q40 is revision 1's INIT defect), the
  output (Q47, Q48), the initial root (Q49), the state cap (Q50) and the write (Q51, Q52). The receipt's `src_sha256`
  includes `QvmTraceSpec.sol`. In the v18 working tree the 52 had been run twice against the QVM suites alone
  (`mutation/v18-work/qvm-dev-mut-1.log`, 2 November 23:54Z, and `qvm-dev-mut-2.log`, 3 November 00:50Z; no
  receipt): 52 killed both times.
* The final run for v17 (r6): 405 mutants, 405 killed (`RECEIPT-run12.json`, `run12.log`): run11's
  401 and the four the third v17 review asked for, all killed: D100 to D102 (the state leaf ABI-encoded, without its
  index, or with an eight-byte index) and V129 (the claim id with the request and the challenger's root swapped).
* run11 (401 mutants, 401 killed; `RECEIPT-run11.json`, `run11.log`) measured the build of snapshot r5: the 297
  of v16 r4.4 (below), 98 for v17's integration (V01 to V128, with gaps: the hub's tier-3 checks and taint, holds, the game's
  `opener`, and every refusing check, money path and event of `ReceiptDispute`) and 6 for v17's byte formats (C18 to C23).
  The receipt records the sha256 of every source file it mutated (section 8) and, separately, of the toy runtime
  (`fixture_sha256`).
* v17 was probed as it was built, in a working tree whose logs are kept in `mutation/v17-work/`. The first subset run of
  the new mutants (`v17-only-run1.log`) reported 76 of 84 as `DID_NOT_COMPILE`, so it tested nothing for them. The next
  (`v17-only-run2.log`, 90 mutants) killed 89; V93 (a challenger's bond that arrives short) survived, and from the next
  full run on it is killed by `test_a_challenge_whose_bond_arrives_short_is_refused`. Three full runs were stopped before
  they finished (57, 116 and 29 mutants reported, all killed; no receipt). The first complete run (`v17-full-run4.log`, 385
  mutants, all killed) measured the build the first v17 review then read, and that review found a MED and five LOW defects
  the probe had not. The fixes retired V55 and V56, re-anchored nine patterns and added V117 to V127
  (`v17-only-run5.log` and `v17-only-run6.log`: 11 and 30 killed). The full run on the fixed build (`v17-full-run5.log`,
  394 mutants) killed all 394 (its receipt is kept as `v17-work/RECEIPT-r45.json`).
* After the second v17 review the author ran mutants of the new byte formats against that build: five of seven survived
  (`v17-format-before-vectors.log`: C18 to C22, every change to the trace leaf; C23 and V128, the claim id, were killed by
  `T3.t.sol`). The tests built every leaf with the contract's own library function, so nothing compared the format with a
  second implementation. After the vector test of section 3 was added, all seven were killed
  (`v17-format-after-vectors.log`).
* The v16 r4.4 final run (297 mutants, 297 killed, `run9.log`) covered the 193 v16 mutants, 99 for the dispute game (D01 to
  D99), 4 for its toy runtime (TV1 to TV4) and 1 more for the Merkle library (M03).
* The r4.1 run (`run8.log`, 262 mutants, all killed) passed while the third review named lines that no test would miss. The
  19 mutants written for the test-adequacy slice's list (D70 to D84, TV1 to TV4) were first run against the r4.1 sources and
  tests as reviewed: 17 survived (`review-t3/r41-sliceB-mutants-on-r41-tests.log`; only TV2 and TV3 were killed). After the
  tests were strengthened all 19 were killed (`r41b-subset.log`). D85 to D90 pin r4.2's reading of a token's answer, D64, D65,
  D72 and D73 were re-anchored on that changed line, and M03 pins the Merkle library's refusal of a zero root. TV mutants edit
  `test/ToyVM.sol`, the runtime the tests dispute.
* D91 to D98 were added for the fourth review (r4.3): the decision event's winner and verdicts, a longer token answer in
  each direction, and the state-size cap (the check, its boundary, the zero cap, the stored value). They were run on their own
  first (`r43-subset.log`, all 8 killed) and then in the final run. D99 was added for the fifth review (r4.4): a deposit
  that reads no balance before the transfer, so that a token address without code is called; it was run on its own first
  (`r44-subset.log`).
* The r4 run (`run7.log`, 253 mutants, all killed) passed while the second review found that five lines could be deleted or
  changed without failing a test. Mutants D61 to D65 were written for them first and four survived against the r4 tests
  (`d61-65-before-fix.log`: D61, a mid-game forfeit that does not finish the claim and so pays again from other claims' bonds;
  D63, the deadline second of `decide`; D64 and D65, a token's own failure report). The tests were strengthened and all
  fourteen changed or new D mutants were killed (`d57-69-after-fix.log`). D66 to D69 remove the new state events, and D57 and
  D58 were re-anchored on the line before them because the event they followed was removed.
* The 60 D mutants replace the 15 written for r3, because the code those targeted was rewritten. D05 is the successor of the r3
  equal-root check (now `SameOutput`) and D13 of the r3 stage-1 double-payment mutant. Each review finding has at least one
  mutant: D16 (F5), D17 (F3), D18 and D19 (F4), D27 and D28 (F2), D29 and D32 (Q6), D30 and D31 (F1, writes before token calls).
* The first `--only` run of D01 to D60 killed 58. D36 (a challenger's reveal accepted after its deadline) and D59 (`answer` not
  starting the respondent's clock) survived, because no test moved the clock to exactly one second past a deadline that the
  previous move had set. Both deadline tests were strengthened to assert the refreshed clock, and a rerun of the eight deadline
  mutants killed all eight.
* r3's run (208 mutants, 208 killed) passed while the game it covered had two HOLD defects. Its mutants removed single checks
  from that design; neither they nor the tests modelled a party revealing an unproven digest. r4's MED lived in the test runtime,
  which the probe did not then mutate (it does since r4.2), and r4.1's run passed with the 17 test gaps above. That is the limit
  stated below, observed three times.
* History, so the number is not read as "it was always clean": the first v15 run had 149 mutants and **9 survivors**
  (H02, H13, H20, H44, H77, R23, R24, L05, L11); each was closed with a new test. Seventeen byte-format mutants (C01 to C17)
  were then added; C08 survived once and was killed after a test vector changed. The v15 final run was 167 mutants, all killed.
* The v16 run of 187 mutants found **2 survivors** (B03: a non-deployer could freeze the slasher set; S04: slashing ran with
  no bond contract) and **4 patterns that no longer matched** after `_authenticate` and `_store` changed signature (H52, H53,
  H69, R18) and 2 more after the review fixes (R33, S03). All eight were repaired or closed with a test, six new mutants (F01
  to F06) were added for the review fixes, and the final run is the number above.
* What this shows: the tests notice these edits. What it does not show: that the edit list is complete, or that there are
  no defects of a kind that no mutant models.

* The release's runs: `mutation/RECEIPT.json` (790 mutants, 785 killed, 5 survived — r21's five, argued above, on
  the same rows), `mutation/RECEIPT-indep.json` (884 mutants, section 4), and v22's own 94 rows, which ran apart on
  the release tree (`mutation/RECEIPT-own.json`, one complete part, 2026-11-22): 93 killed and one survivor.
  - `D14.WR.invalid_unchecked` (`WatcherRegistry.sol:713`), the seat payout's INVALID clause, which v22 moved out of
    `ReceiptDispute.settle` into `claimSeat`: the mutant pays a seat when the receipt's status is not INVALID. A claim
    marked `won` need not leave its book INVALID: `settle` ends a LIVE book past T* as INDETERMINATE first
    (`ReceiptDispute.sol:607`) and `_won` sets INVALID only from LIVE (`:659-662`; `ch.won` at `:616`), so a claim
    that wins by a late settle leaves the book INDETERMINATE, where the released clause refuses `claimSeat`
    (`SeatNotPayable`, rule T3-18) and the mutant admits it. No test builds that state — a warp past T*, a settle,
    then a `claimSeat` — so this is a missed test rather than an equivalent change, and the independent suite leaves
    the same row alive (section 4).

## 3. Python reference and test vectors

v16 changed no byte format, so its `vectors/vectors.json` was byte-identical to v15's. v17 adds two domain tags
(`cif17/leaf/trace`, `cif17/t3-claim`), the trace leaf and the claim id. The reference (`ref/cif15.py`: `trace_leaf`,
`t3_claim_id`) and the vectors now carry them. `test_trace_leaf_and_t3_claim_id` compares them with `CifTypes.traceLeaf` and
with the claim-id formula; `T3.t.sol` compares the contract's `claimIdOf` with the same formula over the literal tag. Every
earlier value in the file is unchanged; only keys were added. The vector's `steps` (3,000,000,019) is above 2^31, so a field
swap, a narrower width or a packed encoding changes the digest. After the third v17 review `enc_word` checks a value's
range before encoding it (the check had been dead: `int.to_bytes` raised `OverflowError` first) and refuses negative values;
no vector changed. The same review found that nothing compared the leaf of each trace state
(`keccak256(uint32 index ‖ state)`) with a second implementation: the reference now has `trace_state_leaf`, the vectors
`leaves.traceState`, and `test_trace_state_leaf` compares the two with the game's leaf.

```sh
cd ref && python3 gen_vectors.py --check      # "vectors.json matches the generator output"
cd ../contracts && forge test --offline --match-path test/Vectors.t.sol     # 11 passed
```

The Python probe of `cif15.py` (`mutation/run_ref_mutants.py`, `REF-RECEIPT.json`, `ref-run6.log`) has 28 mutants:
23 killed by the Solidity differential, 2 by the Python self-checks, and 3 documented survivors
(P10, P19, P20, conventions the contracts cannot see). P21 to P25 are v17's: the trace leaf's field order, its final-state
field, its steps word, the claim id's hub and the tag text. P26 to P28 are the state leaf's, from the third and fourth
v17 reviews: its index as an ABI word and its state padded to whole words (`ref-run5.log`, both killed by the Solidity differential),
and its index little-endian (P28, added after the fourth review; killed by the Solidity differential in `ref-run6.log`).

v18's second implementation, `qvm/qvm.py`, is compared with `QvmTraceSpec.sol` through `vectors/qvm-vectors.json`
(section 1.3). Its probe (`mutation/run_qvm_ref_mutants.py`, `QVM-REF-RECEIPT.json`, `qvm-ref-run7.log`) has 30 mutants,
R01 to R30, each a plausible misreading of the specification. For each, the runner regenerates the vectors (the
generator asserts the hand-derived rows), runs the reference's unit tests and, when vectors were written, the Solidity
comparison: **30 of 30 killed** in the r22 run (QVM run 7, `QVM-REF-RECEIPT-run7.json`); 4 of the kills include the
Solidity comparison (2 by it alone), and 26 are by the Python checks alone. Of the six files it hashes, v22 changed only
`QvmTraceSpec.sol`, which gains `stepsPerUnit()` (M1) and `isFinal()` (M2); `verifyStep`, which the comparison runs, is
as it was. The r16 run (v20; `QVM-REF-RECEIPT-run6.json`, `qvm-ref-run6.log`; none of r17, r18 and r19 changed any of
the six files) gave 30 of 30, 4 including the Solidity comparison and 2 by it alone. Three of the six files changed
between the r12 run and the r16 run:
the vectors (only the specification's sha256 in them, for revision 5), `QvmVectors.t.sol` (that sha256 and the
revision named in a comment) and `QvmTraceSpec.sol` (its header comment; section 9). The r12 run
(`QVM-REF-RECEIPT-run5.json`, `qvm-ref-run5.log`) gave 30 of 30, 4 including the Solidity comparison, 2 by
it alone, and none of the six files had changed since the r9 run (`QVM-REF-RECEIPT-run4.json`, `qvm-ref-run4.log`:
the same counts). In r9 two of them had changed since the r8 run:
`QvmVectors.t.sol` (round 3's test suggestions) and `qvm/test_qvm.py` (two tests from round 3's second family). A first
r9 run after the first change only gave 30 of 30 with 4 including the Solidity comparison and 2 by it
alone (`QVM-REF-RECEIPT-run3.json`, `qvm-ref-run3.log`); the r8 run gave the same counts
(`QVM-REF-RECEIPT-run2.json`, `qvm-ref-run2.log`; the r7 run, `QVM-REF-RECEIPT-run1.json` and `qvm-ref-run1.log`:
30 of 30, 4 including the Solidity comparison, 2 by it alone). A first attempt at the r8 run was cut after 22 mutants
by a restart of the host's agent server; it wrote no receipt, and its log is kept as `qvm-ref-run2-cut-by-restart.log`.
The r8 run was started again from the beginning, after the last r8 change to `qvm/qvm_mlp.py`; the r9 run was started after r9's change to it (section 6). The receipt records the sha256 of `qvm.py`, the generator, the unit tests, the
vectors, `QvmVectors.t.sol` and `QvmTraceSpec.sol`. The first development run (`mutation/v18-work/qvm-ref-dev-mut-1.log`)
killed 26: R17 (`REQUANT`'s top reserved bytes ignored), R22 (no zero point), R25 (`HALT` accepted in a RUNNING state)
and R27 (the program counter not wrapping) survived, each because no vector exercised it. Vectors were added for each
(three whole `REQUANT` instructions with hand-derived results, decoding negatives with byte 31 set for all four opcodes,
a RUNNING state at a `HALT`, and a true successor across the wrap), and a rerun killed all four
(`qvm-ref-dev-mut-2.log`; `v18-work/QVM-REF-MUTATION.md`).

```sh
cd mutation && python3 run_qvm_ref_mutants.py    # about 21 minutes for qvm-ref-run7 by its log's timers; writes QVM-REF-RECEIPT.json only on a complete run
```

v19's reference, `qvm2/qvm2.py`, is compared with `Qvm2TraceSpec.sol` through `vectors/qvm2-vectors.json` (section 1.4).
Its probe (`mutation/run_qvm2_ref_mutants.py`, `QVM2-REF-RECEIPT.json`, `qvm2-ref-run2.log`) has 45 mutants, Q01 to
Q45, each a plausible misreading of `qvm2/QVM-SPEC.md`. For each, the runner runs the reference's fast unit tests, then
the vector generator's own assertions and a byte comparison with the live vectors, then the trace tests, each stage only
when the one before passed: **45 of 45 killed** in the r16 run (v20; none of r17 to r22 changed any of the files it hashes), 40 by the fast tests and
5 by the vectors. The receipt records the sha256 of `qvm2.py`, its tests, the generator, both vector files, the specification and
the runner, and each matches the release. Since the r12 run (`QVM2-REF-RECEIPT-run1.json`, `qvm2-ref-run1.log`: 45 of
45, 40 by the fast tests and 5 by the vectors) the specification is revision 7, which changed wording only, and both
vector files changed in the specification's sha256 alone. In the design tree the same probe ran five times as the specification and
the vectors changed (`v19-design/qvm2/mutation/`, runs 1 to 5; run 5 on revision 6, 45 of 45); the r12 run
followed the v19 merge, which changed the files it hashes only in file paths and names (in code and comments) and in
one sentence of the runner's docstring, on the revision its mutants were written against; the vectors and the
specification are byte for byte the design tree's.

```sh
cd mutation && python3 run_qvm2_ref_mutants.py   # about 3 minutes by the runner's own timers; writes QVM2-REF-RECEIPT.json only on a complete run
```

## 4. The independent suite

`contracts/test-indep/Indep.t.sol` was written from `SPEC-RULES.md` by a model told not to read the contracts (not verified).
It imports `test/Base.sol`, so it shares the fixture. It does not exercise the bond at all, because the rules it was written
from were the v15 rule list. To keep it compiling it needed the new constructor argument (`AttesterBond(address(0))`, 17 call
sites), and two of its tests pinned behaviour that the v16 review proved wrong (a repeat equivocation report reverting, and a
frozen registry refusing evidence). **The author edited those two tests** to the new rule text (HUB-E1, REG-10a); that makes
those two assertions no longer independent, and it is disclosed here rather than hidden. Result: 45 tests, 45 pass.

v22 adds 25 files to `contracts/test-indep/`, with 300 tests: each was written for one slice of v22's rules by a model
given that slice's rule text, the contracts' interfaces and the test fixtures, and told not to read the contracts
(`design-v22/INDEP-SUITE.md` names each file's slice, author and sha256). The lead read each model's tool calls, and
none opened a contract source. Outside its packet, the author of `IndepGameRE_R56b.t.sol` read the names of the files in
`staging/` (`ls`); of `IndepGameRE_R89.t.sol` read the names and sizes of the files in `contracts/src/` (the read tool
on the directory; no file opened); of `IndepHUB_HUB2.t.sol` read the names of the files in `v22/indep6/` and its
`staging/` (`ls`); of `IndepHUB_HUB5.t.sol` read the names of the files in `staging/` (a directory read); of
`IndepT3_T3C.t.sol` read the lead's note on the first run of the WR-2 file (`RESULTS-IS6.md` as of 20:32Z, which quotes
one contract revert from a rule outside T3-C, `DrawExpired(366)`), and the T3-A author's reply listing its tests; of
`IndepT3_T3E.t.sol` read the lead's reply on AttesterBond's deposit API (interface facts) and the names of the files in
`staging/` (`ls`); of `IndepWR_WR2.t.sol` read the names of the files in `contracts/src/` (`ls`), `foundry.toml`, and
forge-std's `Vm.sol` and `StdAssertions.sol` (cheatcode and assertion signatures); of `IndepWR_WR3.t.sol` read the names
of the files in `staging/` (`ls`); of `IndepWR_WR4.t.sol` read the names of the files in `v22/indep6/` and its
`staging/` (`ls`); of `IndepWR_WR5.t.sol` read the names of the files in `staging/` (`ls`). **22 of them were edited in
v22 after they were written** (two more since, in r67; see below), and it is disclosed here rather than hidden: `IndepGameRE_M2.t.sol`, by the lead after the
game's second run: the challenger is the test contract, which opens the claim (fix B); `claimOf` of an unwritten claim
is read as stage 0 instead of an `UnknownClaim` revert no rule states (fix C); `IndepGameRE_R1.t.sol`, by the lead after
the game's second run: selector-only checks (`expectPartialRevert`) for eight errors that carry arguments (fix A); the
zero-address refusal expects any revert, since RE-1 names no error for it; `claimOf` of an unwritten claim is read as
stage 0 instead of an `UnknownClaim` revert no rule states (fix C); `IndepGameRE_R1011.t.sol`, by the lead after the
game's second run: a selector-only check for `DeadlinePassed`, as the author's note intends (fix A);
`IndepGameRE_R2b.t.sol`, by the lead after writing, from the second compile fix list (`FIX2-R2b.json`, `7bf0e40f`):
`_open`'s call to `open` moves unchanged into a helper, `_openCall`, because written inline solc 0.8.26 (optimizer, no
via-IR) stopped with Stack too deep (IS9 of 2026-11-17 23:27Z); same callee, arguments, order and caller; no expectation
or compiler setting changed; then, from the IS9 fix list (`FIX3.json`, `a3d7e7d5`): two refusal checks match
`StartMismatch` and `OutputMismatch` by selector (`vm.expectPartialRevert`), since RE-2 names the errors but not their
arguments; `IndepGameRE_R3.t.sol`, by the lead after the game's second run: the challenger is the test contract, which
opens the claim (fix B; RE-1: the caller of `open` is the challenger); after its third: the challenger's reveal on a
converged interval expects any revert instead of `Converged` (fix F; RE-3 names `Converged` only for the respondent and
no error for the challenger), and a halving check that read the previous round's interval is removed (fix E);
`IndepGameRE_R4.t.sol`, by the lead after the game's second run: a selector-only check for `StateMismatch`, as the
author's note intends (fix A); `IndepGameRE_R56b.t.sol`, by the lead after writing, from the IS9 fix list (`FIX3.json`,
`a3d7e7d5`): three refusal checks match `DeadlineNotPassed` by selector (`vm.expectPartialRevert`), since the rule names
the error but not its arguments; `IndepGameRE_R89.t.sol`, by the lead after the game's second run: selector-only checks
for `TransferFailed`, as the author's note intends (fix A); `IndepHUB_HUB1.t.sol`, by the lead after writing, from the
IS9 fix list (`FIX3.json`, `a3d7e7d5`): the tier-3 request in `test_HUB_R2_tierThreeKTwoRevertsKOneAccepted` takes the
runtime class and challenge window T3-2 requires, so only R2's k clause differs; the assertion that a zero callback is
stored as zero is removed, since HUB-R5 states no stored value; `IndepHUB_HUB3.t.sol`, by the lead after writing, from
the IS9 fix list (`FIX3.json`, `a3d7e7d5`): one `_assertRefused` check after a second request is removed: it expected
the hub to hold one escrow, but the hub holds both requests' escrows (the test's own bookkeeping);
`IndepHUB_HUB4.t.sol`, by the lead after writing, from the first compile fix list (`FIX1-HUB4.json`, `4fe1690e`): the
import line also names `RecordingConsumer`, the fixture contract the shared helper `test/Base.sol` declares, which the
file used without importing it, so the assembled suite did not compile (the independent run of 2026-11-17 20:45Z, solc
error 7920); no expectation changed; then, from the IS9 fix list (`FIX3.json`, `a3d7e7d5`): the success-side gas budget
in `test_HUB_D2_gasFloorBoundary` becomes `need + 5_000_000`, the comfortably-above budget its comment states; the check
that `finalize` refuses at exactly `settledAt + finalityWindow` is removed, since HUB-D3 leaves that second unstated
(gap G8); `IndepHUB_HUB5.t.sol`, by the lead after writing, from the IS9 fix list (`FIX3.json`, `a3d7e7d5`): three
refusal checks match `PendingExists` and `BadBurn` by selector (`vm.expectPartialRevert`);
`test_HUB_X4_withdrawCappedByReserved` warps to `readyAt` before it withdraws, as the rule requires;
`IndepT3_T3A.t.sol`, by the lead after writing, from the IS8 fix list (`IS8-FIX8.draft.json`, `127a2326`): `_leafHash`
takes the trace-leaf hash the v22 rules preamble states, with its literal domain tag (G5), and four settle calls put
that leaf in the evidence, so that each input breaks only the rule its test names, since no rule orders two refusals
(G6); then, from the IS9 fix list (`FIX3.json`, `a3d7e7d5`): getters and payload helpers that sat inside the target
call's arguments, and so took the pending `vm.expectRevert`, are evaluated first (`_settle` split into the receipt and
`_settleBundle`, and two imports); refusal checks of `BadParams`, `NotWired`, `BadRequest` and `BadReceipt` match by
selector (`vm.expectPartialRevert`), since the rules state no reason string or argument; then, from the IS10c fix list
(`FIX4.json`, `6c6b27a1`): the F4-02 removal: `test_T3_3_settle_zeroTraceRootRefusedOnEagerProfile` is removed, since
RULES-T3 198-201 make checkTrace inert when `deferredSpecId == 0` (this deployment), so the refusal its premise expects
cannot occur; the deferred-profile case is not testable here (coverage gap G11); `IndepT3_T3B.t.sol`, by the lead before
its first run: three fixture imports `./X.sol` became `../test/X.sol`, where the fixtures are; then, from the IS8 fix
list (`IS8-FIX8.draft.json`, `127a2326`): the leaf hash takes the trace-leaf hash the v22 rules preamble states, with
its literal domain tag (G5); then, from the IS9 fix list (`FIX3.json`, `a3d7e7d5`): refusal checks of errors with
arguments match by selector (`vm.expectPartialRevert`); a reveal before the answer, for which the rules name no error,
expects any revert; two assertions that contradict RE-3's narrowing (different states set `hi = mid`) are removed; one
settle test makes the respondent's turn-0 reveal RE-3 requires, and another plays a second bisection round so the game
converges, as each test's own premise states; `IndepT3_T3C.t.sol`, by the lead after writing, from the IS8 fix list
(`IS8-FIX8.draft.json`, `127a2326`): the leaf hash and the receipt digest take the formulas the v22 rules preamble
states, with their literal domain tags (G5); then, from the IS9 fix list (`FIX3.json`, `a3d7e7d5`):
`test_T3_12_creditFee_zeroEscrowAcceptsAndOverwrites` is removed: HUB-R3 requires `unitPrice > 0`, so its zero-escrow
receipt cannot exist (a coverage gap); `IndepT3_T3D.t.sol`, by the lead after writing, from the IS8 fix list
(`IS8-FIX8.draft.json`, `127a2326`): the receipt's leaf hash takes the trace-leaf hash the v22 rules preamble states,
with its literal domain tag (G5); `IndepT3_T3E.t.sol`, by the lead after writing, from the IS9 fix list (`FIX3.json`,
`a3d7e7d5`): the prefix opening and the getters that sat inside the target call's arguments, and so took the pending
expectation, are built first (`_openPrefix` split into `_prefixOpening` and the call); `NotFinal` checks match by
selector; `test_T3_21_honestReceiptBeatsPrefixClaim` makes the respondent's turn-0 reveal RE-3 requires; one check of
the padded respondent's charge is removed, since the rules leave the base of I open (gap G10); `IndepWR_WR1.t.sol`, by
the lead after writing, from the IS9 fix list (`FIX3.json`, `a3d7e7d5`): `test_T3_16_checkpointAtDepositBlock` is
removed (its first deposit is below the file's own minimum, so it refuses `BondBelowMinimum`); the BondCap refusal check
is removed, since it rests on a false bound in the API notes (finding F-IS9-1); one `PendingExists` check matches by
selector; `IndepWR_WR2.t.sol`, by the lead after its first run: `DrawExpired` is checked with its argument, the window's
last block `DRAW + 256` (the rule's window and the API's `lastBlock`), instead of the bare selector, which cannot match
an error that carries one; then, from the IS8 fix list (`IS8-FIX8.draft.json`, `127a2326`): the late draw, whose input
also has no beacon block hash, accepts either refusal the rules state for it, `DrawExpired(lastBlock)` or
`NoBeacon(drawBlock)`, since no rule orders the two (G6); `IndepWR_WR3.t.sol`, by the lead after writing, from the IS8
fix list (`IS8-FIX8.draft.json`, `127a2326`): a comment only, saying that no rule names the event `Committed`, so the
`expectEmit` under it tests the reference deployment, not conformance; no code changed; then, from the IS9 fix list
(`FIX3.json`, `a3d7e7d5`): `_openDrawn` reads the request id before `vm.prank`, which the getter had taken; six tests
and the misbehaved half of a seventh, which pay a seat through the commitment, are removed, since the rules leave open
whether `seat` in its preimage is the index or the address (gap G7); `IndepWR_WR4.t.sol`, by the lead after writing,
from the IS9 fix list (`FIX3.json`, `a3d7e7d5`): the check that `draw` on a watch whose VRF request was skipped refuses
`NoBeacon` is removed, since no rule says which refusal applies (gap G9); one `NoBeacon` check matches by selector; the
fresh registry in `test_T3_25_arbClock_keysCheckpointsToArbBlock` is approved for its two watchers, as setUp approves
the main one; `IndepWR_WR5.t.sol`, by the lead after writing, from the IS9 fix list (`FIX3.json`, `a3d7e7d5`): T* and
the VRF T* move after their commit deadlines (1_030_000 and 1_003_000), since RULES-WR 425 requires `commitDeadline <
tStar`; `test_T3_26_openNotBoundByCutoff` opens at T_c + 100; `test_T3_26_completeFalseOnZeroWeightDraw` rolls to the
snapshot block its comment names, the request block in VRF mode. Result: 345 tests in 26 files, all passing (the clean
suite of the independent run below).

That list and that result are v22's. r67 (the payee list) edited eight of the 25 files and `Indep.t.sol`, and added
`IndepCodes.sol`, so since r67 24 of the 25 files have been edited after they were written: the 22 above, and
`IndepHUB_HUB2.t.sol` and `IndepT3_T3F.t.sol`, whose only edits are r67's. `design-v22/INDEP-SUITE.md` records each
edit with its diff in its fourth edition, and r69 corrects one comment in `IndepT3_T3D.t.sol`. Every one of r67's edits
is the lead's. They follow r67's interface (a `payees` field that every report the authors' tests build carries empty),
its error codes (SPEC.md's table, Section 4.4), and r40's two rules, which made five tests fail on the contracts from
r40 until r67 edited them: four only in which members sign their receipts, and one,
`test_HUB_S8_tier2_fplus_one_floor_beyond_k`, in what it expects, which was taken from the code because HUB-S8 did not
state the tier-2 floor until r69. r67 also added four tests that the lead wrote with the code in hand, which are neither
blind nor independent. Against this tree's contracts the independent suite passes 349 of 349 tests in 31 suites: the
300 blind tests, r21's 45 as edited, and the lead's four.

Its mutation run on the r22 sources (v22), with v22's files: **462 of 884 mutants killed, 422 survived** (the series'
790 rows, then v22's own 94, as one rows file, `ROWS-v22indep.py`; `RECEIPT-indep.json`, merged from 2 part receipts in
`v22-parts/`, run by `run_v22_series_r4.py --indep` (band script `run-v22-series-r4b.sh`, `run-v22-series-r4.sh` plus
`-p MemorySwapMax=0` on the scope), 281 minutes, in the work tree of section 2, whose `test-indep` is this release's):
94 of run20's 94 kills on unchanged rows, and 307 more of the series' (125 in `ReceiptDispute.sol`, 77 in
`DisputeBisection.sol`, 43 in `AttesterBond.sol`, 37 in `InferenceHub.sol`, 19 in `WatcherRegistry.sol`, 6 in
`CifTypes.sol`); of v22's own 94, 61. With every expectation of an error the rules do not name relaxed to any revert,
and every expectation of an event they do not name removed, each relaxed statement still evaluating its arguments
(`design-v22/test-indep-conf/`, written by `relax_unnamed.py`: 65 error expectations in 8 files, 8 event expectations in
5), 456 of the 462 kills stand: 396 because a test the relaxation leaves unchanged fails (`conf_subset.py`,
`CONF-SUBSET.json`), and 60 of 66 on a rerun against the relaxed suite (`RECEIPT-conf.json`, 24 minutes).
`design-v22/INDEP-SURVIVORS.md` gives each survivor one of four classes: 51 spec gap (a gap in the rules), 185 missed
test (a rule a slice covers but no test checks), 16 equivalent (an equivalent mutant) and 170 outside the slices (code
under rules no slice covers). On the r19 sources (v21) it killed 94 of 789 (`RECEIPT-indep-run20.json`, merged from 1
part receipt in `v21-parts/`, 87 minutes): 92 of run19's 92 kills; and 2 more: `D15a.never_taint` (no report taints a settled request, even with a common signer),
`D15a.settled_refused` (evidence against a settled request is refused). On the r18 sources (v20.1) it killed 92 of 702
(`RECEIPT-indep-run19.json`, `indep-run19.log`, 68 minutes): 92 of run18's 92 kills. On the r17 sources (v20's money
rules) it killed 92 of 675
(`RECEIPT-indep-run18.json`, `indep-run18.log`, 57 minutes): 91 of run17's 91 kills and 1 more,
`S4.hub.distribute_wrong_tier` (tier 3 is paid out at settlement like every other tier). On the r16 (v20) sources it
killed 91 of 575 (`RECEIPT-indep-run17.json`,
`indep-run17.log`, 45 minutes), the same 91 as on the r12 (v19) sources (`RECEIPT-indep-run16.json`,
`indep-run16.log`, 53 minutes). On the r12 sources it killed the same 91 as on the r9 sources (`RECEIPT-indep-run15.json`, `indep-run15.log`,
91 of 482, 45 minutes), and none of the 93 `Q2.` mutants, since it has no QVM test. On the r9 sources it killed
the same 91 as before the review's test changes (`RECEIPT-indep-run14.json`,
`indep-run14.log`, 91 of 479) and on the r8 sources (`RECEIPT-indep-run13.json`, `indep-run13.log`, 91 of 457); none of
v18.1's V130 to V154, since it has no tier-3 test; and the same 91 on the r7 sources (`RECEIPT-indep-run12.json`, `indep-run12.log`)
and as on the r6 sources (`RECEIPT-indep-run11.json`, `indep-run11.log`, 91 of 405), and
none of Q01 to Q52, since it has no QVM test. On the r6 sources it killed the same 91 as on the r5 sources
(`indep-run10.log`, 91 of 401); the four added after the third v17 review (D100 to D102, V129) survive it. It kills the same 91 as on the v17 working build (`v17-work/v17-indep-run5.log`, 91 of 394): none of the game's (D, TV), the bond's (B) or the dispute contract's, none of v17's byte formats (C18 to C23), and three of v17's 99 integration mutants, all in the hub (V01, V13, V126), through its tier and finality tests. v17 changed the fixture it imports (`test/Base.sol`), not the suite itself; the v16 r4.4
run gave 89 of 297.
The other survivors are the rules it does not exercise (HUB-S1,
S2, S6, S7, S9, S11), the treasury guard, the byte formats and the whole bond. Its coverage of the numbered rules is partial;
the main suite is what kills the other mutants. The 2026-11-01 version of this section gave the v16 figure (89 of 193, 104
survived) while its receipt then covered 208 mutants (89 killed, 119 survived); the website now reads both numbers from the receipt.

```sh
cd contracts && FOUNDRY_TEST=test-indep forge test --offline
```

## 5. The claims ledger

`claims/CLAIMS.json` lists 156 claims: 47 from v15, 8 for v16, 13 for the dispute game (C-RE-01 to C-RE-13), 8 for v17
(C-T3-01 to C-T3-08), 6 for v18 (C-QVM-01 to C-QVM-06), 2 for v18.1 (C-T3-09, the defender's share; C-T3-10, the
settlement's lock, since v20 the reservation), 7 for v19 (C-QVM2-01 to C-QVM2-07, QVM v2), 8 added after the v19 release as
OPEN rows (C-T3-11 to C-T3-18: the outside review's gaps V19-O4 to V19-O10 and the author's V19-O11, section 9), 4 for
v20's larger model and checkpoints (C-QVM2-08 to C-QVM2-11), 14 for v20's money rules (C-T3-19 to C-T3-22, and the
OPEN rows C-V20-02 and C-V20-04 to C-V20-12), 2 for v20.1 (C-V20-13 and C-V20-14), 8 for v21 (C-V21-01 to C-V21-08), 12 for v22 (C-V22-01 to C-V22-12), 3 MEASURED from the r23 review (C-R23-01 to C-R23-03), 2 for r68 (C-R68-01 and C-R68-02), 3 for r69 (C-R69-01 to C-R69-03) and 9 for r70 (C-R70-01 to C-R70-09). Each row is ENFORCED (a refusing check in the source plus a test that exercises it), TESTED, DESIGN,
ASSUMED, MEASURED or OPEN (the text that states it). Current counts: ENFORCED 96, TESTED 24, DESIGN 5, ASSUMED 4, OPEN 23, MEASURED 4. v17 moved
C-RE-09 from OPEN to ENFORCED and updated C-V15-32's gas figures; v18 reworded C-RE-06 (still OPEN) because a trace can now
come from QVM, not only the toy runtime; v18.1 rewrote C-T3-08 (still OPEN) to what remains of V16-O1, pointed C-T3-07 at
the bond contract's new lock checks, and updated C-QVM-05's gas figure; v19 reworded C-RE-06 and C-QVM-06 (both still
OPEN) because QVM v2 can run a transformer; after the release (r13) C-V15-29 says that equivocation evidence clears a final
mark, and C-T3-06 that its self-test compares addresses. The 2026-11-01 version of this section said 55; that was
the v16 count before the ten r3 dispute claims were added. The r16 version said 99 claims (TESTED 18): it left out
the three v20 rows, so the ledger then held 102 (ENFORCED 53, TESTED 21, DESIGN 3, ASSUMED 3, OPEN 22). v20's money
rules (r17) made seven of the eight post-v19 rows ENFORCED (C-T3-11 to C-T3-15,
C-T3-17 and C-T3-18; C-T3-16, V19-O9, stays OPEN), rewrote C-T3-06, C-T3-07, C-T3-09 and C-T3-10 to the new money
rules, narrowed C-V16-08 and C-T3-08 (both still OPEN), and reworded C-V16-02, C-V16-04, C-RE-09, C-T3-02 to C-T3-04,
C-QVM-03 and C-QVM2-05. Ten rows still point at the demonstration in `v20-evidence/s4a/` that showed their gap on
the r16 contracts; seven of them are ENFORCED now. v20.1 (r18) made C-V20-09, C-V20-10 and C-V20-12 ENFORCED,
narrowed C-V20-02 (still OPEN), rewrote C-T3-04, C-T3-06 and C-T3-11 and repointed C-T3-22 at the new code, and added
C-V20-13 (the free-stake floor) and C-V20-14 (no slasher role).
v21 (r19) narrowed C-V20-07 and C-V20-08 and reworded C-V20-11 (all still OPEN), repointed C-V16-05 and C-T3-11 at the
hub's rewritten slash and C-V15-39 at the specification's corrected quorum bound, and added C-V21-01 (the evidence
rule), C-V21-02 and C-V21-03 (the overtime reserves and the game's longest duration), C-V21-04 to C-V21-07 (the
watchers' draw, commitment phase, bounty and release) and C-V21-08 (the watchers' equilibrium bound, DESIGN).
v22 (r22) rewrote C-V21-06 and C-V21-07 (the seat's bounty and the watch's release are now the registry's credits) and
C-V21-08 (the bound under the seat pool), amended C-T3-04 (one output claim per receipt, root and challenger, and a
prefix claim per height besides), C-RE-09 (a deferred receipt's root and a prefix claim's steps do not come from the
settled leaf), C-T3-20 (an incomplete watch also ends INDETERMINATE), C-T3-22 (the minimum burn is on a receipt's
liability; a seat's `W`, paid since v21, burns nothing), C-V20-08 and C-V20-11 (both still OPEN) and C-V21-04 (the
draw's late window and the VRF beacon), updated the gas figures of C-QVM-05, C-QVM2-06 and C-QVM2-09 (band s6gas), and
added C-V22-01 to C-V22-12: the money split, the metering bound, the prefix claim, the seat pool, recycled slots and the
slot holder's history, tier 3D, the late beacon, the VRF beacon, completeness and the `C_min` cut-off, the pool's
equilibrium (DESIGN) and the VRF operator (ASSUMED). r67 closed C-V15-43 (V15-O4) by making the provider sub-payment enforceable: a tier-1 or tier-2 receipt may carry a packed payee list bound by `payeesDigest`, tier 3 refuses one, and `_splitPacked` enforces the split (`CIF_REC_PAYEES_SUM`, the 16-payee cap); the row moved from OPEN to ENFORCED. r68 adds C-R68-01 (ENFORCED): equivocation evidence voids or taints a request only when both receipts name an anchor set within the request's bounds, a necessary condition for having settled it, and it slashes the keys that signed both either way; C-V15-18 and C-T3-16 say so, and C-QVM2-07 now names BERT-tiny (width 128) as the largest trained model. r68 also adds C-R68-02 (OPEN, R68-O1) for what it leaves as it was: the registry's own `reportEquivocation` has no such bound, so f+1 keys of any roster that ever authorised an accepted set can freeze the registry for good. r69 bounds that freeze in time and moves C-R68-02 from OPEN to ENFORCED: a retired roster's evidence freezes the registry only within `EVIDENCE_WINDOW` of the hand-over away from it. r69 adds C-R69-02 (ENFORCED: under a nonzero floor the hand-over locks the outgoing roster for the window), C-R69-03 (ENFORCED: the registry, like the hub since r49, slashes each proved offence once) and C-R69-01 (OPEN: four residuals, a genesis roster that never staked, members who asked to unbond before a late hand-over, receipts that settle after the window, and sets that outlive it at a zero floor), and C-V15-23 and C-V20-13 now say so.
r70 adds C-R70-01 to C-R70-09 for the ERC-8004 adapter (ENFORCED: C-R70-01, C-R70-03, C-R70-04 and C-R70-06; TESTED:
C-R70-02 and C-R70-05; DESIGN: C-R70-07; OPEN: C-R70-08; MEASURED: C-R70-09, its mutation probe), moves C-V15-34 from
DESIGN to OPEN (the prototype), and brings C-V15-09, C-V15-18, C-V15-22, C-V15-27, C-V15-30, C-V15-32, C-V15-33,
C-V15-38, C-R23-01 to C-R23-03 and C-R68-01 into line with the code and the specification (section "r70" below).

```sh
python3 claims/check_claims.py       # 156 claims; ALL POINTERS RESOLVE
```

## 6. Reviews (language models, read-only, slice by slice)

Line-numbered copies of the sources were given to read-only reviewers. Each quote in a result was checked against the file by
exact substring before it was used; reviewer line numbers and some claims have been wrong, and two v15 findings were disproved.

**v15 slices** (hub legs, request/settle, money/callback, equivocation/withdraw, registry): no violation of a numbered rule;
the attester bitmap is not cross-checked by design; one registry MED valid (Mode F equivocation after a configuration change,
now V15-O8) and pinned by a test; the rest documented or disproved. One review (`ReviewSpecClaims`) produced no report — it
hit its output limit and its wake failed — and nothing from it is used.

**v16 economic layer** (`AttesterBond` and the slashing wiring): 10 findings, 3 HOLD, 2 MED, 3 LOW, 2 GUESS. Dispositions:

| Finding | Disposition |
| --- | --- |
| HOLD-1: on the hub, the first report of an open request voids it, and `Voided` was terminal, so an equivocator could submit a pair of **disjoint** quorums (proving nobody individually at fault) and thereby foreclose every later report that would have named it twice | **valid, fixed**: evidence stays admissible after the request is consumed; a repeat report slashes again and never re-credits the refund. Mutant F01, `test_a_disjoint_first_report_does_not_foreclose_a_later_slash` |
| HOLD-2: on the registry, `reportEquivocation` reverted once frozen, so the same empty-intersection trick closed enforcement forever | **valid, fixed**: the freeze happens once and never lifts, but evidence stays admissible and still slashes. Mutant F04, `test_a_disjoint_first_report_freeze_does_not_foreclose_a_later_slash` |
| HOLD-3: the beneficiary could be one of the slashed signers, so an equivocator could self-report and receive its own stake back (net cost zero) | **valid, fixed**: a signer is never paid its own stake — that share goes to the burn address. Mutants F03/F05, `test_self_reported_equivocation_burns_the_stake_instead_of_returning_it`, `test_registry_self_report_burns_the_stake` |
| MED-4: a request could be finalized (callback fired) and tainted afterwards, leaving `finalized == true` with `final_ == false` | **valid, fixed**: taint clears `finalized`; no record can say finalized while `final_` is false. Mutant F02, `test_taint_after_finalize_clears_the_finalized_flag` |
| LOW-5: `withdraw`'s clamp would silently keep the difference if the invariant ever broke | **fixed**: checked subtraction (reverts loudly) |
| LOW-6: `unbondingPeriod` was not range-checked, so 0 would make the cooldown instant | **fixed**: the constructor refuses 0. Mutant F06 |
| LOW: the doc said "no owner" while a deployer-named slasher has seizure rights | **fixed in the text**: the contract comment and SPEC 5.3 now state that the slasher set is a trust root and that this is the only window in which the deployer acts |
| GUESS: roster index >= 32 would shift a uint32 bitmap to zero and never slash | **disproved**: `MAX_ROSTER` is 31, so the shift cannot occur |
| GUESS: the void refund recomputes `unitPrice * maxUnits` instead of reading a stored amount | **verified correct**: `request` pulls exactly that product and nothing else, and a voided request was never settled, so the hub still holds exactly it |
| CLEAN, with proofs in the report: no unprivileged write path to a bond; `bondOf >= pendingOf`, solvency and no double-withdraw by construction; reentrancy and ordering on the hub; the intersection cannot slash a one-sided signer (hub by address, registry by index over one roster); the registry's stored bitmap indexes the same roster the evidence is checked against in Mode D | accepted as the result of a read-only slice review, not as proof |

**A second round was not obtained.** Two attempts were made on 2026-11-01 to have a fresh read-only reviewer check the six fixes
and their tests: `deepseek41-source-reviewer` (glm53-exl3-tp2) refused with a role-priority STOP at about 02:00Z, and
`deepseek41-ds4-source-reviewer` (qwen-next-tp2) refused with a liveness-busy QUEUE at about 18:05Z. The gate refuses rather than
queuing work, so no second-round findings are claimed here; the fixes rest on the tests and mutants listed in the table above and
on the author's own reading. The first-round review's HOLD findings were real, which is the reason a second round would have been
worth having.

The reviewer's own limits: it did not read `CifTypes.sol` or `ReportLib.sol` (its two GUESS findings lived there; both are
disproved or verified above by the author), and it ran nothing.

**T3 dispute game, first version (r3).** One read-only review (`ReviewDisputeT3`: agent `deepseek41-ds4-source-reviewer`, model
DeepSeek V4.1 Flash at thinking max, read-only tools, not a fallback) of line-numbered copies of `DisputeBisection.sol`,
`IStepVerifier.sol`, `Dispute.t.sol` and `ToyVM.sol`, 2026-11-01 23:59Z. Its 23 quoted lines all match the copies byte for byte.
The report is kept verbatim in `review-t3/REVIEW-ReviewDisputeT3-ds4.md` and the reviewed source in
`review-t3/DisputeBisection-r3.sol.txt`. Before any fix, the HOLD findings and the F1 sequence were run against the r3 source
(`review-t3/ReproT3-r3.t.sol.txt`, log `repro-r3-before-fix.log`). Dispositions:

| Finding | Disposition |
| --- | --- |
| F3 HOLD: at `hi == lo + 1` the midpoint is `lo`; a challenger's non-matching reveal sets `hi = lo`, `decide` then reverts forever and `forfeit` pays the challenger both bonds | **valid, reproduced, fixed**: no reveal is accepted once the interval is one transition wide (`Converged`). Mutant D17, `test_a_reveal_on_a_converged_interval_reverts` |
| F4 HOLD: reveals were bare digests, never checked against a root, and `decide` never checked that the sides agreed at `lo`; a faulty respondent could disagree every round, steer the game to the step (0, 1) where both transitions are valid, and win on the tie rule | **valid, reproduced, fixed**: every reveal is a state proven against the revealer's root at the contract's index; the agree-at-`lo`, differ-at-`hi` invariant is kept and checked again at `decide`; the tie rule is removed (both valid reverts `Undecidable`). Mutants D18, D19, D02; the two steering fuzz tests in section 1.1 |
| F1 MED: `open` and `answer` called the token before writing the claim, so a hooked token could reenter the same claim | **refuted as a loss of funds** by the reproduction: the reentrant `open` reverts `TokenMisbehaved` on the outer balance-delta check. **Changed anyway**: every write now happens before the token call. Mutants D30, D31, `test_a_reentrant_token_meets_the_written_state` |
| F2 LOW: a bond above half the uint256 range opens but can never pay `2 x bond` | **valid, fixed**: `open` refuses it (`BondTooLarge`). Mutants D27, D28, `test_the_largest_accepted_bond_still_pays_out` |
| Q6 LOW: after `Undecidable`, `forfeit` still paid both bonds to the side not on turn | **valid, fixed**: a converged game that nobody settles in time, an undecidable one included, refunds each side its own bond and emits `Unresolved`. Mutants D29, D32, `test_a_converged_game_nobody_settles_refunds_each_side` |
| F5 MED: the payout balance check was never exercised; deleting it left the suite green | **valid, fixed**: `StingyToken` takes deposits and pays nothing; `decide` and `forfeit` revert `TokenMisbehaved`. Mutant D16, `test_a_token_that_does_not_pay_out_cannot_settle` |
| F6 LOW: several tests pinned only the tie rule or used a timestamp strictly inside a deadline; `steps == 1` and the finished-claim guards were untested | **valid, fixed** by the rewritten suite: interval assertions, boundary timestamps one second either side, `test_a_one_step_trace_is_decided_without_any_reveal`, `test_a_finished_claim_accepts_no_further_move` |
| Note: two colluding parties could exchange equal digests at `hi == lo + 1` forever | **resolved** by the same `Converged` guard as F3 |

**T3 dispute game, second version (r4).** Two reviews of r4 were dispatched at about 12:25 and 12:45Z on 2026-11-02, one per model
family, each with its own copy set (`review-copies-t3r4-20261102/`, identical files), with the r3 report included so that each
would check the old findings.

* `ReviewDisputeT3r4Opus`: agent `opus-credits`, model Claude Opus 5.5 at thinking xhigh, not a fallback. That profile has write
  tools, so it was told to use only `read`, and the sha256 of every copy and of every contract source and test file was recorded
  before dispatch and checked after: nothing changed. All 65 quoted lines in its report match the copies by exact substring. The
  report is kept verbatim in `review-t3/REVIEW-ReviewDisputeT3r4-opus.md`. Findings: no HOLD, 2 MED, 7 LOW, 1 nit. It judged
  every r3 finding closed, and the honest-side-wins argument and the money paths clean under their stated hypothesis.
* `ReviewDisputeT3r4`: agent `taskalias-source-reviewer` on DeepSeek V4.1 Flash at thinking max (read-only tools). It was cut by
  an omp-web restart at 13:43Z, and on resume its lane refused service (HTTP 503, no request seat), so it produced **no report**.
  Nothing from it is used here.

Dispositions of the Opus review:

| Finding | Disposition |
| --- | --- |
| R4-M1 MED: the toy verifier compared only the 16-byte value and ignored the rest of each state, so two different states were both "the successor"; a cheater whose states differ from the true ones only in those bytes forces `Undecidable` and recovers its bond, and a cheating challenger can dispute a correct output for nothing beyond gas | **valid, reproduced** against r4 (`review-t3/ReproR4-M1.t.sol.txt`, `repro-r4-m1-before-fix.log`), **fixed**: the verifier compares whole states and has no successor for a non-canonical input; `IStepVerifier` states the requirement. Both steering fuzz tests now run that adversary in half their runs; `test_a_difference_hidden_in_ignored_bytes_still_loses`, `test_the_toy_verifier_accepts_exactly_one_output_per_input`. The four tests fail against the r4 verifier (`r4m1-new-tests-on-old-toyvm.log`). The probe mutates `src/`, not this test runtime, so no mutant models it |
| R4-M2 MED: the line that finishes a claim on the mid-game timeout branch was not pinned; without it a second `forfeit` pays `2 x bond` again from other claims' bonds | **valid, fixed** in the tests (the code was correct): both mid-game timeout tests assert the finished stage and that a second `forfeit` reverts `AlreadyDecided`. Mutant D61 survived r4's tests and is killed now |
| R4-L1 LOW: the refund branch pays both sides in one call, so a token that can refuse one recipient stalls the other's refund | **accepted for the reference, stated**: SPEC 8.1 item 6 and Open; withdrawals belong to the integration that also sets the bond |
| R4-L2 LOW/GUESS: a verifier that reverts or runs out of gas makes `decide` revert | **stated as a verifier requirement** (`IStepVerifier`, RE-4); the toy verifier returns false on malformed input |
| R4-L3 LOW: settlement needs the opponent's state bytes, which a reveal through another contract leaves only in an internal call | **fixed**: every proven state is emitted in `StateShown`; `test_anyone_can_settle_from_the_logs_alone`; mutants D66 to D69; claim C-RE-12 |
| R4-L4 LOW: the challenger alone sets the bond, and an unanswered claim records the challenger as winner | **accepted, stated** in SPEC 8.1 Open (an integration sizes the bond against job value) |
| R4-L5 LOW: claim ids are free-form and first come, first served | **accepted, stated** in SPEC 8.1 Open (an integration derives the id from the job) |
| R4-L6 LOW: the deadline second of `decide` and the token's own failure report (`TransferFailed`) were untested; events could be deleted | **fixed**: `decide` at the deadline second, `test_a_token_that_refuses_a_transfer_is_named`; mutants D63, D64, D65 (all three survived r4's tests); the state events are now pinned (D66 to D69). The other events remain unpinned |
| R4-L7 LOW: two documentation overclaims (Merkle "a leaf can never be read as an inner node"; the fuzz "any state its tree holds") | **fixed in the text**: `Merkle.sol` now says which leaves are length-separated and why the dispute leaves need not be; the contract comment names the adversary exactly |
| Nit: SPEC said a reveal on a converged interval is refused `Converged`, but the challenger's reveal there reverts `NotYourTurn` | **fixed in the text**: the challenger is never on turn at convergence (SPEC item 4, RE-3) |

**T3 dispute game, third version (r4.1).** A whole-package review of r4.1 on DeepSeek V4.1 Flash (DS4 lane) died on three
output-length stops without a report. The package was then split into three narrow slices, each given to a fresh read-only
reviewer (`taskalias-source-reviewer`, DeepSeek V4.1 Flash at thinking max on the TP4 lane, tools read/yield only, not a
fallback; dispatched 2026-11-02 15:24:51Z) with line-numbered copies in `review-copies-t3r41-20261102/` (0444). All three
returned **NO HOLD**. Every quote was checked against the copies by exact substring at the cited line before use (slice A: 4
formal quotes and 2 line-cited fragments; slice B: 10 quotes; slice C: 30 distinct cites, one of which matches once the
backticks the reviewer dropped are restored). The reports are kept verbatim in `review-t3/REVIEW-R41-sliceA-soundness.md`
(49 min), `REVIEW-R41-sliceB-tests.md` (38 min) and `REVIEW-R41-sliceC-spec.md` (54 min). All three are one model family; no
second family read r4.1.

| Finding | Disposition |
| --- | --- |
| A-M1 LOW: the converged `forfeit` pays both refunds in one call, so a token that refuses one recipient leaves both bonds stuck | **accepted for the reference, stated** (same class as R4-L1; SPEC Open, contract trade-offs). Not lost while the token can pay: `test_a_refused_refund_leaves_both_bonds_for_a_later_forfeit` shows the claim stays converged with both bonds held and a later `forfeit` pays both. A token that refuses for ever locks them; withdrawals, an integration's job, remove that |
| A-M2 LOW: on an unanswered claim, `Forfeited` names as loser a respondent that never staked | **fixed in the text** (event doc, SPEC item 6); the event is now pinned (D81) |
| A-M3 LOW: a token answering with a word other than 0 or 1 made the transfer revert with a bare decoding error, not `TransferFailed` | **valid, fixed in code** (r4.2): the SafeERC20 rule, a short or dirty answer and an empty revert are `TransferFailed`. `test_a_token_answer_other_than_true_or_nothing_is_a_named_refusal` (a dirty word, a one-byte answer and an empty revert, each on deposit and on payout; no data is accepted); mutants D85 to D90; D64, D65, D72 and D73 re-anchored |
| A-G1 GUESS: an oversized state could make `decide` too large for a block, forcing refunds | **valid, fixed in r4.3** (cap on every proven state, RE-9, C-RE-13). r4.2 first disposed of it as "does not hold": with every reveal sent directly, the reveal cost more than `decide` (first run, `review-t3/r41-a-g1-oversized-state-r42.log`). The fourth review (R42-1, below) showed that a reveal made through a contract escapes that comparison, and the rerun measured it |
| B1 LOW: five of seven events unpinned | **fixed**: every event is checked with its arguments (`test_every_move_is_published_with_its_terms` and `expectEmit` in the forfeit tests); mutants D74 to D82 |
| B2 LOW: the answer window's length unpinned (0 survived) | **fixed**: the opened deadline is asserted to be `block.timestamp + 60`; mutants D70, D71 |
| B3 LOW: no token returned empty data | **fixed**: `SilentToken`, `test_a_token_that_returns_nothing_still_works`; mutants D72, D73 |
| B4 LOW: the toy verifier's short-input and overflow guards unexercised | **fixed**: asserts in the toy verifier test; TV1 and TV4 (TV2 and TV3 were already killed) |
| B5 LOW: the steering fuzz tests' bookkeeping assertion was tautological on one branch | **fixed**: removed from both tests (the `decide` that follows checks the same) |
| B6 LOW = C2 LOW: the contract said the fuzz adversary holds two different states at every index; below the fault both are the same | **fixed in the text** (contract, SPEC, this file) |
| B, mutants it named: the midpoint's rounding, the narrowing event's agreement flag | **fixed**: `test_the_midpoint_is_rounded_down`; mutants D83, D84 |
| C1 LOW: "every proven state is published" is false for the respondent's state 0 | **fixed in the text** (SPEC item 3, RE-3, C-RE-12, `StateShown` doc): that state equals by hash the challenger's state 0, which `open` publishes, so no settlement needs it |
| C3 LOW: "a broken verifier must not be able to name a winner" is false for a verifier that accepts one wrong successor | **fixed in the text** (SPEC item 5, RE-4, C-RE-03): such a verifier is wrong in a way the game cannot detect; it is the trust root |
| C4 LOW: the contract stated the verifier hypothesis as "exactly one output per input" | **fixed in the text**: exactly the correct successor |
| C5 LOW: the `forfeit` comment promised what a refusing token can break | **fixed in the text**: qualified by the token |
| C6 LOW: `ceil(log2(steps))` rounds is a worst case | **fixed in the text**: "at most" (the bench asserts it) |
| C, diff scope: the r4.1 summary omitted the `MidpointRevealed` removal (an ABI change) and the `Merkle.sol` comment fix | **fixed in the text** (SPEC r4.1 paragraph) |
| C, hypotheses: "the honest side wins" assumed terms that match the respondent's trace and a token that pays | **fixed in the text** (SPEC "Why the honest side wins", contract header) |
| CLEAN in the reports: the honest side cannot lose on an exact verifier; each claim takes exactly one bond per side and pays once; the r4 findings are closed or stated | accepted as the result of a read-only slice review, not as proof |

**T3 dispute game, fourth version (r4.2).** One read-only review of the r4.2 changes by the other model family (`R42ReviewOpus`:
agent `opus-credits`, Claude Opus 5.5 at thinking xhigh, not a fallback), dispatched at 16:43Z on 2026-11-02 because every
sovereign reviewer lane refused admission (STOP). That profile has write tools, so it was told to use only `read` on its own copy
set (`review-copies-t3r42-20261102/`, 0444: the r4.2 game, tests, toy runtime, the r4.1-to-r4.2 diff, SPEC 8.1, the RE rules,
the r4.1 findings with their dispositions, and the probe with its log); the sha256 of all 31 copies, sources and tests was
recorded before (`review-t3/r42-review-presha.txt`) and checked after: nothing changed. All 28 quotes in its report match the
copies by exact substring at the cited line. The report is kept verbatim in `review-t3/REVIEW-R42-opus.md`. Findings: no HOLD,
1 MED, 4 LOW; it judged the token change correct (the same accept and refuse decisions as r4.1 and as SafeERC20, only the error
named) and found no regression in the code.

| Finding | Disposition |
| --- | --- |
| R42-1 MED: "the GUESS does not hold" rested on reveals sent directly; a contract can build an oversized state in memory and reveal it through an internal call, paying no calldata for it, while `decide` pays for every byte, so under EIP-7623 a cheater can make settlement unsendable and force refunds | **valid, measured, fixed in code** (r4.3). The probe now also reveals through a contract (`review-t3/ProbeR41-G1.t.sol.txt`, game deployed uncapped; `r41-a-g1-oversized-state.log`): at 256 KiB the reveal cost 4,693,280 gas and the `decide` carrying it 10,510,160 under the EIP-7623 floor (4,511,992 under shanghai pricing); at 1 MiB 31,195,818 against 41,967,440 (19,430,872). Every proven state is now capped (`maxStateBytes`, a nonzero constructor parameter; `StateTooLarge`); `test_a_state_longer_than_the_cap_is_refused_wherever_it_is_proven` (all six places a state is proven, each with a valid proof), the constructor test; mutants D95 to D98; RE-9, C-RE-13. The reviewer's second point (a cheater's shallow tree shortens its proof path) is moot under the cap |
| R42-2 LOW: "a token that refuses makes `decide` revert, and the game ends in refunds" is wrong: the converged refund pays that side too and is refused as well | **fixed in the text** (contract header, SPEC "Why the honest side wins"): both bonds wait until the token pays |
| R42-3 LOW: the rule text said "exactly `true`" where the code, like SafeERC20, reads the first word of a longer answer; no test answered with more than one word; "a value other than 1" was wrong for 0 | **fixed**: the text says "a first word equal to 1" (RE-8, SPEC, `_pull` doc, which now also says where a token without code fails); `OddToken` answers with two words, first 1 (accepted, on deposit and payout) and first 0 (refused); mutants D93, D94 |
| R42-4 LOW: the decision event was pinned only for a challenger's win; the one-sided refund refusal and settlement from the logs at index 0 were not exercised | **fixed**: `ClaimDecided` asserted for a respondent's win; the refund test refuses only the respondent first and asserts the challenger's refund was undone; the logs test also converges at (0, 1); mutants D91, D92 |
| R42-5 LOW: the r4.2 summary left changes out | **fixed in the text** (SPEC r4.2 paragraph) |

**T3 dispute game, fifth version (r4.3).** One read-only review of the r4.3 changes (`R43ReviewSonnet`: agent
`sonnet-credits`, Claude Sonnet 5.5 at thinking high, the profile's level, not a fallback), dispatched at 17:13Z because every
sovereign reviewer lane answered QUEUE or STOP and the Arc lane was inside a booked window. That profile also has write tools;
it was told to use only `read` on its own copy set (`review-copies-t3r43-20261102/`, 0444: the r4.3 game, tests, toy runtime,
bench, the r4.2-to-r4.3 diff, SPEC 8.1, the RE rules, the fourth review and its dispositions, the probe with its log, and
mutants D91 to D98). The sha256 of the 13 copies and of 8 live sources and documents was recorded before
(`review-t3/r43-review-presha.txt`) and checked after: nothing changed. All 16 quotes in its report match the copies by exact
substring at the cited line; the report is kept verbatim in `review-t3/REVIEW-R43-sonnet.md`. Findings: no HOLD, 4 LOW, 2
GUESS. It judged the cap complete (every state `decide` can carry hashes to a proven, and so capped, state; the check comes
first in `_proves`, before any copy or hash; a contract caller has no way around it) and found each of the six cap cases
exercised with a valid proof, and D91 to D98 killed by the tests named.

| Finding | Disposition |
| --- | --- |
| R43-1 LOW: the contract header lists the honest side's hypotheses without the cap; a true state longer than the cap cannot be proven, so that side cannot move and loses on time; the cap bullet gave only the upper bound | **fixed in comments** (r4.4): the hypothesis and the lower bound are in the header and the cap bullet. SPEC 8.1 already stated it |
| R43-2 LOW: SPEC Open said the verifier's run on three cap-sized states was "measured above"; it was not (the toy verifier refuses a state that is not 32 bytes before any work) | **fixed in the text**: the calldata side is measured; the verifier's run is not, and a deployment with large states must measure its own verifier |
| R43-3 LOW: "past a transaction's limit" names no limit, and the two measured sizes do not straddle EIP-7825's 16,777,216 cap on a transaction's gas | **valid, measured**: the probe gained sizes 384 to 704 KiB and an EIP-7825 check (`review-t3/r41-a-g1-oversized-state.log`, run on r4.4; the r4.3 run is kept as `-r43.log`). Through a contract, at 448, 512, 576 and 640 KiB the reveal cost 9,549,440 to 15,585,258 gas and fits the cap, while the `decide` carrying the state is charged 18,374,480 to 26,238,800 under EIP-7623 and does not; at 384 KiB both fit, at 704 KiB neither. This confirms R42-1 under the rules in force on Ethereum mainnet. SPEC names EIP-7825 and these sizes |
| R43-4 LOW: the new comment that a token address without code fails at the first balance read had no test | **fixed**: `test_a_token_without_code_fails_at_the_first_balance_read` expects one `balanceOf` call, no `transferFrom` call and an empty revert; a throwaway mutant that skips the first balance read failed it (`transferFrom` called once); kept as mutant D99; added to C-RE-05 |
| R43-G1 GUESS: D95 (cap check deleted) might be killed by a compiler warning, not by a test | **does not hold**: `r43-subset.log` names the killing test (`test_a_state_longer_than_the_cap_is_refused_wherever_it_is_proven`); `foundry.toml` turns no warning into an error, and the runner reports a build failure as `DID_NOT_COMPILE`, not as killed |
| R43-G2 GUESS: the SPEC gas table might not have been rerun on r4.3 | **does not hold**: it was recorded on r4.3 by `bench/record_gas.py`, whose receipt names the source's sha256; the receipt was rerun on r4.4 (identical numbers; r4.4's deployed bytecode is byte-identical to r4.3's) |

Noted by the reviewer and not changed: the one-sided refund test would also pass if the challenger were never paid, were it not
for the existing test that refuses only the challenger; no test uses a state of 65,536 bytes or more (a truncating cast of the
length would survive); a swapped fifth constructor argument still compiles (deployment hygiene); no test follows a refused
oversized reveal to the `forfeit` that pays the honest side (the path is the ordinary mid-game timeout, which is tested).

**r4.4 has not been reviewed.** Its changes are comments, one test, one mutant and the probe's added sizes; they rest on the
tests, mutants and measurement named above and on the author's reading.

**v17, first build (v17r44).** Two read-only slices, dispatched at about 19:12Z on 2026-11-02, each with line-numbered copies in
`review-copies-v17r44-20261102/` (0444; the v16-to-v17 source diff, the full v17 sources and tests, the design note and the
new mutants). Pre-review hashes: `review-v17/review-v17r44-presha.txt` (paths in the v17 working tree, where both rounds of
fixes were made). Reports verbatim in `review-v17/`; dispositions in
`review-v17/review-v17r44-DISPOSITIONS.md`.

* `V17R44HubBondArc`: agent `accelerator-source-reviewer`, model Qwen3.8-27B on an accelerator host at thinking max, read-only tools; the hub's
  tier-3 changes and the bond holds; 18 minutes. All 24 quotes match the copies byte for byte.
* `V17R44MoneyDs4`: agent `deepseek41-ds4-source-reviewer`, model DeepSeek V4.1 Flash at thinking max, read-only tools;
  money and settlement; 43 minutes. All 26 quotes match; one more pointer named a test function, which does assert what it
  said.

| Finding | Disposition |
| --- | --- |
| Money F1 MED (the reviewer: "HOLD if the token is not a plain ERC-20"): two payments into the dispute contract, the seat's payout and the slash, were not balance-checked, while the contract's text and rule T3-9 said every payment was | **valid, fixed**: `settle` requires the contract's balance to rise by exactly what the outcome was paid, else `TokenMisbehaved`. `test_a_payment_in_that_does_not_arrive_is_refused_at_settlement` (both paths); mutants V120, V121 |
| Money F2 LOW: a challenge could name any leaf of the same specification inside the receipt's evidence, not only the one the hub checked | **valid, fixed**: the settled leaf is recorded (`settledTraceOf`) and a challenge must name it (`NotTheSettledTrace`); the per-challenge path check went, and with it the path in `Opening` and `TraceCommitted`. `test_only_the_trace_leaf_the_receipt_was_settled_with_can_be_challenged`; mutants V122, V123; V55 and V56 retired |
| Money F3 LOW: `isFinal` ignored live challenges (`finalize` did not) | **valid, fixed**; asserted while the game runs, after it ends unapplied, and after `settle`. Mutants V125, V126 |
| Money F4 LOW: `defend` on a settled claim reverted `UnknownChallenge` | **valid, fixed**: `AlreadySettled`; V69 re-targeted, V124 new |
| Money F5 LOW: the constructor checked the hub's wiring but not that the bond contract names it a slasher | **valid, fixed**: `BadParams("not a slasher")`; the fixture names the predicted address before creating it. Mutant V127 |
| Hub/bond F2 LOW: one shared hold counter, so any slasher could release another's hold | **valid, fixed**: holds counted per slasher; a slasher releases only its own. `test_a_slasher_releases_only_the_holds_it_placed`; mutants V117 to V119 |
| Hub/bond F3 LOW: a hold on an address with no bond, or one never released, would trap later deposits | **stated** in the `hold` comment: the dispute contract releases every hold it places at `settle`, which anyone may call once the game ends |
| Hub/bond F1 GUESS: a challenge opening after finality would leave a tainted record still "finalized" | **refuted**: a challenge must open strictly before `settledAt + finalityWindow` and `finalize` needs that time or later, and it waits for live games; both sides of the boundary are tested |
| Money F6 GUESS: the attester is resolved from the record at challenge time, which might have changed | **refuted**: a registry record at an existing sequence is never rewritten (`SequenceDoesNotAdvance`), and a roster is stored once per digest |

**v17 fixes (v17r45).** Two read-only slices on the r44-to-r45 diffs and the fixed files (`review-copies-v17r45-20261102/`;
pre-review hashes `review-v17/review-v17r45-presha.txt`, working-tree paths), both agent `accelerator-source-reviewer` (Qwen3.8-27B, thinking max, read-only
tools), so one model family. `V17R45FixesRdArc` (13 minutes; all 40 quotes match) read the dispute contract;
`V17R45FixesHubBondTestsArc` (23 minutes; 29 quotes match, and one more lies inside the line range it cited, one line from
the line it named) read the hub, the bond and the tests. Neither found a HOLD or a MED; both found every fix pinned by a test
that fails if the fix is removed or weakened.

| Finding | Disposition |
| --- | --- |
| LOW: `TraceCommitted` lost its path field, so its topic changed | **intended**; never published, nothing listens |
| LOW: `Opening` lost `tracePath`, so `challenge`'s calldata changed; an opening in the old layout misdecodes and is refused | **intended**; never published |
| LOW: the test helper `_wiredHub` has no guard of its own on its address prediction | **no change**: every caller fails loudly on a wrong prediction (`NotWired`, `"not a slasher"`), and the allowance test pins the address |
| GUESS: an empty `settledTraceOf` might equal a real leaf | **refuted**: `traceLeaf` is a keccak-256 digest, and a tier-3 request becomes `Settled` only in the transaction that records its leaf |
| GUESS: `IReceiptDisputes.liveChallenges` might not be `view` | **refuted**: it is (`IReceiptDisputes.sol:13`) |
| Note: a call to `address(0)` would return 0 | **corrected, immaterial**: Solidity reverts on decoding the empty return data; the tier gate means the call is never made on a hub without a dispute contract |

**Last test and vector changes (v17r46).** Two read-only slices on the r45-to-r46 changes (`review-copies-v17r46-20261102/`;
pre-review hashes `review-v17/review-v17r46-presha.txt`, merged-tree paths), two model families. Reports verbatim in
`review-v17/`; dispositions in `review-v17/review-v17r44-DISPOSITIONS.md`.

* `V17R46SteerFuzzArc`: agent `accelerator-source-reviewer` (Qwen3.8-27B, thinking max), the fuzz-test slice (copies A1 to A5,
  about 34 KB). No report: three consecutive replies stopped at the 32,768-token output cap with no text or tool call, and
  the harness gave up after 36 minutes. Re-run as `V17R46FuzzNarrowArc` on one 11.8 KB copy (A6, its hash added to the
  pre-review list before dispatch) with three questions; 7 minutes; all 37 quotes match. The lead answered the dropped
  fourth question (an assertion lost in the diff) from the diff itself: none was.
* `V17R46FormatsDs`: agent `deepseek41-source-reviewer` (DeepSeek V4.1 Flash, thinking max), the byte-format slice (B1 to
  B10). The TP4 lane answered its first request 503 (no free seat) and the harness ran it on the same model on DS3; 91
  minutes; all 30 quotes match.

| Finding | Disposition |
| --- | --- |
| Fuzz: nine items labelled "HOLD" | **confirmations**: the reviewer used the label for properties it found to hold (the liar commits the two-faced root and a wrong final state, `shown` records what the liar proved, each side proves against its own root, the tail adversary is built as described) |
| Fuzz GUESS: the first test's assertions might hold whatever the game decides | **refuted**: only a challenger's win credits it `3B` (the stake exceeds `B`), the taint is asserted too, and `decide` re-checks each state against its proven hash |
| Fuzz LOW: `(choices >> k) & 1 == 1` relies on precedence | **no change**: Solidity binds `&` tighter than `==`, as the reviewer says |
| Fuzz GUESS (two): `_dec` might not read the value; a tail lie might equal the truth | **confirmed** and **refuted**: `_dec` reads the high 128 bits `_enc` writes, and honest states have zero low bytes while `tail` is at least 1 |
| Fuzz NOTE: ranges the bounds exclude (0 steps, more than 40, a fault at state 0) | **stated**: 0 steps is refused at settlement (`EmptyTrace`), the game's own fuzz covers 1 to 64, a wrong state 0 is refused (`BadStart`) or cannot answer (`StartMismatch`); C-T3-01 now names the adversary and its range |
| Formats LOW: `enc_word`'s range check was dead (`to_bytes` raised `OverflowError` first) | **valid, fixed**: the check runs first and refuses negative values too; vectors unchanged |
| Formats MED: P21 to P25 had no run in the copies | **correct**; the run that followed (`ref-run4.log`, on the fixed `enc_word`) killed all five through the Solidity differential |
| Formats LOW: no mutant swaps the claim id's request and root | **valid**: pinned by T3.t.sol:584's literal formula; mutant V129, killed in run12 (section 2) |
| Formats Q4: the state leaf `keccak256(uint32 index ‖ state)` has no mutant and no second implementation | **valid**: a reference function and vector (`trace_state_leaf`, `leaves.traceState`), a vector test, and mutants D100 to D102 (killed in run12) and P26, P27 (killed in `ref-run5.log`) |
| Formats Q4: the report payload's ABI layout (`ReceiptReport`, and v17's `TraceReport`) is defined only by Solidity on both sides | **disclosed** (section 9); the gap dates from v15 |
| Formats GUESS (two): out-of-range `steps`; the hub's padding | **refuted**: `steps` is a `uint32` field; an address word always has 12 zero bytes on the left, and P13 is killed |

**State-leaf follow-ups (v17r47).** One read-only slice (`review-copies-v17r47-20261102/`, ten 0444
copies, about 10.7 KB; pre-review hashes `review-v17/review-v17r47-presha.txt`, all 18 unchanged while it read). Report
verbatim in `review-v17/review-v17r47-arc-leaf.md`; dispositions in `review-v17/review-v17r44-DISPOSITIONS.md` ("r47").

* `V17R47LeafArc`: agent `accelerator-source-reviewer` (Qwen3.8-27B, thinking max, read-only tools, `readOnly` true in its
  session), four questions; 5 minutes 27 seconds. Of its 20 quotes, 17 match their cited line exactly and 3 are elided
  with `...`, each segment matching. One digest it typed outside a citation lacks a digit (63 hex characters); the claim
  made with it holds.

| Finding | Disposition |
| --- | --- |
| No HOLD; the four questions (reference function, vector, mutants, claim-id order) pass | recorded |
| GUESS: an index outside 32 bits raises in the reference but wraps in the test helper `TraceKit` | **accepted, no change**: the game's leaf takes a `uint32`; the reference failing loudly is the stricter |
| GUESS: a reordered leaf might escape the vector | **refuted**: for this vector the two preimages differ in their first bytes |
| GUESS: the new patterns might match more than once outside the copies | **refuted**: both runners refuse a pattern that does not occur exactly once, and every new mutant ran |
| LOW (three): logs name the killing test, not the reason; mutant ids out of order; `enc_word`'s message for negative values | **no change** |
| NOTE: a little-endian index has no mutant | **taken**: P28, killed by the Solidity differential (`ref-run6.log`) |
| NOTE: P26's kill does not depend on the `enc_word` fix | **agreed** |

**QVM v1 (v18), round 1.** Two read-only slices of the specification (revision 2, `review-qvm/QVM-SPEC-rev2.md`) and
`QvmTraceSpec.sol`, as line-numbered 0444 copies (`review-copies-qvm-r1-20261103/`; pre-review hashes
`review-qvm/qvm-r1-presha.txt`). Reports verbatim and dispositions in `review-qvm/`.

* `QvmRevDecodeArc`: agent `accelerator-source-reviewer` (Qwen3.8-27B, thinking max, read-only), decoding and execution, four
  questions; 5 minutes 44 seconds; all 8 quotes exact at their cited lines. Yes to all four, each subject to a definition
  outside its slice; its four findings (two LOW, two NOTE) are those dependencies, and each holds.
* `QvmRevStatesDs`: agent `deepseek41-source-reviewer` (DeepSeek V4.1 Flash, thinking max, read-only), states, transition
  and memory proofs, four questions; 35 minutes 59 seconds; all 12 quotes exact. No finding on well-formedness, the
  transition or the memory commitment; six LOW or NOTE findings on dependencies and unreachable inputs, each holding or
  unreachable.

No HOLD, no MED, no code change. Separately, an accelerator-host worker compared section 4.3's arithmetic with the pinned gemmlowp and
TensorFlow Lite sources (`research/qvm-arith-sources-arc.json`, `research/QVM-SOURCES.md`): the function bodies it quoted
occur in the pinned files, but its line numbers run about six lines late, so the content was verified and the line numbers
were not. Not reviewed: specification revision 3 (only its non-normative section 9 changed), `QvmT3.t.sol`,
`QvmVectors.t.sol`, the Python implementation, the digit pipeline, and the vectors and tests added after the first mutation
run of the Python implementation (section 3).

**QVM v1 (v18), round 2.** Read-only slices of what round 1 did not read, as line-numbered 0444 copies
(`review-copies-qvm-r2-20261103/`; pre-review hashes `review-qvm/qvm-r2-presha.txt`). Reports verbatim and dispositions
in `review-qvm/` (`QVM-R2-DISPOSITIONS.md`).

* `QvmR2VecDs`: agent `taskalias-source-reviewer` (DeepSeek V4.1 Flash, thinking max, read-only), `QvmVectors.t.sol`;
  13 minutes 24 seconds; all 28 quotes exact. It rated one finding HOLD and seven MED; checked against the verifier,
  the generator and the vector file it could not see, none is a defect in the contract (the HOLD: the "revision" test
  checks the revision the vectors declare, and the generator, not the test, hashes the specification). The rest are
  assertions a test could add.
* `QvmR2T3Arc`: agent `accelerator-source-reviewer` (Qwen3.8-27B, thinking max, read-only), `QvmT3.t.sol` with the fixture's
  hooks; 5 minutes 43 seconds; all 19 quotes exact. The specification and model-root hooks reach the dispute contract
  and the registered model. Its MED (the honest-receipt test could pass with identical traces) cannot occur: the game
  refuses a challenge whose final state equals the receipt's (`DisputeBisection.sol` line 172).
* `QvmR2SumArc`: agent `accelerator-source-reviewer`, SPEC section 8.3's machine summary against QVM-SPEC sections 1 to 7;
  25 minutes 51 seconds; 84 of 90 quotes exact at their cited lines, and 6 continue onto the next line. Every concrete
  parameter of the summary is supported, and the arithmetic's order of operations matches. Its MED (the summary names
  TensorFlow Lite's fully-connected kernel) is not a contradiction: section 0 of the specification names that kernel,
  and `research/QVM-SOURCES.md` pins it. Its seven findings were phrasing, and section 8.3 was reworded for all seven
  before this build (the reading copy was rebuilt).
* `QvmR2CompDs`: agent `taskalias-source-reviewer`, QVM-SPEC section 9 (the compiler's layout, not normative) against
  `compile_mlp`, and `forward_int8` against the machine; 7 minutes 48 seconds and, after the lead's first slice had left
  out `forward_int8`, 9 minutes on a second slice; 57 quotes checked, all at their cited lines but one that begins a line
  earlier. Section 9 describes the emitted program exactly. `forward_int8` computes the machine's integers wherever each
  row's exact accumulator fits in 32 bits; beyond that the machine wraps and `forward_int8` raises, so the comparison
  fails loudly rather than passing. Its wording findings on section 9 are LOW or NOTE.
* Two first attempts by `taskalias-source-reviewer`, of `QvmT3.t.sol` (30 KB, four questions) and of the summary with
  the compiler (39 KB, four questions), produced no report: each reasoned for over 100,000 characters and stopped at an
  engine error or the output-length limit. Both were re-cut at about 13 KB and two questions: the first as Arc's
  `QvmT3.t.sol` slice, the second as the summary and compiler slices above.

After disposition no finding is HOLD or MED, and none is in the contract or the normative specification. The test,
generator and wording changes the round suggests (listed in `QVM-R2-DISPOSITIONS.md`: assertions, range checks and a
comment in `QvmVectors.t.sol` and `QvmT3.t.sol`, a request id for the generator's fault run, a stated precondition for
`forward_int8`, and section 9's wording, which becomes revision 4 because the vectors pin the specification's hash)
were applied in r8, the build these receipts measure (section 1.3; the list of changes and their files is "Applied in r8"
in `QVM-R2-DISPOSITIONS.md`). Round 3 reviewed them.

**QVM v1 (v18), round 3.** Read-only slices of the r8 changes (`review-copies-qvm-r3-20261103/`: the test changes as
unified diffs from the r7 build, and revision 4's section 9 with the compiler and `forward_int8` at their original line
numbers; pre-review hashes `review-qvm/qvm-r3-presha.txt`). Reports verbatim and dispositions in `review-qvm/`
(`QVM-R3-DISPOSITIONS.md`). Both slices went to `accelerator-source-reviewer` (Qwen3.8-27B, thinking max, read-only): every
DeepSeek read-only lane was at its admission limit or inside an announced maintenance window, so this round had one model
family.

* `QvmR3TestsArc2`: the diffs of `QvmVectors.t.sol`, `QvmT3.t.sol` and `foundry.toml`; 15 minutes 49 seconds; 60 of 65
  quoted diff lines exact, and the other 5 shorten or join lines that the lead found in the copy. All eight follow-ups
  are implemented, and no new assertion can pass vacuously or bounds `k` off by one. Four LOW or NOTE suggestions (one
  bound read from the file under test, one unchecked narrowing in a test, an ordered key comparison, a shared failure
  message) change tests only and go into the next build.
* `QvmR3Sec9Arc`: revision 4's section 9 against `compile_mlp` and `forward_int8`; 14 minutes 50 seconds. No statement of
  section 9 was found false, and the program-length formula matches the code. Its MED: section 9 says `forward_int8`
  "refuses the same layer chains as the compiler", but the compiler also refused a final layer of more than 32 outputs and
  checked the first layer against its own input-length argument, which `forward_int8` did not. **Fixed in r8 in the
  code:** both functions now call one check, `_check_chain` in `qvm/qvm_mlp.py`, so for an input of the same length they
  refuse the same lists; the lead ran six malformed and well-formed lists through both and got the same verdicts. The
  specification did not change. Its three NOTEs on code outside the slice were checked by the lead and hold.

Still not read by any reviewer: the rest of `qvm/qvm.py` (its states, proofs and `verify_step`), the vector and digit
generators beyond the fault run, the trainer, and the vector files' contents.

Round 3's four test suggestions are applied in r9 (`QvmVectors.t.sol`: the key-order comment, `k` bounded by the states
array's own length, distinct failure messages for the two commitment checks and a comment on the ignored argument;
`QvmT3.t.sol`: `k` range-checked before it is narrowed). They change tests only; the QVM reference probe was rerun on them
(section 3).

**Round 3, second model family (during r9).** When a DeepSeek read-only seat was free, slice a and a new slice of the r8
fix (revision 4's section 9 with `_check_layer`, `_check_chain`, `compile_mlp`'s header and `forward_int8`) went to
`taskalias-source-reviewer` (DeepSeek V4.1 Flash, thinking max, read-only). Dispositions are appended to
`QVM-R3-DISPOSITIONS.md`.

* `QvmR3TestsTa`: the test diffs; 28 minutes; all 60 quoted diff lines in the slice. All eight follow-ups implemented.
  Four of its LOW findings repeat Arc's suggestions applied in r9; one of them, an unchecked narrowing of `k`, remains in
  a second test (`QvmT3.t.sol` line 74, where it fails closed) and is left for the next build, since this build's
  mutation receipts measure the contract tests as they are. Its other findings hold or are disproved.
* `QvmR3ChainTa`: the shared check; 57 minutes; all 48 line-cited quotes exact. The two functions now refuse the same
  layer lists. Two findings were true, both in the non-normative compiler module and both fixed in r9: `forward_int8`
  did not check its input (bytes were read as unsigned, and out-of-range values passed), and the compiler's docstring
  claimed two or more layers and addresses always below `2^23` (a model too large for the region does fail, when
  `model_root` refuses it). Two new tests in `qvm/test_qvm.py` cover the input check and the refusal parity (eight
  malformed lists); the lead checked on a scratch copy that each fails when its check is removed. Its two other MEDs are
  disproved: `mbqm` refuses an accumulator outside 32 bits, and REQUANT adds the zero point exactly before clamping,
  as `forward_int8` does.

**v18.1 (r9).** Read-only slices of the share, the lock, their tests and the specification text
(`review-copies-v181-20261103/`, pre-review hashes `presha.txt`); reports verbatim and dispositions in `review-v181/`
(`V181-DISPOSITIONS.md`). The code and test slices went to `deepseek41-source-reviewer` (DeepSeek V4.1 Flash, thinking
max, read-only) and the specification slice to `taskalias-source-reviewer` (the same model under another read-only
profile). When the Qwen3.8 lane had room, the two code slices went again, with the same questions, to
`accelerator-source-reviewer` (Qwen3.8-27B, thinking max, read-only), so the share and the lock were read by two model
families and the tests and the specification by one. No paid credit.

* `V181ShareDs`: `settle` and the constructor; 13 minutes. The share is paid only when the receipt stands, only to the
  named attester, and is at most the bond minus one unit, so a self-challenge through another address always costs at
  least one unit. Its MED (the attester is read from the bitmap without bounds) is disproved: the hub refuses a tier-3
  receipt unless exactly one bit is set inside the roster, before `checkTrace` runs, and a challenge accepts only the
  stored receipt. Its LOW (a bond of zero) is disproved by `bondFor`'s floor and the constructor's refusal of a zero floor.
* `V181LockDs`: the bond contract's lock, the settlement's call and `challenge`'s window check; 16 minutes; all 62 quotes
  exact at their cited lines. CLEAN: the lock ends at the same integer second at which `challenge` starts refusing, on
  the named attester, and no path moves it earlier, sets it without being a slasher, or withdraws under it. Its trust note
  (any slasher may lock any address) is recorded in section 9.
* `V181TestsDs`: the honest-receipt test and the v18.1 tests; its first answer stopped at the output limit after one
  finding and a follow-up in the same session gave the rest. Three MEDs, all test gaps and all closed: the main fixture's
  rate (half) and window (two hours) were values a constant could also produce, and the honest test counted tokens on
  hand rather than credits. `T3ShareRateTest` (rate 7,500, window five hours) and new assertions close them, and mutants
  V152 to V154 (a fixed half, the seat credited as well, a fixed two-hour lock) model them; each is killed only by the
  new assertions. Two LOW assertions were vacuous; one was removed and one made to see the settlement.
* `V181SpecTa`: SPEC Section 8.2's money table and stake paragraphs, HUB-X7, T3-3 and T3-7 against the code they
  describe; 25 minutes; 47 of 50 line-cited quotes exact, and the other 3 at the cited place. No finding is in the code.
  Four were true of the text and are fixed: a sentence about an attester that is its own requester (written before
  v18.1's share, and wrong about where the withheld reward goes: to the requester, not the burn address), the claim that
  no deployment can accept tier-3 receipts nothing could slash (true only with a bond contract, which is optional), the
  slasher's unbounded power to lock any address (a trust a slasher already had through holds, now stated, along with
  Section 5.3's stale sentence that pending money is always out of a slasher's reach), and the money table's
  challenger-wins row. Its contradiction between "slashed to the adapter" and the requester's part is disproved: the
  adapter is the dispute contract, which receives the slash and credits it out.
* `V181ShareArc` (Qwen, slice a1): 11 minutes; its first answer stopped at the output limit and a follow-up in the same
  session gave the rest; 41 of 42 line-cited quotes exact. CLEAN: it gives the self-challenge's loss in closed form,
  `ceil(b * (10_000 - defendBps) / 10_000)`, at least one unit. Its LOW (several attester bits) is disproved as above.
* `V181LockArc` (Qwen, slice a2): 12 minutes; 48 of 50 quotes exact and 2 matching after a leading "…". No off-by-one.
  Its MED is wording: the code comment, SPEC and T3-3 said the lock ends exactly when `challenge` starts refusing, but
  the lock only moves later, so an attester with a later receipt stays locked longer. The lock never ends before a
  receipt's window, which is what protects a challenger. SPEC, T3-3 and the design note now say so. The code comment
  waited for the next source change, because r9's receipts pin the sources; v19 corrects it (`ReceiptDispute.sol`
  lines 200 to 203).

**QVM v2 (v19), round 1: the specification, revision 5.** Four slices, each for both model families, as line-numbered
0444 copies (`review-copies-rev5-20261103/` to `review-copies-rev5d-20261103/`). The reports are kept verbatim, with the
dispositions, in `review-qvm2/` (`REV5-DISPOSITIONS.md`). The Qwen3.8 reports came from `accelerator-source-reviewer`. The
DeepSeek V4.1 reports came from `deepseek41-ds4-source-reviewer` and `taskalias-source-reviewer`. All of them ran with
thinking at max and read-only tools. Every quote was checked against the copies, and none was invented.
* **Slice 1, decoding and states**, read by both families: no HOLD or MED. Five wording changes or stated premises,
  among them what `st` indexes, which immediate bytes are reserved, why paths are unique, and the TRAP state's role. No
  rule changed.
* **Slice 2, arithmetic and ADDRQ.** DeepSeek's one MED was already closed by the decoding table, outside the slice.
  Two of its LOW findings were real gaps: ADDRQ now traps on an output-offset overflow, and refuses `ls = 31`. Qwen then
  read the fixed text, as slice 2b. It found that the trap set equals the C++ overflow set for every valid parameter
  word, and raised one LOW (by design: a parameter word the C++ accepts can be invalid here) and notes.
* **Slice 3, the conformance vectors.** Qwen's first attempt produced no report. DeepSeek read a narrowed slice and
  recomputed all 36 vectors it checked. Its MED: a one-lane vector did not say what the other lanes hold, and so
  whether the whole step traps. Every one-lane vector now says.
* **Slice 4, the compiler conventions and verifier notes** (sections 9 and 10, not normative), read by both families.
  Seven MED: six about the range record that a compiled image carries, and one about section 10's arithmetic bounds. The record's checks passed a power-of-two divisor
  (`D = 2`) and `D = 0`, which give a wrong quotient; they now require `D >= 3` and not a power of two. A division
  record had no link to its site. Byte order and the constants' formulas were not stated. The nonlinear record lacked
  range checks. Section 9.1 now states each of these, and section 10's arithmetic bounds are corrected.
* **In all: no HOLD; 9 MED, 11 LOW and 21 NOTE across seven reports.** Every MED was fixed in the text or shown already
  closed. The vectors were generated again after the changes, and the Python mutation probe was run again.
* **Two gaps found outside the review** are recorded there too. Building the tiny model showed that softmax needs
  I-BERT's 16-bit requantization (`ke`), or every probability is 0. Author Q's reader, whose nine readings are
  dispositioned there, found that a scale must be finite and above 0, and that an unknown kind must refuse the whole
  record.

**QVM v2 (v19), round 2: the Solidity verifier.** The whole verifier (596 lines), against revision 5's sections 0 to 7,
in two slices, as line-numbered 0444 copies (`review-copies-sol-20261103/`). Dispositions are in
`review-qvm2/SOL-DISPOSITIONS.md`; the five raw reports are in the copies' directory. Every quote was checked with
Python as a substring of its cited lines.
* **S1, instructions** (lines 199 to 596): DeepSeek read it whole (`SolReviewS1DS`); Qwen read it in two parts, S1a
  (lines 207 to 373) and S1b (374 to 596). They raised notes only.
* **S2, memory, states and the transition** (lines 1 to 210): Qwen (`SolReviewS2Arc`) and DeepSeek (`SolReviewS2DS`).
  - Qwen's MED (F1): the verifier decides the equality of two byte strings by comparing their keccak256 hashes, which
    differs from byte equality only on a collision. Revision 6's section 7 now allows exactly that.
  - Two notes are rejected, with the text that settles each. S2 F3, about a header's section range, is one. DeepSeek's
    N1, that an assembly block is not memory-safe, is the other: Solidity 0.8.26's documentation allows temporary use of
    memory at the free-memory pointer.
* **In all: no HOLD, 1 MED and 14 NOTE, and no code change.** Revision 6 changes wording in four places: section 4.4
  names which DOT addition wraps, section 4.5 states SHLV's trap rule without a dead clause, and section 7 adds keccak
  equality and says that "never reverts" is about byte strings. The vectors were generated again (only the
  specification's sha256 in them changed), and the test suites and both probes were run again on revision 6.

**v20: the wording of QVM v1 revision 5 and QVM v2 revision 7.** Two reviews by different model families read both
revisions against the released ones, with the diffs, as line-numbered copies, and answered their briefs' questions;
the briefs, raw reports and dispositions are in `review-v20/`. Every quote was checked with Python against its cited lines.
* **First family** (`RevWordingArc`, Qwen3.8-27B on the Arc lane, 2026-11-04): of 59 quoted lines 54 are exact, three
  differ by one leading space, and two are citation faults (one wrong line number, one quote missing its line's opening
  clause). Accepted and fixed: revision 7's status paragraph undercounted its changes and its section 12 read as stale,
  and three wordings of revision 5's status and section 10, among them the bound, now 32 x (2^32 - 1). Rejected: that
  section 9's 89-instruction program has a 90-step trace (by section 6 it has 89, and the compiled transformers' traces
  have as many steps as their programs have instructions: 7,135 and 101,619).
* **Second family** (`RevWordingB-2`, Claude Opus 5.5, 2026-11-05): of 78 quoted lines 47 are byte-exact and 31 equal
  after whitespace normalisation, 0 mismatches. It answered all eight questions TRUE (one with a qualification),
  including the 89 steps the first family disputed. Accepted and fixed: a misplaced cross-reference in revision 7's section 7, a status bullet that
  under-described its change, and two sentences of revision 5's section 10, which claimed a program is as long as its
  trace (a trace may continue in HALTED, section 6) and that a compiled trace is "far shorter" without saying it is the
  steps to halt. Rejected: that section 1 does not state `D_OUTPUT`'s value, and that the bound is loose by one step.
* **In all: no verdict, state or vector case moved.** The vectors were generated again under both revisions (only the
  specification's sha256 in them changed). The sentence the second family found false, "a program is as long as its
  trace", was also in both verifiers' `@dev` headers; the lead removed it there on 2026-11-06, in comments only
  (section 9), and the suite and claims were run again.

**v20: tier 3's money rules (r17).** The dispositions are in `design-v20/`; every lead disposition below was checked
against the cited bytes.
* **The gaps and the design, by an outside model** (ChatGPT Pro). PQ-0246 found the seven gaps V19-O4 to V19-O10 in the
  v19 contracts (section 9). PQ-0273 attacked the design D1 to D8 against the release code. Of its seven findings, four
  were confirmed on the S4b code and fixed with tests that fail first (F2a, F2b, F5, F6), two were already true of it
  (F1, F4), one is kept as policy (F7, V20-O4), and F3, that D5 could reward the liar, led to D5′ (`S4-ECONOMICS-ADDENDUM-3.md`
  and `-4.md`). The scripts in its answer were not run.
* **D5′ and the S4c money rules, by the same outside model** (PQ-0285, answered 7 November; it read the S4b sources with
  the D5′ change as a patch, not the finished S4c code). It found no call order or alias that changes who is paid at
  the first claim won and settled while the receipt is LIVE and before `T*`, and kept D5′ and the three merge fixes. It showed that the text claimed too much: a false
  receipt nobody wins a claim against in time is paid (F1), a claim can be won against an honest receipt whose defense is
  kept off the chain (F2, V20-O11), and taint can cost nothing and can come after VALID (F3, V20-O7 and V19-O9). Every
  such claim in SPEC and here now says that the claim must be won while the receipt is LIVE and before `T*`. Its
  overflow finding (F6) is stated as V20-O12, and its fix, two bounds, waits for the next release, because r17 changes no
  code after its mutation run. Its two designs for the next release (F4, F5) are not in r17. The scripts in its answer
  were not run (`REVIEW-PQ0285-DISPOSITIONS.md`). v20.1 (r18) fixes its overflow finding (F6) with D11 and builds F5's
  free-stake floor as D12; F4, a requester-assigned recipient of `R`, is deferred (`S4-ECONOMICS-ADDENDUM-5.md` §A5.6).
* **The S4b code, round 1** (DeepSeek V4.1, read-only, on a whole-file packet). Fixed in code, each with a test that
  fails first: a settle event that emitted a literal zero, `unsafe` written after `close`, stale headers, and an unchecked
  split in `creditFee`. Stated in SPEC: that the equivocation deterrent is the free stake (V20-O2) and that the defense
  must answer within one turn of a game converging (V20-O6, from a finding its reviewer rated HIGH that is not a break
  of D4). While checking it the lead found a MED: `T*` left out the game's decision turn, so a decidable game could
  still be open at `T*`; it was fixed with a test that fails first (`REVIEW-S4B-R1-DISPOSITIONS.md`).
* **A second family** (Qwen3.8 on the Arc lane) reviewed S4b's test changes. Its slices on the money and the horizon,
  and a second round, stopped at its output limit without an answer; the lead checked the leads in their reasoning
  against the bytes and found no new code finding. No second model family reviewed the money code of S4b or S4c: since
  7 November the lab runs review children only on its own models, which ruled out the paid family used for r4.2 and
  r4.3.
* **The specification's new text** (the v20 text of `SPEC.md` and `SPEC-RULES.md`), read-only and in two slices, each on
  numbered copies, with every finding checked by the lead against the code (`REVIEW-SPEC-R2-DISPOSITIONS.md`). Slice A,
  Section 8.2 and its evidence, was read by DeepSeek V4.1: six wording findings, one rated HIGH (the discharge was stated
  without "before `T*`"), all fixed. Slice B, the rule texts, Sections 5.2, 5.3 and 9, the replaced release lines,
  Section 12 and the rest of the evidence, was read by a second family, Qwen3.8 on the Arc lane, in three children. Of
  its 18 findings, none HIGH, 14 are fixed, one had already been fixed, one was not true of the text, and two are
  declined. The fixes are to wording and citations: the equivocation slash takes only the free stake, `slash` refuses a
  zero-address beneficiary, `finalize`'s earlier refusals are stated, and one gas sentence gave the largest transaction
  for the wrong run.

**v20.1: tier 3's money follow-ups (r18).** The dispositions are in `design-v20/`; every lead disposition below was
checked against the cited bytes.
* **The code, round 1** (Qwen3.8 on the Arc lane, read-only, on copies made before the first compile;
  `REVIEW-S4D-R1-DISPOSITIONS.md`).
  Five findings. One LOW, that a comment misstated when a new reservation must keep the floor, was fixed in comments.
  The one MED was not true of the code: the test it named settles a corrupted receipt, and it passed before both of its
  mutants failed it. Two LOW were closed by evidence without change, and one LOW was checked by running the test it
  named.
* **The specification's new text** (`spec_s4d.py`'s 41 edits to `SPEC.md` and `SPEC-RULES.md`), read-only in two
  slices on numbered copies by Qwen3.8 on the Arc lane, with every quoted line and finding checked by the lead against
  the code (`REVIEW-SPEC-S4D-DISPOSITIONS.md`). Slice R18A, the stake, the registry and the bounds: two LOW and two
  NIT findings, all fixed. One of them corrected rule REG-10, unchanged since v16, which said a frozen registry
  refuses equivocation evidence; it refuses only `publish` and `onReport`, as Section 5.1 and REG-10a already said.
  Slice R18B, tier 3's dispute contract: two LOW and one NIT, all fixed, all wording: the order of the constructor's
  refusals, that a token refusing the transfer of `L` into the dispute contract still makes the winning `settle`
  revert, and that the burn address's credit is paid by `burn`. Neither slice found a fault in the contracts. Section
  8.2's measured figures were not given to a model: `spec_s4d.py` checks each against its receipt.

**v21: overtime reserves, the evidence rule and assigned watchers (r19).** The dispositions are in `design-v21/`; every
lead disposition below was checked against the cited bytes.
* **The design of the assigned watchers (D14)**, read-only, on numbered copies, every quote checked by the lead against
  the copy it cites (`design-v21/D14-REVIEW-DISPOSITIONS.md`). Round 1: the money paths (DeepSeek V4.1 on the TP4 lane;
  four findings, three of them blockers: the seat bounty had no funding, a seat that never checked could be paid by
  copying a public opening, and the bond's interface could not express the payout) and the economic bound (Qwen3.8 on
  the Arc lane; three findings: the stake share was measured at the draw instead of at settlement, the bribery bound
  left out the checking cost a bribed seat saves, and a short horizon voided the guarantee silently), with four findings
  of the lead's written before either returned and one more found later. All were accepted; one proposed alternative
  (paying only on the LIVE-to-INVALID flip) was rejected. Round 2 found four blockers and two majors in the second
  draft, among them that a checkpoint proves membership in the seat's own root and no computation, and that a game
  played before `T_c` could be copied with a fresh root; the third draft answers both by opening no tier-3 claim before
  `T_c`. Round 3 (Qwen3.8) found two MAJOR and one MINOR: both MAJOR were rejected on the mechanism and the arithmetic,
  one became a wording fix, and the MINOR (the case `k = 1`) was partly accepted. Round 1 had listed the beacon-bias
  bound as holding up; the lead found on 2026-11-11 that it held for `prevRandao` and not for the block hash the draft
  then used, so the built draw reads the header-proved `prevRandao` of a block at least two after settlement.
* **The watcher code** (`WatcherRegistry.sol` and `ReceiptDispute.sol`; Qwen3.8 on the Arc lane, read-only, five narrow
  slices of 90 to 190 lines after two whole-file reviews returned nothing at the lane's output cap;
  `design-v21/D14-REVIEW-R1-DISPOSITIONS.md`). Three slices found nothing that stands. The seats slice found one
  should-fix, accepted: `paySeat` took the revealed leaf from the caller, so a seat holding a root leaked before `T_c`
  could seal the public state-0 leaf and be paid. The reveal is now the state, hashed with the seat's own index as the
  game hashes its leaves; a new test and four new mutants pin it. The stake slice found that withdrawn watchers never
  free their slot, so 65,536 one-wei deposits fill the registry (section 9; fixed in v22). Every other note was checked
  against the code and closed without change. The lab's security lane then accepted the frozen sources
  (`WatcherRegistry` `beee7844...`, `ReceiptDispute` `7e05ddf8...`, `D14.t.sol` `49632256...`); the release's test run
  and mutation run use exactly those bytes.
* **The timeout reserves (D16)** (DeepSeek V4.1 on the DS4 lane, read-only, numbered copies;
  `design-v21/D16-OVERTIME-CLOCK.md` section 7). Six checks passed, including that the worst-case deadline equals
  `maxDuration` exactly. Two MINOR findings: a reveal on a converged claim checked the deadline before `Converged`, so
  it reverted with the wrong error (fixed in code, re-run by the full suite), and the review packet's rule copy used an
  old name for a timeout cause (the shipped text already had the code's name).
* **The evidence rule (D15a)** had no model review of its code. It was built failing-first, and its own mutation run
  killed 27 of 28 mutants; the survivor is equivalent only while tier 3 needs a bond contract (rule T3-1), so the lab's
  security lane made any change to that binding a trigger to repeat the run.
* **Outside model reviews** (ChatGPT Pro; dispositions in `design-v21/`). PQ-0294 reviewed v20.1's dispute game, the
  adapter, the bond and the rules against r18's code; D16 builds its Design C, and its three-way impossibility, its
  count of calls a guarantee needs and its bound on a censor's gain are in Section 12 (V20-O11). PQ-0298 reviewed the
  specification and the roadmap text. PQ-0306 reviewed the cost architecture of the classifier experiment and corrected
  one of its paired claims (`design-v21/REVIEW-PQ0306-DISPOSITIONS.md`). The scripts in the answers were not run. These
  are model reviews, not audits.

**v22: the money split, metering, the seat pool, recycled slots, tier 3D, the beacons and completeness (r22).** The dispositions are in `design-v22/`; every lead disposition below was checked against the cited bytes.
* **Outside review PQ-0321** (ChatGPT Pro, the watcher committee for v22; `design-v22/REVIEW-PQ0321-DISPOSITIONS.md`).
  Pro read only the question, not the code. It agreed with the public draw on L1, the EIP-2935 route for old blocks
  and a Chainlink VRF v2.5 adapter on rollups. Five of its points were adopted into the paper, among them that an
  unavailable watch must not become VALID or pay the attester because `T*` arrived; that one became D1. Its rank-1
  design, a fine for a missing commitment, was not adopted: here a seat commits only when it finds a fault, so the
  fine would make every seat commit on every receipt. Its point on the header index led to
  `test/D3RecordedHeader.t.sol`, two real Sepolia headers. A read-only DeepSeek V4.1 check (`PQ0321Check`) read the
  rest of the answer for contradictions. The scripts in the answer were not run.
* **The D1 design** (`D1FailClosedReview`, DeepSeek V4.1 on the TP4 lane, read-only; all 46 quotes match;
  `design-v22/D1-REVIEW-DISPOSITIONS.md`). One BLOCKER, accepted: `complete` accepted a draw made after `T_c`, so a
  committee that could never commit made the receipt VALID; `draw` now refuses with less than `C_min` of the
  commitment phase left. Of five MAJOR, one was accepted (the capture bound is stated for the liar's whole share
  across its addresses, not per address), three in part or as wording, and one rejected (seats are computable before
  the draw). Five of six MINOR were accepted in full and one in part, with four new mutation rows and new tests; all
  three NOTEs were accepted. It reached one of the lead's four sealed pre-findings. The note's withholding table
  (section 7) was read again by Qwen3.8 in two slices (`design-v22/D1-S7-REVIEW-DISPOSITIONS.md`): every item held,
  and two refinements were adopted.
* **The D1 code** (S5RevA and S5RevB, Qwen3.8 on the Arc lane, read-only; `design-v22/S5-REVIEW-DISPOSITIONS.md`). Of
  52 quotes, 50 are verbatim and two are faithful in meaning but not verbatim. No MUST or SHOULD; one NIT accepted (a
  documentation point: the registry relies on the dispute contract's constructor to keep `C_min` below the commitment
  deadline) and one rejected on the code. They reached five of the lead's eight sealed pre-findings and the code fact
  behind a sixth, and added one, that `closeWatch` freezes completion. The review checked the code against D1's rule,
  not S5's tests.
* **The beacons (design)** (`V22DrawRevA3`, Qwen3.8 on the Arc lane, read-only, blind;
  `design-v22/BEACON-V22-DESIGN.md`). One MAJOR was adopted and became part of T3-25: a withheld VRF word followed by a
  new request is a re-roll, so a receipt makes exactly one request and the no-seats state is terminal. A second MAJOR,
  on EIP-4788's ring, was rejected on the EIP's text. Two MINOR were adopted: an unfilled history slot gives
  `BadHeader` throughout the late window, and whoever funds the VRF subscription can withhold too.
* **Metering (M1, M2; design)** (`MeteredTraceReview`, DeepSeek V4.1, read-only; `design-v22/METERED-TRACE-NOTE.md`
  section 7). Three findings were accepted: a prefix claim needs `1 <= h < steps`, its id binds `h`, and `PADDED`
  states a fact about the proved prefix only. Of four MAJOR, one was moot once `h >= 1`, two were rejected on the
  money path (a padded respondent's silence voids the receipt), and one, that a padded receipt with a correct output
  ends INVALID, was kept as the design and is now stated.
* **Tier 3D's tests** (`T3DReviewR3`, DeepSeek V4.1 on the TP4 lane, read-only; `design-v22/BUILD-NOTES-T3D.md`). It
  confirmed that every mutant a test claims to kill is killed, and found one gap: no test defended an eager claim with
  tier 3D on. A test now does, and another shows that a deferred id is refused with 3D off. Separately the lead found
  three of the tests failing on the unmutated code, each because an external view in an argument took the next
  `prank` or `expectRevert`; they were fixed before the release's run. The review read the tests and had not run them.
* **The specification's v22 text** (read-only claim checks against numbered copies of the s6 sources;
  `design-v22/spec/`). The rules (`V22RulesClaimCheck`, DeepSeek V4.1): 116 statements OK, 4 WRONG and 1 UNSUPPORTED;
  every quote behind them was checked byte for byte, the four were corrected, the fifth was supported by the lead's own
  check, and two notes were adopted. The prose (five slices, Qwen3.8 on the Arc lane): 25 edits checked, 4 changed. The
  edit modules were then sealed, and `check_edits.py` applies them to the frozen base cleanly (rules `1d506cde…`,
  prose `6e3750be…`). A third sealed module (`0cdcfec4…`) adds one paragraph to section 12: the deployment rule that
  `unbondingPeriod` exceed `(delta + 256) * blockSeconds + C - cMin`, because a watcher that weighed in the draw is
  seated even if it has withdrawn its bond; `check_edits.py` applies all three together cleanly.
* **The game model** (`design-v22/GAME-MODEL-REVIEW-DISPOSITIONS.md`; Qwen3.8 and DeepSeek V4.1, read-only). The
  exhaustive model of the dispute game was read against the contract. One MAJOR was adopted: the model now enforces
  the contract's converged-reveal guard itself instead of never generating such a reveal. The rerun's results are
  byte-identical. These are model reviews, not audits.

## 7. Documents

* `SPEC.md` is the specification; `SPEC-RULES.md` is the numbered rule list (SIG, REG, HUB-R/S/M/D/E/X, BND/P, RE, T3 ids).
  Section 5.3 describes `AttesterBond`, Section 8.1 the dispute game (rules RE-1 to RE-12, including what r3 got wrong and the
  measured gas), Section 8.2 tier 3 bound to receipts (rules T3-1 to T3-26, HUB-X1 and HUB-X4 to HUB-X8), and Section 9 states what the stake
  does and does not guarantee, and Sections 8.3 and 8.4 summarise QVM v1 and v2. Section 12 lists V15-O1 to V15-O8,
  V16-O1 to V16-O3, V17-O1 to V17-O5, V18-O1 to V18-O4, V19-O1 to V19-O3 and V19-O9, the v19 items v20 closed, and
  V20-O2 and V20-O4 to V20-O12 (v20.1 closes V20-O9, V20-O10 and V20-O12 and narrows V20-O2; v21 narrows V20-O7 and
  V20-O8 and gives V20-O11 a bounded overtime; v22 narrows V20-O8 again and states the VRF operator's trust as its one
  new open item).
* `qvm/QVM-SPEC.md` is QVM v1's normative specification (revision 5 since v20; sections 1 to 8 normative); `qvm/qvm.py` is the
  second implementation, `qvm/qvm_mlp.py` the compiler and integer forward pass, and the generators write the vectors.
  `research/QVM-SOURCES.md` pins the gemmlowp and TensorFlow Lite sources its arithmetic follows (copies in
  `research/upstream/`). `review-qvm/` holds the three review rounds verbatim, their dispositions and pre-review hashes, and
  revision 2 as reviewed. `mutation/v18-work/` holds the development mutation runs and their runners.
* `qvm2/QVM-SPEC.md` is QVM v2's normative specification (revision 7 since v20; sections 1 to 8 normative). Paths inside it are
  relative to the design tree, `paper/v19-design`.
  - `qvm2/qvm2.py` is the specification author's reference, `qvm2/test_qvm2.py` its tests, and
    `qvm2/gen_qvm2_vectors.py` writes the vectors.
  - `qvm2/QVM2-DESIGN.md`, `qvm2/INT-OPS-RESULTS.md` and `qvm2/NOTES.md` are the design notes.
  - `ibert_int.py` restates I-BERT's integer GELU, softmax and LayerNorm in Python integers. `check_ibert_int.py`
    replays them against a float reading of I-BERT's code. Without the third-party file `upstream/ibert-quant_modules.py`,
    which is not shipped (see `qvm2/NOTES.md` for its commit and sha256), it prints "not readable" in place of the hash;
    every other line equals the design tree's run.
  - `qvm2-proto/` is the prototype of the instruction sequences that section 9 describes. Its check reproduces its
    recorded output byte for byte.
  - `tiny/` is the tiny transformer: its contract, the three authors' code, the comparison and the fixture generators.
  - `review-qvm2/` holds both review rounds' dispositions and round 1's raw reports, and the `review-copies-rev5*` and
    `review-copies-sol-20261103/` directories hold what each slice read. `mutation/run_qvm2_ref_mutants.py` is the
    reference's mutation runner.
* `review-v20/` holds the two wording reviews of QVM v1 revision 5 and QVM v2 revision 7 (section 6): both briefs,
  both raw reports and both dispositions. `v20-evidence/` holds v20's measured evidence outside the suite (section 1.5).
* `review-v17/` holds the v17 design note (`T3-BINDING-DESIGN.md`) and the three v17 review rounds verbatim, with their
  dispositions and pre-review hashes; the line-numbered copies each round read are in `review-copies-v17r44-20261102/`,
  `review-copies-v17r45-20261102/` and `review-copies-v17r46-20261102/`.
* `design-v20/` holds the record of v20's money rules (section 1.6): the design (`S4-ECONOMICS-DESIGN.md`, D1 to D8), its
  first four addenda, the merge plan, the S4b and S4c build records (`RESULTS-S4b.md`, `S4C.md`), round 1's review
  dispositions, the S4b full run's survivors, the sizes, the gas comparison, the mutant catalogs (`MUTANTS-S4B.md`,
  `MUTANTS-S4C.md`), and the dispositions of the specification's review and of the second outside review
  (`REVIEW-SPEC-R2-DISPOSITIONS.md`, `REVIEW-PQ0285-DISPOSITIONS.md`). Since r18 it also holds v20.1's record
  (section 1.7): Addendum 5 (D9 to D13), the build record `S4D.md`, `SIZES-S4d.txt`, the mutant catalog `MUTANTS-S4D.md`,
  the failing-first receipt `FAILING-FIRST-S4D.json`, and the dispositions of the code review and of the specification
  review (`REVIEW-S4D-R1-DISPOSITIONS.md`, `REVIEW-SPEC-S4D-DISPOSITIONS.md`).
  `SHA256SUMS` hashes each. Paths inside them are the design tree's, `paper/v20-design`.
* `design-v21/` holds v21's record (section 1.8): the design notes of the overtime reserves (`D16-OVERTIME-CLOCK.md`),
  the evidence rule (`D15A-GAME-NOT-TAINT.md`) and the assigned watchers (`D14-ASSIGNED-WATCHERS.md`), the watchers'
  bound derivation (`D14-BOUND-DERIVATION.md`) and its three check scripts, the beacon note, the build notes, the sizes,
  the dispositions of the watchers' design and code reviews and of the outside reviews PQ-0294, PQ-0298 and PQ-0306, the
  specification edits (`spec_v21.py`, `SPEC-V21-DRAFT.md`), and the records of the two experiments v21's text cites, the
  classifier run on QVM v2 (C′) and the devnet run of the dispute and watcher processes (A′). `SHA256SUMS` hashes each.
  Paths inside them are the design tree's.
* `design-v22/` holds v22's record (section 1.9): the integration plan, the coverage map from built behaviour to rule
  (`SPEC-V22-COVERAGE.md`), the design notes of the seat pool, recycled slots, metered traces, the beacons and
  completeness (with the pool's two check scripts and the prefix claim's), the build notes of each research tree, the
  review dispositions (the outside review PQ-0321 and the D1, S5, game-model, rules and prose reviews), the
  specification edit modules with their checker, the independent tier-3 suite's classification, and the sizes.
  `SHA256SUMS` hashes each. Paths inside them are the research trees'.
* `design-v181/` holds v18.1's design notes (`DEFENDER-PAY.md`, written before the code, and `R9-CONTRACT-CHANGES.md`,
  what was built and why the first stake design was dropped) and that dropped design's dispute contract, not compiled;
  `review-v181/` holds v18.1's review, verbatim, with its dispositions.
* `research/RELATED-WORK.md` tags each claim `[V]` or `[C]`; `[C]` items are leads, not facts.
* `product/PRODUCT-DESIGN.md` labels every statement built, designed or speculative and is not published on the website.

## 8. Hashes of what was measured (sha256)

```
99282a18dde3f8c473bb34424bc43f8908c4422f7ab43f20379e1771cf4353d0  SPEC.md
61dff020c753482d57d22d70930d22755f77e1ee0ff8c122058954dc71971300  SPEC-RULES.md
61219107788304f72f14de4f4cea1ff865e441cba0ee0257a0d5f9a616f29083  README.md
2a6314a74ef528ba0047f5dcaae8eeb638e8ec478af3305435d56067c108b3bb  vectors/vectors.json
208f429f900f4f34a531b573f691e6bef4a5a1f7769cb8632091ec0bad2aeee6  ref/cif15.py
b881bea083517899fb01bb049528812aaa93326200afb43031650c96ad4be934  ref/gen_vectors.py
150fbefd3f5014bbc5e176f07d457823d9b377cb9a1a45cf2d24f1583dab1476  claims/CLAIMS.json
bd630bf3303959046f1f051fab4a464cc0242a4a19d17227ff8757812534f8af  mutation/RECEIPT.json
ceb3e1a8be24978ac4d1c797e43b2751991064433dffc8b804ad0cc57a21401f  mutation/RECEIPT-indep.json
261d8681c8f11fb3df82954b982f993084d0ef15231d032a51b15d6160127ff6  mutation/run_o4_mutants.py
7d3af9e691e9b2e2ed4157026f427c47aa80576463ec99412be8be60b0d1b56d  mutation/RECEIPT-o4.json
1ce258596af855f8c231357f44acbc6aacca2690d504715c8a454aecd9fbd228  mutation/run_r69_mutants.py
1b56a83992c6bb0314289b6ced65d997314ec9be44887086bd878af52f6cf2dc  mutation/RECEIPT-r69.json
0a41ab51aea898376e83eac8fff6a47d9a8881642deae61df4235acf872fc4d6  mutation/run_r70_erc8004_mutants.py
12be78fd1d744a20dadeecbbced8f53d7d590dfd7efca1d604471c612665b184  mutation/RECEIPT-r70-erc8004.json
9968697ac9a0f7e7030a83d819885ff43c55f58cd22a6fbe62e9b2a551606a8f  mutation/REF-RECEIPT.json
62faa84b069e0baa4005155972f577ff4d8106302a3e937efe436cf70b5c66a9  mutation/run_v22_series.py
d91879497496edfac0bc9fc9b2ed85e400caf8a3276ace05eaf45954754127ca  mutation/ROWS-v22series.py
0539a4a36674560b2457900f2cace127da1352f9dc949b2557ddcb2218099201  mutation/run_mutants-run18.py
95070e05f500cc87fe6185b4eecebbf05b34f5417db829f3685217a0215f583c  mutation/run_mutants-run19.py
1f3548317d17f98b07772cdae2ee9bbfb61f63e007c776793d4ff2eedbedab46  mutation/run_mutants-run20.py
4cc2d60df9b00329356cfe48344f000a73b98d4b84d37795610eec711f46fb3e  mutation/run_mutants-run21.py
d2b6dae08852792a2221fe533d3d418db0d7ae679613903aae6563227d4b2109  mutation/run_mutants-run22.py
d2b4b7d02dec7cdcd4b46962163e5fd94c1cee22779f6709c5d391e9ea590112  mutation/run_mutants-run23.py
92a7d4a75c05d1d63d98177c100733342ef962b3a865d6868f96edbd85b65a07  mutation/RECEIPT-band-payees.json
41da1fcfc3845998b56c2fc4ea967a422f647c3f0e0b40b297adbf3b0c77933b  mutation/RECEIPT-band-payees-indep.json
acbd71b8f1510709ebdd0c4545f5242b22e125e270b2d6c755708f754ecfd8f1  mutation/v21-parts/MANIFEST.sha256
35d2d55ad216cf00fcbbb6613bd4a467b04774a0b9cd3d8db0819e94b77fa7d4  mutation/v21-parts/pin-v21-mut.sh
9df7573d2cff72ba3b59816855a14f806e70daaf8d3a70fb249a40c1ecad5a5f  mutation/v21-parts/run-v21-mut.sh
d3eaf20d56f1e7112ff69a46141a30f38aef2e083e3bf11bdca6143193854674  mutation/v21-parts/merge-v21-mut.py
7083b8950d2eb98151e7cc5eafdc6c11cb2567bc6c9ed08a3145121db091bb86  mutation/d14s/RECEIPT-d14s68.json
1682b5c2b1fa31f0f3848977312d2bd0a5b6a4299bd7cacf27656bbee419b169  mutation/d14s/MANIFEST-d14s.sha256
6147f3b37d749ac9a328bac9f82f74dff52801563eb6872a3cc30209191f5f3e  mutation/d14s/d14s68.log
0bb1cb6802c2f964b3062f9017be69e5d5aae7689d2444862454039a48b18414  mutation/d14s/run-d14s-mut.sh
e5080a3c456a7cd33bccb5f3e1cad74c8607b077e0bcf69516acc4bb5ba2d343  mutation/d14s/SURVIVORS.md
9a079c47cc9670c6d5d579739ccbf552a61ef3e4713d7185280acf1d33d835c4  mutation/d14s/d14-only.txt
2774b88269a7f7aeec8e39bab03141da31fdf4e1c6d9ae28ef2b916a09d07bdb  mutation/run_ref_mutants.py
6b4a034c2359e4c2bb8f4238a5bacacd787255a4cdd3b90992f429a4c88fe988  product/PRODUCT-DESIGN.md
ac68442cb2b0486481c0431cd6151fca7149ff4dafb2cdb1b7d6a0c2dd69f1ae  research/RELATED-WORK.md
bc6ab6ef9c1380f8ef13d1ccb133446ed415b74ab7a8da25643691dd72b4c024  qvm/QVM-SPEC.md
172a51debf7ae88e9a1a7f0807275d3075b9a0993417667580a028fdbb7863fe  qvm/qvm.py
5900a718cea469c6d428173287f53311734da9f02f2e075f0d7cd993d0d1f129  qvm/qvm_mlp.py
27d807d24b7c03babd5f83a05155edcbe56abe364f55e6b9a2e383cfcf2ece0e  qvm/gen_qvm_vectors.py
37b82a0d74a075e2f0fd93ea9cb2e80da3c1d281cca2079415b32877f6d3fc06  qvm/gen_qvm_digit.py
41fd7bbaa76fd7ad41651f06327305d1546051a32dd5c443fb9e45f8ab1f84d8  qvm/test_qvm.py
5a9dd1076f248f81ebdfe6774f67ac101a118ffa688893911e6aa9030a3336e9  qvm/train_optdigits.py
83c4182d1ee61011d8bea769708b02b3c01b9be34240e58843af34f2c341f6ed  vectors/qvm-vectors.json
a2c1a459dedeae89d24c9c739db53ebd0cbc5bb1bd23a33c819036e0a7ea245e  vectors/qvm-digit.json
816be66e54b9922050ce18eb91ccdf7f3c575e58144c60240df887c600756105  vectors/optdigits-mlp.json
51786f0f31d77f011342a23a91cc4c982554f8e0b3b355a00b84c07c8605f009  data/optdigits/README.txt
e1b683cc211604fe8fd8c4417e6a69f31380e0c61d4af22e93cc21e9257ffedd  data/optdigits/optdigits.tra
6ebb3d2fee246a4e99363262ddf8a00a3c41bee6014c373ed9d9216ba7f651b8  data/optdigits/optdigits.tes
3fd89f7ddb6d662c5f7e19fbf4052b69660dfa854c38b8deeba09a1b8fac0962  mutation/QVM-REF-RECEIPT.json
dea42b1a2cc18e8a956dfc4b2a7133d8354e700922f46fadde7026e28eb0dc85  mutation/run_qvm_ref_mutants.py
8a27d790d9e4d770524cd630626a4376f5d430cabfafd424d3ed0b623eb1be6a  research/QVM-SOURCES.md
deea44ad7f0037bd459253933ab689da54e3af056c236f7d7eac574d9fcf86ea  design-v181/DEFENDER-PAY.md
927164c4c459cdb576be7913d229c75c66f589e70021f3cba3b6e2e17e6162e9  design-v181/R9-CONTRACT-CHANGES.md
cc931ebd8e33f3da4d0d714035e3c62fd504a5f3665a168c0899fa62987063fb  design-v181/ReceiptDispute.hold-design.sol.txt
75db74a4946e723efabe0601c4ff5fc026705dfd2a44bdcd91f012f033aa4de1  qvm2/QVM-SPEC.md
2929189d539367f524752581df6842ecd5d998f238a649da05c458499d5b3999  qvm2/qvm2.py
e80f7edecbe13d729d550916ba28c01dadfa49904ba44c3f7f15d5d8e33dd341  qvm2/test_qvm2.py
1c13c3a882a87cd9961705c02aa72e37112d7594951dacf1d3d46227e0df45a4  qvm2/gen_qvm2_vectors.py
46c14b447be7fe1c6f3da35567fbe01ef52687187f855635a5664521022b2afe  qvm2/QVM2-DESIGN.md
19a294a0ba6a6800d668213c13bae02c9b6b018c1e5c377dbf46309e750aab8f  qvm2/INT-OPS-RESULTS.md
d5d81d56497cad7ef3029bf19fda87bffacfd0e33aeca7ccf4b87125aa16e2a5  qvm2/NOTES.md
ff2befce41afe2ebc82280141372c3250716a781c8f66047db5ab59a74638f90  vectors/qvm2-vectors.json
983f0d0ffedcd52d938b55dd0041d6084672ab0538b826e28883ccaae58f9976  vectors/qvm2-vectors-columns.json
59ba1e4cb9bdb940f49c6cb6b0cc9ee788af3eaa2ec8bb271a57313feda0e5dd  vectors/tiny-dispute.json
65568c7fefc9da24fe8b5aa757e56060f43ffa9fb4ba181a7f79a626bcc0a6ea  vectors/tiny-dispute-mid-RECIP.json
7fd6dad83961029ed759accd65c0450cd6c861de133b570470ca0eb91c50fad8  vectors/tiny-opsteps.json
d097ac470e1d7dcc83839b065375b0177a7fad31473c576ef81b0b534b4c3532  mutation/QVM2-REF-RECEIPT.json
da563c7eb05e4645d3c74d2853dba1967d57dce3711e054ecc67dbb001b37982  mutation/run_qvm2_ref_mutants.py
9f3745d6825b156bf21c728be5b2a11013bb5332a9a558cccc6d12e136690129  ibert_int.py
3befc11f6c7f65583adf801cfbc53650d50db9f96e69f0ad1467aea116aba498  check_ibert_int.py
e4454ce43d61fdcb5049ff7a555f699b2aff71851081be8871f3a9ea9a9e6948  qvm2-proto/programs.py
cf4806806c4b7be9885ddcca19e45a74fcaa985e4b45d7132013ca3fc5782e05  qvm2-proto/qvm2_prims.py
b259dd8b0b6709aab07fc0cafc114e5c660e831ab258e7042e269b1cd81abdad  qvm2-proto/check_qvm2_proto.py
446b46843992b6468e3c2f3e30e53c21217234b9cefa13de8519a3514be154b4  qvm2-proto/QVM2-PRIMITIVES-RESULTS.md
34a703a5714bca3a5b90b93de50fc9b9f285ff439255a59cd282c525003e4675  tiny/TINY-INT-SPEC.md
63b97198d181d44b38848ec78f070a21da4ade4231b5f28f709e47c6c26a0d4f  tiny/COMPARE.md
70686702e0100862693edc145825abd4d7585ec84af1b6091a70c716560ba094  tiny/COMPARE-RESULT.json
25a986bb35edfa171ae623e3a36c024bcf6c7c93bc1c8595706e2d076ff70cfb  tiny/compare_three.py
d079e6f5a9447ed4fba1c7987bd6f19360a4a78b2c4b061f9f8d08316f3bb6e5  tiny/gen_tiny_dispute.py
b37eadb114f1691673d6b884a58a4f19db2e57369ce031edc557126491ce8ee9  tiny/gen_tiny_opsteps.py
fd6deb6a82f594a68ed659e8b7ec9ce5638322160a4cfd83d7ec84b0ba871e35  tiny/model/model-int.json
05006a896d48f408679561f3795a43cfb998d386e3a45afa70a0ea2d6a11c213  tiny/model/test-set.json
fb7482c830e30443383e7e18acf4c0da530b8e7ef4283c81bf89488bb43739f4  tiny/model/int_ref.py
52243f1f02997c1938a75608782228dae651d7e9ba195a1612fbf85bb763076a  tiny/model/quantize.py
9c354ab654fc8027fa1729a9d232e8350606244a059385f812fd43500fad30b7  tiny/model/train_float.py
c3f9c110c6efa11020f60976275656a5d93505ebf8f9fb63b0a1c8c5d5645eca  tiny/model/task.py
86307653e9fd30de19ff613ccd69a4157a07c3d8f60e68a274f6d11979ee772d  tiny/qvm/compile_tiny.py
da3fbae1d92955d9db63841a803c90acf3e91e887a29e14945e130d7d66e1f5f  tiny/qvm/run_tiny.py
53bd901aa9a148c00d5c185ee6062ecfb1adf119e41d0b8e8a9110c41458aa9d  tiny/qvm/spec_oracle.py
eacd03744aaabb98cee29d8cfa4bdf0f3cb99c1f1cd3dfbc49455f5a631bcdcf  tiny/qvm/test_tiny_qvm.py
613e0923b354011b689fe58888e908b3dda6ae24f451f7836f29cd1220c22a9f  tiny/rangerec/check_range_record.py
090b1e4d4662d49559849fd992055e32e6d3d04262662964c0e0ae2611907ddc  vectors/small-dispute.json
221f8d8250055f3e80f05f44171d4e68e7820941ce50553523dc99208cce2d58  vectors/small-dispute-mid-RECIP.json
43b19ac5ed3e351448d5ae439d69991302a0a3f8752bb11b1d4e3fb735f542d1  vectors/small-opsteps.json
fa19d668957606562d7226232d04726173bc2dadaaec67b4368e440433bac95d  v20-evidence/README.md
26ad6671a7dbbc6f3dd5096a45ae135375af0741ac5d0f7652d881ad2d4bbe5d  v20-evidence/s2/S2-VERIFIED.md
452b17d1fc007bbf5ed88bfe75aedc4852eeb475c3dd36d25615e9c57185f527  v20-evidence/s3b/RESULTS-S3b.md
8b961d13f402a02e8839099c9409991f5c9765534d568c24b8004d9154c2a55d  v20-evidence/s3c/RESULTS-S3c.md
42ffb0b3e1af3ef02a9fe6aecf6ace1f52a0c390d316e8117cd4311e1aecc5a9  v20-evidence/s3c/SHA256SUMS.txt
455b88f5077625bea83f5e378e48763361b0c6cb83026dcc54aa0c92fce2e535  v20-evidence/s5a/RESULTS-S5a.md
e5f6174c15d21b43e42e1cd82d07d78e48e66918913a0b4b49ef975894758cd0  v20-evidence/s5a/S5A-VERIFIED.md
92dcdb084867f6464a6a3de0174a808d9b23772a4325e8cfd107c158c9ad7af1  v20-evidence/s4a/README.md
cafb821288afc6666dfb469dc7d9c5f5bc377bc9071a7668d8826f81ea0f0bbb  v20-evidence/s4a/S4Gaps.t.sol
f821206d37ef0c03500ccdeb57e5bfbe169653cc0e63183c81056f6569dc3a5e  v20-evidence/s4a/forge-output.txt
9bd7e6477d1f3ab9e873fe5c587966bf201383a3c16625a60fa7e22c1915ec10  design-v20/FAILING-FIRST-S4D.json
f4fcfbe5d4e461174b898bd56aa73ae0b6e62bcfb0193035c81789d3609dddbb  design-v20/GAS-S4C.md
a7edc58b511b56ff4947fcf1de7781fd06205ae8a0b98cf1ad1828812c6fb7d7  design-v20/MERGE-PLAN.md
2c02e8c279c82d109fc324cc660cb9aa236000f9d01d5d9eb6e97eb0c82709fe  design-v20/MUTANTS-S4B.md
7ff60aa2452de998d04b3947629f5f5d1712e5c2c005aaaadb696939109af3be  design-v20/MUTANTS-S4C.md
bfb9798a2b790a4a58426b55e5f0b57720686911fe21b969007aa679c0de48b2  design-v20/MUTANTS-S4D.md
b5000bca729944be51b115a8f8f92a7114908bdfbe93380eb72854b1124f11f4  design-v20/RESULTS-S4b.md
9a65cb512347674238f504dfc47b26a71af20fe0c25f68a1d067ff1becae3f66  design-v20/REVIEW-PQ0285-DISPOSITIONS.md
c6d039a2ff20675b61885ec41fe539e7e865c0678a99085c0f21e6e4fd35a1a9  design-v20/REVIEW-S4B-R1-DISPOSITIONS.md
c58d2c063eac9eecbaf556f91d7e3c1c592488f8b0372860c89eb771379aa7a7  design-v20/REVIEW-S4D-R1-DISPOSITIONS.md
f0812ce4098692f11b093deb89714703ecb2e5be8ac21a4fc6de7f377c7293f3  design-v20/REVIEW-SPEC-R2-DISPOSITIONS.md
85fa8cff2ebbff2310c70e18ff8ff560c62e9213b5819d20647d7fe376694526  design-v20/REVIEW-SPEC-S4D-DISPOSITIONS.md
430385b75210c287b9464ebcef121bc882b3079ccf285dde4aa073e1d67bd4c2  design-v20/S4-ECONOMICS-ADDENDUM-1.md
8a700998f8a63035dbde15fb421dd2100a29bf62fc0b583c83c8d13134759206  design-v20/S4-ECONOMICS-ADDENDUM-2.md
f3c7a13dd4fe9ed937c646af3a8ace4aab0ea30e5262473be12e1c07788fcbf5  design-v20/S4-ECONOMICS-ADDENDUM-3.md
ff1354d4b142aa5a77e2449818cbd0a8961ac08ac9c2b618b4b5dd2321e259ef  design-v20/S4-ECONOMICS-ADDENDUM-4.md
2e7112c13bd2aa73503f9067aab4298b730c1e5b3dbee0b5a83642a0a086943a  design-v20/S4-ECONOMICS-ADDENDUM-5.md
f95d47408d146a2208916158de54a46049bd6df813380964a2a8607de760459b  design-v20/S4-ECONOMICS-DESIGN.md
c4e0f47d37f8b60c5468711a096c07c25791f6e12ddacdf0d2fa773f2366bd2f  design-v20/S4B-FULL-RUN-SURVIVORS.md
d8a606e9b312ff5d85ba9eb5a553695e3992d8f0a93f99214feb0c7efa16fc04  design-v20/S4C.md
3b9e916b6209935eeffc724c08bf51eb29230e36d5f488f58a08c5bf7c1694fe  design-v20/S4D.md
a5bce982fca897583cdef3de5304f6b833a640fa8d8276636063faa119b682c0  design-v20/SHA256SUMS
3ea01b63c2b1438953a0f261845db8df498e131241c889b7281f8bf26f7b03c7  design-v20/SIZES-S4c.txt
771b622964333c03261744db6b2840c3c3aa689d87474b6b42b722db19b35a22  design-v20/SIZES-S4d.txt
3c0a732d71f28598c563c3a32d403a0264998cd72188a7f3428196456fcd664a  design-v21/C-PRIME-EVIDENCE-SECTION.md
26cc1fade8913a60e95da5be76576f07cde0d112b6f41f46462f637226d0a1ad  design-v21/D14-ASSIGNED-WATCHERS.md
24d1528addfa78072e114c66d0c8aa7c4615a04ea74644a37a79296e7a93d528  design-v21/D14-BOUND-DERIVATION.md
927034e0136bb27a03c46c57b0c402c90af6ed7c091a83987a79d2a8e43d0bee  design-v21/D14-BUILD-NOTES.md
8bf2268daec341f82f95ef7364f268ec21c97f1dc78cdf0e4f7ccac17a7bf4f8  design-v21/D14-REVIEW-DISPOSITIONS.md
a9a76606fa40d81da759404209e8ce943ece9a2916c8715047e315c4419e6c77  design-v21/D14-REVIEW-R1-DISPOSITIONS.md
1902987295492a8ea9d3601a67f406d4faa29cd1625dc2da743acf50ab1cc220  design-v21/D14C-BEACON-NOTE.md
bac4c4a6519a880b859679045e2b909140bf1f6b9b4e7a9a953ae1039043fae4  design-v21/D15A-GAME-NOT-TAINT.md
c6fee1d9fe736f28d4b1989c46b18ebcabfa75d2eecabae5646886a72131b3a3  design-v21/D16-OVERTIME-CLOCK.md
9f824dfd1ae3547d3345031132803bea2295aafad9d0df89ce9d91863f29782b  design-v21/NAMES.md
946db403201cb99205cf42b9130a020d9811cad21d2d1ab75b7c158e4e4e89f1  design-v21/O8-LEAD-SELF-REVIEW-20261109.md
6ed10db83c1ae7fddb024f4b239e277afba8ce20a948d925b5296cbda37d3c49  design-v21/RESULTS-A-PRIME.md
300dae288e8da22f66b8a12fdc5725434be907f989b0003ff95b94e0dc71ab82  design-v21/RESULTS-C-PRIME.md
0cdcb09ab39c5571cfa041464f4e1c20b1f3467fb916ef5efba33e410489a891  design-v21/REVIEW-PQ0294-DISPOSITIONS.md
03024122d337508eadf0efb0a8142badde6f947b288589709f67400cc8e9f027  design-v21/REVIEW-PQ0298-DISPOSITIONS.md
280c513898cbdbd35ea97b65307b941da25267e57a707a5842bc7b2d3bbf0877  design-v21/REVIEW-PQ0306-DISPOSITIONS.md
455ed789e90febce04ea1e31cbbe5fee438e71156c7da593926e03e61e2364d6  design-v21/SHA256SUMS
f97865b74f13e4cbcd4f035e1a45215c22e4280b3f28d596793156a38f8ff780  design-v21/SIZES-V21.txt
5c995620e9c096cd007af3111d3def12b7e53d3a4fd21e13972e38d12a66ddb0  design-v21/SPEC-V21-DRAFT.md
20bb260203258c6b075d3f573ec91f129d0f8c38a8e4dd13eb32d8015f84a5d4  design-v21/o8_bias_check.py
c0dfdf17d7e798639de7332f4747dcd19a5a071049e5052d448efae063b7ca39  design-v21/o8_bound_check.py
339cab12395daeb34c85e41f3a797d199e4a467771d10a4490e97a1c05fdab54  design-v21/o8_draw_check.py
14b4130554591f2cbd853eb001eea66e1a9f996affd9d22f06bb6c7acc9c6e05  design-v21/spec_v21.py
af4c5455368c98d4d85c6352423e0592307e3b32858b3b9005f425acb528a8b0  design-v22/BEACON-CHECKS-NOTE.md
9ff7396a2e4211ede2e8d0754f785fc471c903d771152582d649735a4e84a310  design-v22/BEACON-V22-DESIGN.md
589bba8ca76221788b21d17fff2fcc61fb3bac042b123cf6bff06279cbc4dd17  design-v22/BUILD-NOTES-M1.md
8e3d469a0fc25d90d5d913c84509f675240b55f47d5c7b3985c1132dcff406e8  design-v22/BUILD-NOTES-M2.md
ed13d8fe8c9483549590dd1481bd0d0e882e88701127b9e1d79b39f95f796966  design-v22/BUILD-NOTES-POOL.md
e65343abd6d153c6d85ba8ad8802936c77a19615b3a37d433b8f1c9ba80f2a2d  design-v22/BUILD-NOTES-S1-SPLIT.md
e0c29a91366c944d2c8cd613da48643071ccf4205071b3d9a2bc59c09852b5c2  design-v22/BUILD-NOTES-S4.md
218fcd5616b6448bd1fc7bebe2f407ceb3549d49c0feb95a773ed6750386d911  design-v22/BUILD-NOTES-S5.md
95040977799223193965a6834a2a380339cd48e0884c3396b824ef80a6129a7b  design-v22/BUILD-NOTES-S6.md
d2ae3e4ff4aa654e948d0a623923c1ee15dead18efb3822dec556f6efc790599  design-v22/BUILD-NOTES-T3D.md
aa8141aec3785cb5b2531d6e04da7be75e488f4b0d2ffad2d9831abffccac221  design-v22/BUILD-NOTES-ZOMBIE-SLOTS.md
f3d8c9b0b5826d50076f92d275c3c78330f8ec7f1275007887b07e732cf30559  design-v22/D1-FAIL-CLOSED-NOTE.md
c1bbd1fd52417d492726f91e881be79b3e7cc8098c72103f43d55b26a2f780c5  design-v22/D1-REVIEW-DISPOSITIONS.md
7e893e0e25cf4ca1f6a077e4d88f4bc834a2372533cfc073d439f1360fcbb224  design-v22/D1-S7-REVIEW-DISPOSITIONS.md
9850aa8f63f498545a6d3341e772d9b5de33a51d5392da7d14b4c5090854c0d7  design-v22/GAME-MODEL-REVIEW-DISPOSITIONS.md
6e2c8807b7f3f8a8cfa80efe925721d32270278fc56bd80e440b226ced9459f8  design-v22/GAS-S4-S5.md
5893120db66482d4c3c6d29b80da8979759dd23fd878e9c9335e84dd57a22545  design-v22/INDEP-SUITE.md
383352baa8c9dc435bf87ccc57a7d0e44404694681f93d7ede3a260d14a1981b  design-v22/INDEP-SURVIVORS.md
7449ca78feeff0c23f88b8be7e6f9e00797dc189eb13950b0227337a93962057  design-v22/METERED-TRACE-NOTE.md
0d920936eccfae4cdc37832d1364b90baba925d97705ee97cf0c0d22815c049c  design-v22/REVIEW-PQ0321-DISPOSITIONS.md
b51e52cbef6d8c8a28b9c66c71a98d5f8d96e1600162aa50518885920d23bfd4  design-v22/S5-REVIEW-DISPOSITIONS.md
855a22c6c26b89528fc7bef52dc91e5b5fbfd19838ebc9ba16c2346c693fb58c  design-v22/SEAT-POOL-NOTE.md
bac6f3960280d66b49e70a5ef2b8508bb0039a53a57bc7cbb3e4b09660d4cba9  design-v22/SHA256SUMS
01688f30af81e073fe1d50f84fa42c1d32dc98ab9f7061c21f6c6c1e557db119  design-v22/SIZES-V22.txt
7f284ed3ba19d73d8ad3879a6fee588ff74de349e8152ac1f98bcaad17d32176  design-v22/SPEC-V22-COVERAGE.md
67a23be6a1c804e8778693d7aff12ae0672bde15121b674d05e6796f32442e49  design-v22/SPEC-V22-METERING.md
22802eafaf8f15e58943f0f159682c27c8854480547dff5e4a8235309e752493  design-v22/SPEC-V22-SEAT-POOL.md
ba991c507a9b46d7b8a94848415b4e2110330ebc8e79542722fe8aed96821ddd  design-v22/SPEC-V22-ZOMBIE-SLOTS.md
324d8ed617f3a0fe51b21736393548275fa0c3ab072e013c2b01afb6fee75257  design-v22/V22-INTEGRATION-PLAN.md
3925c25f45a91868cef203eb61b81ccbb7d636c87e195bdc449c28a2752ecf6d  design-v22/ZOMBIE-SLOTS-NOTE.md
c3fee7839d96853b8812313106b97843b70c0fb6d2a658e52cdfabcf8aab5358  design-v22/indep/IS-RE-CLASSIFY-L2.md
8f05f6316a70ce1b8145f7c8bdb02c02e970fb25d13a4a474d4dd2e5849871a7  design-v22/indep/IS-RE-CLASSIFY-L3-ERRATUM.md
035408f573b6bff873e6f5de0ab1f70918033cb9f7058ef28d7c029f0a117027  design-v22/indep/IS-RE-CLASSIFY-L3.md
2390530a3824526711a64a7d3a44265f74092a78489459389d9921bac609d542  design-v22/metered_prefix_check.py
ec88cb714fe01f0f9ab4e585959ac862e30d33c750eec62cae6756969fb5acb0  design-v22/seat_pool_check.py
898a0c20ef171e6b58677531cb85b0b2df121329f9b10ab8b7feedbd84cbaabe  design-v22/seat_pool_eq_check.py
186a7c0cf15199607686ef28a7c5f9574438779af3736c8fd8a62814e35b9df2  design-v22/spec/NOTES-rules.md
1dcc834197a9c5601c8ba31c22f10a8ec5610b131a9e784b3ab4f2f55676ffd5  design-v22/spec/NOTES-spec.md
0d160f1abecf1962543867c412f475bb7aa4d18554ec28e83f7f673079443ae5  design-v22/spec/PROSE-REVIEW-DISPOSITIONS.md
522c2b44949d40b4254ef342568a56d24c3375a8d976b724b952c344809463d4  design-v22/spec/RULES-ERRORS-REVIEW-DISPOSITIONS.md
8a3b1b19f6832a06c7ae86ff0d5bfd493a141322301fa0d8b0240578ca980764  design-v22/spec/RULES-REVIEW-DISPOSITIONS.md
d383fbbaaa91ecce07b4b310d81955d4708c3e7f7acb399b15868d31836e91bc  design-v22/spec/check_edits.py
1d506cde59eff0cb205d5f3ebc1ad9c1591de4e4996a0c7e048a6bd50375b485  design-v22/spec/edits_rules.py
fdfaa00ae99502a6d99fba626cfa1d5e222e9fd8eb7511d7643d4ce32b5560d8  design-v22/spec/edits_rules_errors.py
6e3750be7c328ce93a71de83c62263958b20ccfa4695da1ef7bd034c4fc55983  design-v22/spec/edits_spec.py
0cdcfec425d757b3f1a55247a352786076576153cee1100a5dd0eb1c79f65e33  design-v22/spec/edits_spec_d4.py
b8b94b518bbc6ffb339d89ef0d7c8354f83abd182f7f83c68205b4bd91b42e57  design-v22/spec/edits_spec_status.py
fc6e7e8ad11df3b11e5593b3776a612dc87e034ba686825c4a917cc464ca2466  design-v22/test-indep-conf/Indep.t.sol
8e62c0961e0bd4b2882eb16e9dcf12997bd7c2844e637fc4fe4cb2d0557c99e6  design-v22/test-indep-conf/IndepGameRE_M2.t.sol
57ac7b15196502a9f3d574dde0f0f8ab1a2b08079afba2714b1d4179be62e04f  design-v22/test-indep-conf/IndepGameRE_R1.t.sol
dc758b2d14c180553ecf0b37fee5606d6b4493ba02cd4a4cd5f1eec3022fdd91  design-v22/test-indep-conf/IndepGameRE_R1011.t.sol
c0ba52ae7f01cbd3e0efd8559a5ef6242cb33dc380cfa38cd6999952b347bdbf  design-v22/test-indep-conf/IndepGameRE_R2b.t.sol
99cdfbb31b704e4ee0a41ee4bca21225d6fc096ce407bf92d400b74fa6cafefa  design-v22/test-indep-conf/IndepGameRE_R3.t.sol
c2a488bbbc1f7f1b1e76794e1951f44016b5ddc1d742492b330ad2492288c19b  design-v22/test-indep-conf/IndepGameRE_R4.t.sol
617e7a7a2cdd6ce774d8233fd307019031bc4a5bf934b7f90b35aa1b7a0aeb24  design-v22/test-indep-conf/IndepGameRE_R56b.t.sol
6f09d91ff57ff1d47e3008ef066bbdccce5c5e576f17b216f73f2f062bf63e6e  design-v22/test-indep-conf/IndepGameRE_R712.t.sol
0aba19bfce4824ca1de19034082d86cfbc9e41c6cf5185df56cf68990e7da9ef  design-v22/test-indep-conf/IndepGameRE_R89.t.sol
83778a87d22ba96ae1dabb3536a787f68a498ccbd70026a0441c566cc69f5d76  design-v22/test-indep-conf/IndepHUB_HUB1.t.sol
c56a3fbd7ba4ddfd60f92a55e95533d8def94ebd78ec391f63131b5eaf1c1d69  design-v22/test-indep-conf/IndepHUB_HUB2.t.sol
13702a71f2b15dee5ede85baa94a65dd8720e4e258a84f1a259994d104f6b64a  design-v22/test-indep-conf/IndepHUB_HUB3.t.sol
5b5ce13ddfcd4c7f390dc37ec9a0d376d280b0ff4dc0473ca6e247b85e183c40  design-v22/test-indep-conf/IndepHUB_HUB4.t.sol
cc65fe23996008806e81b71ab075a71f937a17910cbe38233ecd9ea09e31d2c2  design-v22/test-indep-conf/IndepHUB_HUB5.t.sol
f787574361e1ac3838aac4220324234fc1dcf71fd910fee6dc98071cbeedfb7b  design-v22/test-indep-conf/IndepT3_T3A.t.sol
428f282affef0bb14075140271eb5a9d1fad0d48228b137966e92c3e9985a94c  design-v22/test-indep-conf/IndepT3_T3B.t.sol
598a94f479b129b35716dc1d513bef57d1e731a87658e2270096deadb3b08de1  design-v22/test-indep-conf/IndepT3_T3C.t.sol
5e6dc9eee0f07f0c4a3e45e9076a31a57668bd8cc845f1c8a3187c1158310bc9  design-v22/test-indep-conf/IndepT3_T3D.t.sol
077104bf9b9e42760706f1ffc53848959e3a12b939681eef114bd1108418c796  design-v22/test-indep-conf/IndepT3_T3E.t.sol
b83069320e60c91adc479a43ac305cd644f79e1514d5c8a9b2245f326e19896b  design-v22/test-indep-conf/IndepT3_T3F.t.sol
6708f6719838e059c38efa1fc5b8412089484ed40b7e671d63f1e8e18da36d9f  design-v22/test-indep-conf/IndepWR_WR1.t.sol
e4d3958b38dbdad996477f57f20e4483ce5df665abc9e7f9b63f4b6a291aa74c  design-v22/test-indep-conf/IndepWR_WR2.t.sol
928fe1c20192cc7e4f60133b722105287e82f72267d6ebeae330bd428d6210cc  design-v22/test-indep-conf/IndepWR_WR3.t.sol
39de132b37e18c6e9159451f964785de85376519ec88442f36c45b569dca4258  design-v22/test-indep-conf/IndepWR_WR4.t.sol
88e6664d507dc38714bb46612b422cced6161cc5fc8ce5a87b3d13dc9b463def  design-v22/test-indep-conf/IndepWR_WR5.t.sol
3816413d07098ac05495a753e511120f465c424a32b6cb56f71cc063846d133d  design-v22/test-indep-conf/RELAX-REPORT.json
c9dce2aeb57508cca4182a9d4e1991e1cfacb3e404977e47f40fae434179fd5c  vectors/recorded-headers/sepolia-11478829-osaka.hex
63ab846f46fb0647172181cc1da294138fa89f27256ecf873b9b32a8708a1cf7  vectors/recorded-headers/sepolia-12126829-glamsterdam.hex
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22own-000-094-20261122T091919Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-000-125-20261114T222030Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-047-074-20261117T162831Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-070-074-20261118T014530Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-074-125-20261117T170431Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-111-125-20261118T022130Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-125-250-20261115T010330Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-178-250-20261117T023530Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-250-375-20261115T034830Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-375-490-20261115T063330Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-490-615-20261115T110330Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-615-740-20261115T134830Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-658-740-20261117T050530Z.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/MANIFEST-ROWS-v22series-740-790-20261117T073530Z.sha256
16d9679450ac4202d148adf6309200ac164242898752751cff1e098ca1eda1bd  mutation/v22-parts/MANIFEST-indep-ROWS-conf-000-066-20261121T143413Z.sha256
7a964d7eb1d39ff0bd50f968fa82fd0d227a4594e94d9a21c31bd338d4d62aa0  mutation/v22-parts/MANIFEST-indep-ROWS-v22indep-000-442-20261121T094405Z.sha256
7a964d7eb1d39ff0bd50f968fa82fd0d227a4594e94d9a21c31bd338d4d62aa0  mutation/v22-parts/MANIFEST-indep-ROWS-v22indep-233-884-20261121T110410Z.sha256
a3b828bb4c00cd5690c830e9c8efd9db4d99eac227ec1eef3719176e4f6fa609  mutation/v22-parts/RECEIPT-ROWS-v22own-000-094.json
a0bce0efb763bc5925d5b4af21d12e90d32b7a83485f0aea0a1f18a17cbe5595  mutation/v22-parts/RECEIPT-ROWS-v22series-000-125-partial.json
e8446c5da015af21c1761bc799ab5b5260643bc985bbf22bcdf9755d808b213f  mutation/v22-parts/RECEIPT-ROWS-v22series-047-074-partial.json
a8c2786161335830d3cd11f4891a64657ae3f56fc58dae8c31ff8f235f3b74d0  mutation/v22-parts/RECEIPT-ROWS-v22series-070-074.json
d6e4f2f0ef3803a267d5fa8a1d1828a3c5b1a4c365e58cb5e1c5f2e2d518af17  mutation/v22-parts/RECEIPT-ROWS-v22series-074-125-partial.json
c863482cf2a11e486a2565cb5595f3f886f5b3e5072bff5dcdc9c28ed95d083b  mutation/v22-parts/RECEIPT-ROWS-v22series-111-125.json
2c40dece65fc0b86374b38be998875e4691db74d7e4ac757bb5cbfbf7d1426e7  mutation/v22-parts/RECEIPT-ROWS-v22series-125-250-partial.json
3cd17c746a76e4734d26c72880ebee3535f9427faba0a32fd4eaa7c9c059cbad  mutation/v22-parts/RECEIPT-ROWS-v22series-178-250.json
af8f9dd2adcefad13e16fb5b6c6b815646222a7b42ef49fe79f4867387cbb00a  mutation/v22-parts/RECEIPT-ROWS-v22series-250-375.json
8848702df91a27bc77e6d34b4bcf474d402faa0c94a41520c3a7d3beddaa211c  mutation/v22-parts/RECEIPT-ROWS-v22series-375-490.json
cbd44217132dd764aff0ffaebfebd445071f92df62044aaff23162408af1ed4e  mutation/v22-parts/RECEIPT-ROWS-v22series-490-615.json
9900f61df4b28c19584859a04e1c18b457c41ea428c7bbfe2de817129f494f5c  mutation/v22-parts/RECEIPT-ROWS-v22series-615-740-partial.json
40c940e16b2980ad20e6b5033109e4f00d5e4512b2801bf2cf6822e2e326bc70  mutation/v22-parts/RECEIPT-ROWS-v22series-658-740.json
8199e11d37e2c8fcdc867e4f2d8d36b08afa2d5667271adee88c86c2a0bd9928  mutation/v22-parts/RECEIPT-ROWS-v22series-740-790.json
a62e12eaca6e3ecbc57d7d1273f250dfcbba3a556b9ea1bfbb2cd9c63ed51c72  mutation/v22-parts/RECEIPT-indep-ROWS-conf-000-066.json
6f76760a432127ff95302e6dcd00856f538a944d75a57c41a18ab837f2206e93  mutation/v22-parts/RECEIPT-indep-ROWS-v22indep-000-442-partial.json
76be17947079efb6f45691e5924ccbe57b817f540543d995875035cd0877b8bc  mutation/v22-parts/RECEIPT-indep-ROWS-v22indep-233-884.json
970b6fe3d50b8626f2237399251000b56e5c551f2716a2cd453cfd280c670aa2  mutation/v22-parts/ROWS-v22indep.py
70b38d38e3e3e08fe9c10c03735a6e6093b712a76685b68f5dc6a988bc163a1d  mutation/v22-parts/ROWS-v22own.py
d91879497496edfac0bc9fc9b2ed85e400caf8a3276ace05eaf45954754127ca  mutation/v22-parts/ROWS-v22series.py
65640ee6d32a10e50e9051c4bf88056cc55ff266b269730592cc3b8405c55419  mutation/v22-parts/band-v22conf21b.log
a2630397b16ecfb200c781289ced348601af66fe797f0b9b4d182fce8f195f27  mutation/v22-parts/band-v22own22.log
ec78dfa1528049125b646e3f0ea5dda6a491f6cbec137fe40f8cc2726b4822e4  mutation/v22-parts/band-v22p1.log
0b5a6cc98eadfc548d5fd2241cfe825b6228af02da9882808f2ea1925cd1a980  mutation/v22-parts/band-v22p1a.log
7ea84a34df385ff3b4ae4c63a58b30ce5e008b797413e069ad96ca08c83ca9b4  mutation/v22-parts/band-v22p1b.log
a09a0a3268e7e9373c7d5c38f2c0c883efc5d9778dcbde8c9b7c466034ae545b  mutation/v22-parts/band-v22p1c.log
be5da87a59370f5a871e6ecece5c0552c4b853e496f047a32b5cfd199cd037fe  mutation/v22-parts/band-v22p1d.log
978cc38cb21e5eb3ba168f4bba9b3e7a29ab96bcc9621d4b08c63d5b8632477d  mutation/v22-parts/band-v22p2.log
df13bccad4891e32d0863069b2dffafcaffbf6702fff3474be713c97ff028f68  mutation/v22-parts/band-v22p2m.log
3cc42493b66f105edbc007a96299bffdeee0deb45b85cee73a41960ce4e2c936  mutation/v22-parts/band-v22p3.log
5926abb57c7b4fe06ec2c46526aa5ca382fd6d72b9b3b49a894a34a2e02768f7  mutation/v22-parts/band-v22p4.log
91ca3eb443d6d2ca3ddf3927b889392c78d6e78a2caf3ed2895d4fcfd0a93608  mutation/v22-parts/band-v22p5.log
9e369a99664cf91c7bb6d8771cb3db58ffbcd38133507de1b0c6a56950cf7ff1  mutation/v22-parts/band-v22p6.log
122d2df3ea834b0ae59522bc5a3dd954c58030aae3f6dbd07ea849a5cf4a9e74  mutation/v22-parts/band-v22p6m.log
7c376869b8669c1da4c0f4f59fcd5f441020172c16e56f45965c2b40d1bfb86e  mutation/v22-parts/band-v22p7m.log
12ee8a7d3269343ae4359c6a68fb77b5346f5c66028bebb806502c6a8b324c5f  mutation/v22-parts/band-v22pi20e.log
37df043296c55108edec1cb5c7542162066aa08cf1948a6a9d6b6a2fc06b3ae1  mutation/v22-parts/linked-after-indep.sha256
37df043296c55108edec1cb5c7542162066aa08cf1948a6a9d6b6a2fc06b3ae1  mutation/v22-parts/linked-before-p1.sha256
37df043296c55108edec1cb5c7542162066aa08cf1948a6a9d6b6a2fc06b3ae1  mutation/v22-parts/linked-during-p1.sha256
a0c4a99a550dcccca309de18092032dd850996cd785172a3526c2f9a88801c80  mutation/v22-parts/merge_own_r22.py
24e53dd76758e2ed2c278c4a972f9ffd35c5a74f7745f2c23a300f9fbedd4ef6  mutation/v22-parts/merge_v22parts_r3.from-938b415a.diff
bbc2949f729b5bb85e2a4c79a2efd0ddcf5c0d75209cb90e49a9a88cb73a514f  mutation/v22-parts/merge_v22parts_r3.py
706e95642069a5c4d14edb287d5daf2490aa6d9814e4e6f5b3cc93d613568f68  mutation/v22-parts/run-ROWS-v22own-000-094-20261122T091919Z.out
e25f2f40adecb5eea1202e8a66c6aaef7c62a5fca2031c2aa5cac73bdd61950c  mutation/v22-parts/run-ROWS-v22series-000-125-20261114T222030Z.out
9f46cb5f654a30b870e778ca06cd691708b0a78ce58ef70326b3578f4248f480  mutation/v22-parts/run-ROWS-v22series-047-074-20261117T162831Z.out
23734a1ba519b5c73a229fc7fa4cb07bfd635332e95dd7b71cdf89736216fda6  mutation/v22-parts/run-ROWS-v22series-070-074-20261118T014530Z.out
a39d47da12418c2fbad34fc03a6dce33786015496ca755f8c8452a12ee19d893  mutation/v22-parts/run-ROWS-v22series-074-125-20261117T170431Z.out
150b4270d2a581a9aae82a81d4afc4c76a9b67cd036794d5656db167d0413395  mutation/v22-parts/run-ROWS-v22series-111-125-20261118T022130Z.out
f5a81f66d9b146fcf97df38a10b29ddb01a8aba19feb5cd79a89a3e9d70eb72e  mutation/v22-parts/run-ROWS-v22series-125-250-20261115T010330Z.out
377f3c9a521addceee5de5f80d54e29b6290d9990f685a89f95a7c66468b7f55  mutation/v22-parts/run-ROWS-v22series-178-250-20261117T023530Z.out
86c3f226d714122d0b4992c13c708deb1bac2f3c96656848ffbadcd63ef4f05a  mutation/v22-parts/run-ROWS-v22series-250-375-20261115T034830Z.out
d126c9bcf991d5029fe8b4a692be5a6ac7343d661539243d25776edfd619efe3  mutation/v22-parts/run-ROWS-v22series-375-490-20261115T063330Z.out
f129f5071fc1888f2414cb92334d6eb042f7b0b8d5ee1eb186eba1867ce30438  mutation/v22-parts/run-ROWS-v22series-490-615-20261115T110330Z.out
b1648d213ccb59a01747aa22b57aeb80673b87e663d078ddcdd0e8ff98b61dfc  mutation/v22-parts/run-ROWS-v22series-615-740-20261115T134830Z.out
8f81b4da3be8a46c2940f3f9e4a4dc030f79b66309f61bb98a1319816c1e98f2  mutation/v22-parts/run-ROWS-v22series-658-740-20261117T050530Z.out
45384b6edfacb496cdd073964c78c5cf1e791f00d5016ed333580c9a72a1ca67  mutation/v22-parts/run-ROWS-v22series-740-790-20261117T073530Z.out
153450b2f7db6580fffa1662081024317d2243df3b8ea9fa9d2b87bdfe5954dc  mutation/v22-parts/run-indep-ROWS-conf-000-066-20261121T143413Z.out
e9f1e5a25c1af8a5c68d5b69bc31c5aaa2a5973bb74578ffdfc677a3a69011da  mutation/v22-parts/run-indep-ROWS-v22indep-000-442-20261121T094405Z.out
b5f78cf6c27f24267f97ffb41337f5f07489e161fe3b02fa6894a554d2e6ae3b  mutation/v22-parts/run-indep-ROWS-v22indep-233-884-20261121T110410Z.out
924c1d4ae9514171611c3170443f234635c3e54e32b218af67902c6aadff3a17  mutation/v22-parts/run-v22-series-r2.from-304c402a.diff
6e2f286860eef849be66b30295e49f4a5806bc8fb595f80285fa06b13389a275  mutation/v22-parts/run-v22-series-r2.sh
7095c610944894c0f89be0ed470c9b10569392de14db6029cc9ff422b646d22f  mutation/v22-parts/run-v22-series-r2b.from-6e2f2868.diff
5d5880fdf128f9f089beeed656364c21e68830de1e832770a813f2bbb0314dff  mutation/v22-parts/run-v22-series-r2b.sh
3382bcbe2895954169b7b4031eb8dbac0cd5717bbaf4d3818e787653323617a0  mutation/v22-parts/run-v22-series-r4.sh
686a4e12f1c57e8ce530dc2d68edafe1b06b77c0495818678372c7d93dcd55fc  mutation/v22-parts/run-v22-series-r4b.from-3382bcbe.diff
e6d778431e6ec46cfd0eec863c56d61cd0cee73eab6efd7b8c07b201d426c040  mutation/v22-parts/run-v22-series-r4b.sh
22f90e6214a6518fcb49bc374f22119da29ebf545a64f305c5fb2e63e91ba963  mutation/v22-parts/run_v22_series_r2.from-39bf4cc3.diff
6abffbf699c3255b23e12cd36e3127ac618aebae6f711dfe8d06a3cf0e95e296  mutation/v22-parts/run_v22_series_r2.py
90672dd883aabceb2142dd5923aa3a0e26e03636c1f4361465d47376bb2ca604  mutation/v22-parts/run_v22_series_r3.from-6abffbf6.diff
7227b312c203cf0afa2a699d155c09b80af4b55509e72910f46a66ad9d6c4d1c  mutation/v22-parts/run_v22_series_r4.from-d350811f.diff
62faa84b069e0baa4005155972f577ff4d8106302a3e937efe436cf70b5c66a9  mutation/v22-parts/run_v22_series_r4.py
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/s6-test-src-after-p7.sha256
68aacde04e4a0059479537ec8fd8c593f2b4a0e61d5db92bf02abbbb14206f9d  mutation/v22-parts/s6-test-src-before-p1.sha256
363b42675645174cd3fddbe0b33c4565204dd502fe88e13639b03a0dc6bf7b52  contracts/src/AnchorSetRegistry.sol
8512bd08ad2294c30d0fef54497656d87b294f7a40a3986639808731aa6bc8c2  contracts/src/AttesterBond.sol
ddb83d0a15f191ae451a2a55e4aa33b56069979cbf2f1666693a8e42383f64a0  contracts/src/CifTypes.sol
c4f9163659e81ad7f65d322003b0507d94c4132f2f607f614fe5640a739ef5f6  contracts/src/DisputeBisection.sol
a9f3634e2beec6f217d122cb17f89a84466bbf224ed6c1e8bd020f4d64ec51a6  contracts/src/IAnchorRegistry.sol
9e996907ec3f358fd62cccd911cf78fdc914e15750a5907e69cd09bafc9e6d9a  contracts/src/IInferenceConsumer.sol
824793398668c5a2223538fb547f772e20d1232ef71bff9ca91604625646725b  contracts/src/IReceiptDisputes.sol
3ca5f708a2665e457df993a5cd2619a122c2904ee6ee803921a3c31be0d199ff  contracts/src/IStepVerifier.sol
e0479bf6f513abdb158ab9c3466ba689255c01e52b62f1c37cbc57ee5d05c292  contracts/src/ITraceSpec.sol
3f8cf3a462e6ed198e69ab1b53005114b7e9964291f524826e2e7f86ded1caa3  contracts/src/InferenceHub.sol
3f8ea294e92755bc0073edbcc7af61c57d4ea032d0c2955715d303cdc102c94d  contracts/src/Merkle.sol
a37b0cec8005a4b6602941c2d43ced34de06756fcf648de7bd2a79f25a4182c2  contracts/src/Qvm2TraceSpec.sol
af3ee13a947a53048009787c7c8f6689a0ba99f5500bf4da4655747006831480  contracts/src/QvmTraceSpec.sol
0436b25bfe9c42d868373a46e786658c329bd57e7ece51ba0aa35555036dcbe5  contracts/src/ReceiptDispute.sol
3c3ddd390927d7a2d4f9ce7aa3f4ad9ced5293b28c9a56b28dfccc3c4efce86e  contracts/src/ReportLib.sol
b076afb723f0bba833c2019a3a074be9f9ab3b36783a31e5282dd75e401154a8  contracts/src/WatcherRegistry.sol
bf01f6cc463728d25978beab0a7c538b1f2f8ab9836bcfb2dad03d5794b3ae64  contracts/src/examples/TreasuryGuard.sol
3519c3497acc20094c6434bbabaaeaf9b250ad9e11f1c9e4a7473e5856a53966  contracts/src/vrf/IVRFCoordinatorV2PlusLite.sol
bebc1731b0fc954d65aebb20691f9b92eed761ae63221863a3b279393a2a4922  contracts/src/vrf/VRFV2PlusClient.sol
f8bf99b4a808db03fbab9fdad42b3e164474cc35ad8980eb0c586e8d75c6a548  contracts/src/adapters/Erc8004CifValidator.sol
065209d07a1fd398253eb11f33974c49e3d9207657e29ca626b727277078d5d5  contracts/test/Base.sol
9ab4b74b37a29ba755f802f568290dbaf7d5f0eb5a6d62587ea8b0ef46da5899  contracts/test/Bond.t.sol
1771a18af19904943a0a6d755382f2811e42f317591384b9c9e69b2402124311  contracts/test/BondReservation.t.sol
6914bc2c536f9166cbdca8d991b55c8ed5359df84ffa9bfdff77fb05ae5dd658  contracts/test/Consumer.t.sol
94999248ead07483fbf0853a446a9e3cbd1f3bcc9749c663e7b727d8daa433d9  contracts/test/D14.t.sol
47403abec54eaecee7073c10d86ad50deb0fb627d8dcc790416a3551ac6d9f69  contracts/test/D14Survivors.t.sol
7f83cd441e5ed5f7edf6980c051f2b29c48ef439cdeff94b93ceb6f2b29973ef  contracts/test/D15a.t.sol
45b5722634b2438e45675fe663235f8c9e8c5451201e48f5166d2669acae8cda  contracts/test/D16.t.sol
39db5bb74411b6182f596737f48a5f95fdb3d2df936f9d8abd45db6c542fb7b7  contracts/test/D3RecordedHeader.t.sol
76a4ca6af9537c3b346b33279df3969e04c996d3e8933c5ab247c4a750ab8526  contracts/test/D4Snapshot.t.sol
e6d9854a4af282691b688c382dd7ba5c8d13aa7d63d5d70a1dbe5ff749b29ffc  contracts/test/Dispute.t.sol
6b8e283bd264fb641ceadcf659f4d78415b8da32cb4400778ce2a89cf1cbf583  contracts/test/Erc8004.t.sol
cc1e1d069c0b987e9e91909bb922cb66c82efb9f5cd05772176b9199eaaf077d  contracts/test/Erc8004Ref.t.sol
2db203f715ec5062ab6518143219d29f24e822b8c832be956131e63b835b291a  contracts/test/Hub.t.sol
7dba6229bc5754f18069ce39eb9c4e540ef95a0d82de497a7a6e0b3011288fc5  contracts/test/Invariant.t.sol
dc28e1b509976d1fbc3e58ee672d24879f913f49829f7e38850f4aea4ab542a8  contracts/test/M1.t.sol
a4f60b6405b76e86e87cdeb24b8f4735e1c9d8f4ecc2bf4f1f138e3451ebbeb1  contracts/test/M2.t.sol
4cdae3349cfb2275d535cb9811c64283b8f02356f612673ec86609aac1a66f7f  contracts/test/Merkle.t.sol
4e40bda1eeee6feb03d8da9b8422111901fc858a12107af191b86c3063c88bb6  contracts/test/PrefixGuards.t.sol
483963ce8d9484b905c0dd6a37da50bae348e2af6571c4547b25642c07419d71  contracts/test/Qvm.t.sol
3c45a8be7b778b27184db7117684f118e5def63cb01619603499a3edf90b792a  contracts/test/Qvm2.t.sol
ed165f98efd84dc266f075677a8ba9e98fbcc38fe91dd4d5338f50ee9195aafd  contracts/test/Qvm2Small.t.sol
007d29fda00342199c97385ae2394e9ef345675345e76f73476a25d9db2bb10e  contracts/test/Qvm2T3.t.sol
03584761b2710597111bdd524cf6e3d3c59556680344871e6efc631c3d3f6a65  contracts/test/Qvm2Vectors.t.sol
2c148363b7df6678f37211ed4fbb15f2a48ac778a47544b59343f5a598a8a31b  contracts/test/QvmT3.t.sol
2210ad1b285bfec934cbfb2988124a116528a9c12c580ab6c5086441da875d02  contracts/test/QvmVectors.t.sol
5471d5b2cff39e8953ed1699e89e2445a2406ad15b5ccb2b12c1c8ae273da669  contracts/test/Registry.t.sol
07e050f724722a3a21ffb892e950cec443b942d89b9212dd62f28b7fdc9534b8  contracts/test/S4Beacon.t.sol
08898a9de3de87435167fcbd0bfb4acabfbca57f9a2c3f36e14ce57e1a9510f2  contracts/test/S4Invariants.t.sol
8a4d2ea3ff2dc267fb1f380cd061f409e30f0d528c91343de204ab19b089d1f1  contracts/test/S4Survivors.t.sol
95715cee3e9ea723d3cdd4d70335876ccc85c0632f7d37e085d064a22cbf3c0d  contracts/test/S4Vrf.t.sol
f94bd9e367fd2d994d0978d735a6e7c86f14bcd9daa2e81e4fb4ea26dc9014ef  contracts/test/S4cRecovery.t.sol
25879c3c7dabea541798a1744ef5dcdb23753b26cf7dfb053fd6d5aaa4008733  contracts/test/S4dFollowups.t.sol
b05baa82126dc415d0c60139514bbb0f861632f920bc23f478c78c30d05b73c5  contracts/test/S5D1.t.sol
db1c36f0d18a00006476a8b6e4987e3df5f2fb9f82bd4500449b9429a10a542f  contracts/test/SeatPool.t.sol
edb0c7464cef8292d930563821b7b1ba130be7a8f4012d6c503082b50997f617  contracts/test/Slash.t.sol
c15671b8d95ccb4421b70ad97b824a25829c60e285f86789781d483f3e390b13  contracts/test/Smoke.t.sol
4a23f53aff16c060b4e9027f355f3a9519823c19e5e1ff273c89fc21414f6d0d  contracts/test/T3.t.sol
2811c4b3702a41d529dc2af72c4a2d34214fc2aef873a280e247d9105d35aaa9  contracts/test/T3D.t.sol
bc963e93168dfc8379ae0d920411bedf04c73c3d0b588774994144f3c20cfbd8  contracts/test/ToyTraceSpec.sol
b5e10c6fc5279fe8d749cb1fca8c6fc8d8e97b017549f2b0c6e30e4b2f85e3ac  contracts/test/ToyVM.sol
d41afeb2463ea07660e0a270831e6223fd6f4fc61206ec552335108899d84f9a  contracts/test/TraceKit.sol
d84a59386f118395f9f8569489a9fbc2cc69030b8af0e7f89888c80edcc4f3df  contracts/test/Vectors.t.sol
7ac507be6d40b580b21e84fd3379c77125e1f3060e3fe627252d83e836074d84  contracts/test/WRN2.t.sol
ec20989885ff91c162d8867348a5b6af831ab90aadc4c444d72d4a2eb188630e  contracts/test/ZombieSlots.t.sol
2fc6f6066e1eea62ef9baccd0a739fe42609e2ca2748fc645a978b1ebd95cfe3  contracts/test/legacy/WatcherRegistryV21.sol
ee31172355e06abf271edec22d258b6d1aed6ac64fcec7b63fad0fa79b32de50  contracts/test-indep/Indep.t.sol
8e62c0961e0bd4b2882eb16e9dcf12997bd7c2844e637fc4fe4cb2d0557c99e6  contracts/test-indep/IndepGameRE_M2.t.sol
9edc936c08030416d820765ff73abb43a0654f7cceb535b0d6eef3d7f5e2721f  contracts/test-indep/IndepGameRE_R1.t.sol
86acb284e56371082ba9552757ba153b577f7e64475a1fa5f4d96a05edbbe0f2  contracts/test-indep/IndepGameRE_R1011.t.sol
c0ba52ae7f01cbd3e0efd8559a5ef6242cb33dc380cfa38cd6999952b347bdbf  contracts/test-indep/IndepGameRE_R2b.t.sol
ca12dcba6cb32fbc77298de8a1b27d5b63dd934ca4a152bae77e38ee7baa6fd4  contracts/test-indep/IndepGameRE_R3.t.sol
ceb68fd903267e9a9dbaa19bcd3a1592d6a4448604f68dc1add4cc2574751a65  contracts/test-indep/IndepGameRE_R4.t.sol
7ad7979483b3015f4a257de606e98af87051656818397d7dfa29809d05768943  contracts/test-indep/IndepGameRE_R56b.t.sol
6f09d91ff57ff1d47e3008ef066bbdccce5c5e576f17b216f73f2f062bf63e6e  contracts/test-indep/IndepGameRE_R712.t.sol
0aba19bfce4824ca1de19034082d86cfbc9e41c6cf5185df56cf68990e7da9ef  contracts/test-indep/IndepGameRE_R89.t.sol
83778a87d22ba96ae1dabb3536a787f68a498ccbd70026a0441c566cc69f5d76  contracts/test-indep/IndepHUB_HUB1.t.sol
1b065fc8df9f38a867a86126c3b2245115b9790b314b21e5eeb39ee87825fe35  contracts/test-indep/IndepHUB_HUB2.t.sol
4033f12745f25db880e2b354c408e207496036723dfdaed5527bc0703713e83d  contracts/test-indep/IndepHUB_HUB3.t.sol
5b5ce13ddfcd4c7f390dc37ec9a0d376d280b0ff4dc0473ca6e247b85e183c40  contracts/test-indep/IndepHUB_HUB4.t.sol
013bd22e3f337d6446c579138ea046c2a5b91c915bd0325d685ade19ac9489d6  contracts/test-indep/IndepHUB_HUB5.t.sol
a1b44e4ddfb3ef6a70ebb7f97da93b297959428f459cf0789ff1f3514bd6a405  contracts/test-indep/IndepT3_T3A.t.sol
acf09097efde53661665709fa97a587cdb13f86cb34fd0721a5e77b0bf269df2  contracts/test-indep/IndepT3_T3B.t.sol
4a7deb3645e1dddb730552dcfaa22aa303f2da5e65330c5990b3c6d2e4621a04  contracts/test-indep/IndepT3_T3C.t.sol
47e06bde66c2a52a4f46a416ec6687fd39fcedc980984c84ad09406708df022a  contracts/test-indep/IndepT3_T3D.t.sol
0ef8d0daf1b83cb2fd019a9892c2e1d61d0ec2bfd47d78f78c2eacd1b08e3bf3  contracts/test-indep/IndepT3_T3E.t.sol
d4fc583bf97ab65f26bb71e2d969a542396abf2772da190735372d43f8da763d  contracts/test-indep/IndepT3_T3F.t.sol
594871a7d8af2d49a5c5aa223d4db0f2a625226de0bfa0c5db3443976fa7160d  contracts/test-indep/IndepWR_WR1.t.sol
9e9b03853e17ce5a2d31f680525deef2d0d47624d6138144c351c00c0d2593a4  contracts/test-indep/IndepWR_WR2.t.sol
c9974ad4c1674ec4d03e4299e0d8d6fcd92b7c3bbccbbd51e2cddcb9f0beb475  contracts/test-indep/IndepWR_WR3.t.sol
2f20774bb2203bf8703c27a24fca61c49fa4c55dc629476312ca4ad42117f9b5  contracts/test-indep/IndepWR_WR4.t.sol
88e6664d507dc38714bb46612b422cced6161cc5fc8ce5a87b3d13dc9b463def  contracts/test-indep/IndepWR_WR5.t.sol
31b748bb495d7fffb85d8547d879a7bf8b90bd555d2e1c05c1fcbf0a39491e19  contracts/record_tests.py
b5a898c02f52d0717240be881faf6617b88f6dcac37e32919fc9480e79bf2f32  contracts/foundry.toml
5a2a710a3ffd6e31a6ccde7f7ceba38fe606b9ad2387e0ec552ed246ad7e4998  contracts/TEST-RECEIPT.json
dfa4f0fcf52590a8ef565f8638bb252457dc575964c6595bb003a26dc79aee20  contracts/LIB-SHA256SUMS.txt
689a56663f7e7a004b96441ceeaae3c77d8fd05d4eca4a71cb3094a8a40cd491  contracts/fetch_libs.py
4b26c5eb6f72a16051f39728c348de4826cc1d4af1c12ec8cb90af4b43f0a0cb  contracts/bench/DisputeGas.t.sol
ba0c4568d03cf6310e0bef6ba6b9362d6d22d3e882eeb3d64686089f871d1455  contracts/bench/ReceiptDisputeGas.t.sol
e10493ca1c5686858673104442d3aa666652e2fb54763579f1e41fecc2b0d03c  contracts/bench/record_gas.py
7c215d1d35e45839388bfca48bcbe4785448ea14e329cf1583a42e8146f285b9  contracts/bench/record_hub_gas.py
a40826e8e0fa7c7fd60b0cfac4ba86ef603a66c996b58b1da985a966b0440d90  contracts/bench/GAS-RECEIPT.txt
983988d2ab470d4e69c0449784800857e2df402b36dbb078bbd59e94f529fcf2  contracts/bench/GAS-RECEIPT-T3.txt
a9fd7785c23deba92840667ddffb2f0b5bcde50d6ed5edd3e7dcd8adc3e7fa31  contracts/bench/HUB-GAS-REPORT.txt
c73e6e64f24a766cc91c31ba7733cfe08a8d4382586682ad8b3c38f51e1899ac  contracts/bench/QvmGas.t.sol
adde293c5e0b73144da216e2670ee170a42c3454cfeb81e333804b7bbff6ac35  contracts/bench/GAS-RECEIPT-QVM.txt
f189c0ba8dca4952558741a2fe2ee355e39405a1161843c34669b4bc49bbaf86  contracts/bench/Qvm2Gas.t.sol
61039d22f4e1c4ec530a05d2adacf3395492719850ac0213552e0836fe72c93c  contracts/bench/GAS-RECEIPT-QVM2.txt
df02d8ecbb02d592c41d39a313bc207664621e246743b4e433230f2443e38393  contracts/bench/GAS-RECEIPT-QVM2-MID.txt
8d03260ba7dd1424c6b85e96e106bb03893255d4ba74c5ee01c1b82edb2eb567  contracts/bench/Qvm2SmallGas.t.sol
48fb79e1ba82521b3654981e4300877f5d8de00afa14872915f97d5d226b53fb  contracts/bench/GAS-RECEIPT-QVM2-SMALL.txt
d022e4e97c039b6d8e29a798c2b868113c1fc31a80917f8edf34bdd9badb7523  contracts/bench/GAS-RECEIPT-QVM2-SMALL-MID.txt
d30c64f7f065e25a97616ca3d7b24fb62e17260fa41d1b90f17511822ee8074b  contracts/bench/RegistryGas.t.sol
1e0886e0be58dcb5bb95957b51eb34e8fc7b6bad407ee92ead6a0d153e1e5976  contracts/bench/GAS-RECEIPT-REGISTRY.txt
dc679e6bebad888e0fab574ed746633423d2e2f119e14fbc061a5f48a7e4bb84  contracts/bench/ERC8004-GAS-REPORT.txt
b86dd92f1446a5b0811adc3892cb3cde9f641967590471f3836e25a6c64173aa  claims/check_claims.py
99c9a0a8e4bc03cea702790f35022e8ef44b19af863ab5c30076c918c9ae5769  site/make_site_json.py
2a86131f6cc188f1341c8cb73b20b5603e2bae883d4855e15ad248fab7975767  review-qvm/QVM-R1-DISPOSITIONS.md
c191b75278dec81afcaf5f86791df9b9ff715e29d8a1e230ee128146beedc639  review-qvm/QVM-R2-DISPOSITIONS.md
7f8b3db2d0699f0cfef807c808d0a692577251287de0b7a188e901fdb253b6b6  review-qvm/QVM-R3-DISPOSITIONS.md
886c3c31504530e8e26c15d47ddde0abc018596f604bd1cdda48eca7206efc6e  review-qvm/QVM-SPEC-rev2.md
81c95637df2dc1d42bb157ae2a85fc4baf29feda071aba014e8d581ccd04cd59  review-qvm/qvm-r1-arc-decode.md
7d01ad9915904e8329f0a96b53d7948c185743919333423affdb29dcd449f68c  review-qvm/qvm-r1-ds-states.md
12c01ee4300b9bbfecccd3e4795575e3da1b1529264708ad5d43ee7df8251a70  review-qvm/qvm-r1-presha.txt
0efa092c347b4d69643bd17be213c4b739a994f6160f5c0ef6cdefe6c21b7b5c  review-qvm/qvm-r2-arc-summary.md
cfe5e500f40b2e494a9ef744adc24db08266ebc202ef9441c44643f9a3ab938e  review-qvm/qvm-r2-arc-t3.md
61262781a07064edf427fb592144b480d1ff87e6427b2772b45e5792d55a23b7  review-qvm/qvm-r2-ds-compiler-q1.json
9202be6e07f1a79bb8541bff8817ddb1fe3b13e71d37c2acbbef40410d1605d9  review-qvm/qvm-r2-ds-compiler-q1.md
75b660210f4298f1d192cfae65cb97d82219337040eddb884f8ce3aa36c7194b  review-qvm/qvm-r2-ds-compiler-q2.md
e13eeb30f092589d93f63277ea2a5aecc32e14d9d411932fdddf6b803b6d55d9  review-qvm/qvm-r2-ds-compiler-q2.raw.txt
4cf7c342dc0508922cd8f5a756c3844af341e28cda4abf7537bf547452e19ae8  review-qvm/qvm-r2-ds-vectors.md
f3588ed9645e4bab1c2a420a6f1a9b5ca2cd849dc19178a45f2ca33a8982054b  review-qvm/qvm-r2-presha.txt
def259afbd396357cd945ca8455cd8db34165bfbee54bfda31f015e56e5ffe43  review-qvm/qvm-r3-arc-section9.md
95e685cc55ff657a4353c04e97256d2af2dbe0d04562bffd46e3bd046a3f74ef  review-qvm/qvm-r3-arc-section9.raw.txt
b4e6e5f3a03361c110c3d6a707d5139c07d8e281ce1df7e84032de325923f6ae  review-qvm/qvm-r3-arc-tests.md
b86b9172599f69d3f31b9a7bfdc2232367ff930fb79aa7b7af99d6e2e8419663  review-qvm/qvm-r3-arc-tests.raw.txt
4d504f4b48aec1eace61b895bb469767ed48850241f088e53bff46ecaba49529  review-qvm/qvm-r3-presha.txt
b705f7a6d4db6eed01c929e4e55cdf3d8f4532e6a4db462b7b70f8edfe8e9b85  review-qvm/qvm-r3-ta-chain.raw.txt
c5bcbd1314caa6a8b13474e01e59fd79b367690889097a0e2c69749ac7176f1b  review-qvm/qvm-r3-ta-tests.raw.txt
0ee79fd817724a186a903cc8d7738fce846a2421a4fbae5b5aced50706498fe0  review-qvm2/REV5-DISPOSITIONS.md
76712f0fcff1195037d322153e3d31667f94fb1cc79b53f1929035fcde919b81  review-qvm2/SOL-DISPOSITIONS.md
4a1b25a0f2bf547bce604e005973ab3030eb180bb9864bf2cfabe36c4cd2bbc6  review-qvm2/rev5-ds4-arith.raw.txt
a5df786eb7ae8a2a56ee68b0db2755e51a94bef4fa61b20f5af821c4ffc58cd5  review-qvm2/rev5-ds4-decode-states.raw.txt
c95517dd661e5fa8f60cae25f151cb17871813ae7d8538f38c4aaabf1a09cfdf  review-qvm2/rev5-qwen-decode-states-part2.raw.txt
e36e9df4469910023c0e4bea409c48065accd9a42e6f0967a3c7e261d6c71b06  review-qvm2/rev5-qwen-decode-states.raw.txt
11793118f03fe05c9c664fa5c12ec1b40cecd212e195e26861f1081383840cba  review-qvm2/rev5b-qwen-arith.raw.txt
047a83a2daf0549b861665cc2bb30c0a3ea8490f6ab98a13690880bf273ce812  review-qvm2/rev5b-qwen-compiler-part2.raw.txt
5c5ab01956673f687ce27cc17a2e98593869ae830269ec8b75473db6c3130407  review-qvm2/rev5b-qwen-compiler.raw.txt
89ce505e125d3fea8f008d346190787ce4e0c414cb5b3274b84bb0dc5cd2f6e6  review-qvm2/rev5c-ds4-vectors-part2.raw.txt
9f3828588ba56e6ca18b5b5db05581b7ffefd1dcb77d989078a9264b2fb83ff1  review-qvm2/rev5c-ds4-vectors.raw.txt
b7cdb85bcd0161a1f109707f0d830e83b834ea126d450b7122d2191302f81ea0  review-qvm2/rev5d-ds-compiler-part2.raw.txt
c8fe7761242fe458018181a7ccc56d504b6a926b56eb9f0812e7d11715c68175  review-qvm2/rev5d-ds-compiler.raw.txt
47f2361a8fa6d26f584761ffd9e4d7b13c451310786920149cc14943998b44a7  review-t3/DisputeBisection-r3.sol.txt
29ef3a7009d26847966624082628d8293bd00bdfcc4b58c454ecf3aec0dbd46d  review-t3/ProbeR41-G1.t.sol.txt
ac46a6f2b554bba4cd47db0e64a93b6679c61649f8d1b97229783fb69152931a  review-t3/REVIEW-R41-sliceA-soundness.md
137e54b0eb4f02382240c09fd77d589985919269635f62efab9bced5de5e1274  review-t3/REVIEW-R41-sliceB-tests.md
bc5cdeb637989be764187a0c65a659fed325a14e246b5e0872782182027cd39f  review-t3/REVIEW-R41-sliceC-spec.md
ba1c9b6710b77ad5c37d088d0d64bcd47e91b1c178174930cc563c33e7afa01f  review-t3/REVIEW-R42-opus.md
29cb3829050831682976c84e0b958f881273ff3d8156ac07a7dd4b280a627831  review-t3/REVIEW-R43-sonnet.md
ce6374ef666aea7b6c13e8af1c0101cc95f4fd8baef28185afd451cff1a37f27  review-t3/REVIEW-ReviewDisputeT3-ds4.md
b9329c252b083dbc64c3bdde2556feb38aaf6db9423ebac2fbda26ae6509ee2d  review-t3/REVIEW-ReviewDisputeT3r4-opus.md
764639dbb8b73f16ddbd690abb28e31059ac08fa0d554e42d32345504484c3f1  review-t3/ReproR4-M1.t.sol.txt
801b93f148cc1695830a2e989c1168da6890e60ab2d49d321cb7104a855ac32c  review-t3/ReproT3-r3.t.sol.txt
a3d3241247c009287a7823ef74ef88adfe999f40f0fc30fe534fe218184ff451  review-t3/r41-a-g1-oversized-state-r42.log
d96bf1a56fcb9756af72803253e9dacea0935cd947079dd165b6a6a67907ae62  review-t3/r41-a-g1-oversized-state-r43.log
3c0ebd4e1fbdd01016ac94cea0b4ab4a8d90fa17541fcc09ecb5c21bec65e296  review-t3/r41-a-g1-oversized-state.log
3df3743b32b721709c561633ba3471fe93c6b010d1b69d06c0599e437e03b751  review-t3/r41-sliceB-mutants-on-r41-tests.log
4a70862972008ce41fe5e61089e962f2fdc1cf9301b728f1ff3176a7e5050345  review-t3/r42-review-presha.txt
edf9be1e70d99a7130420f6bd292ee7c1f5a599d407bdefa303fae4ae631c460  review-t3/r43-review-presha.txt
fdc79ff85e974898a9344ced9f39a97fe3cc38b749ed7eb17e6c63f50442a00d  review-t3/r4m1-new-tests-on-old-toyvm.log
8b776dff46e3b46174191cd83ba1bd201e253c6309a3c8ddf91060d34ba6f022  review-t3/repro-r3-before-fix.log
d20521cd91a19cc694e7f663086e040f480bd42735d9b7d2d4aa783c7b8d8f19  review-t3/repro-r4-m1-before-fix.log
099f16436d91c7768a8b7683b29c974257502261ae109c14c8caeca62d32e05b  review-v17/T3-BINDING-DESIGN.md
a65e3bbddec898cdba25d1d9a34183189448eb969c85cdc2bb365cdbc551e561  review-v17/review-v17r44-DISPOSITIONS.md
cd2dc727b35fdcf89d761dac86e70d9224e18ea8e0e28a36b21f4e1e72ddddc6  review-v17/review-v17r44-arc-hubbond.md
9868e133d89db6eaed290f6625b7deb774762543e2197a0ff6ba047146760d0c  review-v17/review-v17r44-ds4-money.md
498740216f2d3120caac737ec82004db8d2c57dd330f5ab2e1eb1782f1013dd4  review-v17/review-v17r44-presha.txt
140f983cc51443e9396151f7f3203fef490dceaf0b8272b5279d4969f8211b7c  review-v17/review-v17r45-arc-hubbondtests.md
b958aff22a5ded47a9fe26a8804dd40d5f18de926cb2981b61cf62f8b3cac315  review-v17/review-v17r45-arc-rd.md
5a5f423bd3571207a9b1dc13c69659ef1afb0a70faa8996483af0f1547f3e585  review-v17/review-v17r45-presha.txt
49b8747bed5b3b6a6b5eef8f4a7d40f741bc54f4ab30e90b7d7ec6e8b6b03a3b  review-v17/review-v17r46-arc-fuzz.md
e1040095df237310b02fd2db0a6c500a2841cb6ec4dc0e47c4b2638af0489ea7  review-v17/review-v17r46-ds-formats.md
3502d6f5899e1f35c1e83b9fe7f5549bdb2c86d59d446999d5c0dd5b1c46457c  review-v17/review-v17r46-presha.txt
9f9028d6cfaeb1fc326e2aff9216300ee6a66a6da8d6d882c495f44e0c4242b7  review-v17/review-v17r47-arc-leaf.md
fecee47bea4fc07cdbf9a193ee61bd9e204972c5b7dfd4f2cb8b27b756b812c9  review-v17/review-v17r47-presha.txt
5e41b706c330532873b0535395c9a5079239c30e96d51b7b23657facfd158ef1  review-v181/V181-DISPOSITIONS.md
fd23006164e6c765d8701c58fd6e5b5a0494094cd49857979b541d156f826002  review-v181/v181-arc-lock.raw.txt
edc8c6e8374a311450e101dcf36e2d12efb871143cf52834bc15d647b9a61d41  review-v181/v181-arc-share-part2.raw.txt
9f347e846e041edd6aca1252cf606483e18495218d2b7d86dbd8e818cf20b173  review-v181/v181-arc-share.raw.txt
ac43c6090a28074017759cf1e815b36b705d7df4cd846d83b0a30454b0772938  review-v181/v181-ds-lock.raw.txt
c0929940b07a1ac790b2189f4963f23d69416c5514a8199706a5da882c0cb3cb  review-v181/v181-ds-share.raw.txt
5890bd250ae193c5ebddd2d79f4007942c2be486fedb3aebbcd400bd5b2a1407  review-v181/v181-ds-tests-part2.raw.txt
98ac3010afe86c4076128e05efc3aa34aea1d6f6c886918c49e31ccab76f34c2  review-v181/v181-ds-tests.raw.txt
b9a3a88939bc8634293411ff66c113084b7ef2552092ed5d24f5a234f32e67c6  review-v181/v181-ta-spec.raw.txt
4beebd68c46610cd23c120124b993d113f4f680c7a59d09e62287766013ed3a8  review-v20/DISPOSITIONS-ARC.md
f29cac3ba94e12e3cdfb50af0bfda0476632230d99cde45eded581e7fcf42f51  review-v20/DISPOSITIONS-B.md
61a4c8a211f01b5689a946ceee78ffd69d27f6a0326ddfb31eedd32dbdfe1400  review-v20/REVIEW-BRIEF-B.md
b5c890bf4008a5959ab4b7616224182cf28acb3a8ff2bdca927dfbf1374e780a  review-v20/REVIEW-BRIEF.md
febbd1c158970a4757b925405db6e34a8723e20cfb0ff4f7181da8c5cb2c6ec2  review-v20/RevWordingArc-report.raw.md
20e2f4691d488d84988df6e1d6e3b6e702a617ccac993dbbe661da3f781de855  review-v20/RevWordingB-report.raw.md
```

The mutation receipt also records the per-file hashes of `contracts/src/` that were mutated; they equal the `contracts/src/*.sol` lines
above, and its `fixture_sha256` equals the `contracts/test/ToyVM.sol` line. The list was regenerated after the last change to
any file in it.

## 9. Disclosures

* Simulated fixtures, test keys, a local chain: no real TEE, DON or public chain. Unaudited.
* v16 stake does not make a loss impossible: it is capped at the slashable bond, for tiers 1 and 2 it is not tracked per
  receipt (since v20 tier 3 reserves `L` per receipt, and `L` may be less than the loss), money its owner asked to
  withdraw is not covered, and in forwarder mode an anchor set stores no signer bitmap so registry
  equivocation there slashes nobody (V16-O1 to V16-O3). No insurance for a consumer that acted on a later-tainted result.
* The independent suite was written for the v15 rules and covers part of them; it says nothing about the bond.
* No operator stake, fee market, or cross-chain delivery is modelled beyond the bond described above.
* The first published dispute game (website snapshot r3, 2026-11-01) had two HOLD defects that let a faulty party win; it had
  passed its 16 tests and 15 mutants. It was replaced by r4 on 2026-11-02 (sections 1.1 and 6). The same release stated 186
  tests where the suites held 172, and its specification reading copy was dated 31 October although it was built on 1 November.
* The r4.2 text said the oversized-state GUESS "does not hold" on a measurement that sent every reveal directly; the next
  review showed a reveal through a contract escapes it, and r4.3 caps every proven state instead.
* Three dispute-game review runs used paid Anthropic API credit (`opus-credits` for r4 and for r4.2, `sonnet-credits` for
  r4.3), the last two because every sovereign reviewer lane was full; each was given its own read-only copy set and checked
  for changes after. Both credit profiles have write tools, so "read only" was an instruction, verified by sha256 afterwards,
  not a sandbox.
* In website snapshots r3 and r4 the dispute game was not connected to the hub: a challenger's win moved the two dispute
  bonds and nothing else (C-RE-09, then OPEN). v17 connects it.
* v17 rests on three rounds of read-only slice reviews by language models, not on an audit. The first used two model
  families (Qwen3.8 on an accelerator host, DeepSeek V4.1); the second, of the fixes, used one (Qwen3.8); the third, of the last test and
  vector changes, used two again. No paid credit was used for any v17 review.
* Both reviewed v17 builds left the trace leaf's byte format unpinned: five mutants of it survived the tests, which built
  every leaf with the contract's own library function. The author found this after the second review and closed it with a
  second implementation (section 3). In the same two builds the tier-3 fuzz tests used a straight liar, not the steering
  adversary of the game's own tests (section 1.2).
* The first v17 review's MED was rated by its reviewer "HOLD if the token is not a plain ERC-20". Under the plain ERC-20
  the reference assumes, no loss was live; credits could have been unbacked only with a token that reports a transfer it
  did not make.
* Two ABI changes between the reviewed v17 builds (`TraceCommitted` lost a field, so its topic changed; `Opening` lost
  `tracePath`) were never published.
* The Python reference pins the report header, the receipt's words and its digest, but not the ABI layout of a report's
  payload (`abi.encode` of `ReceiptReport` since v15, of `TraceReport` since v17): both sides of that format are the same
  Solidity struct definitions, and no second implementation has encoded one (third v17 review).
* The dispute contract and the hub name each other, so a deployment predicts one address before it is created; the test
  fixture does it from the deployer's nonce and checks the prediction. A real deployment must do the same (or use CREATE2).
* QVM v1's revision 1 accepted the INIT state as a successor: INIT shares `(pc 0, root)` with its successor.
  The author found it while writing the verifier, before any implementation was published; revision 2 excludes it, and
  mutant R26 (section 3) models it.
* Revision 2's non-normative section 9 did not describe the compiler's layout exactly; the Python implementer reported four
  ambiguities there. Revision 3 rewrote section 9 to match `qvm_mlp.compile_mlp`; the normative sections did not change,
  and the regenerated vectors differ only in the specification hash they carry.
* The first mutation run of the Python implementation left 4 of 30 mutants alive, each a missing test vector (REQUANT's
  last reserved byte, its zero point, a RUNNING state at a HALT instruction, the program counter's wrap). The vectors were
  added and the four killed (section 3).
* The second QVM review round's suggestions are applied in this build (r8), and the digit liar's trace is now checked step
  by step in Solidity as well as by the generator. Two of that round's reviewer runs produced no report, and the lead's
  own first slice of the compiler left out `forward_int8`, which its question asked about (section 6).
* The third QVM review round had one model family when r8 was published, and its MED (section 9 claimed more than the
  code did) was found in the r8 candidate and fixed in code before publication. Its four test suggestions were not in r8;
  they are applied in r9 (section 6). r8's fix itself was first reviewed during r9, by a second model family, which found
  that `forward_int8` did not check its input and that the compiler's docstring overstated what it enforces; both were
  in r8's published `qvm/qvm_mlp.py` and are fixed in r9.
* Left by r9 for the next build, because that build's receipts measured the files as they were: an unchecked narrowing of the
  liar's `k` in `QvmT3.t.sol` (line 74; it fails closed), a code comment in `ReceiptDispute.sol` (lines 200 to 201) that
  says the lock ends when this receipt's window closes, where the specification says it lasts until the latest of the
  attester's open windows (the code takes the later time),
  and QVM-SPEC section 9 not restating REQUANT's `(M, sh)` ranges (the specification's hash is pinned by the vectors;
  the ranges are normative in section 4.4). v19 (r12) checks `k` before narrowing it and corrects the comment; QVM-SPEC
  section 9 is unchanged, for the same reason.
* v18.1's first design of the stake rule, a hold counted per receipt and released by a transaction once the receipt's
  window had closed, was built, tested and dropped the same day for its gas: a tier-3 settlement rose from 505,516 to
  589,575 and every receipt needed a 68,384-gas release. Those figures come from one bench run on the working tree whose
  receipt the next run overwrote; they are kept only in `design-v181/R9-CONTRACT-CHANGES.md`, and its dispute contract as
  `design-v181/ReceiptDispute.hold-design.sol.txt` (not compiled in this tree). One subset mutation run was on that tree
  (section 2).
* Until v20 the cost of an attester's first lock was not measured: the bench's measured settlement moved an existing
  lock later. Since v20 tier 3 sets no lock, and its settlement figure (section 1.6) includes the reservation's first
  write to its own record.
* Until v20 a dispute contract deployed without a bond contract skipped the lock and the holds; since v20 it cannot be
  deployed (`"no bond"`, tested in `S4cRecovery.t.sol`).
* A slasher of the bond contract can lock any address until any time: `lockUntil` checks only that its caller is a
  slasher. Since v20 no contract in these sources calls it, and a lock no longer widens a slash; a deployment that names
  another slasher gives it this power as well as the power to slash (review of v18.1, slice a2, Q2 F2).
* v20's money rules assume a plain ERC-20, as the hub does. Until v20.1 the discharge was paid by transfer inside
  the winning `settle`, so with a token that can refuse a transfer, a requester the token refused made every winning
  `settle` revert while the receipt was LIVE, and the receipt ended INDETERMINATE at `T*` (V20-O9). Since v20.1 the
  discharge is a credit, and such a requester blocks only its own `withdraw` (`S4dDischargeTest`).
* Until v20.1 the registry's equivocation slash kept v16's rule, which compares addresses: a publisher that reported
  itself from another address recovered its stake (V20-O10). Since v20.1 it takes the hub's split, so such a publisher
  keeps at most the unburned share (`Registry.t.sol`).
* A signing-quorum coalition can deny an honest receipt its finality at little cost to itself (V20-O7); since v21 that
  no longer includes a settled tier-3 receipt, whose game decides it. An honest challenger with no arrangement with the
  requester and no watch seat is paid nothing when it wins a claim (V20-O8); since v21 a deployment on Ethereum L1 may
  pay drawn watch seats, and since v22 a rollup may draw them with Chainlink VRF. Both are stated limits, not defects
  found in the code.
* A false tier-3 receipt that nobody wins a claim against before `T*` is paid as VALID and its attester loses nothing;
  `K` is burned only when a claim is won in time (V20-O8; outside review PQ-0285, F1).
* A won claim is not proof of a wrong result: a requester and a challenger who can keep every defense of an honest
  receipt off the chain until its deadline take `I + R` of its attester's stake (V20-O11; PQ-0285, F2), and with
  watchers the seats that win take up to `k * W` between them (since v22 the pool). Since v21 each side has an overtime reserve, so this needs the defense kept off
  for longer than the reserve; past it the rules assume that a defense is included (PQ-0294 F1: no timeout rule can do
  better without further evidence).
* Until v20.1 amounts were not bounded: a `minBond` above about 10^73 base units made challenges or lost claims'
  settlements overflow, and a free stake that large made equivocation evidence naming it revert (V20-O12; PQ-0285,
  F6). Since v20.1 `MAX_AMOUNT`, (2^256 - 1) / 10,000, bounds every bond and the dispute contract's minimum bond and
  penalty (`S4dBondTest`, `S4dWiringTest`).
* The equivocation deterrent is still the free stake (V20-O2). Since v20.1 an attester with a live reservation keeps
  `liveFreeFloor` free, but the floor is one pool per attester, a deployment may set it to zero, a first report can
  sweep it, and with no live reservation there is none.
* r68 bounds which anchor sets' equivocation evidence can void or taint a request at the hub (C-R68-01), and r69 bounds
  the registry's freeze: a retired roster's evidence freezes it only within `EVIDENCE_WINDOW` (30 days) of the hand-over
  away from that roster (C-R68-02), and under a nonzero floor the hand-over locks the roster's members for the window
  (C-R69-02). Inside the window a freeze still costs nothing to keys that did not sign the accepted body, since a quorum
  disjoint from its signers slashes nobody, and four residuals remain (C-R69-01): a genesis roster that never staked, and
  members who asked to unbond before a late hand-over, freeze for free; the window bounds the freeze, not settlement, so
  a receipt executed under a set before it expires can settle up to `maxReceiptAge` later, after the window has closed;
  and at a zero floor such a set can outlive the window. Since r69 the registry, like the hub, slashes each proved
  offence once (C-R69-03). SPEC Section 12 says what the bound gives up.
* Tier 3 costs more per receipt since v20: its settlement rose from 537,033 to 823,654 gas (sections 1.6 to 1.9), paid
  whether or not the receipt is challenged, and at v22 the hub had 40 bytes left under the EIP-170 limit (611 since r68). Since v21 every
  `challenge` also stores the challenger's root, about 22,400 gas more than r18's, with or without watchers.
* v21's watchers were for Ethereum L1 only: the draw reads the draw block's `prevRandao`, which on an OP Stack chain is
  its L1 origin's, picked by the sequencer within its drift window, and on Arbitrum a predictable counter. Since v22 a
  rollup deployment may draw with Chainlink VRF v2.5 instead. That trusts the VRF operator to neither withhold the word
  nor collude with the sequencer (SPEC Section 12, New in v22); a withheld word leaves the watch without seats, and the
  receipt then ends INDETERMINATE, a loss of liveness, not of safety.
* Until v22 the watcher registry never freed a slot: 65,536 addresses that each deposit and withdraw made every later
  first deposit revert (`TooManyWatchers`). Since v22 a first deposit below `minFirstBond` is refused, a withdrawal that
  empties a bond frees its slot, and the next newcomer reuses it (`test/ZombieSlots.t.sol`). Filling the registry now
  locks `65,536 * minFirstBond` for as long as it stays full.
* Watching costs gas: a watcher's `deposit` costs up to 1,448,034 and `requestUnbond` up to 1,016,499, each receipt's
  `draw` up to 693,856 and its `closeWatch` up to 117,047, paid by whoever calls them. Whether `W` covers that is a
  deployment's choice; it is not studied.
* The watchers' bound, since v22 under the seat pool (SPEC Section 9), is an equilibrium of a one-shot model,
  lead-derived and script-checked (`design-v22/seat_pool_check.py`, `seat_pool_eq_check.py`), not machine-proved and not
  a measured rate. The seats are public once drawn and can be bribed, a silent seat is not fined, and on L1 each beacon
  proposer before the draw block can bias the draw by one bit.
* Since v22, with a registry, a tier-3 receipt whose watch is incomplete at `T*` ends INDETERMINATE: the charge is
  refunded, the liability released and nothing burned, so an honest attester loses its fee for that receipt when nobody
  draws in time or a seat stays empty (D1, T3-26).
* A drawn watcher need not still be bonded when it is drawn. The draw weighs stake as of the settle block, and a watcher
  that asks to unbond after it can withdraw before the draw whenever the unbonding period is shorter than the time from
  settlement to the last legal draw, which `draw` refuses after `T_c - cMin`; it is seated all the same, with no bond
  behind the seat (`test/D4Snapshot.t.sol`). The registry does not refuse such a period; SPEC Section 12 states the
  deployment rule that excludes it.
* The defender's share is a rate chosen at deployment (the main fixture uses 5,000, half the bond; one suite uses 7,500). Its arithmetic is tested;
  which rate deters griefing, and whether a share changes how often attesters are challenged, is not studied.
* The trace producer is a Python interpreter of the specification. The digit classifier's accuracy is measured on its int8
  arithmetic, not on any deployed model.
* QVM v2's verifier, `Qvm2TraceSpec.sol`, differs from the reviewed file (sha256 `c5744e18…`) only in its header
  comments: since v20 its `@notice` names revision 7 and says the verifier was written from revision 5, and its `@dev`
  no longer says a program is as long as its trace. Revisions 6 and 7 changed only wording, and the verifier's own
  review found no defect in its code (section 6). No code line changed; the new header text was not reviewed.
  `QvmTraceSpec.sol` (QVM v1) changed the same way, in its `@dev` comment only.
* QVM v2's specification ships as `qvm2/QVM-SPEC.md` with the bytes of the design tree's `QVM-SPEC-rev7.md` (`v20-design/qvm2-rev7/`), so the
  paths inside it are the design tree's; SPEC Section 8.4 maps them.
* Website snapshot r10 gave the QVM v2 verifier's per-step gas as forge's figures for the call alone, without the
  transaction's base cost and calldata, over the tests' checks including refused ones. r11 replaced them with the
  per-transaction figures of section 1.4 and said so on the page.
* The tiny transformer is a toy (one block, width 32, 8 tokens, four classes) and its traces come from the reference
  interpreter. v20's model (two blocks, width 64, 16 tokens, eight classes; section 1.5) is larger but still small, and
  its fixtures come from the native engine, which agrees with the reference interpreter on every vector and on all 2,000
  of its test inputs. A model of useful size has not run on QVM v2; SPEC Section 8.4's figures for width 768 are a projection
  from step counts, not a run.
* Both QVM specifications (`qvm/QVM-SPEC.md` line 204, `qvm2/QVM-SPEC.md` line 319) define `outputCommitmentOf` with
  `D_OUTPUT` but never state its value, `keccak256("cif15/output")` (`contracts/src/CifTypes.sol` line 14), though each
  says it is an implementation's only input. The vectors pin the value (v2's five `output` cases, v1's
  `mlp.output_commitment`), so an implementation that uses another fails them. Found by the independent v20 trace engine, which took the value from `CifTypes.sol`; the specifications'
  bytes are pinned by the vectors, so the wording waits for the next revision.
* After the release, an outside review of tier 3's money rules (ChatGPT Pro, asked about the dispute's economics) found
  seven gaps in the released contracts, listed in SPEC section 12 as V19-O4 to V19-O10 and in the claims ledger as OPEN
  rows C-T3-11 to C-T3-17. A read-only language-model reviewer checked each against the source and quoted it; the author
  checked all 109 quotes against the bytes (106 exact, two with small slips on the right line, one on the wrong line) and
  read the settlement branch itself. The author found V19-O4's address-only test in the hub's equivocation slash as well,
  by reading `InferenceHub.sol` lines 508 and 539. When r13 was published no test exercised any of them. Since r14 each
  gap is shown by a demonstration test, `v20-evidence/s4a/S4Gaps.t.sol`: twelve tests that ran on the r16 contracts
  unchanged and passed because the gaps were real (written by a DeepSeek V4.1 worker from a brief; rerun and read by the
  author, who also closed three of the gaps by hand in a scratch copy and saw exactly the four matching tests fail). They
  were not part of the r14 to r16 suites, which then held 327 tests (333 in r16); with the file copied into
  `contracts/test/` the r14 suite was 339 tests and all passed. v20's money rules (r17) close seven of the gaps
  (section 1.6).
  Before r13 the specification stated two of these rules without their condition: that a proven double signer is never
  paid its stake back, and that an attester front-running a challenger through another address recovers at most `B`.
* While designing the fixes the author found an eighth gap, V19-O11: a tier-3 receipt's attester bit is never compared
  with the recovered signers. SPEC section 9 said the bitmap "adds no new power"; that sentence is struck through and
  corrected in place, since it has been false from v17 on.

Each gap, by id. A gap is closed only when a test shows the fix. The tests in the fifth column are in `v20-evidence/s4a/S4Gaps.t.sol`
and ran on the r16 contracts (`v20-evidence/s4a/README.md` gives the measured amounts); those in the last column are in
the r18 suite, in `contracts/test/` (`S4Invariants.t.sol` unless another file is named). Since r18 the table also has
the three v20 items that v20.1 closes. No demonstration in `S4Gaps.t.sol` exists for them; instead, the mutant that
puts back r17's code fails the fix's tests (section 1.7).

| Gap | Claim | The gap | Status | Gap shown by a test | Fix shown by a test |
| --- | --- | --- | --- | --- | --- |
| V19-O4 | C-T3-11 | payee exceptions compare addresses only (dispute slash; hub equivocation slash) | closed in v20 (the registry's publisher slash keeps the test: V20-O10) | `test_gap_v19_o4_dispute_coalition_recovers_everything`, `test_gap_v19_o4_hub_open_request_self_report_via_second_address`, `test_gap_v19_o4_hub_settled_request_via_requester_address` | `test_row1_coalition_loses_at_least_K`, `test_row2_equivocation_slasher_keeps_at_most_the_unburned_share`, `S4cRecovery.t.sol`'s `test_aliases_cannot_redirect_requester_recovery` |
| V19-O5 | C-T3-12 | each won claim slashes the whole bond as it then is; no once-per-receipt liability | closed in v20 | `test_gap_v19_o5_a_second_claim_takes_the_top_up` | `test_row3_a_second_win_debits_nothing`, `test_a_reservation_is_discharged_exactly_once` |
| V19-O6 | C-T3-13 | the hub's and the dispute's slashes draw on one stake | closed in v20 | `test_gap_v19_o6_equivocation_slash_leaves_the_challenger_no_reward` | `test_row4_the_reserved_recovery_survives_a_generic_slash` |
| V19-O7 | C-T3-14 | a game with no winner lets the receipt become final | closed in v20 | `test_gap_v19_o7_a_no_winner_game_leaves_the_receipt_final` | `test_row5_a_no_winner_game_is_never_final` |
| V19-O8 | C-T3-15 | a claim's id does not bind the challenger, so a copied opening takes the reward | closed in v20 | `test_gap_v19_o8_a_copied_opening_owns_the_claim_and_its_reward` | `test_row6_a_copied_opening_is_its_own_claim_and_gains_nothing` |
| V19-O9 | C-T3-16 | equivocation evidence can undo finality | open, documented in v20 (the money paid stays paid) | `test_gap_v19_o9_equivocation_after_finality_undoes_it` | none: `test_row7_equivocation_after_finality_keeps_the_money` shows what v20 documents |
| V19-O10 | C-T3-17 | no time bound on finality while games are live | closed in v20 | `test_gap_v19_o10_an_unsettled_claim_keeps_finalize_reverting` | `test_row8_close_at_t_star_ends_an_unsettled_claim`, `test_t_star_is_after_the_last_second_the_longest_game_can_be_decided` |
| V19-O11 | C-T3-18 | the attester bit is not compared with the recovered signers | closed in v20 | `test_gap_v19_o11_an_unsigned_member_is_named_locked_and_slashed` | `test_row11_an_unsigned_member_is_refused`, `S4Survivors.t.sol`'s `test_forwarder_mode_settles_a_tier_3_receipt_only_on_the_attesters_own_consent` |
| V16-O1 (payment kept) | C-V16-08 | an attester keeps its payment for a receipt later proven wrong | closed for tier 3 in v20; open for tiers 1 and 2 | `test_gap_fee_the_attester_keeps_its_payment_after_losing` | `test_row9_the_fee_is_held_until_valid` |
| V16-O1 (no minimum stake) | C-T3-08 | a tier-3 receipt settles on any bond, even 0, and a lost game takes only that | closed in v20 (V16-O1 narrowed) | `test_gap_admission_a_one_unit_bond_settles_and_is_all_that_is_slashed` | `test_row10_admission_refuses_below_L`, `T3.t.sol`'s `test_a_receipt_with_less_than_L_free_stake_does_not_settle` |
| V20-O9 | C-V20-09 | the discharge is paid by transfer, so a requester the token refuses blocks every winning `settle` | closed in v20.1 | none in `S4Gaps.t.sol`; mutant `S4.d9.discharge_to_requester` (r17's discharge) fails both tests of the fix | `S4dFollowups.t.sol`'s `test_d9_a_requester_refusing_payment_cannot_block_the_discharge`, `test_d9_an_attester_that_is_its_own_requester_still_loses_K` |
| V20-O10 | C-V20-10 | the registry's equivocation slash compares addresses | closed in v20.1 | none in `S4Gaps.t.sol`; mutant `S4.d10.address_test` (r17's rule) fails both tests of the fix | `Registry.t.sol`'s `test_d10_a_publisher_reporting_itself_keeps_at_most_the_unburned_share`, `test_registry_self_report_keeps_at_most_the_unburned_share` |
| V20-O12 | C-V20-12 | amounts are not bounded | closed in v20.1 | none in `S4Gaps.t.sol`; mutants `S4.d11.deposit_no_cap`, `S4.d11.minbond_no_cap` and `S4.d11.minpenalty_no_cap` fail the fix's tests | `S4dFollowups.t.sol`'s `test_d11_a_deposit_above_the_cap_moves_no_token`, `test_d11_constructor_refuses_amounts_above_the_bound` |

* QVM v1's specification says in section 10 (not normative, line 310) that a trace of at most `2^32 - 1` steps is "about
  2^32 / 32 = 134 million multiply-accumulate words". A `DOT` step does 32 multiply-accumulates (line 129), so the figure
  should be about `32 x 2^32`, 137 billion; the sentence divides where it should multiply. Under the compiler's layout
  (section 9) the program shares the model image's `2^23` words with the weights, so a compiled trace is far shorter than
  either figure, though a trace padded in HALTED (section 6) can be longer than the program. An outside review of a
  question about integer transformers (ChatGPT Pro) found it. Revision 5, in this tree, corrects it: section 10 states
  the corrected bound, says a compiled program halts after as many steps as it has instructions, and records that the
  `mod 2^24` in section 6 cannot arise for a compiled program because a HALTED state is its own successor. Revision 4's
  bytes are unchanged and its text is the copy in `review-qvm/`. A second, independent review (a different model
  family, brief B) checked revision 5's wording and accepted the corrected sentences.
* A Memory-lane hold labelled "Entry515 child hold" that was reported to this thread is absent from the Deploy directory; it was
  not acted on.

## r45 (2026-11-30): collateral continuity (REG-5a)

`AnchorSetRegistry` gained REG-5a: with a nonzero bond floor, a rotation refuses a member below the floor and locks each
member's stake until the set expires; genesis is exempt. Five new tests in `test/Registry.t.sol`
(`CollateralContinuityTest`) cover the empty roster, the one-wei boundary, the happy path with `lockedUntil` equal to
`validUntil` and a blocked `withdraw`, release by time, and the genesis exemption. `forge test` after the change: 571
passed, 0 failed, 0 skipped (the r40 release was 566). Size: `AnchorSetRegistry` 12,617 B, margin 16,395; the hub and
every other contract are unchanged, so the r40 settlement receipts and gas rows stand.

### r45.1 (2026-11-30): the lock keeps the floor slashable

Security's review of r45 found that a lock blocked `withdraw` but not `requestUnbond`, which drops `slashableOf`
immediately: a member could make its stake unslashable while its set governed receipts. r45.1 closes that and the
review's other items.

- `AttesterBond.requiredFreeFloor` returns `liveFreeFloor` while `block.timestamp < lockedUntil[who]`, so under a lock
  `requestUnbond` must leave the floor slashable. `AttesterBond.sol` is therefore part of this change.
- `AnchorSetRegistry._checkCollateral` refuses a body whose window ends more than `MAX_SET_WINDOW` (30 days) after
  acceptance (`SetWindowTooLong`): only `f + 1` of the new roster sign a rotation, so the non-signing members must not
  be lockable into the far future.
- SPEC-RULES REG-5a states the deployment requirement: a nonzero floor with the registry not named a slasher reverts
  `NotSlasher` at the first rotation, tested.
- Tests: 576 passed, 0 failed, 0 skipped (r40: 566). New: locked members cannot unbond below the floor; a rotation at
  floor zero places no lock and needs no stake; a bondless registry publishes; a window past the maximum is refused;
  a floor without the registry as slasher fails at publish; the release test now warps past the set and the cooldown
  and asserts the payout.
- Mutants, each killed by a named test: delete the zero-floor return in `_lockCollateral`; delete the `_checkCollateral`
  call in `_admit`; lock until `type(uint64).max`; drop the floor under a lock in `requiredFreeFloor`; delete the
  window bound.

## r49 (2026-12-01): the bond answers one proved offence once (V20-O4)

PQ-0273 F7 kept a repeat equivocation report profitable: `_slashIntersection` read `slashableOf(who)` and took what was
there, so a second report on an already-adjudicated fault reached any stake deposited since, and a bond sized for one
offence paid for many. V20-O4 records each proved offence in the bond.

- `AttesterBond.claimOffence(requestId, who)` (`onlySlasher`) computes `free = slashableOf(who)` and returns zero if it is
  zero, so a report with nothing reachable leaves the fault open; otherwise it settles `keccak256(abi.encode(requestId,
  who))` once and emits `OffenceSettled(requestId, who, free)`. `offenceSettled` is public. The key is per signer, so a
  later conflicting pair on the same request still takes a signer that did not sign the first pair.
- `InferenceHub._slashIntersection` takes `uint256 free = bond.claimOffence(id, who);` instead of reading `slashableOf`.
  This is the whole change in `src/`; `AttesterBond.sol` and `InferenceHub.sol` are the two sources that move.
- Tests: 579 passed, 0 failed, 67 suites (r48: 578). New in `test/Slash.t.sol`: a repeat report on a settled offence
  takes nothing; a report with nothing slashable leaves the offence open; a second signer of the same request pays its
  own offence (the test a request-only key fails). `S4InvariantsTest.test_a_replayed_report_pays_once_and_the_redeposit_stays`
  is r45's replay test under its new name.
- Mutants, current bytes, `mutation/run_o4_mutants.py`, receipt `mutation/RECEIPT-o4.json`, clean suite green before and
  after: delete the settled check; consume the offence on a zero return; never write the mark; key the record by the
  request alone; have the hub read `slashableOf` without claiming. All five are killed, by
  `test_a_repeat_report_on_a_settled_offence_takes_nothing`, `test_a_report_with_nothing_slashable_leaves_the_offence_open`,
  and `test_a_second_signer_of_the_same_request_pays_its_own_offence` (the request-only key also breaks the open-report
  path and `test_open_equivocation_slashes_to_the_finder_not_the_requester`).
- The 789-row table (`mutation/RECEIPT.json`, 783 killed) is not rerun: it is pinned to its own run's sources, eleven of
  which have changed since, and rerunning it would rewrite a published measurement. The supplement above is the
  current-byte record for this change.
- SPEC.md's V20-O4 bullet, the floor's "what it does not do" sentence and the tier-3 evidence sentence now say the bond
  answers each proved offence once, and `claims/CLAIMS.json` moves `C-V20-04` to `ENFORCED` with its source and test
  pointers (`check_claims.py`: 142 claims, all pointers resolve).
- The repro gas kit is refreshed with this edition. Its copies of `AnchorSetRegistry.sol`, `AttesterBond.sol`,
  `InferenceHub.sol`, `Registry.t.sol`, `S4Invariants.t.sol` and `Slash.t.sol` were two source revisions behind (the kit
  carried `AttesterBond` `3ae711e2`, predating r45.1's floor lock). They now match this tree, and the three QVM2 receipts
  are re-recorded against those bytes: row 4 reproduces line for line, and the only movement is about 100 gas of
  bytecode layout on the three QVM2 test totals, which no paper figure quotes. The §4.4/§5.8 dispute receipts were
  already reproducing against the current sources and are unchanged.

## r50 (2026-12-01): the per-offence record's accepted trade-off, and the repro runner's wording

No `src/` byte changes in this edition. It pins the one price Security named when it accepted V20-O4, and fixes two
stale sentences in the shipped reproduction kit.

- The trade: O4 makes the first *nonzero* report final for (request, signer). A signer that equivocates can file
  through a second address while its free stake sits near the floor, settling the record for the small reachable part;
  an honest finder later gets nothing even after the rest of the stake comes free. `test/Slash.t.sol` now pins it
  (`test_a_self_report_at_the_floor_settles_the_offence_and_a_later_finder_gets_nothing`: 4,500 of 5,000 pending, a
  500 reachable part taken and split 250 burn / 250 to the self-reporter, `cancelUnbond`, then an honest report takes
  zero and the burn does not move). `test/Slash.t.sol` holds 13 tests; the suite is 580 passed, 0 failed, 67 suites
  (`contracts/TEST-RECEIPT.json`).
- SPEC.md's V20-O4 paragraph says it in one sentence ("one offence pays once, at its first nonzero report, whoever
  files it"), and `claims/CLAIMS.json` extends `C-V20-04` with that sentence and the new test token. The paper says
  the same in §10's operator paragraph, in both the section and its template.
- The repro runner's row-5 PASS line said "four TLC configurations" and its README said "the four TLC configurations
  of the finality model": the kit has shipped twelve configurations across three models since r47. Both now say
  twelve across three (`make-repro-kit.py`, which generates both files; no other kit byte moves).

## r51 (2026-12-01): a voided request's decisive pair pays the finder, and three sentences corrected

An independent audit of the bond/slash path (two read-only reviewers on numbered copies of `AttesterBond.sol`, the hub's
slash path, `Slash.t.sol` and the V20-O4/O5 passages) produced four items. One is a money-routing defect; it is fixed
here, with the test and the mutant that show it. The other three are dispositioned in text or verified as already held.

- **Fixed: a later decisive pair on a voided request paid the already-refunded requester.** The hub chose the beneficiary
  with `was == Status.Open ? msg.sender : q.requester`, so a request voided by a first (disjoint) report — which refunds
  its requester in full — sent the next report's unburned share to that requester again, and the finder that supplied
  the decisive pair got nothing. The condition is now `was == Status.Settled ? q.requester : msg.sender`, matching the
  code's own stated rule (an open request was refunded, so the finder is paid) and the settled case unchanged.
  `test_a_second_report_on_a_voided_request_pays_the_finder` pins it: disjoint pair voids and refunds, a second pair
  proving one signer pays that signer's 5,000 as 2,500 burn / 2,500 to the finder, and the requester's balance does not
  move. The mutation supplement's sixth mutant, `O4.voided_pays_requester` (the old ternary), is killed by that test
  alone; the other five are unchanged and still killed (`RECEIPT-o4.json`, 6/6, sha256 7d3af9e691e9b2e2…).
- **`claimOffence` records; `slash` moves the tokens.** A named slasher could call `claimOffence` alone and settle an
  offence with no payment; the hub never does (it claims and then slashes the same free amount in one transaction).
  SPEC now says the "a settled offence has paid" invariant is the hub's call order, covered by the documented trust in
  the named slasher, not the bond's API.
- **Corrected: what makes an open record collectable.** SPEC and the paper said evidence collects "once a reservation
  discharges or a lock expires". A discharge pays the reservation out and debits the bond by the same amount, and a lock
  expiry only lowers the unbond floor, so neither increases slashable stake; a later `deposit`, `cancelUnbond` or
  `releaseReservation` does. Both texts now name those.
- **Verified, no change: V20-O5's caps.** The caps are enforced in `ReceiptDispute` (constructor refuses
  `indemnityBps > 10_000` or `penaltyBps > 10_000` and a zero or oversized `minPenalty`) and pinned on both sides of
  each boundary in `test/S4Survivors.t.sol`; `CifTypes.MAX_AMOUNT = type(uint256).max / 10_000` makes every derived
  amount safe. The first audit pass could not see this because the packet omitted those two files; the reviewer's
  UNPROVEN verdicts are superseded by the code and tests, not by argument.
- Suite 581 passed, 0 failed, 67 suites (`contracts/TEST-RECEIPT.json` sha256 015a42be5ecd5027…). Paper: §5.5 gains the
  routing sentence, §10's limit paragraph the corrected mechanism; §1.9 count 581. Alignment 5/0; claims 142 all
  resolve (C-V16-05's source token and sentence follow the new ternary).

## r52 (2026-12-01): the beneficiary rule as a fourth model, and a fresh-eyes audit of the dispute contract

- **New: `tree/formal/HubEquivocation.tla`.** The rule r51 fixed is now a machine: one request's escrow and one signer's free
  stake, with the beneficiary a function of the status the request had when a decisive report landed (`settled` pays the
  requester, `open` and `voided` pay the finder; the pre-r51 routing is the `FINDER_ON_VOIDED = FALSE` constant). Actions:
  request, settle, a disjoint report that voids and refunds, a disjoint report that taints a settled request, deposit, and
  a decisive report. `HubEquivocation-Safety.cfg` explores 11 distinct states with the type ranges and seven rules: money
  conserved, the requester made whole at most once, a voided request refunded exactly once, a decisive report on a voided
  request paying the finder and nothing to the requester, a decisive report on a settled request paying the requester, a
  decisive report on an open request refunding it and paying the finder, and a tainted request never marked finalized.
  Five mutants are each killed by a named invariant, the pre-r51 routing among them: `h1-voided-pays-requester` dies on
  `VoidedDecisivePaysFinder`, a settled request that pays the finder on `SettledDecisivePaysRequester`, a decisive report
  that voids without refunding on `VoidedRefundedOnce`, an offence claimed twice after a re-deposit on
  `SettledDecisivePaysRequester`, and a taint that keeps the finalized flag on `TaintedNotFinal`. Three single-invariant
  configurations exist only so each mutant's named invariant is the one TLC reports first. `run-tlc.sh` now runs 13
  configurations, `mutate.py` 20 mutants, `SUMS` 25 rows, and the repro kit's row 5 checks the new configuration and says
  thirteen and four. The paper gains §7.10 in both the shipped and the template file; the formal `README.md` gains the
  model's section.
- **Audit: the dispute contract's state machine, by an independent read-only reviewer on numbered copies** (`ReceiptDispute.sol`
  1,040 lines, `CifTypes.sol`, SPEC lines 630-760 and 1180-1200; 11 minutes). It answered six questions and raised one
  defect: a second `checkTrace` for one request would re-book a terminal receipt and could
  double-pay. **Checked and refuted.** `checkTrace` is hub-only (`ReceiptDispute.sol:382`); the hub calls it at most once
  per request, under `q.status != Status.Open` (`InferenceHub.sol:295`) and with `Settled` written in the same transaction
  (`InferenceHub.sol:319`); and `_book` reserves before it writes, on `AttesterBond.reserve`, which refuses any id whose
  reservation is not fresh (`AttesterBond.sol:181`) — statuses run 0 to live to discharged or released and never back to 0
  (`:187`, `:200`, `:215`), so the claimed re-book after a discharge reverts `ReservationClosed`. The one-shot reservation
  id, not a book status check, is the enforceable guard; its in-file answers on turn order, `T*`, `settle` idempotency,
  outcome transitions and hold release were clean, and the game's own turn arithmetic is out of that packet by construction
  (`DisputeBisection.sol`). Recorded so the next audit does not re-raise it.
- **Audit: the dispute contract's money, by a second independent read-only reviewer on the same numbered copies**
  (62 minutes). Six findings, each checked against the bytes before recording here:
  - Clean: every SPEC dispute-table row pays exactly what the table promises (a defended challenge pays the challenger
    `B` with the attester `B * defendBps / 10,000` and the rest burned; a first challenger win on a LIVE receipt pays the
    requester `C + I + R` and the challenger `2B`; a further win pays `2B` only; no winner pays `2B` and marks the receipt
    unsafe), `_discharge` pays exactly the stored `L`, `_refundEscrow` and `_finalize` zero the book before paying, and
    every token path fails closed (`_pull`/`_send` check the balance delta; `settle` re-derives the inflow at
    `ReceiptDispute.sol:623`), so no credit is paid twice or silently stuck.
  - New defect, trusted-boundary class: `checkTrace` (`ReceiptDispute.sol:382`) is the only external write-path without
    `nonReentrant`, and it calls `stake.reserve` and `watchers.open`. Its only caller is the hub (`:383`), so the gap
    matters only against a reentrancy-capable trusted bond or watcher contract; every money move behind it stays
    single-credit. Queued with the next `src/` edition.
  - Two SPEC overclaims (SPEC.md lines 752-755, "so no deployment can accept tier-3 receipts whose liability could not be
    booked or whose amounts could overflow"): the sentence rests on checks the constructor does not make — `bondBps` is
    stored raw (`:344`; `defendBps_ >= 10_000` is refused at `:285`, `bondBps` is not checked), and
    `E = unitPrice * maxUnits` (`:483`) is never bounded, so a deployment can compute a bond above `MAX_AMOUNT` or
    overflow the multiply. Every such deployment fails closed (the multiply or the challenge reverts), but the sentence
    overclaims. Text fix queued for the next edition; the paper does not repeat the claim (`sections/` grep clean).
  - Corroboration of the state audit's secondary finding: `creditFee` (`:748-758`) checks only `status != STATUS_NONE`
    (`:754`) and `escrow != 0` (`:755`), so after `_refundEscrow` zeroes a terminal book a stray re-call re-sets
    `escrow`/`fee`/`payout` — a stale book `heldOf` reports, never payable (every payout path is status-gated).
    Hub-gated, bookkeeping only.
  - **Disposition of the state-audit finding: documentation, no sixth mutant.** Its primary finding (a second
    `checkTrace` re-booking a terminal receipt) was refuted on bytes, so a mutant would model a hazard the deployed
    contracts do not have; the surviving artifacts (the stale `creditFee` book, the missing modifier) live in the dispute
    contract's bookkeeping, which `HubEquivocation.tla` does not model. The hub's beneficiary rule — what the fourth
    model exists to prove — is unaffected by both audits.
- Gates: formal `SUMS` 25/25 (`sha256sum -c --strict`); `run-tlc.sh` 13/13 PASS; `mutate.py` 20/20 KILLED; numbers 167 rows
  0 failures; alignment 5 pairs 0 divergent.

## r53 (2026-12-01): the trusted boundary's last unguarded write, and a constructor that refuses a mis-set share

- **`checkTrace` gains `nonReentrant`** (`ReceiptDispute.sol:382`). The r52 dispute audit found it the only write path
  any caller can reach without the guard: it refuses non-hub senders after the guard and then calls `stake.reserve` and
  `watchers.open`, so the gap mattered only against a reentrancy-capable trusted bond or watcher contract. The two
  external writers that still lack the modifier, `reveal` (`:1024`) and `pay` (`:1028`), are both `onlyAdapter`; every
  other non-view external function carries it. The test addition rides in `T3.t.sol` (the bad-parameters test's
  `"bond share"` case, placed after the `10_000` defend-share case because a `bondBps` of 10_001 reverts first).
- **The constructor refuses a bond share above the whole escrow**: `if (bondBps_ > 10_000) revert BadParams("bond
  share");` (`:285`), beside the `defendBps_ >= 10_000` and indemnity/penalty checks of the same form. The audit's
  finding had two parts; re-measured against the bytes, the first holds and the second does not:
  - Holds: `bondBps` was stored raw (`:344`), so a deployment could book a bond larger than the escrow it secures (up
    to 6.55x, at 65,535 basis points).
  - Does not hold: nothing could overflow or exceed `MAX_AMOUNT`. `bondFor` (`:793-796`) multiplies `uint128
    unitPrice` (`InferenceHub.sol:38`) by `uint32 maxUnits` (`:37`) and by `uint16 bondBps`, so the product is below
    2^176 and the bond below 2^173, against `MAX_AMOUNT = (2^256-1)/10^4`, about 2^242.6 (`CifTypes.sol:44`).
  The refusal is therefore a construction-time sanity check on a basis-point parameter, not a fix to a reachable money
  path; deployments at or below 10,000 are unaffected, and no deploy script, test fixture or design table in the tree
  sets a share above it.
- **The SPEC sentence now names what the constructor enforces**: `bondBps` at most 10,000 (`"bond share"`, v22 M2).
  The previous sentence claimed no deployment "can accept tier-3 receipts whose liability could not be booked or whose
  amounts could overflow" - an overclaim relative to the checks made, and (per the widths above) an unreachable
  failure. The `E`-overflow and bond-over-`MAX_AMOUNT` cases still fail closed at runtime and are no longer claimed.
- **`OffencePaidOnce`, the rule §7.10 stated in prose but did not model**: `HubEquivocation.tla` gains
  `offencePaid => burned = (IF BURN < F THEN BURN ELSE F)` and `Safety` now carries it (nine safety invariants). No new
  variable: `offencePaid` already implies exactly one decisive transition, so the burn is exactly `min(BURN, F)` when
  it holds. `HubEquivocation-OffenceOnce.cfg` checked `SettledDecisivePaysRequester`, which is not what the h4 mutant
  breaks; it now checks `OffencePaidOnce`, and `mutate.py`'s h4 target moves with it. Evidence: `run-tlc.sh` 13/13
  PASS; `mutate.py` 20/20 KILLED (h4 by `OffencePaidOnce`, and with the mutation applied by hand TLC prints
  "Invariant OffencePaidOnce is violated"); `SUMS` 25 rows, `sha256sum -c --strict` rc 0.
- **The served page's edition notes now carry their own dates and publish order.** Each build inserted its new
  announcement above the previous edition's paragraph, which was the wrong anchor once the r47-r51 editions landed in
  one day: ten mid-page paragraphs carried 29 November for editions published on 1 December, and sat oldest-below.
  This publish's page step replaces those ten, in publish order, with their real dates (r51-r47 1 December, r46 30
  November; r41/r40/r38/r37 unchanged at 29 November), and the new r53 paragraph goes at the top. Nothing else in the
  page changes but the two new download cards; the download card also corrects the economics-file count it states
  (the served `econ/` holds sixteen files, not ten).
- **Directory modes: every directory in the served tree is 0700.** r55 and r56 served `econ/` at 0755, a NIT both
  fresh-eyes audits raised. The publish template now chmods the whole staged tree to 0700 and refuses unless the count
  of non-0700 directories is zero.
- Not changed, recorded: `creditFee`'s stale re-set after a terminal book is zeroed (`:748-758`) stays
  documentation-only. Every path to it is hub-gated and never payable, and closing it needs a semantic choice about
  which status may book a fee rather than a guard.
- Gates: formal `SUMS` 25/25; `run-tlc.sh` 13/13 PASS; `mutate.py` 20/20 KILLED; contract suite 581/581, 67 suites;
  numbers 167 rows 0 failures; template alignment 5 pairs 0 divergent; rendered gate 0 findings; claims 142, all
  pointers resolve; publish DRY 0 findings from both scanners, 396 files, 0 write bits, 100 directories all 0700.

## r54 (2026-12-01): the trace check's lock pinned by a test, and two SPEC sentences corrected to the bytes

- **`contracts/test/Reentry.t.sol` (two tests) pins the lock r53 put on `checkTrace`.** `ReenteringToken` extends the
  fixture token: `arm(target, payload)` stores a target and calldata, and its `transferFrom` calls the target with
  them, records the first four bytes of the revert data and completes the transfer. A revert inside the re-entry
  therefore does not abort the pull, which is what lets the test read the guard's own error. The bond pull in
  `challenge` (`_record`, then `_pull(msg.sender, b * 2)`, `ReceiptDispute.sol:494-500`) is the hook: the test settles a
  corrupted receipt (`_settled(8, 2)`; a truthful trace reverts `SameOutput` before any pull happens), arms the token
  with `checkTrace("", false)`, challenges, and asserts the token saw `Locked()` (`0x0f2e5b6c`). A second test sends
  `checkTrace` from a stranger and asserts `NotHub(address)` (`0x727fe12b`), so the first assertion is not vacuous.
- **Measured, not assumed:** the suite passes on the tree; with `nonReentrant` deleted from `checkTrace`'s declaration
  (`:382`, the only edit) the first test fails — the token sees `0x727fe12b` where the test requires `0x0f2e5b6c`. The
  test fails if the modifier is dropped *or moved after the sender check*, which a test of "the modifier exists"
  would not.
- **Two SPEC sentences corrected (text only; no contract source byte changed).** (1) §5.2 said `creditFee` refuses,
  once it holds a non-zero charge, "any further call for it" (`BadSum`). The guard is `bk.escrow != 0`
  (`InferenceHub.sol:748`), which after a VALID payout is zero: the one-booking rule is the hub's — a request settles
  once (`NotOpen`) — and `creditFee` takes no other caller (`NotHub`). The sentence now says exactly that. (2) §8.2
  said a repeated `taint` "changes nothing"; it changes no state and re-emits `ReceiptDisproven` (`:618-621`).
- **Independent read-only audit of `InferenceHub.sol`'s escrow and finality path** (the file is unchanged since r53,
  `3ea0f072a0f5`). Eight questions went to a reader on a separate model; all eight came back CLEAN and every quote was
  re-checked against the bytes. The notes it raised are documentation-level and recorded rather than fixed:
  `_finalize` zeroes only `bk.escrow`, leaving `fee`/`payout` as the split's record (`:922-939`); `canFinalize` answers
  true for a VALID receipt before the taint check (`:724-730`), as §8.2 already states, and finalize has spent the
  finality, so no money moves; `taint` does not clear `finalized`/`final_` (`:610-620`, with the contract's own
  comment stating why — a tier-3 window is never zero and finalize waits on live claims) while equivocation clears
  both (`:555-557`); `_refundEscrow` is reachable once per receipt (`:904-909`); a dispute's `_pull` is balance-checked
  (`TokenMisbehaved`, `:977-983`); and `_checkBinding` admits `units == 0` (`:410`), which is the design — an empty
  execution claims nothing.
- **No new numbered rule.** The pin lives in §7.1 and here rather than as `T3-27` in `SPEC-RULES.md`: a new rule moves
  the measured rule-index counts (`C-R23-03`: 113 defined, 103 anchored, 71 killed) and the anchor chain has no in-tree
  rebuilder, so the rule list stays at 113 and the suite carries the pin.
- **Two independent reviews of the served bytes precede the swap** (packet `cif-r54-20261201`): the diff, the new test
  file, the new `TEST-RECEIPT.json` and the gate logs, both gitleaks scanners clean.
- **The served page** gains this edition's paragraph above r53's; the two download cards and the stable aliases move to
  r54. Nothing else in the page changes.
- Gates: formal `SUMS` 25/25; `run-tlc.sh` 13/13 PASS; `mutate.py` 20/20 KILLED; contract suite 583/583, 68 suites
  (`TEST-RECEIPT.json` `14a8cc896390a80ded8d20b1`); numbers 167 rows 0 failures; template alignment 5 pairs 0
  divergent; rendered gate 0 findings; claims 142, all pointers resolve; publish DRY every gate passed, 0 findings
  from both scanners, 7 changed/added of 396 files, fresh 0444 inodes 7, 0 write bits, 100 directories all 0700.
  Artifacts: md `b5a9b5ea` 233,358 B; pdf `f43fc0c7` 330,409 B, 47 pages; page `e8df4f09` 79,317 B.
- **Not served.** r54 was built, reviewed and gated as recorded here, but the watcher audit that finished while it
  waited found a griefing path in `WatcherRegistry.deposit`; the fix changes contract bytes, so this edition was
  withdrawn unserved and the section above stands as the record of what was built. The published successor is r55.

## r55

- **A quotable griefing path in `WatcherRegistry.deposit`, from the watcher audit run beside r54's review, reproduced
  line by line.** Fix A's floor tested `bondOf` (`deposit:384-386`: `if (bond == 0 && amount < minFirstBond)`). A
  watcher that joined at `minFirstBond`, then called `requestUnbond(bondOf)` — allowed, because the bond left behind is
  zero (`:406-407`) — and then deposited 1 wei passed the floor, because `bondOf` was still the minimum while the whole
  bond was pending. After the cooldown `withdraw` paid the minimum out and left `bond == 1` (`:436-441`); `bond == 0`
  was false, so `_freeSlot` (`:438`) never ran: the slot stayed taken at a bond of 1 wei with the minimum recovered.
  65,536 such slots reach the cap (`SLOTS = 65_536`, `:97`) and every newcomer's first weight write reverts
  `TooManyWatchers` (`:871`). The capital the parameter rule assumes (`65,536 × minFirstBond`) drops to 65,536 wei plus
  gas.
- **Fix: the floor is on the bond the slot holds, not on `bondOf`.** `deposit` computes
  `uint256 free = bond - pendingOf[msg.sender];` and refuses `amount < minFirstBond` when `free == 0` (`:386-388`):
  the first deposit, and one made while the whole bond is asked out and its slot is still held. The comment above the
  function says why, and SPEC.md §8.2 states the same rule.
- **Test:** `contracts/test/ZombieSlots.t.sol` gains
  `test_ZombieFlood_a_dust_deposit_cannot_revive_a_slot_after_its_bond_is_asked_out` (the file now holds 11 tests). It
  walks the path: the dust deposit after `requestUnbond(minFirstBond)` reverts `BondBelowMinimum` and moves no money, a
  whole minimum put back while the unbond is pending keeps the slot at its floor, and the full exit frees it
  (`freeSlotCount() == 1`). **Mutant (measured):** with the check reverted to `bond == 0` the new test fails on the
  deposit the exploit needs (`next call did not revert as expected`); the fixed tree passes it.
- **Documentation, not code:** the audit's other notes were re-checked and are documentation.
  `rawFulfillRandomWords` stores `keccak256(abi.encode(word))`, not the word (`WatcherRegistry.sol:57-58`, and SPEC.md
  §8.2 now says so). δ ≥ 2 is enforced by the dispute contract itself (`ReceiptDispute.sol:317`), and
  `cMin >= commitWindow` is refused (`:321`), so `commitDeadline - cMin` (`:463`) is never in the past through
  `ReceiptDispute`. A zero attester is unreachable without that contract, and `commitDeadline` is documented in place.
- **Claims:** `C-V22-05` moves its source token to the new guard, adds `uint256 free = bond - pendingOf[msg.sender];`
  and the new test, and its sentence now states the zero-start rule. 142 claims, all pointers resolve.
- **No new numbered rule**, as at r54: `SPEC-RULES.md` is unchanged.
- **The repro kit's `gas/` is its frozen bench** (`PINS.txt` keeps `gas/contracts/src/WatcherRegistry.sol` at
  `15668dd1…`, the pre-fix source): row 4 reproduces the gas receipts measured on that bench, and it is not the release
  tree's source. The release's own source is in the tree this section cites.
- **Gates on r55's bytes:** contract suite 584/584 in 68 suites (`TEST-RECEIPT.json` `f5debc7981c18199c2f1`); formal
  `SUMS` rc 0; `run-tlc.sh` 13/13 PASS rc 0; `mutate.py` 20/20 KILLED; numbers 167 rows 0 failures; template alignment
  5 pairs 0 divergent; rendered gate 0 findings; claims 142, all pointers resolve.
  Artifacts: md `92bd2d0f` 234,392 B; pdf `25f436f0` 331,946 B, 47 pages; page `43d296f7` 79,636 B.

## r56 (2026-12-01): the tier-3 money path as five stateful invariants, and a SPEC sentence corrected to the code

- **Test-only and documentation-only: no contract byte changes**, so no Security ACCEPT_SOURCE. The edition's substance
  is `contracts/test/InvariantT3.t.sol`, plus the `SPEC.md` V20-O2 correction below.
- **New suite `contracts/test/InvariantT3.t.sol`** (5 tests). A stateful handler over the tier-3 money path —
  `claimSeat`, `closeWatch`, `close`, `finalize`, `settle`, the two withdraws and `bond` — driven from a seeded state:
  a settled receipt whose trace takes a wrong step at 5, a drawn watch with all three seats committed, and the honest
  seat's claim played to a decision. Five invariants, each asserted after every handler call:
  1. `invariant_bond_ledger_is_exact`: `token.balanceOf(AttesterBond) == Σ bondOf(actor)`;
  2. `invariant_registry_ledger_is_exact`: `token.balanceOf(WatcherRegistry) == Σ (bondOf + claimable)`;
  3. `invariant_dispute_ledger_is_exact`: `token.balanceOf(ReceiptDispute) == Σ claimable + heldOf(id) + the claim's
     2 × bond while the game has decided for the dispute contract and `settle` has not run`;
  4. `invariant_status_respects_the_watch`: a VALID receipt has a complete watch and is not tainted; an INVALID one is
     tainted;
  5. `invariant_reservations_are_funded`: `reservedOf ≤ bondOf` and `pendingOf ≤ bondOf`.
  At the repository's own `runs = 64, depth = 64`, each invariant runs 4,096 handler calls: 5 passed, 0 failed, 2.94 s.
- **The suite's value is that it kills planted flaws, measured.** Two mutants of `WatcherRegistry` in a scratch copy:
  (a) `claimSeat` credits the seat's `W` without the `seatMoney` pull and the `TokenMisbehaved` check → invariant 2
  fails `registry balance != bonds + credits: 4000 != 4500`; (b) `closeWatch` credits 1 wei to the attester with no
  money behind it → invariant 2 fails `4000 != 4001`. Both restored, the released bytes pass.
- **`T3Fixture.setUp` is now `virtual`** (test-only) so the suite can seed the decided claim in its own `setUp`; no
  other suite's behaviour changes.
- **`SPEC.md` V20-O2 (was `:1431-1434`) corrected.** The stale sentence said a replay of the same evidence "takes each
  new free deposit". V20-O4 in the code settles `keccak256(abi.encode(requestId, who))` through `claimOffence` /
  `offenceSettled` at the first nonzero `free`, so a replay takes nothing; the sentence now says that. No numbered rule
  was added: a `T3-27` would move the `C-R23-03` rule-index counts `check_numbers.py` pins.
- **`contracts/TEST-RECEIPT.json` regenerated from the run: 589/589 in 69 suites**, sha `58ac1f36a26c460aa7a1…`.
- **Gates on r56's bytes:** numbers 167 rows 0 failures; template alignment 5 pairs 0 divergent; claims 142, all
  pointers resolve; formal `SUMS` `sha256sum -c --strict --quiet` rc 0. `run-tlc.sh` and `mutate.py` were not re-run:
  no `.tla`/`.cfg` byte and no contract source byte changed since r55's green runs (13/13 PASS, 20/20 KILLED).
  Artifacts (md, pdf, page) are recorded in `publish-kit-r56/work/EDITION.json` and the r56 ledger row.

## r57 (2026-12-01): the measured edition — a live join-and-handover measurement and a re-recorded gas bundle

- **Test-only and bench-only. No contract source or `.tla`/`.cfg` byte changes**, so no Security ACCEPT_SOURCE.
- **`bench/live_join.py` was rewritten to a working deployment.** The previous design deployed the seven contracts
  from a single Solidity helper (`script/DeployBench.s.sol`) whose embedded creation-code exceeds the deployment size
  limit (the hub's creation alone is 25,552 bytes, the dispute's 46,757). The runner now drives `forge create
  --broadcast` per contract (token, bond, registry, watchers, spec, hub, dispute) and re-derives the dispute address
  as `createAddressAt(deployer, 8)`, wiring the chain in the correct order (addSlasher(registry), setReserver(dispute),
  hub, dispute, setDisputes(dispute), addSlasher(hub), freezeSlashers()), with hard checks on every wiring transaction.
  Notable wire-up fix: the EOA nonce starts at 0, so the dispute is the eighth create, not the ninth (r57's first run
  verified the whole chain and reverted the dispute for exactly that reason).
- **§6.7 gains its devnet half, from the live receipt.** `LIVE-JOIN-RECEIPT.json` carries the full measurements
  (8 fresh joins, the handover, the tier-3 request, the two honest refusals); the isolated gas bench half is unchanged.
  Component numbers move nowhere except the re-recorded bundle's whole-run totals (−4,930 each), which is not cited by
  §6.7.
- **The r55/r56 gas bundle was stale and is re-recorded here** (see the r57 ledger row): the receipts pinned
  pre-r55 contracts; the re-computed receipts agree on every number the paper cites and the paper's numbers do not move.
- **Run:** chain id 31337 (fresh anvil), deploy block 12, eight joins in blocks 15–36 (3-block spacing), the handover,
  the tier-3 opening request in block 45, the two honest refusals printed. PROVED verdict, byte-for-byte in
  `bench/LIVE-JOIN-RECEIPT.json`.
- **Gates on r57's bytes:** numbers 184 rows 0 failures (a rise from 167 rows in r56: 3 new §6.7 devnet-half rows);
  template alignment 5 pairs 0 divergent; claims 142, all pointers resolve; rendered gate report-mode AGREES; pinned kit.
- **Artifacts (md, pdf, page):** md `16449237b0b3` 241,059 B; pdf `35419e141998` 340,458 B, 49 pages; page `dcac81747441`
  81,407 B; kit `publish-kit-r57/REPORT.json` (sha `07d05fa5`, repoint script).

## r58 (2026-12-02): the unbond floor, the seated exit and the empty seat

- **The `requestUnbond` floor now reports the bond left behind.** `WatcherRegistry.requestUnbond` refuses a partial
  withdrawal with `BondBelowMinimum(left)`, where `left = bondOf - amount` is the quantity the caller acts on; before this
  edition the rule was ambiguous about whether the error named the amount asked out, and both suites pinned the other
  reading. `SPEC-RULES.md` T3-16 now names the quantity. The error's parameter was renamed `amount -> bond` (ABI-neutral).
  Security ACCEPT_SOURCE 2026-12-01T20:41:05Z binds `contracts/src/WatcherRegistry.sol` `b076afb7…`,
  `contracts/test/SeatPoolEmptySeat.t.sol` `7823c1e4…` (added; 2026-12-01T22:06:18Z), `contracts/test/ZombieSlots.t.sol`
  `ec209898…`, `contracts/test-indep/IndepWR_WR1.t.sol` `594871a7…`, `SPEC-RULES.md` `b09fea22…`,
  `design-v22/SPEC-V22-ZOMBIE-SLOTS.md` `ba991c50…` and `claims/CLAIMS.json` `930d3135…` (claim 114).
- **A seated watcher is held to its watch's T*.** `requestUnbond` and `withdraw` revert `Locked` and move no money while
  the seat is inside a live watch; at T* the withdrawal goes through, the bond leaves and the slot is freed.
  `contracts/test/ZombieSlots.t.sol` walks that path (`test_SeatedWatcherExit_locked_to_TStar_then_slot_freed`) and pins
  the floor at one wei below the minimum (`test_UnbondFloor…`, `MFB - 1`).
- **The empty seat is pinned.** `contracts/test/SeatPoolEmptySeat.t.sol`, a thin watch of three with two weighing
  watchers: the empty seat's bounty joins the pool and the paid seat takes `2B + k*BOUNTY` at `closeWatch`; with no paid
  seat `closeWatch` releases every reservation, the empty one included, before the receipt's close releases the charge.
  `k > 3` is a constructor refusal (`BadParams("watch seats")`), so a thin watch is the only route to an empty seat.
- **`INDEP-SUITE.md` moves one row.** `IndepWR_WR1.t.sol` is recorded at its r58 bytes with a third-edition addendum that
  carries the lead's edit: the two expectations that read the ambiguous argument now expect the left-behind value, and
  the marker that said the rule was open is gone because it is now written. The receipts that describe earlier runs keep
  the sha they ran against.
- **§7's gas table is re-rendered from the tree's receipt, and it corrects the r57 edition.** The shipped r57 §7 carried
  pre-re-record numbers for the dispute scenarios (1,557,211 against the receipt's 1,557,229, and three more), so it
  disagreed with the `contracts/bench/GAS-RECEIPT-T3.txt` it also shipped; the render now takes every row from that
  receipt. The tier-2 settlement row, which existed only in the shipped file and not in the template, is now a keyed
  template row (`485,826`). Erratum, stated so a reader comparing editions sees why those rows move: r57's §7
  dispute-gas table disagreed with the `GAS-RECEIPT-T3.txt` r57 shipped, because §7 was rendered before that receipt
  was re-recorded (17:02Z); r58 states the receipt's values.
- **§10's marker census moves with the settled rule.** The accepted edit removes one whole-word `AMBIGUOUS` marker: 100
  markers in 25 of the 26 independent files, 99 in comments and one in a runtime diagnostic (was 101 and 100).
  `check_numbers.py`'s pin and the template's two numbers moved together.
- **Gates on r58's bytes:** the full suite 596 tests in 72 suites, 0 failed, `contracts/TEST-RECEIPT.json` `05ac7c13…`;
  the four gas receipts re-recorded on `b076afb7` reproduce the pinned r57 receipts line for line except timestamps and
  timings, and no number line moved (`check_gas.py`, `gas-kit-r58`); `check_numbers.py` 184 rows, 0 failures; template
  alignment 5 pairs, 0 divergent; two independent reads of the reservation ledger and the claim-and-close matrix found no
  money-path defect (their two notes, `creditFee` trusting `onlyHub` and a Merkle leaf separated by the seat commitment,
  change no money path).

## r68 (2026-12-04): which anchor sets' equivocation evidence binds a request, and the registry's freeze disclosed

- **Equivocation evidence voids or taints a request only when both receipts name an anchor set within the request's
  bounds.** Until r68, `reportEquivocation` authenticated each receipt at its own `anchorSequence` and then acted
  whatever that set was, so a pair signed under a retired roster's set, or under one accepted after the request settled
  (whose window a publisher may backdate), voided an open request or tainted a settled one that the set never governed.
  `request` now stores `anchorFloor`, the registry's head sequence less the request's `maxAnchorLag` (zero when the head
  is not past the lag), and settlement stores `settledHead`, the head its anchor check read; the two `uint64` fields
  share the slot that holds `settledAt`. `_couldGovern` admits a sequence at least `anchorFloor` and, for a settled
  request, at most `settledHead`. Every set that could have settled the request is within those bounds, but not every
  set within them could have: neither the set's validity window nor the request's deadline is checked, so a set
  accepted after an open request's deadline passed unanswered still binds it, and voiding then credits exactly what
  `refund` would. A pair that binds acts as before and emits `ReceiptEquivocation`; one that does not leaves the
  request and its money as they were and emits `EquivocationNotBinding`. An expired request still reverts `NotOpen`,
  whether the evidence binds or not. `SPEC-RULES.md` HUB-E1, `SPEC.md` (the state diagram, the taint rule, the
  cross-roster bullet and V19-O9) and claims C-V15-18, C-T3-16 and C-R68-01 (ENFORCED) state the rule.
- **Slashing and its beneficiary do not depend on binding.** Every key that signed both receipts loses its free stake
  either way, and the unburned share goes to the requester of a settled request and to the caller otherwise (r51,
  HUB-E3). A beneficiary that followed binding would let a signer file non-binding evidence against itself first and,
  because the bond answers one offence per request and key (r49), take the requester's share of a later binding report.
- **Six tests, and a gas test that now measures its boundary.** `test/Hub.t.sol`'s r68 block: a retired roster's pair
  binds nothing, and after the new roster settles the request the old pair leaves the final answer untainted; a roster
  accepted after settlement cannot taint it, alone or paired with the settling roster, whose own pair still does; a set
  accepted while the request was open binds, alone and paired with the old roster; the floor is the head at request
  less the lag (2 at head 3 with lag 1: set 1 does not bind and set 2 does; lag 3 leaves floor 0, so set 1 binds); a
  staked double signer loses its stake on non-binding evidence, to the caller on an open request and to the requester
  on a settled one, with neither request changing; and a request made under set 1 and settled under set 2, accepted
  while it was open, records 2 as its settled head, so set 2's pair taints it. With the head written at request
  instead of at settlement, the other 617 tests pass and this one fails. r68's cheaper settlement let 780,000 gas, the
  highest of the fixed limits that r67's version of
  `test_callback_gas_floor_holds_for_every_relay_that_could_verify_but_not_deliver`
  expected to fail, settle. The test now finds the least gas that settles by bisection, checks that four amounts below it
  revert with `InsufficientGas` and leave the request open, and checks, with `GasProbeConsumer` recording `gasleft()`,
  that the least amount still gives the consumer its allowance less at most 2,000 gas and never more than its allowance;
  the hub's floor is unchanged.
  `formal/HubEquivocation.tla` models one request's money routing without anchor sets, so the binding rule rests on
  these tests, not on the model.
- **Four more tests (the r68 addendum), each with the mutant it catches.** A review of the first six found paths they
  left unpinned. An expired request reverts `NotOpen` even for a pair under a retired roster, so the status check does
  not wait on the binding check (`test_equivocation_on_expired_request_reverts_even_when_not_binding`). A binding pair
  against a request already voided by a disjoint pair emits `ReceiptEquivocation` with status Voided, credits no second
  refund, pays the caller the unburned 2,500 of a staked double signer's 5,000 and leaves the requester's balance as it
  was; once the signer has deposited again, the same evidence takes nothing more
  (`test_binding_evidence_on_a_voided_request_pays_the_finder_once_per_offence`). A retired roster's pair against a
  voided request emits `EquivocationNotBinding` and changes nothing
  (`test_non_binding_evidence_on_a_voided_request_emits_not_binding`). A set accepted after an open request's deadline
  passed unanswered still binds it, and voiding credits what `refund` credits a twin request
  (`test_set_accepted_after_the_deadline_binds_an_open_request`). Each test was run, in the full suite, against a hub
  mutant it should catch: checking `NotOpen` only for binding evidence fails the first and no other test; paying the
  requester of any request that is not open (r51 pays it only once settled) fails the second and r51's
  `test_a_second_report_on_a_voided_request_pays_the_finder`; admitting any set for a voided request fails the third
  and no other; and voiding an open request only up to its deadline fails the fourth and no other.
- **Size.** r68's logic took the hub from r67's 24,068 bytes to 24,664, 88 over EIP-170. It now reads the registry
  through three private pass-throughs (`_anchor`, `_roster`, `_headSequence`), each the one place its registry view is
  called, and is 23,965
  bytes, 611 under the limit (initcode 24,926). Builds of variants against the 24,664-byte code measured the pieces: the
  three helpers save 699 bytes (`_anchor` and `_roster` alone 593), the binding check costs 152 and the
  `EquivocationNotBinding` event 73; the event, the revert for statuses other than Open, Settled and Voided, and the
  checked floor subtraction are kept. `ReceiptDispute` is 55 bytes larger (23,839; initcode 46,932, 2,220 under
  EIP-3860) with its source unchanged, because it decodes `requestOf`'s longer struct. `design-v22/SIZES-V22.txt` is
  re-captured on r68's bytes (`286d2925…`, `forge build --offline --sizes --force`); against r67's capture it differs
  in the compile time, the hub's and the dispute contract's rows, a row for the test helper `GasProbeConsumer`, the
  line numbers of lint notes in the two changed files, and the order in which forge-lint prints its notes, which moved
  for untouched files as well. `design-v22/SHA256SUMS` moves with it (`d628131d…`; 73 rows, 0 bad).
- **Gas.** Settling costs 15,540 to 15,545 gas less at every tier: 453,364 at tier 1 (r67: 468,909), 471,281 at tier 2
  (486,826) and 809,918 at tier 3 (825,458), and 16,030 less with sixteen packed payees (813,628; r67: 829,658). With
  `maxAnchorLag` 0, as in these benches, `request` writes the floor into the slot that holds `settledAt`, so settlement
  no longer creates a slot. `request` also reads the registry's head sequence instead of copying its head record, which
  only a tier-2 request still reads, for the roster size: a tier-1 request costs 330,298 (r67: 338,097) and a tier-2 one
  375,635 (r67: 351,528). `reportEquivocation` costs 1,977 more for the two bounds it reads (287,751 inside the window,
  290,587 after finality); `challenge` costs 532 more (659,867 in the 8-step dispute with a lying receipt, every
  whole-dispute total moving by the same 532) and `hub.finalize` 970 more (139,266), because `requestOf` returns two more
  fields. `bench/GAS-RECEIPT-T3.txt` (`b91668d5…`) and `bench/HUB-GAS-REPORT.txt` (`2acd3250…`) are re-recorded on
  `3f8cf3a4…`; `bench/record_hub_gas.py` now also records the tier-2 test, and the same recorder run on r67's bytes
  (`28d84dca…`) the same day gave the r67 request figures above. r67's other figures are its own T3 receipt, recorded
  2026-12-03 on those bytes. The QVM and join receipts keep the shas they ran against. `HUB-GAS-REPORT.txt` also pins
  `test/Hub.t.sol`'s sha256, so recording it again after the r68 addendum's four tests moved it from `e3e000a8…`, with
  every figure unchanged.
- **`requestOf` returns two more fields.** `Request` has `anchorFloor` and `settledHead` between `finalized` and
  `receiptDigest`, and the hub has one more event. `ReceiptDispute` reads the struct by field name and needed no change.
  An integrator that decodes `requestOf` by position, or filters the hub's events, takes r68's ABI; r67's client kit
  (`abi/InferenceHub.json`) describes r67's bytes, so an r68 edition ships its own kit.
- **The registry's freeze, disclosed (R68-O1; C-R68-02, OPEN).** The registry has no counterpart to r68's rule:
  `AnchorSetRegistry.reportEquivocation` accepts a body that conflicts with the accepted one at any accepted non-genesis
  sequence, signed by f+1 of that set's predecessor roster however old, and freezes the registry for good. So f+1 keys
  of any roster that ever authorised an accepted set can stop a deployment, and it costs them nothing unless they signed
  the accepted body and still hold free stake: members who rotated out and withdrew lose nothing, and a quorum disjoint
  from the accepted body's signers slashes nobody. `test/Registry.t.sol`'s
  `test_equivocation_evidence_is_signed_by_the_predecessors_roster_not_the_head` shows an old roster freezing it after
  a rotation. r68 changes no registry code. `SPEC.md` (the registry's `reportEquivocation` and Section 12) and section 9
  state the item and the options.
- **Corrected on the way.** Each of these predates r68. `SPEC-RULES.md` HUB-E3 still paid an already-voided request's
  requester, the pre-r51 rule, and now names the caller, as the code has since r51. C-QVM2-07 said the largest QVM v2
  demonstration was two blocks of width 64 and now names the BERT-tiny classifier measured outside the suite (v21).
  `SPEC.md`'s size sentence gave `AttesterBond` and `AnchorSetRegistry` as 7,638 and 11,692 bytes, older builds' sizes
  (r67's build: 8,060 and 12,725). Section 9 said the hub "has 40 bytes left" under EIP-170, true at v22 only (r67:
  508), and is dated now. Section 1's hub-gas paragraph and `SPEC.md` section 10 still gave r22's figures (338,101,
  531,652 and 823,653), while the `HUB-GAS-REPORT.txt` r67 shipped had been recorded on 2026-11-30 against an earlier
  hub (338,101, 531,692 and 823,693); both now give r68's figures beside r67's from the same recorder. Section 1 lacked
  a "The" before "website reads the total". A stray 41,629-byte JSON file named `--check` at the tree root (QVM
  arithmetic corner-coverage notes, written 2026-12-03, listed in no manifest) is removed. r68's own insertions moved
  the forwarder-mode entrypoint that C-V16-07 cites from `InferenceHub.sol:236` to `:246`, and the claim follows it.
  `SPEC-RULES.md` HUB-E1 said an already-voided request's signers are "slashed again"; a key whose offence on that
  request is already settled loses nothing more (V20-O4), and the rule now says so. HUB-E1 now also states that an
  unknown request id reverts (`UnknownRequest`), as the code does. Section 1's list of the tests added since r21 is not
  complete, and now says "among others". Line citations in dated sections and design records (the header of
  `formal/HubEquivocation.tla`, for one) cite their own edition's bytes and are left as written.
- **Gates on r68's bytes:** the full suite 618 tests in 73 suites, 0 failed (r67: 608), `contracts/TEST-RECEIPT.json`
  `7298801b…`; `claims/check_claims.py` 144 claims (ENFORCED 89, TESTED 22, DESIGN 5, ASSUMED 4, OPEN 21, MEASURED 3),
  ALL POINTERS RESOLVE; the sizes and receipts above; `design-v22/SHA256SUMS` 73 rows, 0 bad. Security's ACCEPT_SOURCE
  on `contracts/src/InferenceHub.sol` `3f8cf3a4…` and `contracts/test/Hub.t.sol` `5472e46e…` comes before any r68
  edition is built.

## r69 (2026-12-05): the registry's freeze bounded in time (R68-O1), and one offence slashed once at the registry

- **Equivocation evidence freezes the registry only while it is timely.** Until r69,
  `AnchorSetRegistry.reportEquivocation` froze the registry for good on evidence from any roster that ever authorised an
  accepted set, however old (R68-O1, disclosed in r68). The registry now records, per publishers digest, when those
  publishers last stopped governing (`tenureEnd`, written in `_accept` when a set with other publishers is accepted, by
  either entrypoint). Evidence freezes the registry only if the publishers of the predecessor that governed the
  challenged sequence are the head's, or stopped governing less than `EVIDENCE_WINDOW` (30 days) ago (`_timely`). Later
  evidence emits `LateAnchorEquivocation`, still slashes the keys that signed both sets, once per offence (below), and
  leaves the registry live. `SPEC.md` (Section 5.1's `reportEquivocation`, the lock bullet, V16-O2 and Section 12),
  `SPEC-RULES.md` REG-5b and REG-10 to REG-10c, and claims C-R68-02 (OPEN to ENFORCED), C-R69-01 (OPEN), C-R69-02 and
  C-R69-03 (ENFORCED) state the rules; `IAnchorRegistry` declares the new event and `tenureEnd`.
- **The window runs from the hand-over and is as long as `MAX_SET_WINDOW`.** Under a nonzero floor every set a roster
  authorised, the hand-over set included, expires within 30 days of its acceptance, so evidence about any of them
  freezes while that set is valid. The window is counted from the hand-over, not from the expiry of the roster's last
  set: `publish` does not require the head to be live, so f+1 keys of an expired head can hand the registry over, and
  for 30 days f+1 of the outgoing roster's other members can still veto that by freezing it. The head's publishers are
  never late, and a roster that governs again is timely again. What the bound gives up: a roster that equivocated,
  handed over and is found out more than 30 days later no longer freezes the registry.
- **Under a nonzero floor the hand-over locks the outgoing roster for the window** (`_lockOutgoing`, REG-5b): every
  member, those that stay on included, and also when the hand-over changes only the configuration, so none can unbond
  below the floor while its roster's evidence can freeze. The lock deters double signing only: another slasher can
  still take the floor (V20-O2), and a conflicting quorum disjoint from the accepted set's signers still freezes inside
  the window and slashes nobody, as before.
- **Four residuals** (SPEC Section 12, C-R69-01, OPEN): (a) a genesis roster that never staked (REG-3) freezes for free
  inside its window; (b) members whose last set expired before a late hand-over, and who asked to unbond in between,
  freeze for free inside it, the lock only delaying their payout; (c) the window bounds the freeze, not settlement: a
  receipt executed under a set before its `validUntil` can settle up to `maxReceiptAge` later, after the window of the
  roster that authorised the set has closed, when evidence about that set only slashes; (d) at a zero floor
  `MAX_SET_WINDOW` is off, so a set can stay valid after its roster's window has closed. A `_documented_limit` test pins
  each of (a), (b) and (d).
- **Late evidence that can slash nobody changes no state.** About a record accepted in forwarder mode, which stores no
  signer bitmap, or with no bond contract, late evidence emits `LateAnchorEquivocation` and neither freezes nor slashes
  (`test_r69_forwarder_mode_late_evidence_neither_freezes_nor_slashes`). Its registry carries the bond, unlike the older
  `test_forwarder_mode_stores_no_bitmap_and_slashes_nothing`, whose stake assertions cannot fail.
- **One proved offence is slashed once at the registry (C-R69-03).** The registry slashed by `slashableOf` at every
  filing, so one double signing reached every later deposit of the same signer, by anyone who refiled the evidence or
  filed another conflicting body for that sequence; r49 had closed V20-O4 at the hub only. `_slashIntersection` now
  claims each `(sequence, signer)` with `claimOffence` under the key REG-10b states,
  `keccak256(abi.encode(keccak256("cif15/anchor-offence"), chainid, registry, sequence))`, a hash domain apart from the
  hub's request ids, and the first filing that finds free stake settles the offence.
- **Three designs were built before one was chosen.** All three bound the window the same way. Candidate 1 had no lock:
  members could unbond once their last set expired and freeze for free while the window was still open. Candidate 2
  locked members to `validUntil + EVIDENCE_WINDOW` and started the window at the head's expiry when that came first, so
  a hand-over 30 days or more after the head expired made the old roster's evidence late at once, and the veto against a
  take-over by stale keys was gone. Candidate 3, kept, starts the window at the hand-over and locks the outgoing roster
  for it; its revisions added the tests, the once-per-offence record and the text the reviews below asked for.
- **Tests: 21 new, 618 to 639.** Nineteen are in `test/Registry.t.sol`, twelve in `RegistryTest` and seven in
  `CollateralContinuityTest`, each named `test_r69_…` and each naming in its comment the fault it was written to catch:
  the head's publishers timely at any age; a retired roster that freezes one second before its window closes and not
  at the close; the window counted from the hand-over, from the roster's latest tenure, started on the forwarder path
  too, and not shortened by a sequence jump; the outgoing lock under a nonzero floor, by either entrypoint, for members
  that stay on and for a configuration-only hand-over, and no lock under a zero floor; the late hand-over's veto; the
  constant itself; late evidence that slashes, and that in forwarder mode neither freezes nor slashes; one slash per
  offence, with the key read from the bond; the freeze reported once, and a later timely filing never reported late;
  and the three documented limits. Two are in `test/Hub.t.sol`, for the tier-2 quorum floor's limits (corrections,
  below): `test_tier2_floor_leaves_disjoint_evidence_open_from_n_equal_3f_plus_3` and
  `test_tier2_evidence_below_n_equal_3f_plus_3_exposes_a_signer_of_both`.
- **Mutation probe.** `mutation/run_r69_mutants.py` applies 28 one-line faults to `AnchorSetRegistry.sol` and runs the
  two registry suites on each (`mutation/RECEIPT-r69.json`). Each fault fails the test written for it, and the two
  rewrites expected to change nothing pass every test: the lock before the tenure write, and the locks in reverse
  order, which differ only in the order of `LockExtended` events. m22 to m28 come from the final review of the tests: a
  different tag, chain id, registry address, encoding or sequence in the offence key, and a frozen registry that reports
  timely evidence as late, by either of two faults. All seven passed every test until
  `test_r69_an_anchor_offence_is_slashed_once` read the key from the bond and
  `test_r69_a_frozen_registry_reports_the_freeze_once` refused the late event. In the hub, each of three faults in the
  tier-2 evidence path (evidence needing f + 2 signers, no common signer ever found, a settled tier-2 request never
  tainted) fails at least one of the two new hub tests, run outside this probe.
- **Reviews.** Read-only model reviewers read the design, the candidate diffs, the hand-over lock, the final code and
  the final tests, each from numbered copies; every quote was checked against the bytes. The findings that held are
  fixed here: the constant pinned by a test; `SPEC.md` Sections 5.1 and 12 brought up to the code; the freeze's event
  expected once; the once-per-offence record; late evidence described as changing no state; the forwarder-mode test
  with a bond; and the offence key and the late event pinned by tests.
- **Gas.** `bench/RegistryGas.t.sol` (new) and `bench/GAS-RECEIPT-REGISTRY.txt` measure the registry under a nonzero
  floor; the same recorder on r68's registry gave the figures in brackets. A staked hand-over, four members out and
  four in, costs 766,202 (707,947); r69 adds the tenure record and the four locks to it. A republish by the head's
  publishers costs 498,808 (498,788). Timely evidence from a disjoint quorum, which freezes and slashes nobody, costs
  101,362 (98,677). Evidence from a retired roster that slashes two signers costs 252,029 inside the window (197,517)
  and 249,373 after it, where it no longer freezes (197,473, frozen); r69 adds the timeliness check and the two offence
  records. The per-operation figures in `bench/GAS-RECEIPT-T3.txt` are r68's, and only its whole-test totals move, by
  −44 to −440. The hub's `request` costs 22 gas less with its bytes unchanged (330,276 and 375,613 at tiers 1 and 2),
  and `settle` is unchanged (section 1 and `SPEC.md` Section 10).
- **Size.** `AnchorSetRegistry` grows from 12,725 to 13,650 bytes, 10,926 under EIP-170's limit (initcode 16,503 to
  17,449). `InferenceHub`, `AttesterBond` and `ReceiptDispute` compile to r68's runtime and init code (the bytecode
  compare against r68's stored artifacts passes); `AttesterBond.sol` changed in comments only, and `InferenceHub.sol`
  is r68's `3f8cf3a4…`. `design-v22/SIZES-V22.txt` is a fresh capture (`0ff1ac13…`), and `design-v22/SHA256SUMS` moves
  with it (`793947a8…`, 73 rows, 0 bad).
- **Corrected on the way.** Each of these predates r69.
  - r40's tier-2 quorum floor was misstated. `SPEC-RULES.md` HUB-S8 kept `max(k, f_record + 1)`, `SPEC.md` Section 3's
    leg L7 and the tier table's tier-2 row kept the f+1 floor, assumption 2 kept "detection, not prevention" without
    r40, and V20-O7 kept "D15b … is not adopted". The floor `t = (n + f) / 2 + 1` binds direct-mode settlement at tier 2
    only, and evidence authenticates a side with f+1 signatures in either mode: from n = 3f + 3, f+1 members outside a
    settled tier-2 receipt's t signers can taint it and nobody is slashed, and below that any f+1 conflicting signers
    include one of the t. Each of those places now states the floor and its limits, and C-V20-07 cites the two new hub
    tests.
  - `design-v22/INDEP-SUITE.md` did not record r67's edits to the independent suite: nine files edited,
    `IndepCodes.sol` added, and four tests the lead wrote, which are not blind. Its fourth edition records them with
    their diffs, and its rows move. A comment in `IndepT3_T3D.t.sol` said the tier-3 payee refusal comes before the
    trace is read; the hub calls `checkTrace` first, and the comment now says so (no code change).
  - `SPEC-RULES.md` lagged r40 and r67: the receipt tag is `cif15/receipt-v2`, the refusal codes are normative, HUB-S11
    states r40's signer rule (`AttesterDidNotSign`), HUB-M2 states the payee rules in checking order, T3-2 and T3-3 name
    the codes, `AttesterDidNotSign` and the tier-3 payee refusal, and REG-10b and REG-10c say that late evidence changes
    no state.
  - The README's conformance line compared this tree's conformance variant with `design-v22/test-indep-conf/`, which is
    r22's, so it fails on every edition checked since r22 (r26, r65 and r68). It now writes this tree's variant and says
    whose `test-indep-conf/` is.
  - `mutation/RULE-INDEX.json` is r23's index. r26 corrected 19 of its anchors (six SP, seven T3, six ZS) in r26's own
    release only, and on this tree 16 of its 103 anchors land on the rule's quoted line. This edition states that and
    does not rebuild the index.
  - Section 8 listed `mutation/run_o4_mutants.py` and `mutation/RECEIPT-o4.json` seven times each; six of each are
    removed.
- **Gates on r69's bytes:** the full suite 639 tests in 73 suites, 0 failed (r68: 618), `contracts/TEST-RECEIPT.json`
  `5850500f…`; the independent suite 349 of 349 in 31 suites; `claims/check_claims.py` 147 claims (ENFORCED 92, TESTED
  22, DESIGN 5, ASSUMED 4, OPEN 21, MEASURED 3), ALL POINTERS RESOLVE; the mutation probe 28 of 28 killed and both
  equivalent rewrites passing every test (`mutation/RECEIPT-r69.json` `1b56a839…`); the bytecode compare passes;
  `design-v22/SHA256SUMS` 73 rows, 0 bad; section 8's block 513 rows, 0 mismatched, 0 missing. Security's review of
  the r69 sources comes before any r69 edition is built.

## r70 (2026-12-05): an ERC-8004 validator over the hub, the mapping to standards, and the libraries fetched, not shipped

- **A validator for ERC-8004 agent registries, as a prototype.** `contracts/src/adapters/Erc8004CifValidator.sol`
  (new) is an ERC-8004 validator that copies what one `InferenceHub` certified into a validation registry. It has no
  owner, no state, no funds and no upgrade. It reads the hub's views, and at tier 3 the dispute contract's `tStarOf`;
  it writes only `validationResponse` on the registry it was built with; and its constructor refuses a hub or registry
  address that holds no code. An agent files `requestHash = keccak256(abi.encode(keccak256("cif15/erc8004-request"),
  chainid, hub, requestId, outputHash, salt))` naming the adapter, and anyone may then call `post`, which writes the
  first verdict that applies, in a fixed order. An unknown request, an open one at or before its deadline, and a sealed
  answer that still stands get none (the call reverts). A voided, expired or tainted request, a tier-3 request at or
  past its horizon T* that is not final, and a certified output other than the claimed one read 0. The claimed output
  reads 100, tagged `cif-final` when the hub's `isFinal` holds and `cif-settled` before. A first 100 needs the
  request's requester to be the agent's owner or its agent wallet, and `post` writes nothing when the entry already
  holds the verdict. `SPEC.md` Section 11.2, `SPEC-RULES.md` ADP-1 to ADP-4 and claims C-R70-01 to C-R70-09 state it.
  Claim C-V15-34, a DESIGN row until now that ended "no adapter contract exists", describes the prototype and is OPEN:
  the adapter has run in tests only, on no chain. The hub does not know the adapter, and no file the other contracts
  compile changed.
- **Tests: 50 new, 639 to 689, in four suites.** `test/Erc8004.t.sol` holds `Erc8004Test` (18) and `Erc8004T3Test`
  (6), over test-only identity and validation registries written from the ERC text. `test/Erc8004Ref.t.sol` runs the
  same tests, by inheritance, over the reference registries of erc-8004/erc-8004-contracts at commit b9e466c2 on
  OpenZeppelin 5.4.0, deployed as the reference deploys them, behind an ERC-1967 proxy that their owner can upgrade:
  `Erc8004RefTest` (20, two of which only the reference can run: an owner cannot make another address its agent
  wallet without that address's EIP-712 signature, and an ERC-721-approved address may file but gains no 100) and
  `Erc8004RefT3Test` (6). The reference sources compile with this tree's settings, not their repository's, through
  three remappings `foundry.toml` gains for them, which only these tests use. Not run: `unsetAgentWallet`, ERC-1271
  wallets, `getSummary` and the registries' other read functions, an upgrade of a registry, and anything on a chain.
- **Mutation probe.** `mutation/run_r70_erc8004_mutants.py` (new) applies 44 one-line faults to the adapter and runs
  the four suites on each (`mutation/RECEIPT-r70-erc8004.json`). Each fault fails the test written for it, both over
  the test-only registries and over the reference ones ("named_test_failed": 44), and the one rewrite expected to
  change nothing, a dedupe that ignores the receipt digest, which the response and tag already determine, passes every
  test. Each run works in its own `tempfile.mkdtemp` directory, so two runs never share one. Claim C-R70-09 (MEASURED)
  points at the receipt.
- **Gas.** `bench/ERC8004-GAS-REPORT.txt` (new) is forge's gas report over the two suites that run over the reference
  registries (`forge test --offline --match-contract '^(Erc8004RefTest|Erc8004RefT3Test)$' --gas-report`). In those
  tests a call to `post` costs 46,519 to 227,562 gas (45 calls, median 128,506), the registry write included;
  `verdictOf` costs 63,005 (one call) and `requestHashOf` 711. Deploying the adapter costs 1,142,269. These are the
  calls' own costs inside the tests, without a transaction's base cost.
- **Size.** `Erc8004CifValidator` is 5,003 bytes of runtime code, 19,573 under EIP-170's limit, and 5,364 of
  initcode. `InferenceHub` stays at 23,965 bytes (611 under the limit), and every artifact r69's records tree
  compiled, the hub's, the bond's and the dispute contracts' included, has the same runtime and init code ("compared
  27 artifacts from 20 source files", "RESULT PASS"). `design-v22/SIZES-V22.txt` is a fresh capture (`01688f30…`), and
  `design-v22/SHA256SUMS` moves with it (`bac6f396…`, 73 rows, 0 bad).
- **The libraries are fetched, not shipped.** No release has carried a file under `contracts/lib/` (the bundle leaves
  out every path with a `lib` part), and none said how to get them. `contracts/fetch_libs.py` (new, Python standard
  library only) fetches the files `contracts/LIB-SHA256SUMS.txt` lists: from GitHub at pinned commits, one file at a
  time, and from two npm tarballs, each accepted only if its sha512 equals the pinned integrity value. It writes only
  under `lib/`, refuses a link, a path outside `lib/` or an existing file that differs, and writes nothing until every
  missing file has been fetched and matches. Section 1 now runs it first. The list grows from 96 rows to 367: the
  OpenZeppelin 5.4.0 packages (208 and 85 files) and four files of erc-8004-contracts come in for the reference
  suites, and two kinds of row leave, the `lib/chainlink-evm/PIN.json` this project wrote and 25
  `lib/forge-std/.git/…` rows, which were the local clone's own git state. Each of the 367 files was compared with its
  upstream: each GitHub file's git blob id with the tree at its pinned commit, each npm file with its tarball member,
  and each tarball's sha512 with the registry's integrity value. The script was tested offline from a local mirror
  (`--mirror`), its refusals included; its network path has not been run here. Two comments still name the dropped
  `PIN.json`: `contracts/foundry.toml` line 4 and `contracts/src/ReportLib.sol` line 6. Neither is edited, since the
  hub compiles `ReportLib.sol` and `foundry.toml` is the profile these runs used; both also name the pinned commit.
- **Standards.** `SPEC.md` Section 11 becomes "Mapping to standards". 11.1 describes the project's earlier
  consumer-interface draft, which no release carried and this hub does not implement: v15 keeps its callback's name
  with other arguments, has none of its six market functions, and breaks on purpose its rule that a final answer stays
  final (equivocation evidence still taints a final request, V19-O9). 11.2 is ERC-8004 through the adapter. 11.3 maps
  CIF onto IETF RATS: the roles of RFC 9334, freshness, an EAR-shaped view of a receipt (a design, not code; the client
  kit is unchanged), and the receipt's fields by trust class, which adds three classes to those of the draft Attested
  Inference Receipt (chain-checked, quorum-attested and re-execution corroborable). Section 9's assumption 5 now says
  what a tier-2 runtime class must give: outputs that depend neither on the batch a request shares nor on the parallel
  layout the class allows, nor, across a mixed quorum, on the device; greedy decoding alone does not give that.
  Section 4.1 says that `devicesRoot` and `vendorRootsRoot` are bound by the anchor digest for the off-chain appraisal
  and have no leaf format (R70-O1); Section 4.2 that tool definitions and tool results are query bytes, so a receipt
  certifies one model step and never a tool's answer; and Section 4.3 that re-running a request checks it only under
  the runtime class its receipt names. `research/RELATED-WORK.md` gains rows dated 2026-12-05 (audits of a served
  model, Gensyn REE, batch and tensor-parallel invariance, ERC-8004's fit), each quote checked against a saved copy of
  its source, and `product/PRODUCT-DESIGN.md`'s ERC-8004 bullet names the prototype.
- **Reviews.** Read-only model reviewers read the adapter's code and tests, the standards mapping, the related-work
  rows and the claims ledger's prose against `SPEC.md` and `SPEC-RULES.md`, each from numbered copies; every quote was
  checked by script against the bytes. The findings that held are fixed here: the tier-3 0 no longer waits for
  somebody to call `close`; the verdicts for a sealed answer that is tainted or ended at tier 3, the `Posted` event for
  a 0, the empty response URI and the place of the validator check are pinned by new tests and mutants; the
  constructor checks that the hub and the registry hold code; the comments say that `final` is the hub's `isFinal`,
  that one request can back several entries, how the agent wallet changes (`unsetAgentWallet` included) and that an
  entry's validator is fixed when it is filed; the EAR view keeps `ear_trustworthiness_vector`, states its verifier
  identity and says it is not an EAT; the adapter's rules say whose `tStarOf` it reads and that anyone may call `post`,
  and its claims that a sealed tier-3 answer that is final has no verdict, that a requester who owns two agents can
  credit both, and that the validator check comes before the verdict (C-R70-02, whose sources return a verdict and
  refuse nothing, is TESTED, not ENFORCED); and the related-work rows were corrected where a quotation was cut or a
  claim went beyond its source.
- **Corrected on the way.** Each of these predates r70.
  - `SPEC.md` Section 4.2 gave a request's tier as "1 or 2"; the hub has accepted 1, 2 or 3 since v17. Claim C-V15-33
    still called tier 3 design only; it now says tier 4 is, and what tier 3 is.
  - Section 11 cited the consumer-interface draft by a path no release carried, and that draft describes the v12
    market, not this hub (above).
  - Section 4.1 called the five anchor-set tables Merkle roots over typed leaves but gave leaf formats for three.
  - `SPEC-RULES.md` HUB-X9 gave `requiredFreeFloor` as the floor only while a reservation is held; since r45 a lock
    holds it too (REG-5a), as the code does.
  - Claim C-R68-01 said evidence from two rosters that could both have settled a request "still voids or taints it"; a
    settled tier-3 request whose two quorums share no signer is left to its game (v21 D15a).
  - `SPEC.md` V19-O4 said that the registry's publisher slash keeps the address test; v20.1 gave it the hub's split
    (V20-O10).
  - Claims C-R23-01 to C-R23-03 pointed at "S7.2" and "S10", which read as sections of `SPEC.md`; the counts they
    record are reported in the paper's Sections 7.2 and 10, and the pointers now say so.
  - Claim C-V15-09 gave the direct-mode tier-2 floor, t = (n + f) / 2 + 1, as the only one; through the forwarder it
    is f + 1 (HUB-S8, Section 8).
  - Claim C-V15-18 said a tainted request "never pays", which the example guard holds and the hub cannot once it has
    paid (V19-O9), and, like C-R68-01, it lacked the tier-3 exception.
  - Claim C-V15-22 asked for both quorums when the roster or f changes; a change of any publisher field, `donId` and
    `configVersion` included, needs them (REG-7).
  - Claims C-V15-27 and C-V15-30 pointed at "Merkle", which names no section, and at Section 5.3 for a consumer's five
    checks, which are Section 5.4's; Section 10 also said 5.3.
  - Claim C-V15-32 gave r18's gas figures as current; it now gives r69's, as Section 10 does.
  - Claim C-V15-38 cited Section 8, which has no determinism assumption; it now cites Section 9's assumption 5 and says
    what it says.
- **Gates on r70's bytes:** the full suite 689 tests in 77 suites, 0 failed (r69: 639), `contracts/TEST-RECEIPT.json`
  `5a2a710a…`; the independent suite was not rerun, since every contract it tests compiles to r69's code (the compare
  above), on which it passed 349 of 349; `claims/check_claims.py` 156 claims (ENFORCED 96, TESTED 24, DESIGN 5,
  ASSUMED 4, OPEN 23, MEASURED 4), ALL POINTERS RESOLVE; the adapter's mutation probe 44 of 44, each by its named test
  over both registry sets, with the equivalent rewrite passing every test (`mutation/RECEIPT-r70-erc8004.json`
  `12be78fd…`); the bytecode compare passes; `design-v22/SHA256SUMS` 73 rows, 0 bad; section 8's block 521 rows, 0
  mismatched, 0 missing. Security's review of the r70 sources comes before any r70 edition is built.

## r71 (2026-12-05): tier 4 specified, and the statement's reference machine

Tier 4 is a receipt whose evidence is a succinct proof that a request's output is the committed machine's output for
that query, bound to the request, the chain and the hub. This edition specifies it — `SPEC.md` Section 8.5 and rules
T4-1 to T4-9 in `SPEC-RULES.md` — and ships no settlement source for it: a `T4Settlement` tested only against a mock
verifier would move claim C-T4-02 from DESIGN to TESTED on evidence that includes no real proof (errata 34). The
claims added are C-T4-01 and C-T4-02 (DESIGN) and C-T4-03 (OPEN, the settlement source itself).

- **The statement.** A T4 claim says `output` is the output of the machine `specId` names, started on the query
  committed by `queryCommitment` with the image committed by `modelRoot`, run to its first final state, and that
  state's status is the specification's success status — HALTED for QVM v1, whose output is the HALT instruction's
  immediate slice `A[0..L)`. The journal is ten static ABI words, 320 bytes: the four `initialState` words, `specId`,
  `imageId`, `outputCommitmentOf`'s inner `outputDigest`, the tag, and the step count. The on-chain comparison
  recomputes QVM v1's output commitment under the request id, so a proof for another request, chain or hub does not
  compare equal. A T4 deployment pins `verifier`, `EXTCODEHASH(verifier)` at deployment and `imageId` as immutables —
  never a router or a proxy, which can be upgraded under a pin. The proof fixes the verifier's own trusted setup and
  says nothing about any engine's arithmetic: a transformer served by a real engine is outside the claim, and k-of-m
  is stated as a later extension.
- **The reference machine (D2).** A second implementation of QVM v1's transition function and commitments, in Rust,
  written from the specification alone against vectors sealed before the code existed. Two independent workers were
  commissioned; one delivered nothing in three hours and is recorded as a deviation, not papered over. The delivered
  crate shipped after the lead fixed four defects in its local Keccak-256 (a transposed rotation table, the opposite
  pi step, one permutation call per block instead of one per absorbed block, and a two-byte padding write at
  `len % 136 == 135` that spilled an extra block) and one compile error; the 69-line fix diff is in the packet.
  Shipped crate `a0aa19c34a28d6c860add53d6ba57469a6a0e575584fb1e4b91628b4b0febbaa`, 27,017 B; ten tests pass on
  rustc 1.83.0; 22 of 22 registered mutants are killed at the sites the register names, each applied alone to a fresh
  copy and judged by that copy's test run. One rule is implemented twice: the registered mutant names the
  `verify_step` site and dies there; applied at `Machine::step` instead it survives, because no sealed vector drives
  the machine to pc `2^24 - 1`. That is recorded as a coverage limit of the sealed harness, not as an equivalent
  mutant and not as a falsifier. The crate does not license "two independent implementations agree": only one was
  delivered, and the one constant the specification leaves unstated (`D_OUTPUT`) keeps the reading the vectors were
  built with.
- **Reviews.** Two read-only reviewers on independent model families read Section 8.5's text against QVM v1's
  Sections 5 to 8, each from numbered copies frozen before the review, with every quoted line checked by script
  against those copies. Between them they raised six defects: no `isFinal` in the tier's own document (both); an
  undefined "success status" at first use; an under-specified `output`; external-existence phrasing; and a
  cross-reference naming the reference implementation rather than the QVM function. Six counted replacements fixed
  five of them, and the sixth — the tier document's missing `isFinal` and `stepsPerUnit` — is carried as errata item
  35 rather than patched here, because every recorded sha of that pinned document would move for a sentence no
  artifact depends on. The reviewers also re-derived the journal size, the 24-hash path, the 17-byte tag and the
  32 zero bytes of a FAULT, and agreed with the text.
- **Building it.** The host binary is built in a fresh leaf of copied sources, inside an empty-root sandbox with
  no network, under an outer `timeout` and a capped scope; the launcher re-hashes the risc0 toolchain (392 rows) and
  the nine pinned inputs, and compares a manifest of the 14 source files and 24,074 vendored files before and after.
  One run was refused by its own inner timeout at 35 minutes, before the host binary linked; the launcher wrote no
  receipt, which is the rule for a refusal. The only change was the inner limit, 2100 to 5400 seconds, with every
  other byte identical. The next run finished in 29m07s: sources and vendor unchanged, receipt
  `53df6badbed1b06d787ecd908e0afa09b9bfadfe124a3bb1feced828c2191473`, host binary 108,182,600 B
  `80b8894a8ca7dd8fb20aa36f0d4f7ba32695916be2a2bd4ab74b49fdcbc95eac`, guest image 362,224 B
  `f9444417f9cc98bbb6cc434eab59f1caee8f153a2f6928e28d6d64403be05fc3`, image id
  `0x93d80d3a668dd83bf36fcb7beced2e8e8186705940a5c53589746bf34fbdc055`, on host cargo 1.98.1 and the risc0
  1.97.0 toolchain.

- **The proof.** Run 91 executed the pinned host binary on the nine pinned inputs under the launcher above:
  execute `20,273,991` cycles in 21 segments (`0.407836774` s), then the succinct step `22,020,096` cycles in
  `6,407.461013055` s at `3,436.63` cycles/s — 89.0% of its 7,200 s inner limit — with `verified` true. The
  receipt is 223,866 B, SHA-256 `4aff3fedc24ded44c3b586bcc3f5bf23e908632594837afb7e5a10d190998258`, and the
  host reported `verified` before it was written. The launcher's journal assertion then failed on its own pin,
  not on the guest: the pin held the output `0x56e612d613f907d4fd08` at word 8, while the journal carries the
  output's Keccak-256 digest `0x61d57e195d6aeb2302c0d59affaa1fbfa0f465b25832c4dea8c7d8100402c5f2`; words
  0–7 and word 9 `0x…59` (`89` steps) matched the sealed vector's expectations. The host also prints
  `receipt_sha256` through `digest_hex`, which reverses each 4-byte word: it read `ed3fff4a…`, the
  word-reversed form of the receipt's SHA-256. The corrected launcher pins the digest, checks the host form in
  the reversed spelling, sets the inner limit to 9,000 s and records the receipt; Security accepted the
  correction, the corrected check block was re-run outside the prover on a copy of run 91 (rc 0, `journal
  PASS`, REC `9a9ecb0e…`), and no second prove run was spent: run 91's receipt was host-verified and is the
  one the wrap below verifies. The host's image id prints `0x3a0dd893…`, the word-reversed form of the
  canonical `0x93d80d3a…` pinned above.

- **The wrap.** Wrap run 2 compressed run 91's receipt with the host's own risc0-zkvm Groth16 path inside
  the same sandbox, and the host verified the proof in-process: "verified by risc0-zkvm Receipt::verify in
  the producing host (main.rs L113)". `wrap_seconds` 143.075586238; the seal is 260 bytes, the 4-byte
  selector `e71e6620` followed by the 256-byte Groth16 seal; the journal is 320 bytes. Outputs:
  `WRAP-RECEIPT-2.txt` 3,166 B `31b07234…`, `wrap.json` 1,473 B `c02b6fdb…`, `proof.json` 723 B
  `0734234f…`. The first attempt, run 1, was refused inside the image's own tooling before any proof: the
  sandbox's docker stub ran `stark_verify` with argv[0] the loader's absolute path, so the tool opened
  `argv[0].dat` and aborted; the fix runs it as the image's `prover.sh` runs it (cwd `/app`,
  `--argv0 stark_verify`). Run 1's refusal record stays.
- **Gates on r71's bytes:** the full suite 689 tests in 77 suites, 0 failed;
  `contracts/TEST-RECEIPT.json` `5a2a710a…`; `claims/check_claims.py` 159 claims (ASSUMED 4, DESIGN 7,
  ENFORCED 96, MEASURED 4, OPEN 24, TESTED 24), ALL POINTERS RESOLVE; section 8's block 521 rows, 0
  mismatched, 0 missing; `design-v22/SHA256SUMS` 73 rows, 0 bad; and the proof and the wrap above.

## r73 (2026-12-12): tier 4 settles a genuine RISC Zero seal

This edition ships `t4/`: the `T4Settlement` source, the three test files, the vendored risc0 Groth16 verifier and
the matching-parameter evidence that closes the r72 open point. The technical record is
`t4/records/C-T4-03-REALSEAL-CLOSE-20261209.md` `4f2900561aed762436709070af3939a21044eaf5618037c67f9d04f69579430f`;
every number below is read from those pinned bytes.

- **The contract and rules.** `t4/src/T4Settlement.sol`
  `d1b3fcc060a31751256b58b22d9277a7457ed8dd902633f771b98a57e2ce689d` (14,267 B) implements the r71 rules
  T4-1 to T4-9 as a separate immutable contract; the hub is untouched. The 1-of-1 deployment is TESTED
  (claim C-T4-02); `k`-of-`m` remains a deployment composition, not in-contract quorum logic. The verifier pin is
  `EXTCODEHASH` of the injected contract, not a proxy.
- **The re-prove.** The r72 matching-parameter re-prove finished 2026-12-09T19:55:10Z with a succinct proof of
  22,020,096 cycles in 6,671.428493738 s and `verified true`
  (`t4/evidence/PROVE-RECEIPT-reprove1.txt`
  `66383336773dfe1dcd9051897541bc4983e70e3ecf41aa285b2615863be3baa8`). The wrap finished 2026-12-09T21:09:58Z in
  303.504380102 s (`t4/evidence/WRAP-RECEIPT-12.txt`
  `7009d7789ed2205deaf891fabfef3da6a97aa7197f2102284bbc924a07398efb`;
  `t4/evidence/wrap.json`
  `8ef95538382e8b9140cbbaf480e89b75372a8fd12d1af88a52c94be10c51f633`): 260-byte seal
  `83ab6523dea2bc3795cc2516e73246288a4f3fdf1a35133e58e6f2ad613d738e`, 320-byte journal
  `e847ef5e13cc61b9a605eb1d09b972684d00687125c5bd159a266d41ec5495c8`.
- **The matching parameters.** The journal binds chainId 31337, settlement
  `0xF62849F9A0B5Bf2913b396098F7c7019b51A820a`, requestId
  `0xb95cb36f98c9918fac3fa775f14d9b909d289203f4ccae6849763fc17bf44095`, specId QVM v1, MODEL_ROOT, QUERY, the
  params digest, `keccak256(output)` and 89 steps. The deterministic deployment test logs exactly those context
  words (`t4/evidence/reprove-params-r3.log`
  `6ff2f0875a08f1a0bd2e98b4f4b7d0e70c04d81862528cc11d59794ce81cc833`).
- **The genuine settlement.** `t4/test/T4RealSealSettle.t.sol`
  `bbf17b317e9d9198773cf759e051b2654a7172377e0de344804da6f3e9a5e8c5` settles the re-proved seal against the
  real vendored BN254 verifier. `t4/evidence/settle-forge-run3.log`
  `11f7adf7b8244f881813cc9179ba85e62a4ab2701dc992cb253b676ea3790295` records
  `Suite result: ok. 3 passed; 0 failed; 0 skipped` with `FORGE_EXIT=0`: positive settle gas 359,358, escrow 1,000
  charged 100 and refunded 900; the one-bit-corrupted seal reverts `BadProof` (gas 1,008,172,731 in the test
  runner's accounting). The earlier on-chain verify run remains the independent control
  (`t4/evidence/onchain-test-r2.log`
  `fed376b5d48f66f7586fb92c0dd4ef57e0d07fd1d40031d8138fc5357675e4f6`: 2/2, positive gas 230,427, reversed-image
  id gas 233,515).
- **The full r73 suite.** `t4/evidence/r73-full-suite.log`
  `6777ed3e028c832f12525c827940ad1dab0dc3cfde7cac77ce18ca5e0d9626f4`: forge 1.5.1-stable, solc 0.8.26, via_ir,
  cancun; 41 tests in 3 suites, 0 failed, 0 skipped (36 control-flow, 2 on-chain verifier, 3 matching-parameter
  settlement). The compile is byte-stable (`bytecode_hash=none`); the only warnings are unused locals, state
  mutability and an assembly helper, none of which changes the tested behaviour.
- **Errata carried.** Erratum 36 is now in SPEC and rule T4-4: `journalDigest = sha256(journal)`. Erratum 37 is
  documented in SPEC §8.5.4: the canonical image id is the per-4-byte reversal of `wrap.json`'s `image_id`. The
  host `digest_hex` source fix is not applied in this tree; no proof was re-run with it, so the erratum remains
  open for the next host change. Erratum 35's held sentence is still held: `QVM-SPEC.md` is byte-unchanged.
- **Claims.** C-T4-02 moves DESIGN → TESTED; C-T4-03 moves OPEN → TESTED (the known gap is closed in this tree).
  C-T4-01 remains DESIGN because the statement's parametric semantics are not a contract check. The boundary is
  explicit: the proof is of the specified QVM's output on a local EVM; it is not an attestation appraisal, not a
  transformer proof and not a production deployment.
- **Gates on r73's bytes:** `forge test` 41/41 (`t4/evidence/r73-full-suite.log`); `claims/check_claims.py` on the
  updated ledger (run after the claims edit); the paper gates recorded separately when the section fold is run.
