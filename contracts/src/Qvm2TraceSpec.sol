// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ITraceSpec} from "./ITraceSpec.sol";
import {CifTypes} from "./CifTypes.sol";

/// @title Qvm2TraceSpec: CIF-QVM v2, an exact integer machine for tier-3 traces.
/// @notice The specification is `qvm2/QVM-SPEC.md` (revision 7; this verifier was written from revision 5, and
/// revisions 6 and 7 changed wording only), sections 1 to 8; section numbers below refer to it. Memory is
/// 2^24 words of 32 bytes under a keccak Merkle root (section 3, unchanged from v1). A state is a 37-byte header
/// (status, pc, root) followed, in RUNNING and HALTED, by five slots -- the instruction word at pc and the four operand
/// words it names (a, b, c and the new parameter word p) -- each with its 24-sibling path. Given `(pc, root)` those
/// bytes are unique, so each input has exactly one accepted output, as `IStepVerifier` requires. The machine runs v1's
/// four opcodes unchanged plus thirteen v2 opcodes over a 4x64-bit lane view (section 4.5); an instruction that decodes
/// but whose arithmetic is undefined on its operands traps, and the successor is the 37-byte TRAP state (section 6).
/// @dev What it is not: no branches, so control passes to `pc + 1` and a compiled program runs straight through to its
/// HALT (a halted trace may continue in HALTED, section 6); the model image and the input must be public for anyone
/// to play the game. Every external function returns rather than reverts on any input.
contract Qvm2TraceSpec is ITraceSpec {
    uint256 internal constant DEPTH = 24;
    uint256 internal constant MEM_WORDS = 1 << 24;
    uint256 internal constant HEADER = 37;
    uint256 internal constant SLOT = 800; // a word and its 24 siblings
    uint256 internal constant LEN_INIT = 37;
    uint256 internal constant LEN_TRAP = 37;
    uint256 internal constant LEN_FAULT = 837;
    uint256 internal constant LEN_FULL = 4037; // five slots
    /// @dev v22 M1: one unit buys 1000 steps of this machine (METERED-TRACE-NOTE §5: the specification fixes `ceil`).
    uint256 internal constant STEPS_PER_UNIT = 1000;

    uint8 internal constant S_INIT = 0;
    uint8 internal constant S_RUNNING = 1;
    uint8 internal constant S_HALTED = 2;
    uint8 internal constant S_FAULT = 3;
    uint8 internal constant S_TRAP = 4;

    uint8 internal constant OP_HALT = 0x01;
    uint8 internal constant OP_COPY = 0x02;
    uint8 internal constant OP_DOT = 0x03;
    uint8 internal constant OP_REQUANT = 0x04;
    uint8 internal constant OP_WIDEN = 0x10;
    uint8 internal constant OP_NARROW = 0x11;
    uint8 internal constant OP_ADD = 0x12;
    uint8 internal constant OP_MUL = 0x13;
    uint8 internal constant OP_SHR = 0x14;
    uint8 internal constant OP_SHLV = 0x15;
    uint8 internal constant OP_CLAMP = 0x16;
    uint8 internal constant OP_RMAX = 0x17;
    uint8 internal constant OP_RSUM = 0x18;
    uint8 internal constant OP_SPLAT = 0x19;
    uint8 internal constant OP_ISQRT = 0x1A;
    uint8 internal constant OP_RECIP = 0x1B;
    uint8 internal constant OP_ADDRQ = 0x1C;

    int256 internal constant S32_MIN = -0x80000000;
    int256 internal constant S32_MAX = 0x7fffffff;
    int256 internal constant S64_MIN = -0x8000000000000000;
    int256 internal constant S64_MAX = 0x7fffffffffffffff;

    /// @dev A decoded instruction (section 4.1): `imm` holds the 15 immediate bytes, `imm[0]` in the top byte.
    struct Ins {
        uint8 op;
        uint256 a;
        uint256 b;
        uint256 c;
        uint256 p;
        uint256 imm;
    }

    /// @dev A well-formed state's header and, unless INIT or TRAP, the instruction at its pc.
    struct St {
        uint8 status;
        uint256 pc;
        bytes32 root;
        Ins ins;
    }

    // ---- ITraceSpec ------------------------------------------------------------------------------------------------

    function specId() external pure returns (bytes32) {
        return keccak256("cif19/spec/qvm/v2");
    }

    /// @notice v22 M1: one unit buys 1000 steps, so a receipt may charge at most `ceil(steps / 1000)` units.
    function stepsPerUnit() external pure returns (uint256) {
        return STEPS_PER_UNIT;
    }

    /// @notice INIT, pc 0, root `node(modelRoot, queryCommitment)`: the model image is the left half of memory and the
    /// request region the right half (section 3). `requestId` and `paramsDigest` do not affect a QVM run.
    function initialState(bytes32, bytes32 queryCommitment, bytes32, bytes32 modelRoot)
        external
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(S_INIT, uint32(0), _node(modelRoot, queryCommitment));
    }

    /// @notice The output of a HALTED state is the first `L` bytes of the word its HALT names; any other byte string,
    /// including a TRAP state, maps to zero (section 7).
    function outputCommitmentOf(bytes32 requestId, bytes calldata finalState) external pure returns (bytes32) {
        (bool ok, St memory f) = _wellFormed(finalState);
        if (!ok || f.status != S_HALTED) return bytes32(0);
        uint256 len = f.ins.imm >> 112;
        bytes memory out = finalState[HEADER + SLOT:HEADER + SLOT + len];
        return CifTypes.outputCommitment(requestId, out);
    }

    function maxStateBytes() external pure returns (uint256) {
        return LEN_FULL;
    }

    /// @notice v22 M2: a QVM v2 trace has ended in HALTED, TRAP or FAULT; INIT and RUNNING are not final, and neither is
    /// a malformed state. Section 7 makes the three absorbing, so a trace that reaches one stays in it (TRAP is a
    /// 37-byte header-only state, the others carry their instruction).
    function isFinal(bytes calldata state) external pure returns (bool) {
        (bool ok, St memory st) = _wellFormed(state);
        return ok && (st.status == S_HALTED || st.status == S_TRAP || st.status == S_FAULT);
    }

    /// @notice Section 7. `index` is not used: the machine's step does not depend on where it is in the trace.
    function verifyStep(uint32, bytes calldata stateIn, bytes calldata stateOut) external pure returns (bool) {
        (bool okIn, St memory x) = _wellFormed(stateIn);
        if (!okIn) return false;
        if (x.status == S_HALTED || x.status == S_FAULT || x.status == S_TRAP) {
            return keccak256(stateOut) == keccak256(stateIn);
        }
        if (x.status == S_INIT) return _initSucc(x, stateOut);
        return _runningSucc(stateIn, stateOut, x);
    }

    /// @dev INIT's successor is `classify(0, R)`, never INIT or TRAP (section 7).
    function _initSucc(St memory x, bytes calldata stateOut) internal pure returns (bool) {
        (bool okOut, St memory y) = _wellFormed(stateOut);
        if (!okOut) return false;
        if (y.status == S_INIT || y.status == S_TRAP) return false;
        return y.pc == 0 && y.root == x.root;
    }

    /// @dev RUNNING's successor: the TRAP state byte for byte when the instruction traps, else `classify(pc+1, R')`.
    function _runningSucc(bytes calldata stateIn, bytes calldata stateOut, St memory x) internal pure returns (bool) {
        bytes32 aWord = _word(stateIn, HEADER + SLOT);
        bytes32 bWord = _word(stateIn, HEADER + 2 * SLOT);
        bytes32 cWord = _word(stateIn, HEADER + 3 * SLOT);
        bytes32 pWord = _word(stateIn, HEADER + 4 * SLOT);
        (bool trapped, bytes32 cPrime) = _execute(x.ins, aWord, bWord, cWord, pWord);
        if (trapped) {
            if (stateOut.length != LEN_TRAP) return false;
            return uint8(stateOut[0]) == S_TRAP && uint32(bytes4(stateOut[1:5])) == uint32(x.pc)
                && bytes32(stateOut[5:HEADER]) == x.root;
        }
        bytes32 root2 = _rootOf(x.ins.c, cPrime, stateIn, HEADER + 3 * SLOT + 32);
        (bool okOut, St memory y) = _wellFormed(stateOut);
        if (!okOut) return false;
        if (y.status == S_INIT || y.status == S_TRAP) return false;
        return y.pc == (x.pc + 1) % MEM_WORDS && y.root == root2;
    }

    // ---- states (section 5) ----------------------------------------------------------------------------------------

    function _wellFormed(bytes calldata x) internal pure returns (bool, St memory st) {
        if (x.length < HEADER) return (false, st);
        st.status = uint8(x[0]);
        st.pc = uint32(bytes4(x[1:5]));
        st.root = bytes32(x[5:HEADER]);
        if (st.status > S_TRAP || st.pc >= MEM_WORDS) return (false, st);
        if (st.status == S_INIT) return (x.length == LEN_INIT && st.pc == 0, st);
        if (st.status == S_TRAP) return (x.length == LEN_TRAP, st);
        if (x.length != (st.status == S_FAULT ? LEN_FAULT : LEN_FULL)) return (false, st);
        bytes32 word = _word(x, HEADER);
        if (_rootOf(st.pc, word, x, HEADER + 32) != st.root) return (false, st);
        bool valid;
        (valid, st.ins) = _decode(word);
        if (st.status == S_FAULT) return (!valid, st);
        if (!valid) return (false, st);
        if ((st.ins.op == OP_HALT) != (st.status == S_HALTED)) return (false, st);
        if (!_proves(x, 1, st.ins.a, st.root)) return (false, st);
        if (!_proves(x, 2, st.ins.b, st.root)) return (false, st);
        if (!_proves(x, 3, st.ins.c, st.root)) return (false, st);
        if (!_proves(x, 4, st.ins.p, st.root)) return (false, st);
        return (true, st);
    }

    /// @dev Slot `k` (0 = pc, 1 = a, 2 = b, 3 = c, 4 = p) holds the word at `addr` with a path valid for `root`.
    function _proves(bytes calldata x, uint256 k, uint256 addr, bytes32 root) internal pure returns (bool) {
        uint256 off = HEADER + k * SLOT;
        return _rootOf(addr, _word(x, off), x, off + 32) == root;
    }

    function _word(bytes calldata x, uint256 off) internal pure returns (bytes32) {
        return bytes32(x[off:off + 32]);
    }

    // ---- memory (section 3) ----------------------------------------------------------------------------------------

    function _leaf(bytes32 w) internal pure returns (bytes32 h) {
        assembly ("memory-safe") {
            let p := mload(0x40)
            mstore8(p, 0x00)
            mstore(add(p, 1), w)
            h := keccak256(p, 33)
        }
    }

    function _node(bytes32 l, bytes32 r) internal pure returns (bytes32 h) {
        assembly ("memory-safe") {
            let p := mload(0x40)
            mstore8(p, 0x01)
            mstore(add(p, 1), l)
            mstore(add(p, 33), r)
            h := keccak256(p, 65)
        }
    }

    /// @dev The root a 24-sibling path at `x[pathOff ..]` gives for `word` at `addr`. The caller has checked the length.
    function _rootOf(uint256 addr, bytes32 word, bytes calldata x, uint256 pathOff) internal pure returns (bytes32 h) {
        h = _leaf(word);
        for (uint256 i; i < DEPTH; ++i) {
            bytes32 sib = bytes32(x[pathOff + 32 * i:pathOff + 32 * i + 32]);
            h = ((addr >> i) & 1) == 0 ? _node(h, sib) : _node(sib, h);
        }
    }

    // ---- decoding (section 4.2) ------------------------------------------------------------------------------------

    /// @dev Section 4.2: opcode, used addresses below 2^24, unused address fields zero, immediates in range and every
    /// unnamed immediate byte reserved (zero). `imm` is the 15 bytes `I[13..28)`; `imm[k]` sits at bit `112 - 8k`.
    function _decode(bytes32 word) internal pure returns (bool, Ins memory ins) {
        uint256 w = uint256(word);
        ins.op = uint8(w >> 248);
        ins.a = (w >> 216) & 0xffffffff;
        ins.b = (w >> 184) & 0xffffffff;
        ins.c = (w >> 152) & 0xffffffff;
        ins.p = w & 0xffffffff;
        ins.imm = (w >> 32) & ((uint256(1) << 120) - 1);
        uint256 i0 = ins.imm >> 112;
        uint256 i1 = (ins.imm >> 104) & 0xff;
        bool addrs = ins.a < MEM_WORDS && ins.c < MEM_WORDS;
        uint8 op = ins.op;
        if (op == OP_HALT) {
            return (
                ins.a < MEM_WORDS && ins.b == 0 && ins.c == 0 && ins.p == 0 && i0 >= 1 && i0 <= 32
                    && (ins.imm & ((uint256(1) << 112) - 1)) == 0,
                ins
            );
        }
        if (op == OP_COPY) {
            return (addrs && ins.b == 0 && ins.p == 0 && ins.imm == 0, ins);
        }
        if (op == OP_DOT) {
            return (
                addrs && ins.b < MEM_WORDS && ins.p == 0 && i0 <= 7 && (ins.imm & ((uint256(1) << 80) - 1)) == 0,
                ins
            );
        }
        if (op == OP_REQUANT) {
            int256 sh = int8(uint8((ins.imm >> 72) & 0xff));
            int256 lo = int8(uint8((ins.imm >> 48) & 0xff));
            int256 hi = int8(uint8((ins.imm >> 40) & 0xff));
            return (
                addrs && ins.b == 0 && ins.p == 0 && i0 <= 3 && sh >= -31 && sh <= 30 && lo <= hi
                    && (ins.imm & ((uint256(1) << 40) - 1)) == 0,
                ins
            );
        }
        if (op == OP_WIDEN || op == OP_NARROW) {
            return (
                addrs && ins.b == 0 && ins.p == 0 && i0 <= 1 && i1 % 4 == 0 && i1 <= (i0 == 0 ? 28 : 4)
                    && (ins.imm & ((uint256(1) << 104) - 1)) == 0,
                ins
            );
        }
        bool three = addrs && ins.b < MEM_WORDS;
        if (op == OP_ADD || op == OP_MUL || op == OP_SHLV) {
            return (three && ins.p == 0 && ins.imm == 0, ins);
        }
        if (op == OP_SHR || op == OP_RECIP) {
            return (
                addrs && ins.b == 0 && ins.p == 0 && i0 <= 63 && (ins.imm & ((uint256(1) << 112) - 1)) == 0, ins
            );
        }
        if (op == OP_CLAMP) {
            return (three && ins.p < MEM_WORDS && ins.imm == 0, ins);
        }
        if (op == OP_ADDRQ) {
            return (three && ins.p < MEM_WORDS && ins.imm == 0, ins);
        }
        if (op == OP_RMAX || op == OP_RSUM || op == OP_SPLAT || op == OP_ISQRT) {
            return (addrs && ins.b == 0 && ins.p == 0 && ins.imm == 0, ins);
        }
        return (false, ins);
    }

    // ---- execution (sections 4.4 to 4.6) ---------------------------------------------------------------------------

    /// @dev The word written at `c` by a decoded non-HALT instruction, and whether the step traps. HALT writes nothing
    /// and is never executed by the transition (a RUNNING state cannot hold it); it returns (false, 0) for the harness.
    function _execute(Ins memory ins, bytes32 aWord, bytes32 bWord, bytes32 cWord, bytes32 pWord)
        internal
        pure
        returns (bool trapped, bytes32 out)
    {
        uint8 op = ins.op;
        if (op == OP_COPY) return (false, aWord);
        if (op == OP_DOT) return (false, _dot(ins.imm, aWord, bWord, cWord));
        if (op == OP_REQUANT) return (false, _requant(ins.imm, aWord, cWord));
        if (op == OP_WIDEN) return (false, _widen(ins.imm, aWord));
        if (op == OP_NARROW) return _narrow(ins.imm, aWord, cWord);
        if (op == OP_ADD) return _add(aWord, bWord);
        if (op == OP_MUL) return _mul(aWord, bWord);
        if (op == OP_SHR) return (false, _shr(ins.imm, aWord));
        if (op == OP_SHLV) return _shlv(aWord, bWord);
        if (op == OP_CLAMP) return _clamp(aWord, bWord, pWord);
        if (op == OP_RMAX) return (false, _rmax(aWord, cWord));
        if (op == OP_RSUM) return _rsum(aWord, cWord);
        if (op == OP_SPLAT) return (false, _splat(aWord));
        if (op == OP_ISQRT) return _isqrtWord(aWord);
        if (op == OP_RECIP) return _recip(ins.imm, aWord);
        if (op == OP_ADDRQ) return _addrq(aWord, bWord, pWord);
        return (false, bytes32(0));
    }

    // ---- lanes (section 2) -----------------------------------------------------------------------------------------

    function _i8(bytes32 w, uint256 k) internal pure returns (int256) {
        return int256(int8(uint8(w[k])));
    }

    function _i32(bytes32 w, uint256 j) internal pure returns (int256) {
        return int256(int32(uint32(uint256(w) >> (224 - 32 * j))));
    }

    function _i64(bytes32 w, uint256 j) internal pure returns (int256) {
        return int256(int64(uint64(uint256(w) >> (192 - 64 * j))));
    }

    function _word64(int256 v0, int256 v1, int256 v2, int256 v3) internal pure returns (bytes32) {
        return bytes32(
            (uint256(uint64(uint256(v0))) << 192) | (uint256(uint64(uint256(v1))) << 128)
                | (uint256(uint64(uint256(v2))) << 64) | uint256(uint64(uint256(v3)))
        );
    }

    function _set64(bytes32 w, uint256 j, int256 v) internal pure returns (bytes32) {
        uint256 shift = 192 - 64 * j;
        uint256 mask = uint256(type(uint64).max) << shift;
        return bytes32((uint256(w) & ~mask) | (uint256(uint64(uint256(v))) << shift));
    }

    function _set32(bytes32 w, uint256 j, int256 v) internal pure returns (bytes32) {
        uint256 shift = 224 - 32 * j;
        uint256 mask = uint256(0xffffffff) << shift;
        return bytes32((uint256(w) & ~mask) | (uint256(uint32(uint256(v))) << shift));
    }

    function _set8(bytes32 w, uint256 k, int256 v) internal pure returns (bytes32) {
        uint256 shift = 248 - 8 * k;
        uint256 mask = uint256(0xff) << shift;
        return bytes32((uint256(w) & ~mask) | (uint256(uint8(uint256(v))) << shift));
    }

    // ---- v1 opcodes (section 4.5, unchanged) -----------------------------------------------------------------------

    function _dot(uint256 imm, bytes32 aWord, bytes32 bWord, bytes32 cWord) internal pure returns (bytes32) {
        uint256 lane = imm >> 112;
        int256 xoff = int16(uint16((imm >> 96) & 0xffff));
        int256 woff = int16(uint16((imm >> 80) & 0xffff));
        int256 s;
        for (uint256 k; k < 32; ++k) {
            s += (_i8(aWord, k) + xoff) * (_i8(bWord, k) + woff);
        }
        return _set32(cWord, lane, _wrap32(_i32(cWord, lane) + s));
    }

    function _requant(uint256 imm, bytes32 aWord, bytes32 cWord) internal pure returns (bytes32) {
        uint256 blk = imm >> 112;
        int256 m = int32(uint32((imm >> 80) & 0xffffffff));
        int256 sh = int8(uint8((imm >> 72) & 0xff));
        int256 zp = int16(uint16((imm >> 56) & 0xffff));
        int256 lo = int8(uint8((imm >> 48) & 0xff));
        int256 hi = int8(uint8((imm >> 40) & 0xff));
        for (uint256 j; j < 8; ++j) {
            int256 q = _mbqm(_i32(aWord, j), m, sh) + zp;
            if (q < lo) q = lo;
            if (q > hi) q = hi;
            cWord = _set8(cWord, 8 * blk + j, q);
        }
        return cWord;
    }

    // ---- v2 opcodes (section 4.5) ----------------------------------------------------------------------------------

    function _widen(uint256 imm, bytes32 aWord) internal pure returns (bytes32) {
        uint256 v = imm >> 112;
        uint256 st = (imm >> 104) & 0xff;
        int256[4] memory u;
        for (uint256 j; j < 4; ++j) {
            u[j] = v == 0 ? _i8(aWord, st + j) : _i32(aWord, st + j);
        }
        return _word64(u[0], u[1], u[2], u[3]);
    }

    function _narrow(uint256 imm, bytes32 aWord, bytes32 cWord) internal pure returns (bool, bytes32) {
        uint256 v = imm >> 112;
        uint256 st = (imm >> 104) & 0xff;
        int256 lo = v == 0 ? int256(-128) : S32_MIN;
        int256 hi = v == 0 ? int256(127) : S32_MAX;
        for (uint256 j; j < 4; ++j) {
            int256 x = _i64(aWord, j);
            if (x < lo || x > hi) return (true, bytes32(0));
        }
        for (uint256 j; j < 4; ++j) {
            cWord = v == 0 ? _set8(cWord, st + j, _i64(aWord, j)) : _set32(cWord, st + j, _i64(aWord, j));
        }
        return (false, cWord);
    }

    function _add(bytes32 aWord, bytes32 bWord) internal pure returns (bool, bytes32) {
        int256[4] memory r;
        for (uint256 j; j < 4; ++j) {
            r[j] = _i64(aWord, j) + _i64(bWord, j);
            if (r[j] < S64_MIN || r[j] > S64_MAX) return (true, bytes32(0));
        }
        return (false, _word64(r[0], r[1], r[2], r[3]));
    }

    function _mul(bytes32 aWord, bytes32 bWord) internal pure returns (bool, bytes32) {
        int256[4] memory r;
        for (uint256 j; j < 4; ++j) {
            r[j] = _i64(aWord, j) * _i64(bWord, j);
            if (r[j] < S64_MIN || r[j] > S64_MAX) return (true, bytes32(0));
        }
        return (false, _word64(r[0], r[1], r[2], r[3]));
    }

    function _shr(uint256 imm, bytes32 aWord) internal pure returns (bytes32) {
        uint256 k = imm >> 112;
        return _word64(_i64(aWord, 0) >> k, _i64(aWord, 1) >> k, _i64(aWord, 2) >> k, _i64(aWord, 3) >> k);
    }

    function _shlv(bytes32 aWord, bytes32 bWord) internal pure returns (bool, bytes32) {
        int256[4] memory r;
        for (uint256 j; j < 4; ++j) {
            int256 x = _i64(aWord, j);
            int256 e = _i64(bWord, j);
            if (e < 0 || e > 62) return (true, bytes32(0));
            r[j] = x * (int256(uint256(1) << uint256(e)));
            if (r[j] < S64_MIN || r[j] > S64_MAX) return (true, bytes32(0));
        }
        return (false, _word64(r[0], r[1], r[2], r[3]));
    }

    function _clamp(bytes32 aWord, bytes32 bWord, bytes32 pWord) internal pure returns (bool, bytes32) {
        int256[4] memory r;
        for (uint256 j; j < 4; ++j) {
            int256 x = _i64(aWord, j);
            int256 lo = _i64(bWord, j);
            int256 hi = _i64(pWord, j);
            if (lo > hi) return (true, bytes32(0));
            r[j] = x < lo ? lo : (x > hi ? hi : x);
        }
        return (false, _word64(r[0], r[1], r[2], r[3]));
    }

    function _rmax(bytes32 aWord, bytes32 cWord) internal pure returns (bytes32) {
        int256 m = _i64(cWord, 0);
        for (uint256 j; j < 4; ++j) {
            int256 x = _i64(aWord, j);
            if (x > m) m = x;
        }
        return _set64(cWord, 0, m);
    }

    function _rsum(bytes32 aWord, bytes32 cWord) internal pure returns (bool, bytes32) {
        int256 t = _i64(cWord, 0);
        for (uint256 j; j < 4; ++j) {
            t += _i64(aWord, j);
        }
        if (t < S64_MIN || t > S64_MAX) return (true, bytes32(0));
        return (false, _set64(cWord, 0, t));
    }

    function _splat(bytes32 aWord) internal pure returns (bytes32) {
        int256 x = _i64(aWord, 0);
        return _word64(x, x, x, x);
    }

    function _isqrtWord(bytes32 aWord) internal pure returns (bool, bytes32) {
        int256[4] memory r;
        for (uint256 j; j < 4; ++j) {
            int256 x = _i64(aWord, j);
            if (x < 0) return (true, bytes32(0));
            r[j] = int256(_isqrt(uint256(x)));
        }
        return (false, _word64(r[0], r[1], r[2], r[3]));
    }

    function _recip(uint256 imm, bytes32 aWord) internal pure returns (bool, bytes32) {
        uint256 num = uint256(1) << (imm >> 112);
        int256[4] memory r;
        for (uint256 j; j < 4; ++j) {
            int256 x = _i64(aWord, j);
            if (x <= 0) return (true, bytes32(0));
            uint256 q = num / uint256(x);
            if (q >= uint256(1) << 63) return (true, bytes32(0));
            r[j] = int256(q);
        }
        return (false, _word64(r[0], r[1], r[2], r[3]));
    }

    /// @dev ADDRQ's parameters (section 4.6), read from `P` and validated.
    struct AddrqP {
        int256 m1;
        int256 m2;
        int256 mo;
        int256 sh1;
        int256 sh2;
        int256 sho;
        uint256 ls;
        int256 o1;
        int256 o2;
        int256 oo;
        int256 lo;
        int256 hi;
    }

    function _addrqParams(bytes32 pWord) internal pure returns (bool, AddrqP memory q) {
        uint256 p = uint256(pWord);
        q.m1 = int32(uint32(p >> 224));
        q.m2 = int32(uint32(p >> 192));
        q.mo = int32(uint32(p >> 160));
        q.sh1 = int8(uint8(p >> 152));
        q.sh2 = int8(uint8(p >> 144));
        q.sho = int8(uint8(p >> 136));
        q.ls = uint8(p >> 128);
        q.o1 = int16(uint16(p >> 112));
        q.o2 = int16(uint16(p >> 96));
        q.oo = int16(uint16(p >> 80));
        q.lo = int8(uint8(p >> 72));
        q.hi = int8(uint8(p >> 64));
        if (q.sh1 < -31 || q.sh1 > 0 || q.sh2 < -31 || q.sh2 > 0 || q.sho < -31 || q.sho > 0) return (false, q);
        if (q.ls > 30 || q.lo > q.hi) return (false, q);
        if (p & ((uint256(1) << 64) - 1) != 0) return (false, q);
        return (true, q);
    }

    function _addrq(bytes32 aWord, bytes32 bWord, bytes32 pWord) internal pure returns (bool, bytes32) {
        (bool ok, AddrqP memory q) = _addrqParams(pWord);
        if (!ok) return (true, bytes32(0));
        int256 scale = int256(uint256(1) << q.ls);
        bytes32 out;
        for (uint256 k; k < 32; ++k) {
            int256 u1 = (_i8(aWord, k) + q.o1) * scale;
            if (u1 < S32_MIN || u1 > S32_MAX) return (true, bytes32(0));
            int256 u2 = (_i8(bWord, k) + q.o2) * scale;
            if (u2 < S32_MIN || u2 > S32_MAX) return (true, bytes32(0));
            int256 t = _mbqm(u1, q.m1, q.sh1) + _mbqm(u2, q.m2, q.sh2);
            if (t < S32_MIN || t > S32_MAX) return (true, bytes32(0));
            int256 v = _mbqm(t, q.mo, q.sho) + q.oo;
            if (v < S32_MIN || v > S32_MAX) return (true, bytes32(0));
            if (v < q.lo) v = q.lo;
            if (v > q.hi) v = q.hi;
            out = _set8(out, k, v);
        }
        return (false, out);
    }

    // ---- fixed point (section 4.3) ---------------------------------------------------------------------------------

    /// @dev gemmlowp's SaturatingRoundingDoublingHighMul on `s32` inputs; returns a value in `S32`.
    function _srdhm(int256 x, int256 y) internal pure returns (int256) {
        if (x == S32_MIN && y == S32_MIN) return S32_MAX;
        int256 p = x * y;
        int256 n = p >= 0 ? int256(1 << 30) : 1 - int256(1 << 30);
        return (p + n) / int256(1 << 31); // Solidity's signed division truncates toward zero
    }

    /// @dev gemmlowp's RoundingDivideByPOT for `0 <= e <= 31`: `asr(x, e)` plus one when the remainder is above half.
    function _rdbpot(int256 x, uint256 e) internal pure returns (int256) {
        int256 m = int256((uint256(1) << e) - 1);
        int256 r = x & m; // x mod 2^e, in [0, 2^e)
        int256 t = (m >> 1) + (x < 0 ? int256(1) : int256(0));
        return (x >> e) + (r > t ? int256(1) : int256(0));
    }

    /// @dev TFLite's double-rounding MultiplyByQuantizedMultiplier for `-31 <= sh <= 30`.
    function _mbqm(int256 x, int256 m, int256 sh) internal pure returns (int256) {
        uint256 l = sh > 0 ? uint256(sh) : 0;
        uint256 r = sh > 0 ? 0 : uint256(-sh);
        return _rdbpot(_srdhm(_wrap32(x * int256(uint256(1) << l)), m), r);
    }

    function _wrap32(int256 x) internal pure returns (int256) {
        return int256(int32(uint32(uint256(x))));
    }

    /// @dev `floor(sqrt(x))` for `x >= 0` (section 1); Newton from a power-of-two start not below the root.
    function _isqrt(uint256 x) internal pure returns (uint256 r) {
        if (x == 0) return 0;
        uint256 n;
        uint256 t = x;
        while (t != 0) {
            ++n;
            t >>= 1;
        }
        r = uint256(1) << ((n + 1) / 2);
        while (true) {
            uint256 nr = (r + x / r) >> 1;
            if (nr >= r) break;
            r = nr;
        }
    }
}
