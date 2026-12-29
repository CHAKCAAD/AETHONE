#!/system/bin/sh
# M4.5 data-plane probe, pushed to /data/local/tmp/foxdp.sh by the fox-harness
# emulator job and run as the SHELL uid (routed by the VPN like any app) from
# FoxHarnessInstrumentedTest via UiAutomation.executeShellCommand.
#   foxdp.sh tcp <host> <port>   one HTTP/1.1 GET, prints the answer
#   foxdp.sh udp <host> <port>   one datagram, prints nc's exit code
case "$1" in
  tcp) printf 'GET /foxdp HTTP/1.1\r\nHost: %s\r\nUser-Agent: foxdp\r\nConnection: close\r\n\r\n' "$2" | toybox nc -w 8 "$2" "$3" 2>&1; echo "rc=$?" ;;
  udp) printf 'foxdp-udp' | toybox nc -u -w 3 "$2" "$3" 2>&1; echo "rc=$?" ;;
  *) echo "usage: foxdp.sh tcp|udp host port"; exit 2 ;;
esac
