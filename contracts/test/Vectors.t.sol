// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {Merkle} from "../src/Merkle.sol";
import {TraceKit} from "./TraceKit.sol";

/// @dev The library functions that take calldata, reachable from a test.
contract VecHarness {
    function signedDigest(bytes calldata raw, bytes calldata ctx) external pure returns (bytes32) {
        return ReportLib.signedDigest(raw, ctx);
    }

    function meta(bytes calldata raw) external pure returns (ReportLib.Meta memory) {
        return ReportLib.meta(raw);
    }

    function payload(bytes calldata raw) external pure returns (bytes memory) {
        return ReportLib.payload(raw);
    }

    function quorum(bytes32 d, bytes[] calldata sigs, address[] memory roster) external pure returns (uint32, uint256) {
        return ReportLib.quorum(d, sigs, roster);
    }
}

/// @notice Differential test: every value in vectors/vectors.json was produced by the pure-Python reference in ref/
/// (its own keccak256 and secp256k1). Each is recomputed here with the Solidity libraries and must match byte for byte,
/// so a second implementation of the byte formats exists and agrees with the contracts.
contract VectorsTest is Test, TraceKit {
    string internal j;
    VecHarness internal harness;

    function setUp() public {
        j = vm.readFile("../vectors/vectors.json");
        harness = new VecHarness();
        vm.chainId(31337);
    }

    function _p(string memory a, uint256 i, string memory b) internal pure returns (string memory) {
        return string.concat(a, "[", vm.toString(i), "]", b);
    }

    function test_keccak_matches_on_every_block_boundary() public view {
        for (uint256 i = 0; i < 12; ++i) {
            bytes memory m = vm.parseJsonBytes(j, _p(".keccak", i, ".msg"));
            assertEq(keccak256(m), vm.parseJsonBytes32(j, _p(".keccak", i, ".digest")), "keccak");
        }
    }

    function test_domain_tags() public view {
        assertEq(CifTypes.D_PUBLISHERS, vm.parseJsonBytes32(j, ".tags.publishers"));
        assertEq(CifTypes.D_ANCHOR, vm.parseJsonBytes32(j, ".tags.anchor"));
        assertEq(CifTypes.D_RECEIPT, vm.parseJsonBytes32(j, ".tags.receipt"));
        assertEq(CifTypes.D_REQUEST, vm.parseJsonBytes32(j, ".tags.request"));
        assertEq(CifTypes.D_OUTPUT, vm.parseJsonBytes32(j, ".tags.output"));
        assertEq(CifTypes.D_LEAF_MODEL, vm.parseJsonBytes32(j, ".tags.leafModel"));
        assertEq(CifTypes.D_LEAF_RUNTIME, vm.parseJsonBytes32(j, ".tags.leafRuntime"));
        assertEq(CifTypes.D_LEAF_VERIFIER, vm.parseJsonBytes32(j, ".tags.leafVerifier"));
        assertEq(CifTypes.D_LEAF_TRACE, vm.parseJsonBytes32(j, ".tags.leafTrace"));
        assertEq(CifTypes.D_T3_CLAIM, vm.parseJsonBytes32(j, ".tags.t3Claim"));
    }

    function test_python_secp256k1_derives_the_same_addresses() public view {
        for (uint256 i = 0; i < 5; ++i) {
            uint256 priv = uint256(vm.parseJsonBytes32(j, _p(".keys", i, ".priv")));
            assertEq(vm.addr(priv), vm.parseJsonAddress(j, _p(".keys", i, ".addr")));
        }
    }

    function _model(string memory k) internal view returns (CifTypes.ModelLeaf memory l) {
        l.modelRoot = vm.parseJsonBytes32(j, string.concat(k, ".modelRoot"));
        l.manifestDigest = vm.parseJsonBytes32(j, string.concat(k, ".manifestDigest"));
        l.manifestVersion = uint32(vm.parseJsonUint(j, string.concat(k, ".manifestVersion")));
        l.ownerKey = vm.parseJsonAddress(j, string.concat(k, ".ownerKey"));
    }

    function _verifier(string memory k) internal view returns (CifTypes.VerifierLeaf memory l) {
        l.role = uint8(vm.parseJsonUint(j, string.concat(k, ".role")));
        l.sha = vm.parseJsonBytes32(j, string.concat(k, ".sha"));
        l.validFrom = uint64(vm.parseJsonUint(j, string.concat(k, ".validFrom")));
        l.validUntil = uint64(vm.parseJsonUint(j, string.concat(k, ".validUntil")));
    }

    function test_typed_leaves() public view {
        assertEq(CifTypes.modelLeaf(_model(".leaves.model")), vm.parseJsonBytes32(j, ".leaves.model.hash"));
        assertEq(CifTypes.modelLeaf(_model(".leaves.model2")), vm.parseJsonBytes32(j, ".leaves.model2.hash"));
        CifTypes.RuntimeLeaf memory r = CifTypes.RuntimeLeaf({
            runtimeClass: vm.parseJsonBytes32(j, ".leaves.runtime.runtimeClass"),
            imageSha256: vm.parseJsonBytes32(j, ".leaves.runtime.imageSha256"),
            tee: uint8(vm.parseJsonUint(j, ".leaves.runtime.tee")),
            status: uint8(vm.parseJsonUint(j, ".leaves.runtime.status"))
        });
        assertEq(CifTypes.runtimeLeaf(r), vm.parseJsonBytes32(j, ".leaves.runtime.hash"));
        assertEq(CifTypes.verifierLeaf(_verifier(".leaves.appraisal")), vm.parseJsonBytes32(j, ".leaves.appraisal.hash"));
        assertEq(
            CifTypes.verifierLeaf(_verifier(".leaves.anchorWorkflow")), vm.parseJsonBytes32(j, ".leaves.anchorWorkflow.hash")
        );
    }

    function test_merkle_paths_verify_and_nothing_else_does() public view {
        for (uint256 t = 0; t < 6; ++t) {
            string memory k = _p(".merkle", t, "");
            bytes32 root = vm.parseJsonBytes32(j, string.concat(k, ".root"));
            bytes32[] memory leaves = vm.parseJsonBytes32Array(j, string.concat(k, ".leaves"));
            for (uint256 i = 0; i < leaves.length; ++i) {
                bytes32[] memory path = vm.parseJsonBytes32Array(j, _p(string.concat(k, ".paths"), i, ""));
                assertTrue(Merkle.verify(path, root, leaves[i]), "member");
                assertFalse(Merkle.verify(path, root, keccak256(abi.encode(leaves[i]))), "non-member");
                if (path.length != 0) {
                    path[0] = bytes32(uint256(path[0]) ^ 1);
                    assertFalse(Merkle.verify(path, root, leaves[i]), "tampered sibling");
                }
            }
        }
    }

    function _anchor(uint256 i) internal view returns (CifTypes.AnchorBody memory b) {
        string memory p = _p(".anchors", i, ".body");
        b.schema = uint16(vm.parseJsonUint(j, string.concat(p, ".schema")));
        b.sequence = uint64(vm.parseJsonUint(j, string.concat(p, ".sequence")));
        b.supersedes = vm.parseJsonBytes32(j, string.concat(p, ".supersedes"));
        b.validFrom = uint64(vm.parseJsonUint(j, string.concat(p, ".validFrom")));
        b.validUntil = uint64(vm.parseJsonUint(j, string.concat(p, ".validUntil")));
        b.maxReceiptAge = uint64(vm.parseJsonUint(j, string.concat(p, ".maxReceiptAge")));
        b.donId = uint32(vm.parseJsonUint(j, string.concat(p, ".donId")));
        b.configVersion = uint32(vm.parseJsonUint(j, string.concat(p, ".configVersion")));
        b.f = uint8(vm.parseJsonUint(j, string.concat(p, ".f")));
        b.roster = vm.parseJsonAddressArray(j, string.concat(p, ".roster"));
        b.runtimeClassesRoot = vm.parseJsonBytes32(j, string.concat(p, ".runtimeClassesRoot"));
        b.modelsRoot = vm.parseJsonBytes32(j, string.concat(p, ".modelsRoot"));
        b.devicesRoot = vm.parseJsonBytes32(j, string.concat(p, ".devicesRoot"));
        b.verifiersRoot = vm.parseJsonBytes32(j, string.concat(p, ".verifiersRoot"));
        b.vendorRootsRoot = vm.parseJsonBytes32(j, string.concat(p, ".vendorRootsRoot"));
        b.policyDigest = vm.parseJsonBytes32(j, string.concat(p, ".policyDigest"));
        b.jsonBodyDigest = vm.parseJsonBytes32(j, string.concat(p, ".jsonBodyDigest"));
    }

    function test_anchor_set_digests_and_the_publishers_digest() public view {
        for (uint256 i = 0; i < 2; ++i) {
            CifTypes.AnchorBody memory b = _anchor(i);
            assertEq(
                CifTypes.publishersDigest(b.donId, b.configVersion, b.f, b.roster),
                vm.parseJsonBytes32(j, _p(".anchors", i, ".publishersDigest")),
                "publishers"
            );
            assertEq(CifTypes.anchorDigest(b), vm.parseJsonBytes32(j, _p(".anchors", i, ".digest")), "anchor");
        }
        // the second set supersedes the first by its digest
        assertEq(_anchor(1).supersedes, vm.parseJsonBytes32(j, ".anchors[0].digest"));
    }

    /// @dev v17: the trace leaf a tier-3 receipt carries, and the claim id `ReceiptDispute.claimIdOf` derives (T3.t.sol
    /// pins the contract's claim id to the same formula with a literal tag).
    function test_trace_leaf_and_t3_claim_id() public view {
        CifTypes.TraceLeaf memory l = CifTypes.TraceLeaf({
            traceRoot: vm.parseJsonBytes32(j, ".leaves.trace.traceRoot"),
            steps: uint32(vm.parseJsonUint(j, ".leaves.trace.steps")),
            specId: vm.parseJsonBytes32(j, ".leaves.trace.specId"),
            finalStateHash: vm.parseJsonBytes32(j, ".leaves.trace.finalStateHash")
        });
        assertEq(CifTypes.traceLeaf(l), vm.parseJsonBytes32(j, ".leaves.trace.hash"), "trace leaf");
        bytes32 id = keccak256(
            abi.encode(
                CifTypes.D_T3_CLAIM,
                vm.parseJsonAddress(j, ".t3Claim.hub"),
                vm.parseJsonBytes32(j, ".t3Claim.requestId"),
                vm.parseJsonBytes32(j, ".t3Claim.rootChallenger")
            )
        );
        assertEq(id, vm.parseJsonBytes32(j, ".t3Claim.id"), "claim id");
    }

    /// @dev The leaf of one state in a trace root. `DisputeBisection._leaf` is private; every test tree is built with
    /// `TraceKit._leaf`, which this pins to the reference, and mutants D100 to D102 show the game must agree with it.
    function test_trace_state_leaf() public view {
        assertEq(
            _leaf(vm.parseJsonUint(j, ".leaves.traceState.index"), vm.parseJsonBytes(j, ".leaves.traceState.state")),
            vm.parseJsonBytes32(j, ".leaves.traceState.hash")
        );
    }

    function test_request_id_and_output_commitment() public view {
        bytes32 id = CifTypes.requestId(
            vm.parseJsonAddress(j, ".request.hub"),
            vm.parseJsonAddress(j, ".request.requester"),
            vm.parseJsonUint(j, ".request.nonce")
        );
        assertEq(id, vm.parseJsonBytes32(j, ".request.requestId"));
        assertEq(
            CifTypes.outputCommitment(id, vm.parseJsonBytes(j, ".output.output")),
            vm.parseJsonBytes32(j, ".output.commitment")
        );
        assertEq(CifTypes.outputCommitment(id, ""), vm.parseJsonBytes32(j, ".output.commitmentOfEmpty"));
    }

    function _receipt() internal view returns (CifTypes.Receipt memory r) {
        string memory p = ".receipt.fields";
        r.chainId = vm.parseJsonUint(j, string.concat(p, ".chainId"));
        r.hub = vm.parseJsonAddress(j, string.concat(p, ".hub"));
        r.requestId = vm.parseJsonBytes32(j, string.concat(p, ".requestId"));
        r.anchorSequence = uint64(vm.parseJsonUint(j, string.concat(p, ".anchorSequence")));
        r.anchorDigest = vm.parseJsonBytes32(j, string.concat(p, ".anchorDigest"));
        r.modelRoot = vm.parseJsonBytes32(j, string.concat(p, ".modelRoot"));
        r.manifestDigest = vm.parseJsonBytes32(j, string.concat(p, ".manifestDigest"));
        r.runtimeClass = vm.parseJsonBytes32(j, string.concat(p, ".runtimeClass"));
        r.tier = uint8(vm.parseJsonUint(j, string.concat(p, ".tier")));
        r.k = uint8(vm.parseJsonUint(j, string.concat(p, ".k")));
        r.attesterBitmap = uint32(vm.parseJsonUint(j, string.concat(p, ".attesterBitmap")));
        r.queryCommitment = vm.parseJsonBytes32(j, string.concat(p, ".queryCommitment"));
        r.recipientsDigest = vm.parseJsonBytes32(j, string.concat(p, ".recipientsDigest"));
        r.paramsDigest = vm.parseJsonBytes32(j, string.concat(p, ".paramsDigest"));
        r.outputCommitment = vm.parseJsonBytes32(j, string.concat(p, ".outputCommitment"));
        r.units = uint32(vm.parseJsonUint(j, string.concat(p, ".units")));
        r.evidenceRoot = vm.parseJsonBytes32(j, string.concat(p, ".evidenceRoot"));
        r.appraisalDigest = vm.parseJsonBytes32(j, string.concat(p, ".appraisalDigest"));
        r.executedAt = uint64(vm.parseJsonUint(j, string.concat(p, ".executedAt")));
    }

    function test_receipt_digest() public view {
        assertEq(CifTypes.receiptDigest(_receipt()), vm.parseJsonBytes32(j, ".receipt.digest"));
    }

    function test_report_header_payload_digest_and_python_signatures() public view {
        bytes memory raw = vm.parseJsonBytes(j, ".report.raw");
        bytes memory ctx = vm.parseJsonBytes(j, ".report.context");
        ReportLib.Meta memory m = harness.meta(raw);
        assertEq(m.version, uint8(vm.parseJsonUint(j, ".report.header.version")));
        assertEq(m.executionId, vm.parseJsonBytes32(j, ".report.header.executionId"));
        assertEq(m.timestamp, uint32(vm.parseJsonUint(j, ".report.header.timestamp")));
        assertEq(m.donId, uint32(vm.parseJsonUint(j, ".report.header.donId")));
        assertEq(m.configVersion, uint32(vm.parseJsonUint(j, ".report.header.configVersion")));
        assertEq(m.workflowId, vm.parseJsonBytes32(j, ".report.header.workflowId"));
        assertEq(bytes10(m.workflowName), bytes10(vm.parseJsonBytes(j, ".report.header.workflowName")));
        assertEq(m.workflowOwner, vm.parseJsonAddress(j, ".report.header.workflowOwner"));
        assertEq(m.reportId, bytes2(vm.parseJsonBytes(j, ".report.header.reportId")));
        assertEq(harness.payload(raw), vm.parseJsonBytes(j, ".report.payload"));

        bytes32 d = harness.signedDigest(raw, ctx);
        assertEq(d, vm.parseJsonBytes32(j, ".report.signedDigest"));

        // every Python signature recovers to its signer with the EVM's ecrecover, and the contract's strict quorum
        // rule accepts them: two signatures give bitmap 0b11, four give 0b1111
        address[] memory roster = new address[](4);
        bytes[] memory sigs = new bytes[](4);
        for (uint256 i = 0; i < 4; ++i) {
            string memory k = _p(".report.sigs", i, "");
            roster[i] = vm.parseJsonAddress(j, string.concat(k, ".signer"));
            sigs[i] = vm.parseJsonBytes(j, string.concat(k, ".sig65"));
            assertEq(
                ecrecover(
                    d,
                    uint8(vm.parseJsonUint(j, string.concat(k, ".v"))) + 27,
                    vm.parseJsonBytes32(j, string.concat(k, ".r")),
                    vm.parseJsonBytes32(j, string.concat(k, ".s"))
                ),
                roster[i]
            );
        }
        bytes[] memory two = new bytes[](2);
        two[0] = sigs[0];
        two[1] = sigs[1];
        (uint32 bitmap, uint256 count) = harness.quorum(d, two, roster);
        assertEq(bitmap, 3);
        assertEq(count, 2);
        (bitmap, count) = harness.quorum(d, sigs, roster);
        assertEq(bitmap, 15);
        assertEq(count, 4);
    }
}
