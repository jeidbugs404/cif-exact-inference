// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, Vm} from "forge-std/Test.sol";
import {Base, TestToken} from "./Base.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {IStepVerifier} from "../src/IStepVerifier.sol";
import {ToyVM, AlwaysTrue, AlwaysFalse, NoopToken, StingyToken} from "./ToyVM.sol";

/// @dev A token whose `transferFrom` calls back into the game once before moving money, and records how that inner call
/// reverted. Used to show that `open` and `answer` write their state before the token call (review finding F1).
contract HookToken is TestToken {
    address internal target;
    bytes internal payload;
    bool internal armed;
    bytes public innerRevert;

    function arm(address t, bytes calldata p) external {
        target = t;
        payload = p;
        armed = true;
    }

    function transferFrom(address f, address to, uint256 a) external override returns (bool) {
        if (armed) {
            armed = false;
            (bool ok, bytes memory ret) = target.call(payload);
            require(!ok, "the reentrant call succeeded");
            innerRevert = ret;
        }
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}

/// @dev A token whose `transferFrom` or `transfer` can be switched to report failure (returning false) without moving
/// anything. The game must name the refusal (`TransferFailed`), not only notice the missing balance.
contract RefusingToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    bool public refusePulls;
    bool public refusePays;
    address public refuseTo; // a blocklist of one: payouts to it are refused

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address sp, uint256 a) external returns (bool) {
        allowance[msg.sender][sp] = a;
        return true;
    }

    function set(bool pulls, bool pays) external {
        refusePulls = pulls;
        refusePays = pays;
    }

    function block_(address who) external {
        refuseTo = who;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        if (refusePulls) return false;
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }

    function transfer(address to, uint256 a) external returns (bool) {
        if (refusePays || to == refuseTo) return false;
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }
}

/// @dev A token in the style of USDT: `transfer` and `transferFrom` return nothing. The game must accept the empty
/// return data as success (review r4.1, finding B3).
contract SilentToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address sp, uint256 a) external {
        allowance[msg.sender][sp] = a;
    }

    function transferFrom(address f, address to, uint256 a) external {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
    }

    function transfer(address to, uint256 a) external {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
    }
}

/// @dev A token whose `transferFrom` and `transfer` answer in a chosen way: 0 a plain `true`; 1 no return data; 2 a dirty
/// word (2); 3 a one-byte return; 4 a revert with no data; 5 two words, the first 1; 6 two words, the first 0. Modes 2,
/// 3, 4 and 6 move nothing. Review r4.1, finding A-M3, and r4.2, finding R42-3 (5 and 6).
contract OddToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    uint8 public pullMode;
    uint8 public payMode;

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address sp, uint256 a) external returns (bool) {
        allowance[msg.sender][sp] = a;
        return true;
    }

    function set(uint8 pulls, uint8 pays) external {
        pullMode = pulls;
        payMode = pays;
    }

    function _answer(uint8 mode) internal pure {
        assembly {
            switch mode
            case 1 { return(0, 0) }
            case 2 {
                mstore(0, 2)
                return(0, 32)
            }
            case 3 {
                mstore8(0, 1)
                return(0, 1)
            }
            case 4 { revert(0, 0) }
            case 5 {
                mstore(0, 1)
                mstore(32, 7)
                return(0, 64)
            }
            case 6 {
                mstore(0, 0)
                mstore(32, 1)
                return(0, 64)
            }
        }
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        if (pullMode >= 2 && pullMode != 5) _answer(pullMode);
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        _answer(pullMode);
        return true;
    }

    function transfer(address to, uint256 a) external returns (bool) {
        if (payMode >= 2 && payMode != 5) _answer(payMode);
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        _answer(payMode);
        return true;
    }
}

/// @notice Tests for the T3 bisection game: two trace roots, proven reveals, a halving interval, one decided step, and the
/// money that follows. Every trace here is produced by the toy runtime in ToyVM.sol, so a "wrong" trace is a real
/// arithmetic error, not a mock returning false.
contract DisputeTest is Test {
    DisputeBisection internal d;
    ToyVM internal vm_;
    TestToken internal tok;
    address internal challenger = address(0xC4A1);
    address internal respondent = address(0x8E50);
    address internal observer = address(0x0B5E);
    uint256 internal constant BOND = 500;
    uint32 internal constant STEPS = 8;
    uint256 internal constant MAX_STATE = 32; // a ToyVM state is one word

    /// @dev One party's trace: its states, its root and the inclusion path of every state.
    struct Trace {
        bytes[] st;
        bytes32 root;
        bytes32[][] paths;
    }

    /// @dev A dishonest tree holding two leaves at every index (`a[i]` and `b[i]`, equal where the two traces agree), so its
    /// owner can prove either one at any reveal. Sorted-pair Merkle trees do not stop this; the game's invariant must not
    /// need them to.
    struct TwoFaced {
        bytes32 root;
        bytes32[][] pathsA;
        bytes32[][] pathsB;
    }

    function setUp() public {
        vm_ = new ToyVM();
        tok = new TestToken();
        d = new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(tok)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        tok.mint(challenger, 10_000);
        tok.mint(respondent, 10_000);
        _approve(d);
    }

    function _approve(DisputeBisection g) internal {
        vm.prank(challenger);
        tok.approve(address(g), type(uint256).max);
        vm.prank(respondent);
        tok.approve(address(g), type(uint256).max);
    }

    // ---- trace construction ---------------------------------------------------------------------------------------

    /// @dev An honest trace of `steps` transitions from `seed`. State 0 is the seed; state i+1 is the toy transition.
    function _states(uint128 seed, uint32 steps) internal pure returns (bytes[] memory st) {
        st = new bytes[](steps + 1);
        uint128 v = seed;
        st[0] = _enc(v);
        for (uint32 i = 0; i < steps; ++i) {
            v = uint128(uint256(v) * (1 + (i % 2)) + (i % 3));
            st[i + 1] = _enc(v);
        }
    }

    /// @dev The same trace with state `badIndex` (and everything after it) corrupted: only the step before `badIndex`
    /// is invalid; every later step is a valid transition of the corrupted state.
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
    /// verifier that reads only the value cannot tell the two traces apart (review finding R4-M1).
    function _corruptTail(bytes[] memory st, uint32 badIndex, uint128 tail) internal pure returns (bytes[] memory out) {
        out = new bytes[](st.length);
        for (uint256 i = 0; i < st.length; ++i) {
            out[i] = i < badIndex ? st[i] : _encTail(_dec(st[i]), tail);
        }
    }

    function _encTail(uint128 v, uint128 tail) internal pure returns (bytes memory b) {
        b = new bytes(32);
        assembly {
            mstore(add(b, 32), or(shl(128, v), tail))
        }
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

    function _leaf(uint256 index, bytes memory state) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(uint32(index), state));
    }

    /// @dev Root over `leaves`, padded to a power of two with zero leaves, and the inclusion path of each leaf.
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
                cur[j] = _node(prev[2 * j], prev[2 * j + 1]);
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

    function _node(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(abi.encodePacked(a, b)) : keccak256(abi.encodePacked(b, a));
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
        return _sp(t.st[i], t.paths[i]);
    }

    // ---- driving the game ------------------------------------------------------------------------------------------

    function _steps(Trace memory t) internal pure returns (uint32) {
        return uint32(t.st.length - 1);
    }

    /// @dev The challenger opens with its own trace and names the respondent's output as the disputed one.
    function _open(DisputeBisection g, bytes32 id, Trace memory c, Trace memory r) internal {
        uint32 n = _steps(c);
        vm.prank(challenger);
        g.open(id, respondent, c.root, keccak256(r.st[n]), n, BOND, _at(c, 0), _at(c, n));
    }

    function _answer(DisputeBisection g, bytes32 id, Trace memory r) internal {
        uint32 n = _steps(r);
        vm.prank(respondent);
        g.answer(id, r.root, _at(r, 0), _at(r, n));
    }

    function _start(DisputeBisection g, bytes32 id, Trace memory c, Trace memory r) internal {
        _open(g, id, c, r);
        _answer(g, id, r);
    }

    /// @dev One full bisection round: the respondent reveals its proven state at the midpoint, then the challenger
    /// reveals its own. Returns the new interval.
    function _round(DisputeBisection g, bytes32 id, Trace memory c, Trace memory r) internal returns (uint32, uint32) {
        uint32 mid = g.midOf(id);
        vm.prank(respondent);
        g.revealRespondent(id, _at(r, mid));
        vm.prank(challenger);
        g.revealChallenger(id, _at(c, mid));
        DisputeBisection.Claim memory cl = g.claimOf(id);
        return (cl.lo, cl.hi);
    }

    function _converge(DisputeBisection g, bytes32 id, Trace memory c, Trace memory r) internal {
        while (true) {
            DisputeBisection.Claim memory cl = g.claimOf(id);
            if (cl.hi == cl.lo + 1) return;
            _round(g, id, c, r);
        }
    }

    function _decide(DisputeBisection g, bytes32 id, Trace memory c, Trace memory r) internal {
        DisputeBisection.Claim memory cl = g.claimOf(id);
        vm.prank(observer);
        g.decide(id, c.st[cl.lo], c.st[cl.hi], r.st[cl.hi]);
    }

    function _pair(uint32 badIndex) internal pure returns (Trace memory honest, Trace memory faulty) {
        bytes[] memory h = _states(7, STEPS);
        honest = _trace(h);
        faulty = _trace(_corrupt(h, badIndex));
    }

    // ---- 1. the honest side wins -----------------------------------------------------------------------------------

    function test_an_honest_challenger_beats_a_corrupted_trace_and_takes_both_bonds() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-1");
        _start(d, id, honest, faulty);
        _converge(d, id, honest, faulty);
        DisputeBisection.Claim memory c = d.claimOf(id);
        assertEq(c.lo, 4, "the interval must converge on the first differing step");
        assertEq(c.hi, 5, "hi is lo + 1");

        uint256 before = tok.balanceOf(challenger);
        _decide(d, id, honest, faulty);
        assertEq(tok.balanceOf(challenger), before + 2 * BOND, "the winner takes both bonds");
        assertEq(tok.balanceOf(respondent), 10_000 - BOND, "the loser keeps nothing of its bond");
        assertEq(tok.balanceOf(address(d)), 0, "the contract holds nothing after a decision");
        DisputeBisection.Claim memory after_ = d.claimOf(id);
        assertEq(after_.winner, challenger);
        assertEq(uint8(after_.stage), 3);
    }

    function test_a_faulty_challenger_loses_its_bond_to_the_respondent() public {
        (Trace memory honest, Trace memory faulty) = _pair(2);
        bytes32 id = keccak256("claim-2");
        _start(d, id, faulty, honest); // the challenger is the wrong side here
        _converge(d, id, faulty, honest);
        DisputeBisection.Claim memory c = d.claimOf(id);
        assertEq(c.lo, 1, "converges on the step before the challenger's first wrong state");
        assertEq(c.hi, 2);
        uint256 before = tok.balanceOf(respondent);
        vm.expectEmit(address(d));
        emit DisputeBisection.ClaimDecided(id, respondent, 1, false, true);
        _decide(d, id, faulty, honest);
        assertEq(tok.balanceOf(respondent), before + 2 * BOND);
        assertEq(d.claimOf(id).winner, respondent);
    }

    /// @dev A steering game: one side is straight (its tree holds the honest trace), the other twisted (its tree holds
    /// the honest and the corrupted state at every index, equal before the first corrupted step, and it picks one at each
    /// reveal from `choices`).
    struct Steer {
        bytes32 id;
        uint32 steps;
        uint256 choices;
        bytes[] honest;
        bytes[] faulty;
        bytes[] shown; // the twisted side's revealed state per index
        Trace straight;
        TwoFaced twisted;
    }

    /// `tail` = 0 corrupts the value; any other `tail` keeps every value and changes only the bytes after it.
    function _steer(uint32 steps, uint32 badIndex, uint256 choices, bool twistedResponds, uint128 tail) internal returns (Steer memory s) {
        s.steps = uint32(bound(steps, 1, 64));
        badIndex = uint32(bound(badIndex, 1, s.steps));
        s.choices = choices;
        s.honest = _states(5, s.steps);
        s.faulty = tail == 0 ? _corrupt(s.honest, badIndex) : _corruptTail(s.honest, badIndex, tail);
        s.straight = _trace(s.honest);
        s.twisted = _twoFaced(s.honest, s.faulty);
        s.shown = new bytes[](s.steps + 1);
        s.shown[s.steps] = s.faulty[s.steps];
        s.id = keccak256(abi.encodePacked(twistedResponds, s.steps, badIndex, choices, tail));
        if (twistedResponds) {
            vm.prank(challenger);
            d.open(s.id, respondent, s.straight.root, keccak256(s.faulty[s.steps]), s.steps, BOND, _at(s.straight, 0), _at(s.straight, s.steps));
            vm.prank(respondent);
            d.answer(s.id, s.twisted.root, _sp(s.faulty[0], s.twisted.pathsB[0]), _sp(s.faulty[s.steps], s.twisted.pathsB[s.steps]));
        } else {
            vm.prank(challenger);
            d.open(s.id, respondent, s.twisted.root, keccak256(s.honest[s.steps]), s.steps, BOND, _sp(s.honest[0], s.twisted.pathsA[0]), _sp(s.faulty[s.steps], s.twisted.pathsB[s.steps]));
            _answer(d, s.id, s.straight);
        }
        for (uint256 k = 0; d.claimOf(s.id).hi - d.claimOf(s.id).lo > 1; ++k) {
            uint32 mid = d.midOf(s.id);
            bool lie = (s.choices >> k) & 1 == 1;
            s.shown[mid] = lie ? s.faulty[mid] : s.honest[mid];
            DisputeBisection.StateProof memory twisted = lie ? _sp(s.faulty[mid], s.twisted.pathsB[mid]) : _sp(s.honest[mid], s.twisted.pathsA[mid]);
            DisputeBisection.StateProof memory straight = _at(s.straight, mid);
            vm.prank(respondent);
            d.revealRespondent(s.id, twistedResponds ? twisted : straight);
            vm.prank(challenger);
            d.revealChallenger(s.id, twistedResponds ? straight : twisted);
        }
    }

    /// @dev Review finding F4: in r3 the reveals were bare digests, so a faulty respondent could steer the interval to a
    /// step where both traces agreed and win. Now every reveal is proven, and the respondent's tree here holds BOTH the
    /// honest and the faulty state at every index, so it may show either one at each reveal (`choices` picks). Whatever
    /// it shows, the honest challenger must win. Half the runs corrupt only the bytes after the value (review R4-M1).
    function testFuzz_an_honest_challenger_wins_whatever_the_respondent_reveals(
        uint32 steps,
        uint32 badIndex,
        uint256 choices,
        bool viaTail,
        uint128 tail
    ) public {
        Steer memory s = _steer(steps, badIndex, choices, true, viaTail ? uint128(bound(tail, 1, type(uint128).max)) : 0);
        DisputeBisection.Claim memory fin = d.claimOf(s.id);
        vm.prank(observer); // decide refuses any state at hi other than the one each side last proved there
        d.decide(s.id, s.honest[fin.lo], s.honest[fin.hi], s.shown[fin.hi]);
        assertEq(d.claimOf(s.id).winner, challenger, "the honest challenger wins");
    }

    /// @dev The mirror: a twisted challenger against an honest respondent. The honest respondent must win.
    function testFuzz_an_honest_respondent_wins_whatever_the_challenger_reveals(
        uint32 steps,
        uint32 badIndex,
        uint256 choices,
        bool viaTail,
        uint128 tail
    ) public {
        Steer memory s = _steer(steps, badIndex, choices, false, viaTail ? uint128(bound(tail, 1, type(uint128).max)) : 0);
        DisputeBisection.Claim memory fin = d.claimOf(s.id);
        vm.prank(observer);
        d.decide(s.id, s.honest[fin.lo], s.shown[fin.hi], s.honest[fin.hi]);
        assertEq(d.claimOf(s.id).winner, respondent, "the honest respondent wins");
    }

    function test_a_one_step_trace_is_decided_without_any_reveal() public {
        Trace memory honest = _trace(_states(9, 1));
        Trace memory faulty = _trace(_corrupt(_states(9, 1), 1));
        bytes32 id = keccak256("claim-one-step");
        _start(d, id, honest, faulty);
        DisputeBisection.Claim memory c = d.claimOf(id);
        assertEq(c.lo, 0);
        assertEq(c.hi, 1, "a one-step trace is converged as soon as it is answered");
        _decide(d, id, honest, faulty);
        assertEq(d.claimOf(id).winner, challenger);
    }

    /// @dev Review finding R4-M1: the r4 toy verifier compared only the value, so a trace that differs from the true one
    /// only in the bytes after the value converged on a step where both transitions were "valid", and the cheater left
    /// with its bond. The verifier now compares whole states; the cheater loses its bond (the reproduction against the
    /// old verifier is kept in review-t3/).
    function test_a_difference_hidden_in_ignored_bytes_still_loses() public {
        bytes[] memory h = _states(7, STEPS);
        Trace memory honest = _trace(h);
        Trace memory cheat = _trace(_corruptTail(h, 1, 1));
        bytes32 id = keccak256("claim-tail");
        _start(d, id, honest, cheat);
        _converge(d, id, honest, cheat);
        DisputeBisection.Claim memory c = d.claimOf(id);
        assertEq(c.lo, 0);
        assertEq(c.hi, 1);
        _decide(d, id, honest, cheat);
        assertEq(d.claimOf(id).winner, challenger, "the cheater loses its bond instead of forcing a refund");
    }

    function test_the_toy_verifier_accepts_exactly_one_output_per_input() public view {
        bytes memory s0 = _enc(7);
        bytes memory s1 = _enc(7); // step 0: value * 1 + 0
        assertTrue(vm_.verifyStep(0, s0, s1));
        assertFalse(vm_.verifyStep(0, s0, _encTail(7, 1)), "a different state with the same value is not the successor");
        assertFalse(vm_.verifyStep(0, _encTail(7, 1), s1), "a non-canonical input has no successor");
        assertFalse(vm_.verifyStep(0, s0, abi.encodePacked(s1, bytes1(0))), "a state is exactly 32 bytes");
        assertTrue(vm_.verifyStep(1, _enc(7), _enc(15)));
        assertFalse(vm_.verifyStep(1, _enc(7), _enc(14)));
        // review r4.1, finding B4: a short input is not a state (zero-padded it would read as one), and a value whose
        // successor does not fit in 128 bits has none (shifted, it would wrap to a state that is not its successor)
        assertFalse(vm_.verifyStep(0, abi.encodePacked(uint128(7)), s1), "an input is exactly 32 bytes");
        uint128 top = type(uint128).max;
        assertFalse(vm_.verifyStep(1, _enc(top), _enc(top)), "no successor past 128 bits");
        assertTrue(vm_.verifyStep(0, _enc(top), _enc(top)), "the largest value still steps where it fits");
    }

    /// @dev SPEC Section 8.1: the midpoint is `lo + (hi - lo) / 2`, rounded down, so every implementation reveals the same
    /// index. Pinned on odd spans (review r4.1).
    function test_the_midpoint_is_rounded_down() public {
        bytes[] memory h = _states(7, 5);
        Trace memory honest = _trace(h);
        Trace memory faulty = _trace(_corrupt(h, 3));
        bytes32 id = keccak256("claim-mid");
        _start(d, id, honest, faulty);
        assertEq(d.midOf(id), 2, "span 5 from 0");
        (uint32 lo, uint32 hi) = _round(d, id, honest, faulty);
        assertEq(lo, 2);
        assertEq(hi, 5);
        assertEq(d.midOf(id), 3, "span 3 from 2");
    }

    /// @dev Review r4.1, finding B1: every move is published with its terms, so a watcher can follow a game from the logs.
    function test_every_move_is_published_with_its_terms() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-events");
        vm.expectEmit(address(d));
        emit DisputeBisection.StateShown(id, challenger, 0, honest.st[0]);
        vm.expectEmit(address(d));
        emit DisputeBisection.StateShown(id, challenger, STEPS, honest.st[STEPS]);
        vm.expectEmit(address(d));
        emit DisputeBisection.ClaimOpened(id, challenger, respondent, keccak256(honest.st[0]), keccak256(faulty.st[STEPS]), STEPS, BOND);
        _open(d, id, honest, faulty);
        vm.expectEmit(address(d));
        emit DisputeBisection.StateShown(id, respondent, STEPS, faulty.st[STEPS]);
        vm.expectEmit(address(d));
        emit DisputeBisection.ClaimAnswered(id, faulty.root);
        _answer(d, id, faulty);
        // the corrupted step is 5: mid 4 agrees (lo = 4), mid 6 and then mid 5 differ (hi = 6, then 5)
        uint32[3] memory mids = [uint32(4), 6, 5];
        uint32[3] memory los = [uint32(4), 4, 4];
        uint32[3] memory his = [uint32(8), 6, 5];
        for (uint256 k = 0; k < 3; ++k) {
            uint32 m = mids[k];
            assertEq(d.midOf(id), m);
            vm.expectEmit(address(d));
            emit DisputeBisection.StateShown(id, respondent, m, faulty.st[m]);
            vm.prank(respondent);
            d.revealRespondent(id, _at(faulty, m));
            vm.expectEmit(address(d));
            emit DisputeBisection.StateShown(id, challenger, m, honest.st[m]);
            vm.expectEmit(address(d));
            emit DisputeBisection.IntervalNarrowed(id, los[k], his[k], k == 0);
            vm.prank(challenger);
            d.revealChallenger(id, _at(honest, m));
        }
        vm.expectEmit(address(d));
        emit DisputeBisection.ClaimDecided(id, challenger, 4, true, false);
        _decide(d, id, honest, faulty);
    }

    // ---- 2. reveals are proven, and stop at convergence ------------------------------------------------------------

    /// @dev Review finding F3: in r3 a reveal on a converged interval set hi = lo, which bricked `decide` and let the
    /// timeout pay the challenger. Now it reverts and the interval is unchanged.
    function test_a_reveal_on_a_converged_interval_reverts() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-converged");
        _start(d, id, honest, faulty);
        _converge(d, id, honest, faulty);
        uint32 mid = d.midOf(id);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.Converged.selector, uint32(4), uint32(5)));
        vm.prank(respondent);
        d.revealRespondent(id, _at(faulty, mid));
        DisputeBisection.Claim memory c = d.claimOf(id);
        assertEq(c.lo, 4);
        assertEq(c.hi, 5);
        _decide(d, id, honest, faulty);
        assertEq(d.claimOf(id).winner, challenger, "the converged game still settles");
    }

    function test_a_reveal_must_prove_against_the_revealers_own_root_at_the_midpoint() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-reveal-proof");
        _start(d, id, honest, faulty);
        uint32 mid = d.midOf(id);
        // the respondent shows the challenger's state with the challenger's path: not in its own tree
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, respondent, mid));
        vm.prank(respondent);
        d.revealRespondent(id, _at(honest, mid));
        // a state from its own tree, but proven at another index
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, respondent, mid));
        vm.prank(respondent);
        d.revealRespondent(id, _at(faulty, mid + 1));
        vm.prank(respondent);
        d.revealRespondent(id, _at(faulty, mid));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, challenger, mid));
        vm.prank(challenger);
        d.revealChallenger(id, _at(faulty, mid));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, challenger, mid));
        vm.prank(challenger);
        d.revealChallenger(id, _at(honest, mid - 1));
    }

    function test_decide_checks_each_state_against_what_was_revealed() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-decide-states");
        _start(d, id, honest, faulty);
        _converge(d, id, honest, faulty);
        bytes memory lo = honest.st[4];
        bytes memory hiC = honest.st[5];
        bytes memory hiR = faulty.st[5];
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.StateMismatch.selector, address(0), uint32(4)));
        d.decide(id, faulty.st[3], hiC, hiR);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.StateMismatch.selector, challenger, uint32(5)));
        d.decide(id, lo, hiR, hiR);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.StateMismatch.selector, respondent, uint32(5)));
        d.decide(id, lo, hiC, hiC);
        vm.warp(d.claimOf(id).deadline); // still in time at the deadline itself
        d.decide(id, lo, hiC, hiR);
        assertEq(d.claimOf(id).winner, challenger);
    }

    /// @notice PQ-0306 §5.7 (C2): a caller that starves `decide` of gas cannot turn a verifier failure into a verdict.
    /// Under every gas limit the call either reverts and leaves the claim converged and undecided, or decides it for
    /// the honest side, exactly as a fully funded call does. A `try`/`catch` around `verifyStep` would fail this.
    function test_a_gas_starved_decide_reverts_or_decides_for_the_honest_side() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-decide-gas");
        _start(d, id, honest, faulty);
        _converge(d, id, honest, faulty);
        bytes memory call_ = abi.encodeCall(DisputeBisection.decide, (id, honest.st[4], honest.st[5], faulty.st[5]));
        uint256 starved;
        bool decided;
        for (uint256 g = 5_000; g <= 400_000 && !decided; g += 5_000) {
            (bool ok,) = address(d).call{gas: g}(call_);
            DisputeBisection.Claim memory c = d.claimOf(id);
            if (ok) {
                decided = true;
                assertEq(c.winner, challenger, "a decided claim goes to the honest side whatever the gas");
            } else {
                starved += 1;
                assertEq(uint8(c.stage), 2, "a starved call leaves the claim converged");
                assertEq(c.winner, address(0), "and undecided");
            }
        }
        assertGt(starved, 0, "the sweep must reach a starved call");
        assertTrue(decided, "and a funded one");
    }

    function test_decide_before_convergence_reverts() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-early");
        _start(d, id, honest, faulty);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotConverged.selector, uint32(0), uint32(8)));
        d.decide(id, honest.st[0], honest.st[1], faulty.st[1]);
    }

    // ---- 3. timeouts -----------------------------------------------------------------------------------------------

    function test_a_silent_respondent_concedes_and_the_challenger_gets_its_bond_back() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-3");
        _open(d, id, honest, faulty);
        vm.warp(block.timestamp + 61);
        uint256 before = tok.balanceOf(challenger);
        vm.expectEmit(address(d));
        emit DisputeBisection.Forfeited(id, respondent, challenger);
        vm.prank(observer);
        d.forfeit(id);
        assertEq(tok.balanceOf(challenger), before + BOND, "only the challenger's own bond comes back");
        assertEq(tok.balanceOf(address(d)), 0);
        assertEq(d.claimOf(id).winner, challenger);
    }

    function test_the_answer_deadline_is_inclusive_and_forfeit_starts_one_second_later() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 a = keccak256("claim-edge-a");
        bytes32 b = keccak256("claim-edge-b");
        _open(d, a, honest, faulty);
        _open(d, b, honest, faulty);
        uint64 deadline = d.claimOf(a).deadline;
        assertEq(deadline, block.timestamp + 60, "the respondent has the answer window (60 s here), not a turn (30 s)");
        vm.warp(deadline);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlineNotPassed.selector, a, deadline));
        d.forfeit(a);
        _answer(d, a, faulty); // still in time at the deadline itself
        assertEq(d.claimOf(a).deadline, deadline + 30, "the answer starts the respondent's first turn");
        vm.warp(uint256(deadline) + 1);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlinePassed.selector, b, deadline));
        vm.prank(respondent);
        d.answer(b, faulty.root, _at(faulty, 0), _at(faulty, STEPS));
        d.forfeit(b);
        assertEq(uint8(d.claimOf(b).stage), 3);
    }

    function test_a_silent_challenger_mid_game_loses_its_bond() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-5");
        _start(d, id, honest, faulty);
        uint32 mid = d.midOf(id);
        vm.prank(respondent);
        d.revealRespondent(id, _at(faulty, mid));
        vm.warp(block.timestamp + 31); // the challenger never reveals
        uint256 before = tok.balanceOf(respondent);
        vm.expectEmit(address(d));
        emit DisputeBisection.Forfeited(id, challenger, respondent);
        d.forfeit(id);
        assertEq(tok.balanceOf(respondent), before + 2 * BOND, "the silent challenger loses its bond");
        assertEq(d.claimOf(id).winner, respondent);
        assertEq(uint8(d.claimOf(id).stage), 3);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.AlreadyDecided.selector, id));
        d.forfeit(id); // review finding R4-M2: a second forfeit must not pay again from other claims' bonds
    }

    function test_a_silent_respondent_mid_game_loses_its_bond() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-5b");
        _start(d, id, honest, faulty);
        _round(d, id, honest, faulty);
        vm.warp(block.timestamp + 31); // the respondent never reveals in round two
        uint256 before = tok.balanceOf(challenger);
        vm.expectEmit(address(d));
        emit DisputeBisection.Forfeited(id, respondent, challenger);
        d.forfeit(id);
        assertEq(tok.balanceOf(challenger), before + 2 * BOND);
        assertEq(d.claimOf(id).winner, challenger);
        assertEq(uint8(d.claimOf(id).stage), 3);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.AlreadyDecided.selector, id));
        d.forfeit(id);
    }

    /// @dev Review question Q6: a converged game nobody settles in time refunds each side its own bond; the side that
    /// happened to move last no longer collects both.
    function test_a_converged_game_nobody_settles_refunds_each_side() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-unsettled");
        _start(d, id, honest, faulty);
        _converge(d, id, honest, faulty);
        vm.warp(uint256(d.claimOf(id).deadline) + 1);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlinePassed.selector, id, d.claimOf(id).deadline));
        d.decide(id, honest.st[4], honest.st[5], faulty.st[5]);
        vm.expectEmit(true, false, false, false, address(d));
        emit DisputeBisection.Unresolved(id);
        d.forfeit(id);
        assertEq(tok.balanceOf(challenger), 10_000, "the challenger's bond comes back");
        assertEq(tok.balanceOf(respondent), 10_000, "the respondent's bond comes back");
        assertEq(tok.balanceOf(address(d)), 0);
        DisputeBisection.Claim memory c = d.claimOf(id);
        assertEq(c.winner, address(0), "nobody won");
        assertEq(uint8(c.stage), 3);
    }

    // ---- 4. a broken verifier --------------------------------------------------------------------------------------

    function _brokenGame(IStepVerifier v, bytes32 id) internal returns (DisputeBisection g, Trace memory honest, Trace memory faulty) {
        g = new DisputeBisection(v, IDisputeToken(address(tok)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        _approve(g);
        (honest, faulty) = _pair(5);
        _start(g, id, honest, faulty);
        _converge(g, id, honest, faulty);
    }

    /// @dev The two states at hi differ and the state at lo is shared, so "both valid" can only come from a verifier
    /// that is not a function. r3 paid the respondent here (the tie rule F4 exploited); now nothing moves.
    function test_a_verifier_that_accepts_everything_decides_nothing() public {
        bytes32 id = keccak256("claim-6");
        (DisputeBisection g, Trace memory honest, Trace memory faulty) = _brokenGame(new AlwaysTrue(), id);
        uint256 held = tok.balanceOf(address(g));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.Undecidable.selector, true));
        g.decide(id, honest.st[4], honest.st[5], faulty.st[5]);
        assertEq(tok.balanceOf(address(g)), held);
        assertEq(uint8(g.claimOf(id).stage), 2, "the dispute stays open");
    }

    function test_a_verifier_that_refuses_everything_moves_no_money_and_times_out_into_refunds() public {
        bytes32 id = keccak256("claim-7");
        (DisputeBisection g, Trace memory honest, Trace memory faulty) = _brokenGame(new AlwaysFalse(), id);
        uint256 held = tok.balanceOf(address(g));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.Undecidable.selector, false));
        g.decide(id, honest.st[4], honest.st[5], faulty.st[5]);
        assertEq(tok.balanceOf(address(g)), held, "an undecidable dispute must not move money");
        assertEq(uint8(g.claimOf(id).stage), 2, "the dispute stays open");
        vm.warp(block.timestamp + 31);
        g.forfeit(id);
        assertEq(tok.balanceOf(challenger), 10_000);
        assertEq(tok.balanceOf(respondent), 10_000);
        assertEq(g.claimOf(id).winner, address(0));
    }

    // ---- 5. tokens -------------------------------------------------------------------------------------------------

    function test_a_token_that_moves_nothing_cannot_be_used() public {
        NoopToken noop = new NoopToken();
        DisputeBisection g = new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(noop)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        (Trace memory honest, Trace memory faulty) = _pair(5);
        vm.expectRevert(DisputeBisection.TokenMisbehaved.selector);
        _open(g, keccak256("claim-noop"), honest, faulty);
    }

    /// @dev Review r4.3 (finding R43-4): a call to an address without code succeeds with no data, which the transfer rule
    /// accepts, so a token address with no code must fail at the first balance read, before any transfer is attempted.
    function test_a_token_without_code_fails_at_the_first_balance_read() public {
        address nocode = address(0xC0DE);
        assertEq(nocode.code.length, 0);
        DisputeBisection g = new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(nocode), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-nocode");
        vm.expectCall(nocode, abi.encodeCall(IDisputeToken.balanceOf, (address(g))), 1);
        vm.expectCall(nocode, abi.encodeWithSelector(IDisputeToken.transferFrom.selector), 0);
        vm.expectRevert(bytes(""));
        _open(g, id, honest, faulty);
        assertEq(uint8(g.claimOf(id).stage), 0);
    }

    /// @dev Review finding F5: the payout guard had no test. A token that takes deposits but reports a payout it never
    /// makes must revert every settlement, leaving the claim and the balances as they were.
    function test_a_token_that_does_not_pay_out_cannot_settle() public {
        StingyToken stingy = new StingyToken();
        DisputeBisection g = new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(stingy)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        stingy.mint(challenger, 10_000);
        stingy.mint(respondent, 10_000);
        vm.prank(challenger);
        stingy.approve(address(g), type(uint256).max);
        vm.prank(respondent);
        stingy.approve(address(g), type(uint256).max);
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 a = keccak256("claim-stingy-decide");
        bytes32 b = keccak256("claim-stingy-forfeit");
        _start(g, a, honest, faulty);
        _converge(g, a, honest, faulty);
        _open(g, b, honest, faulty);
        vm.expectRevert(DisputeBisection.TokenMisbehaved.selector);
        g.decide(a, honest.st[4], honest.st[5], faulty.st[5]);
        assertEq(uint8(g.claimOf(a).stage), 2);
        vm.warp(block.timestamp + 61);
        vm.expectRevert(DisputeBisection.TokenMisbehaved.selector);
        g.forfeit(b);
        assertEq(uint8(g.claimOf(b).stage), 1);
        assertEq(stingy.balanceOf(address(g)), 3 * BOND, "every bond is still held");
    }

    /// @dev Review finding F1: `open` and `answer` now write their state before the token call, so a token that calls
    /// back into the same claim meets `ClaimExists` / `BadStage`. (In r3 the same reentry already reverted the outer call
    /// on the balance-delta check; the reproduction is kept in review-t3/.)
    function test_a_reentrant_token_meets_the_written_state() public {
        HookToken ht = new HookToken();
        DisputeBisection g = new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(ht)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        ht.mint(challenger, 10_000);
        ht.mint(respondent, 10_000);
        vm.prank(challenger);
        ht.approve(address(g), type(uint256).max);
        vm.prank(respondent);
        ht.approve(address(g), type(uint256).max);
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-reentry");
        bytes memory openCall = abi.encodeCall(
            DisputeBisection.open,
            (id, respondent, honest.root, keccak256(faulty.st[STEPS]), STEPS, BOND, _at(honest, 0), _at(honest, STEPS))
        );
        ht.arm(address(g), openCall);
        _open(g, id, honest, faulty);
        assertEq(ht.innerRevert(), abi.encodeWithSelector(DisputeBisection.ClaimExists.selector, id));
        assertEq(ht.balanceOf(address(g)), BOND, "one bond pulled");
        bytes memory answerCall =
            abi.encodeCall(DisputeBisection.answer, (id, faulty.root, _at(faulty, 0), _at(faulty, STEPS)));
        ht.arm(address(g), answerCall);
        _answer(g, id, faulty);
        assertEq(ht.innerRevert(), abi.encodeWithSelector(DisputeBisection.BadStage.selector, id, uint8(2)));
        assertEq(ht.balanceOf(address(g)), 2 * BOND, "two bonds pulled");
    }

    function test_a_token_that_refuses_a_transfer_is_named() public {
        RefusingToken rt = new RefusingToken();
        DisputeBisection g = new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(rt)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        rt.mint(challenger, 10_000);
        vm.prank(challenger);
        rt.approve(address(g), type(uint256).max);
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-refused");
        rt.set(true, false);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.TransferFailed.selector, challenger, BOND));
        _open(g, id, honest, faulty);
        rt.set(false, false);
        _open(g, id, honest, faulty);
        vm.warp(block.timestamp + 61);
        rt.set(false, true);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.TransferFailed.selector, challenger, BOND));
        g.forfeit(id);
        assertEq(uint8(g.claimOf(id).stage), 1, "nothing changed");
        assertEq(rt.balanceOf(address(g)), BOND);
    }

    /// @dev Review r4.1, finding A-M3: the token's answer is read as SafeERC20 reads it. A dirty word, a short return, a
    /// bare revert or a longer answer whose first word is 0 is a refusal, named `TransferFailed`, on a deposit and on a
    /// payout alike; a longer answer whose first word is 1 is success (review r4.2, finding R42-3). No return data is
    /// success too (`test_a_token_that_returns_nothing_still_works`).
    function test_a_token_answer_other_than_true_or_nothing_is_a_named_refusal() public {
        OddToken ot = new OddToken();
        DisputeBisection g = new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(ot)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        ot.mint(challenger, 10_000);
        vm.prank(challenger);
        ot.approve(address(g), type(uint256).max);
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-odd");
        uint8[4] memory refusals = [uint8(2), 3, 4, 6];
        for (uint256 k = 0; k < 4; ++k) {
            ot.set(refusals[k], 0);
            vm.expectRevert(abi.encodeWithSelector(DisputeBisection.TransferFailed.selector, challenger, BOND));
            _open(g, id, honest, faulty);
        }
        ot.set(5, 0); // two words, the first 1: a deposit
        _open(g, id, honest, faulty);
        assertEq(ot.balanceOf(address(g)), BOND);
        vm.warp(block.timestamp + 61);
        for (uint256 k = 0; k < 4; ++k) {
            ot.set(0, refusals[k]);
            vm.expectRevert(abi.encodeWithSelector(DisputeBisection.TransferFailed.selector, challenger, BOND));
            g.forfeit(id);
        }
        assertEq(uint8(g.claimOf(id).stage), 1, "nothing changed");
        ot.set(0, 5); // two words, the first 1: a payout
        g.forfeit(id);
        assertEq(ot.balanceOf(challenger), 10_000);
        assertEq(ot.balanceOf(address(g)), 0);
    }

    /// @dev Review r4.1, finding A-M1: the converged refund pays both sides in one transaction. A refused payout leaves the
    /// claim as it was, both bonds held, and the refund goes through once the token pays again.
    function test_a_refused_refund_leaves_both_bonds_for_a_later_forfeit() public {
        RefusingToken rt = new RefusingToken();
        DisputeBisection g = new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(rt)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        rt.mint(challenger, 10_000);
        rt.mint(respondent, 10_000);
        vm.prank(challenger);
        rt.approve(address(g), type(uint256).max);
        vm.prank(respondent);
        rt.approve(address(g), type(uint256).max);
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-refused-refund");
        _start(g, id, honest, faulty);
        _converge(g, id, honest, faulty);
        vm.warp(uint256(g.claimOf(id).deadline) + 1);
        // only the respondent is refused: the challenger's refund, paid first, is undone with the rest (review r4.2, R42-4)
        rt.block_(respondent);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.TransferFailed.selector, respondent, BOND));
        g.forfeit(id);
        assertEq(rt.balanceOf(challenger), 10_000 - BOND, "the challenger's refund was undone");
        rt.block_(address(0));
        rt.set(false, true);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.TransferFailed.selector, challenger, BOND));
        g.forfeit(id);
        assertEq(uint8(g.claimOf(id).stage), 2, "still converged, nothing paid");
        assertEq(rt.balanceOf(address(g)), 2 * BOND);
        rt.set(false, false);
        g.forfeit(id);
        assertEq(rt.balanceOf(challenger), 10_000);
        assertEq(rt.balanceOf(respondent), 10_000);
        assertEq(rt.balanceOf(address(g)), 0);
    }

    /// @dev Review r4.1, finding B3: a token that returns nothing (USDT style) is a working token; the game reads empty
    /// return data as success and still checks the balance.
    function test_a_token_that_returns_nothing_still_works() public {
        SilentToken st = new SilentToken();
        DisputeBisection g = new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(st)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        st.mint(challenger, 10_000);
        st.mint(respondent, 10_000);
        vm.prank(challenger);
        st.approve(address(g), type(uint256).max);
        vm.prank(respondent);
        st.approve(address(g), type(uint256).max);
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-silent-token");
        _start(g, id, honest, faulty);
        assertEq(st.balanceOf(address(g)), 2 * BOND);
        _converge(g, id, honest, faulty);
        _decide(g, id, honest, faulty);
        assertEq(st.balanceOf(challenger), 10_000 + BOND);
        assertEq(st.balanceOf(respondent), 10_000 - BOND);
        assertEq(st.balanceOf(address(g)), 0);
    }

    // ---- 6. the logs are enough to settle --------------------------------------------------------------------------

    /// @dev Review finding R4-L3: `decide` needs the opponent's state bytes, and a reveal made through a contract leaves
    /// them only in an internal call. Every proven state but the respondent's state 0 (the challenger's, by hash) is now in
    /// a `StateShown` event; a third party that reads only the logs and `claimOf` settles the game.
    function test_anyone_can_settle_from_the_logs_alone() public {
        _settleFromLogs(3, keccak256("claim-logs")); // converges on (2, 3)
        // converges on (0, 1): the shared state is state 0, which only the challenger's `open` publishes (review r4.2, R42-4)
        _settleFromLogs(1, keccak256("claim-logs-0"));
    }

    function _settleFromLogs(uint32 bad, bytes32 id) internal {
        (Trace memory honest, Trace memory faulty) = _pair(bad);
        vm.recordLogs();
        _start(d, id, honest, faulty);
        _converge(d, id, honest, faulty);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        DisputeBisection.Claim memory c = d.claimOf(id);
        bytes memory lo;
        bytes memory hiC;
        bytes memory hiR;
        bytes32 topic = keccak256("StateShown(bytes32,address,uint32,bytes)");
        uint256 shown;
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter != address(d) || logs[i].topics[0] != topic || logs[i].topics[1] != id) continue;
            ++shown;
            address party = address(uint160(uint256(logs[i].topics[2])));
            (uint32 index, bytes memory state) = abi.decode(logs[i].data, (uint32, bytes));
            if (index == c.lo) lo = state;
            if (index == c.hi && party == challenger) hiC = state;
            if (index == c.hi && party == respondent) hiR = state;
        }
        assertEq(c.lo, bad - 1);
        assertEq(shown, 3 + 2 * 3, "open shows two states, answer one, and each of three rounds two");
        vm.prank(observer);
        d.decide(id, lo, hiC, hiR);
        assertEq(d.claimOf(id).winner, challenger);
    }

    // ---- 7. malformed input ----------------------------------------------------------------------------------------

    function test_constructor_rejects_zero_inputs() public {
        vm.expectRevert(DisputeBisection.ZeroAddress.selector);
        new DisputeBisection(IStepVerifier(address(0)), IDisputeToken(address(tok)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        vm.expectRevert(DisputeBisection.ZeroAddress.selector);
        new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(0)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        vm.expectRevert(DisputeBisection.ZeroWindow.selector);
        new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(tok)), DisputeBisection.Timing(0, 30, 30, 0, 0), MAX_STATE, address(0));
        vm.expectRevert(DisputeBisection.ZeroWindow.selector);
        new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(tok)), DisputeBisection.Timing(60, 0, 30, 0, 0), MAX_STATE, address(0));
        vm.expectRevert(DisputeBisection.ZeroStateSize.selector);
        new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(tok)), DisputeBisection.Timing(60, 30, 30, 0, 0), 0, address(0));
        assertEq(d.maxStateBytes(), MAX_STATE);
    }

    function _long(bytes memory s) internal pure returns (bytes memory) {
        return abi.encodePacked(s, bytes1(0x01));
    }

    function _with(bytes[] memory st, uint256 i, bytes memory v) internal pure returns (bytes[] memory out) {
        out = new bytes[](st.length);
        for (uint256 k = 0; k < st.length; ++k) {
            out[k] = st[k];
        }
        out[i] = v;
    }

    /// @dev Review r4.2, finding R42-1: every state either side proves is held to the cap, so `decide`, which carries three
    /// of them, has a bounded size. Without it a side could reveal through a contract, paying nothing for calldata, a state
    /// too large for any `decide` to carry, and force the refund. Each of the six places a state is proven refuses one byte
    /// over the cap, with a valid proof, so only the cap stops it (for the respondent's state 0 the start check would also
    /// refuse it); a state of exactly the cap is what every other test uses.
    function test_a_state_longer_than_the_cap_is_refused_wherever_it_is_proven() public {
        bytes[] memory h = _states(7, STEPS);
        Trace memory honest = _trace(h);
        Trace memory faulty = _trace(_corrupt(h, 5));
        bytes memory e = abi.encodeWithSelector(DisputeBisection.StateTooLarge.selector, MAX_STATE + 1, MAX_STATE);
        // open: the challenger's state 0, then its state `steps`
        vm.expectRevert(e);
        _open(d, keccak256("cap-0"), _trace(_with(h, 0, _long(h[0]))), faulty);
        vm.expectRevert(e);
        _open(d, keccak256("cap-0"), _trace(_with(h, STEPS, _long(h[STEPS]))), faulty);
        // answer: the respondent's state `steps` (the disputed output), and its state 0
        Trace memory longOut = _trace(_with(faulty.st, STEPS, _long(faulty.st[STEPS])));
        _open(d, keccak256("cap-1"), honest, longOut);
        vm.expectRevert(e);
        _answer(d, keccak256("cap-1"), longOut);
        Trace memory longIn = _trace(_with(faulty.st, 0, _long(h[0])));
        _open(d, keccak256("cap-2"), honest, longIn);
        vm.expectRevert(e);
        _answer(d, keccak256("cap-2"), longIn);
        // the respondent's reveal (mid 4)
        Trace memory longMid = _trace(_with(faulty.st, 4, _long(h[4])));
        _start(d, keccak256("cap-3"), honest, longMid);
        assertEq(d.midOf(keccak256("cap-3")), 4);
        vm.expectRevert(e);
        vm.prank(respondent);
        d.revealRespondent(keccak256("cap-3"), _at(longMid, 4));
        // the challenger's reveal (mid 4), after a valid respondent reveal
        Trace memory longC = _trace(_with(h, 4, _long(h[4])));
        _start(d, keccak256("cap-4"), longC, faulty);
        vm.prank(respondent);
        d.revealRespondent(keccak256("cap-4"), _at(faulty, 4));
        vm.expectRevert(e);
        vm.prank(challenger);
        d.revealChallenger(keccak256("cap-4"), _at(longC, 4));
    }

    function test_open_rejects_degenerate_input() public {
        (Trace memory h, Trace memory f) = _pair(5);
        bytes32 out = keccak256(f.st[STEPS]);
        bytes32 x = keccak256("x");
        DisputeBisection.StateProof memory s0 = _at(h, 0);
        DisputeBisection.StateProof memory sN = _at(h, STEPS);
        vm.startPrank(challenger);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.SameParty.selector, challenger));
        d.open(x, challenger, h.root, out, STEPS, BOND, s0, sN);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.SameParty.selector, address(0)));
        d.open(x, address(0), h.root, out, STEPS, BOND, s0, sN);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BadTrace.selector, uint32(0)));
        d.open(x, respondent, h.root, out, 0, BOND, s0, sN);
        vm.expectRevert(DisputeBisection.ZeroBond.selector);
        d.open(x, respondent, h.root, out, STEPS, 0, s0, sN);
        uint256 tooBig = type(uint256).max / 2 + 1;
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BondTooLarge.selector, tooBig));
        d.open(x, respondent, h.root, out, STEPS, tooBig, s0, sN);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, challenger, uint32(0)));
        d.open(x, respondent, h.root, out, STEPS, BOND, _at(h, 1), sN);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, challenger, STEPS));
        d.open(x, respondent, h.root, out, STEPS, BOND, s0, _at(f, STEPS));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, challenger, uint32(7)));
        d.open(x, respondent, h.root, out, 7, BOND, s0, sN);
        bytes32 own = keccak256(h.st[STEPS]);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.SameOutput.selector, own));
        d.open(x, respondent, h.root, own, STEPS, BOND, s0, sN);
        vm.stopPrank();
    }

    /// @dev Review finding F2: `2 x bond` must not overflow at payout. The largest accepted bond pays out in full.
    function test_the_largest_accepted_bond_still_pays_out() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        uint256 big = type(uint256).max / 2;
        TestToken t2 = new TestToken();
        DisputeBisection g = new DisputeBisection(IStepVerifier(address(vm_)), IDisputeToken(address(t2)), DisputeBisection.Timing(60, 30, 30, 0, 0), MAX_STATE, address(0));
        t2.mint(challenger, big);
        t2.mint(respondent, big);
        vm.prank(challenger);
        t2.approve(address(g), type(uint256).max);
        vm.prank(respondent);
        t2.approve(address(g), type(uint256).max);
        bytes32 id = keccak256("claim-big");
        vm.prank(challenger);
        g.open(id, respondent, honest.root, keccak256(faulty.st[STEPS]), STEPS, big, _at(honest, 0), _at(honest, STEPS));
        _answer(g, id, faulty);
        _converge(g, id, honest, faulty);
        _decide(g, id, honest, faulty);
        assertEq(t2.balanceOf(challenger), 2 * big);
    }

    function test_answer_must_start_from_the_claims_input_and_end_in_the_disputed_output() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        Trace memory other = _trace(_states(8, STEPS)); // a different input
        bytes32 id = keccak256("claim-terms");
        _open(d, id, honest, faulty);
        vm.startPrank(respondent);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.StartMismatch.selector, id));
        d.answer(id, other.root, _at(other, 0), _at(other, STEPS));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.OutputMismatch.selector, id));
        d.answer(id, honest.root, _at(honest, 0), _at(honest, STEPS)); // ends in the challenger's output, not its own
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, respondent, uint32(0)));
        d.answer(id, faulty.root, _at(honest, 0), _at(faulty, STEPS)); // honest path, not in the respondent's tree
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, respondent, STEPS));
        d.answer(id, faulty.root, _at(faulty, 0), _at(faulty, STEPS - 1));
        d.answer(id, faulty.root, _at(faulty, 0), _at(faulty, STEPS));
        vm.stopPrank();
        assertEq(uint8(d.claimOf(id).stage), 2);
    }

    // ---- 8. stages and turns ---------------------------------------------------------------------------------------

    function test_a_claim_cannot_be_reopened_or_answered_twice() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-10");
        _open(d, id, honest, faulty);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ClaimExists.selector, id));
        _open(d, id, honest, faulty);
        _answer(d, id, faulty);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BadStage.selector, id, uint8(2)));
        _answer(d, id, faulty);
    }

    function test_a_finished_claim_accepts_no_further_move() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-done");
        _start(d, id, honest, faulty);
        _converge(d, id, honest, faulty);
        _decide(d, id, honest, faulty);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.AlreadyDecided.selector, id));
        d.forfeit(id);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BadStage.selector, id, uint8(3)));
        d.decide(id, honest.st[4], honest.st[5], faulty.st[5]);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BadStage.selector, id, uint8(3)));
        vm.prank(respondent);
        d.revealRespondent(id, _at(faulty, 4));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BadStage.selector, id, uint8(3)));
        vm.prank(challenger);
        d.revealChallenger(id, _at(honest, 4));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BadStage.selector, id, uint8(3)));
        _answer(d, id, faulty);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ClaimExists.selector, id));
        _open(d, id, honest, faulty);

        bytes32 lapsed = keccak256("claim-lapsed");
        _start(d, lapsed, honest, faulty);
        _converge(d, lapsed, honest, faulty);
        vm.warp(block.timestamp + 31);
        d.forfeit(lapsed);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BadStage.selector, lapsed, uint8(3)));
        d.decide(lapsed, honest.st[4], honest.st[5], faulty.st[5]);
    }

    function test_an_unknown_claim_accepts_no_move() public {
        bytes32 id = keccak256("nobody");
        (Trace memory honest,) = _pair(5);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.UnknownClaim.selector, id));
        d.forfeit(id);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.UnknownClaim.selector, id));
        d.decide(id, honest.st[0], honest.st[1], honest.st[1]);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.UnknownClaim.selector, id));
        _answer(d, id, honest);
    }

    function test_only_the_parties_may_move_and_only_in_turn() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-12");
        _open(d, id, honest, faulty);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotParty.selector, observer));
        vm.prank(observer);
        d.answer(id, faulty.root, _at(faulty, 0), _at(faulty, STEPS));
        _answer(d, id, faulty);
        uint32 mid = d.midOf(id);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotYourTurn.selector, id, uint8(0)));
        vm.prank(challenger);
        d.revealChallenger(id, _at(honest, mid));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotParty.selector, challenger));
        vm.prank(challenger);
        d.revealRespondent(id, _at(faulty, mid));
        vm.prank(respondent);
        d.revealRespondent(id, _at(faulty, mid));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotYourTurn.selector, id, uint8(1)));
        vm.prank(respondent);
        d.revealRespondent(id, _at(faulty, mid));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotParty.selector, respondent));
        vm.prank(respondent);
        d.revealChallenger(id, _at(honest, mid));
    }

    function test_a_reveal_after_the_turn_deadline_reverts() public {
        (Trace memory honest, Trace memory faulty) = _pair(5);
        bytes32 id = keccak256("claim-late");
        _start(d, id, honest, faulty);
        uint32 mid = d.midOf(id);
        uint64 deadline = d.claimOf(id).deadline;
        vm.warp(uint256(deadline) + 1);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlinePassed.selector, id, deadline));
        vm.prank(respondent);
        d.revealRespondent(id, _at(faulty, mid));
        vm.warp(deadline);
        vm.prank(respondent);
        d.revealRespondent(id, _at(faulty, mid));
        assertEq(d.claimOf(id).deadline, deadline + 30, "a reveal restarts the clock for the other side");
        deadline = d.claimOf(id).deadline;
        vm.warp(deadline);
        vm.prank(challenger);
        d.revealChallenger(id, _at(honest, mid));
        assertEq(d.claimOf(id).deadline, deadline + 30, "and so does the challenger's");
        deadline = d.claimOf(id).deadline;
        mid = d.midOf(id);
        vm.warp(deadline);
        vm.prank(respondent);
        d.revealRespondent(id, _at(faulty, mid));
        deadline = d.claimOf(id).deadline;
        vm.warp(uint256(deadline) + 1);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlinePassed.selector, id, deadline));
        vm.prank(challenger);
        d.revealChallenger(id, _at(honest, mid));
    }

    // ---- 9. the interval property ---------------------------------------------------------------------------------

    function testFuzz_the_interval_always_strictly_halves(uint32 steps, uint32 badIndex) public {
        steps = uint32(bound(steps, 1, 64));
        badIndex = uint32(bound(badIndex, 1, steps));
        bytes[] memory h = _states(5, steps);
        Trace memory honest = _trace(h);
        Trace memory faulty = _trace(_corrupt(h, badIndex));
        bytes32 id = keccak256(abi.encodePacked("fuzz", steps, badIndex));
        _start(d, id, honest, faulty);
        uint32 prevLo = 0;
        uint32 prevHi = steps;
        while (true) {
            DisputeBisection.Claim memory c = d.claimOf(id);
            if (c.hi == c.lo + 1) break;
            (uint32 lo, uint32 hi) = _round(d, id, honest, faulty);
            assertTrue(hi > lo, "the interval never empties");
            assertTrue(hi - lo < prevHi - prevLo, "the interval strictly shrinks");
            assertTrue(lo >= c.lo && hi <= c.hi, "the interval only narrows inside itself");
            assertTrue((hi - lo) <= (c.hi - c.lo + 1) / 2, "each round at least halves it (rounded up)");
            prevLo = lo;
            prevHi = hi;
        }
        DisputeBisection.Claim memory fin = d.claimOf(id);
        assertEq(fin.lo + 1, fin.hi);
        assertEq(fin.hi, badIndex, "the game converges on the first corrupted state");
        assertEq(fin.loHash, keccak256(h[fin.lo]), "both roots hold the honest state at lo");
    }
}
