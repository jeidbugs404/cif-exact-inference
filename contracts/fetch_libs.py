#!/usr/bin/env python3
"""Fetch the library files the contract tests compile into `lib/`, and check every one against LIB-SHA256SUMS.txt.

Run from `contracts/`:

    python3 fetch_libs.py
    sha256sum -c LIB-SHA256SUMS.txt

The release archives carry no `lib/`: those files are other projects' code under their own licences (MIT; forge-std is
MIT or Apache-2.0). This script takes each one from its upstream at a pinned revision:

* a GitHub repository at a pinned commit, one file at a time from raw.githubusercontent.com;
* an npm package's registry tarball, accepted only if its sha512 equals the pinned integrity value, and then read only
  for the listed regular-file members.

Nothing is written until every listed file has been fetched and equals its LIB-SHA256SUMS.txt row. The script writes
only under `lib/`, refuses a symbolic link or other non-regular file on the way, leaves an existing file alone when it
already matches and refuses when it does not. Standard library only.

`--mirror DIR` reads https://HOST/PATH from DIR/HOST/PATH instead of the network, for copies you already hold.
Exit status: 0 when every listed file is in place and matches; 1 on a refusal (the reason is printed); 2 on bad usage.
"""
import argparse
import base64
import hashlib
import io
import os
import re
import stat
import sys
import tarfile
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
SUMS = "LIB-SHA256SUMS.txt"

# lib directory -> (repository, commit, path prefix in the repository)
GITHUB = {
    "forge-std": ("foundry-rs/forge-std", "77041d2ce690e692d6e03cc812b57d1ddaa4d505", ""),  # tag v1.9.7
    "openzeppelin-4.8.3": ("OpenZeppelin/openzeppelin-contracts", "0a25c1940ca220686588c4af3ec526f725fe2582",
                           "contracts/"),  # tag v4.8.3
    "openzeppelin-5.0.2": ("OpenZeppelin/openzeppelin-contracts", "dbb6104ce834628e473d2173bbc9d47f81a9eec3",
                           "contracts/"),  # tag v5.0.2
    "chainlink-evm": ("smartcontractkit/chainlink-evm", "b6427ea1f4847d640abdf24dbd6c6f01d7799d59", ""),
    "erc8004-contracts-b9e466c2": ("erc-8004/erc-8004-contracts", "b9e466c250744a7e06b13dff9d3c2844ed64f825",
                                   "contracts/"),
}

# lib directory -> (registry tarball, npm integrity); files are the tarball's `package/<path>` members
NPM = {
    "openzeppelin-5.4.0": (
        "https://registry.npmjs.org/@openzeppelin/contracts/-/contracts-5.4.0.tgz",
        "sha512-eCYgWnLg6WO+X52I16TZt8uEjbtdkgLC0SUX/xnAksjjrQI4Xfn4iBRoI5j55dmlOhDv1Y7BoR3cU7e3WWhC6A=="),
    "openzeppelin-contracts-upgradeable-5.4.0": (
        "https://registry.npmjs.org/@openzeppelin/contracts-upgradeable/-/contracts-upgradeable-5.4.0.tgz",
        "sha512-STJKyDzUcYuB35Zub1JpWW58JxvrFFVgQ+Ykdr8A9PGXgtq/obF5uoh07k2XmFyPxfnZdPdBdhkJ/n2YxJ87HQ=="),
}

MAX_BYTES = 8 << 20  # the largest single download accepted
ROW = re.compile(r"([0-9a-f]{64})  (lib/[A-Za-z0-9._@+/-]+)")


class Refuse(Exception):
    pass


def read_sums(path):
    """The rows of LIB-SHA256SUMS.txt as {lib path: sha256}; refuses anything but well-formed, unique rows."""
    rows = {}
    with open(path, encoding="ascii") as f:
        for n, line in enumerate(f.read().split("\n"), 1):
            if line == "":
                continue
            m = ROW.fullmatch(line)
            if not m:
                raise Refuse(f"{SUMS} line {n} is not '<sha256>  lib/<path>'")
            digest, p = m.groups()
            parts = p.split("/")
            if len(parts) < 3 or any(x in ("", ".", "..") for x in parts):
                raise Refuse(f"{SUMS} line {n}: bad path {p}")
            if parts[1] not in GITHUB and parts[1] not in NPM:
                raise Refuse(f"{SUMS} line {n}: no source for lib/{parts[1]}")
            if p in rows:
                raise Refuse(f"{SUMS} line {n}: {p} listed twice")
            rows[p] = digest
    if not rows:
        raise Refuse(f"{SUMS} lists no file")
    return rows


def get(url, mirror):
    m = re.fullmatch(r"https://([a-z0-9.-]+)/([A-Za-z0-9._@+/%-]+)", url)
    if not m or any(x in ("", ".", "..") for x in m.group(2).split("/")):
        raise Refuse(f"bad URL {url}")
    if mirror:
        p = os.path.join(mirror, m.group(1), *urllib.parse.unquote(m.group(2)).split("/"))
        try:
            with open(p, "rb") as f:
                data = f.read(MAX_BYTES + 1)
        except OSError as e:
            raise Refuse(f"{url}: mirror copy unreadable ({e.strerror})")
    else:
        req = urllib.request.Request(url, headers={"User-Agent": "cif-fetch-libs/1"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                if r.status != 200 or not r.geturl().startswith("https://"):
                    raise Refuse(f"{url}: HTTP {r.status} from {r.geturl()}")
                data = r.read(MAX_BYTES + 1)
        except OSError as e:
            raise Refuse(f"{url}: {e}")
    if len(data) > MAX_BYTES:
        raise Refuse(f"{url}: more than {MAX_BYTES} bytes")
    return data


def npm_members(tgz, integrity, names):
    """The listed `package/<name>` members of an npm tarball whose sha512 matches `integrity`, as {name: bytes}."""
    got = "sha512-" + base64.b64encode(hashlib.sha512(tgz).digest()).decode()
    if got != integrity:
        raise Refuse(f"tarball integrity {got} is not the pinned {integrity}")
    by_name = {}
    with tarfile.open(fileobj=io.BytesIO(tgz), mode="r:gz") as t:
        for member in t.getmembers():
            by_name.setdefault(member.name, []).append(member)
        out = {}
        for name in names:
            ms = by_name.get("package/" + name, [])
            if len(ms) != 1 or not ms[0].isreg():
                raise Refuse(f"tarball member package/{name}: {len(ms)} entries, not one regular file")
            out[name] = t.extractfile(ms[0]).read()
    return out


def fetch_all(rows, mirror):
    """Every listed file's bytes, each already checked against its row."""
    by_dir = {}
    for p in rows:
        _, d, rest = p.split("/", 2)
        by_dir.setdefault(d, []).append(rest)
    files = {}
    for d in sorted(by_dir):
        names = sorted(by_dir[d])
        if d in GITHUB:
            repo, commit, prefix = GITHUB[d]
            for name in names:
                url = (f"https://raw.githubusercontent.com/{repo}/{commit}/"
                       + urllib.parse.quote(prefix + name, safe="/@+"))
                files[f"lib/{d}/{name}"] = get(url, mirror)
        else:
            url, integrity = NPM[d]
            for name, data in npm_members(get(url, mirror), integrity, names).items():
                files[f"lib/{d}/{name}"] = data
        print(f"lib/{d}: {len(names)} files fetched")
    bad = [p for p in sorted(rows) if hashlib.sha256(files[p]).hexdigest() != rows[p]]
    if bad:
        raise Refuse(f"{len(bad)} files differ from {SUMS}, first {bad[0]}")
    return files


def state(root, p, digest):
    """'absent' or 'present' for lib path `p` under `root`; refuses a link, a non-directory parent or a different
    file."""
    parts = p.split("/")
    for i in range(1, len(parts)):
        d = os.path.join(root, *parts[:i])
        try:
            st = os.lstat(d)
        except FileNotFoundError:
            return "absent"
        if not stat.S_ISDIR(st.st_mode):
            raise Refuse(f"{'/'.join(parts[:i])} is not a directory (a link or a file)")
    target = os.path.join(root, *parts)
    try:
        st = os.lstat(target)
    except FileNotFoundError:
        return "absent"
    if not stat.S_ISREG(st.st_mode):
        raise Refuse(f"{p} exists and is not a regular file")
    with open(target, "rb") as f:
        if hashlib.sha256(f.read()).hexdigest() != digest:
            raise Refuse(f"{p} exists and differs from {SUMS}; move it away and run again")
    return "present"


def write(root, p, data):
    parts = p.split("/")
    for i in range(1, len(parts)):
        d = os.path.join(root, *parts[:i])
        try:
            os.mkdir(d)
        except FileExistsError:
            pass
        if not stat.S_ISDIR(os.lstat(d).st_mode):
            raise Refuse(f"{'/'.join(parts[:i])} is not a directory (a link or a file)")
    with open(os.path.join(root, *parts), "xb") as f:
        f.write(data)


def main(argv):
    ap = argparse.ArgumentParser(description="Fetch and check the library files listed in " + SUMS)
    ap.add_argument("--mirror", help="read https://HOST/PATH from MIRROR/HOST/PATH instead of the network")
    a = ap.parse_args(argv)
    try:
        rows = read_sums(os.path.join(HERE, SUMS))
        for p, digest in rows.items():  # refuse a link or a different file before anything is downloaded
            state(HERE, p, digest)
        files = fetch_all(rows, a.mirror)
        todo = [p for p in sorted(rows) if state(HERE, p, rows[p]) == "absent"]
        for p in todo:
            write(HERE, p, files[p])
        for p, digest in rows.items():
            if state(HERE, p, digest) != "present":
                raise Refuse(f"{p} is missing after the write")
    except (Refuse, OSError) as e:
        print(f"REFUSED: {e}", file=sys.stderr)
        return 1
    print(f"OK: {len(rows)} files match {SUMS} ({len(todo)} written, {len(rows) - len(todo)} already present)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
