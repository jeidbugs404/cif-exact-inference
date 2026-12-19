// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {AttesterBond} from "../src/AttesterBond.sol";
import {ITraceSpec} from "../src/ITraceSpec.sol";
import {Base} from "../test/Base.sol";
import {TraceKit} from "../test/TraceKit.sol";
import {ToyTraceSpec} from "../test/ToyTraceSpec.sol";

/// @title Independent blind tests for slice T3-E: T3-20 (metered units) and T3-21 (the prefix claim, with RE-2 and
/// RE-12 as amended). Every expectation below is read from RULES-T3.txt (cited as `// RULES <n>`) and from the two
/// v22 preamble paragraphs (cited as `// RULES preamble (v22)`).
contract IndepT3_T3E is Base, TraceKit {
    // RULES preamble (v22): D_LEAF_TRACE is keccak256("cif17/leaf/trace"); a trace leaf's hash is
    // keccak256(abi.encode(D_LEAF_TRACE, traceRoot, steps, specId, finalStateHash)), proved into `evidenceRoot` by
    // Merkle.verify with sorted-pair keccak. A one-leaf tree has root == leaf and an empty path.
    bytes32 internal constant D_LEAF_TRACE = keccak256("cif17/leaf/trace");

    /// @dev The event T3-3 names for a settled trace (RULES 288-289).
    event TraceCommitted(bytes32 indexed requestId, bytes32 traceRoot, uint32 steps, bytes32 finalStateHash);
    /// @dev The event T3-3 names when the book is written (RULES 296).
    event ReceiptStatus(bytes32 indexed requestId, uint8 status);

    /// @dev T3-20: the steps one unit buys, set on the fixture's specification before the dispute contract reads it
    /// once at construction (RULES 477-478).
    uint256 internal spu;

    bytes32 internal rid;
    InferenceHub.RequestParams internal rp;
    CifTypes.Receipt internal rcpt;
    CifTypes.TraceLeaf internal sleaf;
    bytes internal rout;
    Trace internal rtrace;

    // ---- fixture ---------------------------------------------------------------------------------------------------
    /// RULES 477-478: "`ReceiptDispute` reads it once at construction"; the fixture fixes the specification's
    /// steps-per-unit before that read, as HELPERS' `_newSpec` does.
    function _newSpec() internal override returns (ITraceSpec) {
        toySpec = new ToyTraceSpec();
        toySpec.setStepsPerUnit(spu);
        return toySpec;
    }

    /// Deploy the world for a tier-3 deployment fixed at `stepsPerUnit_`, and fund the receipt's attester (roster[0])
    /// with free stake, because settlement reserves L = I + R + K of it (RULES 292-294).
    function _world(uint256 stepsPerUnit_) internal {
        spu = stepsPerUnit_;
        withT3 = true;
        _deployAll(true, false, 100);
        token.mint(roster[0], 1e24);
        vm.startPrank(roster[0]);
        token.approve(address(bond), 1e24);
        bond.deposit(1e24);
        vm.stopPrank();
    }

    /// RULES 278-280: tier 3 is accepted only if the hub names a dispute contract, the runtime class equals
    /// disputes.runtimeClass() and the finality window is at least disputes.minChallengeWindow(); k is 1.
    function _t3Params() internal view returns (InferenceHub.RequestParams memory p) {
        p = _params();
        p.tier = 3;
        p.k = 1;
        p.runtimeClass = runtime.runtimeClass;
        p.finalityWindow = 1 hours; // exactly minChallengeWindow (RULES 279: "at least")
    }

    function _askT3() internal returns (bytes32 id) {
        rp = _t3Params();
        id = _ask(requester, rp);
        rid = id;
    }

    /// The receipt's trace of `steps` transitions: state 0 is the specification's initial state (RULES 304-305), and
    /// from `finalFrom` on every state carries a nonzero tail, which is the toy specification's final marker.
    function _build(uint32 steps, uint32 finalFrom, uint32 units) internal {
        bytes[] memory st = new bytes[](uint256(steps) + 1);
        st[0] = toySpec.initialState(rid, rp.queryCommitment, rp.paramsDigest, rp.modelRoot);
        for (uint32 i = 1; i <= steps; ++i) {
            uint128 v = uint128(i);
            st[i] = (finalFrom != 0 && i >= finalFrom) ? _tail(v) : _enc(v);
        }
        Trace memory t = _trace(st);
        rtrace = t;
        rout = st[steps];
        sleaf = CifTypes.TraceLeaf({
            traceRoot: t.root, steps: steps, specId: toySpec.specId(), finalStateHash: keccak256(rout)
        });
        rcpt = _receipt(rid, rp, rout, units, 1);
        rcpt.evidenceRoot = _leafHash(sleaf);
    }

    /// RULES 283-285: the report payload is a TraceReport: the receipt report's fields, then the leaf and its path.
    function _tracePayload() internal view returns (bytes memory) {
        return abi.encode(
            ReceiptDispute.TraceReport({
                kind: CifTypes.KIND_RECEIPT,
                receipt: rcpt,
                output: rout,
                proofs: _proofs(),
                payees: bytes(""),
                trace: sleaf,
                tracePath: new bytes32[](0)
            })
        );
    }

    /// RULES preamble (v22): the trace leaf's hash.
    function _leafHash(CifTypes.TraceLeaf memory l) internal pure returns (bytes32) {
        return keccak256(abi.encode(D_LEAF_TRACE, l.traceRoot, l.steps, l.specId, l.finalStateHash));
    }

    function _settleOk() internal {
        hub.settle(_bundle(_wrap(_tracePayload(), keccak256(abi.encode("t3e", rid, rcpt.units, sleaf.finalStateHash))), _firstF1()));
    }

    /// A 32-byte state carrying a nonzero tail: final under the toy specification.
    function _tail(uint128 v) internal pure returns (bytes memory b) {
        b = new bytes(32);
        assembly {
            mstore(add(b, 32), or(shl(128, v), 1))
        }
    }

    /// The challenger's own tree, of the receipt's length (states 0..steps): state 0 is the specification's initial
    /// state, states from `finalFrom` on are final, and every state differs from the receipt trace's state.
    function _chalTrace(uint32 steps, uint32 finalFrom) internal view returns (Trace memory t) {
        bytes[] memory st = new bytes[](uint256(steps) + 1);
        st[0] = toySpec.initialState(rid, rp.queryCommitment, rp.paramsDigest, rp.modelRoot);
        for (uint32 i = 1; i <= steps; ++i) {
            uint128 v = uint128(5_000 + i);
            st[i] = (finalFrom != 0 && i >= finalFrom) ? _tail(v) : _enc(v);
        }
        t = _trace(st);
    }

    /// Fund a challenger with enough for several claims of 2B and approve the dispute contract. Called before any
    /// `vm.expectRevert`, because mint and approve are themselves external calls.
    function _fundChallenger(address who) internal {
        uint256 amt = 10 * t3.bondFor(rp);
        token.mint(who, amt);
        vm.prank(who);
        token.approve(address(t3), type(uint256).max);
    }

    /// T3-21: `challengePrefix(o, h)` passes challenge's checks (RULES 488-490) and charges its bond (2B, RULES 312).
    /// IS10 fix (lead) F3-47 (kind 1): the opening, apart from the call, so a refusal test can build it before
    /// `vm.expectRevert` (`_chalTrace` calls toySpec.initialState, an external call that took the expectation in IS9).
    function _prefixOpening(uint32 h, uint32 steps, uint32 finalFrom) internal view returns (ReceiptDispute.Opening memory o) {
        Trace memory ct = _chalTrace(steps, finalFrom);
        o = ReceiptDispute.Opening({
            receipt: rcpt, trace: sleaf, rootChallenger: ct.root, first: _at(ct, 0), last: _at(ct, h)
        });
    }

    function _openPrefix(uint32 h, uint32 steps, uint32 finalFrom, address who) internal returns (bytes32 claimId) {
        ReceiptDispute.Opening memory o = _prefixOpening(h, steps, finalFrom);
        vm.prank(who);
        claimId = t3.challengePrefix(o, h);
    }

    /// The seat's answer for a prefix claim: the receipt trace's states 0 and `h` (RULES 493-495; RE-2 197-198).
    function _defendPrefix(bytes32 claimId, uint32 h) internal {
        t3.defend(claimId, _at(rtrace, 0), _at(rtrace, h));
    }

    /// The challenger's tree with a malformed 31-byte state at `h`, which `isFinal` calls false without reverting
    /// (RULES 486).
    function _shortTrace(uint32 steps, uint32 h) internal view returns (Trace memory t) {
        bytes[] memory st = new bytes[](uint256(steps) + 1);
        st[0] = toySpec.initialState(rid, rp.queryCommitment, rp.paramsDigest, rp.modelRoot);
        for (uint32 i = 1; i <= steps; ++i) {
            st[i] = i == h ? new bytes(31) : _enc(uint128(5_000 + i));
        }
        t = _trace(st);
    }

    // ---- T3-20: metered units ---------------------------------------------------------------------------------------
    // RULES 477-483: a specification reports `stepsPerUnit()`, the steps one unit buys, fixed for its life; both QVM
    // specifications report 1000. `ReceiptDispute` reads it once at construction, and `checkTrace` refuses a receipt
    // whose `units` exceed ceil(steps / stepsPerUnit()) (`UnitsOverTrace(requestId)`), after `EmptyTrace` and before any
    // money moves. Rounding is up, so a one-step trace buys one unit; an attester may charge less than its trace allows
    // and never more. A specification that reports zero leaves units unbound, as in v21.

    function test_T3_20_unitsOverTraceRefused() public {
        _world(1000);
        _askT3();
        _build(1000, 0, 2); // ceil(1000 / 1000) = 1 unit; 2 units exceed the trace
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnitsOverTrace.selector, rid));
        _settleOk();
        // no money moved and no book was written (RULES 479-480, 483)
        assertEq(t3.statusOf(rid), 0);
        assertEq(t3.heldOf(rid), 0);
        assertEq(uint8(hub.requestOf(rid).status), uint8(InferenceHub.Status.Open));
    }

    function test_T3_20_unitsAtCeilingAccepted() public {
        _world(1000);
        _askT3();
        _build(1000, 0, 1); // exactly ceil(1000 / 1000)
        vm.expectEmit(true, false, false, true, address(t3));
        emit TraceCommitted(rid, sleaf.traceRoot, 1000, sleaf.finalStateHash);
        _settleOk();
        assertEq(t3.statusOf(rid), 1); // LIVE (RULES 295-296)
    }

    function test_T3_20_roundingUpOneStepBuysOneUnit() public {
        _world(1000);
        _askT3();
        _build(1, 0, 2); // RULES 480-481: rounding is up, so a one-step trace buys one unit
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnitsOverTrace.selector, rid));
        _settleOk();
        _build(1, 0, 1); // one unit is the boundary and is accepted
        _settleOk();
        assertEq(t3.statusOf(rid), 1);
    }

    function test_T3_20_chargeLessThanAllowedAccepted() public {
        _world(500); // ceil(1000 / 500) = 2 units allowed
        _askT3();
        _build(1000, 0, 1); // RULES 480-481: the attester charges one unit, less than its trace allows
        _settleOk();
        assertEq(t3.statusOf(rid), 1);
    }

    function test_T3_20_zeroStepsPerUnitUnbindsUnits() public {
        _world(0); // RULES 481-482: zero leaves units unbound, as in v21
        _askT3();
        _build(3, 0, 999); // far more units than the trace's steps, still accepted
        _settleOk();
        assertEq(t3.statusOf(rid), 1);
    }

    function test_T3_20_readsStepsPerUnitOnce() public {
        _world(1000);
        _askT3();
        _build(1000, 0, 2);
        // the specification's value moves after construction; the contract read it once (RULES 477-478)
        toySpec.setStepsPerUnit(0);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnitsOverTrace.selector, rid));
        _settleOk();
        toySpec.setStepsPerUnit(type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnitsOverTrace.selector, rid));
        _settleOk();
        assertEq(t3.statusOf(rid), 0);
    }

    function test_T3_20_emptyTraceCheckedBeforeUnits() public {
        _world(1000);
        _askT3();
        _build(0, 0, 1); // zero steps: `EmptyTrace`, although 1 unit also exceeds ceil(0 / 1000) (RULES 479-480)
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.EmptyTrace.selector, rid));
        _settleOk();
        assertEq(t3.statusOf(rid), 0);
        assertEq(t3.heldOf(rid), 0);
    }

    // ---- T3-21: the prefix claim (with RE-2 and RE-12 as amended) ----------------------------------------------------
    // RULES 485-497: each specification gains `isFinal(state)`, true exactly for its final statuses and false for a
    // malformed state, never reverting. `challengePrefix(o, h)` requires `0 < h < o.trace.steps` (`BadPrefix(h, steps)`),
    // passes challenge's receipt, window, book and commit-phase checks and charges its bond, and derives its claim id
    // from D_T3_PREFIX, the hub, the receipt, the root, the challenger and `h`, so a prefix claim never collides with an
    // output claim and claims at different `h` are distinct. `openPrefix` proves the challenger's states 0 and `h`
    // against its own root and requires its state at `h` to be final (`NotFinal`; `h < 1` is `BadTrace(h)`), with no
    // output term. The respondent answers with its own states 0 and `h`; if its state at `h` is final it loses at once
    // with `CAUSE_PADDED` (6, RE-12), both bonds go to the challenger and the game ends at `h`; otherwise exactly one
    // state at `h` is final and the ordinary bisection decides over `[0, h]`; silence concedes through `forfeit`.

    /// A settled tier-3 receipt of `steps` transitions whose trace is final from `finalFrom` on (zero: never final);
    /// units are unbound here so that only T3-21's checks matter (T3-20 is tested above).
    function _settleT3(uint32 steps, uint32 finalFrom) internal {
        _world(0);
        _askT3();
        _build(steps, finalFrom, 1);
        _settleOk();
    }

    function test_T3_21_badPrefixBoundsRefused() public {
        _settleT3(4, 0);
        address who = address(0xC1);
        _fundChallenger(who);
        // RULES 488-489: `0 < h < o.trace.steps`
        ReceiptDispute.Opening memory o0_ = _prefixOpening(0, 4, 0); // IS10 fix (lead) F3-48 (kind 1): openings built
        ReceiptDispute.Opening memory o4_ = _prefixOpening(4, 4, 0); // before the expectations (IS9: did not revert)
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadPrefix.selector, uint32(0), uint32(4)));
        vm.prank(who);
        t3.challengePrefix(o0_, 0); // h = 0 is the claim's input, never final
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadPrefix.selector, uint32(4), uint32(4)));
        vm.prank(who);
        t3.challengePrefix(o4_, 4); // h = steps is the output claim's terminal index
    }

    function test_T3_21_prefixClaimIdsDistinct() public {
        _settleT3(4, 0);
        address who = address(0xC1);
        _fundChallenger(who);
        bytes32 c1 = _openPrefix(1, 4, 1, who);
        bytes32 c2 = _openPrefix(2, 4, 1, who); // the same root and challenger, another h
        assertTrue(c1 != c2);
        Trace memory ot = _chalTrace(4, 0);
        ReceiptDispute.Opening memory o = ReceiptDispute.Opening({
            receipt: rcpt, trace: sleaf, rootChallenger: ot.root, first: _at(ot, 0), last: _at(ot, 4)
        });
        vm.prank(who);
        bytes32 c3 = t3.challenge(o); // an output claim on the same receipt
        assertEq(c3, t3.claimIdOf(rid, ot.root, who)); // RULES 362-363: the output claim's own id
        assertTrue(c3 != c1 && c3 != c2); // RULES 490-491: a prefix claim never collides with an output claim
        ReceiptDispute.Challenge memory k1 = t3.challengeOf(c1);
        assertEq(uint256(k1.h), 1);
        assertEq(uint256(k1.stage), 1); // live
        assertEq(k1.bond, t3.bondFor(rp)); // the bond it charged
        assertTrue(!k1.won);
        assertEq(t3.liveChallenges(rid), 3);
        // the same h, root and challenger derives the same id, so the claim is refused: any revert conforms because
        // T3-21 names no error for this refusal (RULES preamble (v22))
        ReceiptDispute.Opening memory o1_ = _prefixOpening(1, 4, 1); // IS10 fix (lead) F3-49 (kind 1): built before the
        vm.expectRevert(); // expectation, which _openPrefix's external call took in IS9
        vm.prank(who);
        t3.challengePrefix(o1_, 1);
    }

    function test_T3_21_openPrefixRequiresFinalStateAtH() public {
        _settleT3(4, 0);
        address who = address(0xC1);
        _fundChallenger(who);
        // RULES 492-493: the challenger's proven state at h must be final
        ReceiptDispute.Opening memory o2_ = _prefixOpening(2, 4, 0); // IS10 fix (lead) F3-50 (kind 1): built before the
        // expectation (IS9: did not revert); and precedent A: NotFinal(bytes32) by selector
        vm.expectPartialRevert(DisputeBisection.NotFinal.selector);
        vm.prank(who);
        t3.challengePrefix(o2_, 2); // state 2 has a zero tail: not final
        // RULES 486: `isFinal` is false for a malformed state and never reverts
        Trace memory mt = _shortTrace(4, 2);
        ReceiptDispute.Opening memory o = ReceiptDispute.Opening({
            receipt: rcpt, trace: sleaf, rootChallenger: mt.root, first: _at(mt, 0), last: _at(mt, 2)
        });
        vm.expectPartialRevert(DisputeBisection.NotFinal.selector); // IS10 fix (lead) F3-51: precedent A
        vm.prank(who);
        t3.challengePrefix(o, 2); // a proven 31-byte state at h
    }

    function test_T3_21_paddedRespondentLosesAtOnce() public {
        _settleT3(4, 2); // the receipt's trace is final from index 2 on: a padded trace of 4 steps
        address who = address(0xC1);
        _fundChallenger(who);
        bytes32 c = _openPrefix(2, 4, 2, who);
        _defendPrefix(c, 2); // RULES 493-496: the respondent's own state at 2 is final, so it loses at once
        (uint8 stage, address winner, uint8 cause) = t3.game().outcomeOf(c);
        assertEq(uint256(stage), 3);
        assertEq(winner, address(t3)); // the adapter, the game's challenger
        assertEq(uint256(cause), 6); // RE-12 (RULES 246-247): CAUSE_PADDED
        DisputeBisection.Claim memory cl = t3.game().claimOf(c);
        assertEq(uint256(cl.steps), 2); // the game ends at h
        assertEq(cl.outputHash, bytes32(0)); // a prefix claim has no output term
        assertTrue(cl.prefix);
        uint256 b = t3.bondFor(rp);
        uint256 held = t3.heldOf(rid);
        t3.settle(c);
        assertEq(t3.statusOf(rid), 3); // INVALID: the receipt is voided as on any won claim
        assertTrue(hub.taintedOf(rid));
        assertEq(t3.heldOf(rid), 0);
        assertEq(t3.claimable(who), 2 * b); // both bonds go to the challenger
        // IS10 fix (lead) F3-52: the requester's credit check is removed (kind 3, gap G10). The author's own AMBIGUOUS note:
        // T3-6 computes I from "the escrow" of the request's terms and T3-12 calls the held charge "escrow"; the rules do not
        // say which one I's base is (IS9: 3010 != 2011, the code took unitPrice * maxUnits).
    }

    function test_T3_21_prefixDefendSkipsOutputCommitment() public {
        _settleT3(4, 0);
        address who = address(0xC1);
        _fundChallenger(who);
        bytes32 c = _openPrefix(2, 4, 1, who);
        // RULES 318-320: `defend` checks spec.outputCommitmentOf(requestId, last.state) against the receipt's
        // commitment, but "a prefix claim has no output term and skips this check (T3-21)"
        assertTrue(toySpec.outputCommitmentOf(rid, _at(rtrace, 2).state) != rcpt.outputCommitment);
        _defendPrefix(c, 2);
        (uint8 stage, address winner, uint8 cause) = t3.game().outcomeOf(c);
        assertEq(uint256(stage), 2); // the ordinary bisection continues over [0, h] (RE-2 197-199)
        assertEq(winner, address(0));
        assertEq(uint256(cause), 0); // CAUSE_NONE while live (RE-12 247)
        DisputeBisection.Claim memory cl = t3.game().claimOf(c);
        assertEq(uint256(cl.lo), 0);
        assertEq(uint256(cl.hi), 2);
        // the same state on an output claim is refused with `OutputNotCommitted` (RULES 318-319): the skip is T3-21's
        Trace memory ot = _chalTrace(4, 0);
        vm.prank(who);
        bytes32 co = t3.challenge(ReceiptDispute.Opening({receipt: rcpt, trace: sleaf, rootChallenger: ot.root, first: _at(ot, 0), last: _at(ot, 4)}));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.OutputNotCommitted.selector, co));
        t3.defend(co, _at(rtrace, 0), _at(rtrace, 2));
    }

    function test_T3_21_honestReceiptBeatsPrefixClaim() public {
        _settleT3(4, 0); // no state before steps is final: the receipt's trace is honest
        address who = address(0xC1);
        _fundChallenger(who);
        bytes32 c = _openPrefix(2, 4, 1, who);
        _defendPrefix(c, 2); // the receipt's state at 2 is not final, so no CAUSE_PADDED
        // IS10 fix (lead) F3-53 (kind 1): RE-2 (RULES 197) gives turn 0 to the respondent, so the seat reveals first and the
        // challenger then misses turn 1, the premise this test states (IS9: the seat missed turn 0 and the adapter won).
        t3.revealDefender(c, _at(rtrace, t3.game().midOf(c)));
        uint256 b = t3.bondFor(rp);
        vm.warp(t3.game().deadlineOf(c) + 1); // the challenger missed its turn's hard deadline
        t3.game().forfeit(c);
        t3.settle(c);
        (uint8 stage, address winner, uint8 cause) = t3.game().outcomeOf(c);
        assertEq(uint256(stage), 3);
        assertEq(winner, address(t3.seat()));
        assertEq(uint256(cause), 4); // RE-12 (RULES 245): CAUSE_CHALLENGER_TIMEOUT
        assertEq(t3.statusOf(rid), 1); // the book stays LIVE: an honest receipt beats any prefix claim (RULES 496-497)
        assertEq(t3.claimable(who), b); // the seat won: the challenger is credited B (RULES 340-341)
        uint256 share = b * t3.defendBps() / 10_000;
        assertEq(t3.claimable(roster[0]), share); // the attester's share of the losing bond
        assertEq(t3.burn(), b - share); // the rest is burned
    }

    function test_T3_21_silenceForfeitsAnswerTimeout() public {
        _settleT3(4, 0);
        address who = address(0xC1);
        _fundChallenger(who);
        bytes32 c = _openPrefix(2, 4, 1, who);
        uint256 b = t3.bondFor(rp);
        DisputeBisection g_ = t3.game(); // IS10 fix (lead) F3-54 (kind 1): read before the expectation (IS9: the getter took it)
        vm.expectRevert(); // before the hard deadline the challenger cannot forfeit
        g_.forfeit(c);
        vm.warp(t3.game().deadlineOf(c) + 1);
        t3.game().forfeit(c); // RULES 496-497: silence concedes through `forfeit`
        (, address winner, uint8 cause) = t3.game().outcomeOf(c);
        assertEq(winner, address(t3));
        assertEq(uint256(cause), 2); // RE-12 (RULES 244): CAUSE_ANSWER_TIMEOUT, never answered
        t3.settle(c);
        assertEq(t3.statusOf(rid), 3); // the receipt is voided as on any won claim
        assertEq(t3.claimable(who), 2 * b); // a win on time pays exactly as a STEP win (RULES 346-347)
    }

    function test_RE_2_answerAtHardDeadlineSecondIncluded() public {
        _settleT3(4, 0);
        address who = address(0xC1);
        _fundChallenger(who);
        bytes32 c = _openPrefix(2, 4, 1, who);
        bytes32 c2 = _openPrefix(1, 4, 1, who);
        // RE-2 (RULES 194-196): "by its hard deadline (RE-10: `answerWindow` after the opening plus the respondent's
        // remaining overtime, the deadline second itself included)"
        vm.warp(t3.game().deadlineOf(c));
        _defendPrefix(c, 2);
        (uint8 stage,,) = t3.game().outcomeOf(c);
        assertEq(uint256(stage), 2);
        vm.warp(t3.game().deadlineOf(c2) + 1); // the same move one second later is refused
        vm.expectRevert();
        _defendPrefix(c2, 1);
    }

    function test_T3_21_challengeWindowCutOff() public {
        _settleT3(4, 0);
        uint64 readyAt = uint64(block.timestamp + 1 hours); // settledAt + finalityWindow (RULES 308-309)
        address who = address(0xC1);
        _fundChallenger(who);
        vm.warp(readyAt - 1);
        bytes32 c = _openPrefix(2, 4, 1, who); // the last second inside the window
        assertEq(uint256(t3.challengeOf(c).h), 2);
        vm.warp(readyAt);
        ReceiptDispute.Opening memory o1_ = _prefixOpening(1, 4, 1); // IS10 fix (lead) F3-55 (kind 1): built before the
        // expectation, which _openPrefix's external call took in IS9
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WindowClosed.selector, rid, readyAt));
        vm.prank(who);
        t3.challengePrefix(o1_, 1); // at readyAt exactly, the window is closed
    }

}
