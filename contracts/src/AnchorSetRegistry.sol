// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {IReceiver} from "cre/interfaces/IReceiver.sol";
import {IERC165} from "@openzeppelin/contracts@5.0.2/utils/introspection/IERC165.sol";
import {CifTypes} from "./CifTypes.sol";
import {IAnchorRegistry} from "./IAnchorRegistry.sol";
import {ReportLib} from "./ReportLib.sol";
import {Merkle} from "./Merkle.sol";
import {AttesterBond} from "./AttesterBond.sol";

/// @title AnchorSetRegistry: the on-chain trust root of the CIF protocol (v14 Section 4 made executable).
/// @notice Holds a hash-linked chain of anchor sets. A set is accepted when the oracle network's quorum signed a report
/// that carries it. Two ways in, chosen at deployment:
///  - direct mode (`publish`): the registry recovers the f+1 signatures itself against the roster it holds, so the trust
///    root is the genesis roster and nothing else. A roster change needs f_prev+1 members of the previous roster AND
///    f_new+1 members of the new one (possession), each signing a report under its own DON configuration.
///  - forwarder mode (`onReport`): the Chainlink KeystoneForwarder checked the quorum; the registry checks the forwarder,
///    the workflow owner, and that the workflow id is listed by the current head as an anchor publisher. Rotation of the
///    signing set is then Chainlink's to govern, and the rule "the old quorum authorises a new roster" is NOT enforced.
/// No owner, no upgrade path, no pause: a migration is a new deployment with a new pinned genesis.
contract AnchorSetRegistry is IAnchorRegistry, IReceiver {
    /// @dev The payload of every anchor-set report (kind 1). The workflow leaf and its path are used by forwarder mode
    /// and ignored by direct mode, where the quorum itself is the authority.
    struct AnchorReport {
        uint8 kind;
        uint256 chainId;
        address registry;
        CifTypes.AnchorBody body;
        CifTypes.VerifierLeaf workflow;
        bytes32[] workflowPath;
    }

    uint16 internal constant SCHEMA = 15;
    /// @dev The longest validity window an accepted set may carry when the collateral rules are on (r45.1): the set
    /// locks every named member's free stake until `validUntil`, and only `f + 1` of the new roster sign the rotation,
    /// so the non-signing members must not be able to be locked into the far future. Genesis is exempt (REG-3).
    uint64 public constant MAX_SET_WINDOW = 30 days;
    /// @dev r69 (R68-O1): how long after a roster stops governing its signatures can still freeze the registry. A roster
    /// governs while its publishers are the head's and stops when a set with other publishers is accepted; one that
    /// governs again is timely again, so the bound is on retired rosters. Without it, f+1 keys of any roster that ever
    /// authorised a set could freeze the registry at any later time, at no cost once their stake is withdrawn; with it,
    /// such evidence only slashes. Under a nonzero floor the hand-over also locks the outgoing roster's members for the
    /// window (`_lockOutgoing`), so a member that had not asked to unbond before the hand-over keeps its floor slashable
    /// for as long as its evidence can freeze. The lock deters double signing only: another slasher can still take that
    /// floor, and evidence from a quorum disjoint from the accepted set's signers freezes the registry and slashes nobody.
    /// It is as long as `MAX_SET_WINDOW`, so under a nonzero floor every set the outgoing roster authorised, the
    /// hand-over set included, expires before the window closes: evidence about any of them freezes while it is valid.
    uint64 public constant EVIDENCE_WINDOW = 30 days;
    /// @dev r69: the domain of the registry's offence keys in the bond (`AttesterBond.claimOffence`), apart from the
    /// hub's request ids, so the two slashers never settle each other's offences.
    bytes32 private constant D_ANCHOR_OFFENCE = keccak256("cif15/anchor-offence");

    address public immutable forwarder; // address(0): forwarder mode disabled
    address public immutable workflowOwner; // required owner of a forwarder-delivered workflow
    bool public immutable directEnabled;
    /// @dev Where the stake of a proven double-signing publisher lives; address(0) slashes nothing.
    AttesterBond public immutable bond;
    /// @dev Basis points of each proven publisher's free stake that burn on equivocation evidence, the rest to the
    /// beneficiary (v20.1 D10, the hub's D8 split). Never zero, at most 10,000.
    uint16 public immutable equivocationBurnBps;

    uint64 public override headSequence;
    bool public override frozen;

    mapping(uint64 => CifTypes.AnchorRecord) private _records;
    mapping(bytes32 => uint64) private _sequenceOfDigest;
    mapping(bytes32 => address[]) private _rosters;
    /// @dev r69: the block time at which the publishers `publishersDigest` last stopped being the head's; zero while they
    /// never have. Written by `_accept`, so both entrypoints keep it.
    mapping(bytes32 => uint64) private _tenureEnd;

    error NoEntrypoint();
    error NoWorkflowOwner();
    error DirectDisabled();
    error NotForwarder(address caller);
    error WrongWorkflowOwner(address owner);
    error WorkflowNotListed();
    error Frozen();
    error BadSchema(uint16 schema);
    error BadRoster();
    error BadFaultBound(uint8 f, uint256 n);
    error BadWindow();
    error OutsideWindow(uint256 nowTs, uint64 validFrom, uint64 validUntil);
    error GenesisSupersedes();
    error SequenceDoesNotAdvance(uint64 got, uint64 head);
    error SupersedesMismatch(bytes32 got, bytes32 want);
    error WrongKind(uint8 kind);
    error WrongDeployment();
    error WrongDon(uint32 donId, uint32 configVersion);
    error PayloadMismatch();
    error TooFewSigners(uint256 have, uint256 need);
    error UnexpectedRotationBundle();
    error UnknownSequence(uint64 sequence);
    error NotConflicting();
    error GenesisNotChallengeable();
    error DifferentPredecessor();
    error BadBurn(uint16 bps);
    error MemberBelowFloor(address who, uint256 have, uint256 need);
    error SetWindowTooLong(uint64 validUntil, uint256 latest);
    event EquivocationSlashed(uint64 indexed sequence, uint256 signers, uint256 total, address beneficiary);
    event Slashed(uint64 indexed sequence, address indexed signer, uint256 amount, address beneficiary);

    constructor(
        CifTypes.AnchorBody memory genesis,
        address forwarder_,
        address workflowOwner_,
        bool directEnabled_,
        AttesterBond bond_,
        uint16 equivocationBurnBps_
    ) {
        if (forwarder_ == address(0) && !directEnabled_) revert NoEntrypoint();
        if (forwarder_ != address(0) && workflowOwner_ == address(0)) revert NoWorkflowOwner();
        if (equivocationBurnBps_ == 0 || equivocationBurnBps_ > 10_000) revert BadBurn(equivocationBurnBps_);
        forwarder = forwarder_;
        workflowOwner = workflowOwner_;
        directEnabled = directEnabled_;
        bond = bond_;
        equivocationBurnBps = equivocationBurnBps_;
        _checkBody(genesis);
        if (genesis.supersedes != bytes32(0)) revert GenesisSupersedes();
        _checkWindow(genesis);
        bytes32 d = CifTypes.anchorDigest(genesis);
        _store(genesis, d, 0);
        headSequence = genesis.sequence;
        emit AnchorAccepted(
            genesis.sequence, d, CifTypes.publishersDigest(genesis.donId, genesis.configVersion, genesis.f, genesis.roster), false
        );
    }

    // ---------------------------------------------------------------------------------------------------------------
    // entrypoints
    // ---------------------------------------------------------------------------------------------------------------

    /// @notice Direct mode. `prev` is signed by f+1 of the head's roster under the head's DON configuration. When the
    /// set changes the publishers (DON, configuration, f or roster), `next` must also be signed by f_new+1 members of the
    /// new roster under the new configuration, over a report with the identical payload; otherwise `next` is empty.
    function publish(ReportLib.Bundle calldata prev, ReportLib.Bundle calldata next) external {
        if (!directEnabled) revert DirectDisabled();
        if (frozen) revert Frozen();
        AnchorReport memory r = abi.decode(ReportLib.payload(prev.rawReport), (AnchorReport));
        _checkReportHeader(r);
        (bytes32 d, bool changed) = _admit(r.body);
        CifTypes.AnchorRecord storage h = _records[headSequence];
        uint32 bitmap = _verifyBundle(prev, h.donId, h.configVersion, _rosters[h.publishersDigest], h.f);
        if (changed) {
            if (keccak256(ReportLib.payload(next.rawReport)) != keccak256(ReportLib.payload(prev.rawReport))) {
                revert PayloadMismatch();
            }
            _verifyBundle(next, r.body.donId, r.body.configVersion, r.body.roster, r.body.f);
        } else if (next.rawReport.length != 0 || next.context.length != 0 || next.sigs.length != 0) {
            revert UnexpectedRotationBundle();
        }
        _accept(r.body, d, changed, bitmap);
    }

    /// @notice Forwarder mode: called by the KeystoneForwarder after it verified the DON quorum.
    function onReport(bytes calldata metadata, bytes calldata report) external override {
        if (forwarder == address(0) || msg.sender != forwarder) revert NotForwarder(msg.sender);
        if (frozen) revert Frozen();
        (bytes32 workflowId,, address owner) = ReportLib.forwarderMetadata(metadata);
        if (owner != workflowOwner) revert WrongWorkflowOwner(owner);
        AnchorReport memory r = abi.decode(report, (AnchorReport));
        _checkReportHeader(r);
        CifTypes.AnchorRecord storage h = _records[headSequence];
        if (
            r.workflow.role != CifTypes.ROLE_ANCHOR_WORKFLOW || r.workflow.sha != workflowId
                || block.timestamp < r.workflow.validFrom || block.timestamp >= r.workflow.validUntil
                || !Merkle.verify(r.workflowPath, h.verifiersRoot, CifTypes.verifierLeaf(r.workflow))
        ) revert WorkflowNotListed();
        (bytes32 d, bool changed) = _admit(r.body);
        // the forwarder checked the signatures and does not pass them on, so a record accepted here carries no evidence of
        // which roster members signed it and cannot ground a slash (V16-O2)
        _accept(r.body, d, changed, 0);
    }

    /// @notice Evidence that the oracle network signed two different sets for one sequence: a report carrying a body that
    /// is not the accepted one at its sequence, signed by f+1 of the roster that governed that sequence. Anyone may submit
    /// it. While that roster still governs, or for `EVIDENCE_WINDOW` after it last stopped (r69), the evidence freezes
    /// the registry: nothing is accepted afterwards and `live()` is false. Later evidence does not freeze it.
    function reportEquivocation(ReportLib.Bundle calldata bundle) external {
        AnchorReport memory r = abi.decode(ReportLib.payload(bundle.rawReport), (AnchorReport));
        _checkReportHeader(r);
        CifTypes.AnchorRecord storage acc = _records[r.body.sequence];
        if (!acc.present) revert UnknownSequence(r.body.sequence);
        if (acc.supersedes == bytes32(0)) revert GenesisNotChallengeable();
        bytes32 d = CifTypes.anchorDigest(r.body);
        if (d == acc.digest) revert NotConflicting();
        if (r.body.supersedes != acc.supersedes) revert DifferentPredecessor();
        CifTypes.AnchorRecord storage pred = _records[_sequenceOfDigest[acc.supersedes]];
        uint32 bitmap = _verifyBundle(bundle, pred.donId, pred.configVersion, _rosters[pred.publishersDigest], pred.f);
        // r69 (R68-O1): a retired roster's keys can leak or be sold once its stake is gone, and nothing dates a
        // signature, so its evidence freezes only while it governs or within EVIDENCE_WINDOW of its last tenure
        if (!_timely(pred.publishersDigest)) {
            emit LateAnchorEquivocation(r.body.sequence, acc.digest, d, _tenureEnd[pred.publishersDigest]);
        } else if (!frozen) {
            // the freeze is one-way, but evidence is not: a report whose bitmaps do not intersect proves no individual
            // fault and must not foreclose a later one that names the same publisher twice
            frozen = true;
            emit AnchorEquivocation(r.body.sequence, acc.digest, d);
        }
        // a publisher that signed both the accepted set and this conflicting one proved it signed two digests for one
        // sequence; only that is provable against a named key, and only that is slashed, once per sequence (r69). The
        // finder is paid.
        if (address(bond) != address(0)) {
            _slashIntersection(r.body.sequence, acc.acceptedBitmap, bitmap, _rosters[pred.publishersDigest], msg.sender);
        }
    }

    // ---------------------------------------------------------------------------------------------------------------
    // views
    // ---------------------------------------------------------------------------------------------------------------

    function head() external view override returns (CifTypes.AnchorRecord memory) {
        return _records[headSequence];
    }

    function recordAt(uint64 sequence) external view override returns (CifTypes.AnchorRecord memory) {
        return _records[sequence];
    }

    function rosterOf(bytes32 publishersDigest) external view override returns (address[] memory) {
        return _rosters[publishersDigest];
    }

    function live() external view override returns (bool) {
        CifTypes.AnchorRecord storage h = _records[headSequence];
        return !frozen && block.timestamp >= h.validFrom && block.timestamp < h.validUntil;
    }

    /// @notice r69: when the publishers `publishersDigest` last stopped governing; zero while they never have.
    function tenureEnd(bytes32 publishersDigest) external view override returns (uint64) {
        return _tenureEnd[publishersDigest];
    }

    function supportsInterface(bytes4 interfaceId) external pure override returns (bool) {
        return interfaceId == type(IReceiver).interfaceId || interfaceId == type(IERC165).interfaceId;
    }

    // ---------------------------------------------------------------------------------------------------------------
    // internals
    // ---------------------------------------------------------------------------------------------------------------

    function _checkReportHeader(AnchorReport memory r) private view {
        if (r.kind != CifTypes.KIND_ANCHOR) revert WrongKind(r.kind);
        if (r.chainId != block.chainid || r.registry != address(this)) revert WrongDeployment();
    }

    /// @dev r69: do the publishers `pd` govern now, or did they stop less than `EVIDENCE_WINDOW` ago?
    function _timely(bytes32 pd) private view returns (bool) {
        if (pd == _records[headSequence].publishersDigest) return true;
        return block.timestamp < uint256(_tenureEnd[pd]) + EVIDENCE_WINDOW;
    }

    /// @dev Leg S0 (shape), S3 (sequence, supersedes) and S5 (window) of v14 Section 4.2.
    function _admit(CifTypes.AnchorBody memory b) private view returns (bytes32 d, bool changed) {
        _checkBody(b);
        CifTypes.AnchorRecord storage h = _records[headSequence];
        if (b.sequence <= headSequence) revert SequenceDoesNotAdvance(b.sequence, headSequence);
        if (b.supersedes != h.digest) revert SupersedesMismatch(b.supersedes, h.digest);
        _checkWindow(b);
        _checkCollateral(b);
        d = CifTypes.anchorDigest(b);
        changed = CifTypes.publishersDigest(b.donId, b.configVersion, b.f, b.roster) != h.publishersDigest;
    }

    function _verifyBundle(ReportLib.Bundle calldata bn, uint32 donId, uint32 configVersion, address[] memory roster, uint8 f)
        private
        pure
        returns (uint32 bitmap)
    {
        ReportLib.Meta memory m = ReportLib.meta(bn.rawReport);
        if (m.donId != donId || m.configVersion != configVersion) revert WrongDon(m.donId, m.configVersion);
        uint256 count;
        (bitmap, count) = ReportLib.quorum(ReportLib.signedDigest(bn.rawReport, bn.context), bn.sigs, roster);
        if (count < uint256(f) + 1) revert TooFewSigners(count, uint256(f) + 1);
    }

    /// @dev The hub's rule: only a key that signed both conflicting sets is slashed, for its whole slashable bond, split
    /// as the hub splits it (v20.1 D10): the beneficiary's share rounds down and the rest burns, so a publisher that
    /// reports itself, through any address, keeps at most the unburned fraction. Both bitmaps index `roster`: the
    /// accepted record and the evidence bundle were verified against the same predecessor. r69: and the hub's V20-O4,
    /// one bond answers one proved offence once. Signing two sets for one sequence is one offence however many
    /// conflicting bodies are filed; the bond settles it at the first slash, so neither a refiling nor another
    /// conflicting body for that sequence reaches stake deposited afterwards.
    function _slashIntersection(uint64 sequence, uint32 accepted, uint32 evidence, address[] memory roster, address beneficiary)
        private
    {
        bytes32 offence = keccak256(abi.encode(D_ANCHOR_OFFENCE, block.chainid, address(this), sequence));
        uint256 total;
        uint256 signers;
        for (uint256 i = 0; i < roster.length; ++i) {
            uint32 bit = uint32(1) << uint32(i);
            if ((accepted & bit) == 0 || (evidence & bit) == 0) continue;
            address who = roster[i];
            uint256 free = bond.claimOffence(offence, who);
            uint256 pay = (free * (10_000 - equivocationBurnBps)) / 10_000;
            uint256 burn = free - pay;
            uint256 taken;
            if (burn != 0) taken += bond.slash(who, burn, CifTypes.BURN_ADDRESS);
            if (pay != 0) taken += bond.slash(who, pay, beneficiary);
            if (taken == 0) continue;
            total += taken;
            ++signers;
            emit Slashed(sequence, who, taken, beneficiary);
        }
        emit EquivocationSlashed(sequence, signers, total, beneficiary);
    }

    function _checkBody(CifTypes.AnchorBody memory b) private pure {
        if (b.schema != SCHEMA) revert BadSchema(b.schema);
        uint256 n = b.roster.length;
        if (n == 0 || n > CifTypes.MAX_ROSTER) revert BadRoster();
        // BFT bound, as the forwarder enforces it: f >= 1 and n > 3f.
        if (b.f == 0 || n <= 3 * uint256(b.f)) revert BadFaultBound(b.f, n);
        for (uint256 i = 0; i < n; ++i) {
            if (b.roster[i] == address(0)) revert BadRoster();
            for (uint256 j = i + 1; j < n; ++j) {
                if (b.roster[i] == b.roster[j]) revert BadRoster();
            }
        }
        if (b.validFrom >= b.validUntil || b.maxReceiptAge == 0) revert BadWindow();
    }

    function _checkWindow(CifTypes.AnchorBody memory b) private view {
        if (block.timestamp < b.validFrom || block.timestamp >= b.validUntil) {
            revert OutsideWindow(block.timestamp, b.validFrom, b.validUntil);
        }
    }

    function _accept(CifTypes.AnchorBody memory b, bytes32 d, bool changed, uint32 bitmap) private {
        // r69: the head's publishers stop governing now, so their evidence window starts here and, under a nonzero
        // floor, their members stay locked through it. The window is counted from the hand-over even when their last
        // set had already expired: then f+1 honest members can still veto a hostile take-over by freezing.
        if (changed) {
            bytes32 out = _records[headSequence].publishersDigest;
            _tenureEnd[out] = uint64(block.timestamp);
            _lockOutgoing(_rosters[out]);
        }
        _store(b, d, bitmap);
        headSequence = b.sequence;
        _lockCollateral(b);
        emit AnchorAccepted(
            b.sequence, d, CifTypes.publishersDigest(b.donId, b.configVersion, b.f, b.roster), changed
        );
    }

    /// @dev r45 (V20-O2): with a bond attached and a nonzero floor, a rotation may name only members that hold at
    /// least `liveFreeFloor` as slashable stake, and the accepted set locks what they hold until it expires. The
    /// genesis set is the trust root and is published before any deposit exists, so the constructor is exempt. The
    /// floor is a deployment parameter: zero (the pre-r45 behaviour) turns both rules off.
    function _checkCollateral(CifTypes.AnchorBody memory b) private view {
        if (address(bond) == address(0)) return;
        uint256 floor = bond.liveFreeFloor();
        if (floor == 0) return;
        // the accepted set locks every member's funds, and only f+1 of the new roster sign its rotation, so a
        // far-future expiry would time-lock the non-signing members: bound it (r45.1)
        uint256 latest = block.timestamp + MAX_SET_WINDOW;
        if (uint256(b.validUntil) > latest) revert SetWindowTooLong(b.validUntil, latest);
        for (uint256 i = 0; i < b.roster.length; ++i) {
            uint256 have = bond.slashableOf(b.roster[i]);
            if (have < floor) revert MemberBelowFloor(b.roster[i], have, floor);
        }
    }

    /// @dev A lock only extends and ends by itself (AttesterBond.lockUntil), so re-publishing an overlapping set
    /// needs no bookkeeping here.
    function _lockCollateral(CifTypes.AnchorBody memory b) private {
        if (address(bond) == address(0) || bond.liveFreeFloor() == 0) return;
        for (uint256 i = 0; i < b.roster.length; ++i) {
            bond.lockUntil(b.roster[i], b.validUntil);
        }
    }

    /// @dev r69: the outgoing roster's evidence can freeze the registry for `EVIDENCE_WINDOW` after the hand-over, so its
    /// members stay locked that long: an unbond request must leave the floor (`AttesterBond.requiredFreeFloor`). A lock
    /// restores nothing: a member whose slashable stake was already below the floor stays there. Only an unlocked member
    /// gets there, and a member named by a non-genesis set is unlocked only after that set expired. The window runs from
    /// the hand-over, whoever signed it, and the lock holds the members that did not sign it too, so it is bounded by
    /// the window, as r45.1 bounds the incoming one.
    function _lockOutgoing(address[] storage roster) private {
        if (address(bond) == address(0) || bond.liveFreeFloor() == 0) return;
        uint64 until = uint64(block.timestamp) + EVIDENCE_WINDOW;
        for (uint256 i = 0; i < roster.length; ++i) {
            bond.lockUntil(roster[i], until);
        }
    }

    function _store(CifTypes.AnchorBody memory b, bytes32 d, uint32 bitmap) private {
        bytes32 pd = CifTypes.publishersDigest(b.donId, b.configVersion, b.f, b.roster);
        if (_rosters[pd].length == 0) _rosters[pd] = b.roster;
        _records[b.sequence] = CifTypes.AnchorRecord({
            present: true,
            digest: d,
            supersedes: b.supersedes,
            validFrom: b.validFrom,
            validUntil: b.validUntil,
            maxReceiptAge: b.maxReceiptAge,
            donId: b.donId,
            configVersion: b.configVersion,
            f: b.f,
            publishersDigest: pd,
            runtimeClassesRoot: b.runtimeClassesRoot,
            modelsRoot: b.modelsRoot,
            devicesRoot: b.devicesRoot,
            verifiersRoot: b.verifiersRoot,
            vendorRootsRoot: b.vendorRootsRoot,
            policyDigest: b.policyDigest,
            jsonBodyDigest: b.jsonBodyDigest,
            acceptedBitmap: bitmap
        });
        _sequenceOfDigest[d] = b.sequence;
    }
}
