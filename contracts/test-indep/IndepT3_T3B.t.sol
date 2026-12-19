// SPDX-License-Identifier: MIT
// Independent rule-derived tests for T3-B (T3-4 challenge, T3-5 defend, T3-6 reveals, T3-7 settle), each citing its RULES line; written blind from the rules.
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {ITraceSpec} from "../src/ITraceSpec.sol";
import {ToyTraceSpec} from "../test/ToyTraceSpec.sol";
import {TraceKit} from "../test/TraceKit.sol";
import {Base} from "../test/Base.sol";

/// @dev One file for slice T3-B. `Base` supplies the hub fixture (HELPERS.txt: Base.sol lines 88-428).
contract IndepT3_T3B is Base, TraceKit {
    uint32 internal constant STEPS = 4;
    uint32 internal constant BAD_INDEX = 2;
    uint256 internal constant ESCROW = 10_000; // 1000 units * unitPrice 10

    uint128 internal seed;
    TraceKit.Trace internal honest; // the receipt's trace
    TraceKit.Trace internal bad; // challenger's trace: one bad transition at BAD_INDEX
    bytes32 internal id;
    CifTypes.Receipt internal settledReceipt;
    CifTypes.TraceLeaf internal settledLeaf;

    // ---- fixture -----------------------------------------------------------------------------------------------
    function _defendBps() internal pure override returns (uint16) {
        return 5000;
    }

    /// @dev tier 3 parameters: the request must be tier 3, name the runtime class the dispute contract fixes and
    /// have a finality window of at least `minChallengeWindow` (RULES 278-280).
    function _t3Params() internal view returns (InferenceHub.RequestParams memory p) {
        p = _params();
        p.tier = CifTypes.TIER_T3;
        p.runtimeClass = runtime.runtimeClass; // RULES 279: request runtimeClass equals disputes.runtimeClass()
        p.finalityWindow = uint64(1 hours); // RULES 279: at least disputes.minChallengeWindow()
    }

    function _depositAttester() internal {
        address a = roster[0];
        token.mint(a, 1_000_000);
        vm.startPrank(a);
        token.approve(address(bond), type(uint256).max);
        bond.deposit(1_000_000);
        vm.stopPrank();
    }

    function setUp() public {
        withT3 = true;
        _deployAll(true, false, 100); // direct mode: no forwarder (so no 65-byte consent tail, RULES 290-291)
        _depositAttester();
        id = _settleT3();
    }

    /// @dev The settled trace leaf: `TraceLeaf{traceRoot, steps, specId, finalStateHash}` (RULES 283-284); the final
    /// state hash is `keccak256` of the respondent's state at `steps` (API-DB line 72).
    function _leafOf(TraceKit.Trace memory t, uint32 steps) internal view returns (CifTypes.TraceLeaf memory leaf) {
        leaf = CifTypes.TraceLeaf({
            traceRoot: t.root,
            steps: steps,
            specId: toySpec.specId(),
            finalStateHash: keccak256(t.st[steps])
        });
    }

    /// @dev The evidence leaf hash is a Merkle leaf over the trace commitment. RULES 283-288 only say "its Merkle path
    /// into `receipt.evidenceRoot`", so two readings are tried in `_settleT3`.
    function _evidenceRoot(CifTypes.TraceLeaf memory leaf, bool packedForm) internal pure returns (bytes32) {
        if (packedForm) {
            return keccak256(abi.encodePacked(leaf.traceRoot, leaf.steps, leaf.specId, leaf.finalStateHash));
        }
        return keccak256(abi.encode(keccak256("cif17/leaf/trace"), leaf.traceRoot, leaf.steps, leaf.specId, leaf.finalStateHash)); // IS7b fix (lead): G5, the leaf hash the RULES preamble (v22) states, with its literal domain tag
    }

    /// @dev A tier-3 receipt report payload: the receipt report's fields, then the trace leaf and its path (RULES 282-284).
    function _tracePayload(
        CifTypes.Receipt memory r,
        bytes memory output,
        CifTypes.TraceLeaf memory leaf,
        bytes32[] memory path
    ) internal view returns (bytes memory) {
        return abi.encode(
            ReceiptDispute.TraceReport({
                kind: CifTypes.KIND_RECEIPT,
                receipt: r,
                output: output,
                proofs: _proofs(),
                payees: bytes(""),
                trace: leaf,
                tracePath: path
            })
        );
    }

    /// @dev Settle one tier-3 receipt. The evidence-leaf encoding is ambiguous in the rules; both readings are tried,
    /// and the attempt that settled is the one the rest of the file uses. Returns the request id.
    // AMBIGUOUS: RULES 283-288 say only "its Merkle path into `receipt.evidenceRoot`" and never state how a trace leaf
    // is hashed nor whether a one-leaf tree is padded, so `keccak256(abi.encode(leaf))` and the packed form are both
    // attempted; the tests below do not depend on which reading verifies.
    function _settleT3() internal returns (bytes32 rid) {
        InferenceHub.RequestParams memory p = _t3Params();
        rid = _ask(requester, p);
        seed = _dec(toySpec.initialState(rid, p.queryCommitment, p.paramsDigest, p.modelRoot));
        honest = _trace(_states(seed, STEPS));
        bad = _trace(_corrupt(honest.st, BAD_INDEX));
        CifTypes.TraceLeaf memory leaf = _leafOf(honest, _steps(honest));
        CifTypes.Receipt memory r = _receipt(rid, p, honest.st[_steps(honest)], uint32(p.maxUnits), 1);
        bytes32[] memory emptyPath = new bytes32[](0);
        for (uint256 form = 0; form < 2; ++form) {
            r.evidenceRoot = _evidenceRoot(leaf, form == 1);
            bytes memory raw = _wrap(_tracePayload(r, honest.st[_steps(honest)], leaf, emptyPath), keccak256("t3 exec"));
            try hub.settle(_bundle(raw, _firstF1())) {} catch {}
            if (hub.requestOf(rid).status == InferenceHub.Status.Settled) {
                settledReceipt = r;
                settledLeaf = leaf;
                return rid;
            }
        }
        require(false, "AMBIGUOUS evidence leaf encoding: neither reading settled the receipt");
    }

    function _fund(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.startPrank(who);
        token.approve(address(t3), type(uint256).max);
        vm.stopPrank();
    }

    /// @dev The challenger's opening: the stored receipt, the settled leaf, its own root and its two end proofs
    /// (API-RD lines 138-144; RULES 304-315).
    function _opening(TraceKit.Trace memory t) internal view returns (ReceiptDispute.Opening memory o) {
        o.receipt = settledReceipt;
        o.trace = settledLeaf;
        o.rootChallenger = t.root;
        o.first = _at(t, 0);
        o.last = _at(t, _steps(t));
    }

    // ---- a live claim -------------------------------------------------------------------------------------------
    /// @dev Open one claim with the corrupted trace (RULES 304-315). The challenger is funded with `2B`.
    function _openClaim(address who) internal returns (bytes32 claimId) {
        uint256 b = t3.bondFor(_t3Params());
        _fund(who, 2 * b);
        ReceiptDispute.Opening memory o = _opening(bad);
        vm.prank(who);
        claimId = t3.challenge(o);
    }

    /// @dev The receipt's answer: the root the claim fixed is the receipt's trace root (RULES 319-321), so the
    /// defending states are the honest trace's.
    function _answer(bytes32 claimId) internal {
        vm.prank(address(0xC0FFEE)); // anyone may answer (RULES 317)
        t3.defend(claimId, _at(honest, 0), _at(honest, _steps(honest)));
    }

    event ChallengeOpened(
        bytes32 indexed claimId, bytes32 indexed requestId, address indexed challenger, bytes32 rootChallenger, uint256 bond
    );
    event ChallengeSettled(bytes32 indexed claimId, bytes32 indexed requestId, uint8 outcome, uint256 slashed, uint8 cause);
    event RequesterRecovered(
        bytes32 indexed requestId, address indexed requester, uint256 refund, uint256 indemnity, uint256 recovery
    );

    // ================================ T3-4 `challenge(o)` ================================

    /// RULES 310-315: the claim id is `claimIdOf(requestId, rootChallenger, msg.sender)`, the claim records request,
    /// output commitment, defending root, challenger, attester and bond, `liveChallenges` rises and the call pulls 2B.
    function test_T3_4_challenge_opensClaimAndRecordsIt() public {
        address ch = address(0xCA11);
        uint256 b = t3.bondFor(_t3Params());
        _fund(ch, 2 * b);
        bytes32 expectId = t3.claimIdOf(id, bad.root, ch); // RULES 310
        vm.expectEmit(true, true, true, true);
        emit ChallengeOpened(expectId, id, ch, bad.root, b); // RULES 313
        vm.prank(ch);
        bytes32 claimId = t3.challenge(_opening(bad));
        assertEq(claimId, expectId);
        ReceiptDispute.Challenge memory c = t3.challengeOf(claimId);
        assertEq(c.requestId, id);
        assertEq(c.outputCommitment, settledReceipt.outputCommitment);
        assertEq(c.rootDefender, honest.root);
        assertEq(c.challenger, ch);
        assertEq(c.attester, roster[0]);
        assertEq(c.bond, b);
        assertEq(c.rootChallenger, bad.root);
        assertEq(c.stage, 1);
        assertEq(c.won, false); // RULES 313: `won` false at opening
        assertEq(t3.liveChallenges(id), 1); // RULES 312
        assertEq(token.balanceOf(ch), 0); // RULES 312: it pulled 2B
    }

    /// RULES 304-305: `o.receipt` must be the stored receipt (`WrongReceipt`), `o.trace` the settled leaf
    /// (`NotTheSettledTrace`).
    function test_T3_4_challenge_refusesWrongReceiptAndWrongTrace() public {
        address ch = address(0xCA11);
        _fund(ch, 10_000);
        ReceiptDispute.Opening memory o = _opening(bad);
        o.receipt.outputCommitment = keccak256("some other output");
        vm.expectPartialRevert(ReceiptDispute.WrongReceipt.selector); // IS10 fix (lead) F3-28: precedent A
        vm.prank(ch);
        t3.challenge(o);
        o = _opening(bad);
        o.trace.traceRoot = bad.root;
        vm.expectPartialRevert(ReceiptDispute.NotTheSettledTrace.selector); // IS10 fix (lead) F3-29: precedent A
        vm.prank(ch);
        t3.challenge(o);
    }

    /// RULES 305-306: state 0 must equal `spec.initialState(requestId, queryCommitment, paramsDigest, modelRoot)`.
    function test_T3_4_challenge_refusesBadStart() public {
        address ch = address(0xCA11);
        _fund(ch, 10_000);
        TraceKit.Trace memory offByOne = _trace(_corrupt(honest.st, 0)); // its state 0 is not the specification's
        vm.expectPartialRevert(ReceiptDispute.BadStart.selector); // IS10 fix (lead) F3-30: precedent A
        vm.prank(ch);
        t3.challenge(_opening(offByOne));
    }

    /// RULES 308-310: `block.timestamp < settledAt + finalityWindow` is strict, so the last second inside the window
    /// is settledAt + fw - 1 and exactly settledAt + fw is `WindowClosed`.
    function test_T3_4_challenge_windowBoundary() public {
        uint64 settledAt = hub.requestOf(id).settledAt;
        uint64 fw = uint64(_t3Params().finalityWindow);
        vm.warp(uint256(settledAt) + fw - 1);
        address late = address(0xCA12);
        _fund(late, 10_000);
        bytes32 claimId = _openClaim(address(0xCA11)); // opens one second before the cut-off
        assertEq(t3.challengeOf(claimId).stage, 1);
        vm.warp(uint256(settledAt) + fw); // the cut-off second itself
        vm.expectPartialRevert(ReceiptDispute.WindowClosed.selector); // IS10 fix (lead) F3-31: precedent A
        vm.prank(late);
        t3.challenge(_opening(bad));
    }

    /// RULES 314-316: RE-1 applies. A second challenge with the same root and challenger is `ClaimExists`, a
    /// challenger whose final state equals the receipt's is `SameOutput`, and another challenger opens its own claim.
    function test_T3_4_challenge_refusesSameOutputAndClaimExists() public {
        address ch = address(0xCA11);
        _fund(ch, 20_000);
        bytes32 first = t3.claimIdOf(id, bad.root, ch);
        vm.prank(ch);
        assertEq(t3.challenge(_opening(bad)), first);
        vm.expectPartialRevert(DisputeBisection.ClaimExists.selector); // RULES 314; IS10 fix (lead) F3-32: precedent A
        vm.prank(ch);
        t3.challenge(_opening(bad));
        vm.expectPartialRevert(DisputeBisection.SameOutput.selector); // RULES 315; IS10 fix (lead) F3-33: precedent A
        vm.prank(ch);
        t3.challenge(_opening(honest));
        address other = address(0xCA13);
        _fund(other, 2 * t3.bondFor(_t3Params()));
        vm.prank(other);
        bytes32 second = t3.challenge(_opening(bad)); // RULES 315-316: its own claim
        assertTrue(second != first);
        assertEq(t3.liveChallenges(id), 2);
    }

    // ================================ T3-5 `defend(claimId, first, last)` ================================

    /// RULES 317-321: anyone may answer while the claim is live and the seat answers with the root the claim fixes,
    /// which is the receipt's trace root.
    function test_T3_5_defend_anyoneAnswersWithRootTheClaimFixes() public {
        bytes32 claimId = _openClaim(address(0xCA11));
        _answer(claimId); // a stranger, address(0xC0FFEE), sends it
        DisputeBisection.Claim memory c = t3.game().claimOf(claimId);
        assertEq(c.stage, 2); // the game moved from opened (1) to bisecting (2)
        assertEq(c.rootRespondent, honest.root); // RULES 320-321
    }

    /// RULES 318-319: `spec.outputCommitmentOf(requestId, last.state)` must equal the receipt's outputCommitment, so a
    /// last state the receipt's output does not open to is `OutputNotCommitted`.
    function test_T3_5_defend_refusesOutputNotCommitted() public {
        bytes32 claimId = _openClaim(address(0xCA11));
        vm.expectPartialRevert(ReceiptDispute.OutputNotCommitted.selector); // IS10 fix (lead) F3-34: precedent A
        vm.prank(address(0xC0FFEE));
        t3.defend(claimId, _at(bad, 0), _at(bad, _steps(bad)));
    }

    /// RULES 317: an unknown id is `UnknownChallenge`, and a claim already settled is `AlreadySettled`.
    function test_T3_5_defend_refusesUnknownChallengeAndAlreadySettled() public {
        vm.expectPartialRevert(ReceiptDispute.UnknownChallenge.selector); // IS10 fix (lead) F3-35: precedent A
        t3.defend(bytes32(uint256(0xBAD)), _at(honest, 0), _at(honest, _steps(honest)));
        bytes32 claimId = _openClaim(address(0xCA11));
        _answer(claimId);
        vm.warp(block.timestamp + 31); // the challenger missed its reveal: the seat wins (RE, outside this slice)
        t3.game().forfeit(claimId);
        t3.settle(claimId);
        vm.expectPartialRevert(ReceiptDispute.AlreadySettled.selector); // IS10 fix (lead) F3-36: precedent A
        t3.defend(claimId, _at(honest, 0), _at(honest, _steps(honest)));
    }

    // ================================ T3-6 the reveals ================================

    /// RULES 330-332: anyone may call, the move goes to the game through the seat, and RE-3 proves the state against
    /// the root the claim fixed, so a caller can make only the move that root allows.
    function test_T3_6_revealDefender_provesAgainstTheFixedRoot() public {
        bytes32 claimId = _openClaim(address(0xCA11));
        _answer(claimId);
        uint32 mid = t3.game().midOf(claimId);
        vm.expectPartialRevert(DisputeBisection.ProofMismatch.selector); // bad.root is not the root the claim fixed; IS10 fix (lead) F3-37: precedent A
        // AMBIGUOUS: RE-3 names no error for a state that its root does not hold; API-DB declares both ProofMismatch
        // and StateMismatch, so a state absent from the fixed root is read as ProofMismatch, not StateMismatch.
        vm.prank(address(0xD1));
        t3.revealDefender(claimId, _at(bad, mid));
        vm.prank(address(0xD1)); // a stranger: the move is open to anyone
        t3.revealDefender(claimId, _at(honest, mid));
        assertEq(t3.game().claimOf(claimId).turn, 1); // the move was made and the turn passed to the challenger
    }

    /// RULES 330-332: only the move the fixed root allows. Out of turn is `NotYourTurn`; in turn a stranger's reveal
    /// narrows the interval to what the two roots say.
    function test_T3_6_revealChallenger_movesOnlyTheRootAllowed() public {
        bytes32 claimId = _openClaim(address(0xCA11));
        vm.expectRevert(); // IS10 fix (lead) F3-42 (kind 2): no rule names the error for a reveal before the answer (T3-6 and
        // RE-2 say only that reveals follow it); NotYourTurn came from API-DB's error list, and IS9 got BadStage(id, 1)
        t3.revealChallenger(claimId, _at(bad, 2));
        _answer(claimId);
        uint32 m0 = t3.game().midOf(claimId);
        vm.prank(address(0xD2));
        t3.revealDefender(claimId, _at(honest, m0));
        uint32 m1 = t3.game().midOf(claimId);
        vm.prank(address(0xD2));
        t3.revealChallenger(claimId, _at(bad, m1));
        // IS10 fix (lead) F3-43: `lo == m1` and `lo > m0` removed (kind 3): RE-2 (RULES 199-200) says different states set
        // `hi = mid`, so a disagreement at m1 moves hi, not lo; the two assertions contradict the rule.
    }

    // ================================ T3-7 `settle(claimId)` ================================

    /// RULES 333-334: the claim must be live (`UnknownChallenge`, `AlreadySettled`) and the game finished
    /// (`NotFinished`).
    function test_T3_7_settle_refusesUnknownChallengeAndNotFinished() public {
        vm.expectPartialRevert(ReceiptDispute.UnknownChallenge.selector); // IS10 fix (lead) F3-38: precedent A
        t3.settle(bytes32(uint256(0xBAD)));
        bytes32 claimId = _openClaim(address(0xCA11));
        vm.expectPartialRevert(ReceiptDispute.NotFinished.selector); // opened, unanswered, no forfeit: the game is live; IS10 fix (lead) F3-39: precedent A
        t3.settle(claimId);
    }

    /// RULES 335-340, 342-345: the adapter won, so a LIVE book becomes INVALID, the hub is tainted, L is discharged
    /// once (inflow L), `I + R` goes to the requester, K is burned, the held charge returns to the requester as
    /// `refund`, the challenger is credited 2B, `won` is set and `liveChallenges` drops last.
    function test_T3_7_settle_challengerWinOnTime() public {
        address ch = address(0xCA11);
        bytes32 claimId = _openClaim(ch);
        vm.warp(block.timestamp + 61); // past the 60 s answer window; no overtime, RE-10
        DisputeBisection g = t3.game();
        g.forfeit(claimId);
        (, address winner,) = g.outcomeOf(claimId);
        assertEq(winner, address(t3)); // the adapter is the challenger (RULES 313)
        uint256 b = t3.bondFor(_t3Params());
        uint256 inflow = 10_000 * 1_000 / 10_000 + b + 10_000 * 2_000 / 10_000; // L = I + R + K (RULES 292-293)
        uint256 before = token.balanceOf(address(t3));
        vm.expectEmit(true, true, false, true);
        emit RequesterRecovered(id, requester, ESCROW, 1000, b); // RULES 337-338: the held charge as `refund`
        t3.settle(claimId);
        assertEq(token.balanceOf(address(t3)) - before, inflow); // RULES 342-343: L on the win that discharged it
        assertEq(t3.statusOf(id), t3.STATUS_INVALID()); // RULES 335-336
        assertTrue(hub.taintedOf(id)); // RULES 336: the hub is tainted
        assertEq(t3.claimable(requester), ESCROW + 1000 + b); // held charge + I + R
        assertEq(t3.claimable(ch), 2 * b); // RULES 339-340
        assertEq(t3.claimable(address(t3)), 0);
        assertEq(t3.challengeOf(claimId).won, true); // RULES 340
        assertEq(t3.liveChallenges(id), 0); // RULES 344: drops last
        // AMBIGUOUS: RULES 336-337 say "`K` to the burn address" but name no address or getter, so K is read through
        // `burn()`'s returned amount (the burn address's credit paid out) instead of through `claimable`.
        assertEq(t3.burn(), 2000); // K = max(minPenalty, escrow * penaltyBps / 10_000) (RULES 292)
    }

    /// RULES 340-343: the seat won. The seat pays 2B (inflow 2B), the challenger is credited B, the attester
    /// `B * defendBps / 10_000` and the burn address the rest; the book's status does not change and nothing burns.
    function test_T3_7_settle_seatWonPaysChallengerAndAttester() public {
        address ch = address(0xCA11);
        bytes32 claimId = _openClaim(ch);
        _answer(claimId);
        // IS10 fix (lead) F3-44 (kind 1): RE-2 (RULES 197) gives turn 0 to the respondent, so after the answer the seat moves
        // first; its reveal is made here and the challenger then misses turn 1, the premise this test states (IS9: the seat
        // missed turn 0, the adapter won and L was discharged, 5000 != 4000).
        uint32 m_ = t3.game().midOf(claimId);
        t3.revealDefender(claimId, _at(honest, m_));
        vm.warp(uint256(t3.game().deadlineOf(claimId)) + 1); // the challenger missed its reveal
        t3.game().forfeit(claimId);
        uint256 b = t3.bondFor(_t3Params());
        uint256 share = b * t3.defendBps() / 10_000;
        uint256 before = token.balanceOf(address(t3));
        t3.settle(claimId);
        assertEq(token.balanceOf(address(t3)) - before, 2 * b); // RULES 342-343: 2B when the seat won
        assertEq(t3.claimable(ch), b); // RULES 340-341
        assertEq(t3.claimable(roster[0]), share); // the attester the receipt names
        assertEq(t3.burn(), b - share); // the rest burned
        assertEq(t3.statusOf(id), t3.STATUS_LIVE()); // a stood receipt changes no status
        assertEq(t3.unsafeOf(id), false);
        assertEq(t3.claimable(requester), 0); // no requester recovery
        assertEq(t3.liveChallenges(id), 0);
        assertEq(t3.challengeOf(claimId).won, false);
        vm.expectPartialRevert(ReceiptDispute.AlreadySettled.selector); // RULES 333; IS10 fix (lead) F3-40: precedent A
        t3.settle(claimId);
    }

    /// RULES 341-342 with RE-12 line 246: no winner. The LIVE book becomes unsafe, the seat pays B (inflow B) and the
    /// challenger is credited 2B.
    function test_T3_7_settle_noWinnerMarksUnsafe() public {
        // AMBIGUOUS: RULES 341-342 ("No winner") and RE-12 line 246 ("converged and not decided in time; no winner")
        // do not say which call ends such a game; I read `forfeit` after the decision window as ending it with a zero
        // winner and CAUSE_NO_DECISION, rather than as a timeout win for the side not on turn.
        address ch = address(0xCA11);
        bytes32 claimId = _openClaim(ch);
        _answer(claimId);
        DisputeBisection g = t3.game();
        vm.prank(address(0xD2));
        t3.revealDefender(claimId, _at(honest, g.midOf(claimId)));
        vm.prank(address(0xD2));
        t3.revealChallenger(claimId, _at(bad, g.midOf(claimId)));
        // IS10 fix (lead) F3-45 (kind 1): with STEPS = 4 and BAD_INDEX = 2 one round leaves (lo, hi) = (0, 2) (IS9: 2 != 1),
        // so a second round of the same two moves (anyone may make them, T3-6) brings the game to the converged state this
        // test is about, and the warp goes past the game's own hard deadline rather than a fixed 31 s.
        t3.revealDefender(claimId, _at(honest, g.midOf(claimId)));
        t3.revealChallenger(claimId, _at(bad, g.midOf(claimId)));
        assertEq(g.claimOf(claimId).hi, g.claimOf(claimId).lo + 1); // converged
        vm.warp(uint256(g.deadlineOf(claimId)) + 1); // past the decision window
        g.forfeit(claimId);
        (, address winner, uint8 cause) = g.outcomeOf(claimId);
        assertEq(winner, address(0)); // RULES 341: no winner
        assertEq(cause, g.CAUSE_NO_DECISION()); // RE-12 lines 243-247
        uint256 b = t3.bondFor(_t3Params());
        uint256 before = token.balanceOf(address(t3));
        t3.settle(claimId);
        assertEq(token.balanceOf(address(t3)) - before, b); // RULES 342-343: B with no winner
        assertEq(t3.claimable(ch), 2 * b);
        assertTrue(t3.unsafeOf(id)); // RULES 341: unsafe if the book is LIVE
        assertEq(t3.statusOf(id), t3.STATUS_LIVE());
        assertEq(t3.claimable(requester), 0);
    }

    /// RULES 334-335 with RULES 338-343: from T* (the cut-off second itself) a still-LIVE book first becomes
    /// INDETERMINATE while the claim is still counted live; a win on a book that is not LIVE does none of the
    /// invalidating work and moves no stake in.
    function test_T3_7_settle_atTStarMakesIndeterminateFirst() public {
        address ch = address(0xCA11);
        bytes32 claimId = _openClaim(ch);
        vm.warp(uint256(t3.tStarOf(id))); // exactly the horizon (RULES 334: `>= tStar`)
        t3.game().forfeit(claimId);
        uint256 b = t3.bondFor(_t3Params());
        uint256 before = token.balanceOf(address(t3));
        t3.settle(claimId);
        assertEq(t3.statusOf(id), t3.STATUS_INDETERMINATE());
        assertEq(token.balanceOf(address(t3)) - before, 0); // RULES 342-343: nothing on any other win
        assertEq(t3.claimable(ch), 2 * b);
        assertEq(t3.claimable(requester), ESCROW); // the charge comes back (T3-13), with no I and no R
        // AMBIGUOUS: RULES 334-335 adopt T3-13's INDETERMINATE; T3-13 (lines 382-383) says `_indeterminate` refunds
        // the charge, which I read as part of the settle-time transition too.
        assertFalse(hub.taintedOf(id)); // RULES 338-340: a win on a non-LIVE book does none of that
        vm.expectPartialRevert(ReceiptDispute.NothingToWithdraw.selector); // nothing was burned; IS10 fix (lead) F3-41: precedent A
        t3.burn();
    }
}
