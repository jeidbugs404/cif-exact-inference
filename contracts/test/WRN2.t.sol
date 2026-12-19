// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {TestToken} from "./Base.sol";
import {IDisputeToken} from "../src/DisputeBisection.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";

/// @dev v22, Security N2: `weightAt` and `totalWeightAt` read the checkpoint at or before a caller's block number. A
/// number of 2^64 or more must not wrap to an early block, where the watcher had no weight yet.
contract WRN2Test is Test {
    function test_a_block_number_past_uint64_reads_the_latest_weight() public {
        TestToken t = new TestToken();
        WatcherRegistry w = new WatcherRegistry(IDisputeToken(address(t)), 7 days, 1, 60);
        vm.roll(10);
        t.mint(address(this), 100);
        t.approve(address(w), 100);
        w.deposit(100);
        vm.roll(11);
        assertEq(w.weightAt(address(this), 11), 100);
        assertEq(w.weightAt(address(this), 9), 0, "no weight before the deposit");
        uint256 wrapped = (uint256(1) << 64) + 5; // narrowed to uint64 this would be block 5
        assertEq(w.weightAt(address(this), wrapped), 100, "block 2^64 + 5 is after block 10");
        assertEq(w.totalWeightAt(wrapped), 100);
    }
}
