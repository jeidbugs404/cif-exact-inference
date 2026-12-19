// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Qvm2Harness} from "./Qvm2.t.sol";

/// @title The QVM v2 verifier against the specification author's reference.
/// @notice `vectors/qvm2-vectors-columns.json` is `vectors/qvm2-vectors.json` rearranged into one array per field,
/// both written by `qvm2/gen_qvm2_vectors.py` from `qvm2/qvm2.py`, the author's Python reference for
/// qvm2/QVM-SPEC.md (revision 7). The verifier under test was written from the specification alone (revision 5; revisions 6
/// and 7 changed wording only) by a different author, who did not see the reference or the vectors. Every decoding verdict, executed word, trap, initial state and output
/// commitment must agree; every trace step must verify; and every successor built to be wrong must be refused.
contract Qvm2VectorsTest is Test {
    string internal constant VEC = "../vectors/qvm2-vectors-columns.json";
    string internal constant SPEC = "../qvm2/QVM-SPEC.md";

    Qvm2Harness internal h;

    function setUp() public {
        h = new Qvm2Harness();
    }

    /// @dev Each test reads the file into memory: a storage copy costs far more gas than a test may use.
    function _vec() internal view returns (string memory) {
        return vm.readFile(VEC);
    }

    function test_the_vectors_are_for_the_specification_in_the_tree() public view {
        string memory j = _vec();
        assertEq(vm.parseJsonBytes32(j, ".spec_sha256"), sha256(bytes(vm.readFile(SPEC))), "vectors from another revision");
        assertEq(h.specId(), vm.parseJsonBytes32(j, ".spec_id"), "specId");
        assertEq(h.specId(), keccak256("cif19/spec/qvm/v2"), "specId text");
        assertEq(h.maxStateBytes(), 4037, "maxStateBytes");
    }

    function test_decoding_matches() public view {
        string memory j = _vec();
        bytes32[] memory w = vm.parseJsonBytes32Array(j, ".decode.word");
        bool[] memory ok = vm.parseJsonBoolArray(j, ".decode.valid");
        string[] memory why = vm.parseJsonStringArray(j, ".decode.why");
        assertEq(w.length, 177, "decode count");
        uint256 valid;
        for (uint256 i; i < w.length; ++i) {
            assertEq(h.decodes(w[i]), ok[i], string.concat("decode ", vm.toString(i), ": ", why[i]));
            if (ok[i]) ++valid;
        }
        assertGt(valid, 20, "valid words are among the vectors");
        assertLt(valid, w.length, "invalid words are among the vectors");
    }

    function test_execution_matches() public view {
        string memory j = _vec();
        bytes32[] memory w = vm.parseJsonBytes32Array(j, ".exec.word");
        bytes32[] memory a = vm.parseJsonBytes32Array(j, ".exec.a_word");
        bytes32[] memory b = vm.parseJsonBytes32Array(j, ".exec.b_word");
        bytes32[] memory c = vm.parseJsonBytes32Array(j, ".exec.c_word");
        bytes32[] memory p = vm.parseJsonBytes32Array(j, ".exec.p_word");
        bytes32[] memory r = vm.parseJsonBytes32Array(j, ".exec.result_word");
        bool[] memory t = vm.parseJsonBoolArray(j, ".exec.trap");
        string[] memory why = vm.parseJsonStringArray(j, ".exec.why");
        assertEq(w.length, 397, "exec count");
        uint256 traps;
        for (uint256 i; i < w.length; ++i) {
            string memory tag = string.concat("exec ", vm.toString(i), ": ", why[i]);
            assertTrue(h.decodes(w[i]), tag);
            (bool trapped, bytes32 out) = h.exec(w[i], a[i], b[i], c[i], p[i]);
            assertEq(trapped, t[i], tag);
            if (!t[i]) assertEq(out, r[i], tag);
            else ++traps;
        }
        assertGt(traps, 0, "traps are among the vectors");
        assertLt(traps, w.length, "results are among the vectors");
    }

    function test_initial_states_match() public view {
        string memory j = _vec();
        bytes32[] memory rid = vm.parseJsonBytes32Array(j, ".initial.request_id");
        bytes32[] memory qc = vm.parseJsonBytes32Array(j, ".initial.query_commitment");
        bytes32[] memory pd = vm.parseJsonBytes32Array(j, ".initial.params_digest");
        bytes32[] memory mr = vm.parseJsonBytes32Array(j, ".initial.model_root");
        bytes[] memory s = vm.parseJsonBytesArray(j, ".initial.state");
        assertEq(s.length, 10, "initial count");
        for (uint256 i; i < s.length; ++i) {
            assertEq(h.initialState(rid[i], qc[i], pd[i], mr[i]), s[i], string.concat("initial ", vm.toString(i)));
        }
    }

    function test_every_step_of_the_reference_traces_verifies() public view {
        string memory j = _vec();
        uint256[] memory at = vm.parseJsonUintArray(j, ".positive.index");
        bytes[] memory x = vm.parseJsonBytesArray(j, ".positive.x");
        bytes[] memory y = vm.parseJsonBytesArray(j, ".positive.y");
        string[] memory why = vm.parseJsonStringArray(j, ".positive.why");
        assertEq(x.length, 71, "positive count");
        for (uint256 i; i < x.length; ++i) {
            assertLe(at[i], type(uint32).max, "index is not a uint32");
            assertTrue(h.verifyStep(uint32(at[i]), x[i], y[i]), string.concat("positive ", vm.toString(i), ": ", why[i]));
        }
    }

    function test_the_wrong_successors_are_refused() public view {
        string memory j = _vec();
        bytes[] memory x = vm.parseJsonBytesArray(j, ".negative.x");
        bytes[] memory y = vm.parseJsonBytesArray(j, ".negative.y");
        string[] memory why = vm.parseJsonStringArray(j, ".negative.why");
        assertEq(x.length, 56, "negative count");
        for (uint256 i; i < x.length; ++i) {
            string memory tag = string.concat("negative ", vm.toString(i), ": ", why[i]);
            assertFalse(h.verifyStep(0, x[i], y[i]), tag);
            assertFalse(h.verifyStep(type(uint32).max, x[i], y[i]), tag);
        }
    }

    function test_output_commitments_match() public view {
        string memory j = _vec();
        bytes32[] memory rid = vm.parseJsonBytes32Array(j, ".output.request_id");
        bytes[] memory s = vm.parseJsonBytesArray(j, ".output.state");
        bytes32[] memory want = vm.parseJsonBytes32Array(j, ".output.commitment");
        string[] memory why = vm.parseJsonStringArray(j, ".output.why");
        assertEq(s.length, 5, "output count");
        uint256 zero;
        for (uint256 i; i < s.length; ++i) {
            assertEq(h.outputCommitmentOf(rid[i], s[i]), want[i], string.concat("output ", vm.toString(i), ": ", why[i]));
            if (want[i] == bytes32(0)) ++zero;
        }
        assertEq(zero, 4, "only the HALTED state commits to an output");
    }
}
