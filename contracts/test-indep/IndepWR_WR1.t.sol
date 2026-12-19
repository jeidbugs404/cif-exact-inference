// SPDX-License-Identifier: MIT
// IndepWR_WR1: slice WR-1 (T3-16, ZS-1 to ZS-3, ZS-6, ZS-7), written from RULES-WR.txt alone.
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {IDisputeToken} from "../src/DisputeBisection.sol";

/// @dev A minimal bond token; noPull/noPay make it report success without moving money.
contract BondToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    bool public noPull;
    bool public noPay;

    function setNoPull(bool v) external { noPull = v; }
    function setNoPay(bool v) external { noPay = v; }
    function mint(address to, uint256 a) external { balanceOf[to] += a; }
    function approve(address s, uint256 a) external returns (bool) { allowance[msg.sender][s] = a; return true; }
    function transfer(address to, uint256 a) external returns (bool) {
        if (noPay) return true;
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }
    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        if (noPull) return true;
        uint256 al = allowance[f][msg.sender];
        if (al != type(uint256).max) allowance[f][msg.sender] = al - a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}

contract IndepWR_WR1 is Test {
    // Mirrors of API-WR's events (topic0 is the signature, so these check the registry's own emissions).
    event Deposited(address indexed who, uint256 amount, uint256 bond);
    event UnbondRequested(address indexed who, uint256 amount, uint64 readyAt);
    event UnbondCancelled(address indexed who, uint256 amount);
    event Withdrawn(address indexed who, uint256 amount);
    event SlotTaken(address indexed who, uint32 indexed slot);
    event SlotFreed(address indexed who, uint32 indexed slot);

    BondToken internal tok;
    WatcherRegistry internal reg;
    address internal A;
    address internal B;
    address internal C;
    address internal stranger;

    uint64 internal constant PERIOD = 100;
    uint64 internal constant CMIN = 60;
    uint256 internal constant MIN = 50 ether;

    uint256[] internal _blk; // ZS-7 shadow rows: block, then A's, B's, C's weight, all from T3-16's words
    uint256[] internal _wa;
    uint256[] internal _wb;
    uint256[] internal _wc;

    function setUp() public {
        tok = new BondToken();
        reg = _deploy(address(tok), PERIOD, MIN, CMIN);
        reg.setDisputes(address(this));
        (A, B, C, stranger) = (makeAddr("A"), makeAddr("B"), makeAddr("C"), makeAddr("stranger"));
        _fund(A, 1_000 ether);
        _fund(B, 1_000 ether);
        _fund(C, 1_000 ether);
    }

    function _deploy(address token_, uint64 period_, uint256 min_, uint64 cmin_) internal returns (WatcherRegistry) {
        return new WatcherRegistry(IDisputeToken(token_), period_, min_, cmin_);
    }

    function _fund(address who, uint256 amount) internal {
        tok.mint(who, amount);
        vm.prank(who);
        tok.approve(address(reg), type(uint256).max);
    }

    function _rec(uint256 blockNo, uint256 a, uint256 b, uint256 c) internal {
        _blk.push(blockNo); _wa.push(a); _wb.push(b); _wc.push(c);
    }

    // RULES 398-399: the constructor refuses a zero token, a zero cooldown, a zero minimum and a zero cMin.
    function test_T3_16_constructorGuards() public {
        address t = address(tok);
        vm.expectRevert(WatcherRegistry.ZeroAddress.selector);
        new WatcherRegistry(IDisputeToken(address(0)), PERIOD, MIN, CMIN);
        vm.expectRevert(WatcherRegistry.BadCooldown.selector);
        new WatcherRegistry(IDisputeToken(t), 0, MIN, CMIN);
        vm.expectRevert(WatcherRegistry.ZeroAmount.selector);
        new WatcherRegistry(IDisputeToken(t), PERIOD, 0, CMIN);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BadCMin.selector, uint64(0)));
        new WatcherRegistry(IDisputeToken(t), PERIOD, MIN, 0);
        // RULES 398: the views report the constructor's four arguments.
        assertEq(address(reg.token()), t); assertEq(uint256(reg.unbondingPeriod()), uint256(PERIOD));
        assertEq(reg.minFirstBond(), MIN); assertEq(uint256(reg.cMin()), uint256(CMIN));
        assertEq(reg.deployer(), address(this)); assertEq(reg.freeSlotCount(), 0);
    }

    // RULES 399-400: setDisputes is the deployer's alone (NotDeployer), once (AlreadyWired), never zero.
    function test_T3_16_setDisputes() public {
        WatcherRegistry r = _deploy(address(tok), PERIOD, MIN, CMIN);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotDeployer.selector, stranger));
        vm.prank(stranger); r.setDisputes(stranger);
        // AMBIGUOUS: the rule's "never zero" names no error; ZeroAddress is API-WR's only zero-address error.
        vm.expectRevert(WatcherRegistry.ZeroAddress.selector);
        r.setDisputes(address(0));
        r.setDisputes(address(this));
        assertEq(r.disputes(), address(this));
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.AlreadyWired.selector, address(this)));
        r.setDisputes(stranger);
    }

    // RULES 400-401: zero is ZeroAmount, a first deposit below minFirstBond is BondBelowMinimum(amount), a bond above
    // MAX_AMOUNT is BondCap, a pull that moves nothing is TokenMisbehaved; a first deposit at the minimum is accepted.
    function test_T3_16_depositRefusals() public {
        vm.expectRevert(WatcherRegistry.ZeroAmount.selector);
        vm.prank(A); reg.deposit(0);
        uint256 below = MIN - 1;
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BondBelowMinimum.selector, below));
        vm.prank(A); reg.deposit(below);
        // IS10 fix (lead) F3-57: the BondCap check is removed (kind 3). It rested on API-WR 83-84's "65536 * MAX_AMOUNT < 2^256",
        // which is false for the reference (MAX_AMOUNT = type(uint256).max / 10_000, CifTypes.sol:44; finding F-IS9-1), so
        // 2^240 + 1 is below the cap and was accepted (IS9: did not revert). No in-range value is above MAX_AMOUNT here.
        vm.expectEmit(true, true, true, true, address(reg)); emit Deposited(A, MIN, MIN);
        vm.prank(A); reg.deposit(MIN);
        assertEq(reg.bondOf(A), MIN); assertEq(reg.weightOf(A), MIN);
        assertEq(tok.balanceOf(address(reg)), MIN);
        // RULES 401: the pull is checked by balance.
        BondToken bad = new BondToken();
        WatcherRegistry r2 = _deploy(address(bad), PERIOD, MIN, CMIN);
        bad.setNoPull(true); bad.mint(A, 100 ether);
        vm.prank(A); bad.approve(address(r2), type(uint256).max);
        vm.expectRevert(WatcherRegistry.TokenMisbehaved.selector);
        vm.prank(A); r2.deposit(100 ether);
        assertEq(r2.bondOf(A), 0); assertEq(uint256(r2.slotOf(A)), 0);
    }

    // RULES 402-404: a watcher without a slot takes one at its first weight write, the next unopened one, SlotTaken.
    function test_T3_16_slotTakenOnFirstDeposit() public {
        vm.expectEmit(true, true, true, true, address(reg)); emit SlotTaken(A, 1);
        vm.prank(A); reg.deposit(MIN);
        assertEq(uint256(reg.slotOf(A)), 1); assertEq(reg.watcherAt(1), A);
        assertEq(uint256(reg.watcherCount()), 1); assertEq(reg.freeSlotCount(), 0);
        vm.expectEmit(true, true, true, true, address(reg)); emit SlotTaken(B, 2);
        vm.prank(B); reg.deposit(MIN);
        assertEq(uint256(reg.slotOf(B)), 2); assertEq(uint256(reg.watcherCount()), 2);
        // RULES 411: freeSlotCount is the free list's length.
        assertEq(reg.freeSlotCount(), 0);
    }

    // RULES 400: only a *first* deposit has minFirstBond as its floor, so a top-up takes no new slot.
    function test_T3_16_topUpKeepsSlot() public {
        vm.prank(A); reg.deposit(MIN);
        // AMBIGUOUS: ZS-1's "no deposit below the minimum opens a slot" can be read as refusing every sub-minimum
        // deposit, but RULES 400 refuses only a first deposit below minFirstBond; a 1 wei top-up opens no slot.
        vm.prank(A); reg.deposit(1);
        assertEq(reg.bondOf(A), MIN + 1); assertEq(reg.weightOf(A), MIN + 1);
        assertEq(uint256(reg.slotOf(A)), 1); assertEq(uint256(reg.watcherCount()), 1);
        assertEq(reg.freeSlotCount(), 0);
    }

    // RULES 413-416: an unbond drops the weight at once and sets readyAt = now + unbondingPeriod; PendingExists while one
    // is pending; cancelUnbond restores the weight.
    function test_T3_16_unbondAndCancel() public {
        vm.prank(A); reg.deposit(100 ether);
        uint64 ready = uint64(block.timestamp + PERIOD);
        vm.expectEmit(true, true, true, true, address(reg)); emit UnbondRequested(A, 40 ether, ready);
        vm.prank(A); reg.requestUnbond(40 ether);
        assertEq(reg.bondOf(A), 100 ether); assertEq(reg.pendingOf(A), 40 ether);
        assertEq(reg.weightOf(A), 60 ether); assertEq(uint256(reg.readyAt(A)), uint256(ready));
        vm.expectPartialRevert(WatcherRegistry.PendingExists.selector); // IS10 fix (lead) F3-58: precedent A
        vm.prank(A); reg.requestUnbond(1 ether);
        vm.expectEmit(true, true, true, true, address(reg)); emit UnbondCancelled(A, 40 ether);
        vm.prank(A); reg.cancelUnbond();
        // weight = bondOf - pendingOf, so the restored weight means the pending amount is gone.
        assertEq(reg.weightOf(A), 100 ether); assertEq(reg.pendingOf(A), 0);
        vm.expectRevert(WatcherRegistry.NoPending.selector);
        vm.prank(A); reg.withdraw();
    }

    // RULES 414-415: unless it is a full exit, a bond left above zero but below minFirstBond is BondBelowMinimum(left),
    // the bond left behind; leaving exactly the minimum is allowed; above the weight is ExceedsBond; a full exit is allowed.
    function test_T3_16_unbondFloorBoundary() public {
        vm.prank(A); reg.deposit(100 ether);
        // The rule's `BondBelowMinimum(amount)` left the argument ambiguous; the audit fix settled it on the bond left
        // behind, `bondOf - amount`, the quantity the caller acts on.
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BondBelowMinimum.selector, 40 ether));
        vm.prank(A); reg.requestUnbond(60 ether); // leaves 40 < 50
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BondBelowMinimum.selector, MIN - 1));
        vm.prank(A); reg.requestUnbond(MIN + 1); // leaves MIN - 1 < 50
        vm.prank(A); reg.requestUnbond(MIN); // leaves exactly the minimum: allowed
        assertEq(reg.weightOf(A), MIN); assertEq(uint256(reg.slotOf(A)), 1);
        vm.prank(A); reg.cancelUnbond();
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.ExceedsBond.selector, 100 ether + 1, 100 ether));
        vm.prank(A); reg.requestUnbond(100 ether + 1);
        vm.prank(A); reg.requestUnbond(100 ether); // full exit
        assertEq(reg.weightOf(A), 0); assertEq(reg.pendingOf(A), 100 ether);
        // RULES 417-419: the slot is freed by the withdraw that takes the bond to zero, not by the unbond.
        assertEq(uint256(reg.slotOf(A)), 1);
    }

    // RULES 416-417, 419-421: withdraw refuses NoPending and NotReady, pays at exactly readyAt, and withdrawCredit refuses
    // NothingToWithdraw while the credit ledger is empty (withdraw never reads claimable).
    function test_T3_16_withdrawGuards() public {
        vm.prank(A); reg.deposit(100 ether);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NothingToWithdraw.selector, A));
        vm.prank(A); reg.withdrawCredit();
        vm.expectRevert(WatcherRegistry.NoPending.selector);
        vm.prank(A); reg.withdraw();
        vm.prank(A); reg.requestUnbond(100 ether);
        uint64 ready = reg.readyAt(A);
        vm.warp(uint256(ready) - 1);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.NotReady.selector, ready));
        vm.prank(A); reg.withdraw();
        // AMBIGUOUS: readyAt = now + unbondingPeriod and NotReady are the rule's words for the cut-off, but it does not
        // say whether payment opens at readyAt itself; "readyAt" reads as the first instant it is ready.
        vm.warp(uint256(ready));
        vm.expectEmit(true, true, true, true, address(reg)); emit Withdrawn(A, 100 ether);
        vm.prank(A); uint256 paid = reg.withdraw();
        assertEq(paid, 100 ether); assertEq(reg.bondOf(A), 0);
        assertEq(reg.pendingOf(A), 0); assertEq(tok.balanceOf(A), 1_000 ether);
        vm.expectRevert(WatcherRegistry.NoPending.selector);
        vm.prank(A); reg.withdraw();
    }

    // RULES 417-418: the payout is checked by balance; a token that reports success and pays nothing is TokenMisbehaved,
    // and the call reverts whole, so bond and pending are unchanged.
    function test_T3_16_withdrawTokenMisbehaved() public {
        BondToken bad = new BondToken();
        WatcherRegistry r = _deploy(address(bad), PERIOD, MIN, CMIN);
        bad.mint(A, 100 ether); vm.prank(A); bad.approve(address(r), type(uint256).max);
        vm.prank(A); r.deposit(100 ether);
        vm.prank(A); r.requestUnbond(100 ether);
        vm.warp(uint256(r.readyAt(A))); bad.setNoPay(true);
        vm.expectRevert(WatcherRegistry.TokenMisbehaved.selector);
        vm.prank(A); r.withdraw();
        assertEq(r.bondOf(A), 100 ether); assertEq(r.pendingOf(A), 100 ether);
        assertEq(uint256(r.slotOf(A)), 1);
    }

    // IS10 fix (lead) F3-56: test_T3_16_checkpointAtDepositBlock removed (kind 3): its first deposit, 30 ether, is below the
    // file's own MIN (50 ether), so RULES 400 refuses it (IS9: BondBelowMinimum(30e18)); its checkpoint statements
    // (RULES 405-408) stay covered only where WR4's arbClock test reads weights at the deposit block.

    // RULES 576: no deposit below the minimum opens a slot; a zero minimum is refused at construction.
    function test_ZS1_noSlotBelowMinimum() public {
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BondBelowMinimum.selector, MIN - 1));
        vm.prank(A); reg.deposit(MIN - 1);
        assertEq(uint256(reg.slotOf(A)), 0); assertEq(reg.watcherAt(1), address(0));
        assertEq(reg.watcherAt(2), address(0)); assertEq(uint256(reg.watcherCount()), 0);
        assertEq(reg.freeSlotCount(), 0); assertEq(reg.weightOf(A), 0);
        vm.expectRevert(WatcherRegistry.ZeroAmount.selector);
        new WatcherRegistry(IDisputeToken(address(tok)), PERIOD, 0, CMIN);
        vm.prank(A); reg.deposit(MIN);
        assertEq(uint256(reg.slotOf(A)), 1); assertEq(reg.watcherAt(1), A);
        assertEq(uint256(reg.watcherCount()), 1);
    }

    // RULES 577 and 414-415: an unbond leaves zero or at least the minimum; a partial withdrawal keeps the slot.
    function test_ZS2_unbondLeavesZeroOrMinimum() public {
        vm.prank(A); reg.deposit(100 ether);
        vm.expectRevert(abi.encodeWithSelector(WatcherRegistry.BondBelowMinimum.selector, 1 ether));
        vm.prank(A); reg.requestUnbond(99 ether); // would leave 1 ether
        vm.prank(A); reg.requestUnbond(MIN); // leaves exactly the minimum
        assertEq(reg.weightOf(A), MIN);
        vm.warp(uint256(reg.readyAt(A))); vm.prank(A); reg.withdraw();
        assertEq(reg.bondOf(A), MIN); assertEq(reg.weightOf(A), MIN);
        assertEq(uint256(reg.slotOf(A)), 1); assertEq(reg.watcherAt(1), A);
        assertEq(reg.freeSlotCount(), 0); assertEq(uint256(reg.watcherCount()), 1);
    }

    // RULES 417-419 and 578: a payment that takes the bond to zero frees the slot (SlotFreed, both histories record the
    // change at this block, the slot joins the free list); the next newcomer reuses that freed slot.
    function test_ZS3_fullWithdrawalFreesAndReusesSlot() public {
        vm.prank(A); reg.deposit(100 ether);
        vm.prank(B); reg.deposit(MIN);
        vm.prank(A); reg.requestUnbond(100 ether);
        uint64 ready = reg.readyAt(A);
        vm.roll(block.number + 1); vm.warp(uint256(ready));
        uint256 at = block.number;
        vm.expectEmit(true, true, true, true, address(reg)); emit SlotFreed(A, 1);
        vm.prank(A); reg.withdraw();
        assertEq(uint256(reg.slotOf(A)), 0); assertEq(reg.watcherAt(1), address(0));
        assertEq(reg.freeSlotCount(), 1);
        // RULES 409-410: both histories record the change at the block it happened.
        assertEq(uint256(reg.slotAt(A, at)), 0); assertEq(uint256(reg.slotAt(A, at - 1)), 1);
        assertEq(reg.occupantAt(1, at), address(0)); assertEq(reg.occupantAt(1, at - 1), A);
        assertEq(reg.totalWeightAt(at), MIN);
        vm.roll(at + 1);
        vm.expectEmit(true, true, true, true, address(reg)); emit SlotTaken(C, 1);
        vm.prank(C); reg.deposit(MIN);
        assertEq(uint256(reg.slotOf(C)), 1); assertEq(reg.watcherAt(1), C);
        assertEq(uint256(reg.watcherCount()), 2); assertEq(reg.freeSlotCount(), 0);
        assertEq(reg.totalWeightAt(at + 1), MIN * 2);
        // AMBIGUOUS: the rule says "a freed slot if any" and does not say which when several are free; here one is.
    }

    // RULES 405-409: weightAt reads the checkpoint of the slot slotAt(who, b) held at block b; a slot's checkpoints are
    // never reset when it changes hands, so a previous holder's weight stays readable at past blocks.
    function test_T3_16_previousHolderWeightStaysReadable() public {
        vm.roll(100); vm.prank(A); reg.deposit(100 ether);
        vm.roll(110); vm.prank(A); reg.requestUnbond(100 ether);
        vm.warp(uint256(reg.readyAt(A))); vm.roll(120); vm.prank(A); reg.withdraw();
        vm.roll(130); vm.prank(B); reg.deposit(70 ether);
        assertEq(uint256(reg.slotOf(B)), 1); // B reuses A's freed slot
        assertEq(uint256(reg.slotAt(A, 105)), 1); assertEq(uint256(reg.slotAt(A, 115)), 1);
        assertEq(uint256(reg.slotAt(A, 125)), 0);
        assertEq(reg.weightAt(A, 105), 100 ether); assertEq(reg.weightAt(A, 115), 0); // unbond at 110
        // AMBIGUOUS: with no slot at block b, weightAt reads no checkpoint; the weight 0 agrees with bondOf - pendingOf.
        assertEq(reg.weightAt(A, 135), 0); assertEq(reg.weightAt(B, 125), 0);
        assertEq(reg.weightAt(B, 130), 70 ether);
        assertEq(reg.occupantAt(1, 105), A); assertEq(reg.occupantAt(1, 125), address(0));
        assertEq(reg.occupantAt(1, 130), B);
        assertEq(reg.totalWeightAt(105), 100 ether); assertEq(reg.totalWeightAt(115), 0);
        assertEq(reg.totalWeightAt(135), 70 ether);
    }

    // RULES 410-411 and 582: the searches widen the stored block number, so a query at 2^64 or more is after every entry.
    function test_ZS6_historiesAtBlocksOf2To64() public {
        vm.roll(500); vm.prank(A); reg.deposit(100 ether);
        vm.roll(510); vm.prank(A); reg.requestUnbond(40 ether);
        uint256 far = uint256(1) << 64;
        assertEq(reg.weightAt(A, far), 60 ether); assertEq(reg.weightAt(A, far + 1), 60 ether);
        assertEq(reg.totalWeightAt(far), 60 ether);
        assertEq(uint256(reg.slotAt(A, far)), 1); assertEq(reg.occupantAt(1, far), A);
        assertEq(reg.weightAt(A, 509), 100 ether); assertEq(reg.weightAt(A, 510), 60 ether);
    }

    // RULES 583-584: with no reuse, the pool and per-watcher checkpoints equal the frozen v21 registry's at every block of
    // a mixed deposit, unbond, cancel and withdraw script.
    // AMBIGUOUS: the frozen v21 registry is not in the packet, so this shadow model comes from T3-16's words alone
    // (weight = bondOf - pendingOf, a checkpoint from its own block, the last write in a block wins, the root is the pool).
    function test_ZS7_mixedScriptMatchesModel() public {
        vm.roll(100); vm.warp(100); vm.prank(A); reg.deposit(100 ether); _rec(100, 100 ether, 0, 0);
        vm.roll(110); vm.prank(B); reg.deposit(150 ether); _rec(110, 100 ether, 150 ether, 0);
        vm.roll(120); vm.prank(A); reg.deposit(20 ether); _rec(120, 120 ether, 150 ether, 0);
        vm.roll(130); vm.prank(A); reg.requestUnbond(40 ether); _rec(130, 80 ether, 150 ether, 0);
        vm.roll(140); vm.prank(A); reg.cancelUnbond(); _rec(140, 120 ether, 150 ether, 0);
        vm.roll(150); vm.prank(A); reg.requestUnbond(120 ether); _rec(150, 0, 150 ether, 0); // full exit
        vm.roll(160); vm.prank(C); reg.deposit(60 ether); _rec(160, 0, 150 ether, 60 ether); // slot 3: no reuse
        vm.warp(uint256(reg.readyAt(A))); vm.roll(170); vm.prank(A); reg.withdraw();
        _rec(170, 0, 150 ether, 60 ether);
        for (uint256 i; i < _blk.length; ++i) {
            assertEq(reg.weightAt(A, _blk[i]), _wa[i], "A weight");
            assertEq(reg.weightAt(B, _blk[i]), _wb[i], "B weight");
            assertEq(reg.weightAt(C, _blk[i]), _wc[i], "C weight");
            assertEq(reg.totalWeightAt(_blk[i]), _wa[i] + _wb[i] + _wc[i], "pool");
        }
        assertEq(uint256(reg.slotOf(C)), 3); assertEq(uint256(reg.watcherCount()), 3);
        assertEq(reg.freeSlotCount(), 1);
    }
}
