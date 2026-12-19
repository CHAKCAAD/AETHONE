#!/usr/bin/env bash
# Fox provider — Phase 1.1 device acceptance (docs/fox-device-acceptance.md).
#
#   APK=build/app/outputs/flutter-apk/app-debug.apk scripts/device-test/fox-acceptance.sh
#
# Optional env: PKG (default com.chakcaad.aethone.da), MANIFEST_URL / SIG_URL
# (default: the PoC release URLs compiled into FoxDebugKeys.POC_BASE).
# Requires: adb, unzip, one authorised device. Writes fox-acceptance-<serial>-<ts>.log
# Every row prints PASS / FAIL / SKIP from what the device itself reported;
# nothing is inferred. Rows a device cannot exercise are SKIP with the reason.
set -uo pipefail

PKG="${PKG:-com.chakcaad.aethone.da}"
APK="${APK:?set APK=<debug apk>}"
RCV="$PKG/com.chakcaad.aethone.fox.FoxPocReceiver"
ACTION="com.chakcaad.aethone.FOX_POC"
SERIAL="$(adb get-serialno)"
LOG="fox-acceptance-${SERIAL}-$(date +%Y%m%d-%H%M%S).log"
declare -A RES
say() { echo "$*" | tee -a "$LOG" >&2; }
mark() { RES["$1"]="$2"; say "==> $1: $2"; }
okjson() { echo "$1" | grep -q '"ok":true'; }
sh_as() { adb shell run-as "$PKG" sh -c "$1" | tr -d '\r'; }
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
foxpid() { adb shell pidof "$PKG:fox" | tr -d '\r'; }
EXTRA=()
[ -n "${MANIFEST_URL:-}" ] && EXTRA+=(--es manifest_url "$MANIFEST_URL")
[ -n "${SIG_URL:-}" ] && EXTRA+=(--es sig_url "$SIG_URL")

SDK="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
ABI="$(adb shell getprop ro.product.cpu.abi | tr -d '\r')"
MODEL="$(adb shell getprop ro.product.model | tr -d '\r')"
PAGE="$(adb shell getconf PAGE_SIZE | tr -d '\r')"
say "device $SERIAL model=$MODEL sdk=$SDK abi=$ABI page=$PAGE apk=$APK sha256=$(sha256sum "$APK" | cut -c1-64)"

# A1 APK carries no Fox core
if unzip -l "$APK" | grep -q libfoxcore; then mark "A1 no libfoxcore.so in APK" FAIL; else mark "A1 no libfoxcore.so in APK" PASS; fi
TSDK="$(aapt2 dump badging "$APK" 2>/dev/null | sed -n "s/.*targetSdkVersion:'\([0-9]*\)'.*/\1/p")"
say "APK targetSdk=${TSDK:-unknown (aapt2 not on PATH)}"

# A2 install
adb install -r "$APK" >/dev/null 2>&1 && mark "A2 install APK" PASS || mark "A2 install APK" FAIL
adb shell setprop debug.aethone.foxpoc 1
r="$(cmd enable)"; okjson "$r" && mark "A3 enable (debug)" PASS || mark "A3 enable (debug)" "FAIL $r"

# A4 download + manifest signature + sha256 + ELF + stage/activate
r="$(cmd install "${EXTRA[@]}")"
okjson "$r" && mark "A4 download+verify manifest+sha256+ELF" PASS || mark "A4 download+verify" "FAIL $r"

# A5 read-only on disk (0444 file, 0500 dirs), inside no_backup, no symlink
lib="$(sh_as 'ls no_backup/fox/cores/*/*/libfoxcore.so' | head -1)"
mode="$(sh_as "stat -c %a $lib")"; dmode="$(sh_as "stat -c %a $(dirname "$lib")")"
link="$(sh_as "[ -L $lib ] && echo link || echo file")"
say "lib=$lib mode=$mode dir=$dmode $link"
[[ "$mode" == "444" && "$dmode" == "500" && "$link" == "file" ]] && mark "A5 read-only file/dir, no symlink" PASS || mark "A5 read-only" "FAIL mode=$mode dir=$dmode $link"

# A6 health (fresh :fox: load+start+status+stop) -> healthy
r="$(cmd health)"; okjson "$r" && mark "A6 health check" PASS || mark "A6 health check" "FAIL $r"

# A7 System.load + native call in :fox; A8 IPC
r="$(cmd load)"
pid="$(foxpid)"; maps="$(sh_as "cat /proc/$pid/maps" | grep libfoxcore | head -1)"
okjson "$r" && echo "$r" | grep -q '"api":1' && mark "A7 System.load + native call" PASS || mark "A7 System.load + native call" "FAIL $r"
[[ "$maps" == *"/no_backup/fox/cores/"* ]] && mark "A7b mapped from app-private store in :fox" PASS || mark "A7b mapped" "FAIL $maps"
r="$(cmd start)"; r2="$(cmd link)"; r3="$(cmd probe)"
echo "$r2" | grep -q '"connected":' || true
okjson "$r3" && mark "A8 IPC + loopback SOCKS (auth, TCP-only)" PASS || mark "A8 IPC + SOCKS" "FAIL $r3"
cmd status >/dev/null; cmd stop >/dev/null

# A9 force-kill :fox -> client sees death, no false Connected; A10 restart
old="$(foxpid)"; sh_as "kill -9 $old"; sleep 2
r="$(cmd link)"; echo "$r" | grep -q '"connected":false' && mark "A9 force-kill :fox, no false Connected" PASS || mark "A9 force-kill" "FAIL $r"
r="$(cmd health)"; new="$(foxpid)"
okjson "$r" && mark "A10 restart :fox after kill" PASS || mark "A10 restart" "FAIL $r"
say "old fox pid=$old new=$new"

# A11 persistence across app process death
adb shell am force-stop "$PKG"; sleep 1
r="$(cmd state)"; echo "$r" | grep -q '"healthy":true' && echo "$r" | grep -q '"active_verifies":true' && mark "A11 state persists after force-stop" PASS || mark "A11 persistence" "FAIL $r"

# A12 tamper -> refused (E_INTEGRITY); repair by re-download
cmd shutdown >/dev/null
sh_as "chmod u+w $lib && printf X | dd of=$lib bs=1 seek=4096 conv=notrunc 2>/dev/null"
r="$(cmd load)"; echo "$r" | grep -q E_INTEGRITY && mark "A12 tampered core refused" PASS || mark "A12 tamper" "FAIL $r"
r="$(cmd install "${EXTRA[@]}")"; okjson "$r" && mark "A12b repair by re-download" PASS || mark "A12b repair" "FAIL $r"
cmd health >/dev/null

# A13 rollback (needs two versions on disk; with a single release it reports restored=null)
r="$(cmd rollback)"; say "rollback: $r"
echo "$r" | grep -q '"restored":null' && mark "A13 rollback" "SKIP (only one version published)" || mark "A13 rollback" "$(okjson "$r" && echo PASS || echo "FAIL $r")"

# A14 remove test version; A15 reinstall keeps app working without core
r="$(cmd remove)"; echo "$r" | grep -q '"store_exists":false' && mark "A14 remove test core + state" PASS || mark "A14 remove" "FAIL $r"
adb install -r "$APK" >/dev/null 2>&1 && mark "A15 reinstall APK" PASS || mark "A15 reinstall" FAIL
r="$(cmd state)"; echo "$r" | grep -q '"active":null' && mark "A15b no core after remove+reinstall (other protocols unaffected: check app UI)" PASS || mark "A15b" "FAIL $r"

# A16 targetSdk 37 read-only rule: only meaningful for an APK built with targetSdk 37
if [ "${TSDK:-0}" -ge 37 ] && [ "$SDK" -ge 37 ]; then
  mark "A16 Android 17 read-only rule exercised (targetSdk>=37 on API>=37)" "$( [ "${RES[A7 System.load + native call]}" = PASS ] && echo PASS || echo FAIL)"
else
  mark "A16 Android 17 read-only rule" "SKIP (targetSdk=${TSDK:-?} device sdk=$SDK)"
fi
cmd disable >/dev/null
adb shell setprop debug.aethone.foxpoc 0
say ""; say "SUMMARY ($LOG)"
for k in "${!RES[@]}"; do say "  $k: ${RES[$k]}"; done | sort
