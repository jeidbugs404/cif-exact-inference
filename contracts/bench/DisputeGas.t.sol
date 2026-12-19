// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {TestToken} from "../test/Base.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {IStepVerifier} from "../src/IStepVerifier.sol";
import {ToyVM} from "../test/ToyVM.sol";

/// @notice Gas of a whole dispute at trace lengths up to 2^32 - 1 (the largest `steps` a uint32 holds). Not part of the
/// test suite or the mutation probe: run with `FOUNDRY_TEST=bench forge test --offline --isolate -vv`.
///
/// A trace of four billion states cannot be built in a test, and the game never needs one: each side must commit, before
/// the dispute, to a tree that holds every state it will reveal. The bisection path is fixed by the first differing index,
/// so each side here commits to a sparse tree holding exactly the states it reveals (indices 0, `steps` and every
/// midpoint), with empty subtrees hashed as zero leaves. Proof depth is therefore the real one for a trace of `steps + 1`
/// states. States are toy values chosen so the honest transition at the converged step is valid under ToyVM and the
/// faulty one is not.
///
/// `--isolate` runs every call from the test as its own transaction, so `vm.lastCallGas().gasTotalUsed` is a whole
/// transaction's gas: the 21,000 base, calldata, cold account and storage access, and execution (a probe showed an empty
/// call at 21,183). The test refuses to report without it. Calldata cost is also shown on its own (4 gas per zero byte, 16
/// per non-zero byte). Local EVM, shanghai rules; no access lists; no L2 data fee.
contract DisputeGasBench is Test {
    DisputeBisection internal d;
    TestToken internal tok;
    address internal challenger = address(0xC4A1);
    address internal respondent = address(0x8E50);
    uint256 internal constant BOND = 500;

    struct Sparse {
        uint256 depth;
        uint256[] idx; // sorted, unique
        bytes[] st;
        bytes32 root;
        bytes32[][] paths; // paths[k] proves idx[k]
    }

    struct Tally {
        uint256 tx;
        uint256 calldata_;
        uint256 calls;
        uint256 maxTx;
    }

    function setUp() public {
        tok = new TestToken();
        d = new DisputeBisection(IStepVerifier(address(new ToyVM())), IDisputeToken(address(tok)), DisputeBisection.Timing(60, 30, 30, 0, 0), 32, address(0));
        tok.mint(challenger, 1e18);
        tok.mint(respondent, 1e18);
        vm.prank(challenger);
        tok.approve(address(d), type(uint256).max);
        vm.prank(respondent);
        tok.approve(address(d), type(uint256).max);
    }

    function _enc(uint128 v) internal pure returns (bytes memory b) {
        b = new bytes(32);
        assembly {
            mstore(add(b, 32), shl(128, v))
        }
    }

    function _node(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(abi.encodePacked(a, b)) : keccak256(abi.encodePacked(b, a));
    }

    /// @dev Sorted-pair Merkle root over `2^depth` leaves of which only `idx` are non-zero, and a path for each.
    function _sparse(uint256[] memory idx, bytes[] memory st, uint256 depth) internal pure returns (Sparse memory s) {
        s.depth = depth;
        s.idx = idx;
        s.st = st;
        uint256 k = idx.length;
        bytes32[] memory zero = new bytes32[](depth + 1);
        for (uint256 l = 1; l <= depth; ++l) {
            zero[l] = _node(zero[l - 1], zero[l - 1]);
        }
        uint256[] memory pos = new uint256[](k);
        bytes32[] memory h = new bytes32[](k);
        for (uint256 i = 0; i < k; ++i) {
            pos[i] = idx[i];
            h[i] = keccak256(abi.encodePacked(uint32(idx[i]), st[i]));
        }
        s.paths = new bytes32[][](k);
        for (uint256 i = 0; i < k; ++i) {
            s.paths[i] = new bytes32[](depth);
        }
        uint256 n = k;
        for (uint256 l = 0; l < depth; ++l) {
            // sibling for every original leaf at this level
            for (uint256 i = 0; i < k; ++i) {
                uint256 want = (idx[i] >> l) ^ 1;
                bytes32 sib = zero[l];
                for (uint256 j = 0; j < n; ++j) {
                    if (pos[j] == want) {
                        sib = h[j];
                        break;
                    }
                }
                s.paths[i][l] = sib;
            }
            // next level: positions are sorted, so siblings are adjacent
            uint256 m = 0;
            for (uint256 j = 0; j < n; ++j) {
                uint256 p = pos[j];
                bytes32 left = zero[l];
                bytes32 right = zero[l];
                if (p & 1 == 0) {
                    left = h[j];
                    if (j + 1 < n && pos[j + 1] == p + 1) {
                        right = h[j + 1];
                        ++j;
                    }
                } else {
                    right = h[j];
                }
                pos[m] = p >> 1;
                h[m] = _node(left, right);
                ++m;
            }
            n = m;
        }
        require(n == 1, "one root");
        s.root = h[0];
    }

    function _at(Sparse memory s, uint256 index) internal pure returns (DisputeBisection.StateProof memory p) {
        for (uint256 i = 0; i < s.idx.length; ++i) {
            if (s.idx[i] == index) return DisputeBisection.StateProof({state: s.st[i], path: s.paths[i]});
        }
        revert("index not committed");
    }

    function _calldataGas(bytes memory data) internal pure returns (uint256 g) {
        for (uint256 i = 0; i < data.length; ++i) {
            g += data[i] == 0 ? 4 : 16;
        }
    }

    function _count(Tally memory t, bytes memory data) internal view {
        uint256 used = vm.lastCallGas().gasTotalUsed;
        require(used >= 21_000, "run with --isolate: each call must be measured as its own transaction");
        t.tx += used;
        t.calldata_ += _calldataGas(data);
        t.calls += 1;
        if (used > t.maxTx) t.maxTx = used;
    }

    /// @dev The honest value at index i (any injective toy value); the faulty trace differs from `bad` on.
    function _honest(uint256 i, uint256 bad) internal pure returns (uint128) {
        if (i == bad) {
            uint256 prev = _honest(i - 1, bad);
            return uint128(prev * (1 + ((i - 1) % 2)) + ((i - 1) % 3));
        }
        return uint128(1_000 + i * 3);
    }

    function _state(uint256 i, uint256 bad, bool faulty) internal pure returns (bytes memory) {
        uint128 v = _honest(i, bad);
        return _enc(faulty && i >= bad ? v + 1 : v);
    }

    /// @dev Indices the game will reveal when the traces first differ at `bad`, sorted.
    function _revealed(uint256 steps, uint256 bad) internal pure returns (uint256[] memory out, uint256 rounds) {
        uint256[] memory tmp = new uint256[](40);
        tmp[0] = 0;
        tmp[1] = steps;
        uint256 n = 2;
        uint256 lo = 0;
        uint256 hi = steps;
        while (hi - lo > 1) {
            uint256 mid = lo + (hi - lo) / 2;
            tmp[n++] = mid;
            if (mid < bad) lo = mid;
            else hi = mid;
            ++rounds;
        }
        out = new uint256[](n);
        for (uint256 i = 0; i < n; ++i) {
            out[i] = tmp[i];
        }
        for (uint256 i = 1; i < n; ++i) {
            for (uint256 j = i; j > 0 && out[j - 1] > out[j]; --j) {
                (out[j - 1], out[j]) = (out[j], out[j - 1]);
            }
        }
    }

    function _depth(uint256 steps) internal pure returns (uint256 depth) {
        while ((uint256(1) << depth) < steps + 1) ++depth;
    }

    function _tree(uint256 steps, uint256 bad, bool faulty) internal pure returns (Sparse memory) {
        (uint256[] memory idx,) = _revealed(steps, bad);
        bytes[] memory st = new bytes[](idx.length);
        for (uint256 i = 0; i < idx.length; ++i) {
            st[i] = _state(idx[i], bad, faulty);
        }
        return _sparse(idx, st, _depth(steps));
    }

    function _openCall(bytes32 id, Sparse memory c, uint32 steps, uint32 bad) internal view returns (bytes memory) {
        bytes32 output = keccak256(_state(steps, bad, true));
        return abi.encodeCall(DisputeBisection.open, (id, respondent, c.root, output, steps, BOND, _at(c, 0), _at(c, steps)));
    }

    function _run(uint32 steps, uint32 bad) internal returns (Tally memory t, uint256 rounds) {
        Sparse memory c = _tree(steps, bad, false);
        Sparse memory r = _tree(steps, bad, true);
        (, rounds) = _revealed(steps, bad);
        bytes32 id = keccak256(abi.encodePacked(steps, bad));
        bytes memory data = _openCall(id, c, steps, bad);
        vm.prank(challenger);
        (bool ok,) = address(d).call(data);
        require(ok, "open");
        _count(t, data);
        data = abi.encodeCall(DisputeBisection.answer, (id, r.root, _at(r, 0), _at(r, steps)));
        vm.prank(respondent);
        (ok,) = address(d).call(data);
        require(ok, "answer");
        _count(t, data);
        while (true) {
            DisputeBisection.Claim memory cl = d.claimOf(id);
            if (cl.hi - cl.lo == 1) break;
            uint32 mid = d.midOf(id);
            data = abi.encodeCall(DisputeBisection.revealRespondent, (id, _at(r, mid)));
            vm.prank(respondent);
            (ok,) = address(d).call(data);
            require(ok, "revealRespondent");
            _count(t, data);
            data = abi.encodeCall(DisputeBisection.revealChallenger, (id, _at(c, mid)));
            vm.prank(challenger);
            (ok,) = address(d).call(data);
            require(ok, "revealChallenger");
            _count(t, data);
        }
        DisputeBisection.Claim memory fin = d.claimOf(id);
        assertEq(fin.lo + 1, fin.hi);
        assertEq(fin.hi, bad, "converges on the first differing state");
        data = abi.encodeCall(
            DisputeBisection.decide, (id, _state(fin.lo, bad, false), _state(fin.hi, bad, false), _state(fin.hi, bad, true))
        );
        (ok,) = address(d).call(data);
        require(ok, "decide");
        _count(t, data);
        assertEq(d.claimOf(id).winner, challenger, "the honest challenger wins");
    }

    function _report(uint32 steps, uint32 bad) internal {
        (Tally memory t, uint256 rounds) = _run(steps, bad);
        uint256 ceilLog2 = 0;
        while ((uint256(1) << ceilLog2) < steps) ++ceilLog2;
        assertLe(rounds, ceilLog2, "at most ceil(log2(steps)) rounds");
        console2.log("steps", uint256(steps));
        console2.log("  proof depth", _depth(steps));
        console2.log("  rounds", rounds);
        console2.log("  transactions", t.calls);
        console2.log("  gas, all transactions", t.tx);
        console2.log("  of which calldata", t.calldata_);
        console2.log("  largest single transaction", t.maxTx);
    }

    function test_bench_dispute_gas_by_trace_length() public {
        _report(8, 5);
        _report(1_024, 700);
        _report(1_048_576, 777_777);
        _report(1_073_741_824, 999_999_999);
        _report(type(uint32).max, 3_000_000_001);
    }
}
