// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {IStepVerifier} from "../src/IStepVerifier.sol";
import {ToyVM} from "../test/ToyVM.sol";
import {ToyTraceSpec} from "../test/ToyTraceSpec.sol";
import {TraceKit} from "../test/TraceKit.sol";

/// @dev A plain ERC-20 for bonds: exact moves, no fee, no rebase, no blocklist.
contract BondTokenR712 {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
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

contract IndepGameRER712Test is Test, TraceKit {
    BondTokenR712 tok;
    DisputeBisection game;
    address respondent = address(0xB0B);
    address escrowHub = address(0xE5C0); // stands in for a hub's escrow account (RE-7)
    address consumer = address(0xC0); // stands in for a consumer's refund credit (RE-7)
    bytes32 constant CLAIM = keccak256("r712/claim");
    uint256 constant BOND = 1 ether;
    uint256 constant START = 100 ether;

    function setUp() public {
        tok = new BondTokenR712();
        game = new DisputeBisection(
            IStepVerifier(address(new ToyVM())),
            IDisputeToken(address(tok)),
            DisputeBisection.Timing({
                answerWindow: 10,
                turnWindow: 5,
                decisionWindow: 5,
                respondentOvertime: 3,
                challengerOvertime: 7
            }),
            32,
            address(this)
        );
        tok.mint(address(this), START);
        tok.mint(respondent, START);
        tok.mint(escrowHub, 50 ether);
        tok.mint(consumer, 50 ether);
        tok.approve(address(game), type(uint256).max);
        vm.prank(respondent);
        tok.approve(address(game), type(uint256).max);
        vm.warp(1000);
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------
    /// @dev Challenger's honest 4-transition trace, and the respondent's trace: equal up to index 2, wrong from 3 on.
    function _claims() internal pure returns (Trace memory t, Trace memory rt) {
        bytes[] memory st = _states(5, 4);
        t = _trace(st);
        rt = _trace(_corrupt(st, 3));
    }

    function _open(Trace memory t, Trace memory rt, bytes32 out) internal {
        game.open(CLAIM, respondent, t.root, out, 4, BOND, _at(t, 0), _at(t, 4));
    }

    function _answer(Trace memory rt) internal {
        vm.prank(respondent);
        game.answer(CLAIM, rt.root, _at(rt, 0), _at(rt, 4));
    }

    function _outcome(bytes32 id) internal view returns (uint8 stage, address winner, uint8 cause) {
        return game.outcomeOf(id);
    }

    // ---- RE-7: the game moves only its own bonds ----------------------------------------------------------------
    function test_RE7_movesOnlyItsOwnBonds() public {
        (Trace memory t, Trace memory rt) = _claims();
        uint256 escrowBefore = tok.balanceOf(escrowHub);
        uint256 consumerBefore = tok.balanceOf(consumer);
        _open(t, rt, keccak256(rt.st[4]));
        assertEq(tok.balanceOf(address(game)), BOND); // the challenger's bond only
        assertEq(tok.balanceOf(address(this)), START - BOND);
        _answer(rt);
        assertEq(tok.balanceOf(address(game)), 2 * BOND);
        assertEq(tok.balanceOf(respondent), START - BOND);
        // AMBIGUOUS: this slice has no hub or receipt contract, so "never touches a hub's escrow, a
        // receipt's status or a consumer's refund" is read as: unrelated third-party balances do not move.
        assertEq(tok.balanceOf(escrowHub), escrowBefore);
        assertEq(tok.balanceOf(consumer), consumerBefore);
    }

    function test_RE7_termsAreNotCheckedAgainstAnyJob() public {
        (Trace memory t, Trace memory rt) = _claims();
        bytes32 id = keccak256("r712/no-such-job"); // no job, no receipt, no integration knows this id
        bytes32 fabricated = keccak256("r712/fabricated-output");
        game.open(id, respondent, t.root, fabricated, 4, BOND, _at(t, 0), _at(t, 4));
        DisputeBisection.Claim memory c = game.claimOf(id);
        assertEq(c.startHash, keccak256(t.st[0]));
        assertEq(c.outputHash, fabricated);
        assertEq(uint256(c.steps), 4);
        assertEq(uint256(c.stage), 1);
        (uint8 stage, address winner, uint8 cause) = _outcome(id);
        assertEq(uint256(stage), 1);
        assertEq(winner, address(0));
        assertEq(uint256(cause), 0);
    }

    // ---- RE-12: the cause, set once, read with stage and winner through outcomeOf ---------------------------------
    function test_RE12_causeNoneWhileLive() public {
        (Trace memory t, Trace memory rt) = _claims();
        _open(t, rt, keccak256(rt.st[4]));
        (uint8 stage, address winner, uint8 cause) = _outcome(CLAIM);
        assertEq(uint256(stage), 1);
        assertEq(winner, address(0));
        assertEq(uint256(cause), 0); // CAUSE_NONE: live
        _answer(rt);
        (stage, winner, cause) = _outcome(CLAIM);
        assertEq(uint256(stage), 2); // bisecting
        assertEq(winner, address(0));
        assertEq(uint256(cause), 0);
    }

    function test_RE12_causeAnswerTimeout_paysChallengerItsOwnBond() public {
        (Trace memory t, Trace memory rt) = _claims();
        _open(t, rt, keccak256(rt.st[4]));
        assertEq(game.deadlineOf(CLAIM), 1000 + 10 + 3); // answerWindow + respondentOvertime
        vm.warp(1000 + 10 + 3 + 1);
        game.forfeit(CLAIM);
        (uint8 stage, address winner, uint8 cause) = _outcome(CLAIM);
        assertEq(uint256(stage), 3);
        assertEq(winner, address(this)); // the challenger
        assertEq(uint256(cause), 2); // CAUSE_ANSWER_TIMEOUT: never answered
        assertEq(tok.balanceOf(address(this)), START); // 1 x bond back, it staked alone
        assertEq(tok.balanceOf(address(game)), 0);
    }

    function test_RE12_causeRespondentTimeout_paysChallengerTwoBonds() public {
        (Trace memory t, Trace memory rt) = _claims();
        _open(t, rt, keccak256(rt.st[4]));
        _answer(rt); // in time: spends no overtime
        assertEq(game.deadlineOf(CLAIM), 1000 + 5 + 3); // turnWindow + respondentOvertime
        vm.warp(1000 + 5 + 3 + 1);
        game.forfeit(CLAIM);
        (uint8 stage, address winner, uint8 cause) = _outcome(CLAIM);
        assertEq(uint256(stage), 3);
        assertEq(winner, address(this)); // the side not on turn
        assertEq(uint256(cause), 3); // CAUSE_RESPONDENT_TIMEOUT
        assertEq(tok.balanceOf(address(this)), START + BOND); // 2 x bond to the winner
        assertEq(tok.balanceOf(respondent), START - BOND); // loser's bond gone
    }

    function test_RE12_causeChallengerTimeout_paysRespondentTwoBonds() public {
        (Trace memory t, Trace memory rt) = _claims();
        _open(t, rt, keccak256(rt.st[4]));
        _answer(rt);
        vm.warp(1002);
        vm.prank(respondent);
        game.revealRespondent(CLAIM, _at(rt, 2)); // turn 0 in time; the game has not converged
        assertEq(game.deadlineOf(CLAIM), 1002 + 5 + 7); // turnWindow + challengerOvertime
        vm.warp(1002 + 5 + 7 + 1);
        game.forfeit(CLAIM);
        (uint8 stage, address winner, uint8 cause) = _outcome(CLAIM);
        assertEq(uint256(stage), 3);
        assertEq(winner, respondent); // the side on turn missed its hard deadline
        assertEq(uint256(cause), 4); // CAUSE_CHALLENGER_TIMEOUT
        assertEq(tok.balanceOf(respondent), START + BOND);
        assertEq(tok.balanceOf(address(this)), START - BOND);
    }
}
