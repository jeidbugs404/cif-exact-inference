// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {IStepVerifier} from "../src/IStepVerifier.sol";
import {ToyVM} from "../test/ToyVM.sol";
import {TraceKit} from "../test/TraceKit.sol";

/// @dev An honest minimal ERC-20 for the bonds: it moves the exact amount or reverts (the game checks the delta,
/// RULES 218). TASK.md's fixture for this file; nothing else in the game is mocked.
contract MockBondToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external { balanceOf[to] += amount; }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        _move(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        require(allowance[from][msg.sender] >= amount, "allowance");
        allowance[from][msg.sender] -= amount;
        _move(from, to, amount);
        return true;
    }

    function _move(address from, address to, uint256 amount) internal {
        require(balanceOf[from] >= amount, "balance");
        balanceOf[from] -= amount; balanceOf[to] += amount;
    }
}

/// @title Independent tests for RE-5's converged forfeit (`Unresolved`) and RE-6 (a finished claim is single use),
/// written blind from RULES-RE.txt lines 184-244; each expectation cites the rule's line prefix as `// RULES <n>`.
/// This test contract is the game's `opener` and challenger, so the bond `open` pulls is the same balance either way.
contract IndepGameRE_R56b is Test, TraceKit {
    // RULES 224-226: the Timing; answerWindow and turnWindow non-zero, decisionWindow >= turnWindow.
    uint32 internal constant ANSWER_WINDOW = 100;
    uint32 internal constant TURN_WINDOW = 50;
    uint32 internal constant DECISION_WINDOW = 200;
    uint32 internal constant RESPONDENT_OVERTIME = 30;
    uint32 internal constant CHALLENGER_OVERTIME = 20;

    uint256 internal constant T0 = 1_000_000; // the second the claim opens
    uint256 internal constant BOND = 1_000;
    uint32 internal constant STEPS = 8;
    uint32 internal constant BAD_INDEX = 3; // first index where the two traces differ

    DisputeBisection internal game;
    MockBondToken internal token;
    address internal respondent;
    bytes32 internal claimId;
    bytes[] internal chalStates;
    bytes[] internal respStates;
    Trace internal chalTrace;
    Trace internal respTrace;

    // Same signature as DisputeBisection.Unresolved, so `vm.expectEmit` matches the game's log (RULES 214).
    event Unresolved(bytes32 indexed claimId);

    function setUp() public {
        vm.warp(T0);
        token = new MockBondToken();
        game = new DisputeBisection(
            IStepVerifier(address(new ToyVM())),
            IDisputeToken(address(token)),
            DisputeBisection.Timing({
                answerWindow: ANSWER_WINDOW,
                turnWindow: TURN_WINDOW,
                decisionWindow: DECISION_WINDOW,
                respondentOvertime: RESPONDENT_OVERTIME,
                challengerOvertime: CHALLENGER_OVERTIME
            }),
            32, // RULES 221-222: maxStateBytes, nonzero; ToyVM states are exactly 32 bytes
            address(this) // RULES 187: the opener
        );
        respondent = makeAddr("respondent");
        claimId = keccak256("RE-56b/claim");
        token.mint(address(this), 10 * BOND);
        token.mint(respondent, 10 * BOND);
        token.approve(address(game), type(uint256).max);
        vm.prank(respondent);
        token.approve(address(game), type(uint256).max);
        chalStates = _states(uint128(7), STEPS);
        respStates = _corrupt(chalStates, BAD_INDEX);
        chalTrace = _trace(chalStates);
        respTrace = _trace(respStates);
    }

    // ---- helpers ------------------------------------------------------------------------------------------------

    /// RULES 186-191: the challenger proves its own states 0 and `steps`; its bond is held and approved first.
    function _open() internal {
        game.open(
            claimId, respondent, chalTrace.root, keccak256(respStates[STEPS]), STEPS, BOND,
            _at(chalTrace, 0), _at(chalTrace, STEPS)
        );
    }

    /// RULES 192-195: the respondent proves the shared state 0 (`startHash`) and its own state `steps` (`outputHash`).
    function _answer() internal {
        vm.prank(respondent);
        game.answer(claimId, respTrace.root, _at(respTrace, 0), _at(respTrace, STEPS));
    }

    /// RULES 196-201: turn 0 is the respondent's reveal at `mid` against its own root, turn 1 the challenger's at the
    /// same `mid`; the interval narrows only once both states are known, at the turn-1 reveal.
    function _reveal(uint8 turn, uint32 index) internal {
        if (turn == 0) {
            vm.prank(respondent);
            game.revealRespondent(claimId, _at(respTrace, index));
        } else {
            game.revealChallenger(claimId, _at(chalTrace, index));
        }
    }

    /// RULES 197: `mid = lo + (hi-lo)/2`, from the interval the rules give, never chosen by hand.
    function _mid(uint32 lo, uint32 hi) internal pure returns (uint32) {
        return lo + (hi - lo) / 2;
    }

    /// RULES 196-201: open, answer, then walk the rounds until `hi == lo + 1`: from (0, 8) the mids are 4 (differ ->
    /// hi = 4), 2 (agree -> lo = 2), 3 (differ -> hi = 3), converged by the last turn-1 reveal; all in time (RULES 231).
    function _converge() internal {
        _open(); // T0; the answer's ordinary deadline is T0 + 10 + turnWindow = T0 + 60
        vm.warp(T0 + 10);
        _answer();
        vm.warp(T0 + 40); _reveal(0, _mid(0, 8));
        vm.warp(T0 + 60); _reveal(1, _mid(0, 8)); // differ at 4 -> hi = 4
        vm.warp(T0 + 90); _reveal(0, _mid(0, 4));
        vm.warp(T0 + 110); _reveal(1, _mid(0, 4)); // equal at 2 -> lo = 2
        vm.warp(T0 + 150); _reveal(0, _mid(2, 4));
        vm.warp(T0 + 180); _reveal(1, _mid(2, 4)); // differ at 3 -> hi = 3: converged at T0 + 180
    }

    /// The same walk, with the respondent's first reveal 7 seconds late: ordinary T0 + 60, hard T0 + 60 + 30 = T0 + 90,
    /// so it is admissible and spends exactly 7 of its reserve (RULES 231-232). Converged at T0 + 190; reserves 23/20.
    function _convergeLateRespondent() internal {
        _open(); // T0
        vm.warp(T0 + 10);
        _answer();
        vm.warp(T0 + 67); _reveal(0, _mid(0, 8));
        vm.warp(T0 + 80); _reveal(1, _mid(0, 8)); // hi = 4
        vm.warp(T0 + 110); _reveal(0, _mid(0, 4));
        vm.warp(T0 + 130); _reveal(1, _mid(0, 4)); // lo = 2
        vm.warp(T0 + 170); _reveal(0, _mid(2, 4));
        vm.warp(T0 + 190); _reveal(1, _mid(2, 4)); // hi = 3: converged at T0 + 190
    }

    // ---- RE-5: a converged claim not settled in time is refunded ------------------------------------------------

    /// RULES 211-214 with RULES 228-231 (the converged clock): the turn-1 reveal at T0 + 180 gives `decide` an ordinary
    /// deadline of T0 + 380 and a hard one of T0 + 410 (larger reserve 30); before it forfeit is refused (RULES 233).
    function test_RE5_convergedForfeitBeforeHardDeadlineReverts() public {
        _converge();
        // RULES 196-201: the walk converged the interval at (2, 3); RULES 242: a live claim has CAUSE_NONE.
        DisputeBisection.Claim memory c = game.claimOf(claimId);
        assertEq(uint256(c.lo), 2, "lo");
        assertEq(uint256(c.hi), 3, "hi");
        assertEq(uint256(c.cause), 0, "CAUSE_NONE while live");
        assertEq(game.deadlineOf(claimId), T0 + 180 + 200 + 30, "converged hard deadline");
        vm.warp(T0 + 409);
        vm.expectPartialRevert(DisputeBisection.DeadlineNotPassed.selector); // IS10 fix (lead) F3-03: precedent A
        game.forfeit(claimId);
        assertEq(token.balanceOf(address(game)), 2 * BOND, "escrow unchanged");
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(claimId);
        assertEq(uint256(cause), 0, "still live");
        assertEq(winner, address(0), "no winner");
        // AMBIGUOUS: the rules fix no stage name for a converged-but-live claim, so only "not finished" is asserted.
        assertLt(uint256(stage), 3, "not finished");
    }

    /// RULES 211: forfeit happens "after the hard deadline", while RULES 232 includes the deadline second itself only
    /// for a *move* ("by its hard deadline (that second included)").
    /// AMBIGUOUS: the rules never say whether the hard-deadline second is already "after" it. Read strictly, it is
    /// not, so forfeit there is refused; a deployment reading the boundary as inclusive would accept it.
    function test_RE5_convergedForfeitAtHardDeadlineSecondReverts() public {
        _converge();
        vm.warp(T0 + 180 + 200 + 30);
        vm.expectPartialRevert(DisputeBisection.DeadlineNotPassed.selector); // IS10 fix (lead) F3-04: precedent A
        game.forfeit(claimId);
    }

    /// RULES 213-214: "a converged claim not settled in time returns each side its own bond and names no winner
    /// (`Unresolved`)"; RULES 242: the cause is `CAUSE_NO_DECISION` (5, no winner).
    function test_RE5_convergedForfeitAfterHardDeadlineRefundsEachSideItsOwnBond() public {
        _converge();
        assertEq(token.balanceOf(address(this)), 9 * BOND, "challenger staked one bond");
        assertEq(token.balanceOf(respondent), 9 * BOND, "respondent staked one bond");
        assertEq(token.balanceOf(address(game)), 2 * BOND, "both bonds escrowed");
        vm.warp(T0 + 180 + 200 + 30 + 1);
        // AMBIGUOUS: RULES 211-214 name no loser for the `Forfeited` event when no side must move (its own note says
        // "loser is the side whose deadline passed"), so its args are not asserted; `Unresolved` is the named event.
        vm.expectEmit(true, false, false, true);
        emit Unresolved(claimId);
        game.forfeit(claimId);
        assertEq(token.balanceOf(address(this)), 10 * BOND, "challenger's own bond back");
        assertEq(token.balanceOf(respondent), 10 * BOND, "respondent's own bond back");
        assertEq(token.balanceOf(address(game)), 0, "escrow empty");
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(claimId);
        assertEq(uint256(stage), 3, "finished");
        assertEq(winner, address(0), "names no winner");
        assertEq(uint256(cause), 5, "CAUSE_NO_DECISION");
        assertEq(uint256(game.CAUSE_NO_DECISION()), 5, "the constant's value, per RULES 242");
    }

    /// RULES 211-212: "callable by anyone". The refund still goes to the two parties and the caller takes nothing
    /// (the game moves only its own bonds, RULES 216).
    function test_RE5_convergedForfeitIsCallableByAnyone() public {
        _converge();
        address stranger = makeAddr("stranger");
        vm.warp(T0 + 180 + 200 + 30 + 1);
        vm.prank(stranger);
        game.forfeit(claimId);
        assertEq(token.balanceOf(address(this)), 10 * BOND, "challenger's own bond back");
        assertEq(token.balanceOf(respondent), 10 * BOND, "respondent's own bond back");
        assertEq(token.balanceOf(stranger), 0, "the caller takes nothing");
        assertEq(token.balanceOf(address(game)), 0);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(claimId);
        assertEq(uint256(stage), 3);
        assertEq(winner, address(0), "names no winner");
        assertEq(uint256(cause), 5, "CAUSE_NO_DECISION");
    }

    /// RULES 230-232: `decide`'s hard deadline is its ordinary one "plus the larger of the two" reserves, and a late
    /// move "takes exactly its lateness from that side's reserve": reserve 23 vs 20, converged T0 + 190, hard T0 + 413.
    function test_RE5_convergedForfeitDeadlineUsesLargerRemainingReserve() public {
        _convergeLateRespondent();
        DisputeBisection.Claim memory c = game.claimOf(claimId);
        assertEq(uint256(c.lo), 2, "lo");
        assertEq(uint256(c.hi), 3, "hi");
        assertEq(uint256(c.respondentReserve), 23, "7 seconds of lateness spent");
        assertEq(uint256(c.challengerReserve), 20, "the challenger spent nothing");
        assertEq(game.deadlineOf(claimId), T0 + 190 + 200 + 23, "hard deadline uses the larger reserve");
        vm.warp(T0 + 190 + 200 + 22);
        vm.expectPartialRevert(DisputeBisection.DeadlineNotPassed.selector); // IS10 fix (lead) F3-05: precedent A
        game.forfeit(claimId);
        vm.warp(T0 + 190 + 200 + 24);
        game.forfeit(claimId);
        assertEq(token.balanceOf(address(this)), 10 * BOND, "challenger's own bond back");
        assertEq(token.balanceOf(respondent), 10 * BOND, "respondent's own bond back");
        assertEq(token.balanceOf(address(game)), 0);
    }

    /// RULES 214 ("names no winner") and RULES 239-243 (one cause, set once): `outcomeOf`/`claimOf` carry stage 3, the
    /// zero winner, `CAUSE_NO_DECISION` and both reserves; RULES 234-235: `deadlineOf` reverts `AlreadyDecided`.
    function test_RE5_convergedForfeitRecordsCauseNoDecisionAndNoWinner() public {
        _converge();
        vm.warp(T0 + 180 + 200 + 30 + 1); game.forfeit(claimId);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(claimId);
        assertEq(uint256(stage), 3, "finished");
        assertEq(winner, address(0), "no winner");
        assertEq(uint256(cause), 5, "CAUSE_NO_DECISION");
        DisputeBisection.Claim memory c = game.claimOf(claimId);
        assertEq(uint256(c.cause), 5, "one cause, set once");
        assertEq(c.winner, address(0), "no winner in the claim");
        assertEq(uint256(c.respondentReserve), 30, "reserve untouched by an in-time walk");
        assertEq(uint256(c.challengerReserve), 20, "reserve untouched by an in-time walk");
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.AlreadyDecided.selector, claimId));
        game.deadlineOf(claimId);
    }

    // ---- RE-6: a finished claim is single use ------------------------------------------------------------------

    /// RULES 215: "a finished claim cannot be reopened". The claim was finished by the converged refund above.
    function test_RE6_reopenFinishedClaimReverts() public {
        _converge();
        vm.warp(T0 + 411); game.forfeit(claimId);
        DisputeBisection.StateProof memory first = _at(chalTrace, 0);
        DisputeBisection.StateProof memory last = _at(chalTrace, STEPS);
        // AMBIGUOUS: RULES 215 names no error. API-DB has ClaimExists(bytes32) and AlreadyDecided(bytes32); a reopen is
        // a creation attempt on an id already used, so ClaimExists, with the id handed back.
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ClaimExists.selector, claimId));
        game.open(claimId, respondent, chalTrace.root, keccak256(respStates[STEPS]), STEPS, BOND, first, last);
    }

    /// RULES 215: "a finished claim cannot be ... answered ... again", though these proofs succeeded while it was live.
    function test_RE6_answerAfterFinishedClaimReverts() public {
        _converge();
        vm.warp(T0 + 411); game.forfeit(claimId);
        DisputeBisection.StateProof memory first = _at(respTrace, 0);
        DisputeBisection.StateProof memory last = _at(respTrace, STEPS);
        vm.prank(respondent);
        // AMBIGUOUS: RULES 215 names no error for a move on a finished claim. API-DB offers AlreadyDecided(bytes32) and
        // BadStage(bytes32,uint8); the rules do not say which one a finished claim raises, so only the refusal is
        // asserted, and the record below shows nothing changed (RULES 233).
        vm.expectRevert();
        game.answer(claimId, respTrace.root, first, last);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(claimId);
        assertEq(uint256(stage), 3, "still finished");
        assertEq(winner, address(0), "no winner");
        assertEq(uint256(cause), 5, "cause unchanged");
        assertEq(token.balanceOf(address(game)), 0, "no bond taken");
    }

    /// RULES 215: "revealed on" is refused after the finish, for both turns: the respondent at the old midpoint and the
    /// challenger at the same index, with the proofs that would be admissible in a live round.
    function test_RE6_revealsAfterFinishedClaimRevert() public {
        _converge();
        vm.warp(T0 + 411); game.forfeit(claimId);
        DisputeBisection.StateProof memory r = _at(respTrace, 2);
        vm.prank(respondent);
        // AMBIGUOUS: RULES 215 names no error for a reveal on a finished claim (see the answer test).
        vm.expectRevert();
        game.revealRespondent(claimId, r);
        DisputeBisection.StateProof memory c = _at(chalTrace, 2);
        // AMBIGUOUS: the same silence in RULES 215 for the challenger's reveal.
        vm.expectRevert();
        game.revealChallenger(claimId, c);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(claimId);
        assertEq(uint256(stage), 3);
        assertEq(winner, address(0));
        assertEq(uint256(cause), 5);
    }

    /// RULES 215: "a finished claim cannot be ... decided ... again". The states offered are exactly the converged
    /// interval's, so the finish refuses the call and the forfeit's refund stands.
    function test_RE6_decideAfterFinishedClaimReverts() public {
        _converge();
        vm.warp(T0 + 411); game.forfeit(claimId);
        // AMBIGUOUS: RULES 215 names no error for a decide on a finished claim (see the answer test).
        vm.expectRevert();
        game.decide(claimId, chalStates[2], chalStates[3], respStates[3]);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(claimId);
        assertEq(uint256(stage), 3);
        assertEq(winner, address(0), "the refund stands, no winner appears");
        assertEq(uint256(cause), 5, "CAUSE_NO_DECISION stands");
        assertEq(token.balanceOf(address(this)), 10 * BOND, "no payout moved");
        assertEq(token.balanceOf(respondent), 10 * BOND, "no payout moved");
    }

    /// RULES 215: "a finished claim cannot be ... forfeited again". A second forfeit long after every deadline finds no
    /// bond to return, and no balance moves (RULES 216).
    function test_RE6_forfeitAfterFinishedClaimReverts() public {
        _converge();
        vm.warp(T0 + 411); game.forfeit(claimId);
        uint256 mine = token.balanceOf(address(this));
        uint256 theirs = token.balanceOf(respondent);
        vm.warp(T0 + 5_000);
        // AMBIGUOUS: RULES 215 names no error for a second forfeit (see the answer test).
        vm.expectRevert();
        game.forfeit(claimId);
        assertEq(token.balanceOf(address(this)), mine, "no second payout");
        assertEq(token.balanceOf(respondent), theirs, "no second payout");
        assertEq(token.balanceOf(address(game)), 0, "escrow stays empty");
    }

    /// RULES 215: a claim finished by `decide` is finished just the same. RULES 205-208: exactly one valid transition
    /// out of the shared state pays the winner `2 x bond` (CAUSE_STEP, 1); then decide and forfeit are both refused.
    function test_RE6_decidedClaimCannotBeDecidedAgainOrForfeited() public {
        _converge();
        vm.warp(T0 + 300); game.decide(claimId, chalStates[2], chalStates[3], respStates[3]); // RULES 229-231: ordinary T0 + 380, hard T0 + 410
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(claimId);
        assertEq(uint256(stage), 3, "finished");
        assertEq(winner, address(this), "the side whose transition the verifier accepted");
        assertEq(uint256(cause), 1, "CAUSE_STEP");
        assertEq(token.balanceOf(address(this)), 11 * BOND, "winner took 2 x bond");
        assertEq(token.balanceOf(respondent), 9 * BOND, "loser's bond gone");
        assertEq(token.balanceOf(address(game)), 0, "escrow empty");
        // AMBIGUOUS: RULES 215 names no error for a move on a finished claim (see the answer test).
        vm.expectRevert();
        game.decide(claimId, chalStates[2], chalStates[3], respStates[3]);
        // AMBIGUOUS: the same silence in RULES 215 for a forfeit after a decide.
        vm.expectRevert();
        game.forfeit(claimId);
        assertEq(token.balanceOf(address(this)), 11 * BOND, "no second payout");
        assertEq(token.balanceOf(address(game)), 0, "escrow stays empty");
        (uint8 stage2, address winner2, uint8 cause2) = game.outcomeOf(claimId);
        assertEq(uint256(stage2), 3, "still finished");
        assertEq(winner2, address(this), "winner unchanged");
        assertEq(uint256(cause2), 1, "cause unchanged");
    }

    /// RULES 215: the id stays used after a decide: it cannot be reopened, and the respondent cannot answer a finished
    /// claim. Neither attempt moves a bond (RULES 216).
    function test_RE6_decidedClaimCannotBeReopenedOrAnswered() public {
        _converge();
        vm.warp(T0 + 300); game.decide(claimId, chalStates[2], chalStates[3], respStates[3]);
        // AMBIGUOUS: RULES 215 does not name the error of a reopened id; ClaimExists(bytes32) is the API's error for an
        // id that already holds a claim.
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ClaimExists.selector, claimId));
        game.open(claimId, respondent, chalTrace.root, keccak256(respStates[STEPS]), STEPS, BOND, _at(chalTrace, 0), _at(chalTrace, STEPS));
        vm.prank(respondent);
        // AMBIGUOUS: RULES 215 names no error for an answer on a finished claim (see the answer test).
        vm.expectRevert();
        game.answer(claimId, respTrace.root, _at(respTrace, 0), _at(respTrace, STEPS));
        assertEq(token.balanceOf(address(this)), 11 * BOND, "no bond pulled");
        assertEq(token.balanceOf(respondent), 9 * BOND, "no bond pulled");
        assertEq(token.balanceOf(address(game)), 0, "escrow empty");
    }
}
