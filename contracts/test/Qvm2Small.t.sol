// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Qvm2T3Test} from "./Qvm2T3.t.sol";

/// @notice v20 S3b: the release's tier-3 QVM v2 tests on the small transformer (SMALL-INT-SPEC.md: A2's trained model,
/// B2's compiler, 101,619 steps, K = 8 classes). The native engine writes its dispute fixtures (`qvm2 gen-dispute`).
contract Qvm2SmallT3Test is Qvm2T3Test {
    function _vec() internal pure virtual override returns (string memory) {
        return "../vectors/small-dispute.json";
    }

    function _classes() internal pure override returns (uint256) {
        return 8;
    }
}

/// @notice The same with the lie at a RECIP step in the middle of the trace.
contract Qvm2SmallMidT3Test is Qvm2SmallT3Test {
    function _vec() internal pure override returns (string memory) {
        return "../vectors/small-dispute-mid-RECIP.json";
    }

    function _liarChangesAnswer() internal pure override returns (bool) {
        return false;
    }
}
