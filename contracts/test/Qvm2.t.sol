// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Qvm2TraceSpec} from "../src/Qvm2TraceSpec.sol";

/// @dev The harness the brief asks for: decode a word, or decode and execute it on four operand words.
contract Qvm2Harness is Qvm2TraceSpec {
    function decodes(bytes32 w) external pure returns (bool) {
        (bool ok,) = _decode(w);
        return ok;
    }

    function exec(bytes32 w, bytes32 aWord, bytes32 bWord, bytes32 cWord, bytes32 pWord)
        external
        pure
        returns (bool trapped, bytes32 cPrime)
    {
        (bool ok, Ins memory ins) = _decode(w);
        require(ok, "undecodable instruction");
        return _execute(ins, aWord, bWord, cWord, pWord);
    }

    function fields(bytes32 w)
        external
        pure
        returns (bool ok, uint8 op, uint256 a, uint256 b, uint256 c, uint256 p, uint256 imm)
    {
        Ins memory ins;
        (ok, ins) = _decode(w);
        return (ok, ins.op, ins.a, ins.b, ins.c, ins.p, ins.imm);
    }

    function srdhm(int256 x, int256 y) external pure returns (int256) {
        return _srdhm(x, y);
    }

    function rdbpot(int256 x, uint256 e) external pure returns (int256) {
        return _rdbpot(x, e);
    }

    function mbqm(int256 x, int256 m, int256 sh) external pure returns (int256) {
        return _mbqm(x, m, sh);
    }

    function isqrt(uint256 x) external pure returns (uint256) {
        return _isqrt(x);
    }

    function leafOf(bytes32 w) external pure returns (bytes32) {
        return _leaf(w);
    }

    function rootOf(uint256 addr, bytes32 w, bytes calldata path) external pure returns (bytes32) {
        return _rootOf(addr, w, path, 0);
    }

    function wellFormed(bytes calldata x) external pure returns (bool) {
        (bool ok,) = _wellFormed(x);
        return ok;
    }

    function classify(bytes calldata x)
        external
        pure
        returns (bool ok, uint8 status, uint256 pc, bytes32 root)
    {
        (ok,) = _wellFormed(x);
        if (x.length >= 37) {
            status = uint8(x[0]);
            pc = uint32(bytes4(x[1:5]));
            root = bytes32(x[5:37]);
        }
    }
}

/// @dev Hand-derived conformance tests for QVM v2 (specification sections 1 to 8), plus a complete short program whose
/// trace this test builds and its own Merkle tree commits.
contract Qvm2TraceSpecTest is Test {
    Qvm2Harness internal h;
    bytes32[25] internal zs; // zs[h] is the root of an all-zero subtree of height h

    uint8 internal constant S_INIT = 0;
    uint8 internal constant S_RUNNING = 1;
    uint8 internal constant S_HALTED = 2;
    uint8 internal constant S_FAULT = 3;
    uint8 internal constant S_TRAP = 4;

    int256 internal constant I64_MIN = -0x8000000000000000;
    int256 internal constant I64_MAX = 0x7fffffffffffffff;
    int256 internal constant I32_MIN = -0x80000000;
    int256 internal constant I32_MAX = 0x7fffffff;

    function setUp() public {
        h = new Qvm2Harness();
        zs[0] = _leaf(bytes32(0));
        for (uint256 i = 1; i <= 24; ++i) {
            zs[i] = _node(zs[i - 1], zs[i - 1]);
        }
    }

    // ---- words and lanes (section 2) -------------------------------------------------------------------------------

    function _w64(int256 v0, int256 v1, int256 v2, int256 v3) internal pure returns (bytes32) {
        return bytes32(
            (uint256(uint64(uint256(v0))) << 192) | (uint256(uint64(uint256(v1))) << 128)
                | (uint256(uint64(uint256(v2))) << 64) | uint256(uint64(uint256(v3)))
        );
    }

    function _w32(int256 v0, int256 v1, int256 v2, int256 v3, int256 v4, int256 v5, int256 v6, int256 v7)
        internal
        pure
        returns (bytes32 r)
    {
        int256[8] memory v = [v0, v1, v2, v3, v4, v5, v6, v7];
        for (uint256 j; j < 8; ++j) {
            r = bytes32((uint256(r) << 32) | uint256(uint32(uint256(v[j]))));
        }
    }

    /// @dev A word whose every byte is `v`'s low byte.
    function _rep8(int256 v) internal pure returns (bytes32) {
        return bytes32((type(uint256).max / 255) * uint8(uint256(v)));
    }

    function _lane64(bytes32 w, uint256 j) internal pure returns (int256) {
        return int256(int64(uint64(uint256(w) >> (192 - 64 * j))));
    }

    function _lane32(bytes32 w, uint256 j) internal pure returns (int256) {
        return int256(int32(uint32(uint256(w) >> (224 - 32 * j))));
    }

    function _byteAt(bytes32 w, uint256 k) internal pure returns (uint256) {
        return uint8(w[k]);
    }

    // ---- instruction words (section 4.1) ---------------------------------------------------------------------------

    function _ins(uint8 op, uint256 a, uint256 b, uint256 c, uint256 p, uint256 imm)
        internal
        pure
        returns (bytes32)
    {
        require(imm < (uint256(1) << 120), "imm too wide");
        return bytes32((uint256(op) << 248) | (a << 216) | (b << 184) | (c << 152) | (imm << 32) | p);
    }

    function _plain(uint8 op, uint256 a, uint256 b, uint256 c, uint256 p) internal pure returns (bytes32) {
        return _ins(op, a, b, c, p, 0);
    }

    function _u8i(int256 v) internal pure returns (uint256) {
        return uint8(uint256(v));
    }

    function _u16i(int256 v) internal pure returns (uint256) {
        return uint16(uint256(v));
    }

    function _u32i(int256 v) internal pure returns (uint256) {
        return uint32(uint256(v));
    }

    function _widenIns(uint256 a, uint256 c, uint256 v, uint256 st) internal pure returns (bytes32) {
        return _ins(0x10, a, 0, c, 0, (v << 112) | (st << 104));
    }

    function _narrowIns(uint256 a, uint256 c, uint256 v, uint256 st) internal pure returns (bytes32) {
        return _ins(0x11, a, 0, c, 0, (v << 112) | (st << 104));
    }

    function _shrinkIns(uint8 op, uint256 a, uint256 c, uint256 k) internal pure returns (bytes32) {
        return _ins(op, a, 0, c, 0, k << 112);
    }

    function _requantIns(
        uint256 a,
        uint256 c,
        uint256 blk,
        int256 m,
        int256 sh,
        int256 zp,
        int256 lo,
        int256 hi
    ) internal pure returns (bytes32) {
        uint256 imm = (blk << 112) | (_u32i(m) << 80) | (_u8i(sh) << 72) | (_u16i(zp) << 56)
            | (_u8i(lo) << 48) | (_u8i(hi) << 40);
        return _ins(0x04, a, 0, c, 0, imm);
    }

    function _dotIns(uint256 a, uint256 b, uint256 c, uint256 lane, int256 xoff, int256 woff)
        internal
        pure
        returns (bytes32)
    {
        return _ins(0x03, a, b, c, 0, (lane << 112) | (_u16i(xoff) << 96) | (_u16i(woff) << 80));
    }

    /// @dev ADDRQ's parameter word (section 4.6).
    function _pq(
        int256 m1,
        int256 m2,
        int256 mo,
        int256 sh1,
        int256 sh2,
        int256 sho,
        uint256 ls,
        int256 o1,
        int256 o2,
        int256 oo,
        int256 lo,
        int256 hi
    ) internal pure returns (bytes32) {
        return _pqTail(_pqHead(m1, m2, mo, sh1, sh2, sho, ls), o1, o2, oo, lo, hi);
    }

    function _pqHead(
        int256 m1,
        int256 m2,
        int256 mo,
        int256 sh1,
        int256 sh2,
        int256 sho,
        uint256 ls
    ) internal pure returns (uint256) {
        return (_u32i(m1) << 224) | (_u32i(m2) << 192) | (_u32i(mo) << 160) | (_u8i(sh1) << 152)
            | (_u8i(sh2) << 144) | (_u8i(sho) << 136) | (ls << 128);
    }

    function _pqTail(uint256 head, int256 o1, int256 o2, int256 oo, int256 lo, int256 hi)
        internal
        pure
        returns (bytes32)
    {
        return bytes32(
            head | (_u16i(o1) << 112) | (_u16i(o2) << 96) | (_u16i(oo) << 80) | (_u8i(lo) << 72)
                | (_u8i(hi) << 64)
        );
    }

    // ---- Merkle memory (section 3) ---------------------------------------------------------------------------------

    function _leaf(bytes32 w) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(uint8(0), w));
    }

    function _node(bytes32 l, bytes32 r) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(uint8(1), l, r));
    }

    uint256[] internal mAddr;
    bytes32[] internal mWord;

    function _set(uint256 addr, bytes32 w) internal {
        for (uint256 i; i < mAddr.length; ++i) {
            if (mAddr[i] == addr) {
                mWord[i] = w;
                return;
            }
        }
        mAddr.push(addr);
        mWord.push(w);
    }

    function _get(uint256 addr) internal view returns (bytes32) {
        for (uint256 i; i < mAddr.length; ++i) {
            if (mAddr[i] == addr) return mWord[i];
        }
        return bytes32(0);
    }

    function _anyIn(uint256 lo, uint256 hi) internal view returns (bool) {
        for (uint256 i; i < mAddr.length; ++i) {
            if (mAddr[i] >= lo && mAddr[i] < hi && mWord[i] != bytes32(0)) return true;
        }
        return false;
    }

    function _subtree(uint256 index, uint256 height) internal view returns (bytes32) {
        if (height == 0) return _leaf(_get(index));
        uint256 lo = index << height;
        if (!_anyIn(lo, lo + (uint256(1) << height))) return zs[height];
        return _node(_subtree(index << 1, height - 1), _subtree((index << 1) | 1, height - 1));
    }

    function _root() internal view returns (bytes32) {
        return _subtree(0, 24);
    }

    function _path(uint256 addr) internal view returns (bytes memory out) {
        out = new bytes(768);
        for (uint256 i; i < 24; ++i) {
            bytes32 sib = _subtree((addr >> i) ^ 1, i);
            assembly ("memory-safe") {
                mstore(add(add(out, 0x20), mul(i, 0x20)), sib)
            }
        }
    }

    function _slot(uint256 addr) internal view returns (bytes memory) {
        return abi.encodePacked(_get(addr), _path(addr));
    }

    // ---- states (section 5) ----------------------------------------------------------------------------------------

    function _runState(bytes32 root, uint256 pc, uint256 a, uint256 b, uint256 c, uint256 p)
        internal
        view
        returns (bytes memory)
    {
        return abi.encodePacked(
            S_RUNNING, uint32(pc), root, _slot(pc), _slot(a), _slot(b), _slot(c), _slot(p)
        );
    }

    function _haltState(bytes32 root, uint256 pc, uint256 a) internal view returns (bytes memory) {
        return abi.encodePacked(S_HALTED, uint32(pc), root, _slot(pc), _slot(a), _slot(0), _slot(0), _slot(0));
    }

    function _faultState(bytes32 root, uint256 pc) internal view returns (bytes memory) {
        return abi.encodePacked(S_FAULT, uint32(pc), root, _slot(pc));
    }

    function _trapState(uint256 pc, bytes32 root) internal pure returns (bytes memory) {
        return abi.encodePacked(S_TRAP, uint32(pc), root);
    }

    function _initState(bytes32 root) internal pure returns (bytes memory) {
        return abi.encodePacked(S_INIT, uint32(0), root);
    }

    // ---- assertions ------------------------------------------------------------------------------------------------

    function _expectTrap(bytes32 ins, bytes32 A, bytes32 B, bytes32 C, bytes32 P) internal view {
        (bool trapped,) = h.exec(ins, A, B, C, P);
        assertTrue(trapped, "expected a trap");
    }

    function _expectWord(bytes32 ins, bytes32 A, bytes32 B, bytes32 C, bytes32 P, bytes32 expected)
        internal
        view
    {
        (bool trapped, bytes32 got) = h.exec(ins, A, B, C, P);
        assertFalse(trapped, "unexpected trap");
        assertEq(got, expected, "wrong result word");
    }

    /// @dev A one-lane vector holds as a whole instruction with its operands in every lane (section 8).
    function _binRow(uint8 op, int256 x, int256 y, int256 expected) internal view {
        _expectWord(_plain(op, 1, 2, 3, 0), _w64(x, x, x, x), _w64(y, y, y, y), bytes32(0), bytes32(0), _w64(expected, expected, expected, expected));
    }

    function _binTrap(uint8 op, int256 x, int256 y) internal view {
        _expectTrap(_plain(op, 1, 2, 3, 0), _w64(x, x, x, x), _w64(y, y, y, y), bytes32(0), bytes32(0));
    }

    function _b32At(bytes memory b, uint256 off) internal pure returns (bytes32 v) {
        assembly ("memory-safe") {
            v := mload(add(add(b, 0x20), off))
        }
    }

    function _u32At(bytes memory b, uint256 off) internal pure returns (uint256 v) {
        assembly ("memory-safe") {
            v := shr(224, mload(add(add(b, 0x20), off)))
        }
    }

    function _put8(bytes32 w, uint256 k, int256 v) internal pure returns (bytes32) {
        uint256 shift = 8 * (31 - k);
        return bytes32((uint256(w) & ~(uint256(0xff) << shift)) | (uint256(uint8(uint256(v))) << shift));
    }

    function _put32(bytes32 w, uint256 j, int256 v) internal pure returns (bytes32) {
        uint256 shift = 32 * (7 - j);
        return bytes32((uint256(w) & ~(uint256(0xffffffff) << shift)) | (uint256(uint32(uint256(v))) << shift));
    }

    function _put64(bytes32 w, uint256 j, int256 v) internal pure returns (bytes32) {
        uint256 shift = 64 * (3 - j);
        return bytes32(
            (uint256(w) & ~(uint256(type(uint64).max) << shift)) | (uint256(uint64(uint256(v))) << shift)
        );
    }

    // ---- section 7: the trace-specification functions ---------------------------------------------------------------

    function testSpecId() public view {
        assertEq(h.specId(), keccak256("cif19/spec/qvm/v2"));
    }

    function testMaxStateBytes() public view {
        assertEq(h.maxStateBytes(), 4037);
    }

    function testInitialStateMatchesMemoryTree() public {
        _set(0, _plain(0x12, 100, 101, 102, 0));
        _set(100, _w64(3, 0, 0, 0));
        bytes32 modelRoot = _subtree(0, 23);
        bytes32 queryCommitment = zs[23];
        assertEq(_root(), _node(modelRoot, queryCommitment), "modelRoot||queryCommitment is the memory root");
        bytes memory s = h.initialState(bytes32(uint256(1)), queryCommitment, bytes32(0), modelRoot);
        assertEq(s.length, 37);
        assertEq(uint256(uint8(s[0])), 0);
        assertEq(_u32At(s, 1), 0);
        assertEq(_b32At(s, 5), _root());
    }

    // ---- section 4.2 decoding --------------------------------------------------------------------------------------

    function testDecodeFails() public view {
        assertFalse(h.decodes(_widenIns(1, 2, 0, 2)), "WIDEN st=2");
        assertFalse(h.decodes(_widenIns(1, 2, 1, 8)), "WIDEN v=1 st=8");
        assertFalse(h.decodes(_narrowIns(1, 2, 2, 0)), "NARROW v=2");
        assertFalse(h.decodes(_shrinkIns(0x14, 1, 2, 64)), "SHR k=64");
        assertFalse(h.decodes(_shrinkIns(0x1B, 1, 2, 64)), "RECIP k=64");
        assertFalse(h.decodes(_plain(0x12, 1, 2, 3, 1)), "ADD p=1");
        assertFalse(h.decodes(_plain(0x16, 1, 2, 3, 1 << 24)), "CLAMP p=2^24");
        assertFalse(h.decodes(_plain(0x17, 1, 1, 2, 0)), "RMAX b=1");
        assertFalse(h.decodes(_ins(0x19, 1, 0, 2, 0, 1 << 112)), "SPLAT imm[0]=1");
        assertFalse(h.decodes(_plain(0x05, 0, 0, 0, 0)), "opcode 0x05");
        assertFalse(h.decodes(_plain(0x0f, 0, 0, 0, 0)), "opcode 0x0f");
        assertFalse(h.decodes(_plain(0x1d, 0, 0, 0, 0)), "opcode 0x1d");
        assertFalse(h.decodes(_plain(0xff, 0, 0, 0, 0)), "opcode 0xff");
        assertFalse(h.decodes(_dotIns(1, 2, 3, 0, 0, 0) | bytes32(uint256(1))), "DOT with p=1");
        assertFalse(h.decodes(_plain(0x1C, 1, 2, 3, 1 << 24)), "ADDRQ p=2^24");
        // reserved immediate bytes, unused address fields, immediate ranges and boundaries
        assertFalse(h.decodes(_ins(0x01, 1, 0, 0, 0, 0)), "HALT L=0");
        assertFalse(h.decodes(_ins(0x01, 1, 0, 0, 0, 33 << 112)), "HALT L=33");
        assertFalse(h.decodes(_ins(0x01, 1, 0, 0, 0, (1 << 112) | 1)), "HALT reserved imm[1]");
        assertFalse(h.decodes(_plain(0x01, 1, 1, 0, 0)), "HALT b=1");
        assertFalse(h.decodes(_plain(0x01, 1, 0, 1, 0)), "HALT c=1");
        assertFalse(h.decodes(_plain(0x02, 1, 1, 2, 0)), "COPY b=1");
        assertFalse(h.decodes(_plain(0x02, 2 << 24, 0, 2, 0)), "COPY a=2^24");
        assertFalse(h.decodes(_ins(0x02, 1, 0, 2, 0, 1)), "COPY imm!=0");
        assertFalse(h.decodes(_dotIns(1, 2, 3, 8, 0, 0)), "DOT lane=8");
        assertFalse(h.decodes(_dotIns(1, 2, 3, 0, 0, 0) | bytes32(uint256(1) << 64)), "DOT reserved imm[5]");
        assertFalse(h.decodes(_requantIns(1, 2, 4, 0, 0, 0, 0, 0)), "REQUANT blk=4");
        assertFalse(h.decodes(_requantIns(1, 2, 0, 0, 31, 0, 0, 0)), "REQUANT sh=31");
        assertFalse(h.decodes(_requantIns(1, 2, 0, 0, -32, 0, 0, 0)), "REQUANT sh=-32");
        assertFalse(h.decodes(_requantIns(1, 2, 0, 0, 0, 0, 1, 0)), "REQUANT lo>hi");
        assertFalse(h.decodes(_requantIns(1, 2, 0, 0, 0, 0, 0, 0) | bytes32(uint256(1) << 32)), "REQUANT imm[10]");
        assertFalse(h.decodes(_widenIns(1, 2, 0, 32)), "WIDEN st=32");
        assertFalse(h.decodes(_widenIns(1, 2, 1, 8)), "WIDEN v=1 st=8");
        assertFalse(h.decodes(_widenIns(1, 2, 0, 4) | bytes32(uint256(1) << 96)), "WIDEN reserved imm[2]");
        assertFalse(h.decodes(_plain(0x12, 1, 2, 3, 0) | bytes32(uint256(1) << 40)), "ADD imm!=0");
        assertFalse(h.decodes(_shrinkIns(0x14, 1, 2, 0) | bytes32(uint256(1) << 104)), "SHR reserved imm[1]");
        assertFalse(h.decodes(_plain(0x18, 1, 0, 2, 1)), "RSUM p=1");
        assertFalse(h.decodes(_plain(0x12, 2 << 24, 2, 3, 0)), "ADD a=2^24");
        assertFalse(h.decodes(_plain(0x16, 1, 2, 3, (1 << 24) - 1) | bytes32(uint256(1) << 40)), "CLAMP imm!=0");
        assertFalse(h.decodes(_plain(0x1C, 1, 2, 3, 5) | bytes32(uint256(1) << 40)), "ADDRQ imm!=0");
    }

    function testDecodeSucceedsAllOpcodes() public view {
        assertTrue(h.decodes(_ins(0x01, 1, 0, 0, 0, 1 << 112)), "HALT");
        assertTrue(h.decodes(_plain(0x02, 1, 0, 2, 0)), "COPY");
        assertTrue(h.decodes(_dotIns(1, 2, 3, 7, -3, 7)), "DOT");
        assertTrue(h.decodes(_requantIns(1, 2, 3, -5, -31, -300, -128, 127)), "REQUANT");
        assertTrue(h.decodes(_widenIns(1, 2, 0, 28)), "WIDEN");
        assertTrue(h.decodes(_narrowIns(1, 2, 1, 4)), "NARROW");
        assertTrue(h.decodes(_plain(0x12, 1, 2, 3, 0)), "ADD");
        assertTrue(h.decodes(_plain(0x13, 1, 2, 3, 0)), "MUL");
        assertTrue(h.decodes(_shrinkIns(0x14, 1, 2, 63)), "SHR");
        assertTrue(h.decodes(_plain(0x15, 1, 2, 3, 0)), "SHLV");
        assertTrue(h.decodes(_plain(0x16, 1, 2, 3, 4)), "CLAMP");
        assertTrue(h.decodes(_plain(0x17, 1, 0, 3, 0)), "RMAX");
        assertTrue(h.decodes(_plain(0x18, 1, 0, 2, 0)), "RSUM");
        assertTrue(h.decodes(_plain(0x19, 1, 0, 2, 0)), "SPLAT");
        assertTrue(h.decodes(_plain(0x1A, 1, 0, 2, 0)), "ISQRT");
        assertTrue(h.decodes(_shrinkIns(0x1B, 1, 2, 63)), "RECIP");
        assertTrue(h.decodes(_plain(0x1C, 1, 2, 3, 5)), "ADDRQ");
        assertTrue(h.decodes(_plain(0x16, 1, 2, 3, (1 << 24) - 1)), "CLAMP p=2^24-1");
        assertTrue(h.decodes(_widenIns(1, 2, 1, 0)), "WIDEN v=1 st=0");
    }

    function testDecodeFields() public view {
        (bool ok, uint8 op, uint256 a, uint256 b, uint256 c, uint256 p, uint256 imm) =
            h.fields(_dotIns(11, 12, 13, 5, -3, 7));
        assertTrue(ok);
        assertEq(uint256(op), 3);
        assertEq(a, 11);
        assertEq(b, 12);
        assertEq(c, 13);
        assertEq(p, 0);
        assertEq(imm, (uint256(5) << 112) | (_u16i(-3) << 96) | (_u16i(7) << 80));

        (ok, op, a, b, c, p, imm) = h.fields(_requantIns(21, 22, 3, -5, -31, -300, -128, 127));
        assertTrue(ok);
        assertEq(uint256(op), 4);
        assertEq(a, 21);
        assertEq(b, 0);
        assertEq(c, 22);
        assertEq(p, 0);
        assertEq(
            imm,
            (uint256(3) << 112) | (_u32i(-5) << 80) | (_u8i(-31) << 72) | (_u16i(-300) << 56)
                | (_u8i(-128) << 48) | (uint256(127) << 40)
        );
    }

    // ---- section 4.3: fixed-point primitives -----------------------------------------------------------------------

    function testFixedPointVector() public view {
        assertEq(h.srdhm(I32_MIN, I32_MIN), I32_MAX, "SRDHM saturates");
        assertEq(h.srdhm(10, int256(2 ** 30)), 5, "SRDHM(10, 2^30)");
        assertEq(h.srdhm(-3, int256(2 ** 30)), -1, "SRDHM(-3, 2^30)");
        assertEq(h.srdhm(int256(2 ** 30), int256(2 ** 30)), int256(2 ** 29), "SRDHM(2^30, 2^30)");
        assertEq(h.rdbpot(5, 1), 3, "RDBPOT(5,1)");
        assertEq(h.rdbpot(-5, 1), -3, "RDBPOT(-5,1)");
        assertEq(h.rdbpot(4, 1), 2, "RDBPOT(4,1)");
        assertEq(h.rdbpot(-4, 1), -2, "RDBPOT(-4,1)");
        assertEq(h.rdbpot(-6, 2), -2, "RDBPOT(-6,2)");
        assertEq(h.rdbpot(-1, 31), 0, "RDBPOT(-1,31)");
        assertEq(h.rdbpot(0, 31), 0, "RDBPOT(0,31)");
        assertEq(h.mbqm(10, int256(2 ** 30), 0), 5, "MBQM(10,2^30,0)");
        assertEq(h.mbqm(10, int256(2 ** 30), 1), 10, "MBQM(10,2^30,1)");
        assertEq(h.mbqm(-2, int256(2 ** 30), 0), -1, "MBQM(-2,2^30,0)");
    }

    // ---- section 2: the lane views ----------------------------------------------------------------------------------

    function testLanesVector() public view {
        bytes32 w = bytes32(hex"fffffffffffffffe000000000000010000000000000000000000000000000000");
        assertEq(_lane64(w, 0), -2, "i64 lane 0");
        assertEq(_lane64(w, 1), 256, "i64 lane 1");
        assertEq(_lane32(w, 0), -1, "i32 lane 0");
        assertEq(_lane32(w, 1), -2, "i32 lane 1");
        assertEq(_lane32(w, 2), 0, "i32 lane 2");
        assertEq(_lane32(w, 3), 256, "i32 lane 3");
        // SHR with k = 0 returns A's four i64 lanes.
        _expectWord(_shrinkIns(0x14, 1, 2, 0), w, bytes32(0), bytes32(0), bytes32(0), _w64(-2, 256, 0, 0));
        // WIDEN v = 1, st = 0 returns the first four i32 lanes as i64 lanes.
        _expectWord(_widenIns(1, 2, 1, 0), w, bytes32(0), bytes32(0), bytes32(0), _w64(-1, -2, 0, 256));
    }

    function testWidenVector() public view {
        bytes32 a1 = bytes32(uint256(0x807fff00) << 192); // bytes 4 to 7 are 80 7f ff 00
        _expectWord(_widenIns(1, 2, 0, 4), a1, bytes32(0), bytes32(0), bytes32(0), _w64(-128, 127, -1, 0));
        bytes32 a2 = _w32(0, 0, 0, 0, I32_MIN, I32_MAX, -1, 5);
        _expectWord(_widenIns(1, 2, 1, 4), a2, bytes32(0), bytes32(0), bytes32(0), _w64(I32_MIN, I32_MAX, -1, 5));
    }

    function testNarrowVector() public view {
        bytes32 c = _rep8(0xAA);
        bytes32 expected = _put8(_put8(_put8(_put8(c, 28, 5), 29, -1), 30, 0), 31, 1);
        _expectWord(_narrowIns(1, 2, 0, 28), _w64(5, -1, 0, 1), bytes32(0), c, bytes32(0), expected);

        bytes32 expected2 = _put32(_put32(_put32(_put32(c, 4, 1), 5, -2), 6, 3), 7, -4);
        _expectWord(_narrowIns(1, 2, 1, 4), _w64(1, -2, 3, -4), bytes32(0), c, bytes32(0), expected2);

        _expectTrap(_narrowIns(1, 2, 0, 0), _w64(127, -128, 128, 0), bytes32(0), c, bytes32(0));
        _expectTrap(_narrowIns(1, 2, 0, 0), _w64(-129, 0, 0, 0), bytes32(0), c, bytes32(0));
        _expectTrap(_narrowIns(1, 2, 1, 0), _w64(int256(2 ** 31), 0, 0, 0), bytes32(0), c, bytes32(0));
        _expectTrap(_narrowIns(1, 2, 1, 0), _w64(-int256(2 ** 31) - 1, 0, 0, 0), bytes32(0), c, bytes32(0));
        // the extremes are in range for v = 1 and write int32 lanes 4 to 7
        bytes32 expected3 = _put32(_put32(_put32(_put32(c, 4, I32_MAX), 5, I32_MIN), 6, 0), 7, 0);
        _expectWord(_narrowIns(1, 2, 1, 4), _w64(I32_MAX, I32_MIN, 0, 0), bytes32(0), c, bytes32(0), expected3);
    }

    // ---- section 4.5: the lane table --------------------------------------------------------------------------------

    function testAddMulVector() public view {
        _binRow(0x12, 3, -5, -2);
        _binTrap(0x12, I64_MAX, 1);
        _binTrap(0x12, I64_MIN, -1);
        _binRow(0x13, -3, 5, -15);
        _binRow(0x13, int256(2 ** 32), -int256(2 ** 31), I64_MIN);
        _binTrap(0x13, int256(2 ** 32), int256(2 ** 31));
        _binRow(0x13, int256(2 ** 32), I32_MAX, int256(2 ** 63) - int256(2 ** 32));
        _binTrap(0x13, I64_MIN, -1);
        // a whole-word instruction traps if any lane traps
        _expectTrap(_plain(0x12, 1, 2, 3, 0), _w64(0, 0, 0, I64_MAX), _w64(0, 0, 0, 1), bytes32(0), bytes32(0));
    }

    function testShrVector() public view {
        _expectWord(_shrinkIns(0x14, 1, 2, 1), _w64(-5, -5, -5, -5), bytes32(0), bytes32(0), bytes32(0), _w64(-3, -3, -3, -3));
        _expectWord(_shrinkIns(0x14, 1, 2, 1), _w64(5, 5, 5, 5), bytes32(0), bytes32(0), bytes32(0), _w64(2, 2, 2, 2));
        _expectWord(_shrinkIns(0x14, 1, 2, 63), _w64(-1, -1, -1, -1), bytes32(0), bytes32(0), bytes32(0), _w64(-1, -1, -1, -1));
        _expectWord(_shrinkIns(0x14, 1, 2, 63), _w64(I64_MAX, I64_MAX, I64_MAX, I64_MAX), bytes32(0), bytes32(0), bytes32(0), _w64(0, 0, 0, 0));
        _expectWord(_shrinkIns(0x14, 1, 2, 0), _w64(-7, -7, -7, -7), bytes32(0), bytes32(0), bytes32(0), _w64(-7, -7, -7, -7));
    }

    function testShlvVector() public view {
        _expectWord(_plain(0x15, 1, 2, 3, 0), _w64(1, 1, 1, 1), _w64(62, 62, 62, 62), bytes32(0), bytes32(0), _w64(int256(2 ** 62), int256(2 ** 62), int256(2 ** 62), int256(2 ** 62)));
        _expectWord(_plain(0x15, 1, 2, 3, 0), _w64(-2, -2, -2, -2), _w64(62, 62, 62, 62), bytes32(0), bytes32(0), _w64(I64_MIN, I64_MIN, I64_MIN, I64_MIN));
        _expectTrap(_plain(0x15, 1, 2, 3, 0), _w64(2, 2, 2, 2), _w64(62, 62, 62, 62), bytes32(0), bytes32(0));
        _expectTrap(_plain(0x15, 1, 2, 3, 0), _w64(1, 1, 1, 1), _w64(63, 63, 63, 63), bytes32(0), bytes32(0));
        _expectTrap(_plain(0x15, 1, 2, 3, 0), _w64(0, 0, 0, 0), _w64(63, 63, 63, 63), bytes32(0), bytes32(0));
        _expectTrap(_plain(0x15, 1, 2, 3, 0), _w64(0, 0, 0, 0), _w64(-1, -1, -1, -1), bytes32(0), bytes32(0));
        _expectWord(_plain(0x15, 1, 2, 3, 0), _w64(0, 0, 0, 0), _w64(62, 62, 62, 62), bytes32(0), bytes32(0), _w64(0, 0, 0, 0));
        _expectWord(_plain(0x15, 1, 2, 3, 0), _w64(-1, -1, -1, -1), _w64(62, 62, 62, 62), bytes32(0), bytes32(0), _w64(-int256(2 ** 62), -int256(2 ** 62), -int256(2 ** 62), -int256(2 ** 62)));
        _expectTrap(_plain(0x15, 1, 2, 3, 0), _w64(I64_MIN, I64_MIN, I64_MIN, I64_MIN), _w64(1, 1, 1, 1), bytes32(0), bytes32(0));
    }

    function testClampVector() public view {
        _expectWord(_plain(0x16, 1, 2, 3, 4), _w64(5, 5, 5, 5), _w64(0, 0, 0, 0), bytes32(0), _w64(1, 1, 1, 1), _w64(1, 1, 1, 1));
        _expectWord(_plain(0x16, 1, 2, 3, 4), _w64(-7, -7, -7, -7), _w64(-3, -3, -3, -3), bytes32(0), _w64(3, 3, 3, 3), _w64(-3, -3, -3, -3));
        _expectTrap(_plain(0x16, 1, 2, 3, 4), _w64(0, 0, 0, 0), _w64(2, 2, 2, 2), bytes32(0), _w64(1, 1, 1, 1));
        _expectWord(_plain(0x16, 1, 2, 3, 4), _w64(4, 4, 4, 4), _w64(4, 4, 4, 4), bytes32(0), _w64(4, 4, 4, 4), _w64(4, 4, 4, 4));
    }

    function testIsqrtVector() public view {
        _expectWord(_plain(0x1A, 1, 0, 2, 0), _w64(0, 0, 0, 0), bytes32(0), bytes32(0), bytes32(0), _w64(0, 0, 0, 0));
        _expectWord(_plain(0x1A, 1, 0, 2, 0), _w64(1, 1, 1, 1), bytes32(0), bytes32(0), bytes32(0), _w64(1, 1, 1, 1));
        _expectWord(_plain(0x1A, 1, 0, 2, 0), _w64(3, 3, 3, 3), bytes32(0), bytes32(0), bytes32(0), _w64(1, 1, 1, 1));
        _expectWord(_plain(0x1A, 1, 0, 2, 0), _w64(4, 4, 4, 4), bytes32(0), bytes32(0), bytes32(0), _w64(2, 2, 2, 2));
        _expectWord(_plain(0x1A, 1, 0, 2, 0), _w64(int256(2 ** 62), 0, 0, 0), bytes32(0), bytes32(0), bytes32(0), _w64(int256(2 ** 31), 0, 0, 0));
        _expectWord(_plain(0x1A, 1, 0, 2, 0), _w64(int256(2 ** 62) - 1, 0, 0, 0), bytes32(0), bytes32(0), bytes32(0), _w64(int256(2 ** 31) - 1, 0, 0, 0));
        _expectWord(_plain(0x1A, 1, 0, 2, 0), _w64(I64_MAX, 0, 0, 0), bytes32(0), bytes32(0), bytes32(0), _w64(3037000499, 0, 0, 0));
        _expectTrap(_plain(0x1A, 1, 0, 2, 0), _w64(-1, -1, -1, -1), bytes32(0), bytes32(0), bytes32(0));
    }

    function testRecipVector() public view {
        _expectWord(_shrinkIns(0x1B, 1, 2, 32), _w64(89, 89, 89, 89), bytes32(0), bytes32(0), bytes32(0), _w64(48258059, 48258059, 48258059, 48258059));
        _expectWord(_shrinkIns(0x1B, 1, 2, 63), _w64(2, 2, 2, 2), bytes32(0), bytes32(0), bytes32(0), _w64(int256(2 ** 62), int256(2 ** 62), int256(2 ** 62), int256(2 ** 62)));
        _expectTrap(_shrinkIns(0x1B, 1, 2, 63), _w64(1, 1, 1, 1), bytes32(0), bytes32(0), bytes32(0));
        _expectTrap(_shrinkIns(0x1B, 1, 2, 5), _w64(0, 0, 0, 0), bytes32(0), bytes32(0), bytes32(0));
        _expectTrap(_shrinkIns(0x1B, 1, 2, 5), _w64(-1, -1, -1, -1), bytes32(0), bytes32(0), bytes32(0));
        _expectWord(_shrinkIns(0x1B, 1, 2, 63), _w64(I64_MAX, I64_MAX, I64_MAX, I64_MAX), bytes32(0), bytes32(0), bytes32(0), _w64(1, 1, 1, 1));
        _expectWord(_shrinkIns(0x1B, 1, 2, 62), _w64(I64_MAX, I64_MAX, I64_MAX, I64_MAX), bytes32(0), bytes32(0), bytes32(0), _w64(0, 0, 0, 0));
        _expectWord(_shrinkIns(0x1B, 1, 2, 0), _w64(1, 1, 1, 1), bytes32(0), bytes32(0), bytes32(0), _w64(1, 1, 1, 1));
    }

    function testRmaxRsumSplatVector() public view {
        bytes32 c1 = _w64(I64_MIN, 7, 8, 9);
        _expectWord(_plain(0x17, 1, 0, 2, 0), _w64(-5, -9, -1, I64_MIN), bytes32(0), c1, bytes32(0), _w64(-1, 7, 8, 9));
        bytes32 c2 = _w64(10, 7, 8, 9);
        _expectWord(_plain(0x17, 1, 0, 2, 0), _w64(-5, -9, -1, I64_MIN), bytes32(0), c2, bytes32(0), _w64(10, 7, 8, 9));

        bytes32 c3 = _w64(I64_MAX - 3, 7, 8, 9);
        _expectWord(_plain(0x18, 1, 0, 2, 0), _w64(1, 1, 1, 0), bytes32(0), c3, bytes32(0), _w64(I64_MAX, 7, 8, 9));
        _expectTrap(_plain(0x18, 1, 0, 2, 0), _w64(1, 1, 1, 1), bytes32(0), c3, bytes32(0));
        bytes32 c4 = _w64(I64_MAX, 7, 8, 9);
        _expectWord(_plain(0x18, 1, 0, 2, 0), _w64(1, -1, 0, 0), bytes32(0), c4, bytes32(0), _w64(I64_MAX, 7, 8, 9));
        bytes32 c5 = _w64(I64_MIN, 7, 8, 9);
        _expectTrap(_plain(0x18, 1, 0, 2, 0), _w64(-1, 0, 0, 0), bytes32(0), c5, bytes32(0));
        _expectWord(_plain(0x18, 1, 0, 2, 0), _w64(0, 0, 0, 0), bytes32(0), c5, bytes32(0), _w64(I64_MIN, 7, 8, 9));

        _expectWord(_plain(0x19, 1, 0, 2, 0), _w64(-7, 1, 2, 3), bytes32(0), bytes32(0), bytes32(0), _w64(-7, -7, -7, -7));
    }

    // ---- section 4.5 and 4.6: ADDRQ ---------------------------------------------------------------------------------

    function _baseP() internal pure returns (bytes32) {
        return _pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, 0, 0, 0, 0, 0, -128, 127);
    }

    function _addrqRow(bytes32 P, int256 aByte, int256 bByte, int256 expected) internal view {
        _expectWord(_plain(0x1C, 1, 2, 3, 4), _rep8(aByte), _rep8(bByte), bytes32(0), P, _rep8(expected));
    }

    function _addrqTrap(bytes32 P, int256 aByte, int256 bByte) internal view {
        _expectTrap(_plain(0x1C, 1, 2, 3, 4), _rep8(aByte), _rep8(bByte), bytes32(0), P);
    }

    function testAddrqVector() public view {
        bytes32 p = _baseP();
        _addrqRow(p, 10, 6, 4);
        _addrqRow(p, 3, 3, 2);
        _addrqRow(p, -3, -3, -1);
        _addrqRow(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, 0, 0, 0, 0, 5, -128, 6), 10, 6, 6);
        _addrqRow(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, -20, 20, 1, 0, 0, -128, 127), 127, 0, 32);
        _addrqRow(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, 0, 30, 0, 0, 0, -128, 127), 1, 0, 127);
        _addrqRow(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, -31, 23, 1, 1, 0, -128, 127), 127, 127, 0);
    }

    function testAddrqInvalidParameterWordTraps() public view {
        _addrqTrap(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 1, 0, 0, 0, 0, 0, 0, -128, 127), 0, 0);
        _addrqTrap(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, -32, 0, 0, 0, 0, 0, -128, 127), 0, 0);
        _addrqTrap(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, 1, 0, 0, 0, 0, -128, 127), 0, 0);
        _addrqTrap(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, 0, 31, 0, 0, 0, -128, 127), 0, 0);
        _addrqTrap(_baseP() | bytes32(uint256(1) << 56), 0, 0);
        _addrqTrap(_baseP() | bytes32(uint256(1) << 48), 0, 0);
        _addrqTrap(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, 0, 0, 0, 0, 0, 1, 0), 0, 0);
    }

    function testAddrqRangeTraps() public view {
        _addrqTrap(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, 0, 24, 1, 0, 0, -128, 127), 127, 0);
        _addrqTrap(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, 0, 24, 0, 1, 0, -128, 127), 0, 127);
        _addrqTrap(_pq(int256(2 ** 30), int256(2 ** 30), int256(2 ** 30), 0, 0, 0, 16, -32768, 0, 0, -128, 127), -128, 0);
        _addrqTrap(_pq(I32_MAX, I32_MAX, int256(2 ** 30), 0, 0, 0, 23, 128, 128, 0, -128, 127), 127, 127);
        _addrqTrap(_pq(I32_MAX, I32_MAX, int256(2 ** 30), 0, 0, 0, 16, -32640, -32640, 0, -128, 127), -128, -128);
    }

    function testAddrqOutputOffsetVector() public view {
        bytes32 base = _pq(I32_MIN, int256(2 ** 30), I32_MAX, 0, 0, 0, 16, -32640, 0, 0, -128, 127);
        _addrqRow(base, -128, 0, 127);
        _addrqRow(_pq(I32_MIN, int256(2 ** 30), I32_MAX, 0, 0, 0, 16, -32640, 0, 1, -128, 127), -128, 0, 127);
        _addrqTrap(_pq(I32_MIN, int256(2 ** 30), I32_MAX, 0, 0, 0, 16, -32640, 0, 2, -128, 127), -128, 0);
        _addrqRow(_pq(I32_MIN, int256(2 ** 30), I32_MIN, 0, 0, 0, 16, -32640, 0, -1, -128, 127), -128, 0, -128);
        _addrqTrap(_pq(I32_MIN, int256(2 ** 30), I32_MIN, 0, 0, 0, 16, -32640, 0, -2, -128, 127), -128, 0);
        _addrqRow(_pq(I32_MIN, int256(2 ** 30), int256(2 ** 30), 0, 0, -31, 16, -32640, 0, 0, -128, 127), -128, 0, 1);
    }

    // ---- sections 5 and 6: a complete short program ----------------------------------------------------------------

    bytes32 internal constant REQ = keccak256("cif19/test/request");

    /// @dev A four-instruction program in the model image: MUL, ADD, CLAMP and a RECIP that traps.
    function _program() internal {
        _set(0, _plain(0x13, 100, 101, 102, 0)); // MUL   102 = 100 * 101
        _set(1, _plain(0x12, 102, 100, 103, 0)); // ADD   103 = 102 + 100
        _set(2, _plain(0x16, 103, 105, 104, 106)); // CLAMP 104 = clamp(103, 0, 10)
        _set(3, _shrinkIns(0x1B, 107, 108, 32)); // RECIP 108 = 2^32 / 107 (107 is zero, so it traps)
        _set(100, _w64(3, 0, 0, 0));
        _set(101, _w64(5, 0, 0, 0));
        _set(106, _w64(10, 0, 0, 0));
    }

    function _flip(bytes memory b, uint256 idx) internal pure returns (bytes memory out) {
        out = bytes.concat(b);
        out[idx] = bytes1(uint8(out[idx]) ^ 0x01);
    }

    function testFullProgramTrace() public {
        _program();
        bytes32 modelRoot = _subtree(0, 23);
        bytes32 queryCommitment = zs[23];
        bytes32 r0 = _root();
        bytes memory x0 = h.initialState(REQ, queryCommitment, bytes32(0), modelRoot);
        assertEq(_b32At(x0, 5), r0, "initial root");

        bytes memory x1 = _runState(r0, 0, 100, 101, 102, 0);
        assertEq(x1.length, 4037, "RUNNING length");
        assertTrue(h.verifyStep(0, x0, x1), "INIT -> RUNNING");

        _set(102, _w64(15, 0, 0, 0));
        bytes32 r1 = _root();
        bytes memory x2 = _runState(r1, 1, 102, 100, 103, 0);
        assertEq(x2.length, 4037);
        assertTrue(h.verifyStep(1, x1, x2), "MUL writes 15");

        _set(103, _w64(18, 0, 0, 0));
        bytes32 r2 = _root();
        bytes memory x3 = _runState(r2, 2, 103, 105, 104, 106);
        assertTrue(h.verifyStep(2, x2, x3), "ADD writes 18");

        _set(104, _w64(10, 0, 0, 0));
        bytes32 r3 = _root();
        bytes memory x4 = _runState(r3, 3, 107, 0, 108, 0);
        assertTrue(h.verifyStep(3, x3, x4), "CLAMP writes 10");

        bytes32 r4 = _root(); // a trapping step writes nothing
        bytes memory x5 = _trapState(3, r4);
        assertEq(x5.length, 37, "TRAP length");
        assertTrue(h.verifyStep(4, x4, x5), "RECIP traps");
        assertTrue(h.verifyStep(5, x5, x5), "TRAP repeats");
        assertFalse(h.verifyStep(5, x5, x4), "TRAP -> RUNNING");
        assertEq(h.outputCommitmentOf(REQ, x5), bytes32(0), "TRAP has no output commitment");
        assertEq(h.outputCommitmentOf(REQ, x4), bytes32(0), "RUNNING has no output commitment");
    }

    /// @dev The first step of the program, plus every way a successor can be wrong about it.
    function testRunningSuccessorMustBeExact() public {
        _program();
        bytes32 r0 = _root();
        bytes memory x1 = _runState(r0, 0, 100, 101, 102, 0);
        _set(102, _w64(15, 0, 0, 0));
        bytes32 r1 = _root();
        bytes memory x2 = _runState(r1, 1, 102, 100, 103, 0);
        assertTrue(h.verifyStep(1, x1, x2));

        assertFalse(h.verifyStep(1, x1, x1), "a RUNNING state is not its own successor");
        // a well-formed state at the wrong pc
        bytes memory wrongPc = _runState(r1, 2, 103, 105, 104, 106);
        assertTrue(h.wellFormed(wrongPc));
        assertFalse(h.verifyStep(1, x1, wrongPc), "wrong pc");
        // a well-formed state whose root is the root of a different memory (C' = 16 instead of 15)
        _set(102, _w64(16, 0, 0, 0));
        bytes memory wrongC = _runState(_root(), 1, 102, 100, 103, 0);
        _set(102, _w64(15, 0, 0, 0));
        assertTrue(h.wellFormed(wrongC));
        assertFalse(h.verifyStep(1, x1, wrongC), "wrong written word");
        // the right words at the right pc but the old root: its own paths do not open to it
        assertFalse(h.verifyStep(1, x1, _runState(r0, 1, 102, 100, 103, 0)), "wrong root");
        // statuses that are never a RUNNING successor
        assertFalse(h.verifyStep(1, x1, _trapState(1, r1)), "TRAP after a step that does not trap");
        assertFalse(h.verifyStep(1, x1, _initState(r1)), "INIT is never a successor");
        assertFalse(h.verifyStep(1, x1, _faultState(r1, 1)), "FAULT at a decodable word");
        assertFalse(h.verifyStep(1, x1, _haltState(r1, 1, 100)), "HALTED at an ADD word");
        // malformed successors
        assertFalse(h.verifyStep(1, x1, bytes.concat(x2, hex"00")), "one byte too long");
        bytes memory truncated = bytes.concat(x2);
        assembly ("memory-safe") {
            mstore(truncated, sub(mload(truncated), 1))
        }
        assertFalse(h.verifyStep(1, x1, truncated), "one byte too short");
        assertFalse(h.verifyStep(1, x1, _flip(x2, 37 + 800 + 32 + 7)), "corrupt slot(a) path");
        assertFalse(h.verifyStep(1, x1, _flip(x2, 37 + 4 * 800 + 32 + 100)), "corrupt slot(p) path");
        assertFalse(h.verifyStep(1, x1, _runState(r1, 1 << 24, 102, 100, 103, 0)), "pc above 2^24");
        // a malformed input is rejected whatever the successor is
        assertFalse(h.verifyStep(1, _flip(x1, 37 + 32), x2), "corrupt slot(pc) path in x");
        assertFalse(h.verifyStep(1, bytes.concat(x1, hex"00"), x2), "x one byte too long");
    }

    function testTrapSuccessorMustBeExact() public {
        _program();
        bytes memory x1 = _runState(_root(), 0, 100, 101, 102, 0);
        _set(102, _w64(15, 0, 0, 0));
        bytes memory x2 = _runState(_root(), 1, 102, 100, 103, 0);
        _set(103, _w64(18, 0, 0, 0));
        bytes memory x3 = _runState(_root(), 2, 103, 105, 104, 106);
        _set(104, _w64(10, 0, 0, 0));
        bytes32 r3 = _root();
        bytes memory x4 = _runState(r3, 3, 107, 0, 108, 0);
        bytes memory x5 = _trapState(3, r3);
        assertTrue(h.verifyStep(4, x4, x5));
        assertFalse(h.verifyStep(4, x4, _trapState(2, r3)), "TRAP at the wrong pc");
        assertFalse(h.verifyStep(4, x4, _trapState(3, bytes32(uint256(9)))), "TRAP at the wrong root");
        assertFalse(h.verifyStep(4, x4, bytes.concat(x5, hex"00")), "TRAP one byte too long");
        assertFalse(h.verifyStep(4, x4, x4), "the RUNNING state is not its successor");
        // a non-trapping instruction at the same pc must not lead to TRAP
        _set(3, _plain(0x02, 100, 0, 108, 0)); // COPY 108 = 100
        bytes32 r3c = _root();
        bytes memory x4copy = _runState(r3c, 3, 100, 0, 108, 0);
        assertTrue(h.wellFormed(x4copy));
        assertFalse(h.verifyStep(4, x4copy, _trapState(3, r3c)), "TRAP after a step that does not trap");
        // COPY writes the word at 100 to 108, so the root changes; the word at 4 is empty, so classify gives FAULT
        _set(108, _get(100));
        assertTrue(h.verifyStep(4, x4copy, _faultState(_root(), 4)), "COPY -> classify(4, R'): FAULT");
        assertFalse(h.verifyStep(4, x4copy, _faultState(r3c, 4)), "COPY -> FAULT with the root before the write");
    }

    function testHaltedStateRepeats() public {
        _set(0, _ins(0x01, 100, 0, 0, 0, 5 << 112)); // HALT a=100, L=5
        _set(100, bytes32(hex"0102030405060708000000000000000000000000000000000000000000000000"));
        bytes32 root = _root();
        bytes memory xs = _haltState(root, 0, 100);
        assertEq(xs.length, 4037, "HALTED length");
        assertTrue(h.verifyStep(0, xs, xs), "HALTED repeats");
        assertFalse(h.verifyStep(0, xs, _flip(xs, 500)), "a changed byte is not the same state");
        assertFalse(h.verifyStep(0, xs, bytes.concat(xs, hex"00")));
        assertFalse(h.verifyStep(0, xs, _trapState(0, root)));
        bytes32 expected = keccak256(abi.encode(keccak256("cif15/output"), REQ, keccak256(hex"0102030405")));
        assertEq(h.outputCommitmentOf(REQ, xs), expected, "first L bytes of A");
    }

    function testFaultStateRepeats() public {
        _set(0, _plain(0x05, 0, 0, 0, 0)); // not an opcode
        bytes32 root = _root();
        bytes memory xs = _faultState(root, 0);
        assertEq(xs.length, 837, "FAULT length");
        assertTrue(h.verifyStep(0, xs, xs), "FAULT repeats");
        assertFalse(h.verifyStep(0, xs, _flip(xs, 100)));
        assertFalse(h.verifyStep(0, xs, _runState(root, 0, 0, 0, 0, 0)), "FAULT is not RUNNING");
    }

    function testInitSuccessors() public {
        _set(0, _ins(0x01, 100, 0, 0, 0, 1 << 112)); // HALT a=100, L=1
        _set(100, _w64(1, 2, 3, 4));
        bytes32 root = _root();
        bytes memory x0 = _initState(root);
        assertEq(x0.length, 37, "INIT length");
        assertTrue(h.verifyStep(0, x0, _haltState(root, 0, 100)), "INIT -> classify(0, R)");
        assertFalse(h.verifyStep(0, x0, x0), "INIT is not its own successor");
        assertFalse(h.verifyStep(0, x0, _trapState(0, root)), "INIT -> TRAP");
        assertFalse(h.verifyStep(0, x0, _runState(root, 0, 100, 0, 0, 0)), "RUNNING at a HALT word");
        _set(101, _w64(9, 0, 0, 0));
        assertFalse(h.verifyStep(0, x0, _haltState(_root(), 0, 100)), "INIT -> a different root");
    }

    function testProgramCounterWraps() public {
        _set(0xFFFFFF, _plain(0x02, 1, 0, 2, 0)); // COPY 2 = 1, in the last request-region word
        _set(1, _w64(7, 0, 0, 0));
        bytes32 r = _root();
        bytes memory xs = _runState(r, 0xFFFFFF, 1, 0, 2, 0);
        _set(2, _w64(7, 0, 0, 0));
        bytes32 r2 = _root();
        // address 0 is empty, so classify(0, r2) is a FAULT state
        bytes memory ys = _faultState(r2, 0);
        assertTrue(h.verifyStep(0, xs, ys), "(pc + 1) mod 2^24");
        assertFalse(h.verifyStep(0, xs, _trapState(0, r2)));
        _set(0, _plain(0x02, 1, 0, 2, 0));
        assertFalse(h.verifyStep(0, xs, _faultState(_root(), 0)), "wrong root after the wrap");
    }

    function testWellFormedness() public {
        _set(0, _plain(0x13, 100, 101, 102, 0));
        _set(100, _w64(3, 0, 0, 0));
        _set(101, _w64(5, 0, 0, 0));
        bytes32 root = _root();
        bytes memory good = _runState(root, 0, 100, 101, 102, 0);
        assertTrue(h.wellFormed(good), "the built state is well-formed");
        assertFalse(h.wellFormed(abi.encodePacked(uint8(5), uint32(0), root)), "status 5");
        assertFalse(h.wellFormed(abi.encodePacked(uint8(S_INIT), uint32(1), root)), "INIT with pc 1");
        assertFalse(h.wellFormed(abi.encodePacked(uint8(S_TRAP), uint32(1), root, hex"00")), "TRAP with 38 bytes");
        assertFalse(h.wellFormed(bytes.concat(good, hex"00")), "RUNNING with 4038 bytes");
        // an instruction with a nonzero unused address field does not decode, so RUNNING is not well-formed
        _set(1, _plain(0x18, 1, 1, 2, 0)); // RSUM with b = 1
        assertFalse(h.wellFormed(_runState(_root(), 1, 1, 1, 2, 0)), "undecodable RUNNING word");
        // a HALTED state must hold HALT
        _set(2, _plain(0x02, 1, 0, 2, 0)); // COPY
        assertFalse(h.wellFormed(_haltState(_root(), 2, 1)), "HALTED at COPY");
        // a FAULT state must hold an undecodable word
        assertFalse(h.wellFormed(_faultState(_root(), 2)), "FAULT at COPY");
    }

    /// @dev Section 7 (revision 6): the verifier returns false, and never reverts, for any byte strings.
    function testFuzz_never_reverts(uint32 k, bytes calldata x, bytes calldata y) public view {
        h.verifyStep(k, x, y);
        h.outputCommitmentOf(REQ, x);
    }

    /// @dev One byte of a true RUNNING successor changed anywhere in its 4,037 bytes: refused, never a revert.
    function testFuzz_a_mutated_true_successor_is_refused(uint16 at, uint8 v) public {
        _program();
        bytes memory x1 = _runState(_root(), 0, 100, 101, 102, 0);
        _set(102, _w64(15, 0, 0, 0));
        bytes memory x2 = _runState(_root(), 1, 102, 100, 103, 0);
        assertTrue(h.verifyStep(1, x1, x2), "the true successor");
        uint256 i = uint256(at) % x2.length;
        if (uint8(x2[i]) == v) return;
        x2[i] = bytes1(v);
        assertFalse(h.verifyStep(1, x1, x2), "a changed byte");
    }

    /// @dev One byte of a true TRAP successor (37 bytes) changed: refused, never a revert.
    function testFuzz_a_mutated_trap_successor_is_refused(uint8 at, uint8 v) public {
        _program();
        _set(102, _w64(15, 0, 0, 0));
        _set(103, _w64(18, 0, 0, 0));
        _set(104, _w64(10, 0, 0, 0));
        bytes32 r = _root();
        bytes memory x4 = _runState(r, 3, 107, 0, 108, 0);
        bytes memory x5 = _trapState(3, r);
        assertTrue(h.verifyStep(4, x4, x5), "RECIP traps");
        uint256 i = uint256(at) % x5.length;
        if (uint8(x5[i]) == v) return;
        x5[i] = bytes1(v);
        assertFalse(h.verifyStep(4, x4, x5), "a changed byte");
    }
}
