// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {D14Fixture} from "./D14.t.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";

/// @notice v22 D3 (PQ-0321 dispositions): the draw reads `prevRandao` from real chains' headers, not only from the
/// fixture's synthetic ones. Two recorded Sepolia headers, fetched 2026-11-13 by `eth_getBlockByNumber` and rebuilt by
/// `v22/hdr/encode_header.py`, which writes nothing unless keccak256 of the RLP equals the block's hash:
/// - block 11,478,829 (2026-08-13, Osaka): 21 fields, the shape mainnet headers have today;
/// - block 12,126,829 (2026-11-13, Glamsterdam): 23 fields (EIP-7928 `blockAccessListHash` and `slotNumber` appended),
///   the shape mainnet headers take when Glamsterdam activates there.
/// Each test makes the recorded block the receipt's draw block (`vm.setBlockhash`) and checks that the beacon is the
/// recorded `mixHash`. Fixture bytes are checked against the recorded hash first, so a damaged vector fails here.
contract D3RecordedHeaderTest is D14Fixture {
    bytes32 constant OSAKA_HASH = 0x9c5f2b5b76c63442ea31cd37eb0ae7eb11fbba90b36e799de64e8950dbd1e259;
    bytes32 constant OSAKA_MIX = 0xc2dd819738cf633d04f33ba67fb9470a90af8e75de080f873273b7676ee92b47;
    bytes32 constant GLAM_HASH = 0x28e5c678ce0ca97476eec5214afe435fc795a17f7472f7372a50211ffa66eb7b;
    bytes32 constant GLAM_MIX = 0xb358e510940cf35f9035ee5b994e56384e1d3d7fb9918e616634e73cd456ae84;

    function _k() internal pure override returns (uint8) {
        return 2;
    }

    function _recorded(string memory name) internal view returns (bytes memory) {
        return vm.parseBytes(vm.readFile(string.concat("../vectors/recorded-headers/", name)));
    }

    function _drawFrom(bytes memory h, bytes32 hash, bytes32 mix, uint256 length) internal {
        assertEq(h.length, length, "recorded length");
        assertEq(keccak256(h), hash, "the vector is the recorded block's header");
        Ctx memory c = _settled(STEPS, 5);
        uint64 db = _drawBlock(c);
        vm.roll(uint256(db) + 1);
        vm.setBlockhash(db, hash);
        watchers.draw(c.id, h);
        assertTrue(watchers.watchOf(c.id).drawn, "drawn");
        assertEq(watchers.watchOf(c.id).beacon, mix, "the beacon is the recorded prevRandao");
        for (uint8 i; i < _k(); ++i) {
            assertTrue(watchers.seatOf(c.id, i) != address(0), "every seat fills");
        }
    }

    function test_a_recorded_osaka_header_gives_its_prev_randao() public {
        _drawFrom(_recorded("sepolia-11478829-osaka.hex"), OSAKA_HASH, OSAKA_MIX, 645);
    }

    function test_a_recorded_glamsterdam_header_gives_its_prev_randao() public {
        _drawFrom(_recorded("sepolia-12126829-glamsterdam.hex"), GLAM_HASH, GLAM_MIX, 678);
    }

    function test_a_recorded_header_with_one_byte_changed_is_refused() public {
        bytes memory h = _recorded("sepolia-11478829-osaka.hex");
        Ctx memory c = _settled(STEPS, 5);
        uint64 db = _drawBlock(c);
        vm.roll(uint256(db) + 1);
        vm.setBlockhash(db, OSAKA_HASH);
        h[h.length - 1] ^= 0x01; // inside requestsHash, after field 13: the mix is intact, the hash is not
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadHeader.selector, db));
        watchers.draw(c.id, h);
        assertFalse(watchers.watchOf(c.id).drawn, "nothing is fixed");
    }
}
