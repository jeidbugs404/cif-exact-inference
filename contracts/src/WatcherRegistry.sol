// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Merkle} from "./Merkle.sol";
import {IDisputeToken} from "./DisputeBisection.sol";
import {CifTypes} from "./CifTypes.sol";
import {VRFV2PlusClient} from "./vrf/VRFV2PlusClient.sol";
import {IVRFCoordinatorV2PlusLite} from "./vrf/IVRFCoordinatorV2PlusLite.sol";

/// @dev The one Arbitrum precompile function the VRF variant reads (`pins/ArbSys.sol`, address 100).
interface IArbSys {
    function arbBlockNumber() external view returns (uint256);
}

/// @title The receipt-dispute views the registry reads for a seat's bounty, and the money call it makes back.
/// @dev A mirror of `ReceiptDispute.Challenge`'s layout: the dispute contract imports this one, so the pair cannot
/// import each other. Only the fields the registry reads are used; the full tuple must match to decode it.
interface IReceiptDisputeView {
    struct Challenge {
        bytes32 requestId;
        bytes32 outputCommitment;
        bytes32 rootDefender;
        address challenger;
        address attester;
        uint256 bond;
        bytes32 rootChallenger;
        uint8 stage;
        bool won;
    }

    function challengeOf(bytes32 claimId) external view returns (Challenge memory);

    function statusOf(bytes32 requestId) external view returns (uint8);

    function seatMoney(bytes32 requestId, uint256 i, bool take) external;
}

/// @title WatcherRegistry: watcher stake and the D14 seat draw (V20-O8, draft R3 items 1-2).
/// @notice Watchers bond the payment token here. The stake is held in a **checkpointed stake-weighted sum tree**: a
/// binary tree of 2^16 leaf slots holds each watcher's weight, and every node keeps a history of `(block, sum)` pairs,
/// so `sumAt(node, B)` answers "what was this subtree's weight as of block B". A draw for a receipt therefore weights
/// only stake that was bonded at or before the receipt's `settleBlock`; stake bonded later, or money asked out
/// (`pendingOf`, which leaves the bond only after the cooldown), has no weight at that block. The tree is append-only
/// in slots: a new watcher takes the next free leaf, and its leaves contribute zero at every earlier block.
///
/// The draw is permissionless (`draw`) and deterministic. **Header mode** (the default) takes its beacon from the
/// `prevRandao` field (EIP-4399) of block `drawBlock = settleBlock + δ`: the caller passes that block's RLP-encoded
/// header, the registry checks that it hashes to `blockhash(drawBlock)` and reads the header's field 13. When
/// `blockhash` no longer reaches the block (its 256-block window), EIP-2935's history contract at `HISTORY` supplies
/// the hash if — and only if — its codehash is the EIP's, which extends the window to `HISTORY_WINDOW` (8191) blocks;
/// a draw block the history contract has not filled keeps the 256-block window. The beacon chain sets `prevRandao`, not
/// the block's builder: it is the RANDAO mix after block `drawBlock - 1`. So whoever builds block `drawBlock` cannot
/// grind it (the block's hash it could), and each beacon proposer before it can only propose or not, one bit each
/// (EIP-4399, "Biasability"). The dispute contract enforces δ >= 2, so at least one proposer's reveal falls after the
/// stake snapshot. This holds on Ethereum L1, whose headers carry the beacon chain's mix; a chain whose headers do not
/// (most rollups) needs another beacon, and a zero field is refused (`NoBeacon`). **VRF mode** (rollups) is chosen once
/// by `setBeacon`: settlement makes one Chainlink VRF v2.5 request, `rawFulfillRandomWords` stores
/// `keccak256(abi.encode(word))` by `drawDeadline = T_c - vrfLead`, and `draw` reads it, ignoring `header`; there is no
/// re-request, and a missing or
/// late word leaves the receipt terminal with no seats. Seat `i` is sampled with the point
/// `keccak256(abi.encode(beacon, requestId, uint256(i), uint256(attempt))) % totalWeight(settleBlock)`, and a watcher
/// already seated for this receipt is rejected, so the result is sampling without replacement weighted by stake as of
/// settlement. Rejection is capped at `MAX_ATTEMPTS` (16): a seat still empty at the cap stays empty and never
/// challenges. `draw` is one-shot (`AlreadyDrawn`), so the seats cannot be re-rolled.
///
/// The commitment phase (R3 item 4) is enforced here for the parts that do not need money: the dispute contract passes
/// `commitDeadline` (T_c) when it opens the watch; a seat posts `commitment = keccak256(abi.encode(seat, requestId,
/// rootChallenger, leaf, salt))` before it. `_paySeat` (called by `claimSeat`, in the win path before T*) checks that
/// the commitment opens to the claim's root and that `leaf` sits in that root, so a seat that committed a root it did
/// not build cannot prove the leaf it committed (R3 CF1: the checkpoint's only job is to block root reuse, not to prove
/// computation). `checkpointIndex` derives `j_i` from the same beacon in `[1, steps)`; with `steps == 1` there is no
/// index and no Merkle check, only the commitment (R3 item 4's last bullet).
///
/// Withdrawal: a drawn watcher cannot withdraw before that receipt's `T*` (`lockedUntil` is the maximum T* of every
/// receipt the watcher is seated in; `requestUnbond` and `withdraw` both refuse while it is in the future). An unbond
/// request drops the watcher's weight at once, so a watcher that leaves before a settlement is not drawn by it.
/// v22 split: a seat's bounty W and `closeWatch`'s pool share are credited to `claimable`, a ledger of their own, and
/// paid by `withdrawCredit`; `withdraw` pays only the bond and `withdrawCredit` only the credit, so the balance always
/// covers Σ `bondOf` + Σ `claimable`.
///
/// Not done, stated: no slashing of watcher stake (R3 pays seats but fines nobody; D14b is out of scope); no refusal of
/// a draw whose largest watcher holds a large share (an open choice, section 3.2); the seat's stake is not locked
/// against a generic slash because the registry has no slasher. `DEPTH = 16` caps the registry at 65,536 watcher
/// slots held at once; `CifTypes.MAX_AMOUNT` caps each bond so the sum over all slots fits a `uint256` (65,536 *
/// MAX_AMOUNT < 2^256).
///
/// Slots (v22, zombie-slot fix; review 2026-11-11, WR-stake F1): a slot is taken on a watcher's first deposit, which
/// must be at least `minFirstBond`, and freed by the `withdraw` that takes its bond to zero; a later new watcher reuses
/// a freed slot before a fresh one is opened. An unbond must leave either nothing or at least `minFirstBond` behind, so
/// a held slot always holds that much capital or is on its way out. Weight checkpoints are never rewritten: a slot's
/// history keeps the leaver's past weight, and the slot also keeps an occupant history, so `_pick` and `weightAt` read
/// who held the slot as of the block they ask about, never the slot's current holder.
contract WatcherRegistry {
    /// @dev Slots are 1-based: leaf `k` in `1 .. SLOTS`; the heap node of leaf `k` is `SLOTS - 1 + k`, and the root is
    /// node 1. `DEPTH = 16` means 65,536 leaves (see `SLOTS`).
    uint8 public constant DEPTH = 16;
    uint256 public constant SLOTS = 65_536;
    /// @dev `blockhash` reaches back 256 blocks (EVM rule) and the header is proved against it, so the draw window is
    /// exactly 256 blocks when the EIP-2935 history contract is not present.
    uint16 public constant DRAW_BLOCKS = 256;
    /// @dev EIP-2935's history contract: a fixed system address, never configurable, so no one can point the late path
    /// at an attacker's hash source. `HISTORY_WINDOW` is its ring size and also the late draw window.
    address public constant HISTORY = 0x0000F90827F1C53a10cb7A02335B175320002935;
    /// @dev keccak256 of EIP-2935's 83-byte runtime (`cast keccak` of `pins/eip2935-runtime.hex`, lead 19:52Z). The
    /// contract is accepted only when its `EXTCODEHASH` equals this: a different contract at the address could answer
    /// with a hash of the caller's choice, and so forge any beacon.
    bytes32 public constant HISTORY_CODEHASH = 0x6e49e66782037c0555897870e29fa5e552daf4719552131a0abce779daec0a5d;
    /// @dev EIP-2935's `HISTORY_SERVE_WINDOW`: `get` reverts outside `[block.number - 8191, block.number - 1]`.
    uint16 public constant HISTORY_WINDOW = 8191;
    /// @dev The Arbitrum precompile that returns the L2 block height (the L1 block height is `block.number` there).
    address public constant ARBSYS = address(100);
    /// @dev The gas kept back from a `requestRandomWords` call besides the request's own budget: under EIP-150 the
    /// callee gets at most 63/64 of `gasleft`, so the guard asks for `requestGas + this` after that discount, and the
    /// margin also covers the request encoding, the try/catch and the `requestId` stores.
    uint256 public constant VRF_GAS_MARGIN = 20_000;
    /// @dev Rejection cap per seat (R3 section 3.2 leaves the value open; 16 is this build's choice).
    uint8 public constant MAX_ATTEMPTS = 16;
    /// @dev The largest number of seats a receipt can carry (the struct's fixed arrays).
    uint8 public constant MAX_K = 3;
    /// @dev `ReceiptDispute.STATUS_INVALID` (v20 D4), the receipt status a seat's bounty needs. Declared here because
    /// the dispute contract imports this one, so the pair cannot import each other.
    uint8 public constant RD_STATUS_INVALID = 3;

    struct Checkpoint {
        uint64 number; // block number of the write
        uint256 sum; // the node's weight from this block on, until the next checkpoint
    }

    /// @dev A slot's holder from block `number` on (zero: the slot is free), until the next entry.
    struct Occupant {
        uint64 number;
        address who;
    }

    /// @dev A watcher's slot from block `number` on (zero: it holds none), until the next entry.
    struct SlotSince {
        uint64 number;
        uint32 slot;
    }

    IDisputeToken public immutable token;
    uint64 public immutable unbondingPeriod;
    /// @notice The smallest first deposit, and the smallest bond an unbond may leave behind (other than none).
    uint256 public immutable minFirstBond;
    address public immutable deployer;
    /// @notice v22 S5 (D1): the least commitment time, in seconds, a draw must leave before T_c. A draw later than
    /// `commitDeadline - cMin` is `DrawTooLate`, so seats are never drawn with no time to commit.
    uint64 public immutable cMin;
    /// @notice The dispute contract that opens watches and pays seats; set once after both are deployed.
    address public disputes;
    /// @dev v22 S4: the header mode's two flags share `disputes`' slot, so `open`'s `onlyDisputes` loads them warm and
    /// a VRF settlement pays no extra cold SLOAD for them. Header mode leaves both false; its deposits pay one cold
    /// SLOAD (the flags' word), which is the closest packing available without rewriting the stake mappings.
    bool public arbClock; // checkpoint keys use ArbSys(100).arbBlockNumber() instead of block.number
    bool public vrfMode; // setBeacon ran: the draw uses a Chainlink VRF v2.5 word, not a header

    mapping(address => uint256) public bondOf;
    mapping(address => uint256) public pendingOf;
    mapping(address => uint64) public readyAt;
    /// @notice v22 split: bounty credits in the payment token: a seat's W it was paid, and `closeWatch`'s pool share
    /// and remainder. A ledger of its own: `withdrawCredit` pays only this and `withdraw` only the bond, and neither
    /// reads the other's mapping. The contract's balance always covers Σ `bondOf` + Σ `claimable` (solvency).
    mapping(address => uint256) public claimable;
    /// @dev The reentrancy lock of the money paths that reach another contract (the dispute contract's `seatMoney`).
    uint256 private _lock = 1;
    /// @notice The latest T* of a receipt this watcher is seated in: nothing leaves before it (R3 item 1).
    mapping(address => uint64) public lockedUntil;
    /// @dev The watcher's current leaf slot, 1-based; 0 while it holds none (never deposited, or fully withdrawn).
    mapping(address => uint32) public slotOf;
    /// @notice The number of slots ever opened (the high-water mark); freed slots are reused before it grows.
    uint32 public watcherCount;
    mapping(uint256 => address) public watcherAt; // leaf slot -> current holder (0 for a free or unused slot)
    mapping(uint256 => Checkpoint[]) private _sums; // heap node -> checkpoint history
    mapping(uint256 => Occupant[]) private _occupants; // leaf slot -> holder history
    mapping(address => SlotSince[]) private _slotHistory; // watcher -> slot history
    uint32[] private _freeSlots; // freed slots, reused last-in first-out

    /// @dev One receipt's watch: the settlement terms, the beacon, the seats and their commitments.
    struct Watch {
        uint64 settleBlock; // the weights are read as of this block
        uint64 drawBlock; // settleBlock + δ; this block's `prevRandao` is the beacon
        uint64 tStar; // the receipt's horizon; the bounty closes here
        uint64 commitDeadline; // T_c: no claim opens before it, no commitment after it
        uint256 bounty; // W per seat
        uint32 steps; // the receipt trace's step count (the checkpoint index range)
        uint8 k; // seats requested
        uint8 filled; // seats actually filled by the draw
        bool drawn; // the beacon and seats are fixed
        bool closed; // `closeWatch` ran (T* passed): no further payout
        address attester; // v22 split: the receipt's attester; `closeWatch`'s remainder is credited here
        bytes32 beacon; // prevRandao of block drawBlock, zero until the draw
        address[3] seats; // seat i -> watcher (zero: empty seat)
        bytes32[3] commitments; // seat i -> commitment (zero: none)
        bool[3] paid; // seat i -> the bounty was paid (once per seat)
        // ---- v22 S4: the VRF variant; zero in header mode ----
        uint256 requestId; // the coordinator's request id; zero when no request was made
        uint64 drawDeadline; // T_c - vrfLead: a word arriving after this block time stores nothing
        bool vrfRequested; // the one request was made (no function re-requests)
    }

    mapping(bytes32 => Watch) private _watches;
    /// @notice `1 + seat index` of `who` in `requestId`'s draw, or 0 when not seated (one storage read for the pay path).
    mapping(bytes32 => mapping(address => uint8)) public seatIndexOf;

    // ---- v22 S4: the beacon variant ----
    /// @dev The VRF parameters. They are read only on VRF paths, which begin after `setBeacon`, so they get slots of
    /// their own; the two flags below are packed with `disputes` instead.
    address public coordinator;
    bytes32 public vrfKeyHash;
    uint16 public vrfConfirmations;
    uint32 public vrfCallbackGas;
    uint32 public vrfRequestGas;
    uint64 public vrfLead; // seconds before T_c by which the word must arrive
    uint256 public subId; // the subscription this registry created and owns
    /// @dev request id -> watch id; one request per receipt, and the callback needs the map to find the watch.
    mapping(uint256 => bytes32) public requestWatch;

    event Deposited(address indexed who, uint256 amount, uint256 bond);
    event UnbondRequested(address indexed who, uint256 amount, uint64 readyAt);
    event UnbondCancelled(address indexed who, uint256 amount);
    event Withdrawn(address indexed who, uint256 amount);
    event WatchOpened(bytes32 indexed requestId, uint64 settleBlock, uint64 drawBlock, uint64 commitDeadline, uint64 tStar);
    event SeatDrawn(bytes32 indexed requestId, uint8 indexed seat, address indexed watcher, uint8 attempts);
    event SeatEmpty(bytes32 indexed requestId, uint8 indexed seat, uint8 attempts);
    event Committed(bytes32 indexed requestId, uint8 indexed seat, bytes32 commitment);
    event SeatPaid(bytes32 indexed requestId, uint8 indexed seat, address indexed watcher, uint256 amount);
    event WatchClosed(bytes32 indexed requestId);

    error ZeroAddress();
    error ZeroAmount();
    error BadCooldown();
    error BadK(uint8 k);
    error BadSteps(uint32 steps);
    error NotDeployer(address caller);
    error AlreadyWired(address disputes);
    error NotDisputes(address caller);
    error Locked(uint64 until);
    error PendingExists(uint256 amount);
    error NoPending();
    error ExceedsBond(uint256 asked, uint256 bond);
    error BelowFree(uint256 asked, uint256 free);
    error NotReady(uint64 readyAt);
    error BondCap(address who, uint256 bond, uint256 amount);
    error TokenMisbehaved();
    error TooManyWatchers();
    error UnknownWatch(bytes32 requestId);
    error WatchExists(bytes32 requestId);
    error AlreadyDrawn(bytes32 requestId);
    error DrawTooEarly(uint64 drawBlock);
    error DrawExpired(uint64 lastBlock);
    error NoBeacon(uint64 drawBlock);
    error BadHeader(uint64 drawBlock);
    error WatchIsClosed(bytes32 requestId);
    error NotSeat(bytes32 requestId, uint8 seat);
    error EmptySeat(bytes32 requestId, uint8 seat);
    error AlreadyCommitted(bytes32 requestId, uint8 seat);
    error CommitClosed(bytes32 requestId, uint64 deadline);
    error ZeroCommitment();
    error NotDrawn(bytes32 requestId);
    error SeatAlreadyPaid(bytes32 requestId, uint8 seat);
    error TooEarly(uint64 tStar);
    /// @notice The bond this call would leave in place is below `minFirstBond`: the deposited amount on `deposit`, and
    /// the bond left behind on `requestUnbond` — the quantity the caller acts on.
    error BondBelowMinimum(uint256 bond);
    /// @notice v22 split: no bounty is payable for this claim now: it was not won, the receipt is not INVALID, T* has
    /// come, the challenger holds no seat, the seat was paid, or the reveal does not open the seat's commitment.
    error SeatNotPayable(bytes32 claimId);
    error NothingToWithdraw(address who);
    /// @notice The reentrancy lock of `claimSeat`, `closeWatch` and `withdrawCredit` is held. The name is not `Locked`:
    /// that one (`Locked(uint64 until)`) is a watcher's stake lock.
    error Reentered();
    /// @notice v22 S4: `rawFulfillRandomWords` was called by an address other than the fixed coordinator.
    error NotCoordinator(address caller);
    /// @notice v22 S4: the settlement cannot leave `requestGas` forwardable to `requestRandomWords` (63/64 rule plus
    /// `VRF_GAS_MARGIN`), so no receipt is settled with a request that could be starved.
    error InsufficientRequestGas();
    /// @notice v22 S4: `setBeacon` ran already.
    error AlreadyBeacon();
    error BadVrfLead(uint64 lead);
    error BadRequestGas(uint32 gas);
    error BadCallbackGas(uint32 gas);
    /// @notice v22 S5 (D1): the draw is later than `cutoff = commitDeadline - cMin`.
    error DrawTooLate(uint64 cutoff);
    error BadCMin(uint64 cMin);

    event SlotTaken(address indexed who, uint32 indexed slot);
    event SlotFreed(address indexed who, uint32 indexed slot);
    /// @notice v22 split: a bounty credit was paid to its owner.
    event CreditWithdrawn(address indexed who, uint256 amount);
    /// @notice v22 S4: the receipt's one VRF request was made.
    event VrfRequested(bytes32 indexed requestId, uint256 indexed vrfRequestId);
    /// @notice v22 S4: no request was made (it was skipped for T_c's lead, or the coordinator's call reverted); the
    /// receipt is terminal with no seats.
    event VrfUnavailable(bytes32 indexed requestId);

    /// @param minFirstBond_ the smallest first deposit and the smallest bond an unbond may leave behind (other than
    /// none); 1 keeps v21's behaviour, where any nonzero deposit takes a slot
    /// @param cMin_ v22 S5: the least commitment time a draw must leave before T_c, in seconds; > 0
    constructor(IDisputeToken token_, uint64 unbondingPeriod_, uint256 minFirstBond_, uint64 cMin_) {
        if (address(token_) == address(0)) revert ZeroAddress();
        if (unbondingPeriod_ == 0) revert BadCooldown();
        if (minFirstBond_ == 0) revert ZeroAmount();
        if (cMin_ == 0) revert BadCMin(cMin_);
        token = token_;
        unbondingPeriod = unbondingPeriod_;
        minFirstBond = minFirstBond_;
        cMin = cMin_;
        deployer = msg.sender;
    }

    modifier onlyDisputes() {
        if (msg.sender != disputes) revert NotDisputes(msg.sender);
        _;
    }

    /// @dev The same pattern as ReceiptDispute's: set before the body, cleared after, so a call that re-enters through
    /// the token or the dispute contract reverts instead of running twice.
    modifier nonReentrant() {
        if (_lock != 1) revert Reentered();
        _lock = 2;
        _;
        _lock = 1;
    }

    /// @notice Name the tier-3 dispute contract. Only the deployer, only once; the dispute contract's constructor is
    /// deployed afterwards and calls `open` and `seatMoney` on the money paths, so a wrong address fails loudly there.
    function setDisputes(address who) external {
        if (msg.sender != deployer) revert NotDeployer(msg.sender);
        if (disputes != address(0)) revert AlreadyWired(disputes);
        if (who == address(0)) revert ZeroAddress();
        disputes = who;
    }

    /// @notice v22 S4: choose the rollup beacon once, before any watch can exist. Deployer only, only before
    /// `setDisputes`, and only once: a coordinator that could be replaced later would let the deployer fulfil any word.
    /// The registry creates its own subscription (it is the owner) and adds itself as its only consumer. It has no
    /// function that cancels, transfers or removes anything on the subscription; anyone may fund it through the
    /// coordinator, and there is no `receive`.
    /// @param coordinator_ the Chainlink VRF v2.5 coordinator (fixed for the registry's life)
    /// @param vrfLead_ seconds before T_c by which the word must arrive; > `cMin` (v22 S5), or a word arriving at
    /// `drawDeadline` would leave no moment at which the draw is legal
    /// @param requestGas_ the gas the request call must be able to forward; >= 100,000, so the coordinator's request
    /// bookkeeping cannot starve
    /// @param callbackGas_ the coordinator's callback gas budget; > 0
    function setBeacon(
        address coordinator_,
        bytes32 keyHash_,
        uint16 confirmations_,
        uint32 callbackGas_,
        uint32 requestGas_,
        uint64 vrfLead_,
        bool arbClock_
    ) external {
        if (msg.sender != deployer) revert NotDeployer(msg.sender);
        if (vrfMode) revert AlreadyBeacon();
        if (disputes != address(0)) revert AlreadyWired(disputes);
        if (coordinator_ == address(0)) revert ZeroAddress();
        if (vrfLead_ <= cMin) revert BadVrfLead(vrfLead_);
        if (requestGas_ < 100_000) revert BadRequestGas(requestGas_);
        if (callbackGas_ == 0) revert BadCallbackGas(callbackGas_);
        coordinator = coordinator_;
        vrfKeyHash = keyHash_;
        vrfConfirmations = confirmations_;
        vrfCallbackGas = callbackGas_;
        vrfRequestGas = requestGas_;
        vrfLead = vrfLead_;
        arbClock = arbClock_;
        vrfMode = true;
        subId = IVRFCoordinatorV2PlusLite(coordinator_).createSubscription();
        IVRFCoordinatorV2PlusLite(coordinator_).addConsumer(subId, address(this));
    }

    // ---- stake -----------------------------------------------------------------------------------------------------

    /// @notice The weight the tree holds for `who` right now: deposited stake not asked out. Pending money is on its way
    /// out after the cooldown and is not slashable in `AttesterBond` either, so it stops counting immediately.
    function weightOf(address who) public view returns (uint256) {
        return bondOf[who] - pendingOf[who];
    }

    /// @notice Put stake behind seat selection. The caller must have approved this contract. No bond may exceed
    /// `CifTypes.MAX_AMOUNT`, so the whole tree's sums fit a `uint256`. A deposit that would start a bond from zero must
    /// be at least `minFirstBond`: that is the first deposit (no bond yet, so no slot), and also one made while the
    /// whole bond is asked out and its slot is still held — otherwise 1 wei would keep a dust slot after `withdraw`.
    /// A slot costs locked capital, not only gas (v22, zombie-slot fix A).
    function deposit(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        uint256 bond = bondOf[msg.sender];
        uint256 free = bond - pendingOf[msg.sender];
        if (free == 0 && amount < minFirstBond) revert BondBelowMinimum(amount);
        if (amount > CifTypes.MAX_AMOUNT - bond) revert BondCap(msg.sender, bond, amount);
        _pull(msg.sender, amount);
        bondOf[msg.sender] = bond + amount;
        _setWeight(msg.sender);
        emit Deposited(msg.sender, amount, bond + amount);
    }

    /// @notice Ask to take `amount` out after the cooldown. The weight drops now, so a watcher that leaves before a
    /// settlement is not drawn by it. Refused while a seat holds the watcher to a future T* (R3 item 1).
    function requestUnbond(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        uint64 lock = lockedUntil[msg.sender];
        if (block.timestamp < lock) revert Locked(lock);
        if (pendingOf[msg.sender] != 0) revert PendingExists(pendingOf[msg.sender]);
        uint256 free = weightOf(msg.sender);
        if (amount > free) revert ExceedsBond(amount, free);
        // the bond left behind is all of it or at least the minimum: a slot is never held by dust (fix A's floor);
        // the error carries `left`, the bond the caller would be left holding, not the asked-out amount
        uint256 left = bondOf[msg.sender] - amount;
        if (left != 0 && left < minFirstBond) revert BondBelowMinimum(left);
        pendingOf[msg.sender] = amount;
        readyAt[msg.sender] = uint64(block.timestamp) + unbondingPeriod;
        _setWeight(msg.sender);
        emit UnbondRequested(msg.sender, amount, readyAt[msg.sender]);
    }

    /// @notice Put the pending amount back under the tree's reach (and under a future draw).
    function cancelUnbond() external {
        uint256 amount = pendingOf[msg.sender];
        if (amount == 0) revert NoPending();
        pendingOf[msg.sender] = 0;
        readyAt[msg.sender] = 0;
        _setWeight(msg.sender);
        emit UnbondCancelled(msg.sender, amount);
    }

    /// @notice Pay out the pending amount once the cooldown has elapsed and no seat holds the watcher (R3 item 1). The
    /// withdrawal that takes the bond to zero frees the watcher's slot for reuse (v22, zombie-slot fix B); the slot's
    /// weight has been zero since the unbond request, so no snapshot sees weight under its next holder that it lacked.
    function withdraw() external returns (uint256 amount) {
        uint256 pending = pendingOf[msg.sender];
        if (pending == 0) revert NoPending();
        uint64 ready = readyAt[msg.sender];
        if (block.timestamp < ready) revert NotReady(ready);
        uint64 lock = lockedUntil[msg.sender];
        if (block.timestamp < lock) revert Locked(lock);
        pendingOf[msg.sender] = 0;
        readyAt[msg.sender] = 0;
        uint256 bond = bondOf[msg.sender] - pending;
        bondOf[msg.sender] = bond;
        if (bond == 0) _freeSlot(msg.sender);
        amount = pending;
        if (amount != 0) _push(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    /// @notice v22 split: pay the caller its bounty credits (a seat's W and `closeWatch`'s pool share and remainder).
    /// A ledger of its own: this pays only `claimable`, and `withdraw` only the bond; neither reads the other's mapping,
    /// so the contract's balance always covers Σ `bondOf` + Σ `claimable` (solvency).
    function withdrawCredit() external nonReentrant returns (uint256 amount) {
        amount = claimable[msg.sender];
        if (amount == 0) revert NothingToWithdraw(msg.sender);
        claimable[msg.sender] = 0;
        _push(msg.sender, amount);
        emit CreditWithdrawn(msg.sender, amount);
    }

    // ---- the watch -------------------------------------------------------------------------------------------------

    /// @notice Open the watch for a settled tier-3 receipt. Only the dispute contract, at settlement.
    /// @param settleBlock the block whose stake snapshot the draw uses (header mode)
    /// @param drawBlock `settleBlock + δ`, the block whose `prevRandao` is the beacon (header mode)
    /// @param tStar the receipt's horizon; the bounty closes and the watcher locks end here
    /// @param commitDeadline T_c; commitments stop before it and no claim opens before it
    ///        `open` does not check `commitDeadline > cMin`. Were it false, `draw`'s `DrawTooLate(commitDeadline - cMin)`
    ///        would underflow to an arithmetic panic, a revert all the same. ReceiptDispute keeps it by refusing
    ///        `cMin >= commitWindow` in its constructor, since T_c = settledAt + drawSpan + commitWindow; any other
    ///        dispute contract must keep it too.
    /// @param attester the receipt's attester; `closeWatch`'s pool remainder is credited here
    function open(
        bytes32 requestId,
        uint64 settleBlock,
        uint64 drawBlock,
        uint64 tStar,
        uint64 commitDeadline,
        uint256 bounty,
        uint32 steps,
        uint8 k,
        address attester
    ) external onlyDisputes {
        Watch storage w = _watches[requestId];
        if (w.tStar != 0) revert WatchExists(requestId);
        if (k == 0 || k > MAX_K) revert BadK(k);
        if (steps == 0) revert BadSteps(steps);
        if (commitDeadline >= tStar) revert TooEarly(tStar); // T_c must sit inside the horizon
        if (vrfMode) {
            // v22 S4: the two block arguments are the header mode's; on a rollup the registry's clock replaces both.
            // `drawBlock` becomes the block of the one request, and `drawDeadline` the last moment a word counts.
            uint64 now_ = _clock();
            w.settleBlock = now_;
            w.drawBlock = now_;
            w.drawDeadline = commitDeadline > vrfLead ? commitDeadline - vrfLead : 0;
        } else {
            if (drawBlock <= settleBlock) revert DrawTooEarly(drawBlock);
            w.settleBlock = settleBlock;
            w.drawBlock = drawBlock;
        }
        w.tStar = tStar;
        w.commitDeadline = commitDeadline;
        w.bounty = bounty;
        w.steps = steps;
        w.k = k;
        w.attester = attester;
        emit WatchOpened(requestId, w.settleBlock, w.drawBlock, commitDeadline, tStar);
        if (vrfMode) _requestRandomWords(requestId, w, commitDeadline);
    }

    /// @dev v22 S4: the receipt's one VRF request. Only `open` calls it, and a second `open` for the same receipt
    /// reverts `WatchExists`, so no function can re-request (addendum Q3: one request per receipt, or a withheld word
    /// followed by a re-request would be a re-roll). A skipped request (T_c too near) or a reverted one leaves the
    /// watch terminal with no seats, and settlement still succeeds.
    function _requestRandomWords(bytes32 requestId, Watch storage w, uint64 commitDeadline) private {
        if (commitDeadline <= block.timestamp + uint256(vrfLead)) {
            w.drawn = true;
            emit VrfUnavailable(requestId);
            return;
        }
        // EIP-150: the callee gets at most 63/64 of `gasleft`. The guard must leave `requestGas` forwardable plus the
        // margin for this function's own work, so a caller cannot settle with the request starved into its catch path.
        uint256 g = gasleft();
        if (g - g / 64 < uint256(vrfRequestGas) + VRF_GAS_MARGIN) revert InsufficientRequestGas();
        VRFV2PlusClient.RandomWordsRequest memory req = VRFV2PlusClient.RandomWordsRequest({
            keyHash: vrfKeyHash,
            subId: subId,
            requestConfirmations: vrfConfirmations,
            callbackGasLimit: vrfCallbackGas,
            numWords: 1,
            extraArgs: abi.encodePacked(VRFV2PlusClient.EXTRA_ARGS_V1_TAG, abi.encode(false))
        });
        try IVRFCoordinatorV2PlusLite(coordinator).requestRandomWords{gas: vrfRequestGas}(req) returns (uint256 rid) {
            w.requestId = rid;
            w.vrfRequested = true;
            requestWatch[rid] = requestId;
            emit VrfRequested(requestId, rid);
        } catch {
            w.drawn = true;
            emit VrfUnavailable(requestId);
        }
    }

    /// @notice Draw the seats. Permissionless, one-shot.
    /// Header mode: deterministic from block `drawBlock`'s `prevRandao`; refused before `drawBlock` (the beacon does not
    /// exist yet) and after `drawBlock + 256`, or `drawBlock + 8191` when EIP-2935's history contract is present and
    /// holds the block's hash (a draw block the history contract has not filled keeps the 256-block window). A receipt
    /// whose draw nobody calls keeps no seats; its reservations are released at T*.
    /// VRF mode: the beacon is the requested word; `header` is ignored. A zero beacon is `NoBeacon`.
    /// Both modes (v22 S5, D1): a draw later than `commitDeadline - cMin` is `DrawTooLate`, so no seat is drawn with
    /// less than `cMin` left to commit; a watch left undrawn is incomplete and its receipt cannot be VALID.
    /// @param header block `drawBlock`'s RLP-encoded execution header, whose keccak256 must be `blockhash(drawBlock)` or
    /// the history contract's stored hash (header mode only)
    function draw(bytes32 requestId, bytes calldata header) external {
        Watch storage w = _watches[requestId];
        if (w.tStar == 0) revert UnknownWatch(requestId);
        if (w.closed) revert WatchIsClosed(requestId);
        if (w.drawn) revert AlreadyDrawn(requestId);
        if (block.timestamp + cMin > w.commitDeadline) revert DrawTooLate(w.commitDeadline - cMin);
        if (vrfMode) {
            if (w.beacon == 0) revert NoBeacon(w.drawBlock);
            w.drawn = true;
            _fill(requestId, w);
            return;
        }
        if (block.number <= w.drawBlock) revert DrawTooEarly(w.drawBlock);
        bool accepted = _historyAccepted();
        uint256 last = uint256(w.drawBlock) + (accepted ? HISTORY_WINDOW : DRAW_BLOCKS);
        if (block.number > last) revert DrawExpired(uint64(last));
        w.beacon = _beacon(w.drawBlock, header, accepted);
        w.drawn = true;
        _fill(requestId, w);
    }

    /// @notice v22 S5 (D1): true when the receipt's watch is complete (every one of its `k` seats drawn and filled), or
    /// when the receipt has no watch. A receipt whose watch is incomplete is never final and closes INDETERMINATE.
    function complete(bytes32 requestId) external view returns (bool) {
        Watch storage w = _watches[requestId];
        return w.tStar == 0 || w.filled == w.k;
    }

    /// @dev Block `drawBlock`'s prevRandao. The hash comes from `blockhash` when it reaches the block, else from
    /// EIP-2935's history contract (only when its codehash is the EIP's); a header that does not hash to it, or whose
    /// field 13 is zero, is refused.
    function _beacon(uint64 drawBlock, bytes calldata header, bool accepted) private view returns (bytes32 beacon) {
        bytes32 hash = blockhash(drawBlock);
        if (hash == 0) {
            if (!accepted) revert NoBeacon(drawBlock);
            // EIP-2935 `get`: exactly 32 bytes of calldata (a big-endian block number, no selector).
            (bool ok, bytes memory ret) = HISTORY.staticcall(abi.encode(uint256(drawBlock)));
            if (!ok || ret.length != 32) revert BadHeader(drawBlock);
            hash = abi.decode(ret, (bytes32));
            if (hash == 0) revert BadHeader(drawBlock);
        }
        if (keccak256(header) != hash) revert BadHeader(drawBlock);
        bool okMix;
        (beacon, okMix) = _prevRandao(header);
        if (!okMix) revert BadHeader(drawBlock);
        if (beacon == 0) revert NoBeacon(drawBlock);
    }

    /// @dev EIP-2935's history contract is accepted only with the EIP's exact runtime, at the EIP's fixed address. A
    /// contract that answered with a hash of the caller's choice could forge any beacon, so neither is configurable.
    function _historyAccepted() private view returns (bool) {
        return HISTORY.codehash == HISTORY_CODEHASH;
    }

    /// @notice v22 S4: the coordinator's callback. Stores the receipt's beacon once and never walks the tree.
    /// `msg.sender` must be the fixed coordinator (no other address may choose a word). It is ignored, without a
    /// revert, when the request id is unknown, the beacon is already set, the watch is closed, the word is later than
    /// `drawDeadline`, or the word array is empty: a late or duplicate callback wastes gas but cannot brick the receipt
    /// or re-roll the draw.
    function rawFulfillRandomWords(uint256 requestId, uint256[] calldata words) external {
        if (msg.sender != coordinator) revert NotCoordinator(msg.sender);
        bytes32 id = requestWatch[requestId];
        if (id == bytes32(0)) return;
        Watch storage w = _watches[id];
        if (w.beacon != 0) return;
        if (w.closed) return;
        if (block.timestamp > w.drawDeadline) return;
        if (words.length == 0) return;
        w.beacon = keccak256(abi.encode(words[0]));
    }

    /// @dev Fill the seats from the fixed beacon: stake-weighted sampling without replacement, `MAX_ATTEMPTS` per seat.
    function _fill(bytes32 requestId, Watch storage w) private {
        bytes32 beacon = w.beacon;
        uint256 total = totalWeightAt(w.settleBlock);
        for (uint256 i; i < w.k; ++i) {
            bool filled;
            if (total != 0) {
                for (uint8 a; a < MAX_ATTEMPTS; ++a) {
                    uint256 point = uint256(keccak256(abi.encode(beacon, requestId, i, uint256(a)))) % total;
                    address who = _pick(point, w.settleBlock);
                    if (who == address(0)) continue;
                    if (seatIndexOf[requestId][who] != 0) continue;
                    w.seats[i] = who;
                    seatIndexOf[requestId][who] = uint8(i + 1);
                    w.filled += 1;
                    if (lockedUntil[who] < w.tStar) lockedUntil[who] = w.tStar;
                    emit SeatDrawn(requestId, uint8(i), who, a);
                    filled = true;
                    break;
                }
            }
            if (!filled) emit SeatEmpty(requestId, uint8(i), MAX_ATTEMPTS);
        }
    }

    /// @notice A seated watcher seals its checkpoint root for seat `i` before T_c (R3 item 4).
    /// `commitment = keccak256(abi.encode(seat, requestId, rootChallenger, leaf, salt))`, where `leaf` is the game's own
    /// leaf `keccak256(uint32 j || state_j)` at `checkpointIndex(requestId, i)`, or zero when `steps == 1`.
    function commit(bytes32 requestId, uint8 i, bytes32 commitment) external {
        Watch storage w = _watches[requestId];
        if (!w.drawn) revert NotDrawn(requestId);
        if (w.closed) revert WatchIsClosed(requestId);
        if (i >= w.k) revert NotSeat(requestId, i);
        address seat = w.seats[i];
        if (seat == address(0)) revert EmptySeat(requestId, i);
        if (msg.sender != seat) revert NotSeat(requestId, i);
        if (block.timestamp >= w.commitDeadline) revert CommitClosed(requestId, w.commitDeadline);
        if (w.commitments[i] != 0) revert AlreadyCommitted(requestId, i);
        if (commitment == 0) revert ZeroCommitment();
        w.commitments[i] = commitment;
        emit Committed(requestId, i, commitment);
    }

    /// @dev Mark seat `i` paid and return its bounty. Called by `claimSeat` after the claim's winning `settle`.
    /// The reveal is the checkpoint state `state_j` itself, not its leaf: the leaf is recomputed here as the game's
    /// `keccak256(uint32 j || state_j)` at `j = checkpointIndex(requestId, i)`, so the index is bound by the hash and a
    /// leaf from any other index (the public state 0's, say) cannot open the commitment (review D14-WR-F2, 2026-11-11).
    /// The contract still checks only membership, never that the seat ran anything (CF1); what the binding adds is that
    /// a root leaked off chain before T_c cannot be sealed without that root's state at the seat's own index.
    function _paySeat(
        bytes32 requestId,
        uint8 i,
        bytes32 rootChallenger,
        bytes32 salt,
        bytes calldata state,
        bytes32[] calldata path
    ) private returns (uint256 amount) {
        Watch storage w = _watches[requestId];
        if (w.tStar == 0) revert UnknownWatch(requestId);
        if (!w.drawn) revert NotDrawn(requestId);
        if (w.closed) revert WatchIsClosed(requestId);
        if (i >= w.k) revert NotSeat(requestId, i);
        if (w.paid[i]) revert SeatAlreadyPaid(requestId, i);
        address seat = w.seats[i];
        if (seat == address(0)) revert EmptySeat(requestId, i);
        // A seat with no commitment, a commitment that does not open, or a leaf that is not in the root is paid
        // nothing (R3 item 5: "copying is not paid"); it keeps only the 2B its won claim credited. Returning zero lets
        // `claimSeat` revert without a payout, and the reservation is released at closeWatch.
        bytes32 c = w.commitments[i];
        if (c == 0) return 0;
        bytes32 leaf = _checkpointLeaf(requestId, i, state);
        if (c != keccak256(abi.encode(seat, requestId, rootChallenger, leaf, salt))) return 0;
        if (w.steps >= 2 && !Merkle.verify(path, rootChallenger, leaf)) return 0;
        w.paid[i] = true;
        amount = w.bounty;
        emit SeatPaid(requestId, i, seat, amount);
    }

    /// @dev The game's leaf `keccak256(uint32 j || state)` at seat `i`'s checkpoint index, or zero when `steps < 2`
    /// (split out of _paySeat, whose calldata arguments leave no stack room for these locals).
    function _checkpointLeaf(bytes32 requestId, uint8 i, bytes calldata state) private view returns (bytes32) {
        (uint32 j, bool required) = checkpointIndex(requestId, i);
        return required ? keccak256(abi.encodePacked(j, state)) : bytes32(0);
    }

    /// @notice v22 split: pay a drawn seat its bounty W for a claim it won (moved here from `ReceiptDispute`). Paid once
    /// per seat, while the receipt is INVALID and before T*, even if another claim made it INVALID first. Anyone may
    /// call with the seat's reveal: `salt` opens the commitment the seat sealed before T_c, and `state` and `path`
    /// prove the claim's root holds that state at the seat's checkpoint index (the registry recomputes the leaf, so the
    /// index is bound; empty when `steps == 1`). W is credited to the seat, never to the caller. No seat is paid at or
    /// after T*; `closeWatch` then pools what is left (MF2). MF1: the discharge must move exactly W here.
    function claimSeat(bytes32 claimId, bytes32 salt, bytes calldata state, bytes32[] calldata path)
        external
        nonReentrant
    {
        IReceiptDisputeView.Challenge memory ch = IReceiptDisputeView(disputes).challengeOf(claimId);
        bytes32 requestId = ch.requestId;
        Watch storage w = _watches[requestId];
        if (w.tStar == 0 || !ch.won || IReceiptDisputeView(disputes).statusOf(requestId) != RD_STATUS_INVALID) {
            revert SeatNotPayable(claimId);
        }
        if (block.timestamp >= w.tStar) revert SeatNotPayable(claimId);
        uint8 i = seatIndexOf[requestId][ch.challenger];
        if (i == 0) revert SeatNotPayable(claimId);
        uint256 amount = _paySeat(requestId, i - 1, ch.rootChallenger, salt, state, path);
        if (amount == 0) revert SeatNotPayable(claimId);
        // effects first: W is credited before the bond contract transfers it
        claimable[ch.challenger] += amount;
        uint256 before = token.balanceOf(address(this));
        IReceiptDisputeView(disputes).seatMoney(requestId, i - 1, true);
        if (token.balanceOf(address(this)) != before + amount) revert TokenMisbehaved();
    }

    /// @notice v22 split: at or after T*, end the watch (moved here from `ReceiptDispute`). Permissionless; idempotent.
    /// Before T* only `claimSeat` sets a seat's `paid` bit, so the bits read here are exactly the `n` paid seats. With
    /// `n = 0` every reservation is released, as in v21. With `n >= 1` each unpaid seat's W is discharged here and the
    /// pool is credited to the paid seats in equal shares, the division's remainder to the attester, so each paid seat
    /// ends with about `k*W/n >= W` and a seat that was not paid (copied, silent or late) gets none of it
    /// (SEAT-POOL-NOTE). No seat is paid at or after T* (the payout guard), so this and a late `settle` never touch the
    /// same reservation in either order (MF2). MF1: every discharged W must arrive here in full.
    function closeWatch(bytes32 requestId) external nonReentrant {
        Watch storage w = _watches[requestId];
        uint64 t = w.tStar;
        if (t == 0) revert UnknownWatch(requestId);
        if (block.timestamp < t) revert TooEarly(t);
        if (w.closed) return;
        w.closed = true;
        uint8 k = w.k;
        uint256 n;
        for (uint256 i; i < k; ++i) {
            if (w.paid[i]) ++n;
        }
        if (n == 0) {
            for (uint256 i; i < k; ++i) {
                if (!w.paid[i]) IReceiptDisputeView(disputes).seatMoney(requestId, i, false);
            }
        } else {
            uint256 pool;
            for (uint256 i; i < k; ++i) {
                if (w.paid[i]) continue;
                uint256 before = token.balanceOf(address(this));
                IReceiptDisputeView(disputes).seatMoney(requestId, i, true);
                if (token.balanceOf(address(this)) != before + w.bounty) revert TokenMisbehaved();
                pool += w.bounty;
            }
            uint256 share = pool / n;
            for (uint256 i; i < k; ++i) {
                if (w.paid[i]) claimable[w.seats[i]] += share;
            }
            claimable[w.attester] += pool - share * n;
        }
        emit WatchClosed(requestId);
    }

    // ---- views -----------------------------------------------------------------------------------------------------

    /// @notice The checkpoint index of seat `i` in `[1, steps)` and whether one is required (`steps >= 2`).
    function checkpointIndex(bytes32 requestId, uint8 i) public view returns (uint32 j, bool required) {
        Watch storage w = _watches[requestId];
        if (w.steps < 2) return (0, false);
        required = true;
        j = uint32(
            1 + uint256(keccak256(abi.encode(w.beacon, requestId, uint256(i), "checkpoint"))) % (uint256(w.steps) - 1)
        );
    }

    /// @notice The commitment deadline of a receipt's watch (T_c), zero when no watch exists.
    function commitDeadlineOf(bytes32 requestId) external view returns (uint64) {
        return _watches[requestId].commitDeadline;
    }

    /// @notice The watch's terms and seats.
    function watchOf(bytes32 requestId) external view returns (Watch memory) {
        return _watches[requestId];
    }

    /// @notice The seat's watcher (zero for an empty seat or a receipt with no watch).
    function seatOf(bytes32 requestId, uint8 i) external view returns (address) {
        if (i >= MAX_K) return address(0);
        return _watches[requestId].seats[i];
    }

    /// @notice The seat's commitment (zero when none).
    function commitmentOf(bytes32 requestId, uint8 i) external view returns (bytes32) {
        if (i >= MAX_K) return bytes32(0);
        return _watches[requestId].commitments[i];
    }

    /// @notice True once the seat's bounty was paid.
    function paidOf(bytes32 requestId, uint8 i) external view returns (bool) {
        if (i >= MAX_K) return false;
        return _watches[requestId].paid[i];
    }

    /// @notice `who`'s weight as of block `blockNumber`: the checkpoint of the slot `who` held at that block, so a
    /// watcher whose slot was since freed or reused still reads its own past weight, and a later holder never does.
    function weightAt(address who, uint256 blockNumber) external view returns (uint256) {
        uint256 slot = slotAt(who, blockNumber);
        if (slot == 0) return 0;
        return _sumAt(SLOTS - 1 + slot, blockNumber);
    }

    /// @notice The slot `who` held as of block `blockNumber` (0: none).
    function slotAt(address who, uint256 blockNumber) public view returns (uint32 slot) {
        SlotSince[] storage h = _slotHistory[who];
        uint256 lo;
        uint256 hi = h.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) >> 1;
            if (blockNumber >= h[mid].number) lo = mid + 1; // widened like `_sumAt` (N2)
            else hi = mid;
        }
        return lo == 0 ? 0 : h[lo - 1].slot;
    }

    /// @notice The holder of leaf slot `slot` as of block `blockNumber` (0: free or never used).
    function occupantAt(uint256 slot, uint256 blockNumber) public view returns (address) {
        Occupant[] storage h = _occupants[slot];
        uint256 lo;
        uint256 hi = h.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) >> 1;
            if (blockNumber >= uint256(h[mid].number)) lo = mid + 1; // widened like `_sumAt` (N2)
            else hi = mid;
        }
        return lo == 0 ? address(0) : h[lo - 1].who;
    }

    /// @notice The number of freed slots waiting for reuse.
    function freeSlotCount() external view returns (uint256) {
        return _freeSlots.length;
    }

    /// @notice The whole pool's weight as of block `blockNumber`: the root's checkpoint at that block.
    function totalWeightAt(uint256 blockNumber) public view returns (uint256) {
        return _sumAt(1, blockNumber);
    }

    // ---- internals -------------------------------------------------------------------------------------------------

    /// @dev Set `who`'s current weight in its leaf and every ancestor. A slot is taken on the first write: a freed one
    /// if any, else the next unopened one. Its weight history is kept, not reset: the previous holder's past weight
    /// stays readable at past blocks, and the new holder's weight counts only from this block on.
    function _setWeight(address who) private {
        uint64 now_ = _clock();
        uint256 slot = slotOf[who];
        if (slot == 0) {
            uint256 nFree = _freeSlots.length;
            if (nFree != 0) {
                slot = _freeSlots[nFree - 1];
                _freeSlots.pop();
            } else {
                if (watcherCount >= SLOTS) revert TooManyWatchers();
                watcherCount += 1;
                slot = watcherCount;
            }
            slotOf[who] = uint32(slot);
            watcherAt[slot] = who;
            _recordHolder(who, uint32(slot), now_);
            emit SlotTaken(who, uint32(slot));
        }
        uint256 node = SLOTS - 1 + slot;
        uint256 weight = weightOf(who);
        _write(node, weight, now_);
        while (node > 1) {
            node >>= 1;
            _write(node, _sumAt(node * 2, now_) + _sumAt(node * 2 + 1, now_), now_);
        }
    }

    /// @dev Free `who`'s slot (its bond is zero, so its leaf already reads zero from its unbond request on) and queue it
    /// for reuse. The weight history is untouched; only the holder histories gain a zero entry at this block.
    function _freeSlot(address who) private {
        uint64 now_ = _clock();
        uint32 slot = slotOf[who];
        slotOf[who] = 0;
        watcherAt[slot] = address(0);
        _recordHolder(who, 0, now_);
        _recordOccupant(slot, address(0), now_);
        _freeSlots.push(slot);
        emit SlotFreed(who, slot);
    }

    /// @dev Record that `who` holds `slot` (0: none) from this clock on, in both holder histories (a slot's occupant
    /// is written only when it is taken here; freeing writes it in `_freeSlot`).
    function _recordHolder(address who, uint32 slot, uint64 now_) private {
        SlotSince[] storage h = _slotHistory[who];
        uint256 n = h.length;
        if (n != 0 && h[n - 1].number == now_) h[n - 1].slot = slot;
        else h.push(SlotSince(now_, slot));
        if (slot != 0) _recordOccupant(slot, who, now_);
    }

    /// @dev Append (or, within one clock value, overwrite) a slot's occupant entry.
    function _recordOccupant(uint256 slot, address who, uint64 now_) private {
        Occupant[] storage h = _occupants[slot];
        uint256 n = h.length;
        if (n != 0 && h[n - 1].number == now_) h[n - 1].who = who;
        else h.push(Occupant(now_, who));
    }

    /// @dev Append (or, within one clock value, overwrite) a node's checkpoint.
    function _write(uint256 node, uint256 sum, uint64 now_) private {
        Checkpoint[] storage h = _sums[node];
        uint256 n = h.length;
        if (n != 0 && h[n - 1].number == now_) {
            h[n - 1].sum = sum;
        } else {
            h.push(Checkpoint(now_, sum));
        }
    }

    /// @dev The checkpoint key of the moment. On a rollup whose `block.number` is the L1 height (shared by many L2
    /// blocks), a key of `block.number` would take stake bonded after settlement, when the operator may already know
    /// the word; `arbClock` keys every write and read of "now" to ArbSys(100).arbBlockNumber() instead. With
    /// `arbClock` false this is exactly `block.number`, so the header mode's behaviour is unchanged.
    function _clock() private view returns (uint64) {
        if (!arbClock) return uint64(block.number);
        return uint64(IArbSys(ARBSYS).arbBlockNumber());
    }

    /// @dev The node's weight as of `blockNumber`: the last checkpoint at or before it (0 before the first write). The
    /// comparison widens the stored number instead of narrowing the argument (v22, Security N2): a block number of 2^64
    /// or more is after every checkpoint, not a wrapped early block.
    function _sumAt(uint256 node, uint256 blockNumber) private view returns (uint256) {
        Checkpoint[] storage h = _sums[node];
        uint256 lo;
        uint256 hi = h.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) >> 1;
            if (h[mid].number <= blockNumber) lo = mid + 1;
            else hi = mid;
        }
        return lo == 0 ? 0 : h[lo - 1].sum;
    }

    /// @dev Descend the tree at the weights of block `blockNumber`: the leaf holding cumulative weight `point`, and
    /// that leaf's holder **as of the same block** (v22, zombie-slot fix B: a slot reused since then names its old
    /// holder, whose weight the sums counted). Node sums partition `[0, total)`, so a zero-weight leaf can never be
    /// picked while `total != 0`.
    function _pick(uint256 point, uint256 blockNumber) private view returns (address) {
        uint256 node = 1;
        while (node < SLOTS) {
            uint256 left = _sumAt(node * 2, blockNumber);
            if (point < left) {
                node *= 2;
            } else {
                point -= left;
                node = node * 2 + 1;
            }
        }
        return occupantAt(node - SLOTS + 1, blockNumber);
    }

    /// @dev Field 13 of an RLP-encoded execution header, `prevRandao` (the pre-merge `mixHash` slot), with `ok` false
    /// when `h` is not one RLP list whose first 13 items are strings followed by a 32-byte string. Fields 0..13 keep
    /// their order in every fork since the merge (later forks only append fields), so the walk stops there. Lengths
    /// longer than 3 bytes are refused: no header field reaches 2^24 bytes.
    function _prevRandao(bytes calldata h) private pure returns (bytes32 mix, bool ok) {
        uint256 n = h.length;
        if (n == 0) return (0, false);
        uint256 b = uint8(h[0]);
        uint256 p;
        if (b > 0xf7) {
            uint256 ll = b - 0xf7;
            if (ll > 3 || n < 1 + ll) return (0, false);
            p = 1 + ll;
            if (p + _beUint(h[1:p]) != n) return (0, false);
        } else if (b >= 0xc0) {
            p = 1;
            if (p + (b - 0xc0) != n) return (0, false);
        } else {
            return (0, false);
        }
        for (uint256 f; f < 13; ++f) {
            if (p >= n) return (0, false);
            b = uint8(h[p]);
            if (b < 0x80) {
                p += 1;
            } else if (b < 0xb8) {
                p += 1 + (b - 0x80);
            } else if (b < 0xc0) {
                uint256 ll = b - 0xb7;
                if (ll > 3 || p + 1 + ll > n) return (0, false);
                p += 1 + ll + _beUint(h[p + 1:p + 1 + ll]);
            } else {
                return (0, false);
            }
        }
        if (p + 33 > n || uint8(h[p]) != 0xa0) return (0, false);
        return (bytes32(h[p + 1:p + 33]), true);
    }

    /// @dev A big-endian unsigned integer of at most 3 bytes (the callers cap the length).
    function _beUint(bytes calldata s) private pure returns (uint256 v) {
        for (uint256 i; i < s.length; ++i) {
            v = (v << 8) | uint8(s[i]);
        }
    }

    function _pull(address from, uint256 amount) private {
        uint256 before = token.balanceOf(address(this));
        (bool ok, bytes memory ret) =
            address(token).call(abi.encodeCall(IDisputeToken.transferFrom, (from, address(this), amount)));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert TokenMisbehaved();
        if (token.balanceOf(address(this)) != before + amount) revert TokenMisbehaved();
    }

    function _push(address to, uint256 amount) private {
        uint256 before = token.balanceOf(address(this));
        (bool ok, bytes memory ret) = address(token).call(abi.encodeCall(IDisputeToken.transfer, (to, amount)));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool)))) revert TokenMisbehaved();
        if (token.balanceOf(address(this)) != before - amount) revert TokenMisbehaved();
    }
}
