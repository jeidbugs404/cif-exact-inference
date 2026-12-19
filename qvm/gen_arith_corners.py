#!/usr/bin/python3
# SPDX-License-Identifier: MIT
"""Emit the SPEC 4.3 arithmetic corner cases as published-vector rows.

Independence rule: every expected value here is computed by the literal implementation of `qvm/QVM-SPEC.md`
section 4.3 below, written from the specification text. Section, not line numbers: they move between revisions
(L114-119 under 9c1d8ea0, L121-128 under the salt cut). Nothing in this file imports or calls `qvm/qvm.py`; that
module is used only by the separate cross-check, as an audit, never as the source of an expected value.
Regenerating the vector set with the shipped reference would re-pin whatever the reference does and throw the
audit's independence away.

Coverage, stated so nobody reads more into it than is there:

  axes covered
    MBQM:    x  in {-2^31, -2^31+1, -1, 0, 1, 2^31-1}          (both int32 extremes)
             M  in {-2^31, -1, 0, 1, 2^31-1}
             sh in {-31, -30, -1, 0, 1, 29, 30}                 (both encoding bounds)
    RDBPOT:  x  in {-2^31, 2^31-1, -1, 0}
             e  in [0, 32)                                      (every exponent the encoding admits)
  axes NOT covered (and therefore not claimed by this set)
    - no value of x between the listed ones for MBQM/M, and no M in (-2^31, -1) for MBQM;
    - no interaction with REQUANT's block/clamp/zp layer beyond what `arith` already pins;
    - no multi-instruction state, no DOT, no decoder behaviour (those have their own vector groups);
    - sh is exercised only at the seven listed values, not at every value in [-31, 30].
  What this set closes: the composition corners an independent implementation is most likely to get wrong —
  SRDHM's saturating pair reached through MBQM, the negative-product wrap before SRDHM, and both shift bounds.
"""
import json
import sys

S32_MIN = -(1 << 31)
S32_MAX = (1 << 31) - 1


def wrap32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if x >= (1 << 31) else x


def asr(x, e):
    return x >> e  # arithmetic shift for Python ints


def rdbpot(x, e):
    """SPEC 4.3: m = 2^e - 1; r = x mod 2^e; t = floor(m/2) + (1 if x < 0 else 0); asr(x, e) + (r > t)."""
    m = (1 << e) - 1
    r = x % (1 << e)
    t = m // 2 + (1 if x < 0 else 0)
    return asr(x, e) + (1 if r > t else 0)


def srdhm(x, y):
    """SPEC 4.3 / gemmlowp SaturatingRoundingDoublingHighMul, written from the text."""
    if x == S32_MIN and y == S32_MIN:
        return S32_MAX
    p = x * y
    n = (1 << 30) if p >= 0 else 1 - (1 << 30)
    # truncating division toward zero, exactly as the text's "truncated toward zero" note requires
    q = abs(p + n) // (1 << 31)
    return q if (p + n) >= 0 else -q


def mbqm(x, M, sh):
    """SPEC 4.3: RDBPOT(SRDHM(wrap32(x * 2^l), M), r) with l = max(sh, 0), r = max(-sh, 0)."""
    l = max(sh, 0)
    r = max(-sh, 0)
    return rdbpot(srdhm(wrap32(x * (1 << l)), M), r)


def rows():
    out = []
    xs = (S32_MIN, S32_MIN + 1, -1, 0, 1, S32_MAX)
    Ms = (S32_MIN, -1, 0, 1, S32_MAX)
    shs = (-31, -30, -1, 0, 1, 29, 30)
    for x in xs:
        for M in Ms:
            for sh in shs:
                tag = []
                if x == S32_MIN: tag.append("x is int32 min")
                if M == S32_MIN: tag.append("M is int32 min")
                if x == S32_MIN and M == S32_MIN: tag.append("SRDHM's saturating pair inside MBQM")
                if sh == -31: tag.append("sh at its lower bound")
                if sh == 30: tag.append("sh at its upper bound")
                out.append({"fn": "MBQM", "args": [x, M, sh], "result": mbqm(x, M, sh),
                            "note": "; ".join(tag) or "corner grid"})
    for x in (S32_MIN, S32_MAX, -1, 0):
        for e in range(0, 32):
            out.append({"fn": "RDBPOT", "args": [x, e], "result": rdbpot(x, e),
                        "note": "exponent sweep" if e not in (0, 31) else "exponent bound"})
    return out


if __name__ == "__main__":
    r = rows()
    dst = sys.argv[1] if len(sys.argv) > 1 else "-"
    blob = json.dumps({"coverage_note": __doc__.split("Coverage")[1].strip()[:1200],
                       "generator": "gen_arith_corners.py (text-derived, no qvm.py import)",
                       "arith": r}, indent=1)
    if dst == "-":
        sys.stdout.write(blob + "\n")
    else:
        open(dst, "w").write(blob + "\n")
    sys.stderr.write("cases: %d (MBQM %d, RDBPOT %d)\n" % (
        len(r), sum(1 for a in r if a["fn"] == "MBQM"), sum(1 for a in r if a["fn"] == "RDBPOT")))
