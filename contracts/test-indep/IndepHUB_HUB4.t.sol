// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {Base, RecordingConsumer} from "../test/Base.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub} from "../src/InferenceHub.sol";

/// @title IS-HUB independent tests, slice HUB-4: HUB-D (delivery) and HUB-E (evidence).
/// @notice Written from RULES-HUB.txt alone. Each test cites the rule line it derives from; nothing here reads src/.
/// PARTIAL: the tier-3 clauses of HUB-D3 ("a tier-3 request with a live challenge"), HUB-E1 (the v21 D15a disjoint-quorum
/// exception and its ReceiptEquivocation emission on a Settled tier-3 request) and HUB-E3's "without a bond contract"
/// branch are not covered: they need the ReceiptDispute (T3) entry points, which are outside this slice's packet files.
contract IndepHUB_HUB4 is Base {
    uint256 internal constant D1_GAS = 300_000; // the default _params() callbackGas

    function setUp() public {
        _deployAll(true, false, 100); // direct mode, no forwarder, feeBps 100
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------
    function _askSelf(InferenceHub.RequestParams memory p) internal returns (bytes32 id) {
        id = _ask(address(this), p);
    }

    /// @dev One receipt (bitmap = attester 0, tier 1) and its bundle signed by keys[0] and keys[1] (f + 1 = 2).
    function _settleWith(bytes32 id, InferenceHub.RequestParams memory p, bytes memory output) internal {
        CifTypes.Receipt memory r = _receipt(id, p, output, 10, 1);
        hub.settle(_bundle(_wrap(_report(r, output, _proofs()), keccak256("appraisal-exec")), _firstF1()));
    }

    /// @dev Two receipts for the same request id with different digests, each in its own authenticated bundle.
    function _equiv(
        bytes32 id,
        InferenceHub.RequestParams memory p,
        bytes memory outA,
        bytes memory outB,
        uint256[] memory keysA,
        uint256[] memory keysB
    ) internal view returns (ReportLib.Bundle memory a, ReportLib.Bundle memory b) {
        CifTypes.Receipt memory ra = _receipt(id, p, outA, 10, 1);
        CifTypes.Receipt memory rb = _receipt(id, p, outB, 10, 1);
        a = _bundle(_wrap(_report(ra, outA, _proofs()), keccak256("exec-a")), keysA);
        b = _bundle(_wrap(_report(rb, outB, _proofs()), keccak256("exec-b")), keysB);
    }

    function _twoKeys(uint256 i, uint256 j) internal view returns (uint256[] memory w) {
        w = new uint256[](2);
        w[0] = keys[i];
        w[1] = keys[j];
    }

    /// @dev Deposit stake through the bond: approve first (deposit pulls with transferFrom), then deposit.
    function _stake(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.startPrank(who);
        token.approve(address(bond), amount);
        bond.deposit(amount);
        vm.stopPrank();
    }

    function _consumer(InferenceHub.RequestParams memory p) internal returns (RecordingConsumer c, bytes32 id) {
        c = new RecordingConsumer();
        c.setHub(address(hub));
        token.mint(address(c), uint256(p.unitPrice) * p.maxUnits);
        c.approveToken(token, address(hub), type(uint256).max);
        id = c.ask(hub, p);
    }

    // ---- HUB-D: delivery -------------------------------------------------------------------------------------------
    // RULES 105: if callbackGas > 0 the hub calls the consumer's onCertifiedInference(result, output).
    // AMBIGUOUS: "with exactly that gas" cannot be proved from inside the consumer: gasleft() at entry has already lost
    // the call's own overhead, so a lower bound is not rule-derived; the number itself is pinned by HUB-D2's formula.
    function test_HUB_D1_callbackReceivesResultAndOutput() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = uint32(D1_GAS);
        p.callback = address(0); // 0 means the requester (RULES 67)
        (RecordingConsumer c, bytes32 id) = _consumer(p);
        bytes memory out = "the answer";
        _settleWith(id, p, out);
        assertEq(c.calls(), 1);
        assertEq(c.lastOutput(), out);
        assertEq(uint256(hub.requestOf(id).status), 2); // Settled
        assertEq(hub.resultOf(id).final_, true); // RULES 108: finalityWindow == 0
        assertEq(hub.isFinal(id), true); // RULES 111-112
    }

    // RULES 106: a consumer that reverts does not revert settlement; CallbackFailed is emitted and the result stays readable.
    function test_HUB_D1_revertingConsumerLeavesResultReadable() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = uint32(D1_GAS);
        (RecordingConsumer c, bytes32 id) = _consumer(p);
        c.set(true, false); // revertOnCall
        vm.expectEmit(true, true, true, true);
        emit InferenceHub.CallbackFailed(id);
        _settleWith(id, p, "answer");
        assertEq(c.calls(), 0);
        assertEq(uint256(hub.requestOf(id).status), 2);
        assertEq(hub.resultOf(id).final_, true);
        assertTrue(hub.isFinal(id));
    }

    // RULES 106: a consumer that burns its whole gas allowance does not revert settlement either.
    function test_HUB_D1_gasBurningConsumerLeavesResultReadable() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = uint32(D1_GAS);
        (RecordingConsumer c, bytes32 id) = _consumer(p);
        c.set(false, true); // burnGas: loops until out of gas
        vm.expectEmit(true, true, true, true);
        emit InferenceHub.CallbackFailed(id);
        _settleWith(id, p, "answer");
        assertEq(c.calls(), 0);
        assertEq(uint256(hub.requestOf(id).status), 2);
        assertEq(hub.resultOf(id).final_, true);
    }

    // RULES 105: the call happens only if callbackGas > 0; callbackGas == 0 means no callback at all.
    function test_HUB_D1_zeroCallbackGasCallsNothing() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        (RecordingConsumer c, bytes32 id) = _consumer(p);
        _settleWith(id, p, "answer");
        assertEq(c.calls(), 0);
        assertEq(uint256(hub.requestOf(id).status), 2);
        assertEq(hub.resultOf(id).final_, true); // still delivered, just not called
    }

    // RULES 107: if less than callbackGas * 64/63 + 60000 gas remains, settlement reverts. The rule names no error, so
    // any revert conforms (RULES preamble (v22)).
    // AMBIGUOUS: "remains" is measured inside the call frame at the check, after decoding, so the exact cut-off is not
    // reachable from outside; the test pins the two sides the words do fix: below the formula's value must revert, and a
    // budget comfortably above it must settle.
    function test_HUB_D2_gasFloorBoundary() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = uint32(D1_GAS);
        bytes32 id = _askSelf(p);
        bytes memory out = "answer";
        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);
        ReportLib.Bundle memory b = _bundle(_wrap(_report(r, out, _proofs()), keccak256("exec")), _firstF1());
        uint256 need = uint256(D1_GAS) * 64 / 63 + 60_000;

        (bool low, ) = address(hub).call{gas: need - 1}(abi.encodeCall(InferenceHub.settle, (b)));
        assertFalse(low, "below the floor settlement must revert");
        assertEq(uint256(hub.requestOf(id).status), 1); // still Open: nothing changed
        assertEq(token.balanceOf(address(hub)), uint256(p.unitPrice) * p.maxUnits); // escrow untouched

        // IS10 fix (lead) F3-09 (kind 1): the budget was need + 100,000, which does not cover settlement's own work before
        // the check (IS9: the call reverted); 5,000,000 above the floor is the "comfortably above" budget the comment states.
        (bool above, ) = address(hub).call{gas: need + 5_000_000}(abi.encodeCall(InferenceHub.settle, (b)));
        assertTrue(above, "above the floor settlement must not revert for gas");
        assertEq(uint256(hub.requestOf(id).status), 2);
    }

    // RULES 108: result.final_ is true at settlement iff finalityWindow == 0.
    // AMBIGUOUS: HUB-D4 says "whose window has elapsed" and HUB-D3 finalize is "after settledAt + finalityWindow"; with
    // finalityWindow == 0 that instant is settledAt itself, which is not "after". Read with D3's "final_ is true at
    // settlement iff finalityWindow == 0", a zero window means final at settlement, so isFinal (D4) is true there too.
    function test_HUB_D3_finalAtSettlementOnlyWhenWindowZero() public {
        InferenceHub.RequestParams memory z = _params(); // finalityWindow == 0
        bytes32 id0 = _askSelf(z);
        _settleWith(id0, z, "a");
        assertEq(hub.resultOf(id0).final_, true);
        assertTrue(hub.isFinal(id0));

        InferenceHub.RequestParams memory w = _params();
        w.finalityWindow = 1000;
        bytes32 id1 = _askSelf(w);
        _settleWith(id1, w, "b");
        assertEq(hub.resultOf(id1).final_, false);
        assertFalse(hub.isFinal(id1)); // window has not elapsed yet (RULES 111-112)
    }

    // RULES 108-109: finalize only strictly after settledAt + finalityWindow, marks final once, calls onInferenceFinal
    // best effort; before that it reverts, and twice reverts.
    function test_HUB_D3_finalizeBoundaryThenOnce() public {
        InferenceHub.RequestParams memory p = _params();
        p.finalityWindow = 1000;
        p.callbackGas = uint32(D1_GAS);
        (RecordingConsumer c, bytes32 id) = _consumer(p);
        _settleWith(id, p, "answer");
        uint64 settledAt = hub.requestOf(id).settledAt;
        assertEq(hub.resultOf(id).final_, false);

        vm.expectRevert(); // D3 names no error for this refusal (RULES preamble (v22))
        hub.finalize(id);

        // IS10 fix (lead) F3-10: the check at exactly settledAt + finalityWindow is removed (kind 3, gap G8): HUB-D3 says
        // "after" the window finalize works and "before that" it reverts, and leaves the boundary second itself unstated.

        vm.warp(uint256(settledAt) + 1001);
        hub.finalize(id);
        assertEq(hub.resultOf(id).final_, true);
        assertTrue(hub.isFinal(id));
        assertEq(c.finals(), 1); // onInferenceFinal, best effort

        vm.expectRevert(); // twice reverts
        hub.finalize(id);
        assertEq(c.finals(), 1);
    }

    // RULES 108-110: finalize reverts on a tainted request.
    function test_HUB_D3_finalizeRevertsOnTaintedRequest() public {
        InferenceHub.RequestParams memory p = _params();
        p.finalityWindow = 1000;
        bytes32 id = _askSelf(p);
        _settleWith(id, p, "settled");
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _equiv(id, p, "x", "y", _twoKeys(0, 1), _twoKeys(0, 1));
        hub.reportEquivocation(a, b);
        assertEq(hub.taintedOf(id), true);
        vm.warp(uint256(hub.requestOf(id).settledAt) + 1001);
        vm.expectRevert(); // D3 names no error for this refusal
        hub.finalize(id);
        assertEq(hub.requestOf(id).finalized, false);
        assertEq(hub.resultOf(id).final_, false);
    }

    // RULES 111-112: isFinal is true only for a settled, untainted request whose window has elapsed.
    function test_HUB_D4_isFinalFalseOnceTainted() public {
        InferenceHub.RequestParams memory p = _params(); // finalityWindow == 0: the window has elapsed at settlement
        bytes32 id = _askSelf(p);
        _settleWith(id, p, "a");
        assertTrue(hub.isFinal(id));
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _equiv(id, p, "x", "y", _twoKeys(0, 1), _twoKeys(0, 1));
        hub.reportEquivocation(a, b);
        assertEq(hub.taintedOf(id), true);
        assertFalse(hub.isFinal(id));
        assertEq(hub.resultOf(id).final_, false); // RULES 118: a tainted request is never final
        assertEq(hub.requestOf(id).finalized, false); // RULES 119: finalized is cleared
    }

    // ---- HUB-E: evidence -------------------------------------------------------------------------------------------
    // RULES 116-118: an Open request becomes Voided and its whole escrow is credited to the requester, and the call
    // emits ReceiptEquivocation. RULES 122-123: an already-Voided request is accepted again but never credited twice.
    function test_HUB_E1_openVoidedAndCreditedOnce() public {
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _askSelf(p);
        uint256 escrow = uint256(p.unitPrice) * p.maxUnits;
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _equiv(id, p, "x", "y", _twoKeys(0, 1), _twoKeys(0, 1));
        vm.expectEmit(true, false, false, false); // the rule names the event; only its indexed requestId is fixed
        emit InferenceHub.ReceiptEquivocation(id, bytes32(0), bytes32(0), InferenceHub.Status.None);
        hub.reportEquivocation(a, b);
        assertEq(uint256(hub.requestOf(id).status), 4); // Voided
        assertEq(hub.claimable(address(this)), escrow);
        assertEq(token.balanceOf(address(hub)), escrow); // credited, not yet paid out (RULES 99, 101)

        // RULES 122-123: a second report on a Voided request is accepted and slashed again, but no second refund.
        // AMBIGUOUS: "slashed again" belongs to HUB-E3 and needs staked signers, which this Open-path test does not set
        // up; the test proves the acceptance and that the second report credits the requester nothing more.
        hub.reportEquivocation(a, b);
        assertEq(uint256(hub.requestOf(id).status), 4);
        assertEq(hub.claimable(address(this)), escrow);
        assertEq(token.balanceOf(address(hub)), escrow);
    }

    // RULES 121-122: an Expired request reverts on equivocation evidence; nothing changes.
    function test_HUB_E1_expiredRequestReverts() public {
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _askSelf(p);
        vm.warp(uint256(p.deadline) + 1); // strictly after the deadline
        hub.refund(id);
        assertEq(uint256(hub.requestOf(id).status), 3); // Expired
        uint256 credited = hub.claimable(address(this));
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _equiv(id, p, "x", "y", _twoKeys(0, 1), _twoKeys(0, 1));
        vm.expectRevert(); // E1 names no error for this refusal (RULES preamble (v22))
        hub.reportEquivocation(a, b);
        assertEq(uint256(hub.requestOf(id).status), 3);
        assertEq(hub.claimable(address(this)), credited);
        assertEq(hub.taintedOf(id), false);
    }

    // RULES 118-121 + 131: a Settled request becomes tainted (never final, result.final_ false, finalized cleared);
    // with a bond contract and no tier 3, any evidence taints it, and the call emits ReceiptEquivocation.
    function test_HUB_E1_settledRequestBecomesTainted() public {
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _askSelf(p);
        _settleWith(id, p, "settled");
        assertEq(hub.resultOf(id).final_, true); // finalityWindow == 0 (RULES 108)
        uint256 hubBalance = token.balanceOf(address(hub));
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _equiv(id, p, "x", "y", _twoKeys(0, 1), _twoKeys(0, 1));
        vm.expectEmit(true, false, false, false);
        emit InferenceHub.ReceiptEquivocation(id, bytes32(0), bytes32(0), InferenceHub.Status.None);
        hub.reportEquivocation(a, b);
        assertEq(uint256(hub.requestOf(id).status), 2); // stays Settled
        assertEq(hub.taintedOf(id), true);
        assertEq(hub.resultOf(id).final_, false);
        assertEq(hub.requestOf(id).finalized, false);
        assertEq(token.balanceOf(address(hub)), hubBalance); // a taint moves no money
    }

    // RULES 126: two identical receipts, or receipts for different requests, revert; nothing changes.
    function test_HUB_E2_nonConflictingEvidenceReverts() public {
        InferenceHub.RequestParams memory p = _params();
        bytes32 id1 = _askSelf(p);
        bytes32 id2 = _askSelf(p);

        // identical receipts: same request id, same output commitment, same every field
        (ReportLib.Bundle memory sameA, ReportLib.Bundle memory sameB) = _equiv(id1, p, "x", "x", _twoKeys(0, 1), _twoKeys(0, 1));
        vm.expectRevert(); // E2 names no error for this refusal (RULES preamble (v22))
        hub.reportEquivocation(sameA, sameB);

        // receipts for different requests
        CifTypes.Receipt memory r1 = _receipt(id1, p, "x", 10, 1);
        CifTypes.Receipt memory r2 = _receipt(id2, p, "x", 10, 1);
        ReportLib.Bundle memory c = _bundle(_wrap(_report(r1, "x", _proofs()), keccak256("e-1")), _firstF1());
        ReportLib.Bundle memory d = _bundle(_wrap(_report(r2, "x", _proofs()), keccak256("e-2")), _firstF1());
        vm.expectRevert();
        hub.reportEquivocation(c, d);

        assertEq(uint256(hub.requestOf(id1).status), 1); // both still Open
        assertEq(uint256(hub.requestOf(id2).status), 1);
        assertEq(hub.claimable(address(this)), 0);
        assertEq(token.balanceOf(address(hub)), 2 * (uint256(p.unitPrice) * p.maxUnits));
    }

    // RULES 127-130: every address that is a roster signer of both bundles loses its whole free stake, split per HUB-X5
    // (this fixture burns 5000 bps): pay to the caller while the request was Open; signers of one bundle keep theirs.
    // AMBIGUOUS: E3 and HUB-X5 name "the burn address", which no packet file declares, so the test proves the whole free
    // stake left the bond and the caller got exactly the pay share, and does not name the burn sink.
    function test_HUB_E3_bothBundleSignersLoseWholeFreeStake() public {
        uint256 stake = 1_000;
        for (uint256 i = 0; i < roster.length; ++i) _stake(roster[i], stake);
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _askSelf(p);
        uint256[] memory ka = new uint256[](3);
        ka[0] = keys[0];
        ka[1] = keys[1];
        ka[2] = keys[2];
        uint256[] memory kb = new uint256[](3);
        kb[0] = keys[0];
        kb[1] = keys[1];
        kb[2] = keys[3]; // roster[2] is in a only, roster[3] in b only
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _equiv(id, p, "x", "y", ka, kb);
        uint256 bondBefore = token.balanceOf(address(bond));
        uint256 ownBefore = token.balanceOf(address(this));
        hub.reportEquivocation(a, b);

        assertEq(bond.slashableOf(roster[0]), 0);
        assertEq(bond.bondOf(roster[0]), 0); // whole free stake gone
        assertEq(bond.bondOf(roster[1]), 0);
        assertEq(bond.bondOf(roster[2]), stake); // signed only a: keeps its stake
        assertEq(bond.bondOf(roster[3]), stake); // signed only b: keeps its stake

        uint256 pay = stake * (10_000 - 5_000) / 10_000; // HUB-X5: free * (10000 - burnBps) / 10000, rounded down
        assertEq(token.balanceOf(address(this)) - ownBefore, 2 * pay); // Open request: pay to the caller
        assertEq(bondBefore - token.balanceOf(address(bond)), 2 * stake); // everything taken left the bond
    }

    // RULES 130: pending stake is out of reach; a both-bundle signer with free part zero loses nothing.
    function test_HUB_E3_pendingStakeOutOfReach() public {
        uint256 stake = 1_000;
        _stake(roster[0], stake);
        vm.prank(roster[0]);
        bond.requestUnbond(stake); // HUB-X4: amount == slashableOf, so the free part becomes zero
        assertEq(bond.slashableOf(roster[0]), 0);
        _stake(roster[1], stake);

        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _askSelf(p);
        uint256 bondBefore = token.balanceOf(address(bond));
        uint256 ownBefore = token.balanceOf(address(this));
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _equiv(id, p, "x", "y", _twoKeys(0, 1), _twoKeys(0, 1));
        hub.reportEquivocation(a, b);

        assertEq(bond.bondOf(roster[0]), stake); // pending stake is never within a slash's reach
        assertEq(bond.pendingOf(roster[0]), stake);
        assertEq(bond.bondOf(roster[1]), 0); // the free signer lost all of it
        uint256 pay = stake * (10_000 - 5_000) / 10_000;
        assertEq(token.balanceOf(address(this)) - ownBefore, pay);
        assertEq(bondBefore - token.balanceOf(address(bond)), stake);
    }

    // RULES 129-130: on a Settled request the pay share goes to the requester, not to the caller of reportEquivocation.
    function test_HUB_E3_settledPayGoesToRequester() public {
        uint256 stake = 1_000;
        _stake(roster[0], stake);
        _stake(roster[1], stake);
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _askSelf(p);
        _settleWith(id, p, "settled");

        address caller = address(0xCA11E4);
        uint256 requesterBefore = token.balanceOf(address(this));
        uint256 callerBefore = token.balanceOf(caller);
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _equiv(id, p, "x", "y", _twoKeys(0, 1), _twoKeys(0, 1));
        vm.prank(caller);
        hub.reportEquivocation(a, b);

        uint256 pay = stake * (10_000 - 5_000) / 10_000;
        assertEq(token.balanceOf(address(this)) - requesterBefore, 2 * pay); // requester is the beneficiary
        assertEq(token.balanceOf(caller), callerBefore); // the caller gets nothing here
        assertEq(hub.taintedOf(id), true); // still tainted (RULES 118-120)
        assertEq(bond.bondOf(roster[0]), 0);
    }
}
