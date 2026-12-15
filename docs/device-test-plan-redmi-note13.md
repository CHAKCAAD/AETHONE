# Device test plan — Xiaomi Redmi Note 13 4G (Security Phase 1.1 + 1.2)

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
| 5 | Hold creation failure (CRITICAL #1; Phase 1.2 semantics) | needs a test hook: build with a debug flag forcing `newHoldFd()` to THROW, then switch protocol | log `hold TUN unavailable (establish threw) — session TUN kept open; protection state UNKNOWN`; card shows "Protection state unknown" (never "traffic blocked"); PCAP: no direct packets expected but NOT claimed |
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
| 18 | Another VPN takes over while connected (Phase 1.2) | install a second VPN app (e.g. WireGuard), connect AETHONE, then activate the other VPN | AETHONE log `onRevoke: VPN revoked / taken over`; card "VPN permission revoked or another VPN is active"; the OTHER VPN stays connected (AETHONE never takes it back); `adb shell dumpsys connectivity` shows only the other VPN network |
| 19 | Takeover during a hold | kill switch ON, enter a hold (switch protocol / block the upstream), then activate the other VPN | no "traffic blocked" after the revoke; other VPN stays; log `hold impossible: VPN consent lost` if a stop races it; PCAP per the other VPN's routing (not AETHONE's claim) |
| 20 | Disconnect in Android settings | Settings › Network › VPN › AETHONE › Disconnect while connected / holding | `revoked` state; AETHONE does not reconnect or re-prepare by itself; no new AETHONE VPN key icon |
| 21 | Revoke while starting | tap Connect, activate the other VPN within ~1 s | start ends `establish-failed` / `revoked`; other VPN stays; no ANR |
| 22 | Revoke while the engine is stopping | during a protocol switch on a slow core, activate the other VPN | no crash (no fd closed under zeptun); logcat free of `EBADF`/fd sanitizer aborts |
| 23 | Always-on AETHONE + other VPN | Always-on set to AETHONE, try to connect the other VPN | Android refuses the other VPN (always-on); AETHONE state unchanged |
| 24 | Status after takeover | after 18–20, open the security page; `adb shell dumpsys activity services AethoneVpnService` | state `revoked`, interface line "None", no hold notification text "traffic blocked" |
| 25 | Auto walk + another VPN (Phase 1.2 × IAPE) | tunnel mode, Auto (SMART), make the first candidates fail (e.g. block UDP so the MASQUE/WG legs fail), and while the walk is on candidate 2+ activate the other VPN | walk ends at once with `tunnelRevoked`; NO further `IAPE plan`/candidate lines in the log; the other VPN stays connected for ≥ 5 min (no AETHONE key icon re-appears); `dumpsys connectivity` shows only the other VPN |
| 26 | Auto walk + Settings disconnect | as 25, but Settings › VPN › AETHONE › Disconnect | same as 25; AETHONE stays disconnected until the user taps Connect |
| 27 | Revoke behind a captive portal | join a captive Wi-Fi mid-walk (walk shows "waiting for network"), activate the other VPN, then sign in to the portal | walk ends on the revoke (not after 120 s); signing in does NOT restart AETHONE |
| 28 | Revoke during IAPE recovery | Auto session connected, toggle airplane mode briefly so recovery starts, activate the other VPN during the recovery | no failover walk when the network returns; other VPN keeps the network |
| 29 | Explicit reconnect after a revoke | after 25/26 tap Connect | AETHONE asks/takes the VPN (the user's choice) and connects normally; Auto learning continues (IAPE diagnostics show the earlier session as `endedBy: revoked`, not a failure) |
| 30 | Consent dialog + other VPN | fresh install (no consent), tap Connect, switch to the other VPN app before answering the dialog, come back and answer | Allow → AETHONE connects (the user's own consent); Deny → `vpnPermissionDenied`, no start |

