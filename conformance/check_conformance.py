#!/usr/bin/env python3
"""Check a candidate QVM v2 implementation's answers against the conformance kit.

The candidate is an implementation of ``../qvm2/QVM-SPEC.md`` that has answered
``kit/questions.json``. It writes one JSON file:

  {"candidate": "<name, free text>", "answers": {"<class>:<index>": {...}, ...}}

with one entry per question id and these fields, per class:

  decode    "valid": bool; when true, "fields": {"op","a","b","c","p","L"} (integers);
            "fields" absent when false
  exec      "trap": bool; when false, "result_word": "0x..." (32 bytes); absent when true
  initial   "state": "0x..." (the INIT state's bytes)
  positive  "accept": true   (verifyStep must accept the pair)
  negative  "accept": false  (verifyStep must refuse the pair)
  output    "commitment": "0x..." (32 bytes)

Usage:
  python3 -B check_conformance.py answers-candidate.json [--kit DIR] [--quiet]
  python3 -B check_conformance.py --skeleton out.json     # every id, empty answers

Exit: 0 all answers match; 1 any mismatch, missing or extra id; 2 kit or usage error.
"""

from __future__ import annotations

import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ORDER = ("decode", "exec", "initial", "positive", "negative", "output")
FIELDS = {
    "decode": {"valid", "fields"},
    "exec": {"trap", "result_word"},
    "initial": {"state"},
    "positive": {"accept"},
    "negative": {"accept"},
    "output": {"commitment"},
}


def load_kit(kit_dir):
    with open(os.path.join(kit_dir, "questions.json")) as f:
        questions = json.load(f)
    with open(os.path.join(kit_dir, "answers.json")) as f:
        answers = json.load(f)
    q = questions["questions"]
    a = answers["answers"]
    if set(q) != set(a):
        raise SystemExit("kit is inconsistent: question and answer id sets differ")
    if questions["counts"] != {c: sum(1 for i in q if i.split(":")[0] == c) for c in ORDER}:
        raise SystemExit("kit is inconsistent: counts do not match the ids")
    for vid, want in a.items():
        cls = vid.split(":")[0]
        if cls not in FIELDS:
            raise SystemExit("kit has an unknown class in id %r" % vid)
        extra = set(want) - FIELDS[cls]
        if extra:
            raise SystemExit("kit answer %s has unexpected field(s) %s" % (vid, sorted(extra)))
    return questions, answers


def norm_hex(v):
    """Return the canonical bytes for a 0x-prefixed even-length hex string, or None."""
    if not isinstance(v, str) or not v.startswith("0x") or len(v) % 2 or len(v) < 2:
        return None
    try:
        return bytes.fromhex(v[2:])
    except ValueError:
        return None


def short(b, limit=12):
    h = b.hex()
    return "0x" + h if len(h) <= 2 * limit else "0x%s..(%d bytes)" % (h[: 2 * limit], len(b))


def compare_one(cls, want, got, why):
    """Return None if the candidate's answer matches, else (field, expected, actual)."""
    if not isinstance(got, dict):
        return ("<answer>", "an object", type(got).__name__)
    extra = set(got) - FIELDS[cls]
    if extra:
        return ("<extra field>", "none", sorted(extra))
    if cls == "decode":
        if not isinstance(got.get("valid"), bool):
            return ("valid", "a boolean", repr(got.get("valid")))
        if got["valid"] != want["valid"]:
            return ("valid", want["valid"], got["valid"])
        if want["valid"]:
            f = got.get("fields")
            if not isinstance(f, dict):
                return ("fields", "an object", type(f).__name__)
            wf = want["fields"]
            if set(f) != set(wf):
                return ("fields", sorted(wf), sorted(f))
            for k in sorted(wf):
                if not isinstance(f[k], int) or isinstance(f[k], bool):
                    return ("fields." + k, "an integer", repr(f[k]))
                if f[k] != wf[k]:
                    return ("fields." + k, wf[k], f[k])
        else:
            if "fields" in got:
                return ("fields", "absent for an invalid word", "present")
        return None
    if cls == "exec":
        if not isinstance(got.get("trap"), bool):
            return ("trap", "a boolean", repr(got.get("trap")))
        if got["trap"] != want["trap"]:
            return ("trap", want["trap"], got["trap"])
        if not want["trap"]:
            b = norm_hex(got.get("result_word"))
            w = bytes.fromhex(want["result_word"][2:])
            if b is None:
                return ("result_word", short(w), repr(got.get("result_word")))
            if b != w:
                return ("result_word", short(w), short(b))
        elif "result_word" in got:
            return ("result_word", "absent when trap is true", "present")
        return None
    if cls == "initial":
        b = norm_hex(got.get("state"))
        w = bytes.fromhex(want["state"][2:])
        if b is None:
            return ("state", "%s (%d bytes)" % (short(w), len(w)), repr(got.get("state")))
        if b != w:
            return ("state", "%s (%d bytes)" % (short(w), len(w)), "%s (%d bytes)" % (short(b), len(b)))
        return None
    if cls == "output":
        b = norm_hex(got.get("commitment"))
        w = bytes.fromhex(want["commitment"][2:])
        if b is None:
            return ("commitment", short(w), repr(got.get("commitment")))
        if b != w:
            return ("commitment", short(w), short(b))
        return None
    # positive / negative: one boolean
    if not isinstance(got.get("accept"), bool):
        return ("accept", "a boolean", repr(got.get("accept")))
    if got["accept"] != want["accept"]:
        return ("accept", want["accept"], got["accept"])
    return None


def main(argv):
    args = argv[1:]
    kit_dir = os.path.join(HERE, "kit")
    quiet = "--quiet" in args
    args = [a for a in args if a != "--quiet"]
    if "--kit" in args:
        i = args.index("--kit")
        try:
            kit_dir = args[i + 1]
        except IndexError:
            print("--kit needs a directory", file=sys.stderr)
            return 2
        args = args[:i] + args[i + 2:]
    questions, answers = load_kit(kit_dir)
    if args[:1] == ["--skeleton"]:
        if len(args) != 2:
            print("usage: check_conformance.py --skeleton out.json", file=sys.stderr)
            return 2
        doc = {"candidate": "<your name>", "answers": {vid: {} for vid in questions["questions"]}}
        with open(args[1], "w") as f:
            f.write(json.dumps(doc, indent=1, sort_keys=True) + "\n")
        print("wrote %s: %d ids, empty answers" % (args[1], len(doc["answers"])))
        return 0
    if len(args) != 1:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        print("usage: check_conformance.py answers-candidate.json [--kit DIR] [--quiet]", file=sys.stderr)
        return 2
    try:
        with open(args[0]) as f:
            cand = json.load(f)
    except (OSError, json.JSONDecodeError) as e:
        print("cannot read candidate answers: %s" % e, file=sys.stderr)
        return 2
    if not isinstance(cand, dict) or not isinstance(cand.get("answers"), dict):
        print('candidate file must be {"candidate": "...", "answers": {...}}', file=sys.stderr)
        return 2
    got_all = cand["answers"]
    want_all = answers["answers"]
    why_all = answers["why"]
    stats = {c: [0, 0] for c in ORDER}
    failures = []
    for vid in sorted(want_all, key=lambda v: (ORDER.index(v.split(":")[0]), int(v.split(":")[1]))):
        cls = vid.split(":")[0]
        stats[cls][1] += 1
        if vid not in got_all:
            failures.append((vid, "<missing>", "an answer", "absent"))
            continue
        diff = compare_one(cls, want_all[vid], got_all[vid], why_all.get(vid, ""))
        if diff is None:
            stats[cls][0] += 1
        else:
            failures.append((vid, diff[0], diff[1], diff[2]))
    extra = sorted(set(got_all) - set(want_all))
    for vid in extra:
        failures.append((vid, "<extra id>", "not in the kit", "present"))
    if not quiet:
        print("candidate: %s" % (cand.get("candidate", "<unnamed>")))
        print("kit: spec %s, vectors %s, %d rows"
              % (answers["spec_sha256"][:16], answers["vectors_sha256"][:16], len(want_all)))
        for cls in ORDER:
            ok, n = stats[cls]
            print("  %-9s %4d/%-4d %s" % (cls, ok, n, "OK" if ok == n else "FAIL"))
    if not failures:
        print("CONFORMANCE: PASS (%d rows)" % len(want_all))
        return 0
    print("CONFORMANCE: FAIL (%d of %d rows differ)" % (len(failures), len(want_all)))
    for vid, field, exp, act in failures[:5]:
        print("  first divergence %s field %s: expected %s, got %s"
              % (vid, field, str(exp)[:120], str(act)[:120]))
        print("    vector: %s" % why_all.get(vid, ""))
    if len(failures) > 5:
        print("  ... %d more" % (len(failures) - 5))
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
