// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Base, RecordingConsumer} from "./Base.sol";
import {CifTypes} from "../src/CifTypes.sol";
import {InferenceHub} from "../src/InferenceHub.sol";
import {ReportLib} from "../src/ReportLib.sol";

/// @notice Positive path end to end, through the real KeystoneForwarder and through direct mode.
contract SmokeTest is Base {
    function setUp() public {
        _deployAll(true, true, 100); // 1% fee
    }

    function test_forwarder_path_settles_and_pays() public {
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(requester, p);
        assertEq(token.balanceOf(address(hub)), 10_000);

        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 400, 0x1); // executor 0 only (tier 1)
        bytes memory raw = _wrap(_report(r, output, _proofs()), keccak256("exec 1"));
        bytes memory ctx = abi.encode("ctx");
        fwd.report(address(hub), raw, ctx, _sigs(raw, ctx, _firstF1()));

        InferenceHub.Request memory q = hub.requestOf(id);
        assertEq(uint8(q.status), uint8(InferenceHub.Status.Settled));
        // charge 400 * 10 = 4000; fee 40; payout 3960 to roster[0]; refund 6000
        assertEq(hub.claimable(treasury), 40);
        assertEq(hub.claimable(roster[0]), 3960);
        assertEq(hub.claimable(requester), 6000);
        assertEq(hub.resultOf(id).outputCommitment, r.outputCommitment);
        assertTrue(hub.isFinal(id));
    }

    function test_direct_path_settles() public {
        InferenceHub.RequestParams memory p = _params();
        bytes32 id = _ask(requester, p);
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 1000, 0x2);
        bytes memory raw = _wrap(_report(r, output, _proofs()), keccak256("exec 2"));
        hub.settle(_bundle(raw, _firstF1()));
        assertEq(uint8(hub.requestOf(id).status), uint8(InferenceHub.Status.Settled));
        assertEq(hub.claimable(requester), 0);
        assertEq(hub.claimable(roster[1]), 9900);
        vm.prank(roster[1]);
        hub.withdraw(roster[1]);
        assertEq(token.balanceOf(roster[1]), 9900);
    }

    function test_callback_delivers_result() public {
        RecordingConsumer c = new RecordingConsumer();
        InferenceHub.RequestParams memory p = _params();
        token.mint(address(c), 10_000);
        c.approveToken(token, address(hub), type(uint256).max);
        bytes32 id = c.ask(hub, p);
        bytes memory output = bytes("approve");
        CifTypes.Receipt memory r = _receipt(id, p, output, 10, 0x1); // r40: the named attester must have signed
        bytes memory raw = _wrap(_report(r, output, _proofs()), keccak256("exec 3"));
        hub.settle(_bundle(raw, _firstF1()));
        assertEq(c.calls(), 1);
        assertEq(c.lastOutput(), output);
    }
}
