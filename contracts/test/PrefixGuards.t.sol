// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {M2Fixture} from "./M2.t.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";

/// @title v22 M2: the game's own guards in `openPrefix`, which repeat `open`'s
/// @notice M2's `openPrefix` repeats `open`'s guards and effects. v21's mutation rows for those lines target `open`, and
/// `Dispute.t.sol` kills them on a standalone game. No test reached the copies: `ReceiptDispute`, the game's only
/// opener, never passes a value they refuse, and M2's tests open prefix claims through it. Each test here calls the
/// game directly, as its opener (`t3`) or on a game with no opener. Each names the `V22.PFX.*` row of
/// `v22/mutband/RETARGET-v21-on-s5.py` it is meant to kill; `PFX.V65` is the integration's double bond.
contract PrefixGuardsTest is M2Fixture {
    uint32 internal constant H = 3;

    /// @dev `t3` opens a prefix claim at `H` on the padded receipt's own trace (final at `H`), with `first` as state 0.
    function _openAs(
        DisputeBisection g,
        address who,
        bytes32 id,
        address respondent,
        Ctx memory c,
        uint256 bond,
        DisputeBisection.StateProof memory first
    ) internal {
        vm.prank(who);
        g.openPrefix(id, respondent, c.receipt.root, H, bond, first, _at(c.receipt, H));
    }

    function _ready(uint256 funds) internal returns (Ctx memory c, DisputeBisection g) {
        c = _settledPadded(STEPS, H, 1);
        g = t3.game(); // read before any prank: the getter call would consume it
        token.mint(address(t3), funds);
    }

    /// @dev Kills V22.PFX.D06 (`|| respondent == msg.sender` removed): the opener may not name itself respondent.
    function test_prefix_open_refuses_the_opener_as_its_own_respondent() public {
        (Ctx memory c, DisputeBisection g) = _ready(B);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.SameParty.selector, address(t3)));
        _openAs(g, address(t3), keccak256("pfx d06"), address(t3), c, B, _at(c.receipt, 0));
    }

    /// @dev Kills V22.PFX.D45 (`respondent == address(0) ||` removed).
    function test_prefix_open_refuses_the_zero_respondent() public {
        (Ctx memory c, DisputeBisection g) = _ready(B);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.SameParty.selector, address(0)));
        _openAs(g, address(t3), keccak256("pfx d45"), address(0), c, B, _at(c.receipt, 0));
    }

    /// @dev Kills V22.PFX.D44 (the zero-bond check removed).
    function test_prefix_open_refuses_a_zero_bond() public {
        (Ctx memory c, DisputeBisection g) = _ready(B);
        vm.expectRevert(DisputeBisection.ZeroBond.selector);
        _openAs(g, address(t3), keccak256("pfx d44"), challenger, c, 0, _at(c.receipt, 0));
    }

    /// @dev Kills V22.PFX.D27 (the bond cap removed): a bond whose double overflows is refused.
    function test_prefix_open_refuses_a_bond_whose_double_overflows() public {
        (Ctx memory c, DisputeBisection g) = _ready(B);
        uint256 bond = type(uint256).max / 2 + 1;
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.BondTooLarge.selector, bond));
        _openAs(g, address(t3), keccak256("pfx d27"), challenger, c, bond, _at(c.receipt, 0));
    }

    /// @dev Kills V22.PFX.D28 (`>` to `>=`): the largest bond whose double fits is accepted and pulled.
    function test_prefix_open_accepts_the_largest_bond_whose_double_fits() public {
        uint256 bond = type(uint256).max / 2;
        (Ctx memory c, DisputeBisection g) = _ready(bond);
        bytes32 id = keccak256("pfx d28");
        _openAs(g, address(t3), id, challenger, c, bond, _at(c.receipt, 0));
        DisputeBisection.Claim memory k = g.claimOf(id);
        assertEq(k.stage, 1);
        assertEq(k.bond, bond);
    }

    /// @dev Kills V22.PFX.D46 (state 0's proof unchecked): a state-0 proof that does not verify at index 0 is refused.
    function test_prefix_open_refuses_an_unproven_state_zero() public {
        (Ctx memory c, DisputeBisection g) = _ready(B);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ProofMismatch.selector, address(t3), uint32(0)));
        _openAs(g, address(t3), keccak256("pfx d46"), challenger, c, B, _at(c.receipt, 1));
    }

    /// @dev Kills V22.PFX.D15 (the claim-exists check removed): a claim id cannot be reused.
    function test_prefix_open_refuses_a_reused_claim_id() public {
        (Ctx memory c, DisputeBisection g) = _ready(2 * B);
        bytes32 id = keccak256("pfx d15");
        _openAs(g, address(t3), id, challenger, c, B, _at(c.receipt, 0));
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.ClaimExists.selector, id));
        _openAs(g, address(t3), id, challenger, c, B, _at(c.receipt, 0));
    }

    /// @dev Kills V22.PFX.D71 (`answerWindow` to `turnWindow`): the respondent gets the answer window (60 s here, the
    /// turn window being 30 s).
    function test_prefix_open_gives_the_respondent_the_answer_window() public {
        (Ctx memory c, DisputeBisection g) = _ready(B);
        assertTrue(g.answerWindow() != g.turnWindow(), "the fixture's two windows differ");
        bytes32 id = keccak256("pfx d71");
        _openAs(g, address(t3), id, challenger, c, B, _at(c.receipt, 0));
        assertEq(g.claimOf(id).deadline, uint64(block.timestamp) + g.answerWindow());
    }

    /// @dev Kills V22.PFX.D74 (state 0's event carries the state at `h`): both opening states are published as proved.
    function test_prefix_open_publishes_state_zero_and_the_state_at_h() public {
        (Ctx memory c, DisputeBisection g) = _ready(B);
        bytes32 id = keccak256("pfx d74");
        vm.expectEmit(address(g));
        emit DisputeBisection.StateShown(id, address(t3), 0, c.receipt.st[0]);
        vm.expectEmit(address(g));
        emit DisputeBisection.StateShown(id, address(t3), H, c.receipt.st[H]);
        _openAs(g, address(t3), id, challenger, c, B, _at(c.receipt, 0));
    }

    /// @dev Kills V22.PFX.V30 (the opener check removed): only the named opener may open.
    function test_prefix_open_refuses_anyone_but_the_named_opener() public {
        (Ctx memory c, DisputeBisection g) = _ready(B);
        vm.prank(challenger);
        token.approve(address(g), type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(DisputeBisection.NotOpener.selector, challenger));
        _openAs(g, challenger, keccak256("pfx v30"), stranger, c, B, _at(c.receipt, 0));
    }

    /// @dev Kills V22.PFX.V31 (`opener != address(0) &&` removed): a game with no opener lets anyone open.
    function test_prefix_open_on_a_game_with_no_opener_is_open_to_anyone() public {
        (Ctx memory c, DisputeBisection g) = _ready(0);
        DisputeBisection free = new DisputeBisection(
            g.verifier(), g.token(), DisputeBisection.Timing(60, 30, 30, 0, 0), g.maxStateBytes(), address(0)
        );
        vm.prank(challenger);
        token.approve(address(free), type(uint256).max);
        bytes32 id = keccak256("pfx v31");
        _openAs(free, challenger, id, stranger, c, B, _at(c.receipt, 0));
        DisputeBisection.Claim memory k = free.claimOf(id);
        assertEq(k.stage, 1);
        assertEq(k.challenger, challenger);
    }

    /// @dev Kills V22.PFX.V65 (`b * 2` to `b` in `challengePrefix`): the prefix challenger pays two bonds, as an output
    /// challenger does: its own, and the respondent's matching stake that the seat answers with.
    function test_a_prefix_challenger_pays_twice_the_bond() public {
        Ctx memory c = _settledPadded(STEPS, H, 1);
        uint256 before = token.balanceOf(challenger);
        _openPrefix(challenger, c, c.receipt, H);
        assertEq(before - token.balanceOf(challenger), 2 * B);
    }
}
