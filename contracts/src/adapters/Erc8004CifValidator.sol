// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {CifTypes} from "../CifTypes.sol";
import {InferenceHub} from "../InferenceHub.sol";

/// @notice The ERC-8004 (Trustless Agents, Draft) validation registry functions this adapter calls.
interface IErc8004ValidationRegistry {
    function getIdentityRegistry() external view returns (address);

    function validationResponse(
        bytes32 requestHash,
        uint8 response,
        string calldata responseURI,
        bytes32 responseHash,
        string calldata tag
    ) external;

    function getValidationStatus(bytes32 requestHash)
        external
        view
        returns (
            address validatorAddress,
            uint256 agentId,
            uint8 response,
            bytes32 responseHash,
            string memory tag,
            uint256 lastUpdate
        );
}

/// @notice The ERC-8004 identity registry functions this adapter reads: the agent's ERC-721 owner and its verified
/// wallet.
interface IErc8004IdentityRegistry {
    function ownerOf(uint256 agentId) external view returns (address);

    function getAgentWallet(uint256 agentId) external view returns (address);
}

/// @notice The one view of the hub's tier-3 dispute contract (`ReceiptDispute`) this adapter reads: a receipt's
/// horizon T*, fixed at settlement.
interface ICifReceiptHorizon {
    function tStarOf(bytes32 requestId) external view returns (uint64);
}

/// @title An ERC-8004 validator that reports what one InferenceHub certified
/// @notice An agent claims that CIF request `cifRequestId` answered the output whose keccak256 is `outputHash`. It files
/// `requestHashOf(cifRequestId, outputHash, salt)` with the ERC-8004 validation registry, naming this contract as the
/// validator, and anyone may then call `post`, which copies the hub's current verdict on the claim into the registry.
/// The response is 100 when the hub settled the request, nothing tainted it, the answer it certified is the claimed
/// one and, at tier 3, the receipt has not reached its horizon T* without becoming final; otherwise 0. The tag says
/// why and how firmly: `cif-<state>-t<tier>`, where state is `settled` (not final yet), `final` (the hub's `isFinal`),
/// `mismatch`, `tainted`, `indeterminate` (a tier-3 receipt that reached T* without becoming final, which it never
/// will), `voided` or `expired`, and the tier is the one the request asked for. The response hash is the receipt
/// digest, zero when nothing settled; the response URI is empty.
/// @dev The adapter holds no funds and no state and has no owner. The registry entry is a copy for discovery and
/// reputation, current only as of its `lastUpdate`: a contract that acts on an answer reads the hub itself, as
/// `TreasuryGuard` does. A verdict of 0 may be posted for any agent, so equivocation evidence or a dispute reaches every
/// entry that names the request. A first 100 credits the agent with the request, so an entry gets it only when the
/// request's requester is the agent's owner or its verified wallet. An entry that holds 100 then follows the hub whoever
/// holds the agent: no verdict that was 0 for a settled or ended request can become 100 again, so no other entry gains.
/// A filed entry names its validator for good, so a fault in this contract stays in the entries it answered; a
/// successor adapter can answer only new ones.
contract Erc8004CifValidator {
    /// @notice The domain tag of a request hash, after the hub's own `cif15/<name>` convention.
    bytes32 public constant D_ERC8004_REQUEST = keccak256("cif15/erc8004-request");

    InferenceHub public immutable hub;
    IErc8004ValidationRegistry public immutable registry;

    event Posted(bytes32 indexed requestHash, bytes32 indexed cifRequestId, uint8 response, string tag);

    error NotAContract(address account);
    error NotThisValidator(address validatorAddress);
    error UnknownRequest(bytes32 cifRequestId);
    error Undecided(bytes32 cifRequestId);
    error OutputSealed(bytes32 cifRequestId);
    error NotAgentsRequest(uint256 agentId, address requester);

    /// @dev Both are fixed for good, so an address without code would leave an adapter that answers nothing.
    constructor(InferenceHub hub_, IErc8004ValidationRegistry registry_) {
        if (address(hub_).code.length == 0) revert NotAContract(address(hub_));
        if (address(registry_).code.length == 0) revert NotAContract(address(registry_));
        hub = hub_;
        registry = registry_;
    }

    /// @notice The request hash of the claim that CIF request `cifRequestId` answered `outputHash`. Whoever files it
    /// picks the salt: a hash somebody else filed first cannot be filed again, and another salt gives a new one. The hash
    /// binds neither the agent nor the filer: the entry's agent is the one named at filing, and `post` checks it.
    function requestHashOf(bytes32 cifRequestId, bytes32 outputHash, bytes32 salt) public view returns (bytes32) {
        return keccak256(abi.encode(D_ERC8004_REQUEST, block.chainid, address(hub), cifRequestId, outputHash, salt));
    }

    /// @notice The hub's verdict on the claim now: the response, the tag and the receipt digest. It is the hub's word on
    /// the request and the answer only: unlike `post`, it does not check that any agent made the request. Reverts while
    /// there is none: for an unknown request, an open request before its deadline passes, and a sealed answer that is
    /// settled, untainted and not ended at tier 3, whose commitment the enclave defines and the chain cannot open.
    function verdictOf(bytes32 cifRequestId, bytes32 outputHash)
        external
        view
        returns (uint8 response, string memory tag, bytes32 receiptDigest)
    {
        return _verdict(hub.requestOf(cifRequestId), cifRequestId, outputHash);
    }

    /// @notice Post the hub's verdict on the claim filed under `requestHashOf(cifRequestId, outputHash, salt)`. Posts
    /// nothing and returns false when the registry already holds this verdict, so `lastUpdate` is the time it last
    /// changed.
    function post(bytes32 cifRequestId, bytes32 outputHash, bytes32 salt) external returns (bool) {
        bytes32 h = requestHashOf(cifRequestId, outputHash, salt);
        (address validator, uint256 agentId, uint8 was, bytes32 wasDigest, string memory wasTag,) =
            registry.getValidationStatus(h);
        if (validator != address(this)) revert NotThisValidator(validator);
        InferenceHub.Request memory q = hub.requestOf(cifRequestId);
        (uint8 response, string memory tag, bytes32 receiptDigest) = _verdict(q, cifRequestId, outputHash);
        if (response != 0 && was != 100) _requireAgentsRequest(agentId, q.requester);
        if (response == was && receiptDigest == wasDigest && keccak256(bytes(tag)) == keccak256(bytes(wasTag))) {
            return false;
        }
        registry.validationResponse(h, response, "", receiptDigest, tag);
        emit Posted(h, cifRequestId, response, tag);
        return true;
    }

    function _verdict(InferenceHub.Request memory q, bytes32 id, bytes32 outputHash)
        private
        view
        returns (uint8, string memory, bytes32)
    {
        InferenceHub.Status s = q.status;
        if (s == InferenceHub.Status.None) revert UnknownRequest(id);
        bytes1 tier = bytes1(0x30 + q.p.tier);
        if (s == InferenceHub.Status.Voided) return (0, _tag("voided", tier), 0);
        if (s != InferenceHub.Status.Settled) {
            // `settle` accepts a receipt until the deadline's last second, so an open request after it can never settle
            if (s == InferenceHub.Status.Open && block.timestamp <= q.p.deadline) revert Undecided(id);
            return (0, _tag("expired", tier), 0);
        }
        if (q.tainted) return (0, _tag("tainted", tier), q.receiptDigest);
        // A tier-3 receipt that is not final at its horizon T* never will be: from T* anyone may `close` it, and a
        // claim settled from T* first ends it the same way, INDETERMINATE. The verdict does not wait for that call, as
        // an open request after its deadline reads expired without `refund`.
        if (
            q.p.tier == CifTypes.TIER_T3 && block.timestamp >= ICifReceiptHorizon(address(hub.disputes())).tStarOf(id)
                && !hub.isFinal(id)
        ) {
            return (0, _tag("indeterminate", tier), q.receiptDigest);
        }
        if (!q.p.revealOutput) revert OutputSealed(id);
        if (keccak256(abi.encode(CifTypes.D_OUTPUT, id, outputHash)) != hub.resultOf(id).outputCommitment) {
            return (0, _tag("mismatch", tier), q.receiptDigest);
        }
        return (100, _tag(hub.isFinal(id) ? "final" : "settled", tier), q.receiptDigest);
    }

    /// @dev The requester proved it is the agent's: it owns the agent, or it is the agent wallet, which ERC-8004 sets to
    /// the owner's address at registration, sets a new one only on that address's own signature (EIP-712, or ERC-1271
    /// for a contract wallet), and clears on `unsetAgentWallet` or a transfer. ERC-721 approvals do not count: an owner
    /// can approve any address without its consent, and would then be credited with that address's requests.
    function _requireAgentsRequest(uint256 agentId, address requester) private view {
        IErc8004IdentityRegistry ids = IErc8004IdentityRegistry(registry.getIdentityRegistry());
        if (requester != ids.ownerOf(agentId) && requester != ids.getAgentWallet(agentId)) {
            revert NotAgentsRequest(agentId, requester);
        }
    }

    function _tag(string memory state, bytes1 tier) private pure returns (string memory) {
        return string(abi.encodePacked("cif-", state, "-t", tier));
    }
}
