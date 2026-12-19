// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Base, TestToken, RecordingConsumer} from "./Base.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {AnchorSetRegistry} from "../src/AnchorSetRegistry.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import {IReceiptDisputes} from "../src/IReceiptDisputes.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";

/// @dev v16: what equivocation costs. Only a key that signed both conflicting receipts (the intersection of the two
/// quorums) is slashed, for its whole slashable bond; the beneficiary depends on whether the request was still open.
contract SlashTest is Base {
    struct Ctx {
        bytes32 id;
        InferenceHub.RequestParams p;
        CifTypes.Receipt r;
        bytes output;
        CifTypes.Proofs pr;
    }

    uint256 internal seq;

    function setUp() public {
        _deployAll(true, true, 100);
    }

    /// @dev A bundle over `payload` signed by `who`, with a fresh execution id.
    function _signedWf(bytes memory payload, uint256[] memory who) internal returns (ReportLib.Bundle memory) {
        return _bundle(_raw(keccak256(abi.encode("e", ++seq)), DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload), who);
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------

    function _ctx() internal returns (Ctx memory c) {
        c.p = _params();
        token.mint(requester, uint256(c.p.unitPrice) * c.p.maxUnits);
        vm.startPrank(requester);
        token.approve(address(hub), type(uint256).max);
        c.id = hub.request(c.p);
        vm.stopPrank();
        c.pr = _proofs();
        c.output = bytes("answer: 41");
        c.r = _receipt(c.id, c.p, c.output, 7, 1); // tier 1: the bitmap names one attester
        c.r.outputCommitment = CifTypes.outputCommitment(c.id, c.output);
        c.r.anchorSequence = 1;
        c.r.anchorDigest = reg.recordAt(1).digest;
    }

    /// @dev A conflicting twin of `c` (different output) signed by `who`.
    function _conflict(Ctx memory c, uint256[] memory who) internal returns (ReportLib.Bundle memory) {
        Ctx memory alt = Ctx({id: c.id, p: c.p, r: c.r, output: bytes("answer: 42"), pr: c.pr});
        alt.r.outputCommitment = CifTypes.outputCommitment(c.id, alt.output);
        return _signedWf(_report(alt.r, alt.output, alt.pr), who);
    }

    function _keys(uint256 a, uint256 b) internal view returns (uint256[] memory w) {
        w = new uint256[](2);
        w[0] = keys[a];
        w[1] = keys[b];
    }

    function _bond(uint256 idx, uint256 amount) internal {
        address who = roster[idx];
        token.mint(who, amount);
        vm.startPrank(who);
        token.approve(address(bond), type(uint256).max);
        bond.deposit(amount);
        vm.stopPrank();
    }

    function _bonded() internal {
        for (uint256 i = 0; i < roster.length; ++i) _bond(i, 5_000);
    }

    // ---- hub: a settled request, the requester is paid ---------------------------------------------

    function test_settled_equivocation_slashes_the_intersection_to_the_requester() public {
        RecordingConsumer cons = new RecordingConsumer();
        Ctx memory c = _ctx();
        _bonded();
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _firstF1());
        hub.settle(a);
        // keys[0] and keys[1] signed the settled receipt; the conflicting one is signed by keys[1] and keys[2]
        ReportLib.Bundle memory b = _conflict(c, _keys(1, 2));
        hub.reportEquivocation(a, b);
        // only keys[1] provably signed both, and it loses its whole bond: v20 D8 burns burnBps of it, the rest goes to
        // the requester. The bond pays cash; it does not go through the hub's claimable ledger.
        uint256 burnBps = hub.equivocationBurnBps();
        assertEq(burnBps, 5_000);
        assertEq(bond.bondOf(roster[0]), 5_000);
        assertEq(bond.bondOf(roster[1]), 0);
        assertEq(bond.bondOf(roster[2]), 5_000);
        assertEq(token.balanceOf(requester), (5_000 * (10_000 - burnBps)) / 10_000, "the unburned share");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), (5_000 * burnBps) / 10_000, "the burned share");
        assertTrue(hub.requestOf(c.id).tainted);
    }

    function test_open_equivocation_slashes_to_the_finder_not_the_requester() public {
        Ctx memory c = _ctx();
        _bonded();
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _firstF1());
        ReportLib.Bundle memory b = _conflict(c, _firstF1());
        uint256 finderBefore = token.balanceOf(address(this));
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        uint256 burnBps = hub.equivocationBurnBps();
        hub.reportEquivocation(a, b);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
        // the requester is made whole by the refund; v20 D8 leaves the finder the unburned share of the two signers
        assertEq(token.balanceOf(address(this)), finderBefore + (10_000 * (10_000 - burnBps)) / 10_000, "the finder");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), burnBefore + (10_000 * burnBps) / 10_000, "the burn");
        assertEq(bond.bondOf(roster[0]), 0);
        assertEq(bond.bondOf(roster[1]), 0);
        assertEq(hub.claimable(requester), 10_000);
    }

    function test_disjoint_quorums_prove_no_individual_fault_and_slash_nobody() public {
        Ctx memory c = _ctx();
        _bonded();
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _keys(0, 1));
        ReportLib.Bundle memory b = _conflict(c, _keys(2, 3));
        hub.reportEquivocation(a, b);
        // two honest quorums that never saw each other's answer: the request is tainted, no key is blamed
        assertEq(bond.bondOf(roster[0]), 5_000);
        assertEq(bond.bondOf(roster[1]), 5_000);
        assertEq(bond.bondOf(roster[2]), 5_000);
        assertEq(bond.bondOf(roster[3]), 5_000);
        // an open request is voided and refunded; no individual key is provably at fault
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
    }

    function test_pending_stake_is_not_slashed() public {
        Ctx memory c = _ctx();
        _bond(0, 5_000);
        vm.prank(roster[0]);
        bond.requestUnbond(4_000);
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _firstF1());
        ReportLib.Bundle memory b = _conflict(c, _firstF1());
        hub.reportEquivocation(a, b);
        assertEq(bond.bondOf(roster[0]), 4_000); // 5_000 minus the 1_000 that was still slashable
        assertEq(bond.pendingOf(roster[0]), 4_000);
        assertEq(bond.slashableOf(roster[0]), 0);
    }

    function test_hub_without_a_bond_contract_keeps_v15_behaviour() public {
        // the constructor accepts address(0): settlement works and nothing is slashed
        InferenceHub h = new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        assertEq(address(h.bond()), address(0));
        Ctx memory c;
        c.p = _params();
        token.mint(requester, uint256(c.p.unitPrice) * c.p.maxUnits);
        vm.startPrank(requester);
        token.approve(address(h), type(uint256).max);
        c.id = h.request(c.p);
        vm.stopPrank();
        c.pr = _proofs();
        c.output = bytes("answer: 41");
        c.r = _receipt(c.id, c.p, c.output, 7, 1);
        c.r.outputCommitment = CifTypes.outputCommitment(c.id, c.output);
        c.r.anchorSequence = 1;
        c.r.anchorDigest = reg.recordAt(1).digest;
        c.r.hub = address(h); // the receipt must name the hub that settles it
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _firstF1());
        h.settle(a);
        assertEq(uint8(h.requestOf(c.id).status), uint8(InferenceHub.Status.Settled));
    }

    /// @dev HOLD-1: a first report whose quorums are disjoint proves nothing, and must not foreclose a later one.
    function test_a_disjoint_first_report_does_not_foreclose_a_later_slash() public {
        Ctx memory c = _ctx();
        _bonded();
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _keys(0, 1));
        ReportLib.Bundle memory disjoint = _conflict(c, _keys(2, 3));
        hub.reportEquivocation(a, disjoint); // empty intersection: voided, nobody slashed
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
        assertEq(bond.bondOf(roster[1]), 5_000);
        ReportLib.Bundle memory b = _conflict(c, _keys(1, 2)); // now a key signed both
        hub.reportEquivocation(a, b);
        assertEq(bond.bondOf(roster[1]), 0);
        assertEq(hub.claimable(requester), 10_000); // the refund is credited once, not twice
    }

    /// @dev r51: a voided request was refunded on its first report, so its requester is already whole. A later pair that
    /// proves one signer takes that signer's free stake, and the finder that supplied the decisive evidence is paid.
    function test_a_second_report_on_a_voided_request_pays_the_finder() public {
        Ctx memory c = _ctx();
        _bonded();
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _keys(0, 1));
        hub.reportEquivocation(a, _conflict(c, _keys(2, 3))); // disjoint: voided and refunded, nobody slashed
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
        assertEq(hub.claimable(requester), 10_000, "the refund");
        uint256 requesterBefore = token.balanceOf(requester);
        uint256 finderBefore = token.balanceOf(address(this));
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        uint256 burnBps = hub.equivocationBurnBps();
        hub.reportEquivocation(a, _conflict(c, _keys(1, 2))); // keys[1] now provably signed both
        assertEq(bond.bondOf(roster[1]), 0);
        assertEq(token.balanceOf(address(this)), finderBefore + (5_000 * (10_000 - burnBps)) / 10_000, "the finder");
        assertEq(token.balanceOf(requester), requesterBefore, "the refunded requester is not paid twice");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), burnBefore + (5_000 * burnBps) / 10_000, "the burn");
    }

    /// @dev V20-O4: one fault is adjudicated once. A repeat report reaches no deposit made after the first
    /// adjudication, and a key the first report did not prove is still slashed by a later one.
    function test_a_repeat_report_on_a_settled_offence_takes_nothing() public {
        Ctx memory c = _ctx();
        _bonded();
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _firstF1());
        hub.settle(a);
        hub.reportEquivocation(a, _conflict(c, _keys(1, 2))); // only keys[1] signed both
        assertEq(bond.bondOf(roster[1]), 0);
        _bond(1, 5_000); // the signer deposits again
        hub.reportEquivocation(a, _conflict(c, _keys(1, 3))); // same fault, same key
        assertEq(bond.bondOf(roster[1]), 5_000, "a repeat takes nothing");
        assertEq(bond.bondOf(roster[3]), 5_000, "a one-sided signer keeps its stake");
        assertTrue(bond.offenceSettled(keccak256(abi.encode(c.id, roster[1]))));
    }

    /// @dev V20-O4: the record is keyed by request and signer, so a later pair on the same request still takes a
    /// signer who had not signed the first pair. With a request-only key this second pair would take nothing.
    /// The receipts are deep-copied from `c.r`: a memory `Ctx` copy shares the inner receipt (and `_conflict`
    /// rewrites it in place), so each bundle here is built from its own copy.
    function test_a_second_signer_of_the_same_request_pays_its_own_offence() public {
        Ctx memory c = _ctx();
        _bond(1, 5_000);
        _bond(2, 5_000);
        _bond(3, 5_000);
        CifTypes.Receipt memory r42 = abi.decode(abi.encode(c.r), (CifTypes.Receipt));
        r42.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 42"));
        CifTypes.Receipt memory r43 = abi.decode(abi.encode(c.r), (CifTypes.Receipt));
        r43.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 43"));

        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _keys(1, 2)); // answer: 41
        ReportLib.Bundle memory b = _signedWf(_report(r42, bytes("answer: 42"), c.pr), _keys(1, 3));
        hub.reportEquivocation(a, b); // only key 1 signed both sides
        assertEq(bond.bondOf(roster[1]), 0, "the common signer pays");
        assertEq(bond.bondOf(roster[3]), 5_000, "a one-sided signer keeps its stake");
        assertTrue(bond.offenceSettled(keccak256(abi.encode(c.id, roster[1]))));
        assertFalse(bond.offenceSettled(keccak256(abi.encode(c.id, roster[3]))));

        ReportLib.Bundle memory d = _signedWf(_report(r43, bytes("answer: 43"), c.pr), _keys(1, 3));
        hub.reportEquivocation(b, d); // the same request, a pair key 3 did sign on both sides
        assertEq(bond.bondOf(roster[3]), 0, "the later signer of the same request pays its own offence");
        assertTrue(bond.offenceSettled(keccak256(abi.encode(c.id, roster[3]))));
    }

    /// @dev V20-O4: evidence that arrives while nothing is reachable is not consumed; once the pending stake
    /// returns, a further report on the same fault still slashes it.
    function test_a_report_with_nothing_slashable_leaves_the_offence_open() public {
        Ctx memory c = _ctx();
        _bond(1, 5_000);
        vm.prank(roster[1]);
        bond.requestUnbond(5_000);
        assertEq(bond.slashableOf(roster[1]), 0);
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _firstF1());
        ReportLib.Bundle memory b = _conflict(c, _keys(1, 2));
        hub.reportEquivocation(a, b);
        assertEq(bond.bondOf(roster[1]), 5_000);
        assertFalse(bond.offenceSettled(keccak256(abi.encode(c.id, roster[1]))), "nothing was reachable");
        vm.prank(roster[1]);
        bond.cancelUnbond();
        hub.reportEquivocation(a, b); // the same evidence, now reachable
        assertEq(bond.bondOf(roster[1]), 0, "the fault still pays");
        assertTrue(bond.offenceSettled(keccak256(abi.encode(c.id, roster[1]))));
    }

    /// @dev V20-O4, accepted trade-off (Security, r50): one offence pays once, at its first nonzero report, whoever
    /// files it. A signer that equivocates can file through a second address while its free stake sits near the floor;
    /// that settles the record for the small reachable part, and an honest finder later gets nothing even after the
    /// rest of the stake comes free. The floor and the burn remain the penalty, and the self-report never recovers
    /// more than the unburned fraction.
    function test_a_self_report_at_the_floor_settles_the_offence_and_a_later_finder_gets_nothing() public {
        Ctx memory c = _ctx();
        _bond(0, 5_000);
        _bond(1, 5_000);
        vm.prank(roster[1]);
        bond.requestUnbond(4_500); // nearly everything is pending, so only 500 is reachable
        assertEq(bond.slashableOf(roster[1]), 500);
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _firstF1());
        ReportLib.Bundle memory b = _conflict(c, _keys(1, 2)); // only keys[1] signed both sides
        address alt = address(0xA11CE);
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        uint256 burnBps = hub.equivocationBurnBps();
        vm.prank(alt);
        hub.reportEquivocation(a, b); // the signer's own second address files first
        assertEq(bond.bondOf(roster[1]), 4_500, "only the free 500 is reachable");
        assertEq(token.balanceOf(alt), (500 * (10_000 - burnBps)) / 10_000, "the self-reporter keeps the unburned share");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), burnBefore + (500 * burnBps) / 10_000, "the burn stands");
        assertTrue(bond.offenceSettled(keccak256(abi.encode(c.id, roster[1]))));
        vm.prank(roster[1]);
        bond.cancelUnbond(); // the pending stake comes free again
        assertEq(bond.slashableOf(roster[1]), 4_500);
        uint256 honestBefore = token.balanceOf(address(this));
        hub.reportEquivocation(a, b); // an honest finder, the same fault
        assertEq(bond.bondOf(roster[1]), 4_500, "the offence already paid");
        assertEq(token.balanceOf(address(this)), honestBefore, "the later finder gets nothing");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), burnBefore + (500 * burnBps) / 10_000, "no second burn");
    }

    /// @dev v20 D8: a signer must never be paid its whole stake back. The beneficiary of a settled request is its
    /// requester (here the signer itself), and the burn is what stops that from being a full recovery.
    function test_a_self_report_keeps_at_most_the_unburned_share() public {
        _bond(1, 5_000);
        Ctx memory c;
        c.p = _params();
        token.mint(roster[1], uint256(c.p.unitPrice) * c.p.maxUnits);
        vm.startPrank(roster[1]);
        token.approve(address(hub), type(uint256).max);
        c.id = hub.request(c.p);
        vm.stopPrank();
        c.pr = _proofs();
        c.output = bytes("answer: 41");
        c.r = _receipt(c.id, c.p, c.output, 7, 1);
        c.r.outputCommitment = CifTypes.outputCommitment(c.id, c.output);
        c.r.anchorSequence = 1;
        c.r.anchorDigest = reg.recordAt(1).digest;
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _keys(0, 1));
        hub.settle(a);
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        uint256 burnBps = hub.equivocationBurnBps();
        ReportLib.Bundle memory b = _conflict(c, _keys(1, 2));
        hub.reportEquivocation(a, b);
        assertEq(bond.bondOf(roster[1]), 0);
        // v20 D8: the signer, which is also this request's requester, keeps at most the unburned share
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), burnBefore + (5_000 * burnBps) / 10_000, "the burned share");
        assertEq(token.balanceOf(roster[1]), (5_000 * (10_000 - burnBps)) / 10_000, "the signer's own share");
    }

    /// @dev MED: a request finalized first and tainted later must not keep a record that says both.
    function test_taint_after_finalize_clears_the_finalized_flag() public {
        Ctx memory c;
        c.p = _params();
        c.p.finalityWindow = 0;
        token.mint(requester, uint256(c.p.unitPrice) * c.p.maxUnits);
        vm.startPrank(requester);
        token.approve(address(hub), type(uint256).max);
        c.id = hub.request(c.p);
        vm.stopPrank();
        c.pr = _proofs();
        c.output = bytes("answer: 41");
        c.r = _receipt(c.id, c.p, c.output, 7, 1);
        c.r.outputCommitment = CifTypes.outputCommitment(c.id, c.output);
        c.r.anchorSequence = 1;
        c.r.anchorDigest = reg.recordAt(1).digest;
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _firstF1());
        hub.settle(a);
        hub.finalize(c.id);
        assertTrue(hub.requestOf(c.id).finalized);
        assertTrue(hub.resultOf(c.id).final_);
        ReportLib.Bundle memory b = _conflict(c, _firstF1());
        hub.reportEquivocation(a, b);
        assertTrue(hub.requestOf(c.id).tainted);
        assertFalse(hub.requestOf(c.id).finalized);
        assertFalse(hub.resultOf(c.id).final_);
        assertFalse(hub.isFinal(c.id));
        assertEq(uint256(hub.requestOf(c.id).status), uint256(InferenceHub.Status.Settled));
    }

    /// @dev S04: with no bond contract, evidence still voids; nothing may be called on address(0).
    function test_hub_without_a_bond_contract_still_voids_on_evidence() public {
        InferenceHub h = new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        Ctx memory c;
        c.p = _params();
        token.mint(requester, uint256(c.p.unitPrice) * c.p.maxUnits);
        vm.startPrank(requester);
        token.approve(address(h), type(uint256).max);
        c.id = h.request(c.p);
        vm.stopPrank();
        c.pr = _proofs();
        c.output = bytes("answer: 41");
        c.r = _receipt(c.id, c.p, c.output, 7, 1);
        c.r.outputCommitment = CifTypes.outputCommitment(c.id, c.output);
        c.r.anchorSequence = 1;
        c.r.anchorDigest = reg.recordAt(1).digest;
        c.r.hub = address(h);
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, c.pr), _firstF1());
        ReportLib.Bundle memory b = _conflict(c, _firstF1()); // a different output commitment, so a different digest
        h.reportEquivocation(a, b);
        assertEq(uint8(h.requestOf(c.id).status), uint8(InferenceHub.Status.Voided));
    }

    function _status(bytes32 id) internal view returns (InferenceHub.Status) {
        return hub.requestOf(id).status;
    }
}
