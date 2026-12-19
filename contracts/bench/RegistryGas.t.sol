// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Test.sol";
import {CollateralContinuityTest} from "../test/Registry.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";

/// @notice Gas of the anchor registry's hand-over and equivocation paths under a nonzero bond floor (r69): a hand-over
/// from a staked roster to four new staked members, a publication by the head's own publishers, and equivocation
/// evidence filed while timely and after the outgoing roster's window. Not part of the test suite or the mutation
/// probe: run with `python3 bench/record_gas.py RegistryGasBench` from `contracts/`, which runs
/// `FOUNDRY_TEST=bench forge test --offline --isolate -vv --match-contract ^RegistryGasBench$ --match-test ^test_gas_`.
///
/// It extends the registry suite's fixture (`CollateralContinuityTest`: one bond, a nonzero floor, the four-key roster),
/// so `--match-test` keeps the fixture's own tests to the suite. Every call is its own transaction under `--isolate`,
/// so `vm.lastCallGas().gasTotalUsed` includes the 21,000 base and calldata; the bench refuses to report without it.
/// The same file runs unchanged on r68's tree, which is how VERIFICATION.md's r69 section compares the two. Local
/// EVM, shanghai rules; no access lists; no L2 data fee.
contract RegistryGasBench is CollateralContinuityTest {
    function _measured() internal view returns (uint256 used) {
        used = vm.lastCallGas().gasTotalUsed;
        require(used >= 21_000, "run with --isolate: each call must be measured as its own transaction");
    }

    function _stake4(string memory tag) internal returns (uint256[] memory ks, address[] memory as_) {
        ks = new uint256[](4);
        as_ = new address[](4);
        for (uint256 i = 0; i < 4; ++i) {
            uint256 k = uint256(keccak256(abi.encode(tag, i)));
            address a = vm.addr(k);
            ks[i] = k;
            as_[i] = a;
            token.mint(a, FLOOR);
            vm.prank(a);
            token.approve(address(bond), type(uint256).max);
            vm.prank(a);
            bond.deposit(FLOOR);
        }
    }

    function _seq2Staked() internal {
        _depositAll(FLOOR);
        _publishRotated(_rotated(uint64(block.timestamp + 10 days))); // sequence 2: the same publishers, now staked
    }

    /// @dev The bundles of a hand-over at sequence 3 from the staked roster to four new staked members.
    function _handOver3() internal returns (ReportLib.Bundle memory prev, ReportLib.Bundle memory nxt) {
        (uint256[] memory ks, address[] memory as_) = _stake4("registry gas bench roster");
        CifTypes.AnchorBody memory b =
            _body(3, reg.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        b.configVersion = CFG + 1;
        b.roster = as_;
        bytes memory p = _areport(b);
        uint256[] memory w = new uint256[](2);
        w[0] = ks[0];
        w[1] = ks[1];
        prev = _bundle(
            _raw(keccak256("registry gas old"), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), p),
            _firstF1()
        );
        nxt = _bundle(
            _raw(keccak256("registry gas new"), DON, CFG + 1, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), p),
            w
        );
    }

    /// @dev Evidence against the accepted set at `seq`, signed under the old configuration by `k0` and `k1`.
    function _evidence(uint64 seq, uint256 k0, uint256 k1) internal view returns (ReportLib.Bundle memory) {
        CifTypes.AnchorBody memory evil =
            _body(seq, reg.recordAt(seq).supersedes, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 1 days));
        evil.policyDigest = keccak256("registry gas conflicting set");
        uint256[] memory w = new uint256[](2);
        w[0] = k0;
        w[1] = k1;
        return _bundle(
            _raw(keccak256("registry gas evidence"), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), _areport(evil)),
            w
        );
    }

    /// @dev A hand-over under a nonzero floor: four outgoing members, four incoming.
    function test_gas_staked_hand_over() public {
        _seq2Staked();
        (ReportLib.Bundle memory prev, ReportLib.Bundle memory nxt) = _handOver3();
        reg.publish(prev, nxt);
        console2.log("publish, staked hand-over (4 out, 4 in)", _measured());
    }

    /// @dev A publication by the head's publishers under a nonzero floor: no hand-over.
    function test_gas_staked_republish() public {
        _seq2Staked();
        CifTypes.AnchorBody memory b =
            _body(3, reg.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        bytes memory p = _areport(b);
        ReportLib.Bundle memory prev = _bundle(
            _raw(keccak256("registry gas same"), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), p),
            _firstF1()
        );
        ReportLib.Bundle memory empty;
        reg.publish(prev, empty);
        console2.log("publish, staked, same publishers", _measured());
    }

    /// @dev Timely evidence (the head's publishers) from a quorum disjoint from the accepted set's signers: it freezes
    /// and slashes nobody.
    function test_gas_timely_freeze() public {
        _seq2Staked();
        ReportLib.Bundle memory ev = _evidence(2, keys[2], keys[3]);
        reg.reportEquivocation(ev);
        uint256 used = _measured();
        assertTrue(reg.frozen());
        console2.log("reportEquivocation, timely, disjoint quorum", used);
    }

    /// @dev The retired roster's evidence one second after the hand-over, signed by the accepted set's two signers: it
    /// freezes and slashes both.
    function test_gas_retired_roster_inside_the_window() public {
        _seq2Staked();
        (ReportLib.Bundle memory prev, ReportLib.Bundle memory nxt) = _handOver3();
        reg.publish(prev, nxt);
        vm.warp(block.timestamp + 1);
        ReportLib.Bundle memory ev = _evidence(3, keys[0], keys[1]);
        reg.reportEquivocation(ev);
        uint256 used = _measured();
        assertTrue(reg.frozen());
        console2.log("reportEquivocation, retired roster inside the window, two signers slashed", used);
    }

    /// @dev The same evidence 30 days and one second after the hand-over: since r69 it is late and slashes both without
    /// freezing; r68 freezes.
    function test_gas_retired_roster_after_the_window() public {
        _seq2Staked();
        (ReportLib.Bundle memory prev, ReportLib.Bundle memory nxt) = _handOver3();
        reg.publish(prev, nxt);
        vm.warp(block.timestamp + 30 days + 1);
        ReportLib.Bundle memory ev = _evidence(3, keys[0], keys[1]);
        reg.reportEquivocation(ev);
        uint256 used = _measured();
        console2.log("frozen after the call (1 = yes)", reg.frozen() ? 1 : 0);
        console2.log("reportEquivocation, retired roster after the window, two signers slashed", used);
    }
}
