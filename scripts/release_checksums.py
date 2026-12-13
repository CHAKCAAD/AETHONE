#!/usr/bin/env python3
"""Android release checksum file (docs/updater.md «Release checksums»).

  write      --dir D --version X.Y.Z --abis a,b,c   → D/SHA256SUMS-android.txt
  verify     --dir D --version X.Y.Z --abis a,b,c   → re-hash and compare
  check-file FILE                                   → format / conflict check

The file is GNU `sha256sum` format (`<64 lower-hex>  <name>`, LF), one line
per FINAL release APK, named exactly as the release asset
(`aethone-<version>-<abi>.apk`). Fail-closed: a missing APK, a duplicate ABI,
an unexpected *.apk in the directory (debug / unsigned / temp output), a
version with prerelease or build metadata, a duplicate or conflicting line,
or two names with the same hash all exit non-zero. Stdlib only.
"""
import argparse
import hashlib
import os
import re
import sys

OUT = "SHA256SUMS-android.txt"
VERSION_RE = re.compile(r"^\d{1,6}\.\d{1,6}\.\d{1,6}$")
ABI_RE = re.compile(r"^(arm64-v8a|armeabi-v7a|x86_64|x86|universal)$")
LINE_RE = re.compile(r"^([0-9a-f]{64})  ([A-Za-z0-9][A-Za-z0-9._-]*)$")


def die(msg):
    print(f"::error::release_checksums: {msg}", file=sys.stderr)
    sys.exit(1)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def expected(args):
    if not VERSION_RE.match(args.version):
        die(f"version must be a plain X.Y.Z (no -pre / +build): {args.version!r}")
    abis = [a.strip() for a in args.abis.split(",") if a.strip()]
    if not abis:
        die("no ABIs given")
    if len(set(abis)) != len(abis):
        die(f"duplicate ABI in {abis}")
    for a in abis:
        if not ABI_RE.match(a):
            die(f"unknown ABI {a!r}")
    names = [f"aethone-{args.version}-{a}.apk" for a in abis]
    d = args.dir
    if not os.path.isdir(d):
        die(f"{d} is not a directory")
    present = sorted(n for n in os.listdir(d) if n.lower().endswith(".apk"))
    extra = [n for n in present if n not in names]
    if extra:
        die(f"unexpected APK(s) next to the release APKs (debug/temp?): {extra}")
    for n in names:
        p = os.path.join(d, n)
        if os.path.islink(p) or not os.path.isfile(p):
            die(f"missing release APK {n}")
        if os.path.getsize(p) <= 0:
            die(f"empty release APK {n}")
    return names


def parse(text):
    seen, hashes = {}, {}
    for i, raw in enumerate(text.split("\n"), 1):
        if raw == "":
            continue
        if "\r" in raw:
            die(f"line {i}: CR not allowed")
        m = LINE_RE.match(raw)
        if not m:
            die(f"line {i}: not GNU sha256sum format: {raw!r}")
        h, n = m.groups()
        if n in seen:
            die(f"duplicate entry for {n}" + (" (conflicting hashes)" if seen[n] != h else ""))
        if h in hashes:
            die(f"{n} and {hashes[h]} have the same hash")
        seen[n], hashes[h] = h, n
    if not seen:
        die("checksum file is empty")
    return seen


def cmd_write(args):
    names = expected(args)
    lines = [f"{sha256(os.path.join(args.dir, n))}  {n}" for n in names]
    text = "\n".join(lines) + "\n"
    parse(text)  # same rules as consumers
    with open(os.path.join(args.dir, OUT), "w", newline="\n") as f:
        f.write(text)
    sys.stdout.write(text)


def cmd_verify(args):
    names = expected(args)
    p = os.path.join(args.dir, OUT)
    if not os.path.isfile(p):
        die(f"{OUT} missing")
    with open(p, newline="") as f:
        sums = parse(f.read())
    if sorted(sums) != sorted(names):
        die(f"{OUT} names {sorted(sums)} != expected {sorted(names)}")
    for n in names:
        got = sha256(os.path.join(args.dir, n))
        if got != sums[n]:
            die(f"{n}: file hash {got} != {OUT} {sums[n]}")
        print(f"OK {n} {got}")


def cmd_check_file(args):
    with open(args.file, newline="") as f:
        parse(f.read())
    print("OK")


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    for c in ("write", "verify"):
        s = sub.add_parser(c)
        s.add_argument("--dir", required=True)
        s.add_argument("--version", required=True)
        s.add_argument("--abis", required=True)
    s = sub.add_parser("check-file")
    s.add_argument("file")
    a = ap.parse_args()
    {"write": cmd_write, "verify": cmd_verify, "check-file": cmd_check_file}[a.cmd](a)


if __name__ == "__main__":
    main()
