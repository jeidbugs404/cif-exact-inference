// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {T3Fixture, _offWatch} from "./T3.t.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import {IReceiptDisputes} from "../src/IReceiptDisputes.sol";
import {CifTypes} from "../src/CifTypes.sol";

/// @title S4Survivors: rules the S4b full mutation run (2026-11-07) showed the suite did not pin.
/// @notice Each test names the mutant that survived without it. The fixture's stake equals `L`, so a test of what a
/// discharge takes must give the attester more stake than the receipt reserves.
contract S4SurvivorsTest is T3Fixture {
    /// @notice D1/D2: a fault's discharge takes exactly the reserved `L` from the bond; the attester's other stake stays
    /// bonded and free. Mutant S4.row3.debit_account (debit all free stake) survived without it.
    function test_a_discharge_takes_exactly_L_and_leaves_the_rest_free() public {
        uint256 extra = 1_234;
        token.mint(attester, extra);
        vm.prank(attester);
        bond.deposit(extra);
        Ctx memory c = _settled(STEPS, 5);
        assertEq(bond.reservedOf(attester), STAKE, "settlement reserved L");
        assertEq(bond.slashableOf(attester), extra, "only the top-up is free");

        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);

        assertEq(bond.bondOf(attester), extra, "the discharge took L and nothing else");
        assertEq(bond.reservedOf(attester), 0, "the reservation is spent");
        assertEq(bond.slashableOf(attester), extra, "the rest of the stake is still free");
    }



    /// @notice D1 keeps `hold` and `lockUntil` for other slashers, with their withdrawal semantics: a hold blocks
    /// `withdraw`, and a lock blocks it until its time and no longer. Tier 3 no longer places either, so only a direct
    /// test pins them. Mutants V26 (withdraw while held), V145 (withdraw while locked) and V146 (refused at the lock's
    /// own second) survived without it.
    function test_a_hold_or_a_lock_still_blocks_withdraw() public {
        vm.prank(attester);
        bond.requestUnbond(STAKE);
        vm.warp(bond.readyAt(attester));

        vm.prank(address(reg)); // a slasher; since v20.1 D13 the dispute contract is not one
        bond.hold(attester);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.OnHold.selector, attester, uint256(1)));
        vm.prank(attester);
        bond.withdraw();
        vm.prank(address(reg));
        bond.release(attester);

        uint64 until = uint64(block.timestamp + 1 hours);
        vm.prank(address(reg));
        bond.lockUntil(attester, until);
        vm.warp(until - 1);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.StillLocked.selector, attester, until));
        vm.prank(attester);
        bond.withdraw();

        vm.warp(until);
        uint256 before = token.balanceOf(attester);
        vm.prank(attester);
        assertEq(bond.withdraw(), STAKE, "the lock ends at its time");
        assertEq(token.balanceOf(attester) - before, STAKE);
    }

    /// @notice D8: an equivocation burns at least one basis point; a hub cannot be deployed with none. Mutant
    /// S4.hub.burn_ctor_zero survived without it (the upper bound has its own test in `S4Invariants`).
    function test_a_zero_equivocation_burn_is_refused() public {
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadBurn.selector, uint16(0)));
        new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, bond, IReceiptDisputes(address(this)), 0
        );
        InferenceHub least = new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, bond, IReceiptDisputes(address(this)), 1
        );
        assertEq(least.equivocationBurnBps(), 1, "one basis point is accepted");
    }

    /// @notice V19-O11/D2 in forwarder mode: the forwarder hands the hub no recovered signers, so a tier-3 report must
    /// end in the named attester's own signature over the receipt digest. A signature over anything else, one by another
    /// roster key, or a report relayed with no signature at all is refused by name; the attester's own signature settles
    /// through the real forwarder and reserves L. Mutant S4.row11.other_digest survived without it: no test settled a
    /// tier-3 receipt in forwarder mode.
    function test_forwarder_mode_settles_a_tier_3_receipt_only_on_the_attesters_own_consent() public {
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = c.truth;
        _commit(c, c.receipt.st[STEPS]);
        bytes memory body = abi.encode(
            ReceiptDispute.TraceReport({
                kind: CifTypes.KIND_RECEIPT,
                receipt: c.r,
                output: c.output,
                proofs: _proofs(),
                payees: bytes(""),
                trace: c.leaf,
                tracePath: c.tracePath
            })
        );
        bytes32 digest = CifTypes.receiptDigest(c.r);
        bytes memory md = abi.encodePacked(apprWf, WF_NAME, wfOwner, bytes2(0));
        bytes memory otherDigest = abi.encodePacked(body, _sig(keys[0], keccak256("another digest")));
        bytes memory otherKey = abi.encodePacked(body, _sig(keys[1], digest));
        bytes memory badV = abi.encodePacked(body, _sig(keys[0], digest));
        badV[badV.length - 1] = bytes1(0xff); // the attester's own signature with a recovery byte that is neither 0 nor 1

        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadConsent.selector, c.id));
        vm.prank(address(fwd));
        hub.onReport(md, otherDigest);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadConsent.selector, c.id));
        vm.prank(address(fwd));
        hub.onReport(md, otherKey);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadConsent.selector, c.id));
        vm.prank(address(fwd));
        hub.onReport(md, body);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadConsent.selector, c.id));
        vm.prank(address(fwd));
        hub.onReport(md, badV);
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Open), "no refused report settled");

        bytes memory raw = _wrap(abi.encodePacked(body, _sig(keys[0], digest)), keccak256("forwarder t3"));
        bytes memory ctx = abi.encode("c");
        fwd.report(address(hub), raw, ctx, _sigs(raw, ctx, _firstF1()));
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled), "the attester's consent settles");
        assertEq(bond.reservedOf(attester), STAKE, "and reserves L = I + R + K");
    }

    /// @notice Only a settled request is final: an unknown id and an open request are not, even with a zero finality
    /// window whose time has trivially passed. Mutant S4.hub.isfinal_settled survived without it.
    function test_only_a_settled_request_is_final() public {
        assertFalse(hub.isFinal(keccak256("no such request")), "an unknown id is not final");
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(requester, p);
        assertFalse(hub.isFinal(id), "an open request is not final");
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 400, 1);
        hub.settle(_signedWf(_report(r, output, _proofs()), _firstF1()));
        assertTrue(hub.isFinal(id), "a settled tier-1 request with no window is final at once");
    }

    /// @notice D2: K = max(minPenalty, escrow * penaltyBps / 10_000). On an escrow small enough to round the share to
    /// zero the floor still applies: the reservation carries it and the fault burns it. Mutant S4.rd.penalty_floor
    /// survived without it (the fixture's minimum is 1 and its escrow of 10,000 never reaches the floor).
    function test_a_fault_on_a_tiny_escrow_still_burns_the_minimum_penalty() public {
        Ctx memory c;
        c.p = _t3Params();
        c.p.maxUnits = 4;
        c.p.unitPrice = 1; // E = 4: I = 4 * 1_000 / 10_000 = 0 and the share of K = 4 * 2_000 / 10_000 = 0
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 5));
        _commit(c, c.receipt.st[STEPS]);
        bytes32 root = c.r.evidenceRoot;
        c.r = _receipt(c.id, c.p, c.output, 3, 1);
        c.r.evidenceRoot = root;
        _settleT3(c);
        uint256 r = t3.bondFor(c.p);
        assertEq(r, 100, "R is the bond floor");
        assertEq(bond.reservedOf(attester), r + 1, "L = I + R + K with K at its floor of 1");

        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), 1, "the fault burns the minimum penalty");
        assertEq(bond.bondOf(attester), STAKE - r - 1);
    }

    function _hubFor(AttesterBond s, address disputes) internal returns (InferenceHub) {
        return new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, s, IReceiptDisputes(disputes), 5_000
        );
    }

    function _econ(uint16 indemnityBps, uint16 penaltyBps, uint256 minPenalty, uint64 settleGrace)
        internal
        pure
        returns (ReceiptDispute.Economics memory)
    {
        return ReceiptDispute.Economics({
            indemnityBps: indemnityBps,
            penaltyBps: penaltyBps,
            minPenalty: minPenalty,
            settleGrace: settleGrace
        });
    }

    function _refused(ReceiptDispute.Economics memory e, string memory why) internal {
        InferenceHub h = _hubFor(bond, vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, why));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, e, _offWatch(), bytes32(0));
    }

    /// @notice v20 D1/D2/D6: the dispute contract refuses economics it cannot honour (a zero minimum penalty, a zero
    /// settle grace, an indemnity or a penalty above the whole escrow) and a bond contract that does not name it the
    /// reserver. Mutants S4.rd.ctor_minpenalty_zero, S4.rd.ctor_grace_zero, S4.rd.ctor_penalty_over and
    /// S4.rd.ctor_reserver_unwired survived without it.
    function test_the_dispute_contract_refuses_v20_economics_and_a_bond_it_cannot_reserve_on() public {
        _refused(_econ(1000, 2000, 0, 30 minutes), "minimum penalty");
        _refused(_econ(1000, 2000, 1, 0), "settle grace");
        _refused(_econ(1000, 10_001, 1, 30 minutes), "indemnity or penalty");
        _refused(_econ(10_001, 2000, 1, 30 minutes), "indemnity or penalty");

        // a bond contract that names another address its reserver
        AttesterBond s = new AttesterBond(IToken(address(token)), 7 days, 0);
        uint64 n = vm.getNonce(address(this));
        s.addSlasher(address(reg));
        uint64 step = vm.getNonce(address(this)) - n;
        address next = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + step + 1);
        s.setReserver(stranger);
        InferenceHub h = _hubFor(s, next);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "not the reserver"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, _econ(1000, 2000, 1, 30 minutes), _offWatch(), bytes32(0));

        // a hub with no bond contract at all: tier 3 would reserve, discharge and release nothing (V20-O3)
        h = _hubFor(AttesterBond(address(0)), vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "no bond"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, _econ(1000, 2000, 1, 30 minutes), _offWatch(), bytes32(0));

        ReceiptDispute ok = new ReceiptDispute(
            _wiredHub(), toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, _econ(10_000, 10_000, 1, 1), _offWatch(), bytes32(0)
        );
        assertEq(ok.penaltyBps(), 10_000, "the whole escrow is the largest penalty");
        assertEq(ok.minPenalty(), 1);
        assertEq(ok.settleGrace(), 1);
    }

    /// @notice D4/D6: `close` names an unknown receipt, refuses one second before T*, and at T* finalises an honest
    /// receipt: VALID, the treasury's fee and the attester's share credited, nothing left held, `L` released. A second
    /// `close` is refused by name: it accepts only a LIVE receipt (D5′). Mutants S4.rd.close_unknown, S4.rd.close_early,
    /// S4.rd.finalize_no_fee and S4.rd.finalize_escrow_not_cleared survived without it (the fixture's charge of 70
    /// rounds the 1% fee to zero).
    function test_close_at_t_star_finalises_an_honest_receipt_and_pays_the_fee_and_the_share() public {
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = c.truth;
        _commit(c, c.receipt.st[STEPS]);
        c.r.units = 1000; // a charge of 10_000: a fee of 100 at 100 bps and a share of 9_900
        _settleT3(c);
        uint256 held = t3.heldOf(c.id);
        assertEq(held, 10_000, "the whole charge is held until the receipt succeeds");

        bytes32 unknown = keccak256("no such receipt");
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, unknown, uint8(0)));
        t3.close(unknown);

        uint64 tStar = t3.tStarOf(c.id);
        vm.warp(tStar - 1);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.TooEarly.selector, tStar));
        t3.close(c.id);

        vm.warp(tStar);
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), 2, "VALID");
        assertEq(t3.claimable(treasury), 100, "the treasury's fee");
        assertEq(t3.claimable(attester), 9_900, "the attester's share");
        held = t3.heldOf(c.id);
        assertEq(held, 0, "nothing is held once it is paid");
        assertEq(bond.reservedOf(attester), 0, "L is released");
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, c.id, uint8(2)));
        t3.close(c.id);
    }
}
