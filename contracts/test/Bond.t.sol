// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Base, TestToken} from "./Base.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";

/// @dev A token that keeps a cut: it moves less than it is asked to.
contract FeeToken is TestToken {
    function transferFrom(address f, address to, uint256 a) external override returns (bool) {
        uint256 keep = a / 100;
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a - keep;
        return true;
    }
}

/// @dev The stake contract on its own: the two-phase slasher set, the cooldown, and what a slasher can and cannot take.
contract BondTest is Base {
    AttesterBond internal b;
    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal slasher = address(0x51A5);
    address internal payee = address(0x9A1E);

    function setUp() public {
        vm.warp(1_800_000_000);
        token = new TestToken();
        b = new AttesterBond(IToken(address(token)), 7 days, 0);
    }

    function _fund(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.prank(who);
        token.approve(address(b), type(uint256).max);
    }

    function _deposit(address who, uint256 amount) internal {
        _fund(who, amount);
        vm.prank(who);
        b.deposit(amount);
    }

    // ---- the slasher set -------------------------------------------------------------------------------------------

    function test_deposit_is_refused_until_the_slasher_set_is_frozen() public {
        _fund(alice, 100);
        vm.prank(alice);
        vm.expectRevert(AttesterBond.SlashersNotFrozen.selector);
        b.deposit(100);
        assertEq(b.bondOf(alice), 0);
    }

    function test_only_the_deployer_names_slashers_and_freezes_once() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotDeployer.selector, alice));
        b.addSlasher(slasher);

        b.addSlasher(slasher);
        assertTrue(b.isSlasher(slasher));
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.AlreadySlasher.selector, slasher));
        b.addSlasher(slasher);
        vm.expectRevert(AttesterBond.ZeroAddress.selector);
        b.addSlasher(address(0));

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotDeployer.selector, alice));
        b.freezeSlashers();
        b.freezeSlashers();
        assertTrue(b.slashersFrozen());
        vm.expectRevert(AttesterBond.SlashersFrozen.selector);
        b.addSlasher(bob);
        vm.expectRevert(AttesterBond.SlashersFrozen.selector);
        b.freezeSlashers();
        // freezing is not a lock on money: deposits work afterwards
        _deposit(alice, 100);
        assertEq(b.bondOf(alice), 100);
    }

    function test_deposit_refuses_a_token_that_moves_a_different_amount() public {
        FeeToken fee = new FeeToken();
        AttesterBond bf = new AttesterBond(IToken(address(fee)), 7 days, 0);
        bf.freezeSlashers();
        fee.mint(alice, 1_000);
        vm.prank(alice);
        fee.approve(address(bf), type(uint256).max);
        vm.prank(alice);
        vm.expectRevert(AttesterBond.TokenMisbehaved.selector);
        bf.deposit(1_000);
        assertEq(bf.bondOf(alice), 0);
    }

    function test_a_zero_cooldown_is_refused_at_deployment() public {
        vm.expectRevert(AttesterBond.BadCooldown.selector);
        new AttesterBond(IToken(address(token)), 0, 0);
    }

    function test_deposit_refuses_zero() public {
        b.freezeSlashers();
        _fund(alice, 100);
        vm.prank(alice);
        vm.expectRevert(AttesterBond.ZeroAmount.selector);
        b.deposit(0);
        vm.prank(alice);
        b.deposit(100);
        assertEq(b.bondOf(alice), 100);
        assertEq(token.balanceOf(address(b)), 100);
    }

    // ---- the cooldown ----------------------------------------------------------------------------------------------

    function test_unbond_moves_money_out_of_reach_and_pays_after_the_cooldown() public {
        b.addSlasher(slasher);
        b.freezeSlashers();
        _deposit(alice, 100);

        vm.prank(alice);
        b.requestUnbond(40);
        assertEq(b.pendingOf(alice), 40);
        assertEq(b.slashableOf(alice), 60);
        assertEq(b.readyAt(alice), uint64(block.timestamp) + 7 days);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.PendingExists.selector, uint256(40)));
        b.requestUnbond(1);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotReady.selector, uint64(block.timestamp) + 7 days));
        b.withdraw();

        vm.warp(block.timestamp + 7 days);
        vm.prank(alice);
        uint256 got = b.withdraw();
        assertEq(got, 40);
        assertEq(b.bondOf(alice), 60);
        assertEq(b.pendingOf(alice), 0);
        assertEq(token.balanceOf(alice), 40);
        assertEq(token.balanceOf(address(b)), 60);
    }

    function test_unbond_cannot_exceed_the_slashable_part() public {
        b.freezeSlashers();
        _deposit(alice, 100);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ExceedsSlashable.selector, uint256(101), uint256(100)));
        b.requestUnbond(101);
        // and what is pending is out of reach of a second request
        vm.prank(alice);
        b.requestUnbond(100);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.PendingExists.selector, uint256(100)));
        b.requestUnbond(1);
        // cancel restores the slashable part, so 1 is fine again
        vm.prank(alice);
        b.cancelUnbond();
        vm.prank(alice);
        b.requestUnbond(1);
        assertEq(b.slashableOf(alice), 99);
        // with no bond at all the same request is refused against an empty slashable part
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ExceedsSlashable.selector, uint256(1), uint256(0)));
        b.requestUnbond(1);
    }

    function test_cancel_puts_the_pending_amount_back_under_the_slasher() public {
        b.addSlasher(slasher);
        b.freezeSlashers();
        _deposit(alice, 100);
        vm.prank(alice);
        b.requestUnbond(100);
        assertEq(b.slashableOf(alice), 0);
        vm.prank(alice);
        b.cancelUnbond();
        assertEq(b.pendingOf(alice), 0);
        assertEq(b.slashableOf(alice), 100);
        vm.prank(alice);
        vm.expectRevert(AttesterBond.NoPending.selector);
        b.cancelUnbond();
    }

    // ---- slashing --------------------------------------------------------------------------------------------------

    function test_only_a_slasher_can_slash() public {
        b.addSlasher(slasher);
        b.freezeSlashers();
        _deposit(alice, 100);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotSlasher.selector, alice));
        b.slash(alice, 100, payee);
    }

    function test_slash_takes_at_most_the_slashable_part_and_pays_the_beneficiary() public {
        b.addSlasher(slasher);
        b.freezeSlashers();
        _deposit(alice, 100);
        vm.prank(alice);
        b.requestUnbond(30);

        vm.prank(slasher);
        uint256 taken = b.slash(alice, type(uint256).max, payee);
        assertEq(taken, 70); // the 30 pending is out of reach
        assertEq(b.bondOf(alice), 30);
        assertEq(b.pendingOf(alice), 30);
        assertEq(token.balanceOf(payee), 70);

        // everything else is pending: a second slash takes nothing and does not revert
        vm.prank(slasher);
        assertEq(b.slash(alice, type(uint256).max, payee), 0);

        // and the pending money can still be withdrawn in full
        vm.warp(block.timestamp + 7 days);
        vm.prank(alice);
        assertEq(b.withdraw(), 30);
        assertEq(b.bondOf(alice), 0);
        assertEq(token.balanceOf(payee), 70);
    }

    function test_slash_of_an_unbonded_address_takes_nothing() public {
        b.addSlasher(slasher);
        b.freezeSlashers();
        vm.prank(slasher);
        assertEq(b.slash(bob, 1_000, payee), 0);
        assertEq(token.balanceOf(payee), 0);
    }

    function test_slash_needs_a_beneficiary() public {
        b.addSlasher(slasher);
        b.freezeSlashers();
        _deposit(alice, 100);
        vm.prank(slasher);
        vm.expectRevert(AttesterBond.ZeroAddress.selector);
        b.slash(alice, 10, address(0));
    }

    function testFuzz_bond_always_covers_pending_and_the_balance(uint96 a, uint96 w, uint64 dt) public {
        b.addSlasher(slasher);
        b.freezeSlashers();
        uint256 dep = uint256(a) % 1_000_000;
        uint256 unb = dep == 0 ? 0 : uint256(w) % (dep + 1);
        vm.assume(dep != 0);
        _deposit(alice, dep);
        if (unb != 0) {
            vm.prank(alice);
            b.requestUnbond(unb);
        }
        assertGe(b.bondOf(alice), b.pendingOf(alice));
        assertEq(b.bondOf(alice), b.slashableOf(alice) + b.pendingOf(alice));
        assertEq(token.balanceOf(address(b)), b.bondOf(alice));
        if (unb != 0) {
            vm.warp(block.timestamp + 7 days + uint256(dt) % (1 days));
            vm.prank(alice);
            b.withdraw();
            assertEq(b.pendingOf(alice), 0);
            assertEq(token.balanceOf(address(b)), b.bondOf(alice));
        }
    }
}
