// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {D14Fixture} from "./D14.t.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {IDisputeToken} from "../src/DisputeBisection.sol";
import {VRFV2PlusClient} from "../src/vrf/VRFV2PlusClient.sol";
import {ReportLib} from "../src/ReportLib.sol";

/// @dev The VRF coordinator the tests use: records the request's exact fields and can be told to revert. Its
/// `requestRandomWords` has the pinned selector 0x9b1c385e, so `msg.sig` checks the selector the registry sent.
contract MockCoordinator {
    uint256 public constant SUB_ID = 77;

    uint256 public requests;
    uint256 public nextId = 1;
    uint256 public lastRequestId;
    bool public revertRequest;
    bytes4 public lastSelector;
    bytes32 public lastKeyHash;
    uint256 public lastSubId;
    uint16 public lastConfirmations;
    uint32 public lastCallbackGas;
    uint32 public lastNumWords;
    bytes public lastExtraArgs;
    address public lastSender;
    address public consumer;
    uint256 public consumerSubId;

    function setRevert(bool v) external {
        revertRequest = v;
    }

    function createSubscription() external pure returns (uint256) {
        return SUB_ID;
    }

    function addConsumer(uint256 subId, address who) external {
        consumerSubId = subId;
        consumer = who;
    }

    function requestRandomWords(VRFV2PlusClient.RandomWordsRequest calldata req) external returns (uint256) {
        if (revertRequest) revert("mock: request reverted");
        requests += 1;
        lastRequestId = nextId++;
        lastSelector = msg.sig;
        lastKeyHash = req.keyHash;
        lastSubId = req.subId;
        lastConfirmations = req.requestConfirmations;
        lastCallbackGas = req.callbackGasLimit;
        lastNumWords = req.numWords;
        lastExtraArgs = req.extraArgs;
        lastSender = msg.sender;
        return lastRequestId;
    }
}

/// @dev Arbitrum's ArbSys(100), etched by the arbClock fixture: `arbBlockNumber` is a settable storage word.
contract MockArbSys {
    uint256 public number;

    function setNumber(uint256 n) external {
        number = n;
    }

    function arbBlockNumber() external view returns (uint256) {
        return number;
    }
}

/// @dev The VRF-mode fixture: the registry is wired with `setBeacon` in the only window before `setDisputes`.
abstract contract S4VrfFixture is D14Fixture {
    address internal constant ARBSYS = address(100);
    uint256 internal constant ARB_START = 1000;
    bytes32 internal constant KEY_HASH = keccak256("the vrf proving key");
    uint16 internal constant CONFIRMATIONS = 3;
    uint32 internal constant CALLBACK_GAS = 100_000;
    /// @dev The mock records ten fields, about ten cold SSTOREs (~220k gas), so 100k would starve it into the catch path.
    uint32 internal constant REQUEST_GAS = 400_000;
    uint64 internal constant VRF_LEAD = 600;
    uint256 internal constant SUB_ID = 77;

    MockCoordinator internal coordinator;
    MockArbSys internal arbImpl;

    function _k() internal pure override returns (uint8) {
        return 1;
    }

    /// @dev The fixture hook Base calls between the registry's deployment and `setDisputes`.
    function _preWireWatchers() internal virtual override {
        if (_arbClock()) {
            vm.etch(ARBSYS, address(arbImpl).code);
            MockArbSys(ARBSYS).setNumber(ARB_START);
        }
        watchers.setBeacon(address(coordinator), KEY_HASH, CONFIRMATIONS, CALLBACK_GAS, REQUEST_GAS, VRF_LEAD, _arbClock());
    }

    function _arbClock() internal view virtual returns (bool) {
        return false;
    }

    function _rid(Ctx memory c) internal view returns (uint256) {
        return watchers.watchOf(c.id).requestId;
    }

    function _words(uint256 word) internal pure returns (uint256[] memory w) {
        w = new uint256[](1);
        w[0] = word;
    }

    /// @dev The fixture's attester can back one receipt (its settlement reserves L + k*W); a test that settles a second
    /// receipt deposits that much again first.
    function _bondOneMore() internal {
        uint256 amount = STAKE + uint256(_k()) * _w();
        token.mint(attester, amount);
        vm.prank(attester);
        bond.deposit(amount);
    }

    /// @dev The beacon the registry must store for `word`: `keccak256(abi.encode(words[0]))`.
    function _beaconOf(uint256 word) internal pure returns (bytes32) {
        return keccak256(abi.encode(word));
    }

    /// @dev `_pick`'s leaf order is the deposit order: the pools took slots 1..4 in `_afterSetUp`.
    function _localPick(uint256 point, uint256 at) internal view returns (address) {
        uint256 acc;
        for (uint256 j; j < pools.length; ++j) {
            uint256 w = watchers.weightAt(pools[j], at);
            if (point < acc + w) return pools[j];
            acc += w;
        }
        return address(0);
    }

    /// @dev The registry's draw, recomputed locally from the stored word and the same point rule.
    function _localSeats(bytes32 beacon, bytes32 id, uint8 k, uint256 at) internal view returns (address[] memory out) {
        out = new address[](k);
        uint256 total = watchers.totalWeightAt(at);
        for (uint256 i; i < k; ++i) {
            for (uint8 a; a < 16; ++a) {
                uint256 point = uint256(keccak256(abi.encode(beacon, id, i, uint256(a)))) % total;
                address who = _localPick(point, at);
                bool dup;
                for (uint256 j; j < i; ++j) {
                    if (out[j] == who) dup = true;
                }
                if (dup) continue;
                out[i] = who;
                break;
            }
        }
    }
}

/// @dev The concrete fixtures' shared constructor: the mocks must exist before `_deployAll` (a CREATE inside the wiring
/// hook would shift the predicted dispute-contract address).
abstract contract S4VrfHarness is S4VrfFixture {
    constructor() {
        coordinator = new MockCoordinator();
        arbImpl = new MockArbSys();
    }
}

contract S4VrfTest is S4VrfHarness {
    /// @dev Test 1 and the deadline rows: a word at `drawDeadline` counts (`>` vs `>=`), a later word stores nothing
    /// (the removed check), and the draw then reverts `NoBeacon`.
    function test_a_late_fulfilment_stores_nothing_and_a_word_at_the_deadline_counts() public {
        Ctx memory c1 = _settled(STEPS, 0);
        uint256 rid1 = _rid(c1);
        uint64 dl1 = watchers.watchOf(c1.id).drawDeadline;
        assertEq(dl1, uint64(watchers.commitDeadlineOf(c1.id)) - VRF_LEAD, "drawDeadline = T_c - vrfLead");
        vm.warp(dl1);
        vm.prank(address(coordinator));
        watchers.rawFulfillRandomWords(rid1, _words(0xAA));
        assertEq(watchers.watchOf(c1.id).beacon, _beaconOf(0xAA), "a word at the deadline counts");

        _bondOneMore();
        Ctx memory c2 = _settled(STEPS, 0);
        uint256 rid2 = _rid(c2);
        uint64 dl2 = watchers.watchOf(c2.id).drawDeadline;
        vm.warp(dl2 + 1);
        vm.prank(address(coordinator));
        watchers.rawFulfillRandomWords(rid2, _words(0xBB));
        assertEq(watchers.watchOf(c2.id).beacon, bytes32(0), "a late word stores nothing");
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NoBeacon.selector, watchers.watchOf(c2.id).drawBlock));
        watchers.draw(c2.id, "");
    }

    /// @dev Test 2: only the fixed coordinator may fulfil.
    function test_only_the_coordinator_may_fulfil() public {
        Ctx memory c = _settled(STEPS, 0);
        uint256 rid = _rid(c);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotCoordinator.selector, stranger));
        watchers.rawFulfillRandomWords(rid, _words(7));
        assertEq(watchers.watchOf(c.id).beacon, bytes32(0), "nothing stored");
    }

    /// @dev Test 3: the seats are the stored word's, matching a local recomputation from `keccak256(abi.encode(word))`.
    function test_the_seats_match_a_local_recomputation_from_the_stored_word() public {
        Ctx memory c = _settled(STEPS, 0);
        uint256 rid = _rid(c);
        vm.prank(address(coordinator));
        watchers.rawFulfillRandomWords(rid, _words(0xC0FFEE));
        bytes32 beacon = _beaconOf(0xC0FFEE);
        assertEq(watchers.watchOf(c.id).beacon, beacon, "the stored word");
        vm.roll(uint256(watchers.watchOf(c.id).drawBlock) + 1);
        uint256 g = gasleft();
        watchers.draw(c.id, "");
        emit log_named_uint("vrf draw gas", g - gasleft());
        address[] memory want = _localSeats(beacon, c.id, 1, watchers.watchOf(c.id).settleBlock);
        assertEq(watchers.seatOf(c.id, 0), want[0], "the recomputed seat");
        assertEq(watchers.watchOf(c.id).filled, 1, "one seat filled");
        assertEq(watchers.watchOf(c.id).beacon, beacon, "the beacon is the word, not the header");
    }

    /// @dev Test 4: with no fulfilment, a permissionless challenge after T_c still works over the full dispute path.
    function test_without_a_word_a_permissionless_challenge_after_tc_still_works() public {
        Ctx memory c = _settled(STEPS, 5); // a lying receipt, so the challenge has a different output
        assertEq(watchers.watchOf(c.id).beacon, bytes32(0), "no word");
        vm.warp(watchers.commitDeadlineOf(c.id));
        bytes32 claimId = _challenge(c, c.truth);
        assertEq(t3.liveChallenges(c.id), 1, "the claim opens at T_c");
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertTrue(hub.requestOf(c.id).tainted, "the receipt falls");
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
    }

    /// @dev Test 5: a second fulfilment is ignored, and exactly one request exists per receipt (a second `open` reverts).
    function test_a_second_fulfilment_is_ignored_and_one_request_is_made() public {
        Ctx memory c = _settled(STEPS, 0);
        uint256 rid = _rid(c);
        assertEq(coordinator.requests(), 1, "one request");
        vm.prank(address(coordinator));
        watchers.rawFulfillRandomWords(rid, _words(1));
        bytes32 first = watchers.watchOf(c.id).beacon;
        vm.prank(address(coordinator));
        watchers.rawFulfillRandomWords(rid, _words(2));
        assertEq(watchers.watchOf(c.id).beacon, first, "the second word is ignored");

        WatcherRegistry.Watch memory w = watchers.watchOf(c.id);
        vm.prank(address(t3));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.WatchExists.selector, c.id));
        watchers.open(c.id, w.settleBlock, w.drawBlock, w.tStar, w.commitDeadline, w.bounty, w.steps, w.k, w.attester);
        assertEq(coordinator.requests(), 1, "still one request");
    }

    /// @dev Test 6: a reverted request leaves settlement successful and the watch terminal with no seats; the
    /// permissionless fallback still works.
    function test_a_reverted_request_leaves_a_terminal_watch_and_the_fallback_works() public {
        coordinator.setRevert(true);
        Ctx memory c = _settled(STEPS, 5); // a lying receipt, so the fallback challenge has a different output
        WatcherRegistry.Watch memory w = watchers.watchOf(c.id);
        assertEq(w.tStar != 0 ? 1 : 0, 1, "settled");
        assertTrue(w.drawn, "terminal");
        assertEq(w.filled, 0, "no seats");
        assertEq(w.seats[0], address(0), "no seat");
        assertEq(w.requestId, 0, "no request id");
        assertEq(coordinator.requests(), 0, "the coordinator reverted");

        vm.warp(watchers.commitDeadlineOf(c.id));
        bytes32 claimId = _challenge(c, c.truth);
        assertEq(t3.liveChallenges(c.id), 1, "the fallback opens");
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
    }

    /// @dev Test 7 (and the gas-floor row): a settlement with too little gas reverts as a whole, leaving no watch and
    /// no settled receipt without a request; the same call with enough gas then makes exactly one request.
    function test_a_starved_settlement_reverts_whole_and_leaves_no_watch() public {
        Ctx memory c = _settled(STEPS, 0); // a normal settlement, so `c`'s terms exist
        uint256 g0 = watchers.VRF_GAS_MARGIN() + REQUEST_GAS;
        WatcherRegistry.Watch memory w = watchers.watchOf(c.id);
        bytes32 id2 = keccak256("a starved watch");
        vm.prank(address(t3));
        vm.expectRevert(WatcherRegistry.InsufficientRequestGas.selector);
        watchers.open{gas: g0}(id2, w.settleBlock, w.drawBlock, w.tStar, w.commitDeadline, w.bounty, w.steps, w.k, w.attester);
        assertEq(watchers.watchOf(id2).tStar, 0, "no watch after the revert");
        assertEq(coordinator.requests(), 1, "no request from the starved call");

        _bondOneMore();
        Ctx memory c3;
        c3.p = _t3Params();
        c3.id = _ask(requester, c3.p);
        c3.truth = _trace(_states(_initial(c3), STEPS));
        c3.receipt = c3.truth;
        _commit(c3, c3.receipt.st[STEPS]);
        ReportLib.Bundle memory raw = _signedWf(_t3Report(c3), _firstF1());
        vm.expectRevert();
        hub.settle{gas: g0}(raw);
        assertEq(watchers.watchOf(c3.id).tStar, 0, "the settlement reverted whole");
        assertEq(t3.statusOf(c3.id), t3.STATUS_NONE(), "nothing was booked");
        uint256 before = coordinator.requests();
        hub.settle(raw);
        assertEq(coordinator.requests(), before + 1, "one request with enough gas");
        assertTrue(watchers.watchOf(c3.id).requestId != 0, "the request id is stored");
    }

    /// @dev Test 8 (inclusion half): with `arbClock` false a deposit in the settlement's own block counts.
    function test_without_arbclock_a_same_block_deposit_is_included() public {
        Ctx memory c = _settled(STEPS, 0);
        uint256 settle = watchers.watchOf(c.id).settleBlock;
        address late = address(0x1A7E);
        token.mint(late, WATCH_STAKE);
        vm.prank(late);
        token.approve(address(watchers), type(uint256).max);
        vm.prank(late);
        watchers.deposit(WATCH_STAKE);
        assertEq(watchers.weightAt(late, settle), WATCH_STAKE, "the same block's deposit has weight at settleBlock");
        assertEq(watchers.totalWeightAt(settle), 5 * WATCH_STAKE, "five equal stakes");
    }

    /// @dev Test 9: `setBeacon` after `setDisputes`, from a non-deployer, or twice, each reverts.
    function test_set_beacon_is_once_before_disputes_and_by_the_deployer() public {
        // a registry wired to its dispute contract without a beacon: the AlreadyWired guard itself (the fixture's own
        // registry is already in VRF mode, so it would stop at AlreadyBeacon first)
        WatcherRegistry w1 = new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, 60);
        w1.setDisputes(address(t3));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.AlreadyWired.selector, address(t3)));
        w1.setBeacon(address(coordinator), KEY_HASH, CONFIRMATIONS, CALLBACK_GAS, REQUEST_GAS, VRF_LEAD, false);

        WatcherRegistry w2 = new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, 60);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotDeployer.selector, stranger));
        w2.setBeacon(address(coordinator), KEY_HASH, CONFIRMATIONS, CALLBACK_GAS, REQUEST_GAS, VRF_LEAD, false);

        WatcherRegistry w3 = new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, 60);
        w3.setBeacon(address(coordinator), KEY_HASH, CONFIRMATIONS, CALLBACK_GAS, REQUEST_GAS, VRF_LEAD, false);
        vm.expectRevert(WatcherRegistry.AlreadyBeacon.selector);
        w3.setBeacon(address(coordinator), KEY_HASH, CONFIRMATIONS, CALLBACK_GAS, REQUEST_GAS, VRF_LEAD, false);
    }

    /// @dev Test 10: the request carries the pinned selector and extraArgs, one word, and the registry's own subId.
    function test_the_request_binds_the_pinned_layout_and_its_own_subscription() public {
        _settled(STEPS, 0);
        assertEq(coordinator.lastSelector(), bytes4(0x9b1c385e), "requestRandomWords selector");
        assertEq(coordinator.lastNumWords(), 1, "one word");
        assertEq(coordinator.lastKeyHash(), KEY_HASH, "keyHash");
        assertEq(coordinator.lastConfirmations(), CONFIRMATIONS, "confirmations");
        assertEq(coordinator.lastCallbackGas(), CALLBACK_GAS, "callback gas");
        assertEq(coordinator.lastSubId(), SUB_ID, "the registry's subscription");
        assertEq(watchers.subId(), SUB_ID, "stored subId");
        assertEq(coordinator.lastSender(), address(watchers), "the registry is the consumer");
        assertEq(coordinator.consumer(), address(watchers), "addConsumer(address(this))");
        assertEq(coordinator.consumerSubId(), SUB_ID, "addConsumer subId");
        assertEq(
            coordinator.lastExtraArgs(),
            abi.encodePacked(bytes4(0x92fd1338), abi.encode(false)),
            "EXTRA_ARGS_V1_TAG + abi.encode(false) (LINK payment)"
        );
    }
}

/// @dev Test 8 (exclusion half): with `arbClock` true, a deposit in the same L2 block but a later ArbSys height has no
/// weight at `settleBlock`, so it cannot be drawn; the same deposit does count at its own later height.
contract S4VrfArbTest is S4VrfHarness {
    function _arbClock() internal pure override returns (bool) {
        return true;
    }

    function test_with_arbclock_a_later_l2_block_deposit_is_excluded_from_the_draw() public {
        Ctx memory c = _settled(STEPS, 0);
        uint256 settle = watchers.watchOf(c.id).settleBlock;
        assertEq(settle, ARB_START, "the checkpoint key is ArbSys's height");
        MockArbSys(ARBSYS).setNumber(ARB_START + 10);
        address late = address(0x1A7E);
        token.mint(late, WATCH_STAKE);
        vm.prank(late);
        token.approve(address(watchers), type(uint256).max);
        vm.prank(late);
        watchers.deposit(WATCH_STAKE); // same block.number, later arbBlockNumber

        assertEq(watchers.weightAt(late, settle), 0, "no weight at settleBlock");
        assertEq(watchers.totalWeightAt(settle), 4 * WATCH_STAKE, "the four earlier stakes only");
        assertEq(watchers.weightAt(late, ARB_START + 10), WATCH_STAKE, "weight at its own height");

        uint256 rid = _rid(c);
        vm.prank(address(coordinator));
        watchers.rawFulfillRandomWords(rid, _words(9));
        vm.roll(uint256(watchers.watchOf(c.id).drawBlock) + 1);
        watchers.draw(c.id, "");
        assertEq(watchers.watchOf(c.id).filled, 1, "a seat");
        assertTrue(watchers.seatOf(c.id, 0) != late, "the late deposit is not drawn");
        assertTrue(watchers.seatOf(c.id, 0) != address(0), "the seat is one of the four");
    }
}
