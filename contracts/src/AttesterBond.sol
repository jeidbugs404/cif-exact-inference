// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {CifTypes} from "./CifTypes.sol";

/// @title AttesterBond: the stake an attester puts behind the receipts it signs.
/// @notice An attester deposits the payment token. A slasher named at deployment (the inference hub, the anchor-set
/// registry) may seize the free part of the bond of an address it has proved signed two conflicting things: what is
/// neither reserved nor pending. The one `reserver` (tier 3's dispute contract, v20 D1) reserves free stake for one
/// receipt; reserved stake is never taken by a generic slash and never withdrawn, and only `discharge` (pay it out) or
/// `releaseReservation` ends it, exactly once. Money that its owner has asked to withdraw is NOT slashable from the
/// moment it is asked for, and becomes withdrawable after `unbondingPeriod`; that is the price of the cooldown, stated
/// plainly: it is not coverage. A hold or a lock (`hold`, `lockUntil`; no contract in this release places a hold since
/// v20, and under a nonzero floor the anchor-set registry locks the members of each set it accepts and of each roster
/// it hands over from, r45 and r69) blocks withdrawal but makes no pending money slashable. A new reservation, and an
/// unbond request while the address has any live reservation, must leave it `liveFreeFloor` of free stake (v20.1 D12),
/// so while a reservation is live the equivocation slash finds at least that much unless a slash already took it. No
/// account's bond exceeds `CifTypes.MAX_AMOUNT` (v20.1 D11), so no amount derived from it can overflow.
/// @dev No owner, no upgrade and no pause **after the slasher set is frozen**. Until then the deployer writes that set
/// once, and names one `reserver`, while no money is at stake: `deposit` refuses until `freezeSlashers` has been called,
/// and after that no address can be added or removed. A named slasher can seize any address's free bond — what is neither
/// pending nor reserved — so the deployer is trusted to name only the protocol contracts that prove a fault; that trust is
/// stated in SPEC Section 9. The token is assumed to be a plain ERC-20 that returns true (or nothing) on transfer; a
/// fee-on-transfer or rebasing token is out of scope, as in the hub.
interface IToken {
    function balanceOf(address who) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

contract AttesterBond {
    uint64 public immutable unbondingPeriod;
    IToken public immutable token;
    address public immutable deployer;
    bool public slashersFrozen;
    mapping(address => bool) public isSlasher;
    /// @dev The one contract that may reserve stake per receipt (v20 D1, `ReceiptDispute`), set once before the freeze.
    /// It is not a slasher: it cannot take stake beyond `discharge` of the exact reservation it placed.
    address public reserver;
    /// @dev The free stake a new reservation or unbond request must leave while the address has a live reservation
    /// (v20.1 D12), a deployment parameter: zero turns the floor off, and any floor is only as large as the deployer sets.
    uint256 public immutable liveFreeFloor;

    /// @dev Total the address holds here, slashable plus pending.
    mapping(address => uint256) public bondOf;
    /// @dev Asked to withdraw, therefore not slashable until it is paid out or the request is cancelled.
    mapping(address => uint256) public pendingOf;
    mapping(address => uint64) public readyAt;
    /// @dev Holds a slasher placed on the address (v17): while not zero, nothing leaves. No contract in this release places
    /// one since v20 D1; kept for other slashers.
    mapping(address => uint256) public holdsOf;
    /// @dev Until this time nothing leaves (v18.1). It only ever moves later, and ends by itself. Under a nonzero floor
    /// the anchor-set registry sets it for each member of a set it accepts, until the set expires (r45), and for each
    /// member of a roster that hands over, until `EVIDENCE_WINDOW` after the hand-over (r69); the hub has not set it
    /// since v20 D1.
    mapping(address => uint64) public lockedUntil;
    /// @dev The part of `holdsOf[who]` each slasher placed (`holdsBy[slasher][who]`): a slasher releases only its own.
    mapping(address => mapping(address => uint256)) public holdsBy;
    /// @dev A receipt's liability `L` (v20 D1): one reservation per request id, live, discharged or released exactly once.
    struct Reservation {
        address who;
        uint256 amount;
        uint8 status; // 0 = none, 1 = live, 2 = discharged, 3 = released
    }
    mapping(bytes32 => Reservation) private _reservations;
    /// @dev Stake promised to live reservations: never slashable by a generic `slash`, never withdrawable.
    mapping(address => uint256) public reservedOf;

    /// @notice The proved offences a bond has already answered for, keyed by the caller as `keccak256(request, signer)`.
    /// @dev V20-O4: without this record a repeat report on the same fault took whatever had been deposited since. One
    /// key answers one fault; an offence reported while nothing was slashable is deliberately left open, so evidence
    /// keeps its force once a reservation discharges or a lock expires.
    mapping(bytes32 => bool) public offenceSettled;

    uint8 public constant RESERVATION_LIVE = 1;
    uint8 public constant RESERVATION_DISCHARGED = 2;
    uint8 public constant RESERVATION_RELEASED = 3;

    event Deposited(address indexed who, uint256 amount, uint256 bond);
    event UnbondRequested(address indexed who, uint256 amount, uint64 readyAt);
    event UnbondCancelled(address indexed who, uint256 amount);
    event Withdrawn(address indexed who, address to, uint256 amount);
    event Slashed(address indexed who, address indexed beneficiary, uint256 amount);
    event OffenceSettled(bytes32 indexed requestId, address indexed who, uint256 free);
    event HoldPlaced(address indexed who, address indexed by, uint256 holds);
    event HoldReleased(address indexed who, address indexed by, uint256 holds);
    event LockExtended(address indexed who, address indexed by, uint64 until);
    event Reserved(bytes32 indexed id, address indexed who, uint256 amount);
    event Discharged(bytes32 indexed id, address indexed who, uint256 amount);
    event ReservationReleased(bytes32 indexed id, address indexed who, uint256 amount);

    error NotSlasher(address caller);
    error NotDeployer(address caller);
    error SlashersFrozen();
    error SlashersNotFrozen();
    error AlreadySlasher(address who);
    error ZeroAddress();
    error ZeroAmount();
    error ExceedsSlashable(uint256 asked, uint256 slashable);
    error PendingExists(uint256 amount);
    error NoPending();
    error TokenMisbehaved();
    error NotReady(uint64 readyAt);
    error BadCooldown();
    error NotHeld(address who);
    error OnHold(address who, uint256 holds);
    error StillLocked(address who, uint64 until);
    error NotReserver(address caller);
    error ReserverAlreadySet(address reserver);
    error UnknownReservation(bytes32 id);
    error ReservationClosed(bytes32 id, uint8 status);
    error BadAmounts(uint256 sum, uint256 reserved);
    error BelowReserved(uint256 asked, uint256 free);
    error BelowFreeFloor(address who, uint256 left, uint256 floor);
    error BondCap(address who, uint256 bond, uint256 amount);

    constructor(IToken token_, uint64 unbondingPeriod_, uint256 liveFreeFloor_) {
        if (address(token_) == address(0)) revert ZeroAddress();
        if (unbondingPeriod_ == 0) revert BadCooldown();
        token = token_;
        unbondingPeriod = unbondingPeriod_;
        liveFreeFloor = liveFreeFloor_;
        deployer = msg.sender;
    }

    /// @notice Name a contract that may slash (the hub, the registry). Only the deployer, only before the set is frozen.
    function addSlasher(address who) external {
        if (msg.sender != deployer) revert NotDeployer(msg.sender);
        if (slashersFrozen) revert SlashersFrozen();
        if (who == address(0)) revert ZeroAddress();
        if (isSlasher[who]) revert AlreadySlasher(who);
        isSlasher[who] = true;
    }

    /// @notice Close the slasher set for good. Nothing can be deposited before this has happened.
    function freezeSlashers() external {
        if (msg.sender != deployer) revert NotDeployer(msg.sender);
        if (slashersFrozen) revert SlashersFrozen();
        slashersFrozen = true;
    }

    modifier onlySlasher() {
        if (!isSlasher[msg.sender]) revert NotSlasher(msg.sender);
        _;
    }

    /// @notice Name the one contract that may reserve stake per receipt. Only the deployer, only before the freeze, once.
    function setReserver(address who) external {
        if (msg.sender != deployer) revert NotDeployer(msg.sender);
        if (slashersFrozen) revert SlashersFrozen();
        if (reserver != address(0)) revert ReserverAlreadySet(reserver);
        if (who == address(0)) revert ZeroAddress();
        reserver = who;
    }

    modifier onlyReserver() {
        if (msg.sender != reserver) revert NotReserver(msg.sender);
        _;
    }

    /// @notice The part of `who`'s bond a slasher may take right now: what is neither pending nor reserved (v20 D1).
    /// A hold or a lock still blocks withdrawal, but no longer makes pending money slashable.
    function slashableOf(address who) public view returns (uint256) {
        return bondOf[who] - pendingOf[who] - reservedOf[who];
    }

    /// @notice The free stake `who` must keep after a new unbond request: `liveFreeFloor` while it has a live
    /// reservation or is under a lock (r45), otherwise nothing (v20.1 D12). Under a nonzero floor the registry locks
    /// every member of each anchor set it accepts until the set expires, and every member of a roster that hands over
    /// until `EVIDENCE_WINDOW` after the hand-over (r69), so unbonding cannot drop a member's slashable stake below the
    /// floor while its set governs receipts or while its roster's equivocation evidence can still freeze the registry.
    /// A new reservation always keeps `liveFreeFloor` (`reserve`). A slash ignores both: the floor is what the
    /// equivocation slash takes.
    function requiredFreeFloor(address who) public view returns (uint256) {
        return (reservedOf[who] == 0 && block.timestamp >= lockedUntil[who]) ? 0 : liveFreeFloor;
    }

    /// @notice Promise `amount` of `who`'s free stake to receipt `id` (v20 D1): reserved stake is never slashable by a
    /// generic `slash` and never withdrawable, and only `discharge` or `releaseReservation` ends it, exactly once. The
    /// reservation must leave `liveFreeFloor` free (v20.1 D12), and a zero amount is refused, so `reservedOf(who) > 0`
    /// exactly when `who` has a live reservation.
    function reserve(bytes32 id, address who, uint256 amount) external onlyReserver {
        if (who == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        Reservation storage r = _reservations[id];
        if (r.status != 0) revert ReservationClosed(id, r.status);
        uint256 free = bondOf[who] - pendingOf[who] - reservedOf[who];
        if (free < amount) revert BelowReserved(amount, free);
        if (free - amount < liveFreeFloor) revert BelowFreeFloor(who, free - amount, liveFreeFloor);
        r.who = who;
        r.amount = amount;
        r.status = RESERVATION_LIVE;
        reservedOf[who] += amount;
        emit Reserved(id, who, amount);
    }

    /// @notice End a reservation by paying its liability out, exactly once, and debiting the account by that amount.
    function discharge(bytes32 id, address[] calldata payees, uint256[] calldata amounts) external onlyReserver {
        Reservation storage r = _reservations[id];
        if (r.status != RESERVATION_LIVE) revert ReservationClosed(id, r.status);
        if (payees.length != amounts.length) revert BadAmounts(payees.length, amounts.length);
        uint256 sum;
        for (uint256 i; i < amounts.length; ++i) sum += amounts[i];
        if (sum != r.amount) revert BadAmounts(sum, r.amount);
        r.status = RESERVATION_DISCHARGED;
        address who = r.who;
        reservedOf[who] -= r.amount;
        bondOf[who] -= r.amount;
        for (uint256 i; i < payees.length; ++i) {
            if (payees[i] == address(0)) revert ZeroAddress();
            if (amounts[i] != 0) _push(payees[i], amounts[i]);
        }
        emit Discharged(id, who, r.amount);
    }

    /// @notice End a reservation without paying it: the stake is free again. Exactly once.
    function releaseReservation(bytes32 id) external onlyReserver {
        Reservation storage r = _reservations[id];
        if (r.status != RESERVATION_LIVE) revert ReservationClosed(id, r.status);
        r.status = RESERVATION_RELEASED;
        reservedOf[r.who] -= r.amount;
        emit ReservationReleased(id, r.who, r.amount);
    }

    /// @notice The reservation on `id`: who, how much and whether it is live (1), discharged (2) or released (3).
    function reservationOf(bytes32 id) external view returns (address who, uint256 amount, uint8 status) {
        Reservation storage r = _reservations[id];
        return (r.who, r.amount, r.status);
    }

    /// @notice A slasher opened a dispute against `who`'s work: nothing `who` holds here leaves until the matching
    /// `release`. Holds count, so concurrent disputes each keep their own. Since v20 tier 3 no longer places holds (a
    /// per-receipt reservation does the job); a hold still blocks withdrawal. A hold on an address with no bond is
    /// allowed and does nothing until that address deposits; the slasher must release every hold it places.
    function hold(address who) external onlySlasher {
        holdsBy[msg.sender][who] += 1;
        uint256 holds = holdsOf[who] + 1;
        holdsOf[who] = holds;
        emit HoldPlaced(who, msg.sender, holds);
    }

    /// @notice The dispute behind one of the caller's holds on `who` has been settled. A slasher can release only holds
    /// it placed, so settling one dispute never lifts a hold another slasher keeps (review v17r44 F2).
    function release(address who) external onlySlasher {
        uint256 mine = holdsBy[msg.sender][who];
        if (mine == 0) revert NotHeld(who);
        holdsBy[msg.sender][who] = mine - 1;
        uint256 holds = holdsOf[who] - 1;
        holdsOf[who] = holds;
        emit HoldReleased(who, msg.sender, holds);
    }

    /// @notice Work `who` signed can be challenged until `until`: nothing `who` holds here leaves until then. A lock only
    /// extends (an earlier time changes nothing), so receipts with overlapping windows need no bookkeeping, and it ends by
    /// itself, so nobody has to release it. Since v20 tier 3 no longer places locks (a per-receipt reservation does); the
    /// anchor-set registry does (r45, r69).
    function lockUntil(address who, uint64 until) external onlySlasher {
        if (until <= lockedUntil[who]) return;
        lockedUntil[who] = until;
        emit LockExtended(who, msg.sender, until);
    }

    /// @notice Put stake behind future signatures. The caller must have approved this contract. No bond may exceed
    /// `CifTypes.MAX_AMOUNT` (v20.1 D11); the cap is checked before the pull, so a refused deposit moves no token.
    function deposit(uint256 amount) external {
        if (!slashersFrozen) revert SlashersNotFrozen();
        if (amount == 0) revert ZeroAmount();
        uint256 bond = bondOf[msg.sender];
        if (amount > CifTypes.MAX_AMOUNT - bond) revert BondCap(msg.sender, bond, amount);
        uint256 before = token.balanceOf(address(this));
        _pull(msg.sender, amount);
        if (token.balanceOf(address(this)) - before != amount) revert TokenMisbehaved();
        bondOf[msg.sender] += amount;
        emit Deposited(msg.sender, amount, bondOf[msg.sender]);
    }

    /// @notice Ask to take `amount` out. It stops being slashable now and is withdrawable after the cooldown. While the
    /// caller has a live reservation the request must leave `liveFreeFloor` free (v20.1 D12).
    /// @dev One pending request at a time: cancel it to change the amount or the timer.
    function requestUnbond(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        if (pendingOf[msg.sender] != 0) revert PendingExists(pendingOf[msg.sender]);
        uint256 slashable = slashableOf(msg.sender);
        if (amount > slashable) revert ExceedsSlashable(amount, slashable);
        uint256 floor = requiredFreeFloor(msg.sender);
        if (slashable - amount < floor) revert BelowFreeFloor(msg.sender, slashable - amount, floor);
        pendingOf[msg.sender] = amount;
        readyAt[msg.sender] = uint64(block.timestamp) + unbondingPeriod;
        emit UnbondRequested(msg.sender, amount, readyAt[msg.sender]);
    }

    /// @notice Put the pending amount back under the slasher's reach.
    function cancelUnbond() external {
        uint256 amount = pendingOf[msg.sender];
        if (amount == 0) revert NoPending();
        pendingOf[msg.sender] = 0;
        readyAt[msg.sender] = 0;
        emit UnbondCancelled(msg.sender, amount);
    }

    /// @notice Pay out the pending amount once the cooldown has elapsed.
    function withdraw() external returns (uint256 amount) {
        uint256 pending = pendingOf[msg.sender];
        if (pending == 0) revert NoPending();
        if (holdsOf[msg.sender] != 0) revert OnHold(msg.sender, holdsOf[msg.sender]);
        if (block.timestamp < lockedUntil[msg.sender]) revert StillLocked(msg.sender, lockedUntil[msg.sender]);
        uint64 ready = readyAt[msg.sender];
        if (block.timestamp < ready) revert NotReady(ready);
        // a slash only ever takes from the slashable part, so pending <= bondOf holds; the subtraction below is checked,
        // so a broken invariant reverts loudly instead of silently keeping the difference. Reserved stake (v20 D1) can
        // never be withdrawn: the payout is capped at `bondOf - reservedOf`, and a fully reserved bond pays nothing.
        uint256 cap = bondOf[msg.sender] - reservedOf[msg.sender];
        if (cap == 0) revert BelowReserved(pending, 0);
        amount = pending < cap ? pending : cap;
        pendingOf[msg.sender] = pending - amount;
        if (pendingOf[msg.sender] == 0) readyAt[msg.sender] = 0;
        bondOf[msg.sender] -= amount;
        if (amount != 0) _push(msg.sender, amount);
        emit Withdrawn(msg.sender, msg.sender, amount);
    }

    /// @notice Claim one proved offence against `who` and report what is reachable for it.
    /// @dev The first claim on (request, signer) with a nonzero slashable part settles the offence and returns the
    /// amount; every later claim returns zero, so a later report cannot reach stake deposited after the first
    /// adjudication. A claim with nothing slashable settles nothing (the fault is not consumed). Callers derive the
    /// key from the request and the signer; the bond never interprets it.
    function claimOffence(bytes32 requestId, address who) external onlySlasher returns (uint256 free) {
        free = slashableOf(who);
        if (free == 0) return 0;
        bytes32 offence = keccak256(abi.encode(requestId, who));
        if (offenceSettled[offence]) return 0;
        offenceSettled[offence] = true;
        emit OffenceSettled(requestId, who, free);
    }

    /// @notice Seize up to the slashable part of `who`'s bond and pay it to `beneficiary`.
    /// @return taken the amount actually seized; the caller must not assume it equals `amount`.
    function slash(address who, uint256 amount, address beneficiary)
        external
        onlySlasher
        returns (uint256 taken)
    {
        if (beneficiary == address(0)) revert ZeroAddress();
        uint256 slashable = slashableOf(who);
        taken = amount < slashable ? amount : slashable;
        if (taken == 0) return 0;
        uint256 left = bondOf[who] - taken;
        bondOf[who] = left;
        // only the free part was ever taken, so `left >= pending + reserved`; the clamp is defensive only
        if (pendingOf[who] > left) pendingOf[who] = left;
        _push(beneficiary, taken);
        emit Slashed(who, beneficiary, taken);
    }

    function _pull(address from, uint256 amount) private {
        (bool ok, bytes memory ret) =
            address(token).call(abi.encodeCall(IToken.transferFrom, (from, address(this), amount)));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert TokenMisbehaved();
    }

    function _push(address to, uint256 amount) private {
        (bool ok, bytes memory ret) = address(token).call(abi.encodeCall(IToken.transfer, (to, amount)));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert TokenMisbehaved();
    }
}
