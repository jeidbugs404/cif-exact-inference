// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {AttesterBond} from "../src/AttesterBond.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {Base} from "../test/Base.sol";
import {TraceKit} from "../test/TraceKit.sol";

/// @dev Blinded tests for T3-22 (the deferred trace) and T3-23 (root binding, `bindAndDefend`), written from
/// RULES-T3 lines 500-518 only. Every expectation cites `// RULES <n>`; a refusal whose rule names no error
/// expects any revert, and a refusal test breaks exactly one rule (RULES preamble (v22)).
abstract contract T3FBase is Base, TraceKit {
    /// @dev ToyTraceSpec.specId(): the deployment's eager specification (RULES 501, `spec.specId()`).
    bytes32 internal constant EAGER_SPEC = keccak256("cif17/spec/toy-vm/v1");
    /// @dev The fixture's deferred profile id; nonzero turns tier 3D on (RULES 500-501).
    bytes32 internal constant DEFERRED_SPEC = keccak256("cif17/spec/deferred-toy/v1");
    /// @dev RULES preamble (v22): D_LEAF_TRACE = keccak256("cif17/leaf/trace").
    bytes32 internal constant D_LEAF_TRACE = keccak256("cif17/leaf/trace");

    /// @dev Free stake the attester deposits; L = I + R + K is ~103 on the fixture's terms.
    uint256 internal constant ATT_STAKE = 1_000_000;
    uint32 internal constant STEPS = 8;
    address internal constant CHALLENGER = address(0xCA11E);
    bytes32 internal constant EXEC_ID = keccak256("indep-t3f-report");

    /// @dev One settled tier-3 request and the two traces the fixture holds: the receipt's (`resp`) and the
    /// challenger's (`ch`), which agree on state 0 and differ at state `STEPS`.
    struct Settled {
        bytes32 id;
        InferenceHub.RequestParams p;
        CifTypes.Receipt r;
        CifTypes.TraceLeaf leaf;
        Trace resp;
        Trace ch;
    }

    /// @dev RULES preamble (v22): a trace leaf's hash is
    /// keccak256(abi.encode(D_LEAF_TRACE, traceRoot, steps, specId, finalStateHash)).
    function _leafTrace(bytes32 traceRoot, uint32 steps, bytes32 specId, bytes32 finalStateHash)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(D_LEAF_TRACE, traceRoot, steps, specId, finalStateHash));
    }

    /// @dev The tier-3 request terms (RULES 278-280): runtimeClass equals `disputes.runtimeClass()`,
    /// finalityWindow at least `minChallengeWindow()` (1 hours in this fixture), k is 1.
    function _p3() internal view returns (InferenceHub.RequestParams memory p) {
        p = _params();
        p.tier = 3;
        p.k = 1;
        p.runtimeClass = runtime.runtimeClass;
        p.finalityWindow = uint64(1 hours);
        p.maxUnits = 10;
        p.unitPrice = 10;
    }

    /// @dev Stake for the receipt's attester (roster[0]): T3-3 settles only with L of free stake (RULES 301-303).
    function _fundAttester() internal {
        address a = roster[0];
        token.mint(a, ATT_STAKE);
        vm.startPrank(a);
        token.approve(address(bond), ATT_STAKE);
        bond.deposit(ATT_STAKE);
        vm.stopPrank();
    }

    function _newRequest() internal returns (bytes32 id, InferenceHub.RequestParams memory p) {
        p = _p3();
        id = _ask(requester, p);
        _fundAttester();
    }

    /// @dev The receipt's trace is honest except at its last state, so the receipt's outputCommitment (its trace's
    /// final state) differs from the challenger's honest final state (T3-5's watcher case, RULES 323-326).
    function _traces(bytes32 id, InferenceHub.RequestParams memory p)
        internal
        view
        returns (Trace memory resp, Trace memory ch)
    {
        bytes memory init = toySpec.initialState(id, p.queryCommitment, p.paramsDigest, p.modelRoot);
        uint128 seed = _dec(init);
        resp = _trace(_corrupt(_states(seed, STEPS), STEPS));
        ch = _trace(_states(seed, STEPS));
    }

    /// @dev Build a tier-3 report and its leaf without submitting it (all view-only), so a refusal test can put
    /// `vm.expectRevert` immediately before the one call that must revert.
    /// Mode D requires the single attester bit among the recovered signers (RULES 281-282): bit 0 is
    /// roster[0] = keys[0], which `_firstF1` signs. The leaf is proved into `evidenceRoot` as one leaf (empty path),
    /// per RULES preamble (v22); `finalStateHash` is `keccak256` of the final state (RULES 72).
    function _buildT3(
        bytes32 id,
        InferenceHub.RequestParams memory p,
        bytes memory finalState,
        bytes32 leafTraceRoot,
        bytes32 leafSpecId,
        bytes32[] memory path
    ) internal view returns (CifTypes.Receipt memory r, CifTypes.TraceLeaf memory leaf, bytes memory payload) {
        bytes32 fh = keccak256(finalState);
        r = _receipt(id, p, finalState, 1, 1);
        r.evidenceRoot = _leafTrace(leafTraceRoot, STEPS, leafSpecId, fh);
        leaf = CifTypes.TraceLeaf({traceRoot: leafTraceRoot, steps: STEPS, specId: leafSpecId, finalStateHash: fh});
        payload = abi.encode(
            ReceiptDispute.TraceReport({
                kind: CifTypes.KIND_RECEIPT,
                receipt: r,
                output: finalState,
                proofs: _proofs(),
                payees: bytes(""),
                trace: leaf,
                tracePath: path
            })
        );
    }

    function _settleT3(
        bytes32 id,
        InferenceHub.RequestParams memory p,
        bytes memory finalState,
        bytes32 leafTraceRoot,
        bytes32 leafSpecId,
        bytes32[] memory path
    ) internal returns (CifTypes.Receipt memory r, CifTypes.TraceLeaf memory leaf) {
        bytes memory payload;
        (r, leaf, payload) = _buildT3(id, p, finalState, leafTraceRoot, leafSpecId, path);
        hub.settle(_bundle(_wrap(payload, EXEC_ID), _firstF1()));
    }

    /// @dev The report payload of a receipt whose leaf is proved as one leaf (empty path), for a refusal test
    /// that must place `vm.expectRevert` immediately before `hub.settle`.
    function _reportPayload(
        bytes32 id,
        InferenceHub.RequestParams memory p,
        bytes memory finalState,
        bytes32 leafTraceRoot,
        bytes32 leafSpecId
    ) internal view returns (bytes memory payload) {
        (, , payload) = _buildT3(id, p, finalState, leafTraceRoot, leafSpecId, new bytes32[](0));
    }

    /// @dev T3-4: open a claim with the settled leaf, the stored receipt, and a trace from the specified start
    /// state; the challenger pays 2B (RULES 311-313).
    function _challenge(bytes32 id, CifTypes.Receipt memory r, CifTypes.TraceLeaf memory leaf, Trace memory ch, address who)
        internal
        returns (bytes32 claimId)
    {
        ReceiptDispute.Opening memory o;
        o.receipt = r;
        o.trace = leaf;
        o.rootChallenger = ch.root;
        o.first = _at(ch, 0);
        o.last = _at(ch, ch.st.length - 1);
        token.mint(who, 1_000);
        vm.startPrank(who);
        token.approve(address(t3), type(uint256).max);
        token.approve(address(t3.game()), type(uint256).max);
        claimId = t3.challenge(o);
        vm.stopPrank();
    }

    /// @dev A deferred settlement (zero leaf trace root) and a claim over it: the receipt's trace root is known
    /// only to the fixture, so the attester must bind `s.resp.root` (RULES 504-506).
    function _deferredClaim() internal returns (Settled memory s, bytes32 claimId) {
        s.p = _p3();
        s.id = _ask(requester, s.p);
        _fundAttester();
        (s.resp, s.ch) = _traces(s.id, s.p);
        (s.r, s.leaf) = _settleT3(s.id, s.p, s.resp.st[STEPS], bytes32(0), DEFERRED_SPEC, new bytes32[](0));
        claimId = _challenge(s.id, s.r, s.leaf, s.ch, CHALLENGER);
    }
}

/// @dev Tier 3 deployed with a nonzero `deferredSpecId` (RULES 500): the tier 3D rules are on.
contract T3FDeferred is T3FBase {
    function setUp() public {
        withT3 = true;
        _deployAll(true, false, 100);
    }

    function _deferredSpecId() internal pure override returns (bytes32) {
        return DEFERRED_SPEC;
    }

    // ---- T3-22: the deferred trace ---------------------------------------------------------------------------
    /// RULES 501-504: a leaf whose specId is the deferred id is accepted with a zero trace root; the settlement
    /// records its hash as `settledTraceOf` and makes the receipt LIVE (RULES 288-289, 295).
    function test_T3_22_deferredLeafWithZeroRootSettles() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _newRequest();
        (Trace memory resp,) = _traces(id, p);
        _settleT3(id, p, resp.st[STEPS], bytes32(0), DEFERRED_SPEC, new bytes32[](0));
        assertEq(uint256(t3.statusOf(id)), 1);
        assertEq(t3.settledTraceOf(id), _leafTrace(bytes32(0), STEPS, DEFERRED_SPEC, keccak256(resp.st[STEPS])));
    }

    /// RULES 502-503: the deferred id comes exactly with a zero root, so a nonzero root is `BadTraceRoot(id)`.
    function test_T3_22_deferredLeafWithNonzeroRootRefused() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _newRequest();
        (Trace memory resp,) = _traces(id, p);
        bytes memory payload = _reportPayload(id, p, resp.st[STEPS], resp.root, DEFERRED_SPEC);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadTraceRoot.selector, id));
        hub.settle(_bundle(_wrap(payload, EXEC_ID), _firstF1()));
    }

    /// RULES 502-503: the eager id comes exactly with a nonzero root, so a zero root is `BadTraceRoot(id)`.
    function test_T3_22_eagerLeafWithZeroRootRefused() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _newRequest();
        (Trace memory resp,) = _traces(id, p);
        bytes memory payload = _reportPayload(id, p, resp.st[STEPS], bytes32(0), EAGER_SPEC);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadTraceRoot.selector, id));
        hub.settle(_bundle(_wrap(payload, EXEC_ID), _firstF1()));
    }

    /// RULES 501-502: `checkTrace` also accepts the leaf's own (eager) specId, with the nonzero root it requires;
    /// RULES 504-505: such a claim's `rootDefender` is nonzero, so it is an eager claim.
    function test_T3_22_eagerLeafWithNonzeroRootSettles() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _newRequest();
        (Trace memory resp, Trace memory ch) = _traces(id, p);
        (CifTypes.Receipt memory r, CifTypes.TraceLeaf memory leaf) =
            _settleT3(id, p, resp.st[STEPS], resp.root, EAGER_SPEC, new bytes32[](0));
        assertEq(uint256(t3.statusOf(id)), 1);
        bytes32 claimId = _challenge(id, r, leaf, ch, CHALLENGER);
        ReceiptDispute.Challenge memory c = t3.challengeOf(claimId);
        assertEq(c.rootDefender, resp.root);
    }

    /// RULES 504-506: a claim on a deferred receipt is exactly the claim whose `rootDefender` is zero, and that
    /// zero is not a Merkle root of the receipt's states.
    function test_T3_22_deferredClaimHasZeroRootDefender() public {
        (Settled memory s, bytes32 claimId) = _deferredClaim();
        ReceiptDispute.Challenge memory c = t3.challengeOf(claimId);
        assertEq(c.requestId, s.id);
        assertEq(c.rootDefender, bytes32(0));
        assertTrue(s.resp.root != bytes32(0));
    }

    // ---- T3-23: root binding ---------------------------------------------------------------------------------
    /// RULES 512-514: while no root is bound, a zero-root answer is `NotBound(claimId)`, even from the attester.
    function test_T3_23_unboundDeferredClaimRefusesZeroRoot() public {
        (Settled memory s, bytes32 claimId) = _deferredClaim();
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotBound.selector, claimId));
        vm.prank(roster[0]);
        t3.defend(claimId, _at(s.resp, 0), _at(s.resp, STEPS));
        assertEq(t3.boundRoot(s.id), bytes32(0));
    }

    /// RULES 512-514: only the receipt's attester may answer an unbound deferred claim; anyone else is
    /// `NotAttester(claimId)`.
    function test_T3_23_onlyAttesterBindsDeferredRoot() public {
        (Settled memory s, bytes32 claimId) = _deferredClaim();
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotAttester.selector, claimId));
        vm.prank(address(0xBAD));
        t3.bindAndDefend(claimId, s.resp.root, _at(s.resp, 0), _at(s.resp, STEPS));
        assertEq(t3.boundRoot(s.id), bytes32(0));
    }

    /// RULES 512-514: a stranger that passes no root breaks both of the deferred claim's checks, and the rule orders
    /// neither, so any revert conforms (RULES preamble (v22)).
    // AMBIGUOUS: `NotAttester` (the caller is not the receipt's attester) and `NotBound` (the root argument is zero)
    // both apply to one call; RULES 514 names both without saying which is checked first.
    function test_T3_23_strangerZeroRootRevertsEitherWay() public {
        (Settled memory s, bytes32 claimId) = _deferredClaim();
        vm.expectRevert();
        vm.prank(address(0xBAD));
        t3.bindAndDefend(claimId, bytes32(0), _at(s.resp, 0), _at(s.resp, STEPS));
        assertEq(t3.boundRoot(s.id), bytes32(0));
    }

    /// RULES 514-515: the attester's nonzero root is stored in `boundRoot`, emitted as `RootBound(requestId, root)`,
    /// and is the root the answer is made against.
    function test_T3_23_bindAndDefendBindsRootAndAnswers() public {
        (Settled memory s, bytes32 claimId) = _deferredClaim();
        bytes32 root = s.resp.root;
        vm.expectEmit(true, false, false, true, address(t3));
        emit ReceiptDispute.RootBound(s.id, root);
        vm.prank(roster[0]);
        t3.bindAndDefend(claimId, root, _at(s.resp, 0), _at(s.resp, STEPS));
        assertEq(t3.boundRoot(s.id), root);
        DisputeBisection.Claim memory c = t3.game().claimOf(claimId);
        assertEq(c.rootRespondent, root);
        assertEq(uint256(c.stage), 2);
    }

    /// RULES 515-516: binding and answering are one call, so a revert in the game's answer leaves no binding.
    /// (The answer fails after `defend`'s checks pass: the challenger's root proves state 0 but not the receipt's
    /// final state; T3-23 names no error for that failure, so any revert conforms, RULES preamble (v22).)
    function test_T3_23_answerRevertUndoesBinding() public {
        (Settled memory s, bytes32 claimId) = _deferredClaim();
        vm.expectRevert();
        vm.prank(roster[0]);
        t3.bindAndDefend(
            claimId, s.ch.root, _sp(s.resp.st[0], s.ch.paths[0]), _sp(s.resp.st[STEPS], s.ch.paths[STEPS])
        );
        assertEq(t3.boundRoot(s.id), bytes32(0));
        DisputeBisection.Claim memory c = t3.game().claimOf(claimId);
        assertEq(uint256(c.stage), 1);
    }

    /// RULES 516: a bound root is never replaced.
    // AMBIGUOUS: the second call also breaks the game's own stage rule (the claim is already answered, RULES 194),
    // and RULES 516 orders `AlreadyBound` against that violation nowhere, so any revert conforms.
    function test_T3_23_boundRootIsNeverReplaced() public {
        (Settled memory s, bytes32 claimId) = _deferredClaim();
        bytes32 root = s.resp.root;
        vm.prank(roster[0]);
        t3.bindAndDefend(claimId, root, _at(s.resp, 0), _at(s.resp, STEPS));
        vm.expectRevert();
        vm.prank(roster[0]);
        t3.bindAndDefend(claimId, s.ch.root, _at(s.resp, 0), _at(s.resp, STEPS));
        assertEq(t3.boundRoot(s.id), root);
        DisputeBisection.Claim memory c = t3.game().claimOf(claimId);
        assertEq(c.rootRespondent, root);
    }

    /// RULES 509-510: `bindAndDefend` carries `defend`'s checks, so an unknown claim is `UnknownChallenge(claimId)`.
    function test_T3_23_unknownClaimRefused() public {
        (Settled memory s,) = _deferredClaim();
        bytes32 unknown = keccak256("indep: no such claim");
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.UnknownChallenge.selector, unknown));
        t3.bindAndDefend(unknown, s.resp.root, _at(s.resp, 0), _at(s.resp, STEPS));
        assertEq(t3.boundRoot(s.id), bytes32(0));
    }

    /// RULES 509-510: `bindAndDefend(claimId, 0, ...)` is `defend`, so an output claim whose last state does not
    /// open to the receipt's `outputCommitment` is `OutputNotCommitted(claimId)` (RULES 318-319).
    function test_T3_23_outputNotCommittedAppliesToBindAndDefend() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _newRequest();
        (Trace memory resp, Trace memory ch) = _traces(id, p);
        (CifTypes.Receipt memory r, CifTypes.TraceLeaf memory leaf) =
            _settleT3(id, p, resp.st[STEPS], resp.root, EAGER_SPEC, new bytes32[](0));
        bytes32 claimId = _challenge(id, r, leaf, ch, CHALLENGER);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.OutputNotCommitted.selector, claimId));
        t3.bindAndDefend(claimId, bytes32(0), _at(resp, 0), _at(ch, STEPS));
        assertEq(t3.boundRoot(id), bytes32(0));
    }
}

/// @dev Tier 3 deployed with `deferredSpecId == 0` (the default): the tier 3D check is inert (RULES 503-504).
contract T3FEager is T3FBase {
    function setUp() public {
        withT3 = true;
        _deployAll(true, false, 100);
    }

    /// RULES 503-504: with `deferredSpecId == 0` the `BadTraceRoot` check is inert, so a zero root with the eager
    /// id settles and the deployment behaves as before.
    function test_T3_22_zeroDeferredIdMakesCheckInert() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _newRequest();
        (Trace memory resp,) = _traces(id, p);
        _settleT3(id, p, resp.st[STEPS], bytes32(0), EAGER_SPEC, new bytes32[](0));
        assertEq(t3.deferredSpecId(), bytes32(0));
        assertEq(uint256(t3.statusOf(id)), 1);
        assertEq(t3.settledTraceOf(id), _leafTrace(bytes32(0), STEPS, EAGER_SPEC, keccak256(resp.st[STEPS])));
    }

    /// RULES 510-512: a claim is eager when its `rootDefender` is nonzero *or* `deferredSpecId == 0`, so here a
    /// zero `rootDefender` claim is still eager: a nonzero root argument is `AlreadyBound(claimId)`.
    /// RULES 511: `defend` (a zero root) answers with the committed root, which is zero, so no state can prove
    /// against it; T3-23 names no error for that failure and any revert conforms (RULES preamble (v22)).
    function test_T3_23_zeroDeferredIdZeroRootClaimIsEager() public {
        (bytes32 id, InferenceHub.RequestParams memory p) = _newRequest();
        (Trace memory resp, Trace memory ch) = _traces(id, p);
        (CifTypes.Receipt memory r, CifTypes.TraceLeaf memory leaf) =
            _settleT3(id, p, resp.st[STEPS], bytes32(0), EAGER_SPEC, new bytes32[](0));
        bytes32 claimId = _challenge(id, r, leaf, ch, CHALLENGER);
        ReceiptDispute.Challenge memory c = t3.challengeOf(claimId);
        assertEq(c.rootDefender, bytes32(0));
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.AlreadyBound.selector, claimId));
        t3.bindAndDefend(claimId, resp.root, _at(resp, 0), _at(resp, STEPS));
        vm.expectRevert();
        t3.defend(claimId, _at(resp, 0), _at(resp, STEPS));
        assertEq(t3.boundRoot(id), bytes32(0));
    }
}

/// @dev A fixture whose deferred id equals the eager `specId`: the constructor must refuse it (RULES 500-501).
contract T3FConflict is T3FBase {
    function setUp() public {}

    function _deferredSpecId() internal pure override returns (bytes32) {
        return EAGER_SPEC;
    }

    /// @dev The whole fixture deployment as one external call, so `vm.expectRevert` sees this call revert:
    /// the constructor's refusal must not be hidden behind the fixture's earlier successful calls.
    function deployConflict() external {
        _deployAll(true, false, 100);
    }

    /// RULES 500-501: a nonzero `deferredSpecId` equal to the eager `specId` is `BadParams("deferred spec")`;
    /// the fixture is otherwise conforming, so this is the only rule the deployment breaks.
    function test_T3_22_constructorRefusesDeferredEqualToEager() public {
        withT3 = true;
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.BadParams.selector, "deferred spec"));
        this.deployConflict();
    }
}
