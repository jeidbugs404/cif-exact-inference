// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Qvm2GasBench} from "./Qvm2Gas.t.sol";

/// @notice v20 S3c: the QVM v2 gas bench on the 2,099,813-step image's dispute fixtures; the per-kind step figures come
/// from `large-opsteps.json` (written from the engine's states, each transition checked by the Python reference).
/// The test contract holds up to eight 2,099,814-state traces in memory (two disputes in one test, 538 MB), which
/// exceeds forge's default per-test gas and EVM memory limits, so record_gas.py runs it with
/// `--gas-limit 9223372036854775807 --memory-limit 1073741824`. Those limits are the harness's, not a transaction's:
/// every figure is one `--isolate` transaction.
contract Qvm2LargeGasBench is Qvm2GasBench {
    function _vec() internal pure virtual override returns (string memory) {
        return "../vectors/large-dispute.json";
    }

    function _classes() internal pure override returns (uint256) {
        return 16;
    }

    function _opsteps() internal pure override returns (string memory) {
        return "../vectors/large-opsteps.json";
    }
}

contract Qvm2LargeMidGasBench is Qvm2LargeGasBench {
    function _vec() internal pure virtual override returns (string memory) {
        return "../vectors/large-dispute-mid-RECIP.json";
    }

    function _liarChangesAnswer() internal pure override returns (bool) {
        return false;
    }
}
