// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {T3Fixture} from "./T3.t.sol";
import {TestToken} from "./Base.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";

/// @dev A payment token that reaches back into a target contract on its next `transferFrom`, and records the first
/// four bytes of what came back (zero on success) instead of bubbling it, so the transfer itself still completes.
/// That is how a hostile token sees the inside of a locked call: the outer entrypoint cannot show it.
contract ReenteringToken is TestToken {
    address public target;
    bytes public payload;
    bool public armed;
    bytes4 public seen;

    function arm(address t, bytes calldata p) external {
        target = t;
        payload = p;
        armed = true;
        seen = bytes4(0);
    }

    function transferFrom(address f, address to, uint256 a) external override returns (bool) {
        if (armed) {
            armed = false;
            (bool ok, bytes memory ret) = target.call(payload);
            bytes4 sel;
            if (!ok) {
                assembly {
                    sel := mload(add(ret, 32))
                }
            }
            seen = sel;
        }
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}

/// @notice r54 (Security NIT): `checkTrace` carries the dispute's reentrancy guard, and the guard runs before the
/// `NotHub` sender check. A hostile payment token pulled inside `challenge` re-enters `checkTrace`; with the modifier
/// the re-entry sees `Locked`, without it `NotHub`, so the first assertion fails if the modifier is dropped or moved
/// after the sender check. The second assertion pins the sender check itself, so the first is not vacuous.
contract ReentryTest is T3Fixture {
    ReenteringToken internal rt;

    function _newToken() internal override returns (TestToken) {
        rt = new ReenteringToken();
        return rt;
    }

    function _payload() internal pure returns (bytes memory) {
        return abi.encodeWithSelector(ReceiptDispute.checkTrace.selector, bytes(""), false);
    }

    function test_a_reentrant_checkTrace_from_the_bond_pull_is_locked() public {
        Ctx memory c = _settled(8, 2);
        rt.arm(address(t3), _payload());
        bytes32 claimId = _challenge(c, c.truth);
        assertTrue(claimId != bytes32(0), "the challenge itself succeeds");
        assertEq(rt.seen(), ReceiptDispute.Locked.selector, "the re-entry met the lock, not the sender check");
    }

    function test_a_direct_checkTrace_call_is_refused_as_not_hub() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(ReceiptDispute.NotHub.selector, stranger));
        t3.checkTrace(bytes(""), false);
    }
}
