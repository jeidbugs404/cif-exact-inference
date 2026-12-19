// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {CifTypes} from "../CifTypes.sol";
import {InferenceHub, IERC20Min} from "../InferenceHub.sol";
import {IInferenceConsumer} from "../IInferenceConsumer.sol";

interface IERC20Approve {
    function approve(address spender, uint256 amount) external returns (bool);
}

/// @title TreasuryGuard: a DAO treasury that releases funds only when a named confidential model, run under an
/// attested quorum, answered APPROVE to the proposal, and the hub's finality window has closed.
/// @notice Reference consumer for the CIF v15 InferenceHub. It is deliberately small: the five checks every consumer
/// should make are each one line (see `onCertifiedInference`).
///  1. the caller is the hub this guard asked;
///  2. the request id is one this guard issued;
///  3. the weights are the model the DAO named (`MODEL_ROOT`);
///  4. the tier is the strength the DAO decided it needs (2: k attested executors agree);
///  5. the answer is bound to the request (the output commitment is re-derived, not trusted).
/// Release additionally waits for `hub.isFinal`, so a quorum that equivocates inside the window taints the result.
contract TreasuryGuard is IInferenceConsumer {
    struct Proposal {
        address to;
        uint256 amount;
        bytes32 requestId;
        bool decided;
        bool approved;
        bool executed;
    }

    InferenceHub public immutable hub;
    IERC20Min public immutable asset; // the treasury asset (also the hub's fee token in this reference)
    address public immutable dao; // the governor that may propose
    bytes32 public immutable MODEL_ROOT;
    bytes32 public immutable PARAMS_DIGEST; // the sampling parameters the DAO pinned (e.g. temperature 0)
    uint8 public immutable K;
    uint64 public immutable FINALITY_WINDOW;

    uint256 public proposalCount;
    mapping(uint256 => Proposal) public proposals;
    mapping(bytes32 => uint256) private _proposalOfRequest; // proposalId + 1

    bytes32 private constant APPROVE = keccak256("APPROVE");

    event Proposed(uint256 indexed proposalId, bytes32 indexed requestId, address to, uint256 amount);
    event Decided(uint256 indexed proposalId, bool approved);
    event Executed(uint256 indexed proposalId);

    error NotDao();
    error NotHub(address caller);
    error UnknownRequest(bytes32 requestId);
    error AlreadyDecided();
    error WrongModel(bytes32 got);
    error TierTooLow(uint8 got);
    error OutputNotBound();
    error NotApproved();
    error NotFinal();
    error AlreadyExecuted();

    constructor(
        InferenceHub hub_,
        IERC20Min asset_,
        address dao_,
        bytes32 modelRoot_,
        bytes32 paramsDigest_,
        uint8 k_,
        uint64 finalityWindow_
    ) {
        hub = hub_;
        asset = asset_;
        dao = dao_;
        MODEL_ROOT = modelRoot_;
        PARAMS_DIGEST = paramsDigest_;
        K = k_;
        FINALITY_WINDOW = finalityWindow_;
        require(IERC20Approve(address(asset_)).approve(address(hub_), type(uint256).max), "approve");
    }

    /// @notice Ask the model whether a payment is compliant. `queryCommitment` commits to the (encrypted) question and
    /// `recipientsDigest` to the enclave keys it was encrypted to; the guard pays the hub's escrow from its own balance.
    function propose(address to, uint256 amount, bytes32 queryCommitment, bytes32 recipientsDigest, uint32 maxUnits, uint128 unitPrice)
        external
        returns (uint256 id)
    {
        if (msg.sender != dao) revert NotDao();
        InferenceHub.RequestParams memory p = InferenceHub.RequestParams({
            modelRoot: MODEL_ROOT,
            tier: CifTypes.TIER_T2,
            k: K,
            maxAnchorLag: 0,
            runtimeClass: bytes32(0),
            queryCommitment: queryCommitment,
            recipientsDigest: recipientsDigest,
            paramsDigest: PARAMS_DIGEST,
            maxUnits: maxUnits,
            unitPrice: unitPrice,
            deadline: uint64(block.timestamp + 1 days),
            finalityWindow: FINALITY_WINDOW,
            revealOutput: true,
            callbackGas: 200_000,
            callback: address(this)
        });
        bytes32 rid = hub.request(p);
        id = ++proposalCount;
        proposals[id] = Proposal({to: to, amount: amount, requestId: rid, decided: false, approved: false, executed: false});
        _proposalOfRequest[rid] = id;
        emit Proposed(id, rid, to, amount);
    }

    /// @inheritdoc IInferenceConsumer
    function onCertifiedInference(Result calldata res, bytes calldata output) external override {
        if (msg.sender != address(hub)) revert NotHub(msg.sender); // 1
        uint256 pid = _proposalOfRequest[res.requestId];
        if (pid == 0) revert UnknownRequest(res.requestId); // 2
        Proposal storage pr = proposals[pid];
        if (pr.decided) revert AlreadyDecided();
        if (res.modelRoot != MODEL_ROOT) revert WrongModel(res.modelRoot); // 3
        if (res.tier < CifTypes.TIER_T2) revert TierTooLow(res.tier); // 4
        if (CifTypes.outputCommitment(res.requestId, output) != res.outputCommitment) revert OutputNotBound(); // 5
        pr.decided = true;
        pr.approved = keccak256(output) == APPROVE;
        emit Decided(pid, pr.approved);
    }

    /// @notice Pay out an approved proposal once the hub reports the result final.
    function execute(uint256 pid) external {
        Proposal storage pr = proposals[pid];
        if (pr.executed) revert AlreadyExecuted();
        if (!pr.decided || !pr.approved) revert NotApproved();
        if (!hub.isFinal(pr.requestId)) revert NotFinal();
        pr.executed = true;
        require(asset.transfer(pr.to, pr.amount), "transfer");
        emit Executed(pid);
    }
}
