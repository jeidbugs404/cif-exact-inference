// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Base} from "./Base.sol";
import {AttesterBond, IToken} from "../src/AttesterBond.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {ReportLib} from "../src/ReportLib.sol";
import {AnchorSetRegistry} from "../src/AnchorSetRegistry.sol";
import {KeystoneForwarder} from "cre/KeystoneForwarder.sol";
import {Vm} from "forge-std/Vm.sol";

/// @notice Anchor-set registry: shape rules, hash chain, rotation, equivocation, and both entrypoints.
contract RegistryTest is Base {
    function setUp() public {
        _deployAll(true, true, 0);
    }

    // ---- helpers ---------------------------------------------------------------------------------------------------
    function _next(uint64 seq) internal view returns (CifTypes.AnchorBody memory b) {
        b = _body(seq, reg.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
    }

    function _areport(CifTypes.AnchorBody memory b, uint8 kind, uint256 chain, address registry)
        internal
        view
        returns (bytes memory)
    {
        (, bytes32[] memory wp) = _two(CifTypes.verifierLeaf(anchorLeaf), CifTypes.verifierLeaf(apprLeaf));
        return abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: kind, chainId: chain, registry: registry, body: b, workflow: anchorLeaf, workflowPath: wp
            })
        );
    }

    function _areport(CifTypes.AnchorBody memory b) internal view returns (bytes memory) {
        return _areport(b, CifTypes.KIND_ANCHOR, block.chainid, address(reg));
    }

    function _signed(bytes memory payload, uint32 don, uint32 cfg, uint256[] memory who, bytes32 execId)
        internal
        view
        returns (ReportLib.Bundle memory)
    {
        return _bundle(_raw(execId, don, cfg, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload), who);
    }

    function _empty() internal pure returns (ReportLib.Bundle memory e) {
        e.rawReport = "";
        e.context = "";
        e.sigs = new bytes[](0);
    }

    function _publishNoBond(AnchorSetRegistry r0, bytes memory report, bytes32 execId) internal {
        r0.publish(_signed(report, DON, CFG, _firstF1(), execId), _empty());
    }

    function _publishPlain(CifTypes.AnchorBody memory b) internal {
        reg.publish(_signed(_areport(b), DON, CFG, _firstF1(), keccak256(abi.encode("pub", b.sequence))), _empty());
    }
    /// @notice r45.1 F3: at a zero floor the collateral rules are off: a rotation of unstaked members is accepted and
    /// places no lock. (Kills the mutant that deletes the `floor == 0` return in `_lockCollateral`.)
    function test_zero_floor_rotation_places_no_lock_and_needs_no_stake() public {
        CifTypes.AnchorBody memory b = _next(2);
        _publishPlain(b);
        for (uint256 i = 0; i < roster.length; ++i) {
            assertEq(bond.lockedUntil(roster[i]), 0, "no lock without a floor");
            assertEq(bond.bondOf(roster[i]), 0, "no stake was needed");
        }
    }

    /// @notice r45.1 F3: with no bond contract the registry has no floor and no lock to place.
    function test_a_registry_with_no_bond_publishes_without_collateral_rules() public {
        AnchorSetRegistry r0 = new AnchorSetRegistry(_g(), address(0), wfOwner, true, AttesterBond(address(0)), 5_000);
        CifTypes.AnchorBody memory b =
            _body(2, r0.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 1 days));
        _publishNoBond(r0, _areport(b, CifTypes.KIND_ANCHOR, block.chainid, address(r0)), keccak256(abi.encode("r45.nobond")));
        assertEq(r0.headSequence(), 2);
    }

    // ---- constructor shape rules (REG-1..3) --------------------------------------------------------------------------
    function _g() internal view returns (CifTypes.AnchorBody memory) {
        return _body(1, bytes32(0), uint64(block.timestamp - 1), uint64(block.timestamp + 1 days));
    }

    function test_ctor_no_entrypoint() public {
        vm.expectRevert(AnchorSetRegistry.NoEntrypoint.selector);
        new AnchorSetRegistry(_g(), address(0), wfOwner, false, AttesterBond(address(0)), 5_000);
    }

    function test_ctor_forwarder_needs_owner() public {
        vm.expectRevert(AnchorSetRegistry.NoWorkflowOwner.selector);
        new AnchorSetRegistry(_g(), address(fwd), address(0), true, AttesterBond(address(0)), 5_000);
    }

    function test_ctor_bad_schema() public {
        CifTypes.AnchorBody memory g = _g();
        g.schema = 14;
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.BadSchema.selector, uint16(14)));
        new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
    }

    function test_ctor_f_zero() public {
        CifTypes.AnchorBody memory g = _g();
        g.f = 0;
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.BadFaultBound.selector, uint8(0), uint256(4)));
        new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
    }

    function test_ctor_n_not_above_3f() public {
        CifTypes.AnchorBody memory g = _g();
        address[] memory r = new address[](3);
        r[0] = roster[0];
        r[1] = roster[1];
        r[2] = roster[2];
        g.roster = r;
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.BadFaultBound.selector, uint8(1), uint256(3)));
        new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
    }

    function test_ctor_roster_zero_member() public {
        CifTypes.AnchorBody memory g = _g();
        g.roster[2] = address(0);
        vm.expectRevert(AnchorSetRegistry.BadRoster.selector);
        new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
    }

    function test_ctor_roster_duplicate() public {
        CifTypes.AnchorBody memory g = _g();
        g.roster[3] = g.roster[0];
        vm.expectRevert(AnchorSetRegistry.BadRoster.selector);
        new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
    }

    function test_ctor_roster_too_large() public {
        CifTypes.AnchorBody memory g = _g();
        address[] memory r = new address[](32);
        for (uint256 i = 0; i < 32; ++i) r[i] = vm.addr(i + 1000);
        g.roster = r;
        g.f = 10;
        vm.expectRevert(AnchorSetRegistry.BadRoster.selector);
        new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
    }

    function test_ctor_max_roster_31_f10_ok() public {
        CifTypes.AnchorBody memory g = _g();
        address[] memory r = new address[](31);
        for (uint256 i = 0; i < 31; ++i) r[i] = vm.addr(i + 1000);
        g.roster = r;
        g.f = 10;
        AnchorSetRegistry x = new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
        assertTrue(x.live());
    }

    function test_ctor_window_inverted_and_zero_age() public {
        CifTypes.AnchorBody memory g = _g();
        g.validFrom = g.validUntil;
        vm.expectRevert(AnchorSetRegistry.BadWindow.selector);
        new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
        g = _g();
        g.maxReceiptAge = 0;
        vm.expectRevert(AnchorSetRegistry.BadWindow.selector);
        new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
    }

    function test_ctor_genesis_supersedes_must_be_zero() public {
        CifTypes.AnchorBody memory g = _g();
        g.supersedes = keccak256("x");
        vm.expectRevert(AnchorSetRegistry.GenesisSupersedes.selector);
        new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
    }

    function test_ctor_genesis_outside_window() public {
        CifTypes.AnchorBody memory g = _g();
        g.validFrom = uint64(block.timestamp + 1);
        vm.expectRevert(
            abi.encodeWithSelector(AnchorSetRegistry.OutsideWindow.selector, block.timestamp, g.validFrom, g.validUntil)
        );
        new AnchorSetRegistry(g, address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
    }

    // ---- direct publish (REG-4..8) ---------------------------------------------------------------------------------------
    function test_publish_plain_advances_head() public {
        CifTypes.AnchorBody memory b = _next(2);
        _publishPlain(b);
        assertEq(reg.headSequence(), 2);
        assertEq(reg.head().digest, CifTypes.anchorDigest(b));
        assertEq(reg.recordAt(1).supersedes, bytes32(0));
        assertEq(reg.recordAt(2).supersedes, reg.recordAt(1).digest);
        assertTrue(reg.live());
    }

    function test_publish_gap_in_sequence_is_allowed() public {
        _publishPlain(_next(9));
        assertEq(reg.headSequence(), 9);
    }

    function test_publish_sequence_must_advance() public {
        CifTypes.AnchorBody memory b = _next(1);
        bytes memory payload = _areport(b);
        ReportLib.Bundle memory x = _signed(payload, DON, CFG, _firstF1(), keccak256("a"));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.SequenceDoesNotAdvance.selector, uint64(1), uint64(1)));
        reg.publish(x, _empty());
    }

    function test_publish_supersedes_must_match_head() public {
        CifTypes.AnchorBody memory b = _next(2);
        b.supersedes = keccak256("some other predecessor");
        ReportLib.Bundle memory x = _signed(_areport(b), DON, CFG, _firstF1(), keccak256("a"));
        vm.expectRevert(
            abi.encodeWithSelector(AnchorSetRegistry.SupersedesMismatch.selector, b.supersedes, reg.head().digest)
        );
        reg.publish(x, _empty());
    }

    function test_publish_outside_window() public {
        CifTypes.AnchorBody memory b = _next(2);
        b.validUntil = uint64(block.timestamp);
        b.validFrom = b.validUntil - 1;
        ReportLib.Bundle memory x = _signed(_areport(b), DON, CFG, _firstF1(), keccak256("a"));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.OutsideWindow.selector, block.timestamp, b.validFrom, b.validUntil));
        reg.publish(x, _empty());
    }

    function test_publish_wrong_kind_chain_registry() public {
        CifTypes.AnchorBody memory b = _next(2);
        ReportLib.Bundle memory k = _signed(_areport(b, CifTypes.KIND_RECEIPT, block.chainid, address(reg)), DON, CFG, _firstF1(), keccak256("k"));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.WrongKind.selector, uint8(2)));
        reg.publish(k, _empty());
        ReportLib.Bundle memory c = _signed(_areport(b, CifTypes.KIND_ANCHOR, block.chainid + 1, address(reg)), DON, CFG, _firstF1(), keccak256("c"));
        vm.expectRevert(AnchorSetRegistry.WrongDeployment.selector);
        reg.publish(c, _empty());
        ReportLib.Bundle memory r = _signed(_areport(b, CifTypes.KIND_ANCHOR, block.chainid, address(0xdead)), DON, CFG, _firstF1(), keccak256("r"));
        vm.expectRevert(AnchorSetRegistry.WrongDeployment.selector);
        reg.publish(r, _empty());
    }

    function test_publish_wrong_don_or_config() public {
        CifTypes.AnchorBody memory b = _next(2);
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.WrongDon.selector, DON + 1, CFG));
        reg.publish(_signed(_areport(b), DON + 1, CFG, _firstF1(), keccak256("a")), _empty());
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.WrongDon.selector, DON, CFG + 1));
        reg.publish(_signed(_areport(b), DON, CFG + 1, _firstF1(), keccak256("b")), _empty());
    }

    function test_publish_too_few_signers() public {
        uint256[] memory one = new uint256[](1);
        one[0] = keys[0];
        ReportLib.Bundle memory x = _signed(_areport(_next(2)), DON, CFG, one, keccak256("a"));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.TooFewSigners.selector, uint256(1), uint256(2)));
        reg.publish(x, _empty());
    }

    function test_publish_foreign_and_duplicate_signers_revert_even_with_quorum_present() public {
        // f+1 valid signers plus one stranger: strict parsing refuses rather than counting the good ones
        uint256 stranger = uint256(keccak256("stranger"));
        uint256[] memory who = new uint256[](3);
        who[0] = keys[0];
        who[1] = keys[1];
        who[2] = stranger;
        ReportLib.Bundle memory x = _signed(_areport(_next(2)), DON, CFG, who, keccak256("a"));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ForeignSigner.selector, vm.addr(stranger)));
        reg.publish(x, _empty());

        who[2] = keys[0];
        ReportLib.Bundle memory y = _signed(_areport(_next(2)), DON, CFG, who, keccak256("b"));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.DuplicateSigner.selector, roster[0]));
        reg.publish(y, _empty());
    }

    function test_publish_malleated_high_s_signature_counts_as_duplicate() public {
        CifTypes.AnchorBody memory b = _next(2);
        ReportLib.Bundle memory x = _signed(_areport(b), DON, CFG, _firstF1(), keccak256("a"));
        // append a high-s twin of signature 0: same signer, different bytes
        bytes memory s0 = x.sigs[0];
        bytes32 r;
        bytes32 s;
        assembly {
            r := mload(add(s0, 32))
            s := mload(add(s0, 64))
        }
        uint256 n = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
        bytes32 s2 = bytes32(n - uint256(s));
        uint8 v = uint8(s0[64]) == 0 ? 1 : 0;
        bytes[] memory three = new bytes[](3);
        three[0] = x.sigs[0];
        three[1] = x.sigs[1];
        three[2] = abi.encodePacked(r, s2, v);
        x.sigs = three;
        vm.expectRevert(abi.encodeWithSelector(ReportLib.DuplicateSigner.selector, roster[0]));
        reg.publish(x, _empty());
    }

    function test_publish_signature_shapes() public {
        ReportLib.Bundle memory x = _signed(_areport(_next(2)), DON, CFG, _firstF1(), keccak256("a"));
        bytes memory good = x.sigs[1];
        x.sigs[1] = abi.encodePacked(good, uint8(0)); // 66 bytes
        vm.expectRevert(abi.encodeWithSelector(ReportLib.BadSignatureLength.selector, uint256(66)));
        reg.publish(x, _empty());
        bytes memory bad = bytes.concat(good);
        bad[64] = bytes1(uint8(2)); // v = 2 maps to 29
        x.sigs[1] = bad;
        vm.expectRevert(ReportLib.BadSignature.selector);
        reg.publish(x, _empty());
        bad[64] = bytes1(uint8(good[64]) + 27); // v as 27/28 is accepted
        x.sigs[1] = bad;
        reg.publish(x, _empty());
        assertEq(reg.headSequence(), 2);
    }

    function test_publish_unrecoverable_signature_is_refused_as_a_bad_signature() public {
        ReportLib.Bundle memory x = _signed(_areport(_next(2)), DON, CFG, _firstF1(), keccak256("a"));
        // r = s = 0 recovers nothing: ecrecover yields the zero address, which must be refused as malformed (not as a
        // foreign signer that merely happens to be absent from the roster)
        x.sigs[1] = abi.encodePacked(bytes32(0), bytes32(0), uint8(27));
        vm.expectRevert(ReportLib.BadSignature.selector);
        reg.publish(x, _empty());
    }

    function test_publish_short_report_header() public {
        ReportLib.Bundle memory x;
        x.rawReport = new bytes(108);
        x.context = "";
        x.sigs = new bytes[](0);
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ReportTooShort.selector, uint256(108)));
        reg.publish(x, _empty());
    }

    function test_publish_unexpected_next_bundle() public {
        CifTypes.AnchorBody memory b = _next(2);
        ReportLib.Bundle memory x = _signed(_areport(b), DON, CFG, _firstF1(), keccak256("a"));
        vm.expectRevert(AnchorSetRegistry.UnexpectedRotationBundle.selector);
        reg.publish(x, x);
    }

    function test_publish_direct_disabled() public {
        _deployAllForwarderOnly();
        ReportLib.Bundle memory x = _signed(_areport(_next(2)), DON, CFG, _firstF1(), keccak256("a"));
        vm.expectRevert(AnchorSetRegistry.DirectDisabled.selector);
        reg.publish(x, _empty());
    }

    function _deployAllForwarderOnly() internal {
        reg = new AnchorSetRegistry(_g(), address(fwd), wfOwner, false, AttesterBond(address(0)), 5_000);
    }

    // ---- rotation (REG-6, REG-7) -------------------------------------------------------------------------------------------
    uint256[] internal newKeys;
    address[] internal newRoster;

    function _rotationBody(uint32 newDon, uint32 newCfg) internal returns (CifTypes.AnchorBody memory b) {
        delete newKeys;
        delete newRoster;
        for (uint256 i = 0; i < 4; ++i) {
            uint256 k = uint256(keccak256(abi.encode("cif15 test key", uint256(2), i)));
            newKeys.push(k);
            newRoster.push(vm.addr(k));
        }
        b = _next(2);
        b.roster = newRoster;
        b.donId = newDon;
        b.configVersion = newCfg;
    }

    function _f1(uint256[] storage ks) internal view returns (uint256[] memory w) {
        w = new uint256[](2);
        w[0] = ks[0];
        w[1] = ks[1];
    }

    function test_rotation_needs_old_and_new_quorum_and_works() public {
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        bytes memory p = _areport(b);
        ReportLib.Bundle memory prev = _signed(p, DON, CFG, _firstF1(), keccak256("p"));
        ReportLib.Bundle memory nxt = _signed(p, DON, CFG + 1, _f1(newKeys), keccak256("n"));
        vm.expectEmit(address(reg));
        emit AnchorSetRegistryEvents.AnchorAccepted(2, CifTypes.anchorDigest(b), CifTypes.publishersDigest(DON, CFG + 1, F, newRoster), true);
        reg.publish(prev, nxt);
        assertEq(reg.headSequence(), 2);
        assertEq(reg.rosterOf(reg.head().publishersDigest)[0], newRoster[0]);
        // the old roster can no longer move the head ...
        CifTypes.AnchorBody memory b3 = _next(3);
        b3.roster = newRoster;
        b3.donId = DON;
        b3.configVersion = CFG + 1;
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.WrongDon.selector, DON, CFG));
        reg.publish(_signed(_areport(b3), DON, CFG, _firstF1(), keccak256("old")), _empty());
        // ... and the new roster can
        reg.publish(_signed(_areport(b3), DON, CFG + 1, _f1(newKeys), keccak256("new")), _empty());
        assertEq(reg.headSequence(), 3);
    }

    function test_rotation_without_next_bundle_reverts() public {
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        ReportLib.Bundle memory prev = _signed(_areport(b), DON, CFG, _firstF1(), keccak256("p"));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ReportTooShort.selector, uint256(0)));
        reg.publish(prev, _empty());
    }

    function test_rotation_next_signed_by_old_roster_is_foreign() public {
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        bytes memory p = _areport(b);
        ReportLib.Bundle memory prev = _signed(p, DON, CFG, _firstF1(), keccak256("p"));
        ReportLib.Bundle memory nxt = _signed(p, DON, CFG + 1, _firstF1(), keccak256("n"));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ForeignSigner.selector, roster[0]));
        reg.publish(prev, nxt);
    }

    function test_rotation_prev_signed_by_new_roster_is_foreign() public {
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        bytes memory p = _areport(b);
        ReportLib.Bundle memory prev = _signed(p, DON, CFG, _f1(newKeys), keccak256("p"));
        ReportLib.Bundle memory nxt = _signed(p, DON, CFG + 1, _f1(newKeys), keccak256("n"));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ForeignSigner.selector, newRoster[0]));
        reg.publish(prev, nxt);
    }

    function test_rotation_next_must_carry_identical_payload() public {
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        CifTypes.AnchorBody memory b2 = _rotationBody(DON, CFG + 1);
        b2.policyDigest = keccak256("other policy");
        ReportLib.Bundle memory prev = _signed(_areport(b), DON, CFG, _firstF1(), keccak256("p"));
        ReportLib.Bundle memory nxt = _signed(_areport(b2), DON, CFG + 1, _f1(newKeys), keccak256("n"));
        vm.expectRevert(AnchorSetRegistry.PayloadMismatch.selector);
        reg.publish(prev, nxt);
    }

    function test_rotation_next_under_wrong_config_and_too_few() public {
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        bytes memory p = _areport(b);
        ReportLib.Bundle memory prev = _signed(p, DON, CFG, _firstF1(), keccak256("p"));
        ReportLib.Bundle memory wrong = _signed(p, DON, CFG, _f1(newKeys), keccak256("n"));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.WrongDon.selector, DON, CFG));
        reg.publish(prev, wrong);
        uint256[] memory one = new uint256[](1);
        one[0] = newKeys[0];
        ReportLib.Bundle memory few = _signed(p, DON, CFG + 1, one, keccak256("n2"));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.TooFewSigners.selector, uint256(1), uint256(2)));
        reg.publish(prev, few);
    }

    function test_change_of_f_alone_counts_as_rotation() public {
        // same roster, same config, f lowered to... f stays >=1, so raise n instead is not possible; use same f with a
        // different configVersion in the body only: that is a publishers change and needs the next bundle.
        CifTypes.AnchorBody memory b = _next(2);
        b.configVersion = CFG + 5;
        bytes memory p = _areport(b);
        ReportLib.Bundle memory prev = _signed(p, DON, CFG, _firstF1(), keccak256("p"));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.ReportTooShort.selector, uint256(0)));
        reg.publish(prev, _empty());
    }

    // ---- equivocation (REG-10) ---------------------------------------------------------------------------------------------
    function test_equivocation_freezes_registry() public {
        _publishPlain(_next(2)); // accepted set at sequence 2, predecessor genesis
        CifTypes.AnchorBody memory evil = _next(2);
        evil.supersedes = reg.recordAt(2).supersedes;
        evil.policyDigest = keccak256("a different policy at the same sequence");
        ReportLib.Bundle memory ev = _signed(_areport(evil), DON, CFG, _firstF1(), keccak256("ev"));
        reg.reportEquivocation(ev);
        assertTrue(reg.frozen());
        assertFalse(reg.live());
        ReportLib.Bundle memory z = _signed(_areport(_next(3)), DON, CFG, _firstF1(), keccak256("z"));
        ReportLib.Bundle memory e = _empty();
        vm.expectRevert(AnchorSetRegistry.Frozen.selector);
        reg.publish(z, e);
        // v16: the freeze is one-way, but evidence stays admissible so a later report can still name a publisher twice
        reg.reportEquivocation(ev);
        assertTrue(reg.frozen());
    }

    function test_equivocation_genesis_not_challengeable_and_not_conflicting() public {
        CifTypes.AnchorBody memory evil = _next(1);
        evil.supersedes = bytes32(0);
        evil.policyDigest = keccak256("different");
        ReportLib.Bundle memory ev = _signed(_areport(evil), DON, CFG, _firstF1(), keccak256("ev"));
        vm.expectRevert(AnchorSetRegistry.GenesisNotChallengeable.selector);
        reg.reportEquivocation(ev);

        _publishPlain(_next(2));
        CifTypes.AnchorBody memory same = _next(2);
        same.supersedes = reg.recordAt(2).supersedes;
        // identical body to the accepted one: not an equivocation
        CifTypes.AnchorBody memory acc = _next(2);
        acc.supersedes = reg.recordAt(2).supersedes;
        // the accepted body was built with the same helper, so the digest matches
        ReportLib.Bundle memory dup = _signed(_areport(acc), DON, CFG, _firstF1(), keccak256("dup"));
        vm.expectRevert(AnchorSetRegistry.NotConflicting.selector);
        reg.reportEquivocation(dup);
        assertFalse(reg.frozen());
    }

    function test_equivocation_needs_the_predecessors_quorum_and_predecessor_link() public {
        _publishPlain(_next(2));
        CifTypes.AnchorBody memory evil = _next(2);
        evil.supersedes = reg.recordAt(2).supersedes;
        evil.policyDigest = keccak256("x");
        uint256[] memory one = new uint256[](1);
        one[0] = keys[0];
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.TooFewSigners.selector, uint256(1), uint256(2)));
        reg.reportEquivocation(_signed(_areport(evil), DON, CFG, one, keccak256("e1")));
        evil.supersedes = keccak256("different predecessor");
        vm.expectRevert(AnchorSetRegistry.DifferentPredecessor.selector);
        reg.reportEquivocation(_signed(_areport(evil), DON, CFG, _firstF1(), keccak256("e2")));
        CifTypes.AnchorBody memory unknown = _next(7);
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.UnknownSequence.selector, uint64(7)));
        reg.reportEquivocation(_signed(_areport(unknown), DON, CFG, _firstF1(), keccak256("e3")));
    }

    function test_forwarder_mode_equivocation_evidence_under_the_new_config_is_refused_documented_limit() public {
        // SPEC V15-O8. In Mode F the DON that signs sequence N under a new configuration also signs any conflicting
        // sequence-N report under that configuration, but the registry checks evidence against the predecessor's.
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        fwd.setConfig(DON, CFG + 1, F, newRoster);
        bytes memory p = _areport(b);
        bytes32 exec = keccak256("n");
        bytes memory raw = _raw(exec, DON, CFG + 1, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), p);
        bytes memory ctx = abi.encode("c");
        fwd.report(address(reg), raw, ctx, _sigs(raw, ctx, _f1(newKeys)));
        assertEq(reg.headSequence(), 2);
        CifTypes.AnchorBody memory evil = _rotationBody(DON, CFG + 1);
        evil.supersedes = reg.recordAt(2).supersedes;
        evil.policyDigest = keccak256("conflicting set at sequence 2");
        ReportLib.Bundle memory byNew = _signed(_areport(evil), DON, CFG + 1, _f1(newKeys), keccak256("en"));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.WrongDon.selector, DON, CFG + 1));
        reg.reportEquivocation(byNew);
        assertFalse(reg.frozen());
        // the predecessor's roster can still freeze it
        reg.reportEquivocation(_signed(_areport(evil), DON, CFG, _firstF1(), keccak256("eo")));
        assertTrue(reg.frozen());
    }

    function test_equivocation_evidence_is_signed_by_the_predecessors_roster_not_the_head() public {
        // rotate at sequence 2: the roster that governs sequence 2 is the OLD one, so evidence about it is the old
        // roster's to sign, even though the head's roster is now the new one
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        bytes memory p = _areport(b);
        reg.publish(_signed(p, DON, CFG, _firstF1(), keccak256("p")), _signed(p, DON, CFG + 1, _f1(newKeys), keccak256("n")));
        CifTypes.AnchorBody memory evil = _rotationBody(DON, CFG + 1);
        evil.supersedes = reg.recordAt(2).supersedes;
        evil.policyDigest = keccak256("conflicting set at sequence 2");
        ReportLib.Bundle memory byNew = _signed(_areport(evil), DON, CFG + 1, _f1(newKeys), keccak256("en"));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.WrongDon.selector, DON, CFG + 1));
        reg.reportEquivocation(byNew);
        ReportLib.Bundle memory byOld = _signed(_areport(evil), DON, CFG, _firstF1(), keccak256("eo"));
        reg.reportEquivocation(byOld);
        assertTrue(reg.frozen());
    }

    function test_live_window_is_half_open_and_ends_at_valid_until() public {
        uint64 end = reg.head().validUntil;
        vm.warp(end - 1);
        assertTrue(reg.live());
        vm.warp(end);
        assertFalse(reg.live());
    }

    function test_accepted_set_is_found_by_digest_and_roster_is_kept() public {
        CifTypes.AnchorBody memory b = _next(2);
        _publishPlain(b);
        assertEq(reg.rosterOf(reg.recordAt(2).publishersDigest).length, 4);
        assertEq(reg.recordAt(2).policyDigest, b.policyDigest);
        assertEq(reg.recordAt(2).modelsRoot, b.modelsRoot);
    }

    // ---- forwarder mode through the real KeystoneForwarder (REG-9) ----------------------------------------------------------
    function _viaForwarder(bytes memory payload, bytes32 wf, address owner, bytes32 execId, bool expectOk) internal {
        bytes memory raw = _raw(execId, DON, CFG, wf, WF_NAME, owner, bytes2(0), uint32(block.timestamp), payload);
        bytes memory ctx = abi.encode("c");
        vm.expectEmit(true, true, true, true, address(fwd));
        emit KeystoneForwarderEvents.ReportProcessed(address(reg), execId, bytes2(0), expectOk);
        fwd.report(address(reg), raw, ctx, _sigs(raw, ctx, _firstF1()));
    }

    function test_forwarder_mode_accepts_listed_workflow() public {
        _viaForwarder(_areport(_next(2)), anchorWf, wfOwner, keccak256("f1"), true);
        assertEq(reg.headSequence(), 2);
    }

    function test_forwarder_mode_refuses_unlisted_workflow_owner_and_role() public {
        // a workflow id that the head's verifiersRoot does not list
        _viaForwarder(_areport(_next(2)), keccak256("rogue workflow"), wfOwner, keccak256("f1"), false);
        assertEq(reg.headSequence(), 1);
        // right workflow id, wrong owner
        _viaForwarder(_areport(_next(2)), anchorWf, address(0xBAD), keccak256("f2"), false);
        assertEq(reg.headSequence(), 1);
        // the appraisal workflow may not publish anchor sets (wrong role in the leaf it presents)
        CifTypes.AnchorBody memory b = _next(2);
        (, bytes32[] memory wp) = _two(CifTypes.verifierLeaf(apprLeaf), CifTypes.verifierLeaf(anchorLeaf));
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR,
                chainId: block.chainid,
                registry: address(reg),
                body: b,
                workflow: apprLeaf,
                workflowPath: wp
            })
        );
        _viaForwarder(payload, apprWf, wfOwner, keccak256("f3"), false);
        assertEq(reg.headSequence(), 1);
    }

    function test_forwarder_mode_refuses_expired_workflow_leaf_and_bad_proof() public {
        // present the right leaf contents with a validity window that does not match the leaf the root commits to
        CifTypes.VerifierLeaf memory edited = anchorLeaf;
        edited.validUntil = uint64(block.timestamp + 1);
        (, bytes32[] memory wp) = _two(CifTypes.verifierLeaf(anchorLeaf), CifTypes.verifierLeaf(apprLeaf));
        bytes memory payload = abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR,
                chainId: block.chainid,
                registry: address(reg),
                body: _next(2),
                workflow: edited,
                workflowPath: wp
            })
        );
        _viaForwarder(payload, anchorWf, wfOwner, keccak256("f1"), false);
        assertEq(reg.headSequence(), 1);
    }

    function _viaForwarderTo(address target, bytes memory payload, bytes32 execId, bool expectOk) internal {
        bytes memory raw = _raw(execId, DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload);
        bytes memory ctx = abi.encode("c");
        vm.expectEmit(true, true, true, true, address(fwd));
        emit KeystoneForwarderEvents.ReportProcessed(target, execId, bytes2(0), expectOk);
        fwd.report(target, raw, ctx, _sigs(raw, ctx, _firstF1()));
    }

    function test_forwarder_mode_enforces_the_workflow_leafs_own_validity_window() public {
        uint64 t0 = uint64(block.timestamp);
        anchorLeaf.validFrom = t0 + 1 hours;
        anchorLeaf.validUntil = t0 + 2 hours;
        AnchorSetRegistry r2 =
            new AnchorSetRegistry(_body(1, bytes32(0), t0 - 1 days, t0 + 30 days), address(fwd), wfOwner, true, AttesterBond(address(0)), 5_000);
        // before the leaf's window opens
        CifTypes.AnchorBody memory b = _body(2, r2.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        _viaForwarderTo(address(r2), _areport(b, CifTypes.KIND_ANCHOR, block.chainid, address(r2)), keccak256("w1"), false);
        assertEq(r2.headSequence(), 1);
        // inside the window: accepted
        vm.warp(t0 + 1 hours);
        b = _body(2, r2.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        _viaForwarderTo(address(r2), _areport(b, CifTypes.KIND_ANCHOR, block.chainid, address(r2)), keccak256("w2"), true);
        assertEq(r2.headSequence(), 2);
        // at the window's (exclusive) end
        vm.warp(t0 + 2 hours);
        b = _body(3, r2.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        _viaForwarderTo(address(r2), _areport(b, CifTypes.KIND_ANCHOR, block.chainid, address(r2)), keccak256("w3"), false);
        assertEq(r2.headSequence(), 2);
    }

    function test_forwarder_metadata_must_be_exactly_64_bytes() public {
        bytes memory payload = _areport(_next(2));
        vm.prank(address(fwd));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.BadForwarderMetadata.selector, uint256(65)));
        reg.onReport(new bytes(65), payload);
        vm.prank(address(fwd));
        vm.expectRevert(abi.encodeWithSelector(ReportLib.BadForwarderMetadata.selector, uint256(0)));
        reg.onReport(new bytes(0), payload);
    }

    function test_forwarder_mode_is_closed_to_direct_callers_and_disabled_when_unset() public {
        bytes memory payload = _areport(_next(2));
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.NotForwarder.selector, address(this)));
        reg.onReport(new bytes(64), payload);
        AnchorSetRegistry directOnly = new AnchorSetRegistry(_g(), address(0), address(0), true, AttesterBond(address(0)), 5_000);
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.NotForwarder.selector, address(this)));
        directOnly.onReport(new bytes(64), "");
    }

    function test_forwarder_mode_is_closed_after_equivocation_freezes_the_registry() public {
        _publishPlain(_next(2));
        CifTypes.AnchorBody memory evil = _next(2);
        evil.supersedes = reg.recordAt(2).supersedes;
        evil.policyDigest = keccak256("fork");
        reg.reportEquivocation(_signed(_areport(evil), DON, CFG, _firstF1(), keccak256("ev")));
        _viaForwarder(_areport(_next(3)), anchorWf, wfOwner, keccak256("f9"), false);
        assertEq(reg.headSequence(), 2);
    }

    function test_forwarder_mode_does_not_enforce_rotation_rule_documented_gap() public {
        // SPEC section "Mode F": the forwarder, not the registry, governs who signs. A listed workflow may install a
        // new roster with no old-roster possession check. This test pins that documented behaviour.
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG);
        _viaForwarder(_areport(b), anchorWf, wfOwner, keccak256("f1"), true);
        assertEq(reg.rosterOf(reg.head().publishersDigest)[0], newRoster[0]);
    }

    function test_replay_of_forwarder_report_is_not_repeated() public {
        bytes memory payload = _areport(_next(2));
        bytes32 id = keccak256("same exec");
        _viaForwarder(payload, anchorWf, wfOwner, id, true);
        bytes memory raw = _raw(id, DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), payload);
        bytes memory ctx = abi.encode("c");
        bytes[] memory s = _sigs(raw, ctx, _firstF1());
        vm.expectRevert();
        fwd.report(address(reg), raw, ctx, s);
    }
    // ---- v16: what an equivocation costs ----------------------------------------------------------------------------

    function _bondRosterMember(uint256 idx, uint256 amount) internal {
        address who = roster[idx];
        token.mint(who, amount);
        vm.startPrank(who);
        token.approve(address(bond), type(uint256).max);
        bond.deposit(amount);
        vm.stopPrank();
    }

    function test_equivocation_slashes_the_publishers_that_signed_both_sets() public {
        for (uint256 i = 0; i < roster.length; ++i) _bondRosterMember(i, 5_000);
        CifTypes.AnchorBody memory b1 = _next(2);
        bytes memory p1 = _areport(b1);
        reg.publish(_signed(p1, DON, CFG, _firstF1(), keccak256("p1")), _empty());
        assertEq(reg.recordAt(2).acceptedBitmap, 3); // roster indices 0 and 1 signed the accepted set

        CifTypes.AnchorBody memory evil = _next(2);
        evil.supersedes = reg.recordAt(2).supersedes;
        evil.policyDigest = keccak256("conflicting set at sequence 2");
        uint256 finderBefore = token.balanceOf(address(this));
        uint256[] memory w = new uint256[](2);
        w[0] = keys[1];
        w[1] = keys[2];
        reg.reportEquivocation(_signed(_areport(evil), DON, CFG, w, keccak256("e1")));
        assertTrue(reg.frozen());
        assertEq(bond.bondOf(roster[0]), 5_000); // signed only the accepted set
        assertEq(bond.bondOf(roster[1]), 0); // signed both: slashed for its whole bond
        assertEq(bond.bondOf(roster[2]), 5_000); // signed only the conflicting set
        // the finder is paid the unburned share of the fixture's 5_000 bps split (v20.1 D10)
        assertEq(token.balanceOf(address(this)), finderBefore + 2_500);
    }

    function test_a_disjoint_first_report_freeze_does_not_foreclose_a_later_slash() public {
        // HOLD-2: a report whose bitmaps do not intersect proves no individual fault. It still freezes the registry, and
        // the freeze is one-way, but it must not be the last evidence the registry ever accepts.
        for (uint256 i = 0; i < roster.length; ++i) _bondRosterMember(i, 5_000);
        CifTypes.AnchorBody memory b1 = _next(2);
        reg.publish(_signed(_areport(b1), DON, CFG, _firstF1(), keccak256("p1")), _empty());

        CifTypes.AnchorBody memory evil1 = _next(2);
        evil1.supersedes = reg.recordAt(2).supersedes;
        evil1.policyDigest = keccak256("first conflicting set at sequence 2");
        uint256[] memory w23 = new uint256[](2);
        w23[0] = keys[2];
        w23[1] = keys[3];
        reg.reportEquivocation(_signed(_areport(evil1), DON, CFG, w23, keccak256("e1")));
        assertTrue(reg.frozen());
        assertEq(bond.bondOf(roster[1]), 5_000); // disjoint: nobody slashed

        CifTypes.AnchorBody memory evil2 = _next(2);
        evil2.supersedes = reg.recordAt(2).supersedes;
        evil2.policyDigest = keccak256("second conflicting set at sequence 2");
        uint256[] memory w12 = new uint256[](2);
        w12[0] = keys[1];
        w12[1] = keys[2];
        uint256 finderBefore = token.balanceOf(address(this));
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        reg.reportEquivocation(_signed(_areport(evil2), DON, CFG, w12, keccak256("e2")));
        assertEq(bond.bondOf(roster[1]), 0); // signed the accepted set and this one
        // the caller here is the test contract, so the finder is paid the unburned share and the rest burns (v20.1 D10)
        assertEq(token.balanceOf(address(this)), finderBefore + 2_500);
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), burnBefore + 2_500);
        assertTrue(reg.frozen());
    }

    /// @notice v20.1 D10: the registry's address test is gone; a publisher that reports itself keeps at most the
    /// unburned share, as on the hub's path.
    function test_registry_self_report_keeps_at_most_the_unburned_share() public {
        for (uint256 i = 0; i < roster.length; ++i) _bondRosterMember(i, 5_000);
        CifTypes.AnchorBody memory b1 = _next(2);
        reg.publish(_signed(_areport(b1), DON, CFG, _firstF1(), keccak256("p1")), _empty());
        CifTypes.AnchorBody memory evil = _next(2);
        evil.supersedes = reg.recordAt(2).supersedes;
        evil.policyDigest = keccak256("conflicting set at sequence 2");
        uint256[] memory w = new uint256[](2);
        w[0] = keys[1];
        w[1] = keys[2];
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        vm.prank(roster[1]); // the finder is also one of the proven double-signers
        reg.reportEquivocation(_signed(_areport(evil), DON, CFG, w, keccak256("e3")));
        assertEq(bond.bondOf(roster[1]), 0);
        assertEq(token.balanceOf(roster[1]), 2_500, "the self-reporter keeps only the unburned share");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), burnBefore + 2_500, "the rest of its free bond is destroyed");
    }

    /// @notice v20.1 D10 (closes V20-O10): a publisher that reports itself from another address it controls keeps at most
    /// the unburned share, rounded down, and the rest of its free bond burns. Mutant S4.d10.address_test (r17's
    /// `beneficiary == who` test, under which the alias is paid the whole free bond) and S4.d10.legs_swapped.
    function test_d10_a_publisher_reporting_itself_keeps_at_most_the_unburned_share() public {
        for (uint256 i = 0; i < roster.length; ++i) _bondRosterMember(i, 5_001);
        CifTypes.AnchorBody memory b1 = _next(2);
        reg.publish(_signed(_areport(b1), DON, CFG, _firstF1(), keccak256("p1")), _empty());
        CifTypes.AnchorBody memory evil = _next(2);
        evil.supersedes = reg.recordAt(2).supersedes;
        evil.policyDigest = keccak256("conflicting set at sequence 2");
        uint256[] memory w = new uint256[](2);
        w[0] = keys[1];
        w[1] = keys[2];
        address alias_ = address(0xA11A5);
        uint256 burnBefore = token.balanceOf(CifTypes.BURN_ADDRESS);
        vm.prank(alias_); // roster[1]'s own second address
        reg.reportEquivocation(_signed(_areport(evil), DON, CFG, w, keccak256("e4")));
        assertEq(bond.bondOf(roster[1]), 0, "the whole free bond is taken");
        assertEq(token.balanceOf(alias_), 2_500, "the alias is paid floor(5_001 * 5_000 / 10_000)");
        assertEq(token.balanceOf(CifTypes.BURN_ADDRESS), burnBefore + 2_501, "and the rest burns");
        assertEq(bond.bondOf(roster[0]), 5_001, "a signer of one set only keeps its stake");
    }

    /// @notice v20.1 D10: the registry's burn share is set once at construction, at least 1 and at most 10,000 bps.
    /// Mutants S4.d10.burn_ctor_zero and S4.d10.burn_ctor_over.
    function test_d10_registry_refuses_a_zero_or_oversized_burn_share() public {
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.BadBurn.selector, uint16(0)));
        new AnchorSetRegistry(_g(), address(fwd), wfOwner, true, AttesterBond(address(0)), 0);
        vm.expectRevert(abi.encodeWithSelector(AnchorSetRegistry.BadBurn.selector, uint16(10_001)));
        new AnchorSetRegistry(_g(), address(fwd), wfOwner, true, AttesterBond(address(0)), 10_001);
        assertEq(new AnchorSetRegistry(_g(), address(fwd), wfOwner, true, AttesterBond(address(0)), 1).equivocationBurnBps(), 1);
        assertEq(
            new AnchorSetRegistry(_g(), address(fwd), wfOwner, true, AttesterBond(address(0)), 10_000).equivocationBurnBps(),
            10_000
        );
        assertEq(reg.equivocationBurnBps(), 5_000, "the fixture's registry");
    }

    function test_forwarder_mode_stores_no_bitmap_and_slashes_nothing() public {
        _deployAllForwarderOnly();
        for (uint256 i = 0; i < roster.length; ++i) _bondRosterMember(i, 5_000);
        CifTypes.AnchorBody memory b1 = _rotationBody(DON, CFG + 1);
        _viaForwarder(_areport(b1), anchorWf, wfOwner, keccak256("f2"), true);
        assertEq(reg.recordAt(2).acceptedBitmap, 0);
        CifTypes.AnchorBody memory evil = _rotationBody(DON, CFG + 1);
        evil.supersedes = reg.recordAt(2).supersedes;
        evil.policyDigest = keccak256("conflicting set at sequence 2");
        reg.reportEquivocation(_signed(_areport(evil), DON, CFG, _firstF1(), keccak256("e2")));
        assertTrue(reg.frozen());
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.bondOf(roster[i]), 5_000);
    }

    // ---- r69: a retired roster freezes only within EVIDENCE_WINDOW of its last tenure (R68-O1) ------------------------

    /// @dev The genesis publishers (DON, CFG) hand the head to the second key set (DON, CFG + 1) at `seq`.
    function _handOver(uint64 seq) internal {
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        b.sequence = seq;
        bytes memory p = _areport(b);
        reg.publish(
            _signed(p, DON, CFG, _firstF1(), keccak256(abi.encode("r69 old", seq))),
            _signed(p, DON, CFG + 1, _f1(newKeys), keccak256(abi.encode("r69 new", seq)))
        );
    }

    /// @dev A body that conflicts with the accepted set at `seq`, signed by `who` under the genesis configuration.
    function _conflict(uint64 seq, uint256[] memory who) internal view returns (ReportLib.Bundle memory ev, bytes32 d) {
        CifTypes.AnchorBody memory evil = _next(seq);
        evil.supersedes = reg.recordAt(seq).supersedes;
        evil.policyDigest = keccak256(abi.encode("r69 conflicting set", seq));
        ev = _signed(_areport(evil), DON, CFG, who, keccak256(abi.encode("r69 evidence", seq)));
        d = CifTypes.anchorDigest(evil);
    }

    /// @notice r69: publishers that are still the head's freeze the registry with evidence about any set they
    /// authorised, however old. (Kills dropping the head clause of `_timely`.)
    function test_r69_the_governing_roster_freezes_whatever_the_age_of_the_set() public {
        _publishPlain(_next(2));
        vm.warp(block.timestamp + 10 days);
        _publishPlain(_next(3));
        vm.warp(block.timestamp + 365 days);
        assertEq(reg.tenureEnd(reg.head().publishersDigest), 0, "the genesis publishers never stopped governing");
        (ReportLib.Bundle memory ev,) = _conflict(2, _firstF1());
        reg.reportEquivocation(ev);
        assertTrue(reg.frozen());
    }

    /// @notice r69: under a zero floor (the pre-r45 behaviour) a hand-over locks nobody, so the outgoing members can
    /// withdraw as before. (Kills locking the outgoing roster whatever the floor.)
    function test_r69_a_zero_floor_hand_over_locks_nobody() public {
        _handOver(2);
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.lockedUntil(roster[i]), 0);
    }

    /// @notice r69: evidence from a retired roster freezes until EVIDENCE_WINDOW after its tenure ended and from that
    /// second on only reports; the registry keeps working. (Kills `<` turned into `<=` in `_timely`.)
    function test_r69_a_retired_roster_freezes_only_inside_the_window() public {
        bytes32 pd0 = reg.head().publishersDigest;
        _handOver(2);
        uint256 t = block.timestamp;
        assertEq(reg.tenureEnd(pd0), t);
        (ReportLib.Bundle memory ev, bytes32 d) = _conflict(2, _firstF1());
        vm.warp(t + reg.EVIDENCE_WINDOW());
        vm.expectEmit(address(reg));
        emit AnchorSetRegistryEvents.LateAnchorEquivocation(2, reg.recordAt(2).digest, d, uint64(t));
        reg.reportEquivocation(ev);
        assertFalse(reg.frozen(), "late evidence does not freeze");
        CifTypes.AnchorBody memory b3 = _next(3);
        b3.roster = newRoster;
        b3.configVersion = CFG + 1;
        reg.publish(_signed(_areport(b3), DON, CFG + 1, _f1(newKeys), keccak256("r69 b3")), _empty());
        assertTrue(reg.live(), "the new roster still publishes");
        vm.warp(t + reg.EVIDENCE_WINDOW() - 1);
        reg.reportEquivocation(ev);
        assertTrue(reg.frozen(), "one second earlier the same evidence freezes");
    }

    /// @notice r69: the window runs from the moment the roster stopped governing, not from the acceptance of the set
    /// the evidence conflicts with. (Kills keying the tenure end by the incoming publishers.)
    function test_r69_the_window_runs_from_the_hand_over_not_from_the_sets_acceptance() public {
        _publishPlain(_next(2));
        vm.warp(block.timestamp + 15 days);
        _publishPlain(_next(3));
        vm.warp(block.timestamp + 15 days);
        _handOver(4);
        vm.warp(block.timestamp + reg.EVIDENCE_WINDOW() - 1); // 60 days after sequence 2 was accepted
        (ReportLib.Bundle memory ev,) = _conflict(2, _firstF1());
        reg.reportEquivocation(ev);
        assertTrue(reg.frozen());
    }

    /// @notice r69: publishers that govern again are measured from their latest tenure. (Kills writing the tenure end
    /// only once.)
    function test_r69_a_roster_that_governs_again_is_measured_from_its_latest_tenure() public {
        bytes32 pd0 = reg.head().publishersDigest;
        _handOver(2);
        vm.warp(block.timestamp + 40 days);
        CifTypes.AnchorBody memory back = _next(3); // the genesis publishers again
        bytes memory pb = _areport(back);
        reg.publish(
            _signed(pb, DON, CFG + 1, _f1(newKeys), keccak256("r69 back old")),
            _signed(pb, DON, CFG, _firstF1(), keccak256("r69 back new"))
        );
        assertEq(reg.head().publishersDigest, pd0);
        vm.warp(block.timestamp + 10 days);
        _handOver(4);
        uint256 t3 = block.timestamp;
        assertEq(reg.tenureEnd(pd0), t3);
        vm.warp(t3 + reg.EVIDENCE_WINDOW() - 1);
        (ReportLib.Bundle memory ev,) = _conflict(2, _firstF1());
        reg.reportEquivocation(ev);
        assertTrue(reg.frozen());
    }

    /// @notice r69: a hand-over through the forwarder starts the window too. (Kills moving the write from `_accept`
    /// into `publish`.)
    function test_r69_a_forwarder_hand_over_starts_the_window() public {
        bytes32 pd0 = reg.head().publishersDigest;
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        fwd.setConfig(DON, CFG + 1, F, newRoster);
        bytes memory p = _areport(b);
        bytes memory raw =
            _raw(keccak256("r69 fwd"), DON, CFG + 1, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), p);
        bytes memory ctx = abi.encode("c");
        fwd.report(address(reg), raw, ctx, _sigs(raw, ctx, _f1(newKeys)));
        assertEq(reg.headSequence(), 2);
        uint256 t = block.timestamp;
        assertEq(reg.tenureEnd(pd0), t);
        vm.warp(t + reg.EVIDENCE_WINDOW());
        (ReportLib.Bundle memory ev,) = _conflict(2, _firstF1());
        reg.reportEquivocation(ev);
        assertFalse(reg.frozen());
    }

    /// @notice r69: the bound is in time, so a hand-over that jumps the sequence does not shorten it.
    function test_r69_a_sequence_jump_does_not_shorten_the_window() public {
        _publishPlain(_next(2));
        _handOver(uint64(1) << 40);
        vm.warp(block.timestamp + reg.EVIDENCE_WINDOW() - 1);
        (ReportLib.Bundle memory ev,) = _conflict(2, _firstF1());
        reg.reportEquivocation(ev);
        assertTrue(reg.frozen());
    }

    /// @notice r69, documented limit (d): at a zero floor `MAX_SET_WINDOW` is off with the rest of REG-5a, so a set a
    /// retired roster authorised can outlive that roster's window: evidence about it is then late and only slashes,
    /// while the set is still valid.
    function test_r69_a_zero_floor_set_can_outlive_its_rosters_window_documented_limit() public {
        CifTypes.AnchorBody memory b = _next(2);
        b.validUntil = uint64(block.timestamp + 60 days);
        _publishPlain(b);
        _handOver(3);
        vm.warp(block.timestamp + reg.EVIDENCE_WINDOW());
        assertGt(reg.recordAt(2).validUntil, block.timestamp, "the set is still valid");
        (ReportLib.Bundle memory ev,) = _conflict(2, _firstF1());
        reg.reportEquivocation(ev);
        assertFalse(reg.frozen(), "evidence about it no longer freezes");
    }

    /// @notice r69: late evidence still slashes every publisher that signed both sets, and filing it again takes nothing
    /// more.
    function test_r69_late_evidence_still_slashes_the_signers_of_both_sets() public {
        for (uint256 i = 0; i < roster.length; ++i) _bondRosterMember(i, 5_000);
        _publishPlain(_next(2)); // keys 0 and 1 sign the accepted set
        _handOver(3);
        vm.warp(block.timestamp + reg.EVIDENCE_WINDOW());
        uint256[] memory w = new uint256[](2);
        w[0] = keys[1];
        w[1] = keys[2];
        (ReportLib.Bundle memory ev,) = _conflict(2, w);
        uint256 finderBefore = token.balanceOf(address(this));
        reg.reportEquivocation(ev);
        assertFalse(reg.frozen());
        assertEq(bond.bondOf(roster[0]), 5_000); // signed only the accepted set
        assertEq(bond.bondOf(roster[1]), 0); // signed both
        assertEq(bond.bondOf(roster[2]), 5_000); // signed only the conflicting set
        assertEq(token.balanceOf(address(this)), finderBefore + 2_500);
        reg.reportEquivocation(ev);
        assertEq(token.balanceOf(address(this)), finderBefore + 2_500, "a second filing takes nothing");
        assertFalse(reg.frozen());
    }

    /// @notice r69, Mode F (V16-O2): a record accepted through the forwarder carries no signer bitmap, so evidence about
    /// it slashes nobody even when every publisher is bonded. Late evidence therefore neither freezes nor slashes: its
    /// only trace is `LateAnchorEquivocation`. One second earlier the same evidence freezes, and still slashes nobody.
    /// (Kills slashing the evidence's own signers when the accepted record has no bitmap, and freezing on late evidence
    /// because it cannot slash.)
    function test_r69_forwarder_mode_late_evidence_neither_freezes_nor_slashes() public {
        for (uint256 i = 0; i < roster.length; ++i) _bondRosterMember(i, 5_000);
        bytes32 pd0 = reg.head().publishersDigest;
        CifTypes.AnchorBody memory b = _rotationBody(DON, CFG + 1);
        fwd.setConfig(DON, CFG + 1, F, newRoster);
        bytes memory p = _areport(b);
        bytes memory raw = _raw(
            keccak256("r69 fwd late"), DON, CFG + 1, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), p
        );
        bytes memory ctx = abi.encode("c");
        fwd.report(address(reg), raw, ctx, _sigs(raw, ctx, _f1(newKeys)));
        assertEq(reg.headSequence(), 2);
        assertEq(reg.recordAt(2).acceptedBitmap, 0, "the forwarder passed no signatures on");
        uint256 t = block.timestamp;
        assertEq(reg.tenureEnd(pd0), t);
        (ReportLib.Bundle memory ev, bytes32 d) = _conflict(2, _firstF1());
        uint256 finderBefore = token.balanceOf(address(this));
        vm.warp(t + reg.EVIDENCE_WINDOW());
        vm.expectEmit(address(reg));
        emit AnchorSetRegistryEvents.LateAnchorEquivocation(2, reg.recordAt(2).digest, d, uint64(t));
        reg.reportEquivocation(ev);
        assertFalse(reg.frozen(), "late evidence does not freeze");
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.bondOf(roster[i]), 5_000, "late: slashes nobody");
        assertEq(token.balanceOf(address(this)), finderBefore, "late: pays nothing");
        vm.warp(t + reg.EVIDENCE_WINDOW() - 1);
        reg.reportEquivocation(ev);
        assertTrue(reg.frozen(), "one second earlier the same evidence freezes");
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.bondOf(roster[i]), 5_000, "timely: slashes nobody");
        assertEq(token.balanceOf(address(this)), finderBefore, "timely: pays nothing");
    }

    /// @notice r69: one bond answers one proved offence once (the hub's V20-O4). After the slash the signer deposits
    /// again; refiling the evidence, or filing another conflicting body for the same sequence, takes nothing, while the
    /// same signer's double signing at another sequence is a new offence. The bond records the offence under the key
    /// REG-10b states. (Kills slashing by `slashableOf` again, an offence key that ignores the sequence, and any other
    /// change to that key: its tag, its parts or their encoding.)
    function test_r69_an_anchor_offence_is_slashed_once() public {
        for (uint256 i = 0; i < roster.length; ++i) _bondRosterMember(i, 5_000);
        _publishPlain(_next(2)); // keys 0 and 1 sign both accepted sets
        _publishPlain(_next(3));
        uint256[] memory w = new uint256[](2);
        w[0] = keys[1];
        w[1] = keys[2];
        (ReportLib.Bundle memory ev,) = _conflict(2, w);
        reg.reportEquivocation(ev);
        assertTrue(reg.frozen());
        assertEq(bond.bondOf(roster[1]), 0); // signed both
        bytes32 key = keccak256(abi.encode(keccak256("cif15/anchor-offence"), block.chainid, address(reg), uint256(2)));
        assertTrue(bond.offenceSettled(keccak256(abi.encode(key, roster[1]))), "recorded under REG-10b's key");
        _bondRosterMember(1, 5_000); // the signer deposits again
        uint256 finderBefore = token.balanceOf(address(this));
        reg.reportEquivocation(ev);
        CifTypes.AnchorBody memory other = _next(2);
        other.supersedes = reg.recordAt(2).supersedes;
        other.policyDigest = keccak256("r69 another conflicting set");
        reg.reportEquivocation(_signed(_areport(other), DON, CFG, w, keccak256("r69 other evidence")));
        assertEq(bond.bondOf(roster[1]), 5_000, "a settled offence reaches no new stake");
        assertEq(token.balanceOf(address(this)), finderBefore, "nothing is paid twice");
        (ReportLib.Bundle memory ev3,) = _conflict(3, w);
        reg.reportEquivocation(ev3);
        assertEq(bond.bondOf(roster[1]), 0, "double signing at another sequence is a new offence");
        assertEq(token.balanceOf(address(this)), finderBefore + 2_500);
    }

    /// @notice r69: the freeze is reported once. The first timely filing freezes the registry and emits
    /// `AnchorEquivocation`; timely evidence about another set, filed after the freeze, is still verified and still
    /// slashes (REG-10a), but emits no second `AnchorEquivocation`; nor is it late, since the head's publishers stay
    /// timely at any age, frozen or not (REG-10c). (Kills dropping `!frozen` from the freeze branch, dropping the
    /// freeze's event, sending every filing on a frozen registry to the late branch, and a head clause that lapses once
    /// the registry is frozen.)
    function test_r69_a_frozen_registry_reports_the_freeze_once() public {
        _publishPlain(_next(2));
        _publishPlain(_next(3));
        (ReportLib.Bundle memory ev2, bytes32 d2) = _conflict(2, _firstF1());
        (ReportLib.Bundle memory ev3,) = _conflict(3, _firstF1());
        bytes32 acc2 = reg.recordAt(2).digest;
        vm.expectEmit(address(reg));
        emit AnchorSetRegistryEvents.AnchorEquivocation(2, acc2, d2);
        reg.reportEquivocation(ev2);
        assertTrue(reg.frozen());
        // The head's tenure end is zero, so a head clause that lapsed at the freeze would make this filing late.
        vm.warp(block.timestamp + reg.EVIDENCE_WINDOW());
        vm.recordLogs();
        reg.reportEquivocation(ev3);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertGt(logs.length, 0, "the second filing was processed");
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].topics.length == 0) continue;
            assertTrue(
                logs[i].topics[0] != AnchorSetRegistryEvents.AnchorEquivocation.selector, "the freeze is reported once"
            );
            assertTrue(logs[i].topics[0] != AnchorSetRegistryEvents.LateAnchorEquivocation.selector, "timely, not late");
        }
    }
}


/// @dev Event declarations for vm.expectEmit.
library AnchorSetRegistryEvents {
    event AnchorAccepted(uint64 indexed sequence, bytes32 indexed digest, bytes32 publishersDigest, bool rosterChanged);
    event LateAnchorEquivocation(uint64 indexed sequence, bytes32 acceptedDigest, bytes32 otherDigest, uint64 tenureEnd);
    event AnchorEquivocation(uint64 indexed sequence, bytes32 acceptedDigest, bytes32 otherDigest);
}

library KeystoneForwarderEvents {
    event ReportProcessed(address indexed receiver, bytes32 indexed workflowExecutionId, bytes2 indexed reportId, bool result);
}

/// @notice r45 (V20-O2): under a nonzero bond floor a rotation may name only staked members, and the accepted set
/// locks what they hold until it expires. Zero floor keeps the pre-r45 behaviour (checked by every other fixture).
contract CollateralContinuityTest is Base {
    uint256 internal constant FLOOR = 1_000;

    function _liveFreeFloor() internal pure override returns (uint256) {
        return FLOOR;
    }

    function setUp() public {
        _deployAll(true, true, 0);
    }

    function _genesis() internal view returns (CifTypes.AnchorBody memory) {
        return _body(1, bytes32(0), uint64(block.timestamp - 1), uint64(block.timestamp + 1 days));
    }

    function _rotated(uint64 validUntil) internal view returns (CifTypes.AnchorBody memory b) {
        b = _body(2, reg.head().digest, uint64(block.timestamp - 1 hours), validUntil);
    }

    function _areport(CifTypes.AnchorBody memory b) internal view returns (bytes memory) {
        return _areportFor(address(reg), b);
    }

    function _areportFor(address registryAddr, CifTypes.AnchorBody memory b) internal view returns (bytes memory) {
        (, bytes32[] memory wp) = _two(CifTypes.verifierLeaf(anchorLeaf), CifTypes.verifierLeaf(apprLeaf));
        return abi.encode(
            AnchorSetRegistry.AnchorReport({
                kind: CifTypes.KIND_ANCHOR,
                chainId: block.chainid,
                registry: registryAddr,
                body: b,
                workflow: anchorLeaf,
                workflowPath: wp
            })
        );
    }

    function _publishRotated(CifTypes.AnchorBody memory b) internal {
        bytes memory payload = _areport(b);
        ReportLib.Bundle memory prev = _bundle(
            _raw(
                keccak256(abi.encode("pub", b.sequence)),
                DON,
                CFG,
                anchorWf,
                WF_NAME,
                wfOwner,
                bytes2(0),
                uint32(block.timestamp),
                payload
            ),
            _firstF1()
        );
        ReportLib.Bundle memory empty;
        reg.publish(prev, empty);
    }

    function _depositOne(uint256 k, uint256 amount) internal {
        token.mint(roster[k], amount);
        vm.prank(roster[k]);
        token.approve(address(bond), type(uint256).max);
        vm.prank(roster[k]);
        bond.deposit(amount);
    }

    function _depositAll(uint256 amount) internal {
        for (uint256 i = 0; i < roster.length; ++i) {
            _depositOne(i, amount);
        }
    }

    function test_rotation_refuses_a_roster_that_holds_no_stake() public {
        CifTypes.AnchorBody memory b = _rotated(uint64(block.timestamp + 1 days));
        vm.expectRevert(
            abi.encodeWithSelector(AnchorSetRegistry.MemberBelowFloor.selector, roster[0], uint256(0), FLOOR)
        );
        _publishRotated(b);
    }

    function test_rotation_refuses_a_member_one_wei_below_the_floor() public {
        _depositOne(0, FLOOR);
        _depositOne(1, FLOOR);
        _depositOne(2, FLOOR);
        _depositOne(3, FLOOR - 1);
        CifTypes.AnchorBody memory b = _rotated(uint64(block.timestamp + 1 days));
        vm.expectRevert(
            abi.encodeWithSelector(AnchorSetRegistry.MemberBelowFloor.selector, roster[3], FLOOR - 1, FLOOR)
        );
        _publishRotated(b);
    }

    function test_staked_rotation_locks_each_member_until_the_set_expires() public {
        // the set outlives the 7-day unbonding period, so the cooldown can elapse while the lock still holds
        CifTypes.AnchorBody memory b = _rotated(uint64(block.timestamp + 30 days));
        _depositAll(FLOOR);
        _publishRotated(b);
        assertEq(reg.headSequence(), 2);
        for (uint256 i = 0; i < roster.length; ++i) {
            assertEq(bond.lockedUntil(roster[i]), b.validUntil, "locked until the set expires");
        }
        // r45.1 F1: a member at exactly the floor can release nothing, and the payout waits for expiry
        vm.prank(roster[0]);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, roster[0], FLOOR - 1, FLOOR));
        bond.requestUnbond(1);
        _depositOne(1, FLOOR);
        vm.prank(roster[1]);
        bond.requestUnbond(FLOOR);
        assertEq(bond.slashableOf(roster[1]), FLOOR, "the floor stays slashable under the lock");
        vm.warp(uint256(block.timestamp) + 7 days + 1);
        vm.prank(roster[1]);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.StillLocked.selector, roster[1], b.validUntil));
        bond.withdraw();
    }

    /// @notice r45.1 F2: the lock must actually be what blocks the payout. The test warps past `validUntil` and the
    /// cooldown and asserts the money leaves. (Kills a mutant that locks until `type(uint64).max`: it survives the old
    /// version, which only proved `requestUnbond` succeeds.)
    function test_lock_is_released_by_time_after_the_set_expires() public {
        CifTypes.AnchorBody memory b = _rotated(uint64(block.timestamp + 30 days));
        _depositAll(FLOOR);
        _publishRotated(b);
        vm.warp(uint256(b.validUntil) + 1);
        vm.prank(roster[0]);
        bond.requestUnbond(FLOOR);
        vm.warp(uint256(block.timestamp) + 7 days + 1);
        vm.prank(roster[0]);
        assertEq(bond.withdraw(), FLOOR, "the whole stake pays out after the set expires");
    }

    /// @notice r45.1 F1: a lock keeps the floor *slashable*, not merely unwithdrawable: unbonding under a lock cannot
    /// drop the member's slashable stake below the floor.
    function test_locked_member_cannot_unbond_below_the_floor() public {
        CifTypes.AnchorBody memory b = _rotated(uint64(block.timestamp + 30 days));
        _depositAll(FLOOR);
        _publishRotated(b);
        vm.prank(roster[0]);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, roster[0], FLOOR - 1, FLOOR));
        bond.requestUnbond(1);
        _depositOne(0, FLOOR);
        vm.prank(roster[0]);
        bond.requestUnbond(FLOOR); // only the excess above the floor may leave
        assertEq(bond.slashableOf(roster[0]), FLOOR, "the floor stays slashable while the set governs");
    }

    /// @notice r45.1 F4: the accepted set locks every member's funds, and only f+1 of the new roster sign the rotation,
    /// so a window past `MAX_SET_WINDOW` is refused.
    function test_rotation_window_beyond_the_maximum_is_refused() public {
        _depositAll(FLOOR);
        CifTypes.AnchorBody memory b = _rotated(uint64(block.timestamp + 31 days));
        vm.expectRevert(
            abi.encodeWithSelector(
                AnchorSetRegistry.SetWindowTooLong.selector, b.validUntil, block.timestamp + reg.MAX_SET_WINDOW()
            )
        );
        _publishRotated(b);
    }

    /// @notice r45.1 F5: a deployment with a floor must name the registry a slasher; without it the first rotation
    /// reverts `NotSlasher`, before any lock or acceptance is written.
    function test_a_floor_without_the_registry_as_slasher_fails_loudly_at_publish() public {
        AttesterBond b2 = new AttesterBond(IToken(address(token)), 7 days, FLOOR);
        b2.freezeSlashers();
        AnchorSetRegistry r2 = new AnchorSetRegistry(_genesis(), address(0), wfOwner, true, b2, 5_000);
        for (uint256 i = 0; i < roster.length; ++i) {
            token.mint(roster[i], FLOOR);
            vm.prank(roster[i]);
            token.approve(address(b2), type(uint256).max);
            vm.prank(roster[i]);
            b2.deposit(FLOOR);
        }
        CifTypes.AnchorBody memory b =
            _body(2, r2.head().digest, uint64(block.timestamp - 1), uint64(block.timestamp + 1 days));
        ReportLib.Bundle memory prev = _bundle(
            _raw(
                keccak256(abi.encode("r45.notslasher")),
                DON,
                CFG,
                anchorWf,
                WF_NAME,
                wfOwner,
                bytes2(0),
                uint32(block.timestamp),
                _areportFor(address(r2), b)
            ),
            _firstF1()
        );
        ReportLib.Bundle memory empty;
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.NotSlasher.selector, address(r2)));
        r2.publish(prev, empty);
        assertEq(r2.headSequence(), 1, "nothing was accepted");
    }

    function test_genesis_is_exempt_from_the_floor() public {
        // the constructor published genesis above with an empty bond and a nonzero floor: it is reachable and served
        assertEq(reg.headSequence(), 1);
        assertEq(bond.lockedUntil(roster[0]), 0, "genesis places no locks");
    }

    // ---- r69: a roster that hands over stays at stake for its evidence window ----------------------------------------

    uint256[] internal newKeysC;
    address[] internal newRosterC;

    /// @dev Four fresh members, each with `FLOOR` deposited: the roster the genesis publishers hand over to.
    function _stakedRoster() internal {
        delete newKeysC;
        delete newRosterC;
        for (uint256 i = 0; i < 4; ++i) {
            uint256 k = uint256(keccak256(abi.encode("r69 staked roster", i)));
            address a = vm.addr(k);
            newKeysC.push(k);
            newRosterC.push(a);
            token.mint(a, FLOOR);
            vm.prank(a);
            token.approve(address(bond), type(uint256).max);
            vm.prank(a);
            bond.deposit(FLOOR);
        }
    }

    /// @dev The hand-over body at `seq`: the head's successor, naming the staked roster under (DON, CFG + 1).
    function _handOverBody(uint64 seq) internal view returns (CifTypes.AnchorBody memory b) {
        b = _body(seq, reg.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        b.configVersion = CFG + 1;
        b.roster = newRosterC;
    }

    function _newF1() internal view returns (uint256[] memory w) {
        w = new uint256[](2);
        w[0] = newKeysC[0];
        w[1] = newKeysC[1];
    }

    /// @dev The genesis publishers (DON, CFG), keys 0 and 1, hand the head to the staked roster at `seq`, directly.
    function _handOverC(uint64 seq) internal {
        _stakedRoster();
        bytes memory p = _areport(_handOverBody(seq));
        reg.publish(
            _bundle(
                _raw(keccak256(abi.encode("r69 c3 old", seq)), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), p),
                _firstF1()
            ),
            _bundle(
                _raw(keccak256(abi.encode("r69 c3 new", seq)), DON, CFG + 1, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), p),
                _newF1()
            )
        );
    }

    /// @dev The same hand-over, delivered by the forwarder under the staked roster's DON configuration.
    function _handOverViaForwarder(uint64 seq) internal {
        _stakedRoster();
        fwd.setConfig(DON, CFG + 1, F, newRosterC);
        bytes memory raw = _raw(
            keccak256(abi.encode("r69 c3 fwd", seq)), DON, CFG + 1, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp),
            _areport(_handOverBody(seq))
        );
        bytes memory ctx = abi.encode("c");
        fwd.report(address(reg), raw, ctx, _sigs(raw, ctx, _newF1()));
    }

    /// @dev A body conflicting with the accepted set at `seq`, signed by the genesis keys `k1` and `k2` under (DON, CFG).
    function _conflictC(uint64 seq, uint256 k1, uint256 k2) internal view returns (ReportLib.Bundle memory) {
        CifTypes.AnchorBody memory evil =
            _body(seq, reg.recordAt(seq).supersedes, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 1 days));
        evil.policyDigest = keccak256(abi.encode("r69 c3 conflicting set", seq));
        uint256[] memory w = new uint256[](2);
        w[0] = k1;
        w[1] = k2;
        return _bundle(
            _raw(keccak256(abi.encode("r69 c3 evidence", seq)), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), _areport(evil)),
            w
        );
    }

    /// @notice r69: a hand-over locks the outgoing roster's members for its evidence window. Long after their set
    /// expired, up to the window's last second, none of them can unbond below the floor, and a freeze takes the floor
    /// from each key that signed both sets. (Kills dropping the outgoing lock, or locking for less than the window.)
    function test_r69_a_hand_over_locks_the_outgoing_roster_through_its_window() public {
        _depositAll(FLOOR);
        CifTypes.AnchorBody memory s2 = _rotated(uint64(block.timestamp + 10 days)); // the same publishers, now staked
        _publishRotated(s2);
        // republishing with the same publishers is no hand-over: the lock is the set's own (kills locking on every publish)
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.lockedUntil(roster[i]), s2.validUntil);
        vm.warp(block.timestamp + 5 days);
        uint256 th = block.timestamp;
        _handOverC(3);
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.lockedUntil(roster[i]), th + reg.EVIDENCE_WINDOW());
        vm.warp(th + reg.EVIDENCE_WINDOW() - 1); // the set expired long ago; the roster's window has one second left
        vm.prank(roster[1]);
        vm.expectRevert(abi.encodeWithSelector(AttesterBond.BelowFreeFloor.selector, roster[1], 0, FLOOR));
        bond.requestUnbond(FLOOR);
        reg.reportEquivocation(_conflictC(2, keys[1], keys[2]));
        assertTrue(reg.frozen());
        assertEq(bond.slashableOf(roster[1]), 0, "the key that signed both sets lost the floor");
        assertEq(bond.slashableOf(roster[2]), FLOOR, "a key that signed only the conflicting set keeps its stake");
    }

    /// @notice r69, documented limit: a lock restores nothing. Members whose last set had expired could unbond before a
    /// late hand-over; what they asked to withdraw is no longer slashable, so inside the window after the hand-over
    /// their evidence freezes the registry and slashes nothing. The new lock only delays the payout.
    function test_r69_members_that_unbonded_before_a_late_hand_over_freeze_for_free_documented_limit() public {
        _depositAll(FLOOR);
        CifTypes.AnchorBody memory s2 = _rotated(uint64(block.timestamp + 10 days));
        _publishRotated(s2);
        vm.warp(uint256(s2.validUntil) + 1);
        for (uint256 i = 0; i < roster.length; ++i) {
            vm.prank(roster[i]);
            bond.requestUnbond(FLOOR);
        }
        vm.warp(block.timestamp + 10 days);
        uint256 th = block.timestamp;
        _handOverC(3);
        assertEq(bond.lockedUntil(roster[0]), th + reg.EVIDENCE_WINDOW(), "the payout waits for the window");
        vm.warp(th + reg.EVIDENCE_WINDOW() - 1);
        reg.reportEquivocation(_conflictC(3, keys[0], keys[1])); // both keys also signed the accepted hand-over
        assertTrue(reg.frozen());
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.bondOf(roster[i]), FLOOR, "nothing was slashed");
    }

    /// @notice r69: a hand-over through the forwarder locks the outgoing roster too. (Kills locking it in `publish` only.)
    function test_r69_a_forwarder_hand_over_locks_the_outgoing_roster() public {
        _depositAll(FLOOR);
        _publishRotated(_rotated(uint64(block.timestamp + 10 days)));
        vm.warp(block.timestamp + 5 days);
        uint256 th = block.timestamp;
        _handOverViaForwarder(3);
        assertEq(reg.headSequence(), 3, "the forwarder delivered the hand-over");
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.lockedUntil(roster[i]), th + reg.EVIDENCE_WINDOW());
    }

    /// @notice r69: the window runs from the hand-over even when the outgoing roster's last set had expired long before,
    /// so f+1 of its members can still veto a take-over of an expired registry by freezing it. (Kills dating the window
    /// from that set's expiry.)
    function test_r69_a_late_hand_over_keeps_the_old_rosters_veto() public {
        _depositAll(FLOOR);
        CifTypes.AnchorBody memory s2 = _rotated(uint64(block.timestamp + 10 days));
        _publishRotated(s2);
        bytes32 pd0 = reg.recordAt(2).publishersDigest;
        vm.warp(uint256(s2.validUntil) + 40 days);
        assertFalse(reg.live(), "the registry had expired");
        uint256 th = block.timestamp;
        _handOverC(3); // keys 0 and 1 of the old roster sign it, as they would a take-over
        assertEq(reg.tenureEnd(pd0), th);
        ReportLib.Bundle memory veto = _conflictC(3, keys[2], keys[3]); // the other two members sign another successor
        vm.warp(th + reg.EVIDENCE_WINDOW());
        reg.reportEquivocation(veto);
        assertFalse(reg.frozen(), "the veto has a deadline");
        vm.warp(th + reg.EVIDENCE_WINDOW() - 1);
        reg.reportEquivocation(veto);
        assertTrue(reg.frozen(), "inside it the old roster's other half freezes the registry");
    }

    /// @notice r69 review: a hand-over that keeps the members and changes only the configuration version is a hand-over.
    /// It ends the old publishers' tenure, and the outgoing lock and the new set's lock fall on the same addresses, so
    /// each member stays locked until the later of the window's end and the new set's expiry; the old configuration's
    /// evidence is timely for the window and late after it. (Kills sparing the members that stay on.)
    function test_r69_a_configuration_only_hand_over_ends_the_tenure_and_locks_for_the_window() public {
        _depositAll(FLOOR);
        bytes32 pd0 = reg.head().publishersDigest;
        CifTypes.AnchorBody memory b =
            _body(2, reg.head().digest, uint64(block.timestamp - 1 hours), uint64(block.timestamp + 20 days));
        b.configVersion = CFG + 1; // the same roster under the next configuration version
        bytes memory p = _areport(b);
        uint256 th = block.timestamp;
        reg.publish(
            _bundle(_raw(keccak256("r69 cfg old"), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(th), p), _firstF1()),
            _bundle(_raw(keccak256("r69 cfg new"), DON, CFG + 1, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(th), p), _firstF1())
        );
        assertTrue(reg.head().publishersDigest != pd0, "a new configuration version changes the publishers");
        assertEq(reg.tenureEnd(pd0), th);
        for (uint256 i = 0; i < roster.length; ++i) {
            assertEq(bond.lockedUntil(roster[i]), th + reg.EVIDENCE_WINDOW(), "the window outlasts the 20-day set");
        }
        ReportLib.Bundle memory ev = _conflictC(2, keys[2], keys[3]);
        vm.warp(th + reg.EVIDENCE_WINDOW());
        reg.reportEquivocation(ev);
        assertFalse(reg.frozen(), "late once the window has passed");
        vm.warp(th + reg.EVIDENCE_WINDOW() - 1);
        reg.reportEquivocation(ev);
        assertTrue(reg.frozen(), "the old configuration's evidence freezes inside the window");
    }

    /// @notice r69, documented limit: the genesis set is exempt from the floor (REG-3), so a genesis roster that never
    /// staked can freeze inside its window for free: the evidence slashes nothing.
    function test_r69_an_unstaked_genesis_roster_freezes_for_free_inside_its_window_documented_limit() public {
        _handOverC(2);
        vm.warp(block.timestamp + reg.EVIDENCE_WINDOW() - 1);
        reg.reportEquivocation(_conflictC(2, keys[0], keys[1]));
        assertTrue(reg.frozen());
        for (uint256 i = 0; i < roster.length; ++i) assertEq(bond.bondOf(roster[i]), 0);
    }

    /// @notice r69: the window is as long as `MAX_SET_WINDOW`, so it covers every set the outgoing roster authorised.
    /// The hand-over set may stay valid for the longest window a floor allows, and evidence that it was equivocated
    /// freezes up to that set's last valid second. (Kills a shorter window; the first assertion pins the constant.)
    function test_r69_the_window_covers_the_longest_set_the_outgoing_roster_authorised() public {
        assertEq(reg.EVIDENCE_WINDOW(), 30 days);
        _depositAll(FLOOR);
        _publishRotated(_rotated(uint64(block.timestamp + 10 days))); // the same publishers, now staked
        _stakedRoster();
        CifTypes.AnchorBody memory b = _handOverBody(3);
        b.validUntil = uint64(block.timestamp + 30 days); // the longest window a nonzero floor allows (r45.1)
        bytes memory p = _areport(b);
        reg.publish(
            _bundle(
                _raw(keccak256("r69 c31 old"), DON, CFG, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), p),
                _firstF1()
            ),
            _bundle(
                _raw(keccak256("r69 c31 new"), DON, CFG + 1, anchorWf, WF_NAME, wfOwner, bytes2(0), uint32(block.timestamp), p),
                _newF1()
            )
        );
        vm.warp(uint256(b.validUntil) - 1); // the hand-over set's last valid second
        reg.reportEquivocation(_conflictC(3, keys[0], keys[1]));
        assertTrue(reg.frozen(), "evidence about a set the outgoing roster authorised freezes while that set is valid");
        assertEq(bond.slashableOf(roster[0]), 0, "the floor of each key that signed both sets is taken");
    }
}
