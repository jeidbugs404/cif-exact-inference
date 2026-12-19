// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {Base, TestToken} from "./Base.sol";
import {TraceKit} from "./TraceKit.sol";
import {ToyTraceSpec} from "./ToyTraceSpec.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import "../src/CifErrorCodes.sol";
import {IReceiptDisputes} from "../src/IReceiptDisputes.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {ReceiptDispute, DefenderSeat, ApproveFailed} from "../src/ReceiptDispute.sol";
import {ITraceSpec} from "../src/ITraceSpec.sol";

/// @dev v21 D14: the pre-D14 watcher parameters (D14 off: registry 0, k = 0), for tests that build a dispute contract
/// directly and must keep their meaning.
function _offWatch() pure returns (ReceiptDispute.Watchers memory) {
    return ReceiptDispute.Watchers({registry: address(0), k: 0, w: 0, drawDelay: 0, blockSeconds: 0, commitWindow: 0});
}

/// @notice v17: tier 3, the bisection game bound to the receipts the hub settled. Every receipt here commits to a toy
/// trace in its evidence root; a "lying" receipt is one whose trace takes a real arithmetic wrong step.
/// @dev A specification that declares no state size; the dispute contract must refuse it.
contract ZeroStateSpec is ToyTraceSpec {
    function maxStateBytes() external pure override returns (uint256) {
        return 0;
    }
}

abstract contract T3Fixture is Base, TraceKit {
    struct Ctx {
        bytes32 id;
        InferenceHub.RequestParams p;
        CifTypes.Receipt r;
        CifTypes.TraceLeaf leaf;
        bytes32[] tracePath;
        Trace receipt; // the trace the receipt commits to
        Trace truth; // the true execution
        bytes output;
    }

    address internal challenger = address(0xC4A1);
    address internal stranger = address(0x5743);
    address internal attester; // roster[0]: the receipt's single attester (bitmap 1)
    uint256 internal constant STAKE = 5_000;
    uint256 internal constant B = 2_000; // bondFor(_t3Params()): 20% of the 10_000 escrow
    // v20 D2's liability L = I + R + K on the fixture's E = 10_000 escrow (indemnity 1_000 bps, penalty 2_000 bps)
    uint256 internal constant INDEMNITY = 1_000; // I, credited to the requester from the discharged reservation (v20.1 D9)
    uint256 internal constant PENALTY = 2_000; // K, credited to the burn address from the discharged reservation
    uint256 internal constant RECOVERY = 2_000; // R = B, the requester's recovery bonus, paid with I at a fault (D5′)
    uint256 internal constant CHARGE = 70; // the 7 units a receipt of this fixture charges at 10 per unit (D3)
    uint32 internal constant STEPS = 8;
    uint64 internal constant WINDOW = 2 hours;
    uint256 internal seq;

    function setUp() public virtual {
        withT3 = true;
        _deployAll(true, true, 100);
        attester = roster[0];
        token.mint(attester, STAKE);
        vm.startPrank(attester);
        token.approve(address(bond), type(uint256).max);
        bond.deposit(STAKE);
        vm.stopPrank();
        token.mint(challenger, 100_000);
        vm.prank(challenger);
        token.approve(address(t3), type(uint256).max);
        _afterSetUp();
    }

    /// @dev A fixture hook after the standard deployment and deposits; `Base`'s meaning is unchanged when it does nothing.
    function _afterSetUp() internal virtual {}

    // ---- fixtures --------------------------------------------------------------------------------------------------

    /// @dev The finality window of the fixture's tier-3 requests.
    function _window() internal pure virtual returns (uint64) {
        return WINDOW;
    }

    function _t3Params() internal view returns (InferenceHub.RequestParams memory p) {
        p = _params();
        p.tier = CifTypes.TIER_T3;
        p.k = 1;
        p.runtimeClass = runtime.runtimeClass;
        p.finalityWindow = _window();
        p.callbackGas = 0;
    }

    function _signedWf(bytes memory payload, uint256[] memory who) internal returns (ReportLib.Bundle memory) {
        return _bundle(
            _raw(keccak256(abi.encode("e", ++seq)), DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload),
            who
        );
    }

    function _initial(Ctx memory c) internal view returns (uint128) {
        return _dec(toySpec.initialState(c.id, c.p.queryCommitment, c.p.paramsDigest, c.p.modelRoot));
    }

    /// @dev Request, execute and settle a tier-3 job. `badIndex == 0` gives an honest receipt; otherwise the receipt's
    /// trace takes a wrong step into `badIndex`. Its output is always its own trace's final state.
    function _settled(uint32 steps, uint32 badIndex) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), steps));
        c.receipt = badIndex == 0 ? c.truth : _trace(_corrupt(c.truth.st, badIndex));
        _commit(c, c.receipt.st[steps]);
        _settleT3(c);
    }

    /// @dev Build the receipt: its trace leaf sits next to one other evidence item under `evidenceRoot`.
    function _commit(Ctx memory c, bytes memory output) internal view {
        uint32 n = _steps(c.receipt);
        c.output = output;
        c.leaf = CifTypes.TraceLeaf({
            traceRoot: c.receipt.root,
            steps: n,
            specId: t3.spec().specId(),
            finalStateHash: keccak256(c.receipt.st[n])
        });
        bytes32 other = keccak256("quote digest of the executor");
        c.tracePath = new bytes32[](1);
        c.tracePath[0] = other;
        c.r = _receipt(c.id, c.p, c.output, 7, 1);
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), other);
    }

    /// @dev A tier-3 report: the receipt report's fields, then the trace leaf and its path, then the named attester's own
    /// signature over the receipt digest (v20 D2: forwarder mode carries no signatures).
    function _t3Report(Ctx memory c) internal view returns (bytes memory) {
        return _t3Report(c, bytes(""));
    }

    function _t3Report(Ctx memory c, bytes memory payees) internal view returns (bytes memory) {
        bytes memory body = abi.encode(
            ReceiptDispute.TraceReport({
                kind: CifTypes.KIND_RECEIPT,
                receipt: c.r,
                output: c.output,
                proofs: _proofs(),
                payees: payees,
                trace: c.leaf,
                tracePath: c.tracePath
            })
        );
        return abi.encodePacked(body, _sig(keys[0], CifTypes.receiptDigest(c.r)));
    }

    function _settleT3(Ctx memory c) internal {
        hub.settle(_signedWf(_t3Report(c), _firstF1()));
    }

    function _opening(Ctx memory c, Trace memory mine) internal pure returns (ReceiptDispute.Opening memory o) {
        uint32 n = _steps(mine);
        o = ReceiptDispute.Opening({
            receipt: c.r,
            trace: c.leaf,
            rootChallenger: mine.root,
            first: _at(mine, 0),
            last: _at(mine, n)
        });
    }

    /// @dev A hub, and a fresh bond contract in the fixture's token, both naming the next creation: the dispute contract
    /// created next is fully wired. As in `Base`, the first call measures whether a call moves this contract's nonce; one
    /// wiring call follows it before the hub is created, so the dispute contract is `step + 1` creations ahead. The bond
    /// contract names it the reserver only: it holds no slasher role (v20.1 D13).
    function _wiredHub() internal returns (InferenceHub) {
        AttesterBond s = new AttesterBond(IToken(address(token)), 7 days, 0);
        uint64 n = vm.getNonce(address(this));
        s.addSlasher(address(reg));
        uint64 step = vm.getNonce(address(this)) - n;
        address next = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + step + 1);
        s.setReserver(next);
        return new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, s, IReceiptDisputes(next), 5_000
        );
    }

    /// @dev A signing quorum of two roster keys: for a receipt whose attester bit must be one of the recovered signers
    /// (v20 D2, V19-O11).
    function _twoSigners(uint256 a, uint256 b) internal view returns (uint256[] memory w) {
        w = new uint256[](2);
        w[0] = keys[a];
        w[1] = keys[b];
    }

    /// @dev Open a claim as the fixture's challenger.
    function _challenge(Ctx memory c, Trace memory mine) internal returns (bytes32 claimId) {
        claimId = _open(challenger, _opening(c, mine));
    }

    function _defend(bytes32 claimId, Trace memory r) internal {
        vm.prank(stranger); // anyone holding the trace may defend
        t3.defend(claimId, _at(r, 0), _at(r, _steps(r)));
    }

    /// @dev Play to convergence and decide; both sides' moves are made by strangers.
    function _play(bytes32 claimId, Trace memory mine, Trace memory r) internal {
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
        DisputeBisection.Claim memory f = g.claimOf(claimId);
        vm.prank(stranger);
        g.decide(claimId, mine.st[f.lo], mine.st[f.hi], r.st[f.hi]);
    }

    /// @dev Open a claim as `who`: the only way a test or bench opens one (S4c; the S4b form, which commits first, is
    /// kept in `s4/c/S4C-prefix-helper.sol.txt` for the failing-first copy).
    function _open(address who, ReceiptDispute.Opening memory o) internal returns (bytes32 claimId) {
        vm.prank(who);
        return t3.challenge(o);
    }
}

contract T3Test is T3Fixture {
    // ---- the two ways a dispute ends ---------------------------------------------------------------------------------

    function test_a_lying_receipt_is_tainted_and_its_attester_slashed() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _challenge(c, c.truth);
        assertEq(t3.liveChallenges(c.id), 1);
        assertEq(token.balanceOf(challenger), 100_000 - 2 * B);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        assertEq(t3.game().claimOf(claimId).winner, address(t3));
        t3.settle(claimId);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(t3.liveChallenges(c.id), 0);
        assertEq(bond.bondOf(attester), 0, "L = I + R + K is the whole stake");
        assertEq(bond.holdsOf(attester), 0, "tier 3 places no hold (D1)");
        // v20 D2/D5′ and v20.1 D9: the liability is discharged into the dispute contract, which credits I + R to the
        // requester and K to the burn address; v20 D3 refunds the held charge to the requester
        assertEq(t3.claimable(challenger), 2 * B);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "the held charge and I + R are the requester's");
        assertEq(token.balanceOf(requester), 0, "nothing is pushed to the requester");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY, "the penalty is credited to the burn address");
        assertEq(t3.claimable(attester), 0, "no defender's share when the receipt falls");
        assertEq(token.balanceOf(address(t3)), 2 * B + CHARGE + INDEMNITY + RECOVERY + PENALTY);
        vm.prank(challenger);
        t3.withdraw();
        vm.prank(requester);
        t3.withdraw();
        t3.burn();
        assertEq(token.balanceOf(challenger), 100_000);
        assertEq(token.balanceOf(requester), INDEMNITY + RECOVERY + CHARGE);
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), PENALTY, "the penalty is burned");
        assertEq(token.balanceOf(address(t3)), 0);
        // a disproven result never becomes final
        vm.warp(block.timestamp + WINDOW);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, c.id));
        hub.finalize(c.id);
    }

    function test_an_honest_receipt_survives_a_lying_challenger_and_finality_waits_for_the_game() public {
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 3));
        uint64 readyAt = hub.requestOf(c.id).settledAt + WINDOW;
        vm.warp(readyAt - 1); // the last second a challenge may open
        bytes32 claimId = _challenge(c, lie);
        _defend(claimId, c.receipt);
        // the finality window closes while the game is still running: finality waits
        vm.warp(readyAt);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.DisputeLive.selector, 1));
        hub.finalize(c.id);
        assertFalse(hub.isFinal(c.id), "a live challenge may still disprove it");
        _play(claimId, lie, c.receipt);
        assertEq(t3.game().claimOf(claimId).winner, address(t3.seat()));
        // the game is over but not applied: still live
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.DisputeLive.selector, 1));
        hub.finalize(c.id);
        assertFalse(hub.isFinal(c.id));
        uint256 share = (B * t3.defendBps()) / 10_000;
        assertEq(share, B / 2);
        vm.expectEmit(address(t3));
        emit ReceiptDispute.DefenderPaid(claimId, attester, share);
        t3.settle(claimId);
        assertTrue(hub.isFinal(c.id), "final once the last challenge is settled, before anyone calls finalize");
        assertFalse(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), STAKE);
        assertEq(bond.holdsOf(attester), 0);
        // the challenger gets the front back; of its own bond the attester the receipt names gets the defender's share
        // and the rest is burned; the stranger who made every defending move gets nothing
        assertEq(t3.claimable(challenger), B);
        assertEq(t3.claimable(attester), share);
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), B - share);
        assertEq(t3.claimable(stranger), 0);
        assertEq(t3.claimable(address(t3.seat())), 0, "the winning seat is credited nothing");
        assertEq(t3.claimable(requester), 0);
        assertEq(token.balanceOf(address(t3)), 2 * B + CHARGE, "the 2B and the held charge (D3)");
        assertEq(token.balanceOf(address(t3.seat())), 0);
        t3.burn();
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), B - share);
        uint256 had = token.balanceOf(attester);
        vm.prank(attester);
        assertEq(t3.withdraw(), share);
        assertEq(token.balanceOf(attester), had + share);
        vm.prank(challenger);
        assertEq(t3.withdraw(), B);
        assertEq(token.balanceOf(address(t3)), CHARGE, "the charge waits for VALID (D3)");
        hub.finalize(c.id);
        assertEq(t3.claimable(attester), CHARGE, "the attester's charge is paid only now");
        vm.prank(attester);
        assertEq(t3.withdraw(), CHARGE);
        assertEq(token.balanceOf(address(t3)), 0, "every credit is paid out");
        assertTrue(hub.isFinal(c.id));
    }

    /// @dev The lying side's tree holds the true and the wrong state at every index (the same state before the fault), and
    /// at each reveal it shows one of them, chosen by `choices`; in half the runs its wrong states keep every value and
    /// differ only in the bytes after it (review R4-M1's adversary). Either side's moves are made by strangers.
    function _lie(bytes[] memory truth, uint32 badIndex, bool viaTail, uint128 tail)
        internal
        pure
        returns (TwoFaced memory tf, bytes[] memory wrong)
    {
        wrong = viaTail ? _corruptTail(truth, badIndex, uint128(bound(tail, 1, type(uint128).max))) : _corrupt(truth, badIndex);
        tf = _twoFaced(truth, wrong);
    }

    /// @dev Bisect to convergence; returns the state the lying side showed at each index it revealed (and at `steps`).
    function _steer(bytes32 claimId, Trace memory truth, TwoFaced memory tf, bytes[] memory wrong, uint256 choices, bool lyingDefends)
        internal
        returns (bytes[] memory shown)
    {
        DisputeBisection g = t3.game();
        shown = new bytes[](wrong.length);
        shown[wrong.length - 1] = wrong[wrong.length - 1];
        for (uint256 k = 0; g.claimOf(claimId).hi - g.claimOf(claimId).lo > 1; ++k) {
            uint32 mid = g.midOf(claimId);
            bool lie = (choices >> k) & 1 == 1;
            shown[mid] = lie ? wrong[mid] : truth.st[mid];
            DisputeBisection.StateProof memory twisted = lie ? _sp(wrong[mid], tf.pathsB[mid]) : _sp(truth.st[mid], tf.pathsA[mid]);
            DisputeBisection.StateProof memory straight = _at(truth, mid);
            vm.prank(stranger);
            t3.revealDefender(claimId, lyingDefends ? twisted : straight);
            vm.prank(stranger);
            t3.revealChallenger(claimId, lyingDefends ? straight : twisted);
        }
    }

    function testFuzz_an_honest_challenger_beats_any_lying_receipt(
        uint32 steps,
        uint32 badIndex,
        uint256 choices,
        bool viaTail,
        uint128 tail
    ) public {
        steps = uint32(bound(steps, 1, 40));
        badIndex = uint32(bound(badIndex, 1, steps));
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), steps));
        (TwoFaced memory tf, bytes[] memory wrong) = _lie(c.truth.st, badIndex, viaTail, tail);
        c.receipt = Trace({st: wrong, root: tf.root, paths: tf.pathsB}); // the receipt commits to the two-faced tree
        _commit(c, wrong[steps]);
        _settleT3(c);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        bytes[] memory shown = _steer(claimId, c.truth, tf, wrong, choices, true);
        DisputeBisection.Claim memory f = t3.game().claimOf(claimId);
        vm.prank(stranger);
        t3.game().decide(claimId, c.truth.st[f.lo], c.truth.st[f.hi], shown[f.hi]);
        t3.settle(claimId);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(t3.claimable(challenger), 2 * B, "the front and its own bond back; R goes to the requester (D5')");
    }

    function testFuzz_an_honest_receipt_beats_any_lying_challenger(
        uint32 steps,
        uint32 badIndex,
        uint256 choices,
        bool viaTail,
        uint128 tail
    ) public {
        steps = uint32(bound(steps, 1, 40));
        badIndex = uint32(bound(badIndex, 1, steps));
        Ctx memory c = _settled(steps, 0);
        (TwoFaced memory tf, bytes[] memory wrong) = _lie(c.truth.st, badIndex, viaTail, tail);
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        o.rootChallenger = tf.root;
        o.first = _sp(c.truth.st[0], tf.pathsA[0]);
        o.last = _sp(wrong[steps], tf.pathsB[steps]);
        bytes32 claimId = _open(challenger, o);
        _defend(claimId, c.receipt);
        bytes[] memory shown = _steer(claimId, c.truth, tf, wrong, choices, false);
        DisputeBisection.Claim memory f = t3.game().claimOf(claimId);
        vm.prank(stranger);
        t3.game().decide(claimId, c.truth.st[f.lo], shown[f.hi], c.truth.st[f.hi]);
        t3.settle(claimId);
        assertFalse(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), STAKE);
        assertEq(t3.claimable(challenger), B);
    }

    // ---- defending is the attester's obligation ---------------------------------------------------------------------

    function test_a_receipt_nobody_defends_loses() public {
        Ctx memory c = _settled(STEPS, 0); // honest, but its trace is never produced
        Trace memory other = _trace(_corrupt(c.truth.st, 2));
        bytes32 claimId = _challenge(c, other);
        vm.warp(block.timestamp + 61);
        t3.game().forfeit(claimId);
        t3.settle(claimId);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), 0);
        assertEq(t3.claimable(challenger), 2 * B);
        // nothing ever reached the seat: the front never left this contract; v20.1 D9 brings the liability here as a
        // credit instead of paying the requester directly, so it waits for the requester and the burn to withdraw it
        assertEq(token.balanceOf(address(t3.seat())), 0);
        assertEq(token.balanceOf(address(t3)), 2 * B + CHARGE + INDEMNITY + RECOVERY + PENALTY);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "the charge and I + R are credited");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY, "K is credited to the burn address");
    }

    function test_a_defender_that_stops_mid_game_loses() public {
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 6));
        bytes32 claimId = _challenge(c, lie);
        _defend(claimId, c.receipt);
        vm.warp(block.timestamp + 31);
        t3.game().forfeit(claimId);
        t3.settle(claimId);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(t3.claimable(challenger), 2 * B, "the front and its own bond back; R goes to the requester (D5')");
    }

    function test_a_receipt_whose_trace_does_not_end_in_its_output_cannot_be_defended() public {
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = c.truth;
        _commit(c, bytes("an output the trace never produced"));
        _settleT3(c);
        Trace memory other = _trace(_corrupt(c.truth.st, 4));
        bytes32 claimId = _challenge(c, other);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.OutputNotCommitted.selector, claimId));
        t3.defend(claimId, _at(c.receipt, 0), _at(c.receipt, STEPS));
    }

    function test_a_receipt_whose_trace_starts_elsewhere_cannot_be_defended() public {
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_states(_initial(c) + 1, STEPS)); // a correct execution of the wrong input
        _commit(c, c.receipt.st[STEPS]);
        _settleT3(c);
        bytes32 claimId = _challenge(c, c.truth);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.StartMismatch.selector, claimId));
        t3.defend(claimId, _at(c.receipt, 0), _at(c.receipt, STEPS));
    }

    function test_strangers_can_only_make_the_moves_the_roots_allow() public {
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 3));
        bytes32 claimId = _challenge(c, lie);
        _defend(claimId, c.receipt);
        uint32 mid = t3.game().midOf(claimId);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, address(t3.seat()), mid));
        t3.revealDefender(claimId, _at(lie, mid)); // the challenger's state is not in the receipt's tree
        vm.prank(stranger);
        t3.revealDefender(claimId, _at(c.receipt, mid));
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, address(t3), mid));
        t3.revealChallenger(claimId, _at(c.receipt, mid));
    }

    // ---- no winner -----------------------------------------------------------------------------------------------

    function test_a_converged_game_nobody_settles_returns_both_bonds_and_blames_nobody() public {
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 5));
        bytes32 claimId = _challenge(c, lie);
        _defend(claimId, c.receipt);
        DisputeBisection g = t3.game();
        while (g.claimOf(claimId).hi != g.claimOf(claimId).lo + 1) {
            uint32 mid = g.midOf(claimId);
            t3.revealDefender(claimId, _at(c.receipt, mid));
            t3.revealChallenger(claimId, _at(lie, mid));
        }
        vm.warp(g.claimOf(claimId).deadline + 1);
        g.forfeit(claimId);
        t3.settle(claimId);
        assertFalse(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), STAKE);
        assertEq(bond.holdsOf(attester), 0);
        assertEq(t3.claimable(challenger), 2 * B);
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), 0);
        assertEq(t3.claimable(attester), 0, "no defender's share without a winner");
        assertEq(token.balanceOf(address(t3.seat())), 0);
    }

    // ---- terms come from the receipt, not the challenger --------------------------------------------------------------

    function test_a_challenge_must_name_the_stored_receipt_and_its_trace_leaf() public {
        Ctx memory c = _settled(STEPS, 5);
        // memory structs alias: each case edits one field of the opening and puts it back
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        o.receipt.units = 8;
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongReceipt.selector, c.id));
        vm.prank(challenger);
        t3.challenge(o);
        o.receipt.units = 7;
        o.trace.steps = STEPS - 1; // a shorter game than the receipt committed to
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotTheSettledTrace.selector, c.id));
        vm.prank(challenger);
        t3.challenge(o);
        o.trace.steps = STEPS;
        o.trace.traceRoot = c.truth.root; // the challenger's own root in the defender's seat
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotTheSettledTrace.selector, c.id));
        vm.prank(challenger);
        t3.challenge(o);
        o.trace.traceRoot = c.receipt.root;
        _open(challenger, o); // the same opening, unedited, is accepted
    }

    function _unsettled(uint32 badIndex) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = badIndex == 0 ? c.truth : _trace(_corrupt(c.truth.st, badIndex));
        _commit(c, c.receipt.st[STEPS]);
    }

    function test_settlement_refuses_a_tier_3_receipt_nobody_could_challenge() public {
        Ctx memory c = _unsettled(2);
        bytes32 rightLeaf = CifTypes.traceLeaf(c.leaf);
        // another specification
        c.leaf.specId = keccak256("some other runtime");
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongSpec.selector, c.leaf.specId));
        _settleT3(c);
        // no steps: no game could be played over it
        c.leaf.specId = toySpec.specId();
        c.leaf.steps = 0;
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.EmptyTrace.selector, c.id));
        _settleT3(c);
        // a leaf the receipt does not commit to
        c.leaf.steps = STEPS;
        c.r.evidenceRoot = keccak256("evidence without a trace");
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.TraceNotInEvidence.selector, c.id));
        _settleT3(c);
        // a plain receipt report with no trace at all does not decode as a tier-3 report
        c.r.evidenceRoot = _node(rightLeaf, c.tracePath[0]);
        vm.expectRevert();
        hub.settle(_signedWf(_report(c.r, c.output, _proofs()), _firstF1()));
        // the same receipt with its trace settles, and publishes the commitment
        vm.expectEmit(address(t3));
        emit ReceiptDispute.TraceCommitted(c.id, c.receipt.root, STEPS, keccak256(c.receipt.st[STEPS]));
        _settleT3(c);
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled));
        assertEq(t3.settledTraceOf(c.id), rightLeaf);
    }

    function test_only_the_hub_asks_for_a_trace_check() public {
        Ctx memory c = _unsettled(0);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotHub.selector, stranger));
        vm.prank(stranger);
        t3.checkTrace(_t3Report(c), false);
    }

    /// @dev An evidence root may hold more than one trace leaf; a challenge may dispute only the one the hub settled with
    /// (review v17r44 F2), never another leaf of this specification nor one of another specification.
    function test_only_the_trace_leaf_the_receipt_was_settled_with_can_be_challenged() public {
        Ctx memory c = _unsettled(5);
        // beside the settled (lying) leaf: the true trace of this specification, and a leaf of another specification
        CifTypes.TraceLeaf memory twin = CifTypes.TraceLeaf({
            traceRoot: c.truth.root, steps: STEPS, specId: toySpec.specId(), finalStateHash: keccak256(c.truth.st[STEPS])
        });
        CifTypes.TraceLeaf memory odd = CifTypes.TraceLeaf({
            traceRoot: c.truth.root, steps: STEPS, specId: keccak256("some other runtime"), finalStateHash: bytes32(0)
        });
        c.tracePath = new bytes32[](2);
        c.tracePath[0] = CifTypes.traceLeaf(twin);
        c.tracePath[1] = CifTypes.traceLeaf(odd);
        c.r.evidenceRoot = _node(_node(CifTypes.traceLeaf(c.leaf), CifTypes.traceLeaf(twin)), CifTypes.traceLeaf(odd));
        _settleT3(c);
        ReceiptDispute.Opening memory o = _opening(c, _trace(_corrupt(c.truth.st, 2)));
        o.trace = twin;
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotTheSettledTrace.selector, c.id));
        vm.prank(challenger);
        t3.challenge(o);
        o.trace = odd;
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotTheSettledTrace.selector, c.id));
        vm.prank(challenger);
        t3.challenge(o);
        o.trace = c.leaf;
        _open(challenger, o); // the settled leaf is open to challenge
    }

    function test_the_challengers_state_zero_is_the_specifications_not_its_own() public {
        Ctx memory c = _settled(STEPS, 0);
        Trace memory elsewhere = _trace(_states(_initial(c) + 1, STEPS));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadStart.selector, c.id));
        vm.prank(challenger);
        t3.challenge(_opening(c, elsewhere));
    }

    function test_a_challenge_after_the_window_or_on_a_non_t3_or_disproven_request_is_refused() public {
        Ctx memory c = _settled(STEPS, 5);
        vm.warp(hub.requestOf(c.id).settledAt + WINDOW);
        vm.expectRevert(
            abi.encodeWithSelector(ReceiptDispute.WindowClosed.selector, c.id, hub.requestOf(c.id).settledAt + WINDOW)
        );
        vm.prank(challenger);
        t3.challenge(_opening(c, c.truth));
        // one second earlier is still inside the window
        vm.warp(hub.requestOf(c.id).settledAt + WINDOW - 1);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        // a disproven receipt cannot be challenged again, even with another root
        Trace memory other = _trace(_corrupt(c.truth.st, 1));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotChallengeable.selector, c.id));
        vm.prank(challenger);
        t3.challenge(_opening(c, other));
        // a tier-1 request has no trace to dispute
        InferenceHub.RequestParams memory p1 = _params();
        bytes32 id1 = _ask(requester, p1);
        CifTypes.Receipt memory r1 = _receipt(id1, p1, bytes("plain"), 7, 1);
        hub.settle(_signedWf(_report(r1, bytes("plain"), _proofs()), _firstF1()));
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        o.receipt = r1;
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotChallengeable.selector, id1));
        vm.prank(challenger);
        t3.challenge(o);
    }

    function test_one_claim_per_root_and_a_second_root_opens_its_own() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 first = _challenge(c, c.truth);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ClaimExists.selector, first));
        vm.prank(challenger);
        t3.challenge(_opening(c, c.truth));
        Trace memory other = _trace(_corrupt(c.truth.st, 7));
        bytes32 second = _challenge(c, other);
        assertTrue(first != second);
        assertEq(t3.liveChallenges(c.id), 2);
        // v20 D1: tier 3 places no per-claim hold; one reservation of L covers both claims and takes no further stake
        assertEq(bond.holdsOf(attester), 0, "no per-claim hold");
        assertEq(bond.reservedOf(attester), STAKE, "one L per receipt");
        assertEq(bond.bondOf(attester), STAKE, "the second claim takes no stake");
        // v20 D5: the claim id binds the request, the challenger's root and the challenger
        assertEq(first, keccak256(abi.encode(keccak256("cif17/t3-claim"), address(hub), c.id, c.truth.root, challenger)));
    }

    function test_a_challenger_that_agrees_with_the_output_has_nothing_to_dispute() public {
        Ctx memory c = _settled(STEPS, 0);
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.SameOutput.selector, c.leaf.finalStateHash));
        vm.prank(challenger);
        t3.challenge(o);
    }

    function test_only_the_dispute_contract_opens_games_and_taints_receipts() public {
        Ctx memory c = _settled(STEPS, 5);
        DisputeBisection g = t3.game();
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotOpener.selector, stranger));
        vm.prank(stranger);
        g.open(bytes32("x"), address(1), c.truth.root, bytes32(0), STEPS, 1, _at(c.truth, 0), _at(c.truth, STEPS));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotDisputes.selector, stranger));
        vm.prank(stranger);
        hub.taint(c.id);
        DefenderSeat seat = t3.seat();
        vm.expectRevert(abi.encodeWithSelector(DefenderSeat.NotAdapter.selector, stranger));
        vm.prank(stranger);
        seat.pay(1);
    }

    function test_a_request_not_yet_settled_cannot_be_challenged() public {
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 2));
        _commit(c, c.receipt.st[STEPS]);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotChallengeable.selector, c.id));
        vm.prank(challenger);
        t3.challenge(_opening(c, c.truth));
    }

    function test_the_attester_slashed_is_the_one_the_bitmap_names() public {
        address third = roster[2];
        token.mint(third, STAKE);
        vm.startPrank(third);
        token.approve(address(bond), type(uint256).max);
        bond.deposit(STAKE);
        vm.stopPrank();
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 4));
        _commit(c, c.receipt.st[STEPS]);
        c.r.attesterBitmap = 4; // roster index 2
        // v20 D2/V19-O11: in direct mode the named attester bit must be one of the recovered signers; keys[0] and
        // keys[2] sign, so the receipt's bit for roster[2] is consented to
        hub.settle(_signedWf(_t3Report(c), _twoSigners(0, 2)));
        bytes32 claimId = _challenge(c, c.truth);
        assertEq(t3.challengeOf(claimId).attester, third);
        assertEq(bond.reservedOf(third), STAKE, "the named attester's bond carries L (D1)");
        assertEq(bond.reservedOf(attester), 0, "the unnamed member's bond carries nothing");
        assertEq(bond.holdsOf(third), 0, "no hold: the reservation does the job");
        assertEq(bond.lockedUntil(third), 0, "no lock either");
        assertEq(bond.slashableOf(third), 0, "the reserved stake is out of a generic slash's reach");
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertEq(bond.bondOf(third), 0);
        assertEq(bond.reservedOf(third), 0);
        assertEq(bond.bondOf(attester), STAKE);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "I + R are credited to the requester");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY, "K is credited to the burn address");
    }

    function test_a_credit_is_paid_once_and_only_to_its_owner() public {
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NothingToWithdraw.selector, stranger));
        vm.prank(stranger);
        t3.withdraw();
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NothingToWithdraw.selector, CifTypes.BURN_ADDRESS));
        t3.burn();
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NothingToWithdraw.selector, stranger));
        t3.withdraw();
        vm.prank(challenger);
        assertEq(t3.withdraw(), 2 * B);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NothingToWithdraw.selector, challenger));
        vm.prank(challenger);
        t3.withdraw();
    }

    function test_a_hub_refuses_a_taint_on_a_request_that_is_not_settled() public {
        InferenceHub h = new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, bond, IReceiptDisputes(address(this)), 5_000
        );
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, bytes32("unknown")));
        h.taint(bytes32("unknown"));
    }

    function test_settle_needs_a_finished_game_and_applies_it_once() public {
        Ctx memory c = _settled(STEPS, 5);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnknownChallenge.selector, bytes32("nope")));
        t3.settle(bytes32("nope"));
        bytes32 claimId = _challenge(c, c.truth);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotFinished.selector, claimId, 1));
        t3.settle(claimId);
        _defend(claimId, c.receipt);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotFinished.selector, claimId, 2));
        t3.settle(claimId);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.AlreadySettled.selector, claimId));
        t3.settle(claimId);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.AlreadySettled.selector, claimId));
        t3.defend(claimId, _at(c.receipt, 0), _at(c.receipt, STEPS));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnknownChallenge.selector, bytes32("nope")));
        t3.defend(bytes32("nope"), _at(c.receipt, 0), _at(c.receipt, STEPS));
    }

    // ---- the attester cannot unbond or self-deal its way out ---------------------------------------------------------

    /// @notice v20 D1/D2: pending money is no capacity for the reservation, so a tier-3 receipt cannot settle over an
    /// unbond request; once cancelled and settled, the whole bond backs L, and no per-claim hold is placed.
    function test_a_pending_unbond_is_no_capacity_and_the_reservation_backs_L() public {
        vm.prank(attester);
        bond.requestUnbond(4_000);
        assertEq(bond.slashableOf(attester), 1_000);
        vm.warp(block.timestamp + 7 days); // the unbond is ready, but a receipt settles first
        Ctx memory c = _unsettled(5);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowReserved.selector, STAKE, 1_000));
        _settleT3(c); // pending money is excluded, so the receipt is refused (D2 admission)
        vm.prank(attester);
        bond.cancelUnbond();
        _settleT3(c);
        assertEq(bond.reservedOf(attester), STAKE, "the whole bond backs L");
        assertEq(bond.slashableOf(attester), 0);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ExceedsSlashable.selector, 4_000, 0));
        vm.prank(attester);
        bond.requestUnbond(4_000); // neither can it unbond while the receipt is open
        bytes32 claimId = _challenge(c, c.truth);
        assertEq(bond.holdsOf(attester), 0, "no per-claim hold (D1)");
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertEq(bond.bondOf(attester), 0);
        assertEq(bond.pendingOf(attester), 0); // never more pending than is left
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY);
    }

    /// @notice v20 D2/D5′: the address-equality exception is gone. An attester that challenges itself gets back only its
    /// fronted bonds and loses the whole L: no claimant is paid for a fault, whatever its name.
    function test_an_attester_challenging_itself_gets_only_its_bonds_and_loses_L() public {
        token.mint(attester, 100_000);
        vm.prank(attester);
        token.approve(address(t3), type(uint256).max);
        uint256 start = token.balanceOf(attester) + bond.bondOf(attester);
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(attester, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertEq(t3.claimable(attester), 2 * B);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "the held charge is refunded and I + R credited");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY);
        vm.prank(attester);
        t3.withdraw();
        uint256 end = token.balanceOf(attester) + bond.bondOf(attester);
        assertEq(start - end, INDEMNITY + RECOVERY + PENALTY, "the self-challenge costs the whole L");
    }

    /// @notice v20 D2/D3/D5′: the address-equality exception is gone. An attester that is its own requester is paid
    /// I + R as the requester and gets the held charge back, while K burns: the fault costs it exactly K.
    function test_an_attester_that_is_its_own_requester_is_paid_I_plus_R_and_loses_K() public {
        token.mint(attester, 100_000);
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(attester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 3));
        _commit(c, c.receipt.st[STEPS]);
        _settleT3(c);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertEq(t3.claimable(challenger), 2 * B);
        assertEq(t3.claimable(attester), CHARGE + INDEMNITY + RECOVERY, "the held charge and I + R go to the requester");
        assertEq(hub.claimable(attester), 9_930, "and so does the unspent escrow");
        assertEq(token.balanceOf(attester), 100_000, "v20.1 D9: nothing is pushed out of the bond");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY, "K is credited to the burn address");
        t3.burn();
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), PENALTY, "and burned by anyone");
        assertEq(bond.bondOf(attester), 0, "the liability left the bond");
    }

    /// @notice v20 D2 admission: a receipt either has its whole L free or it does not settle. The release's cap ("the
    /// reward is what happened to be slashed") is replaced: below L settlement is refused, at L the fault takes exactly L.
    function test_a_receipt_with_less_than_L_free_stake_does_not_settle() public {
        vm.prank(attester);
        bond.requestUnbond(STAKE);
        vm.warp(block.timestamp + 7 days);
        vm.prank(attester);
        bond.withdraw(); // gone before any challenge: there is nothing to reserve
        token.mint(attester, 500);
        vm.prank(attester);
        bond.deposit(500);
        Ctx memory c = _unsettled(5);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowReserved.selector, STAKE, 500));
        _settleT3(c);
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Open), "the receipt stayed open");

        // topped up to exactly L, the same receipt settles, and a fault costs the whole L and never more
        token.mint(attester, STAKE - 500);
        vm.prank(attester);
        bond.deposit(STAKE - 500);
        _settleT3(c);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertEq(bond.bondOf(attester), 0, "exactly L, nothing beyond it");
        assertEq(t3.claimable(challenger), 2 * B);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY);
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY);
    }

    // ---- the bond follows the job ------------------------------------------------------------------------------------

    /// @notice v20 D3 builder's check: the hub's fee-escrow change keeps it, and the dispute contract, under EIP-170's
    /// 24,576-byte limit.
    function test_the_hub_and_the_dispute_contract_fit_the_eip170_limit() public view {
        assertLe(address(hub).code.length, 24_576, "hub bytecode");
        assertLe(address(t3).code.length, 24_576, "dispute bytecode");
    }

    function test_the_bond_is_a_share_of_the_escrow_with_a_floor() public view {
        InferenceHub.RequestParams memory p = _t3Params();
        assertEq(t3.bondFor(p), B);
        p.maxUnits = 1;
        assertEq(t3.bondFor(p), 100); // 20% of 10 is 2, under the floor
        p.unitPrice = type(uint128).max;
        p.maxUnits = type(uint32).max;
        assertEq(t3.bondFor(p), (uint256(type(uint128).max) * type(uint32).max * 2000) / 10_000);
    }

    // ---- the hub's side ------------------------------------------------------------------------------------------------

    function test_a_tier_3_request_needs_the_modelled_runtime_and_a_window_to_challenge_in() public {
        InferenceHub.RequestParams memory p = _t3Params();
        token.mint(requester, 100_000);
        vm.startPrank(requester);
        token.approve(address(hub), type(uint256).max);
        p.runtimeClass = bytes32(0);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, CIF_REQ_RUNTIME_CLASS));
        hub.request(p);
        p = _t3Params();
        p.finalityWindow = 1 hours - 1;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, CIF_REQ_FINALITY_WINDOW));
        hub.request(p);
        p.finalityWindow = 1 hours;
        hub.request(p);
        p.k = 2;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, CIF_REQ_K));
        hub.request(p);
        vm.stopPrank();
    }

    function test_a_hub_without_a_dispute_contract_refuses_tier_3() public {
        InferenceHub plain = new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, bond, IReceiptDisputes(address(0)), 5_000
        );
        token.mint(requester, 100_000);
        vm.startPrank(requester);
        token.approve(address(plain), type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, CIF_REQ_TIER));
        plain.request(_t3Params());
        vm.stopPrank();
    }

    function test_a_tier_3_receipt_names_exactly_one_attester() public {
        InferenceHub.RequestParams memory p = _t3Params();
        bytes32 id = _ask(requester, p);
        CifTypes.Receipt memory r = _receipt(id, p, bytes("x"), 7, 3);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_T3_ONE_ATTESTER));
        hub.settle(_signedWf(_report(r, bytes("x"), _proofs()), _firstF1()));
    }

    function test_r67_tier_3_refuses_a_payee_list() public {
        Ctx memory c = _unsettled(2);
        c.r.payeesDigest = keccak256(bytes("payees"));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_T3_NO_PAYEES));
        _settleT3(c);
    }

    function test_r67_tier_3_refuses_a_payee_blob_without_a_digest() public {
        Ctx memory c = _unsettled(2);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, CIF_REC_T3_NO_PAYEES));
        hub.settle(_signedWf(_t3Report(c, abi.encodePacked(address(0xAA41), uint16(10_000))), _firstF1()));
    }

    function test_the_dispute_contract_refuses_a_hub_that_does_not_name_it_and_bad_parameters() public {
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotWired.selector, address(t3)));
        new ReceiptDispute(hub, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        InferenceHub h = _hubNaming(vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "runtime class"));
        new ReceiptDispute(h, toySpec, bytes32(0), _timing(), 1 hours, 100, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        h = _hubNaming(vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "challenge window"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 0, 100, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        h = _hubNaming(vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "challenge window"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 7 days + 1, 100, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        h = _hubNaming(vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "bond"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 0, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        // a share of the whole bond would let an attester challenge itself through another address for gas alone
        h = _hubNaming(vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "defend share"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 10_000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        // a bond share above the whole escrow is refused like the other shares (v22 M2)
        h = _hubNaming(vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "bond share"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 10_001, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        AttesterBond otherStake = new AttesterBond(IToken(address(new TestToken())), 7 days, 0);
        address next = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
        h = new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, otherStake, IReceiptDisputes(next), 5_000
        );
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "stake token"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        // the fixture's bond contract is frozen and names the fixture's own dispute contract its reserver, not the new
        // address (since v20.1 D13 the slasher role is refused, not required: S4dFollowups)
        h = _hubNaming(vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "not the reserver"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        ToyTraceSpec zs = new ZeroStateSpec();
        h = _wiredHub();
        vm.expectRevert(DisputeBisection.ZeroStateSize.selector);
        new ReceiptDispute(h, zs, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        h = _wiredHub();
        ReceiptDispute ok = new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 7 days, 1, 0, 9_999, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
        assertEq(ok.defendBps(), 9_999);
        assertEq(ok.game().maxStateBytes(), 32, "the game's cap is the specification's state size");
        assertEq(ok.game().opener(), address(ok));
        assertEq(ok.seat().adapter(), address(ok));
    }

    // ---- state size (reviews r4.1 A-G1 and r4.2 R42-1) -------------------------------------------------------------------

    function _big(bytes memory s) internal pure returns (bytes memory) {
        return abi.encodePacked(s, bytes1(0));
    }

    /// @dev Every move through the dispute contract is held to the specification's state size (32 bytes for ToyVM), so
    /// `decide` never carries more than the moves did. Each of the four moves that can bring a state of the mover's own
    /// choosing is refused with a 33-byte one.
    function test_a_state_larger_than_the_specification_allows_is_refused_at_every_move() public {
        Ctx memory c = _settled(STEPS, 0);
        bytes[] memory st = _corrupt(c.truth.st, STEPS);
        st[STEPS] = _big(st[STEPS]);
        ReceiptDispute.Opening memory o = _opening(c, _trace(st));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.StateTooLarge.selector, 33, 32));
        vm.prank(challenger);
        t3.challenge(o); // the challenger's own final state
        st = _corrupt(c.truth.st, 4);
        st[4] = _big(st[4]);
        Trace memory lie = _trace(st);
        bytes32 claimId = _challenge(c, lie);
        _defend(claimId, c.receipt);
        vm.prank(stranger);
        t3.revealDefender(claimId, _at(c.receipt, 4));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.StateTooLarge.selector, 33, 32));
        vm.prank(stranger);
        t3.revealChallenger(claimId, _at(lie, 4)); // the challenger's reveal

        Ctx memory d;
        d.p = _t3Params();
        d.id = _ask(requester, d.p);
        d.truth = _trace(_states(_initial(d), STEPS));
        st = _corrupt(d.truth.st, 4);
        st[4] = _big(st[4]);
        d.receipt = _trace(st);
        _commit(d, d.receipt.st[STEPS]);
        // one L per receipt: the first receipt still holds the whole original STAKE, so top up before the next
        token.mint(attester, STAKE);
        vm.prank(attester);
        bond.deposit(STAKE);
        _settleT3(d);
        claimId = _challenge(d, d.truth);
        _defend(claimId, d.receipt);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.StateTooLarge.selector, 33, 32));
        vm.prank(stranger);
        t3.revealDefender(claimId, _at(d.receipt, 4)); // the receipt's reveal

        Ctx memory e;
        e.p = _t3Params();
        e.id = _ask(requester, e.p);
        e.truth = _trace(_states(_initial(e), STEPS));
        st = _corrupt(e.truth.st, STEPS);
        st[STEPS] = _big(e.truth.st[STEPS]);
        e.receipt = _trace(st);
        _commit(e, e.receipt.st[STEPS]); // a receipt whose output is a 33-byte final state
        token.mint(attester, STAKE);
        vm.prank(attester);
        bond.deposit(STAKE); // its own L as well
        _settleT3(e);
        claimId = _challenge(e, e.truth);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.StateTooLarge.selector, 33, 32));
        vm.prank(stranger);
        t3.defend(claimId, _at(e.receipt, 0), _at(e.receipt, STEPS)); // cannot be defended: it loses unanswered
    }

    function _hubNaming(address disputes) internal returns (InferenceHub) {
        // created first; the dispute contract is then the next creation, the one `disputes` predicts after this one
        return new InferenceHub(
            IERC20Min(address(token)), reg, address(fwd), wfOwner, true, treasury, 100, bond, IReceiptDisputes(disputes), 5_000
        );
    }

    // ---- the defender's share and the stake lock (v18.1: V17-O3, V17-O4) ----------------------------------------------

    /// @notice v20 D2: the address-equality exception is gone, so a self-challenge recovers its front and the defender's
    /// share; the unshared part is still burned, which is what a self-challenge costs (K does the guard's old job).
    function test_an_attester_challenging_its_own_honest_receipt_in_its_own_name_takes_the_share_and_pays_the_rest() public {
        token.mint(attester, 100_000);
        vm.prank(attester);
        token.approve(address(t3), type(uint256).max);
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 4));
        bytes32 claimId = _open(attester, _opening(c, lie));
        _defend(claimId, c.receipt);
        _play(claimId, lie, c.receipt);
        vm.recordLogs();
        t3.settle(claimId);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool settledSeen;
        bool shareSeen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(t3) && logs[i].topics[0] == ReceiptDispute.DefenderPaid.selector) {
                assertEq(address(uint160(uint256(logs[i].topics[2]))), attester, "the share goes to the named attester");
                shareSeen = true;
            }
            if (logs[i].emitter == address(t3) && logs[i].topics[0] == ReceiptDispute.ChallengeSettled.selector) {
                settledSeen = true;
            }
        }
        assertTrue(settledSeen, "the scan covered the settlement");
        assertTrue(shareSeen, "the share is paid whatever name the challenger uses");
        uint256 share = (B * t3.defendBps()) / 10_000;
        assertEq(t3.claimable(attester), B + share, "the front and the share");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), B - share, "the self-challenge costs the unshared part");
        assertEq(bond.bondOf(attester), STAKE, "an honest receipt leaves the bond whole");
    }

    function test_a_self_challenge_through_another_address_still_costs_the_unshared_part() public {
        address alias_ = address(0xA11A5);
        token.mint(alias_, 100_000);
        vm.prank(alias_);
        token.approve(address(t3), type(uint256).max);
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 6));
        bytes32 claimId = _open(alias_, _opening(c, lie));
        // the same owner also makes every defending move, from the alias: the share still goes to the named attester
        vm.prank(alias_);
        t3.defend(claimId, _at(c.receipt, 0), _at(c.receipt, STEPS));
        _play(claimId, lie, c.receipt);
        t3.settle(claimId);
        uint256 share = (B * t3.defendBps()) / 10_000;
        assertEq(t3.claimable(alias_), B, "the alias recovers its front only");
        assertEq(t3.claimable(attester), share);
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), B - share, "the self-challenge costs the unshared part");
    }

    /// @dev Settle an honest tier-3 receipt by hand, recording logs: returns the context and the `LockExtended` events
    /// (zero since v20 D1: tier 3 no longer locks; the reservation does the job).
    function _settledRecording() internal returns (Ctx memory c, uint256 locks, uint64 lastUntil) {
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = c.truth;
        _commit(c, c.receipt.st[STEPS]);
        vm.recordLogs();
        _settleT3(c);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(bond) && logs[i].topics[0] == AttesterBond.LockExtended.selector) {
                assertEq(address(uint160(uint256(logs[i].topics[1]))), attester, "locked: the attester");
                assertEq(address(uint160(uint256(logs[i].topics[2]))), address(t3), "locked by: the dispute contract");
                lastUntil = abi.decode(logs[i].data, (uint64));
                locks += 1;
            }
        }
    }

    /// @notice v20 D1: settlement reserves L instead of locking the bond; nothing can leave while the receipt is open,
    /// and only the receipt's close (VALID here) releases the reservation.
    function test_the_settlement_reserves_the_attester_until_the_receipt_closes() public {
        (Ctx memory c, uint256 locks, uint64 until) = _settledRecording();
        uint64 readyAt = hub.requestOf(c.id).settledAt + WINDOW;
        assertEq(locks, 0, "no LockExtended: tier 3 places no lock (D1)");
        assertEq(until, 0);
        assertEq(bond.lockedUntil(attester), 0);
        assertEq(bond.holdsOf(attester), 0, "no hold either");
        assertEq(bond.reservedOf(attester), STAKE, "the whole bond backs L");
        assertEq(bond.slashableOf(attester), 0, "reserved stake is out of a generic slash's reach");
        // before v18.1 the attester could leave here, inside the window, before anyone challenged; now it cannot unbond
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ExceedsSlashable.selector, 4_000, 0));
        vm.prank(attester);
        bond.requestUnbond(4_000);
        vm.warp(readyAt - 1); // the last second a challenge may open
        assertEq(bond.reservedOf(attester), STAKE);
        vm.warp(readyAt); // no challenge can open now; the reservation still stands until the receipt closes
        assertEq(bond.reservedOf(attester), STAKE, "the window's end does not release L");
        hub.finalize(c.id);
        assertEq(bond.reservedOf(attester), 0, "VALID releases L");
        assertEq(bond.slashableOf(attester), STAKE);
        vm.prank(attester);
        bond.requestUnbond(4_000);
        vm.warp(block.timestamp + 7 days);
        vm.prank(attester);
        assertEq(bond.withdraw(), 4_000);
    }

    /// @notice v20 D1: tier 3 places no lock; the bond contract's lock survives for other slashers, still only moves
    /// later and only a slasher may set it.
    function test_a_lock_is_not_placed_by_tier_3_and_only_a_slasher_moves_it_later() public {
        (Ctx memory c1,, uint64 first) = _settledRecording();
        assertEq(first, 0, "the tier-3 settlement places no lock (D1)");
        assertEq(bond.reservedOf(attester), STAKE, "the reservation, not a lock, is what tier 3 places");
        // a second receipt needs its own L: the first reservation still holds the whole first STAKE
        Ctx memory c2;
        c2.p = _t3Params();
        c2.id = _ask(requester, c2.p);
        c2.truth = _trace(_states(_initial(c2), STEPS));
        c2.receipt = c2.truth;
        _commit(c2, c2.receipt.st[STEPS]);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowReserved.selector, STAKE, 0));
        _settleT3(c2);
        token.mint(attester, STAKE);
        vm.prank(attester);
        bond.deposit(STAKE);
        vm.warp(block.timestamp + 1 hours);
        (, uint256 locks, uint64 second) = _settledRecording();
        assertEq(locks, 0, "and the next receipt places none either");
        assertEq(second, 0);
        assertEq(bond.reservedOf(attester), 2 * STAKE, "one L per receipt, not a lock");
        assertEq(bond.lockedUntil(attester), 0);
        // the bond contract's own lock still works for another slasher (the fixture's registry is one; since v20.1 D13 the
        // dispute contract is not), and only moves later
        uint64 target = uint64(block.timestamp + 1 hours);
        vm.expectEmit(address(bond));
        emit AttesterBond.LockExtended(attester, address(reg), target);
        vm.prank(address(reg));
        bond.lockUntil(attester, target);
        assertEq(bond.lockedUntil(attester), target);
        // an earlier or equal time changes nothing and announces nothing
        vm.recordLogs();
        vm.prank(address(reg));
        bond.lockUntil(attester, target);
        vm.prank(address(reg));
        bond.lockUntil(attester, uint64(block.timestamp));
        assertEq(vm.getRecordedLogs().length, 0, "no LockExtended for a time that is not later");
        assertEq(bond.lockedUntil(attester), target);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotSlasher.selector, stranger));
        vm.prank(stranger);
        bond.lockUntil(attester, target + 1);
    }

    /// @notice v20 D1/D4: a claim opened in the last second keeps the reservation past the window, and a settled claim
    /// does not release it either: only the receipt's close does.
    function test_a_challenge_keeps_the_reservation_past_the_window() public {
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 2));
        uint64 readyAt = hub.requestOf(c.id).settledAt + WINDOW;
        vm.warp(readyAt - 1);
        bytes32 claimId = _challenge(c, lie);
        assertEq(bond.holdsOf(attester), 0, "tier 3 places no hold (D1)");
        assertEq(bond.reservedOf(attester), STAKE, "L stays reserved while the claim is live");
        _defend(claimId, c.receipt);
        vm.warp(readyAt);
        // the window has ended; the reservation has not
        assertEq(bond.reservedOf(attester), STAKE);
        assertEq(bond.slashableOf(attester), 0);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.ExceedsSlashable.selector, 4_000, 0));
        vm.prank(attester);
        bond.requestUnbond(4_000);
        _play(claimId, lie, c.receipt);
        t3.settle(claimId);
        assertEq(bond.reservedOf(attester), STAKE, "a settled claim does not end the reservation");
        hub.finalize(c.id);
        assertEq(bond.reservedOf(attester), 0, "the receipt's close does");
        assertEq(bond.slashableOf(attester), STAKE);
    }

    // ---- the bond contract's holds ---------------------------------------------------------------------------------------

    function test_only_a_slasher_holds_and_a_release_needs_a_hold() public {
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotSlasher.selector, stranger));
        vm.prank(stranger);
        bond.hold(attester);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotSlasher.selector, stranger));
        vm.prank(stranger);
        bond.release(attester);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotHeld.selector, attester));
        vm.prank(address(reg));
        bond.release(attester);
    }

    function test_a_slasher_releases_only_the_holds_it_placed() public {
        vm.prank(address(reg));
        bond.hold(attester);
        // another slasher (the hub) cannot lift the registry's hold
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotHeld.selector, attester));
        vm.prank(address(hub));
        bond.release(attester);
        vm.prank(address(hub));
        bond.hold(attester);
        assertEq(bond.holdsOf(attester), 2);
        assertEq(bond.holdsBy(address(reg), attester), 1);
        assertEq(bond.holdsBy(address(hub), attester), 1);
        vm.prank(address(reg));
        bond.release(attester);
        // the registry has no hold left to release, and the hub's still stands
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotHeld.selector, attester));
        vm.prank(address(reg));
        bond.release(attester);
        assertEq(bond.holdsOf(attester), 1);
        assertEq(bond.holdsBy(address(reg), attester), 0);
        vm.prank(address(hub));
        bond.release(attester);
        assertEq(bond.holdsOf(attester), 0);
    }
}

/// @dev A token whose transfers to one address fail, or that silently skims, or that calls back into a target: the
/// payouts are credits, so one recipient's failure must not block another's, and the dispute contract must notice.
contract FlakyToken is TestToken {
    address public refuseTo;
    address public refuseFrom;
    bool public refuseApprove;
    bool public silent;
    uint256 public skim;
    address public skimTo;
    address public hookTarget;
    bytes public hookData;
    bytes public hookResult;

    function setRefuseTo(address a) external {
        refuseTo = a;
    }

    function setRefuseFrom(address a) external {
        refuseFrom = a;
    }

    function setRefuseApprove(bool b) external {
        refuseApprove = b;
    }

    function approve(address s, uint256 a) external override returns (bool) {
        if (refuseApprove) return false;
        allowance[msg.sender][s] = a;
        return true;
    }

    function setSilent(bool b) external {
        silent = b;
    }

    /// @dev Deliver `a` less on every pull into `to`.
    function setSkim(address to, uint256 a) external {
        skimTo = to;
        skim = a;
    }

    function arm(address target, bytes calldata data) external {
        hookTarget = target;
        hookData = data;
    }

    function transfer(address to, uint256 a) external override returns (bool) {
        if (to == refuseTo) return false;
        if (hookTarget != address(0)) {
            address t = hookTarget;
            hookTarget = address(0);
            (, bytes memory ret) = t.call(hookData);
            hookResult = ret;
        }
        if (silent) return true;
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external override returns (bool) {
        if (f == refuseFrom) return false;
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += to == skimTo ? a - skim : a;
        return true;
    }
}

contract T3TokenTest is T3Fixture {
    function _newToken() internal override returns (TestToken) {
        return new FlakyToken();
    }

    function _flaky() internal view returns (FlakyToken) {
        return FlakyToken(address(token));
    }

    function _won() internal returns (Ctx memory c) {
        c = _settled(STEPS, 5);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
    }

    function test_a_payout_the_token_refuses_is_named_and_blocks_nobody_else() public {
        _won();
        _flaky().setRefuseTo(challenger);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.TransferFailed.selector, challenger, 2 * B));
        vm.prank(challenger);
        t3.withdraw();
        vm.prank(requester);
        t3.withdraw(); // the requester's share is paid although the challenger's is stuck
        assertEq(token.balanceOf(requester), INDEMNITY + RECOVERY + CHARGE, "I + R and the held charge, both credited");
        assertEq(t3.claimable(challenger), 2 * B);
    }

    /// @dev The seat's payout pays into the dispute contract; a credit is written only for money that arrived (review
    /// v17r44 F1). Since v20.1 D9 the bond's discharge also pays in, and a win counts it (S4dFollowups).
    function test_a_payment_in_that_does_not_arrive_is_refused_at_settlement() public {
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 3));
        bytes32 claimId = _challenge(c, lie);
        _defend(claimId, c.receipt);
        _play(claimId, lie, c.receipt);
        _flaky().setSilent(true); // the seat's `transfer` reports success and moves nothing
        vm.expectRevert(ReceiptDispute.TokenMisbehaved.selector);
        t3.settle(claimId);
        _flaky().setSilent(false);
        t3.settle(claimId);
        assertEq(token.balanceOf(address(t3)), 2 * B + CHARGE, "the 2B and the held charge (D3)");
    }

    function test_a_payout_the_token_does_not_move_is_refused() public {
        _won();
        _flaky().setSilent(true);
        vm.expectRevert(ReceiptDispute.TokenMisbehaved.selector);
        vm.prank(challenger);
        t3.withdraw();
    }

    function test_a_challenge_whose_bond_arrives_short_is_refused() public {
        Ctx memory c = _settled(STEPS, 5);
        _flaky().setSkim(address(t3), 1); // only the dispute contract's own pull arrives short
        vm.expectRevert(ReceiptDispute.TokenMisbehaved.selector);
        vm.prank(challenger);
        t3.challenge(_opening(c, c.truth));
    }

    function test_a_challenge_whose_bond_cannot_be_pulled_is_named() public {
        Ctx memory c = _settled(STEPS, 5);
        vm.prank(challenger);
        token.approve(address(t3), 0);
        // the token reverts (no allowance); the low-level call turns that into a named failure
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.TransferFailed.selector, challenger, 2 * B));
        vm.prank(challenger);
        t3.challenge(_opening(c, c.truth));
    }

    function test_a_challenge_whose_bond_the_token_refuses_is_named() public {
        Ctx memory c = _settled(STEPS, 5);
        _flaky().setRefuseFrom(challenger);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.TransferFailed.selector, challenger, 2 * B));
        vm.prank(challenger);
        t3.challenge(_opening(c, c.truth));
    }

    function test_the_seat_names_a_payout_the_token_refuses() public {
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 3));
        bytes32 claimId = _challenge(c, lie);
        _defend(claimId, c.receipt);
        _play(claimId, lie, c.receipt);
        _flaky().setRefuseTo(address(t3));
        vm.expectRevert(abi.encodeWithSelector(DefenderSeat.TransferFailed.selector, address(t3), 2 * B));
        t3.settle(claimId);
    }

    function test_the_front_the_token_refuses_to_move_is_named() public {
        Ctx memory c = _settled(STEPS, 0);
        bytes32 claimId = _challenge(c, _trace(_corrupt(c.truth.st, 3)));
        _flaky().setRefuseTo(address(t3.seat()));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.TransferFailed.selector, address(t3.seat()), B));
        t3.defend(claimId, _at(c.receipt, 0), _at(c.receipt, STEPS));
    }

    function test_a_token_that_refuses_the_game_an_allowance_cannot_be_used() public {
        _flaky().setRefuseApprove(true);
        InferenceHub h = _wiredHub();
        address next = address(h.disputes());
        // the dispute contract creates the game first (its nonce 1), then fails to approve it
        vm.expectRevert(abi.encodeWithSelector(ApproveFailed.selector, vm.computeCreateAddress(next, 1)));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), bytes32(0));
    }

    function test_a_token_calling_back_meets_the_lock() public {
        _won();
        _flaky().arm(address(t3), abi.encodeCall(ReceiptDispute.withdraw, ()));
        vm.prank(challenger);
        t3.withdraw();
        assertEq(bytes4(_flaky().hookResult()), ReceiptDispute.Locked.selector);
        assertEq(token.balanceOf(challenger), 100_000);
    }
}

/// @title The defender's share and the settlement's lock against another rate and another window (review v18.1, tests
/// F1, F6, F7): in `T3Test` the share is half the bond and every window two hours, values a constant could also give.
contract T3ShareRateTest is T3Fixture {
    function _defendBps() internal pure override returns (uint16) {
        return 7_500;
    }

    function _window() internal pure override returns (uint64) {
        return 5 hours;
    }

    function test_the_share_and_the_reservation_follow_the_deployed_rate_and_the_requested_window() public {
        assertEq(t3.defendBps(), 7_500);
        Ctx memory c = _settled(STEPS, 0);
        uint64 readyAt = hub.requestOf(c.id).settledAt + 5 hours;
        assertEq(readyAt - hub.requestOf(c.id).settledAt, 5 hours, "the request's own window");
        assertEq(bond.reservedOf(attester), STAKE, "the reservation, not a lock (D1), backs L");
        assertEq(bond.lockedUntil(attester), 0);
        vm.warp(readyAt - 1); // the last second a challenge may open
        Trace memory lie = _trace(_corrupt(c.truth.st, 3));
        bytes32 claimId = _challenge(c, lie);
        vm.warp(readyAt);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WindowClosed.selector, c.id, readyAt));
        vm.prank(challenger);
        t3.challenge(_opening(c, lie));
        _defend(claimId, c.receipt);
        _play(claimId, lie, c.receipt);
        vm.expectEmit(address(t3));
        emit ReceiptDispute.DefenderPaid(claimId, attester, 1_500);
        t3.settle(claimId);
        assertEq(t3.claimable(challenger), B);
        assertEq(t3.claimable(attester), 1_500, "three quarters of the 2,000 bond");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), 500);
    }
}
