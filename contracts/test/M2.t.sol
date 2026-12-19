// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {T3Fixture} from "./T3.t.sol";
import {D14Fixture} from "./D14.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {QvmTraceSpec} from "../src/QvmTraceSpec.sol";
import {Qvm2TraceSpec} from "../src/Qvm2TraceSpec.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";

/// @title v22 M2: the prefix claim, the metered-trace note's §2 and §4 as amended by §7
/// @notice A receipt's `steps` must be the index of its trace's first final state: a trace that is final at `h < steps`
/// was padded, and a challenger may say so with `challengePrefix`. The claim has no output term; the respondent loses at
/// once, at `answer`, if its own state at `h` is final (`CAUSE_PADDED`), and otherwise the ordinary bisection runs on the
/// two states at `h` (exactly one is final, so the interval is never converged at open). A respondent that never answers
/// loses by `ANSWER_TIMEOUT`: silence is not a way out (NOTE §7 R2d).
/// @dev Every test names the mutation row of `MUTATION-ROWS.txt` it is meant to kill. The fixture's toy specification
/// declares a state final exactly when its low 16 bytes are nonzero (`ToyTraceSpec.isFinal`), which ToyVM's step rule
/// never enters or leaves, so a padded receipt is the honest run with that marker from index `h` on.
abstract contract M2Fixture is T3Fixture {
    /// @dev A settled receipt of `steps` transitions whose committed trace is the true run until `h`, then final
    /// (the low 16 bytes carry `tail`): the run "halted" at `h` and the receipt says `steps > h`.
    function _settledPadded(uint32 steps, uint32 h, uint128 tail) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), steps));
        c.receipt = _trace(_corruptTail(c.truth.st, h, tail));
        _commit(c, c.receipt.st[steps]);
        _settleT3(c);
    }

    /// @dev The prefix claim's opening: the challenger's states 0 and `h` against its own root (of the receipt's length).
    function _prefixOpening(Ctx memory c, Trace memory mine, uint32 h)
        internal
        pure
        returns (ReceiptDispute.Opening memory o)
    {
        o = ReceiptDispute.Opening({
            receipt: c.r,
            trace: c.leaf,
            rootChallenger: mine.root,
            first: _at(mine, 0),
            last: _at(mine, h)
        });
    }

    function _openPrefix(address who, Ctx memory c, Trace memory mine, uint32 h) internal returns (bytes32 claimId) {
        vm.prank(who);
        return t3.challengePrefix(_prefixOpening(c, mine, h), h);
    }
}

contract M2Test is M2Fixture {
    uint32 internal constant H = 3;

    /// @dev Kills V22.M2.immediate_loss (the branch's `if` to `false`, so the padded answer falls through to a
    /// bisection), V22.M2.cause_padded (`CAUSE_PADDED` to `CAUSE_STEP`) and V22.M2.defend_skip (the `ch.h == 0` guard
    /// inverted, so the answering call reverts `OutputNotCommitted`): a padded receipt loses at once, by anyone's call.
    function test_a_padded_receipt_loses_at_once_with_cause_padded() public {
        Ctx memory c = _settledPadded(STEPS, H, 1);
        bytes32 claimId = _openPrefix(challenger, c, c.receipt, H);
        DisputeBisection.Claim memory cl = t3.game().claimOf(claimId);
        assertEq(cl.steps, H, "the claim's terminal index is h");
        assertEq(cl.hi, H);
        assertTrue(cl.prefix, "a prefix claim");
        assertEq(cl.outputHash, bytes32(0), "no output term");
        assertEq(cl.hiChallenger, keccak256(c.receipt.st[H]), "the challenger's final state at h");
        assertEq(t3.liveChallenges(c.id), 1);

        // anyone may answer; the challenger itself does here
        vm.prank(challenger);
        t3.defend(claimId, _at(c.receipt, 0), _at(c.receipt, H));
        (uint8 stage, address winner, uint8 cause) = t3.game().outcomeOf(claimId);
        assertEq(stage, 3, "lost at answer, without a bisection");
        assertEq(winner, address(t3), "the claim's winner is the challenger side");
        assertEq(cause, t3.game().CAUSE_PADDED());

        t3.settle(claimId);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
        assertEq(t3.liveChallenges(c.id), 0);
        assertEq(bond.bondOf(attester), 0, "L = I + R + K is the whole stake");
        assertEq(t3.claimable(challenger), 2 * B);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "the charge is refunded with I + R");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY);
        assertEq(t3.claimable(attester), 0, "no defender's share when the receipt falls");
        assertEq(token.balanceOf(address(t3)), 2 * B + CHARGE + INDEMNITY + RECOVERY + PENALTY);

        // L is discharged exactly once: the claim is settled, and a second settle is refused
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.AlreadySettled.selector, claimId));
        t3.settle(claimId);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "no second discharge");

        vm.prank(challenger);
        t3.withdraw();
        vm.prank(requester);
        t3.withdraw();
        t3.burn();
        assertEq(token.balanceOf(challenger), 100_000);
        assertEq(token.balanceOf(requester), INDEMNITY + RECOVERY + CHARGE);
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), PENALTY);
        assertEq(token.balanceOf(address(t3)), 0);
    }

    /// @dev NOTE §7 R2d: silence is not a way out. The same padded receipt, nobody answers: the claim wins by
    /// `ANSWER_TIMEOUT` and the receipt is INVALID with L discharged once and the charge refunded. Kills
    /// V22.M2.immediate_loss from the other side: with the branch dead the claim still wins here, but the first test's
    /// assertion of stage 3 at `answer` is what names the branch; this one holds the outcome independent of it.
    function test_a_padded_receipt_with_no_answer_loses_by_answer_timeout() public {
        Ctx memory c = _settledPadded(STEPS, H, 1);
        bytes32 claimId = _openPrefix(challenger, c, c.receipt, H);
        vm.warp(t3.game().deadlineOf(claimId) + 1);
        t3.game().forfeit(claimId);
        (uint8 stage, address winner, uint8 cause) = t3.game().outcomeOf(claimId);
        assertEq(stage, 3);
        assertEq(winner, address(t3));
        assertEq(cause, t3.game().CAUSE_ANSWER_TIMEOUT());

        t3.settle(claimId);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), 0, "L is discharged once, for good");
        assertEq(t3.claimable(challenger), 2 * B);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "the charge is refunded");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY);
        assertEq(t3.liveChallenges(c.id), 0);
    }

    /// @dev An honest receipt (no final state before its `steps`, the toy rule's run) beats a prefix claim whose
    /// challenger trace is final at `h`: the respondent's state at `h` is not final, so it does not lose at once, the
    /// bisection converges on `h`, and the fabricated final state is the invalid transition (`CAUSE_STEP`, for the
    /// respondent). Kills V22.M2.defend_skip too (the mutant's output check would refuse this answer).
    function test_an_honest_receipt_beats_a_prefix_claim_by_cause_step() public {
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corruptTail(c.truth.st, H, 1));
        bytes32 claimId = _openPrefix(challenger, c, lie, H);
        assertEq(t3.challengeOf(claimId).h, H);

        vm.prank(stranger);
        t3.defend(claimId, _at(c.receipt, 0), _at(c.receipt, H));
        assertEq(t3.game().claimOf(claimId).stage, 2, "the respondent's state at h is not final: the game goes on");

        _play(claimId, lie, c.receipt);
        (uint8 stage, address winner, uint8 cause) = t3.game().outcomeOf(claimId);
        assertEq(stage, 3);
        assertEq(winner, address(t3.seat()), "the honest receipt's step is the valid one");
        assertEq(cause, t3.game().CAUSE_STEP());

        uint256 share = (B * t3.defendBps()) / 10_000;
        t3.settle(claimId);
        assertEq(t3.statusOf(c.id), t3.STATUS_LIVE(), "the receipt stood, it is not INVALID");
        assertEq(bond.bondOf(attester), STAKE);
        assertEq(t3.claimable(challenger), B, "the challenger gets its front back only");
        assertEq(t3.claimable(attester), share, "the defender's share");
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), B - share);
        assertEq(t3.claimable(requester), 0);
        assertEq(bond.reservedOf(attester), INDEMNITY + RECOVERY + PENALTY, "the liability stays reserved: none was discharged");
    }

    /// @dev NOTE §7 R1/R2e: the index must lie strictly inside the trace, `0 < h < steps`. Kills
    /// V22.M2.prefix_bound (the `h >= o.trace.steps` back to `h > o.trace.steps`): `h == steps` must be refused.
    function test_prefix_index_zero_and_at_or_past_steps_are_refused() public {
        Ctx memory c = _settledPadded(STEPS, H, 1);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadPrefix.selector, uint32(0), STEPS));
        _openPrefix(challenger, c, c.receipt, 0);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadPrefix.selector, STEPS, STEPS));
        _openPrefix(challenger, c, c.receipt, STEPS);
        ReceiptDispute.Opening memory o = _prefixOpening(c, c.receipt, 1);
        o.last = _at(c.receipt, 0);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadPrefix.selector, STEPS + 1, STEPS));
        vm.prank(challenger);
        t3.challengePrefix(o, STEPS + 1);
        assertEq(t3.liveChallenges(c.id), 0);
        assertEq(t3.claimable(challenger), 0, "a refused claim pulls no bond");
    }

    /// @dev The challenger's own state at `h` must be final; a non-final one is refused and no claim is recorded. Kills
    /// V22.M2.open_not_final (the requirement removed): the mutant would open a claim on a non-final state.
    function test_a_non_final_challenger_state_at_h_is_refused() public {
        Ctx memory c = _settled(STEPS, 0);
        bytes32 expected = keccak256(
            abi.encode(keccak256("cif17/t3-prefix"), address(hub), c.id, c.truth.root, challenger, H)
        );
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotFinal.selector, expected));
        _openPrefix(challenger, c, c.truth, H);
        assertEq(t3.liveChallenges(c.id), 0);
        assertEq(t3.claimable(challenger), 0);
    }

    /// @dev The game's own `h >= 1` check (the integration refuses 0 first, so this is the only way to reach it): with
    /// the check removed the mutant reverts `NotFinal` instead. Kills V22.M2.open_h_ge_1 (the check to `false`).
    function test_the_game_refuses_a_prefix_claim_at_index_zero() public {
        Ctx memory c = _settled(STEPS, 0);
        DisputeBisection g = t3.game(); // read before the prank: the getter call would consume it
        token.mint(address(t3), B);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BadTrace.selector, uint32(0)));
        vm.prank(address(t3));
        g.openPrefix(
            keccak256("m2 direct prefix at 0"), challenger, c.truth.root, 0, B, _at(c.truth, 0), _at(c.truth, 0)
        );
    }

    /// @dev NOTE §7 R2e: the id binds `h` and the prefix domain. Kills V22.M2.prefix_domain (the domain to
    /// `D_T3_CLAIM`): the exact ids are recomputed from the domain strings, not merely compared with each other.
    function test_prefix_claim_ids_bind_the_domain_and_h() public {
        Ctx memory c = _settledPadded(STEPS, 2, 1);
        bytes32 id2 = _openPrefix(challenger, c, c.receipt, 2);
        assertEq(
            id2,
            keccak256(abi.encode(keccak256("cif17/t3-prefix"), address(hub), c.id, c.receipt.root, challenger, uint32(2)))
        );
        bytes32 id4 = _openPrefix(challenger, c, c.receipt, 4);
        assertEq(
            id4,
            keccak256(abi.encode(keccak256("cif17/t3-prefix"), address(hub), c.id, c.receipt.root, challenger, uint32(4)))
        );
        assertTrue(id2 != id4, "two prefix claims at different h are separate claims");
        bytes32 outputId = t3.claimIdOf(c.id, c.receipt.root, challenger);
        assertEq(
            outputId,
            keccak256(abi.encode(keccak256("cif17/t3-claim"), address(hub), c.id, c.receipt.root, challenger)),
            "an output claim's own domain"
        );
        assertTrue(outputId != id2, "a prefix claim and an output claim of the same challenger and root differ");
        assertEq(t3.liveChallenges(c.id), 2);
    }
}

/// @dev Tier 3D (TIER-3D-DESIGN §4): a deferred receipt's attester binds a root in its first answer. A padded attester
/// that binds the padded root has proved its own trace final at `h`, so it loses at once. Kills V22.M2.immediate_loss
/// on the deferred path as well (the mutant would carry on to a bisection).
contract M2DeferredTest is M2Fixture {
    bytes32 internal constant DEFERRED = keccak256("qvm2 deferred");

    function _deferredSpecId() internal pure override returns (bytes32) {
        return DEFERRED;
    }

    /// @dev `_commit`, then the leaf retyped to the deferred profile: no root, the same steps and final state.
    function _commitDeferred(Ctx memory c) internal view {
        _commit(c, c.receipt.st[STEPS]);
        c.leaf.specId = DEFERRED;
        c.leaf.traceRoot = bytes32(0);
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
    }

    function _settledPaddedDeferred(uint32 h) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corruptTail(c.truth.st, h, 1));
        _commitDeferred(c);
        _settleT3(c);
    }

    function test_a_deferred_padded_attester_binds_and_loses_at_once() public {
        Ctx memory c = _settledPaddedDeferred(2);
        bytes32 claimId = _openPrefix(challenger, c, c.receipt, 2);
        assertTrue(t3.game().claimOf(claimId).prefix);

        // the binder names the padded root; its state at h is final, so the claim ends here
        vm.prank(attester);
        t3.bindAndDefend(claimId, c.receipt.root, _at(c.receipt, 0), _at(c.receipt, 2));
        (uint8 stage, address winner, uint8 cause) = t3.game().outcomeOf(claimId);
        assertEq(stage, 3);
        assertEq(winner, address(t3));
        assertEq(cause, t3.game().CAUSE_PADDED());
        assertEq(t3.challengeOf(claimId).rootDefender, bytes32(0), "the deferred leaf carries no root");
        assertEq(t3.game().claimOf(claimId).rootRespondent, c.receipt.root, "the root was bound at the answer");

        t3.settle(claimId);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
        assertEq(t3.claimable(challenger), 2 * B);
        assertEq(bond.bondOf(attester), 0);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY);
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), PENALTY);
    }
}

/// @dev v21 D14 seats: the prefix claim's root is of the receipt's length, so a drawn seat's checkpoint index and the
/// merkle path in its commitment still verify against it, and the seat is paid `claimSeat` after its own win.
contract M2SeatTest is D14Fixture {
    function _k() internal pure override returns (uint8) {
        return 2;
    }

    function _settledPadded(uint32 steps, uint32 h, uint128 tail) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), steps));
        c.receipt = _trace(_corruptTail(c.truth.st, h, tail));
        _commit(c, c.receipt.st[steps]);
        _settleT3(c);
    }

    function _prefixOpening(Ctx memory c, Trace memory mine, uint32 h)
        internal
        pure
        returns (ReceiptDispute.Opening memory o)
    {
        o = ReceiptDispute.Opening({
            receipt: c.r,
            trace: c.leaf,
            rootChallenger: mine.root,
            first: _at(mine, 0),
            last: _at(mine, h)
        });
    }

    function test_a_seat_that_committed_on_the_prefix_root_is_paid() public {
        Ctx memory c = _settledPadded(STEPS, 2, 1);
        _draw(c);
        uint8 i = 0;
        address seat = watchers.seatOf(c.id, i);
        bytes32 salt = keccak256("m2 prefix seat");
        // the commitment's leaf is the state at the seat's own checkpoint index in the claim's (padded) root
        _commitSeat(c, i, c.receipt.root, c.receipt, salt);
        vm.warp(_tc(c));

        vm.prank(seat);
        bytes32 claimId = t3.challengePrefix(_prefixOpening(c, c.receipt, 2), 2);
        assertEq(t3.challengeOf(claimId).challenger, seat);
        // nobody answers: the seat wins by timeout, then settles and takes its bounty
        vm.warp(t3.game().deadlineOf(claimId) + 1);
        t3.game().forfeit(claimId);
        t3.settle(claimId);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
        assertEq(_credit(seat), 2 * B, "the bonds only until the seat claims");

        (uint32 j,) = watchers.checkpointIndex(c.id, i);
        assertLt(j, STEPS, "the checkpoint index lies inside the receipt's steps");
        watchers.claimSeat(claimId, salt, c.receipt.st[j], c.receipt.paths[j]);
        assertEq(_credit(seat), BOUNTY + 2 * B, "the seat's W arrived on the prefix claim's root");
        assertTrue(watchers.paidOf(c.id, i));
    }
}

/// @dev The specifications' final-status sets, as unit tests of `isFinal` (§2): QVM v1's HALTED and FAULT, QVM v2's
/// HALTED, TRAP and FAULT. A malformed state is never final. Kills V22.M2.qvm1_drop_halted, V22.M2.qvm1_drop_fault,
/// V22.M2.qvm2_drop_halted, V22.M2.qvm2_drop_trap and V22.M2.qvm2_drop_fault.
contract M2QvmFinalityTest is Test {
    QvmTraceSpec internal v1;
    Qvm2TraceSpec internal v2;
    bytes32[25] internal z; // z[h]: the root of an all-zero subtree of height h (both specs' memory)

    uint8 internal constant S_INIT = 0;
    uint8 internal constant S_RUNNING = 1;
    uint8 internal constant S_HALTED = 2;
    uint8 internal constant S_FAULT = 3;
    uint8 internal constant S_TRAP = 4;
    /// @dev The instruction sits at address 0 and the operands are 0 too, so every slot of a state is the same word and
    /// the same all-zero-sibling path: the tree's only nonzero leaf is index 0.
    uint32 internal constant PC = 0;

    function setUp() public {
        v1 = new QvmTraceSpec();
        v2 = new Qvm2TraceSpec();
        z[0] = _leaf(bytes32(0));
        for (uint256 i = 1; i < 25; ++i) {
            z[i] = _node(z[i - 1], z[i - 1]);
        }
    }

    function _leaf(bytes32 w) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(uint8(0), w));
    }

    function _node(bytes32 l, bytes32 r) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(uint8(1), l, r));
    }

    /// @dev The memory root when the only nonzero word is `w` at `addr`.
    function _rootAt(uint32 addr, bytes32 w) internal view returns (bytes32 h) {
        h = _leaf(w);
        for (uint256 i; i < 24; ++i) {
            h = (addr >> i) & 1 == 0 ? _node(h, z[i]) : _node(z[i], h);
        }
    }

    /// @dev A word and its 24 zero siblings (the path of any address in an all-zero memory).
    function _slot(uint32 addr, bytes32 w) internal view returns (bytes memory s) {
        addr; // the path is the same for every address: all siblings are zero subtrees
        s = abi.encodePacked(w);
        for (uint256 i; i < 24; ++i) {
            s = abi.encodePacked(s, z[i]);
        }
    }

    // ---- QVM v1: op, a, b, c, 19 immediate bytes ----------------------------------------------------------------

    function _v1Ins(uint8 op, uint32 a, uint32 b, uint32 c, bytes memory imm) internal pure returns (bytes32) {
        bytes memory w = new bytes(32);
        w[0] = bytes1(op);
        for (uint256 k; k < 4; ++k) {
            w[1 + k] = bytes1(uint8(a >> (24 - 8 * k)));
            w[5 + k] = bytes1(uint8(b >> (24 - 8 * k)));
            w[9 + k] = bytes1(uint8(c >> (24 - 8 * k)));
        }
        for (uint256 k; k < imm.length; ++k) {
            w[13 + k] = imm[k];
        }
        return bytes32(w);
    }

    function _v1Init() internal view returns (bytes memory) {
        return abi.encodePacked(S_INIT, uint32(0), z[24]);
    }

    function _v1Running() internal view returns (bytes memory) {
        bytes32 w = _v1Ins(2, 0, 0, 0, ""); // COPY, valid at RUNNING
        bytes32 root = _rootAt(PC, w);
        return abi.encodePacked(S_RUNNING, PC, root, _slot(PC, w), _slot(PC, w), _slot(PC, w), _slot(PC, w));
    }

    function _v1Halted() internal view returns (bytes memory) {
        bytes32 w = _v1Ins(1, 0, 0, 0, abi.encodePacked(uint8(16))); // HALT, output length 16
        bytes32 root = _rootAt(PC, w);
        return abi.encodePacked(S_HALTED, PC, root, _slot(PC, w), _slot(PC, w), _slot(PC, w), _slot(PC, w));
    }

    function _v1Fault() internal view returns (bytes memory) {
        // an undecodable word (op 0) at pc, whose slot proves against the all-zero memory root
        return abi.encodePacked(S_FAULT, PC, z[24], _slot(PC, 0));
    }

    function test_qvm_v1_final_statuses_are_halted_and_fault() public view {
        assertTrue(v1.isFinal(_v1Halted()), "HALTED is final");
        assertTrue(v1.isFinal(_v1Fault()), "FAULT is final");
        assertFalse(v1.isFinal(_v1Init()), "INIT is not final");
        assertFalse(v1.isFinal(_v1Running()), "RUNNING is not final");
        assertFalse(v1.isFinal(abi.encodePacked(S_HALTED, uint32(0))), "a truncated state is not final");
        assertFalse(v1.isFinal(bytes("")), "an empty state is not final");
    }

    // ---- QVM v2: op, a, b, c, 15 immediate bytes, p ---------------------------------------------------------------

    function _v2Ins(uint8 op, uint256 a, uint256 b, uint256 c, uint256 p, uint256 imm) internal pure returns (bytes32) {
        return bytes32((uint256(op) << 248) | (a << 216) | (b << 184) | (c << 152) | (imm << 32) | p);
    }

    function _v2Init() internal view returns (bytes memory) {
        return abi.encodePacked(S_INIT, uint32(0), z[24]);
    }

    function _v2Running() internal view returns (bytes memory) {
        bytes32 w = _v2Ins(2, 0, 0, 0, 0, 0); // COPY, valid at RUNNING
        bytes32 root = _rootAt(PC, w);
        return abi.encodePacked(
            S_RUNNING, PC, root, _slot(PC, w), _slot(PC, w), _slot(PC, w), _slot(PC, w), _slot(PC, w)
        );
    }

    function _v2Halted() internal view returns (bytes memory) {
        bytes32 w = _v2Ins(1, 0, 0, 0, 0, uint256(16) << 112); // HALT, output length 16 (imm's top byte)
        bytes32 root = _rootAt(PC, w);
        return abi.encodePacked(
            S_HALTED, PC, root, _slot(PC, w), _slot(PC, w), _slot(PC, w), _slot(PC, w), _slot(PC, w)
        );
    }

    function _v2Trap() internal view returns (bytes memory) {
        return abi.encodePacked(S_TRAP, PC, z[24]);
    }

    function _v2Fault() internal view returns (bytes memory) {
        return abi.encodePacked(S_FAULT, PC, z[24], _slot(PC, 0));
    }

    function test_qvm_v2_final_statuses_are_halted_trap_and_fault() public view {
        assertTrue(v2.isFinal(_v2Halted()), "HALTED is final");
        assertTrue(v2.isFinal(_v2Trap()), "TRAP is final");
        assertTrue(v2.isFinal(_v2Fault()), "FAULT is final");
        assertFalse(v2.isFinal(_v2Init()), "INIT is not final");
        assertFalse(v2.isFinal(_v2Running()), "RUNNING is not final");
        assertFalse(v2.isFinal(abi.encodePacked(S_TRAP, uint32(PC), z[24], hex"00")), "a 38-byte TRAP is malformed");
        assertFalse(v2.isFinal(bytes("")), "an empty state is not final");
    }
}
