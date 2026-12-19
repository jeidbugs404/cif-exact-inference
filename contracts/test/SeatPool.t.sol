// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {D14Fixture} from "./D14.t.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {TraceKit} from "./TraceKit.sol";

/// @notice v22 seat pool (research-v22/SEAT-POOL-NOTE.md §2 and §6): at `closeWatch`, the unpaid seats' W is shared
/// equally by the seats `claimSeat` paid, and the division's remainder goes to the attester. k = 3 with an odd W, so
/// the two-winner case leaves a remainder. Every test asserts flows (credits, the bond, this contract's balance).
contract SeatPoolTest is D14Fixture {
    uint256 internal constant W3 = 501;

    function _k() internal pure override returns (uint8) {
        return 3;
    }

    function _w() internal pure override returns (uint256) {
        return W3;
    }

    /// @dev A false receipt is settled and drawn; the seats marked in `winners` commit, open and win their claims, and
    /// claim their seat; the others stay silent. Ends at T*, before `closeWatch`.
    function _run(bool[3] memory winners) internal returns (Ctx memory c, address[3] memory seats) {
        c = _settled(STEPS, 5);
        _draw(c);
        for (uint8 i; i < 3; ++i) {
            seats[i] = watchers.seatOf(c.id, i);
            if (winners[i]) _commitSeat(c, i, c.truth.root, c.truth, _salt(i));
        }
        vm.warp(_tc(c));
        bytes32[3] memory ids;
        for (uint8 i; i < 3; ++i) {
            if (winners[i]) ids[i] = _winClaim(c, seats[i], c.truth, c.receipt);
        }
        for (uint8 i; i < 3; ++i) {
            if (!winners[i]) continue;
            t3.settle(ids[i]);
            _claimSeat(c, ids[i], i, _salt(i));
            assertEq(_credit(seats[i]), 2 * B + W3, "claimSeat pays the seat its own W at once");
        }
        vm.warp(t3.tStarOf(c.id));
    }

    function _salt(uint8 i) internal pure returns (bytes32) {
        return keccak256(abi.encode("pool", i));
    }

    function test_a_lone_winner_takes_the_whole_pool() public {
        (Ctx memory c, address[3] memory s) = _run([true, false, false]);
        uint256 bondBefore = bond.bondOf(attester);
        uint256 balBefore = token.balanceOf(address(watchers));
        uint256 attBefore = _credit(attester);
        watchers.closeWatch(c.id);
        assertEq(_credit(s[0]), 2 * B + 3 * W3, "the lone winner ends with k*W");
        assertEq(_credit(s[1]), 0, "a silent seat gets nothing");
        assertEq(_credit(s[2]), 0, "a silent seat gets nothing");
        assertEq(_credit(attester), attBefore, "no remainder with one winner");
        assertEq(bond.bondOf(attester), bondBefore - 2 * W3, "the two unpaid seats' W left the bond");
        assertEq(bond.reservedOf(attester), 0, "nothing stays reserved");
        assertEq(token.balanceOf(address(watchers)), balBefore + 2 * W3, "and arrived here in full (MF1)");
    }

    function test_three_winners_keep_W_each_and_close_moves_nothing() public {
        (Ctx memory c, address[3] memory s) = _run([true, true, true]);
        uint256 bondBefore = bond.bondOf(attester);
        uint256 balBefore = token.balanceOf(address(watchers));
        watchers.closeWatch(c.id);
        for (uint256 i; i < 3; ++i) {
            assertEq(_credit(s[i]), 2 * B + W3, "every seat was paid, so no pool is left");
        }
        assertEq(bond.bondOf(attester), bondBefore, "closeWatch discharged nothing");
        assertEq(token.balanceOf(address(watchers)), balBefore, "and received nothing");
        assertEq(bond.reservedOf(attester), 0);
    }

    function test_two_winners_share_one_W_and_the_remainder_goes_to_the_attester() public {
        (Ctx memory c, address[3] memory s) = _run([true, false, true]);
        uint256 attBefore = _credit(attester);
        uint256 balBefore = token.balanceOf(address(watchers));
        watchers.closeWatch(c.id);
        assertEq(_credit(s[0]), 2 * B + W3 + W3 / 2, "W plus half the silent seat's W");
        assertEq(_credit(s[2]), 2 * B + W3 + W3 / 2, "W plus half the silent seat's W");
        assertEq(_credit(s[1]), 0, "the silent seat gets nothing");
        assertEq(_credit(attester) - attBefore, W3 % 2, "the odd unit goes back to the attester");
        assertEq(token.balanceOf(address(watchers)), balBefore + W3, "exactly one W was pooled");
        assertEq(bond.reservedOf(attester), 0);
    }

    /// @dev "Copying is not paid" survives the pool: a seat whose claim won but whose commitment does not open shares
    /// nothing, and the paid seat takes both unpaid seats' W.
    function test_a_copier_whose_claim_won_does_not_share() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat0 = watchers.seatOf(c.id, 0);
        address seat1 = watchers.seatOf(c.id, 1);
        _commitSeat(c, 0, c.truth.root, c.truth, _salt(0));
        vm.prank(seat1);
        watchers.commit(c.id, 1, _commitment(seat1, c.id, keccak256("a root nobody built"), keccak256("leaf"), "x"));
        vm.warp(_tc(c));
        bytes32 id0 = _winClaim(c, seat0, c.truth, c.receipt);
        bytes32 id1 = _winClaim(c, seat1, c.truth, c.receipt);
        t3.settle(id0);
        t3.settle(id1);
        _claimSeat(c, id0, 0, _salt(0));
        (uint32 j,) = watchers.checkpointIndex(c.id, 1);
        bytes memory state = _revealState(c.truth, j);
        bytes32[] memory path = _revealPath(c.truth, j);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, id1));
        watchers.claimSeat(id1, "x", state, path);
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(_credit(seat0), 2 * B + 3 * W3, "the paid seat takes the pool");
        assertEq(_credit(seat1), 2 * B, "the copier keeps only its bonds");
        assertEq(bond.reservedOf(attester), 0);
    }

    function test_no_paid_seat_releases_all_three() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        vm.warp(_tc(c));
        t3.settle(_winClaim(c, challenger, c.truth, c.receipt));
        uint256 bondBefore = bond.bondOf(attester);
        uint256 balBefore = token.balanceOf(address(watchers));
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(bond.bondOf(attester), bondBefore, "no seat's W was discharged");
        assertEq(bond.reservedOf(attester), 0, "all three released");
        assertEq(token.balanceOf(address(watchers)), balBefore);
        assertEq(_credit(challenger), 2 * B, "a non-seat claimant shares nothing");
    }

    function test_the_pool_is_paid_once_and_no_seat_is_paid_after_t_star() public {
        (Ctx memory c, address[3] memory s) = _run([true, false, false]);
        watchers.closeWatch(c.id);
        uint256 bal = token.balanceOf(address(watchers));
        watchers.closeWatch(c.id);
        assertEq(_credit(s[0]), 2 * B + 3 * W3, "a second closeWatch pays nothing");
        assertEq(token.balanceOf(address(watchers)), bal);
    }
}

/// @dev r63 gap probes, seat half: the two seat-payout corners named by the deferred list. Neither existed as a
/// test on the r63 tree; the bond half lives in BondReservation.t.sol.
contract GapsSeatTest is D14Fixture {
    uint256 internal constant W3 = 501;

    function _k() internal pure override returns (uint8) {
        return 3;
    }

    function _w() internal pure override returns (uint256) {
        return W3;
    }

    /// @dev A paid seat, then `close()`, then `closeWatch`: close refuses the INVALID receipt by name and the pool
    /// division is unchanged (SeatPool's lone-winner result).
    function test_close_refuses_invalid_and_close_watch_still_pools() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat0 = watchers.seatOf(c.id, 0);
        bytes32 salt = keccak256("g0");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, seat0, c.truth, c.receipt);
        t3.settle(id);
        _claimSeat(c, id, 0, salt);
        assertEq(_credit(seat0), 2 * B + W3, "claimSeat paid W at once");
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID(), "the winning claim made the receipt INVALID");
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, c.id, t3.STATUS_INVALID()));
        t3.close(c.id);
        uint256 bondBefore = bond.bondOf(attester);
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(_credit(seat0), 2 * B + 3 * W3, "the lone winner takes the pool");
        assertEq(bond.bondOf(attester), bondBefore - 2 * W3, "the two unpaid seats' W left the bond");
        assertEq(bond.reservedOf(attester), 0, "nothing stays reserved");
    }

    /// @dev Two DISTINCT won claims by the same seat on one request: W is paid once, the replay reverts by name, and
    /// closeWatch pools the unpaid seats exactly once.
    function test_two_distinct_won_claims_by_one_seat_pay_once() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat0 = watchers.seatOf(c.id, 0);
        bytes32 salt = keccak256("g0");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 id1 = _winClaim(c, seat0, c.truth, c.receipt);
        // a second, distinct opening: the same truthful states with a different (never-compared) tail leaf
        bytes[] memory st2 = new bytes[](c.truth.st.length);
        for (uint256 i; i < st2.length; ++i) st2[i] = c.truth.st[i];
        st2[STEPS] = hex"deadbeef";
        TraceKit.Trace memory mine2 = _trace(st2);
        assertTrue(mine2.root != c.truth.root, "the second opening has its own root");
        bytes32 id2 = _winClaim(c, seat0, mine2, c.receipt);
        assertTrue(id2 != id1, "its own claim id");
        t3.settle(id1);
        t3.settle(id2);
        assertEq(_credit(seat0), 4 * B, "both claims pay their own bonds");
        uint256 reservedBefore = bond.reservedOf(attester);
        _claimSeat(c, id1, 0, salt);
        assertEq(_credit(seat0), 4 * B + W3, "W paid once");
        assertEq(bond.reservedOf(attester), reservedBefore - W3, "one discharge only");
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatAlreadyPaid.selector, c.id, uint8(0)));
        watchers.claimSeat(id2, salt, bytes(""), new bytes32[](0));
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(_credit(seat0), 4 * B + 3 * W3, "and the pool is paid once");
        assertEq(bond.reservedOf(attester), 0);
    }
}
