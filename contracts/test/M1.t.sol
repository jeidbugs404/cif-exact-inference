// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {T3Fixture} from "./T3.t.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {QvmTraceSpec} from "../src/QvmTraceSpec.sol";
import {Qvm2TraceSpec} from "../src/Qvm2TraceSpec.sol";

/// @title v22 M1: a tier-3 receipt's units are bounded by its trace
/// @notice METERED-TRACE-NOTE §2 (M1) and §5 (rounding): for a tier-3 receipt, `units <= ceil(steps /
/// spec.stepsPerUnit())`, checked at settlement where the trace leaf is checked. The rounding is `ceil`, so a one-step
/// trace buys exactly one unit, and an attester may always charge less than its trace allows. A specification whose
/// `stepsPerUnit()` is zero does not bind units to steps at all: its receipts keep signed metering, as tiers 1 and 2 do.
/// @dev Every test here names the mutation row of `MUTATION-ROWS.txt` it is meant to kill. The fixture's specification
/// buys four steps per unit, so the ceilings are small enough to walk across with a trace of eight steps.
abstract contract M1Fixture is T3Fixture {
    /// @dev A settled-receipt candidate of `steps` transitions whose receipt charges `units`. Everything else is the
    /// fixture's standard tier-3 receipt; the caller settles it (or expects the settlement to be refused).
    function _receiptOf(uint32 steps, uint32 units) internal returns (Ctx memory c) {
        c.p = _t3Params();
        c.id = _ask(requester, c.p);
        c.truth = _trace(_states(_initial(c), steps));
        c.receipt = c.truth;
        _commit(c, c.receipt.st[steps]);
        c.r.units = units;
    }

    /// @dev The same receipt under the deferred profile: no trace root at settlement, the same steps and final state
    /// (TIER-3D-DESIGN §4, as `T3D.t.sol`'s `_commitDeferred`).
    function _deferredReceiptOf(uint32 steps, uint32 units) internal returns (Ctx memory c) {
        c = _receiptOf(steps, units);
        c.leaf.specId = _deferredSpecId();
        c.leaf.traceRoot = bytes32(0);
        c.r.evidenceRoot = _node(CifTypes.traceLeaf(c.leaf), c.tracePath[0]);
    }
}

/// @dev Four steps per unit: a trace of 8 steps buys 2 units exactly, one of 6 steps also 2 (the ceiling), one of 1
/// step exactly 1.
contract M1Test is M1Fixture {
    uint256 internal constant S = 4;

    function _stepsPerUnit() internal pure override returns (uint256) {
        return S;
    }

    /// @dev Kills V22.M1.unbounded (the bound's `>` to `>=`): the receipt at the ceiling itself must settle. One live
    /// receipt per test: settling three in one test ran the fixture's attester out of free bond (`BelowReserved(5000,
    /// 0)` in `AttesterBond`, lead run 19:12Z), which is not what these tests are about.
    function test_units_at_the_ceiling_settle_at_an_exact_multiple() public {
        assertEq(toySpec.stepsPerUnit(), S, "the fixture's hook reached the specification before the dispute contract");
        // 8 % 4 == 0: ceil(8 / 4) = 2 units
        Ctx memory even = _receiptOf(8, 2);
        _settleT3(even);
        assertEq(t3.statusOf(even.id), t3.STATUS_LIVE());
    }

    /// @dev Kills V22.M1.unbounded from a trace that is not a multiple: ceil(6 / 4) = 2 units must settle.
    function test_units_at_the_ceiling_settle_off_a_multiple() public {
        Ctx memory odd = _receiptOf(6, 2);
        _settleT3(odd);
        assertEq(t3.statusOf(odd.id), t3.STATUS_LIVE());
    }

    /// @dev Charging less than the trace allows is always allowed (M1 bounds only the over-report).
    function test_charging_less_than_the_trace_allows_settles() public {
        Ctx memory cheap = _receiptOf(8, 1);
        _settleT3(cheap);
        assertEq(t3.statusOf(cheap.id), t3.STATUS_LIVE());
    }

    /// @dev Kills V22.M1.floor (the ceil's `- 1` removed): without it the exact multiple of 4 would allow 3 units.
    function test_one_unit_over_the_ceiling_is_refused() public {
        // 8 % 4 == 0: ceil = 2, so 3 is over
        _expectOverTrace(8, 3);
        // 6 % 4 != 0: ceil = 2, so 3 is over
        _expectOverTrace(6, 3);
    }

    /// @dev METERED-TRACE-NOTE §5: "a zero-step trace is already refused (EmptyTrace), so M1 always allows at least one
    /// unit". Kills V22.M1.unbounded as well (one unit at one step is exactly the ceiling).
    function test_a_one_step_trace_buys_exactly_one_unit() public {
        Ctx memory c = _receiptOf(1, 1);
        _settleT3(c);
        assertEq(t3.statusOf(c.id), t3.STATUS_LIVE());
        _expectOverTrace(1, 2);
    }

    /// @dev The bound is on the receipt's own `units` field, which is the charge's multiplier (D3): the settled book is
    /// the same as any other live receipt's.
    function test_the_bound_is_checked_before_the_liability_is_reserved() public {
        Ctx memory c = _receiptOf(8, 3);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnitsOverTrace.selector, c.id));
        _settleT3(c);
        assertEq(t3.statusOf(c.id), t3.STATUS_NONE(), "no book was written");
        assertEq(bond.holdsOf(attester), 0, "no liability was reserved");
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Open), "the request is still open");
    }

    /// @dev Tiers 1 and 2 never reach `checkTrace` (`InferenceHub._settle` calls it only for `TIER_T3`), so their
    /// units stay signed: a tier-1 receipt charging the whole cap settles.
    function test_a_tier_one_receipt_with_an_over_unit_charge_still_settles() public {
        InferenceHub.RequestParams memory p = _params(); // tier 1, maxUnits 1000
        bytes32 id = _ask(requester, p);
        bytes memory out = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, out, 1000, 0x1);
        hub.settle(_bundle(_wrap(_report(r, out, _proofs()), keccak256("m1 tier 1")), _firstF1()));
        assertEq(uint8(hub.requestOf(id).status), uint8(InferenceHub.Status.Settled));
        assertTrue(hub.isFinal(id));
    }

    function _expectOverTrace(uint32 steps, uint32 units) internal {
        Ctx memory c = _receiptOf(steps, units);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnitsOverTrace.selector, c.id));
        _settleT3(c);
    }
}

/// @dev The opt-out: the fixture does not override `_stepsPerUnit()`, so its specification reports zero and the same
/// over-unit receipt settles. Kills V22.M1.guard_off (the `spu != 0` guard to `true`: the zero divisor would revert).
contract M1OffTest is M1Fixture {
    function test_with_the_specification_at_zero_the_same_over_unit_receipt_settles() public {
        assertEq(toySpec.stepsPerUnit(), 0, "the default hook leaves the specification at zero");
        Ctx memory c = _receiptOf(8, 7); // 7 units over 8 steps: the fixture's pre-M1 charge, more than 1/4 buys
        _settleT3(c);
        assertEq(t3.statusOf(c.id), t3.STATUS_LIVE());
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled));
    }
}

/// @dev Tier 3D: the deferred profile's leaf carries the same `steps`, so M1 bounds its units the same way.
contract M1DeferredTest is M1Fixture {
    bytes32 internal constant DEFERRED = keccak256("m1 deferred spec");

    function _stepsPerUnit() internal pure override returns (uint256) {
        return 4;
    }

    function _deferredSpecId() internal pure override returns (bytes32) {
        return DEFERRED;
    }

    function test_a_deferred_receipt_is_bounded_by_its_leafs_steps() public {
        Ctx memory c = _deferredReceiptOf(8, 2);
        _settleT3(c);
        assertEq(t3.statusOf(c.id), t3.STATUS_LIVE());
        Ctx memory over = _deferredReceiptOf(8, 3);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnitsOverTrace.selector, over.id));
        _settleT3(over);
    }
}

/// @dev The QVM specifications bind units to steps: one unit per 1000 executed steps (METERED-TRACE-NOTE §5).
/// Kills V22.M1.qvm_v1_constant and V22.M1.qvm_v2_constant (each constant to 999).
contract M1QvmSpecTest is Test {
    function test_the_qvm_specifications_buy_a_thousand_steps_per_unit() public {
        assertEq(new QvmTraceSpec().stepsPerUnit(), 1000);
        assertEq(new Qvm2TraceSpec().stepsPerUnit(), 1000);
    }
}
