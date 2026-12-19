// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Test.sol";
import {Qvm2Fixture} from "../test/Qvm2T3.t.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {IStepVerifier} from "../src/IStepVerifier.sol";

/// @notice Gas of tier 3 with QVM v2 as the trace specification, measured on a tiny trained transformer.
/// - First, `verifyStep` alone as its own transaction, on the first true transition out of a state of each kind the
///   transformer's trace has (`vectors/tiny-opsteps.json`).
/// - Then a whole dispute over a receipt through `ReceiptDispute`, for both outcomes (`vectors/tiny-dispute.json`).
///
/// The traces come from the reference machine's run of the tiny transformer on one test sequence. RUNNING states are
/// up to 4,037 bytes.
///
/// Not part of the test suite or the mutation probe. Run it with
/// `FOUNDRY_TEST=bench forge test --offline --isolate -vv --match-contract Qvm2GasBench`.
///
/// Every call is its own transaction, so the numbers include the 21,000 base and the calldata. The dispute's
/// transactions match `QvmGas.t.sol`'s, withdrawals included, so the totals compare. Local EVM, shanghai rules; no L2
/// data fee.
contract Qvm2GasBench is Qvm2Fixture {
    struct Tally {
        uint256 total;
        uint256 calldata_;
        uint256 calls;
        uint256 maxTx;
        uint256 rounds;
    }

    function _calldataGas(bytes memory data) internal pure returns (uint256 g) {
        for (uint256 i = 0; i < data.length; ++i) {
            g += data[i] == 0 ? 4 : 16;
        }
    }

    function _tx(Tally memory t, address from, address to, bytes memory data) internal returns (uint256 used, bytes memory ret) {
        vm.prank(from);
        bool ok;
        (ok, ret) = to.call(data);
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
        used = vm.lastCallGas().gasTotalUsed;
        require(used >= 21_000, "run with --isolate: each call must be measured as its own transaction");
        t.total += used;
        t.calldata_ += _calldataGas(data);
        t.calls += 1;
        if (used > t.maxTx) t.maxTx = used;
    }

    /// @dev `verifyStep` alone on the fixture's first true transition out of a state of kind `kind`.
    function _stepGas(string memory j, string memory kind) internal {
        string memory key = string.concat(".steps_by_kind.", kind);
        uint32 i = uint32(vm.parseJsonUint(j, string.concat(key, ".index")));
        bytes memory x = vm.parseJsonBytes(j, string.concat(key, ".x"));
        bytes memory y = vm.parseJsonBytes(j, string.concat(key, ".y"));
        Tally memory t;
        (uint256 used, bytes memory ret) = _tx(t, stranger, address(t3.spec()), abi.encodeCall(IStepVerifier.verifyStep, (i, x, y)));
        require(abi.decode(ret, (bool)), "a true step");
        console2.log(string.concat("verifyStep, ", kind, " (state bytes)"), x.length);
        console2.log(string.concat("verifyStep, ", kind), used);
        console2.log("  of which calldata", t.calldata_);
    }

    struct Moves {
        bytes32 claimId;
        uint256 challenge;
        uint256 defend;
        uint256 decide;
        uint256 settle;
        uint256 withdraw;
    }

    function _rounds(Tally memory t, bytes32 claimId, Trace memory mine, Trace memory r) internal {
        DisputeBisection g = t3.game();
        while (true) {
            DisputeBisection.Claim memory cl = g.claimOf(claimId);
            if (cl.hi == cl.lo + 1) break;
            uint32 mid = g.midOf(claimId);
            _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.revealDefender, (claimId, _at(r, mid))));
            _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.revealChallenger, (claimId, _at(mine, mid))));
            t.rounds += 1;
        }
    }

    function _dispute(bool lyingReceipt) internal {
        Ctx memory c = _settledQvm2(lyingReceipt);
        Trace memory mine = lyingReceipt ? c.truth : _sparse(_json(), "liar");
        uint32 n = _steps(c.receipt);
        Tally memory t;
        Moves memory m;
        bytes memory ret;
        (m.challenge, ret) = _tx(t, challenger, address(t3), abi.encodeCall(ReceiptDispute.challenge, (_opening(c, mine))));
        m.claimId = abi.decode(ret, (bytes32));
        (m.defend,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.defend, (m.claimId, _at(c.receipt, 0), _at(c.receipt, n))));
        _rounds(t, m.claimId, mine, c.receipt);
        DisputeBisection.Claim memory f = t3.game().claimOf(m.claimId);
        assertEq(f.lo, _k(), "the game converges on the lie");
        (m.decide,) = _tx(t, stranger, address(t3.game()), abi.encodeCall(DisputeBisection.decide, (m.claimId, mine.st[f.lo], mine.st[f.hi], c.receipt.st[f.hi])));
        (m.settle,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.settle, (m.claimId)));
        assertEq(hub.requestOf(c.id).tainted, lyingReceipt, "the outcome follows the trace");
        (m.withdraw,) = _tx(t, challenger, address(t3), abi.encodeCall(ReceiptDispute.withdraw, ()));
        if (lyingReceipt) _tx(t, requester, address(t3), abi.encodeCall(ReceiptDispute.withdraw, ()));
        else _tx(t, attester, address(t3), abi.encodeCall(ReceiptDispute.withdraw, ())); // the defender's share
        _log(lyingReceipt, n, t, m);
    }

    function _log(bool lyingReceipt, uint32 n, Tally memory t, Moves memory m) internal pure {
        console2.log(lyingReceipt ? "QVM2, lying receipt, honest challenger: steps" : "QVM2, honest receipt, lying challenger: steps", uint256(n));
        console2.log("  challenge", m.challenge);
        console2.log("  defend", m.defend);
        console2.log("  rounds", t.rounds);
        console2.log("  decide (three QVM2 states, one verifyStep each side)", m.decide);
        console2.log("  settle", m.settle);
        console2.log("  withdraw (challenger)", m.withdraw);
        console2.log("  transactions", t.calls);
        console2.log("  gas, all transactions", t.total);
        console2.log("  of which calldata", t.calldata_);
        console2.log("  largest single transaction", t.maxTx);
    }

    /// @dev The fixture of one first true transition per state kind (v20 S3b: was a hardcoded path).
    function _opsteps() internal pure virtual returns (string memory) {
        return "../vectors/tiny-opsteps.json";
    }

    function test_bench_qvm2_gas() public {
        string memory j = vm.readFile(_opsteps());
        string[] memory kinds = vm.parseJsonStringArray(j, ".kinds");
        for (uint256 i; i < kinds.length; ++i) {
            _stepGas(j, kinds[i]);
        }
        _dispute(true);
        _restake();
        _dispute(false);
    }

    function _restake() internal {
        uint256 have = bond.bondOf(attester);
        if (have < STAKE) {
            token.mint(attester, STAKE - have);
            vm.prank(attester);
            bond.deposit(STAKE - have);
        }
    }
}

/// @notice The same bench with the lie in the middle of the trace (`vectors/tiny-dispute-mid-RECIP.json`): the first
/// softmax reciprocal there, so `decide` checks a RECIP step.
contract Qvm2MidGasBench is Qvm2GasBench {
    function _vec() internal pure override returns (string memory) {
        return "../vectors/tiny-dispute-mid-RECIP.json";
    }

    function _liarChangesAnswer() internal pure override returns (bool) {
        return false;
    }
}
