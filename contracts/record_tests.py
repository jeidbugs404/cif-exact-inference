#!/usr/bin/env python3
"""Run the Foundry suite once and record what it reported, so no document or generator has to carry a typed test count.

Writes contracts/TEST-RECEIPT.json: forge version and the sha256 of the forge binary that ran, per-suite pass/fail counts, the total, and the sha256 of every source and
test file the run compiled. Exits non-zero (and writes nothing) if any test failed or the run did not produce JSON.
Run: cd contracts && python3 record_tests.py
"""
import hashlib
import json
import os
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
FORGE = os.environ.get("FORGE", "forge")


def digests(*dirs):
    out = {}
    for d in dirs:
        for p in sorted((HERE / d).rglob("*.sol")):
            out[str(p.relative_to(HERE))] = hashlib.sha256(p.read_bytes()).hexdigest()
    return out


def main():
    before = digests("src", "test")
    run = subprocess.run([FORGE, "test", "--offline", "--json"], cwd=HERE, capture_output=True, text=True)
    try:
        report = json.loads(run.stdout)
    except json.JSONDecodeError:
        sys.exit(f"forge did not print JSON (rc {run.returncode}): {run.stderr[-400:]}")
    if digests("src", "test") != before:
        sys.exit("sources changed during the run; nothing recorded")
    suites = {}
    for key, body in sorted(report.items()):
        results = body.get("test_results", {})
        status = [r.get("status") for r in results.values()]
        suites[key.split(":")[-1]] = {
            "file": key.split(":")[0],
            "tests": len(status),
            "passed": status.count("Success"),
            "failed": len(status) - status.count("Success"),
        }
    total = sum(s["tests"] for s in suites.values())
    passed = sum(s["passed"] for s in suites.values())
    if run.returncode != 0 or passed != total:
        sys.exit(f"suite not green: {passed}/{total} passed, rc {run.returncode}")
    version = subprocess.run([FORGE, "--version"], capture_output=True, text=True).stdout.splitlines()[0]
    forge_bin = Path(FORGE).resolve()
    receipt = {
        "command": "forge test --offline --json",
        "forge": version,
        "forge_binary": str(forge_bin),
        "forge_binary_sha256": hashlib.sha256(forge_bin.read_bytes()).hexdigest(),
        "recorded_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "suites": suites,
        "suite_count": len(suites),
        "tests_total": total,
        "tests_passed": passed,
        "sources_sha256": before,
    }
    (HERE / "TEST-RECEIPT.json").write_text(json.dumps(receipt, indent=2) + "\n")
    print(f"{passed}/{total} passed in {len(suites)} suites -> TEST-RECEIPT.json")


if __name__ == "__main__":
    main()
