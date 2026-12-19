// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Vm} from "forge-std/Vm.sol";
import {Base, TestToken, RecordingConsumer} from "./Base.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {AnchorSetRegistry} from "../src/AnchorSetRegistry.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import "../src/CifErrorCodes.sol";
import {IReceiptDisputes} from "../src/IReceiptDisputes.sol";
import {IInferenceConsumer} from "../src/IInferenceConsumer.sol";
import {AttesterBond} from "../src/AttesterBond.sol";

contract FeeToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address s, uint256 a) external returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function transfer(address to, uint256 a) external returns (bool) {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a - 1; // takes one unit
        return true;
    }
}

contract FalseToken is TestToken {
    function transferFrom(address, address, uint256) external pure override returns (bool) {
        return false;
    }
}

contract ReentrantConsumer is IInferenceConsumer {
    InferenceHub public hub;
    bool public tried;
    bool public reentered;

    function setHub(InferenceHub h) external {
        hub = h;
    }

    function ask(InferenceHub.RequestParams calldata p, TestToken t) external returns (bytes32) {
        t.approve(address(hub), type(uint256).max);
        return hub.request(p);
    }

    function onCertifiedInference(Result calldata res, bytes calldata) external {
        tried = true;
        // every one of these must hit the hub's reentrancy lock and revert
        hub.refund(res.requestId);
        reentered = true;
    }
}

/// @dev r68: records the gas the hub gave it, so a test can check that a consumer was paid its whole allowance.
contract GasProbeConsumer is IInferenceConsumer {
    uint256 public got;
    uint256 public calls;

    function onCertifiedInference(Result calldata, bytes calldata) external {
        got = gasleft();
        ++calls;
    }
}

/// @notice The hub: every leg of the receipt check, both entrypoints, money, delivery, finality and evidence.
contract HubTest is Base {
    uint256 internal seq;

    struct Ctx {
        bytes32 id;
        InferenceHub.RequestParams p;
        CifTypes.Receipt r;
        bytes output;
        CifTypes.Proofs pr;
    }

    function setUp() public {
        _deployAll(true, true, 100);
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------
    function _ctx() internal returns (Ctx memory c) {
        c.p = _params();
        c.id = _ask(requester, c.p);
        c.output = bytes("approve");
        c.r = _receipt(c.id, c.p, c.output, 400, 1);
        c.pr = _proofs();
    }

    function _ctxWith(InferenceHub.RequestParams memory p) internal returns (Ctx memory c) {
        c.p = p;
        c.id = _ask(requester, p);
        c.output = p.revealOutput ? bytes("approve") : bytes("");
        c.r = _receipt(c.id, p, c.output, 400, 1);
        c.pr = _proofs();
    }

    function _bundleFor(Ctx memory c) internal returns (ReportLib.Bundle memory) {
        return _bundleWf(c, apprWf);
    }

    function _bundleWf(Ctx memory c, bytes32 wf) internal returns (ReportLib.Bundle memory) {
        bytes memory raw = _raw(
            keccak256(abi.encode("e", ++seq)), DON, CFG, wf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp),
            _report(c.r, c.output, c.pr)
        );
        return _bundle(raw, _firstF1());
    }

    function _ok(Ctx memory c) internal {
        ReportLib.Bundle memory b = _bundleFor(c);
        hub.settle(b);
    }

    function _bad(Ctx memory c, uint8 why) internal {
        ReportLib.Bundle memory b = _bundleFor(c);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, why));
        hub.settle(b);
    }

    /// @dev r40: tier-2 direct settles need t = 2f+1 signatures; tier 1 and 3 keep the f+1 bundle above.
    function _okT(Ctx memory c) internal {
        ReportLib.Bundle memory b = _bundleWfT(c, apprWf);
        hub.settle(b);
    }

    function _badT(Ctx memory c, uint8 why) internal {
        ReportLib.Bundle memory b = _bundleWfT(c, apprWf);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, why));
        hub.settle(b);
    }

    function _bundleWfT(Ctx memory c, bytes32 wf) internal returns (ReportLib.Bundle memory) {
        return _bundle(_rawWf(c, wf), _firstN(2 * uint256(F) + 1));
    }

    function _bundleWfTCount(Ctx memory c, bytes32 wf, uint256 count) internal returns (ReportLib.Bundle memory) {
        return _bundle(_rawWf(c, wf), _firstN(count));
    }

    function _rawWf(Ctx memory c, bytes32 wf) internal returns (bytes memory) {
        return _raw(
            keccak256(abi.encode("e", ++seq)), DON, CFG, wf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp),
            _report(c.r, c.output, c.pr)
        );
    }

    /// @dev every roster key signs; any bitmap is then a subset, for fuzz cases that vary the claimed set.
    function _bundleWfAll(Ctx memory c, bytes32 wf) internal returns (ReportLib.Bundle memory) {
        bytes memory raw = _raw(
            keccak256(abi.encode("e", ++seq)), DON, CFG, wf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp),
            _report(c.r, c.output, c.pr)
        );
        return _bundle(raw, keys);
    }

    function _status(bytes32 id) internal view returns (InferenceHub.Status) {
        return hub.requestOf(id).status;
    }

    // ---- request (HUB-R) ---------------------------------------------------------------------------------------------------
    function _reqFails(InferenceHub.RequestParams memory p, uint8 why) internal {
        token.mint(requester, uint256(p.unitPrice) * p.maxUnits);
        vm.startPrank(requester);
        token.approve(address(hub), type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, why));
        hub.request(p);
        vm.stopPrank();
    }

    function test_request_validation() public {
        InferenceHub.RequestParams memory p = _params();
        p.tier = 3;
        _reqFails(p, CIF_REQ_TIER);
        p = _params();
        p.tier = 0;
        _reqFails(p, CIF_REQ_TIER);
        p = _params();
        p.k = 0;
        _reqFails(p, CIF_REQ_K);
        p = _params();
        p.k = 2; // tier 1 needs k == 1
        _reqFails(p, CIF_REQ_K);
        p = _params();
        p.modelRoot = 0;
        _reqFails(p, CIF_REQ_EMPTY_COMMITMENT);
        p = _params();
        p.queryCommitment = 0;
        _reqFails(p, CIF_REQ_EMPTY_COMMITMENT);
        p = _params();
        p.paramsDigest = 0;
        _reqFails(p, CIF_REQ_EMPTY_COMMITMENT);
        p = _params();
        p.maxUnits = 0;
        _reqFails(p, CIF_REQ_PRICE);
        p = _params();
        p.unitPrice = 0;
        _reqFails(p, CIF_REQ_PRICE);
        p = _params();
        p.deadline = uint64(block.timestamp);
        _reqFails(p, CIF_REQ_DEADLINE);
        p = _params();
        p.deadline = uint64(block.timestamp + 30 days + 1);
        _reqFails(p, CIF_REQ_DEADLINE);
        p = _params();
        p.finalityWindow = 7 days + 1;
        _reqFails(p, CIF_REQ_FINALITY_WINDOW);
        p = _params();
        p.callbackGas = 2_000_001;
        _reqFails(p, CIF_REQ_CALLBACK_GAS);
        p = _params();
        p.tier = 2;
        p.k = 5; // roster has 4
        _reqFails(p, CIF_REQ_K_OVER_ROSTER);
    }

    function test_request_boundaries_accepted() public {
        InferenceHub.RequestParams memory p = _params();
        p.deadline = uint64(block.timestamp + 30 days);
        p.finalityWindow = 7 days;
        p.callbackGas = 2_000_000;
        p.tier = 2;
        p.k = 4;
        bytes32 id = _ask(requester, p);
        assertEq(uint8(_status(id)), uint8(InferenceHub.Status.Open));
        assertEq(token.balanceOf(address(hub)), 10_000);
    }

    function test_request_callback_defaults_to_requester_and_nonces_differ() public {
        InferenceHub.RequestParams memory p = _params();
        bytes32 a = _ask(requester, p);
        bytes32 b = _ask(requester, p);
        assertTrue(a != b);
        assertEq(hub.requestOf(a).p.callback, requester);
        assertEq(a, CifTypes.requestId(address(hub), requester, 0));
        assertEq(hub.nonces(requester), 2);
    }

    function test_request_needs_live_registry() public {
        vm.warp(block.timestamp + 31 days); // genesis window is 30 days past validFrom + 1 day
        InferenceHub.RequestParams memory p = _params();
        p.deadline = uint64(block.timestamp + 1 days);
        token.mint(requester, 10_000);
        vm.startPrank(requester);
        token.approve(address(hub), type(uint256).max);
        vm.expectRevert(InferenceHub.RegistryNotLive.selector);
        hub.request(p);
        vm.stopPrank();
    }

    function test_request_refuses_fee_on_transfer_and_false_returning_tokens() public {
        FeeToken ft = new FeeToken();
        InferenceHub h2 = new InferenceHub(IERC20Min(address(ft)), reg, address(fwd), wfOwner, true, treasury, 0, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        ft.mint(requester, 10_000);
        InferenceHub.RequestParams memory p = _params();
        vm.startPrank(requester);
        ft.approve(address(h2), type(uint256).max);
        vm.expectRevert(InferenceHub.TokenMisbehaved.selector);
        h2.request(p);
        vm.stopPrank();

        FalseToken bt = new FalseToken();
        InferenceHub h3 = new InferenceHub(IERC20Min(address(bt)), reg, address(fwd), wfOwner, true, treasury, 0, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        bt.mint(requester, 10_000);
        vm.startPrank(requester);
        bt.approve(address(h3), type(uint256).max);
        vm.expectRevert(InferenceHub.TokenMisbehaved.selector);
        h3.request(p);
        vm.stopPrank();
    }

    function test_constructor_rules() public {
        vm.expectRevert(InferenceHub.NoEntrypoint.selector);
        new InferenceHub(IERC20Min(address(token)), reg, address(0), wfOwner, false, treasury, 0, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        vm.expectRevert(InferenceHub.NoWorkflowOwner.selector);
        new InferenceHub(IERC20Min(address(token)), reg, address(fwd), address(0), true, treasury, 0, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        vm.expectRevert(InferenceHub.BadFee.selector);
        new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 1001, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        vm.expectRevert(InferenceHub.BadFee.selector);
        new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, address(0), 1, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, address(0), 0, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
    }

    // ---- settle: every leg (HUB-S) -------------------------------------------------------------------------------------------
    function test_settle_happy_records_result() public {
        Ctx memory c = _ctx();
        _ok(c);
        IInferenceConsumer.Result memory res = hub.resultOf(c.id);
        assertEq(res.requestId, c.id);
        assertEq(res.modelRoot, model.modelRoot);
        assertEq(res.anchorDigest, reg.head().digest);
        assertEq(res.receiptDigest, CifTypes.receiptDigest(c.r));
        assertEq(res.units, 400);
        assertTrue(res.final_);
    }

    function test_settle_wrong_kind_and_deployment() public {
        Ctx memory c = _ctx();
        ReportLib.Bundle memory b = _bundleFor(c);
        // kind 1 in the first word of the payload
        InferenceHub.ReceiptReport memory rr =
            InferenceHub.ReceiptReport({kind: CifTypes.KIND_ANCHOR, receipt: c.r, output: c.output, proofs: c.pr, payees: bytes("")});
        bytes memory raw = _wrap(abi.encode(rr), keccak256("k"));
        b = _bundle(raw, _firstF1());
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_KIND));
        hub.settle(b);

        c.r.chainId = block.chainid + 1;
        _bad(c, CIF_REC_DEPLOYMENT);
        c.r.chainId = block.chainid;
        c.r.hub = address(0x1234);
        _bad(c, CIF_REC_DEPLOYMENT);
    }

    function test_settle_unknown_and_twice_and_expired() public {
        Ctx memory c = _ctx();
        Ctx memory u = _ctx();
        u.r.requestId = keccak256("no such request");
        ReportLib.Bundle memory bu = _bundleFor(u);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.UnknownRequest.selector, u.r.requestId));
        hub.settle(bu);

        _ok(c);
        ReportLib.Bundle memory again = _bundleFor(c);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, c.id, InferenceHub.Status.Settled));
        hub.settle(again);

        Ctx memory d = _ctx();
        ReportLib.Bundle memory late = _bundleFor(d);
        vm.warp(d.p.deadline + 1);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.PastDeadline.selector, d.p.deadline));
        hub.settle(late);
    }

    function test_settle_anchor_legs() public {
        Ctx memory c = _ctx();
        c.r.anchorDigest = keccak256("not the digest");
        _bad(c, CIF_REC_ANCHOR_DIGEST);
        c = _ctx();
        c.r.anchorSequence = 7;
        ReportLib.Bundle memory b = _bundleFor(c);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.UnknownAnchor.selector, uint64(7)));
        hub.settle(b);

        c = _ctx();
        c.r.executedAt = uint64(block.timestamp + 1);
        _bad(c, CIF_REC_IN_THE_FUTURE);
        c = _ctx();
        c.r.executedAt = uint64(block.timestamp - 2 hours);
        _bad(c, CIF_REC_TOO_OLD);
        c = _ctx();
        c.r.executedAt = reg.head().validFrom - 1;
        _bad(c, CIF_REC_OUTSIDE_ANCHOR_WINDOW);
    }

    function test_settle_anchor_lag_and_old_set_after_publication() public {
        InferenceHub.RequestParams memory p = _params();
        Ctx memory c = _ctxWith(p);
        // publish set 2 under the same roster (direct mode)
        _publish2();
        _bad(c, CIF_REC_ANCHOR_LAG); // receipt names sequence 1, head is 2, lag allowed 0
        p.maxAnchorLag = 1;
        Ctx memory d = _ctxWith(p);
        d.r.anchorSequence = 1;
        d.r.anchorDigest = reg.recordAt(1).digest;
        _ok(d); // set 1 is one behind the head: allowed, and it is checked against set 1's own tables
        assertEq(hub.resultOf(d.id).anchorSequence, 1);
        // a receipt naming set 2 settles
        p.maxAnchorLag = 0;
        Ctx memory e = _ctxWith(p);
        e.r = _receipt(e.id, p, e.output, 400, 1);
        assertEq(e.r.anchorSequence, 2);
        _ok(e);
    }

    function _publish2() internal {
        CifTypes.AnchorBody memory b = _body(2, reg.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        _publishBody(b);
    }

    function _publishBody(CifTypes.AnchorBody memory b) internal {
        (, bytes32[] memory wp) = _two(CifTypes.verifierLeaf(anchorLeaf), CifTypes.verifierLeaf(apprLeaf));
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR,
                chainId: block.chainid,
                registry: address(reg),
                body: b,
                workflow: anchorLeaf,
                workflowPath: wp
            })
        );
        ReportLib.Bundle memory x = _bundle(
            _raw(keccak256(abi.encode("a", b.sequence)), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload),
            _firstF1()
        );
        ReportLib.Bundle memory e;
        e.sigs = new bytes[](0);
        reg.publish(x, e);
    }

    function test_settle_workflow_legs() public {
        // signed header names a different workflow than the leaf
        Ctx memory c = _ctx();
        ReportLib.Bundle memory b = _bundleWf(c, keccak256("another workflow"));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_WORKFLOW_NOT_LISTED));
        hub.settle(b);
        // the anchor-publisher workflow may not produce receipts
        c = _ctx();
        c.pr.workflow = anchorLeaf;
        b = _bundleWf(c, anchorWf);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_WORKFLOW_NOT_LISTED));
        hub.settle(b);
        // leaf validity window elapsed
        c = _ctx();
        c.pr.workflow.validUntil = uint64(block.timestamp);
        _bad(c, CIF_REC_WORKFLOW_NOT_LISTED);
        // the leaf is the listed one but the path leads elsewhere
        c = _ctx();
        c.pr.workflowPath = new bytes32[](0);
        _bad(c, CIF_REC_WORKFLOW_PROOF);
        c = _ctx();
        c.pr.workflowPath[0] = keccak256("sibling");
        _bad(c, CIF_REC_WORKFLOW_PROOF);
        // a leaf the root does not commit to (same sha, different validity)
        c = _ctx();
        c.pr.workflow.validFrom = 5;
        _bad(c, CIF_REC_WORKFLOW_PROOF);
    }

    function test_settle_weights_legs() public {
        Ctx memory c = _ctx();
        c.r.modelRoot = keccak256("other model");
        _bad(c, CIF_REC_MODEL_ROOT);
        c = _ctx();
        c.pr.model.modelRoot = keccak256("other model");
        _bad(c, CIF_REC_MODEL_ROOT);
        c = _ctx();
        c.r.manifestDigest = keccak256("other manifest");
        _bad(c, CIF_REC_MANIFEST_DIGEST);
        c = _ctx();
        c.pr.model.manifestVersion = 4; // a leaf the models root does not commit to
        _bad(c, CIF_REC_MODEL_PROOF);
        c = _ctx();
        c.pr.model.ownerKey = address(0xBEEF);
        _bad(c, CIF_REC_MODEL_PROOF);
        c = _ctx();
        c.pr.modelPath[0] = bytes32(uint256(1));
        _bad(c, CIF_REC_MODEL_PROOF);
        c = _ctx();
        c.pr.modelPath = new bytes32[](0);
        _bad(c, CIF_REC_MODEL_PROOF);

        c = _ctx();
        c.r.runtimeClass = keccak256("other class");
        _bad(c, CIF_REC_RUNTIME_CLASS);
        c = _ctx();
        c.pr.runtime.imageSha256 = keccak256("other image");
        _bad(c, CIF_REC_RUNTIME_PROOF);
        c = _ctx();
        c.pr.runtime.status = CifTypes.STATUS_REVOKED;
        _bad(c, CIF_REC_RUNTIME_CLASS_NOT_ADMITTED);
        c = _ctx();
        c.pr.runtimePath = new bytes32[](1);
        _bad(c, CIF_REC_RUNTIME_PROOF);
    }

    function test_settle_window_and_age_boundaries() public {
        // exactly maxReceiptAge old is accepted; one second older is not
        Ctx memory c = _ctx();
        c.r.executedAt = uint64(block.timestamp - 1 hours);
        _ok(c);
        c = _ctx();
        c.r.executedAt = uint64(block.timestamp - 1 hours - 1);
        _bad(c, CIF_REC_TOO_OLD);
        // executed exactly when the governing set expires: outside its window (the interval is half-open). The request is
        // made just before the set ends, with a deadline at its end, so the receipt can still be presented.
        uint64 end = reg.head().validUntil;
        vm.warp(end - 10);
        Ctx memory d = _ctxWith(_params2(end));
        vm.warp(end);
        d.r.executedAt = end;
        _bad(d, CIF_REC_OUTSIDE_ANCHOR_WINDOW);
    }

    function _params2(uint64 deadline) internal view returns (InferenceHub.RequestParams memory p) {
        p = _params();
        p.deadline = deadline;
    }

    function test_settle_after_rotation_pays_and_authenticates_by_the_receipts_own_roster() public {
        // set 2 rotates the oracle roster; a receipt that names set 1 (lag 1) is still signed by, and pays, the OLD roster
        InferenceHub.RequestParams memory p = _params();
        p.maxAnchorLag = 1;
        Ctx memory c = _ctxWith(p);
        uint256[] memory oldKeys = _firstF1();
        address[] memory oldRoster = roster;
        uint256[] memory nk = new uint256[](4);
        address[] memory nr = new address[](4);
        for (uint256 i = 0; i < 4; ++i) {
            nk[i] = uint256(keccak256(abi.encode("cif15 test key", uint256(3), i)));
            nr[i] = vm.addr(nk[i]);
        }
        CifTypes.AnchorBody memory b = _body(2, reg.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        b.roster = nr;
        b.configVersion = CFG + 1;
        _rotate(b, nk);
        assertEq(reg.headSequence(), 2);
        // receipt under set 1, signed by the old roster under the old config: accepted and the old roster is paid
        c.r.anchorSequence = 1;
        c.r.anchorDigest = reg.recordAt(1).digest;
        c.r.attesterBitmap = 0x2;
        bytes memory raw = _wrap(_report(c.r, c.output, c.pr), keccak256("old"));
        hub.settle(_bundle(raw, oldKeys));
        assertEq(hub.claimable(oldRoster[1]) > 0, true);
        assertEq(hub.claimable(nr[1]), 0);
        // the same signers cannot authenticate a receipt that names the new set
        Ctx memory d = _ctxWith(_params());
        assertEq(d.r.anchorSequence, 2);
        bytes memory raw2 = _wrap(_report(d.r, d.output, d.pr), keccak256("new-by-old"));
        ReportLib.Bundle memory bad = _bundle(raw2, oldKeys);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.WrongDon.selector, DON, CFG));
        hub.settle(bad);
    }

    function _rotate(CifTypes.AnchorBody memory b, uint256[] memory newKeys) internal {
        (, bytes32[] memory wp) = _two(CifTypes.verifierLeaf(anchorLeaf), CifTypes.verifierLeaf(apprLeaf));
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: wp
            })
        );
        uint256[] memory two = new uint256[](2);
        two[0] = newKeys[0];
        two[1] = newKeys[1];
        ReportLib.Bundle memory prev = _bundle(
            _raw(keccak256("rp"), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload), _firstF1()
        );
        ReportLib.Bundle memory nxt = _bundle(
            _raw(keccak256("rn"), DON, b.configVersion, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload), two
        );
        reg.publish(prev, nxt);
    }

    function test_settle_requested_runtime_class_must_match() public {
        InferenceHub.RequestParams memory p = _params();
        p.runtimeClass = keccak256("a different measured stack");
        Ctx memory c = _ctxWith(p);
        _bad(c, CIF_REC_RUNTIME_CLASS_NOT_ASKED);
        p.runtimeClass = runtime.runtimeClass;
        _ok(_ctxWith(p));
    }

    function test_revoked_runtime_in_new_set_blocks_head_but_not_pinned_old_set() public {
        InferenceHub.RequestParams memory p = _params();
        p.maxAnchorLag = 1;
        Ctx memory old = _ctxWith(p); // asked now, receipt will name set 1
        runtime.status = CifTypes.STATUS_REVOKED;
        _publish2(); // set 2 lists the runtime class as revoked
        // a receipt under set 2 cannot present an admitted leaf: the root commits to the revoked one
        Ctx memory c = _ctxWith(p);
        assertEq(c.r.anchorSequence, 2);
        c.pr.runtime.status = CifTypes.STATUS_ADMITTED;
        _bad(c, CIF_REC_RUNTIME_PROOF);
        c = _ctxWith(p);
        _bad(c, CIF_REC_RUNTIME_CLASS_NOT_ADMITTED); // presenting the revoked leaf honestly
        // the receipt for set 1 (lag 1, class admitted then) still settles: a consumer that wants zero tolerance asks lag 0
        old.pr.runtime.status = CifTypes.STATUS_ADMITTED;
        _ok(old);
    }

    function test_settle_tier_legs() public {
        Ctx memory c = _ctx();
        c.r.tier = 2;
        _bad(c, CIF_REC_TIER);
        c = _ctx();
        c.r.k = 2;
        _bad(c, CIF_REC_TIER);
        c = _ctx();
        c.r.attesterBitmap = 0x10; // index 4 on a roster of 4
        _bad(c, CIF_REC_ATTESTER_OUTSIDE_ROSTER);
        c = _ctx();
        c.r.attesterBitmap = 0x3; // tier 1 with two attesters
        _bad(c, CIF_REC_T1_ONE_ATTESTER);
        c = _ctx();
        c.r.attesterBitmap = 0;
        _bad(c, CIF_REC_T1_ONE_ATTESTER);
    }

    function test_settle_tier2_threshold_has_t_floor() public {
        // r40: direct mode requires t = (n + f) / 2 + 1 (n = 4, f = 1 here, so 3) whatever k the consumer asked; k can
        // only raise the bar. A receipt that would have settled under the old f+1 floor is refused.
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = 1;
        Ctx memory c = _ctxWith(p);
        c.r.attesterBitmap = 0x5; // two attesters: f+1, and now one short of t
        _badT(c, CIF_REC_TOO_FEW_ATTESTERS);
        c.r.attesterBitmap = 0x7;
        _okT(c);

        p.k = 3; // k above t still governs
        Ctx memory d = _ctxWith(p);
        d.r.attesterBitmap = 0x5;
        _badT(d, CIF_REC_TOO_FEW_ATTESTERS);
        d.r.attesterBitmap = 0x7;
        _okT(d);
        assertEq(hub.resultOf(d.id).attesterBitmap, 7);
    }

    function test_settle_tier2_floor_is_the_uniqueness_bound_beyond_three_f_plus_one() public {
        // r40: the registry accepts any n > 3f. Prevention needs two t-sets to share f + 1 members, so the floor
        // is (n + f) / 2 + 1: at n = 5, f = 1 that is 4, not 2f + 1 = 3. Three signatures are refused, four settle.
        _deployAllN(5, true, true, 100);
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = 2;
        Ctx memory c = _ctxWith(p);
        c.r.attesterBitmap = 0x7;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_TOO_FEW_ATTESTERS));
        hub.settle(_bundleWfTCount(c, apprWf, 3));
        c.r.attesterBitmap = 0xF;
        hub.settle(_bundleWfTCount(c, apprWf, 4));
        assertEq(hub.resultOf(c.id).attesterBitmap, 15);
    }

    /// r69 (V20-O7): evidence authenticates with f + 1 signatures per side in either mode, and the hub never applies the
    /// tier-2 floor to it. From n = 3f + 3 the f + 1 members outside a settled tier-2 receipt's t signers can taint it
    /// with a conflicting receipt, and nobody is slashed. Here n = 6, f = 1, t = 4.
    function test_tier2_floor_leaves_disjoint_evidence_open_from_n_equal_3f_plus_3() public {
        _deployAllN(6, true, true, 100);
        _bondEach(5_000);
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = 2;
        Ctx memory c = _ctxWith(p);
        c.r.attesterBitmap = 0xF;
        hub.settle(_bundleWfTCount(c, apprWf, 4));
        uint256[] memory outside = new uint256[](2);
        outside[0] = keys[4];
        outside[1] = keys[5];
        (ReportLib.Bundle memory a,) = _pairAt(c, 1, CFG, _firstN(4));
        (, ReportLib.Bundle memory b) = _pairAt(c, 1, CFG, outside);
        hub.reportEquivocation(a, b);
        assertTrue(hub.requestOf(c.id).tainted, "two members outside the four signers taint the receipt");
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.bondOf(roster[i]), 5_000, "nobody is slashed");
    }

    /// r69 (V20-O7): below n = 3f + 3, any f + 1 members include one of a settled tier-2 receipt's t signers. A first
    /// report may pair the conflicting bundle with f + 1 of the receipt's signatures that leave that member out: it taints
    /// the receipt and slashes nobody. The whole receipt against the same bundle then proves the member signed both, and
    /// anyone may file it later. Here n = 4, f = 1, t = 3.
    function test_tier2_evidence_below_n_equal_3f_plus_3_exposes_a_signer_of_both() public {
        _bondEach(5_000);
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = 2;
        Ctx memory c = _ctxWith(p);
        c.r.attesterBitmap = 0x7;
        hub.settle(_bundleWfTCount(c, apprWf, 3));
        uint256[] memory last2 = new uint256[](2);
        last2[0] = keys[2];
        last2[1] = keys[3];
        (ReportLib.Bundle memory part,) = _pairAt(c, 1, CFG, _firstF1());
        (ReportLib.Bundle memory whole,) = _pairAt(c, 1, CFG, _firstN(3));
        (, ReportLib.Bundle memory b) = _pairAt(c, 1, CFG, last2);
        hub.reportEquivocation(part, b);
        assertTrue(hub.requestOf(c.id).tainted, "the first report taints the receipt");
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.bondOf(roster[i]), 5_000, "and slashes nobody");
        hub.reportEquivocation(whole, b);
        assertEq(bond.bondOf(roster[2]), 0, "the whole receipt exposes the member that signed both");
        assertEq(bond.bondOf(roster[0]) + bond.bondOf(roster[1]) + bond.bondOf(roster[3]), 15_000);
    }

    function _bondEach(uint256 amount) internal {
        for (uint256 i = 0; i < roster.length; ++i) {
            token.mint(roster[i], amount);
            vm.startPrank(roster[i]);
            token.approve(address(bond), type(uint256).max);
            bond.deposit(amount);
            vm.stopPrank();
        }
    }

    function test_measure_tier2_settle_one_call() public {
        // r40 gas row: one tier-2 direct settle carrying t = 2f+1 signatures (f=1 here).
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = 2;
        Ctx memory c = _ctxWith(p);
        c.r.attesterBitmap = 0x7;
        _okT(c);
    }

    function test_settle_refuses_a_claimed_attester_who_did_not_sign() public {
        // r40: without this, a receipt signed by f+1 could claim t attesters and defeat the tier-2 floor.
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = 1;
        Ctx memory c = _ctxWith(p);
        c.r.attesterBitmap = 0x7; // claims three
        ReportLib.Bundle memory b = _bundleWf(c, apprWf); // two signatures
        vm.expectRevert(InferenceHub.AttesterDidNotSign.selector);
        hub.settle(b);
    }

    function test_settle_binding_legs() public {
        Ctx memory c = _ctx();
        c.r.queryCommitment = keccak256("another query");
        _bad(c, CIF_REC_QUERY_COMMITMENT);
        c = _ctx();
        c.r.recipientsDigest = keccak256("other enclave keys");
        _bad(c, CIF_REC_RECIPIENTS);
        c = _ctx();
        c.r.paramsDigest = keccak256("temperature=1.0");
        _bad(c, CIF_REC_PARAMETERS);
        c = _ctx();
        c.r.units = 1001;
        _bad(c, CIF_REC_UNITS_OVER_CAP);
        c = _ctx();
        c.output = bytes("reject"); // not the committed answer
        _bad(c, CIF_REC_OUTPUT_COMMITMENT);
        c = _ctx();
        c.output = new bytes(8193);
        c.r.outputCommitment = CifTypes.outputCommitment(c.id, c.output);
        _bad(c, CIF_REC_OUTPUT_TOO_LONG);
        c = _ctx();
        c.r.outputCommitment = CifTypes.outputCommitment(keccak256("another request"), c.output);
        _bad(c, CIF_REC_OUTPUT_COMMITMENT);
    }

    function test_settle_hidden_output_request() public {
        InferenceHub.RequestParams memory p = _params();
        p.revealOutput = false;
        Ctx memory c = _ctxWith(p);
        c.output = bytes("leak");
        _bad(c, CIF_REC_UNREQUESTED_OUTPUT);
        c.output = bytes("");
        c.r.outputCommitment = keccak256("sealed answer under the enclave key");
        _ok(c);
        assertEq(hub.resultOf(c.id).outputCommitment, c.r.outputCommitment);
    }

    // ---- direct-mode authentication (HUB-S11) -------------------------------------------------------------------------------
    function test_direct_auth_failures() public {
        Ctx memory c = _ctx();
        bytes memory raw = _raw(keccak256("w1"), DON + 1, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), _report(c.r, c.output, c.pr));
        ReportLib.Bundle memory b = _bundle(raw, _firstF1());
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.WrongDon.selector, DON + 1, CFG));
        hub.settle(b);

        uint256[] memory one = new uint256[](1);
        one[0] = keys[0];
        raw = _raw(keccak256("w2"), DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), _report(c.r, c.output, c.pr));
        b = _bundle(raw, one);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.TooFewSigners.selector, uint256(1), uint256(2)));
        hub.settle(b);

        uint256 stranger = uint256(keccak256("stranger"));
        uint256[] memory who = new uint256[](2);
        who[0] = keys[0];
        who[1] = stranger;
        b = _bundle(raw, who);
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ForeignSigner.selector, vm.addr(stranger)));
        hub.settle(b);
    }

    function test_direct_settlement_disabled_when_forwarder_only() public {
        InferenceHub fOnly = new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, false, treasury, 0, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        Ctx memory c = _ctx();
        ReportLib.Bundle memory b = _bundleFor(c);
        vm.expectRevert(InferenceHub.DirectDisabled.selector);
        fOnly.settle(b);
    }

    function test_forwarder_only_entrypoint_checks() public {
        Ctx memory c = _ctx();
        bytes memory payload = _report(c.r, c.output, c.pr);
        bytes memory md = new bytes(64);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotForwarder.selector, address(this)));
        hub.onReport(md, payload);
    }

    function _viaForwarder(Ctx memory c, address owner, bool expectOk) internal {
        bytes memory raw = _raw(
            keccak256(abi.encode("f", ++seq)), DON, CFG, apprWf, WF_NAME, owner, bytes2(0), uint32(block.timestamp),
            _report(c.r, c.output, c.pr)
        );
        bytes memory ctx = abi.encode("c");
        vm.expectEmit(true, false, false, true, address(fwd));
        emit ReportProcessedEvt.ReportProcessed(address(hub), bytes32(0), bytes2(0), expectOk);
        fwd.report(address(hub), raw, ctx, _sigs(raw, ctx, _firstF1()));
    }

    function test_forwarder_wrong_owner_leaves_request_open() public {
        Ctx memory c = _ctx();
        _viaForwarder(c, address(0xBAD), false);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Open));
        _viaForwarder(c, wfOwner, true);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Settled));
    }

    // ---- replay across deployments (the report is replayable on other chains and after a revert) ----------------------------------
    function test_report_replay_other_chain_other_hub_and_twice() public {
        Ctx memory c = _ctx();
        ReportLib.Bundle memory b = _bundleFor(c);
        hub.settle(b);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, c.id, InferenceHub.Status.Settled));
        hub.settle(b);

        InferenceHub h2 = new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_DEPLOYMENT));
        h2.settle(b);

        Ctx memory d = _ctx();
        ReportLib.Bundle memory bd = _bundleFor(d);
        vm.chainId(block.chainid + 1);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_DEPLOYMENT));
        hub.settle(bd);
    }

    function testFuzz_any_single_byte_flip_of_a_signed_report_reverts(uint256 pos, uint8 mask) public {
        vm.assume(mask != 0);
        Ctx memory c = _ctx();
        ReportLib.Bundle memory b = _bundleFor(c);
        pos = bound(pos, 0, b.rawReport.length - 1);
        b.rawReport[pos] = bytes1(uint8(b.rawReport[pos]) ^ mask);
        vm.expectRevert();
        hub.settle(b);
    }

    // ---- money (HUB-M) ------------------------------------------------------------------------------------------------------------
    function testFuzz_settlement_conserves_escrow(uint32 units, uint8 bitmapSeed, uint16 feeSeed) public {
        uint16 fee = feeSeed % 1001;
        hub = new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, fee, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = 2;
        units = uint32(bound(units, 0, p.maxUnits));
        uint32 bitmap = uint32(bound(bitmapSeed, 1, 15));
        while (CifTypesPop.pop(bitmap) < 2 * uint256(F) + 1) bitmap = bitmap % 15 + 1;
        bytes32 id = _ask(requester, p);
        Ctx memory c;
        c.p = p;
        c.id = id;
        c.output = bytes("approve");
        c.r = _receipt(id, p, c.output, units, bitmap);
        c.pr = _proofs();
        hub.settle(_bundleWfAll(c, apprWf));

        uint256 charge = uint256(p.unitPrice) * units;
        uint256 escrow = uint256(p.unitPrice) * p.maxUnits;
        uint256 sum = hub.claimable(treasury) + hub.claimable(requester);
        for (uint256 i = 0; i < roster.length; ++i) sum += hub.claimable(roster[i]);
        assertEq(sum, escrow, "credits sum to escrow");
        assertEq(hub.claimable(requester), escrow - charge, "refund is the unspent escrow");
        assertEq(hub.claimable(treasury), charge * fee / 10_000, "fee");
        assertEq(token.balanceOf(address(hub)), escrow, "tokens held");

        // equal shares, remainder to the lowest attester index
        uint256 payout = charge - charge * fee / 10_000;
        uint256 n = CifTypesPop.pop(bitmap);
        bool first = true;
        for (uint256 i = 0; i < 4; ++i) {
            if ((bitmap >> i) & 1 == 0) {
                assertEq(hub.claimable(roster[i]), 0, "abstainer paid");
                continue;
            }
            assertEq(hub.claimable(roster[i]), payout / n + (first ? payout % n : 0));
            first = false;
        }
    }

    function test_withdraw_pays_once() public {
        Ctx memory c = _ctx();
        _ok(c);
        vm.prank(requester);
        uint256 got = hub.withdraw(requester);
        assertEq(got, 6000);
        assertEq(token.balanceOf(requester), 6000);
        vm.prank(requester);
        vm.expectRevert(InferenceHub.NothingToWithdraw.selector);
        hub.withdraw(requester);
        vm.prank(address(0x9999));
        vm.expectRevert(InferenceHub.NothingToWithdraw.selector);
        hub.withdraw(address(0x9999));
    }

    function test_refund_after_deadline_only() public {
        Ctx memory c = _ctx();
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotYetExpired.selector, c.p.deadline));
        hub.refund(c.id);
        vm.warp(c.p.deadline); // the deadline second itself is still inside
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotYetExpired.selector, c.p.deadline));
        hub.refund(c.id);
        vm.warp(c.p.deadline + 1);
        hub.refund(c.id);
        assertEq(hub.claimable(requester), 10_000);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Expired));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, c.id, InferenceHub.Status.Expired));
        hub.refund(c.id);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.UnknownRequest.selector, bytes32(uint256(5))));
        hub.refund(bytes32(uint256(5)));
    }

    function test_refund_after_settlement_is_closed_and_settlement_after_refund_is_closed() public {
        Ctx memory c = _ctx();
        _ok(c);
        vm.warp(c.p.deadline + 1);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, c.id, InferenceHub.Status.Settled));
        hub.refund(c.id);

        Ctx memory d = _ctx();
        ReportLib.Bundle memory b = _bundleFor(d);
        vm.warp(d.p.deadline + 1);
        hub.refund(d.id);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, d.id, InferenceHub.Status.Expired));
        hub.settle(b);
    }

    // ---- delivery (HUB-D) -----------------------------------------------------------------------------------------------------------
    function _consumerCtx(RecordingConsumer cons, uint32 gas, uint64 window) internal returns (Ctx memory c) {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = gas;
        p.finalityWindow = window;
        token.mint(address(cons), 10_000);
        cons.approveToken(token, address(hub), type(uint256).max);
        c.p = p;
        c.id = cons.ask(hub, p);
        c.output = bytes("approve");
        c.r = _receipt(c.id, p, c.output, 400, 1);
        c.pr = _proofs();
    }

    function test_callback_revert_does_not_block_settlement() public {
        RecordingConsumer cons = new RecordingConsumer();
        cons.set(true, false);
        Ctx memory c = _consumerCtx(cons, 300_000, 0);
        ReportLib.Bundle memory b = _bundleFor(c);
        vm.expectEmit(true, false, false, false, address(hub));
        emit InferenceHub.CallbackFailed(c.id);
        hub.settle(b);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Settled));
        assertEq(cons.calls(), 0);
        assertEq(hub.resultOf(c.id).units, 400); // still readable
    }

    function test_callback_gas_burner_cannot_exceed_its_allowance() public {
        RecordingConsumer cons = new RecordingConsumer();
        cons.set(false, true);
        Ctx memory c = _consumerCtx(cons, 100_000, 0);
        ReportLib.Bundle memory b = _bundleFor(c);
        uint256 g = gasleft();
        hub.settle(b);
        uint256 used = g - gasleft();
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Settled));
        assertLt(used, 1_100_000); // settlement plus at most the 100k allowance
    }

    function test_callback_gas_starvation_reverts_the_settlement() public {
        RecordingConsumer cons = new RecordingConsumer();
        Ctx memory c = _consumerCtx(cons, 300_000, 0);
        ReportLib.Bundle memory b = _bundleFor(c);
        (bool ok,) = address(hub).call{gas: 420_000}(abi.encodeCall(InferenceHub.settle, (b)));
        assertFalse(ok, "starved relay must not settle");
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Open));
        hub.settle(b);
        assertEq(cons.calls(), 1);
    }

    function test_callback_reentrancy_is_locked_out() public {
        ReentrantConsumer rc = new ReentrantConsumer();
        rc.setHub(hub);
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 300_000;
        token.mint(address(rc), 10_000);
        bytes32 id = rc.ask(p, token);
        Ctx memory c;
        c.p = p;
        c.id = id;
        c.output = bytes("approve");
        c.r = _receipt(id, p, c.output, 400, 1);
        c.pr = _proofs();
        ReportLib.Bundle memory b = _bundleFor(c);
        // the callback's inner refund() meets the hub's lock and reverts: the callback fails, the settlement stands
        vm.expectEmit(true, false, false, false, address(hub));
        emit InferenceHub.CallbackFailed(id);
        hub.settle(b);
        assertEq(uint8(_status(id)), uint8(InferenceHub.Status.Settled));
        assertFalse(rc.reentered());
    }

    function test_finality_window_and_finalize() public {
        RecordingConsumer cons = new RecordingConsumer();
        Ctx memory c = _consumerCtx(cons, 300_000, 1 hours);
        _ok(c);
        assertFalse(hub.resultOf(c.id).final_);
        assertFalse(hub.isFinal(c.id));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.FinalityPending.selector, uint64(block.timestamp + 1 hours)));
        hub.finalize(c.id);
        vm.warp(block.timestamp + 1 hours);
        assertTrue(hub.isFinal(c.id));
        hub.finalize(c.id);
        assertTrue(hub.resultOf(c.id).final_);
        assertEq(cons.finals(), 1);
        vm.expectRevert(InferenceHub.AlreadyFinal.selector);
        hub.finalize(c.id);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, bytes32(uint256(9))));
        hub.finalize(bytes32(uint256(9)));
    }

    // ---- evidence (HUB-E) ------------------------------------------------------------------------------------------------------------
    function _two2(Ctx memory c) internal returns (ReportLib.Bundle memory a, ReportLib.Bundle memory b) {
        a = _bundleFor(c);
        Ctx memory alt = Ctx({id: c.id, p: c.p, r: c.r, output: bytes("reject"), pr: c.pr});
        alt.r.outputCommitment = CifTypes.outputCommitment(c.id, alt.output);
        b = _bundleFor(alt);
    }

    function test_equivocation_voids_open_request_and_refunds() public {
        Ctx memory c = _ctx();
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _two2(c);
        hub.reportEquivocation(a, b);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
        assertEq(hub.claimable(requester), 10_000);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, c.id, InferenceHub.Status.Voided));
        hub.settle(a);
        // v16: evidence stays admissible after the request was consumed, and a repeat must not pay the refund twice
        hub.reportEquivocation(a, b);
        assertEq(hub.claimable(requester), 10_000);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
    }

    function test_equivocation_taints_settled_request_and_blocks_finality() public {
        RecordingConsumer cons = new RecordingConsumer();
        Ctx memory c = _consumerCtx(cons, 300_000, 1 hours);
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _two2(c);
        hub.settle(a);
        hub.reportEquivocation(a, b);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Settled));
        assertTrue(hub.requestOf(c.id).tainted);
        vm.warp(block.timestamp + 2 hours);
        assertFalse(hub.isFinal(c.id));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, c.id));
        hub.finalize(c.id);
        assertFalse(hub.resultOf(c.id).final_);
    }

    // HUB-E1: "both payloads are receipts". A payload whose kind byte says anything else is not evidence, even when it
    // decodes to a conflicting receipt struct and carries a real quorum.
    function test_equivocation_both_payloads_must_be_receipts() public {
        Ctx memory c = _ctx();
        (ReportLib.Bundle memory x, ReportLib.Bundle memory y) = _two2(c);
        Ctx memory alt = Ctx({id: c.id, p: c.p, r: c.r, output: bytes("reject"), pr: c.pr});
        alt.r.outputCommitment = CifTypes.outputCommitment(c.id, alt.output);
        bytes memory notReceipt = abi.encode(
            InferenceHub.ReceiptReport({kind: CifTypes.KIND_ANCHOR, receipt: alt.r, output: alt.output, proofs: alt.pr, payees: bytes("")})
        );
        ReportLib.Bundle memory k = _bundle(_wrap(notReceipt, keccak256("kind-1")), _firstF1());
        vm.expectRevert(InferenceHub.NotConflicting.selector);
        hub.reportEquivocation(x, k);
        vm.expectRevert(InferenceHub.NotConflicting.selector);
        hub.reportEquivocation(k, x);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Open));
        hub.reportEquivocation(x, y); // the same pair with real receipts is evidence
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
    }

    function test_equivocation_requires_two_authentic_conflicting_receipts() public {
        Ctx memory c = _ctx();
        ReportLib.Bundle memory a = _bundleFor(c);
        ReportLib.Bundle memory same = _bundleFor(c); // different header, same receipt
        vm.expectRevert(InferenceHub.NotConflicting.selector);
        hub.reportEquivocation(a, same);

        Ctx memory d = _ctx();
        d.r.units = 399;
        ReportLib.Bundle memory other = _bundleFor(d);
        vm.expectRevert(InferenceHub.NotConflicting.selector); // different requests
        hub.reportEquivocation(a, other);

        (ReportLib.Bundle memory x, ReportLib.Bundle memory y) = _two2(c);
        uint256[] memory one = new uint256[](1);
        one[0] = keys[0];
        y = _bundle(y.rawReport, one);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.TooFewSigners.selector, uint256(1), uint256(2)));
        hub.reportEquivocation(x, y);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Open));
    }

    function test_finalize_cannot_be_starved_by_a_relayer() public {
        RecordingConsumer cons = new RecordingConsumer();
        Ctx memory c = _consumerCtx(cons, 300_000, 1 hours);
        _ok(c);
        vm.warp(block.timestamp + 1 hours);
        (bool ok,) = address(hub).call{gas: 200_000}(abi.encodeCall(InferenceHub.finalize, (c.id)));
        assertFalse(ok, "starved finalize must revert");
        assertEq(cons.finals(), 0);
        hub.finalize(c.id);
        assertEq(cons.finals(), 1);
    }

    function test_equivocation_after_instant_finality_still_revokes_it() public {
        Ctx memory c = _ctx(); // finalityWindow 0: final at settlement
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _two2(c);
        hub.settle(a);
        assertTrue(hub.resultOf(c.id).final_);
        assertTrue(hub.isFinal(c.id));
        hub.reportEquivocation(a, b);
        assertFalse(hub.resultOf(c.id).final_);
        assertFalse(hub.isFinal(c.id));
    }

    function test_request_records_every_commitment_it_was_given() public {
        InferenceHub.RequestParams memory p = _params();
        p.revealOutput = false;
        p.callback = address(0xCAFE);
        bytes32 id = _ask(requester, p);
        InferenceHub.Request memory q = hub.requestOf(id);
        assertEq(q.requester, requester);
        assertEq(q.createdAt, block.timestamp);
        assertEq(q.p.callback, address(0xCAFE));
        assertEq(q.p.queryCommitment, p.queryCommitment);
        assertEq(q.p.recipientsDigest, p.recipientsDigest);
        assertFalse(q.p.revealOutput);
        assertEq(q.settledAt, 0);
    }

    function test_equivocation_first_bundle_must_be_authentic_too() public {
        Ctx memory c = _ctx();
        (ReportLib.Bundle memory x, ReportLib.Bundle memory y) = _two2(c);
        uint256[] memory one = new uint256[](1);
        one[0] = keys[0];
        x = _bundle(x.rawReport, one);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.TooFewSigners.selector, uint256(1), uint256(2)));
        hub.reportEquivocation(x, y);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Open));
    }

    function test_equivocation_on_expired_request_reverts_and_unknown_request_reverts() public {
        Ctx memory c = _ctx();
        (ReportLib.Bundle memory x, ReportLib.Bundle memory y) = _two2(c);
        vm.warp(c.p.deadline + 1);
        hub.refund(c.id);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, c.id, InferenceHub.Status.Expired));
        hub.reportEquivocation(x, y);
        Ctx memory u = _ctx();
        u.r.requestId = keccak256("ghost");
        Ctx memory u2 = _ctx();
        u2.r.requestId = keccak256("ghost");
        u2.r.units = 1;
        ReportLib.Bundle memory bu = _bundleFor(u);
        ReportLib.Bundle memory bu2 = _bundleFor(u2);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.UnknownRequest.selector, keccak256("ghost")));
        hub.reportEquivocation(bu, bu2);
    }

    // ---- r68: evidence binds a request only under anchor sets that meet a necessary condition for having settled it ----
    /// @dev A second roster of four (seed 3) under configuration CFG + 1, accepted as set `sequence` from `validFrom`.
    function _rotateTo(uint64 sequence, uint64 validFrom) internal returns (uint256[] memory nk) {
        nk = new uint256[](4);
        address[] memory nr = new address[](4);
        for (uint256 i = 0; i < 4; ++i) {
            nk[i] = uint256(keccak256(abi.encode("cif15 test key", uint256(3), i)));
            nr[i] = vm.addr(nk[i]);
        }
        CifTypes.AnchorBody memory b = _body(sequence, reg.head().digest, validFrom, uint64(block.timestamp + 20 days));
        b.roster = nr;
        b.configVersion = CFG + 1;
        _rotate(b, nk);
    }

    function _f1(uint256[] memory k) internal pure returns (uint256[] memory w) {
        w = new uint256[](2);
        w[0] = k[0];
        w[1] = k[1];
    }

    /// @dev `c`'s receipt and a conflicting twin (another output), both naming set `sequence`, signed by `who` under
    /// configuration `cfg`. `c` itself is not modified.
    function _pairAt(Ctx memory c, uint64 sequence, uint32 cfg, uint256[] memory who)
        internal
        returns (ReportLib.Bundle memory a, ReportLib.Bundle memory b)
    {
        CifTypes.Receipt memory r = abi.decode(abi.encode(c.r), (CifTypes.Receipt));
        r.anchorSequence = sequence;
        r.anchorDigest = reg.recordAt(sequence).digest;
        a = _signedAt(r, c.output, c.pr, cfg, who);
        bytes memory other = bytes("reject");
        r.outputCommitment = CifTypes.outputCommitment(c.id, other);
        b = _signedAt(r, other, c.pr, cfg, who);
    }

    function _signedAt(CifTypes.Receipt memory r, bytes memory output, CifTypes.Proofs memory pr, uint32 cfg, uint256[] memory who)
        internal
        returns (ReportLib.Bundle memory)
    {
        return _bundle(_rawAt(cfg, _report(r, output, pr)), who);
    }

    function _rawAt(uint32 cfg, bytes memory payload) internal returns (bytes memory) {
        return _raw(
            keccak256(abi.encode("e", ++seq)), DON, cfg, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload
        );
    }

    /// @dev The recorded hub logs hold exactly one `EquivocationNotBinding` for `id` with status `was`, and no
    /// `ReceiptEquivocation`.
    function _onlyNotBinding(bytes32 id, InferenceHub.Status was) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 found;
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter != address(hub)) continue;
            assertTrue(logs[i].topics[0] != InferenceHub.ReceiptEquivocation.selector, "binding event for non-binding evidence");
            if (logs[i].topics[0] != InferenceHub.EquivocationNotBinding.selector) continue;
            assertEq(logs[i].topics[1], id);
            (,, InferenceHub.Status w) = abi.decode(logs[i].data, (bytes32, bytes32, InferenceHub.Status));
            assertEq(uint8(w), uint8(was));
            ++found;
        }
        assertEq(found, 1);
    }

    /// A roster retired before the request was made can neither void it nor taint its answer: no receipt under its set could
    /// ever have settled the request.
    function test_equivocation_by_a_retired_roster_binds_nothing() public {
        uint256[] memory nk = _rotateTo(2, uint64(block.timestamp - 1 hours));
        Ctx memory c = _ctx(); // made under set 2 with no lag
        assertEq(hub.requestOf(c.id).anchorFloor, 2);
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _pairAt(c, 1, CFG, _firstF1());
        vm.recordLogs();
        hub.reportEquivocation(a, b);
        _onlyNotBinding(c.id, InferenceHub.Status.Open);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Open));
        assertEq(hub.claimable(requester), 0);
        // the governing roster still answers, and the retired pair cannot taint that answer either
        (ReportLib.Bundle memory x,) = _pairAt(c, 2, CFG + 1, _f1(nk));
        hub.settle(x);
        assertTrue(hub.isFinal(c.id));
        vm.recordLogs();
        hub.reportEquivocation(a, b);
        _onlyNotBinding(c.id, InferenceHub.Status.Settled);
        assertFalse(hub.requestOf(c.id).tainted);
        assertTrue(hub.isFinal(c.id));
        assertTrue(hub.resultOf(c.id).final_);
    }

    /// A set accepted after the request settled never governed it, however far back its window reaches, so its roster
    /// cannot taint the answer, alone or paired with the governing roster. The roster that settled it still can.
    function test_equivocation_by_a_later_roster_cannot_taint_a_settled_request() public {
        Ctx memory c = _ctx();
        _ok(c); // settled under set 1
        assertEq(hub.requestOf(c.id).settledHead, 1);
        uint256[] memory nk = _rotateTo(2, uint64(c.r.executedAt - 1 days)); // a window covering the whole request
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _pairAt(c, 2, CFG + 1, _f1(nk));
        hub.reportEquivocation(a, b);
        assertFalse(hub.requestOf(c.id).tainted);
        (ReportLib.Bundle memory o,) = _pairAt(c, 1, CFG, _firstF1());
        hub.reportEquivocation(o, b);
        assertFalse(hub.requestOf(c.id).tainted);
        assertTrue(hub.isFinal(c.id));
        (ReportLib.Bundle memory x, ReportLib.Bundle memory y) = _pairAt(c, 1, CFG, _firstF1());
        hub.reportEquivocation(x, y);
        assertTrue(hub.requestOf(c.id).tainted);
        assertFalse(hub.isFinal(c.id));
    }

    /// A set accepted while the request is open can still settle it, so its roster's pair binds, and so does a pair with one
    /// receipt from each roster: a rotation does not hide an equivocation.
    function test_equivocation_under_a_set_accepted_while_open_still_binds() public {
        Ctx memory c = _ctx();
        Ctx memory d = _ctx();
        uint256[] memory nk = _rotateTo(2, uint64(block.timestamp - 1 hours));
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _pairAt(c, 2, CFG + 1, _f1(nk));
        hub.reportEquivocation(a, b);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
        (ReportLib.Bundle memory o,) = _pairAt(d, 1, CFG, _firstF1());
        (, ReportLib.Bundle memory n) = _pairAt(d, 2, CFG + 1, _f1(nk));
        hub.reportEquivocation(o, n);
        assertEq(uint8(_status(d.id)), uint8(InferenceHub.Status.Voided));
        assertEq(hub.claimable(requester), 20_000);
    }

    /// The floor is the head when the request was made less its lag: a set at the floor binds, one below it does not, even
    /// under the same roster; a lag reaching below the first set leaves no floor.
    function test_equivocation_floor_is_the_head_at_request_less_the_lag() public {
        _publish2();
        _publishBody(_body(3, reg.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days)));
        InferenceHub.RequestParams memory p = _params();
        p.maxAnchorLag = 1;
        Ctx memory c = _ctxWith(p);
        Ctx memory d = _ctxWith(p);
        assertEq(hub.requestOf(c.id).anchorFloor, 2);
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _pairAt(c, 1, CFG, _firstF1());
        hub.reportEquivocation(a, b);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Open));
        (a, b) = _pairAt(d, 2, CFG, _firstF1());
        hub.reportEquivocation(a, b);
        assertEq(uint8(_status(d.id)), uint8(InferenceHub.Status.Voided));
        p.maxAnchorLag = 3;
        Ctx memory e = _ctxWith(p);
        assertEq(hub.requestOf(e.id).anchorFloor, 0);
        (a, b) = _pairAt(e, 1, CFG, _firstF1());
        hub.reportEquivocation(a, b);
        assertEq(uint8(_status(e.id)), uint8(InferenceHub.Status.Voided));
    }

    /// Non-binding evidence still proves who signed both receipts. A retired member that kept its stake loses it: to the
    /// finder while the request is open, to the requester once it has settled, and the request is left as it was.
    function test_non_binding_evidence_still_slashes_a_staked_double_signer() public {
        address k = roster[1];
        token.mint(k, 10_000);
        vm.startPrank(k);
        token.approve(address(bond), type(uint256).max);
        bond.deposit(5_000);
        vm.stopPrank();
        uint256[] memory nk = _rotateTo(2, uint64(block.timestamp - 1 hours));
        uint256 burnBps = hub.equivocationBurnBps();
        Ctx memory c = _ctx();
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _pairAt(c, 1, CFG, _firstF1());
        uint256 finder = token.balanceOf(address(this));
        hub.reportEquivocation(a, b);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Open));
        assertEq(bond.bondOf(k), 0);
        assertEq(token.balanceOf(address(this)), finder + (5_000 * (10_000 - burnBps)) / 10_000);
        vm.prank(k);
        bond.deposit(5_000);
        Ctx memory d = _ctx();
        (ReportLib.Bundle memory x,) = _pairAt(d, 2, CFG + 1, _f1(nk));
        hub.settle(x);
        (a, b) = _pairAt(d, 1, CFG, _firstF1());
        uint256 paid = token.balanceOf(requester);
        hub.reportEquivocation(a, b);
        assertEq(bond.bondOf(k), 0);
        assertEq(token.balanceOf(requester), paid + (5_000 * (10_000 - burnBps)) / 10_000);
        assertFalse(hub.requestOf(d.id).tainted);
        assertTrue(hub.isFinal(d.id));
    }

    /// Settlement records the head its anchor check read, not the head when the request was made. A set accepted while the
    /// request was open, which then settled it, still binds after settlement.
    function test_settled_head_is_the_head_at_settlement_not_at_request() public {
        Ctx memory c = _ctx(); // made under set 1 with no lag
        assertEq(hub.requestOf(c.id).anchorFloor, 1);
        uint256[] memory nk = _rotateTo(2, uint64(block.timestamp - 1 hours));
        (ReportLib.Bundle memory x, ReportLib.Bundle memory y) = _pairAt(c, 2, CFG + 1, _f1(nk));
        hub.settle(x);
        assertEq(hub.requestOf(c.id).settledHead, 2);
        hub.reportEquivocation(x, y);
        assertTrue(hub.requestOf(c.id).tainted);
        assertFalse(hub.isFinal(c.id));
    }

    // ---- r68 addendum: paths the first r68 tests left unpinned (Security review, 2026-12-04) ---------------------------
    /// @dev The recorded hub logs hold exactly one `ReceiptEquivocation` for `id` with status `was`, and no
    /// `EquivocationNotBinding`.
    function _onlyBinding(bytes32 id, InferenceHub.Status was) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 found;
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter != address(hub)) continue;
            assertTrue(logs[i].topics[0] != InferenceHub.EquivocationNotBinding.selector, "non-binding event for binding evidence");
            if (logs[i].topics[0] != InferenceHub.ReceiptEquivocation.selector) continue;
            assertEq(logs[i].topics[1], id);
            (,, InferenceHub.Status w) = abi.decode(logs[i].data, (bytes32, bytes32, InferenceHub.Status));
            assertEq(uint8(w), uint8(was));
            ++found;
        }
        assertEq(found, 1);
    }

    /// An expired request takes no evidence, binding or not: the status check does not depend on the sets the receipts
    /// name.
    function test_equivocation_on_expired_request_reverts_even_when_not_binding() public {
        _rotateTo(2, uint64(block.timestamp - 1 hours));
        Ctx memory c = _ctx(); // made under set 2 with no lag
        assertEq(hub.requestOf(c.id).anchorFloor, 2);
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _pairAt(c, 1, CFG, _firstF1()); // the retired roster
        vm.warp(c.p.deadline + 1);
        hub.refund(c.id);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, c.id, InferenceHub.Status.Expired));
        hub.reportEquivocation(a, b);
    }

    /// A later binding pair against a voided request is evidence again: it emits `ReceiptEquivocation` with status Voided,
    /// credits no second refund, and pays the finder the unburned stake of a double signer whose offence on this request is
    /// not yet settled. Once it is, the same key loses nothing more (V20-O4).
    function test_binding_evidence_on_a_voided_request_pays_the_finder_once_per_offence() public {
        address k = roster[1];
        token.mint(k, 10_000);
        vm.startPrank(k);
        token.approve(address(bond), type(uint256).max);
        bond.deposit(5_000);
        vm.stopPrank();
        uint256 cut = (5_000 * (10_000 - uint256(hub.equivocationBurnBps()))) / 10_000;
        Ctx memory c = _ctx();
        uint256[] memory rest = new uint256[](2);
        rest[0] = keys[2];
        rest[1] = keys[3];
        (ReportLib.Bundle memory a,) = _pairAt(c, 1, CFG, _firstF1());
        (, ReportLib.Bundle memory b) = _pairAt(c, 1, CFG, rest); // disjoint quorums: no key signed both
        hub.reportEquivocation(a, b);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
        assertEq(hub.claimable(requester), 10_000);
        assertEq(bond.bondOf(k), 5_000);
        uint256 finder = token.balanceOf(address(this));
        uint256 held = token.balanceOf(requester);
        (a, b) = _pairAt(c, 1, CFG, _firstF1()); // k signed both
        vm.recordLogs();
        hub.reportEquivocation(a, b);
        _onlyBinding(c.id, InferenceHub.Status.Voided);
        assertEq(hub.claimable(requester), 10_000);
        assertEq(bond.bondOf(k), 0);
        assertEq(token.balanceOf(address(this)), finder + cut);
        assertEq(token.balanceOf(requester), held);
        vm.prank(k);
        bond.deposit(5_000);
        (a, b) = _pairAt(c, 1, CFG, _firstF1());
        hub.reportEquivocation(a, b);
        assertEq(bond.bondOf(k), 5_000);
        assertEq(token.balanceOf(address(this)), finder + cut);
        assertEq(hub.claimable(requester), 10_000);
    }

    /// For a voided request the rule only selects the event: a pair under a set older than the floor emits
    /// `EquivocationNotBinding` with status Voided and changes nothing.
    function test_non_binding_evidence_on_a_voided_request_emits_not_binding() public {
        uint256[] memory nk = _rotateTo(2, uint64(block.timestamp - 1 hours));
        Ctx memory c = _ctx(); // made under set 2 with no lag
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _pairAt(c, 2, CFG + 1, _f1(nk));
        hub.reportEquivocation(a, b);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
        assertEq(hub.claimable(requester), 10_000);
        (a, b) = _pairAt(c, 1, CFG, _firstF1()); // the retired roster
        vm.recordLogs();
        hub.reportEquivocation(a, b);
        _onlyNotBinding(c.id, InferenceHub.Status.Voided);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
        assertEq(hub.claimable(requester), 10_000);
    }

    /// The head at an open request's deadline is not recorded, so a set accepted after an unanswered deadline still binds
    /// while the request is Open, and voiding credits exactly what `refund` would.
    function test_set_accepted_after_the_deadline_binds_an_open_request() public {
        Ctx memory c = _ctx();
        Ctx memory d = _ctx(); // the same terms, refunded instead
        vm.warp(c.p.deadline + 1);
        uint256[] memory nk = _rotateTo(2, uint64(c.r.executedAt - 1 days)); // accepted after the deadline
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _pairAt(c, 2, CFG + 1, _f1(nk));
        uint256 start = hub.claimable(requester);
        vm.recordLogs();
        hub.reportEquivocation(a, b);
        _onlyBinding(c.id, InferenceHub.Status.Open);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Voided));
        uint256 voided = hub.claimable(requester) - start;
        hub.refund(d.id);
        assertEq(hub.claimable(requester) - start - voided, voided);
        assertEq(voided, uint256(c.p.unitPrice) * c.p.maxUnits);
    }

    // ---- cases that close mutation survivors (see mutation/RECEIPT.json) ------------------------------------------------
    function _redeploy() internal {
        // a fresh registry and hub whose genesis reflects the current content of the leaf storage variables
        reg = new AnchorSetRegistry(
            _body(1, bytes32(0), uint64(block.timestamp - 1 days), uint64(block.timestamp + 30 days)), address(fwd), wfOwner, true
        , AttesterBond(address(0)), 5_000);
        hub = new InferenceHub(IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
    }

    function test_settle_refused_while_registry_is_frozen() public {
        _publish2();
        Ctx memory c = _ctx(); // open request under set 2, made while the registry was live
        CifTypes.AnchorBody memory evil = _body(2, reg.recordAt(2).supersedes, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        evil.policyDigest = keccak256("a different policy at the same sequence");
        (, bytes32[] memory wp) = _two(CifTypes.verifierLeaf(anchorLeaf), CifTypes.verifierLeaf(apprLeaf));
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: evil, workflow: anchorLeaf, workflowPath: wp
            })
        );
        reg.reportEquivocation(
            _bundle(_raw(keccak256("fz"), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload), _firstF1())
        );
        assertTrue(reg.frozen());
        ReportLib.Bundle memory b = _bundleFor(c);
        vm.expectRevert(InferenceHub.RegistryFrozen.selector);
        hub.settle(b);
        assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Open));
    }

    function test_settle_workflow_leaf_not_yet_valid_is_refused_then_accepted_when_valid() public {
        apprLeaf.validFrom = uint64(block.timestamp + 1 hours);
        _redeploy();
        Ctx memory c = _ctx();
        _bad(c, CIF_REC_WORKFLOW_NOT_LISTED);
        vm.warp(block.timestamp + 1 hours); // the leaf's own window opens (and the set is still live)
        _ok(_ctx());
    }

    function test_settle_receipt_may_not_name_another_model_even_if_the_set_lists_it() public {
        CifTypes.ModelLeaf memory other = CifTypes.ModelLeaf({
            modelRoot: keccak256("weights: other-llm"), manifestDigest: keccak256("manifest B"), manifestVersion: 1, ownerKey: address(0x0B0B)
        });
        otherModelLeaf = CifTypes.modelLeaf(other);
        _redeploy();
        Ctx memory c = _ctx(); // the consumer asked for the original model
        (, bytes32[] memory otherPath) = _two(CifTypes.modelLeaf(other), CifTypes.modelLeaf(model));
        c.r.modelRoot = other.modelRoot;
        c.r.manifestDigest = other.manifestDigest;
        c.pr.model = other;
        c.pr.modelPath = otherPath;
        _bad(c, CIF_REC_MODEL_ROOT);
    }

    function test_settle_attester_bound_is_the_governing_sets_roster_not_the_heads() public {
        InferenceHub.RequestParams memory p = _params();
        p.maxAnchorLag = 1;
        Ctx memory c = _ctxWith(p);
        uint256[] memory oldKeys = _firstF1();
        uint256[] memory nk = new uint256[](8);
        address[] memory nr = new address[](8);
        for (uint256 i = 0; i < 8; ++i) {
            nk[i] = uint256(keccak256(abi.encode("cif15 test key", uint256(5), i)));
            nr[i] = vm.addr(nk[i]);
        }
        CifTypes.AnchorBody memory b = _body(2, reg.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        b.roster = nr;
        b.configVersion = CFG + 1;
        _rotate(b, nk);
        assertEq(reg.rosterOf(reg.head().publishersDigest).length, 8);
        c.r.anchorSequence = 1;
        c.r.anchorDigest = reg.recordAt(1).digest;
        c.r.attesterBitmap = 0x10; // index 4: inside the head's roster of 8, outside set 1's roster of 4
        ReportLib.Bundle memory bd = _bundle(_wrap(_report(c.r, c.output, c.pr), keccak256("ghost")), oldKeys);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_ATTESTER_OUTSIDE_ROSTER));
        hub.settle(bd);
    }

    /// r68: the boundary is measured here rather than pinned. The r68 hub's settle costs less gas than r67's, which moved
    /// the boundary below r67's fixed limits (780,000 settled), with the floor itself unchanged.
    function test_callback_gas_floor_holds_for_every_relay_that_could_verify_but_not_deliver() public {
        GasProbeConsumer cons = new GasProbeConsumer();
        InferenceHub.RequestParams memory p = _params();
        p.callback = address(cons);
        Ctx memory c = _ctxWith(p);
        bytes memory call_ = abi.encodeCall(InferenceHub.settle, (_bundleFor(c)));
        // the least gas a relay can give settle for it to succeed
        uint256 lo = 0;
        uint256 hi = 2_000_000;
        while (hi - lo > 1) {
            uint256 mid = (lo + hi) / 2;
            uint256 snap = vm.snapshotState();
            (bool ok,) = address(hub).call{gas: mid}(call_);
            vm.revertToState(snap);
            if (ok) hi = mid;
            else lo = mid;
        }
        // a relay below it that got through every check is refused at the floor, never settled with a starved consumer
        uint256 floor = (uint256(p.callbackGas) * 64) / 63 + 60_000;
        uint256[4] memory short = [hi - 1, hi - floor / 4, hi - floor / 2, hi - (floor * 3) / 4];
        for (uint256 i = 0; i < short.length; ++i) {
            (bool ok, bytes memory why) = address(hub).call{gas: short[i]}(call_);
            assertFalse(ok, "under-gassed relay settled");
            assertEq(why, abi.encodeWithSelector(InferenceHub.InsufficientGas.selector));
            assertEq(uint8(_status(c.id)), uint8(InferenceHub.Status.Open));
        }
        // and the least gas that settles pays the consumer its whole allowance, and no more
        (bool done,) = address(hub).call{gas: hi}(call_);
        assertTrue(done);
        assertEq(cons.calls(), 1);
        assertGe(cons.got(), uint256(p.callbackGas) - 2_000);
        assertLe(cons.got(), uint256(p.callbackGas));
    }

    function test_forwarder_metadata_must_be_exactly_64_bytes() public {
        Ctx memory c = _ctx();
        bytes memory report = _report(c.r, c.output, c.pr);
        vm.prank(address(fwd));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.BadForwarderMetadata.selector, uint256(96)));
        hub.onReport(new bytes(96), report);
        vm.prank(address(fwd));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.BadForwarderMetadata.selector, uint256(63)));
        hub.onReport(new bytes(63), report);
    }

    function test_supports_interface() public view {
        assertTrue(hub.supportsInterface(0x01ffc9a7)); // ERC165
        assertTrue(hub.supportsInterface(0x805f2132)); // IReceiver.onReport
        assertFalse(hub.supportsInterface(0xffffffff));
    }

    // ---- r67: the packed payee split -------------------------------------------------------------------------------------

    function _pack(address a, uint16 bps) internal pure returns (bytes memory) {
        return abi.encodePacked(a, bps);
    }

    function _bundlePayees(Ctx memory c, bytes memory payees) internal returns (ReportLib.Bundle memory) {
        bytes memory raw = _raw(
            keccak256(abi.encode("e", ++seq)), DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp),
            abi.encode(
                InferenceHub.ReceiptReport({
                    kind: CifTypes.KIND_RECEIPT,
                    receipt: c.r,
                    output: c.output,
                    proofs: c.pr,
                    payees: payees
                })
            )
        );
        return _bundle(raw, _firstF1());
    }

    function _settlePayees(Ctx memory c, bytes memory payees) internal {
        ReportLib.Bundle memory b = _bundlePayees(c, payees);
        hub.settle(b);
    }

    function _badPayees(Ctx memory c, bytes memory payees, uint8 why) internal {
        c.r.payeesDigest = keccak256(payees);
        ReportLib.Bundle memory b = _bundlePayees(c, payees);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, why));
        hub.settle(b);
    }

    function _payoutOf(Ctx memory c) internal view returns (uint256) {
        uint256 charged = uint256(c.p.unitPrice) * c.r.units;
        return charged - (charged * hub.feeBps()) / 10_000;
    }

    function test_r67_packed_split_pays_each_payee_with_the_remainder_to_the_first() public {
        Ctx memory c = _ctx();
        address a = address(0xAA01);
        address b = address(0xAA02);
        bytes memory payees = bytes.concat(_pack(a, 3333), _pack(b, 6667));
        c.r.payeesDigest = keccak256(payees);
        uint256 p = _payoutOf(c);
        _settlePayees(c, payees);
        uint256 second = (p * 6667) / 10_000;
        assertEq(hub.claimable(b), second, "second payee gets floor(bps * payout / 10,000)");
        assertEq(hub.claimable(a), p - second, "the first payee takes the remainder");
        assertEq(hub.claimable(vm.addr(keys[0])), 0, "the roster is not also paid");
    }

    function test_r67_zero_digest_keeps_the_released_roster_split() public {
        Ctx memory c = _ctx();
        uint256 p = _payoutOf(c);
        _ok(c);
        assertEq(hub.claimable(vm.addr(keys[0])), p, "single attester takes the whole payout");
        assertEq(hub.claimable(address(0xAA01)), 0);
    }

    function test_r67_duplicate_payee_is_paid_twice() public {
        Ctx memory c = _ctx();
        address a = address(0xAA01);
        bytes memory payees = bytes.concat(_pack(a, 6000), _pack(a, 4000));
        c.r.payeesDigest = keccak256(payees);
        uint256 p = _payoutOf(c);
        _settlePayees(c, payees);
        assertEq(hub.claimable(a), p, "both shares land on the same address");
    }

    function test_r67_malformed_payee_blobs_are_refused_by_code() public {
        Ctx memory c = _ctx();
        // the digest does not match the blob
        c.r.payeesDigest = keccak256(bytes("other"));
        ReportLib.Bundle memory b0 =
            _bundlePayees(c, bytes.concat(_pack(address(0xAA11), 5000), _pack(address(0xAA12), 5000)));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_PAYEES_DIGEST));
        hub.settle(b0);
        // an empty blob (n = 0)
        c = _ctx();
        _badPayees(c, bytes(""), CIF_REC_PAYEES_SHAPE);
        // 21 bytes is not a whole record
        c = _ctx();
        _badPayees(c, abi.encodePacked(address(0xAA11), uint8(0x10)), CIF_REC_PAYEES_SHAPE);
        // 17 records are over the 16 cap
        c = _ctx();
        bytes memory many = bytes("");
        for (uint256 i = 0; i < 17; ++i) many = bytes.concat(many, _pack(address(uint160(0x1000 + i)), 588));
        _badPayees(c, many, CIF_REC_PAYEES_SHAPE);
        // a zero address
        c = _ctx();
        _badPayees(c, bytes.concat(_pack(address(0), 10000)), CIF_REC_PAYEES_ADDRESS);
        // a zero bps
        c = _ctx();
        _badPayees(c, bytes.concat(_pack(address(0xAA11), 0), _pack(address(0xAA12), 10000)), CIF_REC_PAYEES_ADDRESS);
        // the basis points do not sum to 10,000
        c = _ctx();
        _badPayees(c, bytes.concat(_pack(address(0xAA11), 4000), _pack(address(0xAA12), 4000)), CIF_REC_PAYEES_SUM);
    }

    function test_r67_a_blob_without_a_digest_is_refused() public {
        Ctx memory c = _ctx(); // payeesDigest is zero
        ReportLib.Bundle memory b = _bundlePayees(c, bytes.concat(_pack(address(0xAA31), 10000)));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_PAYEES_SHAPE));
        hub.settle(b);
    }

    function test_r67_digest_is_checked_at_a_zero_payout() public {
        Ctx memory c = _ctx();
        c.r.units = 0; // charged, fee and payout are all zero
        c.r.payeesDigest = keccak256(bytes("not the blob"));
        ReportLib.Bundle memory b = _bundlePayees(c, bytes.concat(_pack(address(0xAA32), 10000)));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_PAYEES_DIGEST));
        hub.settle(b);
    }

    function test_r67_over_sum_refuses_with_the_sum_code_before_any_subtraction() public {
        // 6,000 + 6,000: refused by the per-record check, not by the order the subtraction happens to take
        Ctx memory c = _ctx();
        _badPayees(c, bytes.concat(_pack(address(0xAA41), 6000), _pack(address(0xAA42), 6000)), CIF_REC_PAYEES_SUM);
        // 1 + 65,535: without the per-record check the first payee's subtraction underflows and the revert is Panic 0x11
        c = _ctx();
        _badPayees(c, bytes.concat(_pack(address(0xAA43), 1), _pack(address(0xAA44), 65535)), CIF_REC_PAYEES_SUM);
        // and the shape and the sum are still checked at a zero payout, where only the binding used to be asserted
        c = _ctx();
        c.r.units = 0;
        _badPayees(c, bytes.concat(_pack(address(0xAA45), 1), _pack(address(0xAA46), 65535)), CIF_REC_PAYEES_SUM);
    }

    function test_r67_the_cap_settles_at_exactly_sixteen_records() public {
        Ctx memory c = _ctx();
        uint256 p = _payoutOf(c);
        bytes memory many = bytes("");
        address[16] memory who;
        for (uint256 i = 0; i < 16; ++i) {
            who[i] = address(uint160(0xB000 + i));
            many = bytes.concat(many, _pack(who[i], 625)); // 16 x 625 = 10,000 exactly
        }
        c.r.payeesDigest = keccak256(many);
        _settlePayees(c, many);
        uint256 share = (p * 625) / 10_000;
        uint256 total;
        for (uint256 i = 0; i < 16; ++i) {
            uint256 exp = share + (i == 0 ? p - share * 16 : 0);
            assertEq(hub.claimable(who[i]), exp, "each record gets floor(payout * bps / 10,000); the first takes the remainder");
            total += exp;
        }
        assertEq(total, p, "the payees together get exactly the payout");
        assertEq(hub.claimable(vm.addr(keys[0])), 0, "the roster is not also paid");
    }

}

library CifTypesPop {
    function pop(uint32 x) internal pure returns (uint256 n) {
        while (x != 0) {
            x &= x - 1;
            ++n;
        }
    }
}

library ReportProcessedEvt {
    event ReportProcessed(address indexed receiver, bytes32 indexed workflowExecutionId, bytes2 indexed reportId, bool result);
}
