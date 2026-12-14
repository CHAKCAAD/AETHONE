# Device test plan — Xiaomi Redmi Note 13 4G (Security Phase 1.1)

Status: **NOT TESTED** (no device was available to the engineering run).
Every row below must be executed on the reference device before any
"no leak" statement is made. Record per test: tool, conditions, expected,
actual, evidence file, limits.

## Setup
- Debug APK from the `android-debug` workflow (arm64-v8a) of the branch.
- `adb` over USB, developer options on; HyperOS "Autostart" + "No battery
  restrictions" for AETHONE (otherwise MIUI kills the service — record it).
- Capture on the PHYSICAL interface, never the TUN:
  - rooted: `adb shell su -c 'tcpdump -i wlan0 -w /sdcard/wlan0.pcap'`
    (and `-i rmnet_data0` / `ccmni0` for mobile — check `ip link`);
  - unrooted: capture at the Wi-Fi router / a laptop hotspot
    (`tcpdump -i <hotspot-if> host <phone-ip> -w phone.pcap`).
- Leak = any packet from the phone to a destination other than the
  protocol's upstream server(s) while the state says protected/holding
  (exclude excluded apps and Android's own captive-portal probe).
- Logs: `adb logcat -s AethoneVpn:* AndroidRuntime:*` saved per test.

## Tests
| # | Test | Steps | Expected |
|---|---|---|---|
| 1 | IPv4 leak, connected | connect; `curl -4 ifconfig.co` in Termux | upstream IP; PCAP: only upstream |
| 2 | IPv6 leak | IPv6-capable Wi-Fi; `curl -6 ifconfig.co` | fails (blocked) unless shield; PCAP: no v6 to internet |
| 3 | DNS leak | dnsleaktest.com extended | only tunnel resolvers; PCAP: no UDP/53, no DoT 853 direct |
| 4 | Protocol switch during transfer | large download, switch protocol in UI | PCAP: zero direct packets during switch; log `protection hold (reconnect)` |
| 5 | Hold creation failure (CRITICAL #1) | needs a test hook: build with a debug flag forcing `newHoldFd()` → null, then switch protocol | log `hold TUN unavailable — the session TUN stays open as the block`; PCAP: no direct packets |
| 6 | Failover during transfer (Auto) | block current upstream at router | hold during walk; no direct packets |
| 7 | Core crash | `adb shell kill -9 <core pid>` if separate, else force a core exit | hold (kill switch ON) / bounded 60 s hold (OFF) |
| 8 | Abrupt service stop | `adb shell am stopservice com.chakcaad.aethone/.AethoneVpnService` / force-stop app | Android limit: TUN closes; traffic direct unless lockdown — document |
| 9 | Always-on + Lockdown | Settings › VPN › AETHONE › Always-on + Block connections | after force-stop/reboot: no direct traffic (Android) |
| 10 | Always-on, no lockdown, fresh install, kill switch default | install, set Always-on, reboot before opening app | notification "holding"; no traffic; UI on open shows Kill switch ON + Holding |
| 11 | Upgrade with kill switch OFF | install Phase 1 build, set OFF, upgrade, reboot (Always-on) | service steps aside (OFF migrated); UI shows OFF |
| 12 | Reboot | connected, reboot | per Always-on state; no fake Connected |
| 13 | Wi-Fi → mobile | download, turn Wi-Fi off | hold / recovery; PCAP on both ifaces: no direct packets |
| 14 | Real captive portal | hotel/airport or `nodogsplash` | "waiting for network" phase; Auto walk does not fail candidates (integration branch) |
| 15 | Doze / wake | `adb shell dumpsys deviceidle force-idle`, wait, `unforce` | tunnel or hold survives; no direct packets |
| 16 | Kill switch OFF during hold | enter hold, toggle OFF | hold stays; UI says so; Disconnect releases |
| 17 | VPN settings round-trip | open Android VPN settings from the page, toggle Always-on, return | page updates on resume |
