#!/usr/bin/env bash
# Fox provider — Phase 1.1 device acceptance (docs/fox-device-acceptance.md).
# P1.3: every command reaches a stopped/cold app (--include-stopped-packages),
# the app is brought to the foreground after each install/force-stop (an
# app woken only by a broadcast can be denied network and process starts by
# the system/ROM), A4n proves direct GitHub HTTPS from the app's own UID with
# no VPN, A4 starts from a discarded local copy (trust kept) so its strict
# Activated/Staged check is meaningful, A7 checks the native api/version
# inside the reply's escaped "json" string.
#   FOX_ACCEPTANCE_SELFTEST=1 scripts/device-test/fox-acceptance.sh  # helper self-tests, no device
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
[ "$PKG" = com.chakcaad.aethone.da ] || { echo "refusing: PKG must be com.chakcaad.aethone.da (got $PKG)" >&2; exit 2; }
RCV="$PKG/com.chakcaad.aethone.fox.FoxPocReceiver"
ACTION="com.chakcaad.aethone.FOX_POC"
if [ "${FOX_ACCEPTANCE_SELFTEST:-}" = 1 ]; then
  SERIAL=selftest; LOG=/dev/null
else
  APK="${APK:?set APK=<debug apk>}"
  SERIAL="$(adb get-serialno)"
  LOG="fox-acceptance-${SERIAL}-$(date +%Y%m%d-%H%M%S).log"
fi
declare -A RES
say() { echo "$*" | tee -a "$LOG" >&2; }
mark() { RES["$1"]="$2"; say "==> $1: $2"; }
okjson() { grep -q '"ok":true' <<<"$1"; }
# Top-level JSON field of a one-line object: prints "s:<raw string>" or "l:<literal>" ("o"/"a" for
# nested values); rc 1 when the key is missing or duplicated, or the input is not one well-formed
# JSON object (RFC 8259: string escapes, control characters, number grammar, literals, and matching
# {} / [] nesting are all validated). Pure bash (no jq).
jtop() {
  local LC_ALL=C want="$1" s="$2" n i=0 c key="" val="" hits=0 out="" str="" dec="" done=0
  n=${#s}
  _ws() { while [ "$i" -lt "$n" ]; do case "${s:i:1}" in ' '|$'\t'|$'\r'|$'\n') i=$((i+1)) ;; *) return ;; esac; done; }
  # JSON string starting at s[i]=='"' -> str (raw, escapes kept) and dec (decoded, used only to
  # compare member names); i ends after the closing quote. In dec, escapes for U+0020..U+007F
  # become that character, every other escape becomes $'\x01' + 4 lowercase hex digits (raw
  # \x01 is rejected, so it cannot collide). Names whose code points are all ASCII, which
  # includes every requested key, therefore compare by their decoded JSON value: "o\u006b" == "ok".
  _str() {
    local h v ch
    str=""; dec=""; i=$((i+1))
    while [ "$i" -lt "$n" ]; do
      c="${s:i:1}"
      case "$c" in
        \\)
          case "${s:i+1:1}" in
            '"'|\\|/) str+="${s:i:2}"; dec+="${s:i+1:1}"; i=$((i+2)) ;;
            b) str+="${s:i:2}"; dec+=$'\x01'0008; i=$((i+2)) ;;
            f) str+="${s:i:2}"; dec+=$'\x01'000c; i=$((i+2)) ;;
            n) str+="${s:i:2}"; dec+=$'\x01'000a; i=$((i+2)) ;;
            r) str+="${s:i:2}"; dec+=$'\x01'000d; i=$((i+2)) ;;
            t) str+="${s:i:2}"; dec+=$'\x01'0009; i=$((i+2)) ;;
            u) h="${s:i+2:4}"; [[ "$h" =~ ^[0-9A-Fa-f]{4}$ ]] || return 1
               v=$((16#$h)); str+="${s:i:6}"; i=$((i+6))
               if [ "$v" -ge 32 ] && [ "$v" -le 127 ]; then printf -v ch '%b' "\\x$(printf '%02x' "$v")"; dec+="$ch"
               else printf -v ch '%04x' "$v"; dec+=$'\x01'"$ch"; fi ;;
            *) return 1 ;;
          esac ;;
        '"') i=$((i+1)); return 0 ;;
        *) [[ "$c" < ' ' ]] && return 1; str+="$c"; dec+="$c"; i=$((i+1)) ;;
      esac
    done
    return 1
  }
  # Literal or number at s[i] -> str; rc 1 unless it is true/false/null or a valid JSON number.
  _lit() {
    str=""
    while [ "$i" -lt "$n" ]; do case "${s:i:1}" in [A-Za-z0-9.+-]) str+="${s:i:1}"; i=$((i+1)) ;; *) break ;; esac; done
    [[ "$str" =~ ^(true|false|null|-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?)$ ]]
  }
  # `"key" :` inside an object.
  _key() { _ws; [ "${s:i:1}" = '"' ] || return 1; _str || return 1; _ws; [ "${s:i:1}" = ':' ] || return 1; i=$((i+1)); }
  # Any JSON value at s[i]; nested containers are checked with an explicit stack (o/a).
  _value() {
    local stk="" t
    while :; do
      _ws
      case "${s:i:1}" in
        '"') _str || return 1 ;;
        '{') i=$((i+1)); _ws
             if [ "${s:i:1}" = '}' ]; then i=$((i+1)); else stk+=o; _key || return 1; continue; fi ;;
        '[') i=$((i+1)); _ws
             if [ "${s:i:1}" = ']' ]; then i=$((i+1)); else stk+=a; continue; fi ;;
        *) _lit || return 1 ;;
      esac
      # A value is complete: close containers or move to the next element.
      while [ -n "$stk" ]; do
        _ws; c="${s:i:1}"; t="${stk: -1}"
        if [ "$c" = , ]; then
          i=$((i+1)); if [ "$t" = o ]; then _key || return 1; fi; continue 2
        elif { [ "$t" = o ] && [ "$c" = '}' ]; } || { [ "$t" = a ] && [ "$c" = ']' ]; }; then
          i=$((i+1)); stk="${stk%?}"
        else
          return 1
        fi
      done
      return 0
    done
  }
  _ws; [ "${s:i:1}" = '{' ] || return 1; i=$((i+1)); _ws
  if [ "${s:i:1}" = '}' ]; then i=$((i+1)); done=1; fi
  while [ "$done" -eq 0 ]; do
    _key || return 1; key="$dec"; _ws
    case "${s:i:1}" in
      '"') _value || return 1; val="s:$str" ;;
      '{') _value || return 1; val="o" ;;
      '[') _value || return 1; val="a" ;;
      *) _value || return 1; val="l:$str" ;;
    esac
    if [ "$key" = "$want" ]; then hits=$((hits+1)); out="$val"; fi
    _ws
    case "${s:i:1}" in
      ,) i=$((i+1)) ;;
      '}') i=$((i+1)); done=1 ;;
      *) return 1 ;;
    esac
  done
  _ws; [ "$i" -eq "$n" ] || return 1
  [ "$hits" -eq 1 ] || return 1
  printf '%s' "$out"
}
# True only when the TOP-LEVEL "ok" is the literal true (fails closed on malformed JSON).
oktop() { [ "$(jtop ok "$1")" = "l:true" ]; }
# Install outcome kind from the top-level "outcome" ("Kind(...)"), or "invalid:<why>".
# Activated|Staged = artifact downloaded + signed sha256/size/ELF verified + installed.
install_kind() {
  local o
  oktop "$1" || { echo "invalid:top-level ok is not true"; return; }
  o="$(jtop outcome "$1")" || { echo "invalid:missing/malformed outcome"; return; }
  if [[ "$o" =~ ^s:(Activated|Staged|UpToDate|Refused)\(.*\)$ ]]; then echo "${BASH_REMATCH[1]}"
  else echo "invalid:unexpected outcome '${o#s:}'"; fi
}
# Decoded value of a top-level JSON STRING field (for "json":"{\"api\":1,...}").
# Only \" \\ \/ escapes are accepted; any other escape fails closed (rc 1).
jstr() {
  local v rest out="" c
  v="$(jtop "$1" "$2")" || return 1
  [[ "$v" == s:* ]] || return 1
  rest="${v#s:}"
  while [ -n "$rest" ]; do
    c="${rest:0:1}"
    if [ "$c" = '\' ]; then
      case "${rest:1:1}" in '"'|\\|/) out+="${rest:1:1}"; rest="${rest:2}" ;; *) return 1 ;; esac
    else out+="$c"; rest="${rest:1}"; fi
  done
  printf '%s' "$out"
}
# A7: top-level ok=true AND the native reply (escaped "json" string) is one JSON object with
# api == 1 and the expected version, i.e. the real native function ran in :fox.
native_ok() {
  local inner
  oktop "$1" || return 1
  inner="$(jstr json "$1")" || return 1
  [ "$(jtop api "$inner")" = "l:1" ] && [ "$(jtop version "$inner")" = "s:${2:-0.1.0-poc}" ]
}
# Single-quote one value for the remote (device) shell.
rq() { local s=${1//\'/\'\\\'\'}; printf "'%s'" "$s"; }
# Run one shell script as the app via run-as; adb gets ONE argument, the remote exit status is returned.
sh_as() { adb shell "run-as $PKG sh -c $(rq "$1")" | tr -d '\r'; }
cmd() {
  local c="$1"; shift
  adb logcat -c
  # --include-stopped-packages: after install -r / force-stop the package is in the stopped
  # state, and the default broadcast flags skip it (P1.3: A3/A4/A11/A15b got no RESULT).
  adb shell am broadcast --include-stopped-packages -a "$ACTION" -n "$RCV" --es cmd "$c" "$@" >/dev/null
  local line=""
  for _ in $(seq 1 "${CMD_WAIT:-120}"); do
    line="$(grep -m1 "RESULT $c " < <(adb logcat -d -s AethoneFoxPoc:I))" && [ -n "$line" ] && break
    sleep 1
  done
  if [ -z "$line" ]; then say "[$c] NO RESULT within ${CMD_WAIT:-120}s (receiver not reached)"; echo ""; return; fi
  say "[$c] ${line#*RESULT }"
  echo "${line#*RESULT $c }"
}
# Bring the app to the foreground (launcher activity) and wait until the receiver answers.
# A process that exists only to run a broadcast is a background process: the system/ROM may
# deny it network (DNS EAI_NODATA, dropped SYNs) and new process starts (bindService=false).
fg() {
  local comp n
  comp="$(adb shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$PKG" | tr -d '\r' | tail -1)"
  if [[ "$comp" =~ ^${PKG//./\\.}/[A-Za-z0-9_.]+$ ]]; then adb shell am start -W -n "$comp" >/dev/null 2>&1
  else say "fg: no launcher activity resolved for $PKG (got '$comp')"; fi
  for n in 1 2 3 4; do
    sleep 2
    if oktop "$(CMD_WAIT=15 cmd ping)"; then say "app foreground + receiver ready (try $n)"; return 0; fi
  done
  say "app/receiver NOT ready after 4 tries"; return 1
}
foxpid() { adb shell pidof "$PKG:fox" | tr -d '\r'; }

if [ "${FOX_ACCEPTANCE_SELFTEST:-}" = 1 ]; then
  st=0; t() { if "$@"; then echo "ok   $*"; else echo "FAIL $*"; st=1; fi; }; nt() { if "$@"; then echo "FAIL ! $*"; st=1; else echo "ok   ! $*"; fi; }
  A7DEV='{"ok":true,"pid":13534,"json":"{\"version\":\"0.1.0-poc\",\"api\":1,\"serial\":2,\"abi\":\"arm64-v8a\",\"sha256\":\"81e0\"}","error":null,"main_pid":13473}'
  t native_ok "$A7DEV"                                                       # the device line that A7 wrongly failed
  nt native_ok '{"ok":true,"json":"{\"version\":\"0.1.0-poc\",\"api\":2}"}'     # wrong api
  nt native_ok '{"ok":true,"json":"{\"version\":\"9\",\"api\":1}"}'            # wrong version
  nt native_ok '{"ok":false,"json":"{\"version\":\"0.1.0-poc\",\"api\":1}"}'   # ok false
  nt native_ok '{"ok":true,"json":null,"error":"api\":1"}'                       # api only in another field
  nt native_ok '{"ok":true,"json":"{\"api\":1,\"api\":1,\"version\":\"0.1.0-poc\"}"}' # duplicate inner key
  nt native_ok '{"ok":true,"json":"{\"version\":\"0.1.0-poc\",\"api\":1}\n"}'   # foreign escape: fail closed
  nt native_ok '{"ok":true,"ok":true,"json":"{\"version\":\"0.1.0-poc\",\"api\":1}"}' # duplicate top-level ok
  t [ "$(install_kind '{"ok":true,"outcome":"Activated(entry=x)"}')" = Activated ]
  t [ "$(install_kind '{"ok":true,"outcome":"UpToDate(entry=x)"}')" = UpToDate ]
  t [ "$(install_kind '{"ok":false,"error":"FoxDownloadException(DNS): x"}')" = "invalid:top-level ok is not true" ]
  t [ "$(install_kind '')" = "invalid:top-level ok is not true" ]
  t [ "$(jtop active '{"enabled":true,"active":null,"pending":null}')" = "l:null" ]
  t [ "$(jtop active '{"enabled":true,"active":{"serial":2},"pending":null}')" = "o" ]
  t [ "$(jtop verdict '{"ok":true,"verdict":"OK","dns":["1.2.3.4"]}')" = "s:OK" ]
  echo "SELFTEST: $([ $st = 0 ] && echo PASS || echo FAIL)"; exit $st
fi
EXTRA=()
[ -n "${MANIFEST_URL:-}" ] && EXTRA+=(--es manifest_url "$MANIFEST_URL")
[ -n "${SIG_URL:-}" ] && EXTRA+=(--es sig_url "$SIG_URL")

SDK="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
ABI="$(adb shell getprop ro.product.cpu.abi | tr -d '\r')"
MODEL="$(adb shell getprop ro.product.model | tr -d '\r')"
PAGE="$(adb shell getconf PAGE_SIZE | tr -d '\r')"
say "device $SERIAL model=$MODEL sdk=$SDK abi=$ABI page=$PAGE apk=$APK sha256=$(sha256sum "$APK" | cut -c1-64)"

# A1 APK carries no Fox core
APK_LIST="$(unzip -Z1 "$APK" 2>/dev/null)"; APK_LIST_RC=$?
if [ "$APK_LIST_RC" -ne 0 ]; then mark "A1 no libfoxcore.so in APK" "FAIL (unzip -Z1 rc=$APK_LIST_RC: invalid/unreadable APK or unzip without -Z1)"
elif grep -qE '(^|/)libfoxcore\.so$' <<<"$APK_LIST"; then mark "A1 no libfoxcore.so in APK" FAIL; else mark "A1 no libfoxcore.so in APK" PASS; fi
TSDK="$(aapt2 dump badging "$APK" 2>/dev/null | sed -n "s/.*targetSdkVersion:'\([0-9]*\)'.*/\1/p")"
say "APK targetSdk=${TSDK:-unknown (aapt2 not on PATH)}"

# A2 install
adb install -r "$APK" >/dev/null 2>&1 && mark "A2 install APK" PASS || mark "A2 install APK" FAIL
adb shell setprop debug.aethone.foxpoc 1
# Evidence only (no row): this UID's network while the app runs ONLY as a broadcast-woken process.
say "background-state netdiag (info): $(cmd netdiag "${EXTRA[@]}")"
fg
r="$(cmd enable)"; oktop "$r" && mark "A3 enable (debug)" PASS || mark "A3 enable (debug)" "FAIL $r"

# A4n direct GitHub from the APP'S OWN UID with no VPN needed: DNS + TCP 443 + the real
# FoxCoreDownloader HTTPS fetch of the signed manifest through the allow-listed redirect chain.
r="$(cmd netdiag "${EXTRA[@]}")"
if oktop "$r" && [ "$(jtop verdict "$r")" = "s:OK" ]; then mark "A4n direct GitHub HTTPS from app UID (no VPN)" PASS
else mark "A4n direct GitHub HTTPS from app UID (no VPN)" "FAIL $r"; fi

# A4 precondition: a core left active by an earlier run (e.g. the POC) would make A4 UpToDate.
# Retire only the LOCAL copy (debug "discard": like an integrity failure; trust state, serial
# floor and revoked keys are kept, nothing is rejected) so A4 must download + verify again.
r="$(cmd state)"
if [ "$(jtop active "$r")" = "o" ]; then say "A4 precondition: discarding local active copy: $(cmd discard)"; fi

# A4 download + manifest signature + sha256 + ELF + stage/activate
r="$(cmd install "${EXTRA[@]}")"; ik="$(install_kind "$r")"
# "ok":true is reported for EVERY returned outcome (Refused included); only Activated/Staged prove
# a fresh download whose signed sha256/size/ELF were verified before staging.
case "$ik" in
  Activated|Staged) mark "A4 download+verify manifest+sha256+ELF" PASS ;;
  UpToDate|Refused) mark "A4 download+verify" "FAIL (outcome=$ik: manifest signature verified, but no artifact downloaded or sha256-verified) $r" ;;
  *) mark "A4 download+verify" "FAIL ($ik) $r" ;;
esac

# A5 read-only on disk (0444 file, 0500 dirs), inside no_backup, no symlink
lib="$(sh_as 'ls no_backup/fox/cores/*/*/libfoxcore.so' | head -1)"
mode="$(sh_as "stat -c %a $(rq "$lib")")"; dmode="$(sh_as "stat -c %a $(rq "$(dirname "$lib")")")"
link="$(sh_as "[ -L $(rq "$lib") ] && echo link || echo file")"
say "lib=$lib mode=$mode dir=$dmode $link"
[[ "$mode" == "444" && "$dmode" == "500" && "$link" == "file" ]] && mark "A5 read-only file/dir, no symlink" PASS || mark "A5 read-only" "FAIL mode=$mode dir=$dmode $link"

# A6 health (fresh :fox: load+start+status+stop) -> healthy
r="$(cmd health)"; oktop "$r" && mark "A6 health check" PASS || mark "A6 health check" "FAIL $r"

# A7 System.load + native call in :fox; A8 IPC
r="$(cmd load)"
pid="$(foxpid)"; maps="$(sh_as "cat /proc/$(rq "$pid")/maps" | grep libfoxcore | head -1)"
native_ok "$r" && mark "A7 System.load + native call" PASS || mark "A7 System.load + native call" "FAIL $r"
[[ "$maps" == *"/no_backup/fox/cores/"* ]] && mark "A7b mapped from app-private store in :fox" PASS || mark "A7b mapped" "FAIL $maps"
r="$(cmd start)"; r2="$(cmd link)"; r3="$(cmd probe)"
echo "$r2" | grep -q '"connected":' || true
oktop "$r3" && mark "A8 IPC + loopback SOCKS (auth, TCP-only)" PASS || mark "A8 IPC + SOCKS" "FAIL $r3"
cmd status >/dev/null; cmd stop >/dev/null

# A9 force-kill :fox -> client sees death, no false Connected; A10 restart
old="$(foxpid)"; if [[ "$old" =~ ^[0-9]+$ ]]; then sh_as "kill -9 $old"; else say "not killing: unexpected :fox pid '$old'"; fi; sleep 2
r="$(cmd link)"; echo "$r" | grep -q '"connected":false' && mark "A9 force-kill :fox, no false Connected" PASS || mark "A9 force-kill" "FAIL $r"
r="$(cmd health)"; new="$(foxpid)"
oktop "$r" && mark "A10 restart :fox after kill" PASS || mark "A10 restart" "FAIL $r"
say "old fox pid=$old new=$new"

# A11 persistence across app process death
adb shell am force-stop "$PKG"; sleep 1
r="$(cmd state)"; echo "$r" | grep -q '"healthy":true' && [ "$(jtop active_verifies "$r")" = "l:true" ] && mark "A11 state persists after force-stop" PASS || mark "A11 persistence" "FAIL $r"
fg

# A12 tamper -> refused (E_INTEGRITY); repair by re-download
cmd shutdown >/dev/null
tampered=0
if [[ "$lib" =~ ^no_backup/fox/cores/[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*/libfoxcore\.so$ ]]; then
  q="$(rq "$lib")"
  if sh_as "chmod u+w $q && printf X | dd of=$q bs=1 seek=4096 conv=notrunc 2>/dev/null"; then tampered=1; else say "tamper command failed (rc=$?) on '$lib'"; fi
else
  say "refusing tamper: unexpected lib path '$lib'"
fi
r="$(cmd load)"
if [ "$tampered" != 1 ]; then mark "A12 tamper" "FAIL (tamper not applied) $r"
else echo "$r" | grep -q E_INTEGRITY && mark "A12 tampered core refused" PASS || mark "A12 tamper" "FAIL $r"; fi
r="$(cmd install "${EXTRA[@]}")"; rk="$(install_kind "$r")"
h="$(cmd health)"
# Repair = a fresh core ACTIVATED and the following health check passing (top-level ok).
if [ "$rk" != Activated ]; then mark "A12b repair" "FAIL (install outcome=$rk) $r"
elif ! oktop "$h"; then mark "A12b repair" "FAIL (health after re-download) $h"
else mark "A12b repair by re-download" PASS; fi

# A13 rollback (needs two versions on disk; with a single release it reports restored=null)
r="$(cmd rollback)"; say "rollback: $r"
echo "$r" | grep -q '"restored":null' && mark "A13 rollback" "SKIP (only one version published)" || mark "A13 rollback" "$(okjson "$r" && echo PASS || echo "FAIL $r")"

# A14 remove test version; A15 reinstall keeps app working without core
r="$(cmd remove)"; echo "$r" | grep -q '"store_exists":false' && mark "A14 remove test core + state" PASS || mark "A14 remove" "FAIL $r"
adb install -r "$APK" >/dev/null 2>&1 && mark "A15 reinstall APK" PASS || mark "A15 reinstall" FAIL
fg
# A14 deleted the test core and its state on purpose: after reinstall no core may be active.
r="$(cmd state)"; [ "$(jtop active "$r")" = "l:null" ] && mark "A15b no core after remove+reinstall (other protocols unaffected: check app UI)" PASS || mark "A15b" "FAIL $r"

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

# Exit non-zero unless every recorded result is PASS (or an explicit SKIP) and every test slot reported.
fails=0
for k in "${!RES[@]}"; do case "${RES[$k]}" in PASS|SKIP*) ;; *) fails=$((fails+1)) ;; esac; done
[ "${#RES[@]}" -eq 20 ] || { say "expected 20 results, got ${#RES[@]}"; fails=$((fails+1)); }
if [ "$fails" -eq 0 ]; then say "OVERALL: PASS"; exit 0; fi
say "OVERALL: FAIL ($fails not passed)"
exit 1
