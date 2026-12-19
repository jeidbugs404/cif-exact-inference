// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/// @title Merkle: sorted-pair keccak256 inclusion proofs over typed leaves.
/// @notice An inner node is keccak256 of two 32-byte words in ascending order, a 64-byte preimage. Every leaf preimage
/// in CifTypes is 160 bytes (a tag and four words), so one of those leaves can never be read as an inner node. The
/// dispute game's leaves (`DisputeBisection`, 4 + state length bytes) are not separated this way; there each root is only
/// ever checked against its own owner's proofs, so an inner node read as a leaf can only help the tree's owner, never
/// its opponent. The root of an empty table is zero and proves nothing. Paths are capped at 32 levels.
library Merkle {
    uint256 internal constant MAX_DEPTH = 32;

    function verify(bytes32[] memory path, bytes32 root, bytes32 leaf) internal pure returns (bool) {
        if (root == bytes32(0) || path.length > MAX_DEPTH) return false;
        bytes32 h = leaf;
        for (uint256 i = 0; i < path.length; ++i) {
            bytes32 p = path[i];
            h = h < p ? keccak256(abi.encodePacked(h, p)) : keccak256(abi.encodePacked(p, h));
        }
        return h == root;
    }
}
