#!/usr/bin/env bash
# Fox provider — Phase 1.1 device acceptance (docs/fox-device-acceptance.md).
# P1.3: every command reaches a stopped/cold app (--include-stopped-packages),
# the app is brought to the foreground after each install/force-stop (an
# app woken only by a broadcast can be denied network and process starts by
# the system/ROM), A4n proves direct GitHub HTTPS from the app's own UID with
# no VPN, A4 starts from a discarded local copy (trust kept) so its strict
# Activated/Staged check is meaningful, A7 checks the native api/version
# inside the reply's escaped "json" string.
# P1.5: no `adb logcat -c` anywhere (each reply is found by a per-command nonce), so the
# system_server / ROM evidence survives; the first bind refusal and every failed sensitive
# row save `logcat -b all` since the step start + dumpsys services / exit-info / processes /
# package + pids into fox-evidence-<serial>-<ts>/. Rows whose precondition was not
# established are BLOCKED (never FAIL, never PASS): A7b needs A7 + a live pid, A8 needs a
# session, A9 needs a live bound :fox and a proven kill, A10a = rebind after an intentional
# retire, A10b = rebind after a real kill, A11 = real cold start, A12/A12b need working IPC
# and an integrity verdict. Exit: 0 all PASS/SKIP, 1 any FAIL, 3 no FAIL but BLOCKED/NOT TESTED.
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
# M2.0b: the parallel test install com.chakcaad.aethone.dam (same code, own data) is also allowed.
case "$PKG" in com.chakcaad.aethone.da|com.chakcaad.aethone.dam) ;; *) echo "refusing: PKG must be com.chakcaad.aethone.da or .dam (got $PKG)" >&2; exit 2 ;; esac
RCV="$PKG/com.chakcaad.aethone.fox.FoxPocReceiver"
ACTION="com.chakcaad.aethone.FOX_POC"
if [ "${FOX_ACCEPTANCE_SELFTEST:-}" = 1 ]; then
  SERIAL=selftest; LOG=/dev/null
else
  APK="${APK:?set APK=<debug apk>}"
  SERIAL="$(adb get-serialno)"
  TS="$(date +%Y%m%d-%H%M%S)"
  LOG="fox-acceptance-${SERIAL}-${TS}.log"
  EVDIR="fox-evidence-${SERIAL}-${TS}"; mkdir -p "$EVDIR"
fi
declare -A RES LBL
# Every row, in report order (P1.5: stable ids; A10 split into A10a/A10b).
ORDER=(A1 A2 A3 A4n A4 A5 A6 A7 A7b A8 A10a A9 A10b A11 A12 A12b A13 A14 A15 A15b A16)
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
# A15b decision from one "state" reply (pure, self-tested): PASS only for a well-formed reply
# whose top-level active is the literal null; an empty reply is never taken as active=null.
a15b_verdict() {
  local r="$1" a
  [ -n "$r" ] || { echo "BLOCKED (harness/readiness: no state reply)"; return; }
  a="$(jtop active "$r")" || { echo "FAIL (malformed state reply) $r"; return; }
  [ "$a" = "l:null" ] && { echo PASS; return; }
  echo "FAIL (active=$a after remove+reinstall) $r"
}
# A14 decision (pure, self-tested; M2.0b): "remove" must drop every core and KEEP the trust
# state. $1 = the "trust" string from a state reply BEFORE remove, $2 = the remove reply.
a14_verdict() {
  local t0="$1" r="$2" t1
  [ -n "$r" ] || { echo "BLOCKED (harness/readiness: no remove reply)"; return; }
  [ "$(jtop ok "$r")" = "l:true" ] || { echo "FAIL (remove not ok) $r"; return; }
  [ "$(jtop cores_present "$r")" = "l:false" ] || { echo "FAIL (cores still present) $r"; return; }
  [ "$(jtop active "$r")" = "l:null" ] || { echo "FAIL (active not null) $r"; return; }
  t1="$(jtop trust "$r")" || { echo "FAIL (malformed remove reply) $r"; return; }
  [ -n "$t0" ] && [ "$t1" = "$t0" ] || { echo "FAIL (trust changed: before=${t0:-<none>} after=$t1) $r"; return; }
  echo PASS
}
foxpid() { adb shell pidof "$PKG:fox" | tr -d '\r'; }
isnum() { [[ "$1" =~ ^[1-9][0-9]*$ ]]; }
# Wait (bounded: $2 half-second polls) until pid $1 is no longer :fox; rc 0 = gone.
wait_gone() { local i; for ((i=0; i<${2:-10}; i++)); do [ "$(foxpid)" != "$1" ] && return 0; sleep 0.5; done; [ "$(foxpid)" != "$1" ]; }

# ---------------------------------------------------------------- P1.5 rows (self-tested)
# A7 = the production path right after the health check: bind (a new or the warm :fox) + load.
row_a7() {
  local r blk
  A7_PID=""
  passed A6 || { mark A7 "System.load + native call" "BLOCKED (A6 health not PASS: no healthy core)"; return; }
  blk="$(need_fg)"; [ -n "$blk" ] && { mark A7 "System.load + native call" "$blk"; return; }
  step; r="$(cmd load)"
  A7_PID="$(jint pid "$r")"
  if [ -z "$r" ]; then mark A7 "System.load + native call" "BLOCKED (harness/readiness: no load reply)"
  elif native_ok "$r"; then mark A7 "System.load + native call" "PASS (fox pid=$A7_PID fresh_load=$(jtop fresh_load "$(jstr json "$r")" 2>/dev/null))"
  else evidence "A7 load"; mark A7 "System.load + native call" "FAIL $r"; fi
}
# A7b only with A7 PASS and the replying pid alive; never `cat /proc//maps`.
row_a7b() {
  local live maps
  passed A7 || { mark A7b "mapped from app-private store in :fox" "BLOCKED (A7 not PASS)"; return; }
  isnum "${A7_PID:-}" || { mark A7b "mapped from app-private store in :fox" "BLOCKED (no valid :fox pid in the load reply: '${A7_PID:-}')"; return; }
  live="$(foxpid)"
  [ "$live" = "$A7_PID" ] || { mark A7b "mapped from app-private store in :fox" "BLOCKED (:fox pid $A7_PID not running; pidof='$live')"; return; }
  maps="$(sh_as "cat /proc/$A7_PID/maps" | grep libfoxcore | head -1)"
  if [[ "$maps" == *"/no_backup/fox/cores/"* ]]; then mark A7b "mapped from app-private store in :fox" PASS
  else mark A7b "mapped from app-private store in :fox" "FAIL (pid $A7_PID maps: '${maps:-<no libfoxcore mapping>}')"; fi
}
# A8 needs a loaded core; a start that fails at IPC is BLOCKED with its own cause, and the
# SOCKS probe runs only with a real session.
row_a8() {
  local r r3
  passed A7 || { mark A8 "IPC + loopback SOCKS (auth, TCP-only)" "BLOCKED (A7 not PASS: no loaded core)"; return; }
  step; r="$(cmd start)"
  if [ -z "$r" ]; then mark A8 "IPC + loopback SOCKS (auth, TCP-only)" "BLOCKED (harness/readiness: no start reply)"; return; fi
  if ! oktop "$r"; then
    if grep -q 'E_IPC' <<<"$r"; then evidence "A8 start"; mark A8 "IPC + loopback SOCKS (auth, TCP-only)" "BLOCKED (start failed at IPC: $r)"
    else mark A8 "IPC + loopback SOCKS (auth, TCP-only)" "FAIL (start: $r)"; fi
    return
  fi
  cmd link >/dev/null
  r3="$(cmd probe)"
  if [ -z "$r3" ]; then mark A8 "IPC + loopback SOCKS (auth, TCP-only)" "BLOCKED (harness/readiness: no probe reply)"
  elif oktop "$r3"; then mark A8 "IPC + loopback SOCKS (auth, TCP-only)" PASS
  else mark A8 "IPC + loopback SOCKS (auth, TCP-only)" "FAIL $r3"; fi
}
# A10a: rebind after an INTENTIONAL retire (MSG_SHUTDOWN, the mechanism the health check used
# in P1.4 and still uses on failure / core switch): the retired pid must exit by itself and the
# next load must run in a NEW pid.
row_a10a() {
  local p r n q blk L="rebind after intentional retire (new :fox)"
  p="$(foxpid)"
  isnum "$p" || { mark A10a "$L" "BLOCKED (no live :fox to retire; pidof='$p')"; return; }
  blk="$(need_fg)"; [ -n "$blk" ] && { mark A10a "$L" "$blk"; return; }
  step; r="$(cmd shutdown)"
  if [ -z "$r" ]; then mark A10a "$L" "BLOCKED (harness/readiness: no shutdown reply)"; return; fi
  oktop "$r" || { mark A10a "$L" "FAIL (shutdown reply) $r"; return; }
  if ! wait_gone "$p" 16; then evidence "A10a retire"; mark A10a "$L" "FAIL (retired :fox $p still running 8 s after SHUTDOWN)"; return; fi
  n="$(cmd load)"; q="$(jint pid "$n")"
  if [ -z "$n" ]; then mark A10a "$L" "BLOCKED (harness/readiness: no load reply)"
  elif native_ok "$n" && isnum "$q" && [ "$q" != "$p" ]; then mark A10a "$L" "PASS (old=$p new=$q)"
  elif native_ok "$n"; then mark A10a "$L" "FAIL (load ok but pid not new: old=$p new=$q)"
  else evidence "A10a rebind"; mark A10a "$L" "FAIL (old=$p exited; rebind: $n)"; fi
}
# A9: a REAL kill of a live, bound :fox. No pid, client not bound, or a kill that does not take
# effect = BLOCKED (precondition), never PASS.
row_a9() {
  local p l0 r L="force-kill live :fox, no false Connected"
  A9_PID=""
  p="$(foxpid)"
  isnum "$p" || { mark A9 "$L" "BLOCKED (no live :fox pid to kill; pidof='$p')"; return; }
  l0="$(cmd link)"
  case "$(jtop state "$l0")" in
    s:BOUND|s:LOADED|s:RUNNING) ;;
    *) mark A9 "$L" "BLOCKED (client not bound to :fox before the kill: ${l0:-no link reply})"; return ;;
  esac
  step; sh_as "kill -9 $p" >/dev/null
  if ! wait_gone "$p" 10; then evidence "A9 kill"; mark A9 "$L" "BLOCKED (kill -9 $p not effective: pid still running)"; return; fi
  A9_PID="$p"
  r="$(cmd link)"
  if [ -z "$r" ]; then mark A9 "$L" "BLOCKED (harness/readiness: no link reply)"
  elif [ "$(jtop connected "$r")" = "l:false" ]; then mark A9 "$L" "PASS (killed pid $p; link $(jtop state "$r"))"
  else mark A9 "$L" "FAIL (after kill of $p) $r"; fi
}
# A10b: rebind after the real kill of A9, main process unchanged, NEW pid.
row_a10b() {
  local blk mb ma r q bi L="rebind after force-kill (new :fox)"
  if ! passed A9 || ! isnum "${A9_PID:-}"; then mark A10b "$L" "BLOCKED (A9 did not prove a real kill)"; return; fi
  blk="$(need_fg)"; [ -n "$blk" ] && { mark A10b "$L" "$blk"; return; }
  mb="$(adb shell pidof "$PKG" | tr -d '\r')"
  step; r="$(cmd load)"; q="$(jint pid "$r")"
  ma="$(adb shell pidof "$PKG" | tr -d '\r')"
  if [ -z "$r" ]; then mark A10b "$L" "BLOCKED (harness/readiness: no load reply)"
  elif native_ok "$r" && isnum "$q" && [ "$q" != "$A9_PID" ] && [ "$mb" = "$ma" ]; then mark A10b "$L" "PASS (killed=$A9_PID new=$q main=$ma)"
  elif native_ok "$r" && [ "$mb" != "$ma" ]; then mark A10b "$L" "FAIL (main process changed $mb -> $ma)"
  elif native_ok "$r"; then mark A10b "$L" "FAIL (load ok but pid not new: killed=$A9_PID new=$q)"
  else bi="$(cmd bindinfo)"; evidence "A10b rebind"; mark A10b "$L" "FAIL $r | bindinfo $bi"; fi
}
# A11 decision from one state reply (pure).
a11_verdict() {
  local r="$1"
  [ -n "$r" ] || { echo "BLOCKED (harness/readiness: no state reply after cold start)"; return; }
  [ "$(jtop active "$r")" = "o" ] || { echo "FAIL (no active core after cold start) $r"; return; }
  if grep -q '"healthy":true' <<<"$r" && [ "$(jtop active_verifies "$r")" = "l:true" ]; then echo PASS; else echo "FAIL (state after cold start) $r"; fi
}
# A11: force-stop, then a REAL cold start through the launcher (MIUI does not cold-start a
# stopped app for a broadcast: P1.4 got NO RESULT), receiver ping, then state.
row_a11() {
  local before after blk i r L="state persists across force-stop + cold start"
  before="$(adb shell pidof "$PKG" | tr -d '\r')"
  adb shell am force-stop "$PKG"
  for i in 1 2 3 4 5 6 7 8 9 10; do [ -z "$(adb shell pidof "$PKG" | tr -d '\r')" ] && break; sleep 0.5; done
  blk="$(need_fg)"
  if [[ "$blk" == "BLOCKED (harness"* ]]; then evidence "A11 cold start"; mark A11 "$L" "$blk"; return; fi
  after="$(adb shell pidof "$PKG" | tr -d '\r')"
  if [ -n "$before" ] && [ "$before" = "$after" ]; then mark A11 "$L" "BLOCKED (not a cold start: main pid unchanged $before)"; return; fi
  r="$(cmd state)"
  mark A11 "$L" "$(a11_verdict "$r")"
}
# A12 precondition: IPC + load proven in this run (A10b, A10a or A7 PASS). "" = ready.
a12_prereq() {
  if passed A10b || passed A10a || passed A7; then echo ""; else echo "BLOCKED (no PASS of A7/A10a/A10b: IPC + load not proven, integrity check unreachable)"; fi
}
# A12b precondition: a proven tamper AND A12 reached the integrity verdict (E_INTEGRITY seen).
a12b_prereq() {
  [ "${1:-0}" = 1 ] || { echo "BLOCKED (A12 did not apply a proven tamper)"; return; }
  [ "${2:-0}" = 1 ] || { echo "BLOCKED (A12 never reached the integrity check)"; return; }
  echo ""
}
# Fixed-order summary with separate counts; rc 0 = all PASS/SKIP, 1 = any FAIL, 3 = otherwise.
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
  # P1.4 A15b decision: an empty / malformed reply is never "active=null".
  t [ "$(a15b_verdict '{"enabled":false,"active":null,"pending":null}')" = PASS ]
  # A14 (M2.0b): cores gone, active null, trust unchanged
  TS='s:FoxTrustState(minAcceptedSerial=2, revokedKeyIds=[])'
  RM='{"ok":true,"store_exists":true,"cores_present":false,"active":null,"trust":"FoxTrustState(minAcceptedSerial=2, revokedKeyIds=[])"}'
  t [ "$(a14_verdict "$TS" "$RM")" = PASS ]
  nt [ "$(a14_verdict "$TS" '{"ok":true,"store_exists":false}')" = PASS ]                       # old whole-root delete
  nt [ "$(a14_verdict "$TS" "${RM/minAcceptedSerial=2/minAcceptedSerial=0}")" = PASS ]          # trust reset
  nt [ "$(a14_verdict "$TS" "${RM/\"cores_present\":false/\"cores_present\":true}")" = PASS ] # cores left
  nt [ "$(a14_verdict "$TS" "${RM/\"active\":null/\"active\":{\"serial\":2}}")" = PASS ]  # active kept
  nt [ "$(a14_verdict "$TS" "${RM/\"ok\":true/\"ok\":false}")" = PASS ]
  nt [ "$(a14_verdict "" "$RM")" = PASS ]                                                         # no baseline
  t [ "$(a14_verdict "$TS" "")" = "BLOCKED (harness/readiness: no remove reply)" ]
  t [ "$(a15b_verdict '')" = "BLOCKED (harness/readiness: no state reply)" ]
  nt [ "$(a15b_verdict '{"active":{"serial":2}}')" = PASS ]
  nt [ "$(a15b_verdict '{"active":null,"active":null}')" = PASS ]
  nt [ "$(a15b_verdict 'active=null')" = PASS ]
  t [ "$(jint importance '{"ok":true,"importance":300}')" = 300 ]
  t [ -z "$(jint importance '{"ok":true,"importance":"100"}')" ]
  # P1.4 readiness sequence against a deterministic fake device (no adb, no sleeping):
  # FAKE_UP_AFTER = pidof calls before the main process exists; FAKE_PING_AFTER = pings before
  # the receiver answers; FAKE_IMP = importance it reports; FAKE_STATE = the state reply.
  FK="$(mktemp -d)"; LOG=/dev/null; EVDIR="$FK/ev"; mkdir -p "$EVDIR"
  sleep() { :; }
  # Deterministic fake device (no adb, no sleeping). Knobs (env): FAKE_UP_AFTER = pidof calls
  # before the main process exists; FAKE_PING_AFTER = pings before the receiver answers;
  # FAKE_IMP = importance; FAKE_STATE = state reply. Files: $FK/reply.<cmd> = canned reply of
  # <cmd> (absent = receiver silent for it); $FK/foxpid = live :fox pid; $FK/kill_works;
  # $FK/shutdown_exits; $FK/load_pid = pid a load starts. Every call is logged in $FK/calls.
  adb() {
    local all="$*" n c nonce rep
    echo "$all" >> "$FK/calls"
    case "$all" in
      "logcat -c") echo "logcat -c" >> "$FK/forbidden"; return 1 ;;
      "logcat -d -s AethoneFoxPoc:I") cat "$FK/log" 2>/dev/null ;;
      "logcat -d -b all -v threadtime"*) echo "12-19 20:02:16.000  2823  2939 W ActivityManager: Unable to launch app fake for service (selftest)"; echo "12-19 20:02:16.001  2823  2939 I am_proc_died: [0,1,fake:fox,905,19]" ;;
      "shell date +%s") echo 1766160000 ;;
      "shell dumpsys activity services $PKG") echo "  * ServiceRecord{x u0 $PKG/com.chakcaad.aethone.fox.FoxCoreService}" ;;
      "shell dumpsys activity exit-info $PKG") printf '%s\n' "  ApplicationExitInfo #0:" "    process=$PKG:fox reason=2 (SIGNALED)" ;;
      "shell dumpsys activity processes"|"shell dumpsys package $PKG") echo "fake dumpsys" ;;
      "shell ps -A -o PID,PPID,USER,STAT,NAME") echo "4242 1 u0_a960 S $PKG" ;;
      "shell input keyevent"*) : ;;
      "shell cmd package resolve-activity"*) echo "$PKG/com.chakcaad.aethone.MainActivity" ;;
      "shell am start -W -n $PKG/"*) echo started >> "$FK/starts" ;;
      "shell am force-stop $PKG") rm -f "$FK/starts" "$FK/foxpid"; echo $(( $(cat "$FK/gen" 2>/dev/null || echo 0) + 1 )) > "$FK/gen" ;;
      "shell pidof $PKG:fox") cat "$FK/foxpid" 2>/dev/null || true ;;
      "shell pidof $PKG")
        n=$(( $(cat "$FK/pidof" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$FK/pidof"
        [ "$n" -gt "${FAKE_UP_AFTER:-0}" ] && [ -s "$FK/starts" ] && echo $((4242 + $(cat "$FK/gen" 2>/dev/null || echo 0))) || true ;;
      "shell run-as $PKG sh -c 'kill -9 "*) [ -e "$FK/kill_works" ] && rm -f "$FK/foxpid"; : ;;
      "shell run-as $PKG sh -c 'cat /proc/"*) echo "7f00-7f10 r-xp 0 fd:4f 12 /data/data/$PKG/no_backup/fox/cores/2-81e0addc/arm64-v8a/libfoxcore.so" ;;
      "shell dumpsys activity activities") echo "  mResumedActivity: fake" ;;
      "shell am broadcast --include-stopped-packages -a $ACTION -n $RCV --es cmd "*)
        echo "$all" >> "$FK/bcasts"
        [[ "$all" =~ --es\ cmd\ ([a-z]+)\ --es\ nonce\ ([A-Za-z0-9_-]+) ]] || { echo "fake adb: broadcast without nonce: $all" >&2; return 1; }
        c="${BASH_REMATCH[1]}"; nonce="${BASH_REMATCH[2]}"; rep=""
        case "$c" in
          ping)
            n=$(( $(cat "$FK/pings" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$FK/pings"
            [ "$n" -gt "${FAKE_PING_AFTER:-0}" ] && rep="{\"ok\":true,\"pid\":4242,\"importance\":${FAKE_IMP:-100},\"standby_bucket\":10,\"uid_blocked\":false}" ;;
          state) rep="${FAKE_STATE:-}" ;;
          *) [ -e "$FK/reply.$c" ] && rep="$(cat "$FK/reply.$c")" ;;
        esac
        case "$c" in
          shutdown) [ -e "$FK/shutdown_exits" ] && rm -f "$FK/foxpid" ;;
          load) [ -s "$FK/load_pid" ] && cp "$FK/load_pid" "$FK/foxpid" ;;
        esac
        [ -n "$rep" ] && echo "I AethoneFoxPoc: RESULT $c n=$nonce $rep" >> "$FK/log"
        echo "Broadcast completed: result=0" ;;
      *) echo "fake adb: unexpected: $all" >&2; return 1 ;;
    esac
  }
  scen() { rm -rf "${FK:?}"/*; mkdir -p "$EVDIR"; RES=(); LBL=(); A7_PID=""; A9_PID=""
           FAKE_UP_AFTER=$1 FAKE_PING_AFTER=$2 FAKE_IMP=$3 FAKE_STATE=$4 CMD_WAIT=1; export FAKE_UP_AFTER FAKE_PING_AFTER FAKE_IMP FAKE_STATE CMD_WAIT; }
  a15b_seq() { local b r; b="$(need_fg 2>/dev/null)"; if [[ "$b" == "BLOCKED (harness"* ]]; then echo "$b"; return; fi; r="$(cmd state 2>/dev/null)"; a15b_verdict "$r"; }
  # slow cold start: process up on the 2nd look, receiver on the 3rd ping, then state -> PASS
  scen 1 2 100 '{"enabled":false,"active":null}'
  t [ "$(a15b_seq)" = PASS ]
  t grep -q started "$FK/starts"                                        # launched explicitly
  t [ "$(grep -c -- '--es cmd ping' "$FK/bcasts")" -ge 1 ]
  t [ "$(grep -n -- '--es cmd state' "$FK/bcasts" | cut -d: -f1)" -gt "$(grep -n -- '--es cmd ping' "$FK/bcasts" | tail -1 | cut -d: -f1)" ] # state only after ready
  t grep -q -- '--include-stopped-packages' "$FK/bcasts"
  # receiver never answers -> readiness BLOCK, and no state is asked
  scen 0 99 100 '{"active":null}'
  r15="$(a15b_seq)"; t [ "${r15%%:*}" = "BLOCKED (harness/readiness" ]
  nt grep -q -- '--es cmd state' "$FK/bcasts"
  # main process never starts -> readiness BLOCK naming it
  scen 99 0 100 '{"active":null}'
  r15="$(a15b_seq)"; t grep -q "main process not running" <<<"$r15"
  # receiver answers but app stays background: state still read; a real active core FAILS
  scen 0 0 300 '{"active":{"serial":2}}'
  r15="$(a15b_seq)"; t [ "${r15%% *}" = FAIL ]
  # ready, but state reply missing -> BLOCKED, never PASS
  scen 0 0 100 ''
  t [ "$(a15b_seq)" = "BLOCKED (harness/readiness: no state reply)" ]
  # need_fg verdicts used by A7/A10a/A10b/A12/A12b
  scen 0 0 100 ''; t [ -z "$(need_fg 2>/dev/null)" ]
  scen 0 0 300 ''; r15="$(need_fg 2>/dev/null)"; t [ "${r15%%:*}" = "BLOCKED (app not foreground" ]

  # ---------------------------------------------------------------- P1.5 regressions
  LOADOK='{"ok":true,"pid":5002,"json":"{\"version\":\"0.1.0-poc\",\"api\":1,\"serial\":2,\"abi\":\"arm64-v8a\",\"sha256\":\"81e0\",\"fresh_load\":true}","error":null,"main_pid":4242,"link":"LOADED"}'
  REFUSED='{"ok":false,"error":"E_IPC: bind refused (bindService=false) (after one delayed retry; first attempt: bind refused (bindService=false)) [component=x fox_pids=[]]"}'
  # nonce: the reply of an EARLIER command with the same name is never taken for this one
  scen 0 0 100 ''; echo 'I AethoneFoxPoc: RESULT load n=old {"ok":true}' > "$FK/log"
  t [ -z "$(cmd load 2>/dev/null)" ]
  echo '{"ok":true,"v":1}' > "$FK/reply.load"; t [ "$(cmd load 2>/dev/null)" = '{"ok":true,"v":1}' ]
  echo '{"ok":true,"v":2}' > "$FK/reply.load"; t [ "$(cmd load 2>/dev/null)" = '{"ok":true,"v":2}' ]   # never the previous load's line
  # A9: no :fox pid -> BLOCKED and no kill issued (P1.4 printed "not killing" and still PASSed)
  scen 0 0 100 ''; echo '{"state":"LOADED","connected":false}' > "$FK/reply.link"
  row_a9 2>/dev/null; t [ "$(vclass "${RES[A9]}")" = BLOCKED ]; t grep -q "no live :fox pid" <<<"${RES[A9]}"
  nt grep -q "kill -9" "$FK/calls"
  # A9: live pid but the client is not bound -> BLOCKED (no meaningful "no false Connected")
  scen 0 0 100 ''; echo 5001 > "$FK/foxpid"; echo '{"state":"UNBOUND","connected":false}' > "$FK/reply.link"
  row_a9 2>/dev/null; t grep -q "^BLOCKED (client not bound" <<<"${RES[A9]}"
  # A9: valid pid, kill not effective -> BLOCKED, A10b BLOCKED
  scen 0 0 100 ''; echo 5001 > "$FK/foxpid"; echo '{"state":"LOADED","connected":false}' > "$FK/reply.link"
  row_a9 2>/dev/null; t grep -q "^BLOCKED (kill -9 5001 not effective" <<<"${RES[A9]}"
  t ls "$EVDIR"/*-A9_kill.logcat.txt >/dev/null 2>&1
  row_a10b 2>/dev/null; t [ "$(vclass "${RES[A10b]}")" = BLOCKED ]
  # A9 real kill + A10b recovery with a NEW pid -> both PASS
  scen 0 0 100 ''; echo 5001 > "$FK/foxpid"; touch "$FK/kill_works"; echo '{"state":"LOADED","connected":false}' > "$FK/reply.link"
  echo "$LOADOK" > "$FK/reply.load"; echo 5002 > "$FK/load_pid"; echo started > "$FK/starts"
  row_a9 2>/dev/null; t grep -q "^PASS (killed pid 5001" <<<"${RES[A9]}"
  row_a10b 2>/dev/null; t grep -q "^PASS (killed=5001 new=5002" <<<"${RES[A10b]}"
  # A9 real kill but the link claims connected -> FAIL
  scen 0 0 100 ''; echo 5001 > "$FK/foxpid"; touch "$FK/kill_works"; echo '{"state":"RUNNING","connected":true}' > "$FK/reply.link"
  row_a9 2>/dev/null; t [ "$(vclass "${RES[A9]}")" = FAIL ]
  # A10b: rebind refused after a real kill -> FAIL with evidence (a real verdict)
  scen 0 0 100 ''; RES[A9]="PASS (x)"; A9_PID=5001; echo "$REFUSED" > "$FK/reply.load"; echo '{"ok":true,"diag":"x"}' > "$FK/reply.bindinfo"; echo started > "$FK/starts"
  row_a10b 2>/dev/null; t [ "$(vclass "${RES[A10b]}")" = FAIL ]
  t ls "$EVDIR"/*first_bind_refusal*.services.txt >/dev/null 2>&1                       # first refusal captured once
  cmd load >/dev/null 2>&1                                                                    # a second refusal
  t [ "$(find "$EVDIR" -maxdepth 1 -name '*first_bind_refusal*.logcat.txt' | wc -l)" = 1 ]
  # A7 refused -> FAIL (with A6 PASS); A7b BLOCKED without touching /proc//maps; A8 BLOCKED
  scen 0 0 100 ''; RES[A6]=PASS; echo "$REFUSED" > "$FK/reply.load"
  row_a7 2>/dev/null; t [ "$(vclass "${RES[A7]}")" = FAIL ]
  row_a7b 2>/dev/null; t [ "${RES[A7b]}" = "BLOCKED (A7 not PASS)" ]
  nt grep -q "/proc/" "$FK/calls"
  row_a8 2>/dev/null; t grep -q "^BLOCKED (A7 not PASS" <<<"${RES[A8]}"
  nt grep -q -- '--es cmd start' "$FK/bcasts"
  # A7 without a healthy core -> BLOCKED, not FAIL
  scen 0 0 100 ''; RES[A6]="FAIL x"; row_a7 2>/dev/null; t grep -q "^BLOCKED (A6" <<<"${RES[A7]}"
  # A7 PASS + live pid -> A7b checks THAT pid's maps -> PASS; dead pid -> BLOCKED
  scen 0 0 100 ''; RES[A6]=PASS; echo "$LOADOK" > "$FK/reply.load"; echo 5002 > "$FK/load_pid"
  row_a7 2>/dev/null; t [ "$(vclass "${RES[A7]}")" = PASS ]; row_a7b 2>/dev/null; t [ "${RES[A7b]}" = PASS ]
  t grep -q "cat /proc/5002/maps" "$FK/calls"
  rm -f "$FK/foxpid"; row_a7b 2>/dev/null; t grep -q "^BLOCKED (:fox pid 5002 not running" <<<"${RES[A7b]}"
  # A8: start fails at IPC -> BLOCKED naming the cause; native start error -> FAIL; probe only with a session
  scen 0 0 100 ''; RES[A7]=PASS; echo '{"ok":false,"pid":-1,"json":null,"error":"E_IPC: not bound"}' > "$FK/reply.start"
  row_a8 2>/dev/null; t grep -q "^BLOCKED (start failed at IPC: .*E_IPC: not bound" <<<"${RES[A8]}"
  nt grep -q -- '--es cmd probe' "$FK/bcasts"
  scen 0 0 100 ''; RES[A7]=PASS; echo '{"ok":false,"pid":5002,"json":"{\"ok\":false}","error":"E_LOAD: listen failed"}' > "$FK/reply.start"
  row_a8 2>/dev/null; t [ "$(vclass "${RES[A8]}")" = FAIL ]
  scen 0 0 100 ''; RES[A7]=PASS; echo '{"ok":true,"pid":5002}' > "$FK/reply.start"; echo '{"state":"RUNNING","connected":true}' > "$FK/reply.link"; echo '{"ok":true,"noauth_refused":true}' > "$FK/reply.probe"
  row_a8 2>/dev/null; t [ "${RES[A8]}" = PASS ]
  # A10a: retire -> old pid gone -> new pid -> PASS; retired pid lingering -> FAIL; no :fox -> BLOCKED
  scen 0 0 100 ''; echo 5002 > "$FK/foxpid"; echo started > "$FK/starts"; touch "$FK/shutdown_exits"
  echo '{"ok":true,"pid":5002,"json":null,"error":null,"retired_gone":true}' > "$FK/reply.shutdown"
  echo "${LOADOK//5002/5003}" > "$FK/reply.load"; echo 5003 > "$FK/load_pid"
  row_a10a 2>/dev/null; t grep -q "^PASS (old=5002 new=5003)" <<<"${RES[A10a]}"
  scen 0 0 100 ''; echo 5002 > "$FK/foxpid"; echo started > "$FK/starts"; echo '{"ok":true,"pid":5002}' > "$FK/reply.shutdown"
  row_a10a 2>/dev/null; t grep -q "^FAIL (retired :fox 5002 still running" <<<"${RES[A10a]}"
  scen 0 0 100 ''; row_a10a 2>/dev/null; t grep -q "^BLOCKED (no live :fox" <<<"${RES[A10a]}"
  # A11: real cold start (new main pid) + healthy state -> PASS
  HEALTHY='{"enabled":true,"active":{"serial":2,"healthy":true},"active_verifies":true}'
  scen 0 0 100 "$HEALTHY"; echo started > "$FK/starts"
  row_a11 2>/dev/null; t [ "${RES[A11]}" = PASS ]
  t grep -q "am force-stop" "$FK/calls"; t [ "$(grep -c 'am start -W' "$FK/calls")" -ge 1 ]
  # A11: receiver never answers after force-stop -> BLOCKED (P1.4 reported FAIL)
  scen 0 99 100 "$HEALTHY"; echo started > "$FK/starts"
  row_a11 2>/dev/null; t grep -q "^BLOCKED (harness/readiness" <<<"${RES[A11]}"
  # A11: empty state reply -> BLOCKED; unhealthy state -> FAIL
  scen 0 0 100 ''; echo started > "$FK/starts"; row_a11 2>/dev/null; t grep -q "^BLOCKED (harness/readiness: no state reply" <<<"${RES[A11]}"
  scen 0 0 100 '{"enabled":true,"active":null}'; echo started > "$FK/starts"; row_a11 2>/dev/null; t [ "$(vclass "${RES[A11]}")" = FAIL ]
  # A12 / A12b gates
  RES=(); t grep -q "^BLOCKED" <<<"$(a12_prereq)"
  RES=([A7]=FAIL [A10a]="BLOCKED x" [A10b]="FAIL y"); t grep -q "^BLOCKED" <<<"$(a12_prereq)"
  RES=([A10b]="PASS (killed=1 new=2 main=3)"); t [ -z "$(a12_prereq)" ]
  t [ "$(a12b_prereq skip 0)" = "BLOCKED (A12 did not apply a proven tamper)" ]
  t [ "$(a12b_prereq 1 0)" = "BLOCKED (A12 never reached the integrity check)" ]
  t [ -z "$(a12b_prereq 1 1)" ]
  # summary: fixed order, separate counts, exit classes
  RES=(); LBL=(); for id in "${ORDER[@]}"; do RES[$id]=PASS; done; RES[A13]="SKIP (one version)"
  summary >/dev/null 2>&1; t [ $? = 0 ]
  RES[A12]="BLOCKED (x)"; summary >/dev/null 2>&1; t [ $? = 3 ]
  RES[A7]="FAIL (x)"; out="$(summary 2>&1)"; rc=$?; t [ $rc = 1 ]
  t grep -q "COUNTS: PASS=18 FAIL=1 BLOCKED=1 NOT_TESTED=0 SKIP=1 (of 21)" <<<"$out"
  unset 'RES[A16]'; out="$(summary 2>&1)"; t grep -q "A16 : NOT TESTED (row never reached)" <<<"$out"
  t [ "$(grep -n '  A10a' <<<"$out" | cut -d: -f1)" -lt "$(grep -n '  A9 ' <<<"$out" | cut -d: -f1)" ]
  # evidence never clears a buffer; a step marker bounds logcat; all dumpsys files written
  scen 0 0 100 ''; step; evidence "selftest" 2>/dev/null
  for f in logcat services exit-info processes package pids; do t [ -s "$EVDIR/01-selftest.$f.txt" ]; done
  t grep -q -- "-T 1766159998.000" "$FK/calls"
  t [ ! -e "$FK/forbidden" ]
  # no `logcat -c` command anywhere outside this fake (comments excluded)
  t [ "$(grep -v '^ *#' "$0" | grep -v '"logcat -c")' | grep -c 'logcat -c')" = 0 ]
  rm -rf "$FK"; unset -f adb sleep
  echo "SELFTEST: $([ $st = 0 ] && echo PASS || echo FAIL)"; exit $st
fi
EXTRA=()
[ -n "${MANIFEST_URL:-}" ] && EXTRA+=(--es manifest_url "$MANIFEST_URL")
[ -n "${SIG_URL:-}" ] && EXTRA+=(--es sig_url "$SIG_URL")

SDK="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
ABI="$(adb shell getprop ro.product.cpu.abi | tr -d '\r')"
MODEL="$(adb shell getprop ro.product.model | tr -d '\r')"
PAGE="$(adb shell getconf PAGE_SIZE | tr -d '\r')"
say "device $SERIAL model=$MODEL sdk=$SDK abi=$ABI page=$PAGE apk=$APK sha256=$(sha256sum "$APK" | cut -c1-64) evidence=$EVDIR"

# A1 APK carries no Fox core
APK_LIST="$(unzip -Z1 "$APK" 2>/dev/null)"; APK_LIST_RC=$?
if [ "$APK_LIST_RC" -ne 0 ]; then mark A1 "no libfoxcore.so in APK" "FAIL (unzip -Z1 rc=$APK_LIST_RC: invalid/unreadable APK or unzip without -Z1)"
elif grep -qE '(^|/)libfoxcore\.so$' <<<"$APK_LIST"; then mark A1 "no libfoxcore.so in APK" FAIL; else mark A1 "no libfoxcore.so in APK" PASS; fi
TSDK="$(aapt2 dump badging "$APK" 2>/dev/null | sed -n "s/.*targetSdkVersion:'\([0-9]*\)'.*/\1/p")"
say "APK targetSdk=${TSDK:-unknown (aapt2 not on PATH)}"

# A2 install
adb install -r "$APK" >/dev/null 2>&1 && mark A2 "install APK" PASS || mark A2 "install APK" FAIL
adb shell setprop debug.aethone.foxpoc 1
fg
r="$(cmd enable)"; oktop "$r" && mark A3 "enable (debug)" PASS || mark A3 "enable (debug)" "FAIL $r"

# A4n direct GitHub from the APP'S OWN UID with no VPN needed: DNS + TCP 443 + the real
# FoxCoreDownloader HTTPS fetch of the signed manifest through the allow-listed redirect chain.
r="$(cmd netdiag "${EXTRA[@]}")"
if oktop "$r" && [ "$(jtop verdict "$r")" = "s:OK" ]; then mark A4n "direct GitHub HTTPS from app UID (no VPN)" PASS
else mark A4n "direct GitHub HTTPS from app UID (no VPN)" "FAIL $r"; fi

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
  Activated|Staged) mark A4 "download+verify manifest+sha256+ELF" PASS ;;
  UpToDate|Refused) mark A4 "download+verify manifest+sha256+ELF" "FAIL (outcome=$ik: manifest signature verified, but no artifact downloaded or sha256-verified) $r" ;;
  *) mark A4 "download+verify manifest+sha256+ELF" "FAIL ($ik) $r" ;;
esac

# A5 read-only on disk (0444 file, 0500 dirs), inside no_backup, no symlink
lib="$(sh_as 'ls no_backup/fox/cores/*/*/libfoxcore.so' | head -1)"
mode="$(sh_as "stat -c %a $(rq "$lib")")"; dmode="$(sh_as "stat -c %a $(rq "$(dirname "$lib")")")"
link="$(sh_as "[ -L $(rq "$lib") ] && echo link || echo file")"
say "lib=$lib mode=$mode dir=$dmode $link"
[[ "$mode" == "444" && "$dmode" == "500" && "$link" == "file" ]] && mark A5 "read-only file/dir, no symlink" PASS || mark A5 "read-only file/dir, no symlink" "FAIL mode=$mode dir=$dmode $link"

# A6 health (load + start + status + stop in :fox) -> healthy. P1.5: a healthy check releases the
# link and keeps :fox warm; a failed one retires it.
step; r="$(cmd health)"
if oktop "$r"; then mark A6 "health check" "PASS (fox pid=$(jint pid "$r"))"; else evidence "A6 health"; mark A6 "health check" "FAIL $r"; fi

# A7 production path after health; A7b mapping; A8 IPC + SOCKS
row_a7
row_a7b
row_a8
cmd status >/dev/null; cmd stop >/dev/null

# A10a rebind after intentional retire; A9 real kill; A10b rebind after kill
row_a10a
row_a9
row_a10b

# A11 persistence across force-stop + real cold start
row_a11

# A12 tamper -> refused (E_INTEGRITY). Only with IPC + load proven (A7/A10a/A10b PASS). PASS only
# if the byte change is proven on the ACTIVE stored file, load reached the integrity check
# (E_INTEGRITY, never E_IPC), the local copy was discarded and the trust state is unchanged.
tampered=skip; A12_REACHED=0
blk="$(a12_prereq)"
if [ -n "$blk" ]; then mark A12 "tampered core refused" "$blk"
else
  blk="$(need_fg)"
  if [ -n "$blk" ]; then mark A12 "tampered core refused" "$blk"
  else
    step; cmd shutdown >/dev/null
    st0="$(cmd state)"; trust0="$(jtop trust "$st0")"
    tampered=0
    if [[ "$lib" =~ ^no_backup/fox/cores/[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*/libfoxcore\.so$ ]]; then
      q="$(rq "$lib")"
      h0="$(sh_as "sha256sum $q" | cut -c1-64)"
      if sh_as "chmod u+w $q && printf X | dd of=$q bs=1 seek=4096 conv=notrunc 2>/dev/null"; then
        h1="$(sh_as "sha256sum $q" | cut -c1-64)"
        if [[ "$h0" =~ ^[0-9a-f]{64}$ && "$h1" =~ ^[0-9a-f]{64}$ && "$h0" != "$h1" ]]; then tampered=1; else say "tamper not proven: sha256 before=$h0 after=$h1"; fi
      else say "tamper command failed (rc=$?) on '$lib'"; fi
    else
      say "refusing tamper: unexpected lib path '$lib'"
    fi
    r="$(cmd load)"
    st1="$(cmd state)"; trust1="$(jtop trust "$st1")"
    grep -q E_INTEGRITY <<<"$r" && A12_REACHED=1
    if [ "$tampered" != 1 ]; then mark A12 "tampered core refused" "FAIL (tamper not applied/proven) $r"
    elif [ -z "$r" ]; then mark A12 "tampered core refused" "BLOCKED (harness/readiness: no load reply)"
    elif grep -q E_IPC <<<"$r"; then evidence "A12 load"; mark A12 "tampered core refused" "BLOCKED (load never reached the integrity check: E_IPC) $r"
    elif [ "$A12_REACHED" != 1 ]; then mark A12 "tampered core refused" "FAIL (no E_INTEGRITY) $r"
    elif [ "$(jtop active_verifies "$st1")" = "l:true" ]; then mark A12 "tampered core refused" "FAIL (tampered copy still verifies/active) $st1"
    elif [ -z "$trust0" ] || [ "$trust0" != "$trust1" ]; then mark A12 "tampered core refused" "FAIL (trust state changed: $trust0 -> $trust1)"
    else mark A12 "tampered core refused" PASS; fi
  fi
fi
# A12b repair = fresh download ACTIVATED + health PASS, only after a proven tamper whose integrity
# verdict was recorded. User-initiated work: measured with the app in the foreground.
blk="$(a12b_prereq "$tampered" "$A12_REACHED")"
if [ -n "$blk" ]; then mark A12b "repair by re-download" "$blk"
else
  blk="$(need_fg)"
  if [ -n "$blk" ]; then mark A12b "repair by re-download" "$blk"
  else
    r="$(cmd install "${EXTRA[@]}")"; rk="$(install_kind "$r")"
    if [ "$rk" != Activated ]; then evidence "A12b install"; mark A12b "repair by re-download" "FAIL (install outcome=$rk) $r"
    else
      h="$(cmd health)"
      if oktop "$h"; then mark A12b "repair by re-download" PASS; else mark A12b "repair by re-download" "FAIL (health after re-download) $h"; fi
    fi
  fi
fi

# A13 rollback (needs two versions on disk; with a single release it reports restored=null)
r="$(cmd rollback)"; say "rollback: $r"
if grep -q '"restored":null' <<<"$r"; then mark A13 "rollback" "SKIP (only one version published)"
elif okjson "$r"; then mark A13 "rollback" PASS; else mark A13 "rollback" "FAIL $r"; fi

# A14 remove test version; A15 reinstall keeps app working without core
# M2.0b: remove drops the cores but KEEPS the trust state (max_serial floor); before M2.0b it
# deleted the whole store and reset max_serial to 0.
r0="$(cmd state)"; T0="$(jtop trust "$r0" 2>/dev/null || true)"
r="$(cmd remove)"; mark A14 "remove test core, trust kept" "$(a14_verdict "$T0" "$r")"
adb install -r "$APK" >/dev/null 2>&1 && mark A15 "reinstall APK" PASS || mark A15 "reinstall APK" FAIL
# A15b: launch explicitly, wait for the main process + receiver (readiness), THEN ask for state.
# A silent receiver is a harness/readiness BLOCK, never "active=null".
blk="$(need_fg)"
if [[ "$blk" == "BLOCKED (harness"* ]]; then evidence "A15b readiness"; mark A15b "no core after remove+reinstall" "$blk"
else
  [ -n "$blk" ] && say "A15b: $blk (state is read anyway; it does not need foreground)"
  r="$(cmd state)"
  v="$(a15b_verdict "$r")"
  [ "${v%% *}" = BLOCKED ] && evidence "A15b state"
  mark A15b "no core after remove+reinstall" "$v"
fi

# A16 targetSdk 37 read-only rule: only meaningful for an APK built with targetSdk 37
if [ "${TSDK:-0}" -ge 37 ] && [ "$SDK" -ge 37 ]; then
  mark A16 "Android 17 read-only rule (targetSdk>=37 on API>=37)" "$(passed A7 && echo PASS || echo "BLOCKED (A7 not PASS)")"
else
  mark A16 "Android 17 read-only rule" "SKIP (targetSdk=${TSDK:-?} device sdk=$SDK)"
fi
cmd disable >/dev/null
adb shell setprop debug.aethone.foxpoc 0
summary
exit $?
