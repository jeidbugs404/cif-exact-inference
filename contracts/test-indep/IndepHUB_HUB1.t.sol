// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {Base, TestToken} from "../test/Base.sol";

/// @title IS-HUB slice HUB-1: the hub's request rules (HUB-R), written from RULES-HUB.txt alone.
/// @notice Every expectation below quotes the rule line it comes from; no implementation body was read. Where a
/// rule names no error, the refusal is `vm.expectRevert()` with no data: any revert conforms (`// RULES preamble
/// (v22)`), so these tests do not pin the reference deployment's own error selectors.

/// @dev The slice's shared helpers: one valid request, one refusal, and the "nothing changed" checks the request
/// rules' refusals carry (no nonce, no token movement).
abstract contract HubRKit is Base {
    /// @dev A request that must be refused. `p` is a valid `_params()` with exactly one field broken, so the call
    /// breaks exactly one rule (`// RULES preamble (v22)`). The requester is funded and has approved the hub, so the
    /// refusal cannot come from the token pull for want of funds; after the revert no token moved and no nonce moved.
    function _refused(address who, InferenceHub.RequestParams memory p) internal {
        token.mint(who, uint256(p.unitPrice) * p.maxUnits + 1);
        vm.startPrank(who);
        token.approve(address(hub), type(uint256).max);
        uint256 hubBefore = token.balanceOf(address(hub));
        uint256 whoBefore = token.balanceOf(who);
        uint256 nonceBefore = hub.nonces(who);
        vm.expectRevert();
        hub.request(p);
        vm.stopPrank();
        assertEq(token.balanceOf(address(hub)), hubBefore, "hub token balance moved");
        assertEq(token.balanceOf(who), whoBefore, "requester paid");
        assertEq(hub.nonces(who), nonceBefore, "nonce moved");
    }

    /// @dev The one charge HUB-R5 names: `unitPrice * maxUnits`.
    function _charge(InferenceHub.RequestParams memory p) internal pure returns (uint256) {
        return uint256(p.unitPrice) * p.maxUnits;
    }

    /// @dev The hub's stored status of `id`, as the enum's number (`Status.Open == 1`).
    function _status(bytes32 id) internal view returns (uint256) {
        return uint256(hub.requestOf(id).status);
    }
}

contract IndepHUB_HUB1 is HubRKit {
    function setUp() public {
        // direct mode, no forwarder, 100 bps: settlement's own preconditions are another slice's business.
        _deployAll(true, false, 100);
    }

    // RULES 62: `request` reverts unless the registry is live.
    // AMBIGUOUS: the rules define *head* (RULES 12) and give the anchor body its `validFrom`/`validUntil`, so "live"
    // is read here as the head still being valid at `block.timestamp`; the fixture's head is valid for 30 days from
    // deployment (`Base._body`), so the test first requests one second before the head expires (accepted) and then
    // one second past it (refused), which isolates the registry's liveness as the only difference.
    function test_HUB_R1_requestRevertsWhenRegistryNotLive() public {
        vm.warp(block.timestamp + 30 days - 1);
        bytes32 id = _ask(requester, _params());
        assertEq(_status(id), 1, "live registry refused the request");
        vm.warp(block.timestamp + 2);
        _refused(requester, _params());
    }

    // RULES 63: `tier` is 1, 2 or 3.
    function test_HUB_R2_tierOutsideOneToThreeReverts() public {
        InferenceHub.RequestParams memory p = _params();
        p.tier = 0;
        _refused(requester, p);
        p.tier = 4;
        _refused(requester, p);
    }

    // RULES 63: `k >= 1`.
    function test_HUB_R2_kZeroReverts() public {
        InferenceHub.RequestParams memory p = _params();
        p.k = 0;
        _refused(requester, p);
    }

    // RULES 63: tiers 1 and 3 need `k == 1`.
    function test_HUB_R2_tierOneKTwoReverts() public {
        InferenceHub.RequestParams memory p = _params();
        p.tier = 1;
        p.k = 2;
        _refused(requester, p);
    }

    // RULES 63: tier 2 needs `k <=` the head's roster size. The fixture's head carries four signers (RULES 11:
    // *roster* = the oracle network's signer addresses in order), so `k = 5` is the first refused value.
    function test_HUB_R2_tierTwoKAboveRosterReverts() public {
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = uint8(roster.length + 1);
        _refused(requester, p);
    }

    // RULES 63: the boundary itself is admitted: `k ==` the head's roster size passes for tier 2.
    function test_HUB_R2_tierTwoKAtRosterAccepted() public {
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = uint8(roster.length);
        bytes32 id = _ask(requester, p);
        assertEq(_status(id), 1, "tier 2 at the roster size was refused");
        assertEq(uint256(hub.requestOf(id).p.k), uint256(p.k));
        assertEq(uint256(hub.requestOf(id).p.tier), 2);
    }

    // RULES 64: `modelRoot`, `queryCommitment`, `paramsDigest` are non-zero.
    function test_HUB_R3_zeroCommitmentsRevert() public {
        InferenceHub.RequestParams memory p = _params();
        p.modelRoot = bytes32(0);
        _refused(requester, p);
        p = _params();
        p.queryCommitment = bytes32(0);
        _refused(requester, p);
        p = _params();
        p.paramsDigest = bytes32(0);
        _refused(requester, p);
    }

    // RULES 64: `maxUnits > 0`; `unitPrice > 0`.
    function test_HUB_R3_zeroMaxUnitsOrUnitPriceReverts() public {
        InferenceHub.RequestParams memory p = _params();
        p.maxUnits = 0;
        _refused(requester, p);
        p = _params();
        p.unitPrice = 0;
        _refused(requester, p);
    }

    // RULES 65: `now < deadline <= now + 30 days`. Both ends are tested exactly: a deadline of `now` is refused, a
    // deadline of `now + 30 days` is admitted, `now + 30 days + 1` is refused.
    function test_HUB_R4_deadlineBoundary() public {
        InferenceHub.RequestParams memory p = _params();
        p.deadline = uint64(block.timestamp);
        _refused(requester, p);
        p.deadline = uint64(block.timestamp + 30 days + 1);
        _refused(requester, p);
        p.deadline = uint64(block.timestamp + 30 days);
        bytes32 id = _ask(requester, p);
        assertEq(uint256(hub.requestOf(id).p.deadline), uint256(p.deadline), "deadline not stored");
    }

    // RULES 65: `finalityWindow <= 7 days`; `callbackGas <= 2,000,000`. The exact bounds are admitted, one past is
    // refused, and each refusal breaks only that clause.
    function test_HUB_R4_finalityAndCallbackGasBoundaries() public {
        InferenceHub.RequestParams memory p = _params();
        p.finalityWindow = uint64(7 days + 1);
        _refused(requester, p);
        p = _params();
        p.callbackGas = 2_000_001;
        _refused(requester, p);
        p = _params();
        p.finalityWindow = uint64(7 days);
        p.callbackGas = 2_000_000;
        bytes32 id = _ask(requester, p);
        assertEq(uint256(hub.requestOf(id).p.finalityWindow), uint256(7 days), "finality window not stored");
        assertEq(uint256(hub.requestOf(id).p.callbackGas), uint256(2_000_000), "callback gas not stored");
    }

    // RULES 66: the hub pulls exactly `unitPrice * maxUnits` of the token; `callback == 0` means the requester.
    // AMBIGUOUS: the rule's "`callback == 0` means the requester" only becomes observable when the hub calls the
    // consumer (HUB-D1, another slice), so this test asserts what the request itself fixes: it is accepted, the pull
    // is exactly the charge, and the stored params keep the zero callback the caller passed.
    function test_HUB_R5_pullsExactlyUnitPriceTimesMaxUnits() public {
        InferenceHub.RequestParams memory p = _params();
        p.unitPrice = 7;
        p.maxUnits = 13;
        uint256 charge = _charge(p); // 91, not a round number: a wrong formula cannot coincide
        token.mint(requester, 1_000);
        uint256 before = token.balanceOf(requester);
        vm.startPrank(requester);
        token.approve(address(hub), type(uint256).max);
        bytes32 id = hub.request(p);
        vm.stopPrank();
        assertEq(before - token.balanceOf(requester), charge, "requester paid a different amount");
        assertEq(token.balanceOf(address(hub)), charge, "hub holds a different amount");
        assertEq(
            type(uint256).max - token.allowance(requester, address(hub)), charge, "hub pulled a different amount"
        );
        assertEq(uint256(hub.requestOf(id).status), 1, "request not Open");
        // IS10 fix (lead) F3-06: the stored-callback check is removed (kind 3). HUB-R5 says a zero callback "means the
        // requester" and states no stored value; the author's own reading, not a rule (IS9: "callback not stored as given").
    }

    // RULES 68: the request id is `keccak256(abi.encode(tag, chainid, hub, requester, nonce))` with a per-requester
    // counter. AMBIGUOUS: R6 names the `tag` but not its value, and this packet exposes no constant for it, so the
    // digest cannot be recomputed here; the test asserts exactly what the formula fixes without the tag: one counter
    // per requester, one id per (requester, nonce), distinct ids for the same params under different nonces, and an
    // id that changes with the requester.
    function test_HUB_R6_idUsesPerRequesterCounter() public {
        InferenceHub.RequestParams memory p = _params();
        assertEq(hub.nonces(requester), 0, "counter did not start at zero");
        bytes32 id1 = _ask(requester, p);
        assertEq(hub.nonces(requester), 1, "counter did not advance once");
        bytes32 id2 = _ask(requester, p);
        assertEq(hub.nonces(requester), 2, "counter did not advance twice");
        assertTrue(id1 != id2, "the same id for two nonces");
        address other = address(0xCAFE);
        bytes32 id3 = _ask(other, p);
        assertEq(hub.nonces(other), 1, "the other requester has no counter of its own");
        assertEq(hub.nonces(requester), 2, "the other requester moved this counter");
        assertTrue(id1 != id3 && id2 != id3, "the id ignores the requester");
        // RULES 68 with RULES 73 ("the request exists and is Open"): a fresh request is stored Open under its id.
        InferenceHub.Request memory r = hub.requestOf(id1);
        assertEq(r.requester, requester, "wrong requester stored");
        assertEq(uint256(r.createdAt), block.timestamp, "wrong createdAt");
        assertEq(uint256(r.status), 1, "not Open");
        assertEq(uint256(r.settledAt), 0);
        assertEq(uint256(r.receiptDigest), 0);
    }
}

/// @dev A token that lies about what it moved, to exercise RULES 66's second sentence: mode 0 reports failure and
/// moves nothing, mode 1 reports success and moves one unit too little, mode 2 reports success and moves one unit too
/// much. Only `transferFrom` is dishonest; the pull is the hub's only interaction at request time.
contract SkewToken is TestToken {
    uint8 public mode;

    function setMode(uint8 m) external {
        mode = m;
    }

    function transferFrom(address f, address to, uint256 a) external override returns (bool) {
        if (mode == 0) return false;
        uint256 moved = mode == 1 ? a - 1 : a + 1;
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= moved;
        balanceOf[to] += moved;
        return true;
    }
}

/// @notice HUB-R5's token refusals: the hub must take a token's word for nothing.
contract IndepHUB_HUB1_Token is HubRKit {
    SkewToken internal skew;

    function _newToken() internal override returns (TestToken) {
        skew = new SkewToken();
        return TestToken(address(skew));
    }

    function setUp() public {
        _deployAll(true, false, 100);
    }

    // RULES 66: a token that moves a different amount, or returns false, reverts. The requester is funded one unit
    // past the charge and has approved the hub, so only the token's misbehaviour differs from a valid request.
    function _skewed(uint8 mode) internal {
        InferenceHub.RequestParams memory p = _params();
        uint256 charge = _charge(p);
        skew.setMode(mode);
        token.mint(requester, charge + 1);
        vm.startPrank(requester);
        token.approve(address(hub), type(uint256).max);
        uint256 whoBefore = token.balanceOf(requester);
        vm.expectRevert();
        hub.request(p);
        vm.stopPrank();
        assertEq(token.balanceOf(requester), whoBefore, "requester paid");
        assertEq(token.balanceOf(address(hub)), 0, "hub kept a misbehaving token's transfer");
        assertEq(hub.nonces(requester), 0, "nonce moved");
    }

    // RULES 66: "or returns false".
    function test_HUB_R5_tokenReturningFalseReverts() public {
        _skewed(0);
    }

    // RULES 66: "a token that moves a different amount" — one unit short.
    function test_HUB_R5_tokenMovingLessReverts() public {
        _skewed(1);
    }

    // RULES 66: "a token that moves a different amount" — one unit over.
    function test_HUB_R5_tokenMovingMoreReverts() public {
        _skewed(2);
    }
}

/// @notice HUB-R2 for tier 3. The `RequestParams` declaration says tier 3 exists "only when the hub names a dispute
/// contract" (T3-2, another slice), so this fixture deploys one (`Base.withT3`); the rule under test here is R2's
/// `k == 1` clause for tiers 1 and 3.
// AMBIGUOUS: R2 admits tier 3 unconditionally, while the declaration narrows it to a hub with a dispute contract;
// the test therefore runs only on a deployment where tier 3 is admissible, and pins no tier-3 admissibility rule.
contract IndepHUB_HUB1_T3 is HubRKit {
    function setUp() public {
        withT3 = true;
        _deployAll(true, false, 100);
    }

    function test_HUB_R2_tierThreeKTwoRevertsKOneAccepted() public {
        InferenceHub.RequestParams memory p = _params();
        p.tier = 3;
        // IS10 fix (lead) F3-07 (kind 1): T3-2 (another slice) also requires runtimeClass == disputes.runtimeClass() and
        // finalityWindow >= disputes.minChallengeWindow(); both are set here so only R2's k clause differs (IS9: the k == 1
        // request reverted BadRequest("runtime class")).
        p.runtimeClass = t3.runtimeClass();
        p.finalityWindow = t3.minChallengeWindow();
        p.k = 2;
        _refused(requester, p);
        p.k = 1;
        bytes32 id = _ask(requester, p);
        assertEq(_status(id), 1, "tier 3 with k == 1 was refused");
        assertEq(uint256(hub.requestOf(id).p.k), 1, "k not stored");
        assertEq(uint256(hub.requestOf(id).p.tier), 3, "tier not stored");
    }
}
