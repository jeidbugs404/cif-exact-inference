// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {T3Fixture, _offWatch} from "./T3.t.sol";
import {AttesterBond} from "../src/AttesterBond.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import {IReceiptDisputes} from "../src/IReceiptDisputes.sol";
import {CifTypes} from "../src/CifTypes.sol";

/// @title S4cRecovery: D5′, the fixed requester recovery that replaces D5's reward race (S4-ECONOMICS-ADDENDUM-4 §A4.5),
/// and the merge fix that refuses tier 3 without a bond contract (V20-O3).
/// @notice Claims are opened only through the fixture's `_open`, so these tests compile against S4b's bytes (with the
/// S4b form of `_open`, `s4/c/S4C-prefix-helper.sol.txt`) and against S4c's. Each must fail on S4b and pass on S4c.
/// Fixture: E 10,000, B 2,000, I 1,000, R 2,000, K 2,000, L 5,000, charge 70. Under D5′ a first timely fault credits
/// the requester 70 + 1,000 + 2,000 = 3,070, burns 2,000, and returns 4,000 to each winning challenger.
contract S4cRecoveryTest is T3Fixture {
    address internal c2 = address(0xC202);

    function _fund(address who) internal {
        token.mint(who, 100_000);
        vm.prank(who);
        token.approve(address(t3), type(uint256).max);
    }

    /// @dev What an address holds: tokens plus its credit here (since v20.1 D9 the requester's `I + R` and the burn
    /// address's `K` are credits too).
    function _credit(address who) internal view returns (uint256) {
        return token.balanceOf(who) + t3.claimable(who);
    }

    /// @dev An address whose claim on `root` has a smaller id than `honest`'s: the slot D5 ranked first on a tie.
    function _aliasBelow(bytes32 id, bytes32 root, address honest) internal view returns (address a) {
        bytes32 h = t3.claimIdOf(id, root, honest);
        for (uint160 i = 1;; ++i) {
            a = address(uint160(0xA11A50000) + i);
            if (t3.claimIdOf(id, root, a) < h) return a;
        }
    }

    /// @notice D5′: two true-root claims, one by an alias of the lying attester (opened first, smaller claim id) and one
    /// by an honest challenger. In either order of settlement the requester is credited `C + I + R` exactly once, `K`
    /// burns, each challenger gets back exactly its fronted `2B`, and `L` is debited once. Fails on S4b: there the
    /// requester never gets `R`, which goes to the earliest commitment, the alias's.
    function test_aliases_cannot_redirect_requester_recovery() public {
        Ctx memory c = _settled(STEPS, 5); // the attester lies; L = I + R + K is reserved
        address liarAlias = _aliasBelow(c.id, c.truth.root, challenger);
        _fund(liarAlias);
        ReceiptDispute.Opening memory o = _opening(c, c.truth);
        bytes32 aliasClaim = _open(liarAlias, o);
        bytes32 honestClaim = _open(challenger, o);
        assertLt(uint256(aliasClaim), uint256(honestClaim), "the alias holds the smaller claim id");
        _defend(aliasClaim, c.receipt);
        _play(aliasClaim, c.truth, c.receipt);
        _defend(honestClaim, c.receipt);
        _play(honestClaim, c.truth, c.receipt);

        uint256 credit0 = _credit(requester);
        uint256 burn0 = _credit(CifTypes.BURN_ADDRESS);
        uint256 snap = vm.snapshotState();
        for (uint256 order; order < 2; ++order) {
            if (order == 1) vm.revertToState(snap);
            (bytes32 first, bytes32 second) = order == 0 ? (aliasClaim, honestClaim) : (honestClaim, aliasClaim);
            t3.settle(first);
            t3.settle(second);
            assertEq(_credit(requester) - credit0, CHARGE + INDEMNITY + RECOVERY, "C + I + R to the requester, once");
            assertEq(_credit(CifTypes.BURN_ADDRESS) - burn0, PENALTY, "K burned");
            assertEq(t3.claimable(liarAlias), 2 * B, "the alias gets back exactly its fronted 2B");
            assertEq(t3.claimable(challenger), 2 * B, "and so does the honest challenger");
            assertEq(bond.bondOf(attester), STAKE - (INDEMNITY + RECOVERY + PENALTY), "L is debited once");
            assertEq(bond.reservedOf(attester), 0, "and the reservation is spent");
            assertEq(t3.statusOf(c.id), t3.STATUS_INVALID());
        }
    }

    /// @notice D5′: the recovery is credited at the first winning `settle`, while another claim of the receipt is still
    /// live. Fails on S4b, where `R` waits for the last claim and then goes to a claimant.
    function test_recovery_is_credited_at_the_first_timely_fault() public {
        _fund(c2);
        Ctx memory c = _settled(STEPS, 5);
        bytes32 won = _open(challenger, _opening(c, c.truth));
        Trace memory alt = _trace(_corrupt(c.truth.st, STEPS));
        _open(c2, _opening(c, alt)); // a second claim, left live
        uint256 credit0 = _credit(requester);
        _defend(won, c.receipt);
        _play(won, c.truth, c.receipt);
        t3.settle(won);
        assertEq(t3.liveChallenges(c.id), 1, "the second claim is still live");
        assertEq(t3.statusOf(c.id), t3.STATUS_INVALID(), "the first winning claim made the receipt INVALID");
        assertEq(_credit(requester) - credit0, CHARGE + INDEMNITY + RECOVERY, "C + I + R is the requester's already");
        assertEq(t3.claimable(challenger), 2 * B, "the winner gets its fronted 2B and nothing more");
    }

    /// @notice D5′: `close` refuses an INVALID receipt by name; nothing is left to vest. Fails on S4b, where `close` on
    /// an INVALID receipt vests `R` to the best winning claim.
    function test_close_refuses_an_invalid_receipt() public {
        Ctx memory c = _settled(STEPS, 5);
        bytes32 claimId = _open(challenger, _opening(c, c.truth));
        _defend(claimId, c.receipt);
        _play(claimId, c.truth, c.receipt);
        t3.settle(claimId);
        uint8 invalid = t3.STATUS_INVALID();
        assertEq(t3.statusOf(c.id), invalid);
        vm.warp(t3.tStarOf(c.id));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.WrongStatus.selector, c.id, invalid));
        t3.close(c.id);
    }

    /// @notice V20-O3 (PQ-0273 §5.3): the dispute contract refuses a hub with no bond contract, so tier 3 never runs with
    /// nothing at stake. Fails on S4b, where the deployment succeeds and every reserve, discharge and release is skipped.
    function test_tier3_refuses_a_hub_without_a_bond_contract() public {
        InferenceHub h = new InferenceHub(
            IERC20Min(address(token)),
            reg,
            address(fwd),
            wfOwner,
            true,
            treasury,
            100,
            AttesterBond(address(0)),
            IReceiptDisputes(vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1)),
            5_000
        );
        ReceiptDispute.Economics memory e =
            ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: 30 minutes});
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "no bond"));
        new ReceiptDispute(h, toySpec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, 5000, e, _offWatch(), bytes32(0));
    }

    /// @notice D5′: `RequesterRecovered` reports the discharge once, with the requester and the exact amounts: the held
    /// charge refunded, `I` and `R`. A second winning claim emits nothing more. S4c only (the event is new), so it has no
    /// failing-first run; the mutants that drop or misreport it are its check.
    function test_requester_recovered_reports_the_one_discharge() public {
        _fund(c2);
        Ctx memory c = _settled(STEPS, 5);
        bytes32 first = _open(challenger, _opening(c, c.truth));
        bytes32 second = _open(c2, _opening(c, _trace(_corrupt(c.truth.st, STEPS))));
        _defend(first, c.receipt);
        _play(first, c.truth, c.receipt);
        _defend(second, c.receipt);
        _play(second, _trace(_corrupt(c.truth.st, STEPS)), c.receipt);
        vm.recordLogs();
        t3.settle(first);
        t3.settle(second);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(t3) || logs[i].topics[0] != ReceiptDispute.RequesterRecovered.selector) continue;
            ++seen;
            assertEq(logs[i].topics[1], c.id, "the receipt's request");
            assertEq(address(uint160(uint256(logs[i].topics[2]))), requester, "the requester the hub recorded");
            (uint256 refund, uint256 indemnity, uint256 recovery) = abi.decode(logs[i].data, (uint256, uint256, uint256));
            assertEq(refund, CHARGE, "the held charge");
            assertEq(indemnity, INDEMNITY, "I");
            assertEq(recovery, RECOVERY, "R");
        }
        assertEq(seen, 1, "emitted once, at the first winning settle");
    }
}
