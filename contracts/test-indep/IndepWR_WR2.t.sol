// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {WatcherRegistry, IReceiptDisputeView} from "../src/WatcherRegistry.sol";
import {IDisputeToken} from "../src/DisputeBisection.sol";

/// @dev The bond token: a plain ERC-20 with a public mint, so the registry's balance checks see the money move.
contract BondToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external { balanceOf[to] += amount; }
    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }
    function transfer(address to, uint256 amount) external returns (bool) {
        balanceOf[msg.sender] -= amount; // reverts when short: checked arithmetic
        balanceOf[to] += amount;
        return true;
    }
    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        allowance[from][msg.sender] -= amount; // reverts when short: checked arithmetic
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

/// @title IndepWR_WR2: the watcher registry's watch and draw slice (T3-17, T3-24, ZS-4, ZS-5), written from
/// RULES-WR.txt alone. This test contract plays the dispute contract: it opens the watches and answers the
/// registry's money call. The registry is tested alone, never through ReceiptDispute.
contract IndepWR_WR2 is Test, IReceiptDisputeView {
    BondToken token;
    WatcherRegistry registry;
    uint256 seatMoneyCalls;

    uint64 constant SETTLE = 100; // the snapshot block of every watch in this file
    uint64 constant DRAW = 110; // settleBlock + 10, header mode (RULES 424: drawBlock > settleBlock)
    uint64 constant TSTAR = 1000; // the receipt's horizon
    uint64 constant TC = 900; // commitDeadline, below tStar (RULES 424: commitDeadline < tStar)
    uint64 constant CMIN = 10; // RULES 549-552: the least commitment time a draw must leave
    uint64 constant UNBOND_PERIOD = 100;
    uint256 constant MIN_FIRST = 100e18;
    uint256 constant W = 500e18;
    uint256 constant BOUNTY = 10e18;
    bytes32 constant RID = keccak256("cif17/request/1");
    bytes32 constant BEACON = keccak256("cif17/prevRandao/1");
    address constant ATTESTER = address(0xA77E57);
    address constant ALICE = address(0xA11CE);
    address constant BOB = address(0xB0B);

    event WatchOpened(bytes32 indexed requestId, uint64 settleBlock, uint64 drawBlock, uint64 commitDeadline, uint64 tStar);
    event SeatDrawn(bytes32 indexed requestId, uint8 indexed seat, address indexed watcher, uint8 attempts);
    event SeatEmpty(bytes32 indexed requestId, uint8 indexed seat, uint8 attempts);

    function setUp() public {
        token = new BondToken();
        // RULES 398-399: (token, unbondingPeriod, minFirstBond, cMin)
        registry = new WatcherRegistry(IDisputeToken(address(token)), UNBOND_PERIOD, MIN_FIRST, CMIN);
        registry.setDisputes(address(this)); // RULES 399: the deployer wires the dispute contract, once
        vm.warp(100);
    }

    // ---- the dispute contract's side, as the registry sees it ----
    function challengeOf(bytes32) external pure returns (Challenge memory) {}
    function statusOf(bytes32) external pure returns (uint8) { return 3; } // RD_STATUS_INVALID
    function seatMoney(bytes32, uint256, bool) external { ++seatMoneyCalls; }

    // ---- helpers ----
    function _deposit(address who, uint256 amount) internal {
        token.mint(who, amount);
        vm.prank(who);
        token.approve(address(registry), amount);
        vm.prank(who);
        registry.deposit(amount);
    }

    function _open(uint8 k, uint32 steps) internal {
        registry.open(RID, SETTLE, DRAW, TSTAR, TC, BOUNTY, steps, k, ATTESTER);
    }

    function _be(uint256 n) internal pure returns (bytes memory out) {
        uint256 len;
        for (uint256 t = n; t != 0; t >>= 8) ++len;
        out = new bytes(len);
        for (uint256 i = 0; i < len; ++i) out[len - 1 - i] = bytes1(uint8(n >> (8 * i)));
    }

    function _copy(bytes memory dst, uint256 at, bytes memory src) internal pure {
        for (uint256 i = 0; i < src.length; ++i) dst[at + i] = src[i];
    }

    /// @dev One RLP byte string, in its shortest form.
    function _item(bytes memory b) internal pure returns (bytes memory out) {
        if (b.length <= 55) {
            out = new bytes(1 + b.length);
            out[0] = bytes1(uint8(0x80 + b.length));
            _copy(out, 1, b);
        } else {
            bytes memory len = _be(b.length);
            out = new bytes(1 + len.length + b.length);
            out[0] = bytes1(uint8(0xb7 + len.length));
            _copy(out, 1, len);
            _copy(out, 1 + len.length, b);
        }
    }

    /// @dev One RLP list over an already encoded payload.
    function _list(bytes memory payload) internal pure returns (bytes memory out) {
        if (payload.length <= 55) {
            out = new bytes(1 + payload.length);
            out[0] = bytes1(uint8(0xc0 + payload.length));
            _copy(out, 1, payload);
        } else {
            bytes memory len = _be(payload.length);
            out = new bytes(1 + len.length + payload.length);
            out[0] = bytes1(uint8(0xf7 + len.length));
            _copy(out, 1, len);
            _copy(out, 1 + len.length, payload);
        }
    }

    /// @dev RULES 431-432: one RLP list whose first 13 items are strings, followed by a 32-byte string (the
    /// 14th item, prevRandao). shape 0 is well formed; shape 1 gives the 14th item 31 bytes; shape 2 makes the
    /// 4th item a list instead of a string.
    /// AMBIGUOUS: the rule fixes only "13 strings then a 32-byte string": it gives no length for items 0-12 and
    /// does not say whether the list may carry items past the 14th, so every item here is a 32-byte string and
    /// the list ends at 14.
    function _header(bytes32 prevRandao, uint8 shape) internal pure returns (bytes memory) {
        bytes memory items;
        for (uint8 i = 0; i < 13; ++i) {
            if (shape == 2 && i == 3) items = bytes.concat(items, _list(abi.encodePacked(uint8(0))));
            else items = bytes.concat(items, _item(abi.encodePacked(bytes32(uint256(0xa5) + i))));
        }
        items = bytes.concat(items, shape == 1 ? _item(new bytes(31)) : _item(abi.encodePacked(prevRandao)));
        return _list(items);
    }

    /// @dev RULES 430-431: makes blockhash(DRAW) the header's hash, so the hash check passes.
    function _drawHeader(bytes32 prevRandao) internal returns (bytes memory hdr) {
        hdr = _header(prevRandao, 0);
        vm.setBlockhash(DRAW, keccak256(hdr));
    }

    // ---- T3-17: open ----
    /// RULES 422: `open` is the dispute contract's alone (`NotDisputes`).
    function test_T3_17_open_refusesNonDisputes() public {
        vm.prank(BOB);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotDisputes.selector, BOB));
        registry.open(RID, SETTLE, DRAW, TSTAR, TC, BOUNTY, 2, 1, ATTESTER);
    }

    /// RULES 423: `1 <= k <= 3` (`BadK`) and `steps >= 1` (`BadSteps`); a refused open leaves no watch.
    function test_T3_17_open_refusesBadKAndBadSteps() public {
        vm.roll(SETTLE + 2);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadK.selector, uint8(0)));
        registry.open(RID, SETTLE, DRAW, TSTAR, TC, BOUNTY, 2, 0, ATTESTER);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadK.selector, uint8(4)));
        registry.open(RID, SETTLE, DRAW, TSTAR, TC, BOUNTY, 2, 4, ATTESTER);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadSteps.selector, uint32(0)));
        registry.open(RID, SETTLE, DRAW, TSTAR, TC, BOUNTY, 0, 1, ATTESTER);
        assertEq(registry.seatOf(RID, 0), address(0)); // a refused open left no watch
    }

    /// RULES 424: `commitDeadline < tStar` (`TooEarly`) and `drawBlock > settleBlock` (`DrawTooEarly`).
    function test_T3_17_open_refusesTooEarlyAndDrawBlockNotAfterSettle() public {
        vm.roll(SETTLE + 2);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.TooEarly.selector, TSTAR));
        registry.open(RID, SETTLE, DRAW, TSTAR, TSTAR, BOUNTY, 2, 1, ATTESTER); // commitDeadline == tStar
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.TooEarly.selector, TSTAR));
        registry.open(RID, SETTLE, DRAW, TSTAR, TSTAR + 1, BOUNTY, 2, 1, ATTESTER); // above tStar
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooEarly.selector, SETTLE));
        registry.open(RID, SETTLE, SETTLE, TSTAR, TC, BOUNTY, 2, 1, ATTESTER); // drawBlock == settleBlock
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooEarly.selector, SETTLE - 1));
        registry.open(RID, SETTLE, SETTLE - 1, TSTAR, TC, BOUNTY, 2, 1, ATTESTER); // drawBlock < settleBlock
    }

    /// RULES 423-424 at their limits (k = 3, steps = 1, drawBlock = settleBlock + 1, commitDeadline = tStar - 1)
    /// and RULES 422: once per request (`WatchExists`). AMBIGUOUS: T3-17 names the terms `open` stores but not
    /// the `WatchOpened` event or its field order, taken from API-WR's declaration.
    function test_T3_17_open_acceptsLimitsAndRefusesSecondOpen() public {
        uint64 drawMin = SETTLE + 1;
        uint64 tcMax = TSTAR - 1;
        vm.roll(SETTLE + 2);
        vm.expectEmit(true, false, false, true);
        emit WatchOpened(RID, SETTLE, drawMin, tcMax, TSTAR);
        registry.open(RID, SETTLE, drawMin, TSTAR, tcMax, BOUNTY, 1, 3, ATTESTER);
        WatcherRegistry.Watch memory w = registry.watchOf(RID);
        assertEq(w.settleBlock, SETTLE);
        assertEq(w.drawBlock, drawMin);
        assertEq(w.tStar, TSTAR);
        assertEq(w.commitDeadline, tcMax);
        assertEq(w.bounty, BOUNTY);
        assertEq(w.steps, 1);
        assertEq(w.k, 3);
        assertEq(w.attester, ATTESTER);
        assertFalse(w.drawn);
        assertEq(w.filled, 0);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.WatchExists.selector, RID));
        registry.open(RID, SETTLE, DRAW, TSTAR, TC, BOUNTY, 2, 1, ATTESTER);
    }

    // ---- T3-17: draw ----
    /// RULES 425-427: a draw needs a known watch (`UnknownWatch`) and `drawBlock < block.number`
    /// (`DrawTooEarly`), with the draw block itself too early.
    function test_T3_17_draw_refusesTooEarlyAndUnknown() public {
        _deposit(ALICE, W);
        vm.roll(SETTLE + 2);
        _open(1, 2);
        vm.roll(DRAW + 1);
        bytes memory hdr = _drawHeader(BEACON);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.UnknownWatch.selector, keccak256("nope")));
        registry.draw(keccak256("nope"), hdr);
        vm.roll(DRAW); // the draw block itself: not yet after it
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooEarly.selector, DRAW));
        registry.draw(RID, hdr);
        vm.roll(DRAW - 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooEarly.selector, DRAW));
        registry.draw(RID, hdr);
    }

    /// RULES 429-432: the header must hash to `blockhash(drawBlock)` and be one RLP list of 13 strings and a
    /// 32-byte string; otherwise `BadHeader`. AMBIGUOUS: T3-17 says only "BadHeader otherwise", with no argument;
    /// `BadHeader(drawBlock)` is the argument T3-24 gives the late path, and it is what this test asserts.
    function test_T3_17_draw_refusesBadHeader() public {
        _deposit(ALICE, W);
        vm.roll(SETTLE + 2);
        _open(1, 2);
        vm.roll(DRAW + 1);
        // (a) well formed, but its hash is not blockhash(drawBlock)
        vm.setBlockhash(DRAW, keccak256(_header(keccak256("other/beacon"), 0)));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadHeader.selector, DRAW));
        registry.draw(RID, _header(BEACON, 0));
        // (b) the 14th item is 31 bytes, not 32 (the hash matches, so the shape is what fails)
        bytes memory h = _header(BEACON, 1);
        vm.setBlockhash(DRAW, keccak256(h));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadHeader.selector, DRAW));
        registry.draw(RID, h);
        // (c) the 4th item is a list, not a string
        h = _header(BEACON, 2);
        vm.setBlockhash(DRAW, keccak256(h));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadHeader.selector, DRAW));
        registry.draw(RID, h);
        // (d) not an RLP list at all
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadHeader.selector, DRAW));
        registry.draw(RID, abi.encodePacked(hex"deadbeef"));
    }

    /// RULES 432 (and 528): the 14th item, `prevRandao`, is the beacon; zero is `NoBeacon`.
    function test_T3_17_draw_refusesZeroBeacon() public {
        _deposit(ALICE, W);
        vm.roll(SETTLE + 2);
        _open(1, 2);
        vm.roll(DRAW + 1);
        bytes memory h = _header(bytes32(0), 0);
        vm.setBlockhash(DRAW, keccak256(h));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NoBeacon.selector, DRAW));
        registry.draw(RID, h);
    }

    /// RULES 433-438: with one watcher holding all the weight at settleBlock the seat goes to that holder (one
    /// leaf holds the whole interval), the fill emits `SeatDrawn`, `lockedUntil` rises to at least `tStar`, and a
    /// second draw is `AlreadyDrawn`. AMBIGUOUS: "at least tStar" fixes a floor and not an exact value, so the
    /// assertion is >=.
    function test_T3_17_draw_seatsSettleBlockHolderAndRefusesSecondDraw() public {
        _deposit(ALICE, W);
        assertEq(registry.totalWeightAt(SETTLE), W); // RULES 407: the root at settleBlock
        vm.roll(SETTLE + 2);
        _open(1, 2);
        vm.roll(DRAW + 1);
        bytes memory h = _drawHeader(BEACON);
        vm.expectEmit(true, true, true, false);
        emit SeatDrawn(RID, 0, ALICE, 0); // attempts is the only unindexed field: not checked
        registry.draw(RID, h);
        assertEq(registry.seatOf(RID, 0), ALICE);
        assertEq(registry.seatIndexOf(RID, ALICE), 1);
        assertEq(registry.watchOf(RID).filled, 1);
        assertTrue(registry.watchOf(RID).drawn);
        assertEq(registry.watchOf(RID).beacon, BEACON);
        assertGe(registry.lockedUntil(ALICE), TSTAR);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.AlreadyDrawn.selector, RID));
        registry.draw(RID, h);
    }

    /// RULES 437-438: with zero total weight every seat emits `SeatEmpty` and stays empty, and the draw is still
    /// spent (`AlreadyDrawn`).
    function test_T3_17_draw_zeroWeightSeatsEmpty() public {
        vm.roll(SETTLE + 2);
        _open(2, 2);
        vm.roll(DRAW + 1);
        bytes memory h = _drawHeader(BEACON);
        vm.expectEmit(true, true, false, false);
        emit SeatEmpty(RID, 0, 0); // attempts is data: not checked
        vm.expectEmit(true, true, false, false);
        emit SeatEmpty(RID, 1, 0);
        registry.draw(RID, h);
        assertEq(registry.seatOf(RID, 0), address(0));
        assertEq(registry.seatOf(RID, 1), address(0));
        assertEq(registry.watchOf(RID).filled, 0);
        assertTrue(registry.watchOf(RID).drawn);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.AlreadyDrawn.selector, RID));
        registry.draw(RID, h);
    }

    /// RULES 436-437: a watcher already seated is passed over, and a seat still empty after `MAX_ATTEMPTS` (16)
    /// emits `SeatEmpty`: one watcher holding all the weight fills one seat of three.
    function test_T3_17_draw_passesOverAlreadySeatedWatcher() public {
        _deposit(ALICE, W);
        vm.roll(SETTLE + 2);
        _open(3, 2);
        vm.roll(DRAW + 1);
        bytes memory h = _drawHeader(BEACON);
        vm.expectEmit(true, true, true, false);
        emit SeatDrawn(RID, 0, ALICE, 0);
        vm.expectEmit(true, true, false, false);
        emit SeatEmpty(RID, 1, 0);
        vm.expectEmit(true, true, false, false);
        emit SeatEmpty(RID, 2, 0);
        registry.draw(RID, h);
        assertEq(registry.seatOf(RID, 0), ALICE);
        assertEq(registry.seatOf(RID, 1), address(0));
        assertEq(registry.seatOf(RID, 2), address(0));
        assertEq(registry.watchOf(RID).filled, 1);
        assertEq(registry.seatIndexOf(RID, ALICE), 1);
    }

    /// RULES 426 (`WatchIsClosed`) with RULES 464-466: `closeWatch` is open to anyone at or after `T*`, closes
    /// the registry's watch and releases its reservations, and `draw` then refuses it.
    function test_T3_17_draw_refusesAfterCloseWatch() public {
        _deposit(ALICE, W);
        vm.roll(SETTLE + 2);
        _open(1, 2);
        vm.warp(TSTAR); // exactly tStar: closeWatch is open ("at or after T*")
        registry.closeWatch(RID);
        assertTrue(registry.watchOf(RID).closed);
        assertGe(seatMoneyCalls, 1); // the unpaid seat's reservation is released to the dispute contract
        vm.roll(DRAW + 1);
        bytes memory h = _drawHeader(BEACON);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.WatchIsClosed.selector, RID));
        registry.draw(RID, h);
        assertEq(registry.seatOf(RID, 0), address(0)); // closed with no seats drawn
    }

    // ---- T3-24: the EIP-2935 late path ----
    /// RULES 520-527: the history contract's address and codehash are fixed constants, never configurable, and
    /// with no contract at that address the window is `DRAW_BLOCKS` = 256.
    function test_T3_24_historyAddressHashAndWindowAreFixed() public {
        assertEq(registry.HISTORY(), address(0x0000F90827F1C53a10cb7A02335B175320002935));
        assertEq(registry.HISTORY_CODEHASH(), bytes32(0x6e49e66782037c0555897870e29fa5e552daf4719552131a0abce779daec0a5d));
        assertEq(registry.HISTORY_WINDOW(), 8191);
        assertEq(registry.DRAW_BLOCKS(), 256);
        assertEq(registry.HISTORY().code.length, 0); // not accepted here: EXTCODEHASH(0) != HISTORY_CODEHASH
    }

    /// RULES 523: when the history contract is not accepted, a zero `blockhash(drawBlock)` is
    /// `NoBeacon(drawBlock)`, even inside the 256-block window.
    function test_T3_24_zeroBlockhashNoBeaconWithoutHistory() public {
        _deposit(ALICE, W);
        vm.roll(SETTLE + 2);
        _open(1, 2);
        vm.roll(DRAW + 1);
        vm.setBlockhash(DRAW, bytes32(0)); // inside the window, but this block's hash reads zero
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NoBeacon.selector, DRAW));
        registry.draw(RID, _header(BEACON, 0));
    }

    /// RULES 527-528: without the history contract the window ends at `drawBlock + 256` (`DrawExpired`), and the
    /// last block of the window still draws. AMBIGUOUS: at drawBlock + 257 `blockhash(drawBlock)` is also zero, so
    /// an implementation that read the beacon before the window bound would answer `NoBeacon`; RULES 427 and 527
    /// state the window bound as the draw's own condition, which is the order this test asserts.
    function test_T3_24_windowEndsAt256WithoutHistory() public {
        _deposit(ALICE, W);
        vm.roll(SETTLE + 2);
        _open(1, 2);
        bytes memory h = _header(BEACON, 0);
        vm.roll(DRAW + 257); // one block past the window: blockhash(drawBlock) is zero again
        // IS7b fix (lead): G6, this input also has a zero blockhash(drawBlock) and no rule orders the two refusals, so
        // either stated error conforms: DrawExpired(lastBlock) (RULES 528) or NoBeacon(drawBlock) (RULES 523).
        (bool okLate, bytes memory errLate) = address(registry).call(abi.encodeCall(registry.draw, (RID, h)));
        assertFalse(okLate, "a draw past the window is refused");
        assertTrue(
            keccak256(errLate) == keccak256(abi.encodeWithSelector(WatcherRegistry.DrawExpired.selector, DRAW + 256))
                || keccak256(errLate) == keccak256(abi.encodeWithSelector(WatcherRegistry.NoBeacon.selector, DRAW)),
            "DrawExpired(DRAW + 256) or NoBeacon(DRAW)"
        );
        vm.roll(DRAW + 256); // the window's last block
        vm.setBlockhash(DRAW, keccak256(h)); // the only block range where this cheatcode applies
        registry.draw(RID, h);
        assertEq(registry.seatOf(RID, 0), ALICE);
    }

    // ---- ZS-4, ZS-5: slots that changed hands ----
    /// ZS-4 (RULES 579-580): a draw for settle block B seats B's holder of a slot that has changed hands since,
    /// and never the newcomer.
    function test_ZS4_drawSeatsSettleBlockHolderNotNewcomer() public {
        vm.roll(5);
        _deposit(ALICE, W);
        vm.roll(SETTLE + 2);
        _open(1, 2);
        // ALICE leaves after the snapshot block; BOB takes the freed slot 1
        vm.roll(105);
        vm.prank(ALICE);
        registry.requestUnbond(W); // full exit: no floor is left behind (RULES 414-416)
        vm.warp(200); // readyAt = 100 + unbondingPeriod
        vm.roll(110);
        vm.prank(ALICE);
        registry.withdraw();
        assertEq(registry.freeSlotCount(), 1);
        vm.roll(115);
        _deposit(BOB, 300e18);
        assertEq(registry.slotOf(BOB), 1); // the freed slot is reused
        assertEq(registry.freeSlotCount(), 0);
        assertEq(registry.slotAt(ALICE, SETTLE), 1);
        assertEq(registry.slotAt(BOB, SETTLE), 0); // BOB held nothing at settleBlock
        assertEq(registry.occupantAt(1, SETTLE), ALICE);
        assertEq(registry.occupantAt(1, 115), BOB);
        assertEq(registry.totalWeightAt(SETTLE), W); // the snapshot's weight: ALICE alone
        assertEq(registry.totalWeightAt(115), 300e18); // BOB's weight lives only from block 115
        vm.roll(DRAW + 20);
        registry.draw(RID, _drawHeader(BEACON));
        assertEq(registry.seatOf(RID, 0), ALICE);
        assertEq(registry.seatIndexOf(RID, ALICE), 1);
        assertEq(registry.seatIndexOf(RID, BOB), 0);
    }

    /// ZS-5 (RULES 581): a recycled slot's new holder is drawn at its own weight, from its own block on.
    function test_ZS5_recycledSlotDrawnAtOwnWeightFromOwnBlock() public {
        vm.roll(20);
        _deposit(ALICE, 150e18);
        vm.roll(30);
        vm.prank(ALICE);
        registry.requestUnbond(150e18);
        vm.warp(200);
        vm.roll(35);
        vm.prank(ALICE);
        registry.withdraw(); // slot 1 is freed
        vm.roll(40);
        _deposit(BOB, 300e18);
        assertEq(registry.slotOf(BOB), 1); // recycled
        assertEq(registry.weightAt(BOB, 39), 0); // nothing before its own block
        assertEq(registry.weightAt(BOB, 40), 300e18); // its own weight from its own block on
        assertEq(registry.weightAt(ALICE, 20), 150e18); // its past weight stays readable
        assertEq(registry.weightAt(ALICE, SETTLE), 0);
        assertEq(registry.totalWeightAt(SETTLE), 300e18); // BOB's weight, not ALICE's 150
        vm.roll(SETTLE + 2);
        _open(1, 2);
        vm.roll(DRAW + 1);
        registry.draw(RID, _drawHeader(BEACON));
        assertEq(registry.seatOf(RID, 0), BOB);
        assertEq(registry.seatIndexOf(RID, BOB), 1);
    }
}
