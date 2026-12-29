# Fox network: DNS, IPv6 and TCP-only (M4.3 Workstream B)

Branch `fox-m4.3-net`, from `fox-m4.1-sync` @ `e70d40f3`. Core read at
`AETHONE-fox-core` `m4.2-credential` @ `2ebf39d` (read-only; nothing was
changed or pushed there). Base `ci-bootstrap/v4.4` @ `1f78fee1` (PR #51) was
read for the IPv6-only handling pattern, not merged.

Evidence labels used below: **[SRC]** code reading, **[JVM]** Kotlin unit
test (pure JVM or Robolectric), **[GO]** Go unit test run locally against the
core source, **[CI]** GitHub Actions run, **[EMU]** emulator, **[DEVICE]** real
phone. Nothing in this document is device evidence unless it says
`[DEVICE]`, and nothing here was tested on a device.

No request was made to Mozilla FxA/Guardian. The only network traffic of this
workstream was reading the public TLS certificates of `1.1.1.1`, `8.8.8.8`
and `9.9.9.9` (to check their IPv6 IP SANs) and GitHub.

---

## 1. The DNS paths when Fox is active (B1 trace)

There are **two separate DNS planes**. Only the second one is configurable,
and neither carries an app's query to the local network.

### 1.1 Apps' DNS (data plane) [SRC]

```
app ──UDP/53──▶ TUN 172.19.0.2 ──▶ zeptun fake-IP DNS (answers locally,
                                    A 198.18.0.0/15, AAAA fc00::/18)
app ──TCP to 198.18.x.y──▶ zeptun ──SOCKS5 ATYP 0x03 (the NAME)──▶ Fox core :1824
Fox core ──HTTP/2|1.1 CONNECT name:port (inside TLS)──▶ Mozilla proxy ──▶ exit resolves the name
```

* `AethoneVpnService` TOML: `[dns] fake_ip = true`; the TUN DNS server is
  `172.19.0.2` (`TunPlan.V4_DNS`). zeptun answers UDP/53 to that address in
  `stack/udp.zig` **before** any UDP session, judge or handler is consulted,
  so the answer exists even with `udp = false`.
* zeptun sends the SOCKS request as ATYP 0x03 (domain) for every fake
  destination (`handler.zig`, audit §5.3). The Fox core forwards it
  **unresolved** in the CONNECT authority (CORE-API-2 §4). No local or
  system resolution of an app's name happens anywhere in AETHONE.
* An app that sends UDP/53 to an outside resolver (hard-coded `8.8.8.8`):
  that is a UDP flow. In a Fox tunnel it is refused with ICMP
  port-unreachable (§3), so the app falls back to the system resolver,
  i.e. to the fake-IP DNS. It never leaves the device.
* DoT/DoH an app does itself (Private DNS strict, browser DoH): TCP 853 is
  not a port Mozilla carries (`allowed_tcp_ports` 80/443/8080/8443) → REP
  0x02; TCP 443 DoH rides the tunnel like any HTTPS. Never direct.

### 1.2 The core's own DNS (control plane) [SRC][GO]

The Fox core resolves only the names it dials itself: FxA, Guardian, Remote
Settings and the Mozilla proxy host (`guardian.dns`, CORE-API-2 §3;
`resolver.go` package comment). It runs in `:fox`, which **shares the app
uid**. That uid is always outside the TUN (`AppScopePlanner`: disallowed, or
implicitly outside an allow-list; `TunPlanIpv6AuditTest`), so:

| Path | Where it goes | Encrypted |
|---|---|---|
| DoH to `1.1.1.1` / `8.8.8.8` / `9.9.9.9` (upstream "Automatic") | underlying network, IPv4 | yes (TLS, IP-SAN checked) |
| DoH to the IPv6 literals (new, §2) | underlying network, IPv6 | yes |
| System resolver (`dns_system_fallback`) | Go cgo resolver on Android (`net/conf.go`: android → cgo) → bionic `getaddrinfo` → netd **for the app uid** → the underlying network's DNS (or Android Private DNS when active) | only with Private DNS |

**Which network does the system resolver use?** The app uid's default
network, which is the physical one, because the uid is excluded from the VPN.
It never goes into the tunnel (no loop), and it is never an app's query.

**Is the fallback a leak?** Not of user traffic. It discloses the
control-plane *host names* (e.g. the Guardian API, the proxy host) to the
local network's resolver. The same network already sees those hosts' IPs and
TLS SNI on the connections that follow (the Fox path does not use ECH:
`resolver.LookupECH` has no caller in the core). Integrity: every control-
plane connection is certificate-checked, and while any DoH server answers,
the core ignores a system answer that is a filtering block page
(`IsBlockPage`, Iran's 10.10.34.x / 2001:4188:2:600:10:10:34::/112) —
`TestABlockPageWaitsForTheServers`, `TestM43FallbackIgnoresBlockPageWhileDoHWorks` [GO].

### 1.3 Why it mattered: IPv6-only networks [SRC][GO]

The upstream DoH list is IPv4 literals. On an IPv6-only network **without**
CLAT (no NAT64 prefix discovered), none of them is reachable, and with
`dns_system_fallback:false` (what every caller sent before) the core cannot
resolve the Guardian/proxy host at all → Fox cannot start. With CLAT
(464XLAT), IPv4 literals work through translation.

## 2. B1 decision: conditional fallback + IPv6 DoH literals

| Option | Pros | Cons |
|---|---|---|
| A. Fallback always on | Starts everywhere, incl. networks that block DoH | Mozilla host names go plaintext to every local resolver; system answers can be poisoned (mitigated by cert checks / block-page filter) |
| **B. Conditional (chosen)** + IPv6 DoH literals | Encrypted-only where DoH works; works on v6-only without CLAT; learns per network when DoH is blocked | A first start on a DoH-blocking network fails once before the network is marked; needs network facts at start |
| C. Never | Never plaintext | Fox cannot start on v6-only without CLAT or where DoH is blocked |

Implemented (`fox/FoxNetPlan.kt`, [JVM] `FoxNetPlanTest`):

* **`dns` is always the dual list** `FoxNetPlanner.DOH_DUAL` = upstream's
  three IPv4 DoH URLs **plus** `https://[2606:4700:4700::1111]/dns-query`,
  `https://[2001:4860:4860::8888]/dns-query`, `https://[2620:fe::fe]/dns-query`.
  Each operator's certificate lists the IPv6 literal as an IP SAN (checked
  2026-12-28 with `openssl s_client`). The core races all servers at once
  and takes the first answer, so an unreachable family only costs a fast
  ENETUNREACH. Because `dns` is a **START-only** field (FoxRefresh cannot
  change it), one list valid on every family means a network change never
  needs a new list.
* **`dns_system_fallback`** (AUTO, the default):
  * `true` on IPv6-only **without** CLAT (`v6-only-no-clat`);
  * `true` when Android Private DNS is active (`private-dns`: the "system"
    path is DoT already);
  * `true` when a previous Start/Refresh on **this** network failed with
    `last_error.detail == "no_network"` while the network was present and
    validated and the plan was encrypted-only (`FoxDnsMemory`, in memory,
    per network identity, bounded; a success clears it) (`doh-failed-here`);
  * `false` everywhere else: IPv4-only, dual-stack, IPv6-only **with** CLAT,
    unknown/no network.
  * Preferences (no UI yet): `ENCRYPTED_ONLY` (never; warns on v6-only
    without CLAT), `ALLOW_SYSTEM` (always).
* **"Only via the VPN-protected path"**: the core's sockets are the app
  uid's, which is outside the VPN by construction; there is no tunnel path
  for control-plane DNS to take (it would loop). Fallback queries therefore
  always use the underlying network; this is stated, not configurable.
* **The builder**: `FoxStartConfigBuilder.guardian(credential, net, pref,
  memory, …)` returns the `FoxGuardianConfig` and the plan (with a reason
  string for logs, never an address). Network facts come from
  `FoxUnderlayProbe.current(ctx)`.

Integration (M4.3 sync, `fox-m4.3-sync`): wired through `FoxGuardianNet`.
`FoxGuardianEngine(core, vault, net: FoxGuardianNet)` takes its options from
`FoxStartConfigBuilder.guardian(c, underlay(), pref, dnsMemory, credentialAck = capability)`
with `underlay = FoxUnderlayProbe.current(ctx)` (`FoxGuardianNetAndroid.create`),
and records every START and FoxRefresh outcome in `FoxDnsMemory`
(`last_error.detail`). Tests: `FoxGuardianEngineNetTest` w01–w04, w09, w12.
Still **no live start sends these fields** from the UI: no Dart
`TransportModes.fox` and no main-process owner constructs the engine yet.

Core-side evidence [GO], run locally against `m4.2-credential@2ebf39d` with
scratch tests that were **not committed** to the core
(`internal/resolver/m43_fox_network_test.go`, `internal/host/m43_fox_network_test.go`):

| Test | Result |
|---|---|
| `TestM43DualListParses` — the 6-entry list passes `resolver.Validate`/`New` | PASS |
| `TestM43StartConfigWithDualDoHAndFallbackParses` — a START config with the list and `dns_system_fallback` false/true passes `host.parse` | PASS |
| `TestM43V6LiteralDoHAnswersWhenV4DoHIsDead` — IPv4 DoH refused, `https://[::1]:port` DoH (TLS, IP-SAN check on the v6 literal) answers | PASS |
| `TestM43AllDoHDeadFallbackDecides` — all DoH dead: no fallback → `ErrServersOnly` (core detail `no_network`); fallback → system answer, source `system (fallback)` | PASS |
| `TestM43FallbackIgnoresBlockPageWhileDoHWorks` | PASS |
| upstream `TestParseServerSpecs`, `TestFastServersAreNotJoinedByTheSystem`, `TestSlowServersDoNotHoldTheSystemsAnswer`, `TestABlockPageWaitsForTheServers` | PASS |

## 3. B3: TCP-only data plane, enforced at the TUN

The Fox core is TCP-only (CORE-API-2 §4: `tcp_only:true`, `udp:false`, UDP
ASSOCIATE → REP 0x07; Mozilla's proxies are HTTP CONNECT). Before this
branch nothing forced the tunnel to match: with `udp` left on, zeptun would
open each QUIC/UDP flow, ask Fox for a UDP ASSOCIATE, get 0x07, and the app
would sit in retransmits before falling back.

Implemented (`fox/FoxTunGate.kt`, `AethoneVpnService.startTunnel`,
`routing/HybridRouter`):

| Tunnel | What happens to UDP | How |
|---|---|---|
| Fox alone (default port 1824, no hybrid) | every UDP flow refused, **ICMP port-unreachable**; QUIC falls back to TCP at once | zeptun `udp = false` (`FoxTunGate.tunnelUdpOff`), OR-ed into the existing `tcpOnly` next to `LanternGate`. Holds **whatever Dart sends** — keyed on the reserved port, not on a UI flag |
| Hybrid, every endpoint Fox | same | same |
| Hybrid, Fox next to a UDP-capable tunnel (Aether WARP/MASQUE) | only the UDP flows the policy routes to Fox are refused (ICMP unreachable via the route callback's REJECT, `udp.zig .reject`); the other tunnel keeps UDP/QUIC | `HybridRouter.route`: `FoxTunGate.refusesUdp(proto, answer, foxUdpReject)` after Shield/quota/policy, before the meter. zeptun has one `udp` switch per tunnel, so turning it off would have taken UDP from Aether too |
| Any tunnel not reaching 1824 | unchanged | `FoxTunGate` returns false / empty set (1819–1823, 1825, 1826 tested) |

* **Apps' DNS keeps working** under all three: the fake-IP DNS is answered
  before the UDP session code (§1.1) [SRC].
* **No UDP to unrelated routes**: zeptun never relays UDP to Fox; Fox never
  sends UDP anywhere (it has no UDP path) [SRC].
* **User-visible state**: the protection status map now carries
  `"udp": "off" | "fox-routes-off" | "on"` (`AethoneVpnService.liveUdp`), the
  service log line already says `udp=disabled`, and `HybridRouter.status()`
  has `foxUdpRefused` (count). No Dart UI change in this branch.
* **No Dart change.** A `TransportModes.fox` entry was not added: without a
  live Fox engine adapter it would offer a mode that cannot connect. When the
  engine adapter lands, its mode must say `tcpOnly: true` (for the Dart-side
  `supportsUdp:false` proxy endpoint), but the TUN no longer depends on it.
* Known cosmetic: `HybridRouter`'s per-tunnel `routed` counter counts a
  Fox-routed UDP flow before it is refused (the refusal is counted in
  `foxUdpRefused`).

[JVM] `FoxTunGateTest` (pure), `HybridFoxUdpRobolectricTest` (the real
`HybridRouter.install/route` entry under Robolectric; runs in CI only).

## 4. B2: IPv6 on the Fox path

| Question | Finding | Evidence |
|---|---|---|
| Default route outside the VPN? | No. `TunPlan` always adds `0.0.0.0/0`; IPv6 is either fully captured (`::/0` + address + DNS, Family Shield) or not configured at all, which Android turns into BLOCK for tunneled apps; a failed v6 capture rebuilds IPv4-only. The TUN plan does not depend on the engine/port, so Fox gets exactly this. | [SRC][JVM] `TunPlanTest`, `TunPlanIpv6AuditTest` (13) |
| Tunnel up/down | Restarts and stops go through the hold TUN (BLOCK) before the engine stops (Security Phase 1); a Fox tunnel is no different. | [SRC][JVM] existing net tests |
| Shield off | IPv6 BLOCKED for tunneled apps: no IPv6 reaches Fox. AAAA queries that apps send anyway get a `fc00::/18` fake whose connect fails at once (ENETUNREACH) → Happy Eyeballs falls back to IPv4. | [SRC] audit §5.3 |
| Shield on (CAPTURE) | IPv6 flows carry fake-IP names (ATYP 0x03). Only v6 literals from apps that bypass the tunnel DNS reach Fox as ATYP 0x04 → `CONNECT [v6]:port` to Mozilla: upstream behaviour **NOT TESTED** (live). | [SRC] |
| The core's own IPv6 egress | Outside the VPN (app uid), on the underlying network; proxy dial `ip_version` auto (v4 then v6), so a v6-only network works once the names resolve (§2). | [SRC] audit §5.5 |
| Per-app excluded apps | Use the physical network for both families by design (Builder contract); not Fox-specific. | [SRC] |
| Windows | **Fox does not exist on Windows.** No Fox code in `windows/`, `linux/`, `desktop_shared/` (grep), the core is built for Android ABIs only (`scripts/build-android.sh`), and the core's desktop TUN/egress code (`egress_windows`/`linux`) is upstream code AETHONE never calls. Not applicable. | [SRC] |

Not implemented here (proposed, §6): G-1 (no AAAA fakes in BLOCK mode).

## 5. Network change (audit G-4) — implemented, not yet wired

`fox/FoxNetFollow.kt`:

* `FoxNetworkPolicy` (pure, [JVM] `FoxNetworkPolicyTest`) decides per settled
  change for a running guardian session:
  * network **switched** (Wi-Fi ↔ mobile), **available** after a loss,
    **validated** after a captive/unvalidated phase, **link-changed** (new
    address/prefix, CLAT appeared, Private DNS toggled) → `REFRESH` =
    `FoxRefresh({"network_changed":true})` (new upstream session, listener and
    TUN untouched);
  * a second same-network link change within 5 s → coalesced; a switch always
    acts;
  * **lost** or a switch onto an **unvalidated** network → `WAIT` (the refresh
    follows the next validated change);
  * the new network NEEDS the system fallback and the running session was
    started without it (Wi-Fi IPv4 → mobile IPv6-only without CLAT, or DoH
    known-blocked there) → `RESTART` (the fallback is a START-only field).
* `FoxUnderlayProbe` builds the network facts from `LinkProperties`:
  native IPv4 = an IPv4 address on the network's own link (the stacked CLAT
  link is not in `getLinkAddresses`); CLAT = `nat64Prefix != null` (API 30+;
  below 30 unknowable → AUTO falls to the fallback, the direction that still
  starts); Private DNS = `isPrivateDnsActive` (API 28+); global IPv6 excludes
  link-local, ULA, loopback. Raw addresses never leave the function.
* `FoxNetworkFollower`: one `registerDefaultNetworkCallback` for the life of
  one guardian session, 1.5 s settle, decisions delivered on a private worker
  thread (the IPC refresh blocks). It does nothing itself: the session owner
  performs the refresh/restart.

**Wired (M4.3 sync)**: `FoxGuardianNet` starts one follower after a
successful guardian START, on the underlay that START was built on, and
stops it on every end of the session (STOP, sign-out, failed START, a session
the core ended itself, :fox death). Decisions go to
`FoxGuardianEngine.onNetworkChange`: REFRESH → `FoxRefresh{network_changed}`
(+ DoH memory), RESTART → stop (credential persisted first) + start with a
fresh plan. A RESTART stops the follower from its own worker thread, so
`stop()` then drains the queue without interrupting that thread. Tests:
`FoxGuardianEngineNetTest` w05–w11 (fake follower; the Android callback
itself is not exercised on JVM). Isolation: `NetworkWatch` is untouched.

## 6. Proposed, not implemented (needs a device A/B)

**G-1 (Fox tunnel, BLOCK mode): no AAAA fakes.** Patch (verified key and
parser in the vendored zeptun: `config_json.zig` `fake_ranges`,
`setFakeRange` clears both defaults, `dns.zig` answers NODATA when
`range6 == null`):

```kotlin
// AethoneVpnService TOML, [dns] section, only when port == FoxTunGate.FOX_PORT
// and !shieldPlan.captureIpv6
fake_ranges = ["198.18.0.0/15"]
```
Benefit is small (today's v6 fake already fails fast); a TOML/preset
interaction would break every Fox start, and no zeptun config test runs in
CI. Left out deliberately.

**G-2 (Fox tunnel): `[stack] tcp_early_accept = false`.** Turns Fox's
expected refusals (ports outside 80/443/8080/8443, quota, auth) into a RST to
the SYN (a connect failure apps retry) instead of connected-then-reset. Cost:
the SYN-ACK waits for Fox's CONNECT to Mozilla (one upstream RTT, can exceed
the 1 s SYN retransmit). UX trade-off → device A/B first.

## 7. Leak analysis

| Path | Leaks user traffic? | Notes |
|---|---|---|
| App DNS (UDP/53 to TUN) | no | answered locally (fake IP) |
| App DNS to an outside resolver over UDP | no | refused (ICMP) in Fox tunnels; app falls back to the TUN DNS |
| App DoT 853 | no | refused by Fox (port not carried) |
| App QUIC/UDP | no | refused at the TUN (Fox alone) or per flow (hybrid Fox route) |
| App IPv6 (Shield off) | no | blocked by Android (no v6 parameter) |
| App IPv6 (Shield on) | no | captured into zeptun |
| Core control-plane DoH | n/a (not user traffic) | encrypted, underlying network |
| Core system-resolver fallback | n/a (not user traffic) | Mozilla host names to the local resolver, only on v6-only-no-CLAT / Private DNS / DoH-blocked networks; SNI already visible |
| Excluded apps / AETHONE uid | by design | outside the VPN for both families |

## 8. Test matrix

| ID | Scenario | Level | Status |
|---|---|---|---|
| D1 | IPv4-only → DoH dual, no fallback | JVM | PASS (local) |
| D2 | dual-stack → no fallback | JVM | PASS (local) |
| D3 | IPv6-only with CLAT → no fallback | JVM | PASS (local) |
| D4 | IPv6-only without CLAT → v6 DoH + fallback | JVM | PASS (local) |
| D5 | DoH unreachable on this network → fallback on that network only | JVM | PASS (local) |
| D6 | DoH reachable again → mark cleared | JVM | PASS (local) |
| D7 | non-DoH failures / unvalidated / fallback-on never mark | JVM | PASS (local) |
| D8 | Private DNS active → fallback | JVM | PASS (local) |
| D9 | no/unknown network → encrypted | JVM | PASS (local) |
| D10 | preferences override | JVM | PASS (local) |
| D11 | same DoH list on every network | JVM | PASS (local) |
| D12 | builder output passes `FoxConfigRules` (start + guardian) | JVM | PASS (local) |
| G1..G5 | core: list parses, START parses, v6-literal DoH with IPv4 DoH dead, fallback decides, block page ignored | GO | PASS (local, scratch tests not committed) |
| T1..T9 | TCP-only gate: Fox alone, other engines untouched, hybrid both ways, all-Fox hybrid, answer mapping | JVM | PASS (local) |
| H1..H4 | real `HybridRouter.route` with Fox in a hybrid | JVM (Robolectric) | CI (see §9) |
| N1..N12 | network change policy: switch, v6-only-no-CLAT restart, lost/available, captive/validated, coalescing, CLAT appears, request shape | JVM | PASS (local) |
| E1 | whole APK builds with the VpnService/HybridRouter changes | CI | see §9 |
| R1 | IPv6-only carrier **without** CLAT: Fox starts, control-plane via v6 DoH / fallback | DEVICE | NOT TESTED |
| R2 | IPv6-only carrier **with** CLAT (464XLAT) | DEVICE | NOT TESTED |
| R3 | Wi-Fi ↔ mobile handover with a running Fox session (refresh) | DEVICE | NOT TESTED (also needs the engine wiring) |
| R4 | QUIC app (YouTube/Chrome) through Fox falls back to TCP at once; DNS works | DEVICE | NOT TESTED |
| R5 | hybrid Aether + Fox: QUIC keeps working on the Aether route | DEVICE | NOT TESTED |
| R6 | DoH-blocking network: first start fails `no_network`, second start uses the fallback | DEVICE | NOT TESTED |
| R7 | Android < 11 IPv6-only (no NAT64 API): fallback chosen | DEVICE | NOT TESTED |

## 9. CI

Filled in by the run report on the branch (see the PR/hand-off report for
run ids). The Fox standalone JVM runner (`scripts/fox-jvm-tests.sh`) and the
Gradle unit-test step (`fox.*`, `routing.*`, `net.*`) pick the new tests up
without workflow changes.

## 10. Residual risks

1. Nothing is wired to a live guardian session yet (no engine owner, no Dart
   mode); the DNS builder and the network follower are ready but inert.
2. `doh-failed-here` relies on the core filing a DoH-only resolution failure
   as `no_network`, which it also uses for a real network loss; the mark is
   only taken on a validated network, but a flaky validated network can mark
   itself (cost: plaintext control-plane names on that network until it
   succeeds once).
3. CLAT detection below API 30 is impossible with public APIs; those devices
   get the fallback on IPv6-only networks even when CLAT exists.
4. The IPv6 DoH literals' certificates were checked once (2026-12-28); an
   operator could drop an IP SAN (the race then simply loses that server).
5. G-1 and G-2 remain open (§6).
6. Mozilla's behaviour for `CONNECT [v6-literal]:port` (Shield CAPTURE only)
   is untested.
