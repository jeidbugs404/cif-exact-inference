// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {T3Fixture} from "./T3.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {IStepVerifier} from "../src/IStepVerifier.sol";

/// @notice v21 D16 (PQ-0294 Design C): each side's overtime reserve per claim, a decision window, a recorded cause, and a
/// horizon the game owns. Money is r18's. The fixture deploys answer 60 s, turn 30 s, decision 45 s, respondent
/// overtime 120 s and challenger overtime 90 s; the rest of the suite runs on r18's timing (`Base._timing`). Tests marked
/// "r18:" fail or do not compile on r18, where a move after its window is always refused.
contract D16Test is T3Fixture {
    uint32 internal constant A = 60;
    uint32 internal constant W = 30;
    uint32 internal constant V = 45;
    uint32 internal constant GD = 120;
    uint32 internal constant GC = 90;

    function _timing() internal pure override returns (DisputeBisection.Timing memory) {
        return DisputeBisection.Timing(A, W, V, GD, GC);
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------

    function _g() internal view returns (DisputeBisection) {
        return t3.game();
    }

    function _claim(bytes32 id) internal view returns (DisputeBisection.Claim memory) {
        return t3.game().claimOf(id);
    }

    /// @dev An honest receipt and a challenger whose trace takes a wrong step into state 5 (three rounds to converge).
    function _lyingChallenger(uint32 steps, uint32 bad) internal returns (Ctx memory c, Trace memory lie, bytes32 id) {
        c = _settled(steps, 0);
        lie = _trace(_corrupt(c.truth.st, bad));
        id = _challenge(c, lie);
    }

    function _revealD(bytes32 id, Trace memory r) internal {
        uint32 mid = _g().midOf(id);
        vm.prank(stranger);
        t3.revealDefender(id, _at(r, mid));
    }

    function _revealC(bytes32 id, Trace memory mine) internal {
        uint32 mid = _g().midOf(id);
        vm.prank(stranger);
        t3.revealChallenger(id, _at(mine, mid));
    }

    function _decideNow(bytes32 id, Trace memory mine, Trace memory r) internal {
        DisputeBisection.Claim memory f = _claim(id);
        vm.prank(stranger);
        _g().decide(id, mine.st[f.lo], mine.st[f.hi], r.st[f.hi]);
    }

    function _converged(bytes32 id) internal view returns (bool) {
        DisputeBisection.Claim memory f = _claim(id);
        return f.stage == 2 && f.hi == f.lo + 1;
    }

    /// @dev Settle and return the settled event's outcome and cause.
    function _settleCause(bytes32 id) internal returns (uint8 outcome, uint8 cause) {
        vm.recordLogs();
        t3.settle(id);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(t3) && logs[i].topics[0] == ReceiptDispute.ChallengeSettled.selector) {
                (outcome,, cause) = abi.decode(logs[i].data, (uint8, uint256, uint8));
                seen = true;
            }
        }
        assertTrue(seen, "ChallengeSettled was emitted");
    }

    // ---- the clock -------------------------------------------------------------------------------------------------

    /// r18: an answer after the answer window is refused.
    function test_a_late_answer_within_the_reserve_is_accepted_and_spends_exactly_its_lateness() public {
        (Ctx memory c,, bytes32 id) = _lyingChallenger(STEPS, 5);
        vm.warp(block.timestamp + A + 50);
        _defend(id, c.receipt);
        DisputeBisection.Claim memory cl = _claim(id);
        assertEq(cl.respondentReserve, GD - 50, "the answer spent its 50 s of lateness");
        assertEq(cl.challengerReserve, GC, "the other side's reserve is untouched");
        assertEq(cl.deadline, block.timestamp + W, "the next move gets a fresh ordinary window");
        assertEq(_g().deadlineOf(id), block.timestamp + W + GD - 50, "and the respondent's remaining reserve");
    }

    function test_at_the_hard_deadline_the_answer_is_accepted_and_forfeit_is_refused() public {
        (Ctx memory c,, bytes32 id) = _lyingChallenger(STEPS, 5);
        uint256 hard = block.timestamp + A + GD;
        assertEq(_g().deadlineOf(id), hard);
        vm.warp(hard);
        DisputeBisection g = _g(); // `_g()` is itself a call, and would take the expected revert
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlineNotPassed.selector, id, uint64(hard)));
        g.forfeit(id);
        _defend(id, c.receipt);
        assertEq(_claim(id).respondentReserve, 0, "the whole reserve is spent");
    }

    function test_one_second_after_the_hard_deadline_the_answer_is_refused_and_the_claim_forfeits() public {
        (Ctx memory c,, bytes32 id) = _lyingChallenger(STEPS, 5);
        uint256 hard = block.timestamp + A + GD;
        vm.warp(hard + 1);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlinePassed.selector, id, uint64(hard)));
        _defend(id, c.receipt);
        _g().forfeit(id);
        (uint8 stage, address winner, uint8 cause) = _g().outcomeOf(id);
        assertEq(stage, 3);
        assertEq(winner, address(t3), "never answered: the challenger's claim stands");
        assertEq(cause, _g().CAUSE_ANSWER_TIMEOUT());
    }

    function test_the_respondent_reserve_is_shared_by_its_answer_and_reveals_and_never_refilled() public {
        (Ctx memory c, Trace memory lie, bytes32 id) = _lyingChallenger(STEPS, 5);
        vm.warp(block.timestamp + A + 50);
        _defend(id, c.receipt); // 70 left
        vm.warp(block.timestamp + W + 40);
        _revealD(id, c.receipt); // 30 left
        vm.warp(block.timestamp + W); // on time: spends nothing
        _revealC(id, lie);
        assertEq(_claim(id).respondentReserve, GD - 90, "two late moves, one reserve");
        assertEq(_claim(id).challengerReserve, GC);
        assertFalse(_converged(id));
        uint256 hard = block.timestamp + W + (GD - 90);
        assertEq(_g().deadlineOf(id), hard, "the saved ordinary time was not banked");
        vm.warp(hard + 1);
        uint32 mid = _g().midOf(id);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlinePassed.selector, id, uint64(hard)));
        vm.prank(stranger);
        t3.revealDefender(id, _at(c.receipt, mid));
        _g().forfeit(id);
        (, address winner, uint8 cause) = _g().outcomeOf(id);
        assertEq(winner, address(t3), "the respondent's reserve ran out, so it loses on time");
        assertEq(cause, _g().CAUSE_RESPONDENT_TIMEOUT());
    }

    function test_the_challenger_spending_its_own_reserve_leaves_the_respondents_untouched() public {
        (Ctx memory c, Trace memory lie, bytes32 id) = _lyingChallenger(STEPS, 5);
        vm.warp(block.timestamp + A);
        _defend(id, c.receipt);
        vm.warp(block.timestamp + W);
        _revealD(id, c.receipt);
        vm.warp(block.timestamp + W + GC); // the challenger's whole reserve
        _revealC(id, lie);
        assertEq(_claim(id).challengerReserve, 0);
        assertEq(_claim(id).respondentReserve, GD, "the opponent's lateness costs the respondent nothing");
        vm.warp(block.timestamp + W);
        _revealD(id, c.receipt);
        vm.warp(block.timestamp + W + 1);
        uint32 mid = _g().midOf(id);
        vm.expectRevert(
            abi.encodeWithSelector(DisputeBisection.DeadlinePassed.selector, id, uint64(block.timestamp - 1))
        );
        vm.prank(stranger);
        t3.revealChallenger(id, _at(lie, mid));
        _g().forfeit(id);
        (, address winner, uint8 cause) = _g().outcomeOf(id);
        assertEq(winner, address(t3.seat()), "the challenger ran out: the receipt's side wins");
        assertEq(cause, _g().CAUSE_CHALLENGER_TIMEOUT());
        (uint8 outcome, uint8 settledCause) = _settleCause(id);
        assertEq(outcome, t3.OUTCOME_RECEIPT_STOOD());
        assertEq(settledCause, _g().CAUSE_CHALLENGER_TIMEOUT());
        assertEq(bond.reservedOf(attester), STAKE, "the reservation stays whole");
        assertEq(t3.statusOf(c.id), t3.STATUS_LIVE());
    }

    function _toConvergenceRespondentLeaves20() internal returns (Ctx memory c, Trace memory lie, bytes32 id) {
        (c, lie, id) = _lyingChallenger(STEPS, 5);
        vm.warp(block.timestamp + A + 100);
        _defend(id, c.receipt); // 20 left
        while (!_converged(id)) {
            vm.warp(block.timestamp + W);
            _revealD(id, c.receipt);
            vm.warp(block.timestamp + W);
            _revealC(id, lie);
        }
        assertEq(_claim(id).deadline, block.timestamp + V, "convergence opens the decision window");
    }

    /// r18: a converged game is decidable for one turn window only.
    function test_the_decision_may_use_the_larger_remaining_reserve_and_spends_neither() public {
        (Ctx memory c, Trace memory lie, bytes32 id) = _toConvergenceRespondentLeaves20();
        uint256 hard = block.timestamp + V + GC; // max(20, 90)
        assertEq(_g().deadlineOf(id), hard);
        vm.warp(hard);
        DisputeBisection g = _g();
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlineNotPassed.selector, id, uint64(hard)));
        g.forfeit(id);
        _decideNow(id, lie, c.receipt);
        DisputeBisection.Claim memory f = _claim(id);
        assertEq(f.respondentReserve, GD - 100, "the decision spends neither reserve");
        assertEq(f.challengerReserve, GC);
        assertEq(f.winner, address(t3.seat()), "the true step wins");
        assertEq(f.cause, _g().CAUSE_STEP());
    }

    function test_after_the_decision_grace_a_converged_game_ends_with_no_winner() public {
        (Ctx memory c, Trace memory lie, bytes32 id) = _toConvergenceRespondentLeaves20();
        uint256 hard = block.timestamp + V + GC;
        vm.warp(hard + 1);
        DisputeBisection.Claim memory f = _claim(id);
        DisputeBisection g = _g();
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlinePassed.selector, id, uint64(hard)));
        vm.prank(stranger);
        g.decide(id, lie.st[f.lo], lie.st[f.hi], c.receipt.st[f.hi]);
        _g().forfeit(id);
        (, address winner, uint8 cause) = _g().outcomeOf(id);
        assertEq(winner, address(0));
        assertEq(cause, _g().CAUSE_NO_DECISION());
    }

    function test_a_one_step_trace_is_converged_by_its_answer_and_gets_the_decision_window() public {
        (Ctx memory c,, bytes32 id) = _lyingChallenger(1, 1);
        vm.warp(block.timestamp + A + 10);
        _defend(id, c.receipt); // 110 left
        assertTrue(_converged(id));
        assertEq(_claim(id).deadline, block.timestamp + V);
        assertEq(_g().deadlineOf(id), block.timestamp + V + (GD - 10), "max(110, 90)");
        assertEq(_g().maxDuration(1), uint64(A) + V + GD + GC);
    }

    function test_a_decision_window_shorter_than_a_turn_is_refused() public {
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DecisionWindowTooShort.selector, uint32(29), uint32(30)));
        new DisputeBisection(
            IStepVerifier(address(toySpec)), IDisputeToken(address(token)), DisputeBisection.Timing(60, 30, 29, 0, 0), 32, address(0)
        );
    }

    // ---- the horizon ---------------------------------------------------------------------------------------------

    /// r18: T* = settledAt + window + A + 7 W + S at these windows, which leaves out V - W and both reserves.
    function test_t_star_counts_the_decision_window_and_both_reserves() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 g = uint64(A) + 2 * 3 * uint64(W) + V + GD + GC; // STEPS = 8: three rounds
        assertEq(_g().maxDuration(STEPS), g);
        assertEq(t3.tStarOf(c.id), hub.requestOf(c.id).settledAt + WINDOW + g + 30 minutes);
    }

    /// Every deadline a claim ever has, and its decision, lie within `maxDuration` of its opening, whatever lateness
    /// each move spends (PQ-0294 claim C2), for powers of two and not.
    function testFuzz_every_deadline_of_a_claim_lies_within_max_duration(uint256 seed) public {
        uint32 steps = uint32(1 + seed % 19);
        uint32 bad = uint32(1 + (seed >> 8) % steps);
        (Ctx memory c, Trace memory lie, bytes32 id) = _lyingChallenger(steps, bad);
        DisputeBisection g = _g();
        uint256 end = block.timestamp + g.maxDuration(steps);
        uint256 r = uint256(keccak256(abi.encode(seed)));
        assertLe(g.deadlineOf(id), end);
        vm.warp(_pick(g, id, r));
        _defend(id, c.receipt);
        while (!_converged(id)) {
            assertLe(g.deadlineOf(id), end);
            r = uint256(keccak256(abi.encode(r)));
            vm.warp(_pick(g, id, r));
            _revealD(id, c.receipt);
            assertLe(g.deadlineOf(id), end);
            r = uint256(keccak256(abi.encode(r)));
            vm.warp(_pick(g, id, r));
            _revealC(id, lie);
        }
        assertLe(g.deadlineOf(id), end, "the decision's hard deadline");
        vm.warp(g.deadlineOf(id));
        _decideNow(id, lie, c.receipt);
        assertEq(_claim(id).winner, address(t3.seat()));
        assertLe(block.timestamp + 30 minutes, t3.tStarOf(c.id), "the decision is at least S before T*");
    }

    /// @dev A move time between now and the current hard deadline.
    function _pick(DisputeBisection g, bytes32 id, uint256 r) internal view returns (uint256) {
        uint256 hard = g.deadlineOf(id);
        return block.timestamp + r % (hard - block.timestamp + 1);
    }

    // ---- money: r18's rules, unchanged ---------------------------------------------------------------------------

    function test_an_absent_liar_loses_its_full_liability_once_its_overtime_is_gone() public {
        Ctx memory c = _settled(STEPS, 5); // the receipt lies
        bytes32 id = _challenge(c, c.truth);
        uint256 hard = block.timestamp + A + GD;
        vm.warp(hard);
        DisputeBisection g = _g();
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlineNotPassed.selector, id, uint64(hard)));
        g.forfeit(id);
        vm.warp(hard + 1);
        _g().forfeit(id);
        (uint8 outcome, uint8 cause) = _settleCause(id);
        assertEq(outcome, t3.OUTCOME_CHALLENGER_WON());
        assertEq(cause, _g().CAUSE_ANSWER_TIMEOUT(), "the cause is recorded; the money is the same");
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "the charge and I + R");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY, "K");
        assertEq(t3.claimable(challenger), 2 * B, "the challenger's own front and bond, nothing more");
    }

    /// r18: the late answer reverts, and the honest attester then loses L by default.
    function test_an_honest_defender_late_within_its_overtime_keeps_its_stake() public {
        (Ctx memory c, Trace memory lie, bytes32 id) = _lyingChallenger(STEPS, 5);
        vm.warp(block.timestamp + A + 40);
        _defend(id, c.receipt); // 80 left
        while (!_converged(id)) {
            vm.warp(block.timestamp + W + 20); // every defender reveal 20 s late: 60 more
            _revealD(id, c.receipt);
            vm.warp(block.timestamp + W);
            _revealC(id, lie);
        }
        assertEq(_claim(id).respondentReserve, GD - 100);
        vm.warp(block.timestamp + V);
        _decideNow(id, lie, c.receipt);
        (uint8 outcome, uint8 cause) = _settleCause(id);
        assertEq(outcome, t3.OUTCOME_RECEIPT_STOOD());
        assertEq(cause, _g().CAUSE_STEP());
        assertEq(bond.reservedOf(attester), STAKE, "nothing was discharged");
        assertEq(t3.statusOf(c.id), t3.STATUS_LIVE());
    }

    // ---- PQ-0298 W1: a receipt whose output is not its own trace's ---------------------------------------------------

    /// The honest watcher's trace ends where the receipt's trace does, so the game refuses it (`SameOutput`). Any trace
    /// from the specified start with a different last state opens instead; no defense can open the receipt's output
    /// from the receipt's final state, so the claim forfeits and the receipt pays in full.
    function test_a_receipt_whose_output_is_not_its_traces_loses_to_a_different_endpoint() public {
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = c.truth;
        _commit(c, bytes("an output the trace never produced"));
        _settleT3(c);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.SameOutput.selector, c.leaf.finalStateHash));
        vm.prank(challenger);
        t3.challenge(_opening(c, c.truth));
        Trace memory other = _trace(_corrupt(c.truth.st, STEPS)); // only the last state differs
        bytes32 id = _challenge(c, other);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.OutputNotCommitted.selector, id));
        _defend(id, c.receipt);
        vm.warp(block.timestamp + A + GD + 1);
        _g().forfeit(id);
        (uint8 outcome, uint8 cause) = _settleCause(id);
        assertEq(outcome, t3.OUTCOME_CHALLENGER_WON());
        assertEq(cause, _g().CAUSE_ANSWER_TIMEOUT());
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY);
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY);
        assertEq(t3.claimable(challenger), 2 * B);
    }
}
