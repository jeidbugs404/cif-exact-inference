// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";

/// @dev r67: the receipt's 20th static word (the payee digest) is inside `receiptDigest`, and a report body that
/// carries a packed payee blob still decodes through the hub's `ReceiptReport` prefix, records intact.
contract PayeeEncodingTest is Test {
    function _receipt(bytes32 payeesDigest) internal pure returns (CifTypes.Receipt memory r) {
        r = CifTypes.Receipt({
            chainId: 1,
            hub: address(0x1111),
            requestId: bytes32(uint256(1)),
            anchorSequence: 7,
            anchorDigest: bytes32(uint256(2)),
            modelRoot: bytes32(uint256(3)),
            manifestDigest: bytes32(uint256(4)),
            runtimeClass: bytes32(uint256(5)),
            tier: 1,
            k: 1,
            attesterBitmap: 1,
            queryCommitment: bytes32(0),
            recipientsDigest: bytes32(0),
            paramsDigest: bytes32(0),
            outputCommitment: bytes32(uint256(6)),
            units: 1,
            evidenceRoot: bytes32(0),
            appraisalDigest: bytes32(0),
            executedAt: 1000,
            payeesDigest: payeesDigest
        });
    }

    function _proofsEmpty() internal pure returns (CifTypes.Proofs memory pr) {
        pr.modelPath = new bytes32[](0);
        pr.runtimePath = new bytes32[](0);
        pr.workflowPath = new bytes32[](0);
    }

    function test_digest_changes_with_the_payee_word() public pure {
        bytes32 d0 = CifTypes.receiptDigest(_receipt(0));
        bytes32 d1 = CifTypes.receiptDigest(_receipt(bytes32(uint256(1))));
        assertTrue(d0 != d1);
    }

    function test_tier3_body_still_decodes_as_a_receipt_report_prefix() public pure {
        // the packed payee blob: 22-byte records, address(20) || bps(2, big-endian)
        bytes memory payBlob = abi.encodePacked(address(0xAA01), uint16(7000), address(0xAA02), uint16(3000));
        assertEq(payBlob.length, 44);
        bytes32 digest = keccak256(payBlob);
        bytes memory out = hex"1234";
        ReceiptDispute.TraceReport memory tr = ReceiptDispute.TraceReport({
            kind: CifTypes.KIND_RECEIPT,
            receipt: _receipt(digest),
            output: out,
            proofs: _proofsEmpty(),
            payees: payBlob,
            trace: CifTypes.TraceLeaf({
                traceRoot: bytes32(0),
                steps: 3,
                specId: bytes32(uint256(9)),
                finalStateHash: bytes32(0)
            }),
            tracePath: new bytes32[](0)
        });
        bytes memory body = abi.encode(tr);
        InferenceHub.ReceiptReport memory rr = abi.decode(body, (InferenceHub.ReceiptReport));
        assertEq(rr.kind, CifTypes.KIND_RECEIPT);
        assertEq(rr.payees.length, 44, "the packed blob survives the prefix decode");
        assertEq(keccak256(rr.payees), digest);
        assertEq(rr.receipt.payeesDigest, digest);
        assertEq(keccak256(rr.output), keccak256(out));
        // and the records unpack back out of the decoded blob
        bytes memory b = rr.payees;
        address a0;
        uint16 bps0;
        address a1;
        uint16 bps1;
        assembly {
            a0 := shr(96, mload(add(b, 0x20)))
            bps0 := shr(240, mload(add(b, 0x34)))
            a1 := shr(96, mload(add(b, 0x36)))
            bps1 := shr(240, mload(add(b, 0x4a)))
        }
        assertEq(a0, address(0xAA01));
        assertEq(bps0, 7000);
        assertEq(a1, address(0xAA02));
        assertEq(bps1, 3000);
    }
}
