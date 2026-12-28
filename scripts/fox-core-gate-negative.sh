#!/bin/bash
# M4.3 — negative tests of the Fox core supply gate with the REAL gh CLI and
# the REAL attested bytes (run in CI right after scripts/stage-fox-core.sh
# staged and verified <abi>). Every case must be REFUSED; the script fails if
# any is accepted, or if the positive control fails. No artifact is modified
# in place; tampered copies live in a temp dir and never reach jniLibs.
#
#   scripts/fox-core-gate-negative.sh <abi>      (needs GH_TOKEN, jq, unzip)
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
ABI="${1:?usage: $0 <staged abi>}"
STAGE="$ROOT/scripts/stage-fox-core.sh"
MODE="${FOX_CORE_LOCK_MODE:-release}"
LOCK="$ROOT/android/fox-core.lock"; [ "$MODE" = ci-artifact ] && LOCK="$ROOT/android/fox-core.ci-artifact.lock"
JL="${FOX_JNILIBS:-$ROOT/android/app/src/main/jniLibs}"
GOOD="$JL/$ABI/libfoxcore.so"
REPO=CHAKCAAD/AETHONE-fox-core
SIGNER=CHAKCAAD/AETHONE-fox-core/.github/workflows/release-core.yml
kv() { sed -n "s/^$1=//p" "$LOCK" | head -1; }
BC="$(kv build_commit)"; SRC="$(kv source_commit)"; REF="$(kv attest_source_ref)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; failn=0
ok()  { if "$@" >"$T/o" 2>&1; then pass=$((pass+1)); echo "PASS  accepted (positive control): ${CASE}"; else failn=$((failn+1)); echo "FAIL  positive control refused: ${CASE}"; tail -5 "$T/o"; fi; }
bad() { if "$@" >"$T/o" 2>&1; then failn=$((failn+1)); echo "FAIL  ACCEPTED: ${CASE}"; tail -5 "$T/o"; else pass=$((pass+1)); echo "PASS  refused: ${CASE} -> $(grep -v '^\s*$' "$T/o" | tail -1 | cut -c1-220)"; fi; }
verify() { gh attestation verify "$1" --repo "$2" --signer-workflow "$3" --source-digest "$4" ${REF:+--source-ref "$REF"} \
  --deny-self-hosted-runners --cert-oidc-issuer https://token.actions.githubusercontent.com --predicate-type https://slsa.dev/provenance/v1; }
stage() { # lockfile abi [cache]  — the real stage script into a throwaway jniLibs
  FOX_CORE_LOCK="$1" FOX_JNILIBS="$T/jl" FOX_CORE_CACHE="${3:-}" bash "$STAGE" "$2"; }

[ -f "$GOOD" ] || { echo "no staged $GOOD"; exit 1; }
echo "gate negatives: abi=$ABI lock=$(basename "$LOCK") mode=$MODE build_commit=$BC source_commit=$SRC sha256=$(sha256sum "$GOOD" | cut -c1-64)"
mkdir -p "$T/cache/$ABI"; cp "$GOOD" "$T/cache/$ABI/libfoxcore.so"

CASE="R0 gh attestation verify of the staged bytes, pinned repo + signer + build commit"; ok verify "$GOOD" "$REPO" "$SIGNER" "$BC"
CASE="R0b stage-fox-core.sh again from the verified cache (full gate)";                  ok stage "$LOCK" "$ABI" "$T/cache"
CASE="R1 missing attestation: the same core with ONE byte appended (digest never attested)"
cp "$GOOD" "$T/tampered.so"; printf '\0' >> "$T/tampered.so";                            bad verify "$T/tampered.so" "$REPO" "$SIGNER" "$BC"
CASE="R2 wrong signer workflow (release-core.yml -> another workflow)";                 bad verify "$GOOD" "$REPO" "$REPO/.github/workflows/android-debug.yml" "$BC"
CASE="R3 wrong source digest (source_commit instead of the attested build commit)";     bad verify "$GOOD" "$REPO" "$SIGNER" "$SRC"
CASE="R4 wrong repository (CHAKCAAD/AETHONE)";                                          bad verify "$GOOD" CHAKCAAD/AETHONE "CHAKCAAD/AETHONE/.github/workflows/release-core.yml" "$BC"
CASE="R5 wrong hash: lock pins other bytes for $ABI"
sed "s/^\($ABI\) [0-9a-f]\{64\} /\1 $(printf '0%.0s' $(seq 64)) /" "$LOCK" > "$T/r5.lock";  bad stage "$T/r5.lock" "$ABI" "$T/cache"
CASE="R6 wrong hash: cache serves the tampered (unattested) core under the right size? (size+1 -> refused)"
mkdir -p "$T/cache6/$ABI"; cp "$T/tampered.so" "$T/cache6/$ABI/libfoxcore.so";          bad stage "$LOCK" "$ABI" "$T/cache6"
CASE="R7 wrong version: lock version 0.2.0-guardian.2 (!= FoxBundledCore.EXPECTED_VERSION)"
sed 's/^version=.*/version=0.2.0-guardian.2/' "$LOCK" > "$T/r7.lock";                  bad stage "$T/r7.lock" "$ABI" "$T/cache"
CASE="R8 wrong ABI: the $ABI bytes on another ABI's line (sha/size/ELF/attestation name)"
OTHER=x86_64; [ "$ABI" = x86_64 ] && OTHER=arm64-v8a
read -r _ GS GZ _ <<<"$(awk -v a="$ABI" '$1==a' "$LOCK")"
awk -v a="$OTHER" -v s="$GS" -v z="$GZ" '$1==a && NF==4 {$2=s; $3=z} {print}' "$LOCK" > "$T/r8.lock"
mkdir -p "$T/cache8/$OTHER"; cp "$GOOD" "$T/cache8/$OTHER/libfoxcore.so";              bad stage "$T/r8.lock" "$OTHER" "$T/cache8"
CASE="R9 the API1/PoC lock (android/fox-core.lock @ e70d40f3, v0.1.0-poc, core_api 1)"
git -C "$ROOT" show e70d40f3:android/fox-core.lock > "$T/poc.lock" 2>/dev/null || printf 'version=0.1.0-poc\ncore_api=1\n' > "$T/poc.lock"
bad stage "$T/poc.lock" "$ABI" "$T/cache"
CASE="R10 core_api=1 in an otherwise valid lock";       sed 's/^core_api=.*/core_api=1/' "$LOCK" > "$T/r10.lock"; bad stage "$T/r10.lock" "$ABI" "$T/cache"
CASE="R11 capability credential_ack removed";          sed 's/^capabilities=.*/capabilities=/' "$LOCK" > "$T/r11.lock"; bad stage "$T/r11.lock" "$ABI" "$T/cache"
CASE="R12 lock names another build commit (attestation must not match)"
sed 's/^build_commit=.*/build_commit=2ebf39d65e3ea5a724ba1bde4d78ccfa484f7ef4/' "$LOCK" > "$T/r12.lock"; bad stage "$T/r12.lock" "$ABI" "$T/cache"
CASE="R13 lock names another run id (attestation run invocation must match)"
sed 's/^build_run=.*/build_run=52002868078/' "$LOCK" > "$T/r13.lock";                  bad stage "$T/r13.lock" "$ABI" "$T/cache"
CASE="R14 temporary ci-artifact lock offered as the release lock (or the reverse)"
if [ "$MODE" = ci-artifact ]; then bad env FOX_CORE_LOCK_MODE=release FOX_CORE_LOCK="$LOCK" FOX_JNILIBS="$T/jl" FOX_CORE_CACHE="$T/cache" bash "$STAGE" "$ABI"
else bad env FOX_CORE_LOCK_MODE=ci-artifact FOX_CORE_LOCK="$LOCK" FOX_JNILIBS="$T/jl" FOX_CORE_CACHE="$T/cache" bash "$STAGE" "$ABI"; fi
CASE="R15 attestation pins weakened in the lock (attest_signer_workflow)"
sed "s#^attest_signer_workflow=.*#attest_signer_workflow=$REPO/.github/workflows/evil.yml#" "$LOCK" > "$T/r15.lock"; bad stage "$T/r15.lock" "$ABI" "$T/cache"
[ -z "$(find "$T/jl" -name 'libfoxcore*' 2>/dev/null)" ] && echo "PASS  no refused case left a core in the throwaway jniLibs" || { echo "FAIL  a refused case left a core behind"; failn=$((failn+1)); }
echo "GATE NEGATIVE TESTS: $pass passed, $failn failed"
[ "$failn" = 0 ]
