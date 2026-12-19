// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Test.sol";
import {D14Fixture} from "../test/D14.t.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";

/// @notice The watcher money path in whole transactions: a fresh watcher's first `deposit` (the join), its top-up, the
/// tier-3 `request` whose settlement opens a watch, that `settle` (the one call that reaches the registry on the receipt
/// path: it reserves W per seat and opens the watch), `draw`, each seat's `commit`, `closeWatch` with every seat paid, a
/// full exit (`requestUnbond`, `withdraw`) and the next fresh address's first `deposit` into the slot the exit freed.
/// Not part of the test suite or the mutation probe: run with
/// `FOUNDRY_TEST=bench forge test --offline --isolate -vv --match-contract JoinGasBench`.
///
/// `--isolate` runs every call from the test as its own transaction, so `vm.lastCallGas().gasTotalUsed` is a whole
/// transaction's gas: the 21,000 base, calldata, cold account and storage access, and execution (a probe showed an empty
/// call at 21,183). The bench refuses to report without it. Calldata cost is shown per line too (4 gas per zero byte, 16
/// per non-zero byte), because it is the only part of a seat's `commit` that differs between seats: the execution is one
/// code path over a distinct cold slot per seat. Local EVM, shanghai rules; no access lists; no L2 data fee.
///
/// The fixture is `D14Fixture` (test/D14.t.sol), which is `T3Fixture` with v21 assigned watchers on: the real token,
/// `WatcherRegistry` (delta 2, 12 s blocks, 300 s commitment window, W = 500, cMin 60 s, 7-day unbonding, minFirstBond 1),
/// `AttesterBond`, `InferenceHub` and `ReceiptDispute`, plus four staked watcher pools of 1,000 each. k = 3 seats, the
/// registry's maximum (`MAX_K = 3`, src/WatcherRegistry.sol:119; `open` refuses more with `BadK`, line 480), so there is
/// no seat 3 to measure. The receipt lies at step 5 (`_corrupt`), so every seat's own claim over the honest trace wins
/// and is paid before `closeWatch`.
contract JoinGasBench is D14Fixture {
    address internal joiner = address(0x1015); // fresh watcher: joins, tops up, later exits
    address internal newcomer = address(0x2A17); // takes the slot the exit frees
    uint256 internal constant JOIN = 1_000; // the stake the fixture's four pools hold
    uint256 internal constant TOPUP = 500; // one seat's bounty W

    struct Tx {
        uint256 used; // whole transaction
        uint256 cd; // of which calldata
        bytes ret;
    }

    function _k() internal pure override returns (uint8) {
        return 3;
    }

    function _calldataGas(bytes memory data) internal pure returns (uint256 g) {
        for (uint256 i = 0; i < data.length; ++i) {
            g += data[i] == 0 ? 4 : 16;
        }
    }

    /// @dev One whole transaction from `from`; prints its gas and keeps its calldata's own cost. A revert here is the
    /// callee's revert, bubbled with its reason.
    function _tx(string memory label, address from, address to, bytes memory data) internal returns (Tx memory t) {
        vm.prank(from);
        bool ok;
        bytes memory ret;
        (ok, ret) = to.call(data);
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
        t.used = vm.lastCallGas().gasTotalUsed;
        require(t.used >= 21_000, "run with --isolate: each call must be measured as its own transaction");
        t.cd = _calldataGas(data);
        t.ret = ret;
        console2.log(label, t.used);
    }

    function test_bench_join_gas() public {
        console2.log("== watcher money path, whole transactions (--isolate) ==");
        console2.log("registry", address(watchers));
        console2.log("seats k", _k());
        _join();
        Ctx memory c = _openWatch();
        _drawTx(c);
        (address[3] memory seats, bytes32[3] memory salts) = _commitAll(c);
        _paySeats(c, seats, salts);
        _closeWatch(c);
        uint32 heldSlot = _exit(c, seats[0]);
        _handover(heldSlot);
    }

    /// @dev The join: a fresh address that has never held a slot, then its top-up one block later.
    function _join() internal {
        token.mint(joiner, JOIN + TOPUP);
        vm.prank(joiner);
        token.approve(address(watchers), type(uint256).max);
        console2.log("freeSlotCount, before the join", watchers.freeSlotCount());
        vm.roll(block.number + 1); // a quiet block: every weight checkpoint is a fresh entry, not an overwrite
        _tx(
            "deposit: first deposit, fresh address (the join)",
            joiner,
            address(watchers),
            abi.encodeCall(WatcherRegistry.deposit, (JOIN))
        );
        console2.log("freeSlotCount, after the join", watchers.freeSlotCount());
        console2.log("slotOf(joiner)", watchers.slotOf(joiner));
        vm.roll(block.number + 1); // the top-up's checkpoints are entries, not same-block overwrites
        _tx("deposit: top-up, same address", joiner, address(watchers), abi.encodeCall(WatcherRegistry.deposit, (TOPUP)));
    }

    /// @dev The tier-3 request and the settlement that opens the watch and reserves k*W.
    function _openWatch() internal returns (Ctx memory c) {
        c.p = _t3Params();
        token.mint(requester, uint256(c.p.unitPrice) * c.p.maxUnits);
        vm.prank(requester);
        token.approve(address(hub), type(uint256).max);
        Tx memory rq = _tx(
            "request: tier-3 request (its settle opens a watch)",
            requester,
            address(hub),
            abi.encodeCall(InferenceHub.request, (c.p))
        );
        c.id = abi.decode(rq.ret, (bytes32));
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = _trace(_corrupt(c.truth.st, 5)); // the receipt lies at step 5: each seat's claim can win
        _commit(c, c.receipt.st[STEPS]);
        _tx(
            "settle: opens the watch and reserves k*W",
            stranger,
            address(hub),
            abi.encodeCall(InferenceHub.settle, (_signedWf(_t3Report(c), _firstF1())))
        );
        WatcherRegistry.Watch memory wk = watchers.watchOf(c.id);
        console2.log("watch: settleBlock", wk.settleBlock);
        console2.log("watch: drawBlock", wk.drawBlock);
        console2.log("watch: bounty W", wk.bounty);
        console2.log("watch: T* - now, seconds", uint256(wk.tStar) - block.timestamp);
    }

    function _drawTx(Ctx memory c) internal {
        uint64 db = _drawBlock(c);
        vm.roll(uint256(db) + 1);
        bytes memory h = _sealHeader(c, _mix(db), "");
        _tx("draw: beacon and seats fixed", stranger, address(watchers), abi.encodeCall(WatcherRegistry.draw, (c.id, h)));
        console2.log("watch: filled seats", watchers.watchOf(c.id).filled);
        for (uint8 i; i < _k(); ++i) {
            console2.log(string.concat("seat ", vm.toString(uint256(i))), watchers.seatOf(c.id, i));
        }
    }

    function _seats(Ctx memory c) internal view returns (address[3] memory seats) {
        for (uint8 i; i < _k(); ++i) {
            seats[i] = watchers.seatOf(c.id, i);
            require(seats[i] != address(0), "empty seat");
        }
    }

    /// @dev Seat i's commitment as its own transaction; returns its execution gas (whole tx less base and calldata).
    function _commitTx(Ctx memory c, uint8 i, address seat, bytes32 salt) internal returns (uint256 exec) {
        (uint32 j,) = watchers.checkpointIndex(c.id, i);
        bytes32 leaf = j == 0 ? bytes32(0) : _leaf(j, c.truth.st[j]);
        bytes32 cm = _commitment(seat, c.id, c.truth.root, leaf, salt);
        Tx memory t = _tx(
            string.concat("commit: seat ", vm.toString(uint256(i))),
            seat,
            address(watchers),
            abi.encodeCall(WatcherRegistry.commit, (c.id, i, cm))
        );
        exec = t.used - 21_000 - t.cd;
        console2.log("    calldata", t.cd);
        console2.log("    execution (tx - 21000 - calldata)", exec);
    }

    function _commitAll(Ctx memory c) internal returns (address[3] memory seats, bytes32[3] memory salts) {
        seats = _seats(c);
        for (uint8 i; i < _k(); ++i) {
            salts[i] = keccak256(abi.encode("join-gas salt", i));
        }
        uint256 e0 = _commitTx(c, 0, seats[0], salts[0]);
        uint256 e1 = _commitTx(c, 1, seats[1], salts[1]);
        uint256 e2 = _commitTx(c, 2, seats[2], salts[2]);
        require(e0 == e1 && e1 == e2, "seat commits differ beyond calldata");
    }

    /// @dev Every seat wins its own claim over the honest trace and is paid (these calls are not measured).
    function _paySeats(Ctx memory c, address[3] memory seats, bytes32[3] memory salts) internal {
        vm.warp(_tc(c));
        bytes32[3] memory ids;
        for (uint8 i; i < _k(); ++i) {
            ids[i] = _winClaim(c, seats[i], c.truth, c.receipt);
        }
        for (uint8 i; i < _k(); ++i) {
            t3.settle(ids[i]);
        }
        for (uint8 i; i < _k(); ++i) {
            _claimSeat(c, ids[i], i, salts[i]);
            require(watchers.paidOf(c.id, i), "seat not paid");
        }
    }

    function _closeWatch(Ctx memory c) internal {
        vm.warp(watchers.watchOf(c.id).tStar);
        _tx(
            "closeWatch: at T*, every seat paid",
            stranger,
            address(watchers),
            abi.encodeCall(WatcherRegistry.closeWatch, (c.id))
        );
    }

    /// @dev A full exit: requestUnbond of the whole bond, then withdraw after the unbond delay frees the slot.
    function _exit(Ctx memory c, address holder) internal returns (uint32 heldSlot) {
        heldSlot = watchers.slotOf(holder);
        uint256 bond = watchers.bondOf(holder);
        console2.log("seat-0 holder", holder);
        console2.log("seat-0 holder bond", bond);
        _tx(
            "requestUnbond: every wei of the seat-0 holder's bond",
            holder,
            address(watchers),
            abi.encodeCall(WatcherRegistry.requestUnbond, (bond))
        );
        console2.log("freeSlotCount, before the exit withdraw", watchers.freeSlotCount());
        vm.warp(block.timestamp + 7 days);
        _tx("withdraw: after the unbond delay", holder, address(watchers), abi.encodeCall(WatcherRegistry.withdraw, ()));
        require(watchers.slotOf(holder) == 0, "the leaver still holds a slot");
        console2.log("freeSlotCount, after the exit withdraw", watchers.freeSlotCount());
    }

    /// @dev The handover: a second fresh address's first deposit takes the slot the exit freed.
    function _handover(uint32 heldSlot) internal {
        token.mint(newcomer, JOIN);
        vm.prank(newcomer);
        token.approve(address(watchers), type(uint256).max);
        uint256 freeBefore = watchers.freeSlotCount();
        uint32 countBefore = watchers.watcherCount();
        console2.log("watcherCount (high-water), before the handover", countBefore);
        vm.roll(block.number + 1);
        _tx(
            "deposit: first deposit, second fresh address (takes the freed slot)",
            newcomer,
            address(watchers),
            abi.encodeCall(WatcherRegistry.deposit, (JOIN))
        );
        console2.log("freeSlotCount, after the handover deposit", watchers.freeSlotCount());
        console2.log("watcherCount (high-water), after the handover", watchers.watcherCount());
        assertEq(watchers.freeSlotCount(), freeBefore - 1, "the freed slot was reused");
        assertEq(watchers.watcherCount(), countBefore, "no fresh slot was opened");
        assertEq(uint256(watchers.slotOf(newcomer)), uint256(heldSlot), "the newcomer holds the leaver's slot");
    }
}
