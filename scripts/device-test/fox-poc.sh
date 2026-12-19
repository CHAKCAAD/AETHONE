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
[ "$PKG" = com.chakcaad.aethone.da ] || { echo "refusing: PKG must be com.chakcaad.aethone.da (got $PKG)" >&2; exit 2; }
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
    line="$(grep -m1 "RESULT $c " < <(adb logcat -d -s AethoneFoxPoc:I))" && [ -n "$line" ] && break
    sleep 1
  done
  say "[$c] ${line#*RESULT }"
  echo "${line#*RESULT $c }"
}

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
# Single-quote one value for the remote (device) shell.
rq() { local s=${1//\'/\'\\\'\'}; printf "'%s'" "$s"; }
# Run one shell script as the app via run-as; adb gets ONE argument, the remote exit status is returned.
sh_as() { adb shell "run-as $PKG sh -c $(rq "$1")" | tr -d '\r'; }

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
# The receiver reports "ok":true for EVERY returned outcome (Refused included); only Activated/Staged
# prove a fresh download whose signed sha256/size/ELF were verified before staging.
ik="$(install_kind "$r")"
case "$ik" in
  Activated|Staged)
    mark "P1 download from network" PASS
    mark "P2 verify signature + sha256" PASS ;;
  UpToDate|Refused)
    mark "P1 download from network" "FAIL (outcome=$ik: no artifact downloaded) $r"
    mark "P2 verify signature + sha256" "FAIL (outcome=$ik: manifest signature verified, but no downloaded-artifact sha256 verification)" ;;
  *)
    mark "P1 download from network" "FAIL ($ik) $r"; mark "P2 verify signature + sha256" "FAIL ($ik)" ;;
esac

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
active="$(sh_as 'ls no_backup/fox/cores/*/*/libfoxcore.so' | head -1)"
tampered=0
if [[ "$active" =~ ^no_backup/fox/cores/[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*/libfoxcore\.so$ ]]; then
  q="$(rq "$active")"
  if sh_as "chmod u+w $q && printf X | dd of=$q bs=1 seek=4096 conv=notrunc 2>/dev/null"; then tampered=1; else say "tamper command failed (rc=$?) on '$active'"; fi
else
  say "refusing tamper: unexpected lib path '$active'"
fi
r="$(cmd load)"
if [ "$tampered" != 1 ]; then mark "NEG tampered core refused" "FAIL (tamper not applied) $r"
else echo "$r" | grep -q "E_INTEGRITY" && mark "NEG tampered core refused" PASS || mark "NEG tampered core refused" "FAIL $r"; fi
r="$(cmd install "${EXTRA[@]}")"; rk="$(install_kind "$r")"
h="$(cmd health)"
# Repair = a fresh core ACTIVATED and the following health check passing (top-level ok).
if [ "$rk" != Activated ]; then mark "repair" "FAIL (install outcome=$rk) $r"
elif ! oktop "$h"; then mark "repair" "FAIL (health after re-download) $h"
else mark "repair: re-download after tamper" PASS; fi
cmd state >/dev/null

# Gating: disabled flag → bind refused.
cmd disable >/dev/null
r="$(cmd load)"; okjson "$r" && mark "NEG feature off refuses bind" "FAIL $r" || mark "NEG feature off refuses bind" PASS
adb shell setprop debug.aethone.foxpoc 0

say ""
say "SUMMARY ($LOG)"
for k in "${!RES[@]}"; do say "  $k: ${RES[$k]}"; done | sort

# Exit non-zero unless every recorded result is PASS (or an explicit SKIP) and every test slot reported.
fails=0
for k in "${!RES[@]}"; do case "${RES[$k]}" in PASS|SKIP*) ;; *) fails=$((fails+1)) ;; esac; done
[ "${#RES[@]}" -eq 11 ] || { say "expected 11 results, got ${#RES[@]}"; fails=$((fails+1)); }
if [ "$fails" -eq 0 ]; then say "OVERALL: PASS"; exit 0; fi
say "OVERALL: FAIL ($fails not passed)"
exit 1
