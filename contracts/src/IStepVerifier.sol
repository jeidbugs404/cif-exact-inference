// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title One-step verifier for a committed execution trace (T3).
/// @notice `verifyStep(index, stateIn, stateOut)` must return true exactly when `stateOut` is the correct successor of
/// `stateIn` at `index` for the deterministic runtime the trace was produced by, compared byte for byte: each input has at
/// most one accepted output. A verifier that ignores bytes of a state (padding, unused fields, a non-canonical encoding)
/// accepts two different successors, and the bisection game can then decide nothing. It must also return rather than
/// revert on malformed states. In this repository the implementation is
/// `test/ToyVM.sol`; a production deployment would name a validity proof (T4) or a referee quorum. The verifier is a trust
/// root either way: the bisection game decides *where* the two traces disagree, never *whether the runtime is honest*.
interface IStepVerifier {
    function verifyStep(uint32 index, bytes calldata stateIn, bytes calldata stateOut) external view returns (bool);
}
