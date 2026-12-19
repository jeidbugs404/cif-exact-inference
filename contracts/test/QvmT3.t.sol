// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {T3Fixture} from "./T3.t.sol";
import {QvmTraceSpec} from "../src/QvmTraceSpec.sol";
import {ITraceSpec} from "../src/ITraceSpec.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";

/// @title Tier 3 with a real trace specification: QVM v1 running a quantized two-layer perceptron.
/// @notice The traces are the Python reference's: the honest execution of a network and a dishonest executor's, which adds 2^20 to one DOT result and then computes faithfully from the corrupted memory, so
/// every state after the lie is internally consistent and only one transition is false. The receipts, the hub, the bond
/// contract and the dispute game are v17's, unchanged; only the trace specification differs from `T3Test`. `QvmT3Test`
/// runs the small generated network of `vectors/qvm-vectors.json`; `QvmDigitT3Test` runs the same tests on a real
/// handwritten digit through the trained optdigits classifier (`vectors/qvm-digit.json`).
abstract contract QvmFixture is T3Fixture {
    function _vec() internal pure virtual returns (string memory) {
        return "../vectors/qvm-vectors.json";
    }

    function _run() internal pure virtual returns (string memory) {
        return ".mlp";
    }

    function _liar() internal pure virtual returns (string memory) {
        return ".mlp_liar";
    }

    function _json() internal view returns (string memory) {
        return vm.readFile(_vec());
    }

    function _key(string memory run, string memory field) internal pure returns (string memory) {
        return string.concat(run, field);
    }

    function _newSpec() internal override returns (ITraceSpec) {
        return new QvmTraceSpec();
    }

    function _modelRoot() internal view override returns (bytes32) {
        return vm.parseJsonBytes32(_json(), _key(_run(), ".model_root"));
    }

    /// @dev Request, execute and settle a QVM job whose receipt commits to the honest or the lying trace.
    function _settledQvm(bool lying) internal returns (Ctx memory c) {
        string memory j = _json();
        c.p = _t3Params();
        c.p.queryCommitment = vm.parseJsonBytes32(j, _key(_run(), ".query_commitment"));
        c.id = _ask(requester, c.p);
        c.truth = _trace(vm.parseJsonBytesArray(j, _key(_run(), ".states")));
        c.receipt = lying ? _trace(vm.parseJsonBytesArray(j, _key(_liar(), ".states"))) : c.truth;
        _commit(c, vm.parseJsonBytes(j, _key(lying ? _liar() : _run(), ".output")));
        // v22 M1: the QVM specification buys 1000 steps per unit, so the receipt charges `ceil(steps / 1000)` units of
        // its own trace, not the toy fixture's 7 (which M1 refuses as `UnitsOverTrace` on a trace this short)
        c.r.units = uint32((uint256(_steps(c.receipt)) + 999) / 1000);
        _settleT3(c);
    }

    /// @dev The charge the hub holds for a settled QVM receipt: its units at the request's unit price (D3).
    function _qvmCharge(Ctx memory c) internal pure returns (uint256) {
        return uint256(c.p.unitPrice) * c.r.units;
    }

}

contract QvmT3Test is QvmFixture {
    function test_the_fixture_is_the_specifications_state_zero_and_output() public {
        Ctx memory c = _settledQvm(false);
        uint32 n = _steps(c.truth);
        assertEq(t3.spec().initialState(c.id, c.p.queryCommitment, c.p.paramsDigest, c.p.modelRoot), c.truth.st[0]);
        assertEq(t3.spec().outputCommitmentOf(c.id, c.truth.st[n]), c.r.outputCommitment);
        assertEq(c.truth.st[1].length, 3237);
        for (uint32 i; i < n; ++i) {
            assertTrue(t3.spec().verifyStep(i, c.truth.st[i], c.truth.st[i + 1]));
        }
    }

    function test_a_lying_qvm_receipt_is_tainted_and_its_attester_slashed() public {
        Ctx memory c = _settledQvm(true);
        uint256 k256 = vm.parseJsonUint(_json(), _key(_liar(), ".k"));
        assertLt(k256 + 1, c.receipt.st.length, "the lie is inside the trace"); // before narrowing (review QVM-R3 F8)
        uint32 k = uint32(k256);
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
        assertEq(t3.claimable(requester), _qvmCharge(c) + INDEMNITY + RECOVERY, "I + R from the bond, and the held charge");
        assertEq(token.balanceOf(requester), 0, "nothing is pushed to the requester");
        vm.warp(block.timestamp + WINDOW);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, c.id));
        hub.finalize(c.id);
    }

    function test_an_honest_qvm_receipt_survives_a_lying_challenger() public {
        Ctx memory c = _settledQvm(false);
        Trace memory lie = _trace(vm.parseJsonBytesArray(_json(), _key(_liar(), ".states")));
        uint256 k256 = vm.parseJsonUint(_json(), _key(_liar(), ".k"));
        assertLt(k256 + 1, lie.st.length, "the lie is inside the trace"); // before narrowing (review QVM-R3 F3)
        uint32 k = uint32(k256);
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

    /// @dev The liar's trace agrees with the honest one up to state `k`, and of its own steps exactly step `k` is false.
    function test_the_liars_trace_has_exactly_one_false_step() public view {
        string memory j = _json();
        bytes[] memory t = vm.parseJsonBytesArray(j, _key(_run(), ".states"));
        bytes[] memory lie = vm.parseJsonBytesArray(j, _key(_liar(), ".states"));
        uint256 k = vm.parseJsonUint(j, _key(_liar(), ".k"));
        assertEq(lie.length, t.length, "same length");
        assertLt(k + 1, lie.length, "the lie is inside the trace");
        for (uint256 i; i <= k; ++i) {
            assertEq(keccak256(lie[i]), keccak256(t[i]), "agrees before the lie");
        }
        assertTrue(keccak256(lie[k + 1]) != keccak256(t[k + 1]), "differs after the lie");
        for (uint256 i; i + 1 < lie.length; ++i) {
            bool ok = t3.spec().verifyStep(uint32(i), lie[i], lie[i + 1]);
            if (i == k) assertFalse(ok, "the false step verified");
            else assertTrue(ok, string.concat("a true step refused at ", vm.toString(i)));
        }
    }
}

contract QvmDigitT3Test is QvmT3Test {
    function _vec() internal pure override returns (string memory) {
        return "../vectors/qvm-digit.json";
    }

    function _run() internal pure override returns (string memory) {
        return ".digit";
    }

    function _liar() internal pure override returns (string memory) {
        return ".digit_liar";
    }
}
