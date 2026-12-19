// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/// @title ReportLib: the framing and the signature rule of a Chainlink CRE report, re-implemented byte for byte.
/// @notice The layout and the signed digest are those of KeystoneForwarder at chainlink-evm commit
/// b6427ea1f4847d640abdf24dbd6c6f01d7799d59 (lib/chainlink-evm/PIN.json): a 109-byte metadata header
/// (version 1, workflow execution id 32, timestamp 4, don id 4, config version 4, workflow id 32, workflow name 10,
/// workflow owner 20, report id 2) followed by the payload, and signatures over
/// `keccak256(abi.encodePacked(keccak256(rawReport), reportContext))`. Re-implementing it lets a deployment verify the
/// oracle network's quorum itself (direct mode) instead of trusting the forwarder contract (forwarder mode).
library ReportLib {
    uint256 internal constant METADATA_LENGTH = 109;
    uint256 internal constant SIGNATURE_LENGTH = 65;

    /// @dev One signed report as it travels: the bytes the nodes signed (header and payload), the report context, and the
    /// signatures over `signedDigest`.
    struct Bundle {
        bytes rawReport;
        bytes context;
        bytes[] sigs;
    }

    struct Meta {
        uint8 version;
        bytes32 executionId;
        uint32 timestamp;
        uint32 donId;
        uint32 configVersion;
        bytes32 workflowId;
        bytes10 workflowName;
        address workflowOwner;
        bytes2 reportId;
    }

    error ReportTooShort(uint256 length);
    error BadSignatureLength(uint256 length);
    error BadSignature();
    error ForeignSigner(address signer);
    error DuplicateSigner(address signer);
    error BadForwarderMetadata(uint256 length);

    /// @notice Parse the 109-byte header of a raw report.
    function meta(bytes calldata raw) internal pure returns (Meta memory m) {
        if (raw.length < METADATA_LENGTH) revert ReportTooShort(raw.length);
        m.version = uint8(raw[0]);
        m.executionId = bytes32(raw[1:33]);
        m.timestamp = uint32(bytes4(raw[33:37]));
        m.donId = uint32(bytes4(raw[37:41]));
        m.configVersion = uint32(bytes4(raw[41:45]));
        m.workflowId = bytes32(raw[45:77]);
        m.workflowName = bytes10(raw[77:87]);
        m.workflowOwner = address(bytes20(raw[87:107]));
        m.reportId = bytes2(raw[107:109]);
    }

    /// @notice The payload that follows the header.
    function payload(bytes calldata raw) internal pure returns (bytes calldata) {
        if (raw.length < METADATA_LENGTH) revert ReportTooShort(raw.length);
        return raw[METADATA_LENGTH:];
    }

    /// @notice What the forwarder hands a receiver as `metadata`: workflow id, name, owner, then the report id: the 64-byte
    /// slice raw[45:109] (any other length is refused).
    function forwarderMetadata(bytes calldata metadata)
        internal
        pure
        returns (bytes32 workflowId, bytes10 workflowName, address workflowOwner)
    {
        if (metadata.length != 64) revert BadForwarderMetadata(metadata.length);
        workflowId = bytes32(metadata[0:32]);
        workflowName = bytes10(metadata[32:42]);
        workflowOwner = address(bytes20(metadata[42:62]));
    }

    /// @notice The 32-byte value the oracle nodes sign.
    function signedDigest(bytes calldata raw, bytes calldata context) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(keccak256(raw), context));
    }

    /// @notice Recover every signer, require each to be a distinct member of `roster`, and return the bitmap of the
    /// roster indices that signed and their count. Any foreign, malformed or repeated signature reverts: there is no
    /// "count the valid ones" mode, so an input has exactly one reading. Accepts v as 0/1 (the forwarder's form) or
    /// 27/28.
    function quorum(bytes32 digest, bytes[] calldata sigs, address[] memory roster)
        internal
        pure
        returns (uint32 bitmap, uint256 count)
    {
        for (uint256 i = 0; i < sigs.length; ++i) {
            bytes calldata s = sigs[i];
            if (s.length != SIGNATURE_LENGTH) revert BadSignatureLength(s.length);
            uint8 v = uint8(s[64]);
            if (v < 27) v += 27;
            if (v != 27 && v != 28) revert BadSignature();
            address signer = ecrecover(digest, v, bytes32(s[0:32]), bytes32(s[32:64]));
            if (signer == address(0)) revert BadSignature();
            uint256 idx = type(uint256).max;
            for (uint256 j = 0; j < roster.length; ++j) {
                if (roster[j] == signer) {
                    idx = j;
                    break;
                }
            }
            if (idx == type(uint256).max) revert ForeignSigner(signer);
            uint32 bit = uint32(1) << uint32(idx);
            if (bitmap & bit != 0) revert DuplicateSigner(signer);
            bitmap |= bit;
            ++count;
        }
    }

    function popcount(uint32 x) internal pure returns (uint256 n) {
        while (x != 0) {
            x &= x - 1;
            ++n;
        }
    }
}
