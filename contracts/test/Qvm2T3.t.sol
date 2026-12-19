// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {T3Fixture} from "./T3.t.sol";
import {Qvm2TraceSpec} from "../src/Qvm2TraceSpec.sol";
import {ITraceSpec} from "../src/ITraceSpec.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";

/// @title Tier 3 with QVM v2: whole disputes over a tiny trained transformer's trace.
/// @notice The fixture `vectors/tiny-dispute.json` comes from `tiny/gen_tiny_dispute.py`. The run is the
/// reference machine's execution of the tiny transformer (one block, width 32, 8 tokens, 4 classes) on one test
/// sequence.
/// - The liar's trace is the same run, except that the last write of the classifier's word sets another class's logit
///   to 127, so its answer differs and exactly one of its transitions is false. `Qvm2MidT3Test` runs the same tests
///   with a lie in the middle of the trace instead: the first softmax reciprocal (RECIP) there, with 1 added to one
///   lane, computed faithfully afterwards.
/// - A whole trace has thousands of states of up to 4,037 bytes, too many to load here. So the fixture holds both
///   traces' roots, and only the states a dispute asks for, each with its path. The other entries of a `Trace` stay
///   empty and are never read.
/// - The receipts, the hub, the bond contract and the dispute game are v18.1's, unchanged. Only the trace specification
///   differs from `T3Test`.
abstract contract Qvm2Fixture is T3Fixture {
    function _vec() internal pure virtual returns (string memory) {
        return "../vectors/tiny-dispute.json";
    }

    /// @dev Whether this fixture's lie changes the answer (the last-write lie does by construction).
    function _liarChangesAnswer() internal pure virtual returns (bool) {
        return true;
    }

    /// @dev The model's number of classes: the length of an answer, one int8 logit per class (v20 S3b: was a literal 4).
    function _classes() internal pure virtual returns (uint256) {
        return 4;
    }

    function _json() internal view returns (string memory) {
        return vm.readFile(_vec());
    }

    function _newSpec() internal override returns (ITraceSpec) {
        return new Qvm2TraceSpec();
    }

    function _modelRoot() internal view override returns (bytes32) {
        return vm.parseJsonBytes32(_json(), ".model_root");
    }

    /// @dev One side's trace: its root, and the fixture's states and paths at their indices.
    function _sparse(string memory j, string memory side) internal view returns (Trace memory t) {
        uint256 n = vm.parseJsonUint(j, ".steps");
        uint256[] memory idx = vm.parseJsonUintArray(j, ".indices");
        bytes[] memory st = vm.parseJsonBytesArray(j, string.concat(".", side, ".states"));
        assertEq(st.length, idx.length, "one state per index");
        t.st = new bytes[](n + 1);
        t.paths = new bytes32[][](n + 1);
        for (uint256 i; i < idx.length; ++i) {
            t.st[idx[i]] = st[i];
            t.paths[idx[i]] = vm.parseJsonBytes32Array(j, string.concat(".", side, ".paths[", vm.toString(i), "]"));
        }
        t.root = vm.parseJsonBytes32(j, string.concat(".", side, ".root"));
    }

    /// @dev Request, execute and settle a job whose receipt commits to the honest or the lying trace.
    function _settledQvm2(bool lying) internal returns (Ctx memory c) {
        string memory j = _json();
        c.p = _t3Params();
        c.p.queryCommitment = vm.parseJsonBytes32(j, ".query_commitment");
        c.id = _ask(requester, c.p);
        c.truth = _sparse(j, "honest");
        c.receipt = lying ? _sparse(j, "liar") : c.truth;
        _commit(c, vm.parseJsonBytes(j, lying ? ".liar.output" : ".honest.output"));
        _settleT3(c);
    }

    function _k() internal view returns (uint32) {
        uint256 k = vm.parseJsonUint(_json(), ".k");
        assertLt(k, vm.parseJsonUint(_json(), ".steps"), "the lie is inside the trace"); // checked before narrowing
        return uint32(k);
    }

    /// @dev The class with the largest int8 logit (the first, on a tie).
    function _argmax(bytes memory logits) internal pure returns (uint256 best) {
        for (uint256 i = 1; i < logits.length; ++i) {
            if (int8(uint8(logits[i])) > int8(uint8(logits[best]))) best = i;
        }
    }
}

contract Qvm2T3Test is Qvm2Fixture {
    function test_the_fixture_is_the_specifications_trace() public {
        string memory j = _json();
        Ctx memory c = _settledQvm2(false);
        Trace memory lie = _sparse(j, "liar");
        uint32 n = _steps(c.truth);
        uint32 k = _k();
        assertEq(t3.spec().initialState(c.id, c.p.queryCommitment, c.p.paramsDigest, c.p.modelRoot), c.truth.st[0]);
        assertEq(t3.spec().outputCommitmentOf(c.id, c.truth.st[n]), c.r.outputCommitment);
        // every fixture state is proven by its path against its own side's root
        uint256[] memory idx = vm.parseJsonUintArray(j, ".indices");
        for (uint256 i; i < idx.length; ++i) {
            assertTrue(_provenAt(c.truth, idx[i]), string.concat("honest state not proven at ", vm.toString(idx[i])));
            assertTrue(_provenAt(lie, idx[i]), string.concat("liar's state not proven at ", vm.toString(idx[i])));
        }
        // the two traces agree up to state k; the liar's step k is false and the honest one true
        assertEq(keccak256(lie.st[0]), keccak256(c.truth.st[0]));
        assertEq(keccak256(lie.st[k]), keccak256(c.truth.st[k]), "agrees before the lie");
        assertTrue(keccak256(lie.st[k + 1]) != keccak256(c.truth.st[k + 1]), "differs after the lie");
        assertTrue(t3.spec().verifyStep(k, c.truth.st[k], c.truth.st[k + 1]), "the honest step");
        assertFalse(t3.spec().verifyStep(k, lie.st[k], lie.st[k + 1]), "the false step verified");
        assertTrue(lie.root != c.truth.root);
        // the answers: the honest one is the fixture's true class, the liar's another
        bytes memory honest = vm.parseJsonBytes(j, ".honest.output");
        bytes memory liar = vm.parseJsonBytes(j, ".liar.output");
        assertEq(honest.length, _classes());
        assertEq(liar.length, _classes());
        assertEq(_argmax(honest), vm.parseJsonUint(j, ".true_class"));
        assertEq(_argmax(liar), vm.parseJsonUint(j, ".claimed_class"));
        if (_liarChangesAnswer()) assertTrue(_argmax(honest) != _argmax(liar));
    }

    function test_a_lying_receipt_is_tainted_and_its_attester_slashed() public {
        Ctx memory c = _settledQvm2(true);
        uint32 k = _k();
        assertTrue(c.receipt.root != c.truth.root);
        bytes32 claimId = _challenge(c, c.truth);
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        DisputeBisection.Claim memory f = t3.game().claimOf(claimId);
        assertEq(f.lo, k, "the game converges on the one false transition");
        assertEq(f.winner, address(t3));
        t3.settle(claimId);
        assertTrue(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), 0);
        // v20 D2/D3/D5′ and v20.1 D9: the challenger gets its 2B back; the requester is credited I + R and the held charge
        assertEq(t3.claimable(challenger), 2 * B);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "I + R from the bond, and the held charge");
        assertEq(token.balanceOf(requester), 0, "nothing is pushed to the requester");
        vm.warp(block.timestamp + WINDOW);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, c.id));
        hub.finalize(c.id);
    }

    function test_an_honest_receipt_survives_a_lying_challenger() public {
        Ctx memory c = _settledQvm2(false);
        Trace memory lie = _sparse(_json(), "liar");
        uint32 k = _k();
        assertTrue(lie.root != c.receipt.root);
        bytes32 claimId = _challenge(c, lie);
        _defend(claimId, c.receipt);
        _play(claimId, lie, c.receipt);
        DisputeBisection.Claim memory f = t3.game().claimOf(claimId);
        assertEq(f.lo, k, "the game converges where the challenger's trace leaves the receipt's");
        assertEq(f.winner, address(t3.seat()));
        t3.settle(claimId);
        assertFalse(hub.requestOf(c.id).tainted);
        assertEq(bond.bondOf(attester), STAKE);
        // the challenger gets the front back; of its own bond the attester gets the defender's share, the rest is burned
        uint256 share = (B * t3.defendBps()) / 10_000;
        assertEq(t3.claimable(challenger), B);
        assertEq(t3.claimable(attester), share);
        assertEq(t3.claimable(CifTypes.BURN_ADDRESS), B - share);
        vm.warp(block.timestamp + WINDOW);
        hub.finalize(c.id);
    }

    function _provenAt(Trace memory t, uint256 i) internal pure returns (bool) {
        bytes32 h = _leaf(i, t.st[i]);
        for (uint256 l; l < t.paths[i].length; ++l) {
            h = _hashPair(h, t.paths[i][l]);
        }
        return h == t.root;
    }
}

contract Qvm2MidT3Test is Qvm2T3Test {
    function _vec() internal pure override returns (string memory) {
        return "../vectors/tiny-dispute-mid-RECIP.json";
    }

    function _liarChangesAnswer() internal pure override returns (bool) {
        return false; // a one-unit change in one reciprocal need not move the answer; the dispute does not depend on it
    }
}
