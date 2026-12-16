#!/usr/bin/env bash
# Fox provider — Milestone-1 PoC on a REAL device (Android 10+), docs/fox-provider.md §7.
#
# Prereqs: the debug (DA) APK of branch feature/fox-provider installed
# (com.chakcaad.aethone.da), adb authorised, device online, and the PoC
# release v0.1.0-poc published on CHAKCAAD/AETHONE-fox-core (or pass
# MANIFEST_URL / SIG_URL to an HTTPS host on the GitHub allow-list).
#
#   scripts/device-test/fox-poc.sh            # full run, writes fox-poc-<serial>-<ts>.log
#
# Every proof point prints PASS / FAIL from what the device itself reported.
set -uo pipefail

PKG="${PKG:-com.chakcaad.aethone.da}"
RCV="$PKG/com.chakcaad.aethone.fox.FoxPocReceiver"
ACTION="com.chakcaad.aethone.FOX_POC"
SERIAL="$(adb get-serialno)"
LOG="fox-poc-${SERIAL}-$(date +%Y%m%d-%H%M%S).log"
declare -A RES

say() { echo "$*" | tee -a "$LOG" >&2; }

# Send one command and wait for its RESULT line.
cmd() {
  local c="$1"; shift
  adb logcat -c
  adb shell am broadcast -a "$ACTION" -n "$RCV" --es cmd "$c" "$@" >/dev/null
  local line=""
  for _ in $(seq 1 120); do
    line="$(adb logcat -d -s AethoneFoxPoc:I | grep -m1 "RESULT $c ")" && [ -n "$line" ] && break
    sleep 1
  done
  say "[$c] ${line#*RESULT }"
  echo "${line#*RESULT $c }"
}

mark() { RES["$1"]="$2"; say "==> $1: $2"; }
okjson() { echo "$1" | grep -q '"ok":true'; }

SDK="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
ABI="$(adb shell getprop ro.product.cpu.abi | tr -d '\r')"
say "device $SERIAL sdk=$SDK abi=$ABI model=$(adb shell getprop ro.product.model | tr -d '\r')"
[ "$SDK" -ge 29 ] && mark "P7 real device Android 10+" PASS || mark "P7 real device Android 10+" "FAIL (sdk $SDK)"

adb shell setprop debug.aethone.foxpoc 1
cmd enable >/dev/null

EXTRA=()
[ -n "${MANIFEST_URL:-}" ] && EXTRA+=(--es manifest_url "$MANIFEST_URL")
[ -n "${SIG_URL:-}" ] && EXTRA+=(--es sig_url "$SIG_URL")
r="$(cmd install "${EXTRA[@]}")"
if okjson "$r"; then
  mark "P1 download from network" PASS
  mark "P2 verify signature + sha256" PASS   # pipeline throws before install on any failure
else
  mark "P1 download from network" "FAIL $r"; mark "P2 verify signature + sha256" FAIL
fi

r="$(cmd health)"; okjson "$r" && mark "health check (load+start+stop in fresh :fox)" PASS || mark "health check" "FAIL $r"

r="$(cmd load)"
if okjson "$r"; then
  fox_pid="$(echo "$r" | sed -n 's/.*"pid":\([0-9]*\).*/\1/p')"
  main_pid="$(echo "$r" | sed -n 's/.*"main_pid":\([0-9]*\).*/\1/p')"
  pname="$(adb shell ps -A -o PID,NAME | awk -v p="$fox_pid" '$1==p{print $2}' | tr -d '\r')"
  maps="$(adb shell run-as "$PKG" cat /proc/"$fox_pid"/maps 2>/dev/null | grep libfoxcore | head -1)"
  say "fox pid=$fox_pid ($pname) main pid=$main_pid; map: $maps"
  [[ "$maps" == *"/no_backup/fox/cores/"* ]] && mark "P3 System.load from internal storage" PASS || mark "P3 System.load from internal storage" "FAIL (map: $maps)"
  echo "$r" | grep -q '0.1.0-poc' && mark "P4 call real native fn (version/api)" PASS || mark "P4 call real native fn" "CHECK $r"
  [[ "$pname" == *":fox" && "$fox_pid" != "$main_pid" ]] && mark "P5 Go core runs in :fox" PASS || mark "P5 Go core runs in :fox" "FAIL ($pname)"
else
  mark "P3 System.load from internal storage" "FAIL $r"; mark "P4 call real native fn" FAIL; mark "P5 Go core runs in :fox" FAIL
fi

r="$(cmd start)"; okjson "$r" || say "start failed: $r"
r="$(cmd probe)"
okjson "$r" && mark "P6 IPC main<->:fox + SOCKS auth/TCP-only probe" PASS || mark "P6 IPC + probe" "FAIL $r"
cmd status >/dev/null
cmd stop >/dev/null

# Negative: tamper with the active core; a fresh :fox must refuse to load it.
cmd shutdown >/dev/null
active="$(adb shell run-as "$PKG" sh -c 'ls no_backup/fox/cores/*/*/libfoxcore.so' | head -1 | tr -d '\r')"
adb shell run-as "$PKG" sh -c "chmod u+w $active && printf X | dd of=$active bs=1 seek=4096 conv=notrunc 2>/dev/null"
r="$(cmd load)"
echo "$r" | grep -q "no verified active core" && mark "NEG tampered core refused" PASS || mark "NEG tampered core refused" "FAIL $r"
r="$(cmd install "${EXTRA[@]}")"; okjson "$r" && mark "repair: re-download after tamper" PASS || mark "repair" "FAIL $r"
cmd health >/dev/null
cmd state >/dev/null

# Gating: disabled flag → bind refused.
cmd disable >/dev/null
r="$(cmd load)"; okjson "$r" && mark "NEG feature off refuses bind" "FAIL $r" || mark "NEG feature off refuses bind" PASS
adb shell setprop debug.aethone.foxpoc 0

say ""
say "SUMMARY ($LOG)"
for k in "${!RES[@]}"; do say "  $k: ${RES[$k]}"; done | sort
