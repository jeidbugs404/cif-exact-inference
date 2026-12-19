#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""CIF v15 byte-format reference (stdlib only).

Pure-python keccak256 and secp256k1, an encoder for STATIC ABI words,
a sorted-pair Merkle root/path builder matching contracts/src/Merkle.sol,
the exact digests of contracts/src/CifTypes.sol, and the report framing of
contracts/src/ReportLib.sol (109-byte header; signed digest
keccak256(abi.encodePacked(keccak256(raw), context))).

Everything here is the SIMULATED fixture side of the protocol: no real TEE
or real chain is involved.

Byte conventions (identical to the contracts):
  * every digest is keccak256 of a domain tag plus STATIC 32-byte words
    (for an all-static struct, abi.encode is plain word concatenation);
  * domain tags are keccak256 of the exact literals below
    (CifTypes.sol:10-19; the two cif17 tags are v17's);
  * an inner Merkle node is keccak256 of two 32-byte words in ascending
    order (a 64-byte preimage, which a 160-byte leaf preimage can never be
    misread as; Merkle.sol:4-7). A single odd element is promoted to the
    next level unchanged.
  * a raw report is a 109-byte header (ReportLib.sol:44-55) followed by
    the payload, signed over keccak256(abi.encodePacked(keccak256(raw),
    context)) (ReportLib.sol:77-79); signature v is 0/1 or 27/28
    (SPEC-RULES.md SIG-1).
"""

# ===================================================================== keccak

# Keccak-f[1600] round constants (FIPS 202 Table / the Keccak reference), hard-coded; keccak256 below is checked
# against known answers at import time and, in gen_vectors.py, against `cast keccak` for every digest in vectors.json.
_RC = [
    0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000,
    0x000000000000808B, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
    0x000000000000008A, 0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
    0x000000008000808B, 0x800000000000008B, 0x8000000000008089, 0x8000000000008003,
    0x8000000000008002, 0x8000000000000080, 0x000000000000800A, 0x800000008000000A,
    0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
]
# rotation offset of lane (x, y) -- the standard rho table
_ROT = [
    [0, 36, 3, 41, 18],
    [1, 44, 10, 45, 2],
    [62, 6, 43, 15, 61],
    [28, 55, 25, 21, 56],
    [27, 20, 39, 8, 14],
]
_M64 = (1 << 64) - 1


def _rotl(v: int, n: int) -> int:
    n %= 64
    return ((v << n) | (v >> (64 - n))) & _M64 if n else v


def _keccak_f(a: list) -> None:
    for rc in _RC:
        # theta
        c = [a[x] ^ a[x + 5] ^ a[x + 10] ^ a[x + 15] ^ a[x + 20] for x in range(5)]
        for x in range(5):
            d = c[(x + 4) % 5] ^ _rotl(c[(x + 1) % 5], 1)
            for y in range(5):
                a[x + 5 * y] ^= d
        # rho + pi
        b = [0] * 25
        for x in range(5):
            for y in range(5):
                b[y + 5 * ((2 * x + 3 * y) % 5)] = _rotl(a[x + 5 * y], _ROT[x][y])
        # chi
        for y in range(5):
            row = [b[x + 5 * y] for x in range(5)]
            for x in range(5):
                b[x + 5 * y] = row[x] ^ (~row[(x + 1) % 5] & row[(x + 2) % 5])
        a[:] = b
        a[0] ^= rc


def keccak256(data: bytes) -> bytes:
    rate = 136
    padlen = rate - (len(data) % rate)
    data = data + (b"\x81" if padlen == 1 else b"\x01" + b"\x00" * (padlen - 2) + b"\x80")
    a = [0] * 25
    for i in range(0, len(data), rate):
        block = data[i:i + rate]
        for lane in range(rate // 8):
            a[lane] ^= int.from_bytes(block[8 * lane:8 * lane + 8], "little")
        _keccak_f(a)
    return b"".join(a[l].to_bytes(8, "little") for l in range(4))


def _self_test():
    assert keccak256(b"") == bytes.fromhex(
        "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470")
    assert keccak256(b"abc") == bytes.fromhex(
        "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45")


_self_test()

# ================================================================== secp256k1

P = 2 ** 256 - 2 ** 32 - 977
N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
G = (0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798,
     0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8)


def _pt_add(p1, p2):
    if p1 is None:
        return p2
    if p2 is None:
        return p1
    (x1, y1), (x2, y2) = p1, p2
    if x1 == x2 and (y1 + y2) % P == 0:
        return None
    if x1 == x2 and y1 == y2:
        m = 3 * x1 * x1 * pow(2 * y1, -1, P) % P
    else:
        m = (y2 - y1) * pow(x2 - x1, -1, P) % P
    x3 = (m * m - x1 - x2) % P
    return (x3, (m * (x1 - x3) - y1) % P)


def _pt_mul(pt, k):
    r = None
    while k:
        if k & 1:
            r = _pt_add(r, pt)
        pt = _pt_add(pt, pt)
        k >>= 1
    return r


def secp_pub(d: int):
    return _pt_mul(G, d)


def secp_addr(d: int) -> str:
    x, y = secp_pub(d)
    return "0x" + keccak256(x.to_bytes(32, "big") + y.to_bytes(32, "big"))[12:].hex()

def secp_sign(d: int, digest: bytes) -> tuple:
    """Deterministic nonce (RFC-6979-style keccak counter), low-s, and a
    recovery byte v in {0,1} (the forwarder's form, SPEC-RULES.md SIG-1).
    The nonce is redrawn while R.x >= N so EVM ecrecover needs only the
    x = r branch, exactly as ReportLib.quorum calls it."""
    z = int.from_bytes(digest, "big")
    counter = 0
    while True:
        k = int.from_bytes(keccak256(d.to_bytes(32, "big") + digest
                                      + counter.to_bytes(4, "big")), "big") % (N - 1) + 1
        R = _pt_mul(G, k)
        r = R[0] % N
        if R[0] >= N or r == 0:
            counter += 1
            continue
        s = pow(k, -1, N) * (z + d * r) % N
        if s == 0:
            counter += 1
            continue
        v = R[1] & 1
        if s > N // 2:          # low-s normalisation flips the parity bit
            s = N - s
            v ^= 1
        return (r, s, v)


def secp_sig65(r: int, s: int, v: int) -> str:
    return "0x" + r.to_bytes(32, "big").hex() + s.to_bytes(32, "big").hex() + format(v, "02x")


def ecrecover(digest: bytes, r: int, s: int, v: int) -> "str | None":
    """EVM-exact recovery: v 0/1 is normalised to 27/28 (ReportLib.sol:93-95),
    x = r, y chosen by the parity v - 27, Q = r^-1 (sR - zG)."""
    if v < 27:
        v += 27
    if v != 27 and v != 28:
        return None
    z = int.from_bytes(digest, "big")
    rec = v - 27
    x = r  # v is 27 or 28 only: the parity of y; the precompile never uses the x = r + N branch
    if x >= P or r == 0:
        return None
    y2 = (x * x * x + 7) % P
    y = pow(y2, (P + 1) // 4, P)
    if (y * y) % P != y2:
        return None
    if (y & 1) != rec:
        y = P - y
    R = (x, y)
    Gz = _pt_mul(G, z)
    t = _pt_add(_pt_mul(R, s), (Gz[0], P - Gz[1])) if Gz is not None else _pt_mul(R, s)
    if t is None:
        return None
    Q = _pt_mul(t, pow(r, -1, N))
    if Q is None:
        return None
    return "0x" + keccak256(Q[0].to_bytes(32, "big") + Q[1].to_bytes(32, "big"))[12:].hex()

# ======================================================== static ABI words

def enc_word(value: int, size: int) -> bytes:
    """A uintN as one 32-byte ABI word (left-padded big-endian)."""
    if not 0 <= value < 1 << (8 * size):
        raise ValueError(f"value does not fit in uint{8 * size}")
    b = value.to_bytes(size, "big")
    return b.rjust(32, b"\x00")


def enc_bytes32(b: bytes) -> bytes:
    assert len(b) == 32, len(b)
    return b


def enc_address(addr: str) -> bytes:
    raw = bytes.fromhex(addr[2:] if addr.startswith("0x") else addr)
    assert len(raw) == 20
    return raw.rjust(32, b"\x00")


def enc_string_data(s: str) -> bytes:
    """The dynamic part of an ABI string: length word + data padded to a word."""
    raw = s.encode()
    pad = (-len(raw)) % 32
    return enc_word(len(raw), 32) + raw + b"\x00" * pad


# =========================================================== CifTypes digests

def tag(name: str) -> bytes:
    """keccak256 of a domain-tag literal (CifTypes.sol:10-19): the ASCII
    bytes of the string as-is, no terminator."""
    return keccak256(name.encode())


D_PUBLISHERS = tag("cif15/publishers")
D_ANCHOR = tag("cif15/anchor-set")
D_RECEIPT = tag("cif15/receipt-v2")
D_REQUEST = tag("cif15/request")
D_OUTPUT = tag("cif15/output")
D_LEAF_MODEL = tag("cif15/leaf/model")
D_LEAF_RUNTIME = tag("cif15/leaf/runtime-class")
D_LEAF_VERIFIER = tag("cif15/leaf/verifier")
D_LEAF_TRACE = tag("cif17/leaf/trace")
D_T3_CLAIM = tag("cif17/t3-claim")

KIND_ANCHOR = 1
KIND_RECEIPT = 2
STATUS_ADMITTED = 1
STATUS_REVOKED = 2
ROLE_APPRAISAL_WORKFLOW = 1
ROLE_ANCHOR_WORKFLOW = 2


def h(s: str) -> bytes:
    """keccak256 of an ASCII literal, as in `keccak256("...")` in Solidity
    (the literal's bytes, no terminator)."""
    return keccak256(s.encode())


def _w32(v: int) -> bytes:
    return enc_word(v, 32)


def publishers_digest(don_id: int, config_version: int, f: int, roster: list) -> bytes:
    """CifTypes.sol:148-155. The roster enters only through
    keccak256(abi.encodePacked(roster)); abi.encodePacked of an address[]
    pads every element to 32 bytes."""
    packed = b"".join(enc_address(a) for a in roster)
    return keccak256(D_PUBLISHERS + enc_word(don_id, 4)
                     + enc_word(config_version, 4) + enc_word(f, 1)
                     + keccak256(packed))


def anchor_digest(body: dict) -> bytes:
    """CifTypes.sol:157-173: keccak256 of the 15 words
    (D_ANCHOR, schema, sequence, supersedes, validFrom, validUntil,
    maxReceiptAge, publishersDigest, runtimeClassesRoot, modelsRoot,
    devicesRoot, verifiersRoot, vendorRootsRoot, policyDigest,
    jsonBodyDigest)."""
    return keccak256(
        D_ANCHOR
        + enc_word(body["schema"], 2)
        + enc_word(body["sequence"], 8)
        + enc_bytes32(bytes.fromhex(body["supersedes"][2:]))
        + enc_word(body["validFrom"], 8)
        + enc_word(body["validUntil"], 8)
        + enc_word(body["maxReceiptAge"], 8)
        + publishers_digest(body["donId"], body["configVersion"], body["f"], body["roster"])
        + enc_bytes32(bytes.fromhex(body["runtimeClassesRoot"][2:]))
        + enc_bytes32(bytes.fromhex(body["modelsRoot"][2:]))
        + enc_bytes32(bytes.fromhex(body["devicesRoot"][2:]))
        + enc_bytes32(bytes.fromhex(body["verifiersRoot"][2:]))
        + enc_bytes32(bytes.fromhex(body["vendorRootsRoot"][2:]))
        + enc_bytes32(bytes.fromhex(body["policyDigest"][2:]))
        + enc_bytes32(bytes.fromhex(body["jsonBodyDigest"][2:]))
    )


def receipt_digest(r: dict) -> bytes:
    """CifTypes.sol:183-185: keccak256(abi.encode(D_RECEIPT, r)); all 20
    Receipt members are static, so the preimage is the tag plus 20 words."""
    return keccak256(D_RECEIPT + encode_receipt_words(r))


def output_commitment(request_id: bytes, output: bytes) -> bytes:
    """CifTypes.sol:179-181."""
    return keccak256(D_OUTPUT + enc_bytes32(request_id) + keccak256(output))


def request_id(chain_id: int, hub: str, requester: str, nonce: int) -> bytes:
    """CifTypes.sol:199-201 (block.chainid is passed in)."""
    return keccak256(D_REQUEST + enc_word(chain_id, 32) + enc_address(hub)
                     + enc_address(requester) + _w32(nonce))


def model_leaf(l: dict) -> bytes:
    """CifTypes.sol:183-185; 160-byte preimage (tag + four words)."""
    return keccak256(D_LEAF_MODEL
                     + enc_bytes32(bytes.fromhex(l["modelRoot"][2:]))
                     + enc_bytes32(bytes.fromhex(l["manifestDigest"][2:]))
                     + enc_word(l["manifestVersion"], 4)
                     + enc_address(l["ownerKey"]))


def runtime_leaf(l: dict) -> bytes:
    """CifTypes.sol:187-189; 160-byte preimage."""
    return keccak256(D_LEAF_RUNTIME
                     + enc_bytes32(bytes.fromhex(l["runtimeClass"][2:]))
                     + enc_bytes32(bytes.fromhex(l["imageSha256"][2:]))
                     + enc_word(l["tee"], 1)
                     + enc_word(l["status"], 1))


def verifier_leaf(l: dict) -> bytes:
    """CifTypes.sol:191-193; 160-byte preimage."""
    return keccak256(D_LEAF_VERIFIER
                     + enc_word(l["role"], 1)
                     + enc_bytes32(bytes.fromhex(l["sha"][2:]))
                     + enc_word(l["validFrom"], 8)
                     + enc_word(l["validUntil"], 8))


def trace_leaf(l: dict) -> bytes:
    """CifTypes.sol:195-197 (v17); 160-byte preimage: the tag, the trace root, steps as a uint32 word, the
    specification id and the hash of the final state."""
    return keccak256(D_LEAF_TRACE
                     + enc_bytes32(bytes.fromhex(l["traceRoot"][2:]))
                     + enc_word(l["steps"], 4)
                     + enc_bytes32(bytes.fromhex(l["specId"][2:]))
                     + enc_bytes32(bytes.fromhex(l["finalStateHash"][2:])))


def t3_claim_id(hub: str, request_id: bytes, root_challenger: bytes) -> bytes:
    """ReceiptDispute.sol `claimIdOf` (v17): keccak256(abi.encode(D_T3_CLAIM, hub, requestId, rootChallenger))."""
    return keccak256(D_T3_CLAIM + enc_address(hub) + enc_bytes32(request_id) + enc_bytes32(root_challenger))


def trace_state_leaf(index: int, state: bytes) -> bytes:
    """DisputeBisection.sol `_leaf` (v16): keccak256(abi.encodePacked(uint32 index, state)), the leaf of state `index`
    in a trace root. Packed: four big-endian bytes of the index, then the state's bytes with no length and no padding."""
    if not 0 <= index < 1 << 32:
        raise ValueError("a state index is a uint32")
    return keccak256(index.to_bytes(4, "big") + state)


def encode_receipt_words(r: dict) -> bytes:
    """The 20 static words of the Receipt struct, CifTypes.sol:123-144, in order."""
    return (enc_word(r["chainId"], 32)
            + enc_address(r["hub"])
            + enc_bytes32(bytes.fromhex(r["requestId"][2:]))
            + enc_word(r["anchorSequence"], 8)
            + enc_bytes32(bytes.fromhex(r["anchorDigest"][2:]))
            + enc_bytes32(bytes.fromhex(r["modelRoot"][2:]))
            + enc_bytes32(bytes.fromhex(r["manifestDigest"][2:]))
            + enc_bytes32(bytes.fromhex(r["runtimeClass"][2:]))
            + enc_word(r["tier"], 1)
            + enc_word(r["k"], 1)
            + enc_word(r["attesterBitmap"], 4)
            + enc_bytes32(bytes.fromhex(r["queryCommitment"][2:]))
            + enc_bytes32(bytes.fromhex(r["recipientsDigest"][2:]))
            + enc_bytes32(bytes.fromhex(r["paramsDigest"][2:]))
            + enc_bytes32(bytes.fromhex(r["outputCommitment"][2:]))
            + enc_word(r["units"], 4)
            + enc_bytes32(bytes.fromhex(r["evidenceRoot"][2:]))
            + enc_bytes32(bytes.fromhex(r["appraisalDigest"][2:]))
            + enc_word(r["executedAt"], 8)
            + enc_bytes32(bytes.fromhex(r["payeesDigest"][2:]) if "payeesDigest" in r else b"\x00" * 32))

# ====================================================== sorted-pair Merkle tree

def _node(a: bytes, b: bytes) -> bytes:
    """Merkle.sol: an inner node is keccak256 of two 32-byte words in ascending
    order (a 64-byte preimage)."""
    return keccak256(a + b if a < b else b + a)


def merkle_table(leaf_hashes: list) -> tuple:
    """(root, {leaf: path}) for the reference tree shape: leaves sorted
    ascending, neighbours paired level by level, an odd last element promoted
    to the next level unchanged. Merkle.sol only verifies a path, so the shape
    is an off-chain convention of whoever publishes the anchor set; this is the
    convention the test vectors pin. An empty table has the zero root and
    proves nothing (Merkle.sol:4-7)."""
    leaves = sorted(leaf_hashes)
    assert len(set(leaves)) == len(leaves), "duplicate leaf"
    if not leaves:
        return b"\x00" * 32, {}
    paths = {x: [] for x in leaves}
    nodes = [(x, [x]) for x in leaves]
    while len(nodes) > 1:
        nxt = []
        for i in range(0, len(nodes), 2):
            if i + 1 < len(nodes):
                (a, under_a), (b, under_b) = nodes[i], nodes[i + 1]
                for x in under_a:
                    paths[x].append(b)
                for x in under_b:
                    paths[x].append(a)
                nxt.append((_node(a, b), under_a + under_b))
            else:
                nxt.append(nodes[i])
        nodes = nxt
    return nodes[0][0], paths


def merkle_verify(path: list, root: bytes, leaf: bytes) -> bool:
    """Merkle.sol:11-19, byte for byte."""
    if root == b"\x00" * 32 or len(path) > 32:
        return False
    h = leaf
    for p in path:
        h = _node(h, p)
    return h == root

# =========================================================== ReportLib framing

METADATA_LENGTH = 109


def report_header(version: int, execution_id: bytes, timestamp: int, don_id: int,
                  config_version: int, workflow_id: bytes, workflow_name: str,
                  workflow_owner: str, report_id: bytes) -> bytes:
    """The 109-byte header, ReportLib.sol:44-55 (SIG-5):
    version(1) executionId(32) timestamp(4) donId(4) configVersion(4)
    workflowId(32) workflowName(10) workflowOwner(20) reportId(2)."""
    name = workflow_name.encode()
    assert len(name) <= 10
    owner = bytes.fromhex(workflow_owner[2:])
    return (version.to_bytes(1, "big")
            + execution_id
            + timestamp.to_bytes(4, "big")
            + don_id.to_bytes(4, "big")
            + config_version.to_bytes(4, "big")
            + workflow_id
            + name.ljust(10, b"\x00")
            + owner
            + report_id)


def report_meta(raw: bytes) -> dict:
    """ReportLib.sol:44-55, parsed."""
    if len(raw) < METADATA_LENGTH:
        raise ValueError(f"report shorter than {METADATA_LENGTH} bytes")
    return {
        "version": raw[0],
        "executionId": "0x" + raw[1:33].hex(),
        "timestamp": int.from_bytes(raw[33:37], "big"),
        "donId": int.from_bytes(raw[37:41], "big"),
        "configVersion": int.from_bytes(raw[41:45], "big"),
        "workflowId": "0x" + raw[45:77].hex(),
        "workflowName": raw[77:87].rstrip(b"\x00").decode(),
        "workflowOwner": "0x" + raw[87:107].hex(),
        "reportId": "0x" + raw[107:109].hex(),
    }


def signed_digest(raw: bytes, context: bytes) -> bytes:
    """ReportLib.sol:77-79: what the oracle nodes sign."""
    return keccak256(keccak256(raw) + context)


def encode_model_leaf_words(l: dict) -> bytes:
    return (enc_bytes32(bytes.fromhex(l["modelRoot"][2:]))
            + enc_bytes32(bytes.fromhex(l["manifestDigest"][2:]))
            + enc_word(l["manifestVersion"], 4)
            + enc_address(l["ownerKey"]))


def encode_runtime_leaf_words(l: dict) -> bytes:
    return (enc_bytes32(bytes.fromhex(l["runtimeClass"][2:]))
            + enc_bytes32(bytes.fromhex(l["imageSha256"][2:]))
            + enc_word(l["tee"], 1)
            + enc_word(l["status"], 1))


def encode_verifier_leaf_words(l: dict) -> bytes:
    return (enc_word(l["role"], 1)
            + enc_bytes32(bytes.fromhex(l["sha"][2:]))
            + enc_word(l["validFrom"], 8)
            + enc_word(l["validUntil"], 8))
