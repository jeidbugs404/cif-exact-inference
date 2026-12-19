// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Qvm2GasBench} from "./Qvm2Gas.t.sol";

/// @notice v20 S3b: the QVM v2 gas bench on the small transformer's dispute fixtures; the per-kind step figures come
/// from `small-opsteps.json` (written from the engine's states, each transition checked by the Python reference).
/// The test contract holds two 101,620-state traces in memory, which exceeds forge's default per-test gas limit, so
/// record_gas.py runs it with `--gas-limit 9223372036854775807`. That limit is the harness's, not a transaction's:
/// every figure is one `--isolate` transaction, and the tiny benches give their receipts' figures under it.
contract Qvm2SmallGasBench is Qvm2GasBench {
    function _vec() internal pure virtual override returns (string memory) {
        return "../vectors/small-dispute.json";
    }

    function _classes() internal pure override returns (uint256) {
        return 8;
    }

    function _opsteps() internal pure override returns (string memory) {
        return "../vectors/small-opsteps.json";
    }
}

contract Qvm2SmallMidGasBench is Qvm2SmallGasBench {
    function _vec() internal pure override returns (string memory) {
        return "../vectors/small-dispute-mid-RECIP.json";
    }

    function _liarChangesAnswer() internal pure override returns (bool) {
        return false;
    }
}
