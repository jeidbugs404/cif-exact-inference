// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {Merkle} from "../src/Merkle.sol";

contract MerkleHarness {
    function verify(bytes32[] memory path, bytes32 root, bytes32 leaf) external pure returns (bool) {
        return Merkle.verify(path, root, leaf);
    }
}

contract MerkleTest is Test {
    MerkleHarness internal h = new MerkleHarness();

    function _pair(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(abi.encodePacked(a, b)) : keccak256(abi.encodePacked(b, a));
    }

    function test_single_leaf_table() public view {
        bytes32 leaf = keccak256("only");
        assertTrue(h.verify(new bytes32[](0), leaf, leaf));
        assertFalse(h.verify(new bytes32[](0), leaf, keccak256("other")));
    }

    function test_four_leaf_table_every_position() public view {
        bytes32[4] memory l = [keccak256("a"), keccak256("b"), keccak256("c"), keccak256("d")];
        bytes32 ab = _pair(l[0], l[1]);
        bytes32 cd = _pair(l[2], l[3]);
        bytes32 root = _pair(ab, cd);
        for (uint256 i = 0; i < 4; ++i) {
            bytes32[] memory path = new bytes32[](2);
            path[0] = l[i ^ 1];
            path[1] = i < 2 ? cd : ab;
            assertTrue(h.verify(path, root, l[i]), "member");
            assertFalse(h.verify(path, root, keccak256(abi.encode("not a member", i))), "non-member");
        }
    }

    function test_zero_root_proves_nothing() public view {
        assertFalse(h.verify(new bytes32[](0), bytes32(0), bytes32(0)));
    }

    function test_depth_cap_is_32() public view {
        // a genuine 33-level chain of right siblings still verifies as false: the cap is a rule, not a hash property
        bytes32 leaf = keccak256("deep");
        bytes32 root = leaf;
        bytes32[] memory path = new bytes32[](33);
        for (uint256 i = 0; i < 33; ++i) {
            path[i] = keccak256(abi.encode("sib", i));
            root = _pair(root, path[i]);
        }
        assertFalse(h.verify(path, root, leaf));
        bytes32[] memory p32 = new bytes32[](32);
        bytes32 r32 = leaf;
        for (uint256 i = 0; i < 32; ++i) {
            p32[i] = path[i];
            r32 = _pair(r32, path[i]);
        }
        assertTrue(h.verify(p32, r32, leaf));
    }

    function testFuzz_a_leaf_is_never_proved_against_a_different_root(bytes32 leaf, bytes32 sib, bytes32 other) public view {
        bytes32[] memory path = new bytes32[](1);
        path[0] = sib;
        bytes32 root = _pair(leaf, sib);
        vm.assume(other != root);
        assertTrue(h.verify(path, root, leaf));
        assertFalse(h.verify(path, other, leaf));
    }
}
