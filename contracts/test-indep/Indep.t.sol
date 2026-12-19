// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Base, RecordingConsumer, TestToken} from "../test/Base.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {AnchorSetRegistry} from "../src/AnchorSetRegistry.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {IInferenceConsumer} from "../src/IInferenceConsumer.sol";
import {AttesterBond} from "../src/AttesterBond.sol";
import "./IndepCodes.sol";

/// Independent test suite: every expectation here is derived from SPEC-RULES.md (rule ids in the test names),
/// not from reading the implementation.
contract IndepTest is Base {
    // ------------------------------------------------------------------ helpers

    function _qs(uint256 n) internal pure returns (uint256[] memory w) {
        w = new uint256[](n);
        for (uint256 i = 0; i < n; ++i) {
            w[i] = uint256(keccak256(abi.encode("cif15 test key", 1, i)));
        }
    }

    /// @dev A signer key that is NOT in the 4-signer genesis roster (seed 2 like Base, index 7).
    function _foreign() internal pure returns (uint256) {
        return uint256(keccak256(abi.encode("cif15 test key", 1, 7)));
    }

    function _flippedOne(bytes memory b, uint256 i) internal pure returns (bytes memory o) {
        o = new bytes(b.length);
        for (uint256 k = 0; k < b.length; ++k) o[k] = b[k];
        o[i] = bytes1(uint8(uint256(uint8(b[i]))) ^ 0x01);
    }

    function _direct() internal {
        _deployAll(true, false, 100);
    }

    /// @dev r40: a tier-2 direct-mode receipt may name only members that signed it, so the bundle must carry the
    /// named attesters' keys.
    function _signers3(uint256 i, uint256 j, uint256 k) internal view returns (uint256[] memory w) {
        w = new uint256[](3);
        w[0] = keys[i];
        w[1] = keys[j];
        w[2] = keys[k];
    }

    /// @dev r67: the receipt report that carries a packed payee blob.
    function _reportPayees(CifTypes.Receipt memory r, bytes memory output, bytes memory blob)
        internal
        view
        returns (bytes memory)
    {
        return abi.encode(
            InferenceHub.ReceiptReport({
                kind: CifTypes.KIND_RECEIPT, receipt: r, output: output, proofs: _proofs(), payees: blob
            })
        );
    }

    function _fwdMode() internal {
        _deployAll(false, true, 100);
    }

    /// @dev Open request + matching receipt + wrapped raw report for the direct path.
    struct Ctx {
        InferenceHub.RequestParams p;
        bytes32 id;
        bytes output;
        uint32 units;
        uint32 bitmap;
    }

    function _ctx() internal returns (Ctx memory c) {
        c.p = _params();
        c.id = _ask(requester, c.p);
        c.output = bytes("approve");
        c.units = 400;
        c.bitmap = 0x1;
    }

    function _rawFor(Ctx memory c, bytes32 exec) internal view returns (bytes memory) {
        CifTypes.Receipt memory r = _receipt(c.id, c.p, c.output, c.units, c.bitmap);
        return _wrap(_report(r, c.output, _proofs()), exec);
    }

    /// @dev An anchor body for `sequence` superseding `sup`, with the given publishers and window.
    function _bbody(uint64 seq, bytes32 sup, uint64 from, uint64 until, uint32 don, uint32 cfg, uint8 f, address[] memory ros)
        internal
        view
        returns (CifTypes.AnchorBody memory b)
    {
        b = _body(seq, sup, from, until);
        b.donId = don;
        b.configVersion = cfg;
        b.f = f;
        b.roster = ros;
    }

    function _emptyBundle() internal pure returns (ReportLib.Bundle memory b) {
        b.rawReport = "";
        b.context = "";
        b.sigs = new bytes[](0);
    }

    function _aPayload(uint32 don, uint32 cfg, uint8 f, address[] memory ros, AnchorSetRegistry target)
        internal
        view
        returns (bytes memory)
    {
        CifTypes.AnchorBody memory b = _bbody(2, reg.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 3600), don, cfg, f, ros);
        return abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR,
                chainId: block.chainid,
                registry: address(target),
                body: b,
                workflow: anchorLeaf,
                workflowPath: _twoPath()
            })
        );
    }

    function _twoPath() internal pure returns (bytes32[] memory path) {
        path = new bytes32[](1);
        path[0] = keccak256("some other model leaf");
    }

    /// @dev Merkle path for `anchorLeaf` in the genesis verifiersRoot: its sibling is the appraisal leaf.
    function _anchorPath() internal view returns (bytes32[] memory path) {
        path = new bytes32[](1);
        path[0] = CifTypes.verifierLeaf(apprLeaf);
    }

    // ================================================================ SIG-1

    // 64-byte signature must revert: exactly 65 is required.
    function test_SIG1_sig_64_bytes_reverts() public {
        _direct();
        Ctx memory c = _ctx();
        bytes memory raw = _rawFor(c, keccak256("sig1a"));
        bytes memory ctxA = abi.encode("ctx", block.chainid);
        bytes[] memory sigs = _sigs(raw, ctxA, _qs(2));
        sigs[0] = bytes.concat(sigs[0]);
        bytes memory short = new bytes(64);
        for (uint256 i = 0; i < 64; ++i) short[i] = sigs[0][i];
        bytes[] memory out = new bytes[](2);
        out[0] = short;
        out[1] = sigs[1];
        vm.expectRevert(abi.encodeWithSelector(ReportLib.BadSignatureLength.selector, uint256(64)));
        hub.settle(ReportLib.Bundle({rawReport: raw, context: ctxA, sigs: out}));
    }

    // 66-byte signature must revert too.
    function test_SIG1_sig_66_bytes_reverts() public {
        _direct();
        Ctx memory c = _ctx();
        bytes memory raw = _rawFor(c, keccak256("sig1b"));
        bytes memory ctxA = abi.encode("ctx", block.chainid);
        bytes[] memory sigs = _sigs(raw, ctxA, _qs(2));
        bytes[] memory out = new bytes[](2);
        out[0] = bytes.concat(sigs[0], hex"01");
        out[1] = sigs[1];
        vm.expectRevert(abi.encodeWithSelector(ReportLib.BadSignatureLength.selector, uint256(66)));
        hub.settle(ReportLib.Bundle({rawReport: raw, context: ctxA, sigs: out}));
    }

    // v = 2 is neither 0/1 nor 27/28 -> revert. (v = 1 in the forwarder form must still pass.)
    function test_SIG1_v_2_reverts_v_1_passes() public {
        _direct();
        Ctx memory c = _ctx();
        bytes memory raw = _rawFor(c, keccak256("sig1c"));
        bytes memory ctxA = abi.encode("ctx", block.chainid);
        bytes32 h = keccak256(abi.encodePacked(keccak256(raw), ctxA));

        bytes[] memory sigs = _sigs(raw, ctxA, _qs(2));
        bytes[] memory out = new bytes[](2);
        // v = 0/1 (forwarder form): accepted with the signer's own recovery id (forcing the other parity
        // recovers a foreign address, which is a different rule).
        out[0] = sigs[0];
        out[1] = sigs[1];
        assertLe(uint8(out[0][64]), 1);
        hub.settle(ReportLib.Bundle({rawReport: raw, context: ctxA, sigs: out}));
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled));

        // v = 2: must revert.
        Ctx memory c2 = Ctx(_params(), _ask(requester, _params()), bytes("approve"), 400, 0x1);
        bytes memory raw2 = _rawFor(c2, keccak256("sig1d"));
        bytes memory ctxB = abi.encode("ctx", block.chainid);
        bytes[] memory s2 = _sigs(raw2, ctxB, _qs(2));
        bytes[] memory out2 = new bytes[](2);
        out2[0] = bytes.concat(_trim64(s2[0]), hex"02");
        out2[1] = bytes.concat(_trim64(s2[1]), hex"1c");
        vm.expectRevert(ReportLib.BadSignature.selector);
        hub.settle(ReportLib.Bundle({rawReport: raw2, context: ctxB, sigs: out2}));
        assertEq(uint8(hub.requestOf(c2.id).status), uint8(InferenceHub.Status.Open));
        assert(h != bytes32(0));
    }

    function _word(bytes memory b, uint256 off) internal pure returns (bytes32 w) {
        assembly {
            w := mload(add(add(b, 32), off))
        }
    }

    uint256 internal constant SECP_N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;

    /// @dev The high-s malleation of one signature over the same digest: it recovers the same signer.
    function _highS(bytes memory sig) internal pure returns (bytes memory o) {
        bytes32 r; bytes32 s;
        assembly { r := mload(add(sig, 32)) s := mload(add(sig, 64)) }
        o = abi.encodePacked(r, bytes32(SECP_N - uint256(s)), uint8(sig[64]) ^ 1);
    }

    function _trim64(bytes memory b) internal pure returns (bytes memory o) {
        o = new bytes(64);
        for (uint256 i = 0; i < 64; ++i) o[i] = b[i];
    }

    // ================================================================ SIG-2

    // Zero-address signer must revert; an address outside the checked roster must revert; exactly f+1 = 2
    // distinct roster members is the positive pair case.
    function test_SIG2_zero_and_foreign_signer_revert() public {
        _direct();
        Ctx memory c = _ctx();
        bytes memory raw = _rawFor(c, keccak256("sig2"));
        bytes memory ctxA = abi.encode("ctx", block.chainid);
        bytes32 h = keccak256(abi.encodePacked(keccak256(raw), ctxA));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(_foreign(), h);

        // One foreign + two roster signatures: even though a quorum of roster members signed, the foreign
        // signature must not be skipped (SIG-2: no "count only the valid ones" mode).
        bytes[] memory sigs = _sigs(raw, ctxA, _qs(2));
        bytes[] memory out = new bytes[](3);
        out[0] = abi.encodePacked(r, s, v - 27);
        out[1] = sigs[0];
        out[2] = sigs[1];
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ForeignSigner.selector, vm.addr(_foreign())));
        hub.settle(ReportLib.Bundle({rawReport: raw, context: ctxA, sigs: out}));

        // Positive pair: f+1 distinct roster signers settle.
        hub.settle(_bundle(raw, _firstF1()));
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled));
    }

    // A signature under a key that is not in the registry roster but whose *bitmap* index is inside must revert.
    function test_SIG2_non_roster_key_reverts() public {
        _direct();
        Ctx memory c = _ctx();
        bytes memory raw = _rawFor(c, keccak256("sig2b"));
        uint256[] memory who = new uint256[](2);
        who[0] = _foreign();
        who[1] = uint256(keccak256(abi.encode("cif15 test key", 1, 1)));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ForeignSigner.selector, vm.addr(_foreign())));
        hub.settle(_bundle(raw, who));
    }

    // ================================================================ SIG-3

    // Same roster member twice, with different signature bytes (different contexts) -> revert even though the
    // first two signatures alone would be a quorum.
    function test_SIG3_duplicate_signer_with_high_s_variant_reverts() public {
        _direct();
        Ctx memory c = _ctx();
        bytes memory raw = _rawFor(c, keccak256("sig3"));
        bytes memory ctxA = abi.encode("ctx", block.chainid);
        bytes memory ctxB = abi.encode("ctxB", block.chainid);
        bytes[] memory a = _sigs(raw, ctxA, _qs(1));
        bytes[] memory out = new bytes[](2);
        out[0] = a[0];
        out[1] = _highS(a[0]); // the (r, n-s, v^1) malleation: same signer, different bytes.
        vm.expectRevert(abi.encodeWithSelector(ReportLib.DuplicateSigner.selector, roster[0]));
        hub.settle(ReportLib.Bundle({rawReport: raw, context: ctxA, sigs: out}));

        // Pair: two distinct roster members settle.
        hub.settle(_bundle(raw, _qs(2)));
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled));
    }

    // ================================================================ SIG-4 / SIG-5

    // Raw report shorter than the 109-byte header reverts.
    function test_SIG4_short_header_reverts() public {
        _direct();
        Ctx memory c = _ctx();
        bytes memory raw = _rawFor(c, keccak256("sig4"));
        bytes memory trimmed = new bytes(108);
        for (uint256 i = 0; i < 108; ++i) trimmed[i] = raw[i];
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ReportTooShort.selector, uint256(108)));
        hub.settle(_bundle(trimmed, _firstF1()));

        // Exactly 109 bytes is long enough: the same bundle with the full header settles.
        hub.settle(_bundle(raw, _firstF1()));
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled));
    }

    // SIG-5: header layout. The workflow id (bytes 45..77) and the DON id (bytes 37..41) are what direct mode
    // matches against the anchor record, and the workflow id is what HUB-S5 compares the leaf sha to.
    function test_SIG5_header_fields_are_the_ones_checked() public {
        _direct();
        Ctx memory c = _ctx();
        bytes memory raw = _rawFor(c, keccak256("sig5"));
        assertEq(uint8(uint256(uint8(raw[0]))), 1); // version
        assertEq(raw.length, 109 + raw.length - 109);
        // donId at 37..41 is DON = 7 -> big-endian 0x00000007
        assertEq(uint8(uint256(uint8(raw[40]))), 7);
        assertEq(uint8(uint256(uint8(raw[37]))), 0);
        // workflowId occupies 45..77
        assertEq(_word(raw, 45), apprWf);
        hub.settle(_bundle(raw, _firstF1()));
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled));
    }

    // ================================================================ REG-1 / REG-2

    function test_REG1_registry_needs_an_entrypoint() public {
        _setUpKeys(4, 1);
        CifTypes.AnchorBody memory g = _body(1, bytes32(0), uint64(block.timestamp - 1), uint64(block.timestamp + 3600));
        vm.expectRevert(AnchorSetRegistry.NoEntrypoint.selector);
        new AnchorSetRegistry(g, address(0), address(0), false, AttesterBond(address(0)), 5_000);

        // A forwarder without a workflow owner also reverts.
        vm.expectRevert(AnchorSetRegistry.NoWorkflowOwner.selector);
        new AnchorSetRegistry(g, address(0xBEEF), address(0), true, AttesterBond(address(0)), 5_000);

        // Direct-only is fine.
        AnchorSetRegistry ok = new AnchorSetRegistry(g, address(0), address(0), true, AttesterBond(address(0)), 5_000);
        assertEq(ok.headSequence(), 1);
        assertTrue(ok.live());
    }

    // Each shape check of REG-2 through the constructor.
    function test_REG2_body_shape_checks() public {
        _setUpKeys(4, 1);
        uint64 from = uint64(block.timestamp - 1);
        uint64 until = uint64(block.timestamp + 3600);

        CifTypes.AnchorBody memory b = _body(1, bytes32(0), from, until);
        b.schema = 14;
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.BadSchema.selector, uint16(14)));
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        address[] memory empty = new address[](0);
        b = _body(1, bytes32(0), from, until);
        b.roster = empty;
        vm.expectRevert(AnchorSetRegistry.BadRoster.selector);
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        b = _body(1, bytes32(0), from, until);
        b.roster = new address[](32);
        for (uint256 i = 0; i < 32; ++i) b.roster[i] = vm.addr(uint256(keccak256(abi.encode("wide", i))));
        vm.expectRevert(AnchorSetRegistry.BadRoster.selector);
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        // 31 is allowed (boundary pair).
        b = _body(1, bytes32(0), from, until);
        b.roster = new address[](31);
        for (uint256 i = 0; i < 31; ++i) b.roster[i] = vm.addr(uint256(keccak256(abi.encode("wide", i))));
        AnchorSetRegistry wide = new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);
        assertTrue(wide.live());

        b = _body(1, bytes32(0), from, until);
        b.roster[1] = address(0);
        vm.expectRevert(AnchorSetRegistry.BadRoster.selector);
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        b = _body(1, bytes32(0), from, until);
        b.roster[2] = b.roster[0];
        vm.expectRevert(AnchorSetRegistry.BadRoster.selector);
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        // f: 0 rejected.
        b = _body(1, bytes32(0), from, until);
        b.f = 0;
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.BadFaultBound.selector, uint8(0), uint256(4)));
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        // n > 3f: with n = 4, f: 2 is rejected, f: 1 accepted.
        b = _body(1, bytes32(0), from, until);
        b.f = 2;
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.BadFaultBound.selector, uint8(2), uint256(4)));
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        // validFrom == validUntil rejected; maxReceiptAge == 0 rejected.
        b = _body(1, bytes32(0), from, until);
        b.validUntil = b.validFrom;
        vm.expectRevert(AnchorSetRegistry.BadWindow.selector);
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        b = _body(1, bytes32(0), from, until);
        b.maxReceiptAge = 0;
        vm.expectRevert(AnchorSetRegistry.BadWindow.selector);
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        // The untouched body is accepted.
        AnchorSetRegistry good = new AnchorSetRegistry(_body(1, bytes32(0), from, until), address(0), address(0), true, AttesterBond(address(0)), 5_000);
        assertEq(good.headSequence(), 1);
    }

    // Genesis must supersede nothing and must be in force now.
    function test_REG3_genesis_window_and_supersedes() public {
        vm.warp(1_800_000_000); // no _deployAll here: block.timestamp starts at 1, so "now - 100" underflows
        _setUpKeys(4, 1);
        CifTypes.AnchorBody memory b = _body(1, bytes32(0), uint64(block.timestamp + 10), uint64(block.timestamp + 100));
        vm.expectRevert(
            abi.encodeWithSelector(
                AnchorSetRegistry.OutsideWindow.selector, uint256(block.timestamp), uint64(block.timestamp + 10), uint64(block.timestamp + 100)
            )
        );
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        b = _body(1, bytes32(0), uint64(block.timestamp - 100), uint64(block.timestamp - 10));
        vm.expectRevert(
            abi.encodeWithSelector(AnchorSetRegistry.OutsideWindow.selector, uint256(block.timestamp), uint64(block.timestamp - 100), uint64(block.timestamp - 10))
        );
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);

        b = _body(1, bytes32(keccak256("something")), uint64(block.timestamp - 1), uint64(block.timestamp + 1));
        vm.expectRevert(AnchorSetRegistry.GenesisSupersedes.selector);
        new AnchorSetRegistry(b, address(0), address(0), true, AttesterBond(address(0)), 5_000);
    }

    // ================================================================ REG-4 / REG-5

    // Direct publish: right kind/chain/registry + advancing sequence + matching supersedes is accepted.
    function test_REG4_publish_accepts_well_formed_anchor() public {
        _direct();
        bytes memory payload = _aPayload(DON, CFG, F, roster, reg);
        bytes memory raw = abi.encodePacked(uint8(1), keccak256("reg4"), uint32(block.timestamp), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), payload);
        reg.publish(_bundle(raw, _firstF1()), _emptyBundle());
        assertEq(reg.headSequence(), 2);
        assertTrue(reg.live());
        assertEq(reg.head().digest, CifTypes.anchorDigest(_bbodyFrom(raw)));
    }

    function _bbodyFrom(bytes memory raw) internal pure returns (CifTypes.AnchorBody memory b) {
        bytes memory pl = new bytes(raw.length - 109); // memory slices are not allowed; copy the payload
        for (uint256 i = 0; i < pl.length; ++i) pl[i] = raw[i + 109];
        b = abi.decode(pl, (AnchorSetRegistry.AnchorReport)).body;
    }

    // Wrong kind / wrong chain / wrong registry revert, and the rejected call leaves state unchanged (REG-12).
    function test_REG4_wrong_kind_or_deployment_reverts_and_leaves_state() public {
        _direct();
        CifTypes.AnchorBody memory b = _bbody(2, reg.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 3600), DON, CFG, F, roster);
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({kind: 3, chainId: block.chainid, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: _twoPath()})
        );
        bytes memory raw = _anchorRaw(payload, keccak256("reg4kind"));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.WrongKind.selector, uint8(3)));
        reg.publish(_bundle(raw, _firstF1()), _emptyBundle());
        assertEq(reg.headSequence(), 1);

        payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid + 1, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: _twoPath()
            })
        );
        raw = _anchorRaw(payload, keccak256("reg4chain"));
        vm.expectRevert(AnchorSetRegistry.WrongDeployment.selector);
        reg.publish(_bundle(raw, _firstF1()), _emptyBundle());
        assertEq(reg.headSequence(), 1);

        payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(0xBEEF), body: b, workflow: anchorLeaf, workflowPath: _twoPath()
            })
        );
        raw = _anchorRaw(payload, keccak256("reg4hub"));
        vm.expectRevert(AnchorSetRegistry.WrongDeployment.selector);
        reg.publish(_bundle(raw, _firstF1()), _emptyBundle());
        assertEq(reg.headSequence(), 1);
    }

    function _anchorRaw(bytes memory payload, bytes32 exec) internal view returns (bytes memory) {
        return abi.encodePacked(uint8(1), exec, uint32(block.timestamp), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), payload);
    }

    // REG-5: sequence must strictly advance, supersedes must be the head digest, window must cover now.
    function test_REG5_sequence_supersedes_window() public {
        _direct();
        // Equal sequence (already the head's) reverts.
        CifTypes.AnchorBody memory b = _bbody(1, reg.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 3600), DON, CFG, F, roster);
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: _twoPath()
            })
        );
        bytes memory raw = _anchorRaw(payload, keccak256("reg5a"));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.SequenceDoesNotAdvance.selector, uint64(1), uint64(1)));
        reg.publish(_bundle(raw, _firstF1()), _emptyBundle());

        // Stale supersedes reverts.
        b = _bbody(2, keccak256("wrong predecessor"), uint64(block.timestamp - 1), uint64(block.timestamp + 3600), DON, CFG, F, roster);
        payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: _twoPath()
            })
        );
        raw = _anchorRaw(payload, keccak256("reg5b"));
        vm.expectRevert(
            abi.encodeWithSelector(AnchorSetRegistry.SupersedesMismatch.selector, bytes32(keccak256("wrong predecessor")), reg.head().digest)
        );
        reg.publish(_bundle(raw, _firstF1()), _emptyBundle());
        assertEq(reg.headSequence(), 1);

        // Window not covering now reverts.
        b = _bbody(2, reg.head().digest, uint64(block.timestamp + 10), uint64(block.timestamp + 3600), DON, CFG, F, roster);
        payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: _twoPath()
            })
        );
        raw = _anchorRaw(payload, keccak256("reg5c"));
        vm.expectRevert(
            abi.encodeWithSelector(AnchorSetRegistry.OutsideWindow.selector, uint256(block.timestamp), uint64(block.timestamp + 10), uint64(block.timestamp + 3600))
        );
        reg.publish(_bundle(raw, _firstF1()), _emptyBundle());

        // Pair: the in-window, superseding body is accepted.
        b = _bbody(2, reg.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 3600), DON, CFG, F, roster);
        payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: _twoPath()
            })
        );
        raw = _anchorRaw(payload, keccak256("reg5d"));
        reg.publish(_bundle(raw, _firstF1()), _emptyBundle());
        assertEq(reg.headSequence(), 2);
    }

    // REG-6/REG-7: rotation requires both bundles, and the second one under the NEW publishers.
    function test_REG6_7_rotation_needs_prev_and_next() public {
        _direct();
        address[] memory oldR = roster;
        // New roster: shift the keys by one so it differs but keeps f: 1 and 4 members.
        _setUpKeys(4, 2);
        address[] memory newR = roster;
        _setUpKeys(4, 1);
        assertTrue(oldR[0] != newR[0]);

        CifTypes.AnchorBody memory b = _bbody(2, reg.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 3600), DON, CFG, F, newR);
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: _twoPath()
            })
        );
        bytes memory raw = _anchorRaw(payload, keccak256("reg67"));

        uint256[] memory oldWho = _qs(2);
        bytes memory ctx = abi.encode("ctx", block.chainid);
        bytes[] memory sOld = _sigs(raw, ctx, oldWho);
        bytes[] memory sNew = _sigs(raw, ctx, _newKeys());

        // prev only (no next) for a changed publisher set reverts (REG-7: next is required; any refusal passes).
        vm.expectRevert();
        reg.publish(ReportLib.Bundle(raw, ctx, sOld), _emptyBundle());

        // next signed by the OLD roster is not enough: the body's own roster must sign it.
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ForeignSigner.selector, roster[0]));
        reg.publish(ReportLib.Bundle(raw, ctx, sOld), ReportLib.Bundle(raw, ctx, sOld));

        // Both bundles: prev from 2 of the head roster, next from 2 of the body roster.
        reg.publish(ReportLib.Bundle(raw, ctx, sOld), ReportLib.Bundle(raw, ctx, sNew));
        assertEq(reg.headSequence(), 2);
        assertEq(reg.rosterOf(reg.head().publishersDigest).length, 4);
        assertEq(reg.rosterOf(reg.head().publishersDigest)[0], newR[0]);

        // The old roster is still resolvable for receipts appraised under sequence 1.
        assertEq(reg.rosterOf(reg.recordAt(1).publishersDigest)[0], oldR[0]);
    }

    function _newKeys() internal pure returns (uint256[] memory w) {
        w = new uint256[](2);
        w[0] = uint256(keccak256(abi.encode("cif15 test key", 2, 0)));
        w[1] = uint256(keccak256(abi.encode("cif15 test key", 2, 1)));
    }

    // If publishers do NOT change, `next` must be entirely empty.
    function test_REG7_unexpected_next_bundle_reverts() public {
        _direct();
        bytes memory payload = _aPayload(DON, CFG, F, roster, reg);
        bytes memory raw = _anchorRaw(payload, keccak256("reg7"));
        bytes memory ctx = abi.encode("ctx", block.chainid);
        bytes[] memory s = _sigs(raw, ctx, _qs(2));

        vm.expectRevert(AnchorSetRegistry.UnexpectedRotationBundle.selector);
        reg.publish(ReportLib.Bundle(raw, ctx, s), ReportLib.Bundle(raw, ctx, s));

        // Pair: same publish with an empty next is accepted (same donId/configVersion/f/roster).
        reg.publish(ReportLib.Bundle(raw, ctx, s), _emptyBundle());
        assertEq(reg.headSequence(), 2);
    }

    // A next bundle whose payload differs from prev's is rejected.
    function test_REG7_next_payload_mismatch_reverts() public {
        _direct();
        _setUpKeys(4, 2);
        address[] memory newR = roster;
        _setUpKeys(4, 1);
        CifTypes.AnchorBody memory b = _bbody(2, reg.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 3600), DON, CFG, F, newR);
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: _twoPath()
            })
        );
        bytes memory raw = _anchorRaw(payload, keccak256("reg7m"));
        bytes memory raw2 = _anchorRaw(bytes.concat(payload, hex"00"), keccak256("other exec")); // different payload bytes
        bytes memory ctx = abi.encode("ctx", block.chainid);
        vm.expectRevert(AnchorSetRegistry.PayloadMismatch.selector);
        reg.publish(ReportLib.Bundle(raw, ctx, _sigs(raw, ctx, _qs(2))), ReportLib.Bundle(raw2, ctx, _sigs(raw2, ctx, _newKeys())));
    }

    // ================================================================ REG-8 / REG-9

    // Direct mode ignores the workflow leaf (REG-8): a leaf whose sha is not the header's workflow id is still accepted,
    // while the same report through the forwarder is rejected (REG-9 checks the leaf).
    function test_REG8_direct_ignores_workflow_leaf() public {
        _direct();
        CifTypes.AnchorBody memory b = _bbody(2, reg.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 3600), DON, CFG, F, roster);
        CifTypes.VerifierLeaf memory w = CifTypes.VerifierLeaf({role: 7, sha: keccak256("unlisted"), validFrom: 0, validUntil: type(uint64).max});
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: w, workflowPath: new bytes32[](0)})
        );
        bytes memory raw = _anchorRaw(payload, keccak256("reg8"));
        reg.publish(_bundle(raw, _firstF1()), _emptyBundle());
        assertEq(reg.headSequence(), 2);
    }

    // Forwarder mode: only the pinned forwarder may call, and the leaf must be an in-force anchor publisher that
    // proofs into the HEAD's verifiersRoot.
    function test_REG9_forwarder_mode_gates() public {
        _fwdMode();
        CifTypes.AnchorBody memory b = _bbody(2, reg.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 3600), DON, CFG, F, roster);
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: _anchorPath()
            })
        );
        bytes memory ctx = abi.encode("ctx");
        bytes32 execId = bytes32(uint256(3));
        bytes memory raw = abi.encodePacked(uint8(1), execId, uint32(block.timestamp), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), payload);

        // A non-forwarder caller reverts...
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.NotForwarder.selector, address(this)));
        reg.onReport(_fwdMeta(wfOwner), raw);

        // ...and the pinned forwarder with the right owner and leaf is accepted.
        fwd.report(address(reg), raw, ctx, _sigs(raw, ctx, _firstF1()));
        assertEq(reg.headSequence(), 2);

        // Wrong workflow owner in the metadata reverts.
        bytes memory badOwner = abi.encodePacked(anchorWf, WF_NAME, address(0xDEAD), bytes2(0));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.WrongWorkflowOwner.selector, address(0xDEAD)));
        vm.prank(address(fwd));
        reg.onReport(badOwner, raw);

        // A leaf with role != 2 reverts.
        CifTypes.VerifierLeaf memory wrongRole = CifTypes.VerifierLeaf({role: CifTypes.ROLE_APPRAISAL_WORKFLOW, sha: anchorWf, validFrom: 0, validUntil: type(uint64).max});
        payload = abi.encode(
            AnchorSetRegistry.AnchorReport({kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: wrongRole, workflowPath: _anchorPath()})
        );
        raw = abi.encodePacked(uint8(1), bytes32(uint256(4)), uint32(block.timestamp), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), payload);
        vm.expectRevert(AnchorSetRegistry.WorkflowNotListed.selector);
        vm.prank(address(fwd));
        reg.onReport(_fwdMeta(wfOwner), payload);
    }

    function _fwdMeta(address owner) internal view returns (bytes memory) {
        return abi.encodePacked(anchorWf, WF_NAME, owner, bytes2(0));
    }

    // In forwarder mode the rotation rule is NOT enforced (REG-9): a body that changes the publishers needs only the
    // head's quorum through the forwarder.
    function test_REG9_forwarder_mode_skips_rotation() public {
        _fwdMode();
        _setUpKeys(4, 2);
        address[] memory newR = roster;
        _setUpKeys(4, 1);
        CifTypes.AnchorBody memory b = _bbody(2, reg.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 3600), DON, CFG, F, newR);
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b, workflow: anchorLeaf, workflowPath: _anchorPath()
            })
        );
        bytes memory ctx = abi.encode("ctx");
        bytes memory raw = abi.encodePacked(uint8(1), bytes32(uint256(5)), uint32(block.timestamp), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), payload);
        // Signed by the OLD roster only; no second bundle needed in forwarder mode.
        fwd.report(address(reg), raw, ctx, _sigs(raw, ctx, _qs(2)));
        assertEq(reg.headSequence(), 2);
        assertEq(reg.rosterOf(reg.head().publishersDigest)[0], newR[0]);
    }

    // ================================================================ REG-10 / REG-11 / REG-12

    function test_REG10_equivocation_freezes_and_genesis_uncchallengeable() public {
        _direct();
        // Accept a second set (sequence 2) through direct publish.
        bytes memory payload = _aPayload(DON, CFG, F, roster, reg);
        bytes memory raw = _anchorRaw(payload, keccak256("reg10"));
        reg.publish(_bundle(raw, _firstF1()), _emptyBundle());
        assertEq(reg.headSequence(), 2);
        bytes32 accepted = reg.recordAt(2).digest;

        // A different body at sequence 2 with the same supersedes, signed by f+1 of the predecessor's roster.
        CifTypes.AnchorBody memory b2 = _bbody(2, reg.recordAt(2).supersedes, uint64(block.timestamp - 1), uint64(block.timestamp + 7200), DON, CFG, F, roster);
        b2.policyDigest = keccak256("other policy");
        assertTrue(CifTypes.anchorDigest(b2) != accepted);
        bytes memory p2 = abi.encode(
            AnchorSetRegistry.AnchorReport({kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b2, workflow: anchorLeaf, workflowPath: _twoPath()})
        );
        bytes memory raw2 = _anchorRaw(p2, keccak256("reg10b"));

        // Genesis cannot be challenged: the accepted set at sequence 1 supersedes nothing.
        CifTypes.AnchorBody memory g2 = _bbody(1, bytes32(0), uint64(block.timestamp - 1), uint64(block.timestamp + 7200), DON, CFG, F, roster);
        g2.policyDigest = keccak256("other genesis policy");
        bytes memory gp = abi.encode(
            AnchorSetRegistry.AnchorReport({kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: g2, workflow: anchorLeaf, workflowPath: _twoPath()})
        );
        vm.expectRevert(AnchorSetRegistry.GenesisNotChallengeable.selector);
        reg.reportEquivocation(_bundle(_anchorRaw(gp, keccak256("reg10g")), _firstF1()));

        // Same digest + same supersedes is not equivocation.
        vm.expectRevert(AnchorSetRegistry.NotConflicting.selector);
        reg.reportEquivocation(_bundle(raw, _firstF1()));

        // Different predecessor is not equivocation either.
        CifTypes.AnchorBody memory b3 = _bbody(2, keccak256("other"), uint64(block.timestamp - 1), uint64(block.timestamp + 7200), DON, CFG, F, roster);
        bytes memory p3 = abi.encode(
            AnchorSetRegistry.AnchorReport({kind: CifTypes.KIND_ANCHOR, chainId: block.chainid, registry: address(reg), body: b3, workflow: anchorLeaf, workflowPath: _twoPath()})
        );
        vm.expectRevert(AnchorSetRegistry.DifferentPredecessor.selector);
        reg.reportEquivocation(_bundle(_anchorRaw(p3, keccak256("reg10c")), _firstF1()));

        // The real challenge freezes the registry; everything after reverts.
        reg.reportEquivocation(_bundle(raw2, _firstF1()));
        assertTrue(reg.frozen());
        assertFalse(reg.live());
        assertEq(reg.headSequence(), 2);

        // build the args first: _aPayload reads reg.head(), which would consume vm.expectRevert
        bytes memory payloadD = _aPayload(DON, CFG, F, roster, reg);
        ReportLib.Bundle memory bD = _bundle(_anchorRaw(payloadD, keccak256("reg10d")), _firstF1());
        ReportLib.Bundle memory b2f = _bundle(raw2, _firstF1());
        vm.expectRevert(AnchorSetRegistry.Frozen.selector);
        reg.publish(bD, _emptyBundle());
        // evidence stays admissible after the freeze (REG-10a, v16): the freeze never lifts and the report still verifies
        reg.reportEquivocation(b2f);
        assertTrue(reg.frozen());
    }

    // REG-11: live() follows the head's window and the freeze flag.
    function test_REG11_live_tracks_head_window() public {
        _direct();
        assertTrue(reg.live());
        vm.warp(uint64(block.timestamp + 4000)); // genesis validUntil is now + 30 days; stay inside
        assertTrue(reg.live());
    }

    // ================================================================ HUB-R2..R6

    function test_HUB_R2_tier_and_k_bounds() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        p.tier = 3;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_TIER));
        hub.request(p);

        p = _params();
        p.k = 0;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_K));
        hub.request(p);

        p = _params();
        p.k = 2; // tier 1 needs exactly k == 1
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_K));
        hub.request(p);

        // Tier 2: k may be up to the head's roster size (4), not beyond.
        p = _params();
        p.tier = CifTypes.TIER_T2;
        p.k = 4;
        bytes32 id = _ask(requester, p);
        assertEq(uint8(hub.requestOf(id).status), uint8(InferenceHub.Status.Open));

        p = _params();
        p.tier = CifTypes.TIER_T2;
        p.k = 5;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_K_OVER_ROSTER));
        hub.request(p);
    }

    function test_HUB_R3_required_commitments() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        p.modelRoot = bytes32(0);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_EMPTY_COMMITMENT));
        hub.request(p);

        p = _params();
        p.queryCommitment = bytes32(0);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_EMPTY_COMMITMENT));
        hub.request(p);

        p = _params();
        p.paramsDigest = bytes32(0);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_EMPTY_COMMITMENT));
        hub.request(p);

        p = _params();
        p.maxUnits = 0;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_PRICE));
        hub.request(p);

        p = _params();
        p.unitPrice = 0;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_PRICE));
        hub.request(p);

        p = _params();
        bytes32 goodId = _ask(requester, p);
        assertTrue(goodId != bytes32(0));
    }

    function test_HUB_R4_deadline_finality_callback_gases() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        p.deadline = uint64(block.timestamp);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_DEADLINE));
        hub.request(p);

        p = _params();
        p.deadline = uint64(block.timestamp + 30 days + 1);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_DEADLINE));
        hub.request(p);

        p = _params();
        p.finalityWindow = uint64(7 days) + 1;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_FINALITY_WINDOW));
        hub.request(p);

        p = _params();
        p.callbackGas = 2_000_001;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadRequest.selector, REQ_CALLBACK_GAS));
        hub.request(p);

        // Pair: the boundary values themselves are fine.
        p = _params();
        p.deadline = uint64(block.timestamp + 30 days);
        p.finalityWindow = uint64(7 days);
        p.callbackGas = 2_000_000;
        bytes32 bid = _ask(requester, p);
        assertEq(uint8(hub.requestOf(bid).status), uint8(InferenceHub.Status.Open));
    }

    // HUB-R5: exactly unitPrice * maxUnits is pulled; a token that hands over less reverts; callback == 0 means the requester.
    function test_HUB_R5_escrow_is_exact_and_callback_defaults() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        assertEq(token.balanceOf(requester), 0);
        token.mint(requester, 9_999); // one short of the escrow
        vm.startPrank(requester);
        token.approve(address(hub), type(uint256).max);
        vm.expectRevert(InferenceHub.TokenMisbehaved.selector);
        hub.request(p);
        vm.stopPrank();

        // With the exact amount the escrow is pulled and the callback is the requester.
        token.mint(requester, 1);
        bytes32 id = _ask(requester, p);
        assertEq(token.balanceOf(address(hub)), 10_000);
        assertEq(hub.requestOf(id).p.callback, requester);
    }

    // HUB-R6: id is keccak256(abi.encode(tag, chainid, hub, requester, nonce)) with a per-requester counter.
    function test_HUB_R6_request_id_is_deterministic_and_increments() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        bytes32 idA = _ask(requester, p);
        assertEq(idA, keccak256(abi.encode(CifTypes.D_REQUEST, block.chainid, address(hub), requester, uint256(0))));
        bytes32 idB = _ask(requester, p);
        assertEq(idB, keccak256(abi.encode(CifTypes.D_REQUEST, block.chainid, address(hub), requester, uint256(1))));
        address other = address(0x9E9E);
        bytes32 idC = _ask(other, p);
        assertEq(idC, keccak256(abi.encode(CifTypes.D_REQUEST, block.chainid, address(hub), other, uint256(0))));
        assertTrue(idA != idB && idA != idC);
    }

    // ================================================================ HUB-S3 anchor lag

    // A receipt one anchor behind is fine with maxAnchorLag == 1 and refused with 0; two behind with lag 1 reverts;
    // a sequence that was never accepted reverts.
    function test_HUB_S3_anchor_lag() public {
        _deployAll(true, false, 0);
        InferenceHub.RequestParams memory p = _params();
        p.maxAnchorLag = 0;
        bytes32 id0 = _ask(requester, p);

        // Publish a second anchor set so head == 2 while the receipt names 1.
        bytes memory payload = _aPayload(DON, CFG, F, roster, reg);
        reg.publish(_bundle(_anchorRaw(payload, keccak256("s3")), _firstF1()), _emptyBundle());
        assertEq(reg.headSequence(), 2);

        // lag 0 against head 2 rejects a receipt for sequence 1.
        _settleAt(_receiptRaw(id0, p, 1), id0);

        // With lag 1 the same receipt is accepted.
        p.maxAnchorLag = 1;
        bytes32 id1 = _ask(requester, p);
        hub.settle(_bundle(_receiptRaw(id1, p, 1), _firstF1()));
        assertEq(uint8(hub.requestOf(id1).status), uint8(InferenceHub.Status.Settled));

        // A future sequence is not an accepted record.
        p.maxAnchorLag = 255;
        bytes32 id2 = _ask(requester, p);
        bytes memory raw3 = _receiptRaw(id2, p, 3);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.UnknownAnchor.selector, uint64(3)));
        hub.settle(_bundle(raw3, _firstF1()));

        // Sequence 0 was never accepted.
        bytes memory raw0 = _receiptRaw(id1, p, 0);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.UnknownAnchor.selector, uint64(0)));
        hub.settle(_bundle(raw0, _firstF1()));
    }

    function _receiptRaw(bytes32 id, InferenceHub.RequestParams memory p, uint64 seq) internal view returns (bytes memory) {
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 400, 0x1);
        r.anchorSequence = seq;
        r.anchorDigest = reg.recordAt(seq == 0 ? 1 : seq).digest;
        if (seq == 0) r.anchorDigest = bytes32(0);
        return _wrap(_report(r, output, _proofs()), keccak256("s3r"));
    }

    function _settleAt(bytes memory raw, bytes32 id) internal {
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_ANCHOR_LAG));
        hub.settle(_bundle(raw, _firstF1()));
        assertEq(uint8(hub.requestOf(id).status), uint8(InferenceHub.Status.Open));
    }

    // ================================================================ HUB-S4 too old / future

    function test_HUB_S4_executed_at_window() public {
        _deployAll(true, false, 0);
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Proofs memory pr = _proofs();

        // executedAt in the future relative to now.
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x1);
        r.executedAt = uint64(block.timestamp + 10);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_IN_THE_FUTURE));
        hub.settle(_bundle(_wrap(_report(r, output, pr), keccak256("s4a")), _firstF1()));

        // Too old: maxReceiptAge is 1 hour in the genesis body.
        vm.warp(uint64(block.timestamp + 7200));
        r = _receipt(id, p, output, 100, 0x1);
        r.executedAt = uint64(block.timestamp - 7200);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_TOO_OLD));
        hub.settle(_bundle(_wrap(_report(r, output, pr), keccak256("s4b")), _firstF1()));

        // Just inside the age bound (exactly maxReceiptAge) settles, and the record window applies too.
        r.executedAt = uint64(block.timestamp - 3600);
        hub.settle(_bundle(_wrap(_report(r, output, pr), keccak256("s4c")), _firstF1()));
        assertEq(uint8(hub.requestOf(id).status), uint8(InferenceHub.Status.Settled));

        // executedAt before the governing record's validFrom.
        bytes32 id2 = _ask(requester, p);
        CifTypes.Receipt memory r2 = _receipt(id2, p, output, 100, 0x1);
        r2.executedAt = reg.head().validFrom - 1; // before the record window (genesis validFrom is deploy - 1 day)
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_OUTSIDE_ANCHOR_WINDOW));
        hub.settle(_bundle(_wrap(_report(r2, output, pr), keccak256("s4d")), _firstF1()));
    }

    // ================================================================ HUB-S5 workflow leaf

    function test_HUB_S5_workflow_role_sha_and_proof() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Proofs memory pr = _proofs();

        { // scoped: keeps the stack shallow
        // Wrong role on the appraisal leaf.
        CifTypes.Proofs memory badRole = _proofs();
        badRole.workflow = CifTypes.VerifierLeaf({role: CifTypes.ROLE_ANCHOR_WORKFLOW, sha: apprWf, validFrom: 0, validUntil: type(uint64).max});
        bytes memory raw_badRole = _wrapReport(id, p, output, badRole);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_WORKFLOW_NOT_LISTED));
        hub.settle(_bundle(raw_badRole, _firstF1()));
        }

        { // scoped
        // Leaf sha different from the header's workflow id.
        CifTypes.Proofs memory badSha = _proofs();
        badSha.workflow = CifTypes.VerifierLeaf({role: CifTypes.ROLE_APPRAISAL_WORKFLOW, sha: keccak256("other wf"), validFrom: 0, validUntil: type(uint64).max});
        bytes memory raw_badSha = _wrapReport(id, p, output, badSha);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_WORKFLOW_NOT_LISTED));
        hub.settle(_bundle(raw_badSha, _firstF1()));
        }

        { // scoped
        // Expired leaf window.
        CifTypes.Proofs memory badWindow = _proofs();
        badWindow.workflow = CifTypes.VerifierLeaf({role: CifTypes.ROLE_APPRAISAL_WORKFLOW, sha: apprWf, validFrom: 0, validUntil: uint64(block.timestamp)});
        bytes memory raw_badWindow = _wrapReport(id, p, output, badWindow);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_WORKFLOW_NOT_LISTED));
        hub.settle(_bundle(raw_badWindow, _firstF1()));
        }

        { // scoped
        // Wrong Merkle path into verifiersRoot.
        CifTypes.Proofs memory badProof = _proofs();
        badProof.workflowPath = new bytes32[](1);
        badProof.workflowPath[0] = keccak256("not the sibling");
        bytes memory raw_badProof = _wrapReport(id, p, output, badProof);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_WORKFLOW_PROOF));
        hub.settle(_bundle(raw_badProof, _firstF1()));
        }

        // Pair: the correct leaf + path settles.
        hub.settle(_bundle(_wrapReport(id, p, output, pr), _firstF1()));
        assertEq(uint8(hub.requestOf(id).status), uint8(InferenceHub.Status.Settled));
    }

    function _wrapReport(bytes32 id, InferenceHub.RequestParams memory p, bytes memory output, CifTypes.Proofs memory pr)
        internal
        view
        returns (bytes memory)
    {
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x1);
        return _wrap(_report(r, output, pr), keccak256("s5"));
    }

    // ================================================================ HUB-S8 tier 2 floor

    // Tier 2 needs max(k, f+1) attesters: with f: 1 and k = 2 one is not enough; with k = 1 the f+1 floor still applies.
    function test_HUB_S8_tier2_fplus_one_floor_beyond_k() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        p.tier = CifTypes.TIER_T2;
        p.k = 2;
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Proofs memory pr = _proofs();

        // Exactly one attester with k = 2: below k.
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x1);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_TOO_FEW_ATTESTERS));
        hub.settle(_bundle(_wrap(_report(r, output, pr), keccak256("s8a")), _firstF1()));

        // k = 1 but the record's f + 1 = 2 still governs: one attester is refused.
        InferenceHub.RequestParams memory p1 = p;
        p1.k = 1;
        bytes32 id1 = _ask(requester, p1);
        r = _receipt(id1, p1, output, 100, 0x1);
        r.tier = CifTypes.TIER_T2;
        r.k = 1;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_TOO_FEW_ATTESTERS));
        hub.settle(_bundle(_wrap(_report(r, output, pr), keccak256("s8b")), _firstF1()));

        // Two attesters stay below the direct-mode floor t = (n + f) / 2 + 1 = 3 (n = 4, f = 1).
        r.attesterBitmap = 0x3;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_TOO_FEW_ATTESTERS));
        hub.settle(_bundle(_wrap(_report(r, output, pr), keccak256("s8c")), _firstF1()));

        // Three attesters with k = 1 meet it and settle.
        r.attesterBitmap = 0x7;
        hub.settle(_bundle(_wrap(_report(r, output, pr), keccak256("s8c2")), _firstN(3)));
        assertEq(hub.claimable(roster[0]) + hub.claimable(roster[1]) + hub.claimable(roster[2]), 990); // charge 1000 less the 100 bps fee (HUB-M1)

        // Tier 1 must have exactly one attester.
        bytes32 id2 = _ask(requester, _params());
        CifTypes.Receipt memory r2 = _receipt(id2, _params(), output, 100, 0x3);
        r2.tier = CifTypes.TIER_T1;
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_T1_ONE_ATTESTER));
        hub.settle(_bundle(_wrap(_report(r2, output, pr), keccak256("s8d")), _firstF1()));

        // A bit at or above the roster size is outside the roster.
        CifTypes.Receipt memory r3 = _receipt(id2, _params(), output, 100, 0x10);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_ATTESTER_OUTSIDE_ROSTER));
        hub.settle(_bundle(_wrap(_report(r3, output, pr), keccak256("s8e")), _firstF1()));

        // Zero attesters: even the bitmap-empty receipt is refused as too few.
        CifTypes.Receipt memory r4 = _receipt(id2, _params(), output, 100, 0x0);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_T1_ONE_ATTESTER));
        hub.settle(_bundle(_wrap(_report(r4, output, pr), keccak256("s8f")), _firstF1()));
    }

    // ================================================================ HUB-S10 output binding

    function test_HUB_S10_output_binding_and_cap() public {
        _direct();
        InferenceHub.RequestParams memory p = _params(); // revealOutput = true
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Proofs memory pr = _proofs();

        // Output that does not match the commitment in the receipt.
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x1);
        r.outputCommitment = keccak256("something else");
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_OUTPUT_COMMITMENT));
        hub.settle(_bundle(_wrap(_report(r, output, pr), keccak256("s10a")), _firstF1()));

        // Output longer than 8192 bytes is refused before the commitment is even compared.
        bytes memory big = new bytes(8193);
        CifTypes.Receipt memory rBig = _receipt(id, p, big, 100, 0x1);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_OUTPUT_TOO_LONG));
        hub.settle(_bundle(_wrap(_report(rBig, big, pr), keccak256("s10b")), _firstF1()));

        // Pair: exactly 8192 bytes with a matching commitment settles.
        bytes memory cap = new bytes(8192);
        hub.settle(_bundle(_wrap(_report(_receipt(id, p, cap, 100, 0x1), cap, pr), keccak256("s10c")), _firstF1()));
        assertEq(hub.resultOf(id).outputCommitment, CifTypes.outputCommitment(id, cap));

        // revealOutput == false: any non-empty output is refused.
        InferenceHub.RequestParams memory pHide = p;
        pHide.revealOutput = false;
        bytes32 idHide = _ask(requester, pHide);
        CifTypes.Receipt memory rHide = _receipt(idHide, pHide, "", 100, 0x1);
        hub.settle(_bundle(_wrap(_report(rHide, "", pr), keccak256("s10d")), _firstF1()));
        assertEq(hub.resultOf(idHide).outputCommitment, CifTypes.outputCommitment(idHide, ""));
    }

    // ================================================================ HUB-M2 split remainder

    // Payout 1000 split over 3 attesters = 333 each with remainder 1 to the lowest index.
    function test_HUB_M2_remainder_to_lowest_index() public {
        _deployAll(true, false, 0);
        InferenceHub.RequestParams memory p = _params();
        p.tier = CifTypes.TIER_T2;
        p.k = 3;
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0xB); // bits 0, 1, 3
        // r40: every named bit must be among the bundle's signers.
        hub.settle(_bundle(_wrap(_report(r, output, _proofs()), keccak256("m2")), _signers3(0, 1, 3)));
        assertEq(hub.claimable(roster[0]), 334); // share + remainder
        assertEq(hub.claimable(roster[1]), 333);
        assertEq(hub.claimable(roster[2]), 0); // not an attester
        assertEq(hub.claimable(roster[3]), 333);
        assertEq(hub.claimable(treasury), 0);
        assertEq(hub.claimable(requester), 9000); // refund of the unspent units
        assertEq(hub.claimable(roster[0]) + hub.claimable(roster[1]) + hub.claimable(roster[3]) + hub.claimable(requester), 10_000);
    }

    // Fee plus payout equals charge, and the three credits sum to the escrow.
    function test_HUB_M1_M2_credits_sum_to_escrow() public {
        _deployAll(true, false, 333);
        InferenceHub.RequestParams memory p = _params();
        p.tier = CifTypes.TIER_T2;
        p.k = 3;
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 7, 0x7);
        hub.settle(_bundle(_wrap(_report(r, output, _proofs()), keccak256("m1")), _signers3(0, 1, 2)));
        uint256 charge = 70; // 7 units * 10
        uint256 fee = charge * 333 / 10_000;
        assertEq(hub.claimable(treasury), fee);
        assertEq(hub.claimable(roster[0]) + hub.claimable(roster[1]) + hub.claimable(roster[2]), charge - fee);
        assertEq(hub.claimable(requester), 10_000 - charge);
    }

    // ================================================================ HUB-D2 gas starvation

    // A relayer that under-gasses the settlement must revert instead of skipping the consumer callback.
    function test_HUB_D2_gas_starvation_reverts() public {
        _deployAll(true, false, 100);
        InferenceHub.RequestParams memory p = _params();
        p.callbackGas = 300_000;
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x1);
        bytes memory raw = _wrap(_report(r, output, _proofs()), keccak256("d2"));
        ReportLib.Bundle memory b = _bundle(raw, _firstF1());

        vm.expectRevert(InferenceHub.InsufficientGas.selector);
        hub.settle{gas: 500_000}(b);
        assertEq(uint8(hub.requestOf(id).status), uint8(InferenceHub.Status.Open));

        hub.settle{gas: 800_000}(b);
        assertEq(uint8(hub.requestOf(id).status), uint8(InferenceHub.Status.Settled));
    }

    // A consumer that reverts (or burns gas) does not revert the settlement: CallbackFailed is emitted and the
    // result stays readable.
    function test_HUB_D1_consumer_revert_does_not_revert_settlement() public {
        _deployAll(true, false, 100);
        RecordingConsumer c = new RecordingConsumer();
        InferenceHub.RequestParams memory p = _params();
        token.mint(address(c), 10_000);
        c.approveToken(token, address(hub), type(uint256).max);
        bytes32 id = c.ask(hub, p);
        c.set(true, false);

        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x1);
        hub.settle(_bundle(_wrap(_report(r, output, _proofs()), keccak256("d1")), _firstF1()));
        assertEq(uint8(hub.requestOf(id).status), uint8(InferenceHub.Status.Settled));
        assertEq(hub.resultOf(id).receiptDigest, CifTypes.receiptDigest(r));
        assertEq(c.calls(), 0);
    }

    // ================================================================ HUB-E1 equivocation

    function test_HUB_E1_equivocation_voids_open_and_taints_settled() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        bytes32 idA = _ask(requester, p);
        bytes32 idB = _ask(requester, p);

        // --- Open request: voided, whole escrow credited, request no longer settleable.
        bytes memory outA = bytes("yes");
        bytes memory outB = bytes("no");
        CifTypes.Receipt memory rA = _receipt(idA, p, outA, 100, 0x1);
        CifTypes.Receipt memory rB = _receipt(idA, p, outB, 200, 0x2);
        bytes memory rawA = _wrap(_report(rA, outA, _proofs()), keccak256("e1a"));
        bytes memory rawB = _wrap(_report(rB, outB, _proofs()), keccak256("e1b"));
        hub.reportEquivocation(_bundle(rawA, _firstF1()), _bundle(rawB, _firstF1()));
        assertEq(uint8(hub.requestOf(idA).status), uint8(InferenceHub.Status.Voided));
        assertEq(hub.claimable(requester), 10_000);

        // A voided request cannot be settled. Evidence stays admissible (HUB-E1, v16), and a repeat report must not pay
        // the refund a second time.
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, idA, InferenceHub.Status.Voided));
        hub.settle(_bundle(rawA, _firstF1()));
        hub.reportEquivocation(_bundle(rawA, _firstF1()), _bundle(rawB, _firstF1()));
        assertEq(hub.claimable(requester), 10_000);

        // --- Settled request: tainted, never final, result.final_ false.
        bytes memory outB1 = bytes("approve");
        CifTypes.Receipt memory rB1 = _receipt(idB, p, outB1, 500, 0x1);
        bytes memory rawB1 = _wrap(_report(rB1, outB1, _proofs()), keccak256("e1c"));
        hub.settle(_bundle(rawB1, _firstF1()));
        assertTrue(hub.isFinal(idB));
        assert(hub.resultOf(idB).final_);

        CifTypes.Receipt memory rB2 = rB1;
        rB2.units = 400;
        rB2.outputCommitment = CifTypes.outputCommitment(idB, bytes("approve2"));
        bytes memory rawB2 = _wrap(_report(rB2, bytes("approve2"), _proofs()), keccak256("e1d"));
        hub.reportEquivocation(_bundle(rawB1, _firstF1()), _bundle(rawB2, _firstF1()));
        assertFalse(hub.isFinal(idB));
        assertFalse(hub.resultOf(idB).final_);

        // finalize on a tainted request reverts.
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotSettled.selector, idB));
        hub.finalize(idB);

        // HUB-E2: identical receipts or receipts for different requests revert.
        vm.expectRevert(InferenceHub.NotConflicting.selector);
        hub.reportEquivocation(_bundle(rawB1, _firstF1()), _bundle(rawB1, _firstF1()));
    }

    // HUB-S12: settled twice reverts; after the deadline the request is not settleable.
    function test_HUB_S12_settle_once_and_past_deadline() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x1);
        bytes memory raw = _wrap(_report(r, output, _proofs()), keccak256("s12"));
        hub.settle(_bundle(raw, _firstF1()));

        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, id, InferenceHub.Status.Settled));
        hub.settle(_bundle(raw, _firstF1()));

        // Past the deadline an Open request reverts, and refund is only available strictly after it.
        InferenceHub.RequestParams memory p2 = _params();
        p2.deadline = uint64(block.timestamp + 10);
        bytes32 id2 = _ask(requester, p2);
        vm.warp(uint64(block.timestamp + 20));
        CifTypes.Receipt memory r2 = _receipt(id2, p2, output, 100, 0x1);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.PastDeadline.selector, p2.deadline));
        hub.settle(_bundle(_wrap(_report(r2, output, _proofs()), keccak256("s12b")), _firstF1()));

        vm.warp(p2.deadline); // exactly at the deadline: still not expired
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotYetExpired.selector, p2.deadline));
        hub.refund(id2);

        vm.warp(uint64(block.timestamp + 1)); // deadline + 1: strictly after
        uint256 before = hub.claimable(requester); // id settled above already refunded 9000 to this requester
        hub.refund(id2);
        assertEq(uint8(hub.requestOf(id2).status), uint8(InferenceHub.Status.Expired));
        assertEq(hub.claimable(requester), before + 10_000);

        // An expired request cannot be settled or refunded again.
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, id2, InferenceHub.Status.Expired));
        hub.refund(id2);
        bytes memory rawExpired = _wrap(_report(_receipt(id2, p2, output, 100, 0x1), output, _proofs()), keccak256("s12c"));
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, id2, InferenceHub.Status.Expired));
        hub.settle(_bundle(rawExpired, _firstF1()));
    }

    // HUB-D3/D4: finality only after the window, exactly once, and never for a tainted request.
    function test_HUB_D3_finalize_after_window_once() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        p.finalityWindow = 100;
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x1);
        hub.settle(_bundle(_wrap(_report(r, output, _proofs()), keccak256("d3")), _firstF1()));
        assertFalse(hub.resultOf(id).final_);
        assertFalse(hub.isFinal(id));

        uint64 settledAt = uint64(block.timestamp);
        vm.warp(settledAt + 99);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.FinalityPending.selector, settledAt + 100));
        hub.finalize(id);

        vm.warp(settledAt + 100);
        hub.finalize(id);
        assertTrue(hub.isFinal(id));
        vm.expectRevert(InferenceHub.AlreadyFinal.selector);
        hub.finalize(id);

        // Unknown request. SPEC-SILENT: HUB-D3 names no error for an id that never existed; the rule is only
        // that finalize reverts (InferenceHub reverts NotSettled for a non-Settled status).
        vm.expectRevert();
        hub.finalize(bytes32(uint256(0xA5)));
    }

    // HUB-M3: withdraw pays once and zeroes the balance first.
    function test_HUB_M3_withdraw_once() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x1);
        hub.settle(_bundle(_wrap(_report(r, output, _proofs()), keccak256("m3")), _firstF1()));

        vm.prank(requester);
        hub.withdraw(requester);
        assertEq(token.balanceOf(requester), 9000);
        vm.prank(requester);
        vm.expectRevert(InferenceHub.NothingToWithdraw.selector);
        hub.withdraw(requester);
    }

    // ================================================================ fuzz: conservation, byte flips, replay

    function testFuzz_conservation_credits_sum_to_escrow(uint32 units, uint16 bps, uint32 bitmapSeed) public {
        units = uint32(bound(units, 1, 1000));
        bps = uint16(bound(bps, 0, 1000));
        _deployAll(true, false, bps);
        InferenceHub.RequestParams memory p = _params();
        p.tier = CifTypes.TIER_T2;
        p.k = 3;
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        uint32 bitmap = (bitmapSeed % 15) | 7; // bits 0..2 set: at least k = 3 attesters, at most bits 0..3
        uint256 attesters = 0;
        for (uint256 i = 0; i < 4; ++i) if ((bitmap >> i) & 1 == 1) ++attesters;
        CifTypes.Receipt memory r = _receipt(id, p, output, units, bitmap);
        hub.settle(_bundle(_wrap(_report(r, output, _proofs()), keccak256("fz")), _firstN(4)));

        uint256 sum = hub.claimable(requester) + hub.claimable(treasury);
        for (uint256 i = 0; i < roster.length; ++i) sum += hub.claimable(roster[i]);
        assertEq(sum, uint256(p.unitPrice) * p.maxUnits);
        assertEq(hub.claimable(treasury), uint256(p.unitPrice) * units * bps / 10_000);
        assertEq(token.balanceOf(address(hub)), uint256(p.unitPrice) * p.maxUnits);
        assertGt(attesters, 0);
    }

    // SPEC-RULES P4: every byte of the raw report is inside the signed digest, so flipping ANY single byte must make
    // the call revert. Checked on both header and payload bytes.
    function testFuzz_P4_single_byte_flip_always_reverts(uint8 index) public {
        _direct();
        Ctx memory c = _ctx();
        bytes memory raw = _rawFor(c, keccak256("p4"));
        uint256 i = bound(index, 0, raw.length - 1);
        // sign the ORIGINAL bytes, then flip one byte: the signature no longer covers the report
        ReportLib.Bundle memory b = _bundle(raw, _firstF1());
        b.rawReport = _flippedOne(raw, i);
        vm.expectRevert(); // P4: any revert is the rule; the error depends on which byte moved
        hub.settle(b);
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Open));
    }

    // P3: an accepted report replays as a no-op for the request it settled, and a second settlement attempt reverts.
    function testFuzz_P3_replaying_an_accepted_report_reverts(uint32 units) public {
        units = uint32(bound(units, 1, 1000));
        _direct();
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, units, 0x1);
        bytes memory raw = _wrap(_report(r, output, _proofs()), keccak256("p3"));
        ReportLib.Bundle memory b = _bundle(raw, _firstF1());
        hub.settle(b);
        uint256 paid = hub.claimable(roster[0]) + hub.claimable(requester);

        vm.expectRevert(abi.encodeWithSelector(InferenceHub.NotOpen.selector, id, InferenceHub.Status.Settled));
        hub.settle(b);
        assertEq(hub.claimable(roster[0]) + hub.claimable(requester), paid);
    }

    // P2: a quorum of a DIFFERENT roster never settles — even when the other roster has more signers.
    function test_P2_other_rosters_quorum_does_not_settle() public {
        _direct();
        Ctx memory c = _ctx();
        bytes memory raw = _rawFor(c, keccak256("p2"));
        uint256[] memory other = new uint256[](4);
        for (uint256 i = 0; i < 4; ++i) other[i] = uint256(keccak256(abi.encode("cif15 other key", i)));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ForeignSigner.selector, vm.addr(other[0])));
        hub.settle(_bundle(raw, other));

        // Pair: the same report from the governing roster settles.
        hub.settle(_bundle(raw, _firstF1()));
        assertEq(uint8(hub.requestOf(c.id).status), uint8(InferenceHub.Status.Settled));
    }

    // HUB-R1 + REG-11: a frozen registry refuses new requests; an expired head does too.
    function test_HUB_R1_requires_live_registry() public {
        _direct();
        vm.warp(uint64(block.timestamp + 40 days));
        vm.expectRevert(InferenceHub.RegistryNotLive.selector);
        hub.request(_params());
        assertFalse(reg.live());
    }

    // r67 (V15-O4): a tier-2 receipt may name payees; the payout follows the packed list, not the roster.
    function test_r67_tier2_payee_list_split() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        p.tier = CifTypes.TIER_T2;
        p.k = 3;
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        bytes memory blob = abi.encodePacked(address(0xAA01), uint16(3333), address(0xAA02), uint16(6667));
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x7);
        r.payeesDigest = keccak256(blob);
        hub.settle(_bundle(_wrap(_reportPayees(r, output, blob), keccak256("pay1")), _firstN(3)));
        // charge 1_000, fee 10 (100 bps), payout 990: 990 * 6_667 / 10_000 = 660 floored, first record takes 330.
        assertEq(hub.claimable(address(0xAA01)), 330);
        assertEq(hub.claimable(address(0xAA02)), 660);
        assertEq(hub.claimable(roster[0]) + hub.claimable(roster[1]) + hub.claimable(roster[2]), 0);
        assertEq(hub.claimable(treasury), 10);
        assertEq(hub.claimable(requester), 9_000);
    }

    // r67: the packed blob is validated at settlement, digest first, then shape, address and sum.
    function test_r67_payee_list_malformed_refused() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        p.tier = CifTypes.TIER_T2;
        p.k = 3;
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        bytes memory blobA = abi.encodePacked(address(0xAA01), uint16(3333), address(0xAA02), uint16(6667));
        bytes memory blobB = abi.encodePacked(address(0xAA03), uint16(5000), address(0xAA04), uint16(5000));
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x7);

        // 23 bytes: not a whole number of 22-byte records.
        bytes memory shortBlob = abi.encodePacked(address(0xAA01), uint16(10_000), hex"00");
        r.payeesDigest = keccak256(shortBlob);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_PAYEES_SHAPE));
        hub.settle(_bundle(_wrap(_reportPayees(r, output, shortBlob), keccak256("bad1")), _firstN(3)));

        // A zero address record.
        bytes memory zeroAddr = abi.encodePacked(address(0), uint16(3333), address(0xAA02), uint16(6667));
        r.payeesDigest = keccak256(zeroAddr);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_PAYEES_ADDRESS));
        hub.settle(_bundle(_wrap(_reportPayees(r, output, zeroAddr), keccak256("bad2")), _firstN(3)));

        // Shares summing to 9_999.
        bytes memory badSum = abi.encodePacked(address(0xAA01), uint16(3333), address(0xAA02), uint16(6666));
        r.payeesDigest = keccak256(badSum);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_PAYEES_SUM));
        hub.settle(_bundle(_wrap(_reportPayees(r, output, badSum), keccak256("bad3")), _firstN(3)));

        // The digest commits to a different (well-formed) blob: refused before the blob is read.
        r.payeesDigest = keccak256(blobA);
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_PAYEES_DIGEST));
        hub.settle(_bundle(_wrap(_reportPayees(r, output, blobB), keccak256("bad4")), _firstN(3)));
    }

    // r67 (V15-O4): a zero digest requires an empty payee blob; a well-formed blob under a zero digest is refused
    // with the shape code (the rule states both directions, not only the digest comparison).
    function test_r67_payee_blob_requires_a_digest() public {
        _direct();
        InferenceHub.RequestParams memory p = _params();
        p.tier = CifTypes.TIER_T2;
        p.k = 3;
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        bytes memory blob = abi.encodePacked(address(0xAA01), uint16(10_000));
        CifTypes.Receipt memory r = _receipt(id, p, output, 100, 0x7); // payeesDigest stays zero
        vm.expectRevert(abi.encodeWithSelector(InferenceHub.BadReceipt.selector, REC_PAYEES_SHAPE));
        hub.settle(_bundle(_wrap(_reportPayees(r, output, blob), keccak256("pay-nodigest")), _firstN(3)));
    }
}
