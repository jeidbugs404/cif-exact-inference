// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {T3Fixture} from "./T3.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import {IReceiptDisputes} from "../src/IReceiptDisputes.sol";
import {AttesterBond} from "../src/AttesterBond.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";

/// @dev The S4b API, less D5's commitment calls, which D5′ removed (S4c). None of these selectors exists on the release,
/// so a call through this interface reverts with empty data there (no fallback): the tests that need them fail by
/// reverting, not by a compile error, and the same calls are answered after the change.
interface IS4B {
    function claimIdOf(bytes32 requestId, bytes32 rootChallenger, address challenger) external view returns (bytes32);
    function statusOf(bytes32 id) external view returns (uint8);
    function unsafeOf(bytes32 id) external view returns (bool);
    function tStarOf(bytes32 id) external view returns (uint64);
    function close(bytes32 id) external;
}

/// @dev D1's reservation view, on `AttesterBond`: absent on the release, present after the change.
interface IBond {
    function reservedOf(address who) external view returns (uint256);
}

/// @title S4Invariants: the design's section 4 rows as invariants, one test per row.
/// @notice Each test inverts its S4a demonstration (`S4Gaps.t.sol`, read-only copy): the same setup and the same exact
/// token amounts, asserting the closed outcome. Amounts in the fixture: escrow `E = 10_000`, challenge bond `B = 2_000`,
/// attester stake `STAKE = 5_000`, fee `100 bps`, and the S4b parameters the fixture is deployed with: indemnity
/// `1_000 bps` (`I = 1_000`), penalty `2_000 bps` (`K = 2_000`), challenge bond `R = 2_000`, so `L = I + R + K = 5_000`.
/// Row 7 (V19-O9) is a pinned behaviour of D7 and passes on the release and after the change.
contract S4InvariantsTest is T3Fixture {
    address internal cAlias = address(0xC0A1);
    address internal qAlias = address(0xB0A1);
    address internal finderAlias = address(0xA2A2);
    address internal c2 = address(0xC202);
    address internal copier = address(0xC0B1);

    uint256 internal constant E_S4 = 10_000;
    uint256 internal constant I_S4 = 1_000;
    uint256 internal constant K_S4 = 2_000;
    uint256 internal constant R_S4 = 2_000;
    uint256 internal constant L_S4 = 5_000;
    uint8 internal constant ST_LIVE = 1;
    uint8 internal constant ST_VALID = 2;
    uint8 internal constant ST_INVALID = 3;
    uint8 internal constant ST_INDETERMINATE = 4;

    function _api() internal view returns (IS4B) {
        return IS4B(address(t3));
    }

    function _keys(uint256 a, uint256 b) internal view returns (uint256[] memory w) {
        w = new uint256[](2);
        w[0] = keys[a];
        w[1] = keys[b];
    }

    function _fundT3(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.prank(who);
        token.approve(address(t3), type(uint256).max);
    }

    function _requestFrom(address who, InferenceHub.RequestParams memory p) internal returns (bytes32 id) {
        vm.startPrank(who);
        token.approve(address(hub), type(uint256).max);
        id = hub.request(p);
        vm.stopPrank();
    }

    function _settledFor(address who, uint32 steps, uint32 badIndex) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(who, c.p);
        c.truth = _trace(_states(_initial(c), steps));
        c.receipt = badIndex == 0 ? c.truth : _trace(_corrupt(c.truth.st, badIndex));
        _commit(c, c.receipt.st[steps]);
        _settleT3(c);
    }

    function _converge(bytes32 claimId, Trace memory mine, Trace memory r) internal {
        DisputeBisection g = t3.game();
        while (true) {
            DisputeBisection.Claim memory cl = g.claimOf(claimId);
            if (cl.hi == cl.lo + 1) break;
            uint32 mid = g.midOf(claimId);
            vm.prank(stranger);
            t3.revealDefender(claimId, _at(r, mid));
            vm.prank(stranger);
            t3.revealChallenger(claimId, _at(mine, mid));
        }
    }

    function _settleEvent(bytes32 claimId) internal returns (uint8 outcome, uint256 slashed) {
        vm.recordLogs();
        t3.settle(claimId);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(t3) && logs[i].topics[0] == ReceiptDispute.ChallengeSettled.selector) {
                assertEq(bytes32(logs[i].topics[1]), claimId, "the event is this claim's");
                (outcome, slashed,) = abi.decode(logs[i].data, (uint8, uint256, uint8));
                seen = true;
            }
        }
        assertTrue(seen, "ChallengeSettled was emitted");
    }

    function _word(bytes memory b, uint256 off) internal pure returns (bytes32 w) {
        assembly {
            w := mload(add(add(b, 32), off))
        }
    }

    function _recoveredBitmap(ReportLib.Bundle memory b) internal view returns (uint32 bits) {
        bytes32 h = keccak256(abi.encodePacked(keccak256(b.rawReport), b.context));
        for (uint256 i; i < b.sigs.length; ++i) {
            bytes memory s = b.sigs[i];
            address signer = ecrecover(h, uint8(s[64]) + 27, _word(s, 0), _word(s, 32));
            for (uint256 j; j < roster.length; ++j) {
                if (roster[j] == signer) bits |= uint32(1) << uint32(j);
            }
        }
    }

    /// @dev Withdraw whatever `who` holds here, only when there is something (an exact amount is asserted separately).
    function _drain(address who) internal {
        if (hub.claimable(who) != 0) {
            vm.prank(who);
            hub.withdraw(who);
        }
        if (t3.claimable(who) != 0) {
            vm.prank(who);
            t3.withdraw();
        }
    }

    // ---- row 1: V19-O4 (dispute), the coalition loses at least K ---------------------------------------------------

    /// @notice Design row 1, gap V19-O4 (dispute). Inverts S4gaps' coalition demonstration.
    function test_row1_coalition_loses_at_least_K() public {
        _fundT3(cAlias, 100_000);
        token.mint(qAlias, 10_000);
        uint256 start = token.balanceOf(attester) + bond.bondOf(attester) + token.balanceOf(cAlias)
            + token.balanceOf(qAlias);

        Ctx memory c;
        c.p = _t3Params();
        c.id = _requestFrom(qAlias, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 5));
        _commit(c, c.receipt.st[STEPS]);
        _settleT3(c);

        bytes32 claimId = _open(cAlias, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        (uint8 outcome,) = _settleEvent(claimId);
        assertEq(outcome, t3.OUTCOME_CHALLENGER_WON());

        _drain(attester);
        _drain(qAlias);
        _drain(cAlias);
        uint256 end =
            token.balanceOf(attester) + bond.bondOf(attester) + token.balanceOf(cAlias) + token.balanceOf(qAlias);
        t3.burn(); // v20.1 D9: K is credited to the burn address and sent on by anyone
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), K_S4, "K burned");
        assertLe(end + K_S4, start, "the coalition loses at least K");
    }

    // ---- row 2: V19-O4 (hub), the equivocation burn ----------------------------------------------------------------

    /// @notice Design row 2, gap V19-O4 (hub). Inverts S4gaps' self-report demonstrations.
    function test_row2_equivocation_slasher_keeps_at_most_the_unburned_share() public {
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.r = _receipt(c.id, c.p, bytes("answer: 41"), 7, 1);
        ReportLib.Bundle memory a = _signedWf(_report(c.r, bytes("answer: 41"), _proofs()), _keys(0, 1));
        CifTypes.Receipt memory rb = _receipt(c.id, c.p, bytes("answer: 42"), 7, 1);
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _keys(0, 1));
        vm.prank(finderAlias);
        hub.reportEquivocation(a, b);
        assertEq(bond.bondOf(attester), 0, "the whole slashable bond was taken");
        uint256 burnBps = hub.equivocationBurnBps();
        assertEq(token.balanceOf(finderAlias), (STAKE * (10_000 - burnBps)) / 10_000, "the unburned share");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), (STAKE * burnBps) / 10_000, "the burned share");

        // settled request: A tops up beyond L, so the reservation leaves free capacity the generic slash may reach
        token.mint(attester, 2 * STAKE);
        vm.prank(attester);
        bond.deposit(2 * STAKE);
        Ctx memory d = _settledFor(qAlias, STEPS, 5);
        uint256 qBefore = token.balanceOf(qAlias);
        assertEq(qBefore, 0, "the alias paid the whole escrow");
        ReportLib.Bundle memory a2 = _signedWf(_report(d.r, d.output, _proofs()), _keys(0, 1));
        CifTypes.Receipt memory rb2 = d.r;
        rb2.outputCommitment = CifTypes.outputCommitment(d.id, bytes("answer: 42"));
        ReportLib.Bundle memory b2 = _signedWf(_report(rb2, bytes("answer: 42"), _proofs()), _keys(0, 1));
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        hub.reportEquivocation(a2, b2);
        assertEq(token.balanceOf(qAlias) - qBefore, (STAKE * (10_000 - burnBps)) / 10_000, "the requester's share");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS) - burnBefore, (STAKE * burnBps) / 10_000, "the burn");
    }

    // ---- row 3: V19-O5, one L per receipt --------------------------------------------------------------------------

    /// @notice Design row 3, gap V19-O5. Inverts S4gaps' top-up demonstration.
    function test_row3_a_second_win_debits_nothing() public {
        _fundT3(c2, 100_000);
        Ctx memory c = _settled(STEPS, 5);
        bytes32 first = _open(challenger, _opening(c, c.truth));
        Trace memory alt = _trace(_corrupt(c.truth.st, STEPS));
        bytes32 second = _open(c2, _opening(c, alt));
        assertTrue(first != second);
        assertEq(t3.liveChallenges(c.id), 2, "two claims share one receipt");

        _defend(first, c.receipt);
        _play(first, c.truth, c.receipt);
        (, uint256 slashed1) = _settleEvent(first);
        assertEq(slashed1, L_S4, "the first win discharges exactly L");
        assertEq(bond.bondOf(attester), 0, "the receipt's liability is paid once");

        token.mint(attester, STAKE);
        vm.prank(attester);
        bond.deposit(STAKE);

        _defend(second, c.receipt);
        _play(second, alt, c.receipt);
        (, uint256 slashed2) = _settleEvent(second);
        assertEq(slashed2, 0, "the second win debits nothing");
        assertEq(bond.bondOf(attester), STAKE, "the top-up is untouched");
        assertEq(t3.claimable(c2), 2 * B, "the second challenger gets its front back and nothing more");
    }

    // ---- row 4: V19-O6, the reserved recovery survives a generic slash ---------------------------------------------

    /// @notice Design row 4, gap V19-O6. Inverts S4gaps' equivocation-before-settle demonstration. Under D5′ the reserved
    /// `I + R` goes to the requester in full, and the challenger gets back exactly its own two bonds.
    function test_row4_the_reserved_recovery_survives_a_generic_slash() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        assertEq(t3.game().claimOf(claimId).winner, address(t3), "the game is decided for the challenger");

        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, _proofs()), _keys(0, 1));
        CifTypes.Receipt memory rb = c.r;
        rb.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 42"));
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _keys(0, 1));
        hub.reportEquivocation(a, b);
        assertEq(bond.bondOf(attester), STAKE, "the generic slash cannot reach the reservation");
        assertEq(IBond(address(bond)).reservedOf(attester), L_S4, "L is still reserved");

        uint256 chBefore = token.balanceOf(challenger);
        uint256 qBefore = token.balanceOf(requester) + t3.claimable(requester);
        (, uint256 slashed) = _settleEvent(claimId);
        assertEq(slashed, L_S4, "the reservation is discharged in full");
        assertEq(
            token.balanceOf(requester) + t3.claimable(requester) - qBefore,
            CHARGE + I_S4 + R_S4,
            "I + R are credited in full from the reservation, with the held charge"
        );
        assertEq(t3.claimable(challenger), 2 * B, "both bonds, credited at settle, and nothing more");
        vm.warp(_api().tStarOf(c.id));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, c.id, ST_INVALID));
        _api().close(c.id); // an INVALID receipt's money moved at its fault: nothing is left for close
        vm.prank(challenger);
        t3.withdraw();
        assertEq(token.balanceOf(challenger) - chBefore, 2 * B, "the challenger's own two bonds");
    }

    // ---- row 5: V19-O7, a no-winner game makes the receipt unsafe and never final ----------------------------------

    /// @notice Design row 5, gap V19-O7. Inverts S4gaps' no-winner demonstration.
    function test_row5_a_no_winner_game_is_never_final() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _converge(claimId, c.truth, c.receipt);
        DisputeBisection g = t3.game();
        vm.warp(g.claimOf(claimId).deadline + 1);
        g.forfeit(claimId);
        (uint8 outcome,) = _settleEvent(claimId);
        assertEq(outcome, t3.OUTCOME_NO_WINNER());
        assertEq(t3.liveChallenges(c.id), 0);

        uint64 readyAt = hub.requestOf(c.id).settledAt + WINDOW;
        vm.warp(readyAt);
        vm.expectRevert();
        hub.finalize(c.id);
        assertFalse(hub.isFinal(c.id), "an unsafe receipt is never final");
        assertTrue(_api().unsafeOf(c.id), "the no-winner game marked it unsafe");

        vm.warp(_api().tStarOf(c.id));
        _api().close(c.id);
        assertEq(_api().statusOf(c.id), ST_INDETERMINATE, "it closes as INDETERMINATE");
        assertEq(t3.claimable(requester), 70, "the charge (7 units of 10) is back with the requester");
    }

    /// @notice D6: a claim settled after `close` pays only its own bonds and changes no receipt state (S4b review round 1,
    /// DS-4.1): a no-winner game that ends after the receipt closed does not mark it unsafe.
    function test_a_no_winner_claim_settled_after_close_changes_no_receipt_state() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _converge(claimId, c.truth, c.receipt);

        // nobody decides; the receipt reaches T* with the claim still live
        vm.warp(_api().tStarOf(c.id));
        _api().close(c.id);
        assertEq(_api().statusOf(c.id), ST_INDETERMINATE, "an unsettled claim at T* closes the receipt INDETERMINATE");
        assertFalse(_api().unsafeOf(c.id));

        uint256 before = t3.claimable(challenger);
        t3.game().forfeit(claimId);
        (uint8 outcome,) = _settleEvent(claimId);
        assertEq(outcome, t3.OUTCOME_NO_WINNER());
        assertEq(t3.claimable(challenger) - before, 2 * B, "the claimant gets its own two bonds back");
        assertEq(_api().statusOf(c.id), ST_INDETERMINATE, "the status does not move");
        assertFalse(_api().unsafeOf(c.id), "and the closed receipt is not marked unsafe afterwards");
    }

    // ---- row 6: V19-O8, a copied opening is its own claim and gains nothing (D5′) -----------------------------------

    /// @notice Design row 6, gap V19-O8. Inverts S4gaps' copied-opening demonstration. Under D5′ no claimant is paid for a
    /// fault, so there is nothing to copy for: a copier that replays an honest opening opens its own, separately funded
    /// claim; both claims win, each challenger gets back exactly its fronted 2B, and the requester is paid once.
    function test_row6_a_copied_opening_is_its_own_claim_and_gains_nothing() public {
        _fundT3(copier, 100_000);
        Ctx memory c = _settled(STEPS, 5);
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        uint256 honestStart = token.balanceOf(challenger);
        uint256 copierStart = token.balanceOf(copier);
        uint256 qStart = token.balanceOf(requester) + t3.claimable(requester);
        bytes32 honestClaim = _open(challenger, o);
        bytes32 copyClaim = _open(copier, o); // the honest opening, replayed from its calldata
        assertTrue(copyClaim != honestClaim, "the claim id binds the challenger");
        assertEq(_api().claimIdOf(c.id, c.truth.root, copier), copyClaim);
        assertEq(_api().claimIdOf(c.id, c.truth.root, challenger), honestClaim);

        // the copier's game finishes first; the honest one follows
        _defend(copyClaim, c.receipt);
        _play(copyClaim, c.truth, c.receipt);
        (, uint256 slashed1) = _settleEvent(copyClaim);
        assertEq(slashed1, L_S4);
        _defend(honestClaim, c.receipt);
        _play(honestClaim, c.truth, c.receipt);
        (, uint256 slashed2) = _settleEvent(honestClaim);
        assertEq(slashed2, 0, "one L per receipt");

        _drain(challenger);
        _drain(copier);
        assertEq(token.balanceOf(challenger), honestStart, "the honest challenger gets back exactly its 2B");
        assertEq(token.balanceOf(copier), copierStart, "and so does the copier: copying earns nothing");
        assertEq(
            token.balanceOf(requester) + t3.claimable(requester) - qStart,
            CHARGE + I_S4 + R_S4,
            "the requester is credited I + R once, and the held charge"
        );
    }

    // ---- row 7: V19-O9, documented behaviour, pinned (passes before and after) -------------------------------------

    /// @notice Design row 7, gap V19-O9, documented behaviour per D7: finality is a deadline, not a guarantee, and
    /// financial closure is irreversible. This test passes on the release and after the change.
    function test_row7_equivocation_after_finality_keeps_the_money() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 readyAt = hub.requestOf(c.id).settledAt + WINDOW;
        vm.warp(readyAt);
        assertTrue(hub.isFinal(c.id));
        hub.finalize(c.id);
        uint256 paid = hub.claimable(attester) + t3.claimable(attester);
        uint256 refunded = hub.claimable(requester);
        assertEq(paid, 70, "the attester's charge is paid");
        assertEq(refunded, 9_930, "the unspent escrow is refunded");

        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, _proofs()), _keys(0, 1));
        CifTypes.Receipt memory rb = c.r;
        rb.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 42"));
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _keys(0, 1));
        hub.reportEquivocation(a, b);
        assertFalse(hub.isFinal(c.id), "isFinal turns false");
        assertFalse(hub.resultOf(c.id).final_, "the consumer result is not final");
        assertEq(hub.claimable(attester) + t3.claimable(attester), paid, "the payment is not reclaimed");
        assertEq(hub.claimable(requester), refunded, "the refund is not reclaimed");
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, c.id));
        hub.finalize(c.id);
    }

    // ---- row 8: V19-O10, T* ends the receipt and a post-close settle moves no stake ---------------------------------

    /// @notice Design row 8, gap V19-O10. Inverts S4gaps' unbounded-finality demonstration.
    function test_row8_close_at_t_star_ends_an_unsettled_claim() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        uint64 readyAt = hub.requestOf(c.id).settledAt + WINDOW;
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.DisputeLive.selector, 1));
        hub.finalize(c.id);
        assertFalse(hub.isFinal(c.id));

        uint64 tStar = _api().tStarOf(c.id);
        assertLe(tStar, block.timestamp, "T* is behind us");
        _api().close(c.id);
        assertEq(_api().statusOf(c.id), ST_INDETERMINATE);
        assertEq(t3.claimable(requester), 70, "the charge (7 units of 10) is back with the requester");
        uint256 bondBefore = bond.bondOf(attester);
        assertEq(IBond(address(bond)).reservedOf(attester), 0, "L is released");

        DisputeBisection g = t3.game();
        g.forfeit(claimId);
        (, uint256 slashed) = _settleEvent(claimId);
        assertEq(slashed, 0, "a post-close settle discharges nothing");
        assertEq(bond.bondOf(attester), bondBefore, "no stake moves after close");
        assertEq(_api().statusOf(c.id), ST_INDETERMINATE, "no receipt state changes");
    }

    // ---- row 9: fee, the charge is held until the receipt succeeds -------------------------------------------------

    /// @notice Design row 9, fee gap. Inverts S4gaps' fee demonstration.
    function test_row9_the_fee_is_held_until_valid() public {
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 5));
        _commit(c, c.receipt.st[STEPS]);
        c.r.units = 1000;
        _settleT3(c);
        assertEq(hub.claimable(attester), 0, "nothing is withdrawable before VALID");
        assertEq(hub.claimable(treasury), 0, "the fee is held too");
        assertEq(t3.claimable(attester) + t3.claimable(treasury), 0);
        vm.expectRevert();
        vm.prank(attester);
        hub.withdraw(attester);

        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        _settleEvent(claimId);
        assertEq(t3.claimable(requester), E_S4 + I_S4 + R_S4, "INVALID refunds the whole charge and credits I + R");
        assertEq(token.balanceOf(requester), 0, "nothing is pushed out of the bond (v20.1 D9)");
        assertEq(t3.claimable(attester), 0, "the attester keeps nothing");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), K_S4, "the penalty is credited to the burn address");
    }

    // ---- row 10: admission, a receipt needs L of free capacity -----------------------------------------------------

    /// @notice Design row 10, admission gap. Inverts S4gaps' one-unit-bond demonstration.
    function test_row10_admission_refuses_below_L() public {
        vm.prank(attester);
        bond.requestUnbond(STAKE - 1);
        vm.warp(block.timestamp + 7 days);
        vm.prank(attester);
        assertEq(bond.withdraw(), STAKE - 1);
        assertEq(bond.bondOf(attester), 1);

        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 5));
        _commit(c, c.receipt.st[STEPS]);
        vm.expectRevert();
        hub.settle(_signedWf(_t3Report(c), _firstF1()));
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Open), "a 1-unit bond is refused");

        // pending money never counts as capacity, though the bond itself is now L
        token.mint(attester, STAKE - 1);
        vm.prank(attester);
        bond.deposit(STAKE - 1);
        vm.prank(attester);
        bond.requestUnbond(4_000);
        Ctx memory d;
        d.p = _t3Params();
        d.id = _ask(requester, d.p);
        d.truth = _trace(_states(_initial(d), STEPS));
        d.receipt = _trace(_corrupt(d.truth.st, 5));
        _commit(d, d.receipt.st[STEPS]);
        vm.expectRevert();
        hub.settle(_signedWf(_t3Report(d), _firstF1()));
        assertEq(uint8(hub.requestOf(d.id).status), uint8(InferenceHub.Status.Open), "pending is no capacity");
    }

    // ---- row 11: V19-O11, settlement requires the attester's consent -----------------------------------------------

    /// @notice Design row 11, gap V19-O11. Inverts S4gaps' unsigned-member demonstration.
    function test_row11_an_unsigned_member_is_refused() public {
        vm.prank(attester);
        bond.requestUnbond(4_000);
        vm.warp(block.timestamp + 7 days);

        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 5));
        _commit(c, c.receipt.st[STEPS]);
        ReportLib.Bundle memory b = _signedWf(_t3Report(c), _keys(1, 2));
        assertEq(_recoveredBitmap(b), 6, "keys[1] and keys[2] signed");
        assertEq(c.r.attesterBitmap, 1, "the receipt names roster[0]");
        // the consent check's own reason: the pending unbond above would also refuse this receipt at admission, so a
        // bare expectRevert could not tell the two apart (mutant S4.row11.bitmap_roster_only survived one)
        vm.expectRevert(InferenceHub.AttesterDidNotSign.selector); // r40: its own error, so the mutant stays distinguishable
        hub.settle(b);
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Open), "an unsigned attester is refused");
    }

    // ---- addendum 1's residual, closed by D5′: the liar's own early claim recovers nothing -------------------------

    /// @notice The residual of `S4-ECONOMICS-ADDENDUM-1.md`, inverted by D5′ (`S4-ECONOMICS-ADDENDUM-4.md` §A4.5, test 4).
    /// An attester knows the true root from the start and opens that claim from a second address it controls before
    /// anyone else does. Its claim wins and settles first, but no claimant is paid for a fault: the alias gets back only
    /// its fronted 2B, the honest challenger likewise, and the requester is paid `I + R`. The attester's addresses
    /// together lose the whole `L = I + R + K`. Under D5 they lost only `I + K`.
    function test_an_attester_opening_the_true_root_first_from_its_own_address_gets_only_its_bonds() public {
        address liarAlias = address(0xA11A5);
        _fundT3(liarAlias, 100_000);
        Ctx memory c = _settled(STEPS, 5); // the attester lies; its bond carries L = 5_000
        assertEq(bond.bondOf(attester), STAKE);

        uint256 coalitionStart = token.balanceOf(attester) + bond.bondOf(attester) + token.balanceOf(liarAlias);
        uint256 honestStart = token.balanceOf(challenger);

        // the liar opens the true root from its alias first; an honest challenger opens its own claim later
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        bytes32 aliasClaim = _open(liarAlias, o);
        vm.roll(block.number + 1);
        bytes32 honestClaim = _open(challenger, o);
        assertTrue(aliasClaim != honestClaim, "each challenger opens its own claim");
        assertEq(_api().claimIdOf(c.id, c.truth.root, liarAlias), aliasClaim, "the id binds the alias");
        assertEq(_api().claimIdOf(c.id, c.truth.root, challenger), honestClaim, "the id binds the honest challenger");

        // both games are won by their challenger: the receipt's trace is wrong, and the truth is the truth
        _defend(aliasClaim, c.receipt);
        _play(aliasClaim, c.truth, c.receipt);
        (, uint256 slashed1) = _settleEvent(aliasClaim);
        assertEq(slashed1, L_S4, "the first win, the alias's, discharges L");
        _defend(honestClaim, c.receipt);
        _play(honestClaim, c.truth, c.receipt);
        (, uint256 slashed2) = _settleEvent(honestClaim);
        assertEq(slashed2, 0, "one L per receipt");

        assertEq(_api().statusOf(c.id), ST_INVALID);

        // what the honest challenger recovers: its own 2B, and nothing else
        _drain(challenger);
        assertEq(token.balanceOf(challenger), honestStart, "the honest challenger got back exactly its own 2B");

        // what the liar recovers: only its alias's 2B; I + R go to the requester and K burns
        _drain(liarAlias);
        _drain(attester);
        uint256 coalitionEnd = token.balanceOf(attester) + bond.bondOf(attester) + token.balanceOf(liarAlias);
        assertEq(coalitionStart - coalitionEnd, L_S4, "the liar's addresses lose the whole L = I + R + K");
        assertEq(token.balanceOf(liarAlias), 100_000, "the alias got back only its fronted 2B");
        t3.burn();
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), K_S4, "K burned");
        assertEq(t3.claimable(requester), 70 + I_S4 + R_S4, "I + R and the held charge, credited to the requester");
    }

    // ---- closures of the S4b mutation smoke's survivors (2026-11-06) -----------------------------------------------


    /// @notice D1: a reservation is discharged exactly once; the second attempt is refused by name, not by an underflow.
    /// Mutant S4.bond.discharge_twice survived without it.
    function test_a_reservation_is_discharged_exactly_once() public {
        Ctx memory c = _settled(STEPS, 5);
        assertEq(IBond(address(bond)).reservedOf(attester), L_S4, "settlement reserved L");
        address[] memory payees = new address[](1);
        payees[0] = stranger;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = L_S4;
        uint256 before = token.balanceOf(stranger);
        vm.prank(address(t3));
        bond.discharge(c.id, payees, amounts);
        assertEq(token.balanceOf(stranger), before + L_S4, "the first discharge pays L");
        assertEq(IBond(address(bond)).reservedOf(attester), 0, "and ends the reservation");

        uint8 discharged = bond.RESERVATION_DISCHARGED(); // read before the prank, which the next call consumes
        vm.prank(address(t3));
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ReservationClosed.selector, c.id, discharged));
        bond.discharge(c.id, payees, amounts);
    }

    /// @notice D8: the equivocation burn is at least one basis point and at most 10,000. Mutant S4.hub.burn_ctor_over
    /// survived without the upper bound's test.
    function test_the_equivocation_burn_is_capped_at_10000_bps() public {
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadBurn.selector, uint16(10_001)));
        new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, bond, IReceiptDisputes(address(this)), 10_001
        );
        InferenceHub whole = new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, bond, IReceiptDisputes(address(this)), 10_000
        );
        assertEq(whole.equivocationBurnBps(), 10_000, "a burn of exactly 10,000 bps is accepted");
    }

    /// @notice D6: T* = settlement + window + answerWindow + (2 * ceil(log2(steps)) + 1) * turnWindow + settleGrace. The fixture
    /// deploys turnWindow 30, answerWindow 60 and settleGrace 30 minutes; STEPS = 8 is a power of two, the case where an
    /// off-by-one in the round count shows. Mutant S4.rd.horizon_rounds survived without it.
    function test_t_star_counts_ceil_log2_rounds() public {
        Ctx memory c = _settled(STEPS, 5);
        assertEq(STEPS, 8);
        uint64 settledAt = hub.requestOf(c.id).settledAt;
        // three rounds of two reveals, plus the turn in which a converged game can still be decided (L2)
        assertEq(_api().tStarOf(c.id), settledAt + WINDOW + (2 * 3 + 1) * 30 + 60 + 30 minutes, "three rounds for eight steps");
    }

    /// @notice D3: the held charge is recorded only as a split that adds up (S4b review round 1, DS-1.2). The hub always
    /// passes `fee + payout == escrow`; a split that does not is refused by name before anything is written.
    function test_credit_fee_refuses_a_split_that_does_not_add_up() public {
        Ctx memory c = _settled(STEPS, 0);
        vm.prank(address(hub));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadSum.selector, uint256(90), uint256(100)));
        t3.creditFee(c.id, 100, 30, 60);
    }

    // ---- PQ-0273 (2026-11-06): equivocation, the late settle, the burn rounding, replayed evidence ------------------

    /// @dev Report two conflicting receipts for the settled request `c`, both signed by roster keys 0 and 1, and return the
    /// pair. The receipt's attester is roster[0], whose whole stake is reserved, so the generic slash takes nothing from it.
    function _equivocate(Ctx memory c) internal returns (ReportLib.Bundle memory a, ReportLib.Bundle memory b) {
        a = _signedWf(_report(c.r, c.output, _proofs()), _keys(0, 1));
        // a copy: `rb = c.r` would alias the same memory and change the receipt the test goes on to challenge
        CifTypes.Receipt memory rb = abi.decode(abi.encode(c.r), (CifTypes.Receipt));
        rb.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 42"));
        b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _keys(0, 1));
        hub.reportEquivocation(a, b);
        assertTrue(hub.requestOf(c.id).tainted, "the hub tainted the request");
        assertEq(IBond(address(bond)).reservedOf(attester), L_S4, "the reservation is out of the generic slash's reach");
    }

    /// @notice PQ-0273 F2a: equivocation evidence taints the request but does not shut the execution-fault path. A
    /// truthful claim still opens inside the window, wins, and discharges L exactly once: I + R to the requester, K burned.
    function test_equivocation_does_not_block_a_true_challenge() public {
        Ctx memory c = _settled(STEPS, 5);
        _equivocate(c);
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS) + t3.claimable(CifTypes.BURN_ADDRESS);
        uint256 requesterBefore = token.balanceOf(requester) + t3.claimable(requester);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        (uint8 outcome, uint256 slashed) = _settleEvent(claimId);
        assertEq(outcome, t3.OUTCOME_CHALLENGER_WON());
        assertEq(slashed, L_S4, "L is discharged");
        assertEq(_api().statusOf(c.id), ST_INVALID);
        assertEq(
            token.balanceOf(CifTypes.BURN_ADDRESS) + t3.claimable(CifTypes.BURN_ADDRESS) - burnBefore, K_S4, "K is burned"
        );
        assertEq(
            token.balanceOf(requester) + t3.claimable(requester) - requesterBefore,
            CHARGE + I_S4 + R_S4,
            "the requester got I + R and the held charge back"
        );
    }

    /// @notice PQ-0273 F2b: a LIVE receipt whose request the hub tainted on equivocation evidence is never final and
    /// closes INDETERMINATE at T*: L is released, the held charge goes back to the requester, no fee and no payout.
    function test_an_equivocation_tainted_receipt_closes_indeterminate() public {
        Ctx memory c = _settled(STEPS, 5);
        _equivocate(c);
        vm.warp(hub.requestOf(c.id).settledAt + WINDOW);
        assertFalse(t3.canFinalize(c.id), "a tainted request's receipt may not be final");
        assertFalse(hub.isFinal(c.id));

        vm.warp(_api().tStarOf(c.id));
        uint256 attesterBefore = t3.claimable(attester);
        uint256 treasuryBefore = t3.claimable(treasury);
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        _api().close(c.id);
        assertEq(_api().statusOf(c.id), ST_INDETERMINATE, "it closes INDETERMINATE, not VALID");
        assertEq(t3.claimable(requester), CHARGE, "the held charge is back with the requester");
        assertEq(t3.claimable(attester), attesterBefore, "no payout");
        assertEq(t3.claimable(treasury), treasuryBefore, "no fee");
        assertEq(IBond(address(bond)).reservedOf(attester), 0, "L is released");
        assertEq(bond.bondOf(attester), STAKE, "and nothing of it is taken");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), burnBefore, "nothing burns");
        assertFalse(t3.canFinalize(c.id));
    }

    /// @notice PQ-0273 F5: from T* the order of `settle` and `close` does not change the receipt or the money. A claim that
    /// won its game but was not settled by T* gets its two bonds back, and the receipt ends INDETERMINATE either way.
    function test_a_settle_at_t_star_ends_the_receipt_as_close_would() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        assertEq(t3.game().claimOf(claimId).winner, address(t3), "the challenger won its game");
        uint64 tStar = _api().tStarOf(c.id);
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        uint256 snap = vm.snapshotState();

        vm.warp(tStar); // settle first, at the first second of T*
        (uint8 outcome, uint256 slashed) = _settleEvent(claimId);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, c.id, ST_INDETERMINATE));
        _api().close(c.id); // the settle already ended the receipt, so close refuses it
        assertEq(outcome, t3.OUTCOME_CHALLENGER_WON(), "the game's outcome is reported");
        assertEq(slashed, 0, "nothing is discharged from T*");
        uint256[5] memory first = [
            uint256(_api().statusOf(c.id)),
            t3.claimable(requester),
            t3.claimable(challenger),
            IBond(address(bond)).reservedOf(attester),
            token.balanceOf(CifTypes.BURN_ADDRESS) - burnBefore
        ];

        vm.revertToState(snap);
        vm.warp(tStar); // close first
        _api().close(c.id);
        t3.settle(claimId);
        uint256[5] memory second = [
            uint256(_api().statusOf(c.id)),
            t3.claimable(requester),
            t3.claimable(challenger),
            IBond(address(bond)).reservedOf(attester),
            token.balanceOf(CifTypes.BURN_ADDRESS) - burnBefore
        ];
        assertEq(first[0], ST_INDETERMINATE, "INDETERMINATE when settle comes first");
        assertEq(first[1], CHARGE, "the charge back, no indemnity");
        assertEq(first[2], 2 * B, "the challenger's own two bonds");
        assertEq(first[3], 0, "L released");
        assertEq(first[4], 0, "nothing burned");
        for (uint256 i; i < 5; ++i) {
            assertEq(first[i], second[i], "the same end whichever comes first");
        }
    }

    /// @notice PQ-0273 F6: the equivocation split rounds the payee's share down and burns the rest, so a signer that
    /// reports itself through another address keeps at most the unburned fraction (5,000 bps here), however small the
    /// stake.
    function test_the_equivocation_split_rounds_against_self_recovery() public {
        vm.prank(attester);
        bond.requestUnbond(STAKE - 3); // pending stake is out of reach: 3 units stay free
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.r = _receipt(c.id, c.p, bytes("answer: 41"), 7, 1);
        ReportLib.Bundle memory a = _signedWf(_report(c.r, bytes("answer: 41"), _proofs()), _keys(0, 1));
        CifTypes.Receipt memory rb = _receipt(c.id, c.p, bytes("answer: 42"), 7, 1);
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _keys(0, 1));
        vm.prank(finderAlias);
        hub.reportEquivocation(a, b);
        assertEq(token.balanceOf(finderAlias), 1, "the payee's share rounds down: floor(3 / 2)");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), 2, "the rest burns");
        assertEq(bond.bondOf(attester), STAKE - 3, "exactly the free stake was taken");
    }

    /// @notice PQ-0273 F7, policy changed in r49 (V20-O4) and the reason: the bond now records the proved offence, so the
    /// same conflicting pair reported again takes nothing. Kept-as-policy until r49 let a held-back pair take any free
    /// stake the signer deposited later, which voids the r45 floor's promise that the stake backing *current* receipts is
    /// reachable for *current* faults: a stale reporter could sweep it first. One offence now pays once, at the free stake
    /// it found, and a re-deposit backs the signer's future receipts. A key the first pair did not prove is still slashed
    /// by a later one (Slash.t.sol).
    function test_a_replayed_report_pays_once_and_the_redeposit_stays() public {
        Ctx memory c = _settled(STEPS, 5);
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _equivocate(c);
        uint256 pay = (1_000 * (10_000 - uint256(hub.equivocationBurnBps()))) / 10_000;
        for (uint256 i; i < 2; ++i) {
            token.mint(attester, 1_000);
            vm.prank(attester);
            bond.deposit(1_000);
            uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
            uint256 requesterBefore = token.balanceOf(requester);
            vm.prank(finderAlias);
            hub.reportEquivocation(a, b); // the same pair each time
            if (i == 0) {
                // the first adjudication of this fault: the deposit it finds is what the fault pays
                assertEq(token.balanceOf(requester) - requesterBefore, pay, "the first report pays");
                assertEq(token.balanceOf(CifTypes.BURN_ADDRESS) - burnBefore, 1_000 - pay, "the rest burns");
                assertEq(bond.bondOf(attester), STAKE, "exactly the new deposit was taken");
            } else {
                // the offence is on record: the replay takes nothing and the re-deposit backs future receipts
                assertEq(token.balanceOf(requester), requesterBefore, "a settled offence pays nobody again");
                assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), burnBefore, "and burns nothing");
                assertEq(bond.bondOf(attester), STAKE + 1_000, "the re-deposit stays");
            }
            assertEq(IBond(address(bond)).reservedOf(attester), L_S4, "L stays reserved");
        }
        assertTrue(bond.offenceSettled(keccak256(abi.encode(c.id, attester))), "the offence is on record");
    }

}

/// @title D6's horizon against a settle grace shorter than one turn (S4b review round 1, lead finding L2).
/// @notice T* must lie after the last second at which the longest game can still be decided. Otherwise a lie whose game is
/// played at every last allowed second is still undecided at T*, `close` makes the receipt INDETERMINATE, and its
/// attester keeps L. The fixture's grace (30 minutes) hides this; here it is 10 seconds, below the 30-second turn.
contract S4HorizonTest is T3Fixture {
    function _settleGrace() internal pure override returns (uint64) {
        return 10;
    }

    function test_t_star_is_after_the_last_second_the_longest_game_can_be_decided() public {
        Ctx memory c = _settled(STEPS, 5);
        uint64 readyAt = hub.requestOf(c.id).settledAt + WINDOW;
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        vm.warp(readyAt - 1); // the last second a claim may open
        vm.prank(challenger);
        bytes32 claimId = t3.challenge(o);

        // every move at its last allowed second
        DisputeBisection g = t3.game();
        vm.warp(g.claimOf(claimId).deadline);
        _defend(claimId, c.receipt);
        while (true) {
            DisputeBisection.Claim memory cl = g.claimOf(claimId);
            if (cl.hi == cl.lo + 1) break;
            uint32 mid = g.midOf(claimId);
            vm.warp(cl.deadline);
            vm.prank(stranger);
            t3.revealDefender(claimId, _at(c.receipt, mid));
            vm.warp(g.claimOf(claimId).deadline);
            vm.prank(stranger);
            t3.revealChallenger(claimId, _at(c.truth, mid));
        }
        uint64 lastDecision = g.claimOf(claimId).deadline;
        assertLt(lastDecision, t3.tStarOf(c.id), "T* is after the last second the game can be decided");

        vm.warp(lastDecision);
        DisputeBisection.Claim memory f = g.claimOf(claimId);
        vm.prank(stranger);
        g.decide(claimId, c.truth.st[f.lo], c.truth.st[f.hi], c.receipt.st[f.hi]);
        t3.settle(claimId);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID(), "the lie ends INVALID");
        vm.warp(t3.tStarOf(c.id));
        uint8 invalid = t3.STATUS_INVALID(); // read before the expectation, which the next call consumes
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, c.id, invalid));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), invalid, "and stays INVALID at T*: close refuses it");
    }
}
