// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

// IS-WR slice WR-5: T3-26 (watch completeness and the `C_min` draw cut-off), with T3-17's `draw` as needed.
// Written blind from RULES-WR.txt: every expectation cites a RULES line. The registry is tested alone; this test
// contract plays the dispute contract, and the bond token and the VRF coordinator are the stubs below.
import {Test} from "forge-std/Test.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {IDisputeToken} from "../src/DisputeBisection.sol";
import {VRFV2PlusClient} from "../src/vrf/VRFV2PlusClient.sol";
import {IVRFCoordinatorV2PlusLite} from "../src/vrf/IVRFCoordinatorV2PlusLite.sol";

/// @dev The bond token: a plain ERC-20 that moves exactly what it is asked to move, so the registry's balance
/// checks see the transfer it pulled.
contract BondToken {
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
        uint256 left = allowance[from][msg.sender];
        if (left != type(uint256).max) allowance[from][msg.sender] = left - amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

/// @dev The coordinator calls of IFACES-WR, minimal: one request id per request, no consumer bookkeeping, and a
/// `fulfill` that calls back from this address (RULES 542-543: the word is stored only from the fixed coordinator).
contract StubVrfCoordinator is IVRFCoordinatorV2PlusLite {
    uint256 public lastRequestId;
    address public registry;

    function setRegistry(address registry_) external {
        registry = registry_;
    }

    function createSubscription() external pure returns (uint256) {
        return 1;
    }

    function addConsumer(uint256, address) external {}

    function requestRandomWords(VRFV2PlusClient.RandomWordsRequest calldata) external returns (uint256 id) {
        id = ++lastRequestId;
    }

    function fulfill(uint256 id, uint256 word) external {
        uint256[] memory words = new uint256[](1);
        words[0] = word;
        WatcherRegistry(registry).rawFulfillRandomWords(id, words);
    }
}

contract IndepWR_WR5 is Test {
    // NOT TESTED HERE (T3-26, RULES 549-559): the `BadParams("cMin")` refusal and `cMin() >= commitWindow` check live
    // in `ReceiptDispute`, and `canFinalize`, `close`'s INDETERMINATE send and the hub's `NotFinalizable` /
    // `DisputeLive(live)` refuse in contracts this file does not deploy: it tests the registry alone, so only the
    // registry's own cMin, the `draw` cut-off and `complete(requestId)` are reachable. `closeWatch` on an
    // incomplete (INDETERMINATE) receipt is T3-19's, and is left to the slice that owns it.

    // The registry's events, re-declared so `expectEmit` matches by signature and emitter (RULES 436-438).
    event SeatDrawn(bytes32 indexed requestId, uint8 indexed seat, address indexed watcher, uint8 attempts);
    event SeatEmpty(bytes32 indexed requestId, uint8 indexed seat, uint8 attempts);

    BondToken internal token;
    WatcherRegistry internal reg; // header mode, cMin = 600
    WatcherRegistry internal regVrf; // VRF mode, cMin = 600
    StubVrfCoordinator internal coord;

    address internal watcher = address(0xB0B);
    address internal attester = address(0xA77E57);

    uint64 internal constant CMIN = 600;
    uint64 internal constant UNBOND = 7 days;
    uint256 internal constant MIN_BOND = 100e18;

    // Header-mode watch terms (RULES 422-428): settle block 1000, draw block 1001, T* 1_030_000, T_c 1_020_000.
    // IS10 fix (lead) F3-70 (kind 1): T* was 1_010_000, below T_c, which RULES 425 refuses (`commitDeadline < tStar`,
    // TooEarly; IS9: 11 tests); T* now lies after T_c as the rule requires, and VRF_TSTAR likewise.
    uint64 internal constant SETTLE = 1_000;
    uint64 internal constant DRAWB = 1_001;
    uint64 internal constant TSTAR = 1_030_000;
    uint64 internal constant COMMIT = 1_020_000;
    uint64 internal constant CUTOFF = COMMIT - CMIN; // 1_019_400 (RULES 551)

    // VRF-mode watch terms (T3-25): opened at 1_000_000, vrfLead 900, T_c 1_002_000.
    uint64 internal constant NOW0 = 1_000_000;
    uint64 internal constant VRF_TSTAR = 1_003_000; // IS10 fix (lead) F3-70: was 1_001_500, below VRF_COMMIT
    uint64 internal constant VRF_COMMIT = 1_002_000;

    function setUp() public {
        token = new BondToken();
        vm.warp(NOW0);
        reg = new WatcherRegistry(IDisputeToken(address(token)), UNBOND, MIN_BOND, CMIN);
        reg.setDisputes(address(this)); // RULES 399-400: the deployer wires the dispute contract, once
        coord = new StubVrfCoordinator();
        regVrf = new WatcherRegistry(IDisputeToken(address(token)), UNBOND, MIN_BOND, CMIN);
        // RULES 531-534: the beacon before setDisputes; vrfLead 900 > cMin 600, requestGas >= 100_000, callbackGas > 0.
        regVrf.setBeacon(address(coord), keccak256("key"), 3, 100_000, 200_000, 900, false);
        regVrf.setDisputes(address(this));
        coord.setRegistry(address(regVrf));
        token.mint(watcher, 10_000e18);
        vm.startPrank(watcher);
        token.approve(address(regVrf), type(uint256).max);
        vm.stopPrank();
        vm.roll(1_000);
        vm.prank(watcher);
        regVrf.deposit(1_000e18); // RULES 407-408: this weight counts from block 1000 on
    }

    /// @dev RULES 422-424: one header-mode watch, `drawBlock = settleBlock + 1`, `steps = 3`, `bounty = 1e18`.
    function _openHeader(WatcherRegistry r, bytes32 id, uint64 tStar, uint64 commitDeadline, uint8 k) internal {
        r.open(id, SETTLE, DRAWB, tStar, commitDeadline, 1e18, 3, k, attester);
    }

    /// @dev RULES 536-543: `open` in VRF mode makes the one request; returns T_c - cMin, T3-26's cut-off.
    function _openVrf(bytes32 id, uint64 settleBlock, uint8 k) internal returns (uint64) {
        regVrf.open(id, settleBlock, 0, VRF_TSTAR, VRF_COMMIT, 1e18, 3, k, attester);
        return VRF_COMMIT - regVrf.cMin();
    }

    /// @dev RULES 541-543: delivers the word for the last request (the beacon is `keccak256(abi.encode(words[0]))`).
    function _fulfill(uint256 word) internal {
        coord.fulfill(coord.lastRequestId(), word);
    }

    function test_T3_26_constructorRefusesZeroCMin() public {
        // RULES 549-550: `cMin`, a fourth constructor argument, zero is `BadCMin(cMin)`.
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadCMin.selector, uint64(0)));
        new WatcherRegistry(IDisputeToken(address(token)), UNBOND, MIN_BOND, 0);
    }

    function test_T3_26_cMinIsTheFourthConstructorArgument() public {
        // RULES 549-550: cMin is the fourth constructor argument and no rule bounds it from above.
        assertEq(uint256(reg.cMin()), uint256(CMIN));
        WatcherRegistry longC = new WatcherRegistry(IDisputeToken(address(token)), UNBOND, MIN_BOND, 800_000);
        // Above the unbonding period, so it is not derived from the cooldown (RULES 549-550).
        assertEq(uint256(longC.cMin()), 800_000);
        assertEq(uint256(longC.unbondingPeriod()), uint256(UNBOND));
    }

    function test_T3_26_drawAllowedWithExactlyCMinLeft() public {
        // RULES 551-552: `draw` refuses `DrawTooLate(commitDeadline - cMin)` when
        // `block.timestamp + cMin > commitDeadline`. At `block.timestamp == commitDeadline - cMin` the two sides are
        // equal, so the cut-off does not fire and the mode check decides: here the block is at `drawBlock`, which
        // RULES 427 refuses with `DrawTooEarly(drawBlock)`.
        // AMBIGUOUS: RULES 427's window is checked before `blockhash(drawBlock)` is read, since a block at or after
        // the draw block cannot have a hash yet; T3-24's `NoBeacon` clause covers a zero hash *inside* the window,
        // and if it were read as covering this case too the refusal would be `NoBeacon(drawBlock)`.
        bytes32 id = keccak256("wr5-exactly-cmin");
        _openHeader(reg, id, TSTAR, COMMIT, 1);
        vm.roll(DRAWB);
        vm.warp(CUTOFF);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooEarly.selector, DRAWB));
        reg.draw(id, hex"deadbeef");
    }

    function test_T3_26_drawRefusedOneSecondPastCutoff() public {
        // RULES 551-552: one second later `block.timestamp + cMin == commitDeadline + 1`, so the cut-off fires with
        // `commitDeadline - cMin` and it fires "before any mode check" — the same state would otherwise fail
        // RULES 427's window. No seat is drawn with less than `cMin` left to commit.
        bytes32 id = keccak256("wr5-one-second-late");
        _openHeader(reg, id, TSTAR, COMMIT, 1);
        vm.roll(DRAWB);
        vm.warp(CUTOFF + 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooLate.selector, CUTOFF));
        reg.draw(id, hex"deadbeef");
        assertEq(reg.seatOf(id, 0), address(0));
        assertFalse(reg.paidOf(id, 0));
        assertFalse(reg.complete(id)); // RULES 553-554: filled 0 of k 1
        assertEq(uint256(reg.lockedUntil(watcher)), 0); // RULES 436-437: only a filled seat raises the lock
    }

    function test_T3_26_drawTooLateCarriesCommitDeadlineMinusCMin() public {
        // RULES 551: the refusal carries `commitDeadline - cMin`, so each registry's own cMin moves the boundary.
        // AMBIGUOUS: T_c < cMin makes that subtraction undefined for uint64, so no test here opens a watch whose
        // commit deadline is below cMin; the rule fixes the argument only where it exists.
        WatcherRegistry slow = new WatcherRegistry(IDisputeToken(address(token)), UNBOND, MIN_BOND, 1_800);
        slow.setDisputes(address(this));
        bytes32 a = keccak256("wr5-cmin-600");
        bytes32 b = keccak256("wr5-cmin-1800");
        _openHeader(reg, a, TSTAR, COMMIT, 1);
        _openHeader(slow, b, TSTAR, COMMIT, 1);
        vm.roll(DRAWB);
        vm.warp(COMMIT - 1_800 + 1); // one second past the 1800-second registry's cut-off
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooLate.selector, uint64(COMMIT - 1_800)));
        slow.draw(b, hex"deadbeef");
        // The same second leaves 1_199 seconds to commit under cMin = 600, so that cut-off does not fire there.
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooEarly.selector, DRAWB));
        reg.draw(a, hex"deadbeef");
    }

    function test_T3_26_drawTooLateBeforeHeaderChecks() public {
        // RULES 551-552: the cut-off is checked "before any mode check". Here the block is inside RULES 427's window
        // (`drawBlock + 100`), so only the header could be refused next, and the cut-off still wins.
        bytes32 id = keccak256("wr5-before-mode-check");
        _openHeader(reg, id, TSTAR, COMMIT, 1);
        vm.roll(DRAWB + 100);
        vm.warp(CUTOFF + 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooLate.selector, CUTOFF));
        reg.draw(id, hex"deadbeef");
    }

    function test_T3_26_openNotBoundByCutoff() public {
        // RULES 551-552: the cut-off belongs to `draw`; `open`'s refusals (RULES 422-424) do not include it. A watch
        // may open already past the cut-off and still before T*, and its draw then refuses at once.
        bytes32 id = keccak256("wr5-open-late");
        vm.warp(CUTOFF + 1);
        _openHeader(reg, id, COMMIT + 100, COMMIT, 1); // no revert: the watch exists; IS10 fix (lead) F3-71 (kind 1): T* was
        // CUTOFF + 100, below T_c, which RULES 425 refuses; it is now just after T_c, still a watch opened past the cut-off
        assertEq(uint256(reg.watchOf(id).tStar), uint256(COMMIT + 100));
        vm.roll(DRAWB + 100);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooLate.selector, CUTOFF));
        reg.draw(id, hex"deadbeef");
    }

    function test_T3_26_completeTrueWithoutWatch() public {
        // RULES 553-554: complete is true when the receipt has no watch (`tStar == 0`).
        bytes32 id = keccak256("wr5-no-watch");
        assertTrue(reg.complete(id));
        assertEq(uint256(reg.watchOf(id).tStar), 0);
        assertTrue(regVrf.complete(id));
    }

    function test_T3_26_completeFalseForUndrawnWatch() public {
        // RULES 553-554: true only for no watch or `filled == k`; an opened k = 1 watch with no draw has filled 0.
        bytes32 id = keccak256("wr5-undrawn");
        _openHeader(reg, id, TSTAR, COMMIT, 1);
        assertEq(uint256(reg.watchOf(id).k), 1);
        assertEq(uint256(reg.watchOf(id).filled), 0);
        assertFalse(reg.complete(id));
    }

    function test_T3_26_completeTrueWhenAllSeatsFilled() public {
        // RULES 544: in VRF mode `draw` ignores the header and has no block bounds, so the "filled == k" branch of
        // RULES 553-554 is exercised with no header bytes. RULES 551: the draw is at exactly T_c - cMin, the last
        // second the cut-off allows.
        bytes32 id = keccak256("wr5-vrf-full");
        uint64 cutoff = _openVrf(id, SETTLE, 1);
        _fulfill(0x1234); // RULES 541-543: the word is stored because it arrives by drawDeadline
        vm.warp(cutoff);
        vm.expectEmit(true, true, true, true, address(regVrf));
        emit SeatDrawn(id, 0, watcher, 0); // RULES 433-437: the only holder's interval holds every point, so a = 0
        // AMBIGUOUS: the rule numbers attempts from 0 and does not say whether the field counts them, so a fill on the
        // first attempt is read as `attempts = 0`.
        regVrf.draw(id, "");
        assertEq(regVrf.seatOf(id, 0), watcher);
        assertEq(uint256(regVrf.watchOf(id).filled), 1);
        assertTrue(regVrf.complete(id)); // RULES 553-554: filled == k
    }

    function test_T3_26_completeFalseWhenSeatPassedOver() public {
        // RULES 433-437: a watcher already seated is passed over and a seat still empty after MAX_ATTEMPTS = 16
        // attempts emits `SeatEmpty` and stays empty, so one holder drawing k = 2 fills 1 of 2.
        bytes32 id = keccak256("wr5-passed-over");
        uint64 cutoff = _openVrf(id, SETTLE, 2);
        _fulfill(0x5678);
        vm.warp(cutoff);
        vm.expectEmit(true, true, false, false, address(regVrf)); // AMBIGUOUS: RULES 437 fixes 16 attempts, not the field
        emit SeatEmpty(id, 1, 16);
        regVrf.draw(id, "");
        assertEq(regVrf.seatOf(id, 0), watcher);
        assertEq(regVrf.seatOf(id, 1), address(0));
        assertEq(uint256(regVrf.watchOf(id).filled), 1);
        assertFalse(regVrf.complete(id)); // RULES 553-554: filled 1 != k 2
    }

    function test_T3_26_completeFalseOnZeroWeightDraw() public {
        // RULES 437-438: with the total weight zero every seat emits `SeatEmpty` and stays empty. The one deposit
        // counts from block 1000 on (RULES 407-408), so the snapshot at block 999 weighs nothing: the watch fills 0.
        bytes32 id = keccak256("wr5-zero-weight");
        vm.roll(SETTLE - 1); // IS10 fix (lead) F3-72 (kind 1): in VRF mode the snapshot is the request block (RULES 540), so
        // the settle-block argument below is ignored; the roll puts the request at block 999, the snapshot the comment names
        uint64 cutoff = _openVrf(id, SETTLE - 1, 3);
        _fulfill(0x9abc);
        vm.warp(cutoff);
        vm.expectEmit(true, true, false, false, address(regVrf)); // AMBIGUOUS: the reported attempts count is unstated
        emit SeatEmpty(id, 0, 16);
        regVrf.draw(id, "");
        assertEq(regVrf.seatOf(id, 0), address(0));
        assertEq(regVrf.seatOf(id, 2), address(0));
        assertEq(uint256(regVrf.watchOf(id).filled), 0);
        assertFalse(regVrf.complete(id)); // RULES 553-554: filled 0 != k 3
    }

    function test_T3_26_drawTooLateBeforeBeaconRead() public {
        // RULES 551-552: the cut-off comes "before any mode check", so a VRF watch whose word was never delivered
        // refuses `DrawTooLate` past the cut-off rather than reaching its own beacon read (RULES 544).
        bytes32 id = keccak256("wr5-late-no-word");
        uint64 cutoff = _openVrf(id, SETTLE, 1);
        vm.warp(cutoff + 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooLate.selector, cutoff));
        regVrf.draw(id, "");
        assertFalse(regVrf.complete(id));
    }

    function test_T3_26_vrfDrawRefusedPastCutoff() public {
        // RULES 551-552 with RULES 544: the word is stored, so without the cut-off this draw at `cutoff + 1` would
        // fill the seat; the cut-off refuses it and no seat exists afterwards.
        bytes32 id = keccak256("wr5-vrf-late");
        uint64 cutoff = _openVrf(id, SETTLE, 1);
        _fulfill(0xdef0);
        vm.warp(cutoff + 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooLate.selector, cutoff));
        regVrf.draw(id, "");
        assertEq(regVrf.seatOf(id, 0), address(0));
        assertEq(uint256(regVrf.lockedUntil(watcher)), 0);
        assertFalse(regVrf.complete(id));
    }
}
