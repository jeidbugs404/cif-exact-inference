// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Base, TestToken} from "./Base.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import "../src/CifErrorCodes.sol";
import {IInferenceConsumer} from "../src/IInferenceConsumer.sol";
import {TreasuryGuard} from "../src/examples/TreasuryGuard.sol";

/// @notice The reference DAO consumer, end to end against the real KeystoneForwarder (Mode F) and direct mode (Mode D).
contract ConsumerTest is Base {
    TreasuryGuard internal guard;
    address internal dao = address(0xDA0);
    address internal payee = address(0xFEE1);
    bytes32 internal constant PARAMS = keccak256("temperature=0;max_tokens=8;policy=v3");
    uint256 internal seq;

    function setUp() public {
        _deployAll(true, true, 0);
        guard = new TreasuryGuard(hub, IERC20Min(address(token)), dao, model.modelRoot, PARAMS, 2, 1 hours);
        token.mint(address(guard), 1_000_000);
    }

    function _propose() internal returns (uint256 pid, bytes32 rid) {
        vm.prank(dao);
        pid = guard.propose(payee, 50_000, keccak256("encrypted proposal text"), keccak256("enclave keys"), 100, 10);
        (,, rid,,,) = guard.proposals(pid);
    }

    function _settleAnswer(bytes32 rid, bytes memory answer, uint32 bitmap, bool viaForwarder) internal {
        InferenceHub.RequestParams memory p = hub.requestOf(rid).p;
        CifTypes.Receipt memory r = _receipt(rid, p, answer, 20, bitmap);
        bytes memory payload = _report(r, answer, _proofs());
        bytes32 exec = keccak256(abi.encode("c", ++seq));
        bytes memory raw = _raw(exec, DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload);
        if (viaForwarder) {
            bytes memory ctx = abi.encode("c");
            fwd.report(address(hub), raw, ctx, _sigs(raw, ctx, _firstF1()));
        } else {
            hub.settle(_bundle(raw, _firstT()));
        }
    }

    function _approvedFlow(bool viaForwarder) internal {
        (uint256 pid, bytes32 rid) = _propose();
        _settleAnswer(rid, bytes("APPROVE"), 0x7, viaForwarder);
        (,,, bool decided, bool approved,) = guard.proposals(pid);
        assertTrue(decided);
        assertTrue(approved);
        vm.expectRevert(TreasuryGuard.NotFinal.selector);
        guard.execute(pid);
        vm.warp(block.timestamp + 1 hours);
        guard.execute(pid);
        assertEq(token.balanceOf(payee), 50_000);
        vm.expectRevert(TreasuryGuard.AlreadyExecuted.selector);
        guard.execute(pid);
    }

    function test_proposal_asks_exactly_what_the_dao_pinned() public {
        (, bytes32 rid) = _propose();
        InferenceHub.RequestParams memory p = hub.requestOf(rid).p;
        assertEq(p.modelRoot, model.modelRoot);
        assertEq(p.paramsDigest, PARAMS);
        assertEq(p.tier, 2);
        assertEq(p.k, 2);
        assertTrue(p.revealOutput);
        assertEq(p.callback, address(guard));
        assertEq(p.finalityWindow, 1 hours);
        assertEq(p.queryCommitment, keccak256("encrypted proposal text"));
        assertEq(p.recipientsDigest, keccak256("enclave keys"));
        assertEq(p.maxUnits, 100);
        assertEq(p.unitPrice, 10);
    }

    function test_dao_flow_through_the_chainlink_forwarder() public {
        _approvedFlow(true);
    }

    function test_dao_flow_in_direct_mode() public {
        _approvedFlow(false);
    }

    function test_reject_answer_never_pays() public {
        (uint256 pid, bytes32 rid) = _propose();
        _settleAnswer(rid, bytes("REJECT"), 0x7, false);
        (,,, bool decided, bool approved,) = guard.proposals(pid);
        assertTrue(decided);
        assertFalse(approved);
        vm.warp(block.timestamp + 2 hours);
        vm.expectRevert(TreasuryGuard.NotApproved.selector);
        guard.execute(pid);
    }

    function test_only_dao_proposes() public {
        vm.expectRevert(TreasuryGuard.NotDao.selector);
        guard.propose(payee, 1, keccak256("q"), bytes32(0), 100, 10);
    }

    function test_tier_one_result_is_refused_by_the_hub_before_the_guard_sees_it() public {
        (, bytes32 rid) = _propose();
        InferenceHub.RequestParams memory p = hub.requestOf(rid).p;
        CifTypes.Receipt memory r = _receipt(rid, p, bytes("APPROVE"), 20, 0x1);
        r.tier = 1; // the quorum cannot downgrade what the consumer asked for
        bytes memory raw = _raw(
            keccak256("t1"), DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp),
            _report(r, bytes("APPROVE"), _proofs())
        );
        ReportLib.Bundle memory b = _bundle(raw, _firstF1());
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_TIER));
        hub.settle(b);
    }

    function _res(bytes32 rid, bytes32 modelRoot, uint8 tier, bytes memory answer)
        internal
        pure
        returns (IInferenceConsumer.Result memory res)
    {
        res.requestId = rid;
        res.modelRoot = modelRoot;
        res.tier = tier;
        res.outputCommitment = CifTypes.outputCommitment(rid, answer);
    }

    function test_guard_callback_hardening_against_a_misbehaving_hub_caller() public {
        (, bytes32 rid) = _propose();
        bytes memory yes = bytes("APPROVE");
        IInferenceConsumer.Result memory good = _res(rid, model.modelRoot, 2, yes);
        // 1: anyone but the hub
        vm.expectRevert(abi.encodeWithSelector(TreasuryGuard.NotHub.selector, address(this)));
        guard.onCertifiedInference(good, yes);
        vm.startPrank(address(hub));
        // 2: a request id the guard never issued
        bytes32 foreign = keccak256("someone else's request");
        vm.expectRevert(abi.encodeWithSelector(TreasuryGuard.UnknownRequest.selector, foreign));
        guard.onCertifiedInference(_res(foreign, model.modelRoot, 2, yes), yes);
        // 3: other weights
        bytes32 cheaper = keccak256("a cheaper model");
        vm.expectRevert(abi.encodeWithSelector(TreasuryGuard.WrongModel.selector, cheaper));
        guard.onCertifiedInference(_res(rid, cheaper, 2, yes), yes);
        // 4: weaker tier
        vm.expectRevert(abi.encodeWithSelector(TreasuryGuard.TierTooLow.selector, uint8(1)));
        guard.onCertifiedInference(_res(rid, model.modelRoot, 1, yes), yes);
        // 5: an answer that is not the committed one
        vm.expectRevert(TreasuryGuard.OutputNotBound.selector);
        guard.onCertifiedInference(good, bytes("REJECT"));
        // the honest delivery works once, then not again
        guard.onCertifiedInference(good, yes);
        vm.expectRevert(TreasuryGuard.AlreadyDecided.selector);
        guard.onCertifiedInference(good, yes);
        vm.stopPrank();
    }

    function _signedFor(bytes32 rid, InferenceHub.RequestParams memory p, bytes memory answer, bytes32 tag)
        internal
        view
        returns (ReportLib.Bundle memory)
    {
        CifTypes.Receipt memory r = _receipt(rid, p, answer, 20, 0x7);
        bytes memory raw = _raw(tag, DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), _report(r, answer, _proofs()));
        return _bundle(raw, _firstT());
    }

    function test_equivocating_quorum_taints_an_approval_and_the_guard_never_pays() public {
        (uint256 pid, bytes32 rid) = _propose();
        InferenceHub.RequestParams memory p = hub.requestOf(rid).p;
        ReportLib.Bundle memory by = _signedFor(rid, p, bytes("APPROVE"), "y");
        ReportLib.Bundle memory bn = _signedFor(rid, p, bytes("REJECT"), "n");
        hub.settle(by);
        hub.reportEquivocation(by, bn); // inside the finality window
        vm.warp(block.timestamp + 1 hours);
        vm.expectRevert(TreasuryGuard.NotFinal.selector);
        guard.execute(pid);
        assertEq(token.balanceOf(payee), 0);
    }
}
