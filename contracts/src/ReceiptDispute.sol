// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {CifTypes} from "./CifTypes.sol";
import {Merkle} from "./Merkle.sol";
import {ITraceSpec} from "./ITraceSpec.sol";
import {IReceiptDisputes} from "./IReceiptDisputes.sol";
import {IAnchorRegistry} from "./IAnchorRegistry.sol";
import {InferenceHub} from "./InferenceHub.sol";
import {AttesterBond} from "./AttesterBond.sol";
import {DisputeBisection, IDisputeToken} from "./DisputeBisection.sol";
import {WatcherRegistry} from "./WatcherRegistry.sol";

/// @title ReceiptDispute: tier T3, the bisection game bound to the receipts the hub settled (CIF v17, reference).
/// @notice A tier-3 receipt commits, in one leaf of its `evidenceRoot`, to the trace of its execution: a Merkle root over
/// the states, the number of steps, the trace specification and the hash of the final state. Within the request's finality
/// window anyone may challenge it with a trace of their own. Every term of the dispute comes from the receipt and the
/// request, never from the challenger: the defending root and the step count from the trace leaf, state 0 from the trace
/// specification applied to what the requester committed to, the disputed output from the final-state hash, the bond
/// from the request's escrow, and the claim id from the request, the challenger's root and the challenger.
///
/// This contract plays both sides of an unmodified `DisputeBisection`: it is the challenger of every claim, and a
/// `DefenderSeat` it deploys is the respondent. Moves for either side are open to anyone, because each side's root is
/// fixed when the claim opens and every state is proven against it: a stranger can only make a move the root allows.
/// So anyone who holds the receipt's trace can defend it (the attester, a co-signer, the requester, a watcher).
///
/// Settlement (v20 D1-D3): a tier-3 receipt settles only if its attester signed it and has `L = I + R + K` of free stake,
/// which `AttesterBond` reserves for this receipt alone: `I` (`indemnityBps` of the escrow) for the requester, `R` (the
/// request's challenge bond, `bondFor`) as the requester's recovery bonus, and `K` (`penaltyBps` of the escrow, at
/// least `minPenalty`) to burn; the reservation must also leave the bond contract's `liveFreeFloor` free (v20.1 D12).
/// The charge is held here and paid out (fee and payout, as the hub would have split it) only when the receipt becomes
/// VALID.
///
/// Money of a claim: the challenger pays twice the bond, its own and the defender's (fronted, so defending costs gas
/// only). The claim id binds the challenger, so a copier opens its own, separately funded claim.
/// * The receipt stands (the defender won): the challenger gets the front back; of its own bond, the share `defendBps`
///   goes to the attester the receipt names, whatever addresses the challenger uses, and the rest is burned. The share
///   goes to the attester, not to whoever made the defending moves, because moves are open to anyone.
/// * The challenger won (a bad step, a missed defense, or a receipt nobody could answer): the first such claim makes the
///   receipt INVALID (v20 D4). The hub taints the request, the reservation is discharged once into this contract, which
///   credits `I + R` to the requester the hub recorded and `K` to the burn address (v20.1 D9), and the whole held charge
///   goes back to the requester (v20 D5′, S4-ECONOMICS-ADDENDUM-4). Every winning challenger gets both bonds back and
///   nothing more; a later winning claim moves no stake.
/// * No winner (a converged game nobody decided in time, or a verifier that could not decide): both bonds back; a receipt
///   still LIVE becomes unsafe and is never final (v20 D4).
/// * Horizon (v20 D6): T*, frozen at settlement, lies `settleGrace` after the last second any game of the receipt can be
///   decided (`game.maxDuration`, which counts both sides' overtime since v21 D16). From T* anyone may `close` it; it is
///   a call, not an automatic transaction. If the receipt is LIVE with an unsafe game, an unsettled claim or a request the
///   hub tainted on equivocation evidence, it becomes INDETERMINATE: the reservation is released, the charge goes back
///   to the requester, and nothing is burned. If it is LIVE, safe and untainted with no claim, it is finalised. `close`
///   refuses a receipt in any other status. A `settle` from T* first ends a still-LIVE receipt the same way, so the
///   order of `settle` and `close` changes nothing (PQ-0273 F5). A claim settled after that pays only its own bonds and
///   changes no receipt state.
/// * Timeouts (v21 D16, PQ-0294): a game the challenger wins on time pays exactly as one decided by the verifier; the
///   settled cause says which. A timeout cannot tell a censored defender from an absent one, so the attester's stake is
///   protected only as far as its moves fit the game's windows and its overtime.
/// * Equivocation (PQ-0273 F2): evidence that the quorum signed two receipts taints the request, but while the
///   receipt is LIVE a claim may still open in the window, and a winning one discharges `L` as above.
/// Every payout is credited here and withdrawn by its owner.
///
/// The token is the hub's, assumed to be a plain ERC-20 as there; every pull and payout is still checked by return value
/// and balance, and a recipient whose payout fails blocks nobody else's.
///
/// Stake: tier 3 runs only on a hub with a bond contract (V20-O3), and places no hold and no lock on it (both retired by
/// v20 D1). The reservation is the receipt's whole claim on its attester's stake; a generic slash (the hub's
/// equivocation path) takes only free stake, never a reservation or money already asked to be withdrawn.
///
/// What it does not do, stated: no execution engine produces a trace; the specification must be exact (`ITraceSpec`);
/// a receipt puts exactly `L` of its attester's stake at risk, and stake above it may be unbonded while the receipt is
/// live; an honest defender must be online to decide a converged game within the game's decision window and remaining
/// overtime (v21 D16), or the receipt becomes unsafe; only the requester is paid for a proven fault, so a receipt whose
/// requester does not check is protected only by `K`'s deterrence, and no independent challenger is paid a bounty (D5′).
contract ReceiptDispute is IReceiptDisputes {
    struct Challenge {
        bytes32 requestId;
        bytes32 outputCommitment; // the receipt's; the defender's final state must open to it
        bytes32 rootDefender; // the receipt's trace root
        address challenger;
        address attester; // the receipt's single attester: the executor whose trace this is
        uint256 bond; // per side; the challenger paid twice this
        bytes32 rootChallenger; // v21 D14: the root a drawn seat committed to; compared in the seat payout
        uint8 stage; // 1 = live, 2 = settled
        bool won; // v21 D14: settled with the adapter the game's winner; a drawn seat's bounty is claimed against it
        uint32 h; // v22 M2: the prefix claim's terminal index (0 < h < the receipt's steps); 0 for an output claim
    }

    /// @notice A tier-3 receipt report: the fields of `InferenceHub.ReceiptReport`, then the trace commitment. The hub
    /// decodes the prefix as a receipt report; this contract decodes the whole.
    struct TraceReport {
        uint8 kind;
        CifTypes.Receipt receipt;
        bytes output;
        CifTypes.Proofs proofs;
        bytes payees;
        CifTypes.TraceLeaf trace;
        bytes32[] tracePath;
        // v20 D2: forwarder mode appends the named attester's own signature over the receipt digest as the payload's
        // last 65 bytes (r || s || v-27), after this encoding, so the struct keeps its released shape.
    }

    /// @notice The economics a deployment fixes at construction (v20 D2/D6), bundled so the constructor's parameter
    /// list stays short enough for the legacy code generator.
    struct Economics {
        uint16 indemnityBps; // I = escrow * indemnityBps / 10_000, paid to the requester on a fault
        uint16 penaltyBps; // K = max(minPenalty, escrow * penaltyBps / 10_000), burned on every fault
        uint256 minPenalty; // > 0: every fault burns at least this much
        uint64 settleGrace; // S: the challenger's own time to settle a won game past the window
    }

    /// @notice v21 D14 (V20-O8 R3): the assigned-watcher parameters a deployment fixes at construction. `registry !=
    /// address(0)` turns D14 on; a zero struct reproduces today's behaviour (no seats, no extra reservations).
    struct Watchers {
        address registry; // WatcherRegistry; zero turns D14 off
        uint8 k; // seats per tier-3 receipt
        uint256 w; // the bounty W per seat
        uint64 drawDelay; // δ >= 2: blocks after settleBlock; block settleBlock + δ's prevRandao is the beacon
        uint64 blockSeconds; // a deployment's upper bound on block time, for the draw window's conversion to seconds
        uint64 commitWindow; // C: seconds of the commitment phase after the draw window
    }

    /// @dev A receipt's money and state book (v20 D2/D3/D4/D6): `L = I + R + K` fixed at settlement, the held charge,
    /// the status and its unsafe flag, and the absolute horizon T*.
    struct ReceiptBook {
        uint8 status; // 0 none, 1 LIVE, 2 VALID, 3 INVALID, 4 INDETERMINATE
        bool unsafe; // a no-winner game: never final, closes as INDETERMINATE
        uint64 tStar; // the absolute horizon, frozen at settlement
        uint256 escrow; // the charge the hub holds here until the receipt succeeds or fails
        uint256 fee; // the treasury's share of the escrow, saved at settlement
        uint256 payout; // the attester's share, saved at settlement
        uint256 liability; // L
        uint256 indemnity; // I
        uint256 recovery; // R, the recovery bonus: paid to the requester with I at the first fault (D5′)
        uint256 penalty; // K
        address attester;
        address requester;
    }

    /// @notice What a challenger submits.
    struct Opening {
        CifTypes.Receipt receipt;
        CifTypes.TraceLeaf trace; // the leaf the hub checked at settlement (`TraceCommitted`)
        bytes32 rootChallenger;
        DisputeBisection.StateProof first;
        DisputeBisection.StateProof last;
    }

    uint8 public constant OUTCOME_RECEIPT_STOOD = 1;
    uint8 public constant OUTCOME_CHALLENGER_WON = 2;
    uint8 public constant OUTCOME_NO_WINNER = 3;

    uint8 public constant STATUS_NONE = 0;
    uint8 public constant STATUS_LIVE = 1;
    uint8 public constant STATUS_VALID = 2;
    uint8 public constant STATUS_INVALID = 3;
    uint8 public constant STATUS_INDETERMINATE = 4;

    InferenceHub public immutable hub;
    ITraceSpec public immutable spec;
    bytes32 public immutable specId;
    /// @dev v22 M1: the steps one unit buys, read once from `spec` at construction as `specId` is. Zero means the
    /// specification does not bind a receipt's units to its trace's steps; `_trace` then skips the bound.
    uint256 internal immutable stepsPerUnit_;
    bytes32 public immutable deferredSpecId; // tier 3D: the deferred profile's id; zero turns the tier 3D rules off
    bytes32 public immutable override runtimeClass;
    uint64 public immutable override minChallengeWindow;
    uint256 public immutable minBond;
    uint16 internal immutable bondBps; // bond = max(minBond, escrow * bondBps / 10_000)
    uint16 public immutable defendBps; // the attester's share of a losing challenger's bond, below 10_000
    uint16 public immutable indemnityBps; // I = escrow * indemnityBps / 10_000, paid to the requester on a fault
    uint16 public immutable penaltyBps; // K = max(minPenalty, escrow * penaltyBps / 10_000), burned on every fault
    uint256 public immutable minPenalty; // > 0: D2's guarantee, an all-roles coalition still loses K per invalid receipt
    uint64 public immutable settleGrace; // S: the challenger's own time to settle a won game past the window (D6)
    // v21 D16: the game's clock (windows and overtime) lives in the game alone, which is authoritative for T*
    IDisputeToken public immutable token;
    AttesterBond public immutable stake; // the hub's bond contract, never address(0) (V20-O3)
    DisputeBisection public immutable game;
    DefenderSeat public immutable seat;
    // v21 D14 (V20-O8 R3): assigned watchers. `watchers` zero leaves every path below as it was before D14.
    WatcherRegistry public immutable watchers;
    uint8 internal immutable watchK; // k seats per receipt
    uint256 internal immutable watchW; // W per seat, reserved on the attester's bond at settlement
    uint64 internal immutable drawDelay; // δ, blocks
    uint64 internal immutable drawSpan; // (δ + 256) * blockSeconds, seconds
    uint64 internal immutable commitWindow; // C, seconds

    mapping(bytes32 => Challenge) private _challenges;
    mapping(bytes32 => uint256) public override liveChallenges;
    /// @notice The trace leaf a tier-3 request was settled with: the one trace a challenge may dispute (review v17r44 F2).
    mapping(bytes32 => bytes32) public settledTraceOf;
    mapping(address => uint256) public claimable;
    /// @notice v21 tier 3D: the trace root the attester bound for a deferred receipt's request: once set, fixed for
    /// every claim of that receipt.
    mapping(bytes32 => bytes32) public boundRoot;
    mapping(bytes32 => ReceiptBook) private _books;
    uint256 private _lock = 1;

    event ChallengeOpened(
        bytes32 indexed claimId, bytes32 indexed requestId, address indexed challenger, bytes32 rootChallenger, uint256 bond
    );
    /// `cause` is the game's (`DisputeBisection.CAUSE_*`, v21 D16): which move was missing, or a decided step. It
    /// changes no money: a timeout and a decided step pay the same.
    event ChallengeSettled(bytes32 indexed claimId, bytes32 indexed requestId, uint8 outcome, uint256 slashed, uint8 cause);
    event Withdrawn(address indexed who, uint256 amount);
    event DefenderPaid(bytes32 indexed claimId, address indexed attester, uint256 amount);
    /// @notice A tier-3 receipt was settled with this trace leaf (its `specId` is this contract's): everything a
    /// challenger needs except the trace.
    event TraceCommitted(bytes32 indexed requestId, bytes32 traceRoot, uint32 steps, bytes32 finalStateHash);
    event ReceiptStatus(bytes32 indexed requestId, uint8 status);
    /// @notice D5′: the first timely fault paid the requester the hub recorded: the held charge `refund` back here, and
    /// `indemnity + recovery` (`I + R`) from the attester's bond. Emitted once per receipt.
    event RequesterRecovered(
        bytes32 indexed requestId, address indexed requester, uint256 refund, uint256 indemnity, uint256 recovery
    );
    event EscrowPaid(bytes32 indexed requestId, uint256 refunded, uint256 fee, uint256 payout);
    /// @notice The deployment's terms that have no getter (read `bondFor` and the registry's `watchOf` on chain).
    event Terms(uint16 bondBps, address watchers, uint8 k, uint256 w, uint64 drawDelay, uint64 drawSpan, uint64 commitWindow);
    /// @notice v21 tier 3D: the attester bound the deferred receipt's trace root; every answer of every claim of the
    /// receipt from then on is made against this root.
    event RootBound(bytes32 indexed requestId, bytes32 root);

    error NotWired(address disputes);
    error NotHub(address caller);
    error EmptyTrace(bytes32 requestId);
    /// @notice v22 M1: the receipt charges more units than its trace's steps buy under the specification's
    /// `stepsPerUnit` (`units > ceil(steps / stepsPerUnit())`).
    error UnitsOverTrace(bytes32 requestId);
    error BadParams(string why);
    /// @notice v22 M2: a prefix claim's index must lie strictly inside the trace (`0 < h < steps`): index 0 is the claim's
    /// input, which is never final, and `steps` is the output claim's terminal index.
    error BadPrefix(uint32 h, uint32 steps);
    error NotChallengeable(bytes32 requestId);
    error WindowClosed(bytes32 requestId, uint64 readyAt);
    error WrongReceipt(bytes32 requestId);
    error WrongSpec(bytes32 specId);
    error TraceNotInEvidence(bytes32 requestId);
    error NotTheSettledTrace(bytes32 requestId);
    error BadStart(bytes32 requestId);
    error OutputNotCommitted(bytes32 claimId);
    error UnknownChallenge(bytes32 claimId);
    error AlreadySettled(bytes32 claimId);
    error NotFinished(bytes32 claimId, uint8 stage);
    error NothingToWithdraw(address who);
    error TransferFailed(address to, uint256 amount);
    error TokenMisbehaved();
    error Locked();
    error TooEarly(uint64 tStar);
    error WrongStatus(bytes32 id, uint8 status);
    error NotFinalizable(bytes32 id);
    error BadConsent(bytes32 requestId);
    error BadSum(uint256 sum, uint256 liability);
    /// @notice v21 D14: a challenge before the commitment deadline T_c (R3 item 4, CF2).
    error CommitPhase(bytes32 requestId, uint64 tAt);
    /// @notice v22 split: `seatMoney` was called for a reservation the registry may not touch: the caller is not the
    /// registry, or the seat index is at or past `watchK`.
    error SeatNotPayable(bytes32 requestId);
    /// @notice v21 tier 3D: the trace leaf's root contradicts its profile: a zero root is valid only on the deferred
    /// id, a nonzero one only on the eager one.
    error BadTraceRoot(bytes32 requestId);
    /// @notice v21 tier 3D: the root this claim answers with is already fixed (the receipt's own, or an earlier
    /// binding's), so any nonzero root argument is refused, even the fixed root itself.
    error AlreadyBound(bytes32 claimId);
    /// @notice v21 tier 3D: the first answer of a deferred claim must come from the receipt's attester, who alone may
    /// bind its root.
    error NotAttester(bytes32 claimId);
    /// @notice v21 tier 3D: the first answer of a deferred claim must carry the root it binds; it carried none.
    error NotBound(bytes32 claimId);

    constructor(
        InferenceHub hub_,
        ITraceSpec spec_,
        bytes32 runtimeClass_,
        DisputeBisection.Timing memory timing_,
        uint64 minChallengeWindow_,
        uint256 minBond_,
        uint16 bondBps_,
        uint16 defendBps_,
        Economics memory econ_,
        Watchers memory watch_,
        bytes32 deferredSpecId_
    ) {
        if (address(hub_.disputes()) != address(this)) revert NotWired(address(hub_.disputes()));
        if (runtimeClass_ == bytes32(0)) revert BadParams("runtime class");
        if (minChallengeWindow_ == 0 || minChallengeWindow_ > hub_.MAX_FINALITY()) revert BadParams("challenge window");
        // v20.1 D11: no bond or penalty above MAX_AMOUNT, so `2B`, `B * defendBps` and `L` cannot overflow
        if (minBond_ == 0 || minBond_ > CifTypes.MAX_AMOUNT) revert BadParams("bond");
        if (bondBps_ > 10_000) revert BadParams("bond share");
        if (defendBps_ >= 10_000) revert BadParams("defend share");
        if (econ_.indemnityBps > 10_000 || econ_.penaltyBps > 10_000) revert BadParams("indemnity or penalty");
        // D2: K = max(minPenalty, escrow * penaltyBps / 10_000), so a zero minimum would let an all-roles coalition
        // recover everything on an escrow small enough to round K to zero. The constructor refuses that configuration.
        if (econ_.minPenalty == 0 || econ_.minPenalty > CifTypes.MAX_AMOUNT) revert BadParams("minimum penalty");
        if (econ_.settleGrace == 0) revert BadParams("settle grace");
        bytes32 sid = spec_.specId();
        // tier 3D: with equal ids the trace check would admit an eager leaf with a zero root and refuse every real
        // eager one
        if (deferredSpecId_ != 0 && deferredSpecId_ == sid) revert BadParams("deferred spec");
        IDisputeToken t = IDisputeToken(address(hub_.token()));
        AttesterBond s = hub_.bond();
        // v20 V20-O3 (PQ-0273 §5.3): tier 3 never runs without stake, so a hub with no bond contract is refused
        if (address(s) == address(0)) revert BadParams("no bond");
        if (address(s.token()) != address(t)) revert BadParams("stake token");
        // v20.1 D13: this contract never slashes, holds or locks, so it must not hold the slasher role; its only power
        // over stake is the reservation it places as the reserver
        if (s.isSlasher(address(this))) revert BadParams("slasher");
        // v20 D1: without the reserver role, settling a tier-3 receipt would revert while the hub expects it to settle
        if (s.reserver() != address(this)) revert BadParams("not the reserver");
        watchers = WatcherRegistry(watch_.registry);
        watchK = watch_.k;
        watchW = watch_.w;
        drawDelay = watch_.drawDelay;
        commitWindow = watch_.commitWindow;
        if (address(watchers) != address(0)) {
            if (watch_.k == 0 || watch_.k > 3) revert BadParams("watch seats");
            if (watch_.w == 0 || watch_.w > CifTypes.MAX_AMOUNT) revert BadParams("watch bounty");
            if (uint256(watch_.k) * watch_.w > CifTypes.MAX_AMOUNT) revert BadParams("watch capacity");
            // δ >= 2: block settleBlock + δ's prevRandao then includes the RANDAO reveal of a block after settleBlock,
            // which the proposer of settleBlock (who chooses what that block's stake snapshot holds) cannot know alone
            if (watch_.drawDelay < 2) revert BadParams("draw delay");
            if (watch_.blockSeconds == 0) revert BadParams("block time");
            if (watch_.commitWindow == 0) revert BadParams("commitment window");
            // v22 S5 (D1): a draw must leave cMin of the commitment phase, so cMin must be shorter than the phase
            if (watchers.cMin() >= watch_.commitWindow) revert BadParams("cMin");
            if (address(watchers.token()) != address(t)) revert BadParams("watch token");
            uint64 span = (watch_.drawDelay + 256) * watch_.blockSeconds;
            drawSpan = span;
            // v21 D14 (BF3): T* = settledAt + window + maxDuration(steps) + settleGrace, so T* >= T_c + G + settleGrace
            // holds once window >= drawSpan + C. No claim opens before T_c = settledAt + drawSpan + C or after the window,
            // so the window must be strictly longer, or no claim could ever open; the hub refuses a tier-3 window below
            // minChallengeWindow, and this constructor refuses a deployment whose floor does not hold.
            if (minChallengeWindow_ <= span + watch_.commitWindow) revert BadParams("horizon");
            if (watchers.disputes() != address(0) && watchers.disputes() != address(this)) {
                revert BadParams("watchers");
            }
        } else {
            drawSpan = 0;
        }
        hub = hub_;
        spec = spec_;
        specId = sid;
        // v22 M1: read once, next to `specId`, as the specification fixes it for its life
        stepsPerUnit_ = spec_.stepsPerUnit();
        deferredSpecId = deferredSpecId_;
        runtimeClass = runtimeClass_;
        minChallengeWindow = minChallengeWindow_;
        minBond = minBond_;
        bondBps = bondBps_;
        defendBps = defendBps_;
        indemnityBps = econ_.indemnityBps;
        penaltyBps = econ_.penaltyBps;
        minPenalty = econ_.minPenalty;
        settleGrace = econ_.settleGrace;
        token = t;
        stake = s;
        // the game caps every proven state at the specification's size (`StateTooLarge`; a zero size is `ZeroStateSize`),
        // so a `decide` never carries more than three such states (reviews r4.1 A-G1 and r4.2 R42-1)
        game = _deployGame(spec_, t, timing_);
        seat = new DefenderSeat(game, t);
        _approve(t, address(game));
        emit Terms(bondBps_, watch_.registry, watch_.k, watch_.w, watch_.drawDelay, drawSpan, watch_.commitWindow);
    }

    /// @dev Split out of the constructor: thirteen parameters plus the game's own five left the stack too deep.
    function _deployGame(ITraceSpec s_, IDisputeToken t_, DisputeBisection.Timing memory tm_)
        private
        returns (DisputeBisection)
    {
        return new DisputeBisection(s_, t_, tm_, s_.maxStateBytes(), address(this));
    }

    modifier nonReentrant() {
        if (_lock != 1) revert Locked();
        _lock = 2;
        _;
        _lock = 1;
    }

    // ---- flow ------------------------------------------------------------------------------------------------------

    /// @inheritdoc IReceiptDisputes
    /// @dev v22 M1: when the specification binds units to steps (`stepsPerUnit` nonzero) the receipt's `units` must not
    /// exceed `ceil(steps / stepsPerUnit)`, checked here before any money moves; a specification that reports zero
    /// leaves units signed only, as on tiers 1 and 2.
    function checkTrace(bytes calldata reportPayload, bool consentBySignature) external override nonReentrant {
        if (msg.sender != address(hub)) revert NotHub(msg.sender);
        (bytes32 id, address attester, uint32 steps) = _trace(reportPayload, consentBySignature);
        _book(id, attester, steps);
    }

    /// @dev Split out of checkTrace: the decoded report and its checks next to the hub's request left the stack too
    /// deep. Proves the trace leaf, records it and checks the attester's consent (V19-O11/D2). v22 M1: it also bounds
    /// the receipt's units by its trace — at most `ceil(steps / stepsPerUnit())` — unless the specification reports 0.
    function _trace(bytes calldata reportPayload, bool consentBySignature)
        private
        returns (bytes32 id, address attester, uint32 steps)
    {
        TraceReport memory x = _decodeReport(reportPayload);
        id = x.receipt.requestId;
        steps = x.trace.steps;
        // a trace of no steps is one no game can be played over (`BadTrace`): such a receipt could never be challenged
        if (steps == 0) revert EmptyTrace(id);
        // v22 M1: a receipt may charge at most one unit per `stepsPerUnit` steps, rounded up, so a one-step trace buys
        // one unit; a specification that reports 0 does not bind units to steps at all and this check is skipped
        {
            uint256 spu = stepsPerUnit_;
            if (spu != 0 && x.receipt.units > (uint256(steps) + spu - 1) / spu) revert UnitsOverTrace(id);
        }
        // tier 3D: when a deferred profile is configured the leaf may also name it, and a zero root is valid exactly
        // on the deferred id: a leaf the game could never answer with. With none configured only the eager id is
        // accepted and the check is inert, so a deployment behaves exactly as before
        bytes32 tid = x.trace.specId;
        if (tid != specId && (deferredSpecId == 0 || tid != deferredSpecId)) revert WrongSpec(tid);
        if (deferredSpecId != 0 && (x.trace.traceRoot == 0) != (tid == deferredSpecId)) revert BadTraceRoot(id);
        {
            bytes32 leaf = CifTypes.traceLeaf(x.trace);
            if (!Merkle.verify(x.tracePath, x.receipt.evidenceRoot, leaf)) revert TraceNotInEvidence(id);
            // the hub settles a request once; an evidence root may hold other leaves, but only this one can be disputed
            settledTraceOf[id] = leaf;
            emit TraceCommitted(id, x.trace.traceRoot, x.trace.steps, x.trace.finalStateHash);
        }
        attester = _attesterOf(x.receipt);
        // V19-O11/D2: forwarder mode carries no recovered signatures, so the named attester itself signs the receipt
        // digest; the signature is the payload's trailing 65 bytes
        if (consentBySignature) {
            uint256 n = reportPayload.length;
            if (n < 65) revert BadConsent(id);
            bytes memory sig = reportPayload[n - 65:n];
            if (!_consents(x.receipt, sig, attester)) revert BadConsent(id);
        }
    }

    /// @dev Split out of checkTrace: decoding the hub's fifteen-field request next to checkTrace's own locals left the
    /// stack too deep. Reserves the liability (D2) and writes the receipt's book (D2/D4/D6).
    function _book(bytes32 id, address attester, uint32 steps) private {
        (uint256 escrow, uint256 recovery, uint64 window, address requester) = _requestTerms(id);
        uint256 indemnity = (escrow * indemnityBps) / 10_000;
        uint256 penalty = (escrow * penaltyBps) / 10_000;
        if (penalty < minPenalty) penalty = minPenalty;
        uint256 liability = indemnity + recovery + penalty;
        // D2 admission: reserving reverts unless this much free stake exists; pending money never counts
        stake.reserve(id, attester, liability);
        ReceiptBook storage bk = _books[id];
        bk.status = STATUS_LIVE;
        bk.tStar = uint64(block.timestamp) + window + _horizon(steps);
        bk.liability = liability;
        bk.indemnity = indemnity;
        bk.recovery = recovery;
        bk.penalty = penalty;
        bk.attester = attester;
        bk.requester = requester;
        // v21 D14 (R3 item 3): a settlement also opens the receipt's watch and reserves W for each of the k seats. A
        // settlement therefore needs L + k*W + liveFreeFloor of free stake and reverts without it.
        if (address(watchers) != address(0)) _openWatch(id, attester, bk.tStar, steps);
        emit ReceiptStatus(id, STATUS_LIVE);
    }

    /// @dev v21 D14: open the watch at settlement and fund every seat. Seat reservations are derived ids, so a generic
    /// slash cannot drain a seat's money (reserved stake is out of its reach).
    function _openWatch(bytes32 id, address attester, uint64 tStar, uint32 steps) private {
        watchers.open(
            id,
            uint64(block.number),
            uint64(block.number) + drawDelay,
            tStar,
            uint64(block.timestamp) + drawSpan + commitWindow,
            watchW,
            steps,
            watchK,
            attester
        );
        for (uint256 i; i < watchK; ++i) stake.reserve(watchId(id, i), attester, watchW);
    }

    /// @dev v21 D14: `wid_i`, the reservation id of seat `i` of `requestId` (R3 item 3).
    function watchId(bytes32 id, uint256 i) private pure returns (bytes32) {
        return keccak256(abi.encode(id, "watch", i));
    }

    /// @dev Only the scalars checkTrace needs from the hub's request.
    function _requestTerms(bytes32 id)
        private
        view
        returns (uint256 escrow, uint256 recovery, uint64 window, address requester)
    {
        InferenceHub.Request memory q = hub.requestOf(id);
        escrow = uint256(q.p.unitPrice) * q.p.maxUnits;
        recovery = bondFor(q.p);
        window = q.p.finalityWindow;
        requester = q.requester;
    }

    /// @notice Challenge a settled tier-3 receipt with your own trace. `o.receipt` must be the receipt the hub stored,
    /// `o.trace` the trace leaf it was settled with (`TraceCommitted`), `o.first` your state 0 (it must be the
    /// specification's initial state) and `o.last` your state `steps` (it must differ from the receipt's). Pays twice
    /// `bondFor` the request. The claim id binds the challenger, so a copier opens its own claim (v20 D5′).
    function challenge(Opening calldata o) external nonReentrant returns (bytes32 claimId) {
        uint256 b;
        (claimId, b) = _checkOpening(o, msg.sender, 0);
        _record(o, claimId, msg.sender, b, 0);
        _pull(msg.sender, b * 2);
        emit ChallengeOpened(claimId, o.receipt.requestId, msg.sender, o.rootChallenger, b);
        game.open(claimId, address(seat), o.rootChallenger, o.trace.finalStateHash, o.trace.steps, b, o.first, o.last);
    }

    /// @notice v22 M2: challenge a settled tier-3 receipt's *steps*: the challenger says the trace is final at `h` and
    /// `steps` was padded past it. `0 < h < o.trace.steps`; `o.first` is its state 0 (the specification's initial state)
    /// and `o.last` its state at `h`, which must be final. It pays the same bond as `challenge`. The claim id binds `h`
    /// and its own domain (`CifTypes.D_T3_PREFIX`), so a prefix claim never collides with an output claim of the same
    /// challenger and root, and prefix claims at different `h` are separate claims (review R2e). Everything else the
    /// receipt, the request and the game's own checks fix is as in `challenge`; the seat, the deadlines and settlement
    /// are unchanged, and a won prefix claim voids the receipt as any won claim does, with `cause = PADDED`.
    function challengePrefix(Opening calldata o, uint32 h) external nonReentrant returns (bytes32 claimId) {
        if (h == 0 || h >= o.trace.steps) revert BadPrefix(h, o.trace.steps);
        uint256 b;
        (claimId, b) = _checkOpening(o, msg.sender, h);
        _record(o, claimId, msg.sender, b, h);
        _pull(msg.sender, b * 2);
        emit ChallengeOpened(claimId, o.receipt.requestId, msg.sender, o.rootChallenger, b);
        game.openPrefix(claimId, address(seat), o.rootChallenger, h, b, o.first, o.last);
    }

    /// @notice Answer for the receipt: its states 0 and `steps`, proven against its trace root. Anyone may call. The
    /// final state must open to the receipt's output commitment, and fit the specification's state size (the game
    /// refuses a longer one); a receipt whose trace ends elsewhere, or in a longer state, cannot be defended. On a
    /// deferred (tier 3D) receipt the claim answers with the bound root once one is, by anyone; while none is, this
    /// call reverts, and the attester must use `bindAndDefend`. v22 M2: for a prefix claim the same call answers with the
    /// receipt's states 0 and `h`, and the output-commitment check is skipped (the answer's `last` is the state at `h`,
    /// not the output).
    function defend(bytes32 claimId, DisputeBisection.StateProof calldata first, DisputeBisection.StateProof calldata last)
        external
        nonReentrant
    {
        _defend(claimId, bytes32(0), first, last);
    }

    /// @notice v21 tier 3D: bind the deferred receipt's trace root and answer the claim with it, in one call. While no
    /// root is bound, only the receipt's attester may call, and the root must be nonzero; once one is bound, every
    /// answer of every claim of the receipt uses it, and anyone may send it (`defend` with a zero root). The binding
    /// and the answer are one transaction: an answer that reverts undoes the binding, and a bound root is never
    /// replaced.
    function bindAndDefend(
        bytes32 claimId,
        bytes32 root,
        DisputeBisection.StateProof calldata first,
        DisputeBisection.StateProof calldata last
    ) external nonReentrant {
        _defend(claimId, root, first, last);
    }

    /// @dev The checks of `defend`, then the choice of the root the answer is made with. An eager claim answers with
    /// the root its trace leaf committed (a nonzero `root` argument is refused: nothing is left to bind). A deferred
    /// claim answers with the bound root once one is set; while none is, the attester alone may make the binding call,
    /// which stores the root and answers with it in the same transaction, so an answer that reverts undoes the binding
    /// and no outsider can freeze a root against an honest attester (PQ-0306 §5.6).
    function _defend(
        bytes32 claimId,
        bytes32 root,
        DisputeBisection.StateProof calldata first,
        DisputeBisection.StateProof calldata last
    ) private {
        Challenge storage ch = _challenges[claimId];
        if (ch.stage == 2) revert AlreadySettled(claimId);
        if (ch.stage == 0) revert UnknownChallenge(claimId);
        // v22 M2: a prefix claim (`h != 0`) is answered with the receipt's state at `h`, not its output
        if (ch.h == 0 && spec.outputCommitmentOf(ch.requestId, last.state) != ch.outputCommitment) {
            revert OutputNotCommitted(claimId);
        }
        bytes32 r;
        if (ch.rootDefender != 0 || deferredSpecId == 0) {
            // the root is the one the receipt's leaf committed at settlement; nothing is left to bind. With tier 3D off
            // a zero root stays what it was before tier 3D: the root the answer is made with, so no binding exists
            if (root != 0) revert AlreadyBound(claimId);
            r = ch.rootDefender;
        } else if (boundRoot[ch.requestId] != 0) {
            // the attester already bound the root under an earlier claim of the receipt; it is fixed for all of them
            if (root != 0) revert AlreadyBound(claimId);
            r = boundRoot[ch.requestId];
        } else {
            // the first answer of a deferred claim: the attester binds the root and answers with it in this call
            if (msg.sender != ch.attester) revert NotAttester(claimId);
            if (root == 0) revert NotBound(claimId);
            boundRoot[ch.requestId] = root;
            emit RootBound(ch.requestId, root);
            r = root;
        }
        _send(address(seat), ch.bond);
        seat.answer(claimId, r, first, last);
    }

    /// @notice The receipt's move in a round. Anyone may call; the state must be the one the receipt's root holds.
    function revealDefender(bytes32 claimId, DisputeBisection.StateProof calldata mid) external nonReentrant {
        seat.reveal(claimId, mid);
    }

    /// @notice The challenger's move in a round. Anyone may call; the state must be the one the challenger's root holds.
    function revealChallenger(bytes32 claimId, DisputeBisection.StateProof calldata mid) external nonReentrant {
        game.revealChallenger(claimId, mid);
    }

    /// @notice Apply a finished game (`game.decide` or `game.forfeit`, both open to anyone) to the receipt and the money.
    function settle(bytes32 claimId) external nonReentrant {
        Challenge storage ch = _challenges[claimId];
        if (ch.stage == 0) revert UnknownChallenge(claimId);
        if (ch.stage == 2) revert AlreadySettled(claimId);
        (address winner, uint8 cause) = _finished(claimId);
        ch.stage = 2;
        ReceiptBook storage bk = _books[ch.requestId];
        // PQ-0273 F5: from T* the receipt ends as `close` would end it, before this claim's outcome is applied. This
        // claim is still live, so that is INDETERMINATE, and the order of a late `settle` and `close` cannot change it
        if (bk.status == STATUS_LIVE && block.timestamp >= bk.tStar) _indeterminate(ch.requestId, bk);
        uint8 outcome;
        uint256 slashed;
        uint256 inflow;
        uint256 before = token.balanceOf(address(this));
        if (winner == address(this)) {
            // v20.1 D9: the discharge moves L into this contract, which credits it, so a win's inflow is L
            (outcome, slashed) = _won(ch, bk);
            inflow = slashed;
            ch.won = true;
        } else if (winner == address(seat)) {
            (outcome, inflow) = _stood(claimId, ch);
        } else {
            (outcome, inflow) = _noWinner(claimId, ch, bk);
        }
        // every credit above is backed: the payments into this contract arrived in full (review v17r44 F1)
        if (token.balanceOf(address(this)) != before + inflow) revert TokenMisbehaved();
        // last: the hub reads this count in `finalize`, so it must not drop before the taint above is written
        liveChallenges[ch.requestId] -= 1;
        emit ChallengeSettled(claimId, ch.requestId, outcome, slashed, cause);
    }

    /// @notice v22 split: end seat reservation `i` of request `id`, taking its W to the registry or releasing it. Only
    /// the registry may call, and only for a seat below `watchK`: RD derives the reservation id itself, so the registry
    /// can end seat reservations but never a receipt's liability `L`.
    function seatMoney(bytes32 id, uint256 i, bool take) external nonReentrant {
        if (msg.sender != address(watchers) || i >= watchK) revert SeatNotPayable(id);
        bytes32 rid = watchId(id, i);
        if (take) {
            address[] memory payees = new address[](1);
            uint256[] memory amounts = new uint256[](1);
            payees[0] = msg.sender;
            amounts[0] = watchW;
            stake.discharge(rid, payees, amounts);
        } else {
            stake.releaseReservation(rid);
        }
    }

    /// @dev The finished game's winner and cause, through the game's three-field view rather than its whole claim (v21
    /// D16); reverts `NotFinished` while the game is live.
    function _finished(bytes32 claimId) private view returns (address winner, uint8 cause) {
        uint8 stage;
        (stage, winner, cause) = game.outcomeOf(claimId);
        if (stage != 3) revert NotFinished(claimId, stage);
    }

    /// @dev The challenger won: decided for it, a defender that stopped mid-game, or a claim nobody answered. In each case
    /// the game has returned both bonds to this contract (the unanswered one never left it).
    function _won(Challenge storage ch, ReceiptBook storage bk) private returns (uint8 outcome, uint256 slashed) {
        outcome = OUTCOME_CHALLENGER_WON;
        bytes32 id = ch.requestId;
        if (bk.status == STATUS_LIVE) {
            // D4: the first winning claim makes the receipt INVALID; D2/D5′: discharge L exactly once, I + R to the
            // requester; D3: the whole held charge goes back to the requester
            bk.status = STATUS_INVALID;
            emit ReceiptStatus(id, STATUS_INVALID);
            hub.taint(id);
            uint256 refund = bk.escrow;
            slashed = _discharge(id, bk);
            _refundEscrow(id, bk);
            emit RequesterRecovered(id, bk.requester, refund, bk.indemnity, bk.recovery);
        }
        claimable[ch.challenger] += 2 * ch.bond;
    }

    /// @dev The receipt stood: the challenger gets its front back, the attester its share, the rest is burned.
    function _stood(bytes32 claimId, Challenge storage ch) private returns (uint8 outcome, uint256 inflow) {
        outcome = OUTCOME_RECEIPT_STOOD;
        uint256 b = ch.bond;
        seat.pay(2 * b);
        inflow = 2 * b;
        claimable[ch.challenger] += b;
        // D2: the address-equality exceptions are gone; the share is paid whatever names the challenger uses
        uint256 share = (b * defendBps) / 10_000;
        claimable[ch.attester] += share;
        claimable[CifTypes.BURN_ADDRESS] += b - share;
        if (share != 0) emit DefenderPaid(claimId, ch.attester, share);
    }

    /// @dev No winner: both bonds back; a receipt still LIVE becomes unsafe and can never be final (D4). After the receipt
    /// has closed, the claim pays only its own bonds and changes no receipt state (D6).
    function _noWinner(bytes32 claimId, Challenge storage ch, ReceiptBook storage bk)
        private
        returns (uint8 outcome, uint256 inflow)
    {
        outcome = OUTCOME_NO_WINNER;
        if (bk.status == STATUS_LIVE) bk.unsafe = true;
        seat.pay(ch.bond);
        inflow = ch.bond;
        claimable[ch.challenger] += 2 * ch.bond;
    }

    /// @notice Close the receipt at or after its absolute horizon T* (v20 D6). A live receipt with an unsafe game, an
    /// unsettled claim or a request the hub tainted on equivocation evidence becomes INDETERMINATE: its liability is
    /// released and the held charge goes back to the requester. A live, safe, untainted receipt with no claim is
    /// finalised. Any other status is refused: an INVALID receipt's money moved at its first winning `settle` (D5′), and
    /// a VALID or INDETERMINATE one has ended. Anyone may call; a claim settled afterwards pays only its own bonds and
    /// moves no stake.
    function close(bytes32 id) external nonReentrant {
        ReceiptBook storage bk = _books[id];
        uint8 st = bk.status;
        if (st != STATUS_LIVE) revert WrongStatus(id, st);
        if (block.timestamp < bk.tStar) revert TooEarly(bk.tStar);
        // PQ-0273 F2: a tainted request can never be final, so its receipt is not paid as VALID; v22 S5 (D1): nor is a
        // receipt whose watch is incomplete (undrawn, or a seat empty), which nobody was assigned to check
        if (bk.unsafe || liveChallenges[id] != 0 || _tainted(id) || !_watched(id)) {
            _indeterminate(id, bk);
        } else {
            _finalize(id, bk);
        }
    }

    /// @notice True when the receipt may be final: it is live, not unsafe, the window is over, no claim is live, the
    /// hub has not tainted the request and its watch is complete (v22 S5, D1), or it was already closed as VALID. An
    /// INVALID or INDETERMINATE receipt is never final (v20 D4/D6).
    function canFinalize(bytes32 id) public view returns (bool) {
        ReceiptBook storage bk = _books[id];
        if (bk.status == STATUS_VALID) return true;
        if (bk.status != STATUS_LIVE || bk.unsafe || liveChallenges[id] != 0) return false;
        InferenceHub.Request memory q = hub.requestOf(id);
        return !q.tainted && block.timestamp >= q.settledAt + q.p.finalityWindow && _watched(id);
    }

    /// @dev v22 S5 (D1): the receipt's watch is complete, or the deployment has no registry.
    function _watched(bytes32 id) private view returns (bool) {
        return address(watchers) == address(0) || watchers.complete(id);
    }

    /// @notice Called by the hub once, before the consumer callback (v20 D4): the receipt becomes VALID, its liability is
    /// released and its held charge is paid out. Idempotent only in the sense that a VALID receipt is left alone.
    function onFinal(bytes32 id) external nonReentrant {
        if (msg.sender != address(hub)) revert NotHub(msg.sender);
        ReceiptBook storage bk = _books[id];
        if (bk.status == STATUS_VALID) return;
        if (!canFinalize(id)) revert NotFinalizable(id);
        _finalize(id, bk);
    }

    /// @notice Called by the hub after settlement with the charge it has transferred here (v20 D3): the escrow and the
    /// split `_distribute` would have paid at once are saved, and paid only when the receipt succeeds.
    function creditFee(bytes32 id, uint256 escrow, uint256 fee, uint256 payout) external nonReentrant {
        if (msg.sender != address(hub)) revert NotHub(msg.sender);
        // `escrow` is this contract's only record of the held charge, and `_finalize` pays out `fee + payout`
        if (fee + payout != escrow) revert BadSum(fee + payout, escrow);
        ReceiptBook storage bk = _books[id];
        if (bk.status == STATUS_NONE) revert WrongStatus(id, STATUS_NONE);
        if (bk.escrow != 0) revert BadSum(bk.escrow, escrow);
        bk.escrow = escrow;
        bk.fee = fee;
        bk.payout = payout;
    }

    /// @notice The receipt's status: 1 LIVE, 2 VALID, 3 INVALID, 4 INDETERMINATE (v20 D4).
    function statusOf(bytes32 id) external view returns (uint8) {
        return _books[id].status;
    }

    /// @notice A no-winner game was played against this receipt (v20 D4): it can never become final.
    function unsafeOf(bytes32 id) external view returns (bool) {
        return _books[id].unsafe;
    }

    /// @notice The receipt's absolute horizon T*, frozen at settlement (v20 D6).
    function tStarOf(bytes32 id) external view returns (uint64) {
        return _books[id].tStar;
    }

    /// @notice The charge held here for `id` until the receipt succeeds or fails.
    function heldOf(bytes32 id) external view returns (uint256 escrow) {
        return _books[id].escrow;
    }

    /// @notice Pay out what this contract owes the caller; every credit is paid only to its owner.
    function withdraw() external nonReentrant returns (uint256 amount) {
        amount = _payOut(msg.sender);
    }

    /// @notice Send the burned bonds and shares to the burn address. Anyone may call; nobody else can touch them.
    function burn() external nonReentrant returns (uint256 amount) {
        amount = _payOut(CifTypes.BURN_ADDRESS);
    }

    // ---- views -----------------------------------------------------------------------------------------------------

    function bondFor(InferenceHub.RequestParams memory p) public view returns (uint256 b) {
        b = (uint256(p.unitPrice) * p.maxUnits * bondBps) / 10_000;
        if (b < minBond) b = minBond;
    }

    /// @dev The hub settles a request once, so the request id names the receipt; the challenger is bound into the id so a
    /// copier opens its own claim and never takes over the honest one (v20 D5, kept by D5′).
    function claimIdOf(bytes32 requestId, bytes32 rootChallenger, address challenger) public view returns (bytes32) {
        return keccak256(abi.encode(CifTypes.D_T3_CLAIM, address(hub), requestId, rootChallenger, challenger));
    }

    function challengeOf(bytes32 claimId) external view returns (Challenge memory) {
        return _challenges[claimId];
    }

    // ---- internals -------------------------------------------------------------------------------------------------

    /// @dev Every check on the challenge's terms. A second challenge with the same root and challenger has the same id;
    /// `game.open` then reverts `ClaimExists` and the whole call with it, so a live record is never overwritten. `h` is
    /// zero for an output claim (whose id is `claimIdOf`); a prefix claim's id binds `h` and its own domain
    /// (`CifTypes.D_T3_PREFIX`) and the same receipt, root and challenger (v22 M2, review R2e).
    function _checkOpening(Opening calldata o, address challenger, uint32 h)
        private
        view
        returns (bytes32 claimId, uint256 b)
    {
        CifTypes.Receipt calldata r = o.receipt;
        InferenceHub.Request memory q = _checkReceipt(r, o.trace, challenger);
        bytes memory s0 = spec.initialState(r.requestId, r.queryCommitment, r.paramsDigest, r.modelRoot);
        if (keccak256(o.first.state) != keccak256(s0)) revert BadStart(r.requestId);
        claimId = h == 0
            ? claimIdOf(r.requestId, o.rootChallenger, challenger)
            : keccak256(abi.encode(CifTypes.D_T3_PREFIX, address(hub), r.requestId, o.rootChallenger, challenger, h));
        b = bondFor(q.p);
    }

    /// @dev The record, after every check has passed. Since v20 the challenger is recorded, and no hold is placed (D1).
    function _record(Opening calldata o, bytes32 claimId, address challenger, uint256 b, uint32 h) private {
        CifTypes.Receipt calldata r = o.receipt;
        _challenges[claimId] = Challenge({
            requestId: r.requestId,
            outputCommitment: r.outputCommitment,
            rootDefender: o.trace.traceRoot,
            challenger: challenger,
            attester: _attesterOf(r),
            bond: b,
            rootChallenger: o.rootChallenger,
            stage: 1,
            won: false,
            h: h
        });
        liveChallenges[r.requestId] += 1;
    }

    function _checkReceipt(CifTypes.Receipt calldata r, CifTypes.TraceLeaf calldata t, address challenger)
        private
        view
        returns (InferenceHub.Request memory q)
    {
        q = hub.requestOf(r.requestId);
        // PQ-0273 F2: the receipt's own status decides, not the hub's taint. Equivocation evidence taints the request
        // but must not shut the execution-fault path while the receipt is LIVE; a fault already proven made it INVALID.
        // Only `checkTrace`, which the hub calls when it settles a tier-3 request, writes a book, and a settled request
        // stays settled, so a LIVE book also means the request is settled and of tier 3. v21 D14 (R3 item 5): a drawn
        // watch seat may still open while the receipt is INVALID, so a liar that makes it INVALID first (an alias's
        // quick win at T_c) cannot shut the seats out of their bounty; nobody else may open on an INVALID receipt.
        uint8 st = _books[r.requestId].status;
        if (
            st != STATUS_LIVE
                && !(st == STATUS_INVALID && address(watchers) != address(0)
                    && watchers.seatIndexOf(r.requestId, challenger) != 0)
        ) revert NotChallengeable(r.requestId);
        uint64 readyAt = q.settledAt + q.p.finalityWindow;
        if (block.timestamp >= readyAt) revert WindowClosed(r.requestId, readyAt);
        if (CifTypes.receiptDigest(r) != q.receiptDigest) revert WrongReceipt(r.requestId);
        // `checkTrace` proved this leaf in the stored receipt's evidence, of this specification, when the hub settled it
        if (CifTypes.traceLeaf(t) != settledTraceOf[r.requestId]) revert NotTheSettledTrace(r.requestId);
        // v21 D14 (R3 item 4, CF2): no tier-3 claim of any kind opens before T_c, the requester's included. T_c is a
        // fixed offset from settlement, so a claim that exists was opened at or after T_c; the seat payout relies on it.
        if (address(watchers) != address(0)) {
            uint64 tc = watchers.commitDeadlineOf(r.requestId);
            if (block.timestamp < tc) revert CommitPhase(r.requestId, tc);
        }
    }

    /// @dev The hub accepted this receipt with exactly one attester bit inside the roster of the anchor set it names.
    function _attesterOf(CifTypes.Receipt memory r) private view returns (address) {
        IAnchorRegistry reg = hub.registry();
        address[] memory roster = reg.rosterOf(reg.recordAt(r.anchorSequence).publishersDigest);
        uint256 i;
        while ((r.attesterBitmap >> i) & 1 == 0) ++i;
        return roster[i];
    }

    /// @dev D2/D5′/v20.1 D9: discharge the liability once into this contract, which credits `I + R` to the requester
    /// the hub recorded and `K` to the burn address, as every other payment here is credited, so a recipient the token
    /// refuses blocks only its own `withdraw`. Returns the liability, which `settle` counts as arriving.
    function _discharge(bytes32 id, ReceiptBook storage bk) private returns (uint256 liability) {
        liability = bk.liability;
        address[] memory payees = new address[](1);
        uint256[] memory amounts = new uint256[](1);
        payees[0] = address(this);
        amounts[0] = liability;
        stake.discharge(id, payees, amounts);
        claimable[bk.requester] += bk.indemnity + bk.recovery;
        claimable[CifTypes.BURN_ADDRESS] += bk.penalty;
    }

    /// @dev D3: on a fault or on INDETERMINATE the whole held charge goes to the requester.
    function _refundEscrow(bytes32 id, ReceiptBook storage bk) private {
        uint256 e = bk.escrow;
        if (e == 0) return;
        bk.escrow = 0;
        bk.fee = 0;
        bk.payout = 0;
        claimable[bk.requester] += e;
        emit EscrowPaid(id, e, 0, 0);
    }

    /// @dev D6: the receipt ends without a decision: the liability is released, the held charge goes back to the
    /// requester, and nothing is burned.
    function _indeterminate(bytes32 id, ReceiptBook storage bk) private {
        bk.status = STATUS_INDETERMINATE;
        emit ReceiptStatus(id, STATUS_INDETERMINATE);
        stake.releaseReservation(id);
        _refundEscrow(id, bk);
    }

    /// @dev PQ-0273 F2: the hub tainted the request (equivocation evidence, or this contract's own proven fault).
    function _tainted(bytes32 id) private view returns (bool) {
        return hub.taintedOf(id);
    }

    /// @dev D4: VALID, liability released, the held charge split as `_distribute` splits it today.
    function _finalize(bytes32 id, ReceiptBook storage bk) private {
        bk.status = STATUS_VALID;
        emit ReceiptStatus(id, STATUS_VALID);
        stake.releaseReservation(id);
        uint256 e = bk.escrow;
        if (e != 0) {
            bk.escrow = 0;
            if (bk.fee != 0) claimable[hub.treasury()] += bk.fee;
            if (bk.payout != 0) claimable[bk.attester] += bk.payout;
            emit EscrowPaid(id, 0, bk.fee, bk.payout);
        }
    }

    /// @dev D6: the longest a game over `steps` transitions can run, plus the settle grace. The game is authoritative
    /// (v21 D16, PQ-0294 T3-3): `maxDuration` counts the answer window, `2 * ceil(log2(steps))` turn windows, the
    /// decision window and both overtime reserves, and every deadline of a claim lies at most that long after it opens.
    /// A claim opened at the window's last second therefore ends its last move by T* - settleGrace, so T* lies at least
    /// `settleGrace` after the last second any game of this receipt can be decided (S4b review round 1, L2).
    function _horizon(uint32 steps) private view returns (uint64) {
        return game.maxDuration(steps) + settleGrace;
    }

    /// @dev Split out of checkTrace: the seven-field struct with four dynamic members left the stack too deep inline.
    function _decodeReport(bytes calldata p) private pure returns (TraceReport memory x) {
        x = abi.decode(p, (TraceReport));
    }

    /// @dev V19-O11/D2: forwarder mode carries no recovered signatures, so the report carries the named attester's own
    /// signature over the receipt digest.
    function _consents(CifTypes.Receipt memory r, bytes memory sig, address attester) private pure returns (bool) {
        // the recovery id travels as v - 27 (0 or 1); any other byte is no consent, refused by name, not by an overflow
        if (sig.length != 65 || uint8(sig[64]) > 1) return false;
        uint8 v = uint8(sig[64]) + 27;
        return ecrecover(CifTypes.receiptDigest(r), v, _word(sig, 0), _word(sig, 32)) == attester;
    }

    function _word(bytes memory b, uint256 off) private pure returns (bytes32 w) {
        assembly {
            w := mload(add(add(b, 32), off))
        }
    }

    function _payOut(address who) private returns (uint256 amount) {
        amount = claimable[who];
        if (amount == 0) revert NothingToWithdraw(who);
        claimable[who] = 0;
        _send(who, amount);
        emit Withdrawn(who, amount);
    }

    function _pull(address from, uint256 amount) private {
        uint256 before = token.balanceOf(address(this));
        (bool ok, bytes memory ret) =
            address(token).call(abi.encodeWithSelector(IDisputeToken.transferFrom.selector, from, address(this), amount));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert TransferFailed(from, amount);
        if (token.balanceOf(address(this)) != before + amount) revert TokenMisbehaved();
    }

    function _send(address to, uint256 amount) private {
        uint256 before = token.balanceOf(address(this));
        (bool ok, bytes memory ret) = address(token).call(abi.encodeWithSelector(IDisputeToken.transfer.selector, to, amount));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert TransferFailed(to, amount);
        if (token.balanceOf(address(this)) != before - amount) revert TokenMisbehaved();
    }
}

/// @title DefenderSeat: the respondent of every claim `ReceiptDispute` opens. It holds nothing between calls except the
/// game's payouts, which only its deployer can move, and only in the exact amounts each settled claim was paid.
contract DefenderSeat {
    address public immutable adapter;
    DisputeBisection public immutable game;
    IDisputeToken public immutable token;

    error NotAdapter(address caller);
    error TransferFailed(address to, uint256 amount);

    constructor(DisputeBisection game_, IDisputeToken token_) {
        adapter = msg.sender;
        game = game_;
        token = token_;
        _approve(token_, address(game_));
    }

    modifier onlyAdapter() {
        if (msg.sender != adapter) revert NotAdapter(msg.sender);
        _;
    }

    function answer(
        bytes32 claimId,
        bytes32 root,
        DisputeBisection.StateProof calldata first,
        DisputeBisection.StateProof calldata last
    ) external onlyAdapter {
        game.answer(claimId, root, first, last);
    }

    function reveal(bytes32 claimId, DisputeBisection.StateProof calldata mid) external onlyAdapter {
        game.revealRespondent(claimId, mid);
    }

    function pay(uint256 amount) external onlyAdapter {
        (bool ok, bytes memory ret) =
            address(token).call(abi.encodeWithSelector(IDisputeToken.transfer.selector, adapter, amount));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert TransferFailed(adapter, amount);
    }
}

/// @dev Unlimited allowance for the game, which pulls exactly one bond per `open` or `answer` and checks the balance.
function _approve(IDisputeToken t, address spender) {
    (bool ok, bytes memory ret) = address(t).call(abi.encodeWithSignature("approve(address,uint256)", spender, type(uint256).max));
    if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert ApproveFailed(spender);
}

error ApproveFailed(address spender);
