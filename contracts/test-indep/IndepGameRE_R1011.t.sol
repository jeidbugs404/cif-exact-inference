// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {IStepVerifier} from "../src/IStepVerifier.sol";
import {ToyVM} from "../test/ToyVM.sol";
import {TraceKit} from "../test/TraceKit.sol";

/// @dev A minimal ERC-20 for bonds: every call moves exactly the amount named, or reverts.
contract BondTokenR1011 {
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

/// @notice RE-10 (timing: constructor refusals, reserves granted at open and spent by late moves) and RE-11 (views:
/// `deadlineOf`, `claimOf`'s reserves, `maxDuration`), tested from the rules alone.
contract IndepGameRER1011Test is Test, TraceKit {
    uint256 internal constant BOND = 100e18;
    uint32 internal constant AW = 10; // answerWindow
    uint32 internal constant TW = 7; // turnWindow
    uint32 internal constant DW = 9; // decisionWindow, >= turnWindow
    uint32 internal constant RO = 5; // respondentOvertime
    uint32 internal constant CO = 3; // challengerOvertime
    address internal constant RESP = address(0xBEEF);

    ToyVM internal vmr;
    BondTokenR1011 internal bond;

    function setUp() public {
        vmr = new ToyVM();
        bond = new BondTokenR1011();
        bond.mint(address(this), 100 * BOND);
        bond.mint(RESP, 100 * BOND);
    }

    function _timing(uint32 aw, uint32 tw, uint32 dw, uint32 ro, uint32 co)
        internal
        pure
        returns (DisputeBisection.Timing memory)
    {
        return DisputeBisection.Timing(aw, tw, dw, ro, co);
    }

    /// @dev The test contract is the `opener`, so it opens every claim; both sides can pay bonds in.
    function _deploy(DisputeBisection.Timing memory t) internal returns (DisputeBisection g) {
        g = new DisputeBisection(IStepVerifier(address(vmr)), IDisputeToken(address(bond)), t, 32, address(this));
        bond.approve(address(g), type(uint256).max);
        vm.prank(RESP);
        bond.approve(address(g), type(uint256).max);
    }

    /// @dev A one-transition pairing: the challenger's honest trace, and a respondent trace corrupt at state 1 only, so
    /// their state 0 agrees and their state 1 differs.
    function _pair1()
        internal
        pure
        returns (Trace memory tc, Trace memory tr, bytes32 outputHash)
    {
        bytes[] memory ch = _states(1, 1);
        bytes[] memory rs = _corrupt(ch, 1);
        tc = _trace(ch);
        tr = _trace(rs);
        outputHash = keccak256(rs[1]);
    }

    // ---- RE-10: the constructor refuses a zero window -------------------------------------------------------------
    function test_RE10_constructorRefusesZeroWindow() public {
        vm.expectRevert(DisputeBisection.ZeroWindow.selector);
        new DisputeBisection(
            IStepVerifier(address(vmr)), IDisputeToken(address(bond)), _timing(0, TW, DW, RO, CO), 32, address(this)
        );
        vm.expectRevert(DisputeBisection.ZeroWindow.selector);
        new DisputeBisection(
            IStepVerifier(address(vmr)), IDisputeToken(address(bond)), _timing(AW, 0, DW, RO, CO), 32, address(this)
        );
        // decisionWindow == turnWindow is allowed: the rule requires `>=`.
        new DisputeBisection(
            IStepVerifier(address(vmr)), IDisputeToken(address(bond)), _timing(AW, TW, TW, RO, CO), 32, address(this)
        );
    }

    // ---- RE-10: the constructor refuses decisionWindow < turnWindow ------------------------------------------------
    function test_RE10_constructorRefusesShortDecisionWindow() public {
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.DecisionWindowTooShort.selector, TW - 1, TW));
        new DisputeBisection(
            IStepVerifier(address(vmr)),
            IDisputeToken(address(bond)),
            _timing(AW, TW, TW - 1, RO, CO),
            32,
            address(this)
        );
    }

    // ---- RE-11: `deadlineOf` is the hard deadline; `maxDuration` bounds it -----------------------------------------
    function test_RE11_deadlineOfAndMaxDuration() public {
        DisputeBisection g = _deploy(_timing(AW, TW, DW, RO, CO));
        bytes32 id = bytes32("re11a");
        Trace memory t = _trace(_states(1, 4));
        uint256 openAt = block.timestamp;
        g.open(id, RESP, t.root, keccak256(_enc(99)), 4, BOND, _at(t, 0), _at(t, 4));

        // AMBIGUOUS: `deadlineOf` is read as an absolute timestamp (the rule names it a deadline and RE-10 counts
        // deadlines as seconds on the clock), not as a duration from now.
        // The answer's ordinary deadline is answerWindow after the opening; its reserve is the whole respondentOvertime.
        assertEq(g.deadlineOf(id), openAt + AW + RO);
        assertLe(g.deadlineOf(id) - openAt, uint256(g.maxDuration(4)));

        // maxDuration(steps) = answerWindow + 2*ceil(log2(steps))*turnWindow + decisionWindow + both reserves.
        uint256 base = AW + DW + RO + CO;
        assertEq(uint256(g.maxDuration(1)), base); // ceil(log2 1) = 0 rounds
        assertEq(uint256(g.maxDuration(2)), base + 2 * TW);
        assertEq(uint256(g.maxDuration(3)), base + 4 * TW); // ceiled to two rounds
        assertEq(uint256(g.maxDuration(4)), base + 4 * TW);
        assertEq(uint256(g.maxDuration(8)), base + 6 * TW);
    }

    // ---- RE-10: reserves granted at open; a late move spends exactly its lateness ---------------------------------
    function test_RE10_lateAnswerSpendsExactlyItsLateness() public {
        DisputeBisection g = _deploy(_timing(AW, TW, DW, RO, CO));
        bytes32 id = bytes32("re10a");
        (Trace memory tc, Trace memory tr, bytes32 outHash) = _pair1();
        uint256 openAt = block.timestamp;
        g.open(id, RESP, tc.root, outHash, 1, BOND, _at(tc, 0), _at(tc, 1));

        DisputeBisection.Claim memory c = g.claimOf(id);
        assertEq(uint256(c.respondentReserve), uint256(RO), "reserve granted at open");
        assertEq(uint256(c.challengerReserve), uint256(CO), "reserve granted at open");
        assertEq(bond.balanceOf(address(g)), BOND, "opening pulls the challenger's bond only");

        uint256 k = 3; // seconds past the ordinary answer deadline, inside the respondent's reserve
        vm.warp(openAt + AW + k);
        vm.prank(RESP);
        g.answer(id, tr.root, _at(tr, 0), _at(tr, 1));

        c = g.claimOf(id);
        assertEq(uint256(c.respondentReserve), uint256(RO) - k, "lateness taken from the respondent's reserve");
        assertEq(uint256(c.challengerReserve), uint256(CO), "the side that did not move spends nothing");
        assertEq(bond.balanceOf(address(g)), 2 * BOND);
        // steps == 1, so the answer itself converged the game. AMBIGUOUS: "decisionWindow after the converging move"
        // is read as the move's actual time, and the hard deadline adds the larger remaining reserve (CO here).
        assertEq(g.deadlineOf(id), block.timestamp + DW + CO);
    }

    // ---- RE-10: a move past the hard deadline is refused and changes nothing ---------------------------------------
    function test_RE10_answerAfterHardDeadlineRevertsAndChangesNothing() public {
        DisputeBisection g = _deploy(_timing(AW, TW, DW, RO, CO));
        bytes32 id = bytes32("re10b");
        (Trace memory tc, Trace memory tr, bytes32 outHash) = _pair1();
        uint256 openAt = block.timestamp;
        g.open(id, RESP, tc.root, outHash, 1, BOND, _at(tc, 0), _at(tc, 1));

        vm.warp(openAt + AW + RO + 1); // one second past the hard deadline
        // AMBIGUOUS: RE-10 fixes the hard deadline but not the value `DeadlinePassed` carries, so match the selector.
        vm.expectPartialRevert(DisputeBisection.DeadlinePassed.selector); // IS-RE fix A: selector only, as the note intends
        vm.prank(RESP);
        g.answer(id, tr.root, _at(tr, 0), _at(tr, 1));

        DisputeBisection.Claim memory c = g.claimOf(id);
        assertEq(uint256(c.respondentReserve), uint256(RO), "a reverting call changes nothing");
        assertEq(uint256(c.stage), 1);
        assertEq(bond.balanceOf(address(g)), BOND, "no bond pulled");
    }

    // ---- RE-11: `deadlineOf` refuses an unknown claim and a finished one -------------------------------------------
    function test_RE11_deadlineOfRevertsUnknownAndDecided() public {
        DisputeBisection g = _deploy(_timing(AW, TW, DW, RO, CO));
        bytes32 unknown = bytes32("re11none");
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.UnknownClaim.selector, unknown));
        g.deadlineOf(unknown);

        bytes32 id = bytes32("re11c");
        (Trace memory tc, Trace memory tr, bytes32 outHash) = _pair1();
        g.open(id, RESP, tc.root, outHash, 1, BOND, _at(tc, 0), _at(tc, 1));
        vm.prank(RESP);
        g.answer(id, tr.root, _at(tr, 0), _at(tr, 1));

        vm.warp(g.deadlineOf(id) + 1); // past the hard deadline: anyone may forfeit a converged claim
        g.forfeit(id);
        (uint8 stage,,) = g.outcomeOf(id);
        assertEq(uint256(stage), 3);

        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.AlreadyDecided.selector, id));
        g.deadlineOf(id);
    }
}
