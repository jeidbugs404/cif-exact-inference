# SPDX-License-Identifier: MIT
"""Non-normative QVM v1 compiler and integer reference for dense MLP layers.

Spec section 9 is not normative; every layout choice made here is stated in
``compile_mlp``'s docstring and in ``generate_layers``'s docstring.

A layer dict is ``{"W": out x in int8 lists, "bias": int32 list, "zx": int,
"zy": int, "M": s32, "sh": int, "relu": bool}``.  ``M`` and ``sh`` are the
caller-supplied TensorFlow Lite quantized multiplier: ``MBQM(acc, M, sh)``
approximates ``acc * M * 2**-sh / 2**31``.
"""

from __future__ import annotations

from qvm import (
    ADDRESS_SPACE,
    OP_COPY,
    OP_DOT,
    OP_HALT,
    OP_REQUANT,
    REQUEST_BASE,
    S32_MAX,
    S32_MIN,
    encode_instruction,
    keccak256,
    mbqm,
    node,
    wrap32,
)


def pack_int8(values, pad: int):
    """Pack signed int8 values into 32-lane words, padding the tail with ``pad``."""
    if not isinstance(values, (list, tuple)):
        raise ValueError("pack_int8: values must be a sequence")
    if not isinstance(pad, int) or isinstance(pad, bool) or not -128 <= pad <= 127:
        raise ValueError("pack_int8: pad must be an int8")
    out = []
    for i in range(0, len(values), 32):
        chunk = list(values[i:i + 32])
        chunk += [pad] * (32 - len(chunk))
        if any(not isinstance(v, int) or isinstance(v, bool) or not -128 <= v <= 127
               for v in chunk):
            raise ValueError("pack_int8: values must be int8")
        out.append(bytes(v & 0xff for v in chunk))
    return out


def _check_layer(layer, expected_in):
    if not isinstance(layer, dict):
        raise ValueError("layer must be a dict")
    W = layer.get("W")
    bias = layer.get("bias")
    if not isinstance(W, list) or not W:
        raise ValueError("layer.W must be a non-empty list of rows")
    out = len(W)
    for row in W:
        if not isinstance(row, list) or len(row) != expected_in:
            raise ValueError("layer.W rows must have %d columns" % expected_in)
        if any(not isinstance(v, int) or isinstance(v, bool) or not -128 <= v <= 127
               for v in row):
            raise ValueError("layer.W entries must be int8")
    if not isinstance(bias, list) or len(bias) != out:
        raise ValueError("layer.bias must have %d entries" % out)
    if any(not isinstance(v, int) or isinstance(v, bool) or not S32_MIN <= v <= S32_MAX
           for v in bias):
        raise ValueError("layer.bias entries must be s32")
    for name in ("zx", "zy"):
        v = layer.get(name)
        if not isinstance(v, int) or isinstance(v, bool) or not -128 <= v <= 127:
            raise ValueError("layer.%s must be an int8" % name)
    M = layer.get("M")
    if not isinstance(M, int) or isinstance(M, bool) or not S32_MIN <= M <= S32_MAX:
        raise ValueError("layer.M must be an s32")
    sh = layer.get("sh")
    if not isinstance(sh, int) or isinstance(sh, bool) or not -31 <= sh <= 30:
        raise ValueError("layer.sh must be in [-31, 30]")
    if not isinstance(layer.get("relu"), bool):
        raise ValueError("layer.relu must be a bool")
    return out


def _check_chain(layers, input_len, who):
    """Every check on a layer list, shared by ``compile_mlp`` and ``forward_int8`` so that they refuse the same lists.

    Returns each layer's output count. ``input_len`` is the first layer's input length.
    """
    if not isinstance(layers, (list, tuple)) or not layers:
        raise ValueError("%s: layers must be a non-empty sequence" % who)
    if not isinstance(input_len, int) or isinstance(input_len, bool) or input_len <= 0:
        raise ValueError("%s: input_len must be positive" % who)
    out_sizes = []
    expected_in = input_len
    for layer in layers:
        out = _check_layer(layer, expected_in)
        out_sizes.append(out)
        expected_in = out
    if out_sizes[-1] > 32:
        raise ValueError("%s: final layer must have at most 32 outputs" % who)
    for l in range(1, len(layers)):
        if layers[l]["zx"] != layers[l - 1]["zy"]:
            raise ValueError("%s: layer zx must equal previous layer zy "
                             "(intermediate output padding is the previous zy)" % who)
    return out_sizes


def compile_mlp(layers, input_len: int):
    """Compile a quantized MLP of one or more dense layers to QVM model words (section 9).

    Returns ``(model_words, layout)``.  ``model_words`` maps absolute word
    addresses to 32-byte words; they are all below 2**23 when the model image
    fits there, and ``qvm.model_root`` refuses any address that is not, so a
    model too large for the region fails when it is rooted.  ``layout`` records
    every address used, so a caller can rebuild the request region.

    Layout choices (section 9 does not fix them):

    * **Program.**  At addresses ``0 .. program_len-1``, in layer order:
      one ``COPY`` per group of 8 output rows (bias word -> accumulator), one
      ``COPY`` per output word (an all-``zy`` pad word -> output word, so
      lanes outside the REQUANT blocks hold the next layer's zero point), one
      ``DOT`` for every (row, input word), one ``REQUANT`` per 8-row group,
      then a final ``HALT``.  DOT is row-major, input words inner; lane is
      ``row mod 8`` and the accumulator is group ``row // 8``.  REQUANT writes
      block ``group mod 4`` of output word ``group // 4``.
    * **Constants.**  After the program, again in layer order, each layer gets
      its bias words first (one per 8-row group), then one all-``zy`` pad
      word, then its weight words (one word per (row, input word)).
    * **Model image.**  Everything above is the model image (left height-23
      subtree, addresses ``0 .. 2**23 - 1``); the root is ``modelRoot``.
    * **Request region.**  Input words start at ``2**23`` and must already be
      padded with the first layer's ``zx`` (``pack_int8`` does this; the
      machine's input words are the caller's responsibility).  After them,
      per layer, come that layer's accumulator words and then its output
      words.  Layer ``l > 0`` reads layer ``l-1``'s output words.  All other
      request words are zero.
    * **Padding.**  Input words are padded with ``zx``; weight words with 0;
      bias words' lanes beyond the layer's row count with 0.  Intermediate
      output words are pre-filled with ``zy`` (which equals the next layer's
      ``zx``) and REQUANT overwrites blocks 0..groups-1; the final output
      word's bytes past ``L`` are cut by HALT.
    * **Limits.**  The final layer must have at most 32 outputs, because HALT
      names one output word and ``1 <= L <= 32``.  Intermediate layers may
      have more than 32 outputs (several output words).
    """
    out_sizes = _check_chain(layers, input_len, "compile_mlp")
    n_layers = len(layers)
    in_sizes = [input_len] + out_sizes[:-1]
    in_words = [(n + 31) // 32 for n in in_sizes]
    out_words = [(n + 31) // 32 for n in out_sizes]
    groups = [(n + 7) // 8 for n in out_sizes]

    program_len = (sum(groups) + sum(out_words)
                   + sum(out * iw for out, iw in zip(out_sizes, in_words))
                   + sum(groups) + 1)

    # Constant addresses, layer by layer: bias words, pad word, weight words.
    const_addr = program_len
    bias_base = []
    pad_addr = []
    weight_base = []
    for l in range(n_layers):
        bias_base.append(const_addr)
        const_addr += groups[l]
        pad_addr.append(const_addr)
        const_addr += 1
        weight_base.append(const_addr)
        const_addr += out_sizes[l] * in_words[l]
    model_end = const_addr

    # Request addresses: input words, then per layer accumulators + outputs.
    acc_base = []
    out_base = []
    cursor = REQUEST_BASE + in_words[0]
    for l in range(n_layers):
        acc_base.append(cursor)
        cursor += groups[l]
        out_base.append(cursor)
        cursor += out_words[l]
    request_end = cursor

    program = []
    for l, layer in enumerate(layers):
        out = out_sizes[l]
        iw = in_words[l]
        g = groups[l]
        zx = layer["zx"]
        zy = layer["zy"]
        M = layer["M"]
        sh = layer["sh"]
        relu = layer["relu"]
        for gi in range(g):
            program.append(encode_instruction(OP_COPY, a=bias_base[l] + gi,
                                              c=acc_base[l] + gi))
        for wi in range(out_words[l]):
            program.append(encode_instruction(OP_COPY, a=pad_addr[l],
                                              c=out_base[l] + wi))
        ibase = REQUEST_BASE if l == 0 else out_base[l - 1]
        for i in range(out):
            for t in range(iw):
                imm = (bytes([i % 8])
                       + (-zx).to_bytes(2, "big", signed=True)
                       + (0).to_bytes(2, "big", signed=True))
                program.append(encode_instruction(
                    OP_DOT, a=ibase + t, b=weight_base[l] + i * iw + t,
                    c=acc_base[l] + i // 8, imm=imm))
        lo = zy if relu else -128
        hi = 127
        for gi in range(g):
            imm = (bytes([gi % 4]) + M.to_bytes(4, "big", signed=True)
                   + bytes([sh & 0xff]) + zy.to_bytes(2, "big", signed=True)
                   + bytes([lo & 0xff, hi & 0xff]))
            program.append(encode_instruction(
                OP_REQUANT, a=acc_base[l] + gi, c=out_base[l] + gi // 4, imm=imm))
    program.append(encode_instruction(
        OP_HALT, a=out_base[-1], imm=bytes([out_sizes[-1]])))
    if len(program) != program_len:
        raise AssertionError("program length mismatch")

    model_words = {}
    for addr, word in enumerate(program):
        model_words[addr] = word

    for l, layer in enumerate(layers):
        out = out_sizes[l]
        iw = in_words[l]
        g = groups[l]
        W = layer["W"]
        bias = layer["bias"]
        zy = layer["zy"]
        for gi in range(g):
            lanes = []
            for j in range(8):
                r = 8 * gi + j
                lanes.append(bias[r] if r < out else 0)
            model_words[bias_base[l] + gi] = b"".join(
                v.to_bytes(4, "big", signed=True) for v in lanes)
        model_words[pad_addr[l]] = bytes([zy & 0xff]) * 32
        for i in range(out):
            for t in range(iw):
                lanes = [0] * 32
                for k in range(32):
                    src = 32 * t + k
                    if src < in_sizes[l]:
                        lanes[k] = W[i][src] & 0xff
                model_words[weight_base[l] + i * iw + t] = bytes(lanes)

    layout = {
        "program_len": program_len,
        "halt_pc": program_len - 1,
        "model_end": model_end,
        "input_base": REQUEST_BASE,
        "input_words": in_words[0],
        "request_end": request_end,
        "layers": [],
    }
    for l in range(n_layers):
        layout["layers"].append({
            "in_size": in_sizes[l],
            "out_size": out_sizes[l],
            "in_words": in_words[l],
            "out_words": out_words[l],
            "groups": groups[l],
            "bias_base": bias_base[l],
            "pad_word": pad_addr[l],
            "weight_base": weight_base[l],
            "acc_base": acc_base[l],
            "out_base": out_base[l],
        })
    return model_words, layout


def forward_int8(layers, x):
    """Direct integer forward pass (no QVM machine), using ``mbqm``.

    Each row's accumulator is computed exactly. The machine wraps it modulo
    2^32 (section 4.4), so the two agree only while every row's exact
    accumulator is an s32; beyond that ``mbqm`` raises here (spec section 9).
    It refuses exactly the layer lists that ``compile_mlp`` refuses for an
    input of ``len(x)`` values: both call ``_check_chain`` (layer shapes and
    ranges, at most 32 final outputs, ``zx`` equal to the previous layer's
    ``zy``).  Like ``pack_int8``, it refuses an input that is not a list or
    tuple of int8 values (bytes would otherwise be read as unsigned).
    """
    if not isinstance(x, (list, tuple)) or any(
            not isinstance(v, int) or isinstance(v, bool) or not -128 <= v <= 127 for v in x):
        raise ValueError("forward_int8: x must be a list or tuple of int8 values")
    _check_chain(layers, len(x), "forward_int8")
    cur = list(x)
    expected_in = len(cur)
    for layer in layers:
        if len(cur) != expected_in:
            raise ValueError("forward_int8: activation length mismatch")
        out = _check_layer(layer, len(cur))
        W = layer["W"]
        bias = layer["bias"]
        zx = layer["zx"]
        zy = layer["zy"]
        M = layer["M"]
        sh = layer["sh"]
        relu = layer["relu"]
        lo = zy if relu else -128
        hi = 127
        nxt = []
        for i in range(out):
            acc = bias[i] + sum((cur[k] - zx) * W[i][k] for k in range(len(cur)))
            q = mbqm(acc, M, sh) + zy
            nxt.append(min(max(q, lo), hi))
        cur = nxt
        expected_in = out
    return cur


# ------------------------------------------------------------------ fixture

_GEN_PREFIX = b"cif18/qvm/mlp/gen/v1/"


def _stream(label: bytes, n: int) -> bytes:
    out = bytearray()
    ctr = 0
    while len(out) < n:
        out += keccak256(_GEN_PREFIX + label + b"/" + ctr.to_bytes(4, "big"))
        ctr += 1
    return bytes(out[:n])


def generate_layers(input_len=40, hidden=12, out=3):
    """Deterministic keccak-based fixture for the tiny MLP; never ``random``.

    Byte streams are ``keccak256(b"cif18/qvm/mlp/gen/v1/" || label || "/" ||
    counter_u32_be)`` concatenated and truncated.  Chosen ranges (documented,
    fixed, reproducible):

    * first-layer weights ``(byte % 9) - 4`` in ``[-4, 4]``;
    * second-layer weights ``(byte % 5) - 2`` in ``[-2, 2]``;
    * input activations ``(byte % 32) - 16`` in ``[-16, 15]``;
    * biases ``s16(byte pair) // 16`` in ``[-2048, 2047]``;
    * layer 1: ``zx = 3`` (non-zero, so input padding is exercised),
      ``zy = 0``, ReLU; layer 2: ``zx = 0`` (= layer 1's ``zy``), ``zy = 0``,
      no activation; both ``M = 2**25``, ``sh = 0`` (multiplier ``2**-6``).

    Returns ``(layers, input_values)``.  The ranges are small enough that the
    honest hidden activations stay well below the ReLU clamp and that the
    ``mlp_liar`` fixture's ``2**20`` perturbation changes the output.
    """
    if input_len <= 0 or hidden <= 0 or out <= 0:
        raise ValueError("generate_layers: sizes must be positive")
    w1 = _stream(b"w1", hidden * input_len)
    W1 = [[(w1[i * input_len + k] % 9) - 4 for k in range(input_len)]
          for i in range(hidden)]
    b1b = _stream(b"b1", hidden * 2)
    b1 = [int.from_bytes(b1b[2 * i:2 * i + 2], "big", signed=True) // 16
          for i in range(hidden)]
    xb = _stream(b"input", input_len)
    x = [(xb[k] % 32) - 16 for k in range(input_len)]
    w2 = _stream(b"w2", out * hidden)
    W2 = [[(w2[i * hidden + k] % 5) - 2 for k in range(hidden)]
          for i in range(out)]
    b2b = _stream(b"b2", out * 2)
    b2 = [int.from_bytes(b2b[2 * i:2 * i + 2], "big", signed=True) // 16
          for i in range(out)]
    layers = [
        {"W": W1, "bias": b1, "zx": 3, "zy": 0, "M": 1 << 25, "sh": 0,
         "relu": True},
        {"W": W2, "bias": b2, "zx": 0, "zy": 0, "M": 1 << 25, "sh": 0,
         "relu": False},
    ]
    return layers, x
