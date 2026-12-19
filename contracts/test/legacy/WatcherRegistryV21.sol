// Test fixture (v22 zombie-slot build): the frozen v21 WatcherRegistry, d14/contracts/src/WatcherRegistry.sol
// sha256 beee7844..., with only the contract name and the three import paths changed, so that ZombieSlots.t.sol can
// run the same script on v21 and v22 and compare the weight checkpoints.
// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Merkle} from "../../src/Merkle.sol";
import {IDisputeToken} from "../../src/DisputeBisection.sol";
import {CifTypes} from "../../src/CifTypes.sol";

/// @title WatcherRegistry: watcher stake and the D14 seat draw (V20-O8, draft R3 items 1-2).
/// @notice Watchers bond the payment token here. The stake is held in a **checkpointed stake-weighted sum tree**: a
/// binary tree of 2^16 leaf slots holds each watcher's weight, and every node keeps a history of `(block, sum)` pairs,
/// so `sumAt(node, B)` answers "what was this subtree's weight as of block B". A draw for a receipt therefore weights
/// only stake that was bonded at or before the receipt's `settleBlock`; stake bonded later, or money asked out
/// (`pendingOf`, which leaves the bond only after the cooldown), has no weight at that block. The tree is append-only
/// in slots: a new watcher takes the next free leaf, and its leaves contribute zero at every earlier block.
///
/// The draw is permissionless (`draw`) and deterministic. Its beacon is the `prevRandao` field (EIP-4399) of block
/// `drawBlock = settleBlock + δ`: the caller passes that block's RLP-encoded header, the registry checks that it hashes
/// to `blockhash(drawBlock)` and reads the header's field 13. The beacon chain sets that field, not the block's builder:
/// it is the RANDAO mix after block `drawBlock - 1`. So whoever builds block `drawBlock` cannot grind it (the block's
/// hash it could), and each beacon proposer before it can only propose or not, one bit each (EIP-4399, "Biasability").
/// The dispute contract enforces δ >= 2, so at least one proposer's reveal falls after the stake snapshot. This holds
/// on Ethereum L1, whose headers carry the beacon chain's mix; a chain whose headers do not (most rollups) needs another
/// beacon, and a zero field is refused (`NoBeacon`). Seat `i` is sampled with the point
/// `keccak256(abi.encode(beacon, requestId, uint256(i), uint256(attempt))) % totalWeight(settleBlock)`, and a watcher
/// already seated for this receipt is rejected, so the result is sampling without replacement weighted by stake as of
/// settlement. Rejection is capped at `MAX_ATTEMPTS` (16): a seat still empty at the cap stays empty and never
/// challenges. `draw` is one-shot (`AlreadyDrawn`), so the seats cannot be re-rolled.
///
/// The commitment phase (R3 item 4) is enforced here for the parts that do not need money: the dispute contract passes
/// `commitDeadline` (T_c) when it opens the watch; a seat posts `commitment = keccak256(abi.encode(seat, requestId,
/// rootChallenger, leaf, salt))` before it. `paySeat` (called only by the dispute contract, in the win path before T*)
/// checks that the commitment opens to the claim's root and that `leaf` sits in that root, so a seat that committed a
/// root it did not build cannot prove the leaf it committed (R3 CF1: the checkpoint's only job is to block root reuse,
/// not to prove computation). `checkpointIndex` derives `j_i` from the same beacon in `[1, steps)`; with `steps == 1`
/// there is no index and no Merkle check, only the commitment (R3 item 4's last bullet).
///
/// Withdrawal: a drawn watcher cannot withdraw before that receipt's `T*` (`lockedUntil` is the maximum T* of every
/// receipt the watcher is seated in; `requestUnbond` and `withdraw` both refuse while it is in the future). An unbond
/// request drops the watcher's weight at once, so a watcher that leaves before a settlement is not drawn by it.
///
/// Not done, stated: no slashing of watcher stake (R3 pays seats but fines nobody; D14b is out of scope); no refusal of
/// a draw whose largest watcher holds a large share (an open choice, section 3.2); the seat's stake is not locked
/// against a generic slash because the registry has no slasher. `DEPTH = 16` caps the registry at 65,536 watcher
/// slots; `CifTypes.MAX_AMOUNT` caps each bond so the sum over all slots fits a `uint256` (65,536 * MAX_AMOUNT <
/// 2^256). A slot is never freed: a watcher that withdraws keeps its slot at zero weight, so 65,536 distinct addresses
/// that each deposit any nonzero amount and withdraw it fill the registry for good, at the cost of their gas only, and
/// every later new watcher is refused `TooManyWatchers` (review 2026-11-11, WR-stake F1). A minimum first bond or slot
/// recycling closes it; both are v22 work, and recycling must also reset the slot's checkpoint history.
contract WatcherRegistryV21 {
    /// @dev Slots are 1-based: leaf `k` in `1 .. SLOTS`; the heap node of leaf `k` is `SLOTS - 1 + k`, and the root is
    /// node 1. `DEPTH = 16` means 65,536 leaves (see `SLOTS`).
    uint8 public constant DEPTH = 16;
    uint256 public constant SLOTS = 65_536;
    /// @dev `blockhash` reaches back 256 blocks (EVM rule) and the header is proved against it, so the draw window is
    /// exactly 256 blocks.
    uint16 public constant DRAW_BLOCKS = 256;
    /// @dev Rejection cap per seat (R3 section 3.2 leaves the value open; 16 is this build's choice).
    uint8 public constant MAX_ATTEMPTS = 16;
    /// @dev The largest number of seats a receipt can carry (the struct's fixed arrays).
    uint8 public constant MAX_K = 3;

    struct Checkpoint {
        uint64 number; // block number of the write
        uint256 sum; // the node's weight from this block on, until the next checkpoint
    }

    IDisputeToken public immutable token;
    uint64 public immutable unbondingPeriod;
    address public immutable deployer;
    /// @notice The dispute contract that opens watches and pays seats; set once after both are deployed.
    address public disputes;

    mapping(address => uint256) public bondOf;
    mapping(address => uint256) public pendingOf;
    mapping(address => uint64) public readyAt;
    /// @notice The latest T* of a receipt this watcher is seated in: nothing leaves before it (R3 item 1).
    mapping(address => uint64) public lockedUntil;
    /// @dev The watcher's leaf slot, 1-based; 0 while it has never deposited.
    mapping(address => uint32) public slotOf;
    uint32 public watcherCount;
    mapping(uint256 => address) public watcherAt; // leaf slot -> watcher (0 for an unused slot)
    mapping(uint256 => Checkpoint[]) private _sums; // heap node -> checkpoint history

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
        bool closed; // `close` ran (T* passed): no further payout
        bytes32 beacon; // prevRandao of block drawBlock, zero until the draw
        address[3] seats; // seat i -> watcher (zero: empty seat)
        bytes32[3] commitments; // seat i -> commitment (zero: none)
        bool[3] paid; // seat i -> the bounty was paid (once per seat)
    }

    mapping(bytes32 => Watch) private _watches;
    /// @notice `1 + seat index` of `who` in `requestId`'s draw, or 0 when not seated (one storage read for the pay path).
    mapping(bytes32 => mapping(address => uint8)) public seatIndexOf;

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

    constructor(IDisputeToken token_, uint64 unbondingPeriod_) {
        if (address(token_) == address(0)) revert ZeroAddress();
        if (unbondingPeriod_ == 0) revert BadCooldown();
        token = token_;
        unbondingPeriod = unbondingPeriod_;
        deployer = msg.sender;
    }

    modifier onlyDisputes() {
        if (msg.sender != disputes) revert NotDisputes(msg.sender);
        _;
    }

    /// @notice Name the tier-3 dispute contract. Only the deployer, only once; the dispute contract's constructor is
    /// deployed afterwards and calls `open`/`paySeat`/`close` on the money paths, so a wrong address fails loudly there.
    function setDisputes(address who) external {
        if (msg.sender != deployer) revert NotDeployer(msg.sender);
        if (disputes != address(0)) revert AlreadyWired(disputes);
        if (who == address(0)) revert ZeroAddress();
        disputes = who;
    }

    // ---- stake -----------------------------------------------------------------------------------------------------

    /// @notice The weight the tree holds for `who` right now: deposited stake not asked out. Pending money is on its way
    /// out after the cooldown and is not slashable in `AttesterBond` either, so it stops counting immediately.
    function weightOf(address who) public view returns (uint256) {
        return bondOf[who] - pendingOf[who];
    }

    /// @notice Put stake behind seat selection. The caller must have approved this contract. No bond may exceed
    /// `CifTypes.MAX_AMOUNT`, so the whole tree's sums fit a `uint256`.
    function deposit(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        uint256 bond = bondOf[msg.sender];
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

    /// @notice Pay out the pending amount once the cooldown has elapsed and no seat holds the watcher (R3 item 1).
    function withdraw() external returns (uint256 amount) {
        uint256 pending = pendingOf[msg.sender];
        if (pending == 0) revert NoPending();
        uint64 ready = readyAt[msg.sender];
        if (block.timestamp < ready) revert NotReady(ready);
        uint64 lock = lockedUntil[msg.sender];
        if (block.timestamp < lock) revert Locked(lock);
        pendingOf[msg.sender] = 0;
        readyAt[msg.sender] = 0;
        bondOf[msg.sender] -= pending;
        amount = pending;
        if (amount != 0) _push(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    // ---- the watch -------------------------------------------------------------------------------------------------

    /// @notice Open the watch for a settled tier-3 receipt. Only the dispute contract, at settlement.
    /// @param settleBlock the block whose stake snapshot the draw uses
    /// @param drawBlock `settleBlock + δ`, the block whose `prevRandao` is the beacon
    /// @param tStar the receipt's horizon; the bounty closes and the watcher locks end here
    /// @param commitDeadline T_c; commitments stop before it and no claim opens before it
    function open(
        bytes32 requestId,
        uint64 settleBlock,
        uint64 drawBlock,
        uint64 tStar,
        uint64 commitDeadline,
        uint256 bounty,
        uint32 steps,
        uint8 k
    ) external onlyDisputes {
        Watch storage w = _watches[requestId];
        if (w.tStar != 0) revert WatchExists(requestId);
        if (k == 0 || k > MAX_K) revert BadK(k);
        if (steps == 0) revert BadSteps(steps);
        if (drawBlock <= settleBlock) revert DrawTooEarly(drawBlock);
        if (commitDeadline >= tStar) revert TooEarly(tStar); // T_c must sit inside the horizon
        w.settleBlock = settleBlock;
        w.drawBlock = drawBlock;
        w.tStar = tStar;
        w.commitDeadline = commitDeadline;
        w.bounty = bounty;
        w.steps = steps;
        w.k = k;
        emit WatchOpened(requestId, settleBlock, drawBlock, commitDeadline, tStar);
    }

    /// @notice Draw the seats. Permissionless, one-shot, deterministic from block `drawBlock`'s `prevRandao`.
    /// Refused before `drawBlock` (the beacon does not exist yet) and after `drawBlock + 256` (its hash is out of the
    /// EVM's 256-block reach). A receipt whose draw nobody calls keeps no seats; its reservations are released at T*.
    /// @param header block `drawBlock`'s RLP-encoded execution header, whose keccak256 must be `blockhash(drawBlock)`
    function draw(bytes32 requestId, bytes calldata header) external {
        Watch storage w = _watches[requestId];
        if (w.tStar == 0) revert UnknownWatch(requestId);
        if (w.closed) revert WatchIsClosed(requestId);
        if (w.drawn) revert AlreadyDrawn(requestId);
        if (block.number <= w.drawBlock) revert DrawTooEarly(w.drawBlock);
        uint256 last = uint256(w.drawBlock) + DRAW_BLOCKS;
        if (block.number > last) revert DrawExpired(uint64(last));
        w.beacon = _beacon(w.drawBlock, header);
        w.drawn = true;
        _fill(requestId, w);
    }

    /// @dev Block `drawBlock`'s prevRandao, from a header that must hash to `blockhash(drawBlock)`.
    function _beacon(uint64 drawBlock, bytes calldata header) private view returns (bytes32 beacon) {
        bytes32 hash = blockhash(drawBlock);
        if (hash == 0) revert NoBeacon(drawBlock);
        if (keccak256(header) != hash) revert BadHeader(drawBlock);
        bool ok;
        (beacon, ok) = _prevRandao(header);
        if (!ok) revert BadHeader(drawBlock);
        if (beacon == 0) revert NoBeacon(drawBlock);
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

    /// @notice Mark seat `i` paid and return its bounty. Only the dispute contract, from `claimSeat` after the claim's
    /// winning `settle`.
    /// The reveal is the checkpoint state `state_j` itself, not its leaf: the leaf is recomputed here as the game's
    /// `keccak256(uint32 j || state_j)` at `j = checkpointIndex(requestId, i)`, so the index is bound by the hash and a
    /// leaf from any other index (the public state 0's, say) cannot open the commitment (review D14-WR-F2, 2026-11-11).
    /// The contract still checks only membership, never that the seat ran anything (CF1); what the binding adds is that
    /// a root leaked off chain before T_c cannot be sealed without that root's state at the seat's own index.
    function paySeat(
        bytes32 requestId,
        uint8 i,
        bytes32 rootChallenger,
        bytes32 salt,
        bytes calldata state,
        bytes32[] calldata path
    ) external onlyDisputes returns (uint256 amount) {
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
    /// (split out of paySeat, whose calldata arguments leave no stack room for these locals).
    function _checkpointLeaf(bytes32 requestId, uint8 i, bytes calldata state) private view returns (bytes32) {
        (uint32 j, bool required) = checkpointIndex(requestId, i);
        return required ? keccak256(abi.encodePacked(j, state)) : bytes32(0);
    }

    /// @notice End the watch at or after T*: no commitment or payout follows, and the watcher locks simply expire.
    /// Only the dispute contract, which also releases every seat reservation.
    function close(bytes32 requestId) external onlyDisputes {
        Watch storage w = _watches[requestId];
        if (w.tStar == 0) revert UnknownWatch(requestId);
        if (block.timestamp < w.tStar) revert TooEarly(w.tStar);
        if (w.closed) return;
        w.closed = true;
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

    /// @notice `who`'s weight as of block `blockNumber`, from the leaf's checkpoint history.
    function weightAt(address who, uint256 blockNumber) external view returns (uint256) {
        uint256 slot = slotOf[who];
        if (slot == 0) return 0;
        return _sumAt(SLOTS - 1 + slot, blockNumber);
    }

    /// @notice The whole pool's weight as of block `blockNumber`: the root's checkpoint at that block.
    function totalWeightAt(uint256 blockNumber) public view returns (uint256) {
        return _sumAt(1, blockNumber);
    }

    // ---- internals -------------------------------------------------------------------------------------------------

    /// @dev Set `who`'s current weight in its leaf and every ancestor. A slot is taken on the first write; its earlier
    /// blocks hold nothing, so a new watcher never counts at a block before it deposited.
    function _setWeight(address who) private {
        uint256 slot = slotOf[who];
        if (slot == 0) {
            if (watcherCount >= SLOTS) revert TooManyWatchers();
            watcherCount += 1;
            slot = watcherCount;
            slotOf[who] = uint32(slot);
            watcherAt[slot] = who;
        }
        uint256 node = SLOTS - 1 + slot;
        uint256 weight = weightOf(who);
        _write(node, weight);
        while (node > 1) {
            node >>= 1;
            _write(node, _sumAt(node * 2, block.number) + _sumAt(node * 2 + 1, block.number));
        }
    }

    /// @dev Append (or, within one block, overwrite) a node's checkpoint.
    function _write(uint256 node, uint256 sum) private {
        Checkpoint[] storage h = _sums[node];
        uint256 n = h.length;
        if (n != 0 && h[n - 1].number == uint64(block.number)) {
            h[n - 1].sum = sum;
        } else {
            h.push(Checkpoint(uint64(block.number), sum));
        }
    }

    /// @dev The node's weight as of `blockNumber`: the last checkpoint at or before it (0 before the first write).
    function _sumAt(uint256 node, uint256 blockNumber) private view returns (uint256) {
        Checkpoint[] storage h = _sums[node];
        uint256 lo;
        uint256 hi = h.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) >> 1;
            if (h[mid].number <= uint64(blockNumber)) lo = mid + 1;
            else hi = mid;
        }
        return lo == 0 ? 0 : h[lo - 1].sum;
    }

    /// @dev Descend the tree at the weights of block `blockNumber`: the leaf holding cumulative weight `point`. Node
    /// sums partition `[0, total)`, so a zero-weight leaf can never be picked while `total != 0`.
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
        return watcherAt[node - SLOTS + 1];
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
