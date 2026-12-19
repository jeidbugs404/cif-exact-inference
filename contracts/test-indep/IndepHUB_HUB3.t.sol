// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {Base, TestToken} from "../test/Base.sol";

/// @title IndepHUB_HUB3: independent tests for HUB-S (settle), second half, and HUB-M (money).
/// @notice Written blind from RULES-HUB.txt. Every expectation cites the RULES line it comes from as `// RULES <n>`;
/// the v22 error/event erratum is cited as `// RULES preamble (v22)`. No implementation body was read.
/// HUB-D is another slice, so every request here sets `callbackGas = 0`: no consumer callback can perturb a settlement.
contract IndepHUB_HUB3 is Base {
    /// @dev This file's own minimal ERC-20 (TestToken has no hook), doubling as an observer: while armed it records
    /// the creditor's unclaimed hub credit at the instant of a transfer, so HUB-M3's "the transfer happens after the
    /// balance is zeroed" is observable from outside.
    ProbeToken internal probe;

    function setUp() public {
        _deployAll(true, false, 100); // direct mode, no forwarder, feeBps = 100
    }

    /// @dev The fixture's payment token is this file's own minimal ERC-20.
    function _newToken() internal override returns (TestToken) {
        probe = new ProbeToken();
        return TestToken(address(probe));
    }

    /// @dev One roster signer, fewer than the f_record + 1 = 2 distinct signers HUB-S11 needs.
    function _singleKey() internal view returns (uint256[] memory w) {
        w = new uint256[](1);
        w[0] = keys[0];
    }

    /// @dev The standard bundle for `r`: direct-mode header, the whole roster signing (r40: the receipt may name
    /// only members that signed it, and the tier-2 floor t = (n + f) / 2 + 1 is above f + 1).
    function _ok(CifTypes.Receipt memory r, bytes memory output) internal view returns (ReportLib.Bundle memory b) {
        // r40: sign the whole roster so any bitmap the receipt names is covered.
        b = _bundle(_wrap(_report(r, output, _proofs()), bytes32(uint256(1))), _firstN(4));
    }

    /// @dev HUB-S's closing words, "otherwise the call reverts and nothing changes": request still Open, no credits
    /// anywhere, escrow still in the hub, requester not repaid.
    function _assertRefused(bytes32 id, uint256 escrow) internal {
        InferenceHub.Request memory q = hub.requestOf(id);
        assertTrue(q.status == InferenceHub.Status.Open);
        assertEq(q.settledAt, 0);
        assertEq(q.receiptDigest, bytes32(0));
        assertEq(token.balanceOf(address(hub)), escrow);
        assertEq(token.balanceOf(requester), 0);
        assertEq(hub.claimable(requester), 0);
        assertEq(hub.claimable(treasury), 0);
        assertEq(hub.claimable(roster[0]), 0);
    }

    // ---- HUB-S, second half ---------------------------------------------------------------------------------------

    // HUB-S6: receipt.modelRoot == request.modelRoot == leaf.modelRoot; leaf.manifestDigest == receipt.manifestDigest.
    function test_HUB_S6_weightsNotTheCommittedOnesRevert() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");

        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);
        r.modelRoot = keccak256("other weights"); // RULES 79: receipt.modelRoot == request.modelRoot
        ReportLib.Bundle memory b = _ok(r, out);
        vm.expectRevert(); // RULES preamble (v22): HUB-S6 names no error, so any revert conforms
        hub.settle(b);
        _assertRefused(id, 10_000);

        r = _receipt(id, p, out, 10, 1);
        r.manifestDigest = keccak256("manifest v2"); // RULES 79: leaf.manifestDigest == receipt.manifestDigest
        b = _ok(r, out);
        vm.expectRevert();
        hub.settle(b);
        _assertRefused(id, 10_000);
    }

    // HUB-S7: leaf.runtimeClass == receipt.runtimeClass; leaf status admitted; request's class is 0 or equal.
    function test_HUB_S7_runtimeClassNotTheRequestedOneReverts() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        p.runtimeClass = runtime.runtimeClass; // a request that names one class, so the receipt must match it
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");
        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);
        r.runtimeClass = keccak256("another runtime"); // RULES 81: leaf.runtimeClass == receipt.runtimeClass
        ReportLib.Bundle memory b = _ok(r, out);
        vm.expectRevert(); // RULES preamble (v22): HUB-S7 names no error
        hub.settle(b);
        _assertRefused(id, 10_000);
    }

    // HUB-S8: receipt.tier == request.tier, receipt.k == request.k, bitmap within the roster, per-tier attester counts.
    function test_HUB_S8_tierMismatchReverts() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");
        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);
        r.tier = 2; // RULES 83: receipt.tier == request.tier (this also breaks tier 2's quorum)
        ReportLib.Bundle memory b = _ok(r, out);
        vm.expectRevert(); // RULES preamble (v22): HUB-S8 names no error
        hub.settle(b);
        _assertRefused(id, 10_000);
    }

    function test_HUB_S8_attesterBitmapReverts() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");

        // bit 4 is the record's roster size (4 signers): RULES 83 "no bit at or above the record's roster size"
        ReportLib.Bundle memory b = _ok(_receipt(id, p, out, 10, 16), out);
        vm.expectRevert(); // RULES preamble (v22): HUB-S8 names no error
        hub.settle(b);
        _assertRefused(id, 10_000);

        // two attesters on a tier-1 report: RULES 83 "tiers 1 and 3 have exactly one attester"
        b = _ok(_receipt(id, p, out, 10, 3), out);
        vm.expectRevert();
        hub.settle(b);
        _assertRefused(id, 10_000);
    }

    // HUB-S9: queryCommitment, recipientsDigest, paramsDigest equal the request's; units <= maxUnits.
    function test_HUB_S9_bindingMismatchAndUnitsOverCapRevert() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");

        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);
        r.paramsDigest = keccak256("other sampling parameters"); // RULES 86: paramsDigest equals the request's
        ReportLib.Bundle memory b = _ok(r, out);
        vm.expectRevert(); // RULES preamble (v22): HUB-S9 names no error
        hub.settle(b);
        _assertRefused(id, 10_000);

        // units = maxUnits + 1 = 1001: RULES 86 "units <= maxUnits"
        b = _ok(_receipt(id, p, out, 1001, 1), out);
        vm.expectRevert();
        hub.settle(b);
        _assertRefused(id, 10_000);
    }

    // HUB-S10: a revealed output's length <= 8192 and its commitment; 8192 is allowed, 8193 is refused.
    function test_HUB_S10_outputLengthBoundary() public {
        InferenceHub.RequestParams memory p = _params(); // revealOutput = true
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);

        bytes memory tooLong = new bytes(8193); // RULES 87: output.length <= 8192
        ReportLib.Bundle memory b = _ok(_receipt(id, p, tooLong, 10, 1), tooLong);
        vm.expectRevert(); // RULES preamble (v22): HUB-S10 names no error
        hub.settle(b);
        _assertRefused(id, 10_000);

        bytes memory exact = new bytes(8192); // RULES 87: 8192 itself is accepted
        hub.settle(_ok(_receipt(id, p, exact, 10, 1), exact));
        assertTrue(hub.requestOf(id).status == InferenceHub.Status.Settled);
    }

    // HUB-S10: outputCommitment == keccak256(abi.encode(tag, requestId, keccak256(output))); a request that did not
    // ask to reveal carries an empty output.
    function test_HUB_S10_outputCommitmentAndOpaqueOutput() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");

        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);
        r.outputCommitment = CifTypes.outputCommitment(id, bytes("another answer")); // RULES 87
        ReportLib.Bundle memory b = _ok(r, out);
        vm.expectRevert(); // RULES preamble (v22): HUB-S10 names no error
        hub.settle(b);
        _assertRefused(id, 10_000);

        // RULES 88 "otherwise `output` is empty": this request did not ask to reveal
        p.revealOutput = false;
        bytes32 opaqueId = _ask(requester, p);
        // AMBIGUOUS: for a non-revealing request the rule constrains only the emptiness of `output`, never its
        // commitment, so the commitment here is kept consistent (computed over the actual bytes) to break only that.
        b = _ok(_receipt(opaqueId, p, out, 10, 1), out);
        vm.expectRevert();
        hub.settle(b);
        // IS10 fix (lead) F3-08: `_assertRefused(opaqueId, 10_000)` removed (kind 3): the hub now holds both requests'
        // escrows (20,000), so the balance half of the check was the test's own bookkeeping slip; the settle below shows the
        // request was still Open.

        // the same non-revealing request settles once its output is empty
        hub.settle(_ok(_receipt(opaqueId, p, bytes(""), 10, 1), bytes("")));
        assertTrue(hub.requestOf(opaqueId).status == InferenceHub.Status.Settled);
    }

    // HUB-S11 direct mode: the header donId/configVersion equal the anchor record's; at least f_record + 1 signers.
    function test_HUB_S11_directModeWrongDonReverts() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");
        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);
        // header donId = DON + 1 while the record's donId is DON: RULES 89
        bytes memory raw = _raw(
            bytes32(uint256(1)), DON + 1, CFG, apprWf, WF_NAME, wfOwner, bytes2(0),
            uint32(block.timestamp), _report(r, out, _proofs())
        );
        ReportLib.Bundle memory b = _bundle(raw, _firstF1());
        vm.expectRevert(); // RULES preamble (v22): HUB-S11 names no error
        hub.settle(b);
        _assertRefused(id, 10_000);
    }

    // HUB-S11 direct mode: two distinct roster signers (f_record + 1 = 2) settle; one does not.
    function test_HUB_S11_directModeSignerCountBoundary() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");
        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);

        ReportLib.Bundle memory b = _ok(r, out);
        b.sigs = _sigs(b.rawReport, b.context, _singleKey()); // one signer < f_record + 1: RULES 89
        vm.expectRevert(); // RULES preamble (v22): HUB-S11 names no error
        hub.settle(b);
        _assertRefused(id, 10_000);

        hub.settle(_ok(r, out));
        InferenceHub.Request memory q = hub.requestOf(id);
        assertTrue(q.status == InferenceHub.Status.Settled);
        assertEq(uint256(q.settledAt), block.timestamp);
        assertTrue(q.receiptDigest != bytes32(0));
    }

    // HUB-S12: a settled request cannot be settled again. That call also breaks S2 (not Open), so any revert conforms.
    function test_HUB_S12_settledRequestCannotSettleAgain() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");
        CifTypes.Receipt memory r = _receipt(id, p, out, 10, 1);
        hub.settle(_ok(r, out));
        InferenceHub.Request memory q = hub.requestOf(id);
        assertTrue(q.status == InferenceHub.Status.Settled);
        uint256 bal = token.balanceOf(address(hub));
        uint256 credit = hub.claimable(roster[0]);

        vm.expectRevert(); // RULES 92: "A settled request cannot be settled again"
        hub.settle(_ok(r, out));
        InferenceHub.Request memory q2 = hub.requestOf(id);
        assertEq(uint256(q2.settledAt), uint256(q.settledAt));
        assertEq(q2.receiptDigest, q.receiptDigest);
        assertEq(token.balanceOf(address(hub)), bal);
        assertEq(hub.claimable(roster[0]), credit);
    }

    // HUB-S12: an expired request cannot be settled. Expiring it also puts the deadline in the past, so any revert.
    function test_HUB_S12_expiredRequestCannotSettle() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        vm.warp(uint256(p.deadline) + 1);
        hub.refund(id); // HUB-M4: strictly after the deadline the request becomes Expired
        bytes memory out = bytes("answer-42");
        ReportLib.Bundle memory b = _ok(_receipt(id, p, out, 10, 1), out);
        vm.expectRevert(); // RULES 92: "an expired ... request cannot be settled"
        hub.settle(b);
        assertTrue(hub.requestOf(id).status == InferenceHub.Status.Expired);
        assertEq(hub.claimable(requester), 10_000); // the refund stands, nothing else changed
        assertEq(hub.claimable(roster[0]), 0);
    }

    // ---- HUB-M (money) ---------------------------------------------------------------------------------------------

    // HUB-M1: charge = unitPrice * units; fee = charge * feeBps / 10000; payout = charge - fee; refund = escrow - charge.
    function test_HUB_M1_chargeFeePayoutRefundArithmetic() public {
        InferenceHub.RequestParams memory p = _params(); // unitPrice 10, maxUnits 1000: escrow 10_000
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");
        hub.settle(_ok(_receipt(id, p, out, 400, 1), out)); // feeBps = 100 from setUp
        // RULES 96 with units = 400: charge 4_000, fee 40, payout 3_960, refund 6_000
        assertEq(hub.claimable(roster[0]), 3_960);
        assertEq(hub.claimable(treasury), 40);
        assertEq(hub.claimable(requester), 6_000);
        assertEq(token.balanceOf(address(hub)), 10_000); // RULES 98: charge + refund == escrow
        assertEq(hub.claimable(roster[0]) + hub.claimable(treasury) + hub.claimable(requester), 10_000);
    }

    // HUB-M2: payout split equally in ascending roster index, remainder to the lowest index; fee to the treasury,
    // refund to the requester; the credits sum to the escrow.
    function test_HUB_M2_payoutSplitRemainderToLowestIndex() public {
        _deployAll(true, false, 1); // feeBps = 1: charge 1_000 -> fee 1_000 * 1 / 10_000 = 0, floored
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        p.tier = 2; // RULES 63: a tier-2 request with k <= the head roster size
        p.k = 2;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");
        uint32 bitmap = 11; // bits 0, 1 and 3: roster[0], roster[1], roster[3] in ascending order
        hub.settle(_ok(_receipt(id, p, out, 100, bitmap), out)); // RULES 96: charge 1_000, fee 0, payout 1_000
        // AMBIGUOUS: "split equally" plus "the remainder goes to the lowest index" is read as floor(payout / n) for
        // each attester and payout mod n added to the lowest-index one; the credits sum to the payout either way.
        // AMBIGUOUS: HUB-M1's fee = charge * feeBps / 10_000 is read as floored integer division, the only reading
        // for whole token units; with feeBps = 1 the fee of 1_000 * 1 / 10_000 floors to 0, so no fee is credited.
        assertEq(hub.claimable(roster[0]), 334); // 333 plus the one remaining unit
        assertEq(hub.claimable(roster[1]), 333);
        assertEq(hub.claimable(roster[3]), 333);
        assertEq(hub.claimable(treasury), 0);
        assertEq(hub.claimable(requester), 9_000);
        assertEq(
            hub.claimable(roster[0]) + hub.claimable(roster[1]) + hub.claimable(roster[3]) + hub.claimable(requester),
            10_000
        );
    }

    // HUB-M3: credits are pulled with withdraw(to); a second withdrawal reverts; the transfer follows the zeroing.
    function test_HUB_M3_withdrawOnceAfterZeroing() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("answer-42");
        hub.settle(_ok(_receipt(id, p, out, 400, 1), out)); // RULES 96-98: roster[0] is credited 3_960
        probe.arm(address(hub), roster[0]);

        // AMBIGUOUS: "withdraw(to)" is read as the caller's own credit paid to `to`; the caller here is the creditor,
        // so both readings of `to` (destination, or credit holder) agree.
        vm.prank(roster[0]);
        uint256 paid = hub.withdraw(roster[0]);
        assertEq(paid, 3_960);
        assertEq(hub.claimable(roster[0]), 0);
        assertEq(token.balanceOf(roster[0]), 3_960);
        assertEq(probe.seenClaimable(), 0); // RULES 99: the transfer happens after the balance is zeroed

        vm.prank(roster[0]);
        vm.expectRevert(); // RULES 99: "a second withdrawal reverts" (no error named)
        hub.withdraw(roster[0]);
        assertEq(token.balanceOf(roster[0]), 3_960);
        assertEq(hub.claimable(roster[0]), 0);
    }

    // HUB-M4: refund(id) only for an Open request strictly after its deadline; the whole escrow is credited and the
    // request becomes Expired.
    function test_HUB_M4_refundOnlyStrictlyAfterDeadline() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 id = _ask(requester, p);
        vm.warp(uint256(p.deadline)); // the deadline itself is not strictly after it: RULES 100
        vm.expectRevert(); // RULES preamble (v22): HUB-M4 names no error
        hub.refund(id);
        _assertRefused(id, 10_000);

        vm.warp(uint256(p.deadline) + 1); // the first second after the deadline is
        hub.refund(id);
        assertTrue(hub.requestOf(id).status == InferenceHub.Status.Expired);
        assertEq(hub.claimable(requester), 10_000); // the whole escrow
        assertEq(token.balanceOf(address(hub)), 10_000);
        assertEq(hub.claimable(roster[0]) + hub.claimable(treasury), 0);
        vm.prank(requester);
        uint256 paid = hub.withdraw(requester);
        assertEq(paid, 10_000);
        assertEq(token.balanceOf(requester), 10_000);
    }

    // HUB-M5: the hub's token balance always equals the sum of open escrows plus unclaimed credits.
    function test_HUB_M5_balanceIsOpenEscrowsPlusCredits() public {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        bytes32 openId = _ask(requester, p); // escrow 10_000, stays Open
        assertTrue(hub.requestOf(openId).status == InferenceHub.Status.Open);
        bytes32 settledId = _ask(requester, p);
        bytes memory out = bytes("answer-42");
        hub.settle(_ok(_receipt(settledId, p, out, 400, 1), out));

        uint256 credits = hub.claimable(roster[0]) + hub.claimable(treasury) + hub.claimable(requester);
        assertEq(credits, 10_000);
        assertEq(token.balanceOf(address(hub)), 10_000 + credits); // one open escrow plus the credits

        vm.prank(roster[0]);
        hub.withdraw(roster[0]);
        credits = hub.claimable(roster[0]) + hub.claimable(treasury) + hub.claimable(requester);
        assertEq(token.balanceOf(address(hub)), 10_000 + credits); // still: the open escrow plus the credits
    }
}

/// @dev A plain ERC-20 that also observes one view of the hub during a transfer.
contract ProbeToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    address public hubProbe;
    address public watch;
    uint256 public seenClaimable = type(uint256).max;

    function arm(address h, address w) external {
        hubProbe = h;
        watch = w;
    }

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address s, uint256 a) external returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function transfer(address to, uint256 a) external returns (bool) {
        if (hubProbe != address(0)) seenClaimable = InferenceHub(hubProbe).claimable(watch);
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}
