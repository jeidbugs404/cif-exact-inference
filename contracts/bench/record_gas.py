#!/usr/bin/env python3
"""Run the gas benches and write their receipts (bench/GAS-RECEIPT*.txt).

Every call in a bench is its own transaction (`--isolate`), so the numbers include the 21,000 base and calldata. A receipt
records the command, the forge version, the time and the sha256 of every file the numbers depend on, then forge's own
output from the test line on. Usage: python3 bench/record_gas.py [CONTRACT ...]   (from contracts/; default: every bench)
"""
import datetime
import hashlib
import os
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
ENV = dict(os.environ, FOUNDRY_TEST="bench", PATH=f"{pathlib.Path.home() / '.foundry' / 'bin'}:{os.environ['PATH']}")

# contract -> (receipt, title, files whose bytes the numbers depend on)
BENCHES = {
    "DisputeGasBench": (
        "GAS-RECEIPT.txt",
        "Dispute gas by trace length (bench/DisputeGas.t.sol)",
        ["src/DisputeBisection.sol", "src/Merkle.sol", "bench/DisputeGas.t.sol", "test/ToyVM.sol"],
    ),
    "ReceiptDisputeGasBench": (
        "GAS-RECEIPT-T3.txt",
        "Bound tier-3 gas: settlement, then a whole dispute through ReceiptDispute (bench/ReceiptDisputeGas.t.sol)",
        [
            "src/InferenceHub.sol",
            "src/ReceiptDispute.sol",
            "src/DisputeBisection.sol",
            "src/AttesterBond.sol",
            "src/Merkle.sol",
            "src/IReceiptDisputes.sol",
            "src/CifTypes.sol",
            "bench/ReceiptDisputeGas.t.sol",
            "test/T3.t.sol",
            "test/Base.sol",
            "test/ToyTraceSpec.sol",
            "test/ToyVM.sol",
        ],
    ),
    "QvmGasBench": (
        "GAS-RECEIPT-QVM.txt",
        "Tier 3 with QVM v1: verifyStep per instruction kind, then a whole dispute over one real digit (bench/QvmGas.t.sol)",
        [
            "src/QvmTraceSpec.sol",
            "src/InferenceHub.sol",
            "src/ReceiptDispute.sol",
            "src/DisputeBisection.sol",
            "src/AttesterBond.sol",
            "src/Merkle.sol",
            "src/IReceiptDisputes.sol",
            "src/CifTypes.sol",
            "bench/QvmGas.t.sol",
            "test/QvmT3.t.sol",
            "test/T3.t.sol",
            "test/Base.sol",
            "../vectors/qvm-digit.json",
        ],
    ),
    "Qvm2GasBench": (
        "GAS-RECEIPT-QVM2.txt",
        "Tier 3 with QVM v2: verifyStep per state kind, then a whole dispute over a tiny trained transformer (bench/Qvm2Gas.t.sol)",
        [
            "src/Qvm2TraceSpec.sol",
            "src/InferenceHub.sol",
            "src/ReceiptDispute.sol",
            "src/DisputeBisection.sol",
            "src/AttesterBond.sol",
            "src/Merkle.sol",
            "src/IReceiptDisputes.sol",
            "src/CifTypes.sol",
            "bench/Qvm2Gas.t.sol",
            "test/Qvm2T3.t.sol",
            "test/T3.t.sol",
            "test/Base.sol",
            "../vectors/tiny-dispute.json",
            "../vectors/tiny-opsteps.json",
        ],
    ),
    "Qvm2MidGasBench": (
        "GAS-RECEIPT-QVM2-MID.txt",
        "Tier 3 with QVM v2: the same, with the lie at a softmax reciprocal in the middle of the trace (bench/Qvm2Gas.t.sol)",
        [
            "src/Qvm2TraceSpec.sol",
            "src/InferenceHub.sol",
            "src/ReceiptDispute.sol",
            "src/DisputeBisection.sol",
            "src/AttesterBond.sol",
            "src/Merkle.sol",
            "src/IReceiptDisputes.sol",
            "src/CifTypes.sol",
            "bench/Qvm2Gas.t.sol",
            "test/Qvm2T3.t.sol",
            "test/T3.t.sol",
            "test/Base.sol",
            "../vectors/tiny-dispute-mid-RECIP.json",
            "../vectors/tiny-opsteps.json",
        ],
    ),
    "Qvm2LargeGasBench": (
        "GAS-RECEIPT-QVM2-LARGE.txt",
        "Tier 3 with QVM v2: the 2,099,813-step image, a lie at the last write (bench/Qvm2LargeGas.t.sol)",
        [
            "src/Qvm2TraceSpec.sol",
            "src/InferenceHub.sol",
            "src/ReceiptDispute.sol",
            "src/DisputeBisection.sol",
            "src/AttesterBond.sol",
            "src/Merkle.sol",
            "src/IReceiptDisputes.sol",
            "src/CifTypes.sol",
            "bench/Qvm2Gas.t.sol",
            "bench/Qvm2LargeGas.t.sol",
            "test/Qvm2T3.t.sol",
            "test/T3.t.sol",
            "test/Base.sol",
            "../vectors/large-dispute.json",
            "../vectors/large-opsteps.json",
        ],
    ),
    "Qvm2SmallGasBench": (
        "GAS-RECEIPT-QVM2-SMALL.txt",
        "Tier 3 with QVM v2: verifyStep per state kind, then a whole dispute over the small trained transformer (bench/Qvm2SmallGas.t.sol)",
        [
            "src/Qvm2TraceSpec.sol",
            "src/InferenceHub.sol",
            "src/ReceiptDispute.sol",
            "src/DisputeBisection.sol",
            "src/AttesterBond.sol",
            "src/Merkle.sol",
            "src/IReceiptDisputes.sol",
            "src/CifTypes.sol",
            "bench/Qvm2Gas.t.sol",
            "bench/Qvm2SmallGas.t.sol",
            "test/Qvm2T3.t.sol",
            "test/T3.t.sol",
            "test/Base.sol",
            "../vectors/small-dispute.json",
            "../vectors/small-opsteps.json",
        ],
    ),
    "Qvm2SmallMidGasBench": (
        "GAS-RECEIPT-QVM2-SMALL-MID.txt",
        "Tier 3 with QVM v2: the small transformer, with the lie at a softmax reciprocal in the middle of the trace (bench/Qvm2SmallGas.t.sol)",
        [
            "src/Qvm2TraceSpec.sol",
            "src/InferenceHub.sol",
            "src/ReceiptDispute.sol",
            "src/DisputeBisection.sol",
            "src/AttesterBond.sol",
            "src/Merkle.sol",
            "src/IReceiptDisputes.sol",
            "src/CifTypes.sol",
            "bench/Qvm2Gas.t.sol",
            "bench/Qvm2SmallGas.t.sol",
            "test/Qvm2T3.t.sol",
            "test/T3.t.sol",
            "test/Base.sol",
            "../vectors/small-dispute-mid-RECIP.json",
            "../vectors/small-opsteps.json",
        ],
    ),
    "JoinGasBench": (
        "GAS-RECEIPT-JOIN.txt",
        "Watcher money path: join, top-up, the request and the settle that opens the watch, draw, three seat commits, "
        "closeWatch, a full exit and the slot handover (bench/JoinGas.t.sol)",
        [
            "src/WatcherRegistry.sol",
            "src/InferenceHub.sol",
            "src/ReceiptDispute.sol",
            "src/AttesterBond.sol",
            "src/DisputeBisection.sol",
            "src/CifTypes.sol",
            "src/ReportLib.sol",
            "src/Merkle.sol",
            "src/IReceiptDisputes.sol",
            "src/ITraceSpec.sol",
            "bench/JoinGas.t.sol",
            "test/T3.t.sol",
            "test/Base.sol",
            "test/D14.t.sol",
            "test/TraceKit.sol",
            "test/ToyTraceSpec.sol",
        ],
    ),
    "RegistryGasBench": (
        "GAS-RECEIPT-REGISTRY.txt",
        "Anchor registry under a nonzero bond floor (r69): a staked hand-over, a publication by the head's publishers, "
        "and equivocation evidence, timely and after the outgoing roster's window (bench/RegistryGas.t.sol)",
        [
            "src/AnchorSetRegistry.sol",
            "src/AttesterBond.sol",
            "src/IAnchorRegistry.sol",
            "src/CifTypes.sol",
            "src/ReportLib.sol",
            "src/Merkle.sol",
            "bench/RegistryGas.t.sol",
            "test/Registry.t.sol",
            "test/Base.sol",
        ],
    ),
}

# extra forge arguments per bench: the small benches hold two 101,620-state traces in the test contract's memory, past
# forge's default per-test gas limit (a harness limit; each figure is still one --isolate transaction). The registry
# bench extends the registry suite's fixture, so it runs only its own `test_gas_` functions and leaves the fixture's
# tests to the suite.
EXTRA = {
    "Qvm2LargeGasBench": ["--gas-limit", "9223372036854775807", "--memory-limit", "1073741824"],
    "Qvm2SmallGasBench": ["--gas-limit", "9223372036854775807"],
    "Qvm2SmallMidGasBench": ["--gas-limit", "9223372036854775807"],
    "RegistryGasBench": ["--match-test", "^test_gas_"],
}


def main():
    version = subprocess.run(["forge", "--version"], env=ENV, capture_output=True, text=True).stdout.splitlines()[0]
    only = sys.argv[1:]
    unknown = [c for c in only if c not in BENCHES]
    if unknown:
        sys.stderr.write("unknown bench: %s\n" % ", ".join(unknown))
        return 2
    for contract, (name, title, files) in BENCHES.items():
        if only and contract not in only:
            continue
        # `--match-contract` is a regex: anchor it, or "DisputeGasBench" also runs ReceiptDisputeGasBench (r18)
        cmd = ["forge", "test", "--offline", "--isolate", "-vv", *EXTRA.get(contract, []),
               "--match-contract", f"^{contract}$"]
        run = subprocess.run(cmd, cwd=ROOT, env=ENV, capture_output=True, text=True)
        out = run.stdout.splitlines()
        start = next((i for i, l in enumerate(out) if l.startswith("Ran ") and " for " in l), None)
        if run.returncode != 0 or start is None:
            sys.stderr.write(run.stdout[-3000:] + run.stderr[-3000:])
            return 1
        stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        head = [f"# {title}", f"# command: FOUNDRY_TEST=bench {' '.join(cmd)}", f"# forge: {version}", f"# recorded: {stamp}"]
        head += [f"# sha256 {hashlib.sha256((ROOT / f).read_bytes()).hexdigest()}  {f}" for f in files]
        body = [l for l in out[start:] if l.strip() and not l.startswith("Tip:")]
        (HERE / name).write_text("\n".join(head + body) + "\n")
        print(f"{name}: {len(body)} lines")
    return 0


if __name__ == "__main__":
    sys.exit(main())
