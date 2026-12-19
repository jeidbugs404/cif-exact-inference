// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {CifTypes} from "./CifTypes.sol";

/// @notice The read side of the anchor-set registry: the trust root every consumer and every settlement reads.
interface IAnchorRegistry {
    /// @notice An anchor set was accepted at `sequence`.
    event AnchorAccepted(uint64 indexed sequence, bytes32 indexed digest, bytes32 publishersDigest, bool rosterChanged);
    /// @notice Two validly signed sets exist for one sequence, and the evidence came while the roster that authorised
    /// that sequence still governed or within the registry's evidence window after it stopped (r69): the registry is
    /// frozen and consumers fail closed. Later evidence leaves the registry live (`LateAnchorEquivocation`).
    event AnchorEquivocation(uint64 indexed sequence, bytes32 acceptedDigest, bytes32 otherDigest);
    /// @notice r69: equivocation evidence from a roster that stopped governing at least the registry's evidence window
    /// before it arrived. It does not freeze the registry. It slashes what the signers of both sets still hold, which is
    /// nothing when the accepted set came through the forwarder (no signer bitmap) or the registry has no bond contract.
    event LateAnchorEquivocation(uint64 indexed sequence, bytes32 acceptedDigest, bytes32 otherDigest, uint64 tenureEnd);

    /// @notice Sequence of the newest accepted set.
    function headSequence() external view returns (uint64);

    /// @notice True once timely equivocation evidence was accepted (see `AnchorEquivocation`). No later set is accepted
    /// and `live()` is false forever.
    function frozen() external view returns (bool);

    /// @notice The newest accepted set.
    function head() external view returns (CifTypes.AnchorRecord memory);

    /// @notice The accepted set at `sequence`; `present` is false when none was accepted there.
    function recordAt(uint64 sequence) external view returns (CifTypes.AnchorRecord memory);

    /// @notice The signer roster committed by `publishersDigest`.
    function rosterOf(bytes32 publishersDigest) external view returns (address[] memory);

    /// @notice r69: when the publishers `publishersDigest` last stopped governing; zero while they never have.
    function tenureEnd(bytes32 publishersDigest) external view returns (uint64);

    /// @notice The head is not frozen and `now` lies in its window: new requests may be admitted against it.
    function live() external view returns (bool);
}
