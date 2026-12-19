# QVM v2 conformance kit

An implementation of the CIF integer trace machine (`../qvm2/QVM-SPEC.md`) can be checked against
the author's reference here, without our build, our chains or our keys. You answer 716 questions
with your own implementation; a checker compares your answers, bit for bit, with what the reference
did, and names the first divergence.

This is the smallest honest conformance case for the machine a CIF attester runs. It does not test
the contracts, the hub, settlement or disputes; those have their own suites under `../contracts/`.

## What is in the box

| path | what it is |
|---|---|
| `make_kit.py` | derives the questions and answers from `../vectors/qvm2-vectors.json`; `--check` re-derives and compares |
| `kit/questions.json` | 716 inputs, keyed `<class>:<index>` |
| `kit/answers.json` | the reference's expected outputs, the vector's reason string for each row, and the spec and vectors shas |
| `kit/SHA256SUMS` | the three kit files' own shas |
| `check_conformance.py` | compares a candidate's answers; `--skeleton` writes the id set |

Everything is derived from `../vectors/qvm2-vectors.json`
(`ff2befce41afe2ebc82280141372c3250716a781c8f66047db5ab59a74638f90`), which
`../qvm2/gen_qvm2_vectors.py --check` regenerates from the reference; the kit refuses to build if the
spec (`QVM-SPEC.md`, `75db74a4…`) no longer matches the sha the vectors were generated from.

The six classes, from `gen_qvm2_vectors.py`'s own description:

- **decode** (177) — instruction words: is the word valid, and what are its fields (`op`, `a`, `b`, `c`, `p`, `L`)?
- **exec** (397) — one instruction on explicit operand words: the written word `C'`, or a trap.
- **initial** (10) — `initialState` from a request id, query commitment, params digest and model root.
- **positive** (71) — `(x, y)` pairs `verifyStep` must accept: every step of four traces, terminal states included.
- **negative** (56) — pairs it must refuse, each wrong in one named way.
- **output** (5) — `outputCommitmentOf` on HALTED, TRAP, FAULT, RUNNING and INIT states.

## How to run

1. Read `../qvm2/QVM-SPEC.md` sections 1–8. They are the only normative text; the reference code is
   not needed and reading it is not part of the case.
2. Implement, from the spec alone, `decode`, the instruction semantics (`execute`), `verifyStep`,
   `initialState` and `outputCommitmentOf`.
3. Write `answers.json` in the shape below — `python3 -B check_conformance.py --skeleton answers.json`
   gives you every id with an empty answer.
4. `python3 -B check_conformance.py answers.json`

### The answer file

```json
{"candidate": "<your implementation, free text>",
 "answers": {
   "decode:0":   {"valid": true,  "fields": {"op": 1, "a": 0, "b": 0, "c": 0, "p": 0, "L": 1}},
   "decode:2":   {"valid": true,  "fields": {"op": 2, "a": 0, "b": 0, "c": 0, "p": 0}},
   "decode:34":  {"valid": false},
   "exec:0":     {"trap": false, "result_word": "0x..."},
   "exec:17":    {"trap": true},
   "initial:0":  {"state": "0x..."},
   "positive:0": {"accept": true},
   "negative:0": {"accept": false},
   "output:0":   {"commitment": "0x..."}
 }}
```

`fields` is exactly the object the spec's decode yields for that word — no more keys and no
fewer. The set depends on the word: a v2 opcode carries `op`, `a`, `b`, `c`, `p`, `L` plus its own
immediate fields (`st`, `v`, …), and a v1 word decodes to v1's field set (the first 33 decode rows
are v1 words, kept so the v2 machine's v1 compatibility is checked too).

Hex values are `0x`-prefixed, even-length, case-insensitive. Every id in `kit/questions.json` must
be answered and no others; unknown fields are refused. `positive` rows must be accepted and
`negative` rows refused — that is the whole answer for those classes, since a refusal is not
required to say why.

A pass prints `CONFORMANCE: PASS` and exits 0. A failure names the first five divergences with the
vector's own reason string; exit 1. The checker prints the spec and vectors shas it used, so a log
is attributable to the kit bytes it ran against.

## What a pass proves, and what it does not

It proves your implementation agrees with the reference, byte for byte, on 716 rows that cover every
opcode's edge arithmetic (including the 64-bit overflow and trap boundaries), every step of four
executed traces, the encoding rules for reserved bytes and unused address fields, 56 deliberately
wrong step pairs, and the output commitment on all five terminal and non-terminal states.

It does not prove equivalence on inputs outside those rows, and it says nothing about the Solidity
verifiers, gas, settlement or the protocol. A conformance pass is a precondition for running a CIF
attester's trace engine; it is not a bond, a seat or a licence.

## Honesty note

`kit/answers.json` is published. If you read it before writing your answers, the exercise proves
nothing and you know it; the kit's point is a compatibility check between implementations that were
written independently, and keeping answers secret would make it an exam instead. Our own reference
is checked against the vectors by `gen_qvm2_vectors.py --check`, not by this kit.
