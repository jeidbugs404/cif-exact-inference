// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {D14Fixture} from "./D14.t.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";

/// @notice v22 D4 (PQ-0321 dispositions; PQ0321Check F5 and F7): what the draw's stake snapshot takes in, and what it
/// does not stop.
/// - The draw weighs each watcher as of the end of the block the receipt settled in (`totalWeightAt(settleBlock)`,
///   `_pick(·, settleBlock)`), so a deposit or an unbond request later in that block counts.
/// - A watcher is locked only once it is drawn. An unbond requested after settlement still weighs in the draw, and its
///   bond can be withdrawn before the draw whenever the unbonding period is shorter than the draw window
///   `(δ + DRAW_BLOCKS) * blockSeconds`. The registry does not refuse that case: the deployment rule (an unbonding
///   period above the draw window; paper §6.1 and §10) excludes it.
contract D4SnapshotTest is D14Fixture {
    function _k() internal pure override returns (uint8) {
        return 2;
    }

    /// @dev Watchers 1-3 ask out before the receipt settles, so watcher 0 is the only weight at the snapshot and holds
    /// seat 0 whatever the beacon.
    function _onlyWatcherZeroWeighs() internal {
        for (uint256 i = 1; i < pools.length; ++i) {
            vm.prank(pools[i]);
            watchers.requestUnbond(WATCH_STAKE);
        }
    }

    /// @dev In the settlement block, after the settlement, every watcher asks out and a new one bonds. The draw reads
    /// the end-of-block snapshot: the new watcher is the only weight and takes seat 0, and seat 1 stays empty. A draw
    /// that read the block before the settlement would seat one of the four.
    function test_changes_later_in_the_settlement_block_count_in_the_draw() public {
        vm.roll(block.number + 1); // the fixture's deposits sit in an earlier block than the settlement
        Ctx memory c = _settled(STEPS, 0);
        uint64 sb = _settleBlock(c);
        assertEq(block.number, uint256(sb), "still in the settlement block");
        for (uint256 i; i < pools.length; ++i) {
            vm.prank(pools[i]);
            watchers.requestUnbond(WATCH_STAKE);
        }
        address late = makeAddr("late depositor");
        token.mint(late, 3 * WATCH_STAKE);
        vm.prank(late);
        token.approve(address(watchers), type(uint256).max);
        vm.prank(late);
        watchers.deposit(3 * WATCH_STAKE);
        _draw(c);
        assertEq(watchers.totalWeightAt(uint256(sb) - 1), 4 * WATCH_STAKE, "the four weighed before the settlement");
        assertEq(watchers.totalWeightAt(sb), 3 * WATCH_STAKE, "the snapshot is the end of the settlement block");
        assertEq(watchers.seatOf(c.id, 0), late, "the late depositor takes seat 0");
        assertEq(watchers.seatOf(c.id, 1), address(0), "no other weight at the snapshot");
    }

    /// @dev The tests' 7-day unbonding period is far above the draw window. With the clock run at `BLOCK_SECONDS` per
    /// block, a watcher that asks out right after settlement cannot withdraw by the last legal draw block; the draw
    /// there seats it and the seat then holds it to T*.
    function test_with_the_tests_unbonding_period_a_watcher_that_asks_out_is_still_bonded_at_the_last_draw() public {
        _onlyWatcherZeroWeighs();
        Ctx memory c = _settled(STEPS, 0);
        uint64 sb = _settleBlock(c);
        vm.roll(uint256(sb) + 1);
        vm.prank(pools[0]);
        watchers.requestUnbond(WATCH_STAKE);
        uint256 last = uint256(_drawBlock(c)) + watchers.DRAW_BLOCKS();
        vm.warp(block.timestamp + (last - block.number) * BLOCK_SECONDS);
        vm.roll(last);
        uint64 ready = watchers.readyAt(pools[0]);
        assertGt(uint256(ready), block.timestamp, "the unbonding period outlasts the draw window");
        vm.prank(pools[0]);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotReady.selector, ready));
        watchers.withdraw();
        watchers.draw(c.id, _sealHeader(c, _mix(_drawBlock(c)), ""));
        assertEq(watchers.seatOf(c.id, 0), pools[0], "seated on the settlement snapshot");
        assertEq(watchers.bondOf(pools[0]), WATCH_STAKE, "its bond is still held");
        assertEq(watchers.lockedUntil(pools[0]), watchers.watchOf(c.id).tStar, "and the seat holds it to T*");
    }

    /// @dev The case the deployment rule excludes, under v22 S5 (D1). Before D1 this test moved the clock past the
    /// unbonding period and past T_c, then drew, to check the seating alone. D1's cut-off now refuses any draw later
    /// than `T_c - cMin`. So with the fixture's 7-day period, a watcher that has left can no longer be seated: the draw
    /// is `DrawTooLate`, the watch stays incomplete and the receipt closes INDETERMINATE. With a period shorter than
    /// `T_c - cMin - settledAt` the case remains, and the deployment rule still excludes it. The snapshot seating of a
    /// holder that has left is covered by ZombieSlots' ShadowDraw, on a registry whose deadlines allow the draw.
    function test_an_unbonding_period_shorter_than_the_draw_window_seats_a_watcher_that_has_left() public {
        _onlyWatcherZeroWeighs();
        Ctx memory c = _settled(STEPS, 0);
        uint64 sb = _settleBlock(c);
        vm.roll(uint256(sb) + 1);
        vm.prank(pools[0]);
        watchers.requestUnbond(WATCH_STAKE);
        vm.warp(watchers.readyAt(pools[0]));
        vm.prank(pools[0]);
        assertEq(watchers.withdraw(), WATCH_STAKE, "the whole bond leaves before the draw");
        assertEq(watchers.bondOf(pools[0]), 0, "nothing at stake");
        assertEq(watchers.slotOf(pools[0]), 0, "its slot is freed");
        vm.roll(uint256(_drawBlock(c)) + 1); // inside the block window: only the D1 cut-off refuses
        bytes memory h = _sealHeader(c, _mix(_drawBlock(c)), "");
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooLate.selector, _tc(c) - watchers.cMin()));
        watchers.draw(c.id, h);
        assertEq(watchers.seatOf(c.id, 0), address(0), "the departed watcher is not seated");
        assertFalse(watchers.complete(c.id), "the watch is incomplete");
        uint64 tStar = watchers.watchOf(c.id).tStar;
        if (block.timestamp < tStar) vm.warp(tStar);
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE(), "D1: an incomplete watch closes INDETERMINATE");
    }
}
