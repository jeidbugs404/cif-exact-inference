// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {Base} from "../test/Base.sol";

/// @title IndepHUB_HUB2: independent tests for the hub's settle rules, first half (HUB-S1 to HUB-S6).
/// @notice Written blind from RULES-HUB.txt. No implementation body and no other test file was read, so every
/// expectation below cites the rule line it is derived from. RULES 70 heads the section: "all of these must hold,
/// otherwise the call reverts and nothing changes", so every refusal also asserts that the request, the escrow and
/// the credits are untouched.
/// Where a rule names no error, the v22 preamble makes any revert conform: those refusals use `vm.expectRevert()`
/// with no data (`// RULES preamble (v22)`). No event is expected unless a rule names it; HUB-S names none.
contract IndepHUB_HUB2 is Base {
    /// @dev The billable units the standard receipt claims; below the request's `maxUnits` (HUB-S9).
    uint256 internal constant UNITS = 10;
    bytes internal constant OUTPUT = "the answer";
    /// @dev Base.sol builds the genesis anchor record with `maxReceiptAge: 1 hours` (HUB-S4's `record.maxReceiptAge`).
    uint64 internal constant MAX_RECEIPT_AGE = 1 hours;

    function setUp() public {
        // direct mode (forwarder disabled), a treasury fee within MAX_FEE_BPS.
        _deployAll(true, false, 250);
    }

    // ---- helpers ------------------------------------------------------------------------------------------------

    /// @dev One Open request by `requester` with the fixture's standard parameters (tier 1, k 1, maxAnchorLag 0).
    function _open() internal returns (bytes32 id, InferenceHub.RequestParams memory p) {
        p = _params();
        id = _ask(requester, p);
    }

    /// @dev HUB-R5: the escrow the hub pulled at request time.
    function _escrow(InferenceHub.RequestParams memory p) internal pure returns (uint256) {
        return uint256(p.unitPrice) * p.maxUnits;
    }

    /// @dev The payload of a receipt report whose every HUB-S condition holds.
    function _okPayload(bytes32 id, InferenceHub.RequestParams memory p) internal view returns (bytes memory) {
        return _report(_receipt(id, p, OUTPUT, uint32(UNITS), 1), OUTPUT, _proofs());
    }

    /// @dev Sign the 109-byte-framed raw report with the first f+1 roster keys and settle it (SIG 1-5, HUB-S11).
    function _send(bytes memory raw) internal {
        hub.settle(_bundle(raw, _firstF1()));
    }

    /// @dev RULES 70: this settle must be refused. The bundle is built and signed first, so `vm.expectRevert()` covers
    /// exactly the `settle` call. HUB-S1..S6 name no error, so any revert conforms (RULES preamble (v22)): no data.
    function _expectRefused(bytes memory raw) internal {
        ReportLib.Bundle memory b = _bundle(raw, _firstF1());
        vm.expectRevert();
        hub.settle(b);
    }

    /// @dev RULES 70: a refused settle "reverts and nothing changes". The request stays Open with no settled time and
    /// no receipt digest, the hub still holds exactly the escrow, and the treasury has earned nothing.
    function _assertUntouched(bytes32 id, InferenceHub.RequestParams memory p) internal {
        InferenceHub.Request memory q = hub.requestOf(id);
        assertEq(uint256(q.status), uint256(InferenceHub.Status.Open), "status unchanged");
        assertEq(uint256(q.settledAt), 0, "settledAt unchanged");
        assertEq(q.receiptDigest, bytes32(0), "receiptDigest unchanged");
        assertEq(token.balanceOf(address(hub)), _escrow(p), "escrow unchanged");
        assertEq(hub.claimable(treasury), 0, "no treasury credit");
    }

    // ---- HUB-S1: payload kind 2, receipt.chainId == block.chainid, receipt.hub == address(hub) ---------------------

    // RULES 72: all of HUB-S1 holds for the standard receipt, so the request becomes Settled at the settling block.
    function test_HUB_S1_validReceiptSettles() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        uint64 when = uint64(block.timestamp);
        _send(_wrap(_okPayload(id, p), keccak256("exec-1")));

        InferenceHub.Request memory q = hub.requestOf(id);
        assertEq(uint256(q.status), uint256(InferenceHub.Status.Settled), "settled");
        assertEq(uint256(q.settledAt), uint256(when), "settledAt is the settling block");
        assertTrue(q.receiptDigest != bytes32(0), "a receipt digest is recorded");
        // RULES preamble (v22): the receipt digest is keccak256(abi.encode(D_RECEIPT, receipt)).
        // AMBIGUOUS: no HUB-S line says which digest the request stores; the only digest the rules define for a
        // receipt is the v22 one, so that is the one this asserts. A reference that stores another value is not
        // thereby non-conforming on HUB-S alone.
        assertEq(
            q.receiptDigest,
            keccak256(abi.encode(keccak256("cif15/receipt-v2"), _receipt(id, p, OUTPUT, uint32(UNITS), 1))),
            "stored digest is the receipt digest"
        );
    }

    // RULES 72: HUB-S1 requires the payload's kind to be 2; a payload of another kind is refused, nothing changes.
    function test_HUB_S1_rejectsWrongPayloadKind() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        bytes memory payload =
            abi.encode(InferenceHub.ReceiptReport({kind: 3, receipt: r, output: OUTPUT, proofs: _proofs(), payees: bytes("")}));

        _expectRefused(_wrap(payload, keccak256("exec-1")));
        _assertUntouched(id, p);
    }

    // RULES 72: HUB-S1 requires receipt.chainId == block.chainid; a receipt for another chain is refused.
    function test_HUB_S1_rejectsForeignChainId() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        r.chainId = block.chainid + 1;

        _expectRefused(_wrap(_report(r, OUTPUT, _proofs()), keccak256("exec-1")));
        _assertUntouched(id, p);
    }

    // RULES 72: HUB-S1 requires receipt.hub == address(hub); a receipt naming another hub is refused.
    function test_HUB_S1_rejectsAnotherHub() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        r.hub = address(0xBEEF);

        _expectRefused(_wrap(_report(r, OUTPUT, _proofs()), keccak256("exec-1")));
        _assertUntouched(id, p);
    }

    // ---- HUB-S2: the request exists and is Open; now <= deadline; the registry is not frozen -----------------------

    // RULES 73: HUB-S2 requires the request to exist; a receipt for an id nobody requested is refused. Where a rule
    // names no error, any revert conforms (RULES preamble (v22)).
    function test_HUB_S2_rejectsUnknownRequest() public {
        (, InferenceHub.RequestParams memory p) = _open();
        bytes32 ghost = keccak256("no such request");
        bytes memory payload = _report(_receipt(ghost, p, OUTPUT, uint32(UNITS), 1), OUTPUT, _proofs());
        uint256 held = token.balanceOf(address(hub));

        _expectRefused(_wrap(payload, keccak256("exec-1")));
        InferenceHub.Request memory q = hub.requestOf(ghost);
        assertEq(uint256(q.status), uint256(InferenceHub.Status.None), "still no request");
        assertEq(token.balanceOf(address(hub)), held, "escrow unchanged");
    }

    // RULES 73: HUB-S2 requires now <= deadline; one second past it the settle is refused and nothing changes. The
    // receipt is built after the warp, so HUB-S4 still holds (age 5 s, not in the future) and only HUB-S2 fails.
    function test_HUB_S2_rejectsOneSecondPastDeadline() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        vm.warp(uint256(p.deadline) + 1);

        _expectRefused(_wrap(_okPayload(id, p), keccak256("exec-1")));
        _assertUntouched(id, p);
    }

    // RULES 73: HUB-S2 allows a settle at exactly the deadline ("now <= deadline"), so this one conforms.
    function test_HUB_S2_settlesAtExactDeadline() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        vm.warp(uint256(p.deadline));
        assertEq(uint256(block.timestamp), uint256(p.deadline), "at the cut-off");

        _send(_wrap(_okPayload(id, p), keccak256("exec-1")));
        InferenceHub.Request memory q = hub.requestOf(id);
        assertEq(uint256(q.status), uint256(InferenceHub.Status.Settled), "settled at the deadline");
    }

    // ---- HUB-S3: an accepted anchor record, its digest, and the lag bound ------------------------------------------

    // RULES 74-75: the third half of HUB-S3 (0 <= head.sequence - anchorSequence <= request.maxAnchorLag) has only one
    // conforming case here: the fixture's registry holds one accepted record, so the head is the only accepted
    // sequence, the lag is 0 and the request's maxAnchorLag is 0. A second accepted record would be needed to test the
    // bound itself; the packet holds no registry API to make one.

    // RULES 74-75: HUB-S3 requires the receipt's anchor sequence to be an accepted record. The head is the newest
    // accepted one (RULES 11), so head+1 is not accepted: the settle is refused and nothing changes.
    function test_HUB_S3_rejectsUnacceptedAnchorSequence() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        r.anchorSequence = reg.headSequence() + 1;

        _expectRefused(_wrap(_report(r, OUTPUT, _proofs()), keccak256("exec-1")));
        _assertUntouched(id, p);
    }

    // RULES 74: HUB-S3 requires the accepted record's digest to equal receipt.anchorDigest; another digest is refused.
    function test_HUB_S3_rejectsWrongAnchorDigest() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        r.anchorDigest = keccak256("some other anchor record");
        CifTypes.AnchorRecord memory rec = reg.head();
        assertTrue(rec.digest != r.anchorDigest, "the record's digest really differs");

        _expectRefused(_wrap(_report(r, OUTPUT, _proofs()), keccak256("exec-1")));
        _assertUntouched(id, p);
    }

    // ---- HUB-S4: executedAt inside the record's validity, not in the future, not older than maxReceiptAge -----------

    // RULES 76: HUB-S4 requires executedAt <= now; an execution stamped one second ahead is refused.
    function test_HUB_S4_rejectsFutureExecutedAt() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        r.executedAt = uint64(block.timestamp + 1);

        _expectRefused(_wrap(_report(r, OUTPUT, _proofs()), keccak256("exec-1")));
        _assertUntouched(id, p);
    }

    // RULES 76: HUB-S4 requires now - executedAt <= record.maxReceiptAge; one second beyond it is refused. The
    // fixture's genesis record is still valid there (validFrom is a day before deployment), so only the age fails.
    function test_HUB_S4_rejectsReceiptOlderThanMaxAge() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        uint64 age = MAX_RECEIPT_AGE;
        r.executedAt = uint64(block.timestamp) - age - 1;

        _expectRefused(_wrap(_report(r, OUTPUT, _proofs()), keccak256("exec-1")));
        _assertUntouched(id, p);
    }

    // RULES 76: an execution exactly maxReceiptAge old satisfies "now - executedAt <= record.maxReceiptAge".
    function test_HUB_S4_acceptsExactMaxAge() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        uint64 age = MAX_RECEIPT_AGE;
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        r.executedAt = uint64(block.timestamp) - age;
        assertEq(uint256(block.timestamp - uint256(r.executedAt)), uint256(age), "exactly at the cut-off");

        _send(_wrap(_report(r, OUTPUT, _proofs()), keccak256("exec-1")));
        InferenceHub.Request memory q = hub.requestOf(id);
        assertEq(uint256(q.status), uint256(InferenceHub.Status.Settled), "settled");
    }

    // ---- HUB-S5: the appraisal workflow's leaf, its sha against the header, and its proof --------------------------

    // RULES 77-78: HUB-S5 requires the producing workflow's leaf to have role 1 (appraisal), its sha to equal the
    // header's workflowId, and to prove into verifiersRoot. Proving the anchor workflow's leaf (a different role) with
    // the header naming the anchor workflow's sha breaks only the role half: the window is 0..max and the proof is real.
    function test_HUB_S5_rejectsNonAppraisalWorkflowRole() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        CifTypes.Proofs memory pr = _proofs();
        bytes32[] memory path = new bytes32[](1);
        path[0] = CifTypes.verifierLeaf(apprLeaf);
        pr.workflow = anchorLeaf;
        pr.workflowPath = path;
        assertEq(uint256(apprLeaf.role), 1, "the appraisal leaf is role 1");
        assertTrue(anchorLeaf.role != apprLeaf.role, "the anchor leaf carries another role");
        assertEq(anchorLeaf.sha, anchorWf, "and the header names its sha");

        bytes memory raw = _raw(
            keccak256("exec-1"), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp),
            _report(r, OUTPUT, pr)
        );
        _expectRefused(raw);
        _assertUntouched(id, p);
    }

    // RULES 77: HUB-S5 requires the proven leaf's sha to equal the header's workflowId; the appraisal leaf proves into
    // verifiersRoot correctly and only the header names another workflow.
    function test_HUB_S5_rejectsHeaderWorkflowMismatch() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        assertTrue(anchorWf != apprWf, "two different workflow ids");

        bytes memory raw = _raw(
            keccak256("exec-1"), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp),
            _okPayload(id, p)
        );
        _expectRefused(raw);
        _assertUntouched(id, p);
    }

    // ---- HUB-S6: model roots, the manifest digest and the modelsRoot proof -----------------------------------------

    // RULES 79: HUB-S6 chains receipt.modelRoot == request.modelRoot == leaf.modelRoot. A receipt naming another root
    // leaves the request's and the leaf's root unchanged (the proof still lands), so only the receipt's half fails.
    function test_HUB_S6_rejectsForeignModelRoot() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        r.modelRoot = keccak256("a different model root");
        assertTrue(r.modelRoot != p.modelRoot, "the receipt and the request differ");
        assertEq(p.modelRoot, model.modelRoot, "the request really names the registered model");

        _expectRefused(_wrap(_report(r, OUTPUT, _proofs()), keccak256("exec-1")));
        _assertUntouched(id, p);
    }

    // RULES 79-80: HUB-S6 requires leaf.manifestDigest == receipt.manifestDigest and a proof into the record's
    // modelsRoot. Rewriting the leaf's manifest digest breaks both halves of HUB-S6 and nothing else.
    function test_HUB_S6_rejectsManifestDigestMismatch() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _open();
        CifTypes.Receipt memory r = _receipt(id, p, OUTPUT, uint32(UNITS), 1);
        CifTypes.Proofs memory pr = _proofs();
        pr.model.manifestDigest = keccak256("some other manifest");
        assertTrue(pr.model.manifestDigest != r.manifestDigest, "the leaf and the receipt now differ");
        assertEq(pr.model.modelRoot, p.modelRoot, "the root the request committed to is untouched");

        _expectRefused(_wrap(_report(r, OUTPUT, pr), keccak256("exec-1")));
        _assertUntouched(id, p);
    }
}
