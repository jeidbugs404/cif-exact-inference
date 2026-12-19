// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {IStepVerifier} from "../src/IStepVerifier.sol";
import {ToyVM, AlwaysTrue, AlwaysFalse} from "../test/ToyVM.sol";
import {TraceKit} from "../test/TraceKit.sol";

/// @dev A minimal ERC-20 for bonds: it moves exactly the amount asked, so the game's balance-delta checks see
/// what the rules describe.
contract BondTokenR4 {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address to, uint256 amount) external returns (bool) {
        allowance[msg.sender][to] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

/// @notice RE-4 only: `decide` over a converged claim (hi == lo + 1).
contract IndepGameRER4Test is Test, TraceKit {
    BondTokenR4 internal token;
    uint256 internal constant BOND = 100 ether;
    address internal constant RESP = address(0xA11CE);

    function setUp() public {
        token = new BondTokenR4();
    }

    /// @dev A game with zero overtime and the test contract as opener (so the test contract is the challenger).
    function _game(IStepVerifier v) internal returns (DisputeBisection g) {
        g = new DisputeBisection(
            v,
            IDisputeToken(address(token)),
            DisputeBisection.Timing(100, 50, 50, 0, 0),
            32,
            address(this)
        );
        token.mint(address(this), BOND);
        token.mint(RESP, BOND);
        token.approve(address(g), type(uint256).max);
        vm.prank(RESP);
        token.approve(address(g), type(uint256).max);
    }

    /// @dev Opens a 2-step claim whose terms are `tc`'s root and `tr`'s state 2 (its `outputHash`), answers it
    /// with `tr`, and lets both sides reveal state 1. `tc` and `tr` share states 0 and 1, so the two equal reveals
    /// converge the game at (lo, hi) = (1, 2): the state at `lo` is shared, the two states at `hi` differ.
    function _converge(DisputeBisection g, bytes32 id, Trace memory tc, Trace memory tr) internal {
        g.open(id, RESP, tc.root, keccak256(tr.st[2]), 2, BOND, _at(tc, 0), _at(tc, 2));
        vm.prank(RESP);
        g.answer(id, tr.root, _at(tr, 0), _at(tr, 2));
        vm.prank(RESP);
        g.revealRespondent(id, _at(tr, 1));
        g.revealChallenger(id, _at(tc, 1));
    }

    /// RE-4: exactly one valid transition wins and pays the winner 2 x bond; decide is callable by anyone.
    function test_RE4_decidePaysChallengerTwiceBondFromAnyCaller() public {
        DisputeBisection g = _game(new ToyVM());
        bytes[] memory st = _states(3, 2);
        bytes[] memory bad = _corrupt(st, 2); // the respondent's trace is wrong at its last step
        bytes32 id = keccak256("r4/challenger-wins");
        _converge(g, id, _trace(st), _trace(bad));
        assertEq(token.balanceOf(address(g)), 2 * BOND);

        uint256 before = token.balanceOf(address(this));
        vm.prank(address(0xB0B)); // not a party: anyone may decide
        g.decide(id, st[1], st[2], bad[2]);

        assertEq(token.balanceOf(address(this)), before + 2 * BOND); // the winner takes 2 x bond
        assertEq(token.balanceOf(RESP), 0); // the loser keeps nothing
        assertEq(token.balanceOf(address(g)), 0);
        (uint8 stage, address winner, uint8 cause) = g.outcomeOf(id);
        assertEq(stage, 3);
        assertEq(winner, address(this));
        assertEq(cause, g.CAUSE_STEP());
    }

    /// RE-4: the verifier's single valid transition may be the respondent's; it is then paid 2 x bond.
    function test_RE4_decidePaysRespondentTwiceBondWhenChallengerStepInvalid() public {
        DisputeBisection g = _game(new ToyVM());
        bytes[] memory st = _states(3, 2);
        bytes[] memory bad = _corrupt(st, 2); // the challenger's own trace is wrong at its last step
        bytes32 id = keccak256("r4/respondent-wins");
        _converge(g, id, _trace(bad), _trace(st));

        vm.prank(address(0xCAFE));
        g.decide(id, st[1], bad[2], st[2]);

        assertEq(token.balanceOf(RESP), 2 * BOND);
        assertEq(token.balanceOf(address(this)), 0); // the challenger's bond is lost
        assertEq(token.balanceOf(address(g)), 0);
        (uint8 stage, address winner, uint8 cause) = g.outcomeOf(id);
        assertEq(stage, 3);
        assertEq(winner, RESP);
        assertEq(cause, g.CAUSE_STEP());
    }

    /// RE-4: decide requires hi == lo + 1; here the answer left the interval at (0, 2).
    function test_RE4_decideBeforeConvergenceRevertsNotConverged() public {
        DisputeBisection g = _game(new ToyVM());
        bytes[] memory st = _states(3, 2);
        bytes[] memory bad = _corrupt(st, 2);
        Trace memory tc = _trace(st);
        Trace memory tr = _trace(bad);
        bytes32 id = keccak256("r4/not-converged");
        g.open(id, RESP, tc.root, keccak256(tr.st[2]), 2, BOND, _at(tc, 0), _at(tc, 2));
        vm.prank(RESP);
        g.answer(id, tr.root, _at(tr, 0), _at(tr, 2));

        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotConverged.selector, uint32(0), uint32(2)));
        g.decide(id, st[0], st[2], bad[2]);
        assertEq(token.balanceOf(address(g)), 2 * BOND); // a reverting call changes nothing
    }

    /// RE-4: each argument must hash to the value the game stored for it.
    // AMBIGUOUS: the rule names StateMismatch but not which (party, index) a bad argument reports, so it is
    // matched by selector only.
    function test_RE4_decideRejectsArgumentNotMatchingStoredHash() public {
        DisputeBisection g = _game(new ToyVM());
        bytes[] memory st = _states(3, 2);
        bytes[] memory bad = _corrupt(st, 2);
        bytes32 id = keccak256("r4/state-mismatch");
        _converge(g, id, _trace(st), _trace(bad));

        vm.expectPartialRevert(DisputeBisection.StateMismatch.selector); // IS-RE fix A: selector only
        g.decide(id, st[1], st[2], bad[1]); // not the respondent's state at hi
        assertEq(token.balanceOf(address(g)), 2 * BOND);
        (uint8 stage,, uint8 cause) = g.outcomeOf(id);
        assertEq(stage, 2); // still bisecting
        assertEq(cause, 0); // CAUSE_NONE while live
    }

    /// RE-4: two valid transitions revert Undecidable(true) and change nothing.
    function test_RE4_twoValidStepsRevertUndecidableAndChangeNothing() public {
        DisputeBisection g = _game(new AlwaysTrue()); // a verifier that accepts both successors
        bytes[] memory st = _states(3, 2);
        bytes[] memory bad = _corrupt(st, 2);
        bytes32 id = keccak256("r4/both-valid");
        _converge(g, id, _trace(st), _trace(bad));
        uint256 deadline = g.deadlineOf(id);

        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.Undecidable.selector, true));
        g.decide(id, st[1], st[2], bad[2]);

        assertEq(token.balanceOf(address(g)), 2 * BOND);
        assertEq(token.balanceOf(address(this)), 0);
        assertEq(g.deadlineOf(id), deadline); // not even the clock moved
        (, address winner, uint8 cause) = g.outcomeOf(id);
        assertEq(winner, address(0));
        assertEq(cause, 0);
    }

    /// RE-4: zero valid transitions revert Undecidable(false) and change nothing.
    function test_RE4_zeroValidStepsRevertUndecidableFalse() public {
        DisputeBisection g = _game(new AlwaysFalse()); // a verifier that accepts neither successor
        bytes[] memory st = _states(3, 2);
        bytes[] memory bad = _corrupt(st, 2);
        bytes32 id = keccak256("r4/neither-valid");
        _converge(g, id, _trace(st), _trace(bad));

        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.Undecidable.selector, false));
        g.decide(id, st[1], st[2], bad[2]);

        assertEq(token.balanceOf(address(g)), 2 * BOND);
        assertEq(token.balanceOf(address(this)), 0);
        assertEq(token.balanceOf(RESP), 0);
        (, address winner, uint8 cause) = g.outcomeOf(id);
        assertEq(winner, address(0));
        assertEq(cause, 0);
    }
}
