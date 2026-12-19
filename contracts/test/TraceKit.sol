// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {DisputeBisection} from "../src/DisputeBisection.sol";

/// @dev Test helpers: toy traces, Merkle trees over them and proofs for the dispute game. The tree and the leaf are the
/// same as in `Dispute.t.sol` (kept apart so that reviewed file stays byte for byte as reviewed).
abstract contract TraceKit {
    struct Trace {
        bytes[] st;
        bytes32 root;
        bytes32[][] paths;
    }

    /// @dev A dishonest tree holding two leaves at every index (`a[i]` and `b[i]`, equal where the two traces agree), so
    /// its owner can prove either one at any reveal; the same adversary as in `Dispute.t.sol`.
    struct TwoFaced {
        bytes32 root;
        bytes32[][] pathsA;
        bytes32[][] pathsB;
    }

    function _enc(uint128 v) internal pure returns (bytes memory b) {
        b = new bytes(32);
        assembly {
            mstore(add(b, 32), shl(128, v))
        }
    }

    function _dec(bytes memory b) internal pure returns (uint128 v) {
        assembly {
            v := shr(128, mload(add(b, 32)))
        }
    }

    /// @dev An honest trace of `steps` transitions from `seed`.
    function _states(uint128 seed, uint32 steps) internal pure returns (bytes[] memory st) {
        st = new bytes[](steps + 1);
        uint128 v = seed;
        st[0] = _enc(v);
        for (uint32 i = 0; i < steps; ++i) {
            v = uint128(uint256(v) * (1 + (i % 2)) + (i % 3));
            st[i + 1] = _enc(v);
        }
    }

    /// @dev The same trace with state `badIndex` and everything after it corrupted: only the step into `badIndex` is
    /// invalid, every later step is a valid transition of the corrupted state.
    function _corrupt(bytes[] memory st, uint32 badIndex) internal pure returns (bytes[] memory out) {
        out = new bytes[](st.length);
        for (uint256 i = 0; i < st.length; ++i) {
            out[i] = st[i];
        }
        uint128 v = uint128(uint256(_dec(out[badIndex])) + 1);
        out[badIndex] = _enc(v);
        for (uint256 i = uint256(badIndex) + 1; i < out.length; ++i) {
            v = uint128(uint256(v) * (1 + ((i - 1) % 2)) + ((i - 1) % 3));
            out[i] = _enc(v);
        }
    }

    /// @dev The same trace with every state from `badIndex` on carrying `tail` in its last 16 bytes: the same values, so a
    /// verifier that read only the value could not tell the two apart (review finding R4-M1).
    function _corruptTail(bytes[] memory st, uint32 badIndex, uint128 tail) internal pure returns (bytes[] memory out) {
        out = new bytes[](st.length);
        for (uint256 i = 0; i < st.length; ++i) {
            if (i < badIndex) {
                out[i] = st[i];
            } else {
                uint128 v = _dec(st[i]);
                bytes memory b = new bytes(32);
                assembly {
                    mstore(add(b, 32), or(shl(128, v), tail))
                }
                out[i] = b;
            }
        }
    }

    function _leaf(uint256 index, bytes memory state) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(uint32(index), state));
    }

    function _hashPair(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(abi.encodePacked(a, b)) : keccak256(abi.encodePacked(b, a));
    }

    function _merkle(bytes32[] memory leaves) internal pure returns (bytes32 root, bytes32[][] memory paths) {
        uint256 n = leaves.length;
        uint256 width = 1;
        while (width < n) width <<= 1;
        uint256 depth = 0;
        while ((uint256(1) << depth) < width) ++depth;
        bytes32[][] memory levels = new bytes32[][](depth + 1);
        levels[0] = new bytes32[](width);
        for (uint256 i = 0; i < n; ++i) {
            levels[0][i] = leaves[i];
        }
        for (uint256 lvl = 1; lvl <= depth; ++lvl) {
            bytes32[] memory prev = levels[lvl - 1];
            bytes32[] memory cur = new bytes32[](prev.length / 2);
            for (uint256 j = 0; j < cur.length; ++j) {
                cur[j] = _hashPair(prev[2 * j], prev[2 * j + 1]);
            }
            levels[lvl] = cur;
        }
        root = levels[depth][0];
        paths = new bytes32[][](n);
        for (uint256 i = 0; i < n; ++i) {
            paths[i] = new bytes32[](depth);
            for (uint256 lvl = 0; lvl < depth; ++lvl) {
                paths[i][lvl] = levels[lvl][(i >> lvl) ^ 1];
            }
        }
    }

    function _trace(bytes[] memory st) internal pure returns (Trace memory t) {
        bytes32[] memory leaves = new bytes32[](st.length);
        for (uint256 i = 0; i < st.length; ++i) {
            leaves[i] = _leaf(i, st[i]);
        }
        t.st = st;
        (t.root, t.paths) = _merkle(leaves);
    }

    function _twoFaced(bytes[] memory a, bytes[] memory b) internal pure returns (TwoFaced memory t) {
        uint256 n = a.length;
        bytes32[] memory leaves = new bytes32[](2 * n);
        for (uint256 i = 0; i < n; ++i) {
            leaves[2 * i] = _leaf(i, a[i]);
            leaves[2 * i + 1] = _leaf(i, b[i]);
        }
        bytes32[][] memory paths;
        (t.root, paths) = _merkle(leaves);
        t.pathsA = new bytes32[][](n);
        t.pathsB = new bytes32[][](n);
        for (uint256 i = 0; i < n; ++i) {
            t.pathsA[i] = paths[2 * i];
            t.pathsB[i] = paths[2 * i + 1];
        }
    }

    function _sp(bytes memory state, bytes32[] memory path) internal pure returns (DisputeBisection.StateProof memory) {
        return DisputeBisection.StateProof({state: state, path: path});
    }

    function _at(Trace memory t, uint256 i) internal pure returns (DisputeBisection.StateProof memory) {
        return DisputeBisection.StateProof({state: t.st[i], path: t.paths[i]});
    }

    function _steps(Trace memory t) internal pure returns (uint32) {
        return uint32(t.st.length - 1);
    }
}
