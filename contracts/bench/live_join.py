#!/usr/bin/env python3
"""Live-devnet bench for the CIF watcher join, handover and tier-3 liveness.

Starts a throwaway anvil chain, deploys the real contracts with per-contract forge create broadcasts (token, bond,
anchor registry, watcher registry, toy trace spec, hub, ReceiptDispute, wired as test/Base.sol + T3.t.sol wire
them: addSlasher(registry), setReserver(dispute), setDisputes(dispute), addSlasher(hub), freezeSlashers()), joins
8 fresh keys, hands one slot over to a 9th key, and attempts a tier-3 open and a draw. Writes bench/LIVE-JOIN-RECEIPT.json.
The deploy is driven from Python, not a Solidity script, because the script must embed every contract's creation
bytecode inline and ReceiptDispute's (46,757 bytes) and has exceeding the ~24 KiB deployment limit; forge create
broadcasts one transaction per contract instead.
python3 stdlib only; anvil/forge/cast from $HOME/.foundry/bin. Usage: python3 bench/live_join.py
"""
import datetime
import hashlib
import json
import os
import pathlib
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
RPC = "http://127.0.0.1:18545"
PORT = 18545
MNEMONIC = "test test test test test test test test test test test junk"
JOIN_KEYS = list(range(1, 9))  # fresh keys, anvil default mnemonic
HANDOVER_KEY = 9  # the 9th fresh key
DEPOSIT = 1000  # wei of TestToken; WatcherRegistry.minFirstBond() == 1
BIN = str(pathlib.Path.home() / ".foundry" / "bin")
ENV = dict(
    os.environ,
    PATH=BIN + ":" + os.environ.get("PATH", ""),
    FOUNDRY_OUT="out-livejoin",
    FOUNDRY_CACHE_PATH="cache-livejoin",
    NO_COLOR="1",
)
ANSI = re.compile(r"\x1b\[[0-9;]*m")
TUPP = "(bytes32,uint8,uint8,uint8,bytes32,bytes32,bytes32,bytes32,uint32,uint128,uint64,uint64,bool,uint32,address)"


def sh(args, timeout=240, check=True):
    """Run a command in the contracts project; return (stdout, stderr, wall_ms)."""
    t0 = time.monotonic()
    p = subprocess.run(args, cwd=str(ROOT), env=ENV, capture_output=True, text=True, timeout=timeout)
    ms = int(round((time.monotonic() - t0) * 1000))
    out, err = ANSI.sub("", p.stdout), ANSI.sub("", p.stderr)
    if check and p.returncode != 0:
        raise RuntimeError("command failed (%d): %s\n%s\n%s" % (p.returncode, " ".join(args), out, err))
    return out, err, ms


def cast(*args, timeout=60):
    return sh(["cast", *args], timeout=timeout)


def view(to, sig, *args):
    """One eth_call; the last line of cast's output is the value."""
    out = cast("call", to, sig, *[str(a) for a in args], "--rpc-url", RPC)[0]
    return out.strip().splitlines()[-1].strip()


def view_int(to, sig, *args):
    raw = view(to, sig, *args)
    # cast prints uint64 values as e.g. "1796755911 [1.796e9]" or as a hex string; take the first token
    for tok in raw.split():
        if re.fullmatch(r"0[xX]?[0-9a-fA-F]+|[0-9]+", tok):
            try:
                return int(tok, 0)
            except ValueError:
                continue
    raise ValueError("could not parse uint from cast output: %r" % raw)


def send(key, to, sig, args=(), timeout=120):
    """cast send, wall-timed. Never raises on a revert: returns ok/False with the node's error text."""
    cmd = ["cast", "send", to, sig, *[str(a) for a in args], "--rpc-url", RPC, "--private-key", key, "--json"]
    t0 = time.monotonic()
    p = subprocess.run(cmd, cwd=str(ROOT), env=ENV, capture_output=True, text=True, timeout=timeout)
    ms = int(round((time.monotonic() - t0) * 1000))
    out, err = ANSI.sub("", p.stdout).strip(), ANSI.sub("", p.stderr).strip()
    if p.returncode != 0:
        return {"ok": False, "ms": ms, "cmd": " ".join(cmd), "error": err or out}
    j = json.loads(out)
    return {
        "ok": True,
        "ms": ms,
        "cmd": " ".join(cmd),
        "tx": j.get("transactionHash"),
        "gasUsed": int(j["gasUsed"], 0),
        "block": int(j["blockNumber"], 0),
    }


def error_sites():
    """name -> (file:line) for every custom error declared under src/, plus signature -> name."""
    sites, sigs = {}, {}
    pat = re.compile(r"^\s*error\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)\s*;", re.M)
    for f in sorted((ROOT / "src").glob("*.sol")):
        rel = f.relative_to(ROOT).as_posix()
        for i, line in enumerate(f.read_text().splitlines(), 1):
            m = pat.match(line)
            if m:
                sites[m.group(1)] = "%s:%d" % (rel, i)
                types = ",".join(t.strip() for t in m.group(2).split(",") if t.strip())
                sigs["%s(%s)" % (m.group(1), types)] = m.group(1)
    return sites, sigs


ERR_SITES, ERR_SIGS = error_sites()
ERR_SELECTORS = {}


def selector_name(text):
    """If cast printed raw revert data, map its selector to a declared src/ error via keccak."""
    m = re.search(r"0x([0-9a-fA-F]{8})\b", text)
    if not m:
        return None
    if not ERR_SELECTORS:
        for sig, name in ERR_SIGS.items():
            ERR_SELECTORS["0x" + keccak(sig)[2:10].lower()] = name
    return ERR_SELECTORS.get("0x" + m.group(1).lower())


def revert_site(text):
    """Name a revert from the text (decoded name or raw selector) and locate its first declared site in src/."""
    for name in ERR_SITES:
        if re.search(r"\b%s\(" % re.escape(name), text):
            return {"error": name, "revert_site": ERR_SITES[name]}
    name = selector_name(text)
    if name:
        return {"error": name, "revert_site": ERR_SITES.get(name, "?")}
    return {"error": "?", "revert_site": "?"}


def txrow(res, who, what, key_index=None):
    row = {
        "who": who,
        "what": what,
        "ok": res["ok"],
        "ms": res["ms"],
        "cmd": re.sub(r"--private-key 0x[0-9a-fA-F]+", "--private-key <key>", res["cmd"]),
    }
    if key_index is not None:
        row["key_index"] = key_index
    if res["ok"]:
        row.update(gasUsed=res["gasUsed"], block=res["block"], tx=res["tx"])
    else:
        row["error"] = res["error"][:1000]
    return row


def keccak(s):
    return cast("keccak", s)[0].strip()


def main():
    started = time.monotonic()
    tmp = tempfile.mkdtemp(prefix="livejoin-anvil-")
    anvil = None
    chain_id = None
    receipt = {"bench": "live join / handover / tier-3 liveness on a real devnet"}
    try:
        versions = {n: sh([n, "--version"])[0].strip().splitlines()[0] for n in ("forge", "anvil", "cast")}
        keys, addrs = [], []
        for i in range(14):
            k = cast("wallet", "private-key", MNEMONIC, str(i))[0].strip()
            keys.append(k)
            addrs.append(cast("wallet", "address", k)[0].strip())
        roster = [addrs[10 + i] for i in range(4)]  # indices 10..13, as in the original script

        anvil_args = ["anvil", "--port", str(PORT), "--silent", "--chain-id", "31337", "--mnemonic", MNEMONIC,
                      "--gas-limit", "60000000"]
        anvil = subprocess.Popen(anvil_args, cwd=tmp, stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
        deadline = time.time() + 30
        while True:
            try:
                socket.create_connection(("127.0.0.1", PORT), 0.5).close()
                break
            except OSError:
                if anvil.poll() is not None:
                    raise RuntimeError("anvil exited before the port opened")
                if time.time() > deadline:
                    raise RuntimeError("anvil did not open port %d" % PORT)
                time.sleep(0.05)
        chain_id = int(cast("chain-id", "--rpc-url", RPC)[0].strip(), 0)

        zero_addr = cast("address-zero")[0].strip()
        ts = int(json.loads(cast("block", "latest", "--json", "--rpc-url", RPC)[0])["timestamp"], 0)
        # the 9th transaction from this EOA (token 0, bond 1, registry 2, watchers 3, spec 4, addSlasher 5,
        # setReserver 6, hub 7, dispute 8) is the dispute create; its CREATE address is nonce 8
        expected_t3 = cast("compute-address", cast("wallet", "address", keys[0])[0].strip(),
                          "--nonce", "8")[0].strip().rsplit(" ", 1)[1]
        ts_now = ts
        deploy_wall_ms = 0
        deploy_log = []
        txs_deploy = []

        def deploy(spec, args, label, timeout=300):
            cmd = ["forge", "create", spec, "--rpc-url", RPC, "--private-key", keys[0], "--broadcast"]
            if args:
                cmd += ["--constructor-args"] + args
            fout, ferr, fms = sh(cmd, timeout=timeout)
            m = re.search(r"Deployed to:\s*(0x[0-9a-fA-F]{40})", fout)
            if not m:
                raise RuntimeError("deploy %s failed:\n%s\n%s" % (label, fout[-2500:], ferr[-1200:]))
            deploy_log.append("%s -> %s (%.1f ms)" % (label, m.group(1), fms / 1000.0))
            return m.group(1)

        t_deploy = time.monotonic()
        A = {}
        A["ASSET"] = deploy("test/Base.sol:TestToken", None, "asset", timeout=180)
        A["BOND"] = deploy("src/AttesterBond.sol:AttesterBond", [A["ASSET"], "604800", "0"], "bond")
        validFrom = max(ts_now - 86400, 0)
        validUntil = ts_now + 30 * 86400
        roster_str = ",".join(roster)
        roots = {nm: keccak("%s-bench-genesis" % nm) for nm in
                 ("runtime", "models", "devices", "verifiers", "vendor", "policy", "json")}
        genesis = ("(15,1,0x%064x,%d,%d,3600,7,1,1,[%s],%s,%s,%s,%s,%s,%s,%s)"
                   % (0, validFrom, validUntil, roster_str, roots["runtime"], roots["models"],
                      roots["devices"], roots["verifiers"], roots["vendor"], roots["policy"], roots["json"]))
        A["REGISTRY"] = deploy("src/AnchorSetRegistry.sol:AnchorSetRegistry",
                             [genesis, zero_addr, zero_addr, "true", A["BOND"], "5000"], "registry")
        A["WATCHERS"] = deploy("src/WatcherRegistry.sol:WatcherRegistry",
                             [A["ASSET"], "604800", "1", "60"], "watchers")
        A["SPEC"] = deploy("test/ToyTraceSpec.sol:ToyTraceSpec", None, "spec")
        # wire before the hub: the registry is a slasher, the reserver is the dispute contract
        m = send(keys[0], A["BOND"], "addSlasher(address)", (A["REGISTRY"],))
        if not m["ok"]:
            raise RuntimeError("wiring bond.addSlasher(registry): %s" % m.get("error", ""))
        txs_deploy.append(txrow(m, addrs[0], "bond.addSlasher(registry)"))
        m = send(keys[0], A["BOND"], "setReserver(address)", (expected_t3,))
        if not m["ok"]:
            raise RuntimeError("wiring bond.setReserver(dispute): %s" % m.get("error", ""))
        txs_deploy.append(txrow(m, addrs[0], "bond.setReserver(dispute)"))
        A["HUB"] = deploy("src/InferenceHub.sol:InferenceHub",
                         [A["ASSET"], A["REGISTRY"], zero_addr, zero_addr, "true",
                          "0x" + "0" * 36 + "7EA5", "100", A["BOND"], expected_t3, "5000"],
                         "hub")
        run_class = keccak("tdx+h100cc / vllm-0.9 / det-kernels")
        A["DISPUTE"] = deploy("src/ReceiptDispute.sol:ReceiptDispute",
                             [A["HUB"], A["SPEC"], run_class,
                              "(60,30,30,0,0)", "3600", "100", "2000", "5000",
                              "(1000,2000,1,1800)",
                              "(%s,1,60,2,12,120)" % A["WATCHERS"], "0x%064x" % 0],
                             "dispute")
        # wire after the dispute: the registry names the dispute, the hub slashes, the set freezes
        m = send(keys[0], A["WATCHERS"], "setDisputes(address)", (A["DISPUTE"],))
        if not m["ok"]:
            raise RuntimeError("wiring watchers.setDisputes(dispute): %s" % m.get("error", ""))
        txs_deploy.append(txrow(m, addrs[0], "watchers.setDisputes(dispute)"))
        m = send(keys[0], A["BOND"], "addSlasher(address)", (A["HUB"],))
        if not m["ok"]:
            raise RuntimeError("wiring bond.addSlasher(hub): %s" % m.get("error", ""))
        txs_deploy.append(txrow(m, addrs[0], "bond.addSlasher(hub)"))
        m = send(keys[0], A["BOND"], "freezeSlashers()", ())
        if not m["ok"]:
            raise RuntimeError("wiring bond.freezeSlashers: %s" % m.get("error", ""))
        txs_deploy.append(txrow(m, addrs[0], "bond.freezeSlashers"))
        deploy_wall_ms = int(round((time.monotonic() - t_deploy) * 1000))
        if A["DISPUTE"].lower() != expected_t3.lower():
            raise RuntimeError("dispute address %s != expected %s" % (A["DISPUTE"], expected_t3))
        token, watchers, hub = A["ASSET"], A["WATCHERS"], A["HUB"]
        rc = run_class
        deploy_block = int(cast("block-number", "--rpc-url", RPC)[0].strip(), 0)
        txs = txs_deploy[:]
        txs = []
        joins = []
        for idx in JOIN_KEYS:
            a = addrs[idx]
            m = send(keys[0], token, "mint(address,uint256)", (a, DEPOSIT))
            txs.append(txrow(m, addrs[0], "TestToken.mint", idx))
            ap = send(keys[idx], token, "approve(address,uint256)", (watchers, "0x" + "f" * 64))
            txs.append(txrow(ap, a, "TestToken.approve(WatcherRegistry,max)", idx))
            d = send(keys[idx], watchers, "deposit(uint256)", (DEPOSIT,))
            txs.append(txrow(d, a, "WatcherRegistry.deposit", idx))
            if not d["ok"]:
                raise RuntimeError("join %d reverted: %s" % (idx, d["error"]))
            b = d["block"]
            slot = view_int(watchers, "slotAt(address,uint256)(uint32)", a, b)
            joins.append({
                "key_index": idx,
                "address": a,
                "tx": d["tx"],
                "gasUsed": d["gasUsed"],
                "block": b,
                "ms": d["ms"],
                "slot": slot,
                "occupant": view(watchers, "occupantAt(uint256,uint256)(address)", slot, b),
                "freeSlotCount": view_int(watchers, "freeSlotCount()(uint256)"),
            })

        # ---- handover: key 1 unbonds, the chain passes the 7 day delay, it withdraws, a 9th key joins ----
        ZERO = "0x" + "0" * 40
        pre = view_int(watchers, "freeSlotCount()(uint256)")
        rb = send(keys[1], watchers, "requestUnbond(uint256)", (DEPOSIT,))
        txs.append(txrow(rb, addrs[1], "WatcherRegistry.requestUnbond", 1))
        if not rb["ok"]:
            raise RuntimeError("requestUnbond reverted: %s" % rb["error"])
        pending = view_int(watchers, "pendingOf(address)(uint256)", addrs[1])
        ready = view_int(watchers, "readyAt(address)(uint64)", addrs[1])
        now_ts = int(json.loads(cast("block", "latest", "--json", "--rpc-url", RPC)[0])["timestamp"], 0)
        warp = max(ready - now_ts, 0) + 1
        warp_out = cast("rpc", "--rpc-url", RPC, "evm_increaseTime", str(warp))[0].strip()
        mine_out = cast("rpc", "--rpc-url", RPC, "evm_mine")[0].strip()
        wd = send(keys[1], watchers, "withdraw()")
        txs.append(txrow(wd, addrs[1], "WatcherRegistry.withdraw", 1))
        if not wd["ok"]:
            raise RuntimeError("withdraw reverted: %s" % wd["error"])
        slot1 = joins[0]["slot"]
        occ_free = view(watchers, "occupantAt(uint256,uint256)(address)", slot1, wd["block"])
        free_mid = view_int(watchers, "freeSlotCount()(uint256)")
        bond_leaver = view_int(watchers, "bondOf(address)(uint256)", addrs[1])
        if occ_free.lower() != ZERO or bond_leaver != 0:
            raise RuntimeError("withdraw did not free slot %d: occupant=%s bond=%d" % (slot1, occ_free, bond_leaver))

        a9 = addrs[HANDOVER_KEY]
        m9 = send(keys[0], token, "mint(address,uint256)", (a9, DEPOSIT))
        txs.append(txrow(m9, addrs[0], "TestToken.mint", HANDOVER_KEY))
        ap9 = send(keys[HANDOVER_KEY], token, "approve(address,uint256)", (watchers, "0x" + "f" * 64))
        txs.append(txrow(ap9, a9, "TestToken.approve(WatcherRegistry,max)", HANDOVER_KEY))
        d9 = send(keys[HANDOVER_KEY], watchers, "deposit(uint256)", (DEPOSIT,))
        txs.append(txrow(d9, a9, "WatcherRegistry.deposit", HANDOVER_KEY))
        if not d9["ok"]:
            raise RuntimeError("9th join reverted: %s" % d9["error"])
        b9 = d9["block"]
        slot9 = view_int(watchers, "slotAt(address,uint256)(uint32)", a9, b9)
        occ9 = view(watchers, "occupantAt(uint256,uint256)(address)", slot1, b9)
        free_after = view_int(watchers, "freeSlotCount()(uint256)")
        joins.append({
            "key_index": HANDOVER_KEY,
            "address": a9,
            "tx": d9["tx"],
            "gasUsed": d9["gasUsed"],
            "block": b9,
            "ms": d9["ms"],
            "slot": slot9,
            "occupant": view(watchers, "occupantAt(uint256,uint256)(address)", slot9, b9),
            "freeSlotCount": free_after,
        })
        if slot9 != slot1 or occ9.lower() != a9.lower() or free_after != pre:
            raise RuntimeError("slot reuse failed: slot9=%d slot1=%d occ9=%s free=%d pre=%d"
                               % (slot9, slot1, occ9, free_after, pre))

        # ---- tier-3 open with the fixture's _t3Params, and a draw ----
        rc = run_class
        ts = int(json.loads(cast("block", "latest", "--json", "--rpc-url", RPC)[0])["timestamp"], 0)
        params = [keccak("weights: acme-llm-8b-int4"), "3", "1", "0", rc, keccak("query ciphertext"),
                  keccak("recipient enclave keys"), keccak("temperature=0;max_tokens=256"), "1000", "10",
                  str(ts + 86400), "7200", "true", "0", ZERO]
        m0 = send(keys[0], token, "mint(address,uint256)", (addrs[0], 10000))
        txs.append(txrow(m0, addrs[0], "TestToken.mint(requester escrow)"))
        a0 = send(keys[0], token, "approve(address,uint256)", (hub, "0x" + "f" * 64))
        txs.append(txrow(a0, addrs[0], "TestToken.approve(hub,max)"))
        sel = cast("sig", "request(%s)" % TUPP)[0].strip()
        enc = cast("abi-encode", "request(%s)" % TUPP, "(" + ",".join(params) + ")")[0].strip()
        req = send(keys[0], hub, sel + enc[2:])
        txs.append(txrow(req, addrs[0], "InferenceHub.request(tier 3)"))
        blocked, rid = [], "0x" + "0" * 64
        if req["ok"]:
            rcpt = json.loads(cast("receipt", req["tx"], "--json", "--rpc-url", RPC)[0])
            rid = rcpt["logs"][0]["topics"][1]
        else:
            blocked.append(dict({"what": "InferenceHub.request (tier-3 open)", "revert": req["error"][:1000]},
                                **revert_site(req["error"])))
        dr = send(keys[1], watchers, "draw(bytes32,bytes)", (rid, "0x"))
        txs.append(txrow(dr, addrs[1], "WatcherRegistry.draw"))
        if not dr["ok"]:
            blocked.append(dict({"what": "WatcherRegistry.draw", "revert": dr["error"][:1000]},
                                **revert_site(dr["error"])))
        op = send(keys[1], watchers, "open(bytes32,uint64,uint64,uint64,uint64,uint256,uint32,uint8,address)",
                  (rid, b9, b9 + 2, b9 + 3600, b9 + 120, 60, 1, 1, addrs[1]))
        txs.append(txrow(op, addrs[1], "WatcherRegistry.open (from an EOA)"))
        if not op["ok"]:
            blocked.append(dict({"what": "WatcherRegistry.open (onlyDisputes)", "revert": op["error"][:1000]},
                                **revert_site(op["error"])))

        gvals = [j["gasUsed"] for j in joins]
        gmin, gmax = min(gvals), max(gvals)
        gmin_j = min(joins, key=lambda j: j["gasUsed"])
        gmax_j = max(joins, key=lambda j: j["gasUsed"])
        blocks = [j["block"] for j in joins]
        draw_blocked = [b for b in blocked if b["what"] == "WatcherRegistry.draw"]
        open_txt = ("InferenceHub.request(tier 3) succeeded in block %d (requestId %s)" % (req["block"], rid)) \
            if req["ok"] else ("InferenceHub.request(tier 3) reverted: " + req["error"][:300])
        draw_txt = "WatcherRegistry.draw succeeded" if dr["ok"] else (
            "WatcherRegistry.draw reverted %s at %s" % (draw_blocked[0]["error"], draw_blocked[0]["revert_site"]))
        verdict = (
            "PROVED on a live anvil chain (chain id %d, deploy block %d, last block %d): 8 fresh keys joined the real "
            "WatcherRegistry by permissionless deposit (mint+approve+deposit; deposit gas %s min at block %d, %s max "
            "at block %d); a full handover (key1 requestUnbond(%d), readyAt %d, evm_increaseTime +%d s + evm_mine, "
            "withdraw) freed slot %d (occupant %s -> 0x0, bondOf=0, freeSlotCount %d -> %d) and a 9th fresh key's "
            "deposit reused that same slot (slotAt(key9)=%d, occupantAt(%d)=key9, freeSlotCount back to %d); %s; %s. "
            "NOT proved: no receipt was settled (no CRE forwarder/signer quorum), so ReceiptDispute never opened a watch, "
            "no watcher seat was drawn, no tier-3 claim opened or played, no finality, no slashing, and nothing about a "
            "multi-node devnet; wall ms are cast subprocess round trips including process startup, not block times."
            % (chain_id, deploy_block, b9, format(gmin, ","), gmin_j["block"], format(gmax, ","), gmax_j["block"],
               DEPOSIT, ready, warp, slot1, addrs[1], pre, free_mid, slot9, slot1, free_after, open_txt, draw_txt))

        files = {}
        for rel in ("bench/live_join.py", "src/WatcherRegistry.sol",
                    "src/InferenceHub.sol", "src/ReceiptDispute.sol", "src/AttesterBond.sol", "test/Base.sol",
                    "test/T3.t.sol"):
            files[rel] = hashlib.sha256((ROOT / rel).read_bytes()).hexdigest()
        receipt.update({
            "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
            "chain": {"chain_id": chain_id, "rpc": RPC, "anvil": " ".join(anvil_args),
                      "anvil_cwd": "temp dir (anvil 1.5.1 has no --data-dir)"},
            "versions": versions,
            "commands": {
                "anvil": " ".join(anvil_args),
                "deploy": "forge create (7 per-contract broadcasts via bench/live_join.py)",
                "join": "cast send %s 'deposit(uint256)' %d --rpc-url %s --private-key <key i> --json"
                        % (watchers, DEPOSIT, RPC),
                "handover": "cast send %s 'requestUnbond(uint256)' %d; cast rpc evm_increaseTime %d; cast rpc "
                            "evm_mine; cast send %s 'withdraw()'" % (watchers, DEPOSIT, warp, watchers),
                "open": "cast send %s <request(%s) encoded %s> --private-key <key 0>" % (hub, TUPP, params),
                "draw": "cast send %s 'draw(bytes32,bytes)' %s 0x" % (watchers, rid),
            },
            "deploy": {"addresses": A, "runtime_class": rc, "block": deploy_block,
                       "wall_ms": deploy_wall_ms, "log": deploy_log},
            "transactions": txs,
            "joins": joins,
            "free_slot_counts": {"per_join": [j["freeSlotCount"] for j in joins], "pre_handover": pre,
                                 "after_withdraw": free_mid, "after_new_join": free_after},
            "handover": {"key_index": 1, "address": addrs[1], "slot": slot1, "pending": pending, "readyAt": ready,
                         "warp_seconds": warp, "evm_increaseTime": warp_out, "evm_mine": mine_out,
                         "occupant_after_withdraw": occ_free, "bondOf_after_withdraw": bond_leaver,
                         "new_key_index": HANDOVER_KEY, "new_address": a9, "new_slot": slot9,
                         "occupant_after_new_join": occ9, "freeSlotCount_after_new_join": free_after},
            "block_deltas": {"join_blocks": blocks,
                             "consecutive": [blocks[i] - blocks[i - 1] for i in range(1, len(blocks))]},
            "open_draw": {"request_ok": req["ok"], "requestId": rid,
                          "request": {k: req[k] for k in ("tx", "gasUsed", "block", "ms") if k in req},
                          "draw_ok": dr["ok"], "watch_open_ok": op["ok"]},
            "blocked": blocked,
            "files_sha256": files,
            "elapsed_ms": int(round((time.monotonic() - started) * 1000)),
            "VERDICT": verdict,
        })
        out_path = HERE / "LIVE-JOIN-RECEIPT.json"
        out_path.write_text(json.dumps(receipt, indent=2) + "\n")
        print("wrote", out_path)
        print("VERDICT:", verdict)
        print("join gas min/max:", gmin, gmax, "blocks:", blocks)
        print("blocked:", json.dumps(blocked, indent=1))
        return 0
    except Exception as e:
        import traceback
        receipt.update({
            "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
            "partial": True,
            "deploy": {"addresses": A, "log": deploy_log} if 'deploy_log' in locals() else None,
            "error": repr(e),
            "traceback": traceback.format_exc(),
            "VERDICT": "INCOMPLETE on a live anvil chain: the run failed part-way with %s" % (e,),
        })
        out_path = HERE / "LIVE-JOIN-RECEIPT.json"
        out_path.write_text(json.dumps(receipt, indent=2) + "\n")
        print("wrote", out_path)
        print("VERDICT: INCOMPLETE —", e)
        print(traceback.format_exc())
        return 1
    finally:
        if anvil is not None:
            anvil.terminate()
            try:
                anvil.wait(timeout=5)
            except subprocess.TimeoutExpired:
                anvil.kill()
                anvil.wait(timeout=5)
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())


