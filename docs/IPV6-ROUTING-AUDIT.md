# IPv6 / TUN routing safety audit (Workstream G)

Base audited: `ci-bootstrap/v4.4` @ `2fab4b92`. Fox core read at
`CHAKCAAD/AETHONE-fox-core` branch `m4.1-gate-username` @ `c2ce7a9`.

**Evidence legend.** Every finding is tagged:

- **[SRC]** — read in source (file:line on the audited commit, or the
  cited upstream/AOSP source).
- **[DOC]** — official Android documentation.
- **[JVM]** — pinned by a JVM test that passes in this branch
  (`TunPlanTest` + the new `TunPlanIpv6AuditTest`).
- **[DEVICE: NOT TESTED]** — no device run backs it. Nothing in this
  document was observed on a phone.

---

## 1. Summary

| Question | Answer | Evidence |
|---|---|---|
| IPv4 captured? | Always: `172.19.0.1/30` + `0.0.0.0/0` + DNS `172.19.0.2`, every policy and scope mode, exactly once; a refused IPv4 parameter throws out of `apply()` (no v4-less TUN). | [SRC][JVM] |
| IPv6, non-shielded start | **BLOCKED** (no IPv6 parameter → Android installs an unreachable `::/0`). This is the normal state for every engine. | [SRC][DOC][JVM] |
| IPv6, Family Shield start | **CAPTURED** (`fdfe:dcba:9876::1/126` + `::/0` + DNS `fdfe:dcba:9876::2`) atomically, else rebuilt IPv4-only = BLOCKED. Never half-applied. | [SRC][JVM] |
| `allowFamily` / `allowBypass` | Never called; the `TunSink` contract does not even expose them. | [SRC][JVM] |
| Partial config leak | Closed by construction: a v6 failure discards the builder; outcome is CAPTURED iff the established builder has the full trio. | [JVM] property test |
| AAAA when v6 blocked | zeptun's fake DNS still answers AAAA with `fc00::/18` fakes. Java/libcore lookups (AI_ADDRCONFIG) never ask; native/own-resolver apps that do get a ULA fake whose connect fails **immediately** (ENETUNREACH), so Happy Eyeballs falls back to v4 without a timeout. | [SRC] / [DEVICE: NOT TESTED] |
| v6-only + NAT64/464XLAT | Engines run in the app uid, which is **outside** the VPN, so their sockets use the physical network. With CLAT (464XLAT), IPv4-literal endpoints work. Without CLAT (DNS64 only), IPv4-literal endpoints fail; only names resolved through the system DNS64 or real v6 endpoints work. | [SRC] reasoning / [DEVICE: NOT TESTED] |
| Fox + IPv6 destinations | Fox SOCKS accepts ATYP 0x04 and passes `[v6]:port` to Mozilla's CONNECT. With fake-IP (always on), almost every TUN flow reaches Fox as a **domain** (ATYP 0x03), so the TUN's address family is irrelevant to Fox. Whether Mozilla's exit reaches IPv6 literals is upstream behaviour. | [SRC] / [DEVICE: NOT TESTED] |
| Per-app scope | Disallowed and not-allowed apps are outside the VPN **for both families** and are not subject to the IPv6 block or to the shield. The app's own uid is always outside (loop prevention). | [DOC][SRC][JVM] |

No IPv6 leak was found in the TUN plan on the audited commit. Section 6
lists the residual risks and proposed changes, all in files this workstream
may not edit (written as proposals for the coordinator).

---

## 2. Android `allowFamily` semantics (the contract the plan depends on)

[DOC] `VpnService.Builder.allowFamily`
(https://developer.android.com/reference/android/net/VpnService.Builder#allowFamily(int)):

> By default, if no address, route or DNS server of a specific family (IPv4
> or IPv6) is added to this VPN, then all outgoing traffic of that family is
> blocked. If any address, route or DNS server is added, that family is
> allowed. [...] Traffic of that family will then typically fall-through to
> the underlying network if it's supported.

`addAddress`, `addRoute` and `addDnsServer` each say: "Adding [...]
implicitly allows traffic from that address family".

[SRC] AOSP `services/core/java/com/android/server/connectivity/Vpn.java`
(main, `makeLinkProperties`): `allowIPv6 |=` for every v6 address, every v6
**unicast** route and every v6 DNS server. When `!allowIPv6` the system adds
`RouteInfo(::/0, RTN_UNREACHABLE)`. So:

- **No v6 parameter → unreachable `::/0`**: a tunneled app's v6 `connect()`
  fails at once with ENETUNREACH (no SYN leaves, no timeout).
- **Any single v6 parameter → family allowed**: a v6 address without `::/0`
  would allow the family with nothing routing it into the TUN (the old leak
  that `TunPlan` fixed).

`establish()` (same page): "If the new interface cannot be created, the
existing interface and its file descriptor remain untouched", and
interfaces hand over seamlessly. The hold TUN (`newHoldFd`,
`AethoneVpnService.kt:875-889`) is always `Ipv6Policy.BLOCK`, so a restart
of a shielded (CAPTURE) session through the hold **narrows** IPv6 to blocked
rather than opening it. [SRC]

## 3. `net/TunPlan.kt` (pure plan) — verified behaviours

Source: `android/app/src/main/kotlin/com/chakcaad/aethone/net/TunPlan.kt`.

| # | Behaviour | Test |
|---|---|---|
| T1 | IPv4 trio + session + MTU exactly once for BLOCK and CAPTURE × all/allow/disallow | `ipv4_isFullyCaptured_exactlyOnce_forEveryPolicyAndScope` (new) |
| T2 | IPv4 configured before any v6 parameter | `ipv4_isConfiguredBeforeAnyIpv6Parameter` (new) |
| T3 | An IPv4 refusal propagates (apply throws, no v4-less builder) | `ipv4Failure_isNeverSwallowed_noV4lessTunIsReturned` (new) |
| T4 | BLOCK adds no v6 parameter and no route other than `0.0.0.0/0`, in every scope mode incl. the allow-list fallback | `block_neverTouchesIpv6_inAnyScopeMode_includingAllowFallback` (new); `blockPolicy_configuresNoIpv6AtAll_soAndroidBlocksIt` (existing) |
| T5 | CAPTURE success = exactly the trio once each; routes are exactly `0.0.0.0/0`, `::/0` | `capture_success_addsExactlyTheTrio_andNoOtherIpv6Route` (new) |
| T6 | For every injected v6 failure point: CAPTURED ⇔ full trio on the returned builder, BLOCKED ⇔ none; `ipv6Error` set iff blocked by failure | `outcomeMatchesEstablishedBuilder_forEveryInjectedIpv6FailurePoint` (new) |
| T7 | The discarded (poisoned) builder never received app-scope calls; the fallback builder gets the full scope | `captureFallback_discardedBuilderNeverReceivedTheAppScope` (new) |
| T8 | CAPTURE + empty allow-list fallback still captures and excludes only self | `captureWithAllowListFallback_stillCaptures_andExcludesOnlySelf` (new) |
| T9 | Self package is outside the tunnel in every mode (engine sockets never loop) | `selfPackage_isOutsideTheTunnel_inEveryMode_soEngineSocketsNeverLoop` (new) |
| T10 | MTU ≥ 1280 (IPv6 minimum; also avoids the AOSP IKEv2 `disableIPV6` path) | `mtu_isAtLeastTheIpv6Minimum` (new) |
| T11 | DNS = host(2) of the /30 and /126 — matches zeptun `Config.dnsAddress4/6` | `dnsServers_areHost2OfTheirOwnPrefix_matchingZeptunDnsAddressDerivation` (new) |
| T12 | TUN addresses do not overlap zeptun fake ranges `198.18.0.0/15`, `fc00::/18` | `tunAddresses_doNotOverlapZeptunFakeIpRanges` (new) |
| T13 | Hybrid CIDR: a v4 rule never matches a v6 destination, incl. NAT64 `64:ff9b::/96` | `hybridCidr_ipv4RuleNeverMatchesIpv6Destinations_includingNat64Synthesized` (new, pins current behaviour) |
| — | Failures at address/route/DNS fail closed; no `allowBypass`/`allowFamily` | existing `TunPlanTest` |

**Run (sandbox, pure JVM, Temurin 17.0.21 + kotlinc 2.4.0, JUnit 4.13.2):**
`TunPlanTest` + `TunPlanIpv6AuditTest` → **OK (21 tests)** (8 existing + 13
new). Compiled with only `TunPlan.kt`, `AppScopePlanner.kt`,
`HybridPolicy.kt`, `Fakes.kt` on the class path. CI's Gradle `testDebugUnitTest`
is the authoritative run.

## 4. Establish path in `AethoneVpnService` [SRC]

`startReserved` (`AethoneVpnService.kt:1309-1580` on the base):

1. Revocation gate + `VpnService.prepare` only for an explicit post-revoke
   start (1352-1359).
2. `TunPlan(ipv6 = if (shieldPlan.captureIpv6) CAPTURE else BLOCK, scope = scopePlan)` (1372-1376).
   `shieldPlan.captureIpv6` is `true` only from `FamilyShield.prepareStart`
   when the snapshot compiled and was accepted
   (`shield/FamilyShield.kt:152`). Every failure path of the shield returns
   `StartPlan(active = true, error = …)` with `captureIpv6 = false`, and the
   start then refuses on the error — never an unshielded CAPTURE.
3. `ipv6Error` is logged and later surfaces as shield status
   `ipv6-not-captured` (`ShieldStatus.kt:101`), via
   `FamilyShield.onTunnelUp(ipv6Captured)` (1543) and the engine v6
   counter check (`FamilyShield.kt:466`: `ipv6Captured && v6Engine`).
4. `establish()` null → latched like a revoke, start aborted (1386-1393).
5. zeptun TOML (1426-1441): `preset = "mobile"`, socks5 handler,
   `udp = false` for TCP-only modes, `[dns] fake_ip = true`, `hijack = true`
   only when shielded. **No device address is set in TOML**: zeptun uses
   its defaults `172.19.0.1/30` and `fdfe:dcba:9876::1/126`
   (`native/zeptun/src/config.zig:271-272`), which is what TunPlan hands
   Android. T11/T12 pin the plan side; the zeptun side is a frozen pin.
6. `liveIpv6 = applied.ipv6` (1524) is reported to Dart (`"ipv6"`, line 473).

Not called anywhere in the app: `setUnderlyingNetworks` (grep, whole
`android/app/src/main`). Android then tracks the default network for the
VPN's capabilities. [SRC]

## 5. Behaviour by topic

### 5.1 IPv4 capture
Always full (T1–T3). Every tunneled app's IPv4 goes into zeptun. [SRC][JVM]

### 5.2 IPv6 capture vs block
- Non-shielded (all engines, normal use): **BLOCK**. Tunneled apps have no
  IPv6 at all. No leak: unreachable `::/0` per AOSP. [SRC][DOC]
- Shielded: **CAPTURE** into zeptun; zeptun's fake DNS (hijacked) serves
  names. [SRC]
- Hold TUN between sessions: **BLOCK**. [SRC]

### 5.3 DNS
[SRC] zeptun `src/stack/dns.zig:320-347`: with `fake_ip` on, the local
resolver answers **A from 198.18.0.0/15 and AAAA from fc00::/18**
(`fake_range6` default, `config.zig:391`; `enable_ipv6` builds default to
true, `build.zig`), regardless of whether the Android TUN carries IPv6.

- **BLOCK + system resolver.** Android's DnsResolver only asks AAAA when
  `have_global_ipv6_connectivity` succeeds *if the caller passes
  AI_ADDRCONFIG* (AOSP `packages/modules/DnsResolver/getaddrinfo.cpp`,
  ~line 1431). On the VPN network that probe hits the unreachable `::/0`
  and fails, so callers using AI_ADDRCONFIG (libcore's
  `InetAddress.getAllByName` does) get A only. [SRC] / [DEVICE: NOT TESTED]
- **BLOCK + apps that ask AAAA anyway** (native code without AI_ADDRCONFIG,
  own resolvers): they receive an `fc00::/18` fake. RFC 6724's default
  policy table gives ULA (`fc00::/7`, precedence 3) lower precedence than
  IPv4 (precedence 35), so IPv4 is sorted first anyway; if v6 is tried it
  fails with ENETUNREACH at once, which is the fast-fallback case for Happy
  Eyeballs (RFC 8305). No timeout stall is expected. [SRC] / [DEVICE: NOT TESTED]
- **CAPTURE.** Both fakes map back to the same name; zeptun sends the SOCKS
  request as **ATYP 0x03 (domain)** for any fake destination
  (`src/handler/handler.zig:405-411, 455-461`), so the engine resolves.
  The app's family choice does not reach the engine. [SRC]
- **Apps bypassing the tunnel DNS** (Private DNS strict mode, DoH in
  browsers): real answers; flows arrive as IP literals. Under BLOCK only
  v4 literals can exist. Under CAPTURE, v6 literals reach the engine as
  ATYP 0x04 (see 5.6, risk G-2). The shield already handles strict Private
  DNS separately (`privateDnsStrict`, `FamilyShield.kt:139`). [SRC]
- **UDP/53 to external servers in TCP-only modes** (Psiphon family, Tor,
  planned Fox): `udp = false` makes zeptun refuse the datagram with ICMP
  unreachable (`AethoneVpnService.kt:1400-1407` comment, zeptun
  `stack/udp.zig`). The local fake resolver is answered before any flow
  is opened, so system DNS keeps working. Apps with hard-coded UDP DNS
  servers fail fast and must fall back to the system resolver.
  [SRC] / [DEVICE: NOT TESTED]

### 5.4 Per-app scope (allow / disallow) [DOC][SRC][JVM]
Per the Builder docs, disallowed and not-allowed apps "use networking as if
the VPN wasn't running", **for both families**. So:
- they keep native IPv6 (and IPv4) on the physical network;
- the IPv6 BLOCK does **not** apply to them, the shield does not filter
  them, and kill-switch semantics do not cover them;
- shield status already degrades on per-app exclusions
  (`perAppExclusions`, `FamilyShield.kt:462-467`).
The AETHONE uid is always outside (T9). The `:fox` process (and every
engine: Aether, Psiphon, Lantern sidecar) shares that uid, so their
sockets go out on the underlying network directly. That is the loop
prevention, and it is also why §5.5 depends on the physical network's
families, not on the TUN's.

### 5.5 IPv6-only networks, NAT64 / DNS64 / 464XLAT
Engine sockets are outside the VPN (5.4), so what an engine can reach
depends on the **underlying** network:

| Underlying | IPv4-literal endpoint (e.g. WARP `162.159.x.x`, Psiphon server IPs, DoH `1.1.1.1`) | Name resolved by system DNS | IPv6 endpoint |
|---|---|---|---|
| Dual-stack | works | works | works |
| v6-only **with CLAT** (464XLAT, common on Android carriers: clatd stacks a `v4-` interface with a v4 default route on that network) | works through CLAT | works (DNS64 or A via CLAT) | works |
| v6-only, DNS64/NAT64 **without CLAT** (no NAT64 prefix discovered) | **fails** (no v4 route) | works (synthesized AAAA) | works |
| v6-only, no NAT64 | fails | v6-only names only | works |

[SRC] reasoning from AOSP's per-network CLAT; **[DEVICE: NOT TESTED]** on
any carrier.

The TUN side is unaffected by the carrier: apps inside the VPN only see the
TUN's IPv4 (and IPv6 when shielded). So "v4 via TUN on a v6-only carrier"
works if and only if the **engine's own upstream** works on that carrier.

Per engine (upstream reachability on v6-only without CLAT; all
[DEVICE: NOT TESTED]):
- **Aether 1819/1820/1821** (WARP/MASQUE, tor and psiphon relays): endpoint
  selection is in the Rust core; whether it chooses WARP v6 endpoints when v4
  is absent was **not established** in this audit.
- **Psiphon** (TCP-only, strict socks): server entries are mostly IPv4
  literals, so it relies on CLAT.
- **Lantern 1822**: not established.
- **Fox (1824 since cycle 2; was planned 1823)**: the control plane resolves through DoH to
  **IPv4 literals** (`aethonebridge/bridge.go` `DefaultDNS` =
  `https://1.1.1.1|8.8.8.8|9.9.9.9/dns-query`). Without CLAT these fail;
  `DNSSystemFallback` (if enabled) asks the system resolver after 1 s
  (`internal/resolver/resolver.go` `systemAfter`), which on DNS64 returns
  usable AAAA. The upstream to Mozilla uses `proxy.ip_version` "auto" =
  IPv4 then IPv6 (`internal/proxy/ipversion.go`), so the v6 step succeeds
  there. **So Fox on a no-CLAT v6-only network needs `dns_system_fallback =
  true` (or a v6 DoH literal) to start.** [SRC]

The underlying network's `v4`/`v6` flags are pushed to Dart
(`NetworkModel.kt` `toMap`) but nothing in `lib/` reads them
(grep `['v4']`/`['v6']`: no hits). See proposal P-G4.

### 5.6 Fox (TCP-only, zeptun SOCKS → Fox core)
- [SRC] Fox core `internal/socks5/server.go:288-342`: ATYP 0x01, 0x03 and
  **0x04 are all accepted**. IPv6 becomes `net.JoinHostPort(ip, port)` =
  `[2001:db8::1]:443` and goes to `engine.OpenTunnel(ctx, addr)` (Mozilla
  CONNECT) in guardian mode (`internal/host/host.go:555-557`). Domains are
  never resolved locally ("Mozilla resolves it"). Unknown ATYP → REP 0x08.
  UDP ASSOCIATE/BIND → REP 0x07. Ports outside `{80, 443, 8080, 8443}` →
  REP 0x02 at once (`host.go:181, 551-553`).
- Upstream (Arman core) reports the exit's v4 **and** v6 address and says
  "the family the proxy prefers (IPv6)" (`internal/proxy/exitprobe.go:20-32`),
  which suggests Mozilla's exit is dual-stack. Whether a CONNECT to an IPv6
  **literal** is accepted is upstream behaviour: **[DEVICE/LIVE: NOT TESTED]**.
- Practical exposure is small: under BLOCK no v6 reaches Fox; under CAPTURE
  fake-IP sends domains. Only v6 literals from apps that bypass the tunnel
  DNS can reach Fox as ATYP 0x04.
- **Early accept (risk G-2).** zeptun's socks5 handler completes the app's
  TCP handshake before the SOCKS reply (`config.zig:431-436` `earlyAccept`
  auto ⇒ on for socks5; `stack/tcp.zig:542-546`). A SOCKS failure (Fox REP
  0x02 for a port, 0x04 unreachable, quota, auth) therefore looks to the app
  like **connected, then reset**, not like a connect failure. Happy Eyeballs
  and "try next address" logic do not run on a reset-after-connect. This
  applies to every engine and both families, but it matters most for Fox,
  whose port allow-list and quota refusals are expected, not rare.
  [SRC] / [DEVICE: NOT TESTED]
- **Port collision (risk G-5).** `lib/connection/core_pro_settings.dart:75-79`:
  `kReservedLocalPorts = {1819, 1820, 1821, 1822}` and
  `kDefaultHttpProxyPort = 1823` (aether `--http-proxy` for WARP modes,
  `platform_engine_adapter.dart:744-745`). A Fox SOCKS listener on 1823
  would collide with that default. [SRC]

### 5.7 Hybrid routing (HybridRouter / HybridPolicy) [SRC][JVM]
- Order: app → exact domain → wildcard → CIDR → default
  (`routing/HybridPolicy.kt:17-27`). Fake-IP flows match by name, so the
  family does not matter for domain rules.
- CIDR rules match only same-length addresses (`Cidr.contains`,
  `HybridPolicy.kt:77-90`): a v4 rule never matches a v6 or NAT64
  (`64:ff9b::/96`) destination (T13). `parseAddress` turns
  `::ffff:a.b.c.d` into a 4-byte value through `InetAddress` (IPv4-mapped
  form), so mapped rules become v4 rules. Only flows that bypass the tunnel
  DNS can reach the CIDR stage, and only as v4 under BLOCK.
- A rule naming an absent tunnel ⇒ `Refuse` (fail-closed, never direct).

### 5.8 QUIC / UDP
TCP-only modes (`tcpOnly`) set `udp = false`: zeptun refuses UDP flows
with ICMP port-unreachable, so QUIC (UDP/443) apps fall back to TCP at once
(`AethoneVpnService.kt:1400-1407`). Fox is TCP-only in its core too (REP
0x07 for UDP ASSOCIATE), so the Fox mode must start with `tcpOnly = true`.
Otherwise UDP would reach the Fox listener and be refused per flow at the
SOCKS layer (slower than ICMP at the TUN). [SRC] / [DEVICE: NOT TESTED]

### 5.9 Network handover / restart
- `NetworkWatch` (one default-network callback) classifies
  available/lost/switched/captive/validated/link-changed
  (`net/NetworkModel.kt`), including `hasV4`/`hasV6` changes as
  LINK_CHANGED. Dart (`lib/connection/network_recovery.dart`) uses these
  events only to wait for or wake an **unhealthy** session's recovery. No
  proactive engine restart on a switch.
- The TUN plan does not depend on the underlying network, so a switch never
  changes the IPv6 policy. Restarts go through the hold TUN (BLOCK) and
  hand over seamlessly. [SRC]
- Fox core exposes `Refresh(network_change)`: a new upstream session with
  the current pass (`internal/host/host.go` header). Wiring it to
  `switched`/`link-changed` is proposal P-G4 / H-7.

---

## 6. Residual risks and proposals (for the coordinator)

None of these is an IPv6 leak. Files named are outside this workstream's
edit rights.

| ID | Severity | Finding | Proposal (file → change → rationale) |
|---|---|---|---|
| G-1 | Low | In BLOCK mode zeptun still serves AAAA fakes (`fc00::/18`), so apps that ask AAAA without AI_ADDRCONFIG may try a dead v6 address (fast ENETUNREACH, but a wasted attempt). | `AethoneVpnService.kt` TOML builder **and** Dart `ZeptunConfigToml.build` (single source of truth): when `!shieldPlan.captureIpv6`, add `fake_ranges = ["198.18.0.0/15"]` under `[dns]`. Verified in the vendored zeptun: `fake_ranges` is a `[dns]` document key (`src/config_json.zig:115`), the TOML parser accepts arrays (`src/config_toml.zig:190-208`), and the first entry clears both defaults (`setFakeRange`, `config_json.zig:175-183`), so `range6 = null` and `dns.answer()` replies NOERROR/NODATA to AAAA (`stack/dns.zig:324-331`). Keep the default (both ranges) when CAPTURE. Rationale: no fake v6 address an app could pick while v6 is blocked. Needs a device regression check. |
| G-2 | Medium (UX) | Early-accept turns SOCKS refusals (Fox ports/quota/auth, any engine's unreachable) into connected-then-reset. Defeats Happy Eyeballs and next-address retries. | Evaluate `[stack]` `tcp_early_accept = false` for the **Fox** mode only (key: `config_json.zig:42,270`; documented in `native/zeptun/docs/wiki/Configuration.md:82`). Then a refusal becomes a RST to the SYN, i.e. a connect failure the app can retry on another address. Cost: one loopback SOCKS round trip before SYN-ACK. Device A/B test needed. |
| G-3 | Low | Fox on v6-only without CLAT: the default DoH list is IPv4 literals. | Fox config builder (Kotlin/Dart, Fox workstream): set `guardian.dns_system_fallback = true` by default, or add a v6 DoH literal (`https://[2606:4700:4700::1111]/dns-query`) to the Fox DNS list. |
| G-4 | Low | Underlying `v4`/`v6` flags are sent to Dart and ignored. | Dart `network_recovery.dart` / IAPE: on LINK_CHANGED where `v4` went false (v6-only without CLAT), prefer engines with v6-capable upstreams and call Fox `Refresh(network_change)` on `switched`. |
| G-5 | Medium (blocker for 1823) — **RESOLVED cycle 2: Fox = 1824, reserved; Tor HTTP default 1824 → 1826** | Planned Fox port 1823 = `kDefaultHttpProxyPort`. | `core_pro_settings.dart`: add Fox's port to `kReservedLocalPorts` and move `kDefaultHttpProxyPort` (with a settings migration for stored 1823), **or** give Fox 1824. Decide before Fox ships. |
| G-6 | Info | `ShieldStatus` reports `ipv6-not-captured` correctly, but the non-shielded `liveIpv6 = blocked` is not explained in the UI. | UI copy: "IPv6 is blocked while connected (by design, prevents leaks)". |
| G-7 | Info | Hybrid v4 CIDR rules do not match NAT64-synthesized v6 forms. | Document it in `docs/hybrid-routing.md`; optionally also match `64:ff9b::/96` + v4 for v4 rules. Pinned by T13 so a change is deliberate. |

## 7. Device verification plan (all NOT TESTED)

1. Dual-stack Wi-Fi, non-shielded, each engine: `ip -6 route` inside the
   VPN shows unreachable default; `curl -6 https://ifconfig.co` from a
   tunneled app fails at once (ENETUNREACH); `curl -4` shows the engine exit.
2. Same, shielded: v6 request goes through zeptun (shield v6 counter grows),
   exit is the engine's.
3. Inject the IPv6 fallback (debug build: refuse `::/0`): status shows
   `ipv6-not-captured`, v6 still unreachable.
4. v6-only carrier with CLAT (e.g. T-Mobile US-like): Aether, Psiphon, Fox
   each connect; check `v4-rmnet*` is present.
5. NAT64 lab without CLAT (`ipv4only.arpa` unresolvable): Fox with and
   without `dns_system_fallback`; Psiphon expected to fail.
6. Excluded app (disallow list) on dual-stack: reaches v6 natively (by
   design). Confirm the UI warns.
7. Fox: CONNECT to an IPv6 literal (`[2606:4700:4700::1111]:443`) through
   `127.0.0.1:<fox>`: record Mozilla's REP.
8. Fox REP 0x02 (port 22) through the TUN: observe app-side
   connect-then-RST (G-2).
