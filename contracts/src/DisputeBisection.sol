// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Merkle} from "./Merkle.sol";
import {IStepVerifier} from "./IStepVerifier.sol";
import {ITraceSpec} from "./ITraceSpec.sol";

/// @title DisputeBisection: an optimistic dispute over a committed execution trace (CIF tier T3, reference).
/// @notice A respondent published an output; a challenger says the execution that produced it is wrong. Each party holds a
/// Merkle root over the states of a deterministic execution, and **every state either side shows is proven against that
/// side's own root at its index**. The game therefore keeps one invariant from `answer` to `decide`:
///
///     both roots hold the same state at `lo`, and different states at `hi`.
///
/// The interval halves until one transition is left. A one-step verifier is then asked about the two transitions out of
/// the shared state at `lo`; because the two states at `hi` differ, a verifier that accepts exactly one successor accepts
/// at most one of them. Consequence: a side whose trace is the true execution, that moves in time and settles in time,
/// wins whatever the other side reveals (`test/Dispute.t.sol` fuzzes a side whose tree holds, at every index, both the
/// true state and its own, equal before its first wrong step, and which picks one at each reveal). The argument needs
/// the verifier to accept, for every input, exactly the correct successor and nothing else, byte for byte
/// (`IStepVerifier`): one that ignores some bytes of a state accepts two different successors, and the cheater then
/// forces `Undecidable` and recovers its bond; one that accepts a single wrong successor lets a cheater that commits to
/// it win. It also needs, for a respondent, claim terms that match its trace (otherwise it cannot answer); for either
/// side, a trace whose states are no longer than `maxStateBytes` (a longer true state cannot be proven, so that side
/// cannot make the move that needs it and loses on time); and a token that pays every recipient: a token that refuses
/// the winner makes `decide` revert, and one that refuses either side also blocks the converged refund, so both bonds
/// wait until it pays.
///
/// Trade-offs stated in the code, not hidden:
/// * The loser's bond goes to the winner; the stake is a deterrent, not insurance (the same stance as v16).
/// * If the verifier accepts both transitions or neither, `decide` reverts `Undecidable` and no money moves; if nobody
///   settles before the deadline, each side gets its own bond back. Accepting both means the verifier is not exact (two
///   different successors of one state). Accepting neither does not: an exact verifier refuses both when both sides are
///   wrong at that step or the shared state has no successor (correction prompted by PQ-0224 section 6.5, item 5).
/// * Every proven state is published in a `StateShown` event, so anyone can settle a converged game from the logs. The
///   one exception is the respondent's state 0, which `answer` accepts only if it is the challenger's (already shown).
/// * The claim's terms (`startHash`, `outputHash`, `steps`) are chosen by the challenger. The game checks every move
///   against them, but only an integration can check them against the job and the receipt; until then a claim on wrong
///   terms is one the respondent cannot answer.
/// * Every state either side proves is at most `maxStateBytes` long (`StateTooLarge`), so `decide`, which carries three
///   of them, has a bounded size. A deployment sets the cap at least as large as the runtime's largest state (see the
///   hypotheses above) and small enough that such a `decide`, and the verifier's run on it, fits a transaction. Without
///   it a side could reveal, through a contract and so without paying for the bytes as calldata, a state too large for
///   any `decide` to carry, and force the refund (review r4.2, finding R42-1).
/// * Time (v21 D16, PQ-0294 Design C). Every move has an ordinary deadline: `answerWindow` after the claim opens,
///   `turnWindow` after the previous move, and `decisionWindow` after the game converges. Each side also has its own
///   overtime reserve for the claim (`respondentOvertime`, `challengerOvertime`), set when it opens and never refilled.
///   A move after its ordinary deadline is accepted up to that deadline plus the moving side's remaining reserve, and
///   spends exactly its lateness from that reserve; a move in time spends nothing, and the other side's moves never
///   touch it. `decide` may run until the converged deadline plus the larger remaining reserve, which nobody spends.
///   So every deadline of a claim lies at most `maxDuration(steps)` after its opening. A timeout records only that an
///   admissible move was missing (`cause`), never why: the contract cannot tell a censored move from one never sent.
/// * A live dispute locks both bonds; there is one dispute per `claimId` and a decided one cannot be reopened.
/// * Prefix claims (v22 M2). `openPrefix` is `open` for a claim that the respondent's trace is final before the receipt's
///   `steps`: the challenger proves a final state at its index `h >= 1` against its own root (of the receipt's length), the
///   respondent proves its own state at `h` at `answer`, and if that state is final the respondent loses at once
///   (`CAUSE_PADDED`) without a bisection. `isFinal` is therefore read from the verifier, which must then be an
///   `ITraceSpec`; an output claim never calls it. The bisection, `decide`, `forfeit` and the clock are unchanged
///   (METERED-TRACE-NOTE §2, §4; §7 review dispositions).
/// * Payouts are pushed to the parties. A token that refuses a recipient (a blocklist) blocks that exit until it stops
///   refusing, and the converged refund pays both sides in one transaction, so one refused side holds up the other's
///   refund too. An integration that must not depend on the token's goodwill holds both seats itself and credits the
///   parties.
contract DisputeBisection {
    // ---- types -----------------------------------------------------------------------------------------------------
    struct Claim {
        address challenger;
        address respondent;
        bytes32 rootChallenger;
        bytes32 rootRespondent;
        bytes32 startHash; // keccak256 of state 0, the input both traces start from (term chosen by the challenger)
        bytes32 outputHash; // keccak256 of the respondent's state `steps`, the disputed output (term chosen by the challenger)
        bytes32 loHash; // keccak256 of the state both roots hold at `lo`
        bytes32 hiChallenger; // keccak256 of the challenger's state at `hi`
        bytes32 hiRespondent; // keccak256 of the respondent's state at `hi`; differs from `hiChallenger`
        bytes32 midRespondent; // keccak256 of the respondent's proven state at the current midpoint (meaningful at turn 1)
        uint32 lo; // the highest state index both roots agree on
        uint32 hi; // the lowest state index they still disagree on; hi == lo + 1 ends the bisection
        uint32 steps; // number of transitions in the trace (states are 0 .. steps)
        uint64 deadline; // the ordinary deadline of the current move; the hard one adds a reserve (`deadlineOf`)
        uint32 respondentReserve; // the respondent's overtime still unspent (v21 D16)
        uint32 challengerReserve; // the challenger's overtime still unspent (v21 D16)
        uint256 bond; // each side stakes the same amount
        uint8 turn; // 0 = respondent reveals its midpoint state, 1 = challenger reveals its own
        uint8 stage; // 1 = opened, 2 = bisecting, 3 = finished
        address winner; // zero after a refund (`Unresolved`)
        uint8 cause; // why the claim ended: one of the CAUSE_ constants, CAUSE_NONE while it is live (v21 D16)
        bool prefix; // v22 M2: a prefix claim (packs beside `cause`): the terminal index is `steps = h < the receipt's
            // steps`, `outputHash` is zero and the respondent's state at `h` is read at `answer`, not at open
    }

    /// @notice A state and its inclusion path. The leaf is `keccak256(uint32 index || state)`; the index is supplied by
    /// the contract, never by the caller.
    struct StateProof {
        bytes state;
        bytes32[] path;
    }

    /// @notice The game's clock (v21 D16), fixed at construction. Windows are ordinary deadlines; each overtime is one
    /// side's reserve per claim. `decisionWindow` is at least `turnWindow`. Zero overtime gives r18's timing exactly
    /// when `decisionWindow == turnWindow`.
    struct Timing {
        uint32 answerWindow;
        uint32 turnWindow;
        uint32 decisionWindow;
        uint32 respondentOvertime;
        uint32 challengerOvertime;
    }

    // ---- causes (v21 D16, PQ-0294 RE-12): why a claim ended; a timeout asserts nothing about censorship or truth -------
    uint8 public constant CAUSE_NONE = 0;
    uint8 public constant CAUSE_STEP = 1; // `decide`: the one-step verifier accepted exactly one side's transition
    uint8 public constant CAUSE_ANSWER_TIMEOUT = 2; // never answered
    uint8 public constant CAUSE_RESPONDENT_TIMEOUT = 3; // the respondent missed a reveal
    uint8 public constant CAUSE_CHALLENGER_TIMEOUT = 4; // the challenger missed a reveal
    uint8 public constant CAUSE_NO_DECISION = 5; // converged, and nobody decided in time (no winner)
    /// @dev v22 M2: the respondent of a prefix claim proved that its committed trace is final at index `h < steps`, so
    /// `steps` was padded (or the trace is wrong). It loses at once, at `answer`, without a bisection. The cause is a
    /// fact about the proved prefix only: it does not adjudicate the receipt's output (METERED-TRACE-NOTE §7, R2c).
    uint8 public constant CAUSE_PADDED = 6;

    // ---- storage ---------------------------------------------------------------------------------------------------
    IStepVerifier public immutable verifier;
    IDisputeToken public immutable token;
    uint32 public immutable answerWindow; // the respondent's ordinary time to answer an opened claim
    uint32 public immutable turnWindow; // a party's ordinary time for its move in a round
    uint32 public immutable decisionWindow; // the ordinary time to decide a converged game, at least `turnWindow`
    uint32 public immutable respondentOvertime; // the respondent's reserve per claim, never refilled
    uint32 public immutable challengerOvertime; // the challenger's reserve per claim, never refilled
    uint256 public immutable maxStateBytes; // the longest state either side may prove; `decide` carries three

    /// @dev The only address that may open claims (v17: the `ReceiptDispute` that derives every claim's terms), or zero for
    /// anyone. An integration that derives claim ids needs it: otherwise anyone could occupy a derived id first.
    address public immutable opener;

    mapping(bytes32 => Claim) private _claims;

    // ---- errors ----------------------------------------------------------------------------------------------------
    error ZeroAddress();
    error ZeroWindow();
    error DecisionWindowTooShort(uint32 decisionWindow, uint32 turnWindow);
    error ZeroStateSize();
    error StateTooLarge(uint256 length, uint256 max);
    error NotOpener(address caller);
    error UnknownClaim(bytes32 claimId);
    error ClaimExists(bytes32 claimId);
    error AlreadyDecided(bytes32 claimId);
    error BadStage(bytes32 claimId, uint8 stage);
    error NotParty(address caller);
    error NotYourTurn(bytes32 claimId, uint8 turn);
    error DeadlinePassed(bytes32 claimId, uint64 deadline);
    error DeadlineNotPassed(bytes32 claimId, uint64 deadline);
    error BadTrace(uint32 steps);
    error ZeroBond();
    error BondTooLarge(uint256 bond);
    error SameOutput(bytes32 outputHash);
    /// @dev v22 M2: a prefix claim's challenger proved a state at `h` that its specification does not call final.
    error NotFinal(bytes32 claimId);
    error StartMismatch(bytes32 claimId);
    error OutputMismatch(bytes32 claimId);
    error Converged(uint32 lo, uint32 hi);
    error NotConverged(uint32 lo, uint32 hi);
    error SameParty(address who);
    error ProofMismatch(address party, uint32 index);
    error StateMismatch(address party, uint32 index);
    error Undecidable(bool bothValid);
    error TransferFailed(address to, uint256 amount);
    error TokenMisbehaved();

    // ---- events ----------------------------------------------------------------------------------------------------
    event ClaimOpened(bytes32 indexed claimId, address indexed challenger, address indexed respondent, bytes32 startHash, bytes32 outputHash, uint32 steps, uint256 bond);
    event ClaimAnswered(bytes32 indexed claimId, bytes32 rootRespondent);
    /// Every state a party proves against its root, with its index (except the respondent's state 0, equal by hash to the
    /// challenger's): `decide` needs the opponent's bytes, and a reveal made through a contract would otherwise leave them
    /// only in an internal call.
    event StateShown(bytes32 indexed claimId, address indexed party, uint32 index, bytes state);
    event IntervalNarrowed(bytes32 indexed claimId, uint32 lo, uint32 hi, bool agreed);
    /// The two flags are the verifier's verdicts on the winner's and the loser's transition at `lo`. A claim ended by
    /// `CAUSE_PADDED` judged no transition at all (the respondent proved its trace final at `h`): both flags are false there,
    /// and the `cause` says why.
    event ClaimDecided(bytes32 indexed claimId, address indexed winner, uint32 index, bool challengerStepValid, bool respondentStepValid);
    /// `loser` is the side whose deadline passed. For a claim never answered that is the respondent, which staked nothing:
    /// the challenger gets only its own bond back.
    event Forfeited(bytes32 indexed claimId, address indexed loser, address indexed winner);
    event Unresolved(bytes32 indexed claimId);

    constructor(IStepVerifier verifier_, IDisputeToken token_, Timing memory timing_, uint256 maxStateBytes_, address opener_) {
        if (address(verifier_) == address(0) || address(token_) == address(0)) revert ZeroAddress();
        if (timing_.answerWindow == 0 || timing_.turnWindow == 0) revert ZeroWindow();
        if (timing_.decisionWindow < timing_.turnWindow) {
            revert DecisionWindowTooShort(timing_.decisionWindow, timing_.turnWindow);
        }
        if (maxStateBytes_ == 0) revert ZeroStateSize();
        verifier = verifier_;
        token = token_;
        answerWindow = timing_.answerWindow;
        turnWindow = timing_.turnWindow;
        decisionWindow = timing_.decisionWindow;
        respondentOvertime = timing_.respondentOvertime;
        challengerOvertime = timing_.challengerOvertime;
        maxStateBytes = maxStateBytes_;
        opener = opener_;
    }

    // ---- flow ------------------------------------------------------------------------------------------------------

    /// @notice Open a dispute. The challenger names the respondent and the disputed output (`outputHash`, the hash of the
    /// respondent's state `steps`), proves its own states 0 and `steps` against its root, and stakes the bond. Its own
    /// output must differ from the disputed one: a challenger that agrees with the output has nothing to dispute.
    function open(
        bytes32 claimId,
        address respondent,
        bytes32 rootChallenger,
        bytes32 outputHash,
        uint32 steps,
        uint256 bond,
        StateProof calldata first,
        StateProof calldata last
    ) external {
        if (opener != address(0) && msg.sender != opener) revert NotOpener(msg.sender);
        Claim storage c = _claims[claimId];
        if (c.stage != 0) revert ClaimExists(claimId);
        if (steps < 1) revert BadTrace(steps);
        if (respondent == address(0) || respondent == msg.sender) revert SameParty(respondent);
        if (bond == 0) revert ZeroBond();
        if (bond > type(uint256).max / 2) revert BondTooLarge(bond);
        if (!_proves(rootChallenger, first, 0)) revert ProofMismatch(msg.sender, 0);
        if (!_proves(rootChallenger, last, steps)) revert ProofMismatch(msg.sender, steps);
        bytes32 lastHash = keccak256(last.state);
        if (lastHash == outputHash) revert SameOutput(outputHash);
        emit StateShown(claimId, msg.sender, 0, first.state);
        emit StateShown(claimId, msg.sender, steps, last.state);
        // Effects before the token call: a reentrant `open` of the same id sees stage 1 and reverts `ClaimExists`.
        c.challenger = msg.sender;
        c.respondent = respondent;
        c.rootChallenger = rootChallenger;
        c.startHash = keccak256(first.state);
        c.outputHash = outputHash;
        c.loHash = c.startHash;
        c.hiChallenger = lastHash;
        c.hiRespondent = outputHash;
        c.hi = steps;
        c.steps = steps;
        c.bond = bond;
        c.stage = 1;
        c.deadline = uint64(block.timestamp) + answerWindow;
        c.respondentReserve = respondentOvertime;
        c.challengerReserve = challengerOvertime;
        emit ClaimOpened(claimId, msg.sender, respondent, c.startHash, outputHash, steps, bond);
        _pull(msg.sender, bond);
    }

    /// @notice v22 M2: open a claim that the respondent's trace is final before the receipt's `steps`. The challenger names
    /// an index `h >= 1`, its own root (of the receipt's length, so a seat's checkpoint index and the D14 payout are
    /// unchanged), proves its states 0 and `h` against it, and the state at `h` must be final under the specification
    /// (`ITraceSpec.isFinal`); a malformed state is not final there. There is no output term: `outputHash` is zero and no
    /// `SameOutput` check applies, because the two roots may even be equal (the respondent's trace may be the true run
    /// padded). The bond, the events and the deadlines are `open`'s. `h < receipt.steps` is the integration's check
    /// (`ReceiptDispute.challengePrefix`), which is the only caller that knows the receipt's own steps.
    function openPrefix(
        bytes32 claimId,
        address respondent,
        bytes32 rootChallenger,
        uint32 h,
        uint256 bond,
        StateProof calldata first,
        StateProof calldata atH
    ) external {
        if (opener != address(0) && msg.sender != opener) revert NotOpener(msg.sender);
        Claim storage c = _claims[claimId];
        if (c.stage != 0) revert ClaimExists(claimId);
        // h >= 1: index 0 is the claim's input, which no trace can have ended in (review R1)
        if (h < 1) revert BadTrace(h);
        if (respondent == address(0) || respondent == msg.sender) revert SameParty(respondent);
        if (bond == 0) revert ZeroBond();
        if (bond > type(uint256).max / 2) revert BondTooLarge(bond);
        if (!_proves(rootChallenger, first, 0)) revert ProofMismatch(msg.sender, 0);
        if (!_proves(rootChallenger, atH, h)) revert ProofMismatch(msg.sender, h);
        if (!ITraceSpec(address(verifier)).isFinal(atH.state)) revert NotFinal(claimId);
        bytes32 lastHash = keccak256(atH.state);
        emit StateShown(claimId, msg.sender, 0, first.state);
        emit StateShown(claimId, msg.sender, h, atH.state);
        // Effects before the token call: a reentrant `openPrefix` of the same id sees stage 1 and reverts `ClaimExists`.
        c.challenger = msg.sender;
        c.respondent = respondent;
        c.rootChallenger = rootChallenger;
        c.startHash = keccak256(first.state);
        c.outputHash = 0;
        c.loHash = c.startHash;
        c.hiChallenger = lastHash;
        c.hi = h;
        c.steps = h;
        c.bond = bond;
        c.stage = 1;
        c.prefix = true;
        c.deadline = uint64(block.timestamp) + answerWindow;
        c.respondentReserve = respondentOvertime;
        c.challengerReserve = challengerOvertime;
        emit ClaimOpened(claimId, msg.sender, respondent, c.startHash, 0, h, bond);
        _pull(msg.sender, bond);
    }

    /// @notice The respondent answers with its own root, proves that its trace starts from the claim's input, matches the
    /// bond and, for an output claim, ends in the disputed output. For a prefix claim (v22 M2) it proves its states 0 and
    /// `h` instead, and if its state at `h` is final it loses at once: `steps` was padded (or the trace is wrong), the cause
    /// is `CAUSE_PADDED`, both bonds go to the challenger and the game ends at index `h`; otherwise the two states at `h`
    /// differ (exactly one is final) and the game goes on as for an output claim. A respondent that never answers concedes
    /// the claim: anyone may call `forfeit` once the answer window and the respondent's reserve have passed, which returns
    /// the challenger's bond (and, through the integration, voids the receipt: silence is not a way out, §7 R2d).
    function answer(bytes32 claimId, bytes32 rootRespondent, StateProof calldata first, StateProof calldata last) external {
        Claim storage c = _claims[claimId];
        if (c.stage == 0) revert UnknownClaim(claimId);
        if (c.stage != 1) revert BadStage(claimId, c.stage);
        if (msg.sender != c.respondent) revert NotParty(msg.sender);
        uint32 left = _spend(claimId, c.deadline, c.respondentReserve);
        if (!_proves(rootRespondent, first, 0)) revert ProofMismatch(msg.sender, 0);
        if (!_proves(rootRespondent, last, c.steps)) revert ProofMismatch(msg.sender, c.steps);
        if (keccak256(first.state) != c.startHash) revert StartMismatch(claimId);
        emit StateShown(claimId, msg.sender, c.steps, last.state);
        // Effects before the token call: a reentrant `answer` sees stage 2 or 3 and reverts `BadStage`/`AlreadyDecided`.
        c.rootRespondent = rootRespondent;
        c.respondentReserve = left;
        if (c.prefix) {
            if (ITraceSpec(address(verifier)).isFinal(last.state)) {
                c.stage = 3;
                c.winner = c.challenger;
                c.cause = CAUSE_PADDED;
                emit ClaimDecided(claimId, c.challenger, c.steps, false, false);
                _pull(msg.sender, c.bond);
                _pay(c.challenger, c.bond * 2);
                return;
            }
            // the two states at `h` differ (exactly one is final): `hiRespondent` is the hash the respondent just proved
            c.hiRespondent = keccak256(last.state);
        } else if (keccak256(last.state) != c.outputHash) revert OutputMismatch(claimId);
        c.stage = 2;
        // a one-step trace is converged as soon as it is answered: the next move is `decide`
        c.deadline = uint64(block.timestamp) + (c.steps == 1 ? decisionWindow : turnWindow);
        emit ClaimAnswered(claimId, rootRespondent);
        _pull(msg.sender, c.bond);
    }

    /// @notice The respondent reveals its state at the midpoint of the current interval, proven against its own root.
    /// Refused once the interval is a single transition: the game is then settled by `decide`, not by more reveals.
    function revealRespondent(bytes32 claimId, StateProof calldata mid) external {
        Claim storage c = _claims[claimId];
        _requireBisecting(c, claimId);
        if (msg.sender != c.respondent) revert NotParty(msg.sender);
        if (c.turn != 0) revert NotYourTurn(claimId, c.turn);
        if (c.hi - c.lo < 2) revert Converged(c.lo, c.hi);
        uint32 left = _spend(claimId, c.deadline, c.respondentReserve);
        uint32 m = _mid(c);
        if (!_proves(c.rootRespondent, mid, m)) revert ProofMismatch(msg.sender, m);
        c.midRespondent = keccak256(mid.state);
        c.turn = 1;
        c.respondentReserve = left;
        c.deadline = uint64(block.timestamp) + turnWindow;
        emit StateShown(claimId, msg.sender, m, mid.state);
    }

    /// @notice The challenger reveals its own state at the same midpoint, proven against its own root, and the contract
    /// narrows the interval: equal states move `lo` up (both roots hold that state), different ones move `hi` down (each
    /// root holds its own, and they differ). Turn 1 is reached only from a respondent reveal on an interval of two or more
    /// transitions, and nothing narrows it in between, so the midpoint here lies strictly inside `(lo, hi)`.
    function revealChallenger(bytes32 claimId, StateProof calldata mid) external {
        Claim storage c = _claims[claimId];
        _requireBisecting(c, claimId);
        if (msg.sender != c.challenger) revert NotParty(msg.sender);
        if (c.turn != 1) revert NotYourTurn(claimId, c.turn);
        uint32 left = _spend(claimId, c.deadline, c.challengerReserve);
        uint32 m = _mid(c);
        if (!_proves(c.rootChallenger, mid, m)) revert ProofMismatch(msg.sender, m);
        bytes32 h = keccak256(mid.state);
        bool agreed = h == c.midRespondent;
        if (agreed) {
            c.lo = m;
            c.loHash = h;
        } else {
            c.hi = m;
            c.hiChallenger = h;
            c.hiRespondent = c.midRespondent;
        }
        c.turn = 0;
        c.challengerReserve = left;
        // converged: the next move is `decide`, with its own window; otherwise the respondent's next reveal
        c.deadline = uint64(block.timestamp) + (c.hi - c.lo == 1 ? decisionWindow : turnWindow);
        emit StateShown(claimId, msg.sender, m, mid.state);
        emit IntervalNarrowed(claimId, c.lo, c.hi, agreed);
    }

    /// @notice Decide the last remaining transition. The caller supplies the shared state at `lo` and each side's state at
    /// `hi`; all three were proven against the roots when they were revealed, so here they are checked by hash. The
    /// verifier is asked about both transitions out of the shared state. Exactly one valid transition wins the dispute;
    /// two or zero revert `Undecidable` and move nothing. Callable by anyone: the winner cannot be chosen by the caller,
    /// so a third party settling a converged game cannot change the outcome, and a losing side cannot block settlement.
    /// Accepted until the converged deadline plus the larger remaining reserve (v21 D16); it spends neither reserve.
    function decide(bytes32 claimId, bytes calldata stateLo, bytes calldata stateHiChallenger, bytes calldata stateHiRespondent) external {
        Claim storage c = _claims[claimId];
        _requireBisecting(c, claimId);
        if (c.hi - c.lo != 1) revert NotConverged(c.lo, c.hi);
        uint256 hard = _hard(c);
        if (block.timestamp > hard) revert DeadlinePassed(claimId, uint64(hard));
        if (keccak256(stateLo) != c.loHash) revert StateMismatch(address(0), c.lo);
        if (keccak256(stateHiChallenger) != c.hiChallenger) revert StateMismatch(c.challenger, c.hi);
        if (keccak256(stateHiRespondent) != c.hiRespondent) revert StateMismatch(c.respondent, c.hi);
        bool challengerStepValid = verifier.verifyStep(c.lo, stateLo, stateHiChallenger);
        bool respondentStepValid = verifier.verifyStep(c.lo, stateLo, stateHiRespondent);
        if (challengerStepValid == respondentStepValid) revert Undecidable(challengerStepValid);
        address winner = challengerStepValid ? c.challenger : c.respondent;
        c.stage = 3;
        c.winner = winner;
        c.cause = CAUSE_STEP;
        emit ClaimDecided(claimId, winner, c.lo, challengerStepValid, respondentStepValid);
        _pay(winner, c.bond * 2);
    }

    /// @notice After a missed hard deadline (the ordinary one plus the reserve that move could still use, `deadlineOf`).
    /// Callable by anyone, so a stuck opponent cannot freeze the other's bond forever (with a token that pays every
    /// recipient: see the trade-offs above). The cause records which move was missing, not why.
    /// * Never answered: the challenger gets its own bond back and the claim stands as unanswered (winner = challenger).
    /// * Mid-bisection: the side whose turn it was loses its bond to the other.
    /// * Converged but not decided in time (including a verifier that could not decide): each side gets its own bond
    ///   back and there is no winner, because nobody proved anything.
    function forfeit(bytes32 claimId) external {
        Claim storage c = _claims[claimId];
        if (c.stage == 0) revert UnknownClaim(claimId);
        if (c.stage == 3) revert AlreadyDecided(claimId);
        uint256 hard = _hard(c);
        if (block.timestamp <= hard) revert DeadlineNotPassed(claimId, uint64(hard));
        if (c.stage == 1) {
            c.stage = 3;
            c.winner = c.challenger;
            c.cause = CAUSE_ANSWER_TIMEOUT;
            emit Forfeited(claimId, c.respondent, c.challenger);
            _pay(c.challenger, c.bond);
        } else if (c.hi - c.lo == 1) {
            c.stage = 3;
            c.cause = CAUSE_NO_DECISION;
            emit Unresolved(claimId);
            _pay(c.challenger, c.bond);
            _pay(c.respondent, c.bond);
        } else {
            address loser = c.turn == 0 ? c.respondent : c.challenger;
            address winner = loser == c.respondent ? c.challenger : c.respondent;
            c.stage = 3;
            c.winner = winner;
            c.cause = loser == c.respondent ? CAUSE_RESPONDENT_TIMEOUT : CAUSE_CHALLENGER_TIMEOUT;
            emit Forfeited(claimId, loser, winner);
            _pay(winner, c.bond * 2);
        }
    }

    // ---- views -----------------------------------------------------------------------------------------------------

    function claimOf(bytes32 claimId) external view returns (Claim memory) {
        return _claims[claimId];
    }

    function midOf(bytes32 claimId) external view returns (uint32) {
        return _mid(_claims[claimId]);
    }

    /// @notice How a claim ended (v21 D16): its stage (3 = finished), its winner (zero for no winner) and its cause.
    function outcomeOf(bytes32 claimId) external view returns (uint8 stage, address winner, uint8 cause) {
        Claim storage c = _claims[claimId];
        return (c.stage, c.winner, c.cause);
    }

    /// @notice The last second at which the current move of a live claim is accepted: its ordinary deadline plus the
    /// moving side's remaining reserve, or plus the larger reserve once the game has converged (v21 D16). `forfeit` is
    /// possible from the second after it.
    function deadlineOf(bytes32 claimId) external view returns (uint256) {
        Claim storage c = _claims[claimId];
        if (c.stage == 0) revert UnknownClaim(claimId);
        if (c.stage == 3) revert AlreadyDecided(claimId);
        return _hard(c);
    }

    /// @notice The longest a claim over `steps` transitions can stay open: every deadline it can ever have lies at most
    /// this many seconds after its opening (v21 D16, PQ-0294 claim C2). Answer window, `2 * ceil(log2(steps))` turn
    /// windows, the decision window, and both reserves: a side's late moves and the decision's grace together never
    /// exceed its reserve plus the other's, since the decision may use only the larger of what is left.
    function maxDuration(uint32 steps) public view returns (uint64) {
        uint64 rounds;
        for (uint256 v = 1; v < steps; v <<= 1) ++rounds;
        return uint64(answerWindow) + 2 * rounds * uint64(turnWindow) + uint64(decisionWindow)
            + uint64(respondentOvertime) + uint64(challengerOvertime);
    }

    // ---- internals -------------------------------------------------------------------------------------------------

    function _requireBisecting(Claim storage c, bytes32 claimId) private view {
        if (c.stage == 0) revert UnknownClaim(claimId);
        if (c.stage != 2) revert BadStage(claimId, c.stage);
    }

    function _mid(Claim storage c) private view returns (uint32) {
        return c.lo + (c.hi - c.lo) / 2;
    }

    /// @dev The hard deadline of a live claim's current move. Stage 1 and a respondent's turn use the respondent's
    /// reserve, a challenger's turn the challenger's; a converged game (stage 2, one transition left) the larger one,
    /// which `decide` never spends. Turn 1 is never converged (see `revealChallenger`).
    function _hard(Claim storage c) private view returns (uint256) {
        uint32 r = c.respondentReserve;
        uint32 x = c.challengerReserve;
        if (c.stage == 2 && c.hi - c.lo == 1) return uint256(c.deadline) + (r > x ? r : x);
        return uint256(c.deadline) + (c.turn == 0 ? r : x);
    }

    /// @dev A move by the side holding `reserve` against ordinary deadline `d`: refused after `d + reserve`, otherwise
    /// the reserve that remains, less exactly the move's lateness (a move by `d` spends nothing).
    function _spend(bytes32 claimId, uint64 d, uint32 reserve) private view returns (uint32) {
        uint256 hard = uint256(d) + reserve;
        if (block.timestamp > hard) revert DeadlinePassed(claimId, uint64(hard));
        return block.timestamp > d ? reserve - uint32(block.timestamp - d) : reserve;
    }

    /// @dev The leaf binds the index as well as the bytes, so a proof cannot be moved to another position even in a tree
    /// whose sibling chain happens to repeat. A dishonest tree may still hold several leaves for one index; the invariant
    /// above does not depend on it holding only one.
    function _leaf(uint32 index, bytes calldata state) private pure returns (bytes32) {
        return keccak256(abi.encodePacked(index, state));
    }

    /// @dev Every state either side shows passes here (`open`, `answer`, both reveals), so the cap holds for all of them,
    /// and for the three `decide` takes, which must hash to states proven here.
    function _proves(bytes32 root, StateProof calldata p, uint32 index) private view returns (bool) {
        if (p.state.length > maxStateBytes) revert StateTooLarge(p.state.length, maxStateBytes);
        return Merkle.verify(p.path, root, _leaf(index, p.state));
    }

    /// @dev The ERC-20 return rule of OpenZeppelin's SafeERC20: no return data, or a first word equal to 1 (longer return
    /// data is read by its first word). Anything else (false, a return shorter than a word, a dirty word such as 2, a
    /// revert) is a refusal and is named, not left to a decoding revert. The balance check that follows catches a token
    /// that reports success and moves the wrong amount; a token address with no code fails at the first balance read,
    /// before any transfer.
    function _pull(address from, uint256 amount) private {
        uint256 before = token.balanceOf(address(this));
        (bool ok, bytes memory ret) = address(token).call(
            abi.encodeWithSelector(IDisputeToken.transferFrom.selector, from, address(this), amount)
        );
        if (!ok || (ret.length != 0 && (ret.length < 32 || abi.decode(ret, (uint256)) != 1))) revert TransferFailed(from, amount);
        if (token.balanceOf(address(this)) != before + amount) revert TokenMisbehaved();
    }

    function _pay(address to, uint256 amount) private {
        uint256 before = token.balanceOf(address(this));
        (bool ok, bytes memory ret) = address(token).call(abi.encodeWithSelector(IDisputeToken.transfer.selector, to, amount));
        if (!ok || (ret.length != 0 && (ret.length < 32 || abi.decode(ret, (uint256)) != 1))) revert TransferFailed(to, amount);
        if (token.balanceOf(address(this)) != before - amount) revert TokenMisbehaved();
    }
}

interface IDisputeToken {
    function balanceOf(address who) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}
