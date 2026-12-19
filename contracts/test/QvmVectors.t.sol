// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {QvmTraceSpec} from "../src/QvmTraceSpec.sol";
import {QvmHarness} from "./Qvm.t.sol";

/// @title The QVM v1 verifier against the second implementation.
/// @notice `vectors/qvm-vectors.json` is written by `qvm/gen_qvm_vectors.py`, a Python implementation of QVM-SPEC.md
/// revision 5 (normative sections 1-8 unchanged from revision 2) by a different author from the verifier's, written
/// from the specification alone. Every arithmetic result, decoding verdict, initial state, output commitment and trace
/// step it produced must be the verifier's too, and every successor it built to be wrong must be refused. Its
/// empty-subtree hashes must follow section 3's recurrence; the verifier has no such constants of its own and receives
/// them as the siblings every state carries.
contract QvmVectorsTest is Test {
    string internal constant VEC = "../vectors/qvm-vectors.json";
    string internal constant SPEC = "../qvm/QVM-SPEC.md";
    bytes32 internal constant SPEC_SHA256 = 0xbc6ab6ef9c1380f8ef13d1ccb133446ed415b74ab7a8da25643691dd72b4c024;

    QvmHarness internal h;

    function setUp() public {
        h = new QvmHarness();
    }

    function _key(string memory base, uint256 i, string memory field) internal pure returns (string memory) {
        return string.concat(base, "[", vm.toString(i), "].", field);
    }

    function _lanes(int256[] memory v) internal pure returns (bytes32 w) {
        require(v.length == 32, "32 lanes");
        for (uint256 k; k < 32; ++k) {
            require(v[k] >= type(int8).min && v[k] <= type(int8).max, "lane is not an int8");
            w |= bytes32(uint256(uint8(int8(v[k])))) << (248 - 8 * k);
        }
    }

    function _dotWord(int256 xoff, int256 woff) internal pure returns (bytes32) {
        // op DOT, a = 0, b = 1, c = 2, lane 0, xoff, woff (section 4.1)
        require(xoff >= type(int16).min && xoff <= type(int16).max, "xoff is not an int16");
        require(woff >= type(int16).min && woff <= type(int16).max, "woff is not an int16");
        return bytes32(
            (uint256(3) << 248) | (uint256(1) << 184) | (uint256(2) << 152) | (uint256(uint16(int16(xoff))) << 128)
                | (uint256(uint16(int16(woff))) << 112)
        );
    }

    /// @dev Which revision the verifier implements is shown only by its agreement on the vectors (the other tests).
    function test_the_vectors_declare_the_pinned_specification_and_it_is_the_file_in_the_tree() public view {
        string memory j = vm.readFile(VEC);
        assertEq(vm.parseJsonBytes32(j, ".spec_sha256"), SPEC_SHA256, "vectors from another revision");
        assertEq(sha256(bytes(vm.readFile(SPEC))), SPEC_SHA256, "QVM-SPEC.md is not the pinned revision");
        // an ordered comparison, stricter than a set: the generator writes the file with sorted keys
        // (`gen_qvm_vectors.py`, `sort_keys=True`), so the right keys in another order fail here (review QVM-R3 F1)
        string[] memory keys = vm.parseJsonKeys(j, "$");
        string[9] memory want = ["Z", "arith", "decode", "fault", "mlp", "mlp_liar", "negative", "positive", "spec_sha256"];
        assertEq(keys.length, want.length, "top-level keys");
        for (uint256 i; i < want.length; ++i) {
            assertEq(keys[i], want[i], "top-level key");
        }
    }

    function test_arithmetic_matches_the_second_implementation() public view {
        string memory j = vm.readFile(VEC);
        uint256 n = _count(j, ".arith");
        assertEq(n, 31, "vector count");
        for (uint256 i; i < n; ++i) {
            string memory fn = vm.parseJsonString(j, _key(".arith", i, "fn"));
            bytes32 f = keccak256(bytes(fn));
            if (f == keccak256("REQUANT")) {
                // one whole instruction: the second implementation's word, operands and resulting word
                bytes32 out = h.exec(
                    vm.parseJsonBytes32(j, _key(".arith", i, "word")),
                    vm.parseJsonBytes32(j, _key(".arith", i, "a_word")),
                    bytes32(0),
                    vm.parseJsonBytes32(j, _key(".arith", i, "c_word"))
                );
                assertEq(out, vm.parseJsonBytes32(j, _key(".arith", i, "result_word")), string.concat("arith ", vm.toString(i), " REQUANT"));
                continue;
            }
            int256[] memory a = vm.parseJsonIntArray(j, _key(".arith", i, "args"));
            int256 want = vm.parseJsonInt(j, _key(".arith", i, "result"));
            int256 got;
            if (f == keccak256("SRDHM")) {
                got = h.srdhm(a[0], a[1]);
            } else if (f == keccak256("RDBPOT")) {
                got = h.rdbpot(a[0], uint256(a[1]));
            } else if (f == keccak256("MBQM")) {
                got = h.mbqm(a[0], a[1], a[2]);
            } else {
                bytes32 A = _lanes(vm.parseJsonIntArray(j, _key(".arith", i, "a_lanes")));
                bytes32 B = _lanes(vm.parseJsonIntArray(j, _key(".arith", i, "b_lanes")));
                bool lane = f == keccak256("DOT_LANE");
                require(lane || f == keccak256("DOT"), "unknown fn");
                if (lane) require(a[0] >= type(int32).min && a[0] <= type(int32).max, "lane value is not an int32");
                bytes32 C = lane ? bytes32(uint256(uint32(int32(a[0]))) << 224) : bytes32(0);
                bytes32 out = h.exec(_dotWord(lane ? int256(0) : a[0], lane ? int256(0) : a[1]), A, B, C);
                got = int256(int32(uint32(uint256(out) >> 224)));
            }
            assertEq(got, want, string.concat("arith ", vm.toString(i), " ", fn));
        }
    }

    /// @dev The 338 section 4.3 corner rows, text-derived by `qvm/gen_arith_corners.py` (which imports nothing from
    /// the reference), shipped as their own document: every `vm.parseJson*` call re-parses the whole file, so the 1 MB
    /// main vector document cannot carry them inside one test frame's gas.
    function test_arithmetic_corner_rows_match_the_second_implementation() public view {
        string memory j = vm.readFile("../vectors/qvm-arith-corners.json");
        uint256 n = _count(j, ".arith");
        assertEq(n, 338, "corner row count");
        for (uint256 i; i < n; ++i) {
            string memory fn = vm.parseJsonString(j, _key(".arith", i, "fn"));
            int256[] memory a = vm.parseJsonIntArray(j, _key(".arith", i, "args"));
            int256 want = vm.parseJsonInt(j, _key(".arith", i, "result"));
            bytes32 f = keccak256(bytes(fn));
            int256 got;
            if (f == keccak256("MBQM")) {
                require(a.length == 3, "MBQM takes 3 arguments");
                got = h.mbqm(a[0], a[1], a[2]);
            } else {
                require(f == keccak256("RDBPOT"), string.concat("unknown corner fn ", fn));
                require(a.length == 2, "RDBPOT takes 2 arguments");
                got = h.rdbpot(a[0], uint256(a[1]));
            }
            assertEq(got, want, string.concat("corner ", vm.toString(i), " ", fn));
        }
    }

    /// @dev Each test reads the vectors into memory: a storage copy would be re-read word by word on every cheatcode call.
    function _count(string memory j, string memory path) internal view returns (uint256 n) {
        while (vm.keyExistsJson(j, string.concat(path, "[", vm.toString(n), "]"))) ++n;
    }

    function test_decoding_matches_the_second_implementation() public view {
        string memory j = vm.readFile(VEC);
        uint256 n = _count(j, ".decode");
        assertEq(n, 33, "vector count");
        uint256 valid;
        for (uint256 i; i < n; ++i) {
            bytes32 w = vm.parseJsonBytes32(j, _key(".decode", i, "word"));
            bool want = vm.parseJsonBool(j, _key(".decode", i, "valid"));
            assertEq(h.decodes(w), want, vm.parseJsonString(j, _key(".decode", i, "why")));
            if (want) ++valid;
        }
        assertEq(valid, 8, "valid count");
    }

    function test_the_empty_subtree_hashes_match_section_3() public view {
        string memory j = vm.readFile(VEC);
        bytes32[] memory z = vm.parseJsonBytes32Array(j, ".Z");
        assertEq(z.length, 25, "levels 0 to 24");
        bytes32 e = keccak256(abi.encodePacked(bytes1(0x00), bytes32(0)));
        for (uint256 i; i < z.length; ++i) {
            assertEq(z[i], e, string.concat("Z", vm.toString(i)));
            e = keccak256(abi.encodePacked(bytes1(0x01), e, e));
        }
    }

    function _run(string memory j, string memory base, uint256 wrongAt) internal view {
        bytes[] memory s = vm.parseJsonBytesArray(j, string.concat(base, ".states"));
        assertEq(s.length, vm.parseJsonUint(j, string.concat(base, ".steps")) + 1, "states = steps + 1");
        for (uint256 i; i + 1 < s.length; ++i) {
            bool ok = h.verifyStep(uint32(i), s[i], s[i + 1]);
            if (i == wrongAt) assertFalse(ok, string.concat(base, ": the wrong step verified at ", vm.toString(i)));
            else assertTrue(ok, string.concat(base, ": a true step refused at ", vm.toString(i)));
        }
    }

    function test_every_step_of_the_second_implementations_runs_verifies() public view {
        string memory j = vm.readFile(VEC);
        _run(j, ".mlp", type(uint256).max);
        _run(j, ".fault", type(uint256).max);
        uint256 k = vm.parseJsonUint(j, ".mlp_liar.k");
        // bounded by the states themselves, not by the file's own step count (review QVM-R3 F2)
        assertLt(k + 1, vm.parseJsonBytesArray(j, ".mlp_liar.states").length, "the lie is inside the trace");
        _run(j, ".mlp_liar", k);
    }

    function test_the_second_implementations_wrong_successors_are_refused() public view {
        string memory j = vm.readFile(VEC);
        uint256 n = _count(j, ".negative");
        assertEq(n, 40, "vector count");
        for (uint256 i; i < n; ++i) {
            bytes memory x = vm.parseJsonBytes(j, _key(".negative", i, "x"));
            bytes memory y = vm.parseJsonBytes(j, _key(".negative", i, "y"));
            assertFalse(h.verifyStep(0, x, y), vm.parseJsonString(j, _key(".negative", i, "why")));
            assertFalse(h.verifyStep(type(uint32).max, x, y), "the index does not rescue it");
        }
        n = _count(j, ".positive");
        assertEq(n, 2, "positive count");
        for (uint256 i; i < n; ++i) {
            bytes memory px = vm.parseJsonBytes(j, _key(".positive", i, "x"));
            bytes memory py = vm.parseJsonBytes(j, _key(".positive", i, "y"));
            uint256 at = vm.parseJsonUint(j, _key(".positive", i, "index"));
            assertLe(at, type(uint32).max, "index is not a uint32");
            assertTrue(h.verifyStep(uint32(at), px, py), vm.parseJsonString(j, _key(".positive", i, "why")));
        }
    }

    function test_initial_states_and_output_commitments_match() public view {
        string memory j = vm.readFile(VEC);
        string[2] memory runs = [".mlp", ".mlp_liar"];
        for (uint256 r; r < 2; ++r) {
            string memory b = runs[r];
            bytes32 req = vm.parseJsonBytes32(j, string.concat(b, ".request_id"));
            bytes[] memory s = vm.parseJsonBytesArray(j, string.concat(b, ".states"));
            // the third argument (the parameters digest) is not part of a QVM state; the generator passes zero too
            bytes memory init = h.initialState(
                req,
                vm.parseJsonBytes32(j, string.concat(b, ".query_commitment")),
                bytes32(0),
                vm.parseJsonBytes32(j, string.concat(b, ".model_root"))
            );
            assertEq(init, s[0], string.concat(b, ": state 0"));
            assertEq(
                h.outputCommitmentOf(req, s[s.length - 1]),
                vm.parseJsonBytes32(j, string.concat(b, ".output_commitment")),
                string.concat(b, ": output commitment")
            );
        }
        bytes[] memory f = vm.parseJsonBytesArray(j, ".fault.states");
        bytes32 freq = vm.parseJsonBytes32(j, ".fault.request_id");
        assertTrue(freq != bytes32(0), "the fault run has a request id");
        assertEq(
            h.initialState(
                freq, vm.parseJsonBytes32(j, ".fault.query_commitment"), bytes32(0), vm.parseJsonBytes32(j, ".fault.model_root")
            ),
            f[0],
            ".fault: state 0"
        );
        assertEq(h.outputCommitmentOf(freq, f[f.length - 1]), bytes32(0), "a FAULT state commits to nothing (its request)");
        assertEq(h.outputCommitmentOf(bytes32(0), f[f.length - 1]), bytes32(0), "a FAULT state commits to nothing (request 0)");
    }
}
