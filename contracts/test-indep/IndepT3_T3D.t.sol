// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

// Independent tests for slice T3-D: T3-13 (horizon and close), T3-14 (reservations), T3-15 (deployment),
// T3-26 (watch completeness: `canFinalize`, close of an incomplete watch). Every expectation is derived from a
// line of the rules (cited as `// RULES <n>`); no implementation body was read.
//
// AMBIGUOUS: the bond contract's deposit entry point is not among this packet's declarations (only API-RD, API-DB,
// API-HUB, API-WR). The fixture therefore states the single call it needs as a local interface `IAttesterBondLike`.
import {Test} from "forge-std/Test.sol";
import {Base, TestToken} from "../test/Base.sol";
import {TraceKit} from "../test/TraceKit.sol";
import {ToyTraceSpec} from "../test/ToyTraceSpec.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import "./IndepCodes.sol";

interface IAttesterBondLike {
    function deposit(uint256 amount) external;
}

abstract contract T3DBase is Base, TraceKit {
    struct Book {
        bytes32 id;
        InferenceHub.RequestParams p;
        uint32 steps;
        uint128 seed;
        TraceKit.Trace tr;
        CifTypes.TraceLeaf leaf;
        CifTypes.Receipt receipt;
        uint256 escrow;
        uint64 tStar;
    }

    /// @dev A tier-3 request: runtime class, k and finality window are what T3-2 demands (tier 3, k == 1, the
    /// dispute contract's runtime class, a window at least `minChallengeWindow`).
    function _t3Params(uint64 window_) internal view returns (InferenceHub.RequestParams memory p) {
        p = _params();
        p.tier = 3;
        p.k = 1;
        p.runtimeClass = runtime.runtimeClass;
        p.finalityWindow = window_;
        p.maxUnits = 1000;
        p.unitPrice = 10;
        p.deadline = uint64(block.timestamp + 1 days);
    }

    function _seed(bytes32 id, InferenceHub.RequestParams memory p) internal view returns (uint128 v) {
        v = _dec(toySpec.initialState(id, p.queryCommitment, p.paramsDigest, p.modelRoot));
    }

    /// @dev AMBIGUOUS: `AttesterBond.deposit` is assumed to be the permissionless per-attester deposit that funds the
    // stake `L` T3-14 reserves; no bond declaration is in the packet.
    function _stake(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.startPrank(who);
        token.approve(address(bond), type(uint256).max);
        IAttesterBondLike(address(bond)).deposit(amount);
        vm.stopPrank();
    }

    function _receiptT3(
        bytes32 id,
        InferenceHub.RequestParams memory p,
        bytes memory finalState,
        uint32 units,
        uint32 bitmap,
        bytes32 evidenceRoot
    ) internal view returns (CifTypes.Receipt memory r) {
        CifTypes.AnchorRecord memory rec = reg.head();
        r = CifTypes.Receipt({
            chainId: block.chainid,
            hub: address(hub),
            requestId: id,
            anchorSequence: reg.headSequence(),
            anchorDigest: rec.digest,
            modelRoot: p.modelRoot,
            manifestDigest: model.manifestDigest,
            runtimeClass: runtime.runtimeClass,
            tier: p.tier,
            k: p.k,
            attesterBitmap: bitmap,
            queryCommitment: p.queryCommitment,
            recipientsDigest: p.recipientsDigest,
            paramsDigest: p.paramsDigest,
            outputCommitment: CifTypes.outputCommitment(id, finalState),
            units: units,
            evidenceRoot: evidenceRoot,
            appraisalDigest: keccak256("appraisal"),
            executedAt: uint64(block.timestamp - 5),
            payeesDigest: bytes32(0)
        });
    }

    /// @dev Settles one tier-3 receipt whose trace is the toy runtime's honest trace of `steps` transitions. RULES
    // 283-297: the report payload carries the receipt's fields, a `TraceLeaf{traceRoot, steps, specId,
    // finalStateHash}`, and its Merkle path into `receipt.evidenceRoot`.
    // AMBIGUOUS: the leaf hash of the evidence tree is not stated; a single-leaf tree whose leaf is
    // `keccak256(abi.encode(traceLeaf))` is used, with an empty path.
    // AMBIGUOUS: the report kind of a tier-3 payload is taken as `CifTypes.KIND_RECEIPT` (`TraceReport.kind`, the
    // receipt report's prefix), and the fixture runs the direct (bitmap) mode: the receipt's one attester bit is bit 0,
    // which names `roster[0]`, a recovered signer (RULES 281-283).
    function _settleT3(address who, uint32 steps, uint64 window_) internal returns (Book memory bk) {
        return _settleT3Payees(who, steps, window_, bytes(""));
    }

    /// @dev r67: the same settlement with the report's `payees` field set (the tier-3 refusal needs a blob).
    function _settleT3Payees(address who, uint32 steps, uint64 window_, bytes memory payees)
        internal
        returns (Book memory bk)
    {
        ReportLib.Bundle memory bundle;
        (bk, bundle) = _buildT3(who, steps, window_, payees);
        hub.settle(bundle);
        bk.escrow = t3.heldOf(bk.id);
        bk.tStar = t3.tStarOf(bk.id);
    }

    /// @dev The build half of `_settleT3Payees`: everything up to and including the signed bundle, no settle.
    function _buildT3(address who, uint32 steps, uint64 window_, bytes memory payees)
        internal
        returns (Book memory bk, ReportLib.Bundle memory bundle)
    {
        bk.p = _t3Params(window_);
        bk.id = _ask(who, bk.p);
        bk.seed = _seed(bk.id, bk.p);
        bk.tr = _trace(_states(bk.seed, steps));
        bk.steps = steps;
        bytes memory finalState = bk.tr.st[steps];
        bk.leaf = CifTypes.TraceLeaf({
            traceRoot: bk.tr.root,
            steps: steps,
            specId: toySpec.specId(),
            finalStateHash: keccak256(finalState)
        });
        bk.receipt = _receiptT3(bk.id, bk.p, finalState, 1000, 1, keccak256(abi.encode(keccak256("cif17/leaf/trace"), bk.leaf.traceRoot, bk.leaf.steps, bk.leaf.specId, bk.leaf.finalStateHash))); // IS7b fix (lead): G5, the leaf hash the RULES preamble (v22) states, with its literal domain tag
        _stake(roster[0], 100_000);
        bytes memory payload = abi.encode(
            ReceiptDispute.TraceReport({
                kind: CifTypes.KIND_RECEIPT,
                receipt: bk.receipt,
                output: finalState,
                proofs: _proofs(),
                payees: payees,
                trace: bk.leaf,
                tracePath: new bytes32[](0)
            })
        );
        bundle = _bundle(_wrap(payload, keccak256("exec")), _firstF1());
    }

    /// @dev Opens one output claim from `who` with a trace that starts at the receipt's state 0 and ends somewhere
    /// else: RULES 305-317 (state 0 from the specification, the bond `B = bondFor(p)`, `2B` pulled).
    function _openClaim(Book memory bk, address who) internal returns (bytes32 claimId) {
        TraceKit.Trace memory bad = _trace(_corrupt(_states(bk.seed, bk.steps), bk.steps));
        token.mint(who, t3.bondFor(bk.p) * 2);
        vm.startPrank(who);
        token.approve(address(t3), type(uint256).max);
        claimId = t3.challenge(
            ReceiptDispute.Opening({
                receipt: bk.receipt,
                trace: bk.leaf,
                rootChallenger: bad.root,
                first: _at(bad, 0),
                last: _at(bad, bk.steps)
            })
        );
        vm.stopPrank();
    }

    /// @dev A claim the respondent never answers is forfeited to the challenger at its hard deadline (RE-2/RE-5);
    /// `settle` then sees the adapter won (T3-7). AMBIGUOUS: the hard deadline second itself is "included" for a
    // move (RE-2), so the forfeit is made one second after it.
    function _winOnTime(bytes32 claimId) internal {
        vm.warp(t3.game().deadlineOf(claimId) + 1);
        t3.game().forfeit(claimId);
        t3.settle(claimId);
    }
}

/// @dev The deployment with no watcher registry: T3-26's last line, "a deployment with no registry is unchanged".
contract IndepT3DHorizon is T3DBase {
    // r67 (V15-O4): tier 3 names no payees, so a report that carries a blob at tier 3 is refused with the
    // tier-3 payee code (T3-3); the hub checks it when it distributes the charge, after checkTrace accepted the trace.
    function test_r67_tier_3_refuses_a_payee_blob_without_a_digest() public {
        (, ReportLib.Bundle memory bundle) =
            _buildT3(requester, 8, uint64(1 hours), abi.encodePacked(address(0xAA41), uint16(10_000)));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_T3_NO_PAYEES));
        hub.settle(bundle);
    }

    function setUp() public {
        withT3 = true;
        _deployAll(true, false, 0); // direct submissions, no forwarder, feeBps 0
    }

    // RULES 379-380: "close(id) is open to anyone and accepts only a LIVE book: any other status, an unknown id
    // included, is `WrongStatus(id, status)`".
    function test_T3_13_close_refuses_unknown_id_with_WrongStatus() public {
        bytes32 id = keccak256("no such receipt");
        assertEq(t3.statusOf(id), 0, "RULES 364: status 0 is none");
        assertEq(t3.tStarOf(id), 0, "RULES 378-379: no horizon before settlement");
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, id, uint8(0)));
        t3.close(id);
    }

    // RULES 378-379: "T* = settledAt + finalityWindow + game.maxDuration(steps) + settleGrace ..., frozen at
    // settlement and read through `tStarOf`"; RULES 380-381: "a LIVE book before `T*` is `TooEarly`".
    function test_T3_13_tStar_is_the_frozen_horizon_and_close_is_TooEarly_before_it() public {
        Book memory bk = _settleT3(requester, 8, uint64(1 hours));
        uint64 settledAt = uint64(block.timestamp);
        uint64 want = settledAt + bk.p.finalityWindow + t3.game().maxDuration(bk.steps) + t3.settleGrace();
        assertEq(bk.tStar, want, "RULES 378: T* is settledAt + window + maxDuration(steps) + settleGrace");
        assertEq(t3.tStarOf(bk.id), want, "RULES 379: T* is read through tStarOf");
        assertEq(t3.statusOf(bk.id), 1, "RULES 295: settlement writes status LIVE");
        vm.warp(want - 1);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.TooEarly.selector, want));
        t3.close(bk.id);
        assertEq(t3.statusOf(bk.id), 1, "RULES 380: a refused close leaves the book LIVE");
        assertEq(t3.tStarOf(bk.id), want, "RULES 379: T* is frozen at settlement");
    }

    // RULES 381-383: a LIVE book that is safe, claimless and untainted "VALID otherwise"; `_finalize` is T3-11's:
    // "the held `fee` to the treasury and `payout` to the attester".
    function test_T3_13_close_at_tStar_finalizes_a_safe_live_book() public {
        Book memory bk = _settleT3(requester, 8, uint64(1 hours));
        uint256 escrow = bk.escrow;
        assertGt(escrow, 0, "RULES 293-294: settlement holds the charge");
        vm.warp(bk.tStar); // exactly T*: the boundary
        assertTrue(t3.canFinalize(bk.id), "RULES 365: a safe, claimless LIVE book past its window is finalizable");
        t3.close(bk.id);
        assertEq(t3.statusOf(bk.id), 2, "RULES 381: a safe, claimless LIVE book at T* becomes VALID");
        assertEq(t3.heldOf(bk.id), 0, "RULES 374: the charge is paid out only at VALID");
        assertEq(t3.claimable(roster[0]), escrow, "RULES 369: the payout (feeBps 0) is credited to the attester");
        assertEq(t3.claimable(treasury), 0, "RULES 369: feeBps 0 leaves the treasury nothing");
        assertTrue(t3.canFinalize(bk.id), "RULES 365: canFinalize is true for VALID");
    }

    // RULES 379-380: only a LIVE book is accepted, so a VALID one is `WrongStatus(id, VALID)`; T3-14 adds that the
    // reservation's release "none can be repeated" (RULES 388-389).
    function test_T3_13_close_refuses_a_second_call_with_WrongStatus() public {
        Book memory bk = _settleT3(requester, 8, uint64(1 hours));
        vm.warp(bk.tStar);
        t3.close(bk.id);
        uint256 attesterCredit = t3.claimable(roster[0]);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, bk.id, uint8(2)));
        t3.close(bk.id);
        assertEq(t3.claimable(roster[0]), attesterCredit, "RULES 388: no second release moves money");
    }

    // RULES 381-382: LIVE becomes INDETERMINATE "if it is unsafe, has a live claim, answers a tainted request or,
    // with assigned watchers, its watch is incomplete"; RULES 382-383: `_indeterminate` sets INDETERMINATE, calls
    // `releaseReservation` and refunds the charge (RULES 374-375: "returned whole to the requester").
    function test_T3_13_close_with_a_live_claim_is_indeterminate() public {
        Book memory bk = _settleT3(requester, 8, uint64(1 hours));
        _openClaim(bk, address(0xCA11));
        assertEq(t3.liveChallenges(bk.id), 1, "RULES 312: challenge raises liveChallenges");
        vm.warp(bk.tStar);
        assertFalse(t3.canFinalize(bk.id), "RULES 366: a live claim keeps canFinalize false");
        t3.close(bk.id);
        assertEq(t3.statusOf(bk.id), 4, "RULES 381: a live claim at T* makes the book INDETERMINATE");
        assertEq(t3.heldOf(bk.id), 0, "RULES 383: the charge is refunded");
        assertEq(t3.claimable(requester), bk.escrow, "RULES 374-375: the whole charge returns to the requester");
        assertEq(t3.claimable(roster[0]), 0, "RULES 382: no payout without VALID");
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, bk.id, uint8(4)));
        t3.close(bk.id);
    }

    // RULES 384-388: at settlement one reservation of `L`; "on the first winning claim settled while the book is
    // LIVE ... one `discharge` of exactly `L` to one payee, the dispute contract itself, which credits it";
    // RULES 293-294: `L = I + R + K`, `R = bondFor(p)`, `K = max(minPenalty, escrow * penaltyBps / 10_000)`.
    // RULES 336-338: `I + R` to the requester and `K` "to the burn address"; RULES 342-343: "`L` on the win that
    // discharged it and nothing on any other win".
    function test_T3_14_first_winning_claim_discharges_L_once() public {
        Book memory bk = _settleT3(requester, 8, uint64(1 hours));
        uint256 escrow = bk.escrow;
        uint256 b = t3.bondFor(bk.p);
        uint256 i = escrow * t3.indemnityBps() / 10_000;
        uint256 k = escrow * t3.penaltyBps() / 10_000;
        if (k < t3.minPenalty()) k = t3.minPenalty();
        address c1 = address(0xC1);
        address c2 = address(0xC2);
        bytes32 claim1 = _openClaim(bk, c1);
        bytes32 claim2 = _openClaim(bk, c2); // another challenger's own claim (RULES 316)
        _winOnTime(claim1);
        assertEq(t3.statusOf(bk.id), 3, "RULES 335: a LIVE book won by the adapter becomes INVALID");
        assertEq(t3.claimable(requester), escrow + i + b, "RULES 336-337: I + R plus the held charge");
        assertEq(t3.claimable(c1), 2 * b, "RULES 339-340: every winning challenger is credited 2B");
        uint256 after1 = t3.claimable(requester);
        _winOnTime(claim2);
        assertEq(t3.claimable(requester), after1, "RULES 338-339: a win on a book that is not LIVE does none of that");
        assertEq(t3.claimable(c2), 2 * b, "RULES 339: it pays only its own bonds");
        assertEq(t3.burn(), k, "RULES 337: K is credited to the burn address exactly once");
        assertEq(t3.heldOf(bk.id), 0, "RULES 374: the charge was returned whole on the first win");
    }

    // RULES 392-396: a censorship-tolerant deployment "publishes its ... timing parameters (RE-10)" and its bound.
    // RULES 378-379: the horizon's terms (settleGrace, the game's maxDuration) are the deployment's; RULES 263-265:
    // the terms with no getter are in `Terms` and the ones with getters stay public.
    // AMBIGUOUS: T3-15 is a disclosure rule. Only its on-chain timing parameters are machine-checkable here; the
    // chain and canonicality assumptions, the submission paths, the defense preparation time, the concurrency
    // assumption, the failure budget and the per-move-or-cumulative bound are prose and are not asserted.
    function test_T3_15_deployment_publishes_its_timing_parameters() public {
        assertEq(t3.settleGrace(), uint64(30 minutes), "RULES 395: settleGrace is published and covers settling");
        assertEq(t3.minChallengeWindow(), uint64(1 hours), "RULES 395: the finality window covers discovery and opening");
        assertLe(t3.minChallengeWindow(), hub.MAX_FINALITY(), "RULES 257: the window is within the hub's MAX_FINALITY");
        assertEq(t3.defendBps(), uint16(5000), "RULES 258: the defend share is public");
        assertEq(t3.specId(), toySpec.specId(), "RULES 262-263: the deployment reads spec.specId() once");
        assertEq(t3.runtimeClass(), runtime.runtimeClass, "RULES 257: the runtime class is the deployment's");
        assertEq(t3.game().maxDuration(8) > 0, true, "RULES 378: the horizon includes the game's maxDuration(steps)");
    }

    // RULES 553-558: `complete` is true when the receipt has no watch (`tStar == 0`), and "a deployment with no
    // registry is unchanged"; RULES 365-368: `canFinalize` needs the window to have passed and no live claim.
    function test_T3_26_no_registry_deployment_is_unchanged() public {
        Book memory bk = _settleT3(requester, 8, uint64(1 hours));
        uint64 readyAt = uint64(block.timestamp) + bk.p.finalityWindow;
        vm.warp(readyAt - 1);
        assertFalse(t3.canFinalize(bk.id), "RULES 367: before settledAt + finalityWindow nothing is finalizable");
        vm.warp(readyAt);
        assertTrue(t3.canFinalize(bk.id), "RULES 553: with no registry there is no completeness bar");
        vm.warp(bk.tStar);
        t3.close(bk.id);
        assertEq(t3.statusOf(bk.id), 2, "RULES 381: the unchanged deployment still finalises at T*");
    }
}

/// @dev The same tier-3 stack with assigned watchers (a registry, k = 1, w = 1000, drawDelay 2, blockSeconds 1,
/// commitWindow 600). The registry is Base's fixture: cMin 60 s. The deployment is accepted only because RULES 275-277
/// hold: 1 hour > drawSpan (258 s) + commitWindow (600 s), and cMin (60) < commitWindow (600).
/// AMBIGUOUS: the constructor-side refusal `BadParams("cMin")` for `cMin >= commitWindow` (RULES 274-276) cannot be
/// exercised in this fixture: a second `ReceiptDispute` is refused `NotWired` by this hub, and the bond contract's
/// reserver is frozen, so only the accepted side of the boundary (cMin < commitWindow) is asserted here.
contract IndepT3DWatch is T3DBase {
    function setUp() public {
        withT3 = true;
        _deployAll(true, false, 0);
    }

    function _d14() internal pure override returns (bool) {
        return true;
    }

    function _watchParams() internal view override returns (ReceiptDispute.Watchers memory) {
        return ReceiptDispute.Watchers({
            registry: address(watchers),
            k: 1,
            w: 1000,
            drawDelay: 2,
            blockSeconds: 1,
            commitWindow: 600
        });
    }

    // RULES 297-299: settlement opens the watch with `block.number` as the settle block, `block.number + drawDelay` as
    // the draw block, `tStar`, `block.timestamp + drawSpan + commitWindow` as T_c, `w`, `steps`, `k` and the attester.
    // RULES 551-552: `draw` refuses when a seat would be drawn with less than `cMin` left to commit, so T_c must lie at
    // least `cMin` past the settle block for a draw made at settlement.
    function test_T3_26_commit_deadline_leaves_cMin_for_a_draw() public {
        Book memory bk = _settleT3(requester, 8, uint64(1 hours));
        uint64 settledAt = uint64(block.timestamp);
        WatcherRegistry.Watch memory w = watchers.watchOf(bk.id);
        assertEq(w.k, 1, "RULES 297-298: the watch asks for k seats");
        assertEq(w.bounty, 1000, "RULES 298: w per seat");
        assertEq(w.steps, bk.steps, "RULES 298: the receipt trace's step count");
        assertEq(w.commitDeadline, settledAt + 258 + 600, "RULES 297: T_c = block.timestamp + drawSpan + commitWindow");
        assertEq(w.tStar, bk.tStar, "RULES 297: the watch's horizon is the receipt's T*");
        assertEq(w.drawBlock, w.settleBlock + 2, "RULES 296-297: drawBlock = settleBlock + drawDelay");
        assertGe(w.commitDeadline - settledAt, watchers.cMin(), "RULES 551: a draw at settlement leaves at least cMin");
        assertLt(watchers.cMin(), uint64(600), "RULES 275-276: cMin below commitWindow is what the constructor needs");
    }

    // RULES 553-554: "`WatcherRegistry.complete(requestId)` is true when the receipt has no watch (`tStar == 0`) or its
    // watch filled all `k` seats (`filled == k`). A receipt whose deployment has a registry is VALID only if its watch
    // is complete: `canFinalize` requires it"; RULES 366-368 list the other canFinalize conditions, all met here.
    function test_T3_26_canFinalize_refuses_an_incomplete_watch() public {
        Book memory bk = _settleT3(requester, 8, uint64(1 hours));
        WatcherRegistry.Watch memory w = watchers.watchOf(bk.id);
        assertEq(w.filled, 0, "RULES 553: no seat was drawn, so the watch filled 0 of k seats");
        assertFalse(watchers.complete(bk.id), "RULES 553: complete is false while filled < k");
        vm.warp(uint64(block.timestamp) + bk.p.finalityWindow);
        assertEq(t3.statusOf(bk.id), 1, "RULES 295: the book is LIVE");
        assertFalse(t3.canFinalize(bk.id), "RULES 366-368: an incomplete watch keeps canFinalize false");
    }

    // RULES 554-558: "at `T*` `close` sends an incomplete watch INDETERMINATE, releasing the liability, refunding the
    // charge and burning nothing ... the hub's `finalize` then refuses `NotFinalizable`"; RULES 382-383: `_indeterminate`
    // calls `releaseReservation` and refunds the charge; RULES 374-375: the charge goes back whole to the requester.
    function test_T3_26_close_of_an_incomplete_watch_is_indeterminate() public {
        Book memory bk = _settleT3(requester, 8, uint64(1 hours));
        vm.warp(bk.tStar);
        t3.close(bk.id);
        assertEq(t3.statusOf(bk.id), 4, "RULES 555: an incomplete watch at T* makes the book INDETERMINATE");
        assertEq(t3.heldOf(bk.id), 0, "RULES 555: the charge is refunded");
        assertEq(t3.claimable(requester), bk.escrow, "RULES 375: the whole charge returns to the requester");
        assertEq(t3.claimable(roster[0]), 0, "RULES 555-556: nothing is burned and no payout is made");
        assertFalse(t3.canFinalize(bk.id), "RULES 365: canFinalize is false for INDETERMINATE");
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotFinalizable.selector, bk.id));
        hub.finalize(bk.id);
    }
}
