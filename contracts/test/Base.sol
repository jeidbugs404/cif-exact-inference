// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {KeystoneForwarder} from "cre/KeystoneForwarder.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {AnchorSetRegistry} from "../src/AnchorSetRegistry.sol";
import {InferenceHub, IERC20Min} from "../src/InferenceHub.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";
import {IInferenceConsumer, IFinalityListener} from "../src/IInferenceConsumer.sol";
import {IReceiptDisputes} from "../src/IReceiptDisputes.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {DisputeBisection, IDisputeToken} from "../src/DisputeBisection.sol";
import {WatcherRegistry} from "../src/WatcherRegistry.sol";
import {ToyTraceSpec} from "./ToyTraceSpec.sol";
import {ITraceSpec} from "../src/ITraceSpec.sol";

contract TestToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address s, uint256 a) external virtual returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function transfer(address to, uint256 a) external virtual returns (bool) {
        balanceOf[msg.sender] -= a;
        balanceOf[to] += a;
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external virtual returns (bool) {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}

/// @dev A consumer that records what it was told and can be told to misbehave.
contract RecordingConsumer is IInferenceConsumer, IFinalityListener {
    address public hub;
    uint256 public calls;
    uint256 public finals;
    bool public revertOnCall;
    bool public burnGas;
    IInferenceConsumer.Result public last;
    bytes public lastOutput;

    function setHub(address h) external {
        hub = h;
    }

    function set(bool r, bool b) external {
        revertOnCall = r;
        burnGas = b;
    }

    function approveToken(TestToken t, address spender, uint256 a) external {
        t.approve(spender, a);
    }

    function ask(InferenceHub h, InferenceHub.RequestParams calldata p) external returns (bytes32) {
        return h.request(p);
    }

    function onCertifiedInference(Result calldata res, bytes calldata output) external {
        require(!revertOnCall, "consumer reverts");
        if (burnGas) {
            while (true) {}
        }
        calls++;
        last = res;
        lastOutput = output;
    }

    function onInferenceFinal(bytes32) external {
        finals++;
    }
}

/// @notice Shared fixture: four oracle signers (f = 1), the real KeystoneForwarder, a registry and a hub.
abstract contract Base is Test {
    uint32 constant DON = 7;
    uint32 constant CFG = 1;
    uint8 constant F = 1;
    bytes10 constant WF_NAME = bytes10("cifappr");

    uint256[] internal keys;
    address[] internal roster;
    address internal wfOwner = address(0xA11CE);
    bytes32 internal apprWf = keccak256("appraisal-workflow-v1");
    bytes32 internal anchorWf = keccak256("anchor-workflow-v1");

    KeystoneForwarder internal fwd;
    TestToken internal token;
    AttesterBond internal bond;
    AnchorSetRegistry internal reg;
    InferenceHub internal hub;
    /// @dev Set before `_deployAll` to deploy tier 3: the toy trace specification and the dispute contract the hub names.
    bool internal withT3;
    ToyTraceSpec internal toySpec;
    ReceiptDispute internal t3;
    /// @dev v21 D14: the watcher registry, deployed only by a fixture that turns D14 on (`_d14()`).
    WatcherRegistry internal watchers;

    address internal treasury = address(0x7EA5);
    address internal requester = address(0xB0B);

    // table content of the genesis set
    CifTypes.ModelLeaf internal model;
    CifTypes.RuntimeLeaf internal runtime;
    CifTypes.VerifierLeaf internal apprLeaf;
    CifTypes.VerifierLeaf internal anchorLeaf;
    bytes32 internal otherModelLeaf; // a second leaf in the models table, to exercise two-leaf proofs

    function _setUpKeys(uint256 n, uint256 seed) internal {
        delete keys;
        delete roster;
        for (uint256 i = 0; i < n; ++i) {
            uint256 k = uint256(keccak256(abi.encode("cif15 test key", seed, i)));
            keys.push(k);
            roster.push(vm.addr(k));
        }
    }

    // ---- merkle for two-leaf tables ------------------------------------------------------------------------------
    function _node(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(abi.encodePacked(a, b)) : keccak256(abi.encodePacked(b, a));
    }

    function _one(bytes32 leaf) internal pure returns (bytes32 root, bytes32[] memory path) {
        return (leaf, new bytes32[](0));
    }

    function _two(bytes32 leaf, bytes32 sibling) internal pure returns (bytes32 root, bytes32[] memory path) {
        path = new bytes32[](1);
        path[0] = sibling;
        root = _node(leaf, sibling);
    }

    // ---- report plumbing -----------------------------------------------------------------------------------------
    function _raw(
        bytes32 execId,
        uint32 don,
        uint32 cfg,
        bytes32 wf,
        bytes10 name,
        address owner,
        bytes2 reportId,
        uint32 ts,
        bytes memory payload
    ) internal pure returns (bytes memory) {
        return abi.encodePacked(uint8(1), execId, ts, don, cfg, wf, name, owner, reportId, payload);
    }

    function _sigs(bytes memory raw, bytes memory ctx, uint256[] memory who) internal pure returns (bytes[] memory out) {
        bytes32 h = keccak256(abi.encodePacked(keccak256(raw), ctx));
        out = new bytes[](who.length);
        for (uint256 i = 0; i < who.length; ++i) {
            (uint8 v, bytes32 r, bytes32 s) = vm.sign(who[i], h);
            out[i] = abi.encodePacked(r, s, v - 27);
        }
    }

    /// @dev One signer's signature over `digest`, encoded `r || s || v-27` as the bundles carry them.
    function _sig(uint256 key, bytes32 digest) internal view returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v - 27);
    }

    function _firstF1() internal view returns (uint256[] memory w) {
        w = new uint256[](F + 1);
        for (uint256 i = 0; i < w.length; ++i) w[i] = keys[i];
    }

    /// @dev r40: a first-`count` signer set, for rosters whose floor is above 2f+1.
    function _firstN(uint256 count) internal view returns (uint256[] memory w) {
        w = new uint256[](count);
        for (uint256 i = 0; i < count; ++i) w[i] = keys[i];
    }

    /// @dev r40: the direct-mode tier-2 floor is t = floor((n + f) / 2) + 1, so a settle that must succeed carries t signatures.
    function _firstT() internal view returns (uint256[] memory w) {
        w = new uint256[](2 * uint256(F) + 1);
        for (uint256 i = 0; i < w.length; ++i) w[i] = keys[i];
    }

    function _bundle(bytes memory raw, uint256[] memory who) internal view returns (ReportLib.Bundle memory b) {
        b.rawReport = raw;
        b.context = abi.encode("ctx", block.chainid);
        b.sigs = _sigs(raw, b.context, who);
    }

    // ---- genesis -------------------------------------------------------------------------------------------------
    function _body(uint64 seq, bytes32 supersedes, uint64 validFrom, uint64 validUntil)
        internal
        view
        returns (CifTypes.AnchorBody memory b)
    {
        (bytes32 mroot,) = _two(CifTypes.modelLeaf(model), otherModelLeaf);
        (bytes32 rroot,) = _one(CifTypes.runtimeLeaf(runtime));
        (bytes32 vroot,) = _two(CifTypes.verifierLeaf(apprLeaf), CifTypes.verifierLeaf(anchorLeaf));
        b = CifTypes.AnchorBody({
            schema: 15,
            sequence: seq,
            supersedes: supersedes,
            validFrom: validFrom,
            validUntil: validUntil,
            maxReceiptAge: 1 hours,
            donId: DON,
            configVersion: CFG,
            f: F,
            roster: roster,
            runtimeClassesRoot: rroot,
            modelsRoot: mroot,
            devicesRoot: keccak256("devices"),
            verifiersRoot: vroot,
            vendorRootsRoot: keccak256("vendor roots"),
            policyDigest: keccak256("policy"),
            jsonBodyDigest: keccak256("v14 json body")
        });
    }

    function _deployAll(bool directEnabled, bool useForwarder, uint16 feeBps) internal {
        _deployAllN(4, directEnabled, useForwarder, feeBps);
    }

    /// @dev r40: the same fixture over a roster of `rosterN` members, for rosters larger than 3f + 1.
    function _deployAllN(uint256 rosterN, bool directEnabled, bool useForwarder, uint16 feeBps) internal {
        vm.warp(1_800_000_000);
        _setUpKeys(rosterN, 1);
        model = CifTypes.ModelLeaf({
            modelRoot: _modelRoot(),
            manifestDigest: keccak256("manifest v3"),
            manifestVersion: 3,
            ownerKey: address(0x0A0E)
        });
        otherModelLeaf = keccak256("some other model leaf");
        runtime = CifTypes.RuntimeLeaf({
            runtimeClass: keccak256("tdx+h100cc / vllm-0.9 / det-kernels"),
            imageSha256: keccak256("image"),
            tee: 1,
            status: CifTypes.STATUS_ADMITTED
        });
        apprLeaf = CifTypes.VerifierLeaf({
            role: CifTypes.ROLE_APPRAISAL_WORKFLOW, sha: apprWf, validFrom: 0, validUntil: type(uint64).max
        });
        anchorLeaf = CifTypes.VerifierLeaf({
            role: CifTypes.ROLE_ANCHOR_WORKFLOW, sha: anchorWf, validFrom: 0, validUntil: type(uint64).max
        });

        fwd = new KeystoneForwarder();
        fwd.addForwarder(address(fwd));
        fwd.setConfig(DON, CFG, F, roster);

        token = _newToken();
        bond = new AttesterBond(IToken(address(token)), 7 days, _liveFreeFloor());
        CifTypes.AnchorBody memory g = _body(1, bytes32(0), uint64(block.timestamp - 1 days), uint64(block.timestamp + 30 days));
        reg = new AnchorSetRegistry(g, useForwarder ? address(fwd) : address(0), wfOwner, directEnabled, bond, 5_000);
        IReceiptDisputes disputes;
        ITraceSpec spec;
        if (withT3) spec = _newSpec();
        // v21 D14: a fixture that wants assigned watchers deploys the registry before the dispute contract; the default
        // leaves it zero and every D14 path in `ReceiptDispute` is skipped (k = 0, the pre-D14 behaviour).
        if (withT3 && _d14()) watchers = new WatcherRegistry(IDisputeToken(address(token)), 7 days, 1, 60); // S5: cMin 60 s
        // under `--isolate` every call from this contract is a transaction and moves its nonce; measure it on this call
        uint64 n = vm.getNonce(address(this));
        bond.addSlasher(address(reg));
        if (withT3) {
            uint64 step = vm.getNonce(address(this)) - n;
            // the hub and the dispute contract name each other, and the dispute contract must already be the bond's
            // reserver, and not a slasher (v20.1 D13), when it is created: after the next call (`step`) come the hub,
            // then the dispute contract
            disputes = IReceiptDisputes(vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + step + 1));
            bond.setReserver(address(disputes)); // v20 D1: named before the dispute contract is created and the set frozen
        }
        hub = new InferenceHub(
            IERC20Min(address(token)), reg, useForwarder ? address(fwd) : address(0), wfOwner, directEnabled, treasury, feeBps, bond,
            disputes, 5_000
        );
        if (withT3) {
            t3 = new ReceiptDispute(hub, spec, runtime.runtimeClass, _timing(), 1 hours, 100, 2000, _defendBps(), ReceiptDispute.Economics({indemnityBps: 1000, penaltyBps: 2000, minPenalty: 1, settleGrace: _settleGrace()}), _watchParams(), _deferredSpecId());
            require(address(t3) == address(disputes), "t3 address");
            if (address(watchers) != address(0)) {
                _preWireWatchers();
                watchers.setDisputes(address(t3));
            }
        }
        bond.addSlasher(address(hub));
        bond.freezeSlashers();
    }

    /// @dev The bond contract's free-stake floor while a reservation is live (v20.1 D12); off unless a fixture sets one.
    function _liveFreeFloor() internal pure virtual returns (uint256) {
        return 0;
    }

    /// @dev The defender's share tier 3 is deployed with, in basis points of a losing challenger's bond.
    function _defendBps() internal pure virtual returns (uint16) {
        return 5000;
    }

    /// @dev v21 D14: does this fixture deploy assigned watchers? Off by default, so every pre-D14 test keeps its meaning.
    function _d14() internal pure virtual returns (bool) {
        return false;
    }

    /// @dev v22 S4: called after the registry is deployed and before `setDisputes`. The VRF fixture calls `setBeacon`
    /// here: the registry accepts a beacon only while `disputes` is zero, which is exactly this window.
    function _preWireWatchers() internal virtual {}

    /// @dev v22 tier 3D: the deferred profile's id this fixture deploys tier 3 with. Zero by default (tier 3D off), so
    /// every earlier test keeps its meaning.
    function _deferredSpecId() internal pure virtual returns (bytes32) {
        return bytes32(0);
    }

    /// @dev v21 D14's parameters. Read after `_deployAll` has deployed the registry when `_d14()` is true; a zero struct
    /// turns D14 off. The default is the pre-D14 deployment.
    function _watchParams() internal view virtual returns (ReceiptDispute.Watchers memory) {
        return ReceiptDispute.Watchers({registry: address(0), k: 0, w: 0, drawDelay: 0, blockSeconds: 0, commitWindow: 0});
    }

    /// @dev The settle grace S tier 3 is deployed with (v20 D6).
    function _settleGrace() internal pure virtual returns (uint64) {
        return 30 minutes;
    }

    /// @dev The game clock tier 3 is deployed with (v21 D16). The default is r18's timing: answer 60 s, turn 30 s, a
    /// decision window equal to the turn window and no overtime, so every pre-D16 test keeps its meaning. A fixture
    /// that tests overtime overrides it.
    function _timing() internal pure virtual returns (DisputeBisection.Timing memory) {
        return DisputeBisection.Timing(60, 30, 30, 0, 0);
    }

    /// @dev The trace specification tier 3 is deployed with: the toy runtime unless a fixture substitutes a real one.
    /// v22 M1: the fixture's steps-per-unit goes onto the toy specification here, before the dispute contract is built
    /// and reads it once, following `_deferredSpecId()`. (Not later in `_deployAll`: the dispute contract's address is
    /// predicted from the nonce after exactly one more call, so an extra call there would break the wiring.)
    function _newSpec() internal virtual returns (ITraceSpec) {
        toySpec = new ToyTraceSpec();
        toySpec.setStepsPerUnit(_stepsPerUnit());
        return toySpec;
    }

    /// @dev v22 M1: the steps one unit buys under the fixture's trace specification. Zero by default, so the
    /// specification does not bind units to steps and every earlier test keeps its expected values.
    function _stepsPerUnit() internal pure virtual returns (uint256) {
        return 0;
    }

    /// @dev The registered model's root; a fixture whose trace specification reads the model image substitutes its root.
    function _modelRoot() internal view virtual returns (bytes32) {
        return keccak256("weights: acme-llm-8b-int4");
    }

    /// @dev The payment token every contract of the fixture uses; a test may substitute a misbehaving one.
    function _newToken() internal virtual returns (TestToken) {
        return new TestToken();
    }

    // ---- a standard request and its receipt ------------------------------------------------------------------------
    function _params() internal view returns (InferenceHub.RequestParams memory p) {
        p = InferenceHub.RequestParams({
            modelRoot: model.modelRoot,
            tier: CifTypes.TIER_T1,
            k: 1,
            maxAnchorLag: 0,
            runtimeClass: bytes32(0),
            queryCommitment: keccak256("query ciphertext"),
            recipientsDigest: keccak256("recipient enclave keys"),
            paramsDigest: keccak256("temperature=0;max_tokens=256"),
            maxUnits: 1000,
            unitPrice: 10,
            deadline: uint64(block.timestamp + 1 days),
            finalityWindow: 0,
            revealOutput: true,
            callbackGas: 300_000,
            callback: address(0)
        });
    }

    function _ask(address who, InferenceHub.RequestParams memory p) internal returns (bytes32 id) {
        token.mint(who, uint256(p.unitPrice) * p.maxUnits);
        vm.startPrank(who);
        token.approve(address(hub), type(uint256).max);
        id = hub.request(p);
        vm.stopPrank();
    }

    function _receipt(bytes32 id, InferenceHub.RequestParams memory p, bytes memory output, uint32 units, uint32 bitmap)
        internal
        view
        returns (CifTypes.Receipt memory r)
    {
        CifTypes.AnchorRecord memory rec = reg.head();
        r = CifTypes.Receipt({
            chainId: block.chainid,
            hub: address(hub),
            requestId: id,
            anchorSequence: reg.headSequence(),
            anchorDigest: rec.digest,
            modelRoot: p.modelRoot,
            manifestDigest: model.manifestDigest,
            runtimeClass: runtime.runtimeClass,
            tier: p.tier,
            k: p.k,
            attesterBitmap: bitmap,
            queryCommitment: p.queryCommitment,
            recipientsDigest: p.recipientsDigest,
            paramsDigest: p.paramsDigest,
            outputCommitment: CifTypes.outputCommitment(id, output),
            units: units,
            evidenceRoot: keccak256("evidence"),
            appraisalDigest: keccak256("appraisal"),
            executedAt: uint64(block.timestamp - 5),
            payeesDigest: bytes32(0)
        });
    }

    function _proofs() internal view returns (CifTypes.Proofs memory pr) {
        (, bytes32[] memory mp) = _two(CifTypes.modelLeaf(model), otherModelLeaf);
        (, bytes32[] memory rp) = _one(CifTypes.runtimeLeaf(runtime));
        (, bytes32[] memory wp) = _two(CifTypes.verifierLeaf(apprLeaf), CifTypes.verifierLeaf(anchorLeaf));
        pr = CifTypes.Proofs({model: model, modelPath: mp, runtime: runtime, runtimePath: rp, workflow: apprLeaf, workflowPath: wp});
    }

    function _report(CifTypes.Receipt memory r, bytes memory output, CifTypes.Proofs memory pr)
        internal
        pure
        returns (bytes memory)
    {
        return abi.encode(InferenceHub.ReceiptReport({kind: CifTypes.KIND_RECEIPT, receipt: r, output: output, proofs: pr, payees: bytes("")}));
    }

    function _wrap(bytes memory payload, bytes32 execId) internal view returns (bytes memory) {
        return _raw(execId, DON, CFG, apprWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload);
    }
}
