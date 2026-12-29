#!/usr/bin/env python3
# M4.5: parse `am instrument -r` raw output into one row per test method.
#   fox-instr-parse.py RAW_FILE method:ROWID [method:ROWID ...]
# Prints "ROWID | PASS|FAIL|NOT TESTED | detail" lines. A method with a start
# status but no end status (the run was killed by the per-run timeout) is
# FAIL "did not finish (timeout)"; a method never started is NOT TESTED.
# Assumption failures (-4) are NOT TESTED with their reason.
import sys, re

raw = open(sys.argv[1], encoding="utf-8", errors="replace").read().replace("\r", "")
blocks, cur = [], {}
key = None
for line in raw.split("\n"):
    m = re.match(r"^INSTRUMENTATION_STATUS: ([A-Za-z_]+)=(.*)$", line)
    if m:
        key = m.group(1); cur[key] = m.group(2); continue
    m = re.match(r"^INSTRUMENTATION_STATUS_CODE: (-?\d+)$", line)
    if m:
        cur["_code"] = int(m.group(1)); blocks.append(cur); cur = {}; key = None; continue
    if line.startswith("INSTRUMENTATION_"):
        key = None; continue
    if key is not None:
        cur[key] += "\n" + line

started, ended = set(), {}
for b in blocks:
    t = b.get("test")
    if not t:
        continue
    if b["_code"] == 1:
        started.add(t)
    else:
        ended[t] = b

aborted = "INSTRUMENTATION_FAILED" in raw or "Process crashed" in raw
for spec in sys.argv[2:]:
    meth, row = spec.split(":", 1)
    if meth in ended:
        b = ended[meth]; c = b["_code"]
        first = " ".join(b.get("stack", "").strip().split("\n")[:3])[:420]
        if c == 0:
            print(f"{row} | PASS | {meth}")
        elif c == -4:
            print(f"{row} | NOT TESTED | {meth}: assumption: {first}")
        elif c == -3:
            print(f"{row} | NOT TESTED | {meth}: ignored")
        else:
            print(f"{row} | FAIL | {meth}: {first}")
    elif meth in started:
        print(f"{row} | FAIL | {meth}: started, did not finish ({'process crashed' if aborted else 'per-run timeout / hang'})")
    else:
        print(f"{row} | NOT TESTED | {meth}: never started{' (instrumentation aborted earlier)' if aborted else ''}")
