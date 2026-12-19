// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/// @title CifTypes: the objects of the CIF v15 settlement protocol, their domain tags and their digests.
/// @notice Every digest is keccak256 over `abi.encode` of a domain tag and STATIC words only, so an off-chain
/// implementation reproduces it by concatenating 32-byte words (Appendix B of SPEC.md). Dynamic data (a roster, an
/// output) enters a digest only through its own hash.
library CifTypes {
    // ---- domain tags --------------------------------------------------------------------------------------------
    bytes32 internal constant D_PUBLISHERS = keccak256("cif15/publishers");
    bytes32 internal constant D_ANCHOR = keccak256("cif15/anchor-set");
    bytes32 internal constant D_RECEIPT = keccak256("cif15/receipt-v2");
    bytes32 internal constant D_REQUEST = keccak256("cif15/request");
    bytes32 internal constant D_OUTPUT = keccak256("cif15/output");
    bytes32 internal constant D_LEAF_MODEL = keccak256("cif15/leaf/model");
    bytes32 internal constant D_LEAF_RUNTIME = keccak256("cif15/leaf/runtime-class");
    bytes32 internal constant D_LEAF_VERIFIER = keccak256("cif15/leaf/verifier");
    bytes32 internal constant D_LEAF_TRACE = keccak256("cif17/leaf/trace");
    bytes32 internal constant D_T3_CLAIM = keccak256("cif17/t3-claim");
    /// @dev v22 M2: the prefix claim's own id domain, so a prefix claim at `h` and an output claim with the same caller
    /// and root never collide, and prefix claims at different `h` are separate claims (review R2e).
    bytes32 internal constant D_T3_PREFIX = keccak256("cif17/t3-prefix");

    // ---- report kinds (first word of every report payload) ---------------------------------------------------------
    uint8 internal constant KIND_ANCHOR = 1;
    uint8 internal constant KIND_RECEIPT = 2;

    // ---- enumerations carried as small integers ------------------------------------------------------------------
    uint8 internal constant TIER_T1 = 1; // one attested executor, appraised by the quorum
    uint8 internal constant TIER_T2 = 2; // k of n attested executors agree
    uint8 internal constant TIER_T3 = 3; // one attested executor whose committed trace anyone may dispute (ReceiptDispute)
    uint8 internal constant STATUS_ADMITTED = 1; // a runtime class that may serve
    uint8 internal constant STATUS_REVOKED = 2;
    uint8 internal constant ROLE_APPRAISAL_WORKFLOW = 1; // sha256 field is a CRE workflow id
    uint8 internal constant ROLE_ANCHOR_WORKFLOW = 2; // the workflow that publishes anchor sets

    uint256 internal constant MAX_ROSTER = 31; // the KeystoneForwarder's own MAX_ORACLES

    /// @dev Where a proven double-signer's own share goes instead of back to it: destroyed, not returned.
    address internal constant BURN_ADDRESS = address(0x000000000000000000000000000000000000dEaD);

    /// @dev The largest bond an account may hold and the largest `minBond` or `minPenalty` tier 3 accepts (v20.1 D11):
    /// any amount at most this, times at most 10,000, fits in 256 bits.
    uint256 internal constant MAX_AMOUNT = type(uint256).max / 10_000;

    // ---- the anchor set -------------------------------------------------------------------------------------------
    /// @dev The on-chain form of the v14 anchor set. The five tables are committed as Merkle roots over typed leaves
    /// (below); `jsonBodyDigest` binds the v14 canonical-JSON body this commitment was derived from.
    struct AnchorBody {
        uint16 schema; // must equal 15
        uint64 sequence;
        bytes32 supersedes; // digest of the accepted predecessor; zero only at genesis
        uint64 validFrom;
        uint64 validUntil;
        uint64 maxReceiptAge; // seconds a receipt may lag its execution time
        uint32 donId;
        uint32 configVersion;
        uint8 f;
        address[] roster; // the oracle network's signer addresses, in the order attester bitmaps index
        bytes32 runtimeClassesRoot;
        bytes32 modelsRoot;
        bytes32 devicesRoot;
        bytes32 verifiersRoot;
        bytes32 vendorRootsRoot;
        bytes32 policyDigest;
        bytes32 jsonBodyDigest;
    }

    /// @dev What the registry keeps per accepted sequence.
    struct AnchorRecord {
        bool present;
        bytes32 digest;
        bytes32 supersedes;
        uint64 validFrom;
        uint64 validUntil;
        uint64 maxReceiptAge;
        uint32 donId;
        uint32 configVersion;
        uint8 f;
        bytes32 publishersDigest;
        bytes32 runtimeClassesRoot;
        bytes32 modelsRoot;
        bytes32 devicesRoot;
        bytes32 verifiersRoot;
        bytes32 vendorRootsRoot;
        bytes32 policyDigest;
        bytes32 jsonBodyDigest;
        uint32 acceptedBitmap; // roster indices that signed the bundle this record was accepted from; 0 in forwarder mode
    }

    // ---- typed table leaves ----------------------------------------------------------------------------------------
    struct ModelLeaf {
        bytes32 modelRoot; // commitment to the confidential weights (Section 3 of SPEC.md)
        bytes32 manifestDigest;
        uint32 manifestVersion;
        address ownerKey; // the key that signed the manifest
    }

    struct RuntimeLeaf {
        bytes32 runtimeClass;
        bytes32 imageSha256;
        uint8 tee; // 1 tdx, 2 snp, 3 nvcc
        uint8 status; // STATUS_*
    }

    struct VerifierLeaf {
        uint8 role; // ROLE_*
        bytes32 sha; // for the workflow roles: the CRE workflow id
        uint64 validFrom;
        uint64 validUntil;
    }

    /// @dev A tier-3 receipt's commitment to its execution trace, carried as one leaf of `Receipt.evidenceRoot`.
    struct TraceLeaf {
        bytes32 traceRoot; // Merkle root over keccak256(uint32 index || state) for states 0 .. steps (DisputeBisection)
        uint32 steps; // number of transitions
        bytes32 specId; // the trace specification (runtime, state encoding, step function) the trace follows
        bytes32 finalStateHash; // keccak256 of state `steps`; it must open to the receipt's output commitment
    }

    // ---- the receipt: what the oracle network signs about one request ----------------------------------------------
    /// @dev All members are static, so `abi.encode(D_RECEIPT, r)` is the concatenation of their words.
    struct Receipt {
        uint256 chainId;
        address hub;
        bytes32 requestId;
        uint64 anchorSequence;
        bytes32 anchorDigest;
        bytes32 modelRoot;
        bytes32 manifestDigest;
        bytes32 runtimeClass;
        uint8 tier;
        uint8 k;
        uint32 attesterBitmap;
        bytes32 queryCommitment;
        bytes32 recipientsDigest;
        bytes32 paramsDigest;
        bytes32 outputCommitment;
        uint32 units;
        bytes32 evidenceRoot;
        bytes32 appraisalDigest;
        uint64 executedAt;
        bytes32 payeesDigest; // keccak256 of the packed payee blob (22*n bytes); zero = the released roster split
    }

    struct Proofs {
        ModelLeaf model;
        bytes32[] modelPath;
        RuntimeLeaf runtime;
        bytes32[] runtimePath;
        VerifierLeaf workflow;
        bytes32[] workflowPath;
    }

    // ---- digests --------------------------------------------------------------------------------------------------
    function publishersDigest(uint32 donId, uint32 configVersion, uint8 f, address[] memory roster)
        internal
        pure
        returns (bytes32)
    {
        // abi.encodePacked of an address array pads every element to 32 bytes.
        return keccak256(abi.encode(D_PUBLISHERS, donId, configVersion, f, keccak256(abi.encodePacked(roster))));
    }

    function anchorDigest(AnchorBody memory b) internal pure returns (bytes32) {
        // Two abi.encode calls of whole words, concatenated: byte-identical to one abi.encode of all fifteen words, and
        // within the stack budget.
        bytes memory head =
            abi.encode(D_ANCHOR, b.schema, b.sequence, b.supersedes, b.validFrom, b.validUntil, b.maxReceiptAge);
        bytes memory tail = abi.encode(
            publishersDigest(b.donId, b.configVersion, b.f, b.roster),
            b.runtimeClassesRoot,
            b.modelsRoot,
            b.devicesRoot,
            b.verifiersRoot,
            b.vendorRootsRoot,
            b.policyDigest,
            b.jsonBodyDigest
        );
        return keccak256(bytes.concat(head, tail));
    }

    function receiptDigest(Receipt memory r) internal pure returns (bytes32) {
        return keccak256(abi.encode(D_RECEIPT, r));
    }

    function outputCommitment(bytes32 reqId, bytes memory output) internal pure returns (bytes32) {
        return keccak256(abi.encode(D_OUTPUT, reqId, keccak256(output)));
    }

    function modelLeaf(ModelLeaf memory l) internal pure returns (bytes32) {
        return keccak256(abi.encode(D_LEAF_MODEL, l.modelRoot, l.manifestDigest, l.manifestVersion, l.ownerKey));
    }

    function runtimeLeaf(RuntimeLeaf memory l) internal pure returns (bytes32) {
        return keccak256(abi.encode(D_LEAF_RUNTIME, l.runtimeClass, l.imageSha256, l.tee, l.status));
    }

    function verifierLeaf(VerifierLeaf memory l) internal pure returns (bytes32) {
        return keccak256(abi.encode(D_LEAF_VERIFIER, l.role, l.sha, l.validFrom, l.validUntil));
    }

    function traceLeaf(TraceLeaf memory l) internal pure returns (bytes32) {
        return keccak256(abi.encode(D_LEAF_TRACE, l.traceRoot, l.steps, l.specId, l.finalStateHash));
    }

    function requestId(address hub, address requester, uint256 nonce) internal view returns (bytes32) {
        return keccak256(abi.encode(D_REQUEST, block.chainid, hub, requester, nonce));
    }
}
