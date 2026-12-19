#!/usr/bin/python3 -IB
"""Mutants of the two modules, each run through sandbox-tlc.sh (the standard
bwrap+seccomp sandbox inside a capped scope). A mutant is killed when TLC exits
12 with the named invariant violated. The modules are never mutated in place:
each run gets its own temp copy."""
import os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))

# (module, baseline config, [(name, old, new, invariant, config-or-None)])
FINALITY_MUTANTS = [
    ("m1-no-window",
     "/\\ now >= settledAt + W\n            /\\ (Tier = \"T1\"",
     "/\\ (Tier = \"T1\"", "NoEarlyFinality", None),
    ("m2-no-canfinalize",
     "/\\ (Tier = \"T1\" \\/ CanFinalize)\n",
     "/\\ TRUE\n", "NoEarlyFinality", None),
    ("m3-taint-keeps-final",
     "/\\ tainted' = TRUE /\\ finalized' = FALSE",
     "/\\ tainted' = TRUE /\\ finalized' = finalized", "NoEarlyFinality", None),
    ("m4-canfinalize-no-livech",
     "CanFinalize == book = \"valid\" \\/ (book = \"live\" /\\ liveCh = 0 /\\ watched)",
     "CanFinalize == book = \"valid\" \\/ (book = \"live\" /\\ watched)", "NoEarlyFinality", None),
]

DISPUTE_MUTANTS = [
    # maxDuration loses half the turn windows
    ("d1-half-rounds",
     "MaxDuration == A + 2 * Rounds * T + DC + RC + RR",
     "MaxDuration == A + Rounds * T + DC + RC + RR", "DeadlinesBounded",
     "DisputeBisection-Steps8.cfg"),
    # maxDuration forgets the decision window (Tight has DC > T + min(reserve))
    ("d2-no-decision-window",
     "MaxDuration == A + 2 * Rounds * T + DC + RC + RR",
     "MaxDuration == A + 2 * Rounds * T + RC + RR", "DeadlinesBounded",
     "DisputeBisection-Tight.cfg"),
    # maxDuration forgets both overtime reserves
    ("d3-no-reserves",
     "MaxDuration == A + 2 * Rounds * T + DC + RC + RR",
     "MaxDuration == A + 2 * Rounds * T + DC", "DeadlinesBounded",
     "DisputeBisection-Steps1.cfg"),
    # a late move leaves the reserve whole
    ("d4-spend-nothing",
     "remaining(reserve) == IF now > deadline THEN reserve - (now - deadline) ELSE reserve",
     "remaining(reserve) == reserve", "DeadlinesBounded", None),
    # decide ignores the converged hard deadline
    ("d5-decide-any-time",
     "/\\ now <= hard\n  /\\ stage' = \"settled\"",
     "/\\ stage' = \"settled\"", "NoLateDecision", None),
    # forfeit fires at the last accepted second instead of the next one
    ("d6-forfeit-at-deadline",
     "/\\ Live\n  /\\ now > hard",
     "/\\ Live\n  /\\ now >= hard", "ForfeitAfterDeadline", None),
    # the converged refund pays one bond instead of two
    ("d7-refund-pays-one",
     "/\\ paidC' = 1 /\\ paidR' = 1",
     "/\\ paidC' = 1 /\\ paidR' = 0", "PotConserved", None),
]

BOND_MUTANTS = [
    # r45's defect restored: the floor applies only while a reservation is live, not under a lock
    ("b1-no-lock-floor",
     "requiredFloor == IF governed THEN FLOOR ELSE 0",
     "requiredFloor == IF reserved > 0 THEN FLOOR ELSE 0", "GovernedKeepsFloor", None),
    # reserve ignores the floor it must leave free
    ("b2-reserve-no-floor",
     "/\\ (bond - pending - reserved) - a >= FLOOR",
     "/\\ TRUE", "GovernedKeepsFloor", None),
    # a generic slash takes the whole bond instead of the slashable part
    ("b3-slash-uncapped",
     "LET taken == IF k < slashable THEN k ELSE slashable",
     "LET taken == IF k < bond THEN k ELSE bond", "BondCoversPending", None),
    # the registry places a lock further out than MAX_SET_WINDOW
    ("b4-lock-unbounded",
     "\\E u \\in (now + 1)..(now + W):",
     "\\E u \\in (now + 1)..(now + W + 2):", "WindowBounded", None),
]

HUB_MUTANTS = [
    # the pre-r51 routing restored: a voided request pays its already-refunded requester again
    ("h1-voided-pays-requester",
     'ELSE IF s = "voided" THEN (IF FINDER_ON_VOIDED THEN "finder" ELSE "requester")',
     'ELSE IF s = "voided" THEN "requester"', "VoidedDecisivePaysFinder", "HubEquivocation-VoidedFinder.cfg"),
    # a settled request pays the finder instead of the requester that paid for the answer
    ("h2-settled-pays-finder",
     'IF s = "settled" THEN "requester"',
     'IF s = "settled" THEN "finder"', "SettledDecisivePaysRequester", None),
    # a decisive report voids an open request without refunding it
    ("h3-no-refund-on-decisive-void",
     "        /\\ refunded' = IF opens THEN refunded + E ELSE refunded",
     "        /\\ refunded' = refunded", "VoidedRefundedOnce", "HubEquivocation-Refunded.cfg"),
    # the offence is not claimed once: a re-deposited stake is taken again for the same fault
    ("h4-offence-paid-twice",
     "  /\\ ~offencePaid\n",
     "\n", "OffencePaidOnce", "HubEquivocation-OffenceOnce.cfg"),
    # taint leaves the finalized flag standing
    ("h5-taint-keeps-final",
     '        /\\ finalized\' = IF status = "settled" THEN FALSE ELSE finalized',
     "        /\\ finalized' = finalized", "TaintedNotFinal", None),
]

RUNS = [
    ("ReceiptFinality", "ReceiptFinality.cfg", FINALITY_MUTANTS),
    ("DisputeBisection", "DisputeBisection-Safety.cfg", DISPUTE_MUTANTS),
    ("AttesterBond", "AttesterBond-Safety.cfg", BOND_MUTANTS),
    ("HubEquivocation", "HubEquivocation-Safety.cfg", HUB_MUTANTS),
]


def run_one(module, module_text, cfg):
    d = tempfile.mkdtemp(prefix="tla-mutant-")
    try:
        open(os.path.join(d, module + ".tla"), "w").write(module_text)
        shutil.copyfile(os.path.join(HERE, cfg), os.path.join(d, cfg))
        p = subprocess.run(["/bin/bash", os.path.join(HERE, "sandbox-tlc.sh"), d, cfg],
                           capture_output=True, text=True, timeout=900)
        return p.returncode, p.stdout + p.stderr
    finally:
        shutil.rmtree(d, ignore_errors=True)


def green(out, cfg):
    return (cfg[:-4] + " rc=0") in out and \
        "Model checking completed. No error has been found." in out


def main():
    bad = 0
    for module, base_cfg, mutants in RUNS:
        base = open(os.path.join(HERE, module + ".tla")).read()
        rc0, out0 = run_one(module, base, base_cfg)
        if rc0 != 0 or not green(out0, base_cfg):
            print("BASELINE-FAIL %s (unmutated module did not pass)" % module)
            print(out0[-800:])
            return 1
        print("baseline-green  %s %s rc=0" % (module, base_cfg[:-4]))
        rows = []
        for name, old, new, inv, cfg in mutants:
            cfg = cfg or base_cfg
            if base.count(old) != 1:
                rows.append((name, "NO-MATCH(%d)" % base.count(old)))
                bad += 1
                continue
            prc, out = run_one(module, base.replace(old, new), cfg)
            killed = (cfg[:-4] + " rc=12") in out and ("Invariant %s is violated" % inv) in out
            rows.append((name, "KILLED" if killed else "SURVIVED(outer rc=%d)" % prc))
            if not killed:
                bad += 1
        for name, verdict in rows:
            print("%-26s %s" % (name, verdict))
    print("SUMMARY", "all killed" if bad == 0 else "%d problem(s)" % bad)
    return 1 if bad else 0


sys.exit(main())
