// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

// Independent, rule-derived tests for RE-2 (`answer`) of the bisection game. Everything below comes from:
//  * RULES-RE.txt 192-195: RE-2 itself (the named respondent only; the hard deadline of RE-10; `first` and `last`
//    prove the respondent's states 0 and `steps` against `rootRespondent`; state 0 hashes to `startHash`
//    (`StartMismatch`), state `steps` to `outputHash` (`OutputMismatch`); the stage is written, then the bond is
//    pulled, with the same delta check);
//  * RULES-RE.txt 224-233: RE-10, whose "hard deadline" RE-2 defers to (`answerWindow` after the opening plus the
//    respondent's remaining reserve, that second included, lateness taken exactly from the reserve, a reverting call
//    changing nothing);
//  * RULES-RE.txt 234-235: RE-11, `deadlineOf` is the current hard deadline;
//  * RULES-RE.txt 85 (API-DB.txt): `stage` 1 = opened, 2 = bisecting, 3 = finished;
//  * RULES preamble (v22) (RULES-ERRATUM-G5G6.txt): where a rule names no error any revert conforms, a call breaking
//    several rules may revert with any of their errors, and no expectation is placed on an event no rule names.
// No implementation body was read: every expectation is a reading of the lines cited above.

import {Test} from "forge-std/Test.sol";
import {ToyVM} from "../test/ToyVM.sol";
import {TraceKit} from "../test/TraceKit.sol";
import "../src/DisputeBisection.sol"; // DisputeBisection and the IDisputeToken interface declared beside it

/// @dev A minimal bond token: real balances, `transfer` and `transferFrom`, no event (no rule names one for it).
contract R2bBondToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

contract IndepGameRE_R2b is Test, TraceKit {
    uint32 internal constant ANSWER_WINDOW = 100;
    uint32 internal constant TURN_WINDOW = 50;
    uint32 internal constant DECISION_WINDOW = 50; // >= turnWindow, RULES 226
    uint32 internal constant RESPONDENT_OVERTIME = 30;
    uint32 internal constant CHALLENGER_OVERTIME = 20;
    uint256 internal constant BOND = 500e18;
    uint256 internal constant MAX_STATE_BYTES = 32; // ToyVM states are 32 bytes, RULES 221
    uint128 internal constant START_VALUE = 1_000_000;

    R2bBondToken internal token;
    ToyVM internal stepVerifier;
    DisputeBisection internal game;
    address internal respondent;

    function setUp() public {
        vm.warp(1_000_000);
        token = new R2bBondToken();
        stepVerifier = new ToyVM();
        // This test contract is the opener, so it is the only address that may open (RE-1, RULES 186).
        game = new DisputeBisection(
            IStepVerifier(address(stepVerifier)),
            IDisputeToken(address(token)),
            DisputeBisection.Timing({
                answerWindow: ANSWER_WINDOW,
                turnWindow: TURN_WINDOW,
                decisionWindow: DECISION_WINDOW,
                respondentOvertime: RESPONDENT_OVERTIME,
                challengerOvertime: CHALLENGER_OVERTIME
            }),
            MAX_STATE_BYTES,
            address(this)
        );
        respondent = makeAddr("respondent");
        token.mint(address(this), 100 * BOND);
        token.mint(respondent, 100 * BOND);
        // RE-1: `open` pulls the challenger's bond from its caller, here the opener.
        token.approve(address(game), type(uint256).max);
        // RE-2: `answer` pulls the respondent's bond from the respondent.
        vm.prank(respondent);
        token.approve(address(game), type(uint256).max);
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------

    /// @dev Opens a claim of `steps` transitions. `outputHash` is the honest trace's last state; the challenger's own
    /// trace equals it except in its last state, which RE-1 requires to differ from `outputHash` (`SameOutput`).
    /// Returns the honest trace (what a truthful respondent answers with) and the opening second.
    function _open(uint32 steps) internal returns (bytes[] memory honest, bytes32 claimId, uint64 openedAt) {
        honest = _states(START_VALUE, steps);
        bytes[] memory chall = new bytes[](honest.length);
        for (uint256 i = 0; i < honest.length; ++i) {
            chall[i] = honest[i];
        }
        chall[steps] = _enc(_dec(honest[steps]) + 7);
        Trace memory ct = _trace(chall);
        claimId = keccak256(abi.encode("indep-re2b", steps, honest[steps]));
        openedAt = uint64(block.timestamp);
        _openCall(claimId, ct, keccak256(honest[steps]), steps);
    }

    /// @dev `_open`'s call to RE-1's `open`, moved here by the lead after writing (compile fix 2): written inline, solc
    /// 0.8.26 (optimizer, no via-IR) stopped with "Stack too deep" at `steps` (IS9 r4, 2026-11-17 23:27Z). Same call,
    /// same arguments in the same order, same caller (an internal call keeps `msg.sender`); no expectation changes.
    function _openCall(bytes32 claimId, Trace memory ct, bytes32 outputHash, uint32 steps) internal {
        game.open(claimId, respondent, ct.root, outputHash, steps, BOND, _at(ct, 0), _at(ct, steps));
    }

    /// @dev The respondent's root and its states 0 and `steps` proven against it.
    function _proofs(bytes[] memory st, uint32 steps)
        internal
        pure
        returns (bytes32 root, DisputeBisection.StateProof memory first, DisputeBisection.StateProof memory last)
    {
        Trace memory t = _trace(st);
        return (t.root, _at(t, 0), _at(t, steps));
    }

    /// @dev A trace of `steps` transitions whose state 0 is `s0` and state `steps` is `sN`. RE-2 checks only those two
    /// hashes against the claim's terms and their proofs against the root, so the interior is never proven here.
    function _ends(bytes memory s0, bytes memory sN, uint32 steps) internal pure returns (bytes[] memory st) {
        st = new bytes[](uint256(steps) + 1);
        for (uint256 i = 0; i < st.length; ++i) {
            st[i] = _enc(0);
        }
        st[0] = s0;
        st[steps] = sN;
    }

    /// @dev As the named respondent, answers with `st` and returns the root it named.
    function _answerOk(bytes32 claimId, bytes[] memory st, uint32 steps) internal returns (bytes32 root) {
        DisputeBisection.StateProof memory first;
        DisputeBisection.StateProof memory last;
        (root, first, last) = _proofs(st, steps);
        vm.prank(respondent);
        game.answer(claimId, root, first, last);
    }

    function _assertLive(bytes32 claimId) internal {
        DisputeBisection.Claim memory c = game.claimOf(claimId);
        assertEq(c.stage, 1, "still opened"); // RULES 85
        assertEq(c.respondentReserve, RESPONDENT_OVERTIME, "reserve untouched"); // RULES 233
        assertEq(c.rootRespondent, bytes32(0), "no respondent root");
        assertEq(c.winner, address(0), "no winner");
        assertEq(c.cause, 0, "CAUSE_NONE, RULES 242");
    }

    // ---- RE-2 success path, the caller, and the ordinary deadline ---------------------------------------------------

    /// RE-2: the named respondent answers. The stage is written to bisecting, its root stored, and its bond pulled with
    /// the balance delta equal to the bond (RULES 194-195). The answer is in time, so it spends no reserve and the next
    /// hard deadline is `turnWindow` after the move plus the whole respondent reserve (RULES 227-232).
    function test_RE2_answer_successStoresRootAndPullsRespondentBond() public {
        (bytes[] memory honest, bytes32 claimId, uint64 openedAt) = _open(4);
        uint256 gameBefore = token.balanceOf(address(game));
        uint256 respondentBefore = token.balanceOf(respondent);

        bytes32 root = _answerOk(claimId, honest, 4);

        DisputeBisection.Claim memory c = game.claimOf(claimId);
        assertEq(c.stage, 2, "stage written to bisecting"); // RULES 194, 85
        assertEq(c.rootRespondent, root, "the respondent's root is stored");
        assertEq(c.startHash, keccak256(honest[0]), "startHash unchanged");
        assertEq(c.outputHash, keccak256(honest[4]), "outputHash unchanged");
        assertEq(c.steps, 4, "steps unchanged");
        assertEq(c.respondentReserve, RESPONDENT_OVERTIME, "an in-time answer spends nothing"); // RULES 232
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(claimId);
        assertEq(stage, 2, "live and bisecting");
        assertEq(winner, address(0), "no winner");
        assertEq(cause, 0, "CAUSE_NONE, RULES 242");
        assertEq(token.balanceOf(address(game)) - gameBefore, BOND, "the game's delta is the bond"); // RULES 195
        assertEq(respondentBefore - token.balanceOf(respondent), BOND, "the respondent paid its bond");
        assertEq(token.balanceOf(address(this)), 99 * BOND, "the challenger paid only at open");
        // turn 0 is the respondent's: turnWindow after the answer plus its whole remaining reserve (RULES 229-231)
        assertEq(game.deadlineOf(claimId), uint256(openedAt) + TURN_WINDOW + RESPONDENT_OVERTIME, "turn 0 hard deadline");
    }

    /// RE-2: only the named respondent may answer. RE-2 names no error for a wrong caller, so any revert conforms
    /// (RULES preamble (v22)); the refusals must change nothing, so the named respondent still answers afterwards.
    function test_RE2_answer_onlyNamedRespondentCanAnswer() public {
        (bytes[] memory honest, bytes32 claimId,) = _open(4);
        (bytes32 root, DisputeBisection.StateProof memory first, DisputeBisection.StateProof memory last) =
            _proofs(honest, 4);

        // the challenger (this contract, the opener)
        vm.expectRevert();
        game.answer(claimId, root, first, last);

        // an uninvolved address
        address stranger = makeAddr("stranger");
        vm.expectRevert();
        vm.prank(stranger);
        game.answer(claimId, root, first, last);

        _assertLive(claimId);

        vm.prank(respondent);
        game.answer(claimId, root, first, last);
        assertEq(game.claimOf(claimId).stage, 2, "the named respondent still answers");
    }

    /// RE-2 with RE-10: the ordinary answer deadline is `answerWindow` after the opening. A move at that second is not
    /// made after it, so it spends nothing and the next hard deadline adds the whole respondent reserve (RULES 227-232).
    function test_RE2_answer_atOrdinaryDeadlineSpendsNoReserve() public {
        (bytes[] memory honest, bytes32 claimId, uint64 openedAt) = _open(4);
        vm.warp(uint256(openedAt) + ANSWER_WINDOW);
        _answerOk(claimId, honest, 4);
        DisputeBisection.Claim memory c = game.claimOf(claimId);
        assertEq(c.stage, 2, "answered");
        assertEq(c.respondentReserve, RESPONDENT_OVERTIME, "nothing spent at the ordinary deadline");
        assertEq(
            game.deadlineOf(claimId),
            uint256(openedAt) + ANSWER_WINDOW + TURN_WINDOW + RESPONDENT_OVERTIME,
            "turn 0 hard deadline"
        );
    }

    // ---- the hard answer deadline: both sides, and the deadline second itself ----------------------------------------

    /// RE-2 with RE-10: a move one second after the ordinary deadline takes exactly its lateness (one second) from the
    /// respondent's reserve, and the next hard deadline adds only what is left of it (RULES 229-232).
    function test_RE2_answer_lateByOneSecondSpendsExactlyOne() public {
        (bytes[] memory honest, bytes32 claimId, uint64 openedAt) = _open(4);
        uint256 late = uint256(openedAt) + ANSWER_WINDOW + 1;
        vm.warp(late);
        _answerOk(claimId, honest, 4);
        DisputeBisection.Claim memory c = game.claimOf(claimId);
        assertEq(c.stage, 2, "late but within the hard deadline");
        assertEq(c.respondentReserve, RESPONDENT_OVERTIME - 1, "exactly its lateness comes out of the reserve");
        assertEq(game.deadlineOf(claimId), late + TURN_WINDOW + (RESPONDENT_OVERTIME - 1), "turn 0 hard deadline");
        assertEq(token.balanceOf(address(game)), 2 * BOND, "both bonds are held");
    }

    /// RE-2 with RE-10: the hard deadline of the answer is `answerWindow` plus the respondent's whole reserve after the
    /// opening, and "that second included" -- an answer in that very second is admissible. Its lateness is the whole
    /// reserve, so nothing is left of it (RULES 229-232).
    function test_RE2_answer_atHardDeadlineSecond_succeeds() public {
        (bytes[] memory honest, bytes32 claimId, uint64 openedAt) = _open(4);
        uint256 hard = uint256(openedAt) + ANSWER_WINDOW + RESPONDENT_OVERTIME;
        vm.warp(hard);
        bytes32 root = _answerOk(claimId, honest, 4);
        DisputeBisection.Claim memory c = game.claimOf(claimId);
        assertEq(c.stage, 2, "admissible in the deadline second itself");
        assertEq(c.rootRespondent, root);
        assertEq(c.respondentReserve, 0, "the whole reserve was the lateness");
        assertEq(game.deadlineOf(claimId), hard + TURN_WINDOW, "no respondent reserve is left to add");
    }

    /// RE-2 with RE-10: one second past the hard deadline the answer is refused. RE-2 names no error for a late answer,
    /// so any revert conforms (RULES preamble (v22)), and a reverting call changes nothing (RULES 233).
    function test_RE2_answer_afterHardDeadline_reverts() public {
        (bytes[] memory honest, bytes32 claimId, uint64 openedAt) = _open(4);
        vm.warp(uint256(openedAt) + ANSWER_WINDOW + RESPONDENT_OVERTIME + 1);
        (bytes32 root, DisputeBisection.StateProof memory first, DisputeBisection.StateProof memory last) =
            _proofs(honest, 4);
        uint256 gameBefore = token.balanceOf(address(game));
        uint256 respondentBefore = token.balanceOf(respondent);

        vm.expectRevert();
        vm.prank(respondent);
        game.answer(claimId, root, first, last);

        _assertLive(claimId);
        assertEq(token.balanceOf(address(game)), gameBefore, "no bond was taken");
        assertEq(token.balanceOf(respondent), respondentBefore, "the respondent paid nothing");
    }

    // ---- the two endpoint checks RE-2 names --------------------------------------------------------------------------

    /// RE-2: state 0 must hash to `startHash` (`StartMismatch`). Only that breaks here: state `steps` is still the
    /// claim's `outputHash`, and both states and their proofs are well formed (RULES 193-194).
    function test_RE2_answer_startMismatch_reverts() public {
        (bytes[] memory honest, bytes32 claimId,) = _open(4);
        bytes[] memory wrongStart = _ends(_enc(START_VALUE + 1), honest[4], 4);
        (bytes32 root, DisputeBisection.StateProof memory first, DisputeBisection.StateProof memory last) =
            _proofs(wrongStart, 4);
        assertEq(keccak256(wrongStart[4]), keccak256(honest[4]), "the last state still matches outputHash");

        vm.expectPartialRevert(DisputeBisection.StartMismatch.selector); // IS10 fix (lead) F3-01: precedent A
        vm.prank(respondent);
        game.answer(claimId, root, first, last);

        _assertLive(claimId);
        assertEq(token.balanceOf(address(game)), BOND, "only the challenger's bond is held");
    }

    /// RE-2: state `steps` must hash to `outputHash` (`OutputMismatch`). Only that breaks here: state 0 still hashes to
    /// `startHash` and both proofs are valid against the named root (RULES 193-194).
    function test_RE2_answer_outputMismatch_reverts() public {
        (bytes[] memory honest, bytes32 claimId,) = _open(4);
        bytes[] memory wrongOut = _ends(honest[0], _enc(_dec(honest[4]) + 1), 4);
        (bytes32 root, DisputeBisection.StateProof memory first, DisputeBisection.StateProof memory last) =
            _proofs(wrongOut, 4);
        assertEq(keccak256(wrongOut[0]), keccak256(honest[0]), "state 0 still matches startHash");

        vm.expectPartialRevert(DisputeBisection.OutputMismatch.selector); // IS10 fix (lead) F3-02: precedent A
        vm.prank(respondent);
        game.answer(claimId, root, first, last);

        _assertLive(claimId);
        assertEq(token.balanceOf(address(game)), BOND, "only the challenger's bond is held");
    }

    /// RE-2 names an error for each endpoint check, and a call that breaks both may revert with either of them
    /// (RULES preamble (v22)): this test requires only a revert, with every other requirement satisfied.
    function test_RE2_answer_bothEndpointsWrong_reverts() public {
        (bytes[] memory honest, bytes32 claimId,) = _open(4);
        bytes[] memory wrong = _ends(_enc(START_VALUE + 1), _enc(_dec(honest[4]) + 1), 4);
        (bytes32 root, DisputeBisection.StateProof memory first, DisputeBisection.StateProof memory last) =
            _proofs(wrong, 4);

        vm.expectRevert();
        vm.prank(respondent);
        game.answer(claimId, root, first, last);

        _assertLive(claimId);
    }

    // ---- the proofs RE-2 requires, and the bond it pulls --------------------------------------------------------------

    /// RE-2: `first` and `last` must prove the respondent's states 0 and `steps` against the root the call names. Here
    /// both endpoints still hash to the claim's terms and every proof is the tree's own, but the root named is not that
    /// tree's: the states are unproven. RE-2 names no error for this, so any revert conforms (RULES 193, 233).
    function test_RE2_answer_statesNotProvenAgainstNamedRoot_reverts() public {
        (bytes[] memory honest, bytes32 claimId,) = _open(4);
        (bytes32 root, DisputeBisection.StateProof memory first, DisputeBisection.StateProof memory last) =
            _proofs(honest, 4);
        bytes32 notTheRoot = bytes32(uint256(root) ^ 1);

        vm.expectRevert();
        vm.prank(respondent);
        game.answer(claimId, notTheRoot, first, last);

        _assertLive(claimId);
    }

    /// RE-2: the last state is proven against `rootRespondent` at index `steps`. A corrupted path leaves the state's
    /// hash equal to `outputHash` but the proof invalid, so the answer is refused (RULES 193).
    function test_RE2_answer_tamperedLastProof_reverts() public {
        (bytes[] memory honest, bytes32 claimId,) = _open(4);
        (bytes32 root, DisputeBisection.StateProof memory first, DisputeBisection.StateProof memory last) =
            _proofs(honest, 4);
        uint256 lastSibling = last.path.length - 1;
        last.path[lastSibling] = bytes32(uint256(last.path[lastSibling]) ^ 1);

        vm.expectRevert();
        vm.prank(respondent);
        game.answer(claimId, root, first, last);

        _assertLive(claimId);
    }

    /// RE-2: "the stage is written before the bond is pulled, with the same delta check" -- `answer` pulls the bond
    /// from the respondent, so a respondent with the tokens but no allowance for the game cannot answer.
    /// AMBIGUOUS: RE-2 names no error for a failed pull, while RE-8 names `TransferFailed` for a transfer call that
    /// reverts; the bare expectation admits either reading (RULES preamble (v22)) and asserts the refusal and that
    /// nothing was written.
    function test_RE2_answer_withoutRespondentAllowance_reverts() public {
        (bytes[] memory honest, bytes32 claimId,) = _open(4);
        vm.prank(respondent);
        token.approve(address(game), 0);
        (bytes32 root, DisputeBisection.StateProof memory first, DisputeBisection.StateProof memory last) =
            _proofs(honest, 4);

        vm.expectRevert();
        vm.prank(respondent);
        game.answer(claimId, root, first, last);

        _assertLive(claimId);
        assertEq(token.balanceOf(address(game)), BOND, "no respondent bond was taken");
        assertEq(token.balanceOf(respondent), 100 * BOND, "the respondent's tokens did not move");
    }

    // ---- the answer as the converging move -----------------------------------------------------------------------------

    /// RE-2 with RE-10: when `steps == 1` the answer is itself the converging move, so its next ordinary deadline is
    /// `decisionWindow` (not `turnWindow`) and the hard one adds the larger remaining reserve, the respondent's 30
    /// against the challenger's 20 (RULES 228-231). The interval is (0, 1) from the opening (RULES 196).
    function test_RE2_answer_stepsOne_isTheConvergingMove() public {
        (bytes[] memory honest, bytes32 claimId, uint64 openedAt) = _open(1);
        vm.warp(uint256(openedAt) + ANSWER_WINDOW);
        _answerOk(claimId, honest, 1);
        DisputeBisection.Claim memory c = game.claimOf(claimId);
        assertEq(c.stage, 2, "answered, awaiting decide");
        assertEq(c.lo, 0, "lo starts at 0");
        assertEq(c.hi, 1, "hi starts at steps");
        assertEq(
            game.deadlineOf(claimId),
            uint256(openedAt) + ANSWER_WINDOW + DECISION_WINDOW + RESPONDENT_OVERTIME,
            "decisionWindow after the answer plus the larger reserve"
        );
    }
}
