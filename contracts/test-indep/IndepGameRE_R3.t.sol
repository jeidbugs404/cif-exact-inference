// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {ToyTraceSpec} from "../test/ToyTraceSpec.sol";
import {TraceKit} from "../test/TraceKit.sol";

contract BondTokenR3 {
    // A minimal ERC-20 for bonds: it really moves balances, so RE-8's delta checks see a real token.
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    function mint(address to, uint256 a) external { balanceOf[to] += a; }
    function approve(address s, uint256 a) external returns (bool) { allowance[msg.sender][s] = a; return true; }
    function transfer(address to, uint256 a) external returns (bool) {
        balanceOf[msg.sender] -= a; balanceOf[to] += a; return true;
    }
    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        uint256 left = allowance[f][msg.sender];
        if (left != type(uint256).max) allowance[f][msg.sender] = left - a;
        balanceOf[f] -= a; balanceOf[to] += a; return true;
    }
}

/// @dev RE-3 only: reveal rounds, turn order, `Converged`, and the interval update for equal and different states.
contract IndepGameRER3Test is Test, TraceKit {
    event StateShown(bytes32 indexed claimId, address indexed party, uint32 index, bytes state);
    uint32 constant ANSWER_WINDOW = 100;
    uint32 constant TURN_WINDOW = 40;
    uint32 constant DECISION_WINDOW = 60;
    uint128 constant SEED = 12_345;
    // IS-RE fix B (lead, 2026-11-14): with the test contract as `opener`, the caller of `open` is the challenger (RE-1).
    address immutable CHALLENGER = address(this);
    address constant RESPONDENT = address(0x8E590);
    bytes32 constant CID = keccak256("re3/claim/1");
    bytes32 constant CID_LATE = keccak256("re3/claim/late");
    ToyTraceSpec spec;
    BondTokenR3 token;
    DisputeBisection game;

    function setUp() public {
        spec = new ToyTraceSpec();
        token = new BondTokenR3();
        // Zero overtime: a hard deadline is then exactly the move's ordinary one (RE-10).
        game = new DisputeBisection(
            spec,
            IDisputeToken(address(token)),
            DisputeBisection.Timing(ANSWER_WINDOW, TURN_WINDOW, DECISION_WINDOW, 0, 0),
            32,
            address(this) // the test contract is the opener
        );
        token.mint(address(this), 1_000 ether); // the opener pays the challenger's bond
        token.approve(address(game), type(uint256).max);
        token.mint(RESPONDENT, 1_000 ether);
        vm.prank(RESPONDENT);
        token.approve(address(game), type(uint256).max);
        vm.warp(1_000_000);
    }

    /// @dev Opens and answers a claim: honest challenger trace, the respondent's corrupted at `bad`, equal below it.
    function _start(bytes32 id, uint32 steps, uint32 bad) internal returns (Trace memory tC, Trace memory tR) {
        tC = _trace(_states(SEED, steps));
        tR = _trace(_corrupt(_states(SEED, steps), bad));
        game.open(id, RESPONDENT, tC.root, keccak256(tR.st[steps]), steps, 10 ether, _at(tC, 0), _at(tC, steps));
        vm.prank(RESPONDENT);
        game.answer(id, tR.root, _at(tR, 0), _at(tR, steps));
    }
    function _revR(bytes32 id, Trace memory tR, uint256 i) internal {
        vm.prank(RESPONDENT);
        game.revealRespondent(id, _at(tR, i));
    }
    function _revC(bytes32 id, Trace memory tC, uint256 i) internal {
        vm.prank(CHALLENGER);
        game.revealChallenger(id, _at(tC, i));
    }
    function _span(bytes32 id) internal view returns (uint256 lo, uint256 hi) {
        DisputeBisection.Claim memory c = game.claimOf(id);
        return (c.lo, c.hi);
    }

    /// RE-3: equal states set `lo = mid`, different ones set `hi = mid`; a round is respondent then challenger.
    function test_RE3_equalSetsLo_differentSetsHi() public {
        (Trace memory tC, Trace memory tR) = _start(CID, 3, 2);
        uint256 t0 = block.timestamp;
        DisputeBisection.Claim memory c = game.claimOf(CID);
        assertEq(uint256(c.lo), 0);
        assertEq(uint256(c.hi), 3);
        vm.expectEmit(true, true, false, true, address(game));
        emit StateShown(CID, RESPONDENT, 1, tR.st[1]);
        _revR(CID, tR, 1); // turn 0: the respondent's state at mid = 1
        assertEq(uint256(game.claimOf(CID).turn), 1); // then turn 1 is the challenger's
        assertEq(game.deadlineOf(CID), t0 + TURN_WINDOW);
        vm.warp(t0 + 10);
        vm.expectEmit(true, true, false, true, address(game));
        emit StateShown(CID, CHALLENGER, 1, tC.st[1]);
        _revC(CID, tC, 1); // equal at 1, so lo = mid
        c = game.claimOf(CID);
        assertEq(uint256(c.lo), 1);
        assertEq(uint256(c.hi), 3);
        assertEq(c.loHash, keccak256(tC.st[1]));
        assertEq(uint256(c.turn), 0);
        assertEq(game.deadlineOf(CID), t0 + 10 + TURN_WINDOW);
        assertEq(uint256(c.hi) - uint256(c.lo), 2); // 3 -> 2: at least halved, rounded up

        _revR(CID, tR, 2);
        vm.warp(t0 + 20);
        _revC(CID, tC, 2); // different at 2, so hi = mid and both states are kept there
        c = game.claimOf(CID);
        assertEq(uint256(c.lo), 1);
        assertEq(uint256(c.hi), 2);
        assertEq(c.hiChallenger, keccak256(tC.st[2]));
        assertEq(c.hiRespondent, keccak256(tR.st[2]));
        assertEq(game.deadlineOf(CID), t0 + 20 + DECISION_WINDOW); // converged: decisionWindow
    }

    /// RE-3: turn 0 is the respondent's, turn 1 the challenger's; a reveal at hi == lo + 1 reverts `Converged`.
    function test_RE3_turnOrderAndConvergedRefusal() public {
        (Trace memory tC, Trace memory tR) = _start(CID, 4, 2);

        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotYourTurn.selector, CID, uint8(0)));
        _revC(CID, tC, 2); // the challenger is not on turn at the round's start
        _revR(CID, tR, 2);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotYourTurn.selector, CID, uint8(1)));
        _revR(CID, tR, 2); // the respondent may not move twice in a round
        _revC(CID, tC, 2); // different at 2
        (uint256 lo, uint256 hi) = _span(CID);
        assertEq(lo, 0);
        assertEq(hi, 2);
        _revR(CID, tR, 1);
        _revC(CID, tC, 1); // equal at 1: lo = 1, and hi == lo + 1
        (lo, hi) = _span(CID);
        assertEq(lo, 1);
        assertEq(hi, 2);

        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.Converged.selector, uint32(1), uint32(2)));
        _revR(CID, tR, 1); // a well-formed reveal, refused only because hi == lo + 1
        // AMBIGUOUS: the rule says the challenger is never on turn once converged but names no error for it;
        // I read the `Converged` guard as covering every reveal, so the challenger's reverts the same way.
        // IS-RE fix F (lead, 2026-11-14): RE-3 names `Converged` only for a respondent reveal and says the challenger is
        // then never on turn, naming no error; so the challenger's reveal is expected to revert, with any error.
        vm.expectRevert();
        _revC(CID, tC, 1);
    }

    /// RE-3: a reveal at its hard deadline second is in time; one second later reverts `DeadlinePassed`.
    function test_RE3_revealDeadlineSecondAndLateReveal() public {
        (, Trace memory tR) = _start(CID, 4, 2);
        uint256 d = game.deadlineOf(CID);
        assertEq(d, block.timestamp + TURN_WINDOW);
        vm.warp(d);
        _revR(CID, tR, 2); // the hard deadline's own second is included
        assertEq(uint256(game.claimOf(CID).turn), 1);

        (, Trace memory tR2) = _start(CID_LATE, 4, 2);
        uint256 d2 = game.deadlineOf(CID_LATE);
        vm.warp(d2 + 1);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DeadlinePassed.selector, CID_LATE, d2));
        _revR(CID_LATE, tR2, 2);
    }

    /// RE-3: the interval strictly shrinks, at least halves (rounded up), and keeps both states at the new `hi`.
    function test_RE3_intervalHalvesAndRecordsBothStatesAtHi() public {
        (Trace memory tC, Trace memory tR) = _start(CID, 8, 5);
        (uint256 lo, uint256 hi) = _span(CID);
        assertEq(lo, 0);
        assertEq(hi, 8);
        uint256 prev = hi - lo;
        _revR(CID, tR, 4);
        _revC(CID, tC, 4); // equal at 4
        (lo, hi) = _span(CID);
        assertEq(lo, 4);
        assertEq(hi, 8);
        assertLe(hi - lo, (prev + 1) / 2);
        prev = hi - lo;
        _revR(CID, tR, 6);
        _revC(CID, tC, 6); // different at 6
        (lo, hi) = _span(CID);
        assertEq(lo, 4);
        assertEq(hi, 6);
        assertLe(hi - lo, (prev + 1) / 2);
        prev = hi - lo;
        _revR(CID, tR, 5);
        _revC(CID, tC, 5); // different at 5: hi == lo + 1
        DisputeBisection.Claim memory c = game.claimOf(CID);
        assertEq(uint256(c.lo), 4);
        assertEq(uint256(c.hi), 5);
        // IS-RE fix E (lead, 2026-11-14): a halving check here compared the previous round's `lo`/`hi`, not `c`'s;
        // removed (the two asserts above already pin this round's interval).
        assertEq(c.hiChallenger, keccak256(tC.st[5]));
        assertEq(c.hiRespondent, keccak256(tR.st[5]));
        assertTrue(c.hiChallenger != c.hiRespondent);
    }

    /// RE-3: a reveal proves the state against the revealing side's own root.
    function test_RE3_revealMustProveAgainstOwnRoot() public {
        (Trace memory tC, Trace memory tR) = _start(CID, 4, 2);
        vm.prank(RESPONDENT);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, RESPONDENT, uint32(2)));
        game.revealRespondent(CID, _at(tC, 2)); // the challenger's state and path, not the respondent's
        _revR(CID, tR, 2); // its own proof is accepted
        assertEq(uint256(game.claimOf(CID).turn), 1);
    }
}
