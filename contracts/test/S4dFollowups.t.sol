// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Base, TestToken} from "./Base.sol";
import {T3Fixture, FlakyToken, _offWatch} from "./T3.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import {IReceiptDisputes} from "../src/IReceiptDisputes.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";

/// @title S4dFollowups: the v20.1 (r18) money rules' follow-ups D9 to D13 (design addendum 5, PQ-0285).
/// @notice This file uses the v20.1 constructors, so it cannot compile against r17's sources. Each test is shown failing
/// first on the r17 behaviour by the old-behaviour mutant it names (addendum 5 §A5.7, §A5.8). The D10 tests live in
/// `Registry.t.sol`, next to the registry fixture they use.

/// @dev D9: the bond's discharge is paid into the dispute contract, which credits `I + R` and `K`. The fixture's token
/// can refuse transfers to one address or report transfers it does not make.
contract S4dDischargeTest is T3Fixture {
    function _newToken() internal override returns (TestToken) {
        return new FlakyToken();
    }

    function _flaky() internal view returns (FlakyToken) {
        return FlakyToken(address(token));
    }

    /// @dev Challenge `c` with the true trace and play the game to a decision for the challenger.
    function _decided(Ctx memory c) internal returns (bytes32 claimId) {
        claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        assertEq(t3.game().claimOf(claimId).winner, address(t3), "the game is decided for the challenger");
    }

    /// @notice v20.1 D9 (closes V20-O9): a requester the token refuses to pay cannot stop the fault from settling. The
    /// receipt becomes INVALID, `L` leaves the bond into the dispute contract and is credited; only the requester's own
    /// withdrawal fails. Mutant S4.d9.discharge_to_requester (r17: the bond pays the requester, so `settle` reverts).
    function test_d9_a_requester_refusing_payment_cannot_block_the_discharge() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _decided(c);
        _flaky().setRefuseTo(requester);
        t3.settle(claimId);
        assertEq(t3.statusOf(c.id), 3, "INVALID");
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), 0, "L = I + R + K, the whole stake, left the bond");
        assertEq(bond.reservedOf(attester), 0);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "the held charge and I + R are credited");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY, "K is credited to the burn address");
        assertEq(t3.claimable(challenger), 2 * B);
        vm.expectRevert(
            abi.encodeWithSelector(ReceiptDispute.TransferFailed.selector, requester, CHARGE + INDEMNITY + RECOVERY)
        );
        vm.prank(requester);
        t3.withdraw();
        vm.prank(challenger);
        t3.withdraw();
        t3.burn();
        assertEq(token.balanceOf(challenger), 100_000, "the challenger is paid");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), PENALTY, "K is burned");
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "the requester's credit waits for it");
        _flaky().setRefuseTo(address(0));
        vm.prank(requester);
        t3.withdraw();
        assertEq(token.balanceOf(requester), CHARGE + INDEMNITY + RECOVERY);
        assertEq(token.balanceOf(address(t3)), 0);
    }

    /// @notice v20.1 D9: an attester that is its own requester and refuses payment still loses `K`: the burn is a credit
    /// anyone can send, not a push behind the requester's leg. Mutant S4.d9.discharge_to_requester.
    function test_d9_an_attester_that_is_its_own_requester_still_loses_K() public {
        token.mint(attester, 100_000);
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(attester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 3));
        _commit(c, c.receipt.st[STEPS]);
        _settleT3(c);
        bytes32 claimId = _decided(c);
        _flaky().setRefuseTo(attester);
        t3.settle(claimId);
        assertEq(bond.bondOf(attester), 0, "L left the bond");
        assertEq(t3.claimable(attester), CHARGE + INDEMNITY + RECOVERY, "the requester's leg is a credit");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY, "K is credited to the burn address");
        t3.burn();
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), PENALTY, "K burns although the attester refuses every payment");
        vm.expectRevert(
            abi.encodeWithSelector(ReceiptDispute.TransferFailed.selector, attester, CHARGE + INDEMNITY + RECOVERY)
        );
        vm.prank(attester);
        t3.withdraw();
    }

    /// @notice v20.1 D9: a win's inflow is `L`, and settlement checks it arrived. A token that reports the bond's transfer
    /// without making it is refused, so no credit is ever written for money that is not there. Mutants
    /// S4.d9.win_inflow_measured (the inflow is whatever arrived) and S4.d9.win_inflow_zero.
    function test_d9_the_discharge_counts_its_arrival() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _decided(c);
        uint256 before = token.balanceOf(address(t3));
        _flaky().setSilent(true); // the bond's `transfer` reports success and moves nothing
        vm.expectRevert(ReceiptDispute.TokenMisbehaved.selector);
        t3.settle(claimId);
        _flaky().setSilent(false);
        t3.settle(claimId);
        assertEq(token.balanceOf(address(t3)), before + INDEMNITY + RECOVERY + PENALTY, "L arrived in full");
    }
}

/// @dev D12 through the hub: the PQ-0285 §5.2 fixture, with a free-stake floor `F = 4,000` while a reservation is live.
contract S4dFloorTest is T3Fixture {
    uint256 internal constant FLOOR = 4_000;
    uint256 internal constant LIAB = INDEMNITY + RECOVERY + PENALTY; // L = 5,000

    function _liveFreeFloor() internal pure override returns (uint256) {
        return FLOOR;
    }

    function _topUp(uint256 amount) internal {
        token.mint(attester, amount);
        vm.prank(attester);
        bond.deposit(amount);
    }

    /// @dev A requested, unsettled tier-3 receipt from the fixture's requester.
    function _fresh(uint32 badIndex) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = badIndex == 0 ? c.truth : _trace(_corrupt(c.truth.st, badIndex));
        _commit(c, c.receipt.st[STEPS]);
    }

    /// @dev Equivocation evidence on `c`: two reports for its request signed by roster[0] (the attester) and roster[1].
    function _equivocateOn(Ctx memory c) internal {
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, _proofs()), _twoSigners(0, 1));
        // a copy: `rb = c.r` would alias the same memory
        CifTypes.Receipt memory rb = abi.decode(abi.encode(c.r), (CifTypes.Receipt));
        rb.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 42"));
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _twoSigners(0, 1));
        hub.reportEquivocation(a, b);
    }

    /// @notice v20.1 D12 (narrows V20-O2), PQ-0285 §5.2 steps 1 to 5, exact amounts: the floor holds against a second
    /// reservation and an unbond, the equivocation slash takes the free stake the floor kept, and the tainted close
    /// still ends the receipt. Mutants S4.d12.reserve_no_floor, S4.d12.unbond_no_floor and S4.d12.unbond_floor_strict.
    function test_d12_floor_fixture() public {
        _topUp(5_000); // bond 10,000
        // 1. reserve L = 5,000: free 5,000
        Ctx memory c = _settled(STEPS, 0);
        assertEq(bond.reservedOf(attester), LIAB);
        assertEq(bond.slashableOf(attester), 5_000);
        assertEq(bond.requiredFreeFloor(attester), FLOOR, "a live reservation starts the floor");
        // 2. a second 5,000 reservation would leave 0 free
        Ctx memory c2 = _fresh(0);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, attester, 0, FLOOR));
        _settleT3(c2);
        // 3. unbond 1,001 would leave 3,999; unbond 1,000 leaves exactly F
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, attester, FLOOR - 1, FLOOR));
        vm.prank(attester);
        bond.requestUnbond(1_001);
        vm.prank(attester);
        bond.requestUnbond(1_000);
        assertEq(bond.pendingOf(attester), 1_000);
        assertEq(bond.slashableOf(attester), FLOOR);
        // 4. proven double-signing at the hub's 5,000 bps split: 2,000 burns and 2,000 is paid to the requester directly
        uint256 qBefore = token.balanceOf(requester);
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        _equivocateOn(c);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS) - burnBefore, 2_000, "the burned half");
        assertEq(token.balanceOf(requester) - qBefore, 2_000, "the requester's half, paid directly");
        assertEq(bond.bondOf(attester), 6_000, "pending 1,000 + reserved 5,000");
        assertEq(bond.reservedOf(attester), LIAB, "the reservation is out of the equivocation slash's reach");
        assertEq(bond.slashableOf(attester), 0, "the slash took the free stake the floor kept");
        // 5. despite the deficit, the tainted close at T* releases the 5,000 and credits the requester's 70
        vm.warp(t3.tStarOf(c.id));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), 4, "INDETERMINATE");
        assertEq(bond.reservedOf(attester), 0, "the reservation is released");
        assertEq(t3.claimable(requester), CHARGE, "the held charge goes back to the requester");
        assertEq(bond.pendingOf(attester), 1_000, "the pending withdrawal is untouched");
        assertEq(bond.slashableOf(attester), 5_000);
        assertEq(bond.requiredFreeFloor(attester), 0, "no live reservation, no floor");
    }

    /// @notice v20.1 D12, PQ-0285 §5.2 step 6: pending stake is not free stake. With bond 9,000 and 4,000 pending, the
    /// first reservation of L would leave 0 free. Mutant S4.d12.reserve_no_floor.
    function test_d12_floor_fixture_pending_stake_is_not_free() public {
        _topUp(4_000); // bond 9,000
        vm.prank(attester);
        bond.requestUnbond(4_000); // nothing is reserved yet, so no floor applies
        assertEq(bond.slashableOf(attester), 5_000);
        Ctx memory c = _fresh(0);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, attester, 0, FLOOR));
        _settleT3(c);
    }

    /// @notice v20.1 D12 at the bound: a reservation may leave exactly F free and not one unit less. Mutant
    /// S4.d12.reserve_floor_strict.
    function test_d12_a_reservation_may_leave_exactly_F_free_and_no_less() public {
        _topUp(FLOOR - 1); // bond 8,999: a reservation of L would leave 3,999
        Ctx memory c = _fresh(0);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, attester, FLOOR - 1, FLOOR));
        _settleT3(c);
        _topUp(1); // bond 9,000: it leaves exactly F
        _settleT3(c);
        assertEq(bond.reservedOf(attester), LIAB);
        assertEq(bond.slashableOf(attester), FLOOR);
    }
}

/// @dev D11 and D12 on the bond contract alone, with `F = 4,000`.
contract S4dBondTest is Base {
    AttesterBond internal b;
    address internal alice = address(0xA11CE);
    address internal reserver = address(0x7E5E);
    address internal slasher = address(0x51A5);
    address internal payee = address(0x9A1E);
    uint256 internal constant FLOOR = 4_000;
    bytes32 internal constant ID = keccak256("receipt");
    bytes32 internal constant ID2 = keccak256("receipt 2");

    function setUp() public {
        vm.warp(1_800_000_000);
        token = new TestToken();
        b = new AttesterBond(IToken(address(token)), 7 days, FLOOR);
        b.addSlasher(slasher);
        b.setReserver(reserver);
        b.freezeSlashers();
        token.mint(alice, 10_000);
        vm.startPrank(alice);
        token.approve(address(b), type(uint256).max);
        b.deposit(10_000);
        vm.stopPrank();
    }

    function _one(address to, uint256 amount) internal pure returns (address[] memory p, uint256[] memory a) {
        p = new address[](1);
        a = new uint256[](1);
        p[0] = to;
        a[0] = amount;
    }

    /// @notice v20.1 D11 (closes V20-O12): no bond exceeds `MAX_AMOUNT`, a bond of exactly `MAX_AMOUNT` is accepted, and
    /// a refused deposit moves no token. Mutants S4.d11.deposit_no_cap and S4.d11.deposit_cap_strict.
    function test_d11_a_deposit_above_the_cap_moves_no_token() public {
        AttesterBond c = new AttesterBond(IToken(address(token)), 7 days, 0);
        c.freezeSlashers();
        uint256 max = CifTypes.MAX_AMOUNT;
        token.mint(alice, max + 1);
        vm.startPrank(alice);
        token.approve(address(c), type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BondCap.selector, alice, 0, max + 1));
        c.deposit(max + 1);
        assertEq(token.balanceOf(alice), max + 1, "the refused deposit stayed with the depositor");
        assertEq(token.balanceOf(address(c)), 0, "and never reached the bond contract");
        assertEq(c.bondOf(alice), 0);
        c.deposit(max - 1);
        c.deposit(1);
        assertEq(c.bondOf(alice), max, "a bond of exactly MAX_AMOUNT is accepted");
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BondCap.selector, alice, max, 1));
        c.deposit(1);
        vm.stopPrank();
        assertEq(token.balanceOf(alice), 1, "the refused top-up stayed with the depositor");
        assertEq(token.balanceOf(address(c)), max);
    }

    /// @notice v20.1 D12: the floor applies only while a reservation is live, at `reserve` and at `requestUnbond` alike,
    /// and ends with the last live reservation. Mutants S4.d12.reserve_no_floor, S4.d12.unbond_no_floor and
    /// S4.d12.floor_without_reservation.
    function test_d12_the_floor_applies_only_while_a_reservation_is_live() public {
        assertEq(b.requiredFreeFloor(alice), 0);
        vm.prank(alice);
        b.requestUnbond(10_000); // nothing reserved: the whole free bond may leave
        vm.prank(alice);
        b.cancelUnbond();
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, alice, FLOOR - 1, FLOOR));
        vm.prank(reserver);
        b.reserve(ID, alice, 6_001);
        vm.prank(reserver);
        b.reserve(ID, alice, 6_000); // leaves exactly F
        assertEq(b.requiredFreeFloor(alice), FLOOR);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, alice, FLOOR - 1, FLOOR));
        vm.prank(reserver);
        b.reserve(ID2, alice, 1);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, alice, FLOOR - 1, FLOOR));
        vm.prank(alice);
        b.requestUnbond(1);
        vm.prank(reserver);
        b.releaseReservation(ID);
        assertEq(b.requiredFreeFloor(alice), 0, "the floor ends with the last live reservation");
        vm.prank(alice);
        b.requestUnbond(10_000);
        assertEq(b.pendingOf(alice), 10_000);
    }

    /// @notice v20.1 D12: a zero reservation is refused, so `reservedOf(who) > 0` exactly when `who` has a live one and a
    /// refused zero reservation never starts the floor. Mutant S4.d12.reserve_zero.
    function test_d12_a_zero_reservation_is_refused() public {
        vm.expectRevert(AttesterBond.ZeroAmount.selector);
        vm.prank(reserver);
        b.reserve(ID, alice, 0);
        (,, uint8 st) = b.reservationOf(ID);
        assertEq(st, 0, "no reservation was recorded");
        assertEq(b.requiredFreeFloor(alice), 0);
    }

    /// @notice v20.1 D12: the floor binds voluntary encumbrances only. A slash takes free stake below `F`, and a later
    /// discharge and an existing pending withdrawal still succeed. Mutants S4.d12.slash_floor and
    /// S4.d12.discharge_floor.
    function test_d12_slash_ignores_the_floor() public {
        vm.prank(reserver);
        b.reserve(ID, alice, 5_000); // free 5,000
        vm.prank(alice);
        b.requestUnbond(1_000); // free 4,000 = F
        vm.prank(slasher);
        uint256 taken = b.slash(alice, 10_000, payee);
        assertEq(taken, FLOOR, "the slash takes all the free stake, the floor included");
        assertEq(b.slashableOf(alice), 0);
        assertEq(b.bondOf(alice), 6_000, "pending 1,000 + reserved 5,000");
        (address[] memory p, uint256[] memory a) = _one(payee, 5_000);
        vm.prank(reserver);
        b.discharge(ID, p, a);
        assertEq(token.balanceOf(payee), FLOOR + 5_000);
        assertEq(b.bondOf(alice), 1_000);
        vm.warp(block.timestamp + 7 days);
        vm.prank(alice);
        uint256 out = b.withdraw();
        assertEq(out, 1_000, "the pending withdrawal is paid in full");
        assertEq(b.bondOf(alice), 0);
        assertEq(token.balanceOf(alice), 1_000);
    }
}

/// @dev D11's constructor bounds and D13's slasher refusal on the dispute contract.
contract S4dWiringTest is T3Fixture {
    function _econ(uint256 minPenalty) internal pure returns (ReceiptDispute.Economics memory) {
        return ReceiptDispute.Economics({
            indemnityBps: 1000,
            penaltyBps: 2000,
            minPenalty: minPenalty,
            settleGrace: 30 minutes
        });
    }

    /// @dev A hub naming `disputes` and the fixture's bond contract (frozen; its reserver is the fixture's own dispute
    /// contract), for refusals checked before the bond contract's roles.
    function _hubNaming(address disputes) internal returns (InferenceHub) {
        return new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, bond, IReceiptDisputes(disputes), 5_000
        );
    }

    function _nextAfterHub() internal view returns (address) {
        return vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
    }

    /// @notice v20.1 D11 (closes V20-O12): the dispute contract refuses a minimum bond or a minimum penalty above
    /// `MAX_AMOUNT`, so `2B`, `B * defendBps` and `L` cannot overflow; `MAX_AMOUNT` itself is accepted. Mutants
    /// S4.d11.minbond_no_cap, S4.d11.minpenalty_no_cap, S4.d11.minbond_cap_strict and S4.d11.minpenalty_cap_strict.
    function test_d11_constructor_refuses_amounts_above_the_bound() public {
        uint256 max = CifTypes.MAX_AMOUNT;
        InferenceHub h = _hubNaming(_nextAfterHub());
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "bond"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, max + 1, 2000, 5000, _econ(1), _offWatch(), bytes32(0));
        h = _hubNaming(_nextAfterHub());
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "minimum penalty"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, _econ(max + 1), _offWatch(), bytes32(0));
        h = _wiredHub();
        ReceiptDispute ok = new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, max, 2000, 5000, _econ(max), _offWatch(), bytes32(0));
        assertEq(ok.minBond(), max);
        assertEq(ok.minPenalty(), max);
    }

    /// @notice v20.1 D13: the dispute contract never slashes, holds or locks, so a bond contract that names it a slasher
    /// as well as the reserver is refused. Mutant S4.d13.slasher_check_deleted.
    function test_d13_dispute_contract_refuses_a_slasher_role() public {
        AttesterBond s = new AttesterBond(IToken(address(token)), 7 days, 0);
        uint64 n = vm.getNonce(address(this));
        s.addSlasher(address(reg));
        uint64 step = vm.getNonce(address(this)) - n;
        // two more wiring calls, then the hub; the dispute contract is the creation after the hub
        address next = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 2 * step + 1);
        s.addSlasher(next);
        s.setReserver(next);
        InferenceHub h = new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, s, IReceiptDisputes(next), 5_000
        );
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "slasher"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, _econ(1), _offWatch(), bytes32(0));
    }
}
