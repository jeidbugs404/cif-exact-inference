// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IStepVerifier} from "./IStepVerifier.sol";

/// @title A trace specification for tier T3: the step verifier plus the two ends of a trace.
/// @notice `initialState` is state 0 of every trace for a request: a pure function of what the requester committed to, so
/// neither side of a dispute chooses it. `outputCommitmentOf` maps a final state to the output commitment a receipt would
/// carry for it (`CifTypes.outputCommitment`); a receipt whose trace ends in a state that does not map to its own
/// commitment cannot be defended. Both must be deterministic and must return rather than revert on any input. The step
/// function is `verifyStep`, with the exactness requirement of `IStepVerifier`.
interface ITraceSpec is IStepVerifier {
    function specId() external view returns (bytes32);

    /// @notice The steps one unit buys under this specification, fixed for the specification's life (v22 M1): a tier-3
    /// receipt's `units` may not exceed `ceil(steps / stepsPerUnit())`, so an attester may charge less than its trace
    /// allows and never more. Zero means the specification does not bind units to steps: the receipt's units are then
    /// only signed, as on tiers 1 and 2. A requester that pins `specId` therefore knows which rule applies to its
    /// receipt's charge.
    function stepsPerUnit() external view returns (uint256);

    function initialState(bytes32 requestId, bytes32 queryCommitment, bytes32 paramsDigest, bytes32 modelRoot)
        external
        view
        returns (bytes memory);

    function outputCommitmentOf(bytes32 requestId, bytes calldata finalState) external view returns (bytes32);

    /// @notice True exactly for the specification's final statuses: the states in which a trace has ended (QVM v1:
    /// HALTED and FAULT; QVM v2: HALTED, TRAP and FAULT). A malformed state is not final: this returns false for one and
    /// never reverts, as does every function here. v22 M2's prefix claim reads it: a challenger's state at its terminal
    /// index `h` must be final, and a respondent whose committed trace is final before its `steps` loses at once (the
    /// game's `cause = PADDED`): `steps` must be the index of the trace's first final state, or the charge it meters is
    /// padded.
    function isFinal(bytes calldata state) external view returns (bool);

    /// @notice The largest state, in bytes, a trace of this specification holds (nonzero). The dispute game is built with
    /// it as its cap and refuses a longer state wherever one is proven, so `decide`, which carries three proven states,
    /// always has a bounded size (reviews r4.1 A-G1 and r4.2 R42-1).
    function maxStateBytes() external view returns (uint256);
}
