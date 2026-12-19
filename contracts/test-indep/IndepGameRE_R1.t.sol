// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {ToyVM} from "../test/ToyVM.sol";
import {TraceKit} from "../test/TraceKit.sol";

/// @dev Minimal bond token: real balance moves, so the game's balance-delta check (RE-1) passes for an honest token.
contract BondTokenR1 {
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
        if (to == address(0)) {
            balanceOf[msg.sender] -= a;
        } else {
            balanceOf[msg.sender] -= a;
            balanceOf[to] += a;
        }
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        if (to != address(0)) {
            balanceOf[to] += a;
        }
        return true;
    }
}

/// @dev Independent coverage of RE-1 (`open`), written from the rules alone.
contract IndepGameRER1Test is Test, TraceKit {
    BondTokenR1 token;
    ToyVM verifier;
    DisputeBisection game;
    address respondent;

    uint256 constant BOND = 10 ether;
    uint32 constant ANSWER_WINDOW = 7200;
    uint32 constant TURN_WINDOW = 3600;
    uint32 constant DECISION_WINDOW = 3600;
    uint32 constant RESP_OT = 180;
    uint32 constant CHAL_OT = 90;

    function setUp() public {
        respondent = makeAddr("respondent");
        token = new BondTokenR1();
        verifier = new ToyVM();
        game = new DisputeBisection(
            verifier,
            IDisputeToken(address(token)),
            DisputeBisection.Timing(ANSWER_WINDOW, TURN_WINDOW, DECISION_WINDOW, RESP_OT, CHAL_OT),
            64,
            address(this)
        );
        token.mint(address(this), BOND);
        token.approve(address(game), type(uint256).max);
    }

    function test_RE1_open_success() public {
        bytes32 id = keccak256("RE1 success");
        bytes32 out = keccak256("RE1 output");
        uint64 ts = uint64(block.timestamp);
        Trace memory t = _trace(_states(7, 3));
        game.open(id, respondent, t.root, out, 3, BOND, _at(t, 0), _at(t, t.st.length - 1));

        DisputeBisection.Claim memory c = game.claimOf(id);
        assertEq(c.challenger, address(this), "challenger");
        assertEq(c.respondent, respondent, "respondent");
        assertEq(c.rootChallenger, t.root, "rootChallenger");
        assertEq(c.startHash, keccak256(t.st[0]), "startHash is the hash of state 0");
        assertEq(c.outputHash, out, "outputHash");
        assertEq(uint256(c.steps), 3, "steps");
        assertEq(c.bond, BOND, "bond");
        assertEq(uint256(c.lo), 0, "lo");
        assertEq(uint256(c.hi), 3, "hi");
        assertEq(uint256(c.stage), 1, "stage opened");
        assertEq(uint256(c.turn), 0, "turn");
        assertEq(c.prefix, false, "not a prefix claim");
        assertEq(uint256(c.respondentReserve), uint256(RESP_OT), "respondentReserve");
        assertEq(uint256(c.challengerReserve), uint256(CHAL_OT), "challengerReserve");
        assertEq(c.winner, address(0), "no winner yet");
        assertEq(uint256(c.deadline), uint256(ts) + ANSWER_WINDOW, "stored ordinary deadline");
        // The hard deadline adds the reserve of the side that must move (the respondent, before the answer).
        assertEq(game.deadlineOf(id), uint256(ts) + ANSWER_WINDOW + uint256(RESP_OT), "hard deadline");
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(id);
        assertEq(uint256(stage), 1, "outcome stage");
        assertEq(winner, address(0), "outcome winner");
        assertEq(uint256(cause), 0, "no cause while live");
        // The claim is written before the bond is pulled; the game's balance delta equals the bond.
        assertEq(token.balanceOf(address(this)), 0, "challenger paid the bond");
        assertEq(token.balanceOf(address(game)), BOND, "game holds the bond");
    }

    function test_RE1_open_notOpener() public {
        // With an opener set, a caller that is not the opener is refused.
        address other = makeAddr("notOpener");
        token.mint(other, BOND);
        vm.prank(other);
        token.approve(address(game), type(uint256).max);
        Trace memory t = _trace(_states(7, 3));
        vm.expectPartialRevert(DisputeBisection.NotOpener.selector); // IS-RE fix A: selector only
        vm.prank(other);
        game.open(
            keccak256("RE1 notOpener"), respondent, t.root, keccak256("RE1 output"), 3, BOND,
            _at(t, 0), _at(t, t.st.length - 1)
        );
    }

    function test_RE1_open_claimExists() public {
        // The claim id is unused: a second open on the same id is refused.
        bytes32 id = keccak256("RE1 exists");
        Trace memory t = _trace(_states(7, 3));
        game.open(id, respondent, t.root, keccak256("RE1 output"), 3, BOND, _at(t, 0), _at(t, t.st.length - 1));
        vm.expectPartialRevert(DisputeBisection.ClaimExists.selector); // IS-RE fix A: selector only
        game.open(id, respondent, t.root, keccak256("RE1 output"), 3, BOND, _at(t, 0), _at(t, t.st.length - 1));
    }

    function test_RE1_open_refusedByTerms() public {
        bytes32 idA = keccak256("RE1 terms A");
        bytes32 idB = keccak256("RE1 terms B");
        bytes32 idC = keccak256("RE1 terms C");
        Trace memory t = _trace(_states(7, 3));
        DisputeBisection.StateProof memory p0 = _at(t, 0);
        DisputeBisection.StateProof memory p3 = _at(t, t.st.length - 1);
        bytes32 out = keccak256("RE1 output");

        // `steps >= 1`. AMBIGUOUS: the rule lists the steps check before the proof requirement; the test keeps
        // both proofs valid for `steps == 0` (each proves state 0), so `BadTrace` fires under either check order.
        vm.expectPartialRevert(DisputeBisection.BadTrace.selector); // IS-RE fix A: selector only
        game.open(idA, respondent, t.root, out, 0, BOND, p0, p0);

        // The respondent is neither the zero address...
        // AMBIGUOUS (IS-RE fix, lead 2026-11-14): RE-1 requires this refusal but names no error for it, so any revert
        // passes; the original `ZeroAddress` expectation was not stated by the rule.
        vm.expectRevert();
        game.open(idB, address(0), t.root, out, 3, BOND, p0, p3);

        // ...nor the challenger.
        vm.expectPartialRevert(DisputeBisection.SameParty.selector); // IS-RE fix A: selector only
        game.open(idC, address(this), t.root, out, 3, BOND, p0, p3);

        // A reverting call changes nothing: the claim was not written.
        // IS-RE fix C (lead, 2026-11-14): no rule gives `claimOf` a revert; an unwritten claim has stage 0.
        assertEq(uint256(game.claimOf(idA).stage), 0);
    }

    function test_RE1_open_refusedByBond() public {
        Trace memory t = _trace(_states(7, 3));
        DisputeBisection.StateProof memory p0 = _at(t, 0);
        DisputeBisection.StateProof memory p3 = _at(t, t.st.length - 1);
        bytes32 out = keccak256("RE1 output");

        // `0 < bond ...`
        vm.expectRevert(DisputeBisection.ZeroBond.selector);
        game.open(keccak256("RE1 bond A"), respondent, t.root, out, 3, 0, p0, p3);

        // `... bond <= type(uint256).max / 2`, so `2 x bond` cannot overflow at payout.
        uint256 big = type(uint256).max / 2 + 1;
        token.mint(address(this), big);
        vm.expectPartialRevert(DisputeBisection.BondTooLarge.selector); // IS-RE fix A: selector only
        game.open(keccak256("RE1 bond B"), respondent, t.root, out, 3, big, p0, p3);
    }

    function test_RE1_open_refusedByProofs() public {
        bytes32 idF = keccak256("RE1 proof A");
        bytes32 idG = keccak256("RE1 proof B");
        Trace memory t = _trace(_states(7, 3));
        DisputeBisection.StateProof memory p0 = _at(t, 0);
        DisputeBisection.StateProof memory p3 = _at(t, t.st.length - 1);

        // `first` and `last` prove the challenger's states 0 and `steps` against `rootChallenger`.
        vm.expectPartialRevert(DisputeBisection.ProofMismatch.selector); // IS-RE fix A: selector only
        game.open(idF, respondent, keccak256("RE1 bad root"), keccak256("RE1 output"), 3, BOND, p0, p3);

        // The challenger's final state differs from `outputHash`.
        vm.expectPartialRevert(DisputeBisection.SameOutput.selector); // IS-RE fix A: selector only
        game.open(idG, respondent, t.root, keccak256(t.st[t.st.length - 1]), 3, BOND, p0, p3);
    }
}
