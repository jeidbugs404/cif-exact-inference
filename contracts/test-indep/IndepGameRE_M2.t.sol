// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import "../src/DisputeBisection.sol";
import {ToyVM} from "../test/ToyVM.sol";
import {ToyTraceSpec} from "../test/ToyTraceSpec.sol";
import {TraceKit} from "../test/TraceKit.sol";

/// @dev Minimal bond token: every transfer really moves tokens.
contract BondTokenM2 {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address s, uint256 a) external returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function transfer(address to, uint256 a) external returns (bool) {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}

contract IndepGameREM2Test is Test, TraceKit {
    BondTokenM2 token;
    ToyTraceSpec spec;
    DisputeBisection game;

    // IS-RE fix B (lead, 2026-11-14): with the test contract as `opener`, the caller of `openPrefix` is the challenger (RE-1).
    address immutable CHALLENGER = address(this);
    address constant RESPONDENT = address(0xB0B);
    uint256 constant BOND = 10 ether;
    uint32 constant H = 3; // the prefix index; the receipt's steps are larger
    uint32 constant STEPS = 8; // the receipt's trace length

    function setUp() public {
        token = new BondTokenM2();
        spec = new ToyTraceSpec();
        game = new DisputeBisection(
            spec,
            IDisputeToken(address(token)),
            DisputeBisection.Timing(100, 50, 60, 10, 10),
            32,
            address(this)
        );
        token.mint(CHALLENGER, 100 ether);
        token.mint(RESPONDENT, 100 ether);
        vm.prank(CHALLENGER);
        token.approve(address(game), type(uint256).max);
        vm.prank(RESPONDENT);
        token.approve(address(game), type(uint256).max);
    }

    /// @dev The receipt's length, with the tail final from `H` on (ToyVM: a nonzero tail is final).
    function _challengerTree() internal pure returns (Trace memory) {
        return _trace(_corruptTail(_states(1234, STEPS), H, 1));
    }

    function _honestTree() internal pure returns (Trace memory) {
        return _trace(_states(1234, STEPS));
    }

    /// @dev The same trace, padded: its state at `H` is already final.
    function _paddedTree() internal pure returns (Trace memory) {
        return _trace(_corruptTail(_states(1234, STEPS), H, 2));
    }

    function _openPrefix(bytes32 id, Trace memory ct) internal {
        game.openPrefix(id, RESPONDENT, ct.root, H, BOND, _at(ct, 0), _at(ct, H));
    }

    function _answer(bytes32 id, Trace memory rt) internal {
        vm.prank(RESPONDENT);
        game.answer(id, rt.root, _at(rt, 0), _at(rt, H));
    }

    function test_M2_openPrefix_refusesZeroH() public {
        bytes32 id = keccak256("m2/zero-h");
        Trace memory ct = _challengerTree();
        // AMBIGUOUS: the rule bars `0 < h < steps`, but `openPrefix` takes no
        // `steps`; the h = 0 refusal is read off RE-1's `BadTrace(steps)` guard.
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BadTrace.selector, uint32(0)));
        game.openPrefix(id, RESPONDENT, ct.root, 0, BOND, _at(ct, 0), _at(ct, 0));
    }

    function test_M2_openPrefix_refusesNonFinalChallengerState() public {
        bytes32 id = keccak256("m2/non-final");
        Trace memory ct = _honestTree(); // a ToyVM state with a zero tail is not final
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotFinal.selector, id));
        game.openPrefix(id, RESPONDENT, ct.root, H, BOND, _at(ct, 0), _at(ct, H));
        // IS-RE fix C (lead, 2026-11-14): no rule gives `claimOf` a revert; a reverting call changes nothing (RE-1).
        assertEq(uint256(game.claimOf(id).stage), 0);
    }

    function test_M2_openPrefix_recordsPrefixClaim() public {
        bytes32 id = keccak256("m2/open");
        Trace memory ct = _challengerTree();
        _openPrefix(id, ct);
        DisputeBisection.Claim memory c = game.claimOf(id);
        assertTrue(c.prefix);
        assertEq(uint256(c.steps), uint256(H));
        assertEq(c.bond, BOND);
        assertEq(uint256(c.stage), 1);
        assertEq(c.startHash, keccak256(ct.st[0]));
        assertEq(c.outputHash, bytes32(0));
        assertEq(token.balanceOf(CHALLENGER), 90 ether);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ClaimExists.selector, id));
        _openPrefix(id, ct);
    }

    function test_M2_answer_paddedLosesAtOnce() public {
        bytes32 id = keccak256("m2/padded");
        Trace memory ct = _challengerTree();
        Trace memory rt = _paddedTree();
        _openPrefix(id, ct);
        _answer(id, rt);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(id);
        assertEq(uint256(stage), 3);
        assertEq(winner, CHALLENGER);
        assertEq(uint256(cause), uint256(game.CAUSE_PADDED()));
        assertEq(token.balanceOf(CHALLENGER), 110 ether);
        assertEq(token.balanceOf(RESPONDENT), 90 ether);
        assertEq(token.balanceOf(address(game)), 0);
    }

    function test_M2_answer_nonFinalEntersBisection() public {
        bytes32 id = keccak256("m2/bisect");
        Trace memory ct = _challengerTree();
        Trace memory rt = _honestTree();
        _openPrefix(id, ct);
        _answer(id, rt);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(id);
        assertEq(uint256(stage), 2);
        assertEq(winner, address(0));
        assertEq(uint256(cause), uint256(game.CAUSE_NONE()));
        DisputeBisection.Claim memory c = game.claimOf(id);
        assertEq(uint256(c.lo), 0);
        assertEq(uint256(c.hi), uint256(H));
        assertEq(token.balanceOf(address(game)), 2 * BOND);
        assertEq(token.balanceOf(CHALLENGER), 90 ether);
        assertEq(token.balanceOf(RESPONDENT), 90 ether);
    }

    function test_M2_silenceConcedesByForfeit() public {
        bytes32 id = keccak256("m2/silent");
        _openPrefix(id, _challengerTree());
        uint256 dl = game.deadlineOf(id);
        vm.warp(dl + 1);
        game.forfeit(id);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(id);
        assertEq(uint256(stage), 3);
        assertEq(winner, CHALLENGER);
        assertEq(uint256(cause), uint256(game.CAUSE_ANSWER_TIMEOUT()));
        assertEq(token.balanceOf(CHALLENGER), 100 ether);
        assertEq(token.balanceOf(address(game)), 0);
    }
}
