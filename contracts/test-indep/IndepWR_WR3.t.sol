// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {WatcherRegistry, IReceiptDisputeView} from "../src/WatcherRegistry.sol";
import {IDisputeToken} from "../src/DisputeBisection.sol";
import {VRFV2PlusClient} from "../src/vrf/VRFV2PlusClient.sol";
import {IVRFCoordinatorV2PlusLite} from "../src/vrf/IVRFCoordinatorV2PlusLite.sol";
import {TraceKit} from "../test/TraceKit.sol";

/// @dev A plain ERC-20: `deposit` pulls with `transferFrom`, `seatMoney` pays with `transfer`.
contract TestToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 a) external { balanceOf[to] += a; }

    function approve(address s, uint256 a) external returns (bool) { allowance[msg.sender][s] = a; return true; }

    function transfer(address to, uint256 a) external returns (bool) {
        balanceOf[msg.sender] -= a; balanceOf[to] += a; return true;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        allowance[f][msg.sender] -= a; balanceOf[f] -= a; balanceOf[to] += a; return true;
    }
}

/// @dev The coordinator `setBeacon` wires (T3-25): one subscription, one consumer, one request id per request.
contract StubCoordinator is IVRFCoordinatorV2PlusLite {
    uint256 public lastRequestId;

    function createSubscription() external override returns (uint256) { return 1; }

    function addConsumer(uint256, address) external override {}

    function requestRandomWords(VRFV2PlusClient.RandomWordsRequest calldata) external override returns (uint256) {
        return ++lastRequestId;
    }
}

/// WR-3: T3-18 (commitment phase, `claimSeat`) and T3-19 (reservations, `closeWatch`'s pool), SP-1 to SP-6.
/// Every expectation is taken from RULES-WR.txt; no implementation body was read. The test contract plays the
/// dispute contract: `setDisputes` wires it, and it answers `challengeOf`, `statusOf` and `seatMoney` (T3-18).
contract IndepWR_WR3 is Test, TraceKit {
    TestToken tok;
    StubCoordinator coord;
    WatcherRegistry reg;
    Trace trace; // steps = 2, so the checkpoint index is 1 for every beacon (see _commitment)

    uint64 constant CMIN = 60;
    uint64 constant UNBOND = 7 days;
    uint256 constant MIN_BOND = 1_000;
    uint256 constant W = 10; // the per-seat bounty most tests use
    uint32 constant CALLBACK_GAS = 100_000;
    uint32 constant REQUEST_GAS = 200_000;
    uint64 constant VRF_LEAD = 120;
    uint64 constant T0 = 1_700_000_000;
    uint64 constant TC = T0 + 3 days; // T_c
    uint64 constant TSTAR = T0 + 7 days; // T*
    uint64 constant SETTLE = 999;
    uint64 constant DRAW_BLOCK = 1_001;
    uint32 constant STEPS = 2;
    uint8 constant INVALID = 3; // T3-18 "the book is INVALID" (T3-7); API-WR: RD_STATUS_INVALID = 3
    bytes32 constant RID = keccak256("wr3/receipt");
    bytes32 constant RID2 = keccak256("wr3/receipt-2");
    bytes32 constant NORID = keccak256("wr3/no-such-watch");
    address constant ATTESTER = address(0xA77E57);
    address constant A = address(0xA11CE);
    address constant B = address(0xB0B);
    address constant C = address(0xCA401);
    address constant OUTSIDER = address(0xBAD);

    mapping(bytes32 => IReceiptDisputeView.Challenge) private _claims;
    mapping(bytes32 => bool) private _invalidBook;
    mapping(bytes32 => uint256) private _seatW; // the `w` the dispute contract reserved per seat
    bool private _underpay; // the stub discharges one unit short (T3-18's MF1 check)

    function challengeOf(bytes32 claimId) external view returns (IReceiptDisputeView.Challenge memory) {
        return _claims[claimId];
    }

    function statusOf(bytes32 requestId) external view returns (uint8) {
        return _invalidBook[requestId] ? INVALID : 0;
    }

    /// @dev Plays `ReceiptDispute.seatMoney`: discharges exactly `w` to the registry.
    function seatMoney(bytes32 requestId, uint256, bool take) external {
        if (!take) return;
        uint256 w = _seatW[requestId] - (_underpay ? 1 : 0);
        require(tok.transfer(msg.sender, w), "stub transfer");
    }

    /// @dev Bonds `amount` for `who` (T3-16: approve first, `deposit` pulls).
    function _bond(address who, uint256 amount) internal {
        tok.mint(who, amount);
        vm.prank(who);
        tok.approve(address(reg), amount);
        vm.prank(who);
        reg.deposit(amount);
    }

    /// @dev Opens and draws watch `rid` (T3-25: one VRF request, the stored word) and funds the dispute contract with
    /// the `k * w` T3-19 says settlement reserved ("one reservation of `w` per seat").
    function _openDrawn(bytes32 rid, uint8 k, uint256 w) internal {
        _seatW[rid] = w;
        tok.mint(address(this), uint256(k) * w);
        vm.roll(DRAW_BLOCK + 1);
        reg.open(rid, SETTLE, DRAW_BLOCK, TSTAR, TC, w, STEPS, k, ATTESTER);
        uint256[] memory words = new uint256[](1);
        words[0] = 424_242;
        uint256 rq_ = coord.lastRequestId(); // IS10 fix (lead) F3-59 (kind 1): read before the prank, which the getter
        vm.prank(address(coord)); // call took in IS9 (NotCoordinator(the test contract))
        reg.rawFulfillRandomWords(rq_, words);
        reg.draw(rid, "");
    }

    /// @dev T3-18: `c = keccak256(abi.encode(seat, requestId, rootChallenger, leaf, salt))`, `leaf` the game's leaf at
    /// the seat's checkpoint index. With steps = 2 that index is `1 + h % (steps - 1)` = 1 for every beacon, so the
    /// test does not depend on how the beacon or the "checkpoint" literal is encoded.
    // AMBIGUOUS: "seat" in the preimage is read as the seat index `i` (the rule calls the seat "seat `i`" and the
    // index "the seat's checkpoint index"), not as the watcher's address.
    function _commitment(uint8 i, bytes32 rid, bytes32 salt) internal view returns (bytes32) {
        bytes memory st = trace.st[1];
        return keccak256(abi.encode(i, rid, trace.root, _leaf(1, st), salt));
    }

    /// @dev Commits seat `i` of `rid` and returns the watcher that holds it (T3-17: the draw fixed the seats).
    function _commitSeat(bytes32 rid, uint8 i, bytes32 salt) internal returns (address who) {
        who = reg.seatOf(rid, i);
        vm.prank(who);
        reg.commit(rid, i, _commitment(i, rid, salt));
    }

    /// @dev The dispute contract's book: the claim, and the receipt's INVALID status.
    function _book(bytes32 claimId, bytes32 rid, address challenger, bool won) internal {
        _invalidBook[rid] = true;
        _claims[claimId] = IReceiptDisputeView.Challenge(rid, bytes32(0), bytes32(0), challenger, ATTESTER, 2, trace.root, 1, won);
    }

    function _claimSeat(bytes32 claimId, bytes32 salt) internal {
        bytes memory st = trace.st[1];
        bytes32[] memory path = trace.paths[1];
        reg.claimSeat(claimId, salt, st, path);
    }

    function setUp() public {
        vm.warp(T0);
        tok = new TestToken();
        coord = new StubCoordinator();
        reg = new WatcherRegistry(IDisputeToken(address(tok)), UNBOND, MIN_BOND, CMIN);
        // T3-25: setBeacon is the deployer's, once, and before setDisputes.
        reg.setBeacon(address(coord), keccak256("wr3/key"), 1, CALLBACK_GAS, REQUEST_GAS, VRF_LEAD, false);
        reg.setDisputes(address(this));
        trace = _trace(_states(7, STEPS));
    }

    // RULES 441-442: "`commit(requestId, i, c)` is seat `i`'s alone (`NotSeat`, `EmptySeat`), after the draw
    // (`NotDrawn`)". `NotDrawn` is unreachable: a watch not yet drawn has every seat zero, so `EmptySeat` answers.
    // AMBIGUOUS: the rules list `NotSeat` and `EmptySeat` with no order; an empty seat is read as `EmptySeat` (else it
    // could never fire) and a seat another watcher holds as `NotSeat`.
    function test_T3_18_commit_refuses_off_seat() public {
        _bond(A, MIN_BOND);
        _openDrawn(RID, 3, W); // one watcher, three seats: seat 0 is A, seats 1 and 2 stay empty
        vm.prank(OUTSIDER);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotSeat.selector, RID, uint8(0)));
        reg.commit(RID, 0, bytes32(uint256(1)));
        vm.prank(A);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.EmptySeat.selector, RID, uint8(1)));
        reg.commit(RID, 1, bytes32(uint256(1)));
    }

    /// RULES 442-443: commit is "once (`AlreadyCommitted`) and nonzero (`ZeroCommitment`)". A stored commitment is
    /// readable. IS8 fix (lead): no rule names the event `Committed` (API-WR declares it), so the expectEmit below
    /// tests the reference deployment, not conformance (RULES preamble (v22), events).
    function test_T3_18_commit_zero_then_stores_then_refuses_second() public {
        _bond(A, MIN_BOND);
        _openDrawn(RID, 1, W);
        address who = reg.seatOf(RID, 0);
        assertEq(who, A);
        vm.prank(who);
        vm.expectRevert(WatcherRegistry.ZeroCommitment.selector);
        reg.commit(RID, 0, bytes32(0));
        bytes32 c = _commitment(0, RID, keccak256("salt"));
        vm.prank(who);
        vm.expectEmit(true, true, true, true);
        emit WatcherRegistry.Committed(RID, 0, c);
        reg.commit(RID, 0, c);
        assertEq(reg.commitmentOf(RID, 0), c);
        vm.prank(who);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.AlreadyCommitted.selector, RID, uint8(0)));
        reg.commit(RID, 0, keccak256("other"));
    }

    /// RULES 442: commit is "before `T_c` (`CommitClosed`)": `T_c - 1` still opens, `T_c` itself is closed.
    function test_T3_18_commit_refuses_at_commit_deadline() public {
        _bond(A, MIN_BOND);
        _openDrawn(RID, 1, W);
        _openDrawn(RID2, 1, W);
        vm.warp(TC - 1);
        _commitSeat(RID, 0, keccak256("s"));
        assertTrue(reg.commitmentOf(RID, 0) != bytes32(0));
        vm.warp(TC);
        vm.prank(A);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.CommitClosed.selector, RID2, TC));
        reg.commit(RID2, 0, _commitment(0, RID2, keccak256("s")));
    }

    // IS10 fix (lead) F3-60: test_T3_18_claimSeat_pays_seat_then_refuses_paid removed (kind 3, gap G7): it pays a seat through claimSeat, which needs the commitment
    // c = keccak256(abi.encode(seat, ...)) to open, and the rules do not say whether `seat` is the index or the watcher's
    // address (RULES 443; API-WR 66). The author took the index (AMBIGUOUS at _commitment); the reference the address.

    /// RULES 446-447: `claimSeat` "refuses `SeatNotPayable(claimId)` unless the claim is `won` (T3-7), the book is
    /// INVALID". The same seat, committed and opened, pays in neither case.
    function test_T3_18_claimSeat_refuses_not_won_or_not_invalid() public {
        _bond(A, MIN_BOND);
        _openDrawn(RID, 1, W);
        bytes32 salt = keccak256("salt");
        _commitSeat(RID, 0, salt);
        bytes32 lost = keccak256("lost");
        _book(lost, RID, A, false);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, lost));
        _claimSeat(lost, salt);
        bytes32 notBook = keccak256("not-invalid");
        _book(notBook, RID, A, true);
        _invalidBook[RID] = false; // the claim is won, but the receipt is not INVALID
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, notBook));
        _claimSeat(notBook, salt);
        assertEq(reg.claimable(A), 0);
        assertFalse(reg.paidOf(RID, 0));
    }

    /// RULES 447: `claimSeat` refuses `SeatNotPayable` unless "block.timestamp < tStar"; RULES 474: "No seat is paid
    /// by `claimSeat` at or after `T*`". `T*` itself is the boundary.
    function test_T3_18_claimSeat_refuses_at_tStar() public {
        _bond(A, MIN_BOND);
        _openDrawn(RID, 1, W);
        bytes32 salt = keccak256("salt");
        _commitSeat(RID, 0, salt);
        bytes32 claimId = keccak256("claim");
        _book(claimId, RID, A, true);
        vm.warp(TSTAR);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, claimId));
        _claimSeat(claimId, salt);
        assertEq(reg.claimable(A), 0);
        assertFalse(reg.paidOf(RID, 0));
    }

    // RULES 454-456: `_paySeat` "returns 0 when ... the commitment does not open to the seat, the request, the claim's
    // challenging root, that `leaf` and `salt`"; RULES 458-459: `claimSeat` "refuses `TokenMisbehaved` unless the
    // registry's balance rose by exactly `w` (the call reverts whole)".
    function test_T3_18_claimSeat_refuses_unopened_and_misbehaved() public {
        _bond(A, MIN_BOND);
        _openDrawn(RID, 1, W);
        bytes32 salt = keccak256("salt");
        _commitSeat(RID, 0, salt);
        bytes32 c1 = keccak256("claim-1");
        _book(c1, RID, A, true);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, c1));
        _claimSeat(c1, keccak256("revealed")); // the seat committed one salt, the claim reveals another
        // IS10 fix (lead) F3-66: the TokenMisbehaved half is removed (kind 3, gap G7): it needs the committed seat to open,
        // which depends on the unstated `seat` encoding in the commitment (RULES 443).
        assertFalse(reg.paidOf(RID, 0)); // neither call paid the seat
        assertEq(reg.claimable(A), 0);
    }

    /// RULES 451-452: "an unknown watch fails `claimSeat`'s own guard first, as `SeatNotPayable`": the claim's
    /// challenger holds no seat of a receipt the registry has no watch for.
    function test_T3_18_claimSeat_refuses_unknown_watch() public {
        _bond(A, MIN_BOND);
        bytes32 claimId = keccak256("claim");
        _book(claimId, NORID, A, true);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, claimId));
        _claimSeat(claimId, keccak256("salt"));
    }

    /// RULES 464-467: `closeWatch` "is open to anyone at or after `T*` (`TooEarly(tStar)`; an unknown watch is
    /// `UnknownWatch` ...), is idempotent, closes the registry's watch ... It emits `WatchClosed`". `T*` closes it.
    // RULES preamble (v22): a named error's arguments mean what the declaration names them (`TooEarly(tStar)`).
    function test_T3_19_closeWatch_boundary_and_unknown_watch() public {
        _bond(A, MIN_BOND);
        _openDrawn(RID, 1, W);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.UnknownWatch.selector, NORID));
        reg.closeWatch(NORID); // open to anyone: the caller is not a watcher
        vm.warp(TSTAR - 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.TooEarly.selector, TSTAR));
        reg.closeWatch(RID);
        vm.warp(TSTAR);
        vm.expectEmit(true, true, true, true);
        emit WatcherRegistry.WatchClosed(RID);
        reg.closeWatch(RID);
        assertTrue(reg.watchOf(RID).closed);
        assertEq(reg.claimable(A), 0); // n = 0: the reservation is released, nothing is credited
        assertEq(reg.claimable(ATTESTER), 0);
    }

    // IS10 fix (lead) F3-61: test_SP1_lone_winner_ends_with_k_times_w removed (kind 3, gap G7): it pays a seat through claimSeat, which needs the commitment
    // c = keccak256(abi.encode(seat, ...)) to open, and the rules do not say whether `seat` is the index or the watcher's
    // address (RULES 443; API-WR 66). The author took the index (AMBIGUOUS at _commitment); the reference the address.

    // IS10 fix (lead) F3-62: test_SP2_all_seats_win_moves_nothing removed (kind 3, gap G7): it pays a seat through claimSeat, which needs the commitment
    // c = keccak256(abi.encode(seat, ...)) to open, and the rules do not say whether `seat` is the index or the watcher's
    // address (RULES 443; API-WR 66). The author took the index (AMBIGUOUS at _commitment); the reference the address.

    // IS10 fix (lead) F3-63: test_SP3_two_winners_of_three removed (kind 3, gap G7): it pays a seat through claimSeat, which needs the commitment
    // c = keccak256(abi.encode(seat, ...)) to open, and the rules do not say whether `seat` is the index or the watcher's
    // address (RULES 443; API-WR 66). The author took the index (AMBIGUOUS at _commitment); the reference the address.

    // IS10 fix (lead) F3-64: test_SP4_unopened_commitment_shares_nothing removed (kind 3, gap G7): it pays a seat through claimSeat, which needs the commitment
    // c = keccak256(abi.encode(seat, ...)) to open, and the rules do not say whether `seat` is the index or the watcher's
    // address (RULES 443; API-WR 66). The author took the index (AMBIGUOUS at _commitment); the reference the address.

    /// SP-5 (RULES 574): "With no paid seat, every reservation is released, as in v21; a non-seat claimant gets only its `2B`."
    /// RULES 467-468: "with `n = 0` it releases each unpaid seat's reservation". AMBIGUOUS: the rule names no call for that release, so only credits and balances are asserted.
    function test_SP5_no_paid_seat_releases_all() public {
        _bond(A, MIN_BOND);
        _bond(B, MIN_BOND);
        _openDrawn(RID, 3, W);
        bytes32 claimId = keccak256("outsider");
        _book(claimId, RID, OUTSIDER, true); // a claimant holding no seat of this receipt
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, claimId));
        _claimSeat(claimId, keccak256("salt"));
        vm.warp(TSTAR);
        reg.closeWatch(RID); // n = 0
        assertEq(reg.claimable(OUTSIDER), 0);
        assertEq(reg.claimable(ATTESTER), 0);
        assertEq(reg.claimable(reg.seatOf(RID, 0)), 0);
        assertEq(tok.balanceOf(address(reg)), 2 * MIN_BOND); // only the bonds: every reservation was released
        assertEq(tok.balanceOf(address(this)), 3 * W); // released, not discharged
    }

    // IS10 fix (lead) F3-65: test_SP6_second_closeWatch_pays_nothing removed (kind 3, gap G7): it pays a seat through claimSeat, which needs the commitment
    // c = keccak256(abi.encode(seat, ...)) to open, and the rules do not say whether `seat` is the index or the watcher's
    // address (RULES 443; API-WR 66). The author took the index (AMBIGUOUS at _commitment); the reference the address.
}
