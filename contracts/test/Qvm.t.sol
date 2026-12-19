// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {QvmTraceSpec} from "../src/QvmTraceSpec.sol";
import {CifTypes} from "../src/CifTypes.sol";

/// @dev Exposes the arithmetic and decoding of the verifier, for the hand-derived vectors of QVM-SPEC section 8.
contract QvmHarness is QvmTraceSpec {
    function srdhm(int256 x, int256 y) external pure returns (int256) {
        return _srdhm(x, y);
    }

    function rdbpot(int256 x, uint256 e) external pure returns (int256) {
        return _rdbpot(x, e);
    }

    function mbqm(int256 x, int256 m, int256 sh) external pure returns (int256) {
        return _mbqm(x, m, sh);
    }

    function decodes(bytes32 w) external pure returns (bool ok) {
        (ok,) = _decode(w);
    }

    function exec(bytes32 w, bytes32 a, bytes32 b, bytes32 c) external pure returns (bytes32) {
        (, Ins memory ins) = _decode(w);
        return _execute(ins, a, b, c);
    }
}

/// @title QVM v1 verifier tests that do not depend on any other implementation.
/// @notice Every expected word below is derived by hand from QVM-SPEC.md (revision 2, whose sections 1-8 revisions 3
/// and 4 keep); the Merkle tree is rebuilt here with `abi.encodePacked` hashing, independently of the verifier's assembly. A
/// five-state program (COPY, DOT, REQUANT, HALT) is checked step by step, then every way a successor can be wrong.
contract QvmTest is Test {
    QvmHarness q;

    uint32 constant R = 1 << 23; // first address of the request region
    uint32 constant BIAS = 100;
    uint32 constant WTS = 101;
    uint32 constant IN = R;
    uint32 constant ACC = R + 8;
    uint32 constant OUT = R + 16;
    bytes32 constant REQ = keccak256("qvm test request");

    bytes32[25] Z;

    // ---- a sparse memory, rebuilt by brute force -------------------------------------------------------------------

    struct Mem {
        uint32[] addr;
        bytes32[] word;
    }

    function setUp() public {
        q = new QvmHarness();
        Z[0] = keccak256(abi.encodePacked(bytes1(0x00), bytes32(0)));
        for (uint256 h; h < 24; ++h) {
            Z[h + 1] = keccak256(abi.encodePacked(bytes1(0x01), Z[h], Z[h]));
        }
    }

    function _get(Mem memory m, uint256 a) internal pure returns (bytes32) {
        for (uint256 i; i < m.addr.length; ++i) {
            if (m.addr[i] == a) return m.word[i];
        }
        return bytes32(0);
    }

    function _set(Mem memory m, uint32 a, bytes32 w) internal pure returns (Mem memory n) {
        uint256 len = m.addr.length;
        bool found;
        for (uint256 i; i < len; ++i) {
            if (m.addr[i] == a) found = true;
        }
        n.addr = new uint32[](found ? len : len + 1);
        n.word = new bytes32[](found ? len : len + 1);
        for (uint256 i; i < len; ++i) {
            n.addr[i] = m.addr[i];
            n.word[i] = m.addr[i] == a ? w : m.word[i];
        }
        if (!found) {
            n.addr[len] = a;
            n.word[len] = w;
        }
    }

    /// @dev The node at height `h`, position `idx`, of the memory `m`.
    function _sub(Mem memory m, uint256 h, uint256 idx) internal view returns (bytes32) {
        bool any;
        for (uint256 i; i < m.addr.length; ++i) {
            if (uint256(m.addr[i]) >> h == idx && m.word[i] != bytes32(0)) any = true;
        }
        if (!any) return Z[h];
        if (h == 0) return keccak256(abi.encodePacked(bytes1(0x00), _get(m, idx)));
        return keccak256(abi.encodePacked(bytes1(0x01), _sub(m, h - 1, 2 * idx), _sub(m, h - 1, 2 * idx + 1)));
    }

    function _root(Mem memory m) internal view returns (bytes32) {
        return _sub(m, 24, 0);
    }

    function _slot(Mem memory m, uint256 a) internal view returns (bytes memory s) {
        s = abi.encodePacked(_get(m, a));
        for (uint256 i; i < 24; ++i) {
            s = abi.encodePacked(s, _sub(m, i, (a >> i) ^ 1));
        }
    }

    function _state(uint8 status, uint32 pc, Mem memory m, uint32 a, uint32 b, uint32 c)
        internal
        view
        returns (bytes memory)
    {
        bytes memory s = abi.encodePacked(status, pc, _root(m), _slot(m, pc));
        if (status == 3) return s;
        return abi.encodePacked(s, _slot(m, a), _slot(m, b), _slot(m, c));
    }

    // ---- instruction words, byte by byte as in section 4.1 ---------------------------------------------------------

    function _ins(uint8 op, uint32 a, uint32 b, uint32 c, bytes memory imm) internal pure returns (bytes32) {
        bytes memory w = new bytes(32);
        w[0] = bytes1(op);
        for (uint256 k; k < 4; ++k) {
            w[1 + k] = bytes1(uint8(a >> (24 - 8 * k)));
            w[5 + k] = bytes1(uint8(b >> (24 - 8 * k)));
            w[9 + k] = bytes1(uint8(c >> (24 - 8 * k)));
        }
        for (uint256 k; k < imm.length; ++k) {
            w[13 + k] = imm[k];
        }
        return bytes32(w);
    }

    function _i8s(int8[] memory v) internal pure returns (bytes32) {
        bytes memory w = new bytes(32);
        for (uint256 k; k < v.length; ++k) {
            w[k] = bytes1(uint8(v[k]));
        }
        return bytes32(w);
    }

    function _i32s(int32[8] memory v) internal pure returns (bytes32) {
        bytes memory w;
        for (uint256 j; j < 8; ++j) {
            w = abi.encodePacked(w, v[j]);
        }
        return bytes32(w);
    }

    // ---- the program -----------------------------------------------------------------------------------------------

    function _halt(uint32 a, uint8 l) internal pure returns (bytes32) {
        return _ins(1, a, 0, 0, abi.encodePacked(l));
    }

    function _program() internal pure returns (bytes32[4] memory p) {
        p[0] = _ins(2, BIAS, 0, ACC, "");
        p[1] = _ins(3, IN, WTS, ACC, abi.encodePacked(uint8(0), int16(1), int16(1)));
        // REQUANT block 1, M = 2^30, shift -3, zero point 5, no activation clamp
        p[2] = _ins(4, ACC, 0, OUT, abi.encodePacked(uint8(1), int32(1 << 30), int8(-3), int16(5), int8(-128), int8(127)));
        p[3] = _halt(OUT, 16);
    }

    function _input() internal pure returns (bytes32) {
        int8[] memory x = new int8[](3);
        (x[0], x[1], x[2]) = (1, -1, 2);
        return _i8s(x);
    }

    function _weights() internal pure returns (bytes32) {
        int8[] memory w = new int8[](3);
        (w[0], w[1], w[2]) = (3, 4, -5);
        return _i8s(w);
    }

    function _bias() internal pure returns (bytes32) {
        return _i32s([int32(975), -1000, 100, type(int32).max, type(int32).min, 0, 0, 0]);
    }

    /// @dev Section 8: with xoff = woff = 1 the DOT sum is 25, so lane 0 goes 975 -> 1000.
    function _accAfterDot() internal pure returns (bytes32) {
        return _i32s([int32(1000), -1000, 100, type(int32).max, type(int32).min, 0, 0, 0]);
    }

    /// @dev REQUANT by hand, M = 2^30 (one half), shift -3 (an eighth), then + 5, clamped to int8:
    /// 1000 -> 63 + 5 = 68; -1000 -> -63 + 5 = -58; 100 -> SRDHM 50, 50/8 = 6.25 -> 6, + 5 = 11;
    /// 2^31 - 1 -> SRDHM 2^30, / 8 = 2^27 -> clamped 127; -2^31 -> -2^27 -> clamped -128; 0 -> 5.
    /// Block 1 is bytes 8..15 of the output word.
    function _outAfterRequant() internal pure returns (bytes32) {
        return bytes32(uint256(bytes32(hex"0000000000000000" hex"44c60b7f80050505")));
    }

    function _mem0() internal pure returns (Mem memory m) {
        bytes32[4] memory p = _program();
        m = _set(m, 0, p[0]);
        m = _set(m, 1, p[1]);
        m = _set(m, 2, p[2]);
        m = _set(m, 3, p[3]);
        m = _set(m, BIAS, _bias());
        m = _set(m, WTS, _weights());
        m = _set(m, IN, _input());
    }

    function _trace() internal view returns (bytes[6] memory s, Mem memory m3) {
        Mem memory m0 = _mem0();
        Mem memory m1 = _set(m0, ACC, _bias());
        Mem memory m2 = _set(m1, ACC, _accAfterDot());
        m3 = _set(m2, OUT, _outAfterRequant());
        s[0] = abi.encodePacked(uint8(0), uint32(0), _root(m0));
        s[1] = _state(1, 0, m0, BIAS, 0, ACC);
        s[2] = _state(1, 1, m1, IN, WTS, ACC);
        s[3] = _state(1, 2, m2, ACC, 0, OUT);
        s[4] = _state(2, 3, m3, OUT, 0, 0);
        s[5] = s[4];
    }

    // ---- tests -----------------------------------------------------------------------------------------------------

    function test_arithmetic_vectors_of_section_8() public view {
        int256 m31 = type(int32).min;
        int256 h = 1 << 30;
        assertEq(q.srdhm(m31, m31), type(int32).max);
        assertEq(q.srdhm(h, h), 1 << 29);
        assertEq(q.srdhm(3, h), 2);
        assertEq(q.srdhm(-3, h), -1);
        assertEq(q.srdhm(5, h), 3);
        assertEq(q.srdhm(-5, h), -2);
        assertEq(q.srdhm(m31, type(int32).max), m31 + 1);
        assertEq(q.srdhm(-1, h), 0);
        assertEq(q.srdhm(1, h), 1);
        assertEq(q.srdhm(0, 12345), 0);
        assertEq(q.rdbpot(5, 1), 3);
        assertEq(q.rdbpot(-5, 1), -3);
        assertEq(q.rdbpot(-3, 1), -2);
        assertEq(q.rdbpot(-7, 2), -2);
        assertEq(q.rdbpot(-6, 2), -2);
        assertEq(q.rdbpot(-5, 2), -1);
        assertEq(q.rdbpot(6, 2), 2);
        assertEq(q.rdbpot(-9, 0), -9);
        assertEq(q.rdbpot(type(int32).max, 31), 1);
        assertEq(q.rdbpot(m31, 31), -1);
        assertEq(q.mbqm(100, h, 0), 50);
        assertEq(q.mbqm(1000, h, -3), 63);
        assertEq(q.mbqm(-1000, h, -3), -63);
        assertEq(q.mbqm(h, h, 1), -h);
    }

    function test_dot_vectors_of_section_8() public view {
        bytes32 zero;
        // xoff, woff = (0,0), (1,0), (1,1): S = -11, -9, 25, added to lane 0 of a zero accumulator
        assertEq(q.exec(_ins(3, 1, 2, 3, abi.encodePacked(uint8(0), int16(0), int16(0))), _input(), _weights(), zero), bytes32(uint256(uint32(int32(-11))) << 224));
        assertEq(q.exec(_ins(3, 1, 2, 3, abi.encodePacked(uint8(0), int16(1), int16(0))), _input(), _weights(), zero), bytes32(uint256(uint32(int32(-9))) << 224));
        assertEq(q.exec(_ins(3, 1, 2, 3, abi.encodePacked(uint8(7), int16(1), int16(1))), _input(), _weights(), zero), bytes32(uint256(25)));
        // the accumulator wraps: 2^31 - 1 + 1 = -2^31; the other lanes are untouched
        int8[] memory one = new int8[](1);
        one[0] = 1;
        bytes32 c = _i32s([int32(7), type(int32).max, 7, 7, 7, 7, 7, 7]);
        bytes32 c2 = _i32s([int32(7), type(int32).min, 7, 7, 7, 7, 7, 7]);
        assertEq(q.exec(_ins(3, 1, 2, 3, abi.encodePacked(uint8(1), int16(0), int16(0))), _i8s(one), _i8s(one), c), c2);
    }

    function test_decode_rules() public view {
        assertTrue(q.decodes(_halt(5, 1)));
        assertTrue(q.decodes(_halt((1 << 24) - 1, 32)));
        assertFalse(q.decodes(bytes32(0)), "0x00 is no opcode");
        assertFalse(q.decodes(_ins(5, 0, 0, 0, "")), "0x05 is no opcode");
        assertFalse(q.decodes(_halt(5, 0)), "HALT L=0");
        assertFalse(q.decodes(_halt(5, 33)), "HALT L=33");
        assertFalse(q.decodes(_halt(1 << 24, 1)), "address 2^24");
        assertFalse(q.decodes(_ins(1, 5, 0, 1, abi.encodePacked(uint8(1)))), "HALT with c set");
        assertTrue(q.decodes(_ins(2, 1, 0, 2, "")));
        assertFalse(q.decodes(_ins(2, 1, 1, 2, "")), "COPY with b set");
        assertFalse(q.decodes(_ins(2, 1, 0, 2, abi.encodePacked(uint8(0), uint8(1)))), "COPY reserved byte");
        assertTrue(q.decodes(_ins(3, 1, 2, 3, abi.encodePacked(uint8(7), int16(-300), int16(300)))));
        assertFalse(q.decodes(_ins(3, 1, 2, 3, abi.encodePacked(uint8(8)))), "DOT lane 8");
        assertFalse(q.decodes(_ins(3, 1, 2, 1 << 24, "")), "DOT c = 2^24");
        bytes memory dotRes = new bytes(19);
        dotRes[18] = 0x01;
        assertFalse(q.decodes(_ins(3, 1, 2, 3, dotRes)), "DOT last reserved byte");
        assertTrue(q.decodes(_ins(4, 1, 0, 2, abi.encodePacked(uint8(3), int32(1), int8(30), int16(0), int8(-1), int8(-1)))));
        assertTrue(q.decodes(_ins(4, 1, 0, 2, abi.encodePacked(uint8(0), int32(1), int8(-31), int16(0), int8(0), int8(1)))));
        assertFalse(q.decodes(_ins(4, 1, 0, 2, abi.encodePacked(uint8(4), int32(1), int8(0), int16(0), int8(0), int8(1)))), "REQUANT block 4");
        assertFalse(q.decodes(_ins(4, 1, 0, 2, abi.encodePacked(uint8(0), int32(1), int8(31), int16(0), int8(0), int8(1)))), "shift 31");
        assertFalse(q.decodes(_ins(4, 1, 0, 2, abi.encodePacked(uint8(0), int32(1), int8(-32), int16(0), int8(0), int8(1)))), "shift -32");
        assertFalse(q.decodes(_ins(4, 1, 0, 2, abi.encodePacked(uint8(0), int32(1), int8(0), int16(0), int8(2), int8(1)))), "lo > hi");
        assertFalse(q.decodes(_ins(4, 1, 0, 2, abi.encodePacked(uint8(0), int32(1), int8(0), int16(0), int8(0), int8(1), uint8(1)))), "REQUANT reserved");
        assertFalse(q.decodes(_ins(4, 1, 7, 2, abi.encodePacked(uint8(0), int32(1), int8(0), int16(0), int8(0), int8(1)))), "REQUANT b set");
    }

    function test_initial_state_is_init_over_model_and_request_roots() public view {
        Mem memory m0 = _mem0();
        bytes32 modelRoot = _sub(m0, 23, 0);
        bytes32 queryCommitment = _sub(m0, 23, 1);
        (bytes[6] memory s,) = _trace();
        assertEq(q.initialState(REQ, queryCommitment, bytes32(uint256(1)), modelRoot), s[0]);
        assertEq(q.maxStateBytes(), 3237);
        assertEq(q.specId(), keccak256("cif18/spec/qvm/v1"));
    }

    function test_every_step_of_a_hand_built_run_verifies() public view {
        (bytes[6] memory s,) = _trace();
        for (uint32 i; i < 5; ++i) {
            assertTrue(q.verifyStep(i, s[i], s[i + 1]), "step");
            assertTrue(q.verifyStep(i + 1000, s[i], s[i + 1]), "the index is not used");
        }
        assertEq(s[1].length, 3237);
        assertEq(s[4].length, 3237);
    }

    function test_output_commitment_reads_the_halt_word() public view {
        (bytes[6] memory s,) = _trace();
        bytes memory out = abi.encodePacked(bytes16(_outAfterRequant()));
        assertEq(q.outputCommitmentOf(REQ, s[4]), CifTypes.outputCommitment(REQ, out));
        for (uint256 i; i < 4; ++i) {
            assertEq(q.outputCommitmentOf(REQ, s[i]), bytes32(0), "not halted");
        }
        bytes memory bad = bytes.concat(s[4]);
        bad[40] = bytes1(uint8(bad[40]) ^ 1);
        assertEq(q.outputCommitmentOf(REQ, bad), bytes32(0), "a malformed HALTED state");
    }

    function test_stutters_and_skips_are_refused() public view {
        (bytes[6] memory s,) = _trace();
        assertFalse(q.verifyStep(0, s[0], s[0]), "INIT accepting itself (spec revision 2)");
        assertFalse(q.verifyStep(1, s[1], s[1]), "RUNNING stutter");
        assertFalse(q.verifyStep(1, s[1], s[3]), "skip");
        assertFalse(q.verifyStep(0, s[0], s[2]), "INIT skip");
        assertFalse(q.verifyStep(4, s[4], s[3]), "HALTED going back");
        assertFalse(q.verifyStep(1, s[2], s[1]), "backwards");
    }

    function test_a_wrong_arithmetic_result_is_refused() public view {
        Mem memory m1 = _set(_mem0(), ACC, _bias());
        Mem memory wrong = _set(m1, ACC, _i32s([int32(1001), -1000, 100, type(int32).max, type(int32).min, 0, 0, 0]));
        (bytes[6] memory s,) = _trace();
        bytes memory liar = _state(1, 2, wrong, ACC, 0, OUT);
        assertTrue(q.verifyStep(2, s[2], s[3]));
        assertFalse(q.verifyStep(2, s[2], liar), "DOT off by one");
        Mem memory wrongOut = _set(_set(m1, ACC, _accAfterDot()), OUT, bytes32(uint256(bytes32(hex"0000000000000000" hex"44c60b7f80050506"))));
        assertFalse(q.verifyStep(3, s[3], _state(2, 3, wrongOut, OUT, 0, 0)), "REQUANT off by one");
    }

    function test_every_flipped_byte_of_a_successor_is_refused() public view {
        (bytes[6] memory s,) = _trace();
        // header bytes, one byte of each slot's word and of one sibling in each slot
        uint256[13] memory at = [uint256(0), 4, 5, 36, 37, 69, 836, 837, 900, 1637, 1700, 2437, 3236];
        for (uint256 i; i < at.length; ++i) {
            bytes memory y = bytes.concat(s[3]);
            y[at[i]] = bytes1(uint8(y[at[i]]) ^ 0x01);
            assertFalse(q.verifyStep(2, s[2], y), "flipped successor byte");
            assertFalse(q.verifyStep(3, y, s[4]), "flipped predecessor byte");
        }
        assertFalse(q.verifyStep(2, s[2], bytes.concat(s[3], hex"00")), "extended");
        bytes memory cut = new bytes(3236);
        for (uint256 i; i < 3236; ++i) {
            cut[i] = s[3][i];
        }
        assertFalse(q.verifyStep(2, s[2], cut), "truncated");
    }

    function test_an_invalid_instruction_faults_and_stays_faulted() public view {
        Mem memory m0 = _set(_mem0(), 1, _ins(3, IN, WTS, ACC, abi.encodePacked(uint8(8)))); // DOT lane 8
        bytes memory s1 = _state(1, 0, m0, BIAS, 0, ACC);
        Mem memory m1 = _set(m0, ACC, _bias());
        bytes memory f = _state(3, 1, m1, 0, 0, 0);
        assertEq(f.length, 837);
        assertTrue(q.verifyStep(1, s1, f), "into FAULT");
        assertTrue(q.verifyStep(2, f, f), "FAULT repeats");
        assertFalse(q.verifyStep(1, s1, _state(1, 1, m1, IN, WTS, ACC)), "an invalid word cannot be RUNNING");
        assertEq(q.outputCommitmentOf(REQ, f), bytes32(0));
        bytes memory f2 = bytes.concat(f);
        f2[0] = 0x02;
        assertFalse(q.verifyStep(2, f, f2), "FAULT to another state");
    }

    function test_malformed_headers_are_refused() public view {
        (bytes[6] memory s,) = _trace();
        assertFalse(q.verifyStep(0, hex"", s[1]));
        assertFalse(q.verifyStep(0, hex"00", s[1]));
        bytes memory initPc1 = bytes.concat(s[0]);
        initPc1[4] = 0x01;
        assertFalse(q.verifyStep(0, initPc1, s[1]), "INIT with pc 1");
        bytes memory status4 = bytes.concat(s[1]);
        status4[0] = 0x04;
        assertFalse(q.verifyStep(1, status4, s[2]), "status 4");
        bytes memory bigPc = bytes.concat(s[0]);
        bigPc[1] = 0x01;
        assertFalse(q.verifyStep(0, bigPc, s[1]), "pc >= 2^24");
    }

    /// @dev Sign extension of every signed immediate, by hand. DOT with A = (1, -1, 2), B = (3, 4, -5):
    /// xoff = -1: 0*3 + (-2)*4 + 1*(-5) + 29 * ((-1) * 0) = -13; woff = -2: 1*1 + (-1)*2 + 2*(-7) + 29 * (0 * (-2)) = -15.
    /// REQUANT with M = -2^30: SRDHM(100, -2^30) = tdiv(-101 * 2^30 + 1, 2^31) = -50, and SRDHM(0, M) = 0.
    /// REQUANT with zp = -3, M = 2^30: 100 -> 50 - 3 = 47 (0x2f); 0 -> -3 (0xfd); block 3 is bytes 24..31.
    function test_negative_immediates_are_sign_extended() public view {
        bytes32 zero;
        assertEq(q.exec(_ins(3, 1, 2, 3, abi.encodePacked(uint8(0), int16(-1), int16(0))), _input(), _weights(), zero), bytes32(uint256(uint32(int32(-13))) << 224));
        assertEq(q.exec(_ins(3, 1, 2, 3, abi.encodePacked(uint8(0), int16(0), int16(-2))), _input(), _weights(), zero), bytes32(uint256(uint32(int32(-15))) << 224));
        bytes32 acc = _i32s([int32(100), 0, 0, 0, 0, 0, 0, 0]);
        bytes32 neg = _ins(4, 1, 0, 2, abi.encodePacked(uint8(0), int32(-(1 << 30)), int8(0), int16(0), int8(-128), int8(127)));
        assertEq(q.exec(neg, acc, zero, zero), bytes32(hex"ce"));
        bytes32 ones = bytes32(hex"1111111111111111111111111111111111111111111111111111111111111111");
        bytes32 zpNeg = _ins(4, 1, 0, 2, abi.encodePacked(uint8(3), int32(1 << 30), int8(0), int16(-3), int8(-128), int8(127)));
        assertEq(q.exec(zpNeg, acc, zero, ones), bytes32(hex"1111111111111111111111111111111111111111111111112ffdfdfdfdfdfdfd"));
        // a clamp window below zero, lo = -100 and hi = -60, with M = -2^30 on lanes (100, 1000, 0, ...): -50 and 0 are
        // above hi and become -60 (0xc4); SRDHM(1000, -2^30) = -500 is below lo and becomes -100 (0x9c)
        bytes32 acc2 = _i32s([int32(100), 1000, 0, 0, 0, 0, 0, 0]);
        bytes32 win = _ins(4, 1, 0, 2, abi.encodePacked(uint8(0), int32(-(1 << 30)), int8(0), int16(0), int8(-100), int8(-60)));
        assertEq(q.exec(win, acc2, zero, zero), bytes32(hex"c49cc4c4c4c4c4c4"));
    }

    function test_the_top_reserved_byte_of_dot_is_checked() public view {
        bytes memory imm = new bytes(6);
        imm[5] = 0x01; // imm[5], the first reserved byte
        assertFalse(q.decodes(_ins(3, 1, 2, 3, imm)));
        bytes memory reqImm = new bytes(11);
        reqImm[10] = 0x01; // imm[10], the first reserved byte of REQUANT (lo = hi = 0)
        assertFalse(q.decodes(_ins(4, 1, 0, 2, reqImm)));
    }

    function test_the_status_must_match_the_instruction() public view {
        (bytes[6] memory s,) = _trace();
        bytes memory runningHalt = bytes.concat(s[4]);
        runningHalt[0] = 0x01;
        assertFalse(q.verifyStep(3, s[3], runningHalt), "RUNNING at a HALT");
        bytes memory haltedRequant = bytes.concat(s[3]);
        haltedRequant[0] = 0x02;
        assertFalse(q.verifyStep(2, s[2], haltedRequant), "HALTED at a REQUANT");
        Mem memory m1 = _set(_mem0(), ACC, _bias());
        assertFalse(q.verifyStep(1, s[1], _state(3, 1, m1, 0, 0, 0)), "FAULT over a valid instruction");
    }

    /// @dev pc 2^24 - 1 is followed by pc 0 (section 6). The last word holds COPY 5 -> 6; word 0 holds HALT 6, L = 1.
    function test_the_program_counter_wraps() public view {
        uint32 last = (1 << 24) - 1;
        Mem memory m;
        m = _set(m, last, _ins(2, 5, 0, 6, ""));
        m = _set(m, 0, _halt(6, 1));
        m = _set(m, 5, bytes32(hex"2a"));
        bytes memory x = _state(1, last, m, 5, 0, 6);
        Mem memory m2 = _set(m, 6, bytes32(hex"2a"));
        bytes memory y = _state(2, 0, m2, 6, 0, 0);
        assertTrue(q.verifyStep(0, x, y));
        assertEq(q.outputCommitmentOf(REQ, y), CifTypes.outputCommitment(REQ, hex"2a"));
    }

    /// @dev Section 7: the verifier returns rather than reverts, on any bytes.
    function testFuzz_never_reverts(bytes calldata x, bytes calldata y) public view {
        q.verifyStep(0, x, y);
        q.outputCommitmentOf(REQ, x);
    }

    function testFuzz_never_reverts_on_a_mutated_real_state(uint16 at, uint8 v) public view {
        (bytes[6] memory s,) = _trace();
        bytes memory y = bytes.concat(s[3]);
        uint256 i = uint256(at) % y.length;
        if (uint8(y[i]) == v) return;
        y[i] = bytes1(v);
        assertFalse(q.verifyStep(2, s[2], y));
    }
}
