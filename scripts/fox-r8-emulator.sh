#!/bin/bash
# M4.3 C1 + C2 — emulator evidence on a MINIFIED (R8) .da debug APK
# (android-debug.yml job fox-r8-emulator; docs/FOX-R8.md, docs/FOX-SHIELD.md).
#
#   scripts/fox-r8-emulator.sh <minified.apk> <evidence-dir>
#
# Drives the debug-only FoxPocReceiver (DUMP-gated; enabled by the system
# property debug.aethone.foxpoc=1). Direct mode only: the core opens its
# loopback SOCKS listener and dials nothing; no Mozilla/FxA/Guardian request
# is made, no account, no secret. Every row decides on its own; exit 1 on FAIL.
set -u
APK="$1"; EV_DIR="$2"; PKG="${PKG:-com.chakcaad.aethone.da}"; PORT=1824
mkdir -p "$EV_DIR"; EV="$EV_DIR/r8-report.txt"; : > "$EV"
fail=0
row() { echo "$1 | $2 | $3" | tee -a "$EV"; [ "$2" = PASS ] || [ "$2" = "NOT TESTED" ] || [ "$2" = INFO ] || fail=1; }
N=0
# poc <cmd> [extras...] -> prints the RESULT json (empty on timeout)
poc() {
  local cmd="$1"; shift; N=$((N + 1)); local nonce="r8n${N}x$$"
  adb shell am broadcast -a com.chakcaad.aethone.FOX_POC -n "$PKG/com.chakcaad.aethone.fox.FoxPocReceiver" --es cmd "$cmd" --es nonce "$nonce" "$@" > /dev/null 2>&1
  local i=0 line=""
  while [ $i -lt 60 ]; do
    line="$(adb logcat -d -s AethoneFoxPoc:I 2>/dev/null | tr -d '\r' | grep -F "RESULT $cmd n=$nonce " | tail -1 || true)"
    [ -n "$line" ] && break
    i=$((i + 1)); sleep 1
  done
  echo "$line" >> "$EV_DIR/poc-results.txt"
  echo "${line#*"RESULT $cmd n=$nonce "}"
}
jq_() { python3 -c "import json,sys
try: d=json.loads(sys.stdin.read() or 'null')
except Exception: d=None
expr=sys.argv[1]
try: v=eval(expr,{'d':d})
except Exception: v=None
print('' if v is None else (json.dumps(v) if not isinstance(v,str) else v))" "$1"; }
# shell-side listener table for PORT (hex 0720): "127" / "any" / "none" / "unreadable"
listen_of() {
  local t; t="$(adb shell cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | tr -d '\r')"
  [ -z "$t" ] && { echo unreadable; return; }
  local hex; hex="$(printf '%04X' "$1")"
  local rows; rows="$(echo "$t" | awk -v h=":$hex" '$2 ~ h"$" && $4 == "0A" {print $2}')"
  [ -z "$rows" ] && { echo none; return; }
  if echo "$rows" | grep -qvE "^0100007F:|^0000000000000000FFFF00000100007F:"; then echo "any:$(echo $rows)"; else echo 127; fi
}
# foreign no-auth SOCKS5 greeting from the shell uid (another uid than the app)
greet() { adb shell "printf '\\005\\001\\000' | toybox nc -w 2 127.0.0.1 $1 | toybox od -An -tx1" 2>/dev/null | tr -d '\r\n ' ; }

echo "apk=$APK sha256=$(sha256sum "$APK" | cut -d' ' -f1) pkg=$PKG run=${GITHUB_RUN_ID:-local}" | tee -a "$EV"
out="$(adb install -r "$APK" 2>&1)"; echo "$out" | grep -q Success && row M1 PASS "minified .da APK installed" || row M1 FAIL "install: $out"
adb shell setprop debug.aethone.foxpoc 1
adb logcat -c 2>/dev/null || true

r="$(poc core)"; [ "$(echo "$r" | jq_ "d['ok']")" = "true" ] && row M2 PASS "bundled libfoxcore.so present (sha256 $(echo "$r" | jq_ "d['sha256']"), abi $(echo "$r" | jq_ "d['abi']"))" || row M2 FAIL "core: $r"
r="$(poc enable)"; [ "$(echo "$r" | jq_ "d['enabled']")" = "true" ] && row M3 PASS "Fox runtime flag on (test install only)" || row M3 FAIL "enable: $r"
r="$(poc load)"
if [ "$(echo "$r" | jq_ "d['ok']")" = "true" ]; then
  row M4 PASS "R8 APK: System.loadLibrary + JNI nativeVersion/nativeApiLevel resolved in :fox ($(echo "$r" | jq_ "d['json']" | head -c 200))"
else row M4 FAIL "load (JNI after R8): $r"; fi
r="$(poc status)"; [ -n "$r" ] && row M5 PASS "nativeStatus answered via JNI: $(echo "$r" | jq_ "d['json']" | head -c 160)" || row M5 FAIL "status: no answer"

# ---- C1: start on 1824, loopback only, auth required, guard armed
r="$(poc start --ei port $PORT)"
if [ "$(echo "$r" | jq_ "d['ok']")" = "true" ] && [ "$(echo "$r" | jq_ "d['session_port']")" = "$PORT" ]; then row S1 PASS "START bound 127.0.0.1:$PORT"; else row S1 FAIL "start: $r"; fi
[ "$(echo "$r" | jq_ "d['guard']['armed']")" = "[$PORT]" ] && row S2 PASS "Shield guard armed for $PORT while Fox runs" || row S2 FAIL "guard after start: $(echo "$r" | jq_ "d['guard']")"
l="$(listen_of $PORT)"
case "$l" in 127) row S3 PASS "kernel listener table: $PORT bound on 127.0.0.1 only";; unreadable) row S3 "NOT TESTED" "/proc/net/tcp not readable from adb shell";; *) row S3 FAIL "listener on $PORT: $l";; esac
g="$(greet $PORT)"
[ "$g" = "05ff" ] && row S4 PASS "foreign no-auth SOCKS5 greeting (shell uid) refused: 05 ff (auth required)" || row S4 FAIL "greeting answer '$g' (want 05ff)"
r="$(poc stop)"
[ "$(echo "$r" | jq_ "d['guard']['armed']")" = "[]" ] && [ "$(echo "$r" | jq_ "d['guard']['last_release']")" = "stop" ] && row S5 PASS "guard released on Stop" || row S5 FAIL "guard after stop: $(echo "$r" | jq_ "d.get('guard')")"
sleep 1; l="$(listen_of $PORT)"
case "$l" in none) row S6 PASS "no listener on $PORT after Stop";; unreadable) g="$(greet $PORT)"; [ -z "$g" ] && row S6 PASS "no answer on $PORT after Stop" || row S6 FAIL "answer after stop: $g";; *) row S6 FAIL "still listening: $l";; esac

# ---- busy port: adbd holds 127.0.0.1:1824 on the device (adb reverse)
adb reverse tcp:$PORT tcp:9 > /dev/null 2>&1
if [ "$(listen_of $PORT)" != none ]; then
  r="$(poc start --ei port $PORT)"
  e="$(echo "$r" | jq_ "d['error']")"
  if [ "$(echo "$r" | jq_ "d['ok']")" = "false" ] && echo "$e" | grep -q "E_CONFIG: port_busy: 127.0.0.1:$PORT"; then row S7 PASS "busy port -> precise error: $(echo "$e" | head -c 120)"; else row S7 FAIL "busy start: $r"; fi
  [ "$(echo "$r" | jq_ "d['guard']['armed']")" = "[]" ] && row S8 PASS "no guard armed after the busy-port failure" || row S8 FAIL "guard after busy: $(echo "$r" | jq_ "d.get('guard')")"
else
  row S7 "NOT TESTED" "adb reverse did not create a device listener"; row S8 "NOT TESTED" "see S7"
fi
adb reverse --remove tcp:$PORT > /dev/null 2>&1 || true
sleep 1

# ---- :fox crash: kill -9 the :fox process while the session is up
r="$(poc start --ei port $PORT)"
[ "$(echo "$r" | jq_ "d['guard']['armed']")" = "[$PORT]" ] || row S9 FAIL "restart before crash test: $r"
fpid="$(adb shell pidof "$PKG:fox" 2>/dev/null | tr -d '\r')"
if [ -n "$fpid" ]; then
  adb shell run-as "$PKG" kill -9 "$fpid" 2>/dev/null || adb shell kill -9 "$fpid" 2>/dev/null || true
  sleep 3
  r="$(poc guard)"
  if [ "$(echo "$r" | jq_ "d['guard']['armed']")" = "[]" ] && [ "$(echo "$r" | jq_ "d['guard']['last_release']")" = "fox-died" ]; then row S9 PASS ":fox killed (pid $fpid) -> guard released (fox-died), session cleared"; else row S9 FAIL "after kill: $r"; fi
  l="$(listen_of $PORT)"; case "$l" in none) row S10 PASS "listener gone with the :fox process";; unreadable) row S10 "NOT TESTED" "/proc/net/tcp unreadable";; *) row S10 FAIL "listener after :fox death: $l";; esac
else
  row S9 FAIL "no :fox pid"; row S10 "NOT TESTED" "see S9"
fi
r="$(poc shutdown)"; row S11 INFO "shutdown: $(echo "$r" | jq_ "d.get('ok')")"

# ---- C3 device rows (files the app made so far; names + modes only)
# a health check writes no_backup/fox/health.json (start on an ephemeral port + stop)
r="$(poc health)"; [ "$(echo "$r" | jq_ "d['ok']")" = "true" ] && row H9 PASS "health check on the minified APK (load/start:0/status/stop) ok" || row H9 FAIL "health: $r"
adb shell run-as "$PKG" ls -laR no_backup 2>/dev/null | tr -d '\r' > "$EV_DIR/no_backup-ls.txt"
adb shell run-as "$PKG" ls -lad . no_backup files 2>/dev/null | tr -d '\r' > "$EV_DIR/appdata-ls.txt"
if [ -s "$EV_DIR/no_backup-ls.txt" ]; then
  # the platform creates no_backup itself 0771 (ContextImpl) inside the 0700 app data dir:
  # recorded, not judged; every entry BELOW it (created by the app) must be owner-only
  row H0 INFO "platform dirs: $(cat "$EV_DIR/appdata-ls.txt" | awk '{print $1" "$NF}' | tr '\n' ' ')"
  entries="$(grep -E '^[-d]' "$EV_DIR/no_backup-ls.txt" | grep -vE ' \.\.?$')"
  bad="$(echo "$entries" | grep -E '^[-d]' | grep -vE '^d.{3}------|^-.{3}------' || true)"
  if [ -z "$entries" ]; then row H1 "NOT TESTED" "no app-created entry below no_backup"
  elif [ -n "$bad" ]; then row H1 FAIL "group/other bits below no_backup: $(echo "$bad" | head -3 | tr '\n' ' ')"
  else row H1 PASS "every app-created entry below no_backup is owner-only ($(echo "$entries" | grep -cE '^[-d]') entries: $(echo "$entries" | awk '{print $1" "$NF}' | tr '\n' ' '))"; fi
else row H1 "NOT TESTED" "run-as listing empty"; fi
adb logcat -d > "$EV_DIR/logcat.txt" 2>/dev/null || true
if grep -E "socks_password\":\"[^<]|refresh_token\":\"[^<]" "$EV_DIR/logcat.txt" | grep -q .; then row H2 FAIL "credential-shaped value in logcat"; else row H2 PASS "no unredacted socks_password/refresh_token in logcat"; fi
exit $fail
