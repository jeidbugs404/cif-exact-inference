// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {D14Fixture} from "./D14.t.sol";

/// @notice v22 seat-pool gap (2026-12-01 gap audit): a watch whose weighing pool is smaller than k leaves seats empty
/// after the draw. The S5D1 thin-watch case covers an empty seat's money up to `closeWatch`; these pin the close
/// itself — an empty seat's W is discharged into the pool exactly like a drawn-but-silent seat's, and with no paid
/// seat every reservation is released.
contract SeatPoolEmptySeatTest is D14Fixture {
    /// @dev Three seats; `_thin` leaves two watchers weighing, so exactly one seat stays empty.
    function _k() internal pure override returns (uint8) {
        return 3;
    }

    /// @dev Send every watcher after the second to the unbonding queue before the settlement, so the snapshot weighs
    /// two and the draw fills two of three seats (S5D1Test.test_d1_2 is the k = 2 shape of this).
    function _thin() internal {
        for (uint256 i = 2; i < pools.length; ++i) {
            vm.prank(pools[i]);
            watchers.requestUnbond(WATCH_STAKE);
        }
    }

    /// @dev The one seat the draw left empty, or `_k()` when every seat is filled.
    function _emptySeat(Ctx memory c) internal view returns (uint8) {
        for (uint8 i; i < _k(); ++i) {
            if (watchers.seatOf(c.id, i) == address(0)) return i;
        }
        return _k();
    }

    function test_no_paid_seat_releases_every_reservation_an_empty_seat_included() public {
        _thin();
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        assertEq(watchers.watchOf(c.id).filled, 2, "two seats filled before T_c");
        assertTrue(_emptySeat(c) < _k(), "one of three seats is empty");
        assertEq(bond.reservedOf(attester), 6_500, "the receipt's 5,000 plus all three seats");
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 5_000, "every seat released; the receipt's 5,000 waits for the receipt");
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), 4, "INDETERMINATE");
        assertEq(bond.reservedOf(attester), 0, "the close released the charge too: nothing stays reserved");
        for (uint8 i; i < _k(); ++i) {
            address seat = watchers.seatOf(c.id, i);
            if (seat != address(0)) assertEq(_credit(seat), 0, "nothing is credited without a paid seat");
        }
    }

    function test_close_watch_pools_an_empty_seats_bounty_into_the_paid_seat() public {
        _thin();
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        assertEq(watchers.watchOf(c.id).filled, 2, "two seats filled before T_c");
        uint8 empty = _emptySeat(c);
        assertTrue(empty < _k(), "one seat is empty");
        uint8 winner;
        for (uint8 i; i < _k(); ++i) {
            if (i != empty) {
                winner = i;
                break;
            }
        }
        address seat = watchers.seatOf(c.id, winner);
        bytes32 salt = keccak256("gap-empty-seat");
        _commitSeat(c, winner, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, seat, c.truth, c.receipt);
        t3.settle(id);
        _claimSeat(c, id, winner, salt);
        assertTrue(watchers.paidOf(c.id, winner), "the seat's W is paid before T*");
        assertEq(bond.reservedOf(attester), uint256(_k() - 1) * BOUNTY, "only the claimed seat's reservation ended");
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 0, "the pool discharged the other seats, the empty one included");
        assertEq(_credit(seat), 2 * B + uint256(_k()) * BOUNTY, "2B bonds, its own W, and the unpaid seats' W");
        for (uint8 i; i < _k(); ++i) {
            address other = watchers.seatOf(c.id, i);
            if (i != winner && other != address(0)) assertEq(_credit(other), 0, "a silent seat gets nothing");
        }
    }
}
