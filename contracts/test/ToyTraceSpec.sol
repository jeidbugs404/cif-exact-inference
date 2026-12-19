// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ToyVM} from "./ToyVM.sol";
import {ITraceSpec} from "../src/ITraceSpec.sol";
import {CifTypes} from "../src/CifTypes.sol";

/// @title ToyTraceSpec: the toy runtime as a tier-3 trace specification.
/// @notice State 0 of a request is the canonical ToyVM state whose value is the low 64 bits of keccak256 over what the
/// requester committed to (so 64 doubling steps cannot overflow the 128-bit value). The output of a trace is its final
/// state's 32 bytes, so the output commitment is `CifTypes.outputCommitment(requestId, finalState)`.
contract ToyTraceSpec is ToyVM, ITraceSpec {
    /// @notice v22 M1: the steps one unit buys under this specification. Zero (the default) means it does not bind
    /// units to steps, so every earlier fixture's receipt keeps its meaning. This is a test contract: a fixture sets it
    /// before the dispute contract reads it once at construction, and a deployed specification would fix it for life.
    uint256 public stepsPerUnit;

    /// @notice Set the steps one unit buys. Test-only, and the only writer.
    function setStepsPerUnit(uint256 s) external {
        stepsPerUnit = s;
    }

    function specId() external pure returns (bytes32) {
        return keccak256("cif17/spec/toy-vm/v1");
    }

    function initialState(bytes32 requestId, bytes32 queryCommitment, bytes32 paramsDigest, bytes32 modelRoot)
        external
        pure
        returns (bytes memory)
    {
        uint64 v = uint64(uint256(keccak256(abi.encode(requestId, queryCommitment, paramsDigest, modelRoot))));
        return abi.encodePacked(bytes32(uint256(v) << 128));
    }

    function outputCommitmentOf(bytes32 requestId, bytes calldata finalState) external pure returns (bytes32) {
        return CifTypes.outputCommitment(requestId, finalState);
    }

    /// @notice A ToyVM state is exactly 32 bytes.
    function maxStateBytes() external pure virtual returns (uint256) {
        return 32;
    }

    /// @notice v22 M2: the toy runtime's final marker. ToyVM has no halt instruction: its step rule refuses every state
    /// whose last 16 bytes are not zero (`not a state of this runtime: no successor`) and never produces one, so no
    /// transition leaves such a state or enters it. This specification declares exactly those states final: the run has
    /// left the runtime's state space and cannot continue, which is the strongest finality a rule with no halt can
    /// express (a QVM state, by contrast, halts in HALTED and stays there). A trace's first final state is therefore the
    /// state the rule cannot step out of, and `steps` in a padded receipt is a claim that no such state occurs before it.
    /// A state of any other length is malformed and not final.
    function isFinal(bytes calldata state) external pure returns (bool) {
        if (state.length != 32) return false;
        return (uint256(bytes32(state)) & type(uint128).max) != 0;
    }
}
