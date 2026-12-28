#!/usr/bin/env bash
# Fox — M3 BUNDLED-core device acceptance (docs/fox-device-acceptance.md §M3).
# Replaces the dynamic-core fox-acceptance.sh / fox-poc.sh (install / manifest / rollback /
# remove rows no longer exist: the core ships inside the APK).
#
#   APK=AETHONE-DA-Debug.apk scripts/device-test/fox-bundled-acceptance.sh
#   FOX_BUNDLED_SELFTEST=1 scripts/device-test/fox-bundled-acceptance.sh   # helper self-tests, no device
#
# Optional env: PKG (com.chakcaad.aethone.da default, .dam, or .dam2 — the M4.1 Fox chain), LOCK (android/fox-core.lock),
#   TTL_WAIT (seconds to wait for the warm-:fox retire, default 140 = 120 s TTL + margin),
#   OFFLINE=1 (B11: turn airplane mode ON for the offline first-load row and back OFF; default
#   NOT TESTED because it changes device state).
# Safety: `adb install -r` only. An install the device refuses (e.g. INSTALL_FAILED_UPDATE_INCOMPATIBLE,
#   a different signing key) STOPS the run: this script never uninstalls, never clears data, never
#   runs pm clear / force-stop / logcat -c, and only kills its own :fox process (run-as, same uid).
# Every row prints PASS / FAIL / BLOCKED / NOT TESTED / SKIP from what the device reported.
# Exit: 0 all PASS/SKIP, 1 any FAIL, 3 no FAIL but BLOCKED/NOT TESTED, 4 install refused (stopped).
set -uo pipefail

PKG="${PKG:-com.chakcaad.aethone.da}"
case "$PKG" in com.chakcaad.aethone.da|com.chakcaad.aethone.dam|com.chakcaad.aethone.dam2) ;; *) echo "refusing: PKG must be com.chakcaad.aethone.da, .dam or .dam2 (got $PKG)" >&2; exit 2 ;; esac
RCV="$PKG/com.chakcaad.aethone.fox.FoxPocReceiver"
ACTION="com.chakcaad.aethone.FOX_POC"
LOCK="${LOCK:-$(cd "$(dirname "$0")/../.." && pwd)/android/fox-core.lock}"
TTL_WAIT="${TTL_WAIT:-140}"
if [ "${FOX_BUNDLED_SELFTEST:-}" = 1 ]; then
  SERIAL=selftest; LOG=/dev/null; EVDIR="$(mktemp -d)"
else
  APK="${APK:?set APK=<debug apk>}"
  SERIAL="$(adb get-serialno)"
  TS="$(date +%Y%m%d-%H%M%S)"
  LOG="fox-bundled-${SERIAL}-${TS}.log"
  EVDIR="fox-bundled-evidence-${SERIAL}-${TS}"; mkdir -p "$EVDIR"
fi
declare -A RES LBL
ORDER=(B1 B2 B3 B4 B5 B6 B7 B8 B9 B10 B11 B12 B13 B14 B15 B16)
say() { echo "$*" | tee -a "$LOG" >&2; }
# mark <id> <label> <verdict>; verdict starts with PASS | FAIL | BLOCKED | NOT TESTED | SKIP.
mark() { RES["$1"]="$3"; LBL["$1"]="$2"; say "==> $1 $2: $3"; }
vclass() { case "$1" in PASS*) echo PASS ;; BLOCKED*) echo BLOCKED ;; SKIP*) echo SKIP ;; "NOT TESTED"*) echo NOT_TESTED ;; *) echo FAIL ;; esac; }
passed() { [ "$(vclass "${RES[$1]:-}")" = PASS ]; }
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
# The native reply (escaped "json" string) is one JSON object with api == 1 and version $2.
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
  local c="$1" nonce line="" out n
  shift
  # P1.5: NO `adb logcat -c`. The receiver echoes this nonce (`RESULT <cmd> n=<nonce> <json>`),
  # so the reply is found among older lines and every buffer keeps its evidence.
  # cmd always runs inside $(...), so the counter lives in a file (a shell variable would reset).
  n=$(( $(cat "$EVDIR/.nonce" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$EVDIR/.nonce"; nonce="h$$x$n"
  # --include-stopped-packages: after install -r / force-stop the package is in the stopped
  # state, and the default broadcast flags skip it (P1.3: A3/A4/A11/A15b got no RESULT).
  LAST_BC="$(adb shell am broadcast --include-stopped-packages -a "$ACTION" -n "$RCV" --es cmd "$c" --es nonce "$nonce" "$@" 2>&1 | tr -d '\r' | tr '\n' ' ')"
  for _ in $(seq 1 "${CMD_WAIT:-120}"); do
    line="$(grep -m1 -F "RESULT $c n=$nonce " < <(adb logcat -d -s AethoneFoxPoc:I | tr -d '\r'))"
    [ -n "$line" ] && break
    sleep 1
  done
  if [ -z "$line" ]; then say "[$c] NO RESULT within ${CMD_WAIT:-120}s (receiver not reached; am broadcast: ${LAST_BC:-<none>})"; echo ""; return; fi
  out="${line#*RESULT $c n=$nonce }"
  say "[$c] $out"
  # P1.5: the FIRST bind refusal of the run is captured in full, before anything else runs.
  # cmd runs in $(...): the "once" flag is a file, not a shell variable.
  if [[ "$out" == *"bindService=false"* ]] && [ ! -e "$EVDIR/.first-refusal" ]; then
    : > "$EVDIR/.first-refusal"; evidence "first bind refusal ($c)"
  fi
  printf '%s\n' "$out"
}
# Integer value of a top-level JSON number field, or "" (fails closed).
jint() { local v; v="$(jtop "$1" "$2")" || return 0; [[ "$v" =~ ^l:(-?[0-9]+)$ ]] && printf '%s' "${BASH_REMATCH[1]}"; }
# P1.5 evidence. step <name> records the device clock; evidence <name> then saves, WITHOUT
# clearing any buffer: logcat -b all since (step start - 2 s), dumpsys activity services /
# exit-info / processes, dumpsys package, and the pids — to $EVDIR/NN-<name>.*.txt — and
# copies the relevant lines into the main log. Evidence only; it never decides a row.
EVDIR="${EVDIR:-.}"; STEP_T=""; EVID_N=0
EVID_RE="${PKG//./\\.}|FoxCoreService|am_proc_(start|died|bound)|am_kill|am_crash|bindService|Unable to (launch|start)|bad process|[Bb]ad proc|Reject|MIUILOG|AutoStart|Greezer|ProcessManager|ProcessPolicy|ActiveServices|ServiceRecord|NetworkPolicy|AethoneFox|lowmemorykiller|lmkd"
step() { local t; t="$(adb shell date +%s 2>/dev/null | tr -d '\r')"; if [[ "$t" =~ ^[0-9]+$ ]]; then STEP_T="$t"; else STEP_T=""; fi; }
evidence() {
  local name="$1" base since n
  # Numbered from the files already written (evidence may run inside a $(...) subshell).
  EVID_N=$(( $(find "$EVDIR" -maxdepth 1 -name '*.logcat.txt' 2>/dev/null | wc -l) + 1 ))
  base="$EVDIR/$(printf '%02d' "$EVID_N")-$(printf '%s' "$name" | tr -c 'A-Za-z0-9_-' '_' | cut -c1-48)"
  since=""; [ -n "$STEP_T" ] && since="$((STEP_T-2)).000"
  say "---- evidence ($name) since=${since:-<buffer start>} files=$base.*.txt ----"
  if [ -n "$since" ]; then adb logcat -d -b all -v threadtime -T "$since" > "$base.logcat.txt" 2>&1; fi
  n="$(grep -c . "$base.logcat.txt" 2>/dev/null)"
  if [ -z "$since" ] || [ "${n:-0}" -lt 2 ]; then adb logcat -d -b all -v threadtime > "$base.logcat.txt" 2>&1; fi
  adb shell dumpsys activity services "$PKG" > "$base.services.txt" 2>&1
  adb shell dumpsys activity exit-info "$PKG" > "$base.exit-info.txt" 2>&1
  adb shell dumpsys activity processes > "$base.processes.txt" 2>&1
  adb shell dumpsys package "$PKG" > "$base.package.txt" 2>&1
  { echo "main=$(adb shell pidof "$PKG" | tr -d '\r') fox=$(adb shell pidof "$PKG:fox" | tr -d '\r')"
    adb shell ps -A -o PID,PPID,USER,STAT,NAME 2>&1 | tr -d '\r' | grep -F "$PKG"; } > "$base.pids.txt" 2>&1
  tr -d '\r' < "$base.logcat.txt" | grep -E "$EVID_RE" | tail -n "${EVIDENCE_LINES:-120}" | while IFS= read -r l; do say "  | $l"; done
  say "  [pids] $(head -1 "$base.pids.txt")"
  tr -d '\r' < "$base.services.txt" | grep -E "FoxCoreService|ServiceRecord|restart|crash|bindings|app=|createTime|executing" | head -n 30 | while IFS= read -r l; do say "  [services] $l"; done
  tr -d '\r' < "$base.exit-info.txt" | grep -E -A4 ":fox" | head -n 30 | while IFS= read -r l; do say "  [exit-info] $l"; done
  say "---- end evidence ($name) ----"
}
# Bring the app to the foreground (launcher activity) and confirm readiness (P1.4):
#   rc 0 = main process alive, receiver answers AND reports importance 100 (foreground);
#   rc 2 = receiver answers but the process is NOT foreground (FG_IMP holds its importance);
#   rc 1 = receiver never answered (harness/readiness failure, not an app verdict).
# A process that exists only to run a broadcast is a background process: Android app-standby /
# background network policy and OEM process-start rules apply to it (device A12b: importance 300,
# standby bucket 40, uid_blocked=true).
FG_IMP=""; FG_WHY=""
fg() {
  local comp n r pid imp
  FG_IMP=""; FG_WHY=""
  adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1
  comp="$(adb shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$PKG" | tr -d '\r' | tail -1)"
  if [[ "$comp" =~ ^${PKG//./\\.}/[A-Za-z0-9_.]+$ ]]; then adb shell am start -W -n "$comp" >/dev/null 2>&1
  else say "fg: no launcher activity resolved for $PKG (got '$comp')"; FG_WHY="no launcher activity"; fi
  for n in 1 2 3 4 5 6; do
    sleep 2
    pid="$(adb shell pidof "$PKG" | tr -d '\r')"
    if ! [[ "$pid" =~ ^[0-9]+$ ]]; then FG_WHY="main process not running (pidof='$pid')"; continue; fi
    r="$(CMD_WAIT=15 cmd ping)"
    if ! oktop "$r"; then FG_WHY="main pid $pid up, receiver silent (am broadcast: ${LAST_BC:-<none>})"; continue; fi
    imp="$(jint importance "$r")"; FG_IMP="$imp"
    if [ "$imp" = 100 ]; then say "app foreground + receiver ready (try $n, pid $pid)"; return 0; fi
    FG_WHY="receiver up but importance=${imp:-?} (not foreground)"
  done
  say "fg: NOT ready after 6 tries: $FG_WHY; resumed: $(adb shell dumpsys activity activities 2>/dev/null | tr -d '\r' | grep -m1 -E 'mResumedActivity|topResumedActivity' | sed 's/^ *//')"
  [ -n "$FG_IMP" ] && return 2
  return 1
}
# Readiness verdict for a row: prints "" when ready, else "BLOCKED (<why>)".
need_fg() { fg; case $? in 0) echo "" ;; 2) echo "BLOCKED (app not foreground: $FG_WHY)" ;; *) echo "BLOCKED (harness/readiness: $FG_WHY)" ;; esac; }
foxpid() { adb shell pidof "$PKG:fox" | tr -d '\r'; }
isnum() { [[ "$1" =~ ^[1-9][0-9]*$ ]]; }
# Wait (bounded: $2 half-second polls) until pid $1 is no longer :fox; rc 0 = gone.
wait_gone() { local i; for ((i=0; i<${2:-10}; i++)); do [ "$(foxpid)" != "$1" ] && return 0; sleep 0.5; done; [ "$(foxpid)" != "$1" ]; }


# ---------------------------------------------------------------- M3 helpers (pure, self-tested)
# Lock line for an ABI: "<sha256> <size>" or "" (fails closed on a malformed line).
lock_sha() { awk -v a="$1" '$1==a && NF==4 && $2 ~ /^[0-9a-f]{64}$/ && $3 ~ /^[1-9][0-9]*$/ {print $2" "$3; f=1} END{exit !f}' "${2:-$LOCK}"; }
lock_version() { sed -n 's/^version=//p' "${1:-$LOCK}" | head -1; }
# B4: in-app view of the bundled library: present, the pinned sha256, NOT writable by the app.
core_verdict() {
  local r="$1" want="$2"
  [ -n "$r" ] || { echo "BLOCKED (harness/readiness: no core reply)"; return; }
  oktop "$r" || { echo "FAIL (core not present) $r"; return; }
  [ "$(jtop sha256 "$r")" = "s:$want" ] || { echo "FAIL (sha256 != lock $want) $r"; return; }
  [ "$(jtop writable_by_app "$r")" = "l:false" ] || { echo "FAIL (library writable by the app) $r"; return; }
  case "$(jtop path "$r")" in s:/data/app/*/lib/*/libfoxcore.so) ;; *) echo "FAIL (not in the system-extracted nativeLibraryDir) $r"; return ;; esac
  echo PASS
}
# B8: n concurrent status calls all answered OK by ONE :fox pid.
conc_verdict() {
  local r="$1" n
  [ -n "$r" ] || { echo "BLOCKED (harness/readiness: no concurrent reply)"; return; }
  oktop "$r" || { echo "FAIL $r"; return; }
  n="$(jint n "$r")"
  [ -n "$n" ] && [ "$(jint answered "$r")" = "$n" ] && [ "$(jint ok_count "$r")" = "$n" ] || { echo "FAIL (not every call answered OK) $r"; return; }
  echo "PASS (n=$n ms=$(jint ms "$r"))"
}
# B5: after the migration there is no dynamic store left (cores/, staging/, state.json).
migrate_verdict() {
  local r="$1"
  [ -n "$r" ] || { echo "BLOCKED (harness/readiness: no migrate reply)"; return; }
  oktop "$r" || { echo "FAIL (migration did not run) $r"; return; }
  grep -qE '"(cores/|staging/|state\.json [0-9])' <<<"$r" && { echo "FAIL (dynamic store left behind) $r"; return; }
  echo "PASS"
}
# Proportional set size (KB) of "$PKG:fox" from dumpsys meminfo, or "".
pss_of() { sed -n 's/^ *TOTAL PSS: *\([0-9][0-9]*\).*/\1/p' <<<"$1" | head -1; }
summary() {
  local id v c np=0 nf=0 nb=0 nn=0 ns=0
  say ""; say "SUMMARY ($LOG)"
  for id in "${ORDER[@]}"; do
    v="${RES[$id]:-NOT TESTED (row never reached)}"
    case "$(vclass "$v")" in PASS) np=$((np+1)) ;; FAIL) nf=$((nf+1)) ;; BLOCKED) nb=$((nb+1)) ;; NOT_TESTED) nn=$((nn+1)) ;; SKIP) ns=$((ns+1)) ;; esac
    say "  $id ${LBL[$id]:-}: $v"
  done
  say "COUNTS: PASS=$np FAIL=$nf BLOCKED=$nb NOT_TESTED=$nn SKIP=$ns (of ${#ORDER[@]})"
  if [ "$nf" -gt 0 ]; then say "OVERALL: FAIL"; return 1; fi
  if [ $((nb+nn)) -gt 0 ]; then say "OVERALL: INCOMPLETE (no FAIL; BLOCKED/NOT TESTED rows remain)"; return 3; fi
  say "OVERALL: PASS"; return 0
}

# ---------------------------------------------------------------- self-tests (no device)
if [ "${FOX_BUNDLED_SELFTEST:-}" = 1 ]; then
  st=0; npass=0
  t()  { if "$@"; then npass=$((npass+1)); echo "ok   $*"; else st=1; echo "FAIL $*"; fi; }
  nt() { if "$@"; then st=1; echo "FAIL (accepted) $*"; else npass=$((npass+1)); echo "ok   refused: $*"; fi; }
  L="$EVDIR/lock"; W="81e0addc0783f3c3c11c53068dd7159d83d5301a335d83ed49889232d715e01f"
  printf 'version=0.1.0-poc\narm64-v8a %s 3456376 https://x/a.so\nx86_64 zz 1 https://x/b.so\n' "$W" > "$L"
  t [ "$(lock_sha arm64-v8a "$L")" = "$W 3456376" ]
  nt lock_sha x86_64 "$L"                                  # malformed hash
  nt lock_sha mips "$L"
  t [ "$(lock_version "$L")" = 0.1.0-poc ]
  t [ -n "$(lock_sha arm64-v8a)" ]                         # the real lock has the device-tested core
  t [ "$(lock_sha arm64-v8a | cut -d' ' -f1)" = "$W" ]
  C="{\"ok\":true,\"path\":\"/data/app/~~a==/com.chakcaad.aethone.da-b==/lib/arm64/libfoxcore.so\",\"size\":3456376,\"sha256\":\"$W\",\"writable_by_app\":false,\"abi\":\"arm64-v8a\"}"
  t [ "$(core_verdict "$C" "$W")" = PASS ]
  nt [ "$(core_verdict "${C/\"writable_by_app\":false/\"writable_by_app\":true}" "$W")" = PASS ]
  nt [ "$(core_verdict "${C/$W/0000}" "$W")" = PASS ]
  nt [ "$(core_verdict "${C/\/data\/app\//\/data\/user\/0\/}" "$W")" = PASS ]   # a copy in app data
  nt [ "$(core_verdict '{"ok":false,"error":"E_NO_CORE: x"}' "$W")" = PASS ]
  t [ "$(core_verdict "" "$W")" = "BLOCKED (harness/readiness: no core reply)" ]
  t [ "$(conc_verdict '{"ok":true,"n":8,"answered":8,"ok_count":8,"pids":[2183],"errors":[],"ms":40}')" = "PASS (n=8 ms=40)" ]
  nt [ "$(conc_verdict '{"ok":true,"n":8,"answered":7,"ok_count":7,"pids":[2183],"errors":[],"ms":40}')" = "PASS (n=8 ms=40)" ]
  nt [ "$(conc_verdict '{"ok":false,"n":8,"answered":8,"ok_count":8,"pids":[1,2],"errors":[],"ms":40}' | cut -c1-4)" = PASS ]
  t [ "$(migrate_verdict '{"ok":true,"report":{},"legacy":["legacy/","legacy/dynamic-state.json 300","health.json 80"]}')" = PASS ]
  nt [ "$(migrate_verdict '{"ok":true,"report":{},"legacy":["cores/","legacy/"]}')" = PASS ]
  nt [ "$(migrate_verdict '{"ok":true,"report":{},"legacy":["state.json 300"]}')" = PASS ]
  nt [ "$(migrate_verdict '{"ok":false}')" = PASS ]
  t native_ok '{"ok":true,"pid":2183,"json":"{\"version\":\"0.1.0-poc\",\"api\":1,\"bundled\":true,\"fresh_load\":false}","error":null}'
  nt native_ok '{"ok":true,"pid":2183,"json":"{\"version\":\"0.2.0\",\"api\":1}","error":null}'
  nt native_ok '{"ok":true,"ok":true,"json":"{\"version\":\"0.1.0-poc\",\"api\":1}"}'
  t [ "$(pss_of $'** MEMINFO in pid 2183 [com.chakcaad.aethone.da:fox] **\n           TOTAL PSS:    48609            TOTAL RSS:   129404')" = 48609 ]
  t [ -z "$(pss_of 'No process found for: x')" ]
  # The script never runs destructive commands (outside this self-test block).
  PROD="$(sed '/^if \[ "\${FOX_BUNDLED_SELFTEST:-}" = 1 \]; then$/,/^fi$/d' "$0" | grep -v '^ *#')"
  t [ "$(printf '%s\n' "$PROD" | grep -cE 'pm clear|pm uninstall|adb uninstall|adb install[^|]* -d( |$)|force-stop|logcat -c|cmd remove|cmd rollback|rm -rf /data')" = 0 ]
  nt [ "$(printf 'adb install -r -d x.apk\n' | grep -cE 'adb install[^|]* -d( |$)')" = 0 ]
  rm -rf "$EVDIR"
  echo "SELFTEST: $npass passed, $([ $st = 0 ] && echo 0 || echo some) failed"; exit $st
fi

# ---------------------------------------------------------------- device run
SDK="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
ABI="$(adb shell getprop ro.product.cpu.abi | tr -d '\r')"
MODEL="$(adb shell getprop ro.product.model | tr -d '\r')"
WANT="$(lock_sha "$ABI" | cut -d' ' -f1)"
say "device $SERIAL model=$MODEL sdk=$SDK abi=$ABI apk=$APK sha256=$(sha256sum "$APK" | cut -c1-64) lock=$(lock_version) want=${WANT:-<abi not in lock>} evidence=$EVDIR"

# B1 the APK carries the pinned core for this ABI (bytes compared with the lock, offline)
if [ -z "$WANT" ]; then mark B1 "APK carries lib/$ABI/libfoxcore.so = lock" "FAIL (device ABI $ABI not in the lock)"
else
  got="$(unzip -p "$APK" "lib/$ABI/libfoxcore.so" 2>/dev/null | sha256sum | cut -c1-64)"
  if [ "$got" = "$WANT" ]; then mark B1 "APK carries lib/$ABI/libfoxcore.so = lock" PASS
  else mark B1 "APK carries lib/$ABI/libfoxcore.so = lock" "FAIL (sha256 in APK $got)"; fi
fi

# B2 install as an UPDATE (-r). A refusal stops the run — never uninstall, never clear data.
before_ver="$(adb shell dumpsys package "$PKG" | tr -d '\r' | sed -n 's/^ *versionCode=\([0-9]*\).*/\1/p' | head -1)"
out="$(adb install -r "$APK" 2>&1 | tr -d '\r')"
if grep -q '^Success' <<<"$out"; then mark B2 "install -r (update, data kept)" "PASS (previous versionCode=${before_ver:-none: clean install})"
else
  mark B2 "install -r (update, data kept)" "BLOCKED ($(grep -oE 'INSTALL_[A-Z_]+' <<<"$out" | head -1): $out)"
  say "STOP: the device refused the update. If it says INSTALL_FAILED_UPDATE_INCOMPATIBLE the installed"
  say "      $PKG was signed with another key; installing would need an UNINSTALL (app data and Fox"
  say "      history lost). This script does not do that. Use PKG=com.chakcaad.aethone.dam or a build"
  say "      signed with the installed key."
  summary; exit 4
fi
adb shell setprop debug.aethone.foxpoc 1
fg
r="$(cmd enable)"; oktop "$r" && mark B3 "enable (debug)" PASS || mark B3 "enable (debug)" "FAIL $r"

# B4 the library as the installed app sees it (system-extracted, pinned bytes, read-only to the app)
mark B4 "bundled library in nativeLibraryDir, pinned, read-only" "$(core_verdict "$(cmd core)" "$WANT")"

# B5 legacy dynamic store migrated (history kept in legacy/, binaries gone)
r="$(cmd migrate)"; mark B5 "dynamic store migrated, history kept" "$(migrate_verdict "$r")"

# B6 cold start of :fox + health (load + start + status + stop) with no download
p0="$(foxpid)"
step; r="$(cmd health)"; p1="$(jint pid "$r")"
if oktop "$r" && isnum "$p1"; then mark B6 "health (cold, no network step)" "PASS (pid $p1, $(jint ms "$r") ms$([ -n "$p0" ] && echo ", :fox was already running pid $p0"))"
elif [ -z "$r" ]; then mark B6 "health (cold, no network step)" "BLOCKED (harness/readiness: no health reply)"
else evidence "B6 health"; mark B6 "health (cold, no network step)" "FAIL $r"; fi

# B7 warm reuse: the next load binds the SAME :fox (no new process, core already mapped)
if passed B6; then
  r="$(cmd load)"; q="$(jint pid "$r")"
  if native_ok "$r" "$(lock_version)" && [ "$q" = "$p1" ] && grep -q 'fresh_load\\":false' <<<"$r"; then mark B7 "warm reuse (same pid, no reload)" "PASS (pid $q)"
  else mark B7 "warm reuse (same pid, no reload)" "FAIL (health pid $p1) $r"; fi
else mark B7 "warm reuse (same pid, no reload)" "BLOCKED (B6 not PASS)"; fi

# B8 concurrent requests on one session: serialised, all answered, one :fox
r="$(cmd start --ei port 0)"
if oktop "$r"; then
  mark B8 "8 concurrent requests, one :fox" "$(conc_verdict "$(cmd concurrent --ei n 8)")"
  cmd stop >/dev/null
else mark B8 "8 concurrent requests, one :fox" "BLOCKED (start failed: ${r:-no reply})"; fi

# B9 crash recovery: kill -9 the live :fox (own uid), the link reports it, the next health starts a new one
p="$(foxpid)"; mb="$(adb shell pidof "$PKG" | tr -d '\r')"
if ! isnum "$p"; then mark B9 "kill :fox -> recovery in a new process" "BLOCKED (no live :fox; pidof='$p')"
else
  step; sh_as "kill -9 $p" >/dev/null
  if ! wait_gone "$p" 10; then mark B9 "kill :fox -> recovery in a new process" "BLOCKED (kill -9 $p not effective)"
  else
    l="$(cmd link)"; r="$(cmd health)"; q="$(jint pid "$r")"; ma="$(adb shell pidof "$PKG" | tr -d '\r')"
    if [ "$(jtop connected "$l")" = "l:false" ] && oktop "$r" && isnum "$q" && [ "$q" != "$p" ] && [ "$mb" = "$ma" ]; then
      mark B9 "kill :fox -> recovery in a new process" "PASS (killed $p, new $q, main $ma unchanged)"
    else evidence "B9 recovery"; mark B9 "kill :fox -> recovery in a new process" "FAIL (killed $p) link=$l health=$r main $mb->$ma"; fi
  fi
fi

# B10 idle: the warm :fox from the last healthy check is retired after the TTL (M2.0a, 120 s)
p="$(foxpid)"
if ! isnum "$p"; then mark B10 "warm :fox retired after TTL" "BLOCKED (no warm :fox after B9)"
else
  meminfo="$(adb shell dumpsys meminfo "$PKG:fox" 2>/dev/null | tr -d '\r')"; PSS="$(pss_of "$meminfo")"
  say "B10: warm :fox pid $p PSS=${PSS:-?} KB; waiting ${TTL_WAIT}s (no other Fox request meanwhile)"
  sleep "$TTL_WAIT"
  q="$(foxpid)"
  if [ -z "$q" ]; then mark B10 "warm :fox retired after TTL" "PASS (pid $p gone after ${TTL_WAIT}s)"
  elif [ "$q" = "$p" ]; then evidence "B10 ttl"; mark B10 "warm :fox retired after TTL" "FAIL (pid $p still running after ${TTL_WAIT}s)"
  else mark B10 "warm :fox retired after TTL" "FAIL (unexpected new :fox $q)"; fi
  [ -n "$PSS" ] && mark B14 "warm :fox memory (dumpsys meminfo)" "PASS (measured PSS ${PSS} KB, informational; battery/CPU NOT measured)" \
    || mark B14 "warm :fox memory (dumpsys meminfo)" "BLOCKED (no meminfo for $PKG:fox)"
fi

# B16 (M3.2) START on a FRESH :fox needs no separate load: the client loads
# in that instance first (device B12 saw "E_IPC: core not loaded" after the
# system killed an empty :fox). Runs after B10, when no :fox is alive.
p="$(foxpid)"
r="$(cmd start --ei port 0)"; q="$(jint pid "$r")"; sp="$(jint session_port "$r")"
if oktop "$r" && isnum "$q" && [ "$q" != "$p" ] && isnum "$sp" && [ "$sp" -gt 0 ]; then
  mark B16 "start on a fresh :fox (implicit load)" "PASS (new pid $q$([ -n "$p" ] && echo ", previous $p"), bound port $sp)"
elif [ -z "$r" ]; then mark B16 "start on a fresh :fox (implicit load)" "BLOCKED (no reply)"
else evidence "B16 fresh start"; mark B16 "start on a fresh :fox (implicit load)" "FAIL $r"; fi

# B15 (M3.2) dynamic port: the session dials the port the core REALLY bound
# (device B12: listener 127.0.0.1:41853, probe dialled :0). Needs network for
# the HTTP step; a network problem is BLOCKED, never FAIL.
if passed B16; then
  r="$(cmd probe)"; pp="$(jint port "$r")"
  if oktop "$r" && [ "$pp" = "$sp" ]; then mark B15 "dynamic port (port 0) -> probe on the bound port" "PASS (bound $sp, probe $pp)"
  elif grep -q 'LOOPBACK_REFUSED' <<<"$r"; then evidence "B15 port"; mark B15 "dynamic port (port 0) -> probe on the bound port" "FAIL $r"
  elif [ -z "$r" ]; then mark B15 "dynamic port (port 0) -> probe on the bound port" "BLOCKED (no reply)"
  else mark B15 "dynamic port (port 0) -> probe on the bound port" "BLOCKED (probe not ok, likely network): $r"; fi
  cmd stop >/dev/null
else mark B15 "dynamic port (port 0) -> probe on the bound port" "BLOCKED (B16 not PASS)"; fi

# B11 first load with NO network (the core needs none now). Opt-in: toggles airplane mode.
if [ "${OFFLINE:-}" = 1 ]; then
  adb shell cmd connectivity airplane-mode enable >/dev/null 2>&1; sleep 3
  r="$(cmd health)"
  adb shell cmd connectivity airplane-mode disable >/dev/null 2>&1
  if oktop "$r"; then mark B11 "health with airplane mode on" "PASS (pid $(jint pid "$r"))"; else mark B11 "health with airplane mode on" "FAIL ${r:-no reply}"; fi
else mark B11 "health with airplane mode on" "NOT TESTED (needs OFFLINE=1: changes device state)"; fi

# B12 other engines / hybrid routing untouched while Fox runs: needs a live VPN session.
mark B12 "Aether/Tor/Psiphon/Lantern + hybrid routing unaffected" "NOT TESTED (needs a live VPN session with each engine; not automated here)"

# B13 off means off: after disable, :fox refuses to load
cmd disable >/dev/null
r="$(cmd load)"
if [ -n "$r" ] && ! oktop "$r" && grep -qE 'E_DISABLED|bind refused|null binding|E_IPC' <<<"$r"; then mark B13 "disabled -> no load" "PASS"
elif [ -z "$r" ]; then mark B13 "disabled -> no load" "BLOCKED (no reply)"
else mark B13 "disabled -> no load" "FAIL $r"; fi
[ -n "${RES[B14]:-}" ] || mark B14 "warm :fox memory (dumpsys meminfo)" "BLOCKED (B10 not reached)"
adb shell setprop debug.aethone.foxpoc 0
summary
exit $?
