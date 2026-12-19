// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {IStepVerifier} from "../src/IStepVerifier.sol";
import {ToyTraceSpec} from "../test/ToyTraceSpec.sol";
import {TraceKit} from "../test/TraceKit.sol";

/// @dev Minimal ERC-20 for bonds whose behaviour is switchable, so that RE-8's two failures can be provoked.
/// `NoPull` and `NoPay` report success without moving the amount; the rest break the return word at payout.
contract BondTokenR89 {
    enum Mode {
        Good,
        NoPull,
        NoPay,
        RevertPay,
        FalsePay,
        ShortPay,
        NoDataPay
    }

    Mode public mode;
    mapping(address => uint256) public balanceOf;

    function setMode(Mode m) external {
        mode = m;
    }

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        if (mode == Mode.NoPull) return true; // success, and nothing moves
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }

    function transfer(address to, uint256 a) external returns (bool) {
        if (mode == Mode.RevertPay) revert("refused");
        if (mode == Mode.FalsePay) return false;
        if (mode == Mode.ShortPay) {
            assembly {
                mstore(0, 1)
                return(31, 1) // one byte: shorter than a word
            }
        }
        if (mode != Mode.NoPay) {
            balanceOf[msg.sender] -= a;
            balanceOf[to] += a;
        }
        if (mode == Mode.NoDataPay) {
            assembly {
                return(0, 0) // no data: the one accepted alternative to a first word of 1
            }
        }
        return true;
    }
}

contract IndepGameRER89Test is Test, TraceKit {
    ToyTraceSpec internal spec;
    BondTokenR89 internal tok;
    DisputeBisection internal game;

    bytes32 internal constant CID = keccak256("r89/claim");
    address internal constant RESP = address(0xB0B);
    uint256 internal constant BOND = 10;
    uint32 internal constant STEPS = 4;

    function setUp() public {
        spec = new ToyTraceSpec();
        tok = new BondTokenR89();
    }

    /// @dev The game alone, the test contract as `opener`; windows 100/10/20 with no overtime.
    function _deploy(uint256 cap) internal returns (DisputeBisection g) {
        DisputeBisection.Timing memory t = DisputeBisection.Timing(100, 10, 20, 0, 0);
        g = new DisputeBisection(IStepVerifier(address(spec)), IDisputeToken(address(tok)), t, cap, address(this));
    }

    /// @dev An honest challenger trace, the bond minted, the claim opened, the bond pulled.
    function _open(DisputeBisection g) internal returns (Trace memory t) {
        t = _trace(_states(1, STEPS));
        tok.mint(address(this), BOND);
        g.open(CID, RESP, t.root, bytes32(uint256(0xBAD)), STEPS, BOND, _at(t, 0), _at(t, STEPS));
    }

    /// RE-9: `maxStateBytes` is a nonzero constructor parameter.
    function test_RE9_zeroCapRevertsZeroStateSize() public {
        vm.expectRevert(DisputeBisection.ZeroStateSize.selector);
        _deploy(0);
    }

    /// RE-9: a state longer than the cap is refused "whatever its proof": the path here is the honest one for
    /// index 0, so the only fault is the length.
    function test_RE9_stateLongerThanCapRevertsStateTooLarge() public {
        game = _deploy(32);
        Trace memory t = _trace(_states(1, STEPS));
        tok.mint(address(this), BOND);
        bytes memory big = new bytes(33); // one byte over the cap
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.StateTooLarge.selector, uint256(33), uint256(32)));
        game.open(CID, RESP, t.root, bytes32(uint256(0xBAD)), STEPS, BOND, DisputeBisection.StateProof(big, t.paths[0]), _at(t, STEPS));
        // AMBIGUOUS: in `answer` an oversized state also breaks RE-2's hash term, so the rule does not say which
        // check fires there; the cap is therefore tested at `open`, where no hash term applies to state 0.
    }

    /// RE-9 success path, carrying RE-8's delta rule on the pull: a state exactly at the cap opens, and the
    /// bond moves by exactly the bond (the claim is written first, per RE-1).
    function test_RE9_stateAtCapAcceptedAndBondMoved() public {
        game = _deploy(32);
        assertEq(game.maxStateBytes(), 32);
        Trace memory t = _open(game);
        DisputeBisection.Claim memory c = game.claimOf(CID);
        assertEq(c.stage, 1); // opened
        assertEq(c.challenger, address(this));
        assertEq(c.respondent, RESP);
        assertEq(c.startHash, keccak256(t.st[0]));
        assertEq(tok.balanceOf(address(game)), BOND);
        assertEq(tok.balanceOf(address(this)), 0);
    }

    /// RE-8: the pull is checked by balance delta, so a token that reports success and moves nothing is caught
    /// in, and the claim is not left behind.
    function test_RE8_pullThatMovesNothingRevertsTokenMisbehaved() public {
        game = _deploy(32);
        Trace memory t = _trace(_states(1, STEPS));
        tok.setMode(BondTokenR89.Mode.NoPull);
        tok.mint(address(this), BOND);
        vm.expectRevert(DisputeBisection.TokenMisbehaved.selector);
        game.open(CID, RESP, t.root, bytes32(uint256(0xBAD)), STEPS, BOND, _at(t, 0), _at(t, STEPS));
        assertEq(tok.balanceOf(address(game)), 0);
        assertEq(tok.balanceOf(address(this)), BOND);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(CID);
        assertEq(stage, 0); // no claim was written: the whole opening reverted
        assertEq(winner, address(0));
        assertEq(cause, 0);
    }

    /// RE-8: a payout that reports success and moves nothing is caught on the way out. RE-5 pays an unanswered
    /// claim its own bond back (1 x bond), so the failed transfer is the claim's only movement.
    function test_RE8_payoutThatMovesNothingRevertsTokenMisbehaved() public {
        game = _deploy(32);
        _open(game);
        uint256 hard = game.deadlineOf(CID);
        assertEq(hard, block.timestamp + 100); // answerWindow, and the overtime reserves are zero
        vm.warp(hard + 1);
        tok.setMode(BondTokenR89.Mode.NoPay);
        vm.expectRevert(DisputeBisection.TokenMisbehaved.selector);
        game.forfeit(CID);
        assertEq(tok.balanceOf(address(this)), 0);
        assertEq(tok.balanceOf(address(game)), BOND);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(CID);
        assertEq(stage, 1); // the reverting call changed nothing (RE-10)
        assertEq(winner, address(0));
        assertEq(cause, 0); // CAUSE_NONE while live
    }

    /// RE-8 (r4.2): a transfer that reverts, or answers anything but no data or a first word of 1, reverts
    /// TransferFailed; the first word 1 with no data is accepted and the bond is paid.
    function test_RE8_transferReturnWordRevertsTransferFailed() public {
        game = _deploy(32);
        _open(game);
        vm.warp(game.deadlineOf(CID) + 1);

        // AMBIGUOUS: RE-8 names TransferFailed but not its `to`/`amount` arguments, so only the selector is
        // asserted; the rule fixes the error, not the operands it is reported with.
        tok.setMode(BondTokenR89.Mode.RevertPay);
        vm.expectPartialRevert(DisputeBisection.TransferFailed.selector); // IS-RE fix A: selector only, as the note intends
        game.forfeit(CID);

        tok.setMode(BondTokenR89.Mode.FalsePay); // first word 0
        vm.expectPartialRevert(DisputeBisection.TransferFailed.selector);
        game.forfeit(CID);

        tok.setMode(BondTokenR89.Mode.ShortPay); // a return shorter than a word
        vm.expectPartialRevert(DisputeBisection.TransferFailed.selector);
        game.forfeit(CID);

        tok.setMode(BondTokenR89.Mode.NoDataPay); // no data, funds moved: accepted
        game.forfeit(CID);
        assertEq(tok.balanceOf(address(this)), BOND);
        assertEq(tok.balanceOf(address(game)), 0);
        (uint8 stage, address winner, uint8 cause) = game.outcomeOf(CID);
        assertEq(stage, 3); // finished
        assertEq(winner, address(this));
        assertEq(cause, 2); // CAUSE_ANSWER_TIMEOUT: never answered
    }
}
