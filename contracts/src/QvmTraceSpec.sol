// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ITraceSpec} from "./ITraceSpec.sol";
import {CifTypes} from "./CifTypes.sol";

/// @title QvmTraceSpec: CIF-QVM v1, an exact integer machine for tier-3 traces.
/// @notice The specification is `qvm/QVM-SPEC.md` (revision 5, whose sections 1-8 are revision 2's); section numbers
/// below refer to it. Memory is 2^24 words of 32 bytes under a keccak Merkle root. A state is a 37-byte header (status,
/// pc, root) followed by the instruction word at pc and the three operand words it names, each with its 24-sibling
/// path, so the verifier needs nothing but the two states. Given `(pc, root)` those bytes are unique, so each input has
/// exactly one accepted output, as `IStepVerifier` requires. The machine runs int8 quantized dense layers: DOT is
/// TensorFlow Lite's int8 fully-connected accumulation and REQUANT is its double-rounding
/// `MultiplyByQuantizedMultiplier` (gemmlowp's `SaturatingRoundingDoublingHighMul` and `RoundingDivideByPOT`), with
/// signed overflow defined as wrapping.
/// @dev What it is not: no softmax, normalisation or attention instructions, and no branches, so a compiled program
/// halts after as many steps as it has instructions (section 10; a halted trace may continue in HALTED); the model
/// image and the input must be public for anyone to play the game. Every function returns rather than reverts on any
/// input.
contract QvmTraceSpec is ITraceSpec {
    uint256 internal constant DEPTH = 24;
    uint256 internal constant MEM_WORDS = 1 << 24;
    uint256 internal constant HEADER = 37;
    uint256 internal constant SLOT = 800; // a word and its 24 siblings
    uint256 internal constant LEN_INIT = 37;
    uint256 internal constant LEN_FAULT = 837;
    uint256 internal constant LEN_FULL = 3237;
    /// @dev v22 M1: one unit buys 1000 steps of this machine. A′'s engine charges `steps // 1000 + 1`, one unit above
    /// `ceil(steps / 1000)` at exact multiples; the specification fixes `ceil` (METERED-TRACE-NOTE §5).
    uint256 internal constant STEPS_PER_UNIT = 1000;

    uint8 internal constant S_INIT = 0;
    uint8 internal constant S_RUNNING = 1;
    uint8 internal constant S_HALTED = 2;
    uint8 internal constant S_FAULT = 3;

    uint8 internal constant OP_HALT = 1;
    uint8 internal constant OP_COPY = 2;
    uint8 internal constant OP_DOT = 3;
    uint8 internal constant OP_REQUANT = 4;

    /// @dev A decoded instruction (section 4.1): `imm` holds the 19 immediate bytes, `imm[0]` in its top byte.
    struct Ins {
        uint8 op;
        uint256 a;
        uint256 b;
        uint256 c;
        uint256 imm;
    }

    /// @dev A well-formed state's header and, unless INIT, the instruction at its pc.
    struct St {
        uint8 status;
        uint256 pc;
        bytes32 root;
        Ins ins;
    }

    // ---- ITraceSpec ------------------------------------------------------------------------------------------------

    function specId() external pure returns (bytes32) {
        return keccak256("cif18/spec/qvm/v1");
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

    /// @notice The output of a HALTED state is the first `L` bytes of the word its HALT names; any other byte string
    /// maps to zero, which no receipt's commitment equals.
    function outputCommitmentOf(bytes32 requestId, bytes calldata finalState) external pure returns (bytes32) {
        (bool ok, St memory f) = _wellFormed(finalState);
        if (!ok || f.status != S_HALTED) return bytes32(0);
        uint256 len = f.ins.imm >> 144;
        bytes memory out = finalState[HEADER + SLOT:HEADER + SLOT + len];
        return CifTypes.outputCommitment(requestId, out);
    }

    function maxStateBytes() external pure returns (uint256) {
        return LEN_FULL;
    }

    /// @notice v22 M2: a QVM v1 trace has ended in HALTED or FAULT; every other status (INIT, RUNNING) and every
    /// malformed state is not final. Section 7 makes both absorbing, so a trace that reaches one stays in it.
    function isFinal(bytes calldata state) external pure returns (bool) {
        (bool ok, St memory st) = _wellFormed(state);
        return ok && (st.status == S_HALTED || st.status == S_FAULT);
    }

    /// @notice Section 7. `index` is not used: the machine's step does not depend on where it is in the trace.
    function verifyStep(uint32, bytes calldata stateIn, bytes calldata stateOut) external pure returns (bool) {
        (bool okIn, St memory x) = _wellFormed(stateIn);
        if (!okIn) return false;
        if (x.status == S_HALTED || x.status == S_FAULT) {
            return keccak256(stateOut) == keccak256(stateIn);
        }
        (bool okOut, St memory y) = _wellFormed(stateOut);
        // An INIT y shares (pc, root) with the state it would stand in for; it is never a successor (sections 5.2, 7).
        if (!okOut || y.status == S_INIT) return false;
        if (x.status == S_INIT) return y.pc == 0 && y.root == x.root;
        bytes32 written = _execute(
            x.ins, _word(stateIn, HEADER + SLOT), _word(stateIn, HEADER + 2 * SLOT), _word(stateIn, HEADER + 3 * SLOT)
        );
        bytes32 root2 = _rootOf(x.ins.c, written, stateIn, HEADER + 3 * SLOT + 32);
        return y.pc == (x.pc + 1) % MEM_WORDS && y.root == root2;
    }

    // ---- states (section 5) ----------------------------------------------------------------------------------------

    function _wellFormed(bytes calldata x) internal pure returns (bool, St memory st) {
        if (x.length < HEADER) return (false, st);
        st.status = uint8(x[0]);
        st.pc = uint32(bytes4(x[1:5]));
        st.root = bytes32(x[5:HEADER]);
        if (st.status > S_FAULT || st.pc >= MEM_WORDS) return (false, st);
        if (st.status == S_INIT) return (x.length == LEN_INIT && st.pc == 0, st);
        if (x.length != (st.status == S_FAULT ? LEN_FAULT : LEN_FULL)) return (false, st);
        bytes32 word = _word(x, HEADER);
        if (_rootOf(st.pc, word, x, HEADER + 32) != st.root) return (false, st);
        bool valid;
        (valid, st.ins) = _decode(word);
        if (st.status == S_FAULT) return (!valid, st);
        if (!valid || ((st.ins.op == OP_HALT) != (st.status == S_HALTED))) return (false, st);
        if (!_proves(x, 1, st.ins.a, st.root)) return (false, st);
        if (!_proves(x, 2, st.ins.b, st.root)) return (false, st);
        if (!_proves(x, 3, st.ins.c, st.root)) return (false, st);
        return (true, st);
    }

    /// @dev Slot `k` (0 = pc, 1 = a, 2 = b, 3 = c) holds the word at `addr` with a path valid for `root`.
    function _proves(bytes calldata x, uint256 k, uint256 addr, bytes32 root) private pure returns (bool) {
        uint256 off = HEADER + k * SLOT;
        return _rootOf(addr, _word(x, off), x, off + 32) == root;
    }

    function _word(bytes calldata x, uint256 off) private pure returns (bytes32) {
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

    // ---- instructions (section 4) ----------------------------------------------------------------------------------

    function _decode(bytes32 word) internal pure returns (bool, Ins memory ins) {
        uint256 w = uint256(word);
        ins.op = uint8(w >> 248);
        ins.a = (w >> 216) & 0xffffffff;
        ins.b = (w >> 184) & 0xffffffff;
        ins.c = (w >> 152) & 0xffffffff;
        ins.imm = w & ((1 << 152) - 1);
        uint256 imm0 = ins.imm >> 144;
        if (ins.op == OP_HALT) {
            return (
                ins.a < MEM_WORDS && ins.b == 0 && ins.c == 0 && imm0 >= 1 && imm0 <= 32
                    && (ins.imm & ((1 << 144) - 1)) == 0,
                ins
            );
        }
        if (ins.op == OP_COPY) {
            return (ins.a < MEM_WORDS && ins.b == 0 && ins.c < MEM_WORDS && ins.imm == 0, ins);
        }
        if (ins.op == OP_DOT) {
            return (
                ins.a < MEM_WORDS && ins.b < MEM_WORDS && ins.c < MEM_WORDS && imm0 <= 7
                    && (ins.imm & ((1 << 112) - 1)) == 0,
                ins
            );
        }
        if (ins.op == OP_REQUANT) {
            int256 sh = int8(uint8(ins.imm >> 104));
            int256 lo = int8(uint8(ins.imm >> 80));
            int256 hi = int8(uint8(ins.imm >> 72));
            return (
                ins.a < MEM_WORDS && ins.b == 0 && ins.c < MEM_WORDS && imm0 <= 3 && sh >= -31 && sh <= 30 && lo <= hi
                    && (ins.imm & ((1 << 72) - 1)) == 0,
                ins
            );
        }
        return (false, ins);
    }

    /// @dev The word written at `c` by a decoded non-HALT instruction (section 4.4).
    function _execute(Ins memory ins, bytes32 A, bytes32 B, bytes32 C) internal pure returns (bytes32) {
        if (ins.op == OP_COPY) return A;
        if (ins.op == OP_DOT) return _dot(ins.imm, A, B, C);
        return _requant(ins.imm, A, C);
    }

    function _dot(uint256 imm, bytes32 A, bytes32 B, bytes32 C) internal pure returns (bytes32) {
        uint256 lane = imm >> 144;
        int256 xoff = int16(uint16(imm >> 128));
        int256 woff = int16(uint16(imm >> 112));
        int256 s;
        for (uint256 k; k < 32; ++k) {
            s += (int256(int8(uint8(A[k]))) + xoff) * (int256(int8(uint8(B[k]))) + woff);
        }
        uint256 shift = 224 - 32 * lane;
        uint256 c = uint256(C);
        int256 v = int32(uint32(c >> shift));
        uint256 lane2 = uint32(uint256(v + s)); // wrap32
        return bytes32((c & ~(uint256(0xffffffff) << shift)) | (lane2 << shift));
    }

    function _requant(uint256 imm, bytes32 A, bytes32 C) internal pure returns (bytes32) {
        uint256 blk = imm >> 144;
        int256 m = int32(uint32(imm >> 112));
        int256 sh = int8(uint8(imm >> 104));
        int256 zp = int16(uint16(imm >> 88));
        int256 lo = int8(uint8(imm >> 80));
        int256 hi = int8(uint8(imm >> 72));
        uint256 a = uint256(A);
        uint256 c = uint256(C);
        for (uint256 j; j < 8; ++j) {
            int256 q = _mbqm(int32(uint32(a >> (224 - 32 * j))), m, sh) + zp;
            if (q < lo) q = lo;
            if (q > hi) q = hi;
            uint256 shift = 8 * (31 - (8 * blk + j));
            c = (c & ~(uint256(0xff) << shift)) | (uint256(uint8(int8(q))) << shift);
        }
        return bytes32(c);
    }

    // ---- fixed point (section 4.3) ---------------------------------------------------------------------------------

    function _srdhm(int256 x, int256 y) internal pure returns (int256) {
        if (x == type(int32).min && y == type(int32).min) return type(int32).max;
        int256 p = x * y;
        int256 n = p >= 0 ? int256(1 << 30) : 1 - int256(1 << 30);
        return (p + n) / int256(1 << 31); // Solidity's signed division truncates toward zero
    }

    function _rdbpot(int256 x, uint256 e) internal pure returns (int256) {
        int256 m = int256((1 << e) - 1);
        int256 r = x & m; // x mod 2^e
        int256 t = (m >> 1) + (x < 0 ? int256(1) : int256(0));
        return (x >> e) + (r > t ? int256(1) : int256(0)); // signed >> rounds toward minus infinity
    }

    function _mbqm(int256 x, int256 m, int256 sh) internal pure returns (int256) {
        uint256 l = sh > 0 ? uint256(sh) : 0;
        uint256 r = sh > 0 ? 0 : uint256(-sh);
        return _rdbpot(_srdhm(_wrap32(x * int256(1 << l)), m), r);
    }

    function _wrap32(int256 x) internal pure returns (int256) {
        return int32(uint32(uint256(x)));
    }
}
