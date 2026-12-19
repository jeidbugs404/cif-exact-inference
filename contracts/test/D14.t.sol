// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {T3Fixture} from "./T3.t.sol";
import {TestToken} from "./Base.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";
import {InferenceHub} from "../src/InferenceHub.sol";

/// @notice v21 D14 (V20-O8 R3): assigned watchers. Every test asserts flows of money (each `claimable`, `bondOf`,
/// `reservedOf` and the dispute contract's balance after each step), not net results.
///
/// The fixture deploys a watcher registry, k seats of W each, δ = 2 blocks, 12 s blocks and a 300 s commitment window,
/// so T_c = settlement time + (2 + 256) * 12 + 300 = +3,396 s, inside the 2 h finality window and the 1 h challenge
/// minimum (the constructor refuses otherwise, BF3). The attester deposits L + k*W so a settlement can reserve both.
abstract contract D14Fixture is T3Fixture {
    uint32 internal constant DELTA = 2;
    uint64 internal constant BLOCK_SECONDS = 12;
    uint64 internal constant COMMIT_WINDOW = 300;
    uint256 internal constant BOUNTY = 500;
    uint256 internal constant WATCH_STAKE = 1_000;

    address[] internal pools; // four watchers, equal stake

    function _d14() internal pure override returns (bool) {
        return true;
    }

    function _k() internal view virtual returns (uint8);

    /// @dev W per seat; a fixture may override it (the v22 seat-pool tests use an odd W to leave a remainder).
    function _w() internal view virtual returns (uint256) {
        return BOUNTY;
    }

    function _watchParams() internal view override returns (ReceiptDispute.Watchers memory) {
        return ReceiptDispute.Watchers({
            registry: address(watchers),
            k: _k(),
            w: _w(),
            drawDelay: DELTA,
            blockSeconds: BLOCK_SECONDS,
            commitWindow: COMMIT_WINDOW
        });
    }

    function _afterSetUp() internal override {
        // the settlement now reserves L + k*W, so the fixture's attester deposits the extra seats' bounty
        token.mint(attester, uint256(_k()) * _w());
        vm.prank(attester);
        bond.deposit(uint256(_k()) * _w());
        delete pools;
        for (uint256 i; i < 4; ++i) {
            address w = address(uint160(0x1000 + i));
            pools.push(w);
            // the watcher's stake, plus tokens for the 2B a claim pulls (as the fixture's challenger has)
            token.mint(w, WATCH_STAKE + 100_000);
            vm.prank(w);
            token.approve(address(watchers), type(uint256).max);
            vm.prank(w);
            token.approve(address(t3), type(uint256).max);
            vm.prank(w);
            watchers.deposit(WATCH_STAKE);
        }
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------

    function _game() internal view returns (DisputeBisection) {
        return t3.game();
    }

    function _tc(Ctx memory c) internal view returns (uint64) {
        return watchers.commitDeadlineOf(c.id);
    }

    function _settleBlock(Ctx memory c) internal view returns (uint64) {
        return watchers.watchOf(c.id).settleBlock;
    }

    function _drawBlock(Ctx memory c) internal view returns (uint64) {
        return watchers.watchOf(c.id).drawBlock;
    }

    /// @dev Draw at the first legal block (drawBlock + 1) with block drawBlock's header; its prevRandao is the beacon.
    function _draw(Ctx memory c) internal {
        vm.roll(uint256(_drawBlock(c)) + 1);
        watchers.draw(c.id, _sealHeader(c, _mix(_drawBlock(c)), ""));
    }

    /// @dev The beacon chain's mix for block `n` in this fixture (any value the builder of block `n` does not choose).
    function _mix(uint256 n) internal pure returns (bytes32) {
        return keccak256(abi.encode("randao mix", n));
    }

    /// @dev Make `_header(drawBlock, mix, extra)` block drawBlock's header (its hash is `blockhash(drawBlock)`) and
    /// return it. Call after rolling past drawBlock.
    function _sealHeader(Ctx memory c, bytes32 mix, bytes memory extra) internal returns (bytes memory h) {
        h = _header(_drawBlock(c), mix, extra);
        vm.setBlockhash(_drawBlock(c), keccak256(h));
    }

    /// @dev An execution header for block `n` in the current field order (21 fields, Prague) whose `prevRandao` (field
    /// 13) is `mix`. `extra` is the builder's free field: two headers that differ only in it are two blocks the same
    /// builder could have built, with different hashes and the same mix.
    function _header(uint256 n, bytes32 mix, bytes memory extra) internal pure returns (bytes memory) {
        bytes memory a = bytes.concat(
            _rlpStr(abi.encodePacked(keccak256(abi.encode("parent", n)))),
            _rlpStr(abi.encodePacked(keccak256("ommers"))),
            _rlpStr(abi.encodePacked(address(0xC0FFEE))),
            _rlpStr(abi.encodePacked(keccak256("state"))),
            _rlpStr(abi.encodePacked(keccak256("transactions")))
        );
        bytes memory b = bytes.concat(
            _rlpStr(abi.encodePacked(keccak256("receipts"))),
            _rlpStr(new bytes(256)), // logs bloom: a long string
            _rlpUint(0), // difficulty: the empty string
            _rlpUint(n),
            _rlpUint(30_000_000)
        );
        bytes memory d = bytes.concat(
            _rlpUint(12_345_678), _rlpUint(1_700_000_000 + n * 12), _rlpStr(extra), _rlpStr(abi.encodePacked(mix))
        );
        bytes memory e = bytes.concat(
            _rlpStr(new bytes(8)), // nonce
            _rlpUint(7 gwei), // base fee
            _rlpStr(abi.encodePacked(keccak256("withdrawals"))),
            _rlpUint(0x20000), // blob gas used
            _rlpUint(0) // excess blob gas
        );
        bytes memory f =
            bytes.concat(_rlpStr(abi.encodePacked(keccak256("beacon root"))), _rlpStr(abi.encodePacked(keccak256("requests"))));
        return _rlpList(bytes.concat(a, b, d, e, f));
    }

    function _rlpStr(bytes memory s) internal pure returns (bytes memory) {
        if (s.length == 1 && uint8(s[0]) < 0x80) return s;
        if (s.length <= 55) return bytes.concat(bytes1(uint8(0x80 + s.length)), s);
        bytes memory l = _be(s.length);
        return bytes.concat(bytes1(uint8(0xb7 + l.length)), l, s);
    }

    function _rlpUint(uint256 v) internal pure returns (bytes memory) {
        return v == 0 ? bytes(hex"80") : _rlpStr(_be(v));
    }

    function _rlpList(bytes memory body) internal pure returns (bytes memory) {
        if (body.length <= 55) return bytes.concat(bytes1(uint8(0xc0 + body.length)), body);
        bytes memory l = _be(body.length);
        return bytes.concat(bytes1(uint8(0xf7 + l.length)), l, body);
    }

    /// @dev Minimal big-endian bytes of `v > 0`.
    function _be(uint256 v) internal pure returns (bytes memory out) {
        uint256 n;
        for (uint256 x = v; x != 0; x >>= 8) ++n;
        out = new bytes(n);
        for (uint256 i; i < n; ++i) out[n - 1 - i] = bytes1(uint8(v >> (8 * i)));
    }

    /// @dev The commitment preimage of R3 item 4, identical in the registry and in this test.
    function _commitment(address seat, bytes32 id, bytes32 root, bytes32 leaf, bytes32 salt)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(seat, id, root, leaf, salt));
    }

    /// @dev Seat `i` seals its checkpoint root (the game's own leaf at the beacon's index) before T_c.
    function _commitSeat(Ctx memory c, uint8 i, bytes32 root, Trace memory mine, bytes32 salt)
        internal
        returns (bytes32 leaf)
    {
        address seat = watchers.seatOf(c.id, i);
        (uint32 j,) = watchers.checkpointIndex(c.id, i);
        leaf = j == 0 ? bytes32(0) : _leaf(j, mine.st[j]);
        vm.prank(seat);
        watchers.commit(c.id, i, _commitment(seat, c.id, root, leaf, salt));
    }

    /// @dev What `who` is owed across both ledgers: receipt money in RD, bounty credits in WR. A seat's W and
    /// `closeWatch`'s pool share live in WR now, so every seat and attester assertion reads the sum.
    function _credit(address who) internal view returns (uint256) {
        return t3.claimable(who) + watchers.claimable(who);
    }

    /// @dev Open a claim as `whose` and play it to a decision for the honest truth, so it wins.
    function _winClaim(Ctx memory c, address whose, Trace memory mine, Trace memory receipt) internal returns (bytes32 id) {
        id = _open(whose, _opening(c, mine));
        _defend(id, receipt);
        _play(id, mine, receipt);
    }

    /// @dev The seat's reveal path for its committed leaf at index `j`.
    function _revealPath(Trace memory mine, uint32 j) internal pure returns (bytes32[] memory) {
        return mine.paths[j];
    }

    /// @dev The seat's reveal state at its checkpoint index `j`: the trace's state there, or empty when `steps = 1`.
    function _revealState(Trace memory mine, uint32 j) internal pure returns (bytes memory) {
        return j == 0 ? bytes("") : mine.st[j];
    }

    /// @dev Claim seat `i`'s bounty for claim `id` with its reveal at the seat's own checkpoint index.
    function _claimSeat(Ctx memory c, bytes32 id, uint8 i, bytes32 salt) internal {
        (uint32 j,) = watchers.checkpointIndex(c.id, i);
        watchers.claimSeat(id, salt, _revealState(c.truth, j), _revealPath(c.truth, j));
    }
}

contract D14Test is D14Fixture {
    function _k() internal pure override returns (uint8) {
        return 2;
    }

    // ---- item 2: the draw is fixed in time and on the settlement snapshot (F4) -------------------------------------

    function test_the_draw_window_and_its_one_shot() public {
        Ctx memory c = _settled(STEPS, 5);
        uint64 db = _drawBlock(c);
        assertEq(db, _settleBlock(c) + DELTA, "drawBlock = settleBlock + delta");
        assertEq(_tc(c), hub.requestOf(c.id).settledAt + (uint64(DELTA) + 256) * BLOCK_SECONDS + COMMIT_WINDOW, "T_c");
        vm.roll(db);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawTooEarly.selector, db));
        watchers.draw(c.id, "");
        vm.roll(db + 257);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.DrawExpired.selector, db + 256));
        watchers.draw(c.id, "");
        vm.roll(db + 1);
        bytes memory h = _sealHeader(c, _mix(db), "");
        watchers.draw(c.id, h);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.AlreadyDrawn.selector, c.id));
        watchers.draw(c.id, h);
        for (uint8 i; i < _k(); ++i) {
            assertTrue(watchers.seatOf(c.id, i) != address(0), "a stake exists, so every seat fills");
        }
    }

    function test_a_window_that_ends_at_t_c_is_refused() public {
        // T_c = settledAt + (δ + 256) * blockSeconds + C; a window ending there would leave no second to open a claim
        uint64 floor = (uint64(DELTA) + 256) * BLOCK_SECONDS + COMMIT_WINDOW;
        WatcherRegistry fresh = new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, 60);
        ReceiptDispute.Watchers memory wp = ReceiptDispute.Watchers({
            registry: address(fresh),
            k: 2,
            w: BOUNTY,
            drawDelay: DELTA,
            blockSeconds: BLOCK_SECONDS,
            commitWindow: COMMIT_WINDOW
        });
        ReceiptDispute.Economics memory e =
            ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes});
        InferenceHub h = _wiredHub();
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "horizon"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), floor, 100, 2000, 5000, e, wp, bytes32(0));
        h = _wiredHub();
        vm.recordLogs();
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), floor + 1, 100, 2000, 5000, e, wp, bytes32(0));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes memory terms = abi.encode(
            uint16(2000), address(fresh), uint8(2), BOUNTY, uint64(DELTA), floor - COMMIT_WINDOW, COMMIT_WINDOW
        );
        uint256 seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length == 0 || logs[i].topics[0] != ReceiptDispute.Terms.selector) continue;
            // the draw span plus C equals the refused floor: one second of opening phase is the least accepted
            assertEq(logs[i].data, terms, "the constructor publishes the terms it was given");
            ++seen;
        }
        assertEq(seen, 1, "one Terms event per deployment");
    }

    function test_stake_bonded_after_settle_block_has_no_weight() public {
        Ctx memory c = _settled(STEPS, 5);
        uint64 sb = _settleBlock(c);
        // the next block: a deposit in the settlement block itself counts (its beacon is still unknown then)
        vm.roll(uint256(sb) + 1);
        address whale = address(0x4444);
        token.mint(whale, 1_000_000);
        vm.prank(whale);
        token.approve(address(watchers), type(uint256).max);
        vm.prank(whale);
        watchers.deposit(1_000_000);
        assertEq(watchers.weightAt(whale, block.number), 1_000_000, "the whale has weight now");
        assertEq(watchers.weightAt(whale, sb), 0, "but none at the settlement block");
        _draw(c);
        for (uint8 i; i < _k(); ++i) {
            assertTrue(watchers.seatOf(c.id, i) != whale, "the whale held no seat stake at settlement");
            assertTrue(watchers.seatOf(c.id, i) != address(0));
        }
    }

    // ---- item 4: no claim opens before T_c, for every caller (CF2) -------------------------------------------------

    function test_a_challenge_before_t_c_reverts_for_every_caller() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        uint64 tc = _tc(c);
        vm.warp(tc - 1);
        address seat0 = watchers.seatOf(c.id, 0); // read before expectRevert, which applies to the next call
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.CommitPhase.selector, c.id, tc));
        vm.prank(seat0);
        t3.challenge(o);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.CommitPhase.selector, c.id, tc));
        vm.prank(stranger);
        t3.challenge(o);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.CommitPhase.selector, c.id, tc));
        vm.prank(requester);
        t3.challenge(o);
        vm.warp(tc);
        vm.prank(challenger);
        bytes32 id = t3.challenge(o);
        assertEq(t3.challengeOf(id).challenger, challenger, "at T_c the same opening is accepted");
    }

    // ---- item 5: the seat is paid on its own win, even after another claim made the receipt INVALID (MF1) ---------

    function test_a_late_seat_win_pays_W_on_top_of_2B_and_passes_the_balance_check() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        uint8 i = 0;
        address seat = watchers.seatOf(c.id, i);
        bytes32 salt = keccak256("seat salt");
        _commitSeat(c, i, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));

        // another claimant makes the receipt INVALID first (a liar's alias can do this in the T_c block, playing both
        // sides); the seat opens only afterwards, which R3 item 5 allows a drawn seat and nobody else
        bytes32 first = _winClaim(c, challenger, c.truth, c.receipt);
        uint256 heldBefore = token.balanceOf(address(t3));
        t3.settle(first);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID(), "the alias made it INVALID");
        assertEq(token.balanceOf(address(t3)), heldBefore + 5000, "the first win discharged L");
        assertEq(bond.reservedOf(attester), uint256(_k()) * BOUNTY, "only the seats remain reserved");
        assertEq(_credit(seat), 0, "the seat has not won yet");

        // the seat's own claim wins later and is paid W + 2B
        bytes32 mine = _winClaim(c, seat, c.truth, c.receipt);
        uint256 before = token.balanceOf(address(watchers));
        (uint32 j,) = watchers.checkpointIndex(c.id, i);
        t3.settle(mine);
        assertEq(_credit(seat), 2 * B, "settling the won claim pays the seat its bonds only");
        watchers.claimSeat(mine, salt, _revealState(c.truth, j), _revealPath(c.truth, j));
        assertEq(t3.challengeOf(mine).challenger, seat);
        assertEq(_credit(seat), BOUNTY + 2 * B, "the seat's withdraw pays W + 2B");
        assertEq(token.balanceOf(address(watchers)), before + BOUNTY, "the seat's W arrived (MF1)");
        assertEq(bond.bondOf(attester), STAKE + uint256(_k()) * BOUNTY - 5000 - BOUNTY, "bondOf fell by L + W");
        assertEq(bond.reservedOf(attester), (uint256(_k()) - 1) * BOUNTY, "reservedOf fell by W at once");
        assertTrue(watchers.paidOf(c.id, i), "once per seat");
        uint256 held = token.balanceOf(seat);
        vm.prank(seat);
        t3.withdraw();
        vm.prank(seat);
        watchers.withdrawCredit();
        assertEq(token.balanceOf(seat) - held, BOUNTY + 2 * B, "the seat's withdraw pays W + 2B");

        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 0, "closeWatch released the rest");
    }

    // ---- CF4: a win because the defense never answered pays W, like a step win ------------------------------------

    function test_a_timeout_win_pays_the_seat_W() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat = watchers.seatOf(c.id, 0);
        bytes32 salt = keccak256("timeout");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 id = _open(seat, _opening(c, c.truth));
        vm.warp(_game().deadlineOf(id) + 1); // nobody defends
        _game().forfeit(id);
        (,, uint8 cause) = _game().outcomeOf(id);
        assertEq(cause, _game().CAUSE_ANSWER_TIMEOUT());
        assertLt(block.timestamp, t3.tStarOf(c.id), "the forfeit lands before T*");
        t3.settle(id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
        _claimSeat(c, id, 0, salt);
        assertEq(_credit(seat), BOUNTY + 2 * B, "a timeout win pays W + 2B, like a step win");
        assertEq(bond.bondOf(attester), STAKE + uint256(_k()) * BOUNTY - 5000 - BOUNTY, "bondOf fell by L + W");
        assertEq(bond.reservedOf(attester), (uint256(_k()) - 1) * BOUNTY, "the other seat stays reserved");
    }

    function test_no_seat_claims_releases_every_reservation() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        vm.warp(_tc(c));
        bytes32 first = _winClaim(c, challenger, c.truth, c.receipt);
        t3.settle(first);
        uint256 bondAfter = bond.bondOf(attester);
        assertEq(bond.reservedOf(attester), uint256(_k()) * BOUNTY);
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(bond.bondOf(attester), bondAfter, "no seat's W was discharged");
        assertEq(bond.reservedOf(attester), 0, "all k reservations released");
        vm.prank(requester);
        t3.withdraw();
        assertEq(token.balanceOf(requester), CHARGE + INDEMNITY + RECOVERY, "the requester's C + I + R");
    }

    function test_one_of_two_seats_wins_and_one_stays_silent() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        bytes32 salt = keccak256("s0");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        address silent = watchers.seatOf(c.id, 1);
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, watchers.seatOf(c.id, 0), c.truth, c.receipt);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        t3.settle(id);
        watchers.claimSeat(id, salt, _revealState(c.truth, j), _revealPath(c.truth, j));
        assertEq(_credit(watchers.seatOf(c.id, 0)), BOUNTY + 2 * B);
        assertEq(_credit(silent), 0, "the silent seat gets nothing");
        assertEq(bond.bondOf(attester), STAKE + uint256(_k()) * BOUNTY - 5000 - BOUNTY, "bondOf fell by L + W");
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 0);
    }

    function test_two_of_two_seats_win() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        bytes32 s0 = keccak256("s0");
        bytes32 s1 = keccak256("s1");
        _commitSeat(c, 0, c.truth.root, c.truth, s0);
        _commitSeat(c, 1, c.truth.root, c.truth, s1);
        address seat0 = watchers.seatOf(c.id, 0);
        address seat1 = watchers.seatOf(c.id, 1);
        vm.warp(_tc(c));
        bytes32 id0 = _winClaim(c, seat0, c.truth, c.receipt);
        bytes32 id1 = _winClaim(c, seat1, c.truth, c.receipt);
        t3.settle(id0);
        t3.settle(id1);
        _claimSeat(c, id0, 0, s0);
        _claimSeat(c, id1, 1, s1);
        assertEq(_credit(seat0), BOUNTY + 2 * B);
        assertEq(_credit(seat1), BOUNTY + 2 * B);
        assertEq(bond.bondOf(attester), STAKE + uint256(_k()) * BOUNTY - 5000 - 2 * BOUNTY, "bondOf fell by L + 2W");
        assertEq(bond.reservedOf(attester), 0, "both seats discharged at once");
    }

    // ---- item 4: copying is not paid (F1, L1, CF2) -----------------------------------------------------------------

    function test_copying_is_not_paid() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat0 = watchers.seatOf(c.id, 0);
        address seat1 = watchers.seatOf(c.id, 1);
        // seat 0 commits a root it did not build, with a wrong leaf; seat 1 never commits
        vm.prank(seat0);
        watchers.commit(c.id, 0, _commitment(seat0, c.id, keccak256("a root nobody built"), keccak256("leaf"), "x"));
        vm.warp(_tc(c));
        // a commitment after T_c is refused, so seat 1 stays uncommitted whatever it tries
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.CommitClosed.selector, c.id, _tc(c)));
        vm.prank(seat1);
        watchers.commit(c.id, 1, _commitment(seat1, c.id, c.truth.root, bytes32(0), "y"));
        bytes32 id0 = _winClaim(c, seat0, c.truth, c.receipt);
        bytes32 id1 = _winClaim(c, seat1, c.truth, c.receipt);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        t3.settle(id0);
        t3.settle(id1);
        bytes32[] memory path = _revealPath(c.truth, j);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, id0));
        watchers.claimSeat(id0, "x", _revealState(c.truth, j), path);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, id1));
        watchers.claimSeat(id1, "y", bytes(""), path);
        assertEq(_credit(seat0), 2 * B, "a wrong leaf gets 2B and no W");
        assertEq(_credit(seat1), 2 * B, "no commitment gets 2B and no W");
        assertEq(bond.reservedOf(attester), uint256(_k()) * BOUNTY, "both reservations still live");
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 0, "and both released at closeWatch");
    }

    /// @notice Lead review 2026-11-11: the payout is a separate call, so a stranger who settles the seat's won claim
    /// first, or sends a reveal that does not open, cannot strand the seat's W; it is paid once, to the seat, before T*.
    function test_a_stranger_cannot_strand_the_seat_bounty() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat0 = watchers.seatOf(c.id, 0);
        bytes32 salt = keccak256("s0");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, seat0, c.truth, c.receipt);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        bytes32[] memory path = _revealPath(c.truth, j);
        bytes memory state = _revealState(c.truth, j);
        vm.prank(stranger);
        t3.settle(id);
        assertEq(_credit(seat0), 2 * B, "the stranger's settle pays the seat its bonds");
        assertEq(bond.reservedOf(attester), uint256(_k()) * BOUNTY, "and leaves both seats reserved");

        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, id));
        vm.prank(stranger);
        watchers.claimSeat(id, keccak256("a wrong salt"), state, path);
        assertFalse(watchers.paidOf(c.id, 0), "a reveal that does not open changes nothing");

        uint256 before = token.balanceOf(address(watchers));
        vm.prank(stranger);
        watchers.claimSeat(id, salt, state, path);
        assertEq(_credit(seat0), 2 * B + BOUNTY, "W is credited to the seat, not the caller");
        assertEq(_credit(stranger), 0);
        assertEq(token.balanceOf(address(watchers)), before + BOUNTY, "W arrived in full (MF1)");
        assertEq(bond.reservedOf(attester), BOUNTY, "seat 0's reservation discharged");

        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatAlreadyPaid.selector, c.id, uint8(0)));
        watchers.claimSeat(id, salt, state, path);
    }

    /// @notice R3 item 5: an INVALID receipt takes no new claim, except from a drawn seat, so a liar that makes the
    /// receipt INVALID first through an alias cannot shut the seats out of their bounty.
    function test_only_a_seat_opens_on_an_invalid_receipt() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        vm.warp(_tc(c));
        t3.settle(_winClaim(c, challenger, c.truth, c.receipt));
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotChallengeable.selector, c.id));
        vm.prank(stranger);
        t3.challenge(o);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotChallengeable.selector, c.id));
        vm.prank(requester);
        t3.challenge(o);
        address seat = watchers.seatOf(c.id, 1);
        bytes32 id = _open(seat, o);
        assertEq(t3.challengeOf(id).challenger, seat, "a drawn seat still opens");
    }

    /// @notice No W moves at or after T*, before or after `closeWatch` (MF2), and a claim the receipt won pays no W.
    function test_no_seat_bounty_at_t_star_or_for_a_lost_claim() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat0 = watchers.seatOf(c.id, 0);
        bytes32 salt = keccak256("s0");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, seat0, c.truth, c.receipt);
        t3.settle(id);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        bytes32[] memory path = _revealPath(c.truth, j);
        bytes memory state = _revealState(c.truth, j);
        vm.warp(t3.tStarOf(c.id));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, id));
        watchers.claimSeat(id, salt, state, path);
        watchers.closeWatch(c.id);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, id));
        watchers.claimSeat(id, salt, state, path);
        assertEq(_credit(seat0), 2 * B, "the seat keeps its bonds only");
        assertEq(bond.reservedOf(attester), 0, "closeWatch released both seats");
    }

    // ---- item 6: closeWatch and a late settle never collide (MF2) -------------------------------------------------

    function test_close_watch_then_a_late_settle_does_not_revert() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        bytes32 salt = keccak256("late");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        address seat = watchers.seatOf(c.id, 0);
        bytes32 id = _open(seat, _opening(c, c.truth));
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 5000, "closeWatch released the seats; L waits for the receipt's end");
        _game().forfeit(id);
        uint256 before = token.balanceOf(address(watchers));
        t3.settle(id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE(), "a late settle ends a LIVE receipt as INDETERMINATE");
        assertEq(_credit(seat), 2 * B, "the seat gets its own bonds only");
        assertEq(token.balanceOf(address(watchers)), before, "no W was discharged");
        assertEq(bond.reservedOf(attester), 0, "wid_i stays released");
    }

    function test_close_first_then_a_late_settle_does_not_revert() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        _commitSeat(c, 0, c.truth.root, c.truth, keccak256("late2"));
        vm.warp(_tc(c));
        address seat = watchers.seatOf(c.id, 0);
        bytes32 id = _open(seat, _opening(c, c.truth));
        vm.warp(t3.tStarOf(c.id));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE());
        assertEq(bond.reservedOf(attester), uint256(_k()) * BOUNTY, "close released L; the seats wait for closeWatch");
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 0, "closeWatch released every seat");
        _game().forfeit(id);
        t3.settle(id);
        assertEq(_credit(seat), 2 * B);
        assertEq(bond.reservedOf(attester), 0);
    }

    // ---- item 6: INDETERMINATE releases every seat's reservation ---------------------------------------------------

    function test_indeterminate_releases_every_seat_reservation() public {
        Ctx memory c = _settled(STEPS, 0); // honest receipt
        _draw(c);
        Trace memory lie = _trace(_corrupt(c.truth.st, 5));
        vm.warp(_tc(c));
        bytes32 id = _open(challenger, _opening(c, lie));
        _defend(id, c.receipt);
        while (_game().claimOf(id).hi != _game().claimOf(id).lo + 1) {
            uint32 mid = _game().midOf(id);
            vm.prank(stranger);
            t3.revealDefender(id, _at(c.receipt, mid));
            vm.prank(stranger);
            t3.revealChallenger(id, _at(lie, mid));
        }
        vm.warp(_game().deadlineOf(id) + 1);
        _game().forfeit(id); // a converged game nobody decided: no winner, unsafe
        uint256 kept = bond.bondOf(attester);
        vm.warp(t3.tStarOf(c.id));
        t3.close(c.id);
        assertEq(t3.statusOf(c.id), t3.STATUS_INDETERMINATE());
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 0, "all k reservations released");
        assertEq(bond.bondOf(attester), kept, "INDETERMINATE moves no stake");
    }

    // ---- item 3: a settlement needs the seats' free stake ----------------------------------------------------------

    function test_an_underfunded_settlement_reverts() public {
        _settled(STEPS, 0); // reserves L + k*W, the attester's whole bond
        assertEq(bond.reservedOf(attester), STAKE + uint256(_k()) * BOUNTY);
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = c.truth;
        _commit(c, c.receipt.st[STEPS]);
        vm.expectRevert(); // no free stake for L, let alone k*W
        _settleT3(c);
    }

    // ---- gaps the lead's mutation plan found (01:35Z): locks, seat-only commits, the last draw block, closeWatch's
    // ---- time, root reuse (CF1) and the constructor's watch parameters --------------------------------------------

    function test_a_drawn_watcher_is_locked_until_t_star() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat = watchers.seatOf(c.id, 0);
        uint64 tStar = t3.tStarOf(c.id);
        assertEq(watchers.lockedUntil(seat), tStar, "the draw locks the seat to T*");
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.Locked.selector, tStar));
        vm.prank(seat);
        watchers.requestUnbond(WATCH_STAKE);
        vm.warp(tStar);
        vm.prank(seat);
        watchers.requestUnbond(WATCH_STAKE);
        assertEq(watchers.weightOf(seat), 0, "asking out drops the weight at once");
        vm.warp(uint256(tStar) + 7 days);
        uint256 held = token.balanceOf(seat);
        vm.prank(seat);
        watchers.withdraw();
        assertEq(token.balanceOf(seat) - held, WATCH_STAKE, "the stake comes back after T* and the cooldown");
    }

    function test_cancelling_an_unbond_restores_the_weight() public {
        address w = pools[0];
        vm.prank(w);
        watchers.requestUnbond(WATCH_STAKE);
        assertEq(watchers.weightAt(w, block.number), 0, "asking out drops the tree's weight at once");
        vm.prank(w);
        watchers.cancelUnbond();
        assertEq(watchers.weightAt(w, block.number), WATCH_STAKE, "cancelling restores it");
        assertEq(watchers.totalWeightAt(block.number), 4 * WATCH_STAKE);
    }

    function test_only_the_seat_commits_for_its_seat() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address other = watchers.seatOf(c.id, 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotSeat.selector, c.id, uint8(0)));
        vm.prank(other);
        watchers.commit(c.id, 0, keccak256("not my seat"));
    }

    function test_the_last_draw_block_is_legal() public {
        Ctx memory c = _settled(STEPS, 5);
        vm.roll(uint256(_drawBlock(c)) + 256);
        watchers.draw(c.id, _sealHeader(c, _mix(_drawBlock(c)), ""));
        assertTrue(watchers.watchOf(c.id).drawn, "drawBlock + 256 still reads the beacon");
    }

    // ---- the beacon: block drawBlock's prevRandao, proved by its header ---------------------------------------------

    function test_the_beacon_is_the_headers_prev_randao_not_its_hash() public {
        Ctx memory c = _settled(STEPS, 5);
        vm.roll(uint256(_drawBlock(c)) + 1);
        bytes memory h = _sealHeader(c, _mix(_drawBlock(c)), "");
        watchers.draw(c.id, h);
        assertEq(watchers.watchOf(c.id).beacon, _mix(_drawBlock(c)), "the beacon is field 13");
        assertTrue(watchers.watchOf(c.id).beacon != keccak256(h), "not the block's hash");
    }

    function test_the_blocks_builder_cannot_move_the_seats() public {
        // two blocks the builder of drawBlock could have built: different extra data (one long enough for RLP's long
        // string form), so different hashes, and the same prevRandao, which the beacon chain fixed. Same seats.
        Ctx memory c = _settled(STEPS, 5);
        vm.roll(uint256(_drawBlock(c)) + 1);
        uint256 snap = vm.snapshotState();
        bytes memory h1 = _sealHeader(c, _mix(_drawBlock(c)), "builder A");
        watchers.draw(c.id, h1);
        address[2] memory first = [watchers.seatOf(c.id, 0), watchers.seatOf(c.id, 1)];
        vm.revertToState(snap);
        bytes memory h2 = _sealHeader(c, _mix(_drawBlock(c)), bytes(string.concat("builder B", new string(60))));
        assertTrue(keccak256(h1) != keccak256(h2), "two different blocks");
        watchers.draw(c.id, h2);
        assertEq(watchers.seatOf(c.id, 0), first[0], "seat 0 did not move");
        assertEq(watchers.seatOf(c.id, 1), first[1], "seat 1 did not move");
        assertEq(watchers.watchOf(c.id).beacon, _mix(_drawBlock(c)), "the long extra field is skipped correctly");
    }

    function test_a_header_that_is_not_the_blocks_is_refused() public {
        Ctx memory c = _settled(STEPS, 5);
        uint64 db = _drawBlock(c);
        vm.roll(uint256(db) + 1);
        _sealHeader(c, _mix(db), "the real block");
        bytes memory forged = _header(db, keccak256("a mix that seats me"), "the real block");
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadHeader.selector, db));
        watchers.draw(c.id, forged);
        assertFalse(watchers.watchOf(c.id).drawn, "nothing is fixed");
    }

    function test_a_malformed_header_is_refused_even_when_it_hashes_right() public {
        Ctx memory c = _settled(STEPS, 5);
        uint64 db = _drawBlock(c);
        vm.roll(uint256(db) + 1);
        bytes32 mix = _mix(db);
        bytes memory body13 = bytes.concat(_rlpUint(1), _rlpUint(2), _rlpUint(3), _rlpUint(4), _rlpUint(5), _rlpUint(6));
        body13 = bytes.concat(body13, _rlpUint(7), _rlpUint(8), _rlpUint(9), _rlpUint(10), _rlpUint(11), _rlpUint(12));
        body13 = bytes.concat(body13, _rlpUint(13));
        bytes[] memory bad = new bytes[](13);
        bad[0] = "";
        bad[1] = _rlpStr(abi.encodePacked(mix)); // a string, not a list
        bad[2] = _rlpList(body13); // 13 fields, no prevRandao
        bad[3] = _rlpList(bytes.concat(body13, _rlpStr(abi.encodePacked(bytes31(mix))))); // field 13 is 31 bytes
        bad[4] = _rlpList(bytes.concat(hex"c0", body13, _rlpStr(abi.encodePacked(mix)))); // a list among the fields
        bytes memory good = _header(db, mix, "");
        bad[5] = bytes.concat(good, hex"00"); // the list's length is not the input's
        bad[6] = _rlpList(bytes.concat(hex"b9ffff", body13, _rlpStr(abi.encodePacked(mix)))); // a string past the end
        bad[7] = _rlpList(bytes.concat(hex"bc01020304", body13, _rlpStr(abi.encodePacked(mix)))); // a 4-byte length
        bad[8] = hex"f9"; // a long-list prefix with no length bytes
        bad[9] = _rlpList(hex"b9"); // a long-string prefix with no length bytes
        bad[10] = _rlpList(_rlpUint(1)); // one field, then the input ends
        bad[11] = bytes.concat(_rlpList(bytes.concat(body13, _rlpStr(abi.encodePacked(mix)))), hex"00"); // short list + 1
        bad[12] = _rlpList(bytes.concat(body13, _rlpStr(abi.encodePacked(mix, bytes1(0x01))))); // field 13 is 33 bytes
        for (uint256 i; i < bad.length; ++i) {
            vm.setBlockhash(db, keccak256(bad[i]));
            vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadHeader.selector, db));
            watchers.draw(c.id, bad[i]);
        }
        // a zero prevRandao (a chain whose headers carry no beacon) is refused, not drawn from
        bytes memory zero = _header(db, bytes32(0), "");
        vm.setBlockhash(db, keccak256(zero));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NoBeacon.selector, db));
        watchers.draw(c.id, zero);
        // the short list form (a list under 56 bytes) is read the same way
        bytes memory tiny = _rlpList(bytes.concat(body13, _rlpStr(abi.encodePacked(mix))));
        assertLt(tiny.length, 57, "short list form");
        vm.setBlockhash(db, keccak256(tiny));
        watchers.draw(c.id, tiny);
        assertEq(watchers.watchOf(c.id).beacon, mix, "field 13 of the short form");
    }

    function test_close_watch_waits_for_t_star_and_is_idempotent() public {
        Ctx memory c = _settled(STEPS, 5);
        uint64 tStar = t3.tStarOf(c.id);
        vm.warp(uint256(tStar) - 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.TooEarly.selector, tStar));
        watchers.closeWatch(c.id);
        vm.warp(tStar);
        watchers.closeWatch(c.id);
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 5000, "only L is left reserved");
        t3.close(c.id);
        assertEq(bond.reservedOf(attester), 0, "close released L");
    }

    function test_a_reused_true_root_with_a_wrong_leaf_is_not_paid() public {
        // CF1: a seat that commits the true root without the tree (leaked off chain, say) cannot prove its index's leaf.
        // It seals the leaf of a guessed state at its own index: the reveal opens the commitment, and only the
        // membership check stands between it and W.
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat = watchers.seatOf(c.id, 0);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        bytes memory guess = bytes("a guessed state");
        vm.prank(seat);
        watchers.commit(c.id, 0, _commitment(seat, c.id, c.truth.root, _leaf(j, guess), "z"));
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, seat, c.truth, c.receipt);
        t3.settle(id);
        bytes32[] memory path = _revealPath(c.truth, j);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, id));
        watchers.claimSeat(id, "z", guess, path);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, id));
        watchers.claimSeat(id, "z", c.truth.st[j], path);
        assertEq(_credit(seat), 2 * B, "the commitment opens, but its leaf is not in the root");
    }

    /// @notice Review D14-WR-F2 (2026-11-11): the leaf is recomputed from the seat's own index, so a seat that sealed
    /// a root leaked off chain with the one leaf anyone can compute before T_c (state 0's, whose path any claim reveals
    /// at opening) is not paid. Before the fix `paySeat` took the leaf as given and checked only its membership.
    function test_a_leaked_root_sealed_with_the_public_state_0_leaf_is_not_paid() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat = watchers.seatOf(c.id, 0);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        assertGt(j, 0, "a hidden index is never state 0");
        bytes32 leaf0 = _leaf(0, c.truth.st[0]);
        vm.prank(seat);
        watchers.commit(c.id, 0, _commitment(seat, c.id, c.truth.root, leaf0, "leak"));
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, seat, c.truth, c.receipt);
        t3.settle(id);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, id));
        watchers.claimSeat(id, "leak", c.truth.st[0], _revealPath(c.truth, 0));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.SeatNotPayable.selector, id));
        watchers.claimSeat(id, "leak", c.truth.st[j], _revealPath(c.truth, j));
        assertEq(_credit(seat), 2 * B, "state 0's leaf opens nothing at the seat's index");
        assertFalse(watchers.paidOf(c.id, 0));
    }

    function test_the_constructor_refuses_bad_watch_parameters() public {
        WatcherRegistry fresh = new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, 60);
        _refuses(_wp(address(fresh), 0, BOUNTY), "watch seats");
        _refuses(_wp(address(fresh), 4, BOUNTY), "watch seats");
        _refuses(_wp(address(fresh), 2, 0), "watch bounty");
        _refuses(_wp(address(fresh), 3, CifTypes.MAX_AMOUNT), "watch capacity");
        ReceiptDispute.Watchers memory wp = _wp(address(fresh), 2, BOUNTY);
        wp.drawDelay = 0;
        _refuses(wp, "draw delay");
        wp.drawDelay = 1; // δ = 1: the settlement block's proposer would know the beacon when it fixes the snapshot
        _refuses(wp, "draw delay");
        wp = _wp(address(fresh), 2, BOUNTY);
        wp.blockSeconds = 0;
        _refuses(wp, "block time");
        wp = _wp(address(fresh), 2, BOUNTY);
        wp.commitWindow = 0;
        _refuses(wp, "commitment window");
        WatcherRegistry otherToken = new WatcherRegistry(IDisputeToken(address(new TestToken())), 7 days, 1, 60);
        _refuses(_wp(address(otherToken), 2, BOUNTY), "watch token");
        _refuses(_wp(address(watchers), 2, BOUNTY), "watchers"); // already wired to the fixture's dispute contract
    }

    function _wp(address r, uint8 k, uint256 w) internal pure returns (ReceiptDispute.Watchers memory) {
        return ReceiptDispute.Watchers({
            registry: r,
            k: k,
            w: w,
            drawDelay: DELTA,
            blockSeconds: BLOCK_SECONDS,
            commitWindow: COMMIT_WINDOW
        });
    }

    function _refuses(ReceiptDispute.Watchers memory wp, string memory why) internal {
        InferenceHub h = _wiredHub();
        ReceiptDispute.Economics memory e =
            ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes});
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, why));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, e, wp, bytes32(0));
    }

    // ---- v22 split: RD's seatMoney is the registry's alone, and the two ledgers never mix -------------------------

    function test_seatMoney_is_only_the_registrys() public {
        Ctx memory c = _settled(STEPS, 5);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.SeatNotPayable.selector, c.id));
        t3.seatMoney(c.id, 0, true);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.SeatNotPayable.selector, c.id));
        vm.prank(stranger);
        t3.seatMoney(c.id, 0, false);
    }

    function test_seatMoney_refuses_a_seat_past_k() public {
        Ctx memory c = _settled(STEPS, 5);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.SeatNotPayable.selector, c.id));
        vm.prank(address(watchers));
        t3.seatMoney(c.id, _k(), true);
    }

    function test_bond_and_bounty_ledgers_do_not_mix() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat = watchers.seatOf(c.id, 0);
        bytes32 salt = keccak256("ledgers");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, seat, c.truth, c.receipt);
        t3.settle(id);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        watchers.claimSeat(id, salt, _revealState(c.truth, j), _revealPath(c.truth, j));
        assertEq(watchers.claimable(seat), BOUNTY, "the bounty credit");
        assertEq(watchers.bondOf(seat), WATCH_STAKE, "the stake bond");

        // the credit pays out first; the bond is untouched and no credit remains
        uint256 held = token.balanceOf(seat);
        vm.prank(seat);
        watchers.withdrawCredit();
        assertEq(token.balanceOf(seat) - held, BOUNTY, "withdrawCredit pays only the credit");
        assertEq(watchers.bondOf(seat), WATCH_STAKE, "the bond is untouched");
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NothingToWithdraw.selector, seat));
        vm.prank(seat);
        watchers.withdrawCredit();

        // then the bond pays out after the lock and cooldown; the credit ledger stays empty
        vm.warp(t3.tStarOf(c.id));
        vm.prank(seat);
        watchers.requestUnbond(WATCH_STAKE);
        vm.warp(block.timestamp + 7 days);
        held = token.balanceOf(seat);
        vm.prank(seat);
        watchers.withdraw();
        assertEq(token.balanceOf(seat) - held, WATCH_STAKE, "withdraw pays only the bond");
        assertEq(watchers.claimable(seat), 0, "the credit ledger stays empty");
        assertEq(watchers.bondOf(seat), 0, "the bond is spent, not the credit");
    }
}

/// @notice The `k = 1` fixture: alias splitting cannot raise the single seat's odds (R3's draw property).
contract D14K1Test is D14Fixture {
    function _k() internal pure override returns (uint8) {
        return 1;
    }

    function test_alias_splitting_does_not_raise_seat_odds_at_k_1() public {
        // the pool: three liar aliases with 4,000 in total, then one honest watcher with 4,000. The fixture's four
        // watchers ask out first, so they carry no weight at settlement and the layout matches the control's.
        for (uint256 i; i < pools.length; ++i) {
            vm.prank(pools[i]);
            watchers.requestUnbond(WATCH_STAKE);
        }
        address liarA = address(0xA11A);
        address liarB = address(0xA11B);
        address liarC = address(0xA11C);
        address honest = address(0x4040);
        for (uint256 i; i < 3; ++i) {
            address w = i == 0 ? liarA : (i == 1 ? liarB : liarC);
            token.mint(w, 1_333);
            vm.prank(w);
            token.approve(address(watchers), type(uint256).max);
            vm.prank(w);
            watchers.deposit(1_333);
        }
        token.mint(honest, 4_000);
        vm.prank(honest);
        token.approve(address(watchers), type(uint256).max);
        vm.prank(honest);
        watchers.deposit(4_000);

        Ctx memory c = _settled(STEPS, 5);

        // the control registry: the same stake held by one liar account, deposited at settlement's block
        WatcherRegistry control = new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, 60);
        control.setDisputes(address(this));
        address liarSingle = address(0x5111);
        token.mint(liarSingle, 3_999);
        vm.prank(liarSingle);
        token.approve(address(control), type(uint256).max);
        vm.prank(liarSingle);
        control.deposit(3_999);
        token.mint(honest, 4_000);
        vm.prank(honest);
        token.approve(address(control), type(uint256).max);
        vm.prank(honest);
        control.deposit(4_000);
        // the control's watch mirrors the real one, at the same blocks, so both draws share the same beacon and point
        control.open(
            c.id,
            _settleBlock(c),
            _drawBlock(c),
            t3.tStarOf(c.id),
            _tc(c),
            BOUNTY,
            STEPS,
            1,
            attester
        );

        _draw(c);
        control.draw(c.id, _header(_drawBlock(c), _mix(_drawBlock(c)), ""));

        uint256 total = watchers.totalWeightAt(_settleBlock(c));
        assertEq(total, 3 * 1_333 + 4_000, "alias weights sum to the single account's stake (one token unit less)");
        uint256 point = uint256(keccak256(abi.encode(watchers.watchOf(c.id).beacon, c.id, uint256(0), uint256(0)))) % total;
        address seat = watchers.seatOf(c.id, 0);
        bool aliasSeatIsLiar = seat == liarA || seat == liarB || seat == liarC;
        assertEq(aliasSeatIsLiar, point < 3_999, "the liar holds the seat exactly when the point is in its total interval");
        assertEq(control.seatOf(c.id, 0) == liarSingle, aliasSeatIsLiar, "splitting the same stake changes no outcome");
    }

    function test_a_one_step_receipt_needs_no_checkpoint_but_a_commitment() public {
        Ctx memory c = _settled(1, 1); // steps = 1, the receipt's final state is corrupt
        _draw(c);
        (uint32 j, bool required) = watchers.checkpointIndex(c.id, 0);
        assertEq(j, 0);
        assertFalse(required, "no index is hidden at steps = 1");
        address seat = watchers.seatOf(c.id, 0);
        bytes32 salt = keccak256("one step");
        vm.prank(seat);
        watchers.commit(c.id, 0, _commitment(seat, c.id, c.truth.root, bytes32(0), salt));
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, seat, c.truth, c.receipt);
        t3.settle(id);
        watchers.claimSeat(id, salt, bytes(""), new bytes32[](0));
        assertEq(_credit(seat), BOUNTY + 2 * B, "a committed root still gates W at steps = 1");
    }

    function test_a_non_seat_claimant_wins_and_gets_only_its_2B() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, challenger, c.truth, c.receipt);
        t3.settle(id);
        assertEq(_credit(challenger), 2 * B, "a non-seat claimant gets only its 2B");
        assertEq(bond.reservedOf(attester), uint256(_k()) * BOUNTY, "the seat's W is untouched");
    }

    /// @dev The all-roles coalition: the attester is the only watcher, holds the seat, reports itself. It gets its own
    /// W and both bonds back and still loses K (D2 unchanged); every step of the loss is asserted as a flow.
    function test_an_all_roles_coalition_still_loses_K() public {
        // the attester joins the registry and is the only staked watcher, so the one seat must be its own
        token.mint(attester, WATCH_STAKE + 100_000);
        vm.prank(attester);
        token.approve(address(watchers), type(uint256).max);
        vm.prank(attester);
        token.approve(address(t3), type(uint256).max);
        vm.prank(attester);
        watchers.deposit(WATCH_STAKE);
        // drop the fixture's four watchers from the pool so only the attester has weight
        for (uint256 i; i < pools.length; ++i) {
            vm.prank(pools[i]);
            watchers.requestUnbond(WATCH_STAKE);
        }
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat = watchers.seatOf(c.id, 0);
        assertEq(seat, attester, "the coalition holds every seat");
        bytes32 salt = keccak256("coalition");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, attester, c.truth, c.receipt);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        uint256 bondBefore = bond.bondOf(attester);
        t3.settle(id);
        watchers.claimSeat(id, salt, _revealState(c.truth, j), _revealPath(c.truth, j));
        assertEq(_credit(attester), BOUNTY + 2 * B, "its own seat's W and both bonds come back");
        assertEq(_credit(CifTypes.BURN_ADDRESS), PENALTY, "K is burned");
        assertEq(_credit(requester), CHARGE + INDEMNITY + RECOVERY, "I + R and the charge go to the requester");
        assertEq(bond.bondOf(attester), bondBefore - 5000 - BOUNTY, "bondOf fell by L + W; its own W nets to zero");
        vm.warp(t3.tStarOf(c.id));
        watchers.closeWatch(c.id);
        assertEq(bond.reservedOf(attester), 0, "nothing stays reserved on the bond");
        assertEq(watchers.bondOf(attester), WATCH_STAKE, "its watcher stake is untouched");
    }
}

/// @dev A token whose `transfer` delivers one unit less when it pays `skimTo` (the WR), so a discharge arrives short.
contract SkimToken is TestToken {
    address public skimTo;
    uint256 public skim;

    function setSkim(address to, uint256 a) external {
        skimTo = to;
        skim = a;
    }

    function transfer(address to, uint256 a) external override returns (bool) {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += to == skimTo ? a - skim : a;
        return true;
    }
}

/// @notice v22 split MF1: a discharge that arrives short must revert the credit that it was to back.
contract D14SkimTest is D14Fixture {
    function _k() internal pure override returns (uint8) {
        return 2;
    }

    function _newToken() internal override returns (TestToken) {
        return new SkimToken();
    }

    function _skim() internal view returns (SkimToken) {
        return SkimToken(address(token));
    }

    function test_claimSeat_refuses_a_short_discharge() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat = watchers.seatOf(c.id, 0);
        bytes32 salt = keccak256("skim claim");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, seat, c.truth, c.receipt);
        t3.settle(id);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        _skim().setSkim(address(watchers), 1);
        vm.expectRevert(WatcherRegistry.TokenMisbehaved.selector);
        watchers.claimSeat(id, salt, _revealState(c.truth, j), _revealPath(c.truth, j));
        assertEq(watchers.claimable(seat), 0, "the credit is undone with the short discharge");
        assertFalse(watchers.paidOf(c.id, 0), "the seat is not marked paid");
    }

    function test_closeWatch_refuses_a_short_pool_discharge() public {
        Ctx memory c = _settled(STEPS, 5);
        _draw(c);
        address seat = watchers.seatOf(c.id, 0);
        bytes32 salt = keccak256("skim close");
        _commitSeat(c, 0, c.truth.root, c.truth, salt);
        vm.warp(_tc(c));
        bytes32 id = _winClaim(c, seat, c.truth, c.receipt);
        t3.settle(id);
        (uint32 j,) = watchers.checkpointIndex(c.id, 0);
        watchers.claimSeat(id, salt, _revealState(c.truth, j), _revealPath(c.truth, j));
        vm.warp(t3.tStarOf(c.id));
        _skim().setSkim(address(watchers), 1);
        vm.expectRevert(WatcherRegistry.TokenMisbehaved.selector);
        watchers.closeWatch(c.id);
        assertFalse(watchers.watchOf(c.id).closed, "the close is undone with the short discharge");
        assertEq(watchers.claimable(seat), BOUNTY, "the seat's own W stays credited");
    }
}
