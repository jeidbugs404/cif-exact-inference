// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {D14Fixture} from "./D14.t.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";

/// @title v22 S4: the EIP-2935 late path of the header-mode draw (BEACON-V22-DESIGN §2 and the Q1 addendum).
/// @notice The history contract is etched from the pinned 83-byte runtime and its slot is filled with `vm.store`; the
/// tests use the same header helper and draw setup as D14 (`_header`, `_settled`, `_drawBlock`).
contract S4BeaconTest is D14Fixture {
    address internal constant HISTORY = 0x0000F90827F1C53a10cb7A02335B175320002935;
    bytes32 internal constant HISTORY_CODEHASH = 0x6e49e66782037c0555897870e29fa5e552daf4719552131a0abce779daec0a5d;
    /// @dev EIP-2935's runtime (`pins/eip2935-runtime.hex`, 83 bytes; its keccak is HISTORY_CODEHASH).
    bytes internal constant RUNTIME =
        hex"3373fffffffffffffffffffffffffffffffffffffffe14604657602036036042575f35600143038111604257611fff81430311604257611fff9006545f5260205ff35b5f5ffd5b5f35611fff60014303065500";

    function _k() internal pure override returns (uint8) {
        return 1;
    }

    function _etchHistory() internal {
        vm.etch(HISTORY, RUNTIME);
        assertEq(HISTORY.codehash, HISTORY_CODEHASH, "the EIP's runtime");
    }

    function _fillHistory(uint64 drawBlock, bytes32 hash) internal {
        vm.store(HISTORY, bytes32(uint256(drawBlock % 8191)), hash);
    }

    /// @dev Test 1: a draw at drawBlock + 300 gives the same seats as one at drawBlock + 10. The first branch is the
    /// normal `blockhash` path; the second reverts to the settled state, clears the blockhash, etches the history
    /// contract and reads the hash from its storage.
    function test_a_draw_300_blocks_late_gives_the_same_seats() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 db = _drawBlock(c);
        bytes memory h = _header(db, _mix(db), "");
        uint256 snap = vm.snapshot();

        vm.roll(uint256(db) + 10); // setBlockhash needs the block to be in the past
        vm.setBlockhash(db, keccak256(h));
        uint256 g = gasleft();
        watchers.draw(c.id, h);
        uint256 earlyGas = g - gasleft();
        address earlySeat = watchers.seatOf(c.id, 0);
        assertTrue(earlySeat != address(0), "a seat at +10");
        assertEq(watchers.watchOf(c.id).beacon, _mix(db), "the header's mix");

        vm.revertTo(snap);
        _etchHistory();
        _fillHistory(db, keccak256(h));
        vm.roll(uint256(db) + 300);
        vm.setBlockhash(db, bytes32(0)); // snapshots do not revert Foundry's blockhash map
        assertEq(blockhash(db), bytes32(0), "the block is past blockhash's reach");
        g = gasleft();
        watchers.draw(c.id, h);
        uint256 lateGas = g - gasleft();
        assertEq(watchers.seatOf(c.id, 0), earlySeat, "the same seat");
        assertEq(watchers.watchOf(c.id).beacon, _mix(db), "the stored hash's header, same mix");
        emit log_named_uint("draw +10 gas", earlyGas);
        emit log_named_uint("draw +300 gas (EIP-2935)", lateGas);
    }

    /// @dev Test 2: with no code at HISTORY the window stays 256 blocks.
    function test_without_the_history_contract_the_draw_expires_at_257() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 db = _drawBlock(c);
        vm.roll(uint256(db) + 257);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawExpired.selector, db + 256));
        watchers.draw(c.id, "");
    }

    /// @dev Test 3: a wrong contract at HISTORY is never trusted, even if it answers with the header's hash: with a
    /// different codehash the window is 256 blocks, so a forged header cannot be drawn from.
    function test_a_wrong_contract_at_history_is_never_trusted() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 db = _drawBlock(c);
        bytes memory h = _header(db, _mix(db), "");
        vm.etch(HISTORY, address(new ForgeHistory()).code);
        vm.store(HISTORY, bytes32(0), keccak256(h)); // answers the header's hash for any input
        assertTrue(HISTORY.codehash != HISTORY_CODEHASH, "not the EIP's runtime");
        vm.roll(uint256(db) + 257);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawExpired.selector, db + 256));
        watchers.draw(c.id, h);
        vm.roll(uint256(db) + 300);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawExpired.selector, db + 256));
        watchers.draw(c.id, h);
        assertFalse(watchers.watchOf(c.id).drawn, "never a draw");
    }

    /// @dev Test 4: a history slot the fork has not filled is zero; `get` returns zero and the draw is `BadHeader`
    /// (the Q1 MINOR: the wider window is a margin only where the contract holds the hash).
    function test_a_zero_history_slot_is_a_bad_header() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 db = _drawBlock(c);
        bytes memory h = _header(db, _mix(db), "");
        _etchHistory();
        vm.roll(uint256(db) + 300);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadHeader.selector, db));
        watchers.draw(c.id, h);
    }

    /// @dev Test 5: the last block the history contract can serve: at +8192 the draw is `DrawExpired(+8191)`.
    function test_the_history_window_ends_at_8191_blocks() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 db = _drawBlock(c);
        bytes memory h = _header(db, _mix(db), "");
        _etchHistory();
        _fillHistory(db, keccak256(h));
        vm.roll(uint256(db) + 8192);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawExpired.selector, db + 8191));
        watchers.draw(c.id, h);
    }

    /// @dev Test 6: the returned hash replaces `blockhash`; the header must still hash to it.
    function test_a_header_that_does_not_hash_to_the_stored_hash_is_refused() public {
        Ctx memory c = _settled(STEPS, 0);
        uint64 db = _drawBlock(c);
        bytes memory good = _header(db, _mix(db), "the real block");
        bytes memory forged = _header(db, keccak256("a mix that seats me"), "the real block");
        _etchHistory();
        _fillHistory(db, keccak256(good));
        vm.roll(uint256(db) + 300);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadHeader.selector, db));
        watchers.draw(c.id, forged);
        watchers.draw(c.id, good); // the real header, at the same late block, is drawn from
        assertEq(watchers.watchOf(c.id).beacon, _mix(db), "the stored header's mix");
    }

    /// @dev Test 7: within 256 blocks the history contract is never read. Two receipts at drawBlock + 10: one drawn
    /// with no history code; one drawn after etching the history contract and storing a *different* hash in the slot it
    /// would read. Both draw from the header's own mix, so the poisoned slot was not consulted.
    function test_within_256_blocks_the_history_contract_is_not_read() public {
        Ctx memory a = _settled(STEPS, 0);
        uint64 dbA = _drawBlock(a);
        bytes memory hA = _header(dbA, _mix(dbA), "");
        vm.roll(uint256(dbA) + 10);
        vm.setBlockhash(dbA, keccak256(hA));
        watchers.draw(a.id, hA);
        assertEq(watchers.watchOf(a.id).beacon, _mix(dbA), "no history code, the header's mix");

        // the fixture's attester backs one receipt; deposit a second reservation (L + k*W) for b
        token.mint(attester, STAKE + uint256(_k()) * _w());
        vm.prank(attester);
        bond.deposit(STAKE + uint256(_k()) * _w());
        Ctx memory b = _settled(STEPS, 0);
        uint64 dbB = _drawBlock(b);
        bytes memory hB = _header(dbB, _mix(dbB), "");
        _etchHistory();
        _fillHistory(dbB, keccak256(abi.encode("a poisoned slot")));
        vm.roll(uint256(dbB) + 10);
        vm.setBlockhash(dbB, keccak256(hB));
        watchers.draw(b.id, hB);
        assertEq(watchers.watchOf(b.id).beacon, _mix(dbB), "the header's mix, not the slot's");
        assertTrue(watchers.seatOf(b.id, 0) != address(0), "a seat");
    }
}

/// @dev A contract at HISTORY that is not the EIP's runtime and answers slot 0 for any input: the forged-hash source
/// the codehash check exists to refuse.
contract ForgeHistory {
    fallback() external {
        assembly {
            mstore(0, sload(0))
            return(0, 32)
        }
    }
}
