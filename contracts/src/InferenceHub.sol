// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {IReceiver} from "cre/interfaces/IReceiver.sol";
import {IERC165} from "@openzeppelin/contracts@5.0.2/utils/introspection/IERC165.sol";
import {CifTypes} from "./CifTypes.sol";
import "./CifErrorCodes.sol";
import {IAnchorRegistry} from "./IAnchorRegistry.sol";
import {IInferenceConsumer, IFinalityListener} from "./IInferenceConsumer.sol";
import {ReportLib} from "./ReportLib.sol";
import {Merkle} from "./Merkle.sol";
import {AttesterBond} from "./AttesterBond.sol";
import {IReceiptDisputes} from "./IReceiptDisputes.sol";

interface IERC20Min {
    function balanceOf(address who) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

/// @title InferenceHub: escrow, settlement and delivery of certified, confidential inference (CIF v15).
/// @notice A consumer escrows payment for one inference against a named confidential model (`modelRoot`). The oracle
/// network appraises the executors' attestation evidence against the anchor set and signs a Receipt; the hub accepts it
/// only if every field the consumer committed to, every comparison target the anchor set holds and the quorum itself
/// check out, pays the attesters, refunds the unspent escrow, and hands the consumer a Result it can act on.
/// A request nobody answers is refundable after its deadline. There is no owner, no upgrade and no pause.
contract InferenceHub is IReceiver {
    // ---- parameters a consumer commits to ---------------------------------------------------------------------------
    struct RequestParams {
        bytes32 modelRoot; // the confidential weights being asked
        uint8 tier; // 1, 2 or 3 (CifTypes.TIER_*); 3 only when the hub names a dispute contract
        uint8 k; // agreement threshold; 1 for tiers 1 and 3
        uint8 maxAnchorLag; // how many anchor sets older than the head a receipt may be appraised under
        bytes32 runtimeClass; // 0 accepts any admitted class
        bytes32 queryCommitment; // commitment to the (possibly encrypted) query bytes
        bytes32 recipientsDigest; // digest of the enclave keys the query is encrypted to; 0 for a public query
        bytes32 paramsDigest; // sampling parameters; a receipt for other parameters is refused
        uint32 maxUnits; // billable-unit cap (tokens)
        uint128 unitPrice; // token base units per unit
        uint64 deadline; // last second a receipt is accepted
        uint64 finalityWindow; // seconds after settlement before the result is final; 0 = immediately
        bool revealOutput; // publish the answer on chain at settlement
        uint32 callbackGas; // gas allowance for the consumer callback; 0 = no callback
        address callback; // 0 = the requester
    }

    enum Status {
        None,
        Open,
        Settled,
        Expired,
        Voided
    }

    struct Request {
        RequestParams p;
        address requester;
        uint64 createdAt;
        Status status;
        uint64 settledAt;
        bool tainted;
        bool finalized;
        /// @dev r68: the oldest anchor sequence a receipt for this request can name, set when it is made: the head then
        /// less `p.maxAnchorLag`, or zero. The head never moves back, so no receipt under an older set can ever settle it.
        uint64 anchorFloor;
        /// @dev r68: the head when the request settled. A set accepted after that never governed it.
        uint64 settledHead;
        bytes32 receiptDigest;
    }

    /// @dev The payload of a receipt report (kind 2).
    struct ReceiptReport {
        uint8 kind;
        CifTypes.Receipt receipt;
        bytes output;
        CifTypes.Proofs proofs;
        bytes payees;
    }

    uint64 public constant MAX_HORIZON = 30 days;
    uint64 public constant MAX_FINALITY = 7 days;
    uint32 public constant MAX_CALLBACK_GAS = 2_000_000;
    uint256 public constant MAX_OUTPUT_BYTES = 8192;
    uint16 public constant MAX_FEE_BPS = 1000;

    IERC20Min public immutable token;
    IAnchorRegistry public immutable registry;
    address public immutable forwarder; // address(0): forwarder mode disabled
    address public immutable workflowOwner;
    bool public immutable directEnabled;
    address public immutable treasury;
    uint16 public immutable feeBps;
    /// @dev D8: of each equivocation slash, this share is burned and the rest goes to the beneficiary. Never zero, so a
    /// proven double signer always loses something, whatever address receives the rest.
    uint16 public immutable equivocationBurnBps;
    /// @dev Where proven double-signers' stake lives; address(0) leaves settlement as v15 and slashes nothing.
    AttesterBond public immutable bond;
    /// @dev Runs tier-3 disputes over a receipt's committed trace; address(0) disables tier 3 and leaves settlement as v16.
    IReceiptDisputes public immutable disputes;

    mapping(address => uint256) public nonces;
    mapping(address => uint256) public claimable;
    mapping(bytes32 => Request) private _requests;
    mapping(bytes32 => IInferenceConsumer.Result) private _results;
    uint256 private _lock = 1;

    event InferenceRequested(bytes32 indexed requestId, address indexed requester, uint64 createdAt, RequestParams p);
    event InferenceSettled(
        bytes32 indexed requestId,
        bytes32 receiptDigest,
        uint64 anchorSequence,
        uint32 attesterBitmap,
        uint32 units,
        uint256 charged,
        uint256 refunded,
        bytes output
    );
    event InferenceExpired(bytes32 indexed requestId, uint256 refunded);
    event InferenceFinal(bytes32 indexed requestId);
    event ReceiptDisproven(bytes32 indexed requestId);
    event ReceiptEquivocation(bytes32 indexed requestId, bytes32 digestA, bytes32 digestB, Status was);
    /// @dev r68: authentic conflicting receipts for a request, at least one of them under an anchor set the request could
    /// not have been settled under. The signers of both are slashed as for `ReceiptEquivocation`; the request is unchanged.
    event EquivocationNotBinding(bytes32 indexed requestId, bytes32 digestA, bytes32 digestB, Status was);
    event EquivocationSlashed(bytes32 indexed requestId, uint256 signers, uint256 total, address beneficiary);
    event Slashed(bytes32 indexed requestId, address indexed signer, uint256 amount, address beneficiary);
    event Withdrawn(address indexed who, address to, uint256 amount);
    event CallbackFailed(bytes32 indexed requestId);

    error NoEntrypoint();
    error NoWorkflowOwner();
    error BadFee();
    error Locked();
    error DirectDisabled();
    error NotForwarder(address caller);
    error WrongWorkflowOwner(address owner);
    error RegistryNotLive();
    error RegistryFrozen();
    error BadRequest(uint8 why);
    error TokenMisbehaved();
    error UnknownRequest(bytes32 requestId);
    error NotOpen(bytes32 requestId, Status status);
    error PastDeadline(uint64 deadline);
    error NotYetExpired(uint64 deadline);
    error BadReceipt(uint8 why);
    /// @dev r40: a direct-mode receipt named a member that did not sign it.
    error AttesterDidNotSign();
    error UnknownAnchor(uint64 sequence);
    error WrongDon(uint32 donId, uint32 configVersion);
    error TooFewSigners(uint256 have, uint256 need);
    error NotSettled(bytes32 requestId);
    error FinalityPending(uint64 readyAt);
    error AlreadyFinal();
    error NotConflicting();
    error InsufficientGas();
    error NothingToWithdraw();
    error DisputeLive(uint256 live);
    error NotDisputes(address caller);
    error BadBurn(uint16 bps);
    error NotFinalizable(bytes32 requestId);

    constructor(
        IERC20Min token_,
        IAnchorRegistry registry_,
        address forwarder_,
        address workflowOwner_,
        bool directEnabled_,
        address treasury_,
        uint16 feeBps_,
        AttesterBond bond_,
        IReceiptDisputes disputes_,
        uint16 equivocationBurnBps_
    ) {
        if (forwarder_ == address(0) && !directEnabled_) revert NoEntrypoint();
        if (forwarder_ != address(0) && workflowOwner_ == address(0)) revert NoWorkflowOwner();
        if (feeBps_ > MAX_FEE_BPS || (feeBps_ != 0 && treasury_ == address(0))) revert BadFee();
        if (equivocationBurnBps_ == 0 || equivocationBurnBps_ > 10_000) revert BadBurn(equivocationBurnBps_);
        token = token_;
        registry = registry_;
        forwarder = forwarder_;
        workflowOwner = workflowOwner_;
        directEnabled = directEnabled_;
        treasury = treasury_;
        feeBps = feeBps_;
        equivocationBurnBps = equivocationBurnBps_;
        bond = bond_;
        disputes = disputes_;
    }

    modifier nonReentrant() {
        if (_lock != 1) revert Locked();
        _lock = 2;
        _;
        _lock = 1;
    }

    // ---------------------------------------------------------------------------------------------------------------
    // request
    // ---------------------------------------------------------------------------------------------------------------

    /// @notice Escrow `unitPrice * maxUnits` and ask `modelRoot` a question. The caller must have approved the hub.
    function request(RequestParams calldata p) external nonReentrant returns (bytes32 id) {
        if (!registry.live()) revert RegistryNotLive();
        _checkParams(p);
        uint64 head = _headSequence();
        if (p.tier == CifTypes.TIER_T2) {
            uint256 n = _roster(_anchor(head).publishersDigest).length;
            if (p.k > n) revert BadRequest(CIF_REQ_K_OVER_ROSTER);
        } else if (p.tier == CifTypes.TIER_T3) {
            // a tier-3 answer is only as good as the chance to dispute it: the runtime must be the one the trace
            // specification models, and the finality window must leave time to open a challenge
            if (address(disputes) == address(0)) revert BadRequest(CIF_REQ_TIER);
            if (p.runtimeClass != disputes.runtimeClass()) revert BadRequest(CIF_REQ_RUNTIME_CLASS);
            if (p.finalityWindow < disputes.minChallengeWindow()) revert BadRequest(CIF_REQ_FINALITY_WINDOW);
        }
        uint256 escrow = uint256(p.unitPrice) * p.maxUnits;
        id = CifTypes.requestId(address(this), msg.sender, nonces[msg.sender]++);
        Request storage q = _requests[id];
        q.p = p;
        if (q.p.callback == address(0)) q.p.callback = msg.sender;
        q.requester = msg.sender;
        q.createdAt = uint64(block.timestamp);
        q.status = Status.Open;
        // r68: no receipt under an older set can ever settle this request, so none can void or taint it (HUB-E1)
        if (head > p.maxAnchorLag) q.anchorFloor = head - p.maxAnchorLag;
        uint256 before = token.balanceOf(address(this));
        _pull(msg.sender, escrow);
        if (token.balanceOf(address(this)) - before != escrow) revert TokenMisbehaved();
        emit InferenceRequested(id, msg.sender, uint64(block.timestamp), q.p);
    }

    function _checkParams(RequestParams calldata p) private view {
        if (p.tier != CifTypes.TIER_T1 && p.tier != CifTypes.TIER_T2 && p.tier != CifTypes.TIER_T3) revert BadRequest(CIF_REQ_TIER);
        if (p.k == 0 || (p.tier != CifTypes.TIER_T2 && p.k != 1)) revert BadRequest(CIF_REQ_K);
        if (p.modelRoot == 0 || p.queryCommitment == 0 || p.paramsDigest == 0) revert BadRequest(CIF_REQ_EMPTY_COMMITMENT);
        if (p.maxUnits == 0 || p.unitPrice == 0) revert BadRequest(CIF_REQ_PRICE);
        if (p.deadline <= block.timestamp || p.deadline > block.timestamp + MAX_HORIZON) revert BadRequest(CIF_REQ_DEADLINE);
        if (p.finalityWindow > MAX_FINALITY) revert BadRequest(CIF_REQ_FINALITY_WINDOW);
        if (p.callbackGas > MAX_CALLBACK_GAS) revert BadRequest(CIF_REQ_CALLBACK_GAS);
    }

    // ---------------------------------------------------------------------------------------------------------------
    // settle
    // ---------------------------------------------------------------------------------------------------------------

    /// @notice Forwarder mode: the KeystoneForwarder verified the quorum and calls this with the report.
    function onReport(bytes calldata metadata, bytes calldata report) external override nonReentrant {
        if (forwarder == address(0) || msg.sender != forwarder) revert NotForwarder(msg.sender);
        (bytes32 workflowId,, address owner) = ReportLib.forwarderMetadata(metadata);
        if (owner != workflowOwner) revert WrongWorkflowOwner(owner);
        ReceiptReport memory rr = abi.decode(report, (ReceiptReport));
        _settle(rr, workflowId, report, 0, true);
    }

    /// @notice Direct mode: anyone relays a signed report; the hub recovers the quorum against the roster of the anchor
    /// set the receipt names, under that set's DON configuration.
    function settle(ReportLib.Bundle calldata b) external nonReentrant {
        if (!directEnabled) revert DirectDisabled();
        ReceiptReport memory rr = abi.decode(ReportLib.payload(b.rawReport), (ReceiptReport));
        (bytes32 workflowId, uint32 bitmap,) = _authenticate(b, rr.receipt.anchorSequence);
        _settle(rr, workflowId, ReportLib.payload(b.rawReport), bitmap, false);
    }

    /// @dev Recover f+1 distinct roster signers of the anchor record at `sequence`; return the signed workflow id, the
    /// bitmap of roster indices that signed, and the roster itself.
    function _authenticate(ReportLib.Bundle calldata b, uint64 sequence)
        private
        view
        returns (bytes32 workflowId, uint32 bitmap, address[] memory roster)
    {
        CifTypes.AnchorRecord memory rec = _anchor(sequence);
        if (!rec.present) revert UnknownAnchor(sequence);
        ReportLib.Meta memory m = ReportLib.meta(b.rawReport);
        if (m.donId != rec.donId || m.configVersion != rec.configVersion) revert WrongDon(m.donId, m.configVersion);
        roster = _roster(rec.publishersDigest);
        uint256 count;
        (bitmap, count) = ReportLib.quorum(ReportLib.signedDigest(b.rawReport, b.context), b.sigs, roster);
        if (count < uint256(rec.f) + 1) revert TooFewSigners(count, uint256(rec.f) + 1);
        workflowId = m.workflowId;
    }

    /// @dev One call site for each registry read (r68): an external call site costs about a hundred bytes of code, and the
    /// hub must stay under EIP-170's 24,576-byte limit (`test_the_hub_and_the_dispute_contract_fit_the_eip170_limit`).
    function _anchor(uint64 sequence) private view returns (CifTypes.AnchorRecord memory) {
        return registry.recordAt(sequence);
    }

    function _roster(bytes32 publishersDigest) private view returns (address[] memory) {
        return registry.rosterOf(publishersDigest);
    }

    function _headSequence() private view returns (uint64) {
        return registry.headSequence();
    }

    /// @dev A tier-3 report carries its trace leaf and path after the receipt report's fields (the prefix decodes as a
    /// `ReceiptReport`); the dispute contract checks them before any money moves.
    function _settle(
        ReceiptReport memory rr,
        bytes32 workflowId,
        bytes calldata payload,
        uint32 signedBitmap,
        bool consentBySignature
    ) private {
        (Request storage q, uint256 attesters, uint64 head) = _verify(rr, workflowId, signedBitmap, consentBySignature);
        if (q.p.tier == CifTypes.TIER_T3) disputes.checkTrace(payload, consentBySignature);
        _finish(rr, q, attesters, head);
    }

    /// @dev Every check, in the order of the chain of Section 3 of SPEC.md; no state is written. Also returns the registry
    /// head the receipt was checked against, which settlement records (r68).
    function _verify(ReceiptReport memory rr, bytes32 workflowId, uint32 signedBitmap, bool consentBySignature)
        private
        view
        returns (Request storage q, uint256 attesters, uint64 head)
    {
        CifTypes.Receipt memory r = rr.receipt;
        if (rr.kind != CifTypes.KIND_RECEIPT) revert BadReceipt(CIF_REC_KIND);
        if (r.chainId != block.chainid || r.hub != address(this)) revert BadReceipt(CIF_REC_DEPLOYMENT);
        q = _requests[r.requestId];
        if (q.status == Status.None) revert UnknownRequest(r.requestId);
        if (q.status != Status.Open) revert NotOpen(r.requestId, q.status);
        if (block.timestamp > q.p.deadline) revert PastDeadline(q.p.deadline);
        if (registry.frozen()) revert RegistryFrozen();

        CifTypes.AnchorRecord memory rec = _anchor(r.anchorSequence);
        head = _checkAnchor(r, rec, q);
        _checkWorkflow(rr.proofs, rec, workflowId);
        _checkWeights(r, rr.proofs, rec, q);
        attesters = _checkTier(r, rec, q, consentBySignature);
        // r40: a direct-mode receipt may name only members that signed it, at every tier. Without this the tier-2
        // floor is defeated by a bitmap that claims attesters the signature set never includes.
        if (!consentBySignature && (r.attesterBitmap & ~signedBitmap) != 0) revert AttesterDidNotSign();
        _checkBinding(r, rr.output, q);
    }

    function _finish(ReceiptReport memory rr, Request storage q, uint256 attesters, uint64 head) private {
        CifTypes.Receipt memory r = rr.receipt;
        bytes32 rd = _record(q, r, head);
        (uint256 charged, uint256 refunded) = _distribute(q, r, attesters, rr.payees);
        emit InferenceSettled(r.requestId, rd, r.anchorSequence, r.attesterBitmap, r.units, charged, refunded, rr.output);
        _callback(q, _results[r.requestId], rr.output, r.requestId);
    }

    function _record(Request storage q, CifTypes.Receipt memory r, uint64 head) private returns (bytes32 rd) {
        q.status = Status.Settled;
        q.settledAt = uint64(block.timestamp);
        q.settledHead = head;
        rd = CifTypes.receiptDigest(r);
        q.receiptDigest = rd;
        IInferenceConsumer.Result storage res = _results[r.requestId];
        res.requestId = r.requestId;
        res.modelRoot = r.modelRoot;
        res.manifestDigest = r.manifestDigest;
        res.runtimeClass = r.runtimeClass;
        res.anchorSequence = r.anchorSequence;
        res.anchorDigest = r.anchorDigest;
        res.tier = r.tier;
        res.attesterBitmap = r.attesterBitmap;
        res.outputCommitment = r.outputCommitment;
        res.receiptDigest = rd;
        res.evidenceRoot = r.evidenceRoot;
        res.units = r.units;
        res.final_ = q.p.finalityWindow == 0;
    }

    function _checkAnchor(CifTypes.Receipt memory r, CifTypes.AnchorRecord memory rec, Request storage q)
        private
        view
        returns (uint64 headSeq)
    {
        if (!rec.present) revert UnknownAnchor(r.anchorSequence);
        if (rec.digest != r.anchorDigest) revert BadReceipt(CIF_REC_ANCHOR_DIGEST);
        headSeq = _headSequence();
        if (r.anchorSequence > headSeq || headSeq - r.anchorSequence > q.p.maxAnchorLag) revert BadReceipt(CIF_REC_ANCHOR_LAG);
        // the set that governed the execution must have been in force when it ran, and the receipt must be fresh
        if (r.executedAt < rec.validFrom || r.executedAt >= rec.validUntil) revert BadReceipt(CIF_REC_OUTSIDE_ANCHOR_WINDOW);
        if (r.executedAt > block.timestamp) revert BadReceipt(CIF_REC_IN_THE_FUTURE);
        if (block.timestamp - r.executedAt > rec.maxReceiptAge) revert BadReceipt(CIF_REC_TOO_OLD);
    }

    /// @dev The workflow that produced the receipt must be an appraisal workflow the governing anchor set lists.
    function _checkWorkflow(CifTypes.Proofs memory p, CifTypes.AnchorRecord memory rec, bytes32 workflowId) private view {
        CifTypes.VerifierLeaf memory w = p.workflow;
        if (
            w.role != CifTypes.ROLE_APPRAISAL_WORKFLOW || w.sha != workflowId || block.timestamp < w.validFrom
                || block.timestamp >= w.validUntil
        ) revert BadReceipt(CIF_REC_WORKFLOW_NOT_LISTED);
        if (!Merkle.verify(p.workflowPath, rec.verifiersRoot, CifTypes.verifierLeaf(w))) revert BadReceipt(CIF_REC_WORKFLOW_PROOF);
    }

    /// @dev Legs L2 and L3: the model and the runtime class are rows of the governing anchor set.
    function _checkWeights(
        CifTypes.Receipt memory r,
        CifTypes.Proofs memory p,
        CifTypes.AnchorRecord memory rec,
        Request storage q
    ) private view {
        if (r.modelRoot != q.p.modelRoot || p.model.modelRoot != r.modelRoot) revert BadReceipt(CIF_REC_MODEL_ROOT);
        if (p.model.manifestDigest != r.manifestDigest) revert BadReceipt(CIF_REC_MANIFEST_DIGEST);
        if (!Merkle.verify(p.modelPath, rec.modelsRoot, CifTypes.modelLeaf(p.model))) revert BadReceipt(CIF_REC_MODEL_PROOF);
        if (p.runtime.runtimeClass != r.runtimeClass) revert BadReceipt(CIF_REC_RUNTIME_CLASS);
        if (q.p.runtimeClass != bytes32(0) && q.p.runtimeClass != r.runtimeClass) revert BadReceipt(CIF_REC_RUNTIME_CLASS_NOT_ASKED);
        if (p.runtime.status != CifTypes.STATUS_ADMITTED) revert BadReceipt(CIF_REC_RUNTIME_CLASS_NOT_ADMITTED);
        if (!Merkle.verify(p.runtimePath, rec.runtimeClassesRoot, CifTypes.runtimeLeaf(p.runtime))) {
            revert BadReceipt(CIF_REC_RUNTIME_PROOF);
        }
    }

    /// @dev Leg L7: the tier and threshold the consumer committed to are the ones that ran; attesters are roster members.
    function _checkTier(
        CifTypes.Receipt memory r,
        CifTypes.AnchorRecord memory rec,
        Request storage q,
        bool consentBySignature
    ) private view returns (uint256 attesters) {
        if (r.tier != q.p.tier || r.k != q.p.k) revert BadReceipt(CIF_REC_TIER);
        uint256 n = _roster(rec.publishersDigest).length;
        // r40: `n < 32` is implied: the bitmap is uint32, so any shift of 32 or more is already zero.
        if ((r.attesterBitmap >> n) != 0) revert BadReceipt(CIF_REC_ATTESTER_OUTSIDE_ROSTER);
        attesters = ReportLib.popcount(r.attesterBitmap);
        if (r.tier == CifTypes.TIER_T1) {
            if (attesters != 1) revert BadReceipt(CIF_REC_T1_ONE_ATTESTER);
        } else if (r.tier == CifTypes.TIER_T3) {
            // the attester is the executor whose trace a challenge disputes and whose bond it slashes
            if (attesters != 1) revert BadReceipt(CIF_REC_T3_ONE_ATTESTER);
        } else {
            // r40: direct mode requires t = floor((n + f) / 2) + 1, the uniqueness bound: two t-sets over n
            // members share at least 2t - n >= f + 1, so a common signer is provably faulty. At n = 3f + 1
            // this is 2f + 1, and the registry refuses n <= 3f, so t never exceeds the roster.
            // Forwarder mode keeps f + 1: the hub sees no signers there and the forwarder enforces its own quorum.
            uint256 floor = consentBySignature ? uint256(rec.f) + 1 : (n + uint256(rec.f)) / 2 + 1;
            uint256 need = r.k > floor ? r.k : floor;
            if (attesters < need) revert BadReceipt(CIF_REC_TOO_FEW_ATTESTERS);
        }
    }

    function _checkBinding(CifTypes.Receipt memory r, bytes memory output, Request storage q) private view {
        if (r.queryCommitment != q.p.queryCommitment) revert BadReceipt(CIF_REC_QUERY_COMMITMENT);
        if (r.recipientsDigest != q.p.recipientsDigest) revert BadReceipt(CIF_REC_RECIPIENTS);
        if (r.paramsDigest != q.p.paramsDigest) revert BadReceipt(CIF_REC_PARAMETERS);
        if (r.units > q.p.maxUnits) revert BadReceipt(CIF_REC_UNITS_OVER_CAP);
        if (q.p.revealOutput) {
            if (output.length > MAX_OUTPUT_BYTES) revert BadReceipt(CIF_REC_OUTPUT_TOO_LONG);
            if (CifTypes.outputCommitment(r.requestId, output) != r.outputCommitment) revert BadReceipt(CIF_REC_OUTPUT_COMMITMENT);
        } else if (output.length != 0) {
            revert BadReceipt(CIF_REC_UNREQUESTED_OUTPUT);
        }
    }

    /// @dev charge = unitPrice * units; fee to the treasury; the rest split equally across attesters in ascending roster
    /// index, remainder to the first; unspent escrow to the requester. charge + refund == escrow, always. For tier 3 the
    /// charge is credited to the dispute contract instead (v20 D3): it is paid out only when the receipt succeeds, and
    /// returned whole to the requester on a fault or an INDETERMINATE close. A non-zero payeesDigest binds the blob by
    /// keccak256 (v24); a blob with a zero digest is refused, and a zero payout still checks the binding.
    function _distribute(Request storage q, CifTypes.Receipt memory r, uint256 attesters, bytes memory payeesBlob)
        private
        returns (uint256 charged, uint256 refunded)
    {
        uint256 escrow = uint256(q.p.unitPrice) * q.p.maxUnits;
        charged = uint256(q.p.unitPrice) * r.units;
        refunded = escrow - charged;
        uint256 fee = (charged * feeBps) / 10_000;
        uint256 payout = charged - fee;
        if (q.p.tier == CifTypes.TIER_T3) {
            if (r.payeesDigest != bytes32(0) || payeesBlob.length != 0) revert BadReceipt(CIF_REC_T3_NO_PAYEES);
            if (charged != 0) _push(address(disputes), charged);
            disputes.creditFee(r.requestId, charged, fee, payout);
        } else {
            if (fee != 0) claimable[treasury] += fee;
            if (r.payeesDigest != bytes32(0)) {
                if (keccak256(payeesBlob) != r.payeesDigest) revert BadReceipt(CIF_REC_PAYEES_DIGEST);
                _splitPacked(payout, payeesBlob);
            } else if (payeesBlob.length != 0) {
                revert BadReceipt(CIF_REC_PAYEES_SHAPE);
            } else if (payout != 0) {
                address[] memory roster = _roster(_anchor(r.anchorSequence).publishersDigest);
                uint256 share = payout / attesters;
                uint256 remainder = payout - share * attesters;
                bool first = true;
                for (uint256 i = 0; i < roster.length; ++i) {
                    if ((r.attesterBitmap >> i) & 1 == 0) continue;
                    claimable[roster[i]] += share + (first ? remainder : 0);
                    first = false;
                }
            }
        }
        if (refunded != 0) claimable[q.requester] += refunded;
    }

    /// @dev Packed payee split: blob.length == 22*n, 1..16 records of address(20) || bps(2); bps sum exactly 10,000.
    function _splitPacked(uint256 payout, bytes memory blob) private {
        uint256 n = blob.length / 22;
        if (n == 0 || n > 16 || blob.length != n * 22) revert BadReceipt(CIF_REC_PAYEES_SHAPE);
        address firstAddr;
        uint256 firstPay = payout;
        uint256 sum;
        for (uint256 i; i < n; ++i) {
            address who;
            uint256 bps;
            assembly {
                let off := add(add(blob, 0x20), mul(i, 22))
                who := shr(96, mload(off))
                bps := shr(240, mload(add(off, 20)))
            }
            if (who == address(0) || bps == 0) revert BadReceipt(CIF_REC_PAYEES_ADDRESS);
            sum += bps;
            // checked per record: an over-sum must revert with this code, never by an underflow in the subtraction below
            if (sum > 10_000) revert BadReceipt(CIF_REC_PAYEES_SUM);
            if (i == 0) {
                firstAddr = who;
            } else {
                uint256 amt = (payout * bps) / 10_000;
                firstPay -= amt;
                if (amt != 0) claimable[who] += amt;
            }
        }
        if (sum != 10_000) revert BadReceipt(CIF_REC_PAYEES_SUM);
        if (firstPay != 0) claimable[firstAddr] += firstPay;
    }

    function _callback(Request storage q, IInferenceConsumer.Result storage res, bytes memory output, bytes32 id) private {
        if (q.p.callbackGas == 0) return;
        // a relayer must not be able to starve the consumer by under-gassing the transaction
        if (gasleft() < (uint256(q.p.callbackGas) * 64) / 63 + 60_000) revert InsufficientGas();
        bytes memory data = abi.encodeCall(IInferenceConsumer.onCertifiedInference, (res, output));
        address cb = q.p.callback;
        uint256 g = q.p.callbackGas;
        bool ok;
        assembly {
            ok := call(g, cb, 0, add(data, 0x20), mload(data), 0, 0)
        }
        if (!ok) emit CallbackFailed(id);
    }

    // ---------------------------------------------------------------------------------------------------------------
    // expiry, finality, evidence
    // ---------------------------------------------------------------------------------------------------------------

    /// @notice A request nobody answered by its deadline returns its whole escrow.
    function refund(bytes32 id) external nonReentrant {
        Request storage q = _requests[id];
        if (q.status == Status.None) revert UnknownRequest(id);
        if (q.status != Status.Open) revert NotOpen(id, q.status);
        if (block.timestamp <= q.p.deadline) revert NotYetExpired(q.p.deadline);
        q.status = Status.Expired;
        uint256 escrow = uint256(q.p.unitPrice) * q.p.maxUnits;
        claimable[q.requester] += escrow;
        emit InferenceExpired(id, escrow);
    }

    /// @notice Mark a settled request final once its window has closed with no equivocation evidence, and tell the
    /// consumer (best effort).
    function finalize(bytes32 id) external nonReentrant {
        Request storage q = _requests[id];
        if (q.status != Status.Settled || q.tainted) revert NotSettled(id);
        if (q.finalized) revert AlreadyFinal();
        uint64 readyAt = q.settledAt + q.p.finalityWindow;
        if (block.timestamp < readyAt) revert FinalityPending(readyAt);
        if (q.p.tier == CifTypes.TIER_T3) {
            // v20 D4: a challenge may open until readyAt and a game can outlast the window; finality waits for every one
            // and for a receipt that is neither unsafe nor already closed as INVALID or INDETERMINATE
            if (!disputes.canFinalize(id)) {
                uint256 live = disputes.liveChallenges(id);
                if (live != 0) revert DisputeLive(live);
                revert NotFinalizable(id);
            }
            disputes.onFinal(id);
        }
        q.finalized = true;
        _results[id].final_ = true;
        emit InferenceFinal(id);
        if (q.p.callbackGas != 0) {
            if (gasleft() < (uint256(q.p.callbackGas) * 64) / 63 + 60_000) revert InsufficientGas();
            bytes memory data = abi.encodeCall(IFinalityListener.onInferenceFinal, (id));
            address cb = q.p.callback;
            uint256 g = q.p.callbackGas;
            bool ok;
            assembly {
                ok := call(g, cb, 0, add(data, 0x20), mload(data), 0, 0)
            }
            if (!ok) emit CallbackFailed(id);
        }
    }

    /// @notice Evidence that the oracle quorum signed two different receipts for one request. Both reports must carry
    /// f+1 signatures of the roster of the anchor set they name, and every address that signed both is slashed. The request
    /// itself changes only when both receipts name anchor sets it could have been settled under (r68): an open request is
    /// then voided and refunded, and a settled one tainted so that it can never become final, except a tier-3 one when no
    /// key signed both reports (v21 D15a).
    function reportEquivocation(ReportLib.Bundle calldata a, ReportLib.Bundle calldata b) external nonReentrant {
        ReceiptReport memory ra = abi.decode(ReportLib.payload(a.rawReport), (ReceiptReport));
        ReceiptReport memory rb = abi.decode(ReportLib.payload(b.rawReport), (ReceiptReport));
        if (ra.kind != CifTypes.KIND_RECEIPT || rb.kind != CifTypes.KIND_RECEIPT) revert NotConflicting();
        if (ra.receipt.requestId != rb.receipt.requestId) revert NotConflicting();
        bytes32 da = CifTypes.receiptDigest(ra.receipt);
        bytes32 db = CifTypes.receiptDigest(rb.receipt);
        if (da == db) revert NotConflicting();
        if (ra.receipt.chainId != block.chainid || ra.receipt.hub != address(this)) revert BadReceipt(CIF_REC_DEPLOYMENT);
        if (rb.receipt.chainId != block.chainid || rb.receipt.hub != address(this)) revert BadReceipt(CIF_REC_DEPLOYMENT);
        (, uint32 bitsA, address[] memory rosterA) = _authenticate(a, ra.receipt.anchorSequence);
        (, uint32 bitsB, address[] memory rosterB) = _authenticate(b, rb.receipt.anchorSequence);
        Request storage q = _requests[ra.receipt.requestId];
        Status was = q.status;
        if (was == Status.None) revert UnknownRequest(ra.receipt.requestId);
        // r68: a receipt under a set the request could not have been settled under says nothing about the answer it got
        // or can get. A retired roster, or one accepted after the request settled, could otherwise void or taint any request
        // at no risk to its own stake. Such evidence still slashes every address that signed both receipts.
        bool binding = _couldGovern(q, was, ra.receipt.anchorSequence) && _couldGovern(q, was, rb.receipt.anchorSequence);
        if (was == Status.Open) {
            if (binding) {
                q.status = Status.Voided;
                claimable[q.requester] += uint256(q.p.unitPrice) * q.p.maxUnits;
            }
        } else if (was != Status.Settled && was != Status.Voided) {
            revert NotOpen(ra.receipt.requestId, was);
        }
        // Evidence stays admissible after the request has been consumed. A first report whose two quorums are disjoint
        // proves no individual fault and would otherwise foreclose every later report that names the same key twice.
        if (binding) emit ReceiptEquivocation(ra.receipt.requestId, da, db, was);
        else emit EquivocationNotBinding(ra.receipt.requestId, da, db, was);
        // an open request was refunded in full, so the finder is paid; a settled one charged the requester for an answer
        // that is now untrustworthy, so the requester is paid. A voided request was refunded on its first report, so its
        // requester is already whole: a later decisive pair pays the finder (r51; a voided request was paying the
        // requester the unburned share a second time). The beneficiary does not depend on whether the evidence binds the
        // request (r68): the bond records one offence per request and key, so a signer that filed non-binding evidence
        // against itself first could otherwise take the requester's share of a later binding report.
        // v21 D15a (V20-O7): two disjoint quorums prove no individual fault, and a tier-3 receipt's own game can decide
        // which answer is right, so such evidence does not taint a settled tier-3 request
        if (
            _slashIntersection(
                ra.receipt.requestId, bitsA, rosterA, bitsB, rosterB, was == Status.Settled ? q.requester : msg.sender
            ) || q.p.tier != CifTypes.TIER_T3
        ) {
            if (binding && was == Status.Settled) {
                q.tainted = true;
                q.finalized = false; // no record may say finalized while final_ is false
                _results[ra.receipt.requestId].final_ = false;
            }
        }
    }

    /// @dev r68: could a receipt under anchor set `sequence` have settled this request? Not if the set is older than
    /// `anchorFloor`: such a receipt fails the lag check at every moment the request is open. Not, once the request has
    /// settled, if the set was accepted after it settled. An open request has no upper bound, because any set accepted
    /// since it was made could still settle it or once could have (the head at the deadline is not recorded, so a set
    /// accepted after an unanswered deadline also binds; voiding then credits exactly what `refund` would). For a voided
    /// request the answer only selects the event.
    function _couldGovern(Request storage q, Status was, uint64 sequence) private view returns (bool) {
        if (sequence < q.anchorFloor) return false;
        return was != Status.Settled || sequence <= q.settledHead;
    }

    /// @dev A signer of BOTH conflicting receipts proved it signed two different digests for one request; that is the only
    /// fault this hub can prove against a named key, so it is the only thing it slashes, for the whole slashable bond.
    /// A signer of one side only may be honest (the other side's quorum may be the faulty one) and keeps its stake.
    function _slashIntersection(
        bytes32 id,
        uint32 bitsA,
        address[] memory rosterA,
        uint32 bitsB,
        address[] memory rosterB,
        address beneficiary
    ) private returns (bool common) {
        // v21 D15a: tier 3 never runs without a bond (`ReceiptDispute`'s constructor refuses a hub without one, "no bond",
        // S4cRecovery), and tiers 1 and 2 taint on any evidence, so `common` is not needed when there is no bond
        if (address(bond) == address(0)) return false;
        uint256 total;
        uint256 signers;
        for (uint256 i = 0; i < rosterA.length; ++i) {
            if ((bitsA >> i) & 1 == 0) continue;
            address who = rosterA[i];
            bool both;
            for (uint256 j = 0; j < rosterB.length; ++j) {
                if ((bitsB >> j) & 1 == 0) continue;
                if (rosterB[j] == who) {
                    both = true;
                    break;
                }
            }
            if (!both) continue;
            common = true;
            // v20 D8: the proven fault costs the signer part of its own stake whatever address receives the rest; the
            // `beneficiary == who` exception is gone, so a self-report through a second address no longer recovers all
            // V20-O4: one bond answers one proved offence once; a repeat report on the same fault takes nothing
            uint256 free = bond.claimOffence(id, who);
            // PQ-0273 F6: the payee's share rounds down and the burn takes the rest, so something burns whenever anything
            // is taken and a report through a second address never recovers more than the unburned fraction
            uint256 pay = (free * (10_000 - equivocationBurnBps)) / 10_000;
            uint256 taken; // the burn is `free - pay` (not a local: D15a's `common` needs the stack slot)
            if (free != pay) taken += bond.slash(who, free - pay, CifTypes.BURN_ADDRESS);
            if (pay != 0) taken += bond.slash(who, pay, beneficiary);
            if (taken == 0) continue;
            total += taken;
            ++signers;
            emit Slashed(id, who, taken, beneficiary);
        }
        emit EquivocationSlashed(id, signers, total, beneficiary);
    }

    /// @notice The dispute contract proved that a tier-3 receipt's trace is wrong, or its attester failed to defend it.
    /// The request is tainted exactly as by equivocation evidence: its result can never become final. Idempotent, so a
    /// request already tainted by other evidence cannot block the dispute contract's settlement.
    function taint(bytes32 id) external nonReentrant {
        if (msg.sender != address(disputes)) revert NotDisputes(msg.sender);
        Request storage q = _requests[id];
        if (q.status != Status.Settled) revert NotSettled(id);
        // `finalized` and `final_` are already false: a tier-3 window is never zero, and finalize waits for live challenges
        q.tainted = true;
        emit ReceiptDisproven(id);
    }

    // ---------------------------------------------------------------------------------------------------------------
    // money out
    // ---------------------------------------------------------------------------------------------------------------

    /// @notice Pull whatever the hub owes the caller.
    function withdraw(address to) external nonReentrant returns (uint256 amount) {
        amount = claimable[msg.sender];
        if (amount == 0) revert NothingToWithdraw();
        claimable[msg.sender] = 0;
        _push(to, amount);
        emit Withdrawn(msg.sender, to, amount);
    }

    function _pull(address from, uint256 amount) private {
        (bool ok, bytes memory ret) =
            address(token).call(abi.encodeCall(IERC20Min.transferFrom, (from, address(this), amount)));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert TokenMisbehaved();
    }

    function _push(address to, uint256 amount) private {
        (bool ok, bytes memory ret) = address(token).call(abi.encodeCall(IERC20Min.transfer, (to, amount)));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert TokenMisbehaved();
    }

    // ---------------------------------------------------------------------------------------------------------------
    // views
    // ---------------------------------------------------------------------------------------------------------------

    function requestOf(bytes32 id) external view returns (Request memory) {
        return _requests[id];
    }

    /// @notice The request's equivocation taint alone: one storage read, where `requestOf` copies the whole request
    /// (PQ-0273: `ReceiptDispute.close` reads it on the VALID path).
    function taintedOf(bytes32 id) external view returns (bool) {
        return _requests[id].tainted;
    }

    function resultOf(bytes32 id) external view returns (IInferenceConsumer.Result memory) {
        return _results[id];
    }

    /// @notice Settled, not tainted, the finality window has elapsed and, for tier 3, the dispute contract lets it be
    /// final: no claim is live, the receipt is not unsafe and it has not been closed INVALID or INDETERMINATE (v20 D4/D6).
    function isFinal(bytes32 id) external view returns (bool) {
        Request storage q = _requests[id];
        return q.status == Status.Settled && !q.tainted && block.timestamp >= q.settledAt + q.p.finalityWindow
            && (q.p.tier != CifTypes.TIER_T3 || disputes.canFinalize(id));
    }

    function supportsInterface(bytes4 interfaceId) external pure override returns (bool) {
        return interfaceId == type(IReceiver).interfaceId || interfaceId == type(IERC165).interfaceId;
    }
}
