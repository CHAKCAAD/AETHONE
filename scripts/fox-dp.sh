#!/system/bin/sh
# M4.5 data-plane probe, pushed to /data/local/tmp/foxdp.sh by the fox-harness
# emulator job and run as the SHELL uid (2000) from FoxHarnessInstrumentedTest
# via UiAutomation.executeShellCommand. The app's own uid is excluded from its
# VPN (TunPlan: addDisallowedApplication(self), route-loop prevention), so the
# instrumentation process cannot be the TUN client; uid 2000 is inside the
# user-0 uid range a VpnService captures — `route` prints the kernel's answer.
# Every probe is hard-bounded (`timeout`): toybox nc -w only bounds the
# connect, and a TUN stack accepts TCP locally, so an unanswered request or
# any UDP send would otherwise wait forever (run 52493673471 hung 92 min).
#   foxdp.sh tcp <host> <port>   one HTTP/1.1 GET, prints the answer + rc
#   foxdp.sh udp <host> <port>   one datagram, prints anything received + rc
#   foxdp.sh route <ip>          id, ip rule, ip route get <ip> uid 2000
case "$1" in
  tcp) printf 'GET /foxdp HTTP/1.1\r\nHost: %s\r\nUser-Agent: foxdp\r\nConnection: close\r\n\r\n' "$2" | timeout 15 toybox nc -q 6 -w 8 "$2" "$3" 2>&1; echo "rc=$?" ;;
  udp) printf 'foxdp-udp' | timeout 6 toybox nc -u -q 2 -w 3 "$2" "$3" 2>&1; echo "rc=$?" ;;
  route) id; echo "--- ip rule"; timeout 5 ip rule 2>&1; echo "--- ip route get $2 uid 2000"; timeout 5 ip route get "$2" uid 2000 2>&1; echo "--- ip route get $2 (caller)"; timeout 5 ip route get "$2" 2>&1; echo "--- links"; timeout 5 ip -o link 2>&1 | grep -E 'tun|lo:' ;;
  *) echo "usage: foxdp.sh tcp|udp host port | route ip"; exit 2 ;;
esac
