# M4 — Fox as a selectable AETHONE engine: integration design

Status: **design** (first written read-only against `fox-m3.2-lifecycle` `23331635`).
**Cycle 2 refresh (2026-12-26):** integration points re-checked against branch `fox-m4.1-sync` at `012801c4`
(Fox api2 + base `ci-bootstrap/v4.4` `2fab4b92` + vault A1 + IPv6 audit merged). Every `file:N` below is a line
at `012801c4` unless it is marked *(23331635)*; §0a lists the refreshed points, §9 the G-proposal status.
Sources: `docs/fox-provider.md`, `/workspace/work/fox/RESEARCH.md` §A–§D, `docs/IPV6-ROUTING-AUDIT.md`,
`docs/FOX-PRODUCT-PROPOSALS.md`, fox-core `docs/CORE-API-2.md` (branch `m4.2-credential`, `0777b97`).

**Fox port = 1824** (owner decision, cycle 2): `K:fox/FoxPorts.kt` `FOX_SOCKS` is the single Kotlin constant
(`FoxSession.FOX_SOCKS_PORT`, `SocksAuth.Listener.FOX`, the PoC receiver reference it); Dart `kFoxSocksPort`
(`L:connection/core_pro_settings.dart`) is in `kReservedLocalPorts`; 1823 stays `kDefaultHttpProxyPort`; the Tor HTTP
front default moved 1824 → 1826. Every "1823" of the first version of this design now reads 1824.

Path prefixes: `K:` = `android/app/src/main/kotlin/com/chakcaad/aethone/`, `L:` = `lib/`, `T:` = `test/`,
`KT:` = `android/app/src/test/kotlin/com/chakcaad/aethone/`.
**UNKNOWN** = not provable from the source I read (usually core_api 2 behaviour, zeptun internals, or Android device behaviour).

---

## 0. Ground truth today (what the design builds on)

| Fact | Evidence |
|---|---|
| Fox core runs in `:fox` (same uid), bound-only, uid-checked Messenger IPC; LOAD/START/STOP/STATUS/SHUTDOWN/PING + api-2 REFRESH(7)/TAKE_CREDENTIAL(8) + rev-2.1 ACK_CREDENTIAL(9) | `AndroidManifest.xml:170` (`android:process=":fox"`), `K:fox/FoxCoreService.kt:120` (`handle`), `K:fox/FoxLink.kt` (`FoxIpc`, `validate` `:267`) |
| Main-process client `FoxCoreClient`: `start(session)` binds, loads on a fresh `:fox`, starts, resolves bound port, one retry on `:fox` death | `K:fox/FoxCoreClient.kt:357` |
| Link states `UNBOUND, BINDING, BOUND, LOADED, RUNNING, UNRESPONSIVE, DEAD`; `isConnected` = RUNNING ∧ listener up | `K:fox/FoxLink.kt:20, 198` |
| Port contract: explicit port must be honoured exactly, else `E_START`; a busy port is refused by the core with `E_CONFIG` (usage, no hold) | `K:fox/FoxLink.kt:317` (`boundPort`), `KT:fox/FoxPortPlanTest` |
| START config: `START_KEYS` (4 direct keys + `mode` + `guardian`), ≤ 16 KiB, guardian fields per CORE-API-2 §3 (+ `credential_ack`) | `K:fox/FoxGuardian.kt:131` (`START_KEYS`), `K:fox/FoxLink.kt:232` (`MAX_CONFIG_CHARS`) |
| `FoxSession` creds = `"fox"+16 hex` / 48 hex (alnum, zeptun-compatible); port **1824** | `K:fox/FoxSession.kt:30` (`FOX_SOCKS_PORT = FoxPorts.FOX_SOCKS`), `:56` (`create`), `:63` (`guardian`) |
| Contract pins: `EXPECTED_CORE_API = 1`, `SUPPORTED_CORE_APIS = {1,2}`, `GUARDIAN_MIN_API = 2`, `EXPECTED_VERSION = "0.1.0-poc"`, `RELEASE_READY = false` (`fox-core.lock` still pins the api-1 PoC) | `K:fox/FoxBundledCore.kt:27, 35, 38, 42, 52` |
| Gate: runtime flag file ∧ (debuggable ∨ RELEASE_READY) | `K:fox/FoxFeature.kt:27, 38, 102` |
| Failure classes already reserve `CONTROL_PLANE, AUTH, QUOTA` (do not count toward the crash-loop hold) | `K:fox/FoxFailurePolicy.kt:26-28`, `docs/fox-provider.md:301` |
| Only driver today: debug `FoxPocReceiver` (owns a `FoxCoreClient` singleton) | `android/app/src/debug/.../fox/FoxPocReceiver.kt:39, 98` |
| Nothing in `lib/` knows Fox (no `ProtocolId.fox`); only the reserved port `kFoxSocksPort` | `L:core/app_assets.dart:16-33` (`ProtocolId`), `L:connection/core_pro_settings.dart` |
| Vault A1 implemented (not wired): `FoxVault`, `AndroidVaultIo` (`noBackupFilesDir/fox/vault`), `FoxCredentialRotation` (2.0 seq protocol + rev-2.1 TAKE/ACK) | `K:fox/vault/*`, `docs/M4-A1-VAULT.md` §9 |

## 0a. Integration points re-checked at `012801c4` (cycle 2)

| Point | Current location | State |
|---|---|---|
| TUN plan (IPv4 + optional IPv6) | `K:net/TunPlan.kt:47` (`TunPlan`, `Ipv6Policy {CAPTURE, BLOCK}`), applied in `K:AethoneVpnService.kt:1372-1375` (`ipv6 = if (shieldPlan.captureIpv6) CAPTURE else BLOCK`) | **Changed since the first design:** with the shield off IPv6 is now BLOCKED (no v6 parameter ⇒ Android blocks the family), not leaked; a failed capture rebuilds IPv4-only (fail-closed). Fox needs no IPv6 leak fix any more; capturing `::/0` for Fox is an optional product choice (audit G-3/G-4) |
| App scope / own uid outside the TUN | `K:net/AppScopePlanner.kt:85` (`plan`, `selfPackage` excluded), `K:net/SystemExclusions.kt` | unchanged semantics: `:fox` (same uid) dials Mozilla outside the TUN |
| Shield start plan (captureIpv6 / hijackDns) | `K:shield/FamilyShield.kt:119` (`prepareStart`), `:152` (`StartPlan(active, captureIpv6 = true, hijackDns = true)`) | Fox-specific `hijackDns` extra still to add (S5) |
| zeptun TOML (udp / pipeline / auth / fake-ip / hijack) | `K:AethoneVpnService.kt:1434-1441` | `udp = false` comes from `tcpOnly`; `hijack = true` only from the shield plan |
| tcpOnly plumbing | Dart `startVpn` arg `L:connection/platform_engine_adapter.dart:2975`, MainActivity `K:MainActivity.kt:303, 335`, service `K:AethoneVpnService.kt:76, 724, 1139-1141` (Lantern force via `K:shield/LanternGate.kt:20`) | Fox force = add a `FoxPorts.FOX_SOCKS` arm next to `LanternGate.forcesTcpOnly` (S5) |
| Restart / native retarget key | `K:AethoneVpnService.kt:1061-1101` (`NativeRetarget`), `:1142` (`gateKey`), `:1187-1200` | port + tcpOnly + strict + apps + routing + shield + gate already in the key |
| Loopback gate arming | `K:MainActivity.kt:563-581` (`loopbackGate`: armed only when `tunnel && shield enabled`), Dart `_armLoopbackGate` `L:…/platform_engine_adapter.dart:5573`, called at `:2896` | `require:true` for Fox still to add (S6) |
| zeptun credential source | `K:AethoneVpnService.kt:1136` (`LoopbackSession.current`) → `:1437` (`SocksAuth.tomlLines(gate?.credentials)`) | unchanged; `FoxSession` creds are alnum now (S2 partly done) |
| Port slot / shield accounting | `K:shield/SocksAuth.kt` (`FOX(FoxPorts.FOX_SOCKS)` row), probed by `K:shield/FamilyShield.kt:415` (`Listener.entries` + `tunnelPorts`) | **S1 done in cycle 2** except the guard source (`FoxEngine.authArmed` arm at `:424` once FoxEngine exists) |
| Lantern walk to mirror (2L) | `L:…/platform_engine_adapter.dart:3072-3100` (2L), port-free wait `:2851` / `_waitForPortFree` `:3680`, listener wait `:3404-3412` (`_lanternListenerBudget` `:1204`), probe `:3453` (`_probeUntilReadyFollowingCore` `:3868`), `readyBudget` `:1324`, `_pollCoreOnce` `:3747`, `_watchLantern` `:5659`, `_startLantern` `:5600`, `_stopLantern` `:6046`, `_hardCleanup` `:4962`, ticker `_startTicker` `:4503` | design §2 unchanged; only the line numbers moved |
| Platform channel (Lantern block to mirror) | `K:MainActivity.kt:582-640` (`lanternStart/Stop/Status/Control`); channel registration `:254-262` (`ShieldChannel`, `UpdateChannel`) | — |
| Transport modes / ids | `L:connection/transport_modes.dart:174` (`lantern`), `:224` (`all`), `:241` (`byId`), `ExitKind` `:11`; hybrid `L:connection/hybrid_routing.dart:142` (`profileOf`); country routing `L:connection/country_routes.dart:119-130`; IAPE `L:connection/iape/iape_hub.dart:110` (`ofTile`) | — |
| Engine status event to mirror | `L:connection/engine.dart:110` (`EngineLanternServers`) | — |
| HTTP proxy front | `L:connection/core_pro_settings.dart` `kDefaultHttpProxyPort = 1823` (unchanged), adapter `L:…/platform_engine_adapter.dart:744` | port clash with Fox resolved (§9 G-5) |

---

## 1. Where Fox gets added (Q1)

### 1.1 Dart model

> *Line refs in this subsection are at `23331635` (not re-checked line by line in cycle 2); §0a has the current integration points.*

| Change | Where | Notes |
|---|---|---|
| `ProtocolId.fox` + `bool get isFox` | `L:core/app_assets.dart:16-34, 36-51` | Append after `lantern` (enum order is persisted by **name**, `L:connection/settings_persistence.dart:150-157`, so order is free). |
| Logo assets + switch arm | `L:core/app_assets.dart:317-319, 365`; `L:features/shared/protocol_glyph.dart:76` | Switch at `:365` is exhaustive → compile error until added (good). New `assets/protocols/fox-{light,dark,selected}.svg` (design work; must not use Mozilla/Firefox marks — trademark, UNKNOWN legal review). |
| `ExitKind.foxExit` | `L:connection/transport_modes.dart:11-18` | |
| `TransportModes.fox` (`port 1824`, `tcpOnly: true`, `cliValue: 'libfoxcore.so (:fox) socks 127.0.0.1:1824'`) and add to `all` | `L:connection/transport_modes.dart:174-201` | `byId` uses `all` (`:201`), so Fox **must** be in `all`. Update `T:design_tokens_test.dart:307-311` (expects 12 → 13) and add a Fox row next to `:313-317`. |
| Location wheel: `selectable(fox) = false`, `allowedCodes(fox) = [autoCode]` | `L:connection/transport_modes.dart:273-274, 288-303` | Server/country choice via core_api 2 is **UNKNOWN**; M4 = Mozilla's pick only. |
| `protocolCycleOrder` | `L:connection/connection_store.dart:61-75` | Append `ProtocolId.fox`, but the cycle helper (`:79-82`) must skip it when `FoxGate.visible == false`. |
| Restore clamp | `L:connection/settings_persistence.dart:150-168` | A persisted `fox` on a build/device where Fox is hidden must restore to the default, never to a hidden tile. |
| Country routing | `L:connection/country_routes.dart:97-135` | `countryRoutingPath` falls to `_ => aetherRouter` (`:121-124`) — **wrong for Fox** (no Aether core runs). Add `CountryRoutingPath.none` and map `fox → none`; `routingAreaAppliesTo` (`:131-136`) then returns false for Fox and the Routing page must show the bypass note again (round-28 removed it). The core has no routes file in core_api 2 (UNKNOWN otherwise). |
| IAPE | `L:connection/iape/iape_hub.dart:61-69, 72-82, 86-101` | **Not** in `ladder()`; `ofTile` is exhaustive → add `ProtocolId.fox => IapeCandidate('fox', WireClass.tcp, energyPrior: .6)` (stats-only, like the families `:94-100`). `tileOf` needs no arm (falls to `_`). Test: `iape_fox_not_in_ladder_test`. |
| Hybrid | `L:connection/hybrid_routing.dart:131-153` | `profileOf(fox)` → null in M4 (see §3). |
| Analytics | `analyticsProfile: modeId.name` (`L:connection/platform_engine_adapter.dart:1724`) | New profile string `"fox"`; any label table in analytics that enumerates profiles is UNKNOWN (not checked). |

### 1.2 Protocol sheet & settings

> *Line refs in this subsection are at `23331635` (not re-checked line by line in cycle 2); §0a has the current integration points.*

| Change | Where |
|---|---|
| A full-width Fox card **below** Lantern, only when `FoxGate.visible` | `L:features/home/protocol_sheet/protocol_sheet.dart:494-529` (grid style) and `:785-787` (gallery style). `_sheetRows` is `const` → make the Fox row a separate conditional row appended at build time, not a const entry. Card carries the **"Preview"** badge (§5). |
| Settings › Protocols tile `settings-proto-fox` + search entry | `L:features/settings/settings_screen.dart:175, 249-254, 874-881` (mirror Lantern) |
| New `L:features/settings/fox_page.dart` (`FoxSettingsPage`) | Modelled on `L:features/settings/lantern_page.dart` **minus** UDP/strict switches (`:116-135`), **minus** the Telegram `tg://socks` hand-off (`:135`; the Fox listener has secret per-session creds — must never be exported), **minus** connect budget. Contents: unofficial disclaimer (`docs/fox-provider.md:3-7`), Preview limits, account (masked email, signed-in state, Sign in / Sign out), quota (remaining/limit/reset), active transport, last error, and (debug only) the dev enable switch. |
| Failure caption hints | `L:features/home/home_screen.dart:795-797` today shows `failureCodeLabel: code` for everything but `vpnPermissionDenied`. Add hints for `foxAuth`, `foxQuota`, `foxRegion`, `foxUnavailable`, `foxProxyUnsupported`, `foxHeld` (+ strings in `L:l10n/app_strings.dart` for fa/en/ru/zh/tk). |

### 1.3 Port slot, Family Shield, loopback guarding

| Change | Where | Why |
|---|---|---|
| **DONE (cycle 2)** `FOX(FoxPorts.FOX_SOCKS = 1824, "fox", false)` in `SocksAuth.Listener` + doc row | `K:shield/SocksAuth.kt` | `authCapable` stays false like every row (status trusts runtime evidence only). Pinned by `KT:fox/FoxPortPlanTest`. |
| Shield status guard source for 1824 | `K:shield/FamilyShield.kt:424`: add `port == SocksAuth.Listener.FOX.port && FoxEngine.authArmed -> "secret"` | Same pattern as Lantern (`LanternSidecar.authArmed`). 1824 is already probed (`:415` iterates `Listener.entries` + `tunnelPorts`, which `prepareStart` sets to the session port, `:128`). |
| `LoopbackGuard` | `K:shield/LoopbackGuard.kt:19` doc only (1819–1822 and Fox 1824, updated). No code: Fox does not use an in-process `GuardedListener` (`:148-190`); it enforces RFC 1929 in the core (`docs/fox-provider.md:134-136`). | |
| Expected runtime verdict | `LoopbackSession.guarded()` = listening ∧ guard ∧ foreign probe refused (`K:shield/LoopbackSession.kt:235-236`); Fox core refuses no-auth (`docs/fox-provider.md:134-135`) → probe `AUTH_REQUIRED` (`:180-182`) → guarded. Device row required. | |

### 1.4 How the session credential reaches zeptun (key decision)

**Finding:** zeptun's SOCKS credential comes from **one** place: the Family-Shield loopback gate session
(`K:AethoneVpnService.kt:1136` → `SocksAuth.tomlLines(gate?.credentials)` at `:1437`). The gate is armed **only when
tunnel ∧ shield enabled** (`K:MainActivity.kt:563-581`); otherwise zeptun sends no auth. The Fox core **requires** RFC 1929
(`docs/fox-provider.md`). `SocksAuth.tomlLines` `require`s alphanumeric credentials; since M4 S3 `FoxSession` usernames are
`"fox"+16 hex` (alnum, `K:fox/FoxSession.kt`), so FoxSession creds would no longer throw — the gate-session decision below still holds
(one secret per session).

**Decision: Fox uses the gate session's credential; it does not invent a second one.**
1. `loopbackGate` gets an argument `require: true` (sent by the Dart walk for Fox). Native arms the gate when
   `tunnel && (shieldEnabled || require)` (`K:MainActivity.kt:530-533`). Every other engine keeps today's behaviour.
2. `FoxSession` gains `FoxSession.forGate(port = FOX_SOCKS_PORT, user = LoopbackSession.USER, secret)` (pure JVM, validates
   alnum, 1..255) next to `create()`/`guardian()` (`K:fox/FoxSession.kt:56, 63`). `create()` stays for `healthCheck()` (ephemeral port 0).
3. zeptun then authenticates with `aethone`/`<secret>` automatically (no VpnService change for auth), and the
   Dart probe already offers the same creds (`TunnelProbe.sessionCredentials`, set in `_armLoopbackGate`,
   `L:connection/platform_engine_adapter.dart:3447-3471`; used in `L:connection/tunnel_probe.dart:157-170`).
4. The secret never leaves the uid: Dart → `foxStart` channel (in-process) → Messenger Bundle to `:fox` (same uid) →
   JNI; never argv, never intent extras, never logged (`FoxSession.toString` is redacted, `FoxSession.kt:58`).
   Change of order vs. Lantern: Lantern reads the **file** (`--socks-auth-file`, `K:LanternSidecar.kt:113-116`); Fox
   gets the value in the START config.
5. The VpnService restart key already contains `gateKey` (`K:AethoneVpnService.kt:1142, 1187-1200`) → a rotated
   secret restarts zeptun, so zeptun and the core can never disagree.

Rejected alternative: per-engine creds passed to the VpnService via intent extras (extras transit system_server) or
a static holder (would need a second credential path in `startTunnel` and a second zeptun restart key).

### 1.5 Platform channel methods (`aethone/engine`, main process)

> *Line refs in this subsection are at `23331635` (not re-checked line by line in cycle 2); §0a has the current integration points.*

Add next to the Lantern block (`K:MainActivity.kt:545-583`), all **off the main thread** (FoxCoreClient blocks up to
5 s bind + 15 s per call, `FoxCoreClient.kt:195, 277`), reply via `runOnUiThread` like `lanternControl` (`:567-583`):

| Method | Native | Reply |
|---|---|---|
| `foxStart {port:1824, mode:"guardian"}` | `FoxEngine.start(ctx)`: `FoxFeature.enabled` → vault credential → `FoxSession.forGate(...)` → `client.start(session)` | `{ok, listen, mode, transport, quota, pass_expires, last_error}` or `error(code, msg)` with `code` = `foxDisabled / foxNoAccount / foxHeld / foxUnavailable / foxStartFailed` |
| `foxStop` | `client.stop()` then `client.release()` (warm, §2.4) | `null` |
| `foxStatus` | `client.status()` → `FoxStatus.parse` (pure JVM, strips nothing secret because the core reports none — **verify**) | `{running, linkState, mode, transport, quota{limit,remaining,reset}, last_error, pass_expires, serviceDied}` |
| `foxShutdown` | `client.shutdown()` (only for "Sign out" / dev) | `null` |

Separate channel **`aethone/fox`** for account/feature (registered in `configureFlutterEngine` beside
`ShieldChannel`/`UpdateChannel`, `K:MainActivity.kt:300-309`): `availability` (`{packaged, activationReady, enabled, held, releaseReady}`
from `FoxBundledCore.locate`, `FoxFeature.*`, `FoxCoreHealth.held`), `setEnabled` (debug UI only;
`FoxFeature.setEnabled` already refuses in release, `FoxFeature.kt:59-60`), `signIn`, `signOut`, `account`.
Push events: `EngineBridge.invoke("onFoxEvent", {kind:"died"|"lost", detail})` from `FoxBinder`'s `onLost`
(`FoxCoreClient.kt:138`) — `EngineBridge` already hops threads (`K:EngineBridge.kt:18-33`). Polling remains the
authority; the push only shortens detection.

`FoxEngine` (new `K:fox/FoxEngine.kt`, main process) owns the **single** `FoxCoreClient` (`FoxCoreClient` already is
"single owner of the active session", `docs/fox-provider.md:687-691`) and exposes `authArmed`. The debug receiver must
reuse `FoxEngine.client` instead of its own companion instance (`FoxPocReceiver.kt:39, 98`) so a dev command never
binds a second client against a live session.

### 1.6 VpnService start/stop path for a sidecar SOCKS engine

No new service. Fox follows the Lantern order in the Dart walk (`L:connection/platform_engine_adapter.dart:2896`
gate → `:2956-2990` `startVpn` → `:3072-3100` core start (2L)): **TUN first, then the core**; zeptun holds early clients.
Native changes in `K:AethoneVpnService.kt` (lines at `012801c4`):

| Item | Change |
|---|---|
| tcpOnly | Dart sends `tcpOnly: true` (mode flag, `L:…/platform_engine_adapter.dart:2975`). Defence in depth: extend `:1139-1141` to `tcpOnly \|\| port == FoxPorts.FOX_SOCKS \|\| LanternGate.forcesTcpOnly(…)`. Result: `udp = false` line (`:1434`) → zeptun answers UDP with ICMP unreachable (comment `:1402-1420`), QUIC apps fall back to TCP. **Not implemented yet** (§9 G-proposal tcpOnly). |
| socksStrict | `false` (Fox core's SOCKS server handles pipelined greeting — host JNI smoke covered CONNECT; pipelining itself **UNKNOWN**, device row D7). |
| IPv6 | **Revised (cycle 2):** the base now plans the TUN with `K:net/TunPlan.kt` and applies it at `K:AethoneVpnService.kt:1372-1375`: shield off ⇒ `Ipv6Policy.BLOCK` (no v6 parameter ⇒ Android BLOCKS IPv6 for tunneled apps — no leak); a failed capture rebuilds the builder IPv4-only (fail-closed, `TunPlan.apply`). So Fox needs **no** IPv6 fix to be leak-free. Optional: an extra `EXTRA_CAPTURE_IPV6` → `Ipv6Policy.CAPTURE` for Fox so v6-only/NAT64 apps keep working through zeptun fake IPs (`fc00::/18`, ATYP=domain); then add it to the retarget key (`:1061-1101`). Evidence: `KT:net/TunPlanIpv6AuditTest`, `docs/IPV6-ROUTING-AUDIT.md`. |
| DNS | `fake_ip = true` is unconditional (`:1440`). Add extra `EXTRA_HIJACK_DNS` (Fox: true) → `hijack = true` (`:1441` today only when `shieldPlan.hijackDns`): any port-53 query to a hard-coded resolver is answered locally instead of becoming a UDP flow that `udp=false` would reject. Remote resolution then happens by the core/Mozilla through ATYP=domain (CONNECT with name; inferred from zeptun passing `name` into the route callback, `scripts/zeptun-hybrid-routing.patch:2581`; byte-level proof = device row D5). |
| Per-app / loop prevention | Unchanged: `K:net/AppScopePlanner.kt:85` excludes `selfPackage` (or keeps it outside an allow-list) ⇒ `:fox` (same uid) dials Mozilla outside the TUN; no `protect()` plumbing needed. |
| Stop | Unchanged `stopVpn` (`K:MainActivity.kt:365`). Dart `_hardCleanup` (`L:…/platform_engine_adapter.dart:4962`) adds `_stopFox()` beside `_stopLantern()` (`:6046`). |
| Proxy mode | **Not supported for Fox in M4**: proxy users would need the per-session secret in their apps, and the gate is disarmed in proxy mode (`K:MainActivity.kt:563-581`). Walk fails early with `foxProxyUnsupported` (mirrors the `platformLimit` guard, `L:…/platform_engine_adapter.dart:2831-2840`). `CoreHoldService` is therefore not used by Fox. |

MainActivity `startVpn` (`K:MainActivity.kt:292-364`) passes the new booleans through (`call.argument<Boolean>("captureIpv6")`,
`"hijackDns"`) like `tcpOnly` at `:303, :335`.

---

## 2. Lifecycle mapping (Q2)

### 2.1 The Fox walk (new branch `2F` in `_connectOnce`, modelled on `2L` at `:1788-1835`)

```
store: disconnected → starting
1.   guard: !tunnel → fail(foxProxyUnsupported); !FoxGate.visible → fail(foxUnavailable)
1-.  if hadPreviousSession: _waitForPortFree(1824)                      (:2851; impl :3680)
1.   VPN permission                                                                     → waitingForPermissions
1a.  gateFile = _armLoopbackGate(tunnel, require: true)                  (:2896; impl :5573)  creds → TunnelProbe
1b.  startVpn{port:1824, tcpOnly:true, captureIpv6:true, hijackDns:true, socksStrict:false, …}; await 'up'
2F.  emit connecting; r = foxStart  (FoxEngine: enabled? account? held? → client.start(forGate))
       r.error → _hardCleanup + fail(mapped code, §2.3)
3.   _waitForListenerFollowingCore(1824, budget _foxListenerBudget = 30 s)   (call :3404; impl :3781)
4.   _probeUntilReadyFollowingCore(1824, readyBudget(fox) = 60 s)            (call :3453; impl :3868)
       probe = SOCKS5+RFC1929, ATYP=domain www.cloudflare.com:80, GET /cdn-cgi/trace (tunnel_probe.dart:1-12)
       port 80 is in Mozilla's TCP allow-list (RESEARCH §A UDP row: 80/443/8080/8443)
5.   connected (ONLY here) → _startTicker                                    (:4503)
```
`_pollCoreOnce` (`:3747-3748`) gains `if (_foxActive && _foxFailure != null) return _foxFailure;` so steps 3–4 follow the
core exactly as they follow Lantern. `_foxFailure` is set by a 1 s `_watchFox` (copy of `_watchLantern`, `:5659`) that
calls `foxStatus` and treats `serviceDied`, `linkState ∈ {DEAD, UNRESPONSIVE}` or a terminal `last_error` as failure.
Both budgets are placeholders: core_api 2 cold-start time (FxA token refresh → ProxyPass → upstream) is **UNKNOWN**; measure on
device and set via `readyBudget` (`:1324`, add a `ProtocolId.fox` arm).

Whether core_api 2 binds 1824 before or after the first upstream session works is **UNKNOWN**. The walk does not
depend on it: Connected comes only from step 4.

### 2.2 State correspondence

| AETHONE `VpnState` (`L:connection/connection_state.dart`) | `FoxLink.State` (`K:fox/FoxLink.kt:20`) | Native call |
|---|---|---|
| disconnected | UNBOUND, or BOUND/LOADED in a warm `:fox` (≤ 120 s, `FoxWarmIdle`) | — |
| starting / waitingForPermissions | unchanged (core not touched before TUN is up) | — |
| connecting | BINDING → BOUND → LOADED → RUNNING | `FoxCoreClient.start` |
| connected | RUNNING ∧ listener ∧ probe ok | `status()` every tick |
| reconnecting | RUNNING with failing probe (E_UPSTREAM/transient), or DEAD → in-place restart (§2.4) | `start` again (same gate creds) |
| disconnecting | RUNNING → LOADED (STOP) → warm/unbound | `stop()` + `release()` |
| failed | any terminal code (§2.3); `:fox` retired if `serviceDied` or UNRESPONSIVE (`client.shutdown()`) | |

### 2.3 Error mapping (core_api 2 `last_error` + host codes → UI)

> *Line refs in this subsection are at `23331635` (not re-checked line by line in cycle 2); §0a has the current integration points.*

`FoxFailurePolicy.classify` (`FoxFailurePolicy.kt:57`) is extended so E_AUTH/E_QUOTA/E_REGION/E_UPSTREAM/E_CONFIG map to
`AUTH / QUOTA / CONTROL_PLANE` (never counted by `FoxCoreHealth`, consistent with `docs/fox-provider.md:301`).

| Source | Dart code | VpnState | Retry? | User copy (gist) |
|---|---|---|---|---|
| `E_AUTH` | `foxAuth` | failed | no; account flagged `needsReauth` | "Firefox Account sign-in expired — sign in again" (button → sign-in) |
| `E_QUOTA` | `foxQuota` | failed | no until `quota.reset` | "Monthly Fox data used up — resets <local date>" |
| `E_REGION` (HTTP 451) | `foxRegion` | failed | no | "Mozilla does not serve this network's region" (relay = later milestone, RESEARCH §D.8) |
| `E_UPSTREAM` | — | connected→reconnecting via existing 2-strike probe rule (`:2842, :2904, :2963`) | yes, existing health policy | generic reconnecting |
| `E_CONFIG` | `foxConfig` | failed | no (app/core bug) | "Fox configuration error" + details |
| `E_DISABLED` / not packaged / `E_NO_CORE`/`E_LOAD`/`E_API` | `foxUnavailable` | failed | no | "Fox is not available in this build" |
| `E_HELD` (crash-loop guard, `FoxFailurePolicy.kt:32-37`) | `foxHeld` | failed | no (new APK clears) | "Fox stopped after repeated core crashes" |
| `E_IPC` bind refused/timeout | `foxStartFailed` | failed | `FoxCoreClient` already did its bounded retry | details only |
| `:fox` death while connected | — | reconnecting → one in-place restart → connected, else failed `engineClosed` | once | generic |
| vault empty | `foxNoAccount` | failed before any TUN work | no | "Sign in to a Firefox Account first" |

### 2.4 Cadence and keep-alive

> *Line refs in this subsection are at `23331635` (not re-checked line by line in cycle 2); §0a has the current integration points.*

* Ticker = existing `_statsInterval` 5 s (`:736`) with its background throttling (`:2700-2727`); add **1F**: `foxStatus` every tick
  (cheap local Messenger round trip) before the trace. Quota/transport/pass-expiry flow to the store as a new
  `EngineFoxStatus` event (add to `L:connection/engine.dart:47-160` like `EngineLanternServers`), shown on the Fox page.
* `:fox` keep-alive: the main process holds a `BIND_AUTO_CREATE` binding during the session and is itself foreground via the VPN service
  (`docs/fox-provider.md:676-679`) — no new FGS.
* **In-place restart** on `:fox` death while connected: `_emit(EngineHealthProbeFailed())` (→ reconnecting via `_onHealthFailed`, `:1389-1390`), one
  `foxStart` with the **same** gate secret (zeptun untouched), then listener + probe; success → connecting → connected
  (legal, `connection_state.dart` reconnecting→connecting). A second death within the session → failed. Crashes still count in
  `FoxCoreHealth` (3 → hold).
* Disconnect: `foxStop` = `stop()` then a new `FoxCoreClient.release()` that unbinds **and arms `FoxWarmIdle`** (today only
  `healthCheck` arms it, `FoxCoreClient.kt:441-446`). Sign-out uses `shutdown()` so no credential stays in a warm process.
* `pass_expires`: informational; renewal is the core's job (RESEARCH §A Guardian row). If status shows an expired pass and the
  probe fails → normal reconnecting path.

---

## 3. Hybrid and per-app routing (Q3)

> *Line refs in this subsection are at `23331635` (not re-checked line by line in cycle 2); §0a has the current integration points.*

* **Per-app tunnelling** (`appTunnelMode` allow/disallow): works unchanged — it is Builder-level (`AethoneVpnService.kt:656-693`).
* **Country routing area**: not enforceable for Fox in M4 (§1.1) → honest bypass note.
* **Fox as a hybrid route target: not in M4; feasible later with three changes.**
  1. zeptun route servers are bare endpoints (`scripts/zeptun-hybrid-routing.patch:288-305`); credentials come from the single
     `[handler.socks5]` block. With §1.4 (one gate secret for the session) the Fox core and Aether listeners share the same
     credential, so auth is compatible **if** Aether/Tor listeners accept a client that offers user/pass — Aether "admits zeptun as
     its own process either way" (`AethoneVpnService.kt:470-472`), which is an accept-gate, not proof of method negotiation → UNKNOWN.
  2. `udp` is global (`patch:1782` checks `handler.socks5.udp == .disabled` once) → a hybrid profile containing Fox must be
     tcpOnly for **all** routes, or zeptun needs a per-route UDP flag.
  3. Two cores at once (in-process Aether + `:fox`, ≈ 50 MB PSS extra, `docs/fox-provider.md:456-465`) and a new profile in
     `HybridRouting.profileOf` (`L:connection/hybrid_routing.dart:135-153`), e.g. `aetherFox` = WARP 1819 default + Fox 1824
     for selected apps/domains, plus a walk that starts both cores and probes both listeners.
  Recommended: slice S11 (optional), after S1–S10 are proven on devices.

---

## 4. Credentials (Q4)

### 4.1 Sign-in activity (native, Kotlin)

> *Line refs in this subsection are at `23331635` (not re-checked line by line in cycle 2); §0a has the current integration points.*

* New `K:fox/FoxSignInActivity.kt` (main process, `exported=false`), launched by `aethone/fox.signIn`; result returns only
  `{ok, email_masked}` to Dart — the token is written to the vault inside the activity, never crosses the channel.
* Dependency: `androidx.webkit:webkit` (not present today, `android/app/build.gradle.kts:169-178`) for
  `ProxyController.setProxyOverride` guarded by `WebViewFeature.isFeatureSupported(PROXY_OVERRIDE)`.
* WebView: Firefox UA, load `https://accounts.firefox.com/?context=fx_desktop_v3&service=sync&action=email`
  (Arman pattern, `arman/app/lib/ui/browser_signin.dart:60-80`); JS bridge answers `fxaccounts:fxa_status`,
  `fxaccounts:can_link_account`, captures `fxaccounts:login`/`oauth_login` (`:157-198`); accept messages only when the
  top frame origin is exactly `https://accounts.firefox.com`; token must match the 64-hex pattern.
* **Sign-in proxy:** Arman's restricted CONNECT proxy lives in its core (`arman/core/internal/signinproxy/signinproxy.go:1-15`,
  allow-list `:47-70`: domains firefox.com/mozilla.com/mozilla.org/mozilla.net + listed Google/Apple sign-in hosts). Whether
  core_api 2 exposes it is **UNKNOWN** (brief lists only start config + status). Plan: `K:fox/FoxSignInProxy.kt`, a main-process
  loopback CONNECT proxy with the **same allow-list**, HTTPS (port 443) only, armed while the activity is resumed, random port,
  closed on `onDestroy`. Upstream = direct (the app uid is outside the VPN) or — option — the active engine's SOCKS listener with
  gate creds when a session is up (helps on filtered networks). Every other host → 403.
* Hygiene: after capture, `CookieManager.removeAllCookies` + `WebStorage.deleteAllData`, `clearProxyOverride`; the WebView data
  dir (`app_webview`, root domain) must be excluded from backups (§4.3).
* Password/TOTP fallback flows (RESEARCH §A CAPTCHA row) are out of M4; the page handles MFA/CAPTCHA itself.

### 4.2 Vault

> **Cycle 2:** implemented as `K:fox/vault/` (A1: `FoxVault`, `AndroidKeystoreCredentialCipher` alias `aethone_fox_vault_k1`,
> `AndroidVaultIo` → `noBackupFilesDir/fox/vault`, `FoxCredentialRotation` incl. the core rev-2.1 TAKE/ACK protocol), see
> `docs/M4-A1-VAULT.md` §9; instrumented row I1 runs in the dispatch-only `fox-emulator` job. The bullets below are the
> original plan, superseded where they differ.

* New `K:fox/FoxVault.kt`: AndroidKeyStore AES-256-GCM key `aethone_fox_vault_v1`, no user auth (reconnect must work locked),
  `setRandomizedEncryptionRequired(true)`; same Keystore pattern as `K:shield/ShieldBiometric.kt:58, 84-95`.
* File `noBackupFilesDir/fox/account/vault.bin` (+ atomic temp/rename like `FoxFeatureFlag.write`, `FoxFeature.kt:128-137`).
  Safe from `FoxLegacyMigration`, which only deletes `cores/`, `staging/`, `state.json.tmp` (`K:fox/FoxLegacyMigration.kt:13-20, 45`).
* Content: opaque `{v:1, kind:"session"|"refresh", token, email, created_at}`. Which credential core_api 2 wants and whether it
  returns a rotated token for write-back is **UNKNOWN** (RESEARCH F-7). If it rotates, add a `credential_rotated` field to status
  and re-seal; never keep the decrypted token in Dart.
* Non-secret cache (masked email, last quota + reset, `needsReauth`) in a separate plain JSON so the UI never decrypts.
* Key loss (`KeyPermanentlyInvalidatedException`, restore to new device): vault unreadable → delete → `foxNoAccount`.
* Logging: no token, cookie, full URL with query, or email in `Log.*`, core log tail, or `EngineLogLine`. Test greps logcat in device
  row D9; JVM test asserts `toString()`/exceptions of `FoxVault`, `FoxSession`, `FoxStatus` are redacted.
* Delivery to core: START config adds `fxa_credential` (+ `mode:"guardian"`); `FoxIpc.validate` key whitelist (`FoxLink.kt:190`)
  must accept exactly the new keys and a re-checked `MAX_CONFIG_CHARS` (`:158`, 4096 likely enough for a 64-hex token; final
  credential size UNKNOWN). Credential is sent per START, never persisted in `:fox`.

### 4.3 Backup rules

**Cycle 2:** `<exclude domain="root" path="no_backup/fox" />` added to full-backup, cloud-backup and device-transfer
(belt-and-braces; the WebView exclude below is still to do with S10).
Originally: `res/xml/backup_rules.xml` and `data_extraction_rules.xml` excluded only Family-Shield data. `noBackupFilesDir` is never
backed up by the platform, so the vault needs no rule, but add explicit belt-and-braces excludes for the WebView data
(`<exclude domain="root" path="app_webview"/>`, both cloud-backup and device-transfer). Test `backup_rules_fox_test` (XML parse).

### 4.4 Dart side

`L:connection/fox/fox_account.dart` (`FoxAccountState {signedOut, signedIn(emailMasked), needsReauth}` + `FoxQuota`) fed by
`aethone/fox.account` and `EngineFoxStatus`. The Fox page shows "Sign in with Firefox Account" → `signIn`; after return it
refreshes `account`. Quota is shown only from the last real status (with its timestamp), never estimated.

---

## 5. Feature gating (Q5)

* Single truth on Android: `FoxFeature.enabled(ctx)` = flag file ∧ `activationReady` (debuggable ∨ `RELEASE_READY`)
  (`FoxFeature.kt:27, 38-46`) and `:fox` re-checks on every bind/LOAD/START (`FoxCoreService.kt:80-90, 140-143`).
* Dart `FoxGate.visible` = `availability.packaged ∧ activationReady ∧ enabled ∧ Platform.isAndroid` (Windows/Linux: false, like
  `LanternPlatform`, `L:connection/lantern_platform.dart:14-30`). Re-read on app resume.
* Dev switch only where `activationReady` is true (debug/DA/DAM builds); it calls `FoxFeature.setEnabled`. Release builds: no switch,
  no tile, no settings entry, restore clamp (§1.1).
* `RELEASE_READY` stays **false** through M4 (`FoxBundledCore.kt:31-40`); flipping it is the last, separately reviewed slice, together
  with the GPL notice/source offer in release (`docs/fox-provider.md:645-648`) and the release workflow staging the core.
* **Preview label** (card badge + top of Fox page + first-connect sheet), required wording (en; translate fa/ru/zh/tk):
  > **Fox — Preview (unofficial, not Mozilla).** Uses your own Firefox Account and Mozilla's free monthly data allowance.
  > **TCP only:** only web ports **80, 443, 8080 and 8443** work. UDP is off (calls, games and QUIC fall back or fail);
  > other ports (email, SSH, many messengers' fallback ports) will not connect. Tunnel mode only. Not in Auto.
  > Country selection and split routing by region are not available.

---

## 6. Ordered implementation slices (Q6)

> *Line refs in this subsection are at `23331635` (not re-checked line by line in cycle 2); §0a has the current integration points.*

Each slice builds and tests on its own; nothing becomes user-visible until S8 and nothing in release until S12.

| # | Slice | Files | Tests (new) | Risk |
|---|---|---|---|---|
| S1 | Port slot + shield accounting — **done in cycle 2 (port 1824, `FoxPortPlanTest`), guard arm pending FoxEngine** | `shield/SocksAuth.kt` (`FOX`), `FamilyShield.kt:420-424` (`FoxEngine.authArmed` stub false) | `KT:shield/SocksAuthFoxTest.socksAuth_fox_slot_is_1824_and_unique`; extend existing listener-set test for 1824 kind=`fox` | none (no behaviour) |
| S2 | Gate-credential session | `FoxSession.forGate`, alnum validation; `FoxIpc.validate` unchanged | `FoxSessionTest.forGate_uses_gate_user_and_secret`, `forGate_rejects_non_alnum`, `toString_redacts_gate_secret`, `SocksAuthFoxTest.tomlLines_accepts_gate_session` | low |
| S3 | core_api 2 host contract | `FoxBundledCore` (`EXPECTED_CORE_API=2`, new version + lock), `FoxIpc.validate` new keys, `FoxStatus.parse` (mode, transport, quota, last_error, pass_expires), `FoxFailurePolicy.classify` E_AUTH/E_QUOTA/E_REGION/E_UPSTREAM/E_CONFIG | `FoxIpcTest.start_accepts_fxa_credential_and_mode`, `start_rejects_unknown_key_v2`; `FoxStatusTest.parses_quota_and_last_error`, `unknown_fields_ignored`, `missing_quota_is_null_not_zero`; `FoxFailurePolicyTest.auth_quota_region_never_count_toward_hold`; `FoxBundledCoreTest.lock_matches_core_api_2` | **depends on the separate core work** (exact JSON names UNKNOWN until it lands; parser must be strict on types, lenient on extra keys) |
| S4 | `FoxEngine` + channel `foxStart/foxStop/foxStatus/foxShutdown`, `release()` with warm idle; debug receiver reuses `FoxEngine` | `fox/FoxEngine.kt`, `MainActivity.kt` (beside `:545`), `FoxCoreClient.release()` | JVM: `FoxEngineTest.start_refuses_when_disabled`, `start_refuses_without_account`, `stop_arms_warm_idle`, `second_start_reuses_running_session`; device rows B15/B16 rerun | threading (must stay off main thread) |
| S5 | VpnService: `captureIpv6`, `hijackDns` extras, Fox tcpOnly force, restart key, refuse on v6 failure | `AethoneVpnService.kt:58-113, 323-337, 475, 500-503, 639-649, 742`; `MainActivity.kt:319-378` | Pure helper `TunnelPlan.forFox(...)` extracted → `TunnelPlanTest.fox_forces_tcp_only`, `fox_captures_ipv6_even_without_shield`, `fox_refuses_when_ipv6_capture_fails`, `restart_key_includes_ipv6_flag`; regression: existing engines' TOML unchanged (`toml_unchanged_for_aether_lantern`) | **regression risk for all engines** — keep defaults false |
| S6 | Gate `require` | `MainActivity.kt:526-544`, Dart `_armLoopbackGate(tunnel, {require})` | `T:loopback_gate_fox_test.dart`: fox walk sends `require:true`; others unchanged; probe creds set | low |
| S7 | Dart model + walk branch 2F (hidden) | `app_assets.dart`, `transport_modes.dart`, `iape_hub.dart`, `country_routes.dart`, `platform_engine_adapter.dart` (2F, `_watchFox`, 1F tick, `_pollCoreOnce`, `_hardCleanup`, `readyBudget`), `engine.dart` (`EngineFoxStatus`) | `T:fox_walk_test.dart` with fake channel: `fox_connected_only_after_probe`, `fox_listener_timeout_fails_engineStartTimeout`, `fox_auth_error_fails_foxAuth_no_retry`, `fox_quota_error_carries_reset`, `fox_service_death_reconnects_once`, `fox_second_death_fails`, `fox_proxy_mode_refused`, `fox_cancel_mid_start_stops_core`; `T:design_tokens_test` 13 modes + Fox row; `iape_fox_not_in_ladder_test`; `country_routes_fox_has_no_routing_path_test` | walk is the most intricate code (`_stale(gen)` discipline at every await) |
| S8 | UI behind `FoxGate` | protocol sheet row, settings tile/search, `fox_page.dart`, failure hints, l10n, assets, restore clamp, cycle skip | `T:protocol_sheet_fox_test.dart`: `hidden_when_gate_closed`, `shown_with_preview_badge_when_open`; `fox_page_has_no_telegram_handoff`; `settings_restore_clamps_hidden_fox`; golden shots fa/en | trademark/branding review UNKNOWN |
| S9 | Vault + backup rules — **A1 vault + backup excludes done; rev-2.1 ACK protocol done (not wired)** | `fox/FoxVault.kt`, `res/xml/*` | Robolectric `FoxVaultTest.roundtrip`, `tamper_detected`, `key_loss_resets`, `never_logs_token`; `backup_rules_fox_test` | Keystore quirks on some OEMs (device row D10) |
| S10 | Sign-in activity + proxy | `FoxSignInActivity.kt`, `FoxSignInProxy.kt`, `aethone/fox.signIn/signOut/account`, `build.gradle.kts` (+webkit) | `FoxWebChannelTest.rejects_foreign_origin`, `rejects_non_hex_token`, `answers_fxa_status`; `FoxSignInProxyTest.allows_only_listed_hosts`, `refuses_non_443`, `closed_when_disarmed` (local sockets) | ToS/impersonation (RESEARCH §D.12-1); WebView proxy unsupported on old WebView → direct fallback |
| S11 | (optional) Hybrid `aetherFox` profile | `hybrid_routing.dart`, walk dual-core | `hybrid_fox_profile_test` | §3 unknowns |
| S12 | Release readiness | `RELEASE_READY=true`, release workflow stages core, GPL notice | `FoxReleaseReadinessTest` updated; full device matrix below | legal + Mozilla terms |

Device acceptance rows to add to `scripts/device-test/fox-bundled-acceptance.sh` (none run yet):
D1 connect→Connected only after trace; D2 kill `:fox` mid-session → reconnecting → connected; D3 force E_AUTH (revoked token) → `foxAuth`;
D4 IPv6-only/dual-stack network: `curl -6` from another app never shows the ISP IPv6 (leak test); D5 DNS leak test (no UDP/53 leaves
physical iface; tcpdump on rooted/emulator); D6 UDP app (QUIC) falls back to TCP; D7 pipelined SOCKS (Telegram) works with `socksStrict=false`;
D8 Shield on + Fox: 1824 reported guarded (`auth-required`); D9 logcat contains no token/secret/email; D10 vault survives reboot,
cleared by sign-out; D11 Private DNS = strict (DoT 853 is not a Mozilla-carried port) — expected broken DNS, UI must warn
(`FamilyShield.privateDnsStrictMode` exists, `FamilyShield.kt:141`); D12 port 22/993 connect fails fast (SOCKS failure reply, not hang).

---

## 7. Risks (top)

1. ~~IPv6 leak with the shield off~~ — **fixed in the base** (`K:net/TunPlan.kt`: shield off ⇒ IPv6 BLOCKED, failed capture ⇒ IPv4-only rebuild;
   `KT:net/TunPlanIpv6AuditTest`). Open product question only: capture `::/0` for Fox (works on v6-only/NAT64) or keep it blocked.
2. **Gate unification** changes the meaning of "gate armed" (no longer implies shield on). Any code that treats `LoopbackSession.current != null`
   as "shield active" must be checked; I found only credential/probe uses (`AethoneVpnService.kt:474-476`, `FamilyShield.kt:410-445`,
   `tunnel_probe.dart:157-170`), but a full audit is part of S6.
3. **Port restrictions** (TCP 80/443/8080/8443 only) make Fox unsuitable as a general VPN; Preview copy must say so.
4. **Private DNS strict / DoT** breaks DNS under Fox (UNKNOWN exact Android behaviour per version).
5. **core_api 2 shape** (field names, credential type, rotation, listener timing, sign-in proxy) is UNKNOWN until the core lands; S3 isolates it.
6. **Memory**: `:fox` ≈ 49–53 MB PSS while warm (`docs/fox-provider.md:456-465`); battery/CPU not measured.
7. **ToS / impersonation** of Firefox's OAuth client and UA (RESEARCH §D.12-1) — owner decision, unchanged by this design.

## 8. UNKNOWN register

| # | Unknown | Resolves in |
|---|---|---|
| U1 | ~~core_api 2 START keys, status field names/types, credential kind, rotation write-back~~ — resolved by CORE-API-2 (+ rev 2.1 §9 TAKE/ACK); app side parsed and tested, pending a pinned api-2 release asset | S3 (core repo) |
| U2 | Whether the core binds 1824 before upstream is ready; cold-start time → budgets | S7 + device D1 |
| U3 | Mozilla IPv6 egress for ATYP=4 targets | D4 |
| U4 | zeptun fake-IP issues AAAA fakes when the TUN has v6; CONNECT carries ATYP=domain for every fake-IP flow | D4/D5 |
| U5 | Fox core SOCKS tolerates zeptun's pipelined greeting + optimistic data | D7 |
| U6 | Aether/Tor listeners negotiate when offered user/pass (hybrid only) | S11 |
| U7 | Sign-in proxy exposed by core_api 2 (else Kotlin proxy) | S10 |
| U8 | Android Private DNS behaviour on a VPN network per version | D11 |
| U9 | Analytics label tables enumerating profiles | S7 review |
| U10 | Fox branding/trademark acceptability | S8 review |

## 9. G-proposal status (IPv6/routing audit `docs/IPV6-ROUTING-AUDIT.md` §G, product list `docs/FOX-PRODUCT-PROPOSALS.md`) — cycle 2

| # | Proposal | Status at `012801c4` |
|---|---|---|
| G-1 | AAAA fakes in BLOCK mode | open (no change) |
| G-2 | zeptun early-accept turns SOCKS refusals into connect-then-reset | open; matters most for Fox (port allow-list/quota/auth) |
| G-3 | **`dns_system_fallback` for Fox on v6-only without CLAT** | app side supports it (`FoxGuardianConfig.dnsSystemFallback`, validated by `FoxConfigRules`), **not set by any caller yet** — FoxEngine (A4) must default it to `true` (or ship a v6 DoH literal) when it builds the guardian config |
| G-4 | Use NetworkWatch's ignored `v4`/`v6` flags | open (Dart/IAPE) |
| G-5 | **Fox port collision with `kDefaultHttpProxyPort` 1823** | **RESOLVED**: Fox = 1824 (`FoxPorts.FOX_SOCKS` / Dart `kFoxSocksPort`, reserved in `kReservedLocalPorts`); HTTP proxy default stays 1823; Tor HTTP default 1824 → 1826 (M4.3: provenance-aware, a stored 1824 is kept and withheld at runtime, docs/PORT-PLAN.md); `KT:fox/FoxPortPlanTest`, `T:core_pro_settings_test.dart` |
| G-6 | UI copy for blocked IPv6 | open |
| G-7 | v4 CIDR rules vs NAT64 forms | open (docs) |
| H-1 (product) | **Fox mode = `tcpOnly`** | **not implemented** — there is no Dart `TransportModes.fox` yet (S7); requirement stands: `tcpOnly: true` on the mode **and** the native force next to `LanternGate.forcesTcpOnly` (`K:AethoneVpnService.kt:1139-1141`, S5) |

