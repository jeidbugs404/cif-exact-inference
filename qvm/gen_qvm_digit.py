#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""A QVM v1 run of a real classifier: one handwritten digit through the optdigits MLP (CIF v18).

Reads ``../vectors/optdigits-mlp.json`` (written by ``train_optdigits.py``: a 64-32-10 int8 MLP trained on UCI optical
digits, CC BY 4.0) and compiles it with ``qvm_mlp.compile_mlp``. For each of the file's ten sample digits it checks that
the machine's HALT output equals both ``qvm_mlp.forward_int8`` and the trainer's own int8 logits. It writes
``../vectors/qvm-digit.json`` with the full trace of the first sample, a liar's trace built as in ``gen_qvm_vectors.py``,
and the counts. ``--check`` regenerates and compares bytes instead of writing.

Run: python3 -B gen_qvm_digit.py [--check]
"""
from __future__ import annotations

import hashlib
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import qvm  # noqa: E402
from qvm import Machine, halt_output, model_root, output_commitment_of, query_commitment, verify_step  # noqa: E402
from qvm_mlp import compile_mlp, forward_int8, pack_int8  # noqa: E402
from gen_qvm_vectors import build_liar, hx, run_to_halted_plus  # noqa: E402
from cif15 import keccak256  # noqa: E402

MODEL = os.path.join(HERE, "..", "vectors", "optdigits-mlp.json")
OUT = os.path.join(HERE, "..", "vectors", "qvm-digit.json")


def s8(b: bytes):
    return [v - 256 if v >= 128 else v for v in b]


def build():
    raw = open(MODEL, "rb").read()
    m = json.loads(raw)
    layers = m["layers"]
    model_words, layout = compile_mlp(layers, 64)
    mr = model_root(model_words)
    ops = {}
    for a in range(len(model_words)):
        w = model_words.get(a)
        if w is None:
            break
        d = qvm.decode(w)
        if d is None:
            break
        ops[d["op"]] = ops.get(d["op"], 0) + 1
        if d["op"] == qvm.OP_HALT:
            break
    checked = []
    first = None
    for s in m["samples"]:
        x = s["x_q"]
        words = pack_int8(x, layers[0]["zx"])
        states = run_to_halted_plus(Machine(model_words, words), 0)
        out = s8(halt_output(states[-1]))
        assert out == forward_int8(layers, x), s["index"]
        assert out == s["logits_q"], s["index"]
        argmax = out.index(max(out))
        assert argmax == s["argmax"], s["index"]
        checked.append({"index": s["index"], "label": s["label"], "argmax": argmax, "steps": len(states) - 1})
        if first is None:
            first = (s, words, states)
    s, words, states = first
    steps = len(states) - 1
    request_id = keccak256(b"cif18/qvm/vectors/optdigits/request/1")
    for i in range(steps):
        assert verify_step(i, states[i], states[i + 1]), i
    out = halt_output(states[-1])
    commit = output_commitment_of(request_id, states[-1])
    liar = build_liar(states, model_words, words, request_id, steps)
    return {
        "model_sha256": hashlib.sha256(raw).hexdigest(),
        "spec_sha256": hashlib.sha256(open(os.path.join(HERE, "QVM-SPEC.md"), "rb").read()).hexdigest(),
        "program": {"instructions": sum(ops.values()), "by_opcode": {str(k): v for k, v in sorted(ops.items())}},
        "samples_checked": checked,
        "digit": {
            "index": s["index"],
            "label": s["label"],
            "x_q": s["x_q"],
            "logits_q": s8(out),
            "argmax": s8(out).index(max(s8(out))),
            "model_root": hx(mr),
            "query_commitment": hx(query_commitment(words)),
            "request_id": hx(request_id),
            "steps": steps,
            "states": [hx(x) for x in states],
            "output": hx(out),
            "output_commitment": hx(commit),
        },
        "digit_liar": liar,
    }


def main(argv):
    text = json.dumps(build(), indent=1, sort_keys=True) + "\n"
    if "--check" in argv:
        ok = open(OUT).read() == text
        print("qvm-digit.json:", "OK" if ok else "DIFFERS")
        return 0 if ok else 1
    open(OUT, "w").write(text)
    print("wrote", OUT, len(text))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
