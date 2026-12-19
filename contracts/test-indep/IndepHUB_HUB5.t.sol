// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

// IS-HUB slice HUB-5: the stake rules, HUB-X1 to HUB-X9 (RULES-HUB.txt lines 135-184), written blind from the rules.
// Refusals follow the v22 erratum preamble: where a rule names no error, any revert conforms (`vm.expectRevert()` with no
// data), and no test expects an event that no rule names.
import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Base} from "../test/Base.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";
import {IReceiptDisputes} from "../src/IReceiptDisputes.sol";

/// @title HUB-X: the attester bond's stake rules, blind test suite.
/// @notice `_deployAll` freezes the fixture's own bond with the registry and the hub as slashers; every test below builds
/// its own bond so the deployer (this test contract) names the slashers and the one reserver, sets `liveFreeFloor` and
/// chooses the freeze point, as RULES 140-141 and 166-168 describe.
contract IndepHUB_HUB5 is Base {
    address internal slasherA = address(0x5A1);
    address internal slasherB = address(0x5A2);
    address internal reserver = address(0x4E5E);
    address internal alice = address(0xA1);
    address internal bob = address(0xB1);
    address internal carol = address(0xC1);

    function setUp() public {
        _deployAll(true, true, 100);
    }
    // A bond of this test: `res` is the one reserver (0 = none); `slasherA` (and `slasherB`) are named before the freeze,
    // which `deposit` needs (RULES 140-141).
    function _bond(uint64 period, uint256 floor_, address res, bool twoSlashers) internal returns (AttesterBond b) {
        b = new AttesterBond(IToken(address(token)), period, floor_);
        if (res != address(0)) b.setReserver(res);
        b.addSlasher(slasherA);
        if (twoSlashers) b.addSlasher(slasherB);
        b.freezeSlashers();
    }
    // `deposit` pulls with `transferFrom(msg.sender, bond, amount)`: approve first, and each `vm.prank` covers one call.
    function _stake(AttesterBond b, address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.startPrank(who);
        token.approve(address(b), type(uint256).max);
        b.deposit(amount);
        vm.stopPrank();
    }
    function _slash(AttesterBond b, address who, uint256 amount, address to) internal returns (uint256) {
        vm.prank(slasherA);
        return b.slash(who, amount, to);
    }
    function _reserve(AttesterBond b, bytes32 id, address who, uint256 amount) internal {
        vm.prank(reserver);
        b.reserve(id, who, amount);
    }

    // RULES 137-139: slashableOf(who) = bondOf - pendingOf - reservedOf, and a slasher may take at most that. Neither a
    // hold (HUB-X6) nor a lock (HUB-X7) widens it, and a reservation (HUB-X8) is never within its reach.
    function test_HUB_X1_slashableOfIsFreePart() public {
        AttesterBond b = _bond(7 days, 0, reserver, false);
        _stake(b, alice, 1000);
        assertEq(b.slashableOf(alice), 1000, "free before any pending or reservation");
        vm.prank(alice);
        b.requestUnbond(300);
        assertEq(b.slashableOf(alice), 700, "RULES 137: pending is not free");
        _reserve(b, keccak256("reservation A"), alice, 200);
        assertEq(b.slashableOf(alice), 500, "RULES 137: reserved is not free");
        vm.prank(slasherA);
        b.hold(alice);
        vm.prank(slasherA);
        b.lockUntil(alice, uint64(block.timestamp + 1 days));
        assertEq(b.slashableOf(alice), 500, "RULES 138: neither a hold nor a lock widens it");
        assertEq(_slash(b, alice, 1000, carol), 500, "RULES 137: at most the free part");
        assertEq(b.reservedOf(alice), 200, "RULES 138: a reservation is never within its reach");
        assertEq(b.bondOf(alice), b.pendingOf(alice) + b.reservedOf(alice), "RULES 139: invariant preserved");
    }

    // RULES 140-141: `deposit` reverts until the slasher set is frozen; the rule names no error, so any revert conforms.
    function test_HUB_X2_depositRefusedUntilFrozen() public {
        AttesterBond b = new AttesterBond(IToken(address(token)), 7 days, 0);
        b.addSlasher(slasherA);
        token.mint(alice, 1000);
        vm.startPrank(alice);
        token.approve(address(b), type(uint256).max);
        vm.expectRevert();
        b.deposit(1000);
        vm.stopPrank();
        assertEq(b.bondOf(alice), 0, "no stake taken before the freeze");
        assertEq(token.balanceOf(alice), 1000, "and nothing pulled");
        b.freezeSlashers();
        vm.prank(alice);
        b.deposit(1000);
        assertEq(b.bondOf(alice), 1000, "deposit works once the set is frozen");
        assertEq(token.balanceOf(address(b)), 1000);
    }

    // RULES 140-141: only an address named by the deployer before the freeze may slash; after freezing no slasher can be
    // added or removed and the set cannot be frozen again.
    function test_HUB_X2_onlyNamedSlasherAndFrozenSet() public {
        AttesterBond b = _bond(7 days, 0, address(0), false);
        _stake(b, alice, 1000);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotSlasher.selector, bob));
        b.slash(alice, 100, carol);
        assertEq(b.bondOf(alice), 1000, "an unnamed address moves nothing");
        // RULES 141 names no error for these two refusals, so any revert conforms.
        vm.expectRevert();
        b.addSlasher(bob);
        vm.expectRevert();
        b.freezeSlashers();
        assertFalse(b.isSlasher(bob));
        assertTrue(b.slashersFrozen());
        assertEq(_slash(b, alice, 400, carol), 400, "a named slasher does slash");
        assertEq(b.bondOf(alice), 600);
    }

    // RULES 142-145: slash pays the beneficiary and returns the amount actually taken (at most the amount asked for), and
    // applies no test that the beneficiary is the signer.
    // AMBIGUOUS: X1 caps what a slasher may take at the free part while X3 says slash refuses only a zero-address
    // beneficiary, so an ask above the free part is read as taking the free part and returning it, not as a revert.
    function test_HUB_X3_slashPaysBeneficiaryAndReturnsTaken() public {
        AttesterBond b = _bond(7 days, 0, address(0), false);
        _stake(b, alice, 1000);
        assertEq(_slash(b, alice, 400, carol), 400, "returns what it took");
        assertEq(token.balanceOf(carol), 400, "RULES 144: pays exactly the beneficiary it is given");
        assertEq(_slash(b, alice, 100, alice), 100, "RULES 143: no beneficiary-is-signer test");
        assertEq(token.balanceOf(alice), 100, "the signer itself is paid");
        assertEq(_slash(b, alice, type(uint256).max, carol), 500, "RULES 143: at most the amount asked for");
        assertEq(token.balanceOf(carol), 900);
        assertEq(b.bondOf(alice), 0);
    }

    // RULES 143-145: refuses only a zero-address beneficiary (ZeroAddress); transfers nothing when the free part is zero.
    function test_HUB_X3_zeroBeneficiaryAndZeroFree() public {
        AttesterBond b = _bond(7 days, 0, address(0), false);
        _stake(b, alice, 1000);
        vm.prank(slasherA);
        vm.expectRevert(AttesterBond.ZeroAddress.selector);
        b.slash(alice, 400, address(0));
        assertEq(b.bondOf(alice), 1000, "the refusal changed no bond");
        assertEq(token.balanceOf(address(b)), 1000, "and no token");
        vm.prank(alice);
        b.requestUnbond(1000); // the whole bond is pending, so the free part is zero
        assertEq(b.slashableOf(alice), 0);
        assertEq(_slash(b, alice, 500, carol), 0, "RULES 145: nothing taken");
        assertEq(b.bondOf(alice), 1000);
    }

    // RULES 152-156: requestUnbond needs amount > 0 (no error named), no pending request (PendingExists),
    // amount <= slashableOf (ExceedsSlashable) and the free floor left free (HUB-X9); it sets
    // readyAt = now + unbondingPeriod; cancelUnbond clears both.
    function test_HUB_X4_requestUnbondChecksAndCancel() public {
        AttesterBond b = _bond(7 days, 0, address(0), false);
        _stake(b, alice, 1000);
        uint64 until = uint64(block.timestamp + 7 days);
        vm.prank(alice);
        vm.expectRevert(); // RULES 153 names no error for amount > 0
        b.requestUnbond(0);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ExceedsSlashable.selector, 1001, 1000));
        b.requestUnbond(1001);
        vm.prank(alice);
        b.requestUnbond(400);
        assertEq(b.pendingOf(alice), 400);
        assertEq(b.readyAt(alice), until, "RULES 154: readyAt = now + unbondingPeriod");
        vm.prank(alice);
        vm.expectPartialRevert(AttesterBond.PendingExists.selector); // AMBIGUOUS: RULES 153 does not say which amount it carries; IS10 fix (lead) F3-11: precedent A
        b.requestUnbond(1);
        vm.prank(alice);
        b.cancelUnbond();
        assertEq(b.pendingOf(alice), 0, "RULES 154: cancelUnbond clears both");
        assertEq(b.readyAt(alice), 0);
        assertEq(b.bondOf(alice), 1000, "the bond is untouched");
        vm.prank(alice);
        b.requestUnbond(1000);
        assertEq(b.pendingOf(alice), 1000, "the cancel really cleared the pending request");
    }

    // RULES 155-156: withdraw refuses NoPending, then OnHold, then StillLocked, then NotReady, and pays the pending
    // amount. With a hold, a lock and a future readyAt all present, the hold's error must be the one that comes out.
    function test_HUB_X4_withdrawRefusalOrder() public {
        AttesterBond b = _bond(7 days, 0, address(0), false);
        _stake(b, alice, 1000);
        vm.prank(alice);
        vm.expectRevert(AttesterBond.NoPending.selector);
        b.withdraw();
        vm.prank(alice);
        b.requestUnbond(500);
        uint64 readyAt = b.readyAt(alice);
        vm.prank(slasherA);
        b.hold(alice);
        vm.prank(slasherA);
        b.lockUntil(alice, readyAt - 2);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.OnHold.selector, alice, 1));
        b.withdraw();
        vm.prank(slasherA);
        b.release(alice);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.StillLocked.selector, alice, readyAt - 2));
        b.withdraw();
        vm.warp(uint256(readyAt - 2)); // the lock ends by itself, the unbond has not
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotReady.selector, readyAt));
        b.withdraw();
        vm.warp(uint256(readyAt));
        vm.prank(alice);
        uint256 got = b.withdraw();
        assertEq(got, 500, "RULES 155: pays the pending amount");
        assertEq(b.pendingOf(alice), 0, "RULES 157: clearing what it paid");
    }

    // RULES 155-157: withdraw pays at most `bondOf - reservedOf` of the pending amount and clears what it paid, so a live
    // reservation never becomes withdrawable.
    // AMBIGUOUS: `BelowReserved(pending, 0)` cannot be reached while X1's `bondOf >= pendingOf + reservedOf` holds with
    // pending > 0 (NoPending fires first), so only the reachable part is asserted: the payout leaves the reserve covered.
    function test_HUB_X4_withdrawCappedByReserved() public {
        AttesterBond b = _bond(7 days, 0, reserver, false);
        _stake(b, alice, 1000);
        bytes32 idA = keccak256("reservation A");
        _reserve(b, idA, alice, 400);
        vm.prank(alice);
        b.requestUnbond(600);
        vm.warp(uint256(b.readyAt(alice))); // IS10 fix (lead) F3-12 (kind 1): RULES 155 withdraws only from readyAt (IS9: NotReady)
        vm.prank(alice);
        uint256 got = b.withdraw();
        assertEq(got, 600, "RULES 155: at most bondOf - reservedOf");
        assertEq(b.pendingOf(alice), 0, "clear what it paid");
        assertEq(b.bondOf(alice), 400);
        assertEq(b.reservedOf(alice), 400, "the reservation is untouched");
        assertEq(token.balanceOf(alice), 600);
    }

    // RULES 146-151: the hub's constructor refuses equivocationBurnBps == 0 or above 10,000 (BadBurn); 10,000 is allowed.
    // The burn split on the hub's equivocation path needs two bundle-authenticated receipts and belongs to the HUB-E
    // slice; HUB-X5's bond-side statement is X3's "no beneficiary-is-signer test", tested above.
    function test_HUB_X5_constructorRefusesBadBurn() public {
        // An unfrozen bond, exactly the state `_deployAll` builds the fixture's hub in, so no freeze condition interferes.
        AttesterBond b2 = new AttesterBond(IToken(address(token)), 7 days, 0);
        vm.expectPartialRevert(InferenceHub.BadBurn.selector); // IS10 fix (lead) F3-13: precedent A
        new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, b2, IReceiptDisputes(address(0)), 0);
        vm.expectPartialRevert(InferenceHub.BadBurn.selector); // IS10 fix (lead) F3-14: precedent A
        new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, b2, IReceiptDisputes(address(0)), 10_001);
        InferenceHub h = new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, b2, IReceiptDisputes(address(0)), 10_000);
        assertEq(h.equivocationBurnBps(), 10_000, "RULES 150: above 10,000 is the refusal; 10,000 itself is allowed");
    }

    // RULES 158-161: holdsOf counts a hold and holdsBy records it per slasher; a slasher releases only a hold it placed
    // (NotHeld); while holdsOf > 0 withdraw refuses OnHold; slashableOf is unchanged; a hold on an address with no bond is
    // allowed and does nothing until it deposits.
    function test_HUB_X6_holdsCountAndBlockOnlyWithdraw() public {
        AttesterBond b = _bond(7 days, 0, address(0), true);
        vm.prank(slasherA);
        b.hold(carol); // RULES 160: no bond yet, allowed
        assertEq(b.holdsOf(carol), 1);
        _stake(b, carol, 1000);
        assertEq(b.slashableOf(carol), 1000, "RULES 160: a hold changes nothing in slashableOf");
        assertEq(_slash(b, carol, 1000, bob), 1000, "RULES 158: a hold blocks withdraw, not a slash");
        _stake(b, alice, 1000);
        vm.prank(alice);
        b.requestUnbond(500);
        vm.prank(slasherA);
        b.hold(alice);
        vm.prank(slasherB);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotHeld.selector, alice));
        b.release(alice); // RULES 159: slasherB placed no hold
        assertEq(b.holdsBy(slasherA, alice), 1, "slasherA's hold survived");
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.OnHold.selector, alice, 1));
        b.withdraw();
        vm.prank(slasherA);
        b.release(alice);
        vm.warp(uint256(b.readyAt(alice)));
        vm.prank(alice);
        uint256 got = b.withdraw();
        assertEq(got, 500, "withdraw works once the last hold is gone");
    }

    // RULES 162-165: lockedUntil(who) becomes `until` only if that is later (LockExtended); an earlier time changes
    // nothing and emits nothing; the lock ends by itself; slashableOf is unchanged; withdraw refuses StillLocked until.
    function test_HUB_X7_lockOnlyExtendsAndBlocksWithdraw() public {
        AttesterBond b = _bond(7 days, 0, address(0), false);
        uint64 t1 = uint64(block.timestamp + 2 days);
        vm.expectEmit(true, true, false, true, address(b));
        emit AttesterBond.LockExtended(carol, slasherA, t1);
        vm.prank(slasherA);
        b.lockUntil(carol, t1); // RULES 162: for any who, even one with no bond
        assertEq(b.lockedUntil(carol), t1);
        vm.recordLogs();
        vm.prank(slasherA);
        b.lockUntil(carol, t1 - 1);
        assertEq(vm.getRecordedLogs().length, 0, "RULES 163: an earlier time emits nothing");
        assertEq(b.lockedUntil(carol), t1, "and changes nothing");
        _stake(b, alice, 1000);
        vm.prank(alice);
        b.requestUnbond(500);
        uint64 readyAt = b.readyAt(alice);
        vm.prank(slasherA);
        b.lockUntil(alice, readyAt);
        assertEq(b.slashableOf(alice), 500, "RULES 164: a lock does not widen the free part");
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.StillLocked.selector, alice, readyAt));
        b.withdraw();
        vm.warp(uint256(readyAt));
        vm.prank(alice);
        uint256 got = b.withdraw();
        assertEq(got, 500, "RULES 163: the lock ends by itself");
    }

    // RULES 166-168: setReserver is deployer-only, before the freeze, once (ReserverAlreadySet); naming the reserver adds
    // nothing to the slasher set, so slash, hold, release and lockUntil refuse it (NotSlasher).
    function test_HUB_X8_setReserverDeployerOnlyOnce() public {
        AttesterBond b = new AttesterBond(IToken(address(token)), 7 days, 0);
        b.addSlasher(slasherA);
        vm.prank(bob);
        vm.expectRevert(); // RULES 167: deployer-only, no error named
        b.setReserver(bob);
        b.setReserver(reserver);
        assertEq(b.reserver(), reserver);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ReserverAlreadySet.selector, reserver));
        b.setReserver(bob);
        b.freezeSlashers();
        assertFalse(b.isSlasher(reserver), "RULES 167: the reserver is not a slasher");
        vm.prank(reserver);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotSlasher.selector, reserver));
        b.slash(alice, 1, bob);
        AttesterBond c = new AttesterBond(IToken(address(token)), 7 days, 0);
        c.freezeSlashers();
        vm.expectRevert(); // RULES 167: "before the freeze", no error named
        c.setReserver(reserver);
        assertEq(c.reserver(), address(0));
    }

    // RULES 169-173: only the reserver may reserve (NotReserver) and the checks run in the stated order: nonzero who
    // (ZeroAddress), nonzero amount (ZeroAmount), no live reservation on the id (ReservationClosed), amount <= free
    // (BelowReserved); then the floor (HUB-X9). It records {who, amount, LIVE}, adds to reservedOf and emits Reserved.
    function test_HUB_X8_reserveChecksInOrder() public {
        AttesterBond b = _bond(7 days, 0, reserver, false);
        _stake(b, alice, 1000);
        bytes32 idA = keccak256("reservation A");
        bytes32 idB = keccak256("reservation B");
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotReserver.selector, bob));
        b.reserve(idA, alice, 100);
        vm.prank(reserver);
        vm.expectRevert(AttesterBond.ZeroAddress.selector);
        b.reserve(idA, address(0), 100);
        vm.prank(reserver);
        vm.expectRevert(AttesterBond.ZeroAmount.selector);
        b.reserve(idA, alice, 0);
        vm.expectEmit(true, true, false, true, address(b));
        emit AttesterBond.Reserved(idA, alice, 400);
        _reserve(b, idA, alice, 400);
        (address who, uint256 held, uint8 status) = b.reservationOf(idA);
        assertEq(who, alice, "RULES 172: records {who, amount, LIVE}");
        assertEq(held, 400);
        assertEq(status, 1);
        assertEq(b.reservedOf(alice), 400);
        vm.prank(reserver);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ReservationClosed.selector, idA, 1));
        b.reserve(idA, alice, 5000); // RULES 170: the closed check precedes the free cap
        vm.prank(reserver);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowReserved.selector, 601, 600));
        b.reserve(idB, alice, 601);
    }

    // RULES 173-177: discharge needs a live reservation, equal lengths and a sum equal to the reserved amount
    // (BadAmounts) and a nonzero payee (ZeroAddress); it marks DISCHARGED, subtracts from reservedOf and bondOf and pays.
    // releaseReservation marks RELEASED and subtracts from reservedOf only; both are terminal and exactly once, and the
    // rule names no error for the second call.
    function test_HUB_X8_dischargeAndReleaseTerminal() public {
        AttesterBond b = _bond(7 days, 0, reserver, false);
        _stake(b, alice, 1000);
        bytes32 idA = keccak256("reservation A");
        bytes32 idB = keccak256("reservation B");
        _reserve(b, idA, alice, 400);
        address[] memory one = new address[](1);
        uint256[] memory amount = new uint256[](1);
        one[0] = bob;
        amount[0] = 100;
        vm.prank(reserver);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BadAmounts.selector, 100, 400));
        b.discharge(idA, one, amount); // a nonzero payee and a wrong sum: only the sum clause is broken
        one[0] = address(0);
        amount[0] = 400;
        vm.prank(reserver);
        vm.expectRevert(AttesterBond.ZeroAddress.selector);
        b.discharge(idA, one, amount); // the sum is right; the payee is zero
        one[0] = bob;
        vm.prank(reserver);
        b.discharge(idA, one, amount);
        assertEq(token.balanceOf(bob), 400, "RULES 175: pays each nonzero amount");
        assertEq(b.bondOf(alice), 600);
        (,, uint8 st) = b.reservationOf(idA);
        assertEq(st, 2, "RULES 177: status 2 discharged");
        vm.prank(reserver);
        vm.expectRevert();
        b.discharge(idA, one, amount);
        _reserve(b, idB, alice, 300);
        vm.prank(reserver);
        b.releaseReservation(idB);
        assertEq(b.reservedOf(alice), 0);
        assertEq(b.bondOf(alice), 600, "RULES 176: a release subtracts from reservedOf only");
        (,, uint8 st2) = b.reservationOf(idB);
        assertEq(st2, 3, "RULES 177: status 3 released");
        vm.prank(reserver);
        vm.expectRevert();
        b.releaseReservation(idB);
    }

    // RULES 179-181: no bondOf exceeds MAX_AMOUNT = (2^256 - 1) / 10,000, and deposit refuses
    // amount > MAX_AMOUNT - bondOf(caller) (BondCap(who, bond, amount)) before it pulls.
    function test_HUB_X9_depositCapBoundary() public {
        AttesterBond b = _bond(7 days, 0, address(0), false);
        uint256 max = type(uint256).max / 10_000;
        token.mint(alice, max + 1);
        vm.startPrank(alice);
        token.approve(address(b), type(uint256).max);
        b.deposit(max);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BondCap.selector, alice, max, 1));
        b.deposit(1);
        vm.stopPrank();
        assertEq(b.bondOf(alice), max, "RULES 179: the cap itself is allowed, one more is not");
        assertEq(token.balanceOf(alice), 1, "RULES 180: refused before it pulls");
    }

    // RULES 181-184: liveFreeFloor is immutable; requiredFreeFloor(who) is it while reservedOf(who) > 0, else 0; reserve
    // requires free - amount >= liveFreeFloor and requestUnbond requires slashableOf - amount >= requiredFreeFloor(caller),
    // each refusing BelowFreeFloor(who, left, floor); no other entry point reads the floor.
    function test_HUB_X9_floorBoundsReserveAndUnbondOnly() public {
        AttesterBond b = _bond(7 days, 500, reserver, false);
        _stake(b, alice, 1000);
        bytes32 idA = keccak256("reservation A");
        assertEq(b.requiredFreeFloor(alice), 0, "RULES 181: no reservation, no floor");
        vm.prank(reserver);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, alice, 400, 500));
        b.reserve(idA, alice, 600);
        _reserve(b, idA, alice, 400);
        assertEq(b.requiredFreeFloor(alice), 500, "RULES 181: reservedOf(alice) > 0");
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, alice, 499, 500));
        b.requestUnbond(101);
        vm.prank(alice);
        b.requestUnbond(100);
        assertEq(b.pendingOf(alice), 100, "RULES 182: leaving exactly the floor is allowed");
        assertEq(_slash(b, alice, type(uint256).max, bob), 500, "RULES 183: slash reads no floor");
        assertEq(b.reservedOf(alice), 400, "HUB-X1: the reservation stayed out of reach");
        vm.warp(uint256(b.readyAt(alice)));
        vm.prank(alice);
        uint256 got = b.withdraw();
        assertEq(got, 100, "RULES 184: withdraw behaves as without a floor");
    }
}
