#!/usr/bin/env python3
"""The lead's three-way comparison for the tiny transformer.

Compares, on the 2,000 test inputs:
  A: tiny/model/int-outputs-test.json  (author A's integer oracle, int_ref.py)
  B: tiny/qvm/outputs-test.json        ("logits": author B's compiled program on run_fast;
                                         "oracle": author B's own oracle, spec_oracle.py)
and runs author Q's section 9.1 reader over author B's compiled image of A's model.
With --b PATH, B's outputs are read from PATH instead (for the lead's own run of B's code, lead_run_b.py).

Writes tiny/COMPARE-RESULT.json and prints a summary. Exit status 0 only if all three
agree on every input, no input traps, and Q's reader accepts B's image.
"""
import hashlib
import json
import pathlib
import sys

TINY = pathlib.Path(__file__).resolve().parent
MODEL = TINY / "model"
QVM = TINY / "qvm"


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def argmax(row):
    return max(range(len(row)), key=lambda i: (row[i], -i))


def main(argv):
    b_out = pathlib.Path(argv[argv.index("--b") + 1]).resolve() if "--b" in argv else QVM / "outputs-test.json"
    files = {
        "model-int.json": MODEL / "model-int.json",
        "test-set.json": MODEL / "test-set.json",
        "A int-outputs-test.json": MODEL / "int-outputs-test.json",
        "B outputs-test.json": b_out,
    }
    a = json.loads(files["A int-outputs-test.json"].read_text())["logits"]
    b = json.loads(files["B outputs-test.json"].read_text())
    b_run, b_orc = b["logits"], b["oracle"]
    labels = json.loads(files["test-set.json"].read_text())["labels"]
    n = len(labels)
    assert len(a) == len(b_run) == len(b_orc) == n, (len(a), len(b_run), len(b_orc), n)

    def acc(rows):
        return sum(1 for r, y in zip(rows, labels) if r != "TRAP" and argmax(r) == y)

    pairs = {"A=B.run": (a, b_run), "A=B.oracle": (a, b_orc), "B.run=B.oracle": (b_run, b_orc)}
    agree = {k: sum(1 for x, y in zip(u, v) if x == y) for k, (u, v) in pairs.items()}
    differ = {k: [i for i, (x, y) in enumerate(zip(u, v)) if x != y][:20] for k, (u, v) in pairs.items()}
    traps = {k: sum(1 for r in rows if r == "TRAP") for k, rows in (("A", a), ("B.run", b_run), ("B.oracle", b_orc))}

    sys.path.insert(0, str(QVM))
    sys.path.insert(0, str(TINY / "rangerec"))
    import compile_tiny  # author B
    import check_range_record  # author Q

    model = json.loads(files["model-int.json"].read_text())
    image, _info = compile_tiny.compile_model(model)
    reader = check_range_record.check(image)

    result = {
        "inputs": n,
        "sha256": {k: sha(p) for k, p in files.items()},
        "sha256_code": {
            "tiny/qvm/compile_tiny.py": sha(QVM / "compile_tiny.py"),
            "tiny/rangerec/check_range_record.py": sha(TINY / "rangerec" / "check_range_record.py"),
        },
        "agree": agree,
        "first_differences": differ,
        "traps": traps,
        "accuracy": {"A": acc(a), "B.run": acc(b_run), "B.oracle": acc(b_orc)},
        "image_words": len(image),
        "range_reader_messages": reader,
    }
    result["b_outputs_file"] = str(b_out.relative_to(TINY))
    (TINY / "COMPARE-RESULT.json").write_text(json.dumps(result, indent=1) + "\n")
    print(json.dumps({k: result[k] for k in ("agree", "traps", "accuracy", "image_words")}))
    print("reader:", "ACCEPT" if not reader else reader[:10])
    ok = all(v == n for v in agree.values()) and not any(traps.values()) and not reader
    print("ALL AGREE" if ok else "MISMATCH")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
