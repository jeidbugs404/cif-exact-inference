#!/usr/bin/env python3
"""Record the hub's single-test gas figures into bench/HUB-GAS-REPORT.txt (run from contracts/; offline).

For each test below it runs `forge test --offline --gas-report --match-test <test>` and keeps the suite line and the
InferenceHub table of forge's report: its `Function Name` row and one row per hub function the test called (min, avg,
median, max, calls). These are forge's figures for the call, without the transaction's base cost and calldata: they
are single-test figures on an unforked local node, not mainnet estimates. The header records the forge version, the
time and the sha256 of src/InferenceHub.sol, then (since r18) of every other source and of the fixture and test files,
because the figures move when a contract the hub calls changes (r18: +44 and +88 gas with the hub's bytes unchanged).

usage: python3 bench/record_hub_gas.py
"""
import datetime
import hashlib
import pathlib
import re
import subprocess
import sys

# r68: the tier-2 test too, because a tier-2 request still reads the head record and r68 changed what a request writes
TESTS = ("test_settle_happy_records_result", "test_finality_window_and_finalize", "test_measure_tier2_settle_one_call")
HUB = "src/InferenceHub.sol:InferenceHub Contract"
ROW = re.compile(r"^\|\s*([A-Za-z_]\w*)\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|\s*$")


def cells(line):
    return [c.strip() for c in line.strip().strip("|").split("|")]


def hub_table(out):
    """The InferenceHub table's Function Name row and function rows, normalised to single spaces."""
    lines = out.splitlines()
    starts = [k for k, l in enumerate(lines) if l.startswith("|") and cells(l)[0] == HUB]
    if len(starts) != 1:
        sys.exit(f"expected one {HUB} table, found {len(starts)}")
    keep, names = [], False
    for l in lines[starts[0] + 1:]:
        if not l.startswith("|") or re.fullmatch(r"[|\-+=\s]+", l) or not any(cells(l)):
            continue  # forge's border and separator lines, and its empty spacer row
        first = cells(l)[0]
        if first.endswith(" Contract"):
            break  # the next contract's table
        if first == "Function Name":
            names = True
            keep.append("| Function Name | Min | Avg | Median | Max | # Calls |")
        elif names:
            m = ROW.match(l)
            if not m:
                sys.exit(f"unexpected row in the hub table: {l!r}")
            keep.append("| " + " | ".join(m.groups()) + " |")
    if not names or len(keep) < 2:
        sys.exit("the hub table has no function rows")
    return keep


def main():
    if not pathlib.Path("foundry.toml").is_file():
        sys.exit("run from contracts/")
    version = subprocess.run(["forge", "--version"], capture_output=True, text=True, check=True).stdout.splitlines()[0]
    when = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    sha = hashlib.sha256(pathlib.Path("src/InferenceHub.sol").read_bytes()).hexdigest()
    text = [f"# forge test --offline --gas-report --match-test <test>, recorded {when} ({version})",
            f"# sha256 src/InferenceHub.sol {sha}"]
    pins = sorted(p.as_posix() for p in pathlib.Path("src").rglob("*.sol") if p.as_posix() != "src/InferenceHub.sol")
    pins += ["test/Base.sol", "test/Hub.t.sol"]
    text += [f"# sha256 {p} {hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest()}" for p in pins]
    text += [
        "# kept: the suite line and forge's InferenceHub table (the Function Name row and each function the test called)"]
    for t in TESTS:
        run = subprocess.run(["forge", "test", "--offline", "--gas-report", "--match-test", t],
                             capture_output=True, text=True)
        suite = [l for l in run.stdout.splitlines() if l.startswith("Suite result:")]
        if run.returncode != 0 or len(suite) != 1 or " 1 passed; 0 failed" not in suite[0]:
            sys.exit(f"{t}: rc {run.returncode}, suite lines {suite}\n{run.stdout[-2000:]}\n{run.stderr[-2000:]}")
        text += [f"## {t}", re.sub(r" finished in .*$", "", suite[0]), f"| {HUB} |"] + hub_table(run.stdout)
    pathlib.Path("bench/HUB-GAS-REPORT.txt").write_text("\n".join(text) + "\n")
    print("\n".join(text))


if __name__ == "__main__":
    main()
