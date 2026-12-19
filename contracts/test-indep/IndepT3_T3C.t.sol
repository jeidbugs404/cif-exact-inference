// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {Base, TestToken, RecordingConsumer} from "../test/Base.sol";
import {TraceKit} from "../test/TraceKit.sol";

/// @dev A plain ERC-20 that can refuse one recipient: T3-9's "a recipient the token refuses blocks only its own payout".
contract RefusingToken is TestToken {
    address public blocked;

    function setBlocked(address who) external {
        blocked = who;
    }

    function transfer(address to, uint256 a) external override returns (bool) {
        if (to == blocked) return false;
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }
}

/// @notice Independent tests for T3-C: T3-8 (hub finalize), T3-9 (payouts and tokens), T3-11 (statuses and finality)
/// and T3-12 (the held charge). Every expectation is taken from RULES-T3.txt, quoted by line in each test.
contract IndepT3_T3C is Base, TraceKit {
    event InferenceFinal(bytes32 indexed requestId);
    event ReceiptDisproven(bytes32 indexed requestId);
    event ReceiptStatus(bytes32 indexed requestId, uint8 status);
    event EscrowPaid(bytes32 indexed requestId, uint256 refunded, uint256 fee, uint256 payout);

    RefusingToken internal rtok;
    address internal attester;

    /// @dev The settled trace of a tier-3 receipt: what a test needs to read the book back.
    struct Book {
        bytes32 id;
        bytes32 traceRoot;
        CifTypes.TraceLeaf leaf;
        CifTypes.Receipt receipt;
        uint256 escrow;
        uint64 window;
        uint32 steps;
    }

    function _newToken() internal override returns (TestToken) {
        rtok = new RefusingToken();
        return TestToken(address(rtok));
    }

    function setUp() public {
        withT3 = true;
        _deployAll(true, false, 100); // direct entrypoint, no forwarder, feeBps 100
        attester = roster[0]; // the receipt's one attester bit (bit 0)
    }

    // ---- fixture ---------------------------------------------------------------------------------------------------
    /// @dev RULES 278-280: tier 3 is accepted only with the dispute contract's runtime class and a finality window of at
    /// least its `minChallengeWindow`; k must be 1. The boundary second is used.
    function _p3() internal view returns (InferenceHub.RequestParams memory p) {
        p = _params();
        p.tier = CifTypes.TIER_T3;
        p.k = 1;
        p.runtimeClass = runtime.runtimeClass;
        p.finalityWindow = t3.minChallengeWindow();
        p.maxUnits = 1000;
        p.unitPrice = 10;
        p.deadline = uint64(block.timestamp + 1 days);
    }

    /// @dev RULES 293-294: settlement reserves L on the attester's free stake, so the attester is funded first. The bond
    /// contract's funding entry point is not declared in the packet: AMBIGUOUS, a low-level `deposit(uint256)` is used
    /// and a wrong guess fails loudly here instead of at compile time.
    function _stake(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.prank(who);
        token.approve(address(bond), amount);
        vm.prank(who);
        (bool ok,) = address(bond).call(abi.encodeWithSignature("deposit(uint256)", amount));
        require(ok, "bond funding entry point unknown");
    }

    /// @dev A tier-3 request settled with an honest toy trace. Payload framing: RULES 282-292 (a TraceReport: the receipt
    /// report's fields, then a TraceLeaf and its path into receipt.evidenceRoot; Mode F appends the attester's 65 bytes).
    function _settleT3(uint32 units, uint128 unitPrice) internal returns (Book memory b) {
        InferenceHub.RequestParams memory p = _p3();
        p.unitPrice = unitPrice;
        b.window = p.finalityWindow;
        b.id = _ask(requester, p);
        b.steps = 4;
        uint128 seed = uint128(uint256(keccak256(abi.encode(b.id, p.queryCommitment, p.paramsDigest, p.modelRoot))));
        bytes[] memory st = _states(seed, b.steps);
        TraceKit.Trace memory tr = _trace(st);
        b.traceRoot = tr.root;
        b.leaf = CifTypes.TraceLeaf({
            traceRoot: tr.root, steps: b.steps, specId: toySpec.specId(), finalStateHash: keccak256(st[b.steps])
        });
        // AMBIGUOUS: the rules name the leaf's fields and its path into evidenceRoot but give no leaf preimage; the leaf
        // is hashed as abi.encode(TraceLeaf), one leaf, empty path (as the sibling T3-A slice reads it).
        bytes32 leafHash = keccak256(abi.encode(keccak256("cif17/leaf/trace"), b.leaf.traceRoot, b.leaf.steps, b.leaf.specId, b.leaf.finalStateHash)); // IS7b fix (lead): G5, the leaf hash the RULES preamble (v22) states, with its literal domain tag
        b.receipt = _receipt(b.id, p, st[b.steps], units, 1);
        b.receipt.evidenceRoot = leafHash;
        b.escrow = uint256(units) * uint256(unitPrice);
        _stake(attester, 10_000);
        bytes memory payload = abi.encode(
            ReceiptDispute.TraceReport({
                kind: CifTypes.KIND_RECEIPT,
                receipt: b.receipt,
                output: st[b.steps],
                proofs: _proofs(),
                payees: bytes(""),
                trace: b.leaf,
                tracePath: new bytes32[](0)
            })
        );
        // RULES 289-291: in Mode F the payload's last 65 bytes are the named attester's signature (recovery byte 0 or 1).
        // AMBIGUOUS: "the receipt digest" is not defined in the packet; read as keccak256(abi.encode(receipt)).
        payload = abi.encodePacked(payload, _sig(keys[0], keccak256(abi.encode(keccak256("cif15/receipt-v2"), b.receipt)))); // IS7b fix (lead): G5, the receipt digest the RULES preamble (v22) states
        hub.settle(_bundle(_wrap(payload, keccak256("exec-t3c")), _firstF1()));
    }

    function _settleT3() internal returns (Book memory) {
        return _settleT3(100, 10); // escrow 1000
    }

    /// @dev A tier-1 request settled through the same framing, for the hub-side rules T3-8 states for every tier.
    function _settleT1(uint64 window) internal returns (bytes32 id, uint64 settledAt) {
        InferenceHub.RequestParams memory p = _params();
        p.finalityWindow = window;
        id = _ask(requester, p);
        bytes memory out = abi.encode(uint256(7));
        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);
        settledAt = uint64(block.timestamp);
        hub.settle(_bundle(_wrap(_report(r, out, _proofs()), keccak256("exec-t1")), _firstF1()));
    }

    function _settleT1() internal returns (bytes32 id, uint64 settledAt) {
        return _settleT1(0);
    }

    /// @dev The hub's split of the charge, read from the hub's own fee (the rule pins only fee + payout == escrow).
    function _fee(uint256 escrow) internal view returns (uint256) {
        return escrow * uint256(hub.feeBps()) / 10_000;
    }

    // ---- T3-8: the hub's finalize, isFinal and taint ---------------------------------------------------------------
    /// @dev RULES 349-350: "`finalize` refuses `NotSettled(id)` on a request that is not settled".
    function test_T3_8_finalize_refusesUnsettled_NotSettled() public {
        bytes32 open = _ask(requester, _params());
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, open));
        hub.finalize(open);
        bytes32 unknown = keccak256("no such request");
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, unknown));
        hub.finalize(unknown);
    }

    /// @dev RULES 350-352: `FinalityPending(readyAt)` before the window has passed, `AlreadyFinal` after it, and the
    /// consumer is told once. The window's first second is `settledAt + finalityWindow`, and it is included.
    function test_T3_8_finalize_finalityPendingAtBoundary_thenAlreadyFinal() public {
        RecordingConsumer cons = new RecordingConsumer();
        cons.setHub(address(hub));
        InferenceHub.RequestParams memory p = _params();
        p.finalityWindow = 300;
        token.mint(address(cons), uint256(p.unitPrice) * p.maxUnits);
        cons.approveToken(token, address(hub), type(uint256).max);
        bytes32 id = cons.ask(hub, p);
        bytes memory out = abi.encode(uint256(7));
        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);
        uint64 settledAt = uint64(block.timestamp);
        hub.settle(_bundle(_wrap(_report(r, out, _proofs()), keccak256("exec-t3c-1")), _firstF1()));

        vm.warp(settledAt + 300 - 1);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.FinalityPending.selector, settledAt + 300));
        hub.finalize(id);
        assertFalse(hub.isFinal(id), "not final before the window passed");

        vm.warp(settledAt + 300); // the deadline second itself
        vm.expectEmit(true, false, false, false);
        emit InferenceFinal(id);
        hub.finalize(id);
        assertTrue(hub.isFinal(id), "final once the window passed");
        assertEq(cons.finals(), 1, "the consumer's final callback ran once");

        vm.expectRevert(InferenceHub.AlreadyFinal.selector);
        hub.finalize(id);
    }

    /// @dev RULES 352-354: `taint` is the dispute contract's alone and only on a settled request; it sets `tainted`,
    /// emits `ReceiptDisproven`, is idempotent, and a tainted request is never final and never finalized.
    function test_T3_8_taint_onlyDisputes_onlySettled_idempotent() public {
        bytes32 open = _ask(requester, _params());
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotDisputes.selector, address(this)));
        hub.taint(open);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, open));
        vm.prank(address(t3));
        hub.taint(open);

        (bytes32 id,) = _settleT1();
        assertFalse(hub.taintedOf(id));
        vm.expectEmit(true, false, false, false);
        emit ReceiptDisproven(id);
        vm.prank(address(t3));
        hub.taint(id);
        assertTrue(hub.taintedOf(id), "taintedOf is the one-slot view of the flag");
        assertFalse(hub.isFinal(id), "isFinal is false for a tainted request");

        vm.prank(address(t3));
        hub.taint(id); // idempotent
        assertTrue(hub.taintedOf(id));

        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, id));
        hub.finalize(id);
    }

    // ---- T3-11: statuses, the views and finality --------------------------------------------------------------------
    /// @dev RULES 364-369: the five status codes, the four views, and onFinal being hub-only and `NotFinalizable`
    /// for anything that is not finalizable.
    function test_T3_11_statusCodes_andUnknownReceiptViews() public {
        assertEq(t3.STATUS_NONE(), 0);
        assertEq(t3.STATUS_LIVE(), 1);
        assertEq(t3.STATUS_VALID(), 2);
        assertEq(t3.STATUS_INVALID(), 3);
        assertEq(t3.STATUS_INDETERMINATE(), 4);

        bytes32 id = keccak256("unknown receipt");
        assertEq(t3.statusOf(id), 0, "status 0 none");
        assertFalse(t3.unsafeOf(id));
        assertEq(t3.tStarOf(id), 0);
        assertEq(t3.heldOf(id), 0);
        assertFalse(t3.canFinalize(id), "only VALID is finalizable from status none");

        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotHub.selector, address(this)));
        t3.onFinal(id);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotFinalizable.selector, id));
        vm.prank(address(hub));
        t3.onFinal(id);
    }

    /// @dev RULES 364-367 and 378: a settled tier-3 receipt is LIVE with its charge held and its horizon frozen; the
    /// finality cut-off is `settledAt + finalityWindow`, and the cut-off second itself is inside.
    function test_T3_11_canFinalize_finalityWindowBoundary() public {
        Book memory b = _settleT3();
        uint64 settledAt = uint64(block.timestamp);
        uint64 readyAt = settledAt + b.window;
        assertEq(t3.statusOf(b.id), t3.STATUS_LIVE(), "a settled tier-3 receipt is LIVE");
        assertFalse(t3.unsafeOf(b.id));
        assertEq(t3.heldOf(b.id), b.escrow, "heldOf exposes the held charge");
        assertEq(
            t3.tStarOf(b.id), readyAt + t3.game().maxDuration(b.steps) + t3.settleGrace(), "T* frozen at settlement"
        );

        vm.warp(readyAt - 1);
        assertFalse(t3.canFinalize(b.id), "one second before the finality window closes");
        vm.warp(readyAt);
        assertTrue(t3.canFinalize(b.id), "the cut-off second itself is inside");
    }

    /// @dev RULES 371-376 + 364-369: the held charge is never paid before VALID; at VALID it pays the treasury's `fee`
    /// and the attester's `payout` once, and onFinal leaves a VALID receipt alone.
    function test_T3_11_onFinal_finalisesAtValid_paysFeeAndPayoutOnce() public {
        Book memory b = _settleT3();
        uint64 readyAt = uint64(block.timestamp) + b.window;
        uint256 fee = _fee(b.escrow);
        uint256 payout = b.escrow - fee;
        assertEq(t3.claimable(treasury), 0, "nothing is paid before VALID");
        assertEq(t3.claimable(attester), 0, "nothing is paid before VALID");
        assertEq(token.balanceOf(address(t3)), b.escrow, "the charge is held here until it is paid");

        vm.warp(readyAt);
        vm.expectEmit(true, false, false, false);
        emit ReceiptStatus(b.id, 2);
        vm.expectEmit(true, false, false, false);
        emit EscrowPaid(b.id, 0, fee, payout);
        hub.finalize(b.id); // RULES 351-352: the hub calls onFinal

        assertEq(t3.statusOf(b.id), t3.STATUS_VALID(), "VALID");
        assertEq(t3.heldOf(b.id), 0, "the hold is empty");
        assertEq(t3.claimable(treasury), fee, "the fee is the treasury's credit");
        assertEq(t3.claimable(attester), payout, "the payout is the attester's credit");
        assertTrue(hub.isFinal(b.id), "isFinal holds at VALID");

        vm.prank(address(hub));
        t3.onFinal(b.id); // leaves a VALID receipt alone
        assertEq(t3.statusOf(b.id), t3.STATUS_VALID());
        assertEq(t3.claimable(treasury), fee, "no second fee");
        assertEq(t3.claimable(attester), payout, "no second payout");
    }

    /// @dev RULES 365-367 + 353: canFinalize requires the request to be untainted; a taint leaves the book LIVE and the
    /// hub's finalize then refuses it as not settled.
    function test_T3_11_canFinalize_falseForTaintedRequest() public {
        Book memory b = _settleT3();
        vm.warp(uint64(block.timestamp) + b.window);
        assertTrue(t3.canFinalize(b.id));
        vm.prank(address(t3));
        hub.taint(b.id);
        assertFalse(t3.canFinalize(b.id), "the request is not untainted");
        assertEq(t3.statusOf(b.id), t3.STATUS_LIVE(), "the book itself is unchanged");
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, b.id));
        hub.finalize(b.id);
    }

    // ---- T3-12: the held charge -------------------------------------------------------------------------------------
    /// @dev RULES 371-374: `creditFee` is hub-only and an unknown receipt is `WrongStatus`.
    function test_T3_12_creditFee_hubOnly_andUnknownWrongStatus() public {
        bytes32 id = keccak256("unknown receipt");
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotHub.selector, address(this)));
        t3.creditFee(id, 1, 0, 1);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, id, 0));
        vm.prank(address(hub));
        t3.creditFee(id, 1, 0, 1);
    }

    /// @dev RULES 371-374: "once the receipt holds a non-zero escrow any further call is `BadSum`" and the book keeps the
    /// charge the settlement recorded. AMBIGUOUS: `BadSum`'s two arguments are not fixed by the rule, so the refusal is
    /// asserted without its arguments.
    function test_T3_12_creditFee_secondCallRefusedAfterNonZeroEscrow() public {
        Book memory b = _settleT3();
        uint256 fee = _fee(b.escrow);
        vm.expectRevert();
        vm.prank(address(hub));
        t3.creditFee(b.id, b.escrow, fee, b.escrow - fee);
        assertEq(t3.heldOf(b.id), b.escrow, "the settlement's own escrow still stands");
        // ... and a split that does not add up is refused as well (RULES 373-374)
        vm.expectRevert();
        vm.prank(address(hub));
        t3.creditFee(b.id, b.escrow + 1, fee, b.escrow - fee);
    }

    // IS10 fix (lead) F3-46: test_T3_12_creditFee_zeroEscrowAcceptsAndOverwrites removed (kind 3). HUB-R3 requires
    // `unitPrice > 0`, so the zero-price receipt it builds cannot exist (IS9: BadRequest("price")); the zero-escrow clause
    // of T3-12 has no reachable caller in this fixture and stays a coverage gap.

    /// @dev RULES 374-376 with 381-382: a LIVE book that answers a tainted request closes INDETERMINATE, and there the
    /// charge is returned whole to the requester (`EscrowPaid(id, escrow, 0, 0)`), never to the treasury or attester.
    function test_T3_12_chargeRefundedWholeToRequester_atIndeterminate() public {
        Book memory b = _settleT3();
        vm.prank(address(t3));
        hub.taint(b.id);
        vm.warp(t3.tStarOf(b.id)); // RULES 380-381: close accepts a LIVE book from T* on

        vm.expectEmit(true, false, false, false);
        emit ReceiptStatus(b.id, 4);
        vm.expectEmit(true, false, false, false);
        emit EscrowPaid(b.id, b.escrow, 0, 0);
        t3.close(b.id);

        assertEq(t3.statusOf(b.id), t3.STATUS_INDETERMINATE(), "INDETERMINATE");
        assertEq(t3.heldOf(b.id), 0, "the hold is empty");
        assertEq(t3.claimable(requester), b.escrow, "the whole charge is the requester's");
        assertEq(t3.claimable(treasury), 0, "nothing to the treasury");
        assertEq(t3.claimable(attester), 0, "nothing to the attester");
        vm.prank(requester);
        assertEq(t3.withdraw(), b.escrow, "the requester withdraws it");
    }

    // ---- T3-9: payouts and tokens -----------------------------------------------------------------------------------
    /// @dev RULES 355-357: every payout is a credit paid only to its owner, by the owner's `withdraw`, once.
    function test_T3_9_withdraw_paysOnlyItsOwnerAndOnce() public {
        Book memory b = _settleT3();
        vm.warp(uint64(block.timestamp) + b.window);
        hub.finalize(b.id);
        uint256 payout = b.escrow - _fee(b.escrow);

        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NothingToWithdraw.selector, address(0xBEEF)));
        vm.prank(address(0xBEEF));
        t3.withdraw();

        uint256 before = token.balanceOf(attester);
        vm.prank(attester);
        assertEq(t3.withdraw(), payout);
        assertEq(token.balanceOf(attester), before + payout);
        assertEq(t3.claimable(attester), 0);

        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NothingToWithdraw.selector, attester));
        vm.prank(attester);
        t3.withdraw();
    }

    /// @dev RULES 355-357: "a recipient the token refuses blocks only its own payout"; the refused transfer is named
    /// `TransferFailed` and the credit stays until the token pays it.
    function test_T3_9_refusedRecipientBlocksOnlyItsOwnPayout() public {
        Book memory b = _settleT3();
        rtok.setBlocked(attester);
        vm.warp(uint64(block.timestamp) + b.window);
        hub.finalize(b.id); // paying a credit moves no token, so the refusal does not block the finalisation
        uint256 fee = _fee(b.escrow);
        uint256 payout = b.escrow - fee;
        assertEq(t3.claimable(attester), payout);

        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.TransferFailed.selector, attester, payout));
        vm.prank(attester);
        t3.withdraw();

        vm.prank(treasury);
        assertEq(t3.withdraw(), fee, "the treasury's payout is not blocked");

        rtok.setBlocked(address(0));
        vm.prank(attester);
        assertEq(t3.withdraw(), payout, "the credit waited; it was not lost");
    }
}
