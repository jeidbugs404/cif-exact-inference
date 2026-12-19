// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Base, TestToken} from "./Base.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";

/// @title BondReservation: the v20 D1 reservation API on the stake contract alone.
/// @notice The tier-3 suites reach `reserve`, `discharge` and `releaseReservation` only through the one path the dispute
/// contract takes, so each guard below is pinned here directly. Each test names the mutants of the S4b full run
/// (2026-11-07) that survived without it.
contract BondReservationTest is Base {
    AttesterBond internal b;
    address internal alice = address(0xA11CE);
    address internal reserver = address(0x7E5E);
    address internal payee = address(0x9A1E);
    bytes32 internal constant ID = keccak256("receipt");
    bytes32 internal constant ID2 = keccak256("receipt 2");

    function setUp() public {
        vm.warp(1_800_000_000);
        token = new TestToken();
        b = new AttesterBond(IToken(address(token)), 7 days, 0);
    }

    function _armed() internal {
        b.setReserver(reserver);
        b.freezeSlashers();
        token.mint(alice, 1_000);
        vm.startPrank(alice);
        token.approve(address(b), type(uint256).max);
        b.deposit(1_000);
        vm.stopPrank();
    }

    function _one(address to, uint256 amount) internal pure returns (address[] memory p, uint256[] memory a) {
        p = new address[](1);
        a = new uint256[](1);
        p[0] = to;
        a[0] = amount;
    }

    /// @notice The reserver is named by the deployer, once, before the freeze, and never as the zero address.
    /// Mutants S4.bond.setreserver_after_freeze, S4.bond.setreserver_twice and S4.bond.setreserver_zero.
    function test_the_reserver_is_named_once_before_the_freeze_and_never_zero() public {
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotDeployer.selector, alice));
        vm.prank(alice);
        b.setReserver(reserver);
        vm.expectRevert(AttesterBond.ZeroAddress.selector);
        b.setReserver(address(0));
        b.setReserver(reserver);
        assertEq(b.reserver(), reserver);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ReserverAlreadySet.selector, reserver));
        b.setReserver(payee);
        assertEq(b.reserver(), reserver, "the first reserver stands");

        AttesterBond late = new AttesterBond(IToken(address(token)), 7 days, 0);
        late.freezeSlashers();
        vm.expectRevert(AttesterBond.SlashersFrozen.selector);
        late.setReserver(reserver);
        assertEq(late.reserver(), address(0), "after the freeze no reserver can be named");
    }

    /// @notice A reservation id is opened once, whatever became of it: live, released or discharged, a second `reserve`
    /// is refused by name and books nothing. Mutants S4.bond.reserve_twice and S4.row7.reopen_reservation.
    function test_a_reservation_id_is_opened_once_whatever_became_of_it() public {
        _armed();
        vm.prank(reserver);
        b.reserve(ID, alice, 400);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ReservationClosed.selector, ID, uint8(1)));
        vm.prank(reserver);
        b.reserve(ID, alice, 100);
        assertEq(b.reservedOf(alice), 400, "a live reservation is not overwritten");

        vm.prank(reserver);
        b.releaseReservation(ID);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ReservationClosed.selector, ID, uint8(3)));
        vm.prank(reserver);
        b.reserve(ID, alice, 100);

        vm.prank(reserver);
        b.reserve(ID2, alice, 300);
        (address[] memory p, uint256[] memory a) = _one(payee, 300);
        vm.prank(reserver);
        b.discharge(ID2, p, a);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ReservationClosed.selector, ID2, uint8(2)));
        vm.prank(reserver);
        b.reserve(ID2, alice, 100);
        assertEq(b.reservedOf(alice), 0, "nothing was booked again");
    }

    /// @notice A release ends the reservation: the stake is free again and a second release or a discharge is refused by
    /// name. Mutant S4.bond.release_status.
    function test_a_release_ends_the_reservation_once() public {
        _armed();
        vm.prank(reserver);
        b.reserve(ID, alice, 400);
        assertEq(b.slashableOf(alice), 600);
        vm.prank(reserver);
        b.releaseReservation(ID);
        assertEq(b.reservedOf(alice), 0);
        assertEq(b.slashableOf(alice), 1_000, "the stake is free again");
        (, , uint8 status) = b.reservationOf(ID);
        assertEq(status, 3, "released");

        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ReservationClosed.selector, ID, uint8(3)));
        vm.prank(reserver);
        b.releaseReservation(ID);
        (address[] memory p, uint256[] memory a) = _one(payee, 400);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ReservationClosed.selector, ID, uint8(3)));
        vm.prank(reserver);
        b.discharge(ID, p, a);
        assertEq(b.bondOf(alice), 1_000, "a released reservation pays nothing");
    }

    /// @notice A discharge pays exactly the reserved amount, to non-zero payees. Mutants S4.bond.discharge_sum and
    /// S4.bond.discharge_zero_payee.
    function test_a_discharge_pays_exactly_the_reservation_to_named_payees() public {
        _armed();
        vm.prank(reserver);
        b.reserve(ID, alice, 500);

        (address[] memory p, uint256[] memory a) = _one(payee, 600);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BadAmounts.selector, uint256(600), uint256(500)));
        vm.prank(reserver);
        b.discharge(ID, p, a);
        a[0] = 400;
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BadAmounts.selector, uint256(400), uint256(500)));
        vm.prank(reserver);
        b.discharge(ID, p, a);

        address[] memory p2 = new address[](2);
        uint256[] memory a2 = new uint256[](2);
        p2[0] = payee;
        a2[0] = 200;
        p2[1] = address(0);
        a2[1] = 300;
        vm.expectRevert(AttesterBond.ZeroAddress.selector);
        vm.prank(reserver);
        b.discharge(ID, p2, a2);
        assertEq(token.balanceOf(payee), 0, "no refused discharge paid anything");

        p2[1] = address(0xBEEF);
        vm.prank(reserver);
        b.discharge(ID, p2, a2);
        assertEq(token.balanceOf(payee), 200);
        assertEq(token.balanceOf(address(0xBEEF)), 300);
        assertEq(b.bondOf(alice), 500, "the bond lost exactly the reservation");
        assertEq(b.reservedOf(alice), 0);
    }

    /// @notice A withdrawal that empties the pending amount also clears the unbond timer, so `readyAt` never reports a
    /// stale time. Mutant S4.bond.withdraw_ready.
    function test_a_full_withdrawal_clears_the_unbond_timer() public {
        _armed();
        vm.prank(alice);
        b.requestUnbond(700);
        uint64 ready = b.readyAt(alice);
        assertEq(ready, uint64(block.timestamp) + 7 days);
        vm.warp(ready);
        vm.prank(alice);
        assertEq(b.withdraw(), 700);
        assertEq(b.pendingOf(alice), 0);
        assertEq(b.readyAt(alice), 0, "no timer is left behind");
    }
}

/// @dev The bond's withdraw cap in its reachable region: a live reservation stays reserved while the pending amount is
/// paid out, and the remaining bond is fully reserved (not slashable, not withdrawable).
contract GapsBondTest is Base {
    AttesterBond internal b;
    address internal alice = address(0xA11CE);
    address internal reserver = address(0x7E5E);
    bytes32 internal constant ID = keccak256("gaps receipt");

    function setUp() public {
        vm.warp(1_800_000_000);
        token = new TestToken();
        b = new AttesterBond(IToken(address(token)), 7 days, 0);
        b.setReserver(reserver);
        b.freezeSlashers();
        token.mint(alice, 1_000);
        vm.startPrank(alice);
        token.approve(address(b), type(uint256).max);
        b.deposit(1_000);
        vm.stopPrank();
    }

    function test_withdraw_with_a_live_reservation_pays_pending_and_keeps_the_reservation() public {
        vm.prank(reserver);
        b.reserve(ID, alice, 400);
        vm.prank(alice);
        b.requestUnbond(600);
        vm.warp(block.timestamp + 7 days);
        vm.prank(alice);
        uint256 got = b.withdraw();
        assertEq(got, 600, "the pending amount is paid");
        assertEq(b.bondOf(alice), 400, "the reservation stays");
        assertEq(b.reservedOf(alice), 400, "and stays reserved");
        assertEq(b.pendingOf(alice), 0);
        assertEq(b.slashableOf(alice), 0, "a fully reserved bond is not slashable");
        vm.prank(alice);
        vm.expectRevert(AttesterBond.NoPending.selector);
        b.withdraw();
    }
}
