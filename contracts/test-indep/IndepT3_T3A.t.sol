// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";
import {IReceiptDisputes} from "../src/IReceiptDisputes.sol";
import {ReceiptDispute, DefenderSeat} from "../src/ReceiptDispute.sol"; // IS10 fix (lead) F3-15: DefenderSeat named for F3-19
import {ReportLib} from "../src/ReportLib.sol"; // IS10 fix (lead) F3-15: the Bundle type, for F3-17
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {ITraceSpec} from "../src/ITraceSpec.sol";
import {ToyTraceSpec} from "../test/ToyTraceSpec.sol";
import {TraceKit} from "../test/TraceKit.sol";
import {Base} from "../test/Base.sol";
import "./IndepCodes.sol";

/// @title Independent tests for tier 3, slice T3-A: T3-1 (construction), T3-2 (request), T3-3 (settlement, with the M1
/// and 3D refusals) and T3-10 (claim id).
/// @notice Written from RULES-T3.txt alone; `// RULES <n>` cites the rules file's own line numbers. Where the words
/// leave a detail open the test says `// AMBIGUOUS:` and states the reading it takes.

/// @dev A specification whose state cap is zero: T3-1's `ZeroStateSize` refusal (RULES 263-264), built on the fixture's
/// toy specification so the interface is one the fixture already satisfies.
contract ZeroSpec is ToyTraceSpec {
    function maxStateBytes() external pure override returns (uint256) { return 0; }
}

/// @dev A minimal second ERC-20, only to give a bond contract a token that is not the hub's (RULES 260-261); nothing
/// calls it, the constructor only needs an address of that type.
contract OtherToken {
    function balanceOf(address) external pure returns (uint256) { return 0; }
    function transfer(address, uint256) external pure returns (bool) { return true; }
    function transferFrom(address, address, uint256) external pure returns (bool) { return true; }
}

contract IndepT3_T3A is Base, TraceKit {
    // Local mirrors of the events the rules state, so a test can emit the expected log itself: a log matches by its
    // signature, whichever contract declared it.
    event Terms(uint16 bondBps, address watchers, uint8 k, uint256 w, uint64 drawDelay, uint64 drawSpan, uint64 commitWindow);
    event TraceCommitted(bytes32 indexed requestId, bytes32 traceRoot, uint32 steps, bytes32 finalStateHash);
    event ReceiptStatus(bytes32 indexed requestId, uint8 status);

    bytes32 internal constant EXEC = keccak256("indep-t3a/execution");

    function setUp() public {
        withT3 = true;
        _deployAll(true, false, 100);
    }

    /// @dev v22 M1: this fixture's specification reports 1000 steps per unit, as both QVM specifications do (RULES 478),
    /// set before the dispute contract reads it once at construction (RULES 262, 478-479).
    function _stepsPerUnit() internal pure override returns (uint256) { return 1000; }

    // ---- construction terms (T3-1) ------------------------------------------------------------------------------
    function _econAt(uint16 indemnity_, uint16 penalty_, uint256 minPenalty_, uint64 grace_)
        internal pure returns (ReceiptDispute.Economics memory)
    {
        return ReceiptDispute.Economics({indemnityBps: indemnity_, penaltyBps: penalty_, minPenalty: minPenalty_, settleGrace: grace_});
    }

    function _econ() internal pure returns (ReceiptDispute.Economics memory) { return _econAt(1000, 2000, 1, 1800); }

    /// @dev A fresh bond contract and hub wired to a dispute contract that does not exist yet: the bond names that
    /// contract the reserver before it is created (the fixture's own order). `slashSelf_` also names it a slasher;
    /// `reserver_` names another reserver instead.
    function _rig(bool slashSelf_, address reserver_) internal returns (AttesterBond b, InferenceHub h, address pred) {
        b = new AttesterBond(IToken(address(token)), 7 days, 0);
        uint64 n = vm.getNonce(address(this));
        b.addSlasher(address(reg));
        uint64 step = vm.getNonce(address(this)) - n;
        pred = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + (slashSelf_ ? 2 : 1) * step + 1);
        if (slashSelf_) b.addSlasher(pred);
        b.setReserver(reserver_ == address(0) ? pred : reserver_);
        h = new InferenceHub(IERC20Min(address(token)), reg, address(0), wfOwner, true, treasury, 0, b, IReceiptDisputes(pred), 5_000);
    }

    function _deployFull(InferenceHub h, bytes32 rc_, uint64 window_, uint16 defend_, ReceiptDispute.Economics memory econ_, bytes32 deferred_)
        internal returns (ReceiptDispute t)
    {
        t = new ReceiptDispute(h, ITraceSpec(address(toySpec)), rc_, _timing(), window_, 100, 2000, defend_, econ_, _watchParams(), deferred_);
    }

    /// @dev The same construction, expected to succeed and to land on the address the hub named.
    function _accept(bytes32 rc_, uint64 window_, uint16 defend_, ReceiptDispute.Economics memory econ_, bytes32 deferred_)
        internal returns (ReceiptDispute t)
    {
        (, InferenceHub h, address pred) = _rig(false, address(0));
        t = _deployFull(h, rc_, window_, defend_, econ_, deferred_);
        require(address(t) == pred, "wiring");
    }

    // ---- requests, traces and settlement payloads (T3-2, T3-3) --------------------------------------------------
    function _t3p() internal view returns (InferenceHub.RequestParams memory p) {
        p = _params();
        p.tier = 3;
        p.runtimeClass = t3.runtimeClass();
        p.finalityWindow = t3.minChallengeWindow();
    }

    function _askH(InferenceHub h, InferenceHub.RequestParams memory p) internal returns (bytes32 id) {
        token.mint(requester, uint256(p.unitPrice) * p.maxUnits);
        vm.startPrank(requester);
        token.approve(address(h), type(uint256).max);
        id = h.request(p);
        vm.stopPrank();
    }

    function _openT3() internal returns (bytes32 id, InferenceHub.RequestParams memory p) {
        p = _t3p();
        id = _askH(hub, p);
    }

    function _traceAt(uint128 seed, uint32 steps) internal pure returns (Trace memory t) { t = _trace(_states(seed, steps)); }

    /// @dev The trace leaf the settlement payload carries (RULES 283-284): traceRoot, steps, specId, finalStateHash.
    function _traceLeaf(Trace memory t, uint32 steps_) internal view returns (CifTypes.TraceLeaf memory l) {
        l = CifTypes.TraceLeaf({traceRoot: t.root, steps: steps_, specId: toySpec.specId(), finalStateHash: keccak256(t.st[steps_])});
    }

    /// AMBIGUOUS: the rules name the leaf's fields and say the hub proves the leaf's path into `receipt.evidenceRoot`
    /// (RULES 283-285) but state no leaf hash preimage. This takes the plain struct encoding, one leaf, empty path.
    function _leafHash(CifTypes.TraceLeaf memory l) internal pure returns (bytes32) { return keccak256(abi.encode(keccak256("cif17/leaf/trace"), l.traceRoot, l.steps, l.specId, l.finalStateHash)); } // IS7b fix (lead): G5, the leaf hash the RULES preamble (v22) states, with its literal domain tag

    /// @dev The tier-3 report payload: a TraceReport, the receipt report's fields then the trace leaf and its path.
    function _traceReport(CifTypes.Receipt memory r, bytes memory output, CifTypes.TraceLeaf memory l, bytes32[] memory path)
        internal view returns (bytes memory)
    {
        return abi.encode(
            ReceiptDispute.TraceReport({kind: CifTypes.KIND_RECEIPT, receipt: r, output: output, proofs: _proofs(), payees: bytes(""), trace: l, tracePath: path})
        );
    }

    function _settle(bytes32 evidenceRoot, bytes32 id, InferenceHub.RequestParams memory p, uint32 units, uint32 bitmap, CifTypes.TraceLeaf memory l, bytes32[] memory path, bytes memory output) internal {
        CifTypes.Receipt memory r = _receipt(id, p, output, units, bitmap);
        r.evidenceRoot = evidenceRoot;
        hub.settle(_settleBundle(r, output, l, path));
    }

    /// @dev IS10 fix (lead) F3-17 (kind 1): `_settle`'s payload, apart from the call, so a test can build it before
    /// `vm.expectRevert`: `_receipt` (reg.head) and `_traceLeaf` (toySpec.specId) are external calls, which take a
    /// pending expectation (IS9: "next call did not revert as expected"). Same bytes and the same single settle call.
    function _settleBundle(CifTypes.Receipt memory r, bytes memory output, CifTypes.TraceLeaf memory l, bytes32[] memory path)
        internal
        view
        returns (ReportLib.Bundle memory)
    {
        return _bundle(_wrap(_traceReport(r, output, l, path), EXEC), _firstF1());
    }

    /// AMBIGUOUS: the bond contract's funding entry point is not declared in the packet. This takes the name the
    /// fixture's sibling registry uses (`deposit(uint256)`, API-WR) and calls it low-level, so the file stays
    /// compilable even if the name differs; a wrong guess fails loudly with this message.
    function _stake(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.startPrank(who);
        token.approve(address(bond), amount);
        (bool ok,) = address(bond).call(abi.encodeWithSignature("deposit(uint256)", amount));
        vm.stopPrank();
        require(ok, "bond funding entry point unknown");
    }

    // ---- T3-1: construction -------------------------------------------------------------------------------------
    /// @dev One otherwise-valid construction with one term refused by selector only: the rule names no reason string.
    function _refuseSel(bytes4 sel_, bytes32 rc_, uint64 window_) internal {
        (, InferenceHub h,) = _rig(false, address(0));
        vm.expectPartialRevert(sel_); // IS10 fix (lead) F3-16: precedent A
        _deployFull(h, rc_, window_, 5000, _econ(), 0);
    }

    /// @dev One otherwise-valid construction refused with the exact `BadParams(<why>)` data the rule quotes.
    function _refuseWhy(string memory why_, ReceiptDispute.Economics memory e_, uint16 defend_, bytes32 deferred_) internal {
        (, InferenceHub h,) = _rig(false, address(0));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, why_));
        _deployFull(h, runtime.runtimeClass, 3600, defend_, e_, deferred_);
    }

    function test_T3_1_notWired_unlessHubNamesThisContract() public {
        // RULES 256-257: ReceiptDispute refuses NotWired unless hub.disputes() is itself. Every other term is made valid
        // (a predicted reserver, the hub's token, valid parameters), so only the wiring can be at fault.
        AttesterBond b = new AttesterBond(IToken(address(token)), 7 days, 0);
        uint64 n = vm.getNonce(address(this));
        b.addSlasher(address(reg));
        uint64 step = vm.getNonce(address(this)) - n;
        address pred = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + step + 1);
        b.setReserver(pred);
        InferenceHub h = new InferenceHub(IERC20Min(address(token)), reg, address(0), wfOwner, true, treasury, 0, b, IReceiptDisputes(address(0xDEAD)), 5_000);
        // AMBIGUOUS: NotWired carries an address; whether it is the hub's `disputes()` value or this contract's address is
        // not stated, so only the selector is asserted.
        vm.expectPartialRevert(ReceiptDispute.NotWired.selector); // IS10 fix (lead) F3-18: precedent A
        _deployFull(h, runtime.runtimeClass, 3600, 5000, _econ(), 0);
    }

    function test_T3_1_badParams_economicsBounds() public {
        // RULES 258-260: defendBps >= 10_000 ("defend share"); indemnityBps > 10_000 or penaltyBps > 10_000 ("indemnity
        // or penalty"); minPenalty of zero ("minimum penalty"); settleGrace == 0 ("settle grace").
        ReceiptDispute.Economics memory e = _econ();
        e.settleGrace = 0;
        _refuseWhy("settle grace", e, 5000, 0);
        e = _econ();
        e.minPenalty = 0;
        _refuseWhy("minimum penalty", e, 5000, 0);
        _refuseWhy("defend share", _econ(), 10_000, 0);
        e = _econ();
        e.indemnityBps = 10_001;
        _refuseWhy("indemnity or penalty", e, 5000, 0);
        e = _econ();
        e.penaltyBps = 10_001;
        _refuseWhy("indemnity or penalty", e, 5000, 0);
        e = _econ();
        // AMBIGUOUS: "above MAX_AMOUNT" is read as strictly above; the equality boundary is not asserted.
        e.minPenalty = uint256(CifTypes.MAX_AMOUNT) + 1;
        _refuseWhy("minimum penalty", e, 5000, 0);
        // The exact accept boundaries the rule states: a defend share below 10_000, both bps at 10_000, a penalty of 1
        // and a grace of 1 second are accepted.
        ReceiptDispute t = _accept(runtime.runtimeClass, 3600, 9_999, _econAt(10_000, 10_000, 1, 1), 0);
        assertEq(t.defendBps(), 9_999, "defend share below 10_000 accepted");
        assertEq(t.indemnityBps(), 10_000, "indemnity at 10_000 accepted");
        assertEq(t.penaltyBps(), 10_000, "penalty at 10_000 accepted");
        assertEq(t.settleGrace(), 1, "one second of settle grace accepted");
    }

    function test_T3_1_badParams_windowClassAndDeferredSpec() public {
        // RULES 256-258: a zero runtime class, a challenge window of zero and a window longer than the hub's
        // MAX_FINALITY are each BadParams (no reason string is stated for any of them).
        _refuseSel(ReceiptDispute.BadParams.selector, bytes32(0), 3600);
        _refuseSel(ReceiptDispute.BadParams.selector, runtime.runtimeClass, 0);
        _refuseSel(ReceiptDispute.BadParams.selector, runtime.runtimeClass, hub.MAX_FINALITY() + 1);
        // RULES 269-271: a nonzero last argument equal to the eager specId is BadParams("deferred spec").
        _refuseWhy("deferred spec", _econ(), 5000, toySpec.specId());
        // RULES 258, 270-271: the boundary itself is accepted (MAX_FINALITY is not "longer than"), and so is a deferred id
        // that differs from the eager one.
        ReceiptDispute t = _accept(runtime.runtimeClass, hub.MAX_FINALITY(), 5000, _econ(), keccak256("cif17/spec/def"));
        assertEq(t.minChallengeWindow(), hub.MAX_FINALITY(), "window at MAX_FINALITY accepted");
        assertEq(t.deferredSpecId(), keccak256("cif17/spec/def"), "deferred id stored");
    }

    function test_T3_1_badParams_bondWiring() public {
        // RULES 257-262: a minBond of zero is BadParams("bond"); so are a hub with no bond contract ("no bond"), a bond
        // whose token is not the hub's ("stake token"), a bond that names this contract a slasher ("slasher") and a bond
        // whose reserver() is not this contract ("not the reserver"). Each case is otherwise valid.
        (, InferenceHub hm,) = _rig(false, address(0));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "bond"));
        new ReceiptDispute(hm, ITraceSpec(address(toySpec)), runtime.runtimeClass, _timing(), 3600, 0, 2000, 5000, _econ(), _watchParams(), 0);
        // the hub names this contract but holds no bond contract at all.
        address pred = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
        InferenceHub h0 = new InferenceHub(IERC20Min(address(token)), reg, address(0), wfOwner, true, treasury, 0, AttesterBond(address(0)), IReceiptDisputes(pred), 5_000);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "no bond"));
        _deployFull(h0, runtime.runtimeClass, 3600, 5000, _econ(), 0);
        // the bond holds a token that is not the hub's.
        OtherToken t2 = new OtherToken();
        AttesterBond b2 = new AttesterBond(IToken(address(t2)), 7 days, 0);
        uint64 n = vm.getNonce(address(this));
        b2.addSlasher(address(reg));
        uint64 step = vm.getNonce(address(this)) - n;
        address pred2 = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + step + 1);
        b2.setReserver(pred2);
        InferenceHub h2 = new InferenceHub(IERC20Min(address(token)), reg, address(0), wfOwner, true, treasury, 0, b2, IReceiptDisputes(pred2), 5_000);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "stake token"));
        _deployFull(h2, runtime.runtimeClass, 3600, 5000, _econ(), 0);
        // the bond names this contract a slasher, and separately names another reserver.
        (, InferenceHub h3,) = _rig(true, address(0));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "slasher"));
        _deployFull(h3, runtime.runtimeClass, 3600, 5000, _econ(), 0);
        (, InferenceHub h4,) = _rig(false, address(0xBEEF));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "not the reserver"));
        _deployFull(h4, runtime.runtimeClass, 3600, 5000, _econ(), 0);
    }

    function test_T3_1_construct_buildsGameSeatTermsAndStateCap() public {
        // RULES 262-267: reads spec.specId() and spec.stepsPerUnit() once, builds the game with the hub's token,
        // spec.maxStateBytes() as the state cap and itself as the opener, deploys one DefenderSeat, and emits its terms
        // once as Terms(bondBps, watchers, k, w, drawDelay, drawSpan, commitWindow).
        ZeroSpec zs = new ZeroSpec();
        (AttesterBond b, InferenceHub h, address pred) = _rig(false, address(0));
        vm.expectEmit(false, false, false, true, pred);
        emit Terms(2000, address(0), 0, 0, 0, 0, 0);
        ReceiptDispute t = _deployFull(h, runtime.runtimeClass, 3600, 5000, _econ(), 0);
        assertEq(address(t), pred, "the hub names this contract");
        assertEq(t.specId(), toySpec.specId(), "spec id read from the specification");
        assertEq(address(t.token()), address(token), "the hub's token");
        assertEq(address(t.stake()), address(b), "the hub's bond contract");
        assertEq(address(t.game().token()), address(token), "the game's token is the hub's");
        assertEq(t.game().maxStateBytes(), 32, "the game's state cap is spec.maxStateBytes()");
        assertEq(t.game().opener(), address(t), "the contract is the game's opener");
        assertTrue(address(t.seat()) != address(0), "one DefenderSeat deployed");
        // RULES 266: bondFor(p) gives the bond: max(minBond 100, escrow 10_000 * bondBps 2000 / 10_000).
        assertEq(t.bondFor(_params()), 2000, "bond for the request's escrow");
        // RULES 267: the game refuses NotOpener to anyone else who opens a claim.
        DisputeBisection g_ = t.game(); // IS10 fix (lead) F3-19 (kind 1): read before the expectation, which the getter
        DefenderSeat s_ = t.seat(); // call would otherwise take (IS9: "next call did not revert as expected")
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotOpener.selector, address(this)));
        g_.open(keccak256("claim"), address(0xBEEF), bytes32(0), bytes32(0), 1, 1, _sp(hex"00", new bytes32[](0)), _sp(hex"00", new bytes32[](0)));
        // RULES 267: the seat refuses any caller but the adapter; the seat's error names are not declared in the packet,
        // so only a revert is asserted.
        vm.expectRevert();
        s_.pay(1);
        // RULES 263-264: the game's state cap is spec.maxStateBytes(), and zero reverts ZeroStateSize.
        (, InferenceHub hz,) = _rig(false, address(0));
        vm.expectRevert(DisputeBisection.ZeroStateSize.selector);
        new ReceiptDispute(hz, ITraceSpec(address(zs)), runtime.runtimeClass, _timing(), 3600, 100, 2000, 5000, _econ(), _watchParams(), 0);
    }

    // ---- T3-2: request (hub) ------------------------------------------------------------------------------------
    function test_T3_2_request_tier3NeedsDisputeContract() public {
        // RULES 278-279: tier == 3 is accepted only if the hub names a dispute contract (else BadRequest("tier")); a hub
        // built with disputes == address(0) behaves as v16, so a tier-1 request is unaffected.
        InferenceHub h = new InferenceHub(IERC20Min(address(token)), reg, address(0), wfOwner, true, treasury, 0, AttesterBond(address(0)), IReceiptDisputes(address(0)), 5_000);
        InferenceHub.RequestParams memory p = _t3p();
        token.mint(requester, 1e24);
        vm.prank(requester);
        token.approve(address(h), type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_TIER));
        vm.prank(requester);
        h.request(p);
        bytes32 id = _askH(h, _params());
        assertTrue(h.requestOf(id).status == InferenceHub.Status.Open, "v16 request accepted");
    }

    function test_T3_2_request_tier3TermsMustMatch() public {
        // RULES 278-280: the request's runtimeClass must equal disputes.runtimeClass(), its finalityWindow at least
        // disputes.minChallengeWindow(), and k must be 1.
        token.mint(requester, 1e24);
        vm.prank(requester);
        token.approve(address(hub), type(uint256).max);
        InferenceHub.RequestParams memory p = _t3p();
        p.runtimeClass = keccak256("another runtime class");
        vm.expectPartialRevert(InferenceHub.BadRequest.selector); // AMBIGUOUS: no reason string is stated; IS10 fix (lead) F3-20: precedent A
        vm.prank(requester);
        hub.request(p);
        p = _t3p();
        p.finalityWindow -= 1; // one second short of the boundary
        vm.expectPartialRevert(InferenceHub.BadRequest.selector); // IS10 fix (lead) F3-21: precedent A
        vm.prank(requester);
        hub.request(p);
        p = _t3p();
        p.k = 2;
        vm.expectPartialRevert(InferenceHub.BadRequest.selector); // IS10 fix (lead) F3-22: precedent A
        vm.prank(requester);
        hub.request(p);
        // the exact boundary the rule states: finalityWindow == minChallengeWindow, runtimeClass equal, k == 1.
        bytes32 id = _askH(hub, _t3p());
        assertEq(hub.requestOf(id).p.finalityWindow, t3.minChallengeWindow(), "window at the boundary accepted");
    }

    // ---- T3-3: settlement (hub) ---------------------------------------------------------------------------------
    function test_T3_3_settle_tier3ReceiptNeedsOneAttesterBit() public {
        // RULES 281-282: a tier-3 receipt has exactly one attester bit (BadReceipt).
        (bytes32 id, InferenceHub.RequestParams memory p) = _openT3();
        Trace memory t = _traceAt(7, 5);
        // AMBIGUOUS: no reason string is stated for this BadReceipt, so only the selector is asserted.
        CifTypes.TraceLeaf memory l_ = _traceLeaf(t, 5);
        CifTypes.Receipt memory r_ = _receipt(id, p, t.st[5], 1, 3);
        r_.evidenceRoot = _leafHash(l_); // IS7b fix (lead): G6, the leaf is in evidence, so only the attester-bit rule is broken
        ReportLib.Bundle memory b_ = _settleBundle(r_, t.st[5], l_, new bytes32[](0)); // IS10 fix (lead) F3-23 (kind 1): built
        // before the expectation, which `_receipt` and `_traceLeaf` (external view calls) took in IS9
        vm.expectPartialRevert(InferenceHub.BadReceipt.selector); // and precedent A: BadReceipt(string), no reason stated
        hub.settle(b_);
    }

    function test_T3_3_settle_emptyTraceComesFirst() public {
        // RULES 285-286 and 479-480: checkTrace refuses EmptyTrace (zero steps) before UnitsOverTrace; one unit over a
        // zero-step trace is also over-units, so this asserts the order the rules state.
        (bytes32 id, InferenceHub.RequestParams memory p) = _openT3();
        Trace memory t = _traceAt(7, 0);
        CifTypes.TraceLeaf memory l_ = _traceLeaf(t, 0);
        CifTypes.Receipt memory r_ = _receipt(id, p, t.st[0], 1, 1);
        r_.evidenceRoot = _leafHash(l_); // IS7b fix (lead): G6, the leaf is in evidence, so only the two ordered trace rules are broken
        ReportLib.Bundle memory b_ = _settleBundle(r_, t.st[0], l_, new bytes32[](0)); // IS10 fix (lead) F3-24 (kind 1): built
        // before the expectation, which `_receipt` and `_traceLeaf` (external view calls) took in IS9
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.EmptyTrace.selector, id));
        hub.settle(b_);
    }

    function test_T3_3_settle_unitsOverTraceRefused() public {
        // RULES 478-480 (M1): this fixture's specification reports 1000 steps per unit, so a 5-step trace buys
        // ceil(5 / 1000) = 1 unit and a receipt charging 2 units is refused UnitsOverTrace.
        // AMBIGUOUS: the rule lists the trace's refusals in one order and only pins EmptyTrace before UnitsOverTrace; this
        // test reads the listed order as the check order, so UnitsOverTrace precedes TraceNotInEvidence.
        (bytes32 id, InferenceHub.RequestParams memory p) = _openT3();
        Trace memory t = _traceAt(7, 5);
        assertEq(toySpec.stepsPerUnit(), 1000, "the specification reports 1000");
        CifTypes.TraceLeaf memory l_ = _traceLeaf(t, 5);
        CifTypes.Receipt memory r_ = _receipt(id, p, t.st[5], 2, 1);
        r_.evidenceRoot = _leafHash(l_); // IS7b fix (lead): G6, the leaf is in evidence, so only UnitsOverTrace is broken
        ReportLib.Bundle memory b_ = _settleBundle(r_, t.st[5], l_, new bytes32[](0)); // IS10 fix (lead) F3-25 (kind 1): built
        // before the expectation, which `_receipt` and `_traceLeaf` (external view calls) took in IS9
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnitsOverTrace.selector, id));
        hub.settle(b_);
    }

    function test_T3_3_checkTrace_onlyHubMayCall() public {
        // RULES 285: checkTrace is called by the hub before any money moves, and "only the hub may call" it (NotHub).
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotHub.selector, address(this)));
        t3.checkTrace(abi.encode(uint8(0)), false);
    }

    function test_T3_3_settle_writesLiveBookAndTrace() public {
        // RULES 288-296: a valid trace records the leaf hash as settledTraceOf and emits TraceCommitted; then the hub
        // writes the book: status LIVE, tStar = block.timestamp + finalityWindow + _horizon(steps) (T3-13: the game's
        // maxDuration plus settleGrace), the held charge and ReceiptStatus(id, LIVE). No watchers, so no watch opens.
        (bytes32 id, InferenceHub.RequestParams memory p) = _openT3();
        Trace memory t = _traceAt(7, 5);
        CifTypes.TraceLeaf memory l = _traceLeaf(t, 5);
        bytes32 evidenceRoot = _leafHash(l); // a one-leaf evidence tree: empty path, root = leaf hash
        _stake(roster[0], 1e24); // the receipt's one attester bit is bit 0 (RULES 281)
        uint64 want = uint64(block.timestamp) + p.finalityWindow + t3.game().maxDuration(5) + t3.settleGrace();
        vm.expectEmit(true, false, false, true);
        emit TraceCommitted(id, l.traceRoot, 5, l.finalStateHash);
        vm.expectEmit(true, false, false, true);
        emit ReceiptStatus(id, 1);
        _settle(evidenceRoot, id, p, 1, 1, l, new bytes32[](0), t.st[5]);
        assertEq(t3.statusOf(id), 1, "the book is LIVE");
        assertEq(t3.tStarOf(id), want, "tStar frozen at settlement");
        assertEq(t3.settledTraceOf(id), evidenceRoot, "the leaf hash is recorded");
        assertGt(t3.heldOf(id), 0, "the charge is held");
        assertFalse(t3.unsafeOf(id), "safe at settlement");
    }

    function test_T3_3_settle_neverSettlesWithoutFreeStake() public {
        // RULES 293-294 and 301-303: the reservation of L reverts on a shortfall, and a receipt whose attester has less
        // than L of free stake "is never settled".
        (bytes32 id, InferenceHub.RequestParams memory p) = _openT3();
        Trace memory t = _traceAt(7, 5);
        CifTypes.TraceLeaf memory l = _traceLeaf(t, 5);
        // AMBIGUOUS: the refusal is the bond contract's (BelowReserved) and its declaration is not in the packet, so the
        // test asserts a revert and that no book was written.
        CifTypes.Receipt memory r_ = _receipt(id, p, t.st[5], 1, 1);
        r_.evidenceRoot = _leafHash(l);
        ReportLib.Bundle memory b_ = _settleBundle(r_, t.st[5], l, new bytes32[](0)); // IS10 fix (lead) F3-27 (kind 1): built
        // before the expectation, which `_receipt` and `_traceLeaf` (external view calls) took in IS9
        vm.expectRevert();
        hub.settle(b_);
        assertEq(t3.statusOf(id), 0, "no book");
        assertTrue(hub.requestOf(id).status == InferenceHub.Status.Open, "the request stays open");
    }

    // ---- T3-10: claim id ----------------------------------------------------------------------------------------
    function test_T3_10_claimIdOf_bindsConstantHubRequestRootAndCaller() public {
        // RULES 362-363: claimIdOf(requestId, rootChallenger, challenger) = keccak256(abi.encode(D_T3_CLAIM, hub,
        // requestId, rootChallenger, challenger)), with the caller of challenge as challenger.
        bytes32 id = keccak256("request");
        bytes32 rootA = keccak256("root A");
        address c1 = address(0xC1);
        address c2 = address(0xC2);
        // AMBIGUOUS: the packet gives D_T3_PREFIX's literal but not D_T3_CLAIM's, so the test uses the symbol and checks
        // the formula's arity and order plus that each argument changes the id.
        assertEq(t3.claimIdOf(id, rootA, c1), keccak256(abi.encode(CifTypes.D_T3_CLAIM, address(hub), id, rootA, c1)), "formula");
        assertTrue(t3.claimIdOf(id, rootA, c1) != t3.claimIdOf(id, rootA, c2), "caller bound");
        assertTrue(t3.claimIdOf(id, rootA, c1) != t3.claimIdOf(id, keccak256("root B"), c1), "root bound");
        assertTrue(t3.claimIdOf(id, rootA, c1) != t3.claimIdOf(keccak256("request 2"), rootA, c1), "request bound");
    }
}
