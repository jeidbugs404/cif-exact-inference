// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Base} from "./Base.sol";
import {T3Fixture} from "./T3.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub} from "../src/InferenceHub.sol";

/// @title v21 D15a (V20-O7), tier 3: equivocation evidence from two disjoint quorums proves no individual fault, so it
/// slashes nobody and no longer taints a settled tier-3 request; the receipt's own game decides. Evidence with a common
/// signer keeps v20.1's taint and slash.
contract D15aTier3Test is T3Fixture {
    uint8 internal constant ST_VALID = 2;
    uint8 internal constant ST_INVALID = 3;

    /// @dev Two authenticated reports for `c`'s request with different receipts, signed by roster keys (a0, a1) and (b0, b1).
    function _evidence(Ctx memory c, uint256 a0, uint256 a1, uint256 b0, uint256 b1) internal {
        ReportLib.Bundle memory a = _signedWf(_report(c.r, c.output, _proofs()), _twoSigners(a0, a1));
        // a copy: `rb = c.r` would alias the same memory and change the receipt the test goes on to challenge
        CifTypes.Receipt memory rb = abi.decode(abi.encode(c.r), (CifTypes.Receipt));
        rb.outputCommitment = CifTypes.outputCommitment(c.id, bytes("answer: 42"));
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _twoSigners(b0, b1));
        hub.reportEquivocation(a, b);
    }

    /// @notice Fails on v20.1: the disjoint evidence taints the request, `isFinal` stays false and the receipt closes
    /// INDETERMINATE at T*.
    function test_d15a_disjoint_evidence_leaves_an_honest_tier3_receipt_final() public {
        Ctx memory c = _settled(STEPS, 0);
        uint256 stake = bond.bondOf(attester);
        _evidence(c, 0, 1, 2, 3);
        assertFalse(hub.requestOf(c.id).tainted, "no key signed both reports: no taint");
        assertEq(bond.bondOf(attester), stake, "and nobody is slashed");
        vm.warp(hub.requestOf(c.id).settledAt + WINDOW);
        assertTrue(hub.isFinal(c.id), "the receipt becomes final as if no evidence had come");
        vm.warp(t3.tStarOf(c.id));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), ST_VALID, "and closes VALID");
    }

    /// @notice Unchanged from v20.1: a key that signed both reports is slashed and the request is tainted.
    function test_d15a_a_common_signer_still_taints_and_is_slashed() public {
        Ctx memory c = _settled(STEPS, 0);
        token.mint(attester, 3_000);
        vm.prank(attester);
        bond.deposit(3_000); // free stake beyond the reservation L, so the slash has something to take
        assertEq(bond.slashableOf(attester), 3_000);
        _evidence(c, 0, 1, 0, 2);
        assertTrue(hub.requestOf(c.id).tainted, "roster[0] signed both: tainted as in v20.1");
        assertEq(bond.slashableOf(attester), 0, "and its free stake is taken");
    }

    /// @notice A common signer with no free stake to take still taints: the fault is proven whether or not the slash
    /// finds anything (`_slashIntersection` reports the common key, not a non-zero slash).
    function test_d15a_a_common_signer_with_no_free_stake_still_taints() public {
        Ctx memory c = _settled(STEPS, 0);
        assertEq(bond.slashableOf(attester), 0, "the whole stake is reserved");
        _evidence(c, 0, 1, 0, 2);
        assertTrue(hub.requestOf(c.id).tainted);
    }

    /// @notice D15a moves the decision to the game; it does not weaken it. A false receipt that disjoint evidence no
    /// longer taints is still made INVALID by a challenge in time, and the dispute contract taints it.
    function test_d15a_a_false_receipt_with_disjoint_evidence_is_still_won_by_a_challenge() public {
        Ctx memory c = _settled(STEPS, 5);
        _evidence(c, 0, 1, 2, 3);
        assertFalse(hub.requestOf(c.id).tainted);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertEq(t3.statusOf(c.id), ST_INVALID, "the game, not the evidence, decides");
        assertTrue(hub.requestOf(c.id).tainted, "and the dispute contract taints the request");
    }

    /// @notice The stated dependence on V20-O8: with disjoint evidence and no challenge, a false receipt closes VALID.
    /// Pinned so that the claim text cannot overstate D15a.
    function test_d15a_a_false_receipt_nobody_challenges_closes_valid() public {
        Ctx memory c = _settled(STEPS, 5);
        _evidence(c, 0, 1, 2, 3);
        vm.warp(t3.tStarOf(c.id));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), ST_VALID);
    }
}

/// @title v21 D15a, tiers 1 and 2: unchanged. Disjoint evidence still taints a settled request.
contract D15aTier1Test is Base {
    uint256 internal seq;

    function setUp() public {
        _deployAll(true, true, 100);
    }

    function _signedWf(bytes memory payload, uint256[] memory who) internal returns (ReportLib.Bundle memory) {
        return _bundle(_raw(keccak256(abi.encode("e", ++seq)), DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload), who);
    }

    function _keys(uint256 a, uint256 b) internal view returns (uint256[] memory w) {
        w = new uint256[](2);
        w[0] = keys[a];
        w[1] = keys[b];
    }

    /// @notice Kills a D15a that drops its tier test: a settled tier-1 request is tainted by disjoint evidence.
    function test_d15a_tier1_disjoint_evidence_still_taints_a_settled_request() public {
        InferenceHub.RequestParams memory p = _params();
        token.mint(requester, uint256(p.unitPrice) * p.maxUnits);
        vm.startPrank(requester);
        token.approve(address(hub), type(uint256).max);
        bytes32 id = hub.request(p);
        vm.stopPrank();
        CifTypes.Proofs memory pr = _proofs();
        CifTypes.Receipt memory r = _receipt(id, p, bytes("answer: 41"), 7, 1);
        r.outputCommitment = CifTypes.outputCommitment(id, bytes("answer: 41"));
        r.anchorSequence = 1;
        r.anchorDigest = reg.recordAt(1).digest;
        ReportLib.Bundle memory a = _signedWf(_report(r, bytes("answer: 41"), pr), _keys(0, 1));
        hub.settle(a);
        CifTypes.Receipt memory rb = abi.decode(abi.encode(r), (CifTypes.Receipt));
        rb.outputCommitment = CifTypes.outputCommitment(id, bytes("answer: 42"));
        ReportLib.Bundle memory b = _signedWf(_report(rb, bytes("answer: 42"), pr), _keys(2, 3));
        hub.reportEquivocation(a, b);
        assertTrue(hub.requestOf(id).tainted, "tier 1 keeps v20.1's taint on disjoint evidence");
    }
}
