// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Test.sol";
import {T3Fixture} from "../test/T3.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";

/// @dev D1's reservation view, on `AttesterBond`: the stake already committed to live receipts.
interface IReserved {
    function reservedOf(address who) external view returns (uint256);
}

/// @notice Gas of the bound tier-3 flow (v17): settling a tier-3 receipt, then a whole dispute over it through
/// `ReceiptDispute` (challenge, defend, rounds through the adapter, decide on the game, settle with taint and slash or
/// the defender's share and burn, withdrawals), for both outcomes. Not part of the test suite or the mutation probe: run with
/// `FOUNDRY_TEST=bench forge test --offline --isolate -vv --match-contract ReceiptDisputeGasBench`.
///
/// Traces are built in full by the test fixture (`TraceKit`) from the toy specification's 64-bit initial value, which the
/// toy runtime doubles every other step, so lengths stop at 120 steps (beyond about 128 the values leave 128 bits and the
/// toy runtime has no successor). `DisputeGas.t.sol` measures the game alone up to 2^32 - 1 steps; a round here costs what
/// a round there costs plus the adapter's hop. Every call
/// is its own transaction under `--isolate`, so `vm.lastCallGas().gasTotalUsed` includes the 21,000 base and calldata; the
/// test refuses to report without it. Local EVM, shanghai rules; no access lists; no L2 data fee.
contract ReceiptDisputeGasBench is T3Fixture {
    struct Tally {
        uint256 total;
        uint256 calldata_;
        uint256 calls;
        uint256 maxTx;
        uint256 rounds;
        uint256 roundGas; // both reveals of every round
    }

    function _calldataGas(bytes memory data) internal pure returns (uint256 g) {
        for (uint256 i = 0; i < data.length; ++i) {
            g += data[i] == 0 ? 4 : 16;
        }
    }

    /// @dev One transaction from `from` to `to`; reverts with the callee's reason, returns its gas and return data.
    function _tx(Tally memory t, address from, address to, bytes memory data) internal returns (uint256 used, bytes memory ret) {
        vm.prank(from);
        bool ok;
        (ok, ret) = to.call(data);
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
        used = vm.lastCallGas().gasTotalUsed;
        require(used >= 21_000, "run with --isolate: each call must be measured as its own transaction");
        t.total += used;
        t.calldata_ += _calldataGas(data);
        t.calls += 1;
        if (used > t.maxTx) t.maxTx = used;
    }

    /// @dev Gas of settling a receipt, tier 1 (no trace) and tier 3 (trace leaf checked and published, `L` reserved from
    /// the attester's free stake and the charge held, v20 D1-D3): same output, no consumer callback, same finality window.
    /// Each is measured on a second settlement, after one of each kind, so that neither pays for storage the other's first
    /// settlement initialised, as for an attester that has settled before.
    function _settleT1(Tally memory t) internal returns (uint256 used) {
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 0;
        p.finalityWindow = WINDOW;
        bytes32 id = _ask(requester, p);
        bytes memory output = _enc(42); // 32 bytes, as a tier-3 output
        CifTypes.Receipt memory r = _receipt(id, p, output, 7, 1);
        (used,) = _tx(t, stranger, address(hub), abi.encodeCall(InferenceHub.settle, (_signedWf(_report(r, output, _proofs()), _firstF1()))));
    }

    function _settleT3Measured(Tally memory t) internal returns (uint256 used) {
        _ensureFree(STAKE); // the settlement reserves L for this receipt
        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), STEPS));
        c.receipt = c.truth;
        _commit(c, c.receipt.st[STEPS]);
        (used,) = _tx(t, stranger, address(hub), abi.encodeCall(InferenceHub.settle, (_signedWf(_t3Report(c), _firstF1()))));
    }

    /// @dev r40: a tier-2 receipt carrying t = 2f+1 signatures, every one of them named in its bitmap, on the same
    /// fixture as the tier-1 and tier-3 rows.
    function _settleT2Measured(Tally memory t) internal returns (uint256 used) {
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = 2;
        p.callbackGas = 0;
        p.finalityWindow = WINDOW;
        bytes32 id = _ask(requester, p);
        bytes memory output = _enc(42);
        CifTypes.Receipt memory r = _receipt(id, p, output, 7, 7);
        (used,) = _tx(t, stranger, address(hub), abi.encodeCall(InferenceHub.settle, (_signedWf(_report(r, output, _proofs()), _firstT()))));
    }

    /// @dev r67: the receipt report that carries a packed payee blob (16 records is the SPEC's cap).
    function _reportPayees(CifTypes.Receipt memory r, bytes memory output, CifTypes.Proofs memory pr, bytes memory blob)
        internal
        pure
        returns (bytes memory)
    {
        return abi.encode(
            InferenceHub.ReceiptReport({kind: CifTypes.KIND_RECEIPT, receipt: r, output: output, proofs: pr, payees: blob})
        );
    }

    /// @dev r67: the worst-case split, 16 packed records (the cap), each a distinct address so every share pays a cold
    /// account and a cold storage slot. `base` differs between the warm and the measured run so the measured run is cold.
    function _settleT2Payees16Measured(Tally memory t, uint160 base) internal returns (uint256 used) {
        InferenceHub.RequestParams memory p = _params();
        p.tier = 2;
        p.k = 2;
        p.callbackGas = 0;
        p.finalityWindow = WINDOW;
        bytes32 id = _ask(requester, p);
        bytes memory output = _enc(42);
        CifTypes.Receipt memory r = _receipt(id, p, output, 7, 7);
        bytes memory blob = "";
        for (uint256 i = 0; i < 16; ++i) {
            blob = abi.encodePacked(blob, address(base + uint160(i)), uint16(625));
        }
        r.payeesDigest = keccak256(blob);
        (used,) = _tx(
            t,
            stranger,
            address(hub),
            abi.encodeCall(InferenceHub.settle, (_signedWf(_reportPayees(r, output, _proofs(), blob), _firstT())))
        );
    }

    /// @dev r67: the worst-case split in its own test, so its two extra settlements cannot perturb the canonical
    /// settle and dispute rows; one warm settlement with its own 16 payees, then a cold one on 16 fresh addresses.
    function test_bench_payee_list_at_the_cap() public {
        Tally memory warm;
        _settleT2Payees16Measured(warm, 0xB000);
        Tally memory t;
        uint256 g = _settleT2Payees16Measured(t, 0xA000);
        require(g >= 21_000, "run with --isolate");
        console2.log("settle, tier 2 receipt with 16 packed payees (the cap; 16 cold accounts)", g);
        console2.log("  of which calldata, tier 2 with 16 payees", t.calldata_);
    }

    function _settlement() internal {
        Tally memory warm;
        _settleT1(warm);
        _settleT3Measured(warm);
        _settleT2Measured(warm);
        vm.warp(block.timestamp + 1);
        Tally memory t1;
        Tally memory t3t;
        Tally memory t2t;
        uint256 g1 = _settleT1(t1);
        uint256 g3 = _settleT3Measured(t3t);
        uint256 g2 = _settleT2Measured(t2t);
        console2.log("settle, tier 1 receipt", g1);
        console2.log("settle, tier 3 receipt (trace leaf checked and published, L reserved, charge held)", g3);
        console2.log("settle, tier 2 receipt (t = 2f+1 signers, every one named in the bitmap)", g2);
        console2.log("  of which calldata, tier 1", t1.calldata_);
        console2.log("  of which calldata, tier 3", t3t.calldata_);
        console2.log("  of which calldata, tier 2", t2t.calldata_);

    }

    struct Moves {
        bytes32 claimId;
        uint256 challenge;
        uint256 defend;
        uint256 decide;
        uint256 settle;
        uint256 withdraw;
    }

    /// @dev A whole dispute over a settled tier-3 receipt of `steps` steps. `lyingReceipt`: the receipt's trace is wrong
    /// from `bad` on and the challenger is honest; otherwise the receipt is honest and the challenger's trace is wrong.
    /// @dev v20 D1: every settled tier-3 receipt reserves `L` from the attester's free stake, and a slash in an earlier
    /// dispute (or a receipt that is still live) leaves no capacity: make sure `amount` is free before a settlement.
    function _ensureFree(uint256 amount) internal {
        uint256 free = bond.bondOf(attester) - IReserved(address(bond)).reservedOf(attester);
        if (free < amount) {
            token.mint(attester, amount - free);
            vm.prank(attester);
            bond.deposit(amount - free);
        }
    }

    /// @dev The measured `challenge` (v20 D5′: one transaction, no commitment). Split out of `_dispute`, where its locals
    /// left the legacy code generator's stack too deep.
    function _openMeasured(Tally memory t, Moves memory m, Ctx memory c, Trace memory mine) internal {
        bytes memory ret;
        (m.challenge, ret) = _tx(t, challenger, address(t3), abi.encodeCall(ReceiptDispute.challenge, (_opening(c, mine))));
        m.claimId = abi.decode(ret, (bytes32));
    }

    function _dispute(uint32 steps, uint32 bad, bool lyingReceipt) internal {
        _ensureFree(STAKE); // the settlement below reserves L, and a slash took whatever earlier disputes left

        Ctx memory c;
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), steps));
        Trace memory mine = _trace(_corrupt(c.truth.st, bad));
        if (lyingReceipt) (c.receipt, mine) = (mine, c.truth);
        else c.receipt = c.truth;
        _commit(c, c.receipt.st[steps]);
        _settleT3(c);
        Tally memory t;
        Moves memory m;
        _openMeasured(t, m, c, mine);
        (m.defend,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.defend, (m.claimId, _at(c.receipt, 0), _at(c.receipt, steps))));
        _rounds(t, m.claimId, mine, c.receipt);
        DisputeBisection.Claim memory f = t3.game().claimOf(m.claimId);
        (m.decide,) = _tx(t, stranger, address(t3.game()), abi.encodeCall(DisputeBisection.decide, (m.claimId, mine.st[f.lo], mine.st[f.hi], c.receipt.st[f.hi])));
        (m.settle,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.settle, (m.claimId)));
        assertEq(hub.requestOf(c.id).tainted, lyingReceipt, "the outcome follows the trace");
        (m.withdraw,) = _tx(t, challenger, address(t3), abi.encodeCall(ReceiptDispute.withdraw, ()));
        if (lyingReceipt) _tx(t, requester, address(t3), abi.encodeCall(ReceiptDispute.withdraw, ()));
        else _tx(t, attester, address(t3), abi.encodeCall(ReceiptDispute.withdraw, ())); // the defender's share
        // v20 D4/D6: an honest receipt's L stays reserved until it closes, so close it at T* before the next dispute
        // starts (not measured: the release had no such step, so it is not one of the compared lines). A lying one was
        // discharged at its fault and is INVALID, which `close` refuses (D5′).
        vm.warp(t3.tStarOf(c.id));
        if (!lyingReceipt) t3.close(c.id);
        _log(steps, lyingReceipt, t, m);
    }

    function _rounds(Tally memory t, bytes32 claimId, Trace memory mine, Trace memory r) internal {
        DisputeBisection g = t3.game();
        while (true) {
            DisputeBisection.Claim memory cl = g.claimOf(claimId);
            if (cl.hi == cl.lo + 1) break;
            uint32 mid = g.midOf(claimId);
            (uint256 a,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.revealDefender, (claimId, _at(r, mid))));
            (uint256 b,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.revealChallenger, (claimId, _at(mine, mid))));
            t.rounds += 1;
            t.roundGas += a + b;
        }
    }

    function _log(uint32 steps, bool lyingReceipt, Tally memory t, Moves memory m) internal pure {
        console2.log(lyingReceipt ? "lying receipt, honest challenger: steps" : "honest receipt, lying challenger: steps", uint256(steps));
        console2.log("  challenge (receipt, leaf, both bonds)", m.challenge);
        console2.log("  defend", m.defend);
        console2.log("  rounds", t.rounds);
        console2.log("  per round, both reveals (mean)", t.rounds == 0 ? 0 : t.roundGas / t.rounds);
        console2.log("  decide (on the game)", m.decide);
        console2.log(lyingReceipt ? "  settle (taint, slash, credits)" : "  settle (share, burn, credits, release)", m.settle);
        console2.log("  withdraw (challenger)", m.withdraw);
        console2.log("  transactions", t.calls);
        console2.log("  gas, all transactions", t.total);
        console2.log("  of which calldata", t.calldata_);
        console2.log("  largest single transaction", t.maxTx);
    }

    function test_bench_bound_tier_3_gas() public {
        _settlement();
        _dispute(8, 5, true);
        _dispute(8, 5, false);
        _dispute(120, 77, true);
        _dispute(120, 77, false);
    }

    // ---- v20 money paths the release did not have: one test each, one measured transaction each ---------------------

    /// @dev One measured path as its own line, like every line of the dispute logs above.
    function _pathLine(string memory label, uint256 used) internal pure {
        console2.log(label, used);
    }

    /// @dev One `claimable` read of `who`, as its own call; its gas, then the amount it returned.
    function _claimableLine(string memory label, address who) internal {
        Tally memory t;
        (uint256 used, bytes memory ret) = _tx(t, stranger, address(t3), abi.encodeWithSignature("claimable(address)", who));
        _pathLine(label, used);
        console2.log("  of which calldata", t.calldata_);
        console2.log("  returned", abi.decode(ret, (uint256)));
    }

    /// @dev One `withdraw` by `who`, as its own transaction; returns what it paid.
    function _withdrawLine(string memory label, address who) internal returns (uint256 amount) {
        Tally memory t;
        (uint256 used, bytes memory ret) = _tx(t, who, address(t3), abi.encodeCall(ReceiptDispute.withdraw, ()));
        amount = abi.decode(ret, (uint256));
        _pathLine(label, used);
        console2.log("  of which calldata", t.calldata_);
        console2.log("  paid", amount);
    }

    /// @dev A settled tier-1 receipt (no trace, so no reservation) and the request's terms: the equivocation fixture.
    function _settledT1Ctx() internal returns (Ctx memory c) {
        c.p = _params();
        c.p.callbackGas = 0;
        c.p.finalityWindow = WINDOW;
        c.id = _ask(requester, c.p);
        c.output = _enc(42);
        c.r = _receipt(c.id, c.p, c.output, 7, 1);
        hub.settle(_signedWf(_report(c.r, c.output, _proofs()), _firstF1()));
    }

    /// @dev Two conflicting receipts for one request, each signed by the first two roster keys (an equivocation).
    function _conflict(Ctx memory c) internal returns (ReportLib.Bundle memory a, ReportLib.Bundle memory b) {
        // a memory copy would alias (`rb = c.r` shares the struct), so the second receipt is built afresh
        CifTypes.Receipt memory rb = _receipt(c.id, c.p, bytes("answer: 42"), 7, 1);
        a = _signedWf(_report(c.r, c.output, _proofs()), _twoSigners(0, 1));
        b = _signedWf(_report(rb, bytes("answer: 42"), _proofs()), _twoSigners(0, 1));
        require(CifTypes.receiptDigest(rb) != CifTypes.receiptDigest(c.r), "two receipts");
    }

    /// @dev Bisect to convergence without measuring (the fixture's own moves, as the tests make them).
    function _converge(bytes32 claimId, Trace memory mine, Trace memory r) internal {
        DisputeBisection g = t3.game();
        while (true) {
            DisputeBisection.Claim memory cl = g.claimOf(claimId);
            if (cl.hi == cl.lo + 1) break;
            uint32 mid = g.midOf(claimId);
            t3.revealDefender(claimId, _at(r, mid));
            t3.revealChallenger(claimId, _at(mine, mid));
        }
    }

    /// @notice New path: `close` on a receipt nobody challenged, after the window (it becomes VALID).
    function test_bench_close_unchallenged() public {
        Ctx memory c = _settled(STEPS, 0);
        vm.warp(t3.tStarOf(c.id)); // T* = settledAt + window + the game's horizon (D6)
        Tally memory t;
        (uint256 used,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.close, (c.id)));
        assertEq(uint256(t3.statusOf(c.id)), uint256(t3.STATUS_VALID()), "closed VALID");
        _pathLine("close, receipt nobody challenged, after the window (VALID)", used);
        console2.log("  of which calldata", t.calldata_);
    }

    /// @notice New path: `close` after a challenge the receipt won (the receipt is still live until it closes).
    function test_bench_close_after_a_stood_challenge() public {
        Ctx memory c = _settled(STEPS, 0);
        Trace memory lie = _trace(_corrupt(c.truth.st, 3));
        bytes32 claimId = _open(challenger, _opening(c, lie));
        _defend(claimId, c.receipt);
        _play(claimId, lie, c.receipt);
        t3.settle(claimId);
        assertEq(uint256(t3.statusOf(c.id)), uint256(t3.STATUS_LIVE()), "a stood receipt is still live");
        vm.warp(t3.tStarOf(c.id));
        Tally memory t;
        (uint256 used,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.close, (c.id)));
        assertEq(uint256(t3.statusOf(c.id)), uint256(t3.STATUS_VALID()), "closed VALID");
        _pathLine("close, receipt that stood against a challenge, at T* (VALID)", used);
        console2.log("  of which calldata", t.calldata_);
    }

    /// @notice New path: the hub's own `finalize` on a tier-3 receipt after the window (the dispute contract's onFinal).
    function test_bench_hub_finalize() public {
        Ctx memory c = _settled(STEPS, 0);
        vm.warp(hub.requestOf(c.id).settledAt + WINDOW);
        Tally memory t;
        (uint256 used,) = _tx(t, stranger, address(hub), abi.encodeCall(InferenceHub.finalize, (c.id)));
        assertTrue(hub.isFinal(c.id), "final");
        _pathLine("hub.finalize, after the window (receipt VALID)", used);
        console2.log("  of which calldata", t.calldata_);
    }

    /// @notice New path: `close` at T* while a claim is unsettled (INDETERMINATE), then the settle that follows it.
    function test_bench_close_indeterminate_at_t_star() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        vm.warp(t3.tStarOf(c.id));
        Tally memory t;
        (uint256 used,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.close, (c.id)));
        assertEq(uint256(t3.statusOf(c.id)), uint256(t3.STATUS_INDETERMINATE()), "INDETERMINATE");
        _pathLine("close at T*, claim still unsettled (INDETERMINATE, L released, charge refunded)", used);
        console2.log("  of which calldata", t.calldata_);
        // a claim that outlives T* settles afterwards: only its own bonds move, no stake and no reward
        t3.game().forfeit(claimId);
        Tally memory s;
        (uint256 settled,) = _tx(s, stranger, address(t3), abi.encodeCall(ReceiptDispute.settle, (claimId)));
        _pathLine("settle of that claim after close (bonds only, no stake, no reward)", settled);
        console2.log("  of which calldata", s.calldata_);
    }

    /// @notice New path: `settle` of a game that ended with no winner (both bonds back, the receipt unsafe).
    function test_bench_settle_no_winner() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _converge(claimId, c.truth, c.receipt);
        vm.warp(t3.game().claimOf(claimId).deadline + 1);
        t3.game().forfeit(claimId);
        Tally memory t;
        (uint256 used,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.settle, (claimId)));
        assertTrue(t3.unsafeOf(c.id), "unsafe: it can never be final");
        _pathLine("settle, game that ended with no winner (both bonds back, receipt unsafe)", used);
        console2.log("  of which calldata", t.calldata_);
    }

    /// @notice New path: a second winning challenger's `settle` on an INVALID receipt (one L per receipt).
    function test_bench_settle_second_winner() public {
        Ctx memory c = _settled(STEPS, 5);
        address second = address(0xC202);
        token.mint(second, 100_000);
        vm.prank(second);
        token.approve(address(t3), type(uint256).max);
        bytes32 firstClaim = _open(challenger, _opening(c, c.truth));
        Trace memory alt = _trace(_corrupt(c.truth.st, STEPS));
        bytes32 secondClaim = _open(second, _opening(c, alt));
        _defend(firstClaim, c.receipt);
        _play(firstClaim, c.truth, c.receipt);
        t3.settle(firstClaim);
        _defend(secondClaim, c.receipt);
        _play(secondClaim, alt, c.receipt);
        Tally memory t;
        (uint256 used,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.settle, (secondClaim)));
        assertEq(t3.claimable(second), 2 * B, "the second win gets its front back and no L");
        _pathLine("settle, second winning challenger on an INVALID receipt (bonds only, no L)", used);
        console2.log("  of which calldata", t.calldata_);
    }

    /// @notice New path: the requester's `claimable` and `withdraw` after a fault (the held charge, and I + R, which the
    ///         discharge credits here since v20.1, D9).
    function test_bench_claimable_and_withdraw_requester() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertEq(t3.claimable(requester), CHARGE + INDEMNITY + RECOVERY, "the held charge and I + R are credited");
        _claimableLine("claimable, requester after a fault (view)", requester);
        uint256 before = token.balanceOf(requester);
        uint256 amount = _withdrawLine("withdraw, requester after a fault", requester);
        assertEq(token.balanceOf(requester) - before, amount, "the credit was paid out");
        assertEq(amount, CHARGE + INDEMNITY + RECOVERY, "the charge and I + R");
    }

    /// @notice New path: the challenger's `claimable` and `withdraw` after a fault (its own 2B; R went to the requester).
    function test_bench_claimable_and_withdraw_challenger() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        assertEq(t3.claimable(challenger), 2 * B, "2B only: R is the requester's (D5')");
        _claimableLine("claimable, challenger after the fault settles (view)", challenger);
        uint256 before = token.balanceOf(challenger);
        uint256 amount = _withdrawLine("withdraw, challenger after a fault", challenger);
        assertEq(token.balanceOf(challenger) - before, amount, "the credit was paid out");
        assertEq(amount, 2 * B, "2B");
    }

    /// @notice New path: `reportEquivocation` on a settled receipt inside its window (taint, whole bond slashed).
    function test_bench_report_equivocation_before_finality() public {
        Ctx memory c = _settledT1Ctx();
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _conflict(c);
        Tally memory t;
        (uint256 used,) = _tx(t, stranger, address(hub), abi.encodeCall(InferenceHub.reportEquivocation, (a, b)));
        assertTrue(hub.requestOf(c.id).tainted, "tainted");
        _pathLine("reportEquivocation, settled receipt inside its window (taint, bond slashed)", used);
        console2.log("  of which calldata", t.calldata_);
    }

    /// @notice New path: `reportEquivocation` after finality (the record unfinalises, the money is not reclaimed).
    function test_bench_report_equivocation_after_finality() public {
        Ctx memory c = _settledT1Ctx();
        vm.warp(hub.requestOf(c.id).settledAt + WINDOW);
        hub.finalize(c.id);
        assertTrue(hub.isFinal(c.id), "final before the evidence");
        (ReportLib.Bundle memory a, ReportLib.Bundle memory b) = _conflict(c);
        uint256 paid = hub.claimable(attester);
        Tally memory t;
        (uint256 used,) = _tx(t, stranger, address(hub), abi.encodeCall(InferenceHub.reportEquivocation, (a, b)));
        assertFalse(hub.isFinal(c.id), "isFinal turns false");
        assertEq(hub.claimable(attester), paid, "the payment is not reclaimed");
        _pathLine("reportEquivocation, after finality (money kept, result unfinalised)", used);
        console2.log("  of which calldata", t.calldata_);
    }
}
