#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Train a float64 MLP on UCI optdigits, quantize to int8 (TFLite conventions),
and emit a conformance vector: ../vectors/optdigits-mlp.json

Deterministic: np.random.default_rng(18); two runs produce byte-identical JSON.
Integer forward pass implements spec section 4.3 (SRDHM, RDBPOT, MBQM) with exact
Python ints. numpy is the only external module.
"""

import hashlib
import json
import math
import os

import numpy as np

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TRA = os.path.join(BASE, "data", "optdigits", "optdigits.tra")
TES = os.path.join(BASE, "data", "optdigits", "optdigits.tes")
OUT = os.path.join(BASE, "vectors", "optdigits-mlp.json")

INPUT_DIM = 64
HIDDEN_DIM = 32
NUM_CLASSES = 10
BATCH = 64
LR = 0.05
EPOCHS = 60
SEED = 18


# ---------------------------------------------------------------- training ---

def load(path):
    with open(path, "r", encoding="utf-8") as f:
        rows = [line.strip() for line in f if line.strip()]
    X = np.array([list(map(int, r.split(","))) for r in rows], dtype=np.float64)
    x, y = X[:, :-1], X[:, -1].astype(np.int64)
    return x, y


def softmax(z):
    z = z - z.max(axis=1, keepdims=True)
    e = np.exp(z)
    return e / e.sum(axis=1, keepdims=True)


def train(x_train, y_train, x_test, y_test):
    rng = np.random.default_rng(SEED)
    # He init: std = sqrt(2 / fan_in)
    W1 = rng.normal(0.0, math.sqrt(2.0 / INPUT_DIM), size=(HIDDEN_DIM, INPUT_DIM))
    b1 = np.zeros(HIDDEN_DIM, dtype=np.float64)
    W2 = rng.normal(0.0, math.sqrt(2.0 / HIDDEN_DIM), size=(NUM_CLASSES, HIDDEN_DIM))
    b2 = np.zeros(NUM_CLASSES, dtype=np.float64)

    n = x_train.shape[0]
    onehot = np.zeros((n, NUM_CLASSES), dtype=np.float64)
    onehot[np.arange(n), y_train] = 1.0
    for _ in range(EPOCHS):
        for start in range(0, n, BATCH):
            idx = rng.permutation(n)[start:start + BATCH]
            xb = x_train[idx]
            B = idx.size
            z1 = W1 @ xb.T + b1[:, None]          # (H, B)
            a1 = np.maximum(z1, 0.0)
            z2 = W2 @ a1 + b2[:, None]            # (C, B)
            p = softmax(z2.T)
            dz2 = (p - onehot[idx]) / B           # (B, C)
            dW2 = dz2.T @ a1.T
            db2 = dz2.sum(axis=0)
            da1 = W2.T @ dz2.T
            dz1 = da1 * (z1 > 0.0)
            dW1 = dz1 @ xb
            db1 = dz1.sum(axis=1)
            W1 -= LR * dW1
            b1 -= LR * db1
            W2 -= LR * dW2
            b2 -= LR * db2

    # Calibration (hidden max, logit min/max) on the training set.
    z1t = W1 @ x_train.T + b1[:, None]
    a1t = np.maximum(z1t, 0.0)
    z2t = (W2 @ a1t + b2[:, None]).T
    # Float test accuracy.
    z1 = W1 @ x_test.T + b1[:, None]
    a1 = np.maximum(z1, 0.0)
    z2 = (W2 @ a1 + b2[:, None]).T
    float_pred = z2.argmax(axis=1)
    float_acc = float((float_pred == y_test).mean())
    return W1, b1, W2, b2, float_pred, float_acc, z1t, z2t


# ---------------------------------------------------------------- rounding ---

def rnd(v):
    """Round half away from zero: floor(v + 0.5) for v >= 0, -floor(-v + 0.5) otherwise."""
    if v >= 0:
        return int(math.floor(v + 0.5))
    return -int(math.floor(-v + 0.5))


# ------------------------------------------------- spec 4.3 fixed-point ---

def wrap32(x):
    return ((x + (1 << 31)) % (1 << 32)) - (1 << 31)


def tdiv(x, y):
    """Quotient of x / y (y > 0) rounded toward zero."""
    q = abs(x) // y
    return q if x >= 0 else -q


def floordiv(x, y):
    """Quotient of x / y (y > 0) rounded toward -infinity."""
    return -((-x) // y)


def asr(x, e):
    return floordiv(x, 1 << e)


def srdhm(x, y):
    """SaturatingRoundingDoublingHighMul."""
    if x == -(1 << 31) and y == -(1 << 31):
        return (1 << 31) - 1
    p = x * y
    n = (1 << 30) if p >= 0 else 1 - (1 << 30)
    return tdiv(p + n, 1 << 31)


def rdbpot(x, e):
    """RoundingDivideByPOT."""
    m = (1 << e) - 1
    r = x % (1 << e)
    t = floordiv(m, 2) + (1 if x < 0 else 0)
    return asr(x, e) + (1 if r > t else 0)

def floordiv(x, y):
    """Quotient of x / y (y > 0) rounded toward -infinity."""
    return x // y


def mbqm(x, M, sh):
    """MultiplyByQuantizedMultiplier (double-rounding reference)."""
    l = max(sh, 0)
    r = max(-sh, 0)
    return rdbpot(srdhm(wrap32(x * (1 << l)), M), r)

def check_spec_4_3():
    """Assert the section 4.3 primitives against the section 8 conformance vectors."""
    assert srdhm(-(1 << 31), -(1 << 31)) == (1 << 31) - 1
    assert srdhm(1 << 30, 1 << 30) == 1 << 29
    assert srdhm(3, 1 << 30) == 2
    assert srdhm(-3, 1 << 30) == -1
    assert srdhm(5, 1 << 30) == 3
    assert srdhm(-5, 1 << 30) == -2
    assert srdhm(-(1 << 31), (1 << 31) - 1) == -(1 << 31) + 1
    assert srdhm(-1, 1 << 30) == 0
    assert srdhm(1, 1 << 30) == 1
    assert srdhm(0, 12345) == 0
    assert rdbpot(5, 1) == 3
    assert rdbpot(-5, 1) == -3
    assert rdbpot(-3, 1) == -2
    assert rdbpot(-7, 2) == -2
    assert rdbpot(-6, 2) == -2
    assert rdbpot(-5, 2) == -1
    assert rdbpot(6, 2) == 2
    assert rdbpot(-9, 0) == -9
    assert rdbpot((1 << 31) - 1, 31) == 1
    assert rdbpot(-(1 << 31), 31) == -1
    assert mbqm(100, 1 << 30, 0) == 50
    assert mbqm(1000, 1 << 30, -3) == 63
    assert mbqm(-1000, 1 << 30, -3) == -63
    assert mbqm(1 << 30, 1 << 30, 1) == -(1 << 30)


# ---------------------------------------------------------------- quantize ---

def quantize_multiplier(m):
    """TFLite QuantizeMultiplier: (q, e) = frexp(m); M = rnd(q * 2**31)."""
    q, e = math.frexp(m)
    M = rnd(q * 2 ** 31)
    if M == 2 ** 31:
        M //= 2
        e += 1
    sh = e
    assert -31 <= sh <= 30, sh
    assert 2 ** 30 <= M < 2 ** 31, M
    return M, sh


def quantize_dense(W1, b1, W2, b2, z1_train, z2_train):
    # Input: real value = pixel count 0..16
    sx = 16.0 / 255.0
    zx = -128

    # Weights: per tensor, symmetric
    sw1 = float(np.abs(W1).max()) / 127.0
    sw2 = float(np.abs(W2).max()) / 127.0
    assert sw1 > 0.0 and sw2 > 0.0
    W1q = np.clip(np.array([[rnd(v / sw1) for v in row] for row in W1], dtype=np.int64), -127, 127)
    W2q = np.clip(np.array([[rnd(v / sw2) for v in row] for row in W2], dtype=np.int64), -127, 127)

    # Biases: int32, real bias = bq * s_in * sw
    b1q = np.array([rnd(v) for v in (b1 / (sx * sw1))], dtype=np.int64)
    # Hidden output: calibrate on the training set
    sh1 = float(np.maximum(z1_train, 0.0).max()) / 255.0
    assert sh1 > 0.0
    zh = -128
    b2q = np.array([rnd(v) for v in (b2 / (sh1 * sw2))], dtype=np.int64)
    # Logits: min/max over the training set
    lo = float(z2_train.min())
    hi = float(z2_train.max())
    so = (hi - lo) / 255.0
    assert so > 0.0
    zo = max(-128, min(127, rnd(-128 - lo / so)))
    assert all(-(1 << 31) <= v < (1 << 31) for v in b1q) and all(
        -(1 << 31) <= v < (1 << 31) for v in b2q), "bias out of int32 range"

    M1, sh1m = quantize_multiplier(sx * sw1 / sh1)
    M2, sh2m = quantize_multiplier(sh1 * sw2 / so)

    return {
        "sx": sx, "zx": zx, "sw1": sw1, "W1q": W1q, "b1q": b1q,
        "sh1": sh1, "zh": zh, "sw2": sw2, "W2q": W2q, "b2q": b2q,
        "so": so, "zo": zo, "M1": M1, "sh1m": sh1m, "M2": M2, "sh2m": sh2m,
    }


# ------------------------------------------------------------ int8 forward ---

def quantize_input(x, sx, zx):
    return [max(-128, min(127, rnd(v / sx) + zx)) for v in x]


def layer_int(x, z_in, Wq, bq, M, sh, z_out, relu):
    """Integer forward pass of one dense layer, exact Python ints (spec 4.3 / 9)."""
    out = []
    for i in range(len(Wq)):
        acc = bq[i]
        row = Wq[i]
        for k in range(len(x)):
            acc += (x[k] - z_in) * row[k]
        acc = wrap32(acc)
        q = mbqm(acc, M, sh) + z_out
        if relu:
            q = max(z_out, min(q, 127))
        else:
            q = max(-128, min(q, 127))
        out.append(q)
    return out


def int8_forward(x, q):
    h = layer_int(x, q["zx"], q["W1q"], q["b1q"], q["M1"], q["sh1m"], q["zh"], True)
    z = layer_int(h, q["zh"], q["W2q"], q["b2q"], q["M2"], q["sh2m"], q["zo"], False)
    return z


# ---------------------------------------------------------------------- main ---

def main():
    x_train, y_train = load(TRA)
    x_test, y_test = load(TES)
    check_spec_4_3()
    assert x_train.shape == (3823, 64) and x_test.shape == (1797, 64)

    W1, b1, W2, b2, float_pred, float_acc, z1, z2 = train(x_train, y_train, x_test, y_test)
    q = quantize_dense(W1, b1, W2, b2, z1, z2)

    int8_pred = []
    for i in range(x_test.shape[0]):
        xq = quantize_input(x_test[i].tolist(), q["sx"], q["zx"])
        zq = int8_forward(xq, q)
        int8_pred.append(max(range(NUM_CLASSES), key=lambda c: (zq[c], -c)))
    int8_pred = np.array(int8_pred)
    int8_acc = float((int8_pred == y_test).mean())
    agreement = float((float_pred == int8_pred).mean())

    # First test row of each class 0..9.
    samples = []
    seen = set()
    for i in range(x_test.shape[0]):
        c = int(y_test[i])
        if c in seen:
            continue
        seen.add(c)
        xq = quantize_input(x_test[i].tolist(), q["sx"], q["zx"])
        zq = int8_forward(xq, q)
        samples.append({
            "index": i,
            "label": c,
            "x_q": [int(v) for v in xq],
            "logits_q": [int(v) for v in zq],
            "argmax": max(range(NUM_CLASSES), key=lambda cc: (zq[cc], -cc)),
        })
    assert len(samples) == NUM_CLASSES

    def sha256_of(path):
        h = hashlib.sha256()
        with open(path, "rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                h.update(chunk)
        return h.hexdigest()

    doc = {
        "dataset": {
            "url": "https://archive.ics.uci.edu/dataset/80",
            "license": "CC BY 4.0",
            "doi": "10.24432/C50P49",
            "sha256": {
                "optdigits.tra": sha256_of(TRA),
                "optdigits.tes": sha256_of(TES),
            },
        },
        "train": {
            "architecture": [INPUT_DIM, HIDDEN_DIM, NUM_CLASSES],
            "activation": "relu",
            "init": "he",
            "seed": SEED,
            "batch_size": BATCH,
            "learning_rate": LR,
            "epochs": EPOCHS,
            "loss": "softmax cross-entropy",
        },
        "float_test_accuracy": float_acc,
        "int8_test_accuracy": int8_acc,
        "agreement": agreement,
        "layers": [
            {
                "W": q["W1q"].tolist(),
                "bias": [int(v) for v in q["b1q"]],
                "zx": q["zx"],
                "zy": q["zh"],
                "M": q["M1"],
                "sh": q["sh1m"],
                "relu": True,
            },
            {
                "W": q["W2q"].tolist(),
                "bias": [int(v) for v in q["b2q"]],
                "zx": q["zh"],
                "zy": q["zo"],
                "M": q["M2"],
                "sh": q["sh2m"],
                "relu": False,
            },
        ],
        "scales": {
            "sx": q["sx"],
            "sw1": q["sw1"],
            "sh1": q["sh1"],
            "sw2": q["sw2"],
            "so": q["so"],
        },
        "samples": samples,
    }

    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(doc, f, sort_keys=True, indent=1)
        f.write("\n")

    print("float_test_accuracy:", float_acc)
    print("int8_test_accuracy:", int8_acc)
    print("agreement:", agreement)
    for name, layer in zip(("hidden", "logits"), doc["layers"]):
        print(name, "M=%d sh=%d zx=%d zy=%d" % (layer["M"], layer["sh"], layer["zx"], layer["zy"]))


if __name__ == "__main__":
    main()
