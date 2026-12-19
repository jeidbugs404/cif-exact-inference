// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {D14Fixture} from "./D14.t.sol";
import {T3Fixture} from "./T3.t.sol";
import {S4VrfHarness} from "./S4Vrf.t.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {IDisputeToken} from "../src/DisputeBisection.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";

/// @title v22 S5 (D1): fail closed on an incomplete watch (research-v22/D1-FAIL-CLOSED-NOTE.md §2, §4, §5).
/// @notice A tier-3 receipt whose watch is incomplete (undrawn, or a seat left empty) is never final: `canFinalize` is
/// false, so `hub.finalize` reverts and `hub.isFinal` reads false, and `close` at T* gives INDETERMINATE (the requester
/// is refunded, the attester unpaid). A draw must leave `cMin` of the commitment phase (`DrawTooLate`). Tests 1-10 are
/// the note's §5 list; 11-15 cover S4's VRF mode.
abstract contract S5D1Base is D14Fixture {
    function _tStar(Ctx memory c) internal view returns (uint64) {
        return watchers.watchOf(c.id).tStar;
    }

    function _readyAt(Ctx memory c) internal view returns (uint64) {
        InferenceHub.Request memory q = hub.requestOf(c.id);
        return q.settledAt + q.p.finalityWindow;
    }

    function _closeAtTStar(Ctx memory c) internal returns (uint256 gasUsed) {
        if (block.timestamp < _tStar(c)) vm.warp(_tStar(c));
        uint256 g = gasleft();
        t3.close(c.id);
        gasUsed = g - gasleft();
    }
}

contract S5D1Test is S5D1Base {
    function _k() internal pure override returns (uint8) {
        return 1;
    }

    /// @dev Test 1: an undrawn watch closes INDETERMINATE at T*; the requester gets the held charge, the attester nothing.
    function test_d1_1_an_undrawn_watch_closes_indeterminate() public {
        Ctx memory c = _settled(STEPS, 0);
        assertFalse(watchers.complete(c.id), "undrawn: incomplete");
        uint256 req0 = t3.claimable(requester);
        uint256 att0 = t3.claimable(attester);
        uint256 g = _closeAtTStar(c);
        emit log_named_uint("close gas (D1 INDETERMINATE, undrawn)", g);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE(), "INDETERMINATE");
        assertGt(t3.claimable(requester), req0, "the requester is refunded");
        assertEq(t3.claimable(attester), att0, "the attester is unpaid");
        assertFalse(hub.isFinal(c.id), "never final");
    }

    /// @dev Test 3: a complete watch is VALID as today; `hub.isFinal` is true once the finality window has passed.
    function test_d1_3_a_complete_watch_is_valid() public {
        Ctx memory c = _settled(STEPS, 0);
        _draw(c);
        assertTrue(watchers.complete(c.id), "drawn and filled");
        vm.warp(_readyAt(c) - 1);
        assertFalse(hub.isFinal(c.id), "not before the window ends");
        vm.warp(_readyAt(c));
        assertTrue(hub.isFinal(c.id), "final once the window has passed");
        uint256 g = gasleft();
        hub.finalize(c.id);
        emit log_named_uint("finalize gas (D1, complete watch)", g - gasleft());
        assertEq(t3.statusOf(c.id), t3.STATUS_VALID(), "VALID");
    }

    /// @dev Test 4: `finalize` after the window reverts while the watch is undrawn; with the draw made, it succeeds.
    function test_d1_4_finalize_waits_for_the_draw() public {
        Ctx memory c = _settled(STEPS, 0);
        uint256 snap = vm.snapshot();
        vm.warp(_readyAt(c));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotFinalizable.selector, c.id));
        hub.finalize(c.id);
        vm.revertTo(snap);
        _draw(c);
        vm.warp(_readyAt(c));
        hub.finalize(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_VALID(), "VALID after the draw");
        assertTrue(hub.requestOf(c.id).finalized, "the hub request is final");
    }

    /// @dev Test 6: a requester's winning claim, settled before T* on an undrawn receipt, makes it INVALID.
    function test_d1_6_a_requester_claim_on_an_undrawn_receipt_wins() public {
        Ctx memory c = _settled(STEPS, 5);
        token.mint(requester, 100_000);
        vm.prank(requester);
        token.approve(address(t3), type(uint256).max);
        vm.warp(_tc(c));
        bytes32 claimId = _open(requester, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertLt(block.timestamp, _tStar(c), "settled before T*");
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID(), "INVALID");
        assertFalse(hub.isFinal(c.id));
    }

    /// @dev Test 7 (the paper's consumer rule): the window expires with no draw. `finalize` reverts even after the
    /// window, `close` at T* gives INDETERMINATE, the hub request stays unfinal, and `hub.isFinal` is false throughout.
    function test_d1_7_no_draw_is_never_final() public {
        Ctx memory c = _settled(STEPS, 0);
        assertFalse(hub.isFinal(c.id), "before the window");
        vm.warp(_readyAt(c));
        assertFalse(hub.isFinal(c.id), "at the window's end");
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotFinalizable.selector, c.id));
        hub.finalize(c.id);
        vm.warp(_readyAt(c) + 1 days);
        assertFalse(hub.isFinal(c.id), "long after");
        _closeAtTStar(c);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE(), "INDETERMINATE");
        assertFalse(hub.isFinal(c.id), "after close");
        assertFalse(hub.requestOf(c.id).finalized, "the hub request stays unfinal");
    }

    /// @dev Test 8: a complete watch with a live claim at T* is INDETERMINATE (D1 does not override the old checks).
    function test_d1_8_a_complete_watch_with_a_live_claim_is_indeterminate() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        assertTrue(watchers.complete(c.id));
        vm.warp(_tc(c));
        _challenge(c, c.truth);
        assertEq(t3.liveChallenges(c.id), 1, "a live claim");
        _closeAtTStar(c);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE(), "INDETERMINATE");
    }

    /// @dev Test 9: `closeWatch` after a D1 INDETERMINATE releases every seat's reservation and pays nobody.
    function test_d1_9_close_watch_after_d1_releases_and_pays_nobody() public {
        Ctx memory c = _settled(STEPS, 0);
        assertEq(bond.reservedOf(attester), STAKE + uint256(_k()) * BOUNTY, "L + k*W reserved");
        _closeAtTStar(c);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE());
        uint256 att0 = watchers.claimable(attester);
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 0, "every reservation released");
        assertEq(watchers.claimable(attester), att0, "no pool remainder");
        for (uint256 i; i < pools.length; ++i) {
            assertEq(watchers.claimable(pools[i]), 0, "no watcher paid");
        }
    }

    /// @dev Test 10: a draw with less than cMin of the commitment phase left is `DrawTooLate` (missed slots: the clock
    /// moves, `block.number` stays inside the block window), and the receipt ends INDETERMINATE.
    function test_d1_10_a_draw_past_the_cutoff_is_too_late() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 cutoff = _tc(c) - watchers.cMin();
        vm.roll(uint256(_drawBlock(c)) + 1);
        bytes memory h = _sealHeader(c, _mix(_drawBlock(c)), "");
        vm.warp(cutoff + 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooLate.selector, cutoff));
        watchers.draw(c.id, h);
        assertFalse(watchers.complete(c.id));
        _closeAtTStar(c);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE(), "INDETERMINATE");
    }

    /// @dev Test 10, boundary: a draw at exactly `T_c - cMin` is legal and completes the watch.
    function test_d1_10b_a_draw_at_the_cutoff_is_legal() public {
        Ctx memory c = _settled(STEPS, 0);
        vm.roll(uint256(_drawBlock(c)) + 1);
        bytes memory h = _sealHeader(c, _mix(_drawBlock(c)), "");
        vm.warp(_tc(c) - watchers.cMin());
        watchers.draw(c.id, h);
        assertTrue(watchers.complete(c.id), "drawn at the cutoff");
    }

    /// @dev `complete` is true for a receipt with no watch, and the constructor refuses cMin == 0.
    function test_d1_complete_without_a_watch_and_cmin_zero() public {
        assertTrue(watchers.complete(keccak256("no such receipt")), "no watch: complete");
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadCMin.selector, uint64(0)));
        new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, 0);
    }

    /// @dev Change 2: the dispute contract refuses a registry whose cMin is not below the commitment window C, and
    /// takes one at C - 1.
    function test_d1_the_constructor_refuses_cmin_at_or_above_the_commit_window() public {
        ReceiptDispute.Economics memory e =
            ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes});
        WatcherRegistry atC = new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, COMMIT_WINDOW);
        ReceiptDispute.Watchers memory wp = ReceiptDispute.Watchers({
            registry: address(atC),
            k: 1,
            w: BOUNTY,
            drawDelay: DELTA,
            blockSeconds: BLOCK_SECONDS,
            commitWindow: COMMIT_WINDOW
        });
        InferenceHub h = _wiredHub();
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "cMin"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, e, wp, bytes32(0));
        wp.registry = address(new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, COMMIT_WINDOW - 1));
        h = _wiredHub();
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, e, wp, bytes32(0));
    }
}

/// @dev Test 2: k = 2 and only one watcher weighs at the snapshot, so seat 1 stays empty: INDETERMINATE.
contract S5D1ThinTest is S5D1Base {
    function _k() internal pure override returns (uint8) {
        return 2;
    }

    function test_d1_2_a_thin_set_with_an_empty_seat_is_indeterminate() public {
        for (uint256 i = 1; i < pools.length; ++i) {
            vm.prank(pools[i]);
            watchers.requestUnbond(WATCH_STAKE);
        }
        Ctx memory c = _settled(STEPS, 0);
        _draw(c);
        assertEq(watchers.watchOf(c.id).filled, 1, "one seat filled");
        assertEq(watchers.seatOf(c.id, 1), address(0), "seat 1 empty");
        assertFalse(watchers.complete(c.id), "incomplete");
        vm.warp(_readyAt(c));
        assertFalse(hub.isFinal(c.id));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotFinalizable.selector, c.id));
        hub.finalize(c.id);
        _closeAtTStar(c);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE(), "INDETERMINATE");
    }
}

/// @dev Test 5: a deployment with no registry is unchanged, through both `finalize` and `close`.
contract S5D1NoRegistryTest is T3Fixture {
    function test_d1_5_no_registry_finalizes_and_closes_as_before() public {
        Ctx memory c = _settled(STEPS, 0);
        assertEq(address(watchers), address(0), "no registry");
        uint256 snap = vm.snapshot();
        InferenceHub.Request memory q = hub.requestOf(c.id);
        vm.warp(q.settledAt + q.p.finalityWindow);
        assertTrue(hub.isFinal(c.id));
        hub.finalize(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_VALID(), "finalize: VALID");
        vm.revertTo(snap);
        vm.warp(t3.tStarOf(c.id));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_VALID(), "close: VALID");
    }
}

/// @dev Tests 11, 13, 14 and 15: S4's VRF mode.
contract S5D1VrfTest is S4VrfHarness {
    function _tStar(Ctx memory c) internal view returns (uint64) {
        return watchers.watchOf(c.id).tStar;
    }

    function _readyAt(Ctx memory c) internal view returns (uint64) {
        InferenceHub.Request memory q = hub.requestOf(c.id);
        return q.settledAt + q.p.finalityWindow;
    }

    /// @dev Test 11: the request reverts (S4's catch): no finality; close at T* is INDETERMINATE.
    function test_d1_11_a_reverted_request_is_never_final() public {
        coordinator.setRevert(true);
        Ctx memory c = _settled(STEPS, 0);
        assertTrue(watchers.watchOf(c.id).tStar != 0, "the watch is recorded");
        assertFalse(watchers.complete(c.id), "incomplete");
        vm.warp(_readyAt(c));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotFinalizable.selector, c.id));
        hub.finalize(c.id);
        vm.warp(_tStar(c));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE());
    }

    /// @dev Test 13: the word arrives and the draw completes: VALID.
    function test_d1_13_a_fulfilled_word_and_draw_is_valid() public {
        Ctx memory c = _settled(STEPS, 0);
        uint256 rid = _rid(c);
        vm.prank(address(coordinator));
        watchers.rawFulfillRandomWords(rid, _words(0xD1));
        vm.roll(uint256(watchers.watchOf(c.id).drawBlock) + 1);
        watchers.draw(c.id, "");
        assertTrue(watchers.complete(c.id));
        vm.warp(_readyAt(c));
        assertTrue(hub.isFinal(c.id));
        hub.finalize(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_VALID());
    }

    /// @dev Test 14: `setBeacon` refuses `vrfLead <= cMin` and takes `cMin + 1`.
    function test_d1_14_set_beacon_refuses_a_lead_at_or_below_cmin() public {
        WatcherRegistry w = new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, 60);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadVrfLead.selector, uint64(60)));
        w.setBeacon(address(coordinator), KEY_HASH, CONFIRMATIONS, CALLBACK_GAS, REQUEST_GAS, 60, false);
        w.setBeacon(address(coordinator), KEY_HASH, CONFIRMATIONS, CALLBACK_GAS, REQUEST_GAS, 61, false);
        assertEq(w.vrfLead(), 61);
    }

    /// @dev Test 15 (D1S7RevB B1): with the word withheld, no call by anyone issues a second request for the receipt;
    /// `close` at T* gives INDETERMINATE.
    function test_d1_15_a_withheld_word_is_never_re_requested() public {
        Ctx memory c = _settled(STEPS, 0);
        assertEq(coordinator.requests(), 1, "one request");
        WatcherRegistry.Watch memory w = watchers.watchOf(c.id);
        vm.roll(uint256(w.drawBlock) + 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NoBeacon.selector, w.drawBlock));
        watchers.draw(c.id, "");
        address[4] memory who = [requester, attester, pools[0], address(this)];
        for (uint256 i; i < who.length; ++i) {
            vm.prank(who[i]);
            vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotDisputes.selector, who[i]));
            watchers.open(c.id, w.settleBlock, w.drawBlock, w.tStar, w.commitDeadline, w.bounty, w.steps, w.k, w.attester);
        }
        vm.expectRevert(WatcherRegistry.AlreadyBeacon.selector);
        watchers.setBeacon(address(coordinator), KEY_HASH, CONFIRMATIONS, CALLBACK_GAS, REQUEST_GAS, VRF_LEAD, false);
        vm.prank(address(t3));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.WatchExists.selector, c.id));
        watchers.open(c.id, w.settleBlock, w.drawBlock, w.tStar, w.commitDeadline, w.bounty, w.steps, w.k, w.attester);
        assertEq(coordinator.requests(), 1, "still one request");
        vm.warp(_tStar(c));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE());
        assertEq(coordinator.requests(), 1, "no request at close either");
    }
}

/// @dev Test 12: no request is made because T_c is within `vrfLead` of the settlement: same outcome as test 11.
contract S5D1VrfNoRequestTest is S4VrfHarness {
    uint64 internal constant LONG_LEAD = 4_000; // above T_c - settledAt = (2 + 256) * 12 + 300 = 3,396 s

    function _preWireWatchers() internal override {
        watchers.setBeacon(address(coordinator), KEY_HASH, CONFIRMATIONS, CALLBACK_GAS, REQUEST_GAS, LONG_LEAD, false);
    }

    function test_d1_12_no_request_is_never_final() public {
        Ctx memory c = _settled(STEPS, 0);
        assertEq(coordinator.requests(), 0, "no request");
        assertTrue(watchers.watchOf(c.id).tStar != 0, "the watch is recorded");
        assertFalse(watchers.complete(c.id), "incomplete");
        InferenceHub.Request memory q = hub.requestOf(c.id);
        vm.warp(q.settledAt + q.p.finalityWindow);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotFinalizable.selector, c.id));
        hub.finalize(c.id);
        vm.warp(watchers.watchOf(c.id).tStar);
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE());
    }
}
