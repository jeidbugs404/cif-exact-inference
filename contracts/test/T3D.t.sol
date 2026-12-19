// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {T3Fixture, _offWatch} from "./T3.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";

/// @dev v22 tier 3D (TIER-3D-DESIGN.md §4 and §6 step 3): a receipt settled under the deferred profile carries no trace
/// root; its attester binds one in the first answer, and every later answer uses it. One test per attack row or guard;
/// the comment on each names the mutation rows (t3d/mutation/t3d-only.txt) it is meant to kill.
contract T3DTest is T3Fixture {
    bytes32 internal constant DEFERRED = keccak256("qvm2 deferred");
    address internal other = address(0x0711); // a second challenger

    function _deferredSpecId() internal pure override returns (bytes32) {
        return DEFERRED;
    }

    function _afterSetUp() internal override {
        token.mint(other, 100_000);
        vm.prank(other);
        token.approve(address(t3), type(uint256).max);
    }

    /// @dev `_commit`, then the leaf retyped to the deferred profile: no root, the same steps and final state.
    function _commitDeferred(Ctx memory c) internal view {
        _commit(c, c.receipt.st[STEPS]);
        c.leaf.specId = DEFERRED;
        c.leaf.traceRoot = bytes32(0);
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
    }

    function _unsettledDeferred(uint32 badIndex) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = badIndex == 0 ? c.truth : _trace(_corrupt(c.truth.st, badIndex));
        _commitDeferred(c);
    }

    function _settledDeferred(uint32 badIndex) internal returns (Ctx memory c) {
        c = _unsettledDeferred(badIndex);
        _settleT3(c);
    }

    /// @dev The attester binds `r`'s root and answers with `r`'s endpoints.
    function _bind(bytes32 claimId, Trace memory r) internal {
        vm.prank(attester);
        t3.bindAndDefend(claimId, r.root, _at(r, 0), _at(r, _steps(r)));
    }

    // ---- settlement: the profile fixes the root's form ---------------------------------------------------------------

    /// @dev Kills T3D.RD.root_rule_off, T3D.RD.deferred_root_ok and T3D.RD.eager_zero_root_ok.
    function test_a_deferred_leaf_needs_a_zero_root_and_an_eager_one_a_real_root() public {
        Ctx memory c = _unsettledDeferred(0);
        c.leaf.traceRoot = c.receipt.root; // deferred id with a root
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadTraceRoot.selector, c.id));
        _settleT3(c);
        c.leaf.specId = toySpec.specId(); // eager id with no root
        c.leaf.traceRoot = bytes32(0);
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadTraceRoot.selector, c.id));
        _settleT3(c);
        c.leaf.traceRoot = c.receipt.root; // eager with its root: tier 3 as before, beside the deferred profile
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
        _settleT3(c);
        assertEq(t3.settledTraceOf(c.id), CifTypes.traceLeaf(c.leaf));
    }

    /// @dev Kills T3D.RD.same_ids_accepted.
    function test_the_deferred_id_must_differ_from_the_eager_one() public {
        InferenceHub h = _wiredHub();
        // read before expectRevert, which applies to the next call (an external view counts)
        bytes32 eager = toySpec.specId();
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "deferred spec"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), eager);
        h = _wiredHub();
        ReceiptDispute ok = new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes}), _offWatch(), DEFERRED);
        assertEq(ok.deferredSpecId(), DEFERRED);
    }

    // ---- §4 row 1: the attester copies an honest root ------------------------------------------------------------------

    /// @dev The output is fixed at settlement, so an honest root cannot defend a wrong output: its endpoints do not open
    /// to the commitment, and the receipt's own endpoint is not in the honest tree.
    function test_a_copied_honest_root_cannot_defend_a_wrong_output() public {
        Ctx memory c = _settledDeferred(5);
        bytes32 claimId = _challenge(c, c.truth);
        vm.prank(attester);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.OutputNotCommitted.selector, claimId));
        t3.bindAndDefend(claimId, c.truth.root, _at(c.truth, 0), _at(c.truth, STEPS));
        address seat = address(t3.seat()); // read before prank, which an external view would consume
        vm.prank(attester);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, seat, STEPS));
        t3.bindAndDefend(claimId, c.truth.root, _at(c.truth, 0), _at(c.receipt, STEPS));
        assertEq(t3.boundRoot(c.id), bytes32(0), "nothing was bound");
        // its own (lying) trace answers, and loses the game as in tier 3
        _bind(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), 0);
    }

    // ---- §4 row 2: one root for every opponent -------------------------------------------------------------------------

    /// @dev Kills T3D.RD.binding_not_stored, T3D.RD.rebind, T3D.RD.bound_root_unused, T3D.RD.bound_root_arg_ignored and
    /// T3D.RD.first_root_dropped.
    function test_the_bound_root_answers_every_later_claim_and_cannot_change() public {
        Ctx memory c = _settledDeferred(0);
        Trace memory lie1 = _trace(_corrupt(c.truth.st, 3));
        Trace memory lie2 = _trace(_corrupt(c.truth.st, 6));
        bytes32 id1 = _challenge(c, lie1);
        bytes32 id2 = _open(other, _opening(c, lie2));
        _bind(id1, c.receipt);
        assertEq(t3.boundRoot(c.id), c.receipt.root);
        // a second root, offered by the attester itself, is refused
        vm.prank(attester);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.AlreadyBound.selector, id2));
        t3.bindAndDefend(id2, lie2.root, _at(lie2, 0), _at(c.receipt, STEPS));
        // anyone answers the second claim, with the bound root
        _defend(id2, c.receipt);
        assertEq(t3.game().claimOf(id2).rootRespondent, c.receipt.root);
        _play(id1, lie1, c.receipt);
        _play(id2, lie2, c.receipt);
        assertEq(t3.game().claimOf(id1).winner, address(t3.seat()));
        assertEq(t3.game().claimOf(id2).winner, address(t3.seat()));
        t3.settle(id1);
        t3.settle(id2);
        assertFalse(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), STAKE);
        assertEq(t3.boundRoot(c.id), c.receipt.root, "the binding never moved");
    }

    // ---- §4 row 3: only the attester binds -----------------------------------------------------------------------------

    /// @dev Kills T3D.RD.outsider_binds.
    function test_an_outsider_cannot_make_the_first_binding_answer() public {
        Ctx memory c = _settledDeferred(0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 4));
        bytes32 claimId = _challenge(c, lie);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotAttester.selector, claimId));
        t3.defend(claimId, _at(c.receipt, 0), _at(c.receipt, STEPS));
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotAttester.selector, claimId));
        t3.bindAndDefend(claimId, c.receipt.root, _at(c.receipt, 0), _at(c.receipt, STEPS));
        vm.expectEmit(address(t3));
        emit ReceiptDispute.RootBound(c.id, c.receipt.root);
        _bind(claimId, c.receipt);
        assertEq(t3.boundRoot(c.id), c.receipt.root);
    }

    /// @dev Kills T3D.RD.zero_bind.
    function test_the_binding_answer_must_carry_a_root() public {
        Ctx memory c = _settledDeferred(0);
        bytes32 claimId = _challenge(c, _trace(_corrupt(c.truth.st, 4)));
        vm.prank(attester);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotBound.selector, claimId));
        t3.bindAndDefend(claimId, bytes32(0), _at(c.receipt, 0), _at(c.receipt, STEPS));
    }

    /// @dev Kills T3D.RD.eager_branch_tier_only and T3D.RD.eager_root_dropped (review r2, Q5/Q6). With tier 3D on, an
    /// eager receipt still answers with the root its leaf committed: anyone may send the answer, an offered root is
    /// refused, and nothing is bound.
    function test_with_3d_on_an_eager_claim_answers_with_its_committed_root() public {
        Ctx memory c = _unsettledDeferred(0);
        c.leaf.specId = toySpec.specId(); // eager, with its root
        c.leaf.traceRoot = c.receipt.root;
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
        _settleT3(c);
        Trace memory lie = _trace(_corrupt(c.truth.st, 4));
        bytes32 claimId = _challenge(c, lie);
        vm.prank(attester);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.AlreadyBound.selector, claimId));
        t3.bindAndDefend(claimId, c.receipt.root, _at(c.receipt, 0), _at(c.receipt, STEPS));
        _defend(claimId, c.receipt); // a stranger answers
        assertEq(t3.game().claimOf(claimId).rootRespondent, c.receipt.root);
        assertEq(t3.boundRoot(c.id), bytes32(0), "an eager receipt binds nothing");
        _play(claimId, lie, c.receipt);
        assertEq(t3.game().claimOf(claimId).winner, address(t3.seat()));
    }

    // ---- §6 step 3: a binding whose answer reverts binds nothing --------------------------------------------------------

    function test_a_binding_answer_that_reverts_leaves_nothing_bound() public {
        Ctx memory c = _settledDeferred(0);
        bytes32 claimId = _challenge(c, _trace(_corrupt(c.truth.st, 4)));
        address seat = address(t3.seat()); // read before prank, which an external view would consume
        vm.prank(attester);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, seat, 0));
        t3.bindAndDefend(claimId, keccak256("a root the endpoints are not in"), _at(c.receipt, 0), _at(c.receipt, STEPS));
        assertEq(t3.boundRoot(c.id), bytes32(0));
        _bind(claimId, c.receipt); // the attester can still bind the real one
        assertEq(t3.boundRoot(c.id), c.receipt.root);
    }

    // ---- §4 row "the attester never binds" ----------------------------------------------------------------------------

    function test_an_attester_that_never_binds_loses_the_receipt() public {
        Ctx memory c = _settledDeferred(0); // honest, but no root is ever bound
        bytes32 claimId = _challenge(c, _trace(_corrupt(c.truth.st, 2)));
        vm.warp(block.timestamp + 61);
        t3.game().forfeit(claimId);
        t3.settle(claimId);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
        assertEq(bond.bondOf(attester), 0);
        assertEq(t3.boundRoot(c.id), bytes32(0));
    }

    /// @dev Design §2 item 3, several claims: a later claim may still be bound and defended, but once the forfeited
    /// earlier claim is settled the receipt is INVALID for good.
    function test_a_binding_under_a_later_claim_does_not_undo_a_forfeited_earlier_one() public {
        Ctx memory c = _settledDeferred(0);
        uint256 t0 = block.timestamp;
        bytes32 id1 = _challenge(c, _trace(_corrupt(c.truth.st, 2)));
        vm.warp(t0 + 40);
        Trace memory lie2 = _trace(_corrupt(c.truth.st, 5));
        bytes32 id2 = _open(other, _opening(c, lie2));
        vm.warp(t0 + 61); // past the first claim's answer deadline, inside the second's
        t3.game().forfeit(id1);
        _bind(id2, c.receipt);
        t3.settle(id1);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
        _play(id2, lie2, c.receipt);
        assertEq(t3.game().claimOf(id2).winner, address(t3.seat()));
        t3.settle(id2);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID(), "status leaves LIVE only once");
    }

    /// @dev §6 step 3: a forfeit settled at or after T* ends the receipt INDETERMINATE, as for any tier-3 claim settled
    /// late (design §5, liveness).
    function test_a_missed_binding_settled_at_t_star_ends_indeterminate() public {
        Ctx memory c = _settledDeferred(0);
        bytes32 claimId = _challenge(c, _trace(_corrupt(c.truth.st, 2)));
        vm.warp(t3.tStarOf(c.id));
        t3.game().forfeit(claimId);
        t3.settle(claimId);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE());
        assertFalse(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), STAKE, "INDETERMINATE moves no stake");
    }
}

/// @dev Tier 3D off (the default `_deferredSpecId() == 0`): a zero root and spec id 0 keep their pre-3D meaning.
contract T3DOffTest is T3Fixture {
    function _unsettledEager(uint32 badIndex) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = badIndex == 0 ? c.truth : _trace(_corrupt(c.truth.st, badIndex));
        _commit(c, c.receipt.st[STEPS]);
    }

    /// @dev Kills T3D.RD.off_zero_root_binds, T3D.RD.root_rule_ungated and T3D.RD.eager_root_arg_ignored.
    function test_with_3d_off_a_zero_root_receipt_settles_and_nothing_can_be_bound() public {
        Ctx memory c = _unsettledEager(0);
        c.leaf.traceRoot = bytes32(0);
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
        _settleT3(c); // admitted, as before tier 3D
        bytes32 claimId = _challenge(c, _trace(_corrupt(c.truth.st, 3)));
        vm.prank(attester);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.AlreadyBound.selector, claimId));
        t3.bindAndDefend(claimId, c.receipt.root, _at(c.receipt, 0), _at(c.receipt, STEPS));
        // the answer is made with the recorded zero root, which no state opens to
        address seat = address(t3.seat()); // read before prank, which an external view would consume
        vm.prank(attester);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, seat, 0));
        t3.defend(claimId, _at(c.receipt, 0), _at(c.receipt, STEPS));
        assertEq(t3.boundRoot(c.id), bytes32(0));
    }

    /// @dev Kills T3D.RD.zero_id_accepted.
    function test_with_3d_off_spec_id_zero_is_refused() public {
        Ctx memory c = _unsettledEager(0);
        c.leaf.specId = bytes32(0);
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongSpec.selector, bytes32(0)));
        _settleT3(c);
    }

    /// @dev With tier 3D off, a leaf naming any id but the eager one is refused, the would-be deferred id included.
    function test_with_3d_off_a_deferred_id_is_refused() public {
        Ctx memory c = _unsettledEager(0);
        c.leaf.specId = keccak256("qvm2 deferred");
        c.leaf.traceRoot = bytes32(0);
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongSpec.selector, keccak256("qvm2 deferred")));
        _settleT3(c);
    }
}
