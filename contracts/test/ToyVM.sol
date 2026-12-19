// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IStepVerifier} from "../src/IStepVerifier.sol";

/// @title ToyVM: a deterministic one-step runtime used only to exercise the bisection game.
/// @notice A state is exactly 32 bytes: a big-endian uint128 value in the first 16 and zeros in the last 16. Step `i` is
/// deterministic from the index and the input state: `value' = value * (1 + i % 2) + (i % 3)`. This is not a model, an
/// opcode set or an execution engine; it is a transition function small enough to read, so the dispute tests check real
/// arithmetic rather than a mock. A production T3 deployment names a verifier whose answer is a validity proof (T4) or a
/// referee quorum.
/// @dev The verifier compares whole states. Each input has at most one accepted output, which is what the game's
/// argument needs (`IStepVerifier`). The r4 version compared only the value and ignored the last 16 bytes, so two
/// different states were both "the successor"; a cheater could then force `Undecidable` and walk away with its bond
/// (review finding R4-M1, reproduced in `review-t3/`).
contract ToyVM is IStepVerifier {
    function verifyStep(uint32 index, bytes calldata stateIn, bytes calldata stateOut) external pure returns (bool) {
        if (stateIn.length != 32 || stateOut.length != 32) return false;
        bytes32 wordIn = bytes32(stateIn);
        if (uint256(wordIn) & type(uint128).max != 0) return false; // not a state of this runtime: no successor
        uint256 expected = uint256(uint128(uint256(wordIn) >> 128)) * (1 + (index % 2)) + (index % 3);
        if (expected > type(uint128).max) return false;
        return bytes32(stateOut) == bytes32(expected << 128);
    }
}

/// @title AlwaysTrue: a verifier that accepts every transition. Used to show what happens when the verifier is broken.
contract AlwaysTrue is IStepVerifier {
    function verifyStep(uint32, bytes calldata, bytes calldata) external pure returns (bool) {
        return true;
    }
}

/// @title AlwaysFalse: a verifier that refuses every transition. A dispute must then move no money.
contract AlwaysFalse is IStepVerifier {
    function verifyStep(uint32, bytes calldata, bytes calldata) external pure returns (bool) {
        return false;
    }
}

/// @title NoopToken: reports success and moves nothing. The dispute contract must notice by balance delta.
contract NoopToken {
    function balanceOf(address) external pure returns (uint256) {
        return 0;
    }

    function transfer(address, uint256) external pure returns (bool) {
        return true;
    }

    function transferFrom(address, address, uint256) external pure returns (bool) {
        return true;
    }
}

/// @title StingyToken: takes deposits like a normal token but reports success on `transfer` and pays nothing. The dispute
/// contract must notice on every payout by balance delta (review finding F5: this guard had no test).
contract StingyToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 a) external {
        balanceOf[to] += a;
    }

    function approve(address s, uint256 a) external returns (bool) {
        allowance[msg.sender][s] = a;
        return true;
    }

    function transfer(address, uint256) external pure returns (bool) {
        return true;
    }

    function transferFrom(address f, address to, uint256 a) external returns (bool) {
        allowance[f][msg.sender] -= a;
        balanceOf[f] -= a;
        balanceOf[to] += a;
        return true;
    }
}
