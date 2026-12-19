// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/// @notice What a DAO or protocol contract implements to receive a certified inference from an InferenceHub.
/// @dev The hub calls with a bounded gas allowance through a low-level call whose failure is only logged
/// (`CallbackFailed`): a reverting or greedy consumer cannot block settlement, and the same result stays readable
/// through `InferenceHub.resultOf`. A consumer MUST check that
/// `msg.sender` is the hub it asked and that `res.requestId` is one it issued.
interface IInferenceConsumer {
    struct Result {
        bytes32 requestId;
        bytes32 modelRoot; // which confidential weights ran
        bytes32 manifestDigest;
        bytes32 runtimeClass; // which measured stack ran them
        uint64 anchorSequence; // which anchor set governed the check
        bytes32 anchorDigest;
        uint8 tier; // 1: one attested executor, 2: k of n attested executors agree
        uint32 attesterBitmap; // roster indices that executed; abstainers are the roster minus these
        bytes32 outputCommitment; // keccak256(abi.encode(D_OUTPUT, requestId, keccak256(output)))
        bytes32 receiptDigest; // the digest the oracle quorum signed
        bytes32 evidenceRoot; // Merkle root of the public evidence items behind the receipt
        uint32 units; // billable units that were executed
        bool final_; // the finality window has closed with no contradicting evidence
    }

    /// @param output the opened answer when the request asked to reveal it; empty when only the commitment is public.
    function onCertifiedInference(Result calldata res, bytes calldata output) external;
}

/// @notice Optional second callback: the finality window of a settled request closed with no equivocation evidence.
interface IFinalityListener {
    function onInferenceFinal(bytes32 requestId) external;
}
