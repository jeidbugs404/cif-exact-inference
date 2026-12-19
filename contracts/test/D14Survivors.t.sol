// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {D14Fixture} from "./D14.t.sol";
import {FlakyToken} from "./T3.t.sol";
import {TestToken} from "./Base.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";

/// @title v22 D14 survivors: the nine d14m-band mutations (ledger 2649f10b, 2026-11-12) that the v21 tests in
/// `paper/v15-draft/contracts/test/D14Survivors.t.sol` kill, ported to the v22 split. Each test keeps its v21 name and
/// its mutant id, and names the v22 file and function that holds the code its mutant attacks. Beacons are searched
/// inside the test, so no test depends on a precomputed constant; every test passes on the sealed v22 sources.

/// @dev The draw: `with_replacement`, `pick_now`, `no_attempt_index`, `pick_boundary`, `index_reaches_steps`,
/// `index_reaches_zero`. Two seats, the fixture's four 1,000-token watchers in slots 1 to 4, and `STEPS = 8`.
/// v22 location: `WatcherRegistry._fill` (both seats and their attempts) and `WatcherRegistry.checkpointIndex`.
contract D14DrawSurvivorsTest is D14Fixture {
    function _k() internal pure override returns (uint8) {
        return 2;
    }

    /// @dev A watcher holding `amount`, bonded now.
    function _bondNew(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.prank(who);
        token.approve(address(watchers), type(uint256).max);
        vm.prank(who);
        watchers.deposit(amount);
    }

    function _askOutAll() internal {
        for (uint256 i; i < pools.length; ++i) {
            vm.prank(pools[i]);
            watchers.requestUnbond(WATCH_STAKE);
        }
    }

    /// @dev Draw `c` at drawBlock + 1 with a header whose prevRandao is `mix`, so the beacon is `mix`.
    function _drawWith(Ctx memory c, bytes32 mix) internal {
        vm.roll(uint256(_drawBlock(c)) + 1);
        watchers.draw(c.id, _sealHeader(c, mix, ""));
        assertEq(watchers.watchOf(c.id).beacon, mix, "the beacon is the chosen mix");
    }

    function _point(bytes32 beacon, bytes32 id, uint256 i, uint256 a, uint256 total) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(beacon, id, i, a))) % total;
    }

    function _hIndex(bytes32 beacon, bytes32 id, uint256 i) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(beacon, id, i, "checkpoint")));
    }

    /// @dev `D14.W.with_replacement`. With every fixture watcher asked out before settlement and one watcher of one
    /// token bonded, every point is that watcher's. The sealed draw seats it once and leaves the second seat empty;
    /// the mutant seats it twice. v22: `WatcherRegistry._fill`'s `seatIndexOf[requestId][who] != 0` rejection.
    function test_a_watcher_is_seated_at_most_once_per_receipt() public {
        _askOutAll();
        address sole = address(0x50E5);
        _bondNew(sole, 1);
        Ctx memory c = _settled(STEPS, 0);
        assertEq(watchers.totalWeightAt(_settleBlock(c)), 1, "one token of weight at settlement");
        _draw(c);
        assertEq(watchers.seatOf(c.id, 0), sole, "the only weighted watcher takes the first seat");
        assertEq(watchers.seatOf(c.id, 1), address(0), "the same watcher cannot take the second seat");
    }

    /// @dev `D14.W.pick_now`. The seats follow the weights at `settleBlock`. The watcher in slot 1 asks out after
    /// settlement and before the draw, which shifts every later watcher's interval at the draw's block. The sealed
    /// draw gives seat 0 to the settlement-block owner of the point; the mutant descends on the draw-block weights and
    /// gives it to someone else, or to nobody. v22: `WatcherRegistry._fill`'s `totalWeightAt(w.settleBlock)` and
    /// `WatcherRegistry._pick`'s `blockNumber` argument (both read the settlement block, not the draw's).
    function test_the_seats_follow_the_settlement_weights_not_the_draw_block() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 sb = _settleBlock(c);
        vm.roll(uint256(sb) + 1);
        vm.prank(pools[0]);
        watchers.requestUnbond(WATCH_STAKE);
        uint256 total = watchers.totalWeightAt(sb);
        assertEq(total, 4 * WATCH_STAKE, "all four count at settlement");
        assertEq(watchers.totalWeightAt(uint256(sb) + 1), 3 * WATCH_STAKE, "slot 1 left after settlement");
        // a point in the first three intervals, so the draw-block layout (shifted by one slot) names another watcher
        bytes32 mix;
        uint256 p = total;
        for (uint256 s; s < 64 && p >= 3 * WATCH_STAKE; ++s) {
            mix = keccak256(abi.encode("pick on the settlement snapshot", s));
            p = _point(mix, c.id, 0, 0, total);
        }
        assertLt(p, 3 * WATCH_STAKE, "a point below 3,000");
        _drawWith(c, mix);
        assertEq(watchers.seatOf(c.id, 0), pools[p / WATCH_STAKE], "seat 0 is the settlement-block owner of its point");
    }

    /// @dev `D14.W.no_attempt_index`. A point that lands on a watcher already seated is rejected, and the next attempt
    /// draws a new point. The beacon is searched so that seat 0 and seat 1's first attempt fall in one watcher's
    /// interval and seat 1's second attempt in another's. The sealed draw fills seat 1 with a second watcher; the mutant
    /// reuses the first point on every attempt and leaves seat 1 empty. v22: `WatcherRegistry._fill`'s attempt index
    /// `a` inside the point hash `keccak256(abi.encode(beacon, requestId, i, uint256(a)))`.
    function test_a_rejected_seat_attempt_draws_a_new_point() public {
        Ctx memory c = _settled(STEPS, 0);
        uint256 total = watchers.totalWeightAt(_settleBlock(c));
        assertEq(total, 4 * WATCH_STAKE, "four equal watchers");
        bytes32 mix;
        bool found;
        for (uint256 s; s < 128 && !found; ++s) {
            mix = keccak256(abi.encode("retry", s));
            uint256 a = _point(mix, c.id, 0, 0, total) / WATCH_STAKE;
            uint256 b = _point(mix, c.id, 1, 0, total) / WATCH_STAKE;
            uint256 d = _point(mix, c.id, 1, 1, total) / WATCH_STAKE;
            found = a == b && b != d;
        }
        assertTrue(found, "a beacon whose seat-1 first attempt hits seat 0's watcher");
        _drawWith(c, mix);
        address s0 = watchers.seatOf(c.id, 0);
        address s1 = watchers.seatOf(c.id, 1);
        assertEq(s0, pools[_point(mix, c.id, 0, 0, total) / WATCH_STAKE], "seat 0 from its first point");
        assertEq(s1, pools[_point(mix, c.id, 1, 1, total) / WATCH_STAKE], "seat 1 from its second point");
        assertTrue(s0 != s1, "two different watchers");
    }

    /// @dev `D14.W.pick_boundary`. A point equal to the weight before a watcher's interval belongs to that watcher,
    /// not to the one before it. Two watchers of one token each are the only weight (the fixture's four ask out first,
    /// so slots 1 to 4 hold zero), so every point lies on a boundary: point 0 is the left edge of the first watcher's
    /// interval after an all-zero subtree, and point 1 the left edge of the second's. The mutant sends a point equal to
    /// the left sum into the left subtree. v22: `WatcherRegistry._pick`'s `if (point < left)` (equal goes right).
    function test_a_point_on_an_interval_boundary_belongs_to_the_watcher_on_its_right() public {
        _askOutAll();
        address first = address(0xB0A1);
        address second = address(0xB0A2);
        _bondNew(first, 1);
        _bondNew(second, 1);
        Ctx memory c = _settled(STEPS, 0);
        uint256 total = watchers.totalWeightAt(_settleBlock(c));
        assertEq(total, 2, "two tokens of weight");
        bytes32 mix = keccak256("boundary");
        _drawWith(c, mix);
        uint256 p = _point(mix, c.id, 0, 0, total);
        assertEq(watchers.seatOf(c.id, 0), p == 0 ? first : second, "the point's owner is the watcher on its right");
    }

    /// @dev `D14.W.index_reaches_steps`. The checkpoint index lies in `[1, steps)`. The beacon is searched so that
    /// seat 0's index hash is `steps - 1` modulo `steps`, where the mutant's `1 + h % steps` returns `steps`.
    /// v22: `WatcherRegistry.checkpointIndex`'s `1 + keccak256(...) % (steps - 1)`.
    function test_the_checkpoint_index_never_reaches_steps() public {
        Ctx memory c = _settled(STEPS, 0);
        bytes32 mix;
        bool found;
        for (uint256 s; s < 256 && !found; ++s) {
            mix = keccak256(abi.encode("index high", s));
            found = _hIndex(mix, c.id, 0) % STEPS == STEPS - 1;
        }
        assertTrue(found, "a beacon where the index hash is steps - 1 modulo steps");
        _drawWith(c, mix);
        (uint32 j, bool required) = watchers.checkpointIndex(c.id, 0);
        assertTrue(required, "steps >= 2 needs a checkpoint");
        assertGe(uint256(j), 1, "never the public start state");
        assertLt(uint256(j), uint256(STEPS), "never the end state");
        assertEq(uint256(j), 1 + _hIndex(mix, c.id, 0) % (STEPS - 1), "the index the specification defines");
    }

    /// @dev `D14.W.index_reaches_zero`. The beacon is searched so that seat 0's index hash is 0 modulo `steps - 1`,
    /// where the mutant (without the `1 +`) returns 0, the public start state. v22: `WatcherRegistry.checkpointIndex`'s
    /// leading `1 +`.
    function test_the_checkpoint_index_is_never_zero() public {
        Ctx memory c = _settled(STEPS, 0);
        bytes32 mix;
        bool found;
        for (uint256 s; s < 256 && !found; ++s) {
            mix = keccak256(abi.encode("index low", s));
            found = _hIndex(mix, c.id, 0) % (STEPS - 1) == 0;
        }
        assertTrue(found, "a beacon where the index hash is 0 modulo steps - 1");
        _drawWith(c, mix);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        assertEq(uint256(j), 1, "the lowest index is 1, never the public state 0");
    }
}

/// @dev `claimSeat`'s `!ch.won` guard: `won_unchecked`. One seat. (`invalid_unchecked` is argued equivalent in
/// d14s/SURVIVORS.md: `ch.won` is set only by `settle` after `_won`, which leaves the receipt INVALID before T*, and no
/// path moves an INVALID receipt to another status.) v22: `WatcherRegistry.claimSeat`'s `!ch.won` clause of its
/// `SeatNotPayable` check (the payout moved out of `ReceiptDispute`).
contract D14SeatGuardSurvivorsTest is D14Fixture {
    function _k() internal pure override returns (uint8) {
        return 1;
    }

    /// @dev Open a claim as `whose` with trace `mine` against the receipt's trace and play it to a decision the claim
    /// loses (the two traces first differ at a step where the receipt's is right).
    function _winClaimOrLose(Ctx memory c, address whose, Trace memory mine) internal returns (bytes32 id) {
        id = _open(whose, _opening(c, mine));
        _defend(id, c.receipt);
        _play(id, mine, c.receipt);
        (uint8 stage, address winner,) = _game().outcomeOf(id);
        assertEq(uint256(stage), 3, "decided");
        assertTrue(winner != address(t3), "the claim is decided against the seat");
    }

    /// @dev `D14.RD.won_unchecked`. A seat's claim that lost pays no bounty, even on an INVALID receipt before T*. The
    /// receipt is made INVALID by the fixture challenger's won claim; the seat then opens its own claim with a trace
    /// that goes wrong before the receipt's does, and loses. The mutant drops `!ch.won` and pays the lost claim.
    /// v22: `WatcherRegistry.claimSeat` (`ch.won` and the status it is read with).
    function test_a_lost_seat_claim_is_not_paid() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat = watchers.seatOf(c.id, 0);
        // the seat's own trace goes wrong at step 3, before the receipt's lie at step 5, so the referee rules on a step
        // where the receipt is right and the seat's claim loses
        Trace memory early = _trace(_corrupt(c.truth.st, 3));
        bytes32 salt = keccak256("lost seat claim");
        _commitSeat(c, 0, early.root, early, salt);
        vm.warp(_tc(c));
        bytes32 win = _winClaim(c, challenger, c.truth, c.receipt);
        t3.settle(win);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID(), "the receipt is INVALID");
        bytes32 lost = _winClaimOrLose(c, seat, early);
        t3.settle(lost);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, lost));
        watchers.claimSeat(lost, salt, _revealState(early, j), _revealPath(early, j));
    }
}

/// @dev `D14.RD.no_balance_check`: the seat payout's arrival is checked (MF1). v22: `WatcherRegistry.claimSeat`'s
/// `token.balanceOf(address(this)) != before + amount` check after `seatMoney(..., true)`.
contract D14SeatPayoutSurvivorsTest is D14Fixture {
    function _k() internal pure override returns (uint8) {
        return 1;
    }

    function _newToken() internal override returns (TestToken) {
        return new FlakyToken();
    }

    /// @dev The bond's discharge of W reports success and moves nothing. The sealed contract reverts; the mutant
    /// credits W that never arrived. v22: `WatcherRegistry.claimSeat` (the arrival check; `_paySeat` only marks the
    /// seat paid, and the credit follows the discharge).
    function test_a_seat_payout_that_does_not_arrive_is_refused() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat = watchers.seatOf(c.id, 0);
        bytes32 salt = keccak256("silent payout");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 won = _winClaim(c, seat, c.truth, c.receipt);
        t3.settle(won);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        bytes memory state = _revealState(c.truth, j);
        bytes32[] memory path = _revealPath(c.truth, j);
        FlakyToken(address(token)).setSilent(true);
        vm.expectRevert(WatcherRegistry.TokenMisbehaved.selector);
        watchers.claimSeat(won, salt, state, path);
        FlakyToken(address(token)).setSilent(false);
        watchers.claimSeat(won, salt, state, path);
        assertEq(watchers.claimable(seat), BOUNTY, "W credited in the registry once the token moves it");
        assertEq(t3.claimable(seat), 2 * B, "the won claim's 2B stays in the dispute contract");
    }
}

/// @dev `D14.RD.close_watch_early`: `closeWatch` is refused before T*. v21 had to test this on a receipt with no
/// watchers, because the registry's own `TooEarly` (the same selector and argument) sat in front of the dispute
/// contract's copy; v22 deleted the copy, so the registry's is now the guard itself.
/// v22 location: `WatcherRegistry.closeWatch`'s `if (block.timestamp < t) revert TooEarly(t)`.
contract D14CloseWatchSurvivorsTest is D14Fixture {
    function _k() internal pure override returns (uint8) {
        return 1;
    }

    function test_close_watch_before_t_star_is_too_early_without_watchers() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 tStar = t3.tStarOf(c.id);
        vm.warp(uint256(tStar) - 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.TooEarly.selector, tStar));
        watchers.closeWatch(c.id);
        assertFalse(watchers.watchOf(c.id).closed, "the refused close leaves the watch open");
    }
}
