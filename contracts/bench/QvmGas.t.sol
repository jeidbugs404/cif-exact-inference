// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/Test.sol";
import {QvmFixture} from "../test/QvmT3.t.sol";
import {DisputeBisection} from "../src/DisputeBisection.sol";
import {ReceiptDispute} from "../src/ReceiptDispute.sol";
import {IStepVerifier} from "../src/IStepVerifier.sol";

/// @notice Gas of tier 3 with QVM v1 as the trace specification: one `verifyStep` per instruction kind as its own
/// transaction, then a whole dispute over a QVM receipt through `ReceiptDispute`, both outcomes. The traces are the Python
/// reference's run of one real handwritten digit through the trained optdigits classifier (`vectors/qvm-digit.json`);
/// RUNNING and HALTED states are 3,237 bytes, against the toy's 32. Not part of
/// the test suite or the mutation probe: `FOUNDRY_TEST=bench forge test --offline --isolate -vv --match-contract
/// QvmGasBench`. Every call is its own transaction, so the numbers include the 21,000 base and calldata. The dispute's
/// transactions match `ReceiptDisputeGas.t.sol`'s, withdrawals included, so the totals compare. Local EVM, shanghai
/// rules; no L2 data fee.
contract QvmGasBench is QvmFixture {
    function _vec() internal pure override returns (string memory) {
        return "../vectors/qvm-digit.json";
    }

    function _run() internal pure override returns (string memory) {
        return ".digit";
    }

    function _liar() internal pure override returns (string memory) {
        return ".digit_liar";
    }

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

    /// @dev `verifyStep` alone on the first transition out of a state whose instruction has opcode `op` (0 = INIT). The
    /// trace ends at its HALTED state, whose successor is itself (section 6).
    function _stepGas(bytes[] memory st, uint8 op, string memory label) internal {
        for (uint32 i; i < st.length; ++i) {
            bytes memory x = st[i];
            if (op == 0 ? x[0] != 0x00 : (x[0] == 0x00 || uint8(x[37]) != op)) continue;
            bytes memory y = i + 1 < st.length ? st[i + 1] : x;
            Tally memory t;
            (uint256 used, bytes memory ret) =
                _tx(t, stranger, address(t3.spec()), abi.encodeCall(IStepVerifier.verifyStep, (i, x, y)));
            require(abi.decode(ret, (bool)), "a true step");
            console2.log(label, used);
            console2.log("  of which calldata", t.calldata_);
            return;
        }
        revert("no such step");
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
        Ctx memory c = _settledQvm(lyingReceipt);
        Trace memory mine = lyingReceipt ? c.truth : _trace(vm.parseJsonBytesArray(_json(), _key(_liar(), ".states")));
        uint32 n = _steps(c.receipt);
        Tally memory t;
        Moves memory m;
        bytes memory ret;
        (m.challenge, ret) = _tx(t, challenger, address(t3), abi.encodeCall(ReceiptDispute.challenge, (_opening(c, mine))));
        m.claimId = abi.decode(ret, (bytes32));
        (m.defend,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.defend, (m.claimId, _at(c.receipt, 0), _at(c.receipt, n))));
        _rounds(t, m.claimId, mine, c.receipt);
        DisputeBisection.Claim memory f = t3.game().claimOf(m.claimId);
        (m.decide,) = _tx(t, stranger, address(t3.game()), abi.encodeCall(DisputeBisection.decide, (m.claimId, mine.st[f.lo], mine.st[f.hi], c.receipt.st[f.hi])));
        (m.settle,) = _tx(t, stranger, address(t3), abi.encodeCall(ReceiptDispute.settle, (m.claimId)));
        assertEq(hub.requestOf(c.id).tainted, lyingReceipt, "the outcome follows the trace");
        (m.withdraw,) = _tx(t, challenger, address(t3), abi.encodeCall(ReceiptDispute.withdraw, ()));
        if (lyingReceipt) _tx(t, requester, address(t3), abi.encodeCall(ReceiptDispute.withdraw, ()));
        else _tx(t, attester, address(t3), abi.encodeCall(ReceiptDispute.withdraw, ())); // the defender's share
        _log(lyingReceipt, n, t, m);
    }

    function _log(bool lyingReceipt, uint32 n, Tally memory t, Moves memory m) internal pure {
        console2.log(lyingReceipt ? "QVM, lying receipt, honest challenger: steps" : "QVM, honest receipt, lying challenger: steps", uint256(n));
        console2.log("  challenge", m.challenge);
        console2.log("  defend", m.defend);
        console2.log("  rounds", t.rounds);
        console2.log("  decide (three QVM states, one verifyStep each side)", m.decide);
        console2.log("  settle", m.settle);
        console2.log("  withdraw (challenger)", m.withdraw);
        console2.log("  transactions", t.calls);
        console2.log("  gas, all transactions", t.total);
        console2.log("  of which calldata", t.calldata_);
        console2.log("  largest single transaction", t.maxTx);
    }

    function test_bench_qvm_gas() public {
        bytes[] memory st = vm.parseJsonBytesArray(_json(), _key(_run(), ".states"));
        _stepGas(st, 0, "verifyStep, INIT -> first instruction");
        _stepGas(st, 2, "verifyStep, COPY");
        _stepGas(st, 3, "verifyStep, DOT");
        _stepGas(st, 4, "verifyStep, REQUANT");
        _stepGas(st, 1, "verifyStep, HALTED to itself");
        _dispute(true);
        _restakeQvm();
        _dispute(false);
    }

    function _restakeQvm() internal {
        uint256 have = bond.bondOf(attester);
        if (have < STAKE) {
            token.mint(attester, STAKE - have);
            vm.prank(attester);
            bond.deposit(STAKE - have);
        }
    }
}
