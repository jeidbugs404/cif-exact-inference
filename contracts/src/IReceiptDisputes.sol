// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/// @title What the hub asks of the contract that runs tier-3 disputes (`ReceiptDispute`).
interface IReceiptDisputes {
    /// @notice The runtime class every tier-3 request must name: the runtime the trace specification models.
    function runtimeClass() external view returns (bytes32);

    /// @notice The shortest finality window a tier-3 request may ask for: the time anyone has to open a challenge.
    function minChallengeWindow() external view returns (uint64);

    /// @notice Challenges opened against `requestId` and not yet settled. The hub refuses finality while it is not zero.
    function liveChallenges(bytes32 requestId) external view returns (uint256);

    /// @notice Called by the hub while settling a tier-3 receipt, with the report payload. Reverts unless the payload
    /// carries, after the fields of a receipt report, a trace leaf of this contract's specification with at least one step
    /// and its path into the receipt's `evidenceRoot`; a receipt nobody could challenge is never accepted. Since v20 the
    /// receipt's liability `L = I + R + K` is reserved here (v20 D1/D2), which is the tier-3 minimum stake, and when
    /// `consentBySignature` is true (forwarder mode, which recovers no signatures) the payload also carries the named
    /// attester's own signature over the receipt digest (v20 D2, V19-O11). Since v22 (M1) the receipt's `units` must also
    /// be at most `ceil(steps / stepsPerUnit())` of the specification, so a receipt cannot charge more than its trace
    /// buys; a specification whose `stepsPerUnit` is zero leaves units signed only, as on tiers 1 and 2.
    function checkTrace(bytes calldata reportPayload, bool consentBySignature) external;

    /// @notice Called by the hub after settlement with the charge the hub is holding for this receipt: the escrow the
    /// receipt's money is paid from, and the split saved at settlement (v20 D3). The hub has already transferred the
    /// tokens to this contract.
    function creditFee(bytes32 id, uint256 escrow, uint256 fee, uint256 payout) external;

    /// @notice True when `finalize` may write the receipt's finality: the window is over, no challenge is live, the
    /// receipt is live and not unsafe, or it was already closed as VALID (v20 D4/D6).
    function canFinalize(bytes32 id) external view returns (bool);

    /// @notice Called by the hub once, before the consumer callback: the receipt becomes VALID, its liability is released
    /// and its held charge is paid out (v20 D4).
    function onFinal(bytes32 id) external;

    /// @notice The receipt's status: 1 LIVE, 2 VALID, 3 INVALID, 4 INDETERMINATE (v20 D4).
    function statusOf(bytes32 id) external view returns (uint8);
}
