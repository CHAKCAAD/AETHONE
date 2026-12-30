#!/bin/bash
# Stage the bundled Fox core into android/app/src/main/jniLibs/<abi>/libfoxcore.so
# (M3 -> M4.3). Fail-closed supply gate; NOTHING unverified ever reaches jniLibs:
#
#   1. lock check   lock_format=2, version == FoxBundledCore.EXPECTED_VERSION,
#                   core_api == 2 (== EXPECTED_CORE_API), capabilities contain
#                   credential_ack, source/build commit (40 hex), build run id,
#                   attestation repo + signer workflow == the pins below, mode
#                   matches the lock file that was selected (release lock vs
#                   TEMPORARY ci-artifact lock), url form exact for version+ABI.
#   2. fetch        release asset (https, size-capped) or, ONLY in the explicit
#                   ci-artifact mode, the named artifact of the named run of
#                   CHAKCAAD/AETHONE-fox-core (gh run download).
#   3. bytes        size == lock, sha256 == lock, ELF e_machine == ABI.
#   4. provenance   gh attestation verify <file> --repo <pin> --signer-workflow
#                   <pin> --source-digest <build_commit> --deny-self-hosted-runners
#                   --cert-oidc-issuer (GitHub Actions) --predicate-type SLSA v1
#                   (+ --source-ref when the lock names one); then the verified
#                   JSON must name: subject sha256 == lock, subject name ==
#                   libfoxcore-<version>-<abi>.so, sourceRepositoryDigest ==
#                   build_commit, run invocation == build_run of the pinned repo.
#   5. only then    atomic rename into jniLibs (0644). Any failure deletes the tmp.
#
# After the APK is built, scripts/stage-fox-core.sh --check-apk <apk> <abi...>
# re-reads every lib/*/libfoxcore.so in the APK and compares bytes to the lock.
#
#   scripts/stage-fox-core.sh arm64-v8a [armeabi-v7a x86_64]
#   scripts/stage-fox-core.sh --check-apk app.apk arm64-v8a [...]
#   scripts/stage-fox-core.sh --print-lock     (resolved lock path + mode)
#   FOX_CORE_LOCK_MODE=release (default)     -> android/fox-core.lock
#   FOX_CORE_LOCK_MODE=ci-artifact           -> android/fox-core.ci-artifact.lock (TEMPORARY)
#   FOX_CORE_LOCK_MODE=dev-api2              -> android/fox-core.dev-api2.lock (M4.6.2, DEBUG-ONLY
#        channel: unreleased Core API 2 rev 2.2/2.3-draft from a named release-core CI run;
#        staged into android/app/src/foxcore-dev-api2/jniLibs, never src/main. NOT attested
#        (PR runs carry no attestation): pinned by sha256+size, the run must be the pinned
#        repo's release-core.yml run on source_commit (FOX_DEV_RUN_JSON or `gh api`), and,
#        when FOX_CORE_SRC names a fox-core clone, tree(source_commit) == build_tree.)
#        FOX_DEV_ARTIFACT_DIR=dir  use dir/<abi>/libfoxcore.so (the run's artifacts, pre-downloaded)
#   FOX_STAGE_SELFTEST=dev scripts/stage-fox-core.sh   # offline negative tests of the dev-api2 mode
#   FOX_CORE_CACHE=dir   use <dir>/<abi>/libfoxcore.so when present (still fully verified)
#   FOX_STAGE_SELFTEST=1 scripts/stage-fox-core.sh   # offline negative tests (stub gh)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)

# ---- pins (NOT taken from the lock: a lock can only match them) ----
PIN_REPO="CHAKCAAD/AETHONE-fox-core"
PIN_SIGNER="CHAKCAAD/AETHONE-fox-core/.github/workflows/release-core.yml"
PIN_CORE_API=2
PIN_CAPS="credential_ack"
DEV_PIN_CAPS="credential_ack session_exchange session_end"
KT_DEV_PIN="$ROOT/android/app/src/foxcore-dev-api2/kotlin/com/chakcaad/aethone/fox/FoxCoreBuildPin.kt"
CI_ARTIFACT_NAME="fox-core-release-candidate"
KT_CORE="$ROOT/android/app/src/main/kotlin/com/chakcaad/aethone/fox/FoxBundledCore.kt"

MODE="${FOX_CORE_LOCK_MODE:-release}"
case "$MODE" in
  release)     DEFAULT_LOCK="$ROOT/android/fox-core.lock";             WANT_LOCK_MODE=release ;;
  ci-artifact) DEFAULT_LOCK="$ROOT/android/fox-core.ci-artifact.lock"; WANT_LOCK_MODE=ci-artifact-temporary ;;
  dev-api2)    DEFAULT_LOCK="$ROOT/android/fox-core.dev-api2.lock"; WANT_LOCK_MODE=dev-api2-debug-only ;;
  *) echo "stage-fox-core: FOX_CORE_LOCK_MODE must be release, ci-artifact or dev-api2 (got $MODE)" >&2; exit 2 ;;
esac
LOCK="${FOX_CORE_LOCK:-$DEFAULT_LOCK}"
if [ "$WANT_LOCK_MODE" = dev-api2-debug-only ]; then
  JL="${FOX_JNILIBS:-$ROOT/android/app/src/foxcore-dev-api2/jniLibs}"
  case "$JL" in */src/main/jniLibs*|*/src/release/*|*/src/profile/*) echo "stage-fox-core: the dev-api2 core never goes into $JL (debug-only directory src/foxcore-dev-api2/jniLibs)" >&2; exit 2 ;; esac
else
  JL="${FOX_JNILIBS:-$ROOT/android/app/src/main/jniLibs}"
fi
GH="${FOX_GH:-gh}"
ALLOW_FILE_URL="${_FOX_ALLOW_FILE_URL:-0}" # selftest only

die() { echo "stage-fox-core: $*" >&2; return 1; }
sha() { sha256sum "$1" | cut -d' ' -f1; }
kv() { awk -F= -v k="$1" '$0 !~ /^[[:space:]]*#/ && $1==k {sub(/^[^=]*=/, ""); print; n++} END{exit n!=1}' "$LOCK"; }
lock_line() { awk -v a="$1" '$1==a && NF==4 {print; f++} END{exit f!=1}' "$LOCK"; }
expected_version() { sed -n 's/.*const val EXPECTED_VERSION = "\([^"]*\)".*/\1/p' "$KT_CORE" | head -1; }
dev_pin_version() { sed -n 's/^ *version = "\([^"]*\)",.*/\1/p' "$KT_DEV_PIN" | head -1; }
dev_pin_source() { sed -n 's/^ *sourceCommit = "\([0-9a-f]*\)",.*/\1/p' "$KT_DEV_PIN" | head -1; }
expected_api() { sed -n 's/.*const val EXPECTED_CORE_API = \([0-9]*\).*/\1/p' "$KT_CORE" | head -1; }

# e_machine of an ELF64/ELF32 little-endian shared object vs the Android ABI
elf_abi_ok() {
  local f="$1" abi="$2" magic cls mach want wcls
  magic="$(od -An -tx1 -N4 "$f" | tr -d ' \n')"
  [ "$magic" = "7f454c46" ] || return 1
  cls="$(od -An -tu1 -j4 -N1 "$f" | tr -d ' ')"
  mach="$(od -An -tu2 -j18 -N2 --endian=little "$f" | tr -d ' ')"
  case "$abi" in arm64-v8a) want=183 wcls=2 ;; armeabi-v7a) want=40 wcls=1 ;; x86_64) want=62 wcls=2 ;; *) return 1 ;; esac
  [ "$cls" = "$wcls" ] && [ "$mach" = "$want" ]
}

LOCK_CHECKED=0
check_lock() {
  [ "$LOCK_CHECKED" = 1 ] && return 0
  [ -f "$LOCK" ] || { die "lock not found: $LOCK"; return 1; }
  local v api caps src bc br repo signer m ev ea
  [ "$(kv lock_format || true)" = 2 ] || { die "lock_format must be 2 ($LOCK)"; return 1; }
  m="$(kv mode || true)"
  [ "$m" = "$WANT_LOCK_MODE" ] || { die "lock mode '$m' != required '$WANT_LOCK_MODE' (a temporary ci-artifact lock never stands in for the release lock)"; return 1; }
  v="$(kv version || true)"; api="$(kv core_api || true)"; caps="$(kv capabilities || true)"
  src="$(kv source_commit || true)"; bc="$(kv build_commit || true)"; br="$(kv build_run || true)"
  repo="$(kv attest_repo || true)"; signer="$(kv attest_signer_workflow || true)"
  ea="$(expected_api)"
  if [ "$WANT_LOCK_MODE" = dev-api2-debug-only ]; then
    ev="$(dev_pin_version)"
    [ -n "$ev" ] && [ "$v" = "$ev" ] || { die "dev lock version '$v' != dev FoxCoreBuildPin version '$ev'"; return 1; }
    [ "$src" = "$(dev_pin_source)" ] || { die "dev lock source_commit '$src' != dev FoxCoreBuildPin sourceCommit"; return 1; }
    [ "$v" != "$(expected_version)" ] || { die "dev lock version equals the RELEASE version: the two channels must never be confusable"; return 1; }
    [[ "$(kv build_tree || true)" =~ ^[0-9a-f]{40}$ ]] || { die "dev lock build_tree must be 40 hex"; return 1; }
  else
    ev="$(expected_version)"
    [ -n "$ev" ] && [ "$v" = "$ev" ] || { die "lock version '$v' != FoxBundledCore.EXPECTED_VERSION '$ev'"; return 1; }
  fi
  [ "$api" = "$PIN_CORE_API" ] && [ "$api" = "$ea" ] || { die "lock core_api '$api' != pinned $PIN_CORE_API / EXPECTED_CORE_API $ea (the core_api-1 PoC is refused)"; return 1; }
  case "$v" in *poc*) die "PoC core version '$v' refused"; return 1 ;; esac
  local want_caps="$PIN_CAPS"; [ "$WANT_LOCK_MODE" = dev-api2-debug-only ] && want_caps="$DEV_PIN_CAPS"
  for c in $want_caps; do grep -q ",$c," <<<",$caps," || { die "lock capabilities '$caps' lack $c"; return 1; }; done
  [[ "$src" =~ ^[0-9a-f]{40}$ ]] || { die "source_commit must be 40 hex"; return 1; }
  [[ "$bc" =~ ^[0-9a-f]{40}$ ]] || { die "build_commit must be 40 hex"; return 1; }
  [[ "$br" =~ ^[1-9][0-9]{0,19}$ ]] || { die "build_run must be a run id"; return 1; }
  [ "$repo" = "$PIN_REPO" ] || { die "attest_repo '$repo' != $PIN_REPO"; return 1; }
  [ "$signer" = "$PIN_SIGNER" ] || { die "attest_signer_workflow '$signer' != $PIN_SIGNER"; return 1; }
  LOCK_VERSION="$v"; LOCK_BUILD_COMMIT="$bc"; LOCK_BUILD_RUN="$br"; LOCK_SOURCE_REF="$(kv attest_source_ref 2>/dev/null || true)"
  LOCK_CHECKED=1
}

url_ok() {
  local abi="$1" url="$2" v="$LOCK_VERSION"
  case "$WANT_LOCK_MODE" in
    release) [ "$url" = "https://github.com/$PIN_REPO/releases/download/v$v/libfoxcore-$v-$abi.so" ] && return 0 ;;
    ci-artifact-temporary) [ "$url" = "ci-artifact:$CI_ARTIFACT_NAME/libfoxcore-$v-$abi.so" ] && return 0 ;;
    dev-api2-debug-only) [ "$url" = "ci-run-artifact:libfoxcore-$abi/libfoxcore.so" ] && return 0 ;;
  esac
  [ "$ALLOW_FILE_URL" = 1 ] && [[ "$url" == file://* ]] && return 0
  return 1
}

fetch() { # abi url size dest
  local abi="$1" url="$2" size="$3" dest="$4" d
  if [ -n "${FOX_CORE_CACHE:-}" ] && [ -f "$FOX_CORE_CACHE/$abi/libfoxcore.so" ]; then
    cp "$FOX_CORE_CACHE/$abi/libfoxcore.so" "$dest"; return 0
  fi
  case "$url" in
    ci-run-artifact:*)
      local an="${url#ci-run-artifact:}"; an="${an%%/*}"
      d="${FOX_DEV_ARTIFACT_DIR:-$ROOT/.fox-core-ci-artifact/$LOCK_BUILD_RUN-dev}"
      if [ -z "${FOX_DEV_ARTIFACT_DIR:-}" ] && [ ! -f "$d/$abi/libfoxcore.so" ]; then
        mkdir -p "$d/$abi.tmp"
        "$GH" run download "$LOCK_BUILD_RUN" -R "$PIN_REPO" -n "$an" -D "$d/$abi.tmp" >&2 || { rm -rf "$d/$abi.tmp"; return 1; }
        rm -rf "$d/$abi"; mv "$d/$abi.tmp" "$d/$abi"
      fi
      [ -f "$d/$abi/libfoxcore.so" ] || return 1
      [ "$(stat -c%s "$d/$abi/libfoxcore.so")" -le $((size + 1)) ] || return 1
      cp "$d/$abi/libfoxcore.so" "$dest" ;;
    ci-artifact:*)
      d="${FOX_CI_ARTIFACT_DIR:-$ROOT/.fox-core-ci-artifact/$LOCK_BUILD_RUN}"
      if [ ! -d "$d" ]; then
        mkdir -p "$d.tmp"
        "$GH" run download "$LOCK_BUILD_RUN" -R "$PIN_REPO" -n "$CI_ARTIFACT_NAME" -D "$d.tmp" >&2 || { rm -rf "$d.tmp"; return 1; }
        mv "$d.tmp" "$d"
      fi
      [ -f "$d/${url##*/}" ] || return 1
      [ "$(stat -c%s "$d/${url##*/}")" -le $((size + 1)) ] || return 1
      cp "$d/${url##*/}" "$dest" ;;
    *) curl -fsSL --proto '=https,file' --max-filesize $((size + 1)) --retry 3 --retry-delay 2 -o "$dest" "$url" ;;
  esac
}

attest_ok() { # file abi want_sha
  local f="$1" abi="$2" want="$3" out args
  args=(attestation verify "$f" --repo "$PIN_REPO" --signer-workflow "$PIN_SIGNER"
        --source-digest "$LOCK_BUILD_COMMIT" --deny-self-hosted-runners
        --cert-oidc-issuer https://token.actions.githubusercontent.com
        --predicate-type https://slsa.dev/provenance/v1 --format json)
  [ -n "$LOCK_SOURCE_REF" ] && args+=(--source-ref "$LOCK_SOURCE_REF")
  out="$("$GH" "${args[@]}" 2>/dev/null)" || { echo "stage-fox-core: $abi: gh attestation verify FAILED (no valid attestation for these bytes from $PIN_SIGNER @ $LOCK_BUILD_COMMIT)" >&2; return 1; }
  # belt and braces over gh's own policy: the verified statement names these bytes,
  # this file name (version + ABI), this build commit and this run of the pinned repo.
  echo "$out" | jq -e --arg sha "$want" --arg name "libfoxcore-$LOCK_VERSION-$abi.so" --arg bc "$LOCK_BUILD_COMMIT" \
      --arg run "https://github.com/$PIN_REPO/actions/runs/$LOCK_BUILD_RUN/" '
    type == "array" and length >= 1 and
    any(.[]; .verificationResult as $r |
      any($r.statement.subject[]; .digest.sha256 == $sha and .name == $name) and
      ($r.signature.certificate.sourceRepositoryDigest == $bc) and
      (($r.signature.certificate.runInvocationURI // "") | startswith($run)))' >/dev/null \
    || { echo "stage-fox-core: $abi: attestation verified but does not name sha256=$want name=libfoxcore-$LOCK_VERSION-$abi.so build_commit=$LOCK_BUILD_COMMIT run=$LOCK_BUILD_RUN" >&2; return 1; }
  echo "attested $abi: $PIN_SIGNER @ $LOCK_BUILD_COMMIT run $LOCK_BUILD_RUN"
}

# M4.6.2 dev-api2 provenance (no attestation exists for a PR run): the run named by
# the lock is the pinned repo's release-core.yml, finished green, on source_commit;
# optionally tree(source_commit) == build_tree in a local fox-core clone.
DEV_PROV_DONE=0
dev_provenance_ok() {
  [ "$DEV_PROV_DONE" = 1 ] && return 0
  local j src tree
  src="$(kv source_commit)"; tree="$(kv build_tree)"
  if [ -n "${FOX_DEV_RUN_JSON:-}" ]; then j="$(cat "$FOX_DEV_RUN_JSON")" || { die "FOX_DEV_RUN_JSON unreadable"; return 1; }
  else j="$("$GH" api "repos/$PIN_REPO/actions/runs/$LOCK_BUILD_RUN" 2>/dev/null)" || { die "cannot read run $LOCK_BUILD_RUN of $PIN_REPO"; return 1; }; fi
  echo "$j" | jq -e --arg id "$LOCK_BUILD_RUN" --arg src "$src" --arg repo "$PIN_REPO" '(.data // .) as $r |
      ($r.id|tostring) == $id and $r.head_sha == $src and $r.status == "completed" and $r.conclusion == "success" and
      $r.path == ".github/workflows/release-core.yml" and $r.repository.full_name == $repo' >/dev/null \
    || { die "run $LOCK_BUILD_RUN is not a green $PIN_REPO release-core.yml run on source_commit $src"; return 1; }
  if [ -n "${FOX_CORE_SRC:-}" ]; then
    [ "$(git -C "$FOX_CORE_SRC" rev-parse "$src^{tree}" 2>/dev/null)" = "$tree" ] || { die "tree($src) in $FOX_CORE_SRC != build_tree $tree"; return 1; }
    echo "dev provenance: tree($src) = build_tree $tree"
  fi
  echo "dev provenance: run $LOCK_BUILD_RUN = green release-core.yml on $src (NOT attested; sha256-pinned, debug-only)"
  DEV_PROV_DONE=1
}

stage_one() {
  local abi="$1" line want size url tmp got
  check_lock || return 1
  line="$(lock_line "$abi")" || { die "ABI $abi not in $(basename "$LOCK") (or listed twice)"; return 1; }
  read -r _ want size url <<<"$line"
  [[ "$want" =~ ^[0-9a-f]{64}$ && "$size" =~ ^[1-9][0-9]*$ ]] || { die "malformed lock line for $abi"; return 1; }
  url_ok "$abi" "$url" || { die "url not allowed for $abi in mode $WANT_LOCK_MODE: $url"; return 1; }
  mkdir -p "$JL/$abi"
  rm -f "$JL/$abi/libfoxcore.so"   # never leave an older core behind on failure
  tmp="$(mktemp "$JL/$abi/.libfoxcore.XXXXXX")"
  fetch "$abi" "$url" "$size" "$tmp" || { rm -f "$tmp"; die "fetch failed for $abi"; return 1; }
  got="$(stat -c%s "$tmp")"
  [ "$got" = "$size" ] || { rm -f "$tmp"; die "$abi size $got != $size"; return 1; }
  got="$(sha "$tmp")"
  [ "$got" = "$want" ] || { rm -f "$tmp"; die "$abi sha256 $got != $want"; return 1; }
  elf_abi_ok "$tmp" "$abi" || { rm -f "$tmp"; die "$abi: ELF class/e_machine does not match the ABI"; return 1; }
  if [ "$WANT_LOCK_MODE" = dev-api2-debug-only ]; then
    dev_provenance_ok || { rm -f "$tmp"; return 1; }
  else
    attest_ok "$tmp" "$abi" "$want" || { rm -f "$tmp"; return 1; }
  fi
  chmod 0644 "$tmp"
  mv -f "$tmp" "$JL/$abi/libfoxcore.so"
  echo "staged $abi/libfoxcore.so  $size bytes  sha256 $want  version $LOCK_VERSION  lock-mode $WANT_LOCK_MODE"
}

# Post-build: every libfoxcore.so in the APK is the lock's bytes for its ABI,
# exactly the expected ABIs carry one, nothing else is named libfoxcore*.
check_apk() {
  local apk="$1"; shift
  check_lock || return 1
  local list want size got abi n=0
  list="$(unzip -Z1 "$apk")" || { die "cannot list $apk"; return 1; }
  for p in $(grep -E '(^|/)libfoxcore[^/]*$' <<<"$list" || true); do
    abi="$(echo "$p" | sed -n 's#^lib/\([^/]*\)/libfoxcore\.so$#\1#p')"
    [ -n "$abi" ] || { die "unexpected Fox core entry in APK: $p"; return 1; }
    grep -q " $abi " <<<" $* " || { die "APK carries a Fox core for ABI $abi that was not staged ($*)"; return 1; }
    read -r _ want size _ <<<"$(lock_line "$abi")" || { die "APK ABI $abi not in lock"; return 1; }
    got="$(unzip -p "$apk" "$p" | sha256sum | cut -c1-64)"
    [ "$got" = "$want" ] || { die "APK $p sha256 $got != lock $want"; return 1; }
    got="$(unzip -p "$apk" "$p" | wc -c)"
    [ "$got" = "$size" ] || { die "APK $p size $got != lock $size"; return 1; }
    echo "apk fox core $abi: sha256 $want size $size (= $(basename "$LOCK"), $WANT_LOCK_MODE)"
    n=$((n + 1))
  done
  # here-strings, never `echo | grep -q` under pipefail (grep -q exits early -> SIGPIPE -> false)
  for abi in "$@"; do grep -qx "lib/$abi/libfoxcore.so" <<<"$list" || { die "lib/$abi/libfoxcore.so missing from the APK"; return 1; }; done
  [ "$n" = "$#" ] || { die "APK has $n Fox cores, expected $#"; return 1; }
}

selftest() {
  local pass=0 failn=0
  T="$(mktemp -d)"; _FOX_SELFTEST_DIR="$T"; trap 'rm -rf "$_FOX_SELFTEST_DIR"' EXIT
  # synthetic "cores": minimal ELF headers with the right class/e_machine + payload
  mkelf() { # out class machine payload
    python3 - "$1" "$2" "$3" "$4" <<'PY'
import sys, struct
out, cls, mach, payload = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4].encode()
h = b"\x7fELF" + bytes([cls, 1, 1]) + b"\0" * 9 + struct.pack("<HH", 3, mach)
open(out, "wb").write(h + b"\0" * 44 + payload)
PY
  }
  mkelf "$T/arm64.so" 2 183 good-arm64; mkelf "$T/x86.so" 2 62 good-x86; mkelf "$T/v7a.so" 1 40 good-v7a
  mkelf "$T/evil.so" 2 183 evil-arm64; mkelf "$T/x86-as-arm.so" 2 62 good-arm64; mkelf "$T/x86b.so" 2 62 x86-b
  BC=1111111111111111111111111111111111111111; SRC=2222222222222222222222222222222222222222; RUN=123456789
  # stub gh: "attested" = digest listed in $T/attested (one "sha name" per line); records its argv
  cat > "$T/gh" <<STUB
#!/bin/bash
echo "\$*" >> "$T/gh.argv"
[ "\$1 \$2" = "attestation verify" ] || exit 9
f="\$3"; shift 3
want_repo="$PIN_REPO"; want_signer="$PIN_SIGNER"; repo=; signer=; sd=; deny=0
while [ \$# -gt 0 ]; do case "\$1" in --repo) repo=\$2; shift;; --signer-workflow) signer=\$2; shift;; --source-digest) sd=\$2; shift;; --deny-self-hosted-runners) deny=1;; esac; shift; done
[ "\$repo" = "\$want_repo" ] && [ "\$signer" = "\$want_signer" ] && [ "\$deny" = 1 ] && [ -n "\$sd" ] || exit 3
s=\$(sha256sum "\$f" | cut -d' ' -f1)
line=\$(grep "^\$s " "$T/attested") || exit 1
name=\${line#* }; bc=\$(cat "$T/attest-bc"); run=\$(cat "$T/attest-run")
[ "\$sd" = "\$bc" ] || exit 1
printf '[{"verificationResult":{"statement":{"subject":[{"name":"%s","digest":{"sha256":"%s"}}]},"signature":{"certificate":{"sourceRepositoryDigest":"%s","runInvocationURI":"https://github.com/$PIN_REPO/actions/runs/%s/attempts/1"}}}}]\n' "\$name" "\$s" "\$bc" "\$run"
STUB
  chmod +x "$T/gh"; echo "$BC" > "$T/attest-bc"; echo "$RUN" > "$T/attest-run"
  local V; V="$(expected_version)"
  {
    echo "$(sha "$T/arm64.so") libfoxcore-$V-arm64-v8a.so"
    echo "$(sha "$T/x86.so") libfoxcore-$V-x86_64.so"
    echo "$(sha "$T/v7a.so") libfoxcore-$V-armeabi-v7a.so"
    echo "$(sha "$T/x86-as-arm.so") libfoxcore-$V-x86_64.so"
    echo "$(sha "$T/x86b.so") libfoxcore-$V-arm64-v8a.so"
  } > "$T/attested"
  writelock() { # file mode version api caps [abi-lines...]
    local f="$1" m="$2" v="$3" a="$4" c="$5"; shift 5
    { echo "lock_format=2"; echo "mode=$m"; echo "version=$v"; echo "core_api=$a"; echo "capabilities=$c"
      echo "source_commit=$SRC"; echo "build_commit=$BC"; echo "build_run=$RUN"
      echo "attest_repo=$PIN_REPO"; echo "attest_signer_workflow=$PIN_SIGNER"; printf '%s\n' "$@"; } > "$f"
  }
  line() { echo "$1 $(sha "$2") $(stat -c%s "$2") file://$2"; }
  ok()  { if ( "$@" ) >"$T/out" 2>&1; then pass=$((pass+1)); echo "ok   $*"; else failn=$((failn+1)); echo "FAIL $*"; sed 's/^/     /' "$T/out"; fi; }
  bad() { if ( "$@" ) >"$T/out" 2>&1; then failn=$((failn+1)); echo "FAIL (accepted) $*"; else pass=$((pass+1)); echo "ok   refused: $* -> $(tail -1 "$T/out")"; fi; }
  run_stage() { # lock abi [cache]
    LOCK="$1" JL="$T/jl" GH="$T/gh" ALLOW_FILE_URL=1 LOCK_CHECKED=0 FOX_CORE_CACHE="${3:-}" stage_one "$2"
  }
  run_rel_stage() { # lock abi : release-mode url rules (no file:// allowance)
    LOCK="$1" JL="$T/jl" GH="$T/gh" ALLOW_FILE_URL=0 LOCK_CHECKED=0 FOX_CORE_CACHE="$T/cache" stage_one "$2"
  }
  WANT_LOCK_MODE=release
  writelock "$T/good.lock" release "$V" 2 credential_ack "$(line arm64-v8a "$T/arm64.so")" "$(line x86_64 "$T/x86.so")" "$(line armeabi-v7a "$T/v7a.so")"
  ok  run_stage "$T/good.lock" arm64-v8a
  ok  test "$(sha "$T/jl/arm64-v8a/libfoxcore.so")" = "$(sha "$T/arm64.so")"
  ok  run_stage "$T/good.lock" x86_64
  ok  run_stage "$T/good.lock" armeabi-v7a
  ok  grep -q -- "--source-digest $BC" "$T/gh.argv"
  # N1 wrong hash: lock pins arm64 bytes, the url serves other bytes
  writelock "$T/n1.lock" release "$V" 2 credential_ack "arm64-v8a $(sha "$T/arm64.so") $(stat -c%s "$T/evil.so") file://$T/evil.so"
  bad run_stage "$T/n1.lock" arm64-v8a
  ok  test ! -e "$T/jl/arm64-v8a/libfoxcore.so"                 # the earlier good core was removed, nothing unverified left
  # N1b wrong size
  writelock "$T/n1b.lock" release "$V" 2 credential_ack "arm64-v8a $(sha "$T/arm64.so") $(( $(stat -c%s "$T/arm64.so") + 1 )) file://$T/arm64.so"
  bad run_stage "$T/n1b.lock" arm64-v8a
  # N2 wrong version (lock != FoxBundledCore.EXPECTED_VERSION)
  writelock "$T/n2.lock" release "0.2.0-guardian.0" 2 credential_ack "$(line arm64-v8a "$T/arm64.so")"
  bad run_stage "$T/n2.lock" arm64-v8a
  # N3 wrong ABI: x86_64 ELF bytes (attested as x86_64) on the arm64-v8a line
  writelock "$T/n3.lock" release "$V" 2 credential_ack "$(line arm64-v8a "$T/x86-as-arm.so")"
  bad run_stage "$T/n3.lock" arm64-v8a
  # N3b right ELF machine for x86_64, but the attestation names them as the arm64-v8a file
  writelock "$T/n3b.lock" release "$V" 2 credential_ack "$(line x86_64 "$T/x86b.so")"
  bad run_stage "$T/n3b.lock" x86_64
  # N3c ABI absent from the lock
  bad run_stage "$T/good.lock" riscv64
  # N4 the core_api-1 PoC lock (old format, old version, api 1, no capability)
  { echo "version=0.1.0-poc"; echo "core_api=1"; echo "source_commit=a2be007b446997dbf1cf4416621a1c2f1e2969b1"; line arm64-v8a "$T/arm64.so"; } > "$T/n4.lock"
  bad run_stage "$T/n4.lock" arm64-v8a
  writelock "$T/n4b.lock" release "$V" 1 credential_ack "$(line arm64-v8a "$T/arm64.so")"
  bad run_stage "$T/n4b.lock" arm64-v8a
  writelock "$T/n4c.lock" release "$V" 2 "" "$(line arm64-v8a "$T/arm64.so")"
  bad run_stage "$T/n4c.lock" arm64-v8a
  writelock "$T/n4d.lock" release "0.1.0-poc" 2 credential_ack "$(line arm64-v8a "$T/arm64.so")"
  bad run_stage "$T/n4d.lock" arm64-v8a
  # N5 missing attestation: correct bytes per lock, but nothing attests them
  mkelf "$T/unattested.so" 2 183 unattested-arm64
  writelock "$T/n5.lock" release "$V" 2 credential_ack "$(line arm64-v8a "$T/unattested.so")"
  bad run_stage "$T/n5.lock" arm64-v8a
  # N5b attestation from another build commit
  sed "s/^build_commit=.*/build_commit=3333333333333333333333333333333333333333/" "$T/good.lock" > "$T/n5b.lock"
  bad run_stage "$T/n5b.lock" arm64-v8a
  # N5c attestation pins weakened in the lock (other repo / other signer workflow)
  sed "s#^attest_repo=.*#attest_repo=evil/AETHONE-fox-core#" "$T/good.lock" > "$T/n5c.lock"; bad run_stage "$T/n5c.lock" arm64-v8a
  sed "s#^attest_signer_workflow=.*#attest_signer_workflow=$PIN_REPO/.github/workflows/other.yml#" "$T/good.lock" > "$T/n5d.lock"; bad run_stage "$T/n5d.lock" arm64-v8a
  # N5e attested under the right repo but a different run id than the lock
  echo 987654321 > "$T/attest-run"; bad run_stage "$T/good.lock" arm64-v8a; echo "$RUN" > "$T/attest-run"
  # N6 a TEMPORARY ci-artifact lock is never accepted as the release lock (and vice versa)
  writelock "$T/n6.lock" ci-artifact-temporary "$V" 2 credential_ack "$(line arm64-v8a "$T/arm64.so")"
  bad run_stage "$T/n6.lock" arm64-v8a
  WANT_LOCK_MODE=ci-artifact-temporary; bad run_stage "$T/good.lock" arm64-v8a; WANT_LOCK_MODE=release
  # N7 release-mode url rules: off-repo url, wrong tag, wrong file name
  mkdir -p "$T/cache/arm64-v8a"; cp "$T/arm64.so" "$T/cache/arm64-v8a/libfoxcore.so"
  writelock "$T/n7.lock" release "$V" 2 credential_ack "arm64-v8a $(sha "$T/arm64.so") $(stat -c%s "$T/arm64.so") https://evil.example/libfoxcore-$V-arm64-v8a.so"
  bad run_rel_stage "$T/n7.lock" arm64-v8a
  writelock "$T/n7b.lock" release "$V" 2 credential_ack "arm64-v8a $(sha "$T/arm64.so") $(stat -c%s "$T/arm64.so") https://github.com/$PIN_REPO/releases/download/v0.1.0-poc.2/libfoxcore-$V-arm64-v8a.so"
  bad run_rel_stage "$T/n7b.lock" arm64-v8a
  writelock "$T/n7c.lock" release "$V" 2 credential_ack "arm64-v8a $(sha "$T/arm64.so") $(stat -c%s "$T/arm64.so") https://github.com/$PIN_REPO/releases/download/v$V/libfoxcore-$V-arm64-v8a.so"
  ok  run_rel_stage "$T/n7c.lock" arm64-v8a                    # exact release url form (bytes from the verified cache)
  # N8 cache is still verified
  cp "$T/evil.so" "$T/cache/arm64-v8a/libfoxcore.so"; bad run_rel_stage "$T/n7c.lock" arm64-v8a
  ok  test -z "$(find "$T/jl" -name '.libfoxcore.*')"
  # N9 post-build APK check
  mkdir -p "$T/apk/lib/arm64-v8a" "$T/apk/lib/x86_64"
  cp "$T/arm64.so" "$T/apk/lib/arm64-v8a/libfoxcore.so"; (cd "$T/apk" && zip -q -r "$T/good.apk" lib)
  apk() { LOCK="$T/good.lock" LOCK_CHECKED=0 check_apk "$@"; }
  ok  apk "$T/good.apk" arm64-v8a
  # a real APK lists thousands of entries: no SIGPIPE false negative (CI run 52247976034)
  mkdir -p "$T/apkbig/lib/arm64-v8a" "$T/apkbig/assets"; cp "$T/arm64.so" "$T/apkbig/lib/arm64-v8a/libfoxcore.so"
  for i in $(seq 1 4000); do : > "$T/apkbig/assets/f$i"; done; (cd "$T/apkbig" && zip -q -r "$T/big.apk" lib assets)
  ok  apk "$T/big.apk" arm64-v8a
  cp "$T/evil.so" "$T/apk/lib/arm64-v8a/libfoxcore.so"; (cd "$T/apk" && zip -q -r "$T/evil.apk" lib)
  bad apk "$T/evil.apk" arm64-v8a                               # wrong bytes in the APK
  cp "$T/arm64.so" "$T/apk/lib/arm64-v8a/libfoxcore.so"; cp "$T/x86.so" "$T/apk/lib/x86_64/libfoxcore.so"; (cd "$T/apk" && zip -q -r "$T/extra.apk" lib)
  bad apk "$T/extra.apk" arm64-v8a                              # an unstaged ABI's core in the APK
  ok  apk "$T/extra.apk" arm64-v8a x86_64
  bad apk "$T/good.apk" arm64-v8a x86_64                        # a staged ABI missing from the APK
  mkdir -p "$T/apk2/lib/arm64-v8a"; cp "$T/arm64.so" "$T/apk2/lib/arm64-v8a/libfoxcore.so"; cp "$T/arm64.so" "$T/apk2/lib/arm64-v8a/libfoxcore-poc.so"
  (cd "$T/apk2" && zip -q -r "$T/poc.apk" lib)
  bad apk "$T/poc.apk" arm64-v8a                                # any other libfoxcore* entry
  echo "SELFTEST: $pass passed, $failn failed"
  [ "$failn" = 0 ]
}

selftest_dev() {
  local pass=0 failn=0
  T="$(mktemp -d)"; _FOX_SELFTEST_DIR="$T"; trap 'rm -rf "$_FOX_SELFTEST_DIR"' EXIT
  mkelf() { python3 - "$1" "$2" "$3" "$4" <<'PY'
import sys, struct
out, cls, mach, payload = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4].encode()
open(out, "wb").write(b"\x7fELF" + bytes([cls, 1, 1]) + b"\0" * 9 + struct.pack("<HH", 3, mach) + b"\0" * 44 + payload)
PY
  }
  ok()  { if ( "$@" ) >"$T/out" 2>&1; then pass=$((pass+1)); echo "ok   $*"; else failn=$((failn+1)); echo "FAIL $*"; sed 's/^/     /' "$T/out"; fi; }
  bad() { if ( "$@" ) >"$T/out" 2>&1; then failn=$((failn+1)); echo "FAIL (accepted) $*"; else pass=$((pass+1)); echo "ok   refused: $* -> $(tail -1 "$T/out")"; fi; }
  local V SRC; V="$(dev_pin_version)"; SRC="$(dev_pin_source)"
  mkdir -p "$T/art/arm64-v8a" "$T/art/x86_64" "$T/art/armeabi-v7a"
  mkelf "$T/art/arm64-v8a/libfoxcore.so" 2 183 dev-arm64; mkelf "$T/art/x86_64/libfoxcore.so" 2 62 dev-x86; mkelf "$T/art/armeabi-v7a/libfoxcore.so" 1 40 dev-v7a
  mkelf "$T/evil.so" 2 183 evil
  BT=4444444444444444444444444444444444444444
  wl() { # file mode version caps src [abi lines]
    local f="$1" m="$2" v="$3" c="$4" s="$5"; shift 5
    { echo lock_format=2; echo "mode=$m"; echo "version=$v"; echo core_api=2; echo "capabilities=$c"; echo "source_commit=$s"
      echo build_commit=5555555555555555555555555555555555555555; echo "build_tree=$BT"; echo build_run=52690545443
      echo "attest_repo=$PIN_REPO"; echo "attest_signer_workflow=$PIN_SIGNER"; printf '%s\n' "$@"; } > "$f"; }
  ln_() { echo "$1 $(sha "$T/art/$1/libfoxcore.so") $(stat -c%s "$T/art/$1/libfoxcore.so") ci-run-artifact:libfoxcore-$1/libfoxcore.so"; }
  CAPS=credential_ack,session_exchange,session_end
  run_json() { printf '{"id":52690545443,"head_sha":"%s","status":"completed","conclusion":"%s","path":"%s","repository":{"full_name":"%s"}}' "$1" "$2" "$3" "$4" > "$T/run.json"; }
  run_json "$SRC" success .github/workflows/release-core.yml "$PIN_REPO"
  st() { LOCK="$1" JL="$T/jl" WANT_LOCK_MODE=dev-api2-debug-only LOCK_CHECKED=0 DEV_PROV_DONE=0 FOX_DEV_ARTIFACT_DIR="$T/art" FOX_DEV_RUN_JSON="$T/run.json" stage_one "$2"; }
  wl "$T/good.lock" dev-api2-debug-only "$V" "$CAPS" "$SRC" "$(ln_ arm64-v8a)" "$(ln_ x86_64)" "$(ln_ armeabi-v7a)"
  ok  st "$T/good.lock" arm64-v8a
  ok  st "$T/good.lock" x86_64
  ok  st "$T/good.lock" armeabi-v7a
  # D1 wrong bytes in the artifact
  cp "$T/art/arm64-v8a/libfoxcore.so" "$T/keep.so"; cp "$T/evil.so" "$T/art/arm64-v8a/libfoxcore.so"
  bad st "$T/good.lock" arm64-v8a
  ok  test ! -e "$T/jl/arm64-v8a/libfoxcore.so"
  cp "$T/keep.so" "$T/art/arm64-v8a/libfoxcore.so"
  # D2 the release lock mode never accepts a dev lock, and the dev mode never accepts a release-mode lock
  wl "$T/d2.lock" release "$V" "$CAPS" "$SRC" "$(ln_ arm64-v8a)"; bad st "$T/d2.lock" arm64-v8a
  ( WANT_LOCK_MODE=release; LOCK="$T/good.lock"; LOCK_CHECKED=0; check_lock ) >/dev/null 2>&1 && { failn=$((failn+1)); echo "FAIL release mode accepted the dev lock"; } || { pass=$((pass+1)); echo "ok   refused: release mode with the dev lock"; }
  # D3 dev lock claiming the RELEASE version (channels confusable) / other version than the dev pin
  wl "$T/d3.lock" dev-api2-debug-only "$(expected_version)" "$CAPS" "$SRC" "$(ln_ arm64-v8a)"; bad st "$T/d3.lock" arm64-v8a
  wl "$T/d3b.lock" dev-api2-debug-only "0.0.0-ci.14" "$CAPS" "$SRC" "$(ln_ arm64-v8a)"; bad st "$T/d3b.lock" arm64-v8a
  # D4 capabilities without the sign-in pair
  wl "$T/d4.lock" dev-api2-debug-only "$V" credential_ack "$SRC" "$(ln_ arm64-v8a)"; bad st "$T/d4.lock" arm64-v8a
  # D5 source commit other than the dev pin's
  wl "$T/d5.lock" dev-api2-debug-only "$V" "$CAPS" 6666666666666666666666666666666666666666 "$(ln_ arm64-v8a)"; bad st "$T/d5.lock" arm64-v8a
  # D6 provenance: run on another commit / failed run / other workflow / other repo
  run_json 7777777777777777777777777777777777777777 success .github/workflows/release-core.yml "$PIN_REPO"; bad st "$T/good.lock" arm64-v8a
  run_json "$SRC" failure .github/workflows/release-core.yml "$PIN_REPO"; bad st "$T/good.lock" arm64-v8a
  run_json "$SRC" success .github/workflows/other.yml "$PIN_REPO"; bad st "$T/good.lock" arm64-v8a
  run_json "$SRC" success .github/workflows/release-core.yml evil/AETHONE-fox-core; bad st "$T/good.lock" arm64-v8a
  run_json "$SRC" success .github/workflows/release-core.yml "$PIN_REPO"
  # D7 url form: a release asset url / another artifact name in a dev lock
  wl "$T/d7.lock" dev-api2-debug-only "$V" "$CAPS" "$SRC" "arm64-v8a $(sha "$T/keep.so") $(stat -c%s "$T/keep.so") https://github.com/$PIN_REPO/releases/download/v$V/libfoxcore-$V-arm64-v8a.so"; bad st "$T/d7.lock" arm64-v8a
  wl "$T/d7b.lock" dev-api2-debug-only "$V" "$CAPS" "$SRC" "arm64-v8a $(sha "$T/keep.so") $(stat -c%s "$T/keep.so") ci-run-artifact:libfoxcore-x86_64/libfoxcore.so"; bad st "$T/d7b.lock" arm64-v8a
  # D8 wrong ELF machine for the ABI line
  wl "$T/d8.lock" dev-api2-debug-only "$V" "$CAPS" "$SRC" "arm64-v8a $(sha "$T/art/x86_64/libfoxcore.so") $(stat -c%s "$T/art/x86_64/libfoxcore.so") ci-run-artifact:libfoxcore-arm64-v8a/libfoxcore.so"
  cp "$T/art/x86_64/libfoxcore.so" "$T/art/arm64-v8a/libfoxcore.so"; bad st "$T/d8.lock" arm64-v8a; cp "$T/keep.so" "$T/art/arm64-v8a/libfoxcore.so"
  # D9 the dev core can never be staged into src/main/jniLibs
  bad env FOX_CORE_LOCK_MODE=dev-api2 FOX_JNILIBS="$ROOT/android/app/src/main/jniLibs" FOX_CORE_LOCK="$T/good.lock" bash "$0" --print-lock
  # D10 APK check in dev mode: dev bytes pass; release-channel bytes (any other) fail
  mkdir -p "$T/apk/lib/arm64-v8a"; cp "$T/keep.so" "$T/apk/lib/arm64-v8a/libfoxcore.so"; (cd "$T/apk" && zip -q -r "$T/dev.apk" lib)
  ( LOCK="$T/good.lock" WANT_LOCK_MODE=dev-api2-debug-only LOCK_CHECKED=0 check_apk "$T/dev.apk" arm64-v8a ) >"$T/out" 2>&1 && { pass=$((pass+1)); echo "ok   dev apk = dev lock"; } || { failn=$((failn+1)); echo "FAIL dev apk"; cat "$T/out"; }
  cp "$T/evil.so" "$T/apk/lib/arm64-v8a/libfoxcore.so"; (cd "$T/apk" && zip -q -r "$T/rel.apk" lib)
  ( LOCK="$T/good.lock" WANT_LOCK_MODE=dev-api2-debug-only LOCK_CHECKED=0 check_apk "$T/rel.apk" arm64-v8a ) >"$T/out" 2>&1 && { failn=$((failn+1)); echo "FAIL (accepted) other core in a dev apk"; } || { pass=$((pass+1)); echo "ok   refused: other core in a dev apk -> $(tail -1 "$T/out")"; }
  echo "DEV SELFTEST: $pass passed, $failn failed"
  [ "$failn" = 0 ]
}

if [ "${FOX_STAGE_SELFTEST:-}" = 1 ]; then selftest; exit $?; fi
if [ "${FOX_STAGE_SELFTEST:-}" = dev ]; then selftest_dev; exit $?; fi

case "${1:-}" in
  --print-lock) check_lock; echo "lock=$LOCK mode=$WANT_LOCK_MODE version=$LOCK_VERSION build_commit=$LOCK_BUILD_COMMIT build_run=$LOCK_BUILD_RUN"; exit 0 ;;
  --check-apk) shift; [ $# -ge 2 ] || { echo "usage: $0 --check-apk <apk> <abi>..." >&2; exit 2; }; a="$1"; shift; check_apk "$a" "$@"; exit $? ;;
esac
[ $# -ge 1 ] || { echo "usage: $0 <abi> [<abi>...]" >&2; exit 2; }
if [ "$WANT_LOCK_MODE" = dev-api2-debug-only ]; then
  echo "::warning::stage-fox-core: DEBUG-ONLY dev-api2 channel ($LOCK): unreleased Core API 2 core from CI run $(kv build_run || echo '?') into $JL — never a release input" >&2
fi
if [ "$WANT_LOCK_MODE" = ci-artifact-temporary ]; then
  echo "::warning::stage-fox-core: TEMPORARY test lock ($LOCK): the Fox core comes from a CI artifact of run $(kv build_run || echo '?'), not from a release" >&2
fi
for a in "$@"; do stage_one "$a"; done
