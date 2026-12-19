// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

// IndepWR_WR4: independent tests for T3-25, the VRF beacon variant of `WatcherRegistry`.
// Written from RULES-WR.txt alone; each expectation cites its rule line as `// RULES <n>`.
// The registry is deployed directly and this test contract plays the dispute contract (`setDisputes`).

import {Test} from "forge-std/Test.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {IDisputeToken} from "../src/DisputeBisection.sol";
import {IVRFCoordinatorV2PlusLite} from "../src/vrf/IVRFCoordinatorV2PlusLite.sol";
import {VRFV2PlusClient} from "../src/vrf/VRFV2PlusClient.sol";

/// @dev A minimal payment token for watcher bonds: only what `IDisputeToken` declares, plus mint/approve.
contract BondToken is IDisputeToken {
    mapping(address => uint256) public override balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external override returns (bool) {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external override returns (bool) {
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

/// @dev A stub VRF v2.5 coordinator: records every call `setBeacon` and `open` make, and can fail a request.
contract StubVrfCoordinator is IVRFCoordinatorV2PlusLite {
    uint256 public nextSubId = 7;
    uint256 public nextRequestId = 42;
    bool public revertRequest;

    uint256 public subscriptions;
    uint256 public requests;
    uint256 public consumers;
    address public consumer;

    bytes32 public lastKeyHash;
    uint256 public lastSubId;
    uint16 public lastConfirmations;
    uint32 public lastCallbackGas;
    uint32 public lastNumWords;

    function setRevertRequest(bool on) external {
        revertRequest = on;
    }

    function createSubscription() external override returns (uint256) {
        subscriptions += 1;
        return nextSubId;
    }

    function addConsumer(uint256, address who) external override {
        consumers += 1;
        consumer = who;
    }

    function requestRandomWords(VRFV2PlusClient.RandomWordsRequest calldata req) external override returns (uint256) {
        requests += 1;
        if (revertRequest) revert("vrf request refused");
        lastKeyHash = req.keyHash;
        lastSubId = req.subId;
        lastConfirmations = req.requestConfirmations;
        lastCallbackGas = req.callbackGasLimit;
        lastNumWords = req.numWords;
        return nextRequestId;
    }
}

contract IndepWR_WR4Test is Test {
    // Events mirrored from API-WR for `vm.expectEmit`; only the indexed fields are checked.
    event VrfRequested(bytes32 indexed requestId, uint256 indexed vrfRequestId);
    event VrfUnavailable(bytes32 indexed requestId);
    event SeatDrawn(bytes32 indexed requestId, uint8 indexed seat, address indexed watcher, uint8 attempts);
    event SeatEmpty(bytes32 indexed requestId, uint8 indexed seat, uint8 attempts);

    BondToken token;
    StubVrfCoordinator coord;
    WatcherRegistry reg;

    address constant W1 = address(0xA11CE);
    address constant W2 = address(0xB0B);
    address constant ATTESTER = address(0xD47A);
    bytes32 constant KH = keccak256("vrf-key-hash");
    bytes32 constant RID = keccak256("request-1");
    bytes32 constant RID2 = keccak256("request-2");

    uint64 constant COOLDOWN = 10;
    uint256 constant MIN_BOND = 100;
    uint64 constant CMIN = 50;
    uint64 constant VRF_LEAD = 100;

    function setUp() public {
        vm.warp(1_000_000);
        vm.roll(1_000);
        token = new BondToken();
        coord = new StubVrfCoordinator();
        reg = new WatcherRegistry(IDisputeToken(address(token)), COOLDOWN, MIN_BOND, CMIN);
        // T3-25: the beacon is set once, before the dispute contract is wired.
        reg.setBeacon(address(coord), KH, 3, 200_000, 100_000, VRF_LEAD, false);
        reg.setDisputes(address(this));
        token.mint(W1, 1_000_000);
        token.mint(W2, 1_000_000);
        vm.prank(W1);
        token.approve(address(reg), type(uint256).max);
        vm.prank(W2);
        token.approve(address(reg), type(uint256).max);
    }

    // ---- helpers ----

    function _fresh() internal returns (WatcherRegistry) {
        return new WatcherRegistry(IDisputeToken(address(token)), COOLDOWN, MIN_BOND, CMIN);
    }

    function _deposit(WatcherRegistry r, address who, uint256 amount) internal {
        vm.prank(who);
        r.deposit(amount);
    }

    /// @dev `open` as the dispute contract would call it: the two block arguments are nonsense on purpose
    /// (drawBlock 1 < settleBlock 5), which the VRF mode ignores (RULES 424).
    function _open(WatcherRegistry r, bytes32 rid, uint64 commitDeadline, uint32 steps, uint8 k, uint256 gas)
        internal
    {
        r.open{gas: gas}(rid, 5, 1, commitDeadline + 5_000, commitDeadline, 500, steps, k, ATTESTER);
    }

    function _words(uint256 v) internal pure returns (uint256[] memory w) {
        w = new uint256[](1);
        w[0] = v;
    }

    function _arbNumber(uint256 n) internal {
        vm.mockCall(address(100), abi.encodeWithSelector(bytes4(keccak256("arbBlockNumber()"))), abi.encode(n));
    }

    // ---- T3-25: setBeacon ----

    /// RULES 531-532: `setBeacon(...)` is the deployer's alone (`NotDeployer`).
    function test_T3_25_setBeacon_isDeployerAlone() public {
        WatcherRegistry r = _fresh();
        vm.prank(W1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotDeployer.selector, W1));
        r.setBeacon(address(coord), KH, 3, 200_000, 100_000, VRF_LEAD, false);
        assertFalse(r.vrfMode());
    }

    /// RULES 533: `setBeacon` refuses a zero coordinator (`ZeroAddress`).
    function test_T3_25_setBeacon_refusesZeroCoordinator() public {
        WatcherRegistry r = _fresh();
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.ZeroAddress.selector));
        r.setBeacon(address(0), KH, 3, 200_000, 100_000, VRF_LEAD, false);
        assertEq(r.coordinator(), address(0));
    }

    /// RULES 533-534: `vrfLead <= cMin` is `BadVrfLead`, `requestGas` below 100,000 is `BadRequestGas`,
    /// `callbackGas == 0` is `BadCallbackGas`; the exact boundary of each is accepted one unit above.
    function test_T3_25_setBeacon_parameterBoundaries() public {
        WatcherRegistry a = _fresh(); // cMin = 50
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadVrfLead.selector, uint64(50)));
        a.setBeacon(address(coord), KH, 3, 200_000, 100_000, 50, false);
        a.setBeacon(address(coord), KH, 3, 200_000, 100_000, 51, false);
        assertEq(uint256(a.vrfLead()), 51);

        WatcherRegistry b = _fresh();
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadRequestGas.selector, uint32(99_999)));
        b.setBeacon(address(coord), KH, 3, 200_000, 99_999, VRF_LEAD, false);
        b.setBeacon(address(coord), KH, 3, 200_000, 100_000, VRF_LEAD, false);
        assertEq(uint256(b.vrfRequestGas()), 100_000);

        WatcherRegistry c = _fresh();
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadCallbackGas.selector, uint32(0)));
        c.setBeacon(address(coord), KH, 3, 0, 100_000, VRF_LEAD, false);
        c.setBeacon(address(coord), KH, 3, 1, 100_000, VRF_LEAD, false);
        assertEq(uint256(c.vrfCallbackGas()), 1);
    }

    /// RULES 532: `setBeacon` runs once (`AlreadyBeacon`) and only before `setDisputes` (`AlreadyWired`).
    function test_T3_25_setBeacon_onceAndBeforeWiring() public {
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.AlreadyBeacon.selector));
        reg.setBeacon(address(coord), KH, 3, 200_000, 100_000, VRF_LEAD, false);

        WatcherRegistry wired = _fresh();
        wired.setDisputes(address(this));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.AlreadyWired.selector, address(this)));
        wired.setBeacon(address(coord), KH, 3, 200_000, 100_000, VRF_LEAD, false);
        assertFalse(wired.vrfMode());
    }

    /// RULES 534-536: `setBeacon` stores its parameters, creates a subscription the registry owns and adds the
    /// registry as its only consumer.
    function test_T3_25_setBeacon_createsSubscription() public {
        assertEq(reg.coordinator(), address(coord));
        assertEq(reg.vrfKeyHash(), KH);
        assertEq(uint256(reg.vrfConfirmations()), 3);
        assertEq(uint256(reg.vrfCallbackGas()), 200_000);
        assertEq(uint256(reg.vrfRequestGas()), 100_000);
        assertEq(uint256(reg.vrfLead()), 100);
        assertFalse(reg.arbClock());
        assertTrue(reg.vrfMode(), "the beacon is set");
        assertEq(reg.subId(), coord.nextSubId());
        assertEq(coord.subscriptions(), 1);
        assertEq(coord.consumers(), 1);
        assertEq(coord.consumer(), address(reg));
    }

    // ---- T3-25: `open` makes the one request ----

    /// RULES 536-541: with the beacon set `open` makes exactly one `requestRandomWords`, `drawBlock` becomes the
    /// request block, `drawDeadline` is `T_c - vrfLead`, and the request is recorded once.
    function test_T3_25_open_makesOneRequest() public {
        uint64 tc = uint64(block.timestamp) + 1_000;
        vm.expectEmit(true, true, false, false);
        emit VrfRequested(RID, 42);
        _open(reg, RID, tc, 3, 2, 2_000_000);
        assertEq(coord.requests(), 1);
        assertEq(coord.lastKeyHash(), KH);
        assertEq(coord.lastSubId(), reg.subId());
        assertGe(uint256(coord.lastNumWords()), 1);

        WatcherRegistry.Watch memory w = reg.watchOf(RID);
        assertEq(uint256(w.drawBlock), block.number, "drawBlock is the request block");
        assertEq(uint256(w.drawDeadline), uint256(tc) - 100);
        assertEq(w.requestId, 42);
        assertTrue(w.vrfRequested);
        assertEq(reg.requestWatch(42), RID);
        assertEq(uint256(w.k), 2);
        assertEq(uint256(w.filled), 0);
        // AMBIGUOUS: T3-17 line 424 says the two block arguments are ignored and "the snapshot is the request block",
        // while T3-25 only names `drawBlock`. Read as: `settleBlock` is the request block too.
        assertEq(uint256(w.settleBlock), block.number, "the snapshot is the request block");
    }

    /// RULES 536-537: the request is skipped, with `VrfUnavailable`, when the commit deadline is not more than
    /// `vrfLead` seconds away; one second further it is made.
    function test_T3_25_open_skipBoundaryIsVrfLead() public {
        uint64 now_ = uint64(block.timestamp);
        uint64 tcSkip = now_ + VRF_LEAD; // not more than vrfLead away: skipped
        vm.expectEmit(true, false, false, false);
        emit VrfUnavailable(RID);
        _open(reg, RID, tcSkip, 3, 1, 2_000_000);
        assertEq(coord.requests(), 0, "no request when the lead is too short");
        WatcherRegistry.Watch memory w = reg.watchOf(RID);
        assertEq(w.requestId, 0);
        assertFalse(w.vrfRequested);
        assertEq(uint256(w.filled), 0);
        // RULES 540-541: `drawDeadline` is `T_c - vrfLead`; the "zero" case is the underflow (`T_c <= vrfLead`
        // as an absolute timestamp), not this skip.
        // AMBIGUOUS: "zero when T_c <= vrfLead" reads as an underflow guard; here T_c - vrfLead = now_, not zero.
        assertEq(uint256(w.drawDeadline), uint256(tcSkip) - 100);
        // IS10 fix (lead) F3-67: the NoBeacon draw check is removed (kind 3, gap G9). RULES 538 says a withheld word "ends the
        // watch with no seats"; RULES 544 makes a zero word NoBeacon and RULES 425 a second draw AlreadyDrawn, and the rules
        // do not say whether the skip is that watch's one draw (IS9: AlreadyDrawn; the reference marks the skip drawn).

        uint64 tcOk = now_ + VRF_LEAD + 1; // one second more: the request is made
        _open(reg, RID2, tcOk, 3, 1, 2_000_000);
        assertEq(coord.requests(), 1);
        assertTrue(reg.watchOf(RID2).vrfRequested);
    }

    /// RULES 537-538: a reverted request also leaves `VrfUnavailable` and the watch with no seats.
    function test_T3_25_open_revertedRequestIsVrfUnavailable() public {
        coord.setRevertRequest(true);
        uint64 tc = uint64(block.timestamp) + 1_000;
        vm.expectEmit(true, false, false, false);
        emit VrfUnavailable(RID);
        _open(reg, RID, tc, 3, 1, 2_000_000);
        WatcherRegistry.Watch memory w = reg.watchOf(RID);
        assertEq(w.requestId, 0, "a reverted request leaves no request id");
        assertFalse(w.vrfRequested);
        assertEq(uint256(w.filled), 0);
    }

    /// RULES 538-539: no function re-requests; a second `open` of the same receipt is `WatchExists`.
    function test_T3_25_open_secondOpenIsWatchExists() public {
        uint64 tc = uint64(block.timestamp) + 1_000;
        _open(reg, RID, tc, 3, 1, 2_000_000);
        assertEq(coord.requests(), 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.WatchExists.selector, RID));
        _open(reg, RID, tc, 3, 1, 2_000_000);
        assertEq(coord.requests(), 1, "a second open makes no second request");
    }

    /// RULES 539-540: a request that cannot be forwarded `requestGas` plus the margin is `InsufficientRequestGas`.
    function test_T3_25_open_insufficientRequestGas() public {
        WatcherRegistry r = _fresh();
        r.setBeacon(address(coord), KH, 3, 200_000, 5_000_000, VRF_LEAD, false);
        r.setDisputes(address(this));
        uint64 tc = uint64(block.timestamp) + 1_000;
        // AMBIGUOUS: RULES names "the margin" but not its value; the guard reads it as `requestGas + VRF_GAS_MARGIN`
        // under the EIP-150 63/64 discount (API-WR). This asserts a gross shortfall, not the exact edge.
        vm.expectRevert(WatcherRegistry.InsufficientRequestGas.selector);
        _open(r, RID, tc, 3, 1, 1_000_000);
        _open(r, RID, tc, 3, 1, 30_000_000);
        assertEq(coord.requests(), 1, "with gas to spare the request is made");
    }

    // ---- T3-25: `rawFulfillRandomWords` ----

    /// RULES 541-543: the word is stored only from the fixed coordinator (`NotCoordinator`).
    function test_T3_25_fulfill_onlyFromCoordinator() public {
        uint64 tc = uint64(block.timestamp) + 1_000;
        _open(reg, RID, tc, 3, 1, 2_000_000);
        uint256 rid = reg.watchOf(RID).requestId;
        vm.prank(W1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotCoordinator.selector, W1));
        reg.rawFulfillRandomWords(rid, _words(777));
        assertEq(reg.watchOf(RID).beacon, bytes32(0));
    }

    /// RULES 541-542: the beacon is `keccak256(abi.encode(words[0]))` when the word arrives by `drawDeadline`,
    /// and a word after it stores nothing (no revert).
    function test_T3_25_fulfill_drawDeadlineBoundary() public {
        uint64 tc = uint64(block.timestamp) + 1_000;
        _open(reg, RID, tc, 3, 1, 2_000_000);
        uint256 rid = reg.watchOf(RID).requestId;
        uint64 deadline = reg.watchOf(RID).drawDeadline;

        vm.warp(deadline + 1);
        vm.prank(address(coord));
        reg.rawFulfillRandomWords(rid, _words(777)); // late: ignored without a revert
        assertEq(reg.watchOf(RID).beacon, bytes32(0), "a late word stores nothing");

        vm.warp(deadline);
        vm.prank(address(coord));
        reg.rawFulfillRandomWords(rid, _words(777)); // by the deadline: stored
        assertEq(reg.watchOf(RID).beacon, keccak256(abi.encode(uint256(777))));
    }

    /// RULES 543-544: an empty array, an unknown id, an already set beacon and a closed watch are ignored without
    /// a revert.
    function test_T3_25_fulfill_ignoredWithoutRevert() public {
        uint64 tc = uint64(block.timestamp) + 1_000;
        _open(reg, RID, tc, 3, 1, 2_000_000);
        uint256 rid = reg.watchOf(RID).requestId;

        vm.prank(address(coord));
        reg.rawFulfillRandomWords(rid, new uint256[](0)); // empty array
        assertEq(reg.watchOf(RID).beacon, bytes32(0));

        vm.prank(address(coord));
        reg.rawFulfillRandomWords(999_999, _words(1)); // unknown id
        assertEq(reg.watchOf(RID).beacon, bytes32(0));

        vm.prank(address(coord));
        reg.rawFulfillRandomWords(rid, _words(555));
        bytes32 first = keccak256(abi.encode(uint256(555)));
        assertEq(reg.watchOf(RID).beacon, first);

        vm.prank(address(coord));
        reg.rawFulfillRandomWords(rid, _words(666)); // beacon already set
        assertEq(reg.watchOf(RID).beacon, first, "a set beacon is not overwritten");

        vm.warp(tc + 5_000); // T*: `closeWatch` is open at or after T* (RULES 464-465)
        reg.closeWatch(RID);
        vm.prank(address(coord));
        reg.rawFulfillRandomWords(rid, _words(888)); // closed watch
        assertEq(reg.watchOf(RID).beacon, first, "a closed watch stores nothing");
    }

    // ---- T3-25: the VRF draw and the arb clock ----

    /// RULES 544-545: `draw` reads the stored word (zero is `NoBeacon`), ignores `header`, has no block bounds and
    /// fills the seats from the word.
    function test_T3_25_draw_readsWordAndIgnoresHeader() public {
        _deposit(reg, W1, 100); // the only weight, at block 1_000
        uint64 now_ = uint64(block.timestamp);
        uint64 tc = now_ + 1_000;
        _open(reg, RID, tc, 3, 2, 2_000_000);
        uint256 rid = reg.watchOf(RID).requestId;

        // No word yet: the beacon is zero, `NoBeacon`, and the header is not even looked at (else `BadHeader`).
        vm.expectPartialRevert(WatcherRegistry.NoBeacon.selector); // IS10 fix (lead) F3-68: precedent A
        reg.draw(RID, hex"deadbeef");

        vm.warp(reg.watchOf(RID).drawDeadline);
        vm.prank(address(coord));
        reg.rawFulfillRandomWords(rid, _words(424_242));

        // No block bounds in this mode: 20,000 blocks past the request block, and a garbage header.
        vm.roll(block.number + 20_000);
        vm.warp(now_ + 500); // still before T3-26's cutoff (T_c - cMin = now_ + 950)
        vm.expectEmit(true, true, true, false);
        emit SeatDrawn(RID, 0, W1, 0);
        reg.draw(RID, hex"c0ffee");

        WatcherRegistry.Watch memory w = reg.watchOf(RID);
        assertEq(w.beacon, keccak256(abi.encode(uint256(424_242))), "the word's hash is the beacon");
        assertEq(w.seats[0], W1, "the only holder fills seat 0");
        assertEq(uint256(w.filled), 1, "seat 1 has no one left to seat: it stays empty");
        assertEq(w.seats[1], address(0));
    }

    /// RULES 545-547: with `arbClock` every checkpoint write (weight sums and both holder histories) is keyed to
    /// `ArbSys(100).arbBlockNumber()`; without it, to `block.number`.
    function test_T3_25_arbClock_keysCheckpointsToArbBlock() public {
        WatcherRegistry r = _fresh();
        r.setBeacon(address(coord), KH, 3, 200_000, 100_000, VRF_LEAD, true);
        assertTrue(r.arbClock());
        // IS10 fix (lead) F3-69 (kind 1): setUp approves only `reg`; the fresh registry needs its own approvals (IS9:
        // TokenMisbehaved at the first deposit).
        vm.prank(W1);
        token.approve(address(r), type(uint256).max);
        vm.prank(W2);
        token.approve(address(r), type(uint256).max);

        _arbNumber(5_000);
        vm.roll(1_000);
        _deposit(r, W1, 100);
        assertEq(r.weightAt(W1, 5_000), 100, "the weight sum is keyed to the arb block");
        assertEq(r.weightAt(W1, 4_999), 0);
        assertEq(r.weightAt(W1, 1_000), 0, "not to block.number");
        assertEq(r.totalWeightAt(5_000), 100);
        assertEq(r.totalWeightAt(4_999), 0);
        assertEq(uint256(r.slotAt(W1, 5_000)), 1, "the watcher history is keyed to the arb block");
        assertEq(uint256(r.slotAt(W1, 4_999)), 0);
        assertEq(r.occupantAt(1, 5_000), W1, "the holder history is keyed to the arb block");
        assertEq(r.occupantAt(1, 4_999), address(0));

        _arbNumber(6_000);
        _deposit(r, W2, 300);
        assertEq(r.weightAt(W2, 5_500), 0, "a snapshot at 5_500 cannot take stake bonded at 6_000");
        assertEq(r.totalWeightAt(5_500), 100);
        assertEq(r.totalWeightAt(6_000), 400);

        // The contrast: the suite's registry has arbClock off, so its keys are block numbers (RULES 546).
        vm.roll(2_000);
        _deposit(reg, W1, 100);
        assertEq(reg.weightAt(W1, 2_000), 100, "without arbClock the key is block.number");
        assertEq(reg.weightAt(W1, 1_999), 0);
        assertEq(uint256(reg.slotAt(W1, 2_000)), 1);
    }

    // ---- the dispute contract's side of the money path (this contract plays it) ----
    function seatMoney(bytes32, uint256, bool) external {}

    function statusOf(bytes32) external pure returns (uint8) {
        return 3; // ReceiptDispute's STATUS_INVALID, the only status a seat's bounty needs (RULES 446)
    }
}
