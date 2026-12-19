// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, stdStorage, StdStorage} from "forge-std/Test.sol";
import {TestToken} from "./Base.sol";
import {IDisputeToken} from "../src/DisputeBisection.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {WatcherRegistryV21} from "./legacy/WatcherRegistryV21.sol";

/// @dev v22 zombie-slot fix (research-v22/ZOMBIE-SLOTS-NOTE.md §2, §3, §5 and the lead's dispositions 2, 3 and 5):
/// a minimum first bond with an unbond floor (A), and slot recycling whose draws and weight views read the holder as
/// of the asked block (B). This contract is the test caller and also plays the dispute contract (`setDisputes`).
contract ZombieSlotsTest is Test {
    using stdStorage for StdStorage;

    uint256 constant MFB = 1_000;
    uint64 constant COOLDOWN = 7 days;

    TestToken t;
    WatcherRegistry r;

    function setUp() public {
        t = new TestToken();
        r = new WatcherRegistry(IDisputeToken(address(t)), COOLDOWN, MFB, 60);
        r.setDisputes(address(this));
        vm.roll(10);
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------

    function _fund(address who, uint256 amount) internal {
        t.mint(who, amount);
        vm.prank(who);
        t.approve(address(r), type(uint256).max);
    }

    function _join(address who, uint256 amount) internal {
        _fund(who, amount);
        vm.prank(who);
        r.deposit(amount);
    }

    /// @dev Unbond everything now, wait out the cooldown (time only), and withdraw at block `atBlock`.
    function _leave(address who, uint256 atBlock) internal {
        uint256 all = r.bondOf(who);
        vm.prank(who);
        r.requestUnbond(all);
        vm.warp(block.timestamp + COOLDOWN);
        vm.roll(atBlock);
        vm.prank(who);
        r.withdraw();
    }

    /// @dev Open a watch settling at `settleBlock` (draw block two later) with `k` seats. v22 S5: T_c is 29 days out
    /// (it was 1 day), so draws made after the tests' 7-day unbonding warps stay before D1's cut-off `T_c - cMin`.
    function _open(bytes32 id, uint64 settleBlock, uint8 k) internal {
        r.open(id, settleBlock, settleBlock + 2, uint64(block.timestamp + 30 days), uint64(block.timestamp + 29 days), 1, 1, k, address(this));
    }

    /// @dev Draw `id` now with a header for its draw block whose prevRandao is `mix`; the header is made that block's
    /// hash first. Only fields 0..13 matter to the registry: thirteen empty strings, then the 32-byte mix.
    function _draw(bytes32 id, bytes32 mix) internal {
        uint64 drawBlock = r.watchOf(id).drawBlock;
        bytes memory body = new bytes(13);
        for (uint256 i; i < 13; ++i) body[i] = 0x80;
        bytes memory h = bytes.concat(bytes1(uint8(0xc0 + 13 + 33)), body, bytes1(0xa0), mix);
        vm.setBlockhash(drawBlock, keccak256(h));
        r.draw(id, h);
    }

    // ---- fix A: minimum first bond ---------------------------------------------------------------------------------

    function test_ZombieFlood_one_wei_depositors_take_no_slot() public {
        for (uint256 i; i < 64; ++i) {
            address a = address(uint160(0x10000 + i));
            _fund(a, 1);
            vm.prank(a);
            vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BondBelowMinimum.selector, uint256(1)));
            r.deposit(1);
        }
        address b = address(0xB0B);
        _fund(b, MFB - 1);
        vm.prank(b);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BondBelowMinimum.selector, MFB - 1));
        r.deposit(MFB - 1);
        assertEq(r.watcherCount(), 0, "no dust deposit opened a slot");
        _join(address(0xA11CE), MFB);
        assertEq(r.watcherCount(), 1, "an honest deposit of the minimum takes a slot");
        assertEq(r.slotOf(address(0xA11CE)), 1);
    }

    function test_UnbondFloor_leaves_all_or_at_least_the_minimum() public {
        address x = address(0xA11CE);
        _join(x, MFB + 100);
        uint32 slot = r.slotOf(x);
        vm.prank(x);
        // the error carries the bond left behind (MFB + 100 - 101), the quantity the caller acts on
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BondBelowMinimum.selector, MFB - 1));
        r.requestUnbond(101);
        vm.prank(x);
        r.requestUnbond(100);
        vm.warp(block.timestamp + COOLDOWN);
        vm.prank(x);
        r.withdraw();
        assertEq(r.bondOf(x), MFB, "the floor is kept");
        assertEq(r.slotOf(x), slot, "a partial withdrawal keeps the slot");
        assertEq(r.freeSlotCount(), 0);
        // a full exit is always allowed
        vm.prank(x);
        r.requestUnbond(MFB);
    }

    /// @dev The exit floor of a *seated* watcher: a drawn watcher is locked to its watch's T*, so it can neither ask
    /// its bond out nor withdraw — and so cannot reach `_freeSlot` — until T* has come; then the same exit goes
    /// through and frees the slot. The lock is the only thing between a seated watcher and a slot freed under a live
    /// seat, and until now no test pinned it (r57 audit finding).
    function test_SeatedWatcherExit_locked_to_TStar_then_slot_freed() public {
        address x = address(0xA11CE);
        _join(x, MFB);
        uint32 slot = r.slotOf(x);
        vm.roll(20);
        bytes32 id = keccak256("seated-exit");
        _open(id, 20, 1);
        uint64 tStar = uint64(block.timestamp + 30 days);
        vm.roll(30);
        // asked out after the settle block: the weight at block 20 still seats x (the shadow-draw path)
        vm.prank(x);
        r.requestUnbond(MFB);
        vm.warp(block.timestamp + COOLDOWN);
        vm.roll(200);
        _draw(id, keccak256("mix seated"));
        assertEq(r.seatOf(id, 0), x, "x is seated for the watch that settles at block 20");
        assertEq(r.lockedUntil(x), tStar, "the draw locks x to the watch's T*");
        // locked at both exits, before any state moves
        vm.prank(x);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.Locked.selector, tStar));
        r.requestUnbond(1);
        vm.prank(x);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.Locked.selector, tStar));
        r.withdraw();
        assertEq(r.bondOf(x), MFB, "no money moved while seated");
        assertEq(r.slotOf(x), slot, "the seated watcher still holds the slot");
        assertEq(r.freeSlotCount(), 0, "the lock keeps `_freeSlot` out of reach");
        // T* comes: the same withdraw goes through, the whole bond leaves and the slot is freed
        vm.warp(tStar);
        vm.prank(x);
        r.withdraw();
        assertEq(r.bondOf(x), 0);
        assertEq(r.slotOf(x), 0, "a zero bond frees the slot");
        assertEq(r.watcherAt(slot), address(0), "the slot is free");
        assertEq(r.freeSlotCount(), 1);
    }

    /// @dev v22 fix A, the second half: the floor is on the bond the slot holds, not on `bondOf`. A deposit made while
    /// the whole bond is asked out starts the bond from zero, so it must meet `minFirstBond`; otherwise `deposit(1)`
    /// after `requestUnbond(MFB)` would revive a dust slot that `withdraw` then keeps at 1 wei with the minimum
    /// recovered, and 65,536 such slots would deny new watchers any weight (`TooManyWatchers`).
    function test_ZombieFlood_a_dust_deposit_cannot_revive_a_slot_after_its_bond_is_asked_out() public {
        address x = address(0xA11CE);
        _join(x, MFB);
        uint32 slot = r.slotOf(x);
        vm.prank(x);
        r.requestUnbond(MFB);
        assertEq(r.weightOf(x), 0, "the asked-out bond stops counting");
        _fund(x, MFB - 1);
        vm.prank(x);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BondBelowMinimum.selector, MFB - 1));
        r.deposit(MFB - 1);
        assertEq(r.slotOf(x), slot, "the refused dust deposit changes nothing");
        assertEq(r.bondOf(x), MFB, "and moves no money");
        // a whole minimum put back while the unbond is pending keeps the slot at its floor
        _fund(x, MFB);
        vm.prank(x);
        r.deposit(MFB);
        assertEq(r.weightOf(x), MFB, "the deposit counts at its full size");
        vm.warp(block.timestamp + COOLDOWN);
        vm.prank(x);
        r.withdraw();
        assertEq(r.bondOf(x), MFB, "the slot now holds a whole minimum");
        assertEq(r.slotOf(x), slot, "and keeps its slot");
        assertEq(r.freeSlotCount(), 0);
        // and the honest full exit still frees it
        vm.prank(x);
        r.requestUnbond(MFB);
        vm.warp(block.timestamp + COOLDOWN);
        vm.prank(x);
        r.withdraw();
        assertEq(r.bondOf(x), 0);
        assertEq(r.slotOf(x), 0, "a zero bond frees the slot");
        assertEq(r.freeSlotCount(), 1);
    }

    // ---- fix B: recycling --------------------------------------------------------------------------------------------

    function test_SlotRecycle_a_full_exit_frees_the_slot_and_a_newcomer_reuses_it() public {
        address x = address(0xA11CE);
        address y = address(0xB0B);
        _join(x, MFB);
        uint32 slot = r.slotOf(x);
        _leave(x, 20);
        assertEq(r.slotOf(x), 0, "the leaver holds no slot");
        assertEq(r.watcherAt(slot), address(0), "the slot is free");
        assertEq(r.freeSlotCount(), 1);
        assertEq(r.slotAt(x, 20), 0, "the leaver's slot history reads none from its exit");
        assertEq(r.slotAt(x, 19), slot);
        assertEq(r.occupantAt(slot, 20), address(0), "the slot's occupant history reads free from the exit");
        assertEq(r.occupantAt(slot, 19), x);
        _join(y, MFB);
        assertEq(r.slotOf(y), slot, "the newcomer takes the freed slot");
        assertEq(r.watcherCount(), 1, "no fresh slot was opened");
        assertEq(r.freeSlotCount(), 0);
    }

    function test_ZombieFlood_a_full_registry_recovers_when_a_watcher_leaves() public {
        address x = address(0xA11CE);
        _join(x, MFB);
        _join(address(0xCAFE), MFB);
        // every remaining slot counted as taken: the registry is at its cap
        stdstore.target(address(r)).sig("watcherCount()").checked_write(r.SLOTS());
        address y = address(0xB0B);
        _fund(y, MFB);
        vm.prank(y);
        vm.expectRevert(WatcherRegistry.TooManyWatchers.selector);
        r.deposit(MFB);
        _leave(x, 20);
        vm.prank(y);
        r.deposit(MFB);
        assertEq(r.slotOf(y), 1, "the freed slot is reused at the cap");
        address z = address(0xD00D);
        _fund(z, MFB);
        vm.prank(z);
        vm.expectRevert(WatcherRegistry.TooManyWatchers.selector);
        r.deposit(MFB);
    }

    /// @dev The note's §3 failure: X's weight is in slot S at the settle block, X leaves, Y takes S, and the draw for
    /// that settle block must still seat X. A `_pick` that reads the live holder seats Y.
    function test_ShadowDraw_a_reused_slot_names_its_holder_at_the_settle_block() public {
        address x = address(0xA11CE);
        address y = address(0xB0B);
        _join(x, 1e18);
        uint32 slot = r.slotOf(x);
        vm.roll(20); // B
        bytes32 id = keccak256("shadow");
        _open(id, 20, 3);
        vm.roll(30);
        vm.prank(x);
        r.requestUnbond(1e18);
        vm.warp(block.timestamp + COOLDOWN);
        vm.roll(120);
        vm.prank(x);
        r.withdraw();
        vm.roll(121);
        _join(y, MFB);
        assertEq(r.slotOf(y), slot, "Y holds X's old slot");
        assertEq(r.occupantAt(slot, 20), x);
        assertEq(r.weightAt(x, 20), 1e18, "X's past weight is still readable");
        assertEq(r.weightAt(y, 20), 0, "Y had no weight at B");
        vm.roll(200);
        _draw(id, keccak256("mix shadow"));
        assertEq(r.seatOf(id, 0), x, "the seat goes to the holder at B");
        for (uint8 i; i < 3; ++i) assertTrue(r.seatOf(id, i) != y, "the newcomer is never seated for B");
        assertEq(r.seatOf(id, 1), address(0), "one weighted watcher at B fills one seat");
        assertEq(r.seatOf(id, 2), address(0));
    }

    function test_RecycledSlotNewOccupant_is_drawn_at_its_own_weight() public {
        address x = address(0xA11CE);
        address y = address(0xB0B);
        _join(x, 1e18);
        _leave(x, 20);
        vm.roll(21);
        _join(y, 5 * MFB);
        vm.roll(30);
        bytes32 id = keccak256("newcomer");
        _open(id, 30, 1);
        assertEq(r.totalWeightAt(30), 5 * MFB, "only Y's weight is in the pool at the settle block");
        assertEq(r.weightAt(y, 30), 5 * MFB);
        assertEq(r.weightAt(x, 30), 0);
        vm.roll(40);
        _draw(id, keccak256("mix newcomer"));
        assertEq(r.seatOf(id, 0), y);
    }

    function test_OccupantTurnover_each_watch_resolves_to_its_own_settle_block_holder() public {
        address x = address(0xA11CE);
        address y = address(0xB0B);
        address z = address(0xC0C0);
        _join(x, MFB);
        uint32 slot = r.slotOf(x);
        vm.roll(20);
        _open(keccak256("x"), 20, 1);
        vm.roll(21); // leave after the settle block, so block 20's weight stays X's
        _leave(x, 30);
        vm.roll(31);
        _join(y, 2 * MFB);
        vm.roll(40);
        _open(keccak256("y"), 40, 1);
        vm.roll(41);
        _leave(y, 50);
        vm.roll(51);
        _join(z, 3 * MFB);
        vm.roll(60);
        _open(keccak256("z"), 60, 1);
        assertEq(r.slotOf(z), slot, "the slot changed hands three times");
        vm.roll(200); // inside every draw window: the first draw block is 22, its window ends at 278
        _draw(keccak256("x"), keccak256("mx"));
        _draw(keccak256("y"), keccak256("my"));
        _draw(keccak256("z"), keccak256("mz"));
        assertEq(r.seatOf(keccak256("x"), 0), x);
        assertEq(r.seatOf(keccak256("y"), 0), y);
        assertEq(r.seatOf(keccak256("z"), 0), z);
        assertEq(r.weightAt(x, 20), MFB);
        assertEq(r.weightAt(y, 40), 2 * MFB);
        assertEq(r.weightAt(z, 60), 3 * MFB);
        assertEq(r.weightAt(x, 40), 0, "a past holder reads zero after it left");
    }

    function test_ZombieFlood_a_zero_minimum_is_refused_at_construction() public {
        vm.expectRevert(WatcherRegistry.ZeroAmount.selector);
        new WatcherRegistry(IDisputeToken(address(t)), COOLDOWN, 0, 60);
    }

    function test_WeightAt_beyond_2_64_reads_the_current_weight() public {
        address x = address(0xA11CE);
        _join(x, 7 * MFB);
        vm.roll(11);
        // 2^64 + 5 narrows to block 5, before the deposit at block 10: every narrowed search reads "nothing yet"
        uint256 far = (uint256(1) << 64) + 5;
        assertEq(r.totalWeightAt(far), 7 * MFB, "not 0 and not an early snapshot");
        assertEq(r.weightAt(x, far), 7 * MFB);
        assertEq(r.slotAt(x, far), 1, "the slot history is not narrowed");
        assertEq(r.occupantAt(1, far), x, "the occupant history is not narrowed");
    }

    /// @dev The fix changes identity only, never weight: the same deposit, unbond, cancel and withdraw script gives the
    /// same pool and per-watcher checkpoints in v21 and v22 at every block (no slot is reused in this script, since v21
    /// cannot reuse one).
    function test_CheckpointInvariance_against_the_frozen_v21_registry() public {
        WatcherRegistryV21 old = new WatcherRegistryV21(IDisputeToken(address(t)), COOLDOWN);
        address[3] memory w = [address(0xA11CE), address(0xB0B), address(0xC0C0)];
        for (uint256 i; i < 3; ++i) {
            t.mint(w[i], 100 * MFB);
            vm.startPrank(w[i]);
            t.approve(address(r), type(uint256).max);
            t.approve(address(old), type(uint256).max);
            vm.stopPrank();
        }
        // block 10: three deposits
        for (uint256 i; i < 3; ++i) _both(old, w[i], 0, (i + 1) * 4 * MFB);
        vm.roll(12);
        _both(old, w[0], 1, MFB); // partial unbond
        vm.roll(14);
        _both(old, w[1], 1, 8 * MFB); // full unbond
        vm.roll(16);
        _both(old, w[0], 2, 0); // cancel
        vm.roll(18);
        _both(old, w[2], 0, 3 * MFB); // top-up
        vm.warp(block.timestamp + COOLDOWN);
        vm.roll(20);
        _both(old, w[1], 3, 0); // full withdraw: v22 frees the slot, v21 keeps it
        vm.roll(22);
        for (uint256 b = 9; b <= 22; ++b) {
            assertEq(r.totalWeightAt(b), old.totalWeightAt(b), "pool weight");
            for (uint256 i; i < 3; ++i) assertEq(r.weightAt(w[i], b), old.weightAt(w[i], b), "watcher weight");
        }
    }

    /// @dev op 0 deposit, 1 requestUnbond, 2 cancelUnbond, 3 withdraw, on both registries.
    function _both(WatcherRegistryV21 old, address who, uint8 op, uint256 amount) internal {
        vm.startPrank(who);
        if (op == 0) {
            r.deposit(amount);
            old.deposit(amount);
        } else if (op == 1) {
            r.requestUnbond(amount);
            old.requestUnbond(amount);
        } else if (op == 2) {
            r.cancelUnbond();
            old.cancelUnbond();
        } else {
            r.withdraw();
            old.withdraw();
        }
        vm.stopPrank();
    }
}
