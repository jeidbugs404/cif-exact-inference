#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Write ../vectors/vectors.json: every byte format of CIF v15 to v17 that an independent implementation must reproduce.

Deterministic (no clock, no randomness): rerunning prints the same file. The vectors are produced by cif15.py (pure
Python) and consumed by contracts/test/Vectors.t.sol, which recomputes each value with the Solidity libraries and
compares. Fixture side only: no real TEE, DON or chain is involved.
"""
import json
import sys
from pathlib import Path

import cif15 as c

HERE = Path(__file__).resolve().parent
OUT = HERE.parent / "vectors" / "vectors.json"


def hx(b: bytes) -> str:
    return "0x" + b.hex()


def key(i: int) -> int:
    return int.from_bytes(c.keccak256(("cif15 vector key %d" % i).encode()), "big") % (c.N - 1) + 1


def main() -> int:
    out = {"schema": "cif15/vectors-1"}

    # 1. keccak256 over messages that straddle the 136-byte rate boundary
    out["keccak"] = []
    for n in (0, 1, 31, 32, 33, 135, 136, 137, 271, 272, 273, 500):
        m = bytes((i * 7 + n) % 256 for i in range(n))
        out["keccak"].append({"msg": hx(m), "digest": hx(c.keccak256(m))})

    # 2. domain tags
    out["tags"] = {k: hx(v) for k, v in {
        "publishers": c.D_PUBLISHERS, "anchor": c.D_ANCHOR, "receipt": c.D_RECEIPT, "request": c.D_REQUEST,
        "output": c.D_OUTPUT, "leafModel": c.D_LEAF_MODEL, "leafRuntime": c.D_LEAF_RUNTIME,
        "leafVerifier": c.D_LEAF_VERIFIER, "leafTrace": c.D_LEAF_TRACE, "t3Claim": c.D_T3_CLAIM}.items()}

    # 3. keys and addresses
    out["keys"] = [{"priv": hx(key(i).to_bytes(32, "big")), "addr": c.secp_addr(key(i))} for i in range(5)]
    roster = [k["addr"] for k in out["keys"]]

    # 4. typed leaves
    model = {"modelRoot": hx(c.h("weights: acme-llm-8b-int4")), "manifestDigest": hx(c.h("manifest v3")),
             "manifestVersion": 3, "ownerKey": "0x" + "00" * 18 + "0a0e"}
    model2 = {"modelRoot": hx(c.h("weights: other-llm")), "manifestDigest": hx(c.h("manifest B")),
              "manifestVersion": 1, "ownerKey": "0x" + "00" * 18 + "0b0b"}
    runtime = {"runtimeClass": hx(c.h("tdx+h100cc / vllm-0.9 / det-kernels")), "imageSha256": hx(c.h("image")),
               "tee": 3, "status": c.STATUS_ADMITTED}  # tee != status, so a swap of the two is visible
    appr = {"role": c.ROLE_APPRAISAL_WORKFLOW, "sha": hx(c.h("appraisal-workflow-v1")), "validFrom": 0,
            "validUntil": 2 ** 64 - 1}
    anch = {"role": c.ROLE_ANCHOR_WORKFLOW, "sha": hx(c.h("anchor-workflow-v1")), "validFrom": 1800000000,
            "validUntil": 1810000000}
    # steps above 2**31, so a field swap, a narrower width or a packed encoding changes the digest
    trace = {"traceRoot": hx(c.h("trace root")), "steps": 3000000019, "specId": hx(c.h("cif17/spec/toy-vm/v1")),
             "finalStateHash": hx(c.h("final state"))}
    state_leaf = {"index": 3000000019, "state": hx(c.h("a trace state") + bytes(range(1, 9)))}
    out["leaves"] = {
        "model": dict(model, hash=hx(c.model_leaf(model))),
        "model2": dict(model2, hash=hx(c.model_leaf(model2))),
        "runtime": dict(runtime, hash=hx(c.runtime_leaf(runtime))),
        "appraisal": dict(appr, hash=hx(c.verifier_leaf(appr))),
        "anchorWorkflow": dict(anch, hash=hx(c.verifier_leaf(anch))),
        "trace": dict(trace, hash=hx(c.trace_leaf(trace))),
        # index above 2**31 and a 40-byte state, so a wider index, an ABI word or any padding changes the leaf
        "traceState": dict(state_leaf, hash=hx(c.trace_state_leaf(state_leaf["index"], bytes.fromhex(state_leaf["state"][2:])))),
    }

    # 5. Merkle tables: sorted-pair keccak, odd element promoted unchanged
    out["merkle"] = []
    for n in (1, 2, 3, 4, 5, 7):
        leaves = [c.h("leaf %d of %d" % (i, n)) for i in range(n)]
        root, paths = c.merkle_table(leaves)
        out["merkle"].append({
            "leaves": [hx(x) for x in leaves],
            "root": hx(root),
            "paths": [[hx(p) for p in paths[x]] for x in leaves],
        })

    def table(leaf_hashes):
        root, _ = c.merkle_table(leaf_hashes)
        return root

    # 6. anchor sets: a genesis and a rotated successor
    bodyA = {
        "schema": 15, "sequence": 1, "supersedes": hx(b"\x00" * 32),
        "validFrom": 1799913600, "validUntil": 1802592000, "maxReceiptAge": 3600,
        "donId": 7, "configVersion": 1, "f": 1, "roster": roster[:4],
        "runtimeClassesRoot": hx(table([c.runtime_leaf(runtime)])),
        "modelsRoot": hx(table([c.model_leaf(model), c.model_leaf(model2)])),
        "devicesRoot": hx(c.h("devices")),
        "verifiersRoot": hx(table([c.verifier_leaf(appr), c.verifier_leaf(anch)])),
        "vendorRootsRoot": hx(c.h("vendor roots")),
        "policyDigest": hx(c.h("policy")),
        "jsonBodyDigest": hx(c.h("v14 json body")),
    }
    digestA = c.anchor_digest(bodyA)
    bodyB = dict(bodyA, sequence=2, supersedes=hx(digestA), validFrom=1800000000, validUntil=1805000000,
                 maxReceiptAge=7200, donId=9, configVersion=2, f=1,
                 roster=[roster[4], roster[3], roster[2], roster[1], roster[0]],
                 policyDigest=hx(c.h("policy v2")))
    out["anchors"] = [
        {"body": bodyA, "publishersDigest": hx(c.publishers_digest(7, 1, 1, bodyA["roster"])),
         "digest": hx(digestA)},
        {"body": bodyB, "publishersDigest": hx(c.publishers_digest(9, 2, 1, bodyB["roster"])),
         "digest": hx(c.anchor_digest(bodyB))},
    ]

    # 7. request id, output commitment, receipt
    hub = "0x" + "11" * 20
    requester = "0x" + "22" * 20
    rid = c.request_id(31337, hub, requester, 5)
    out["request"] = {"chainId": 31337, "hub": hub, "requester": requester, "nonce": 5, "requestId": hx(rid)}
    output = b"approve"
    oc = c.output_commitment(rid, output)
    out["output"] = {"requestId": hx(rid), "output": hx(output), "commitment": hx(oc),
                     "commitmentOfEmpty": hx(c.output_commitment(rid, b""))}
    receipt = {
        "chainId": 31337, "hub": hub, "requestId": hx(rid), "anchorSequence": 1, "anchorDigest": hx(digestA),
        "modelRoot": model["modelRoot"], "manifestDigest": model["manifestDigest"],
        "runtimeClass": runtime["runtimeClass"], "tier": 2, "k": 3, "attesterBitmap": 0x0B,
        "queryCommitment": hx(c.h("query ciphertext")), "recipientsDigest": hx(c.h("recipient enclave keys")),
        "paramsDigest": hx(c.h("temperature=0;max_tokens=256")), "outputCommitment": hx(oc), "units": 400,
        "evidenceRoot": hx(c.h("evidence")), "appraisalDigest": hx(c.h("appraisal")), "executedAt": 1800000123,
    }
    out["receipt"] = {"fields": receipt, "digest": hx(c.receipt_digest(receipt))}
    root_challenger = c.h("challenger root")
    out["t3Claim"] = {"hub": hub, "requestId": hx(rid), "rootChallenger": hx(root_challenger),
                      "id": hx(c.t3_claim_id(hub, rid, root_challenger))}

    # 8. a signed report: header, payload, context, digest, signatures (v is 0/1, the forwarder's form)
    name = "cifappr"
    header = c.report_header(1, c.h("exec 1"), 1800000000, 7, 1, c.h("appraisal-workflow-v1"), name,
                             "0x" + "00" * 17 + "0a11ce", b"\x00\x00")
    payload = bytes((i * 13 + 5) % 256 for i in range(97))
    raw = header + payload
    ctx = b"ctx-vector-1\x00\x01"
    digest = c.signed_digest(raw, ctx)
    sigs = []
    for i in range(4):
        r, s, v = c.secp_sign(key(i), digest)
        assert c.ecrecover(digest, r, s, v) == out["keys"][i]["addr"], "python ecrecover disagrees with its signer"
        sigs.append({"signer": out["keys"][i]["addr"], "r": hx(r.to_bytes(32, "big")), "s": hx(s.to_bytes(32, "big")),
                     "v": v, "sig65": c.secp_sig65(r, s, v)})
    out["report"] = {
        "header": {"version": 1, "executionId": hx(c.h("exec 1")), "timestamp": 1800000000, "donId": 7,
                   "configVersion": 1, "workflowId": hx(c.h("appraisal-workflow-v1")),
                   "workflowName": hx(name.encode().ljust(10, b"\x00")), "workflowOwner": "0x" + "00" * 17 + "0a11ce",
                   "reportId": "0x0000"},
        "payload": hx(payload), "raw": hx(raw), "context": hx(ctx), "signedDigest": hx(digest), "sigs": sigs,
    }

    text = json.dumps(out, indent=1, sort_keys=True) + "\n"
    if "--check" in sys.argv:
        if OUT.read_text() != text:
            print("vectors.json differs from the generator output", file=sys.stderr)
            return 1
        print("vectors.json matches the generator output")
        return 0
    OUT.write_text(text)
    print("wrote %s (%d bytes)" % (OUT, len(text)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
