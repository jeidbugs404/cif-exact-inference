// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {console2} from "forge-std/console2.sol";
import {T3Fixture} from "./T3.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {AttesterBond} from "../src/AttesterBond.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";

/// @title S4Gaps: demonstration tests for the known gaps in tier 3's money rules, run on the unchanged v19 release.
/// @notice Every test here passes because the gap it names is real, and it asserts the exact token amounts the gap moves
/// (`token.balanceOf`, `claimable`) rather than inequalities. Nothing in `src/` is modified; the fixture is `T3Fixture`
/// from `T3.t.sol`. Amounts in the fixture: escrow `E = unitPrice * maxUnits = 10 * 1000 = 10_000`, challenge bond
/// `B = E * 2000 / 10_000 = 2_000`, attester stake `STAKE = 5_000`, fee `100 bps`.
contract S4GapsTest is T3Fixture {
    /// @dev Addresses one owner holds besides the attester: the challenger alias, the requester alias, the finder alias.
    address internal cAlias = address(0xC0A1);
    address internal qAlias = address(0xB0A1);
    address internal finderAlias = address(0xA2A2);
    /// @dev A second challenger (V19-O5) and a copier (V19-O8).
    address internal c2 = address(0xC202);
    address internal copier = address(0xC0B1);

    // ---- helpers ---------------------------------------------------------------------------------------------------

    function _keys(uint256 a, uint256 b) internal view returns (uint256[] memory w) {
        w = new uint256[](2);
        w[0] = keys[a];
        w[1] = keys[b];
    }

    /// @dev Fund `who` and let it pay the dispute contract.
    function _fundT3(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.prank(who);
        token.approve(address(t3), type(uint256).max);
    }

    /// @dev Ask as `who`; the caller funds the escrow itself so the starting balances are known exactly.
    function _requestFrom(address who, InferenceHub.RequestParams memory p) internal returns (bytes32 id) {
        vm.startPrank(who);
        token.approve(address(hub), type(uint256).max);
        id = hub.request(p);
        vm.stopPrank();
    }

    /// @dev `_settled`, but the requester is chosen (the fixture's version asks as `requester`).
    function _settledFor(address who, uint32 steps, uint32 badIndex) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(who, c.p);
        c.truth = _trace(_states(_initial(c), steps));
        c.receipt = badIndex == 0 ? c.truth : _trace(_corrupt(c.truth.st, badIndex));
        _commit(c, c.receipt.st[steps]);
        _settleT3(c);
    }

    /// @dev A challenge opened and paid for by `who`.
    function _challengeBy(address who, Ctx memory c, Trace memory mine) internal returns (bytes32 claimId) {
        vm.prank(who);
        claimId = t3.challenge(_opening(c, mine));
    }

    /// @dev Play to convergence and stop there (no `decide`), so the game waits for a settlement nobody may make.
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

    /// @dev The `ChallengeSettled` numbers of a settlement, read from the event so `slashed` and `reward` are exact.
    function _settleEvent(bytes32 claimId) internal returns (uint8 outcome, uint256 slashed, uint256 reward) {
        vm.recordLogs();
        t3.settle(claimId);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(t3) && logs[i].topics[0] == ReceiptDispute.ChallengeSettled.selector) {
                assertEq(bytes32(logs[i].topics[1]), claimId, "the event is this claim's");
                (outcome, slashed, reward) = abi.decode(logs[i].data, (uint8, uint256, uint256));
                seen = true;
            }
        }
        assertTrue(seen, "ChallengeSettled was emitted");
    }

    /// @dev Two conflicting receipts for one request, both signed by `who`; the payload is a plain receipt report (the
    /// hub's equivocation path never reads the trace).
    function _conflicting(Ctx memory c, bytes memory outA, bytes memory outB, uint256[] memory who)
        internal
        returns (ReportLib.Bundle memory a, ReportLib.Bundle memory b)
    {
        CifTypes.Receipt memory ra = c.r;
        ra.outputCommitment = CifTypes.outputCommitment(c.id, outA);
        CifTypes.Receipt memory rb = c.r;
        rb.outputCommitment = CifTypes.outputCommitment(c.id, outB);
        a = _signedWf(_report(ra, outA, _proofs()), who);
        b = _signedWf(_report(rb, outB, _proofs()), who);
    }

    function _word(bytes memory b, uint256 off) internal pure returns (bytes32 w) {
        assembly {
            w := mload(add(add(b, 32), off))
        }
    }

    /// @dev The bitmap `ReportLib.quorum` would recover from a bundle's signatures over the fixture roster.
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

    // ---- 1. V19-O4 (dispute): a coalition of the attester's own addresses loses nothing --------------------------

    /// @dev V19-O4 (dispute): attester A also holds C' (the challenger) and Q' (the requester); A's receipt loses and
    /// every credit is withdrawn. The three end with exactly the token they started with: the slash is paid to C' and Q'
    /// and the charge is paid to A, so the only address that can never be paid is the one the release does not have.
    function test_gap_v19_o4_dispute_coalition_recovers_everything() public {
        _fundT3(cAlias, 100_000);
        token.mint(qAlias, 10_000);
        uint256 startTotal =
            token.balanceOf(attester) + bond.bondOf(attester) + token.balanceOf(cAlias) + token.balanceOf(qAlias);
        assertEq(startTotal, 5_000 + 100_000 + 10_000);

        Ctx memory c;
        c.p = _t3Params();
        c.id = _requestFrom(qAlias, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 5));
        _commit(c, c.receipt.st[STEPS]);
        _settleT3(c);
        assertEq(hub.claimable(attester), 70, "the charge is paid out at settlement");
        assertEq(hub.claimable(qAlias), 9_930, "the unspent escrow");
        assertEq(hub.claimable(treasury), 0, "fee is zero at 7 units of 10");

        bytes32 claimId = _challengeBy(cAlias, c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        (uint8 outcome, uint256 slashed, uint256 reward) = _settleEvent(claimId);
        assertEq(outcome, t3.OUTCOME_CHALLENGER_WON());
        assertEq(slashed, STAKE, "the whole bond");
        assertEq(reward, B);
        assertEq(bond.bondOf(attester), 0);
        assertEq(t3.claimable(cAlias), 2 * B + B);
        assertEq(t3.claimable(qAlias), STAKE - B);

        vm.prank(attester);
        hub.withdraw(attester);
        vm.prank(qAlias);
        hub.withdraw(qAlias);
        vm.prank(cAlias);
        t3.withdraw();
        vm.prank(qAlias);
        t3.withdraw();

        uint256 endTotal =
            token.balanceOf(attester) + bond.bondOf(attester) + token.balanceOf(cAlias) + token.balanceOf(qAlias);
        console2.log("V19-O4 dispute: coalition held before", startTotal);
        console2.log("V19-O4 dispute: coalition holds after", endTotal);
        console2.log("V19-O4 dispute: attester kept (charge)", token.balanceOf(attester));
        assertEq(endTotal, startTotal, "the coalition loses nothing at all");
        assertEq(token.balanceOf(attester), 70);
        assertEq(token.balanceOf(cAlias), 102_000);
        assertEq(token.balanceOf(qAlias), 12_930);
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), 0, "nothing was burned");

        // The same coalition again, with the whole escrow charged: the service fee is the only value that leaves, and no
        // penalty follows the lost game. (At 7 units the fee above rounds to zero, so that round shows the exact equality.)
        token.mint(attester, STAKE);
        vm.prank(attester);
        bond.deposit(STAKE);
        token.mint(qAlias, 10_000);
        uint256 startCharged = token.balanceOf(attester) + bond.bondOf(attester) + token.balanceOf(cAlias)
            + token.balanceOf(qAlias);
        Ctx memory d;
        d.p = _t3Params();
        d.id = _requestFrom(qAlias, d.p);
        d.truth = _trace(_states(_initial(d), STEPS));
        d.receipt = _trace(_corrupt(d.truth.st, 5));
        _commit(d, d.receipt.st[STEPS]);
        d.r.units = 1000; // charge = 10_000; fee = 100; payout = 9_900
        _settleT3(d);
        assertEq(hub.claimable(treasury), 100, "the service fee");
        assertEq(hub.claimable(attester), 9_900);
        bytes32 claimId2 = _challengeBy(cAlias, d, d.truth);
        _defend(claimId2, d.receipt);
        _play(claimId2, d.truth, d.receipt);
        _settleEvent(claimId2);
        assertEq(bond.bondOf(attester), 0);
        vm.prank(attester);
        hub.withdraw(attester);
        vm.prank(cAlias);
        t3.withdraw();
        vm.prank(qAlias);
        t3.withdraw();
        uint256 endCharged = token.balanceOf(attester) + bond.bondOf(attester) + token.balanceOf(cAlias)
            + token.balanceOf(qAlias);
        console2.log("V19-O4 dispute: coalition held before (charged)", startCharged);
        console2.log("V19-O4 dispute: coalition holds after (charged)", endCharged);
        console2.log("V19-O4 dispute: value that left the coalition", startCharged - endCharged);
        assertEq(endCharged + 100, startCharged, "the fee is the only value that left the coalition");
        assertEq(hub.claimable(treasury), 100, "credited, not yet withdrawn");
        vm.prank(treasury);
        hub.withdraw(treasury);
        assertEq(token.balanceOf(treasury), 100);
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), 0, "still nothing burned");
    }

    // ---- 2. V19-O4 (hub): a double signer reports itself from another address --------------------------------------

    /// @dev V19-O4 (hub), open request: A signed two conflicting receipts; the finder alias it also holds reports them
    /// while the request is open, so the beneficiary is the reporter and A's whole stake comes back to the owner.
    function test_gap_v19_o4_hub_open_request_self_report_via_second_address() public {
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.r = _receipt(c.id, c.p, bytes("answer: 41"), 7, 1);
        ReportLib.Bundle memory a = _signedWf(_report(c.r, bytes("answer: 41"), _proofs()), _keys(0, 1));
        CifTypes.Receipt memory rb = _receipt(c.id, c.p, bytes("answer: 42"), 7, 1);
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _keys(0, 1));
        assertEq(_recoveredBitmap(a), uint32(3), "keys[0] (the attester) and keys[1] signed");
        assertEq(_recoveredBitmap(b), uint32(3));

        assertEq(bond.bondOf(attester), STAKE);
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Open));
        vm.prank(finderAlias);
        hub.reportEquivocation(a, b);

        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Voided));
        assertEq(hub.claimable(requester), 10_000, "the requester is refunded in full");
        assertEq(token.balanceOf(finderAlias), STAKE, "the finder is paid the whole slash");
        assertEq(bond.bondOf(attester), 0);
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), 0, "the self-payment exception did not fire");
        console2.log("V19-O4 hub/open: attester bond slashed", STAKE);
        console2.log("V19-O4 hub/open: finder alias received", token.balanceOf(finderAlias));
        console2.log("V19-O4 hub/open: burned", token.balanceOf(CifTypes.BURN_ADDRESS));
    }

    /// @dev V19-O4 (hub), settled request: the requester is the beneficiary, so a requester address the attester also
    /// holds receives the whole equivocation slash of the signer.
    function test_gap_v19_o4_hub_settled_request_via_requester_address() public {
        Ctx memory c = _settledFor(qAlias, STEPS, 5);
        uint64 lock = hub.requestOf(c.id).settledAt + WINDOW;
        assertEq(bond.lockedUntil(attester), lock, "the settlement lock is on");
        assertEq(bond.slashableOf(attester), STAKE);
        uint256 qBefore = token.balanceOf(qAlias);
        assertEq(qBefore, 0, "the requester paid the whole escrow");

        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, _proofs()), _keys(0, 1));
        CifTypes.Receipt memory rb = c.r;
        rb.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 42"));
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _keys(0, 1));
        hub.reportEquivocation(a, b);

        assertEq(token.balanceOf(qAlias), qBefore + STAKE, "the slash goes to the requester address");
        assertEq(bond.bondOf(attester), 0);
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), 0);
        assertTrue(hub.requestOf(c.id).tainted);
        assertFalse(hub.isFinal(c.id));
        console2.log("V19-O4 hub/settled: requester alias received", token.balanceOf(qAlias));
        console2.log("V19-O4 hub/settled: attester bond left", bond.bondOf(attester));
    }

    // ---- 3. V19-O5: a second claim against the same receipt takes stake bonded after the first ----------------------

    /// @dev V19-O5: two claims with different roots against one lying receipt; the first wins and takes the whole bond; A
    /// tops up for other work; the second claim's still-live hold makes the top-up slashable and the second win takes it.
    function test_gap_v19_o5_a_second_claim_takes_the_top_up() public {
        _fundT3(c2, 100_000);
        Ctx memory c = _settled(STEPS, 5);
        bytes32 first = _challenge(c, c.truth);
        // a second, different root: the true trace with its last state moved, so only the root differs
        Trace memory alt = _trace(_corrupt(c.truth.st, STEPS));
        bytes32 second = _challengeBy(c2, c, alt);
        assertTrue(first != second);
        assertEq(t3.liveChallenges(c.id), 2);
        assertEq(bond.holdsOf(attester), 2);

        _defend(first, c.receipt);
        _play(first, c.truth, c.receipt);
        (, uint256 slashed1,) = _settleEvent(first);
        assertEq(slashed1, STAKE, "the first win takes the whole bond");
        assertEq(bond.bondOf(attester), 0);
        assertEq(bond.holdsOf(attester), 1, "the second claim's hold stands");

        token.mint(attester, STAKE);
        vm.prank(attester);
        bond.deposit(STAKE);
        assertEq(bond.slashableOf(attester), STAKE, "the top-up is slashable at once under the second hold");

        uint256 qBefore = t3.claimable(requester);
        _defend(second, c.receipt);
        _play(second, alt, c.receipt);
        (, uint256 slashed2, uint256 reward2) = _settleEvent(second);
        assertEq(slashed2, STAKE, "the second win takes the top-up");
        assertEq(reward2, B);
        assertEq(bond.bondOf(attester), 0);
        assertEq(t3.claimable(requester) - qBefore, STAKE - B, "the rest of the top-up to the requester");
        assertEq(t3.claimable(c2), 2 * B + B);
        assertEq(t3.liveChallenges(c.id), 0);
        console2.log("V19-O5: first slash", slashed1);
        console2.log("V19-O5: top-up deposited", STAKE);
        console2.log("V19-O5: second slash", slashed2);
        console2.log("V19-O5: attester bond after", bond.bondOf(attester));
    }

    // ---- 4. V19-O6: an equivocation slash first leaves the honest challenger no reward -----------------------------

    /// @dev V19-O6: A is slashed by the hub for equivocation while an honest challenger's winning game is finished but
    /// unsettled; the dispute's own slash then finds nothing, so the challenger's reward is 0 and only its `2B` returns.
    function test_gap_v19_o6_equivocation_slash_leaves_the_challenger_no_reward() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        assertEq(t3.game().claimOf(claimId).winner, address(t3), "the game is decided for the challenger");
        assertEq(bond.slashableOf(attester), STAKE, "the live challenge holds the bond");

        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, _proofs()), _keys(0, 1));
        CifTypes.Receipt memory rb = c.r;
        rb.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 42"));
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _keys(0, 1));
        hub.reportEquivocation(a, b);
        assertEq(bond.bondOf(attester), 0, "the hub took the whole bond first");

        uint256 chBefore = t3.claimable(challenger);
        (uint8 outcome, uint256 slashed, uint256 reward) = _settleEvent(claimId);
        assertEq(outcome, t3.OUTCOME_CHALLENGER_WON());
        assertEq(slashed, 0, "nothing left to slash");
        assertEq(reward, 0, "the reward is zero");
        assertEq(t3.claimable(challenger) - chBefore, 2 * B, "the challenger gets its front back");
        assertEq(t3.claimable(requester), 0, "the dispute paid the requester nothing");
        assertEq(t3.claimable(attester), 0);
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), 0);
        console2.log("V19-O6: challenger reward", reward);
        console2.log("V19-O6: challenger credited", t3.claimable(challenger));
        console2.log("V19-O6: challenger paid in", 2 * B);
    }

    // ---- 5. V19-O7: a no-winner game leaves the lying receipt able to become final ---------------------------------

    /// @dev V19-O7: an honest challenger converges the game against a lying receipt and nobody calls `decide` in time;
    /// `forfeit` refunds both sides with no winner, so no taint is written and, with no live claim left, `finalize`
    /// succeeds and `isFinal` is true for the receipt that was never disproved.
    function test_gap_v19_o7_a_no_winner_game_leaves_the_receipt_final() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _converge(claimId, c.truth, c.receipt);
        DisputeBisection g = t3.game();
        vm.warp(g.claimOf(claimId).deadline + 1);
        g.forfeit(claimId);
        assertEq(g.claimOf(claimId).winner, address(0), "no winner");
        (uint8 outcome,,) = _settleEvent(claimId);
        assertEq(outcome, t3.OUTCOME_NO_WINNER());
        assertEq(t3.claimable(challenger), 2 * B);
        assertEq(t3.liveChallenges(c.id), 0);
        assertFalse(hub.requestOf(c.id).tainted, "a no-winner game taints nothing");

        uint64 readyAt = hub.requestOf(c.id).settledAt + WINDOW;
        vm.warp(readyAt);
        // the view already answers true (the window has closed and no claim is live) while the consumer's record is not
        // yet final: `finalize` writes `final_` and emits
        assertTrue(hub.isFinal(c.id), "isFinal already true once the window closes");
        assertFalse(hub.resultOf(c.id).final_, "the consumer record waits for finalize");
        hub.finalize(c.id);
        assertTrue(hub.isFinal(c.id), "the lying receipt is final");
        assertTrue(hub.resultOf(c.id).final_);
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled));
        console2.log("V19-O7: receipt final after a no-winner game", hub.resultOf(c.id).final_ ? uint256(1) : uint256(0));
    }

    // ---- 6. V19-O8: a copied opening owns the claim and its reward --------------------------------------------------

    /// @dev V19-O8: a claim id binds the request and the challenger's root, not the challenger. A copier sends the
    /// honest challenger's opening first; the honest call then reverts `ClaimExists`, and the copier collects `R`.
    function test_gap_v19_o8_a_copied_opening_owns_the_claim_and_its_reward() public {
        _fundT3(copier, 100_000);
        Ctx memory c = _settled(STEPS, 5);
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        bytes32 expected = t3.claimIdOf(c.id, c.truth.root);

        vm.prank(copier);
        bytes32 claimId = t3.challenge(o);
        assertEq(claimId, expected, "the id comes from the request and the root");
        assertEq(t3.challengeOf(claimId).challenger, copier, "the copier owns the claim");

        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ClaimExists.selector, claimId));
        vm.prank(challenger);
        t3.challenge(o);
        assertEq(t3.challengeOf(claimId).challenger, copier, "the honest challenger never took it over");
        assertEq(bond.holdsOf(attester), 1, "only the copier's hold");

        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        uint256 before = token.balanceOf(copier);
        (, uint256 slashed, uint256 reward) = _settleEvent(claimId);
        assertEq(slashed, STAKE);
        assertEq(reward, B, "the copier takes the reward");
        assertEq(t3.claimable(copier), 2 * B + B);
        vm.prank(copier);
        t3.withdraw();
        assertEq(token.balanceOf(copier), before + 2 * B + B);
        assertEq(t3.claimable(challenger), 0, "the honest challenger got nothing");
        assertEq(token.balanceOf(challenger), 100_000, "and paid nothing");
        console2.log("V19-O8: copier paid in", 2 * B);
        console2.log("V19-O8: copier withdrew", 2 * B + B);
        console2.log("V19-O8: honest challenger net", int256(token.balanceOf(challenger)) - int256(100_000));
    }

    // ---- 7. V19-O9: equivocation evidence after finality undoes it -------------------------------------------------

    /// @dev V19-O9: a tier-3 request is final; conflicting-receipt evidence then taints it, `isFinal` turns false, and
    /// the money already paid stays where it is (the release has no escrow to reclaim).
    function test_gap_v19_o9_equivocation_after_finality_undoes_it() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 readyAt = hub.requestOf(c.id).settledAt + WINDOW;
        vm.warp(readyAt);
        assertTrue(hub.isFinal(c.id));
        hub.finalize(c.id);
        assertTrue(hub.isFinal(c.id), "final before the evidence");
        assertTrue(hub.resultOf(c.id).final_);
        uint256 paidToAttester = hub.claimable(attester);
        uint256 refunded = hub.claimable(requester);
        assertEq(paidToAttester, 70);
        assertEq(refunded, 9_930);

        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, _proofs()), _keys(0, 1));
        CifTypes.Receipt memory rb = c.r;
        rb.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 42"));
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _keys(0, 1));
        hub.reportEquivocation(a, b);

        assertFalse(hub.isFinal(c.id), "isFinal turned false");
        assertFalse(hub.resultOf(c.id).final_, "the consumer result is not final");
        assertFalse(hub.requestOf(c.id).finalized);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(hub.claimable(attester), paidToAttester, "the payment is not reclaimed");
        assertEq(hub.claimable(requester), refunded, "the refund is not reclaimed");
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, c.id));
        hub.finalize(c.id);
        console2.log("V19-O9: isFinal before", uint256(1));
        console2.log("V19-O9: isFinal after", hub.isFinal(c.id) ? 1 : 0);
        console2.log("V19-O9: attester payment kept", hub.claimable(attester));
    }

    // ---- 8. V19-O10: an unsettled claim keeps finality unbounded --------------------------------------------------

    /// @dev V19-O10: a challenge nobody moves or settles keeps `finalize` reverting `DisputeLive` however far time
    /// advances; no deadline in the release ends it without someone calling `settle` or `forfeit`.
    function test_gap_v19_o10_an_unsettled_claim_keeps_finalize_reverting() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _challenge(c, c.truth);
        assertEq(t3.liveChallenges(c.id), 1);
        uint64 readyAt = hub.requestOf(c.id).settledAt + WINDOW;
        vm.warp(block.timestamp + 365 days);
        assertTrue(block.timestamp > readyAt);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.DisputeLive.selector, 1));
        hub.finalize(c.id);
        assertFalse(hub.isFinal(c.id));
        assertEq(t3.liveChallenges(c.id), 1);
        assertFalse(hub.requestOf(c.id).tainted, "the receipt still stands");
        uint64 answerDeadline = t3.game().claimOf(claimId).deadline;
        assertTrue(block.timestamp > answerDeadline, "the game's own deadline is long past");
        console2.log("V19-O10: days advanced", uint256(365));
        console2.log("V19-O10: live challenges", t3.liveChallenges(c.id));
        console2.log("V19-O10: finalize reverts DisputeLive", uint256(1));
    }

    // ---- 9. fee: the attester keeps its payment after the receipt loses --------------------------------------------

    /// @dev fee: with the whole escrow charged (1000 units), the attester withdraws its 9,900-token payout right after
    /// settlement; an honest challenger then wins and slashes the bond, and the attester keeps the payment: the requester
    /// gets no part of the charge back (its only inflow is the slash remainder from the bond).
    function test_gap_fee_the_attester_keeps_its_payment_after_losing() public {
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 5));
        _commit(c, c.receipt.st[STEPS]);
        c.r.units = 1000; // charge the whole escrow: fee = 10_000 * 100 / 10_000 = 100
        _settleT3(c);
        assertEq(hub.claimable(attester), 9_900);
        assertEq(hub.claimable(treasury), 100);
        assertEq(hub.claimable(requester), 0, "nothing left unspent");
        vm.prank(attester);
        hub.withdraw(attester);
        assertEq(token.balanceOf(attester), 9_900);

        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        (, uint256 slashed,) = _settleEvent(claimId);
        assertEq(slashed, STAKE, "only the bond answers the fault");
        assertEq(bond.bondOf(attester), 0);
        assertEq(token.balanceOf(attester), 9_900, "the payment stays with the attester");
        assertEq(hub.claimable(requester), 0, "the charge was never held: no refund");
        vm.prank(requester);
        t3.withdraw();
        assertEq(token.balanceOf(requester), 3_000, "only the slash remainder");
        vm.prank(treasury);
        hub.withdraw(treasury);
        assertEq(token.balanceOf(treasury), 100, "the treasury fee survives the fault");
        console2.log("fee: attester payment kept", token.balanceOf(attester));
        console2.log("fee: treasury kept", token.balanceOf(treasury));
        console2.log("fee: requester got back", token.balanceOf(requester));
    }

    // ---- 10. admission: a tier-3 receipt settles with a one-unit bond, and a lost game takes only that -------------

    /// @dev admission: a tier-3 receipt settles for an attester whose whole bond is one token unit, and a lost game
    /// slashes exactly one; with no bond at all a second receipt still settles and the lost game takes nothing.
    function test_gap_admission_a_one_unit_bond_settles_and_is_all_that_is_slashed() public {
        vm.prank(attester);
        bond.requestUnbond(STAKE - 1);
        vm.warp(block.timestamp + 7 days);
        vm.prank(attester);
        assertEq(bond.withdraw(), STAKE - 1);
        assertEq(bond.bondOf(attester), 1);

        Ctx memory c = _settled(STEPS, 5);
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled), "settled on a 1-unit bond");
        assertEq(bond.bondOf(attester), 1);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        (, uint256 slashed1, uint256 reward1) = _settleEvent(claimId);
        assertEq(slashed1, 1, "the whole bond, one unit");
        assertEq(reward1, 1);
        assertEq(t3.claimable(challenger), 2 * B + 1);
        assertEq(t3.claimable(requester), 0);
        assertEq(bond.bondOf(attester), 0);

        Ctx memory c0 = _settled(STEPS, 5);
        assertEq(uint8(hub.requestOf(c0.id).status), uint8(InferenceHub.Status.Settled), "settled with no bond at all");
        assertEq(bond.bondOf(attester), 0);
        bytes32 claimId0 = _challenge(c0, c0.truth);
        _defend(claimId0, c0.receipt);
        _play(claimId0, c0.truth, c0.receipt);
        (, uint256 slashed0, uint256 reward0) = _settleEvent(claimId0);
        assertEq(slashed0, 0);
        assertEq(reward0, 0);
        assertEq(t3.claimable(challenger), 4 * B + 1, "two fronts and one unit only");
        console2.log("admission: bond at settlement", uint256(1));
        console2.log("admission: first game slashed", slashed1);
        console2.log("admission: second game slashed (zero bond)", slashed0);
    }

    // ---- 11. V19-O11: a quorum names a member that did not sign --------------------------------------------------

    /// @dev V19-O11: the quorum signed by keys[1] and keys[2] has its attester bitmap naming roster[0] (bitmap 1), which
    /// did not sign. Settlement succeeds; the named member's bond is locked (its ready unbond cannot be withdrawn) and a
    /// lost game slashes the whole bond, pending part included.
    function test_gap_v19_o11_an_unsigned_member_is_named_locked_and_slashed() public {
        vm.prank(attester);
        bond.requestUnbond(4_000);
        vm.warp(block.timestamp + 7 days); // the unbond is ready: only a lock can stop it

        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 5));
        _commit(c, c.receipt.st[STEPS]);

        ReportLib.Bundle memory b = _signedWf(_t3Report(c), _keys(1, 2));
        uint32 signed_ = _recoveredBitmap(b);
        assertEq(signed_, uint32(6), "keys[1] and keys[2] signed");
        assertEq(signed_ & 1, 0, "the named attester (bit 0) did not sign");
        assertEq(c.r.attesterBitmap, 1, "the receipt names roster[0]");
        hub.settle(b);
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled), "settlement succeeds");
        assertEq(t3.settledTraceOf(c.id), CifTypes.traceLeaf(c.leaf));

        uint64 until = hub.requestOf(c.id).settledAt + WINDOW;
        assertEq(bond.lockedUntil(attester), until);
        assertEq(bond.pendingOf(attester), 4_000);
        assertEq(bond.readyAt(attester), uint64(block.timestamp));
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.StillLocked.selector, attester, until));
        vm.prank(attester);
        bond.withdraw();

        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        (, uint256 slashed,) = _settleEvent(claimId);
        assertEq(slashed, STAKE, "the whole bond, pending part included");
        assertEq(bond.bondOf(attester), 0);
        assertEq(bond.pendingOf(attester), 0, "the pending part went with it");
        assertEq(t3.claimable(challenger), 2 * B + B);
        assertEq(t3.claimable(requester), STAKE - B);
        console2.log("V19-O11: signers bitmap", signed_);
        console2.log("V19-O11: named attester bit", uint256(1));
        console2.log("V19-O11: bond slashed", slashed);
    }
}
