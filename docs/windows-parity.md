# Windows parity — stage 1 (routing engine + System Proxy mode)

Branch `feature/windows-parity` (local only; no push / merge / tag / release).
Family Shield is out of scope for Windows by the owner's decision (2026-12-21).

## 1. Android ↔ Windows feature audit

Method: the Android channel surface (`MainActivity.kt` method switch) diffed
against the Windows runner (`engine_channel_windows.cpp`), plus the Dart
gates (`Platform.isAndroid` / `defaultTargetPlatform == android`).

| Feature (Android) | Windows before | Windows after stage 1 | Feasible on Windows? | Approach |
|---|---|---|---|---|
| Hybrid routing (main / alternate route per app, domain, wildcard, IP/CIDR) | none (pristine zeptun, section hidden) | **implemented** (TUN + System Proxy) | yes | patched zeptun route callback + one C++ policy engine |
| Per-app tunneling (all / allow / disallow) | none | **implemented** (TUN + System Proxy) | yes | IP Helper owner tables → process image path; "out of tunnel" = loopback bypass relay pinned to the physical NIC |
| Domain / IP routing area ([direct] / [block]) in the TUN | CIDR excludes only (32 zeptun slots), domains only for proxied apps | **domains + all ranges in the TUN too** | yes | same engine; [direct] → bypass relay, [block] → reject |
| System Proxy | companion of the tunnel only (always on with TUN) | **new mode: Tunnel / Proxy / System Proxy** | yes | OS proxy → PAC → routing front → policy → chosen listener; never the raw core port |
| App picker (`installedApps`) | none | **implemented** | yes | running processes + App Paths + Uninstall DisplayIcon, FileDescription labels |
| hybridRoutingUpdate / hybridRoutingStatus | none | **implemented** (live, same contract as Android) | yes | `routing::UpdateHybrid` / `StatusJson` |
| Per-app traffic analytics (`traffic*`) | none (Dart: android only) | not yet | yes | zeptun meter callback (in the patch) + the flow owner already attributed per flow — stage 2 |
| Data Manager quotas (`aethone/datamanager`) | none | not yet | partly | per-app bytes from the meter; "block in tunnel" = reject answer of the route callback — stage 2/3 |
| Network context / IAPE learning (`networkContext`) | none (IAPE falls back to unknown network) | not yet | yes | `GetAdaptersAddresses` + `NetworkListManager` (network GUID, metered, Wi-Fi SSID hash) — stage 2 |
| `processCpuMs` / `powerState` (IAPE/AHRE preflight) | none | not yet | yes | `GetProcessTimes`, `GetSystemPowerStatus` — stage 2 (small) |
| Protection / kill switch (`setProtectionConfig`, `protectionStatus`) | caption says "not enforced on desktop" | not yet | yes | WFP: zeptun already installs a strict-route sublayer; a persistent block-all-but-aethone filter during reconnect — stage 3 (needs care) |
| DNS leak protection | port-53 hijack + WFP strict (existing) | unchanged | — | already present |
| IPv6 leak | WFP blocks v6 connects (existing) | unchanged | — | already present |
| SNI scanner, CDN scanner, AHRE/IAPE engines | Dart, cross-platform | unchanged | — | already present |
| Updater | Android only | unchanged | yes (later) | signed installer download + verify — out of this stage |
| Home widget / Quick tile / revoke notice / VPN consent | Android-only concepts | n/a | no direct equivalent | the Windows tray already covers quick toggle |
| Family Shield | — | **excluded by owner** | — | — |

## 2. Architecture

```
                         Dart (ConnectionStore / PlatformEngineAdapter)
          startVpn{hybridRouting, appTunnelMode, appTunnelApps, directRoutes}
          setSystemProxy{routing:true, port, …same keys…}   hybridRoutingUpdate
                                        │
                     desktop_shared/desktop_routing.{h,cpp}   (portable, unit-tested)
                       routing::Install / UpdateHybrid / UpdateRoutes / Clear
                                        │  one live routing::Policy
                     desktop_shared/route_policy.{h,cpp}      (portable, unit-tested)
       Decide(app path, domain, dst, port):
         1 per-app mode  → Direct
         2 [block] → Refuse ; [direct] → Direct
         3 hybrid: app → exact → wildcard (longest) → CIDR (longest) → default
         (a rule naming a missing tunnel → Refuse: fail-closed)
             ┌──────────────────────────┴───────────────────────────┐
   TUN: patched zeptun route callback                 System Proxy: the routing FRONT
   (desktop_engine.cpp RouteTunFlow)                  (windows_net.cpp FrontDial)
   owner = GetExtendedTcp/UdpTable(172.19.0.1:sport)   owner = GetExtendedTcpTable(127.0.0.1:client→front)
   answer: 0 = default listener                        Tunnel i → SOCKS5 to tunnels[i].port
           16+(i-1) = hybrid listener i                Direct  → physical-pinned dial (IP_UNICAST_IF,
           16+(n-1) = bypass relay (direct)                       physical-adapter DNS)
           3 = reject                                  Refuse  → 502 / SOCKS 0x05
```

Why this design:

* **Per-flow decision in zeptun, not WFP/redirect drivers.** zeptun already
  sees every new flow (with the fake-IP *name*), the routing patch was
  battle-tested on Android, and the answer is a route index — no kernel
  driver, no second packet path, zero cost for established flows.
* **Attribution from the IP Helper owner tables.** Windows has no
  per-socket UID in packets; the owner table is the platform's own truth
  (the `getConnectionOwnerUid` twin). It is read only when the policy has an
  app rule or app mode (`Policy::NeedsApp`), at most every 40 ms on a miss,
  and image paths are cached per PID + creation time (PID-reuse safe).
* **"Direct" through the bypass relay.** Windows has no per-process route:
  a socket the core (or zeptun) opens itself re-enters Wintun. The relay
  already existed for the `-only` families: its sockets are pinned to the
  physical interface (`IP_UNICAST_IF`) and resolve names over the physical
  adapter's DNS, so an excluded app really leaves over the user's own link.
* **System Proxy never exposes a core port.** The OS proxy is an
  auto-config URL served from 127.0.0.1 whose script names the FRONT; the
  front decides per request with the same policy as the TUN. Loop guard:
  the front refuses requests for its own, the PAC's and the relay's ports.
  Previous Windows proxy state: saved before the first write
  (`system-proxy-backup.txt`), restored on disconnect, on quit,
  `WM_ENDSESSION`, at the next start after a crash (`SystemProxyHygiene`)
  and by the uninstaller (`--cleanup`).

## 3. Tests (this stage)

| Test | Where | Result |
|---|---|---|
| Routing policy engine + live state + zeptun answers (110 checks; HybridPolicyTest.kt vectors ported, plus Windows exe rules, per-app modes, routing area, JSON reader, status JSON) | `desktop_shared/tests/route_policy_test.cpp` (ASan + UBSan) | PASS |
| Existing desktop text tests (proxy_text, lantern_text, core_log_text) | `scripts/check_proxy_text.sh` | PASS |
| Patched zeptun (routing patch) unit tests on the host | `zig test src/root.zig` (zig 0.16.0) | PASS — 129 passed, 8 skipped |
| Patched zeptun.dll builds for Windows x64 + ARM64 (ReleaseSafe) and exports `zeptun_set_route_callback` / `zeptun_set_route_servers` | `zig build-lib -target x86_64-windows-gnu` / `aarch64-windows-gnu` | PASS |
| Windows C++ compiles (desktop_engine, windows_net, flow_owner_windows, route_policy, desktop_routing, engine_channel_windows with the real Flutter 3.47.9 wrapper headers) | mingw-w64 g++ 14, `-Wall -Wextra` | PASS (compile only; MSVC not available here) |
| Linux runner side still compiles (desktop_engine.cpp) | g++ `-fsyntax-only` | PASS |
| `flutter analyze` | Flutter 3.47.9 | PASS — no issues |
| Dart: System Proxy walk (Connected only after setSystemProxy; restore before core teardown), refusal = honest `systemProxyFailed`, plain proxy never touches the OS proxy, hybrid args | `test/m2_engine_test.dart` | PASS |
| Dart: exe rule canonical form, setting persistence, 3-way mode picker, locales | `test/windows_parity_test.dart` | PASS |
| Full Flutter suite | `flutter test` | see the stage report |
| Real Windows runtime (TUN routing, per-app attribution, System Proxy in Edge/Chrome/Firefox/Telegram, crash restore) | needs a Windows machine | NOT TESTED |
| MSVC `/W4 /WX` build + installer | Windows CI (`native-ci.yml`) | NOT TESTED (BLOCKED here: no MSVC) |

## 4. Known limits (stage 1)

* **UDP of an app kept out of the tunnel is rejected** (ICMP unreachable),
  not sent direct: the bypass relay speaks TCP CONNECT only. Browsers fall
  back from QUIC to TCP at once; games / voice of an *excluded* app will
  not work while connected. Fix (stage 2): UDP ASSOCIATE in the relay.
* **IPv6 flows are never attributed** (the TUN is IPv4-only; v6 connects are
  blocked by the strict WFP filters, as before).
* **Unattributed flows stay in the tunnel** in both allow and disallow modes
  (fail-closed: an unknown owner never leaks direct). Counted in
  `hybridRoutingStatus.unattributed`.
* **Apps that ignore the system proxy** (most games, some CLI tools) are
  only covered by the Tunnel mode — by design of the System Proxy mode.
* **Child cores** (psiphon.exe / tor.exe / lantern.exe) are Go/C programs that
  do not read the WinINet proxy; they cannot loop through the front.
* At most 3 hybrid listeners + the relay fit zeptun's 4 route slots
  (every current profile needs 1).
