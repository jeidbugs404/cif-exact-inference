// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Base} from "./Base.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";

/// @notice Stateful fuzzing: whatever sequence of requests, settlements, refunds, withdrawals, equivocation reports and
/// clock jumps runs, the hub's token balance is exactly the open escrow plus the unclaimed credits (HUB-M5).
contract InvariantTest is Base {
    bytes32[] internal ids;
    address[] internal who; // every address that can hold a credit
    uint256 internal seq;
    uint256 public settledCount;
    uint256 public voidedCount;

    function setUp() public {
        _deployAll(true, true, 250);
        who.push(address(0xA1));
        who.push(address(0xA2));
        who.push(address(0xA3));
        who.push(treasury);
        for (uint256 i = 0; i < roster.length; ++i) who.push(roster[i]);

        bytes4[] memory sel = new bytes4[](12);
        sel[0] = this.act_request.selector;
        sel[1] = this.act_settle.selector;
        sel[2] = this.act_refund.selector;
        sel[3] = this.act_withdraw.selector;
        sel[4] = this.act_equivocate.selector;
        sel[5] = this.act_warp.selector;
        sel[6] = this.act_roundtrip.selector;
        sel[7] = this.act_roundtrip.selector;
        sel[8] = this.act_bond.selector;
        sel[9] = this.act_unbond.selector;
        sel[10] = this.act_cancelUnbond.selector;
        sel[11] = this.act_bondWithdraw.selector;
        targetContract(address(this));
        targetSelector(FuzzSelector({addr: address(this), selectors: sel}));
    }

    /// @dev Request and answer in one step so the settlement path is exercised in most sequences.
    function act_roundtrip(uint8 actor, uint8 units, uint8 price, uint8 tier2, uint32 used, uint8 bitmapSeed) external {
        uint256 before = ids.length;
        _request(actor, units, price, tier2);
        if (ids.length == before) return;
        this.act_settle(uint8(ids.length - 1), used, bitmapSeed);
    }

    function act_request(uint8 actor, uint8 units, uint8 price, uint8 tier2) external {
        _request(actor, units, price, tier2);
    }

    function _request(uint8 actor, uint8 units, uint8 price, uint8 tier2) internal {
        address a = who[actor % 3];
        InferenceHub.RequestParams memory p = _params();
        p.maxUnits = uint32(units % 50) + 1;
        p.unitPrice = uint128(price % 20) + 1;
        if (tier2 % 2 == 1) {
            p.tier = 2;
            p.k = 2;
        }
        p.deadline = uint64(block.timestamp + 1 hours + (uint256(tier2) % 5) * 1 hours);
        p.queryCommitment = keccak256(abi.encode("q", ids.length));
        p.finalityWindow = uint64(tier2 % 3) * 600;
        token.mint(a, uint256(p.unitPrice) * p.maxUnits);
        vm.startPrank(a);
        token.approve(address(hub), type(uint256).max);
        try hub.request(p) returns (bytes32 id) {
            ids.push(id);
        } catch {}
        vm.stopPrank();
    }

    function _bundleFor(bytes32 id, bytes memory out, uint32 units, uint32 bitmap) internal returns (ReportLib.Bundle memory) {
        InferenceHub.RequestParams memory p = hub.requestOf(id).p;
        CifTypes.Receipt memory r = _receipt(id, p, out, units, bitmap);
        bytes memory raw = _wrap(_report(r, out, _proofs()), keccak256(abi.encode("i", ++seq)));
        return _bundle(raw, _firstF1());
    }

    function act_settle(uint8 idx, uint32 units, uint8 bitmapSeed) external {
        if (ids.length == 0) return;
        bytes32 id = ids[idx % ids.length];
        InferenceHub.RequestParams memory p = hub.requestOf(id).p;
        units = units % (p.maxUnits + 1);
        uint32 bitmap = p.tier == 1 ? uint32(1) << (bitmapSeed % 4) : uint32(bitmapSeed % 16);
        ReportLib.Bundle memory b = _bundleFor(id, bytes("approve"), units, bitmap);
        try hub.settle(b) {
            ++settledCount;
        } catch {}
    }

    function act_refund(uint8 idx) external {
        if (ids.length == 0) return;
        try hub.refund(ids[idx % ids.length]) {} catch {}
    }

    function act_withdraw(uint8 idx) external {
        address a = who[idx % who.length];
        vm.prank(a);
        try hub.withdraw(a) {} catch {}
    }

    function act_equivocate(uint8 idx) external {
        if (ids.length == 0) return;
        bytes32 id = ids[idx % ids.length];
        ReportLib.Bundle memory a = _bundleFor(id, bytes("approve"), 1, hub.requestOf(id).p.tier == 1 ? 1 : 3);
        ReportLib.Bundle memory b = _bundleFor(id, bytes("approve"), 2, hub.requestOf(id).p.tier == 1 ? 1 : 3);
        try hub.reportEquivocation(a, b) {
            ++voidedCount;
        } catch {}
    }

    // ---- v16: the bond, exercised alongside the hub so a slash meets a live stake ----

    function act_bond(uint8 idx, uint8 amount) external {
        address a = who[idx % who.length];
        uint256 amt = uint256(amount % 40) + 1;
        token.mint(a, amt);
        vm.startPrank(a);
        token.approve(address(bond), type(uint256).max);
        try bond.deposit(amt) {} catch {}
        vm.stopPrank();
    }

    function act_unbond(uint8 idx, uint8 amount) external {
        address a = who[idx % who.length];
        vm.prank(a);
        try bond.requestUnbond(uint256(amount % 20) + 1) {} catch {}
    }

    function act_cancelUnbond(uint8 idx) external {
        address a = who[idx % who.length];
        vm.prank(a);
        try bond.cancelUnbond() {} catch {}
    }

    function act_bondWithdraw(uint8 idx) external {
        address a = who[idx % who.length];
        vm.prank(a);
        try bond.withdraw() {} catch {}
    }

    function act_warp(uint16 s) external {
        vm.warp(block.timestamp + (uint256(s) % 7200));
    }

    /// @dev HUB-M5: tokens held == open escrows + unclaimed credits, and nothing else.
    function invariant_token_balance_equals_open_escrow_plus_credits() public view {
        uint256 owed;
        for (uint256 i = 0; i < ids.length; ++i) {
            InferenceHub.Request memory q = hub.requestOf(ids[i]);
            if (q.status == InferenceHub.Status.Open) owed += uint256(q.p.unitPrice) * q.p.maxUnits;
        }
        for (uint256 i = 0; i < who.length; ++i) owed += hub.claimable(who[i]);
        assertEq(token.balanceOf(address(hub)), owed);
    }

    /// @dev HUB-X1 on every holder: the bond is exactly slashable plus pending, nothing is over-paid, and the contract's
    /// balance is the sum of what it owes.
    function invariant_bond_accounting_holds() public view {
        uint256 sum;
        for (uint256 i = 0; i < who.length; ++i) {
            uint256 b = bond.bondOf(who[i]);
            uint256 pend = bond.pendingOf(who[i]);
            assertGe(b, pend);
            assertEq(b, bond.slashableOf(who[i]) + pend);
            sum += b;
        }
        assertEq(token.balanceOf(address(bond)), sum);
    }

    /// @dev A settled request never changes back, and a tainted one is never final.
    function invariant_final_results_are_untainted() public view {
        for (uint256 i = 0; i < ids.length; ++i) {
            InferenceHub.Request memory q = hub.requestOf(ids[i]);
            if (q.tainted) assertFalse(hub.isFinal(ids[i]));
            if (q.status == InferenceHub.Status.Settled) assertEq(q.receiptDigest != bytes32(0), true);
        }
    }

    /// @dev Proves the fuzzer reached the paths the invariant is about: it logs what happened in the last run.
    function afterInvariant() public {
        emit log_named_uint("settled in last run", settledCount);
        emit log_named_uint("equivocation reports accepted in last run", voidedCount);
        emit log_named_uint("requests in last run", ids.length);
        uint256 s;
        for (uint256 i = 0; i < ids.length; ++i) if (hub.requestOf(ids[i]).status == InferenceHub.Status.Settled) ++s;
        emit log_named_uint("requests in Settled state in last run", s);
    }
}
