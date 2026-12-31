#!/usr/bin/env python3
"""M4.6.2 static gate: android-debug.yml must not reach the AETHONE_DA_* secrets
unless a fixed DA debug key was asked for explicitly.

Invariants checked (no dependency beyond the standard library; PyYAML, when
present, is used as a second structural parse):

  I1  The only `secrets` references in the workflow are the four AETHONE_DA_*
      names (no secrets[...] / toJSON(secrets) / secrets: inherit).
  I2  Every `secrets` reference sits in the `env:` of a STEP whose `if:` is
      exactly `env.DA_SIGNING != 'ephemeral'` — never in the workflow-level
      env, a job-level key, a `with:`, a `run:` body or an `if:`.
  I3  DA_SIGNING (workflow env) falls back to 'ephemeral' when no input is
      given (push builds), keeps the .dam2 force to 'fixed-required', and the
      dispatch input `signing` defaults to 'ephemeral'.
  I4  The ephemeral and fixed-key "Build the DA debug APK" steps carry
      complementary guards and IDENTICAL run bodies (no drift between paths);
      the "Signing source" steps are complementary too.
  I5  Scenario table: for push, dispatch-with-defaults and the M4.6.2 dispatch
      (fox_core_source=dev-api2, fox_emulator=true, package=da) the computed
      DA_SIGNING is 'ephemeral' and therefore zero secret-bearing steps run;
      for signing=auto/fixed-required and package=dam2 they do run (the fixed
      key stays reachable and fail-closed).

Usage:  check_debug_signing_secrets.py [WORKFLOW]      (default: .github/workflows/android-debug.yml)
        check_debug_signing_secrets.py --selftest [WORKFLOW]   (mutation tests: every mutant must FAIL)
Exit 0 = PASS, 1 = FAIL.
"""
import re
import sys

ALLOWED = {
    "AETHONE_DA_KEYSTORE_B64",
    "AETHONE_DA_KEYSTORE_PASSWORD",
    "AETHONE_DA_KEY_ALIAS",
    "AETHONE_DA_KEY_PASSWORD",
}
GUARD = "env.DA_SIGNING != 'ephemeral'"
NEG_GUARD = "env.DA_SIGNING == 'ephemeral'"
DA_SIGNING_EXPR = "${{ inputs.package == 'dam2' && 'fixed-required' || inputs.signing || 'ephemeral' }}"
EXPR = re.compile(r"\$\{\{(.*?)\}\}")
SECRETS_WORD = re.compile(r"\bsecrets\b")


def norm_if(v):
    v = v.strip()
    if v.startswith("${{") and v.endswith("}}"):
        v = v[3:-2].strip()
    return v


def parse(text):
    """Line-structured walk of the workflow (2-space YAML as written in this repo).
    Returns a list of steps and a list of every `secrets` occurrence with its context."""
    lines = text.split("\n")
    top = job = jobkey = None
    step = None
    steps, hits = [], []
    in_block = None  # indentation of an open `run: |` block scalar
    for no, raw in enumerate(lines, 1):
        stripped = raw.strip()
        ind = len(raw) - len(raw.lstrip(" "))
        if in_block is not None:
            if stripped == "" or ind > in_block:
                if step is not None and step.get("_run_open"):
                    step["run"].append(raw)
                for m in EXPR.finditer(raw):
                    if SECRETS_WORD.search(m.group(1)):
                        hits.append(dict(line=no, where="run-body", job=job, step=step, text=stripped))
                continue
            in_block = None
            if step is not None:
                step["_run_open"] = False
        if stripped == "" or stripped.startswith("#"):
            continue
        code = raw
        if ind == 0:
            top = stripped.split(":", 1)[0]
            job = jobkey = step = None
        elif top == "jobs" and ind == 2:
            job = stripped.split(":", 1)[0]
            jobkey = step = None
        elif top == "jobs" and ind == 4 and not stripped.startswith("- "):
            jobkey = stripped.split(":", 1)[0]
            if jobkey != "steps":
                step = None
        elif top == "jobs" and jobkey == "steps" and ind == 6 and stripped.startswith("- "):
            step = dict(job=job, line=no, name=None, if_=None, run=[], env_secret=[], _sub=None, _run_open=False)
            steps.append(step)
            stripped_item = stripped[2:]
            k = stripped_item.split(":", 1)[0]
            step["_sub"] = k
            if k == "name":
                step["name"] = stripped_item.split(":", 1)[1].strip()
        elif step is not None and ind == 8:
            k = stripped.split(":", 1)[0]
            step["_sub"] = k
            val = stripped.split(":", 1)[1].strip() if ":" in stripped else ""
            if k == "name":
                step["name"] = val
            elif k == "if":
                step["if_"] = norm_if(val)
            elif k == "run" and val in ("|", "|-", ">", ">-"):
                in_block = ind
                step["_run_open"] = True
        # classify secret references on this (non-block) line
        found = [m.group(1) for m in EXPR.finditer(code)]
        if re.match(r"^\s*if:", code):
            found.append(code.split(":", 1)[1])
        if re.match(r"^\s*secrets:\s*inherit", code):
            hits.append(dict(line=no, where="secrets-inherit", job=job, step=step, text=stripped))
        for f in found:
            if not SECRETS_WORD.search(f):
                continue
            if top != "jobs" or job is None:
                where = "workflow-level:" + str(top)
            elif jobkey != "steps" or step is None:
                where = "job-level:" + str(jobkey)
            elif re.match(r"^\s*if:", code):
                where = "step-if"
            elif step["_sub"] == "env" and ind == 10:
                where = "step-env"
            else:
                where = "step:" + str(step["_sub"])
            h = dict(line=no, where=where, job=job, step=step, text=stripped, expr=f)
            hits.append(h)
            if where == "step-env":
                step["env_secret"].append(h)
    return steps, hits


def da_signing(inputs):
    """Python model of DA_SIGNING_EXPR (GitHub `a && b || c` with '' / missing = falsy)."""
    if (inputs.get("package") or "") == "dam2":
        return "fixed-required"
    return inputs.get("signing") or "ephemeral"


def check(text):
    errs = []
    steps, hits = parse(text)

    # I1 + I2
    for h in hits:
        if h["where"] != "step-env":
            errs.append(f"I2 line {h['line']}: secrets referenced in {h['where']} (job {h['job']}): {h['text'][:120]}")
            continue
        names = set(re.findall(r"\bsecrets\.([A-Za-z0-9_]+)", h["expr"]))
        if not names or re.search(r"\bsecrets\s*\[|\(\s*secrets\s*\)", h["expr"]):
            errs.append(f"I1 line {h['line']}: non-literal secrets access: {h['text'][:120]}")
        bad = names - ALLOWED
        if bad:
            errs.append(f"I1 line {h['line']}: unexpected secret(s) {sorted(bad)}")
        if (h["step"]["if_"] or "") != GUARD:
            errs.append(f"I2 line {h['line']}: step '{h['step']['name']}' references secrets but its if: is {h['step']['if_']!r}, need {GUARD!r}")

    # I3
    m = re.search(r"^  DA_SIGNING:\s*(.+)$", text, re.M)
    if not m or m.group(1).strip() != DA_SIGNING_EXPR:
        errs.append(f"I3: workflow env DA_SIGNING must be exactly {DA_SIGNING_EXPR}")
    m = re.search(r"^      signing:\n(?:        .*\n)*?        default:\s*\"?([a-z-]+)\"?", text, re.M)
    if not m or m.group(1) != "ephemeral":
        errs.append("I3: dispatch input 'signing' must default to \"ephemeral\"")
    for opt in ("ephemeral", "auto", "fixed-required"):
        if not re.search(r"^      signing:\n(?:        .*\n|          - .*\n)*?          - " + re.escape(opt) + r"\n", text, re.M):
            errs.append(f"I3: input 'signing' lacks option {opt}")

    # I4
    def named(prefix):
        return [s for s in steps if s["job"] == "da-debug-apk" and (s["name"] or "").startswith(prefix)]
    builds = named("Build the DA debug APK")
    if len(builds) != 2:
        errs.append(f"I4: expected 2 'Build the DA debug APK' steps, found {len(builds)}")
    else:
        guards = sorted(b["if_"] or "" for b in builds)
        if guards != sorted([GUARD, NEG_GUARD]):
            errs.append(f"I4: build-step guards not complementary: {guards}")
        def body(b):
            r = list(b["run"])
            while r and not r[-1].strip():
                r.pop()
            return r
        if body(builds[0]) != body(builds[1]) or not body(builds[0]):
            errs.append("I4: the two build steps' run bodies differ (or are empty)")
    srcs = named("Signing source")
    if sorted(s["if_"] or "" for s in srcs) != sorted([GUARD, NEG_GUARD]):
        errs.append("I4: 'Signing source' steps missing or not complementary")
    pre = [s for s in steps if s["job"] == "signing-preflight"]
    if not any((s["if_"] or "") == "" and not s["env_secret"] for s in pre):
        errs.append("I4: signing-preflight lost its secret-free always-run step")

    # I5 scenario table
    guarded = [s for s in steps if s["env_secret"]]
    scenarios = [
        ("push (no inputs)", {}, False),
        ("dispatch, all defaults", {"signing": "ephemeral", "package": "da"}, False),
        ("dispatch M4.6.2 (dev-api2, fox_emulator, package=da, abi=arm64-v8a)", {"signing": "ephemeral", "package": "da", "fox_core_source": "dev-api2"}, False),
        ("dispatch signing=auto", {"signing": "auto", "package": "da"}, True),
        ("dispatch signing=fixed-required", {"signing": "fixed-required", "package": "da"}, True),
        ("dispatch package=dam2 (signing ignored)", {"signing": "ephemeral", "package": "dam2"}, True),
    ]
    table = []
    for name, inp, expect in scenarios:
        mode = da_signing(inp)
        running = [s for s in guarded if (s["if_"] == GUARD and mode != "ephemeral")]
        unguarded = [s for s in guarded if s["if_"] != GUARD]
        reach = bool(running or unguarded)
        table.append(f"  {name:<72} DA_SIGNING={mode:<15} secret steps run={len(running) + len(unguarded)}")
        if reach != expect:
            errs.append(f"I5: scenario '{name}': secret steps reachable={reach}, expected {expect}")
    if not guarded:
        errs.append("I5: no guarded fixed-key step left — the fixed-key path was removed")
    return errs, table, hits


def mutants(text):
    def sub(old, new, count=1):
        assert old in text, old[:60]
        return text.replace(old, new, count)
    yield "guard removed from preflight presence step", sub(
        "      - name: Signing secrets — presence only (fixed-key modes only)\n        if: env.DA_SIGNING != 'ephemeral'\n",
        "      - name: Signing secrets — presence only (fixed-key modes only)\n")
    yield "workflow-level DA_KEY_SOURCE over secrets restored", sub(
        "  DA_SIGNER_PIN_FILE:", "  DA_KEY_SOURCE: ${{ secrets.AETHONE_DA_KEY_ALIAS != '' && 'fixed' || 'ephemeral' }}\n  DA_SIGNER_PIN_FILE:")
    yield "push fallback back to auto", sub("|| inputs.signing || 'ephemeral' }}", "|| inputs.signing || 'auto' }}")
    yield "input default back to auto", sub('        default: "ephemeral"', '        default: "auto"')
    yield "secret injected into a run body", sub(
        "          ls -la build/app/outputs/flutter-apk/\n", "          ls -la build/app/outputs/flutter-apk/ ${{ secrets.AETHONE_DA_KEY_PASSWORD }}\n", 1)
    yield "build bodies drift", sub(
        "          ls -la build/app/outputs/flutter-apk/\n", "          ls -la build/app/outputs/flutter-apk/ || true\n", 1)
    yield "guard inverted on fixed build step", sub(
        "      - name: Build the DA debug APK (fixed-key modes)\n        if: env.DA_SIGNING != 'ephemeral'",
        "      - name: Build the DA debug APK (fixed-key modes)\n        if: env.DA_SIGNING == 'ephemeral'")
    yield "unrelated secret added to a guarded step", sub(
        "          AETHONE_DA_KEY_PASSWORD: ${{ secrets.AETHONE_DA_KEY_PASSWORD }}\n",
        "          AETHONE_DA_KEY_PASSWORD: ${{ secrets.AETHONE_DA_KEY_PASSWORD }}\n          X: ${{ secrets.AETHONE_KEYSTORE_PASSWORD }}\n")
    yield "secrets in a job-level env", sub(
        "      ABI_SCOPE: ${{ inputs.abi || 'all' }}\n",
        "      ABI_SCOPE: ${{ inputs.abi || 'all' }}\n      K: ${{ secrets.AETHONE_DA_KEY_ALIAS }}\n")
    yield "secrets: inherit", sub("jobs:\n", "jobs:\n  x:\n    uses: ./.github/workflows/y.yml\n    secrets: inherit\n")


def yaml_crosscheck(text):
    try:
        import yaml  # optional
    except ImportError:
        return "PyYAML not installed — structural cross-check skipped"
    d = yaml.safe_load(text)
    n = 0
    def walk(o, path):
        nonlocal n
        if isinstance(o, dict):
            for k, v in o.items():
                walk(v, path + [str(k)])
        elif isinstance(o, list):
            for i, v in enumerate(o):
                walk(v, path + [str(i)])
        elif isinstance(o, str) and EXPR.search(o) and any(SECRETS_WORD.search(m.group(1)) for m in EXPR.finditer(o)):
            n += 1
            # jobs/<job>/steps/<i>/env/<VAR>
            if not (len(path) == 6 and path[0] == "jobs" and path[2] == "steps" and path[4] == "env"):
                raise SystemExit(f"YAML cross-check FAIL: secrets at {'/'.join(path)}")
            st = d["jobs"][path[1]]["steps"][int(path[3])]
            if norm_if(str(st.get("if", ""))) != GUARD:
                raise SystemExit(f"YAML cross-check FAIL: unguarded secrets at {'/'.join(path)}")
    walk(d, [])
    return f"PyYAML cross-check PASS ({n} secret-bearing values, all in guarded step env)"


def main(argv):
    selftest = "--selftest" in argv
    args = [a for a in argv if a != "--selftest"]
    path = args[0] if args else ".github/workflows/android-debug.yml"
    text = open(path, encoding="utf-8").read()
    errs, table, hits = check(text)
    print(f"check_debug_signing_secrets: {path}")
    print(f"  secret references found: {len(hits)} (all must be guarded step env)")
    print("\n".join(table))
    if errs:
        for e in errs:
            print("::error::" + e)
        print("RESULT: FAIL")
        return 1
    print("  " + yaml_crosscheck(text))
    if selftest:
        bad = 0
        for name, mtext in mutants(text):
            e, _, _ = check(mtext)
            ok = bool(e)
            bad += not ok
            print(f"  selftest mutant [{('caught' if ok else 'MISSED')}] {name}" + (f" -> {e[0][:100]}" if e else ""))
        if bad:
            print("RESULT: FAIL (selftest)")
            return 1
    print("RESULT: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
