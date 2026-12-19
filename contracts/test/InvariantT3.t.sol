// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {D14Fixture} from "./D14.t.sol";
import {T3Fixture} from "./T3.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {InferenceHub} from "../src/InferenceHub.sol";

/// @title r56: stateful invariants of the tier-3 money path
/// @notice `Invariant.t.sol` fixes the hub's escrow and bond accounting. This suite fixes the v21-v22 tier-3 machinery the
/// hub hands its money to: receipt settlement reserves the liability L and k seat bounties W on the attester's bond, the
/// watch draws, commits, pays seats and pools what is left, a winning claim moves L to the requester and the burn
/// address, and the receipt closes VALID (credits fee and payout) or INDETERMINATE (returns the held charge). A handler
/// interleaves those steps in any order, and the invariants below state, after every interleaving:
///   1. the attester bond's token balance is exactly what it owes its own ledger (no money created or lost);
///   2. the watcher registry's balance is exactly its bonds plus its bounty credits;
///   3. the dispute contract's balance is exactly its credits plus the charge it holds for this receipt;
///   4. a VALID receipt always has a complete watch and is untainted; an INVALID one is tainted;
///   5. no reservation outlives its bond (reserved <= bond at the bond contract).
/// The handler is deliberately coarse (one receipt, three seats, bounded warps): the invariants are what matter, and the
/// run must be cheap enough for the release gate (`runs = 64`, `depth = 64` in foundry.toml).
contract InvariantT3Test is D14Fixture {
    Ctx internal ctx;
    bytes32 internal claimId;
    address internal claimSeat; // the drawn seat that opens the winning claim, so claimSeat can find it
    uint256 internal warps;

    function _k() internal pure override returns (uint8) {
        return 3;
    }

    function setUp() public override {
        super.setUp();
        // a settled receipt whose trace takes a wrong step at 5, a drawn watch with all three seats committed, and the
        // honest seat's claim played to a decision (not yet settled): the fuzzer interleaves the rest.
        ctx = _settled(STEPS, 5);
        _draw(ctx);
        for (uint8 i; i < _k(); ++i) _commitSeat(ctx, i, ctx.truth.root, ctx.truth, _salt(i));
        _warpTo(_tc(ctx));
        claimSeat = watchers.seatOf(ctx.id, 0);
        claimId = _winClaim(ctx, claimSeat, ctx.truth, ctx.receipt);
        targetContract(address(this));
    }

    /// @dev Move time forward only: a phase that is already behind us is not revisited.
    function _warpTo(uint64 t) internal {
        if (block.timestamp < t) vm.warp(t);
    }

    // ---- handlers --------------------------------------------------------------------------------------------------

    /// @dev Draw the watch (reverts as DrawTooEarly/AlreadyDrawn outside its one legal block and are skipped).
    function act_draw() external {
        _draw(ctx);
    }

    /// @dev Seat `i` seals the honest root at its own checkpoint index, so its later reveal can be paid.
    function act_commit(uint256 seed) external {
        uint8 i = uint8(seed % _k());
        _commitSeat(ctx, i, ctx.truth.root, ctx.truth, _salt(i));
    }

    /// @dev Settle the decided claim: a challenger win makes the receipt INVALID and discharges L.
    function act_settleClaim() external {
        if (claimId == 0) return;
        t3.settle(claimId);
    }

    /// @dev Anyone may pay a drawn, committed seat its bounty once a claim has won.
    function act_claimSeat(uint256 seed) external {
        if (claimId == 0) return;
        uint8 i = uint8(seed % _k());
        _claimSeat(ctx, claimId, i, _salt(i));
    }

    /// @dev End the watch at or after T*: releases every seat's W (n = 0) or pools it to the paid seats.
    function act_closeWatch() external {
        watchers.closeWatch(ctx.id);
    }

    /// @dev Close the receipt: VALID when safe, watched and untainted; INDETERMINATE otherwise.
    function act_close() external {
        t3.close(ctx.id);
    }

    /// @dev The hub's own finality path (calls back into onFinal).
    function act_finalize() external {
        hub.finalize(ctx.id);
    }

    /// @dev Move time forward inside the receipt's life and past its horizon.
    function act_warp(uint16 s) external {
        ++warps;
        vm.warp(block.timestamp + uint256(s % 900));
    }

    /// @dev Jump to a named phase of the receipt's life, so the fuzzer can reach every phase in a few steps:
    /// 0 = just before T_c, 1 = just after T_c (claims open), 2 = just before T*, 3 = just after T*.
    function act_warpTo(uint8 phase) external {
        if (phase == 0) _warpTo(_tc(ctx) - 1);
        else if (phase == 1) _warpTo(_tc(ctx));
        else if (phase == 2) _warpTo(_tStarOf(ctx) - 1);
        else _warpTo(_tStarOf(ctx));
    }

    /// @dev Take the dispute contract's credits out (requester recovery, challenger bonds, attester fee/payout).
    function act_withdrawDispute(uint8 who) external {
        vm.prank(_actor(who));
        t3.withdraw();
    }

    /// @dev Take the registry's bounty credits out (a seat's W, the pool share, the attester's remainder).
    function act_withdrawBounty(uint8 who) external {
        vm.prank(_actor(who));
        watchers.withdrawCredit();
    }

    /// @dev Move the watchers' bonds: ask out, cancel, or withdraw once ready.
    function act_bond(uint8 who, uint8 what) external {
        address a = _actor(who);
        uint256 balance = watchers.bondOf(a);
        if (what == 0) {
            uint256 amount = balance / 2;
            if (amount == 0) return;
            vm.prank(a);
            watchers.requestUnbond(amount);
        } else if (what == 1) {
            vm.prank(a);
            watchers.cancelUnbond();
        } else {
            vm.prank(a);
            watchers.withdraw();
        }
    }

    // ---- invariants -------------------------------------------------------------------------------------------------

    /// @dev 1. The attester bond holds exactly Σ bondOf: deposits in, discharge/slash/withdraw out.
    function invariant_bond_ledger_is_exact() public view {
        address[] memory a = _actors();
        uint256 sum;
        for (uint256 i; i < a.length; ++i) sum += bond.bondOf(a[i]);
        assertEq(token.balanceOf(address(bond)), sum, "bond balance != sum bondOf");
    }

    /// @dev 2. The registry holds exactly its watchers' bonds plus their bounty credits.
    function invariant_registry_ledger_is_exact() public view {
        address[] memory a = _actors();
        uint256 sum;
        for (uint256 i; i < a.length; ++i) sum += watchers.bondOf(a[i]) + watchers.claimable(a[i]);
        assertEq(token.balanceOf(address(watchers)), sum, "registry balance != bonds + credits");
    }

    /// @dev 3. The dispute contract holds exactly its credits, the charge it holds for this receipt, and — between the
    /// game's decision and the claim's `settle` — the winner's bond the game has already paid it.
    function invariant_dispute_ledger_is_exact() public view {
        address[] memory a = _actors();
        uint256 sum;
        for (uint256 i; i < a.length; ++i) sum += t3.claimable(a[i]);
        assertEq(token.balanceOf(address(t3)), sum + t3.heldOf(ctx.id) + _pendingGamePayout(), "dispute balance != credits + held");
    }

    /// @dev The claim's `2 * bond`, while the game has decided for the dispute contract and `settle` has not run yet.
    function _pendingGamePayout() internal view returns (uint256) {
        if (claimId == 0 || t3.liveChallenges(ctx.id) == 0) return 0;
        DisputeBisection.Claim memory cl = t3.game().claimOf(claimId);
        if (cl.stage != 3 || cl.winner != address(t3)) return 0;
        return 2 * cl.bond;
    }

    /// @dev 4. VALID implies a complete watch and an untainted request (S5 D1, D4); INVALID implies the taint.
    function invariant_status_respects_the_watch() public view {
        uint8 st = t3.statusOf(ctx.id);
        if (st == t3.STATUS_VALID()) {
            assertTrue(watchers.complete(ctx.id), "VALID with an incomplete watch");
            assertFalse(hub.taintedOf(ctx.id), "VALID while tainted");
        }
        if (st == t3.STATUS_INVALID()) assertTrue(hub.taintedOf(ctx.id), "INVALID without the taint");
    }

    /// @dev 5. A reservation never exceeds the bond it is taken from, at either ledger.
    function invariant_reservations_are_funded() public view {
        address[] memory a = _actors();
        for (uint256 i; i < a.length; ++i) {
            assertLe(bond.reservedOf(a[i]), bond.bondOf(a[i]), "bond reserved > bond");
            assertLe(watchers.pendingOf(a[i]), watchers.bondOf(a[i]), "registry pending > bond");
        }
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------

    function _tStarOf(Ctx memory c) internal view returns (uint64) {
        return watchers.watchOf(c.id).tStar;
    }

    function _salt(uint8 i) internal pure returns (bytes32) {
        return keccak256(abi.encode("salt", i));
    }

    /// @dev Every address that can hold credit or bond in these two ledgers, plus the fixed sinks.
    function _actor(uint8 who) internal view returns (address) {
        address[] memory a = _actors();
        return a[uint256(who) % a.length];
    }

    function _actors() internal view returns (address[] memory a) {
        a = new address[](10);
        a[0] = requester;
        a[1] = attester;
        a[2] = challenger;
        a[3] = stranger;
        a[4] = pools[0];
        a[5] = pools[1];
        a[6] = pools[2];
        a[7] = pools[3];
        a[8] = treasury;
        a[9] = CifTypes.BURN_ADDRESS;
    }
}
