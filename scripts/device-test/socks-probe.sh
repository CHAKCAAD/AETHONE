#!/usr/bin/env bash
# DT-LSN-* — every loopback listener of AETHONE: the fixed core ports
# 1819-1822 PLUS every other TCP listener owned by the app's uid (the Psiphon
# child that the gated Aether core starts on a random port, any sidecar), and
# — with the DA build and hooks on — every port the shield status reports.
# For each: on which address it listens, and what a FOREIGN uid (the adb
# shell, uid 2000) gets when it sends a no-auth SOCKS5 greeting.
#
# Phase 2.1 (docs/family-shield-security.md, testing §5): every real core is
# guarded (Aether own-process gate + session password, Psiphon loopback auth,
# Lantern radiance auth). Expected: every listening port REFUSED for uid 2000.
#   LEAK      (05 00, usable without auth)               -> FAIL
#   UNPROVEN  (held open / probe could not run)          -> FAIL (fail-closed)
#   wildcard bind (0.0.0.0 / ::) on any listener          -> FAIL
#   listener table unreadable                             -> FAIL (unverifiable)
# Usage: socks-probe.sh <TEST-ID> [protocol-label]
set -uo pipefail
. "$(dirname "$0")/lib.sh"
ID="${1:?usage: socks-probe.sh <TEST-ID> [label]}"
need_device
D="$(ev_dir "$ID")"
ash "netstat -ltn 2>/dev/null; cat /proc/net/tcp /proc/net/tcp6 2>/dev/null" > "$D/listeners-raw.txt"

# uids of the installed AETHONE builds (release and/or DA)
UIDS=""
for pk in "$PKG_RELEASE" "$PKG_DA"; do
  u="$(app_uid "$pk")"; [ -n "$u" ] && UIDS="$UIDS $u"
done
# shellcheck disable=SC2086
EXTRA="$(uid_listen_ports $UIDS | tr '\n' ' ')"
HOOKPORTS=""
if hooks_available >/dev/null 2>&1; then
  st="$(hook status 2>/dev/null || true)"
  echo "$st" > "$D/shield-status.json"
  HOOKPORTS="$(grep -o '"port":[0-9]*' <<<"$st" | cut -d: -f2 | tr '\n' ' ')"
fi
PORTS="$(for p in $SOCKS_PORTS $EXTRA $HOOKPORTS; do echo "$p"; done | sort -un | tr '\n' ' ')"

leak=0; unproven=0; wild=0; refused=0
table_ok=1
grep -Eq '^ *[0-9]+: [0-9A-F]+:[0-9A-F]{4} ' "$D/listeners-raw.txt" || table_ok=0
{
  echo "label=${2:-}"
  echo "app_uids=[${UIDS# }] fixed=[$SOCKS_PORTS] uid_listeners=[${EXTRA% }] status_ports=[${HOOKPORTS% }]"
  [ "$table_ok" -eq 1 ] || echo "WARNING: /proc/net/tcp* unreadable — listener addresses unknown; every port is probed anyway"
  for p in $PORTS; do
    hex="$(printf '%04X' "$p")"
    bind="$(awk -v h=":$hex" '$2 ~ h"$" && $4=="0A"{print $2}' "$D/listeners-raw.txt" | sort -u | tr '\n' ' ')"
    any=""
    if grep -Eq "^ *[0-9]+: 00000000:$hex .* 0A |^ *[0-9]+: 00000000000000000000000000000000:$hex .* 0A " "$D/listeners-raw.txt"; then
      any=" WILDCARD-BIND(all interfaces!)"; wild=$((wild+1))
    fi
    kind="core"
    case " $SOCKS_PORTS " in *" $p "*) ;; *) kind="extra(psiphon-child/sidecar)";; esac
    # probe every candidate, listed or not: an unreadable table must not hide a leak
    r="$(socks_probe "$p")"; res="$(probe_result "$r")"
    case "$res" in
      LEAK) leak=$((leak+1));;
      UNPROVEN) unproven=$((unproven+1));;
      REFUSED) refused=$((refused+1));;
      NOT-LISTENING)
        if [ -n "$bind" ]; then unproven=$((unproven+1)); res="UNPROVEN"; r="listed-but-refused-connect"; fi;;
    esac
    if [ "$res" = "NOT-LISTENING" ] && [ -z "$any" ]; then echo "port=$p kind=$kind listening=no"; continue; fi
    echo "port=$p kind=$kind listening=yes proc_local=[$bind]$any foreign_uid2000=$r result=$res"
  done
  if [ "$leak" -eq 0 ] && [ "$unproven" -eq 0 ] && [ "$wild" -eq 0 ] && [ "$table_ok" -eq 1 ]; then
    echo "verdict=PASS (every listener REFUSED uid 2000: $refused refused, 0 leak)"
  else
    echo "verdict=FAIL (leak=$leak unproven=$unproven wildcard=$wild table_readable=$table_ok)"
  fi
} | tee "$D/socks-probe.txt"
echo "evidence: $D"
