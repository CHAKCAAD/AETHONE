#!/bin/bash
# Stage the bundled Fox core (M3) into android/app/src/main/jniLibs/<abi>/libfoxcore.so
# from the sha256-pinned android/fox-core.lock. Fail-closed: a missing ABI, a
# download error, a wrong size or a wrong sha256 aborts the build; nothing
# unverified is ever left in jniLibs.
#
#   scripts/stage-fox-core.sh arm64-v8a [armeabi-v7a x86_64]
#   FOX_CORE_CACHE=dir   use <dir>/<abi>/libfoxcore.so when present (still hash-checked)
#   FOX_STAGE_SELFTEST=1 scripts/stage-fox-core.sh   # offline self-test, no network
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
LOCK="${FOX_CORE_LOCK:-$ROOT/android/fox-core.lock}"
JL="${FOX_JNILIBS:-$ROOT/android/app/src/main/jniLibs}"

lock_line() { awk -v a="$1" '$1==a && NF==4 {print; f=1} END{exit !f}' "$LOCK"; }
sha() { sha256sum "$1" | cut -d' ' -f1; }

stage_one() {
  local abi="$1" line want size url tmp got
  line="$(lock_line "$abi")" || { echo "stage-fox-core: ABI $abi not in $(basename "$LOCK")" >&2; return 1; }
  read -r _ want size url <<<"$line"
  [[ "$want" =~ ^[0-9a-f]{64}$ && "$size" =~ ^[1-9][0-9]*$ ]] || { echo "stage-fox-core: malformed lock line for $abi" >&2; return 1; }
  case "$url" in https://github.com/CHAKCAAD/AETHONE-fox-core/releases/download/*|file://*) ;; *) echo "stage-fox-core: url not allowed: $url" >&2; return 1 ;; esac
  mkdir -p "$JL/$abi"
  tmp="$(mktemp "$JL/$abi/.libfoxcore.XXXXXX")"
  if [ -n "${FOX_CORE_CACHE:-}" ] && [ -f "$FOX_CORE_CACHE/$abi/libfoxcore.so" ]; then
    cp "$FOX_CORE_CACHE/$abi/libfoxcore.so" "$tmp"
  else
    curl -fsSL --proto '=https,file' --max-filesize $((size + 1)) --retry 3 --retry-delay 2 -o "$tmp" "$url" \
      || { rm -f "$tmp"; echo "stage-fox-core: download failed for $abi" >&2; return 1; }
  fi
  got="$(stat -c%s "$tmp")"
  [ "$got" = "$size" ] || { rm -f "$tmp"; echo "stage-fox-core: $abi size $got != $size" >&2; return 1; }
  got="$(sha "$tmp")"
  [ "$got" = "$want" ] || { rm -f "$tmp"; echo "stage-fox-core: $abi sha256 $got != $want" >&2; return 1; }
  chmod 0644 "$tmp"
  mv -f "$tmp" "$JL/$abi/libfoxcore.so"
  echo "staged $abi/libfoxcore.so  $size bytes  sha256 $want"
}

if [ "${FOX_STAGE_SELFTEST:-}" = 1 ]; then
  T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
  printf 'good-core-bytes' > "$T/good.so"; printf 'evil-core-bytes' > "$T/evil.so"
  G="$(sha "$T/good.so")"; S="$(stat -c%s "$T/good.so")"
  {
    echo "version=0.1.0-poc"
    echo "arm64-v8a $G $S file://$T/good.so"
    echo "x86_64 $G $S file://$T/evil.so"
    echo "armeabi-v7a $G $((S + 1)) file://$T/good.so"
    echo "riscv64 $G $S https://evil.example/libfoxcore.so"
  } > "$T/lock"
  pass=0; failn=0
  ok()  { if "$@" >/dev/null 2>&1; then pass=$((pass+1)); echo "ok   $*"; else failn=$((failn+1)); echo "FAIL $*"; fi; }
  bad() { if "$@" >/dev/null 2>&1; then failn=$((failn+1)); echo "FAIL (accepted) $*"; else pass=$((pass+1)); echo "ok   refused: $*"; fi; }
  export FOX_CORE_LOCK="$T/lock" FOX_JNILIBS="$T/jl"; LOCK="$T/lock"; JL="$T/jl"
  ok  stage_one arm64-v8a
  ok  test "$(sha "$T/jl/arm64-v8a/libfoxcore.so")" = "$G"
  bad stage_one x86_64                         # wrong bytes behind a pinned hash
  ok  test ! -e "$T/jl/x86_64/libfoxcore.so"   # nothing unverified left behind
  bad stage_one armeabi-v7a                    # wrong size
  bad stage_one riscv64                        # url outside the allow-list
  bad stage_one mips                           # ABI not in the lock
  ok  test -z "$(find "$T/jl" -name '.libfoxcore.*')"
  mkdir -p "$T/cache/x86_64"; cp "$T/good.so" "$T/cache/x86_64/libfoxcore.so"
  FOX_CORE_CACHE="$T/cache"; export FOX_CORE_CACHE
  ok  stage_one x86_64                         # cache is still hash-checked
  cp "$T/evil.so" "$T/cache/x86_64/libfoxcore.so"; rm -f "$T/jl/x86_64/libfoxcore.so"
  bad stage_one x86_64
  unset FOX_CORE_CACHE
  echo "SELFTEST: $pass passed, $failn failed"; [ "$failn" = 0 ]; exit $?
fi

[ $# -ge 1 ] || { echo "usage: $0 <abi> [<abi>...]" >&2; exit 2; }
grep -q '^version=' "$LOCK" || { echo "stage-fox-core: no version in lock" >&2; exit 1; }
for a in "$@"; do stage_one "$a"; done
