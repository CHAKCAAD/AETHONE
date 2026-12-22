# Shadow Mode («حالت سایه») — design, audit and capability map

Branch `feature/shadow-mode-2026-12` (from `ci-bootstrap/v4.4` @ `16eba9aa`).
Status: **v1 — small but valid**. Off by default. Observes and suggests;
never connects, switches or reconfigures anything.

> خلاصه: حالت سایه در پس‌زمینه و فقط‌خواندنی، مسیرهایی را که *واقعاً و بدون
> دست زدن به اتصال فعلی* قابل سنجش‌اند از راه موتور خودشان می‌سنجد، نتیجه را با
> نوع سنجش و اعتبار ثبت می‌کند، با Wilson/EWMA و زوال زمانی امتیاز و اطمینان
> می‌دهد و فقط با هیسترزیس پیشنهاد می‌دهد. هر مسیری که سنجش معتبرش ممکن نیست،
> با دلیل «فعلاً قابل‌سنجش نیست» نشان داده می‌شود — هیچ عددی ساخته نمی‌شود.

---

## 1. Goals and non-negotiables

* The user's active connection is never disturbed: no engine is started,
  stopped or reconfigured; the VpnService/TUN, Windows WFP/routes/system
  proxy, Kill Switch, Family Shield and routing rules are not touched.
* A result is attributed to a route only if the probe provably travelled
  through that route's own engine. If the path is uncertain → **invalid**.
* No direct-internet or active-route result is ever filed under an
  alternative. No routing loops.
* Unmeasured ≠ zero. Missing data lowers confidence, never the score.
* Only controlled neutral endpoints; never user history, domains, content.
* Shadow observes and recommends; Auto (IAPE/AHRE) decides.

## 2. Architecture audit (verified at the pinned sources)

### 2.1 Layers
`UI (Flutter) → ConnectionStore → PlatformEngineAdapter (Dart) →`
`aethone/engine MethodChannel (Kotlin / Windows runner C++) + dart:ffi
(libaether / aether.dll)`.

* **Aether core (Rust)** runs **in-process** through dart:ffi
  (`aether_ffi.dart`, `native/aether/aether/src/ffi.rs`): `aether_core_start`
  spawns a *job* on one process-wide tokio runtime; jobs live in a
  process-wide registry (`JOBS`), so several jobs *can* exist.
* **Tor** = arti inside the Aether core (Android, Linux) on `--tor-bind`
  1820; on Windows «Tor over WARP» runs the official `tor.exe` as a
  separate process over the WARP leg (`tor_exe.dart`).
* **Psiphon** = `libpsiphon.so`/`psiphon.exe` child started by the Aether
  core (`--psiphon-bind` 1821), local-proxy auth patch.
* **Lantern/Radiance** = sidecar process (`LanternSidecar.kt` – a Kotlin
  `object`, single `process`; `lantern.exe` on Windows), mixed SOCKS/HTTP
  on 1822, Family Shield socks-auth.
* **Zeptun** (Zig) = TUN → SOCKS forwarder, in-process (JNI on Android,
  Wintun + WFP on Windows).
* Listener map (`transport_modes.dart`, evidence-locked): 1819 main
  (`--bind`, WARP legs), 1820 Tor, 1821 Psiphon, 1822 Lantern.

### 2.2 Lifecycle
Every connect/disconnect bumps `_walkGeneration`; a walk is *stale* the
moment it moves (`_stale(gen)`). `_hardCleanup` cancels/frees the core
job, stops Lantern/tor.exe/bypass relay, reaps children, clears the
durable job. Health: a 5 s ticker polls core liveness and runs a
`/cdn-cgi/trace` through the active listener (thinned in background).
IAPE learns from every session; AHRE (test builds) walks routes under the
Policy Gate. Session spec is frozen at connect (D4).

### 2.3 Can a second engine run concurrently? (the decisive finding)
**Not in-process, not safely.** The Aether CLI parser writes its settings
into process-global environment variables, and the core itself sets
`AETHER_UPSTREAM`, `AETHER_TOR`, `AETHER_PSIPHON`, `AETHER_MASQUE_HTTP2`,
`AETHER_MASQUE_SNI`, … with `std::env::set_var` at run time
(`lib.rs` L215-242, L1176, L3350-3482, L4465-4712). The adapter sweeps the
whole `AETHER_*` inventory before each start (`aether_env.dart`). A
shadow core would therefore rewrite the **active** core's environment
(and race `getenv` – UB in Rust 2024). Tor/Psiphon state dirs derive from
the same base config (`tor::state_dir`, `psiphon::state_dir`) → lock
conflicts. Lantern is a single-instance native object with a fixed port.
⇒ Starting a shadow WARP/Tor/Psiphon/Lantern engine next to the active one
would put the user's connection at risk. v1 does **not** do it.

### 2.4 What *is* already running and addressable
A composite session already runs a second engine whose listener is on
loopback:

| Active mode | Extra listener | What it is |
|---|---|---|
| Tor over WARP (`torChain`) | 1819 | plain WARP leg (`run_chain(through = held)`, `held` = the main socks listener) |
| Psiphon over WARP (`psiphonChain`) | 1819 | plain WARP leg |
| Lantern over WARP (`lanternChain`) | 1819 | plain WARP leg (sidecar `--upstream-socks 1819`) |
| WARP over Lantern (`lanternReverse`) | 1822 | plain Lantern (sidecar serves 1822 first) |
| WARP over Tor/Psiphon (reverse) | – | carrier port is ephemeral and not reported (`start_reverse`) |

These legs can be probed **through their own engine**, at zero extra
engine cost, with deterministic attribution.

### 2.5 Platform routing facts
* **Android:** the app uid is always outside its own VpnService
  (`AppScopePlanner`: self in every disallow list, never in an allow
  list) → app sockets to loopback stay on loopback; app direct sockets
  leave on the physical network; zeptun upstream sockets are
  `protect()`ed. No loop is possible from app-originated probes.
* **Windows:** zeptun `auto_route = true` + `strict = true`: WFP *permits*
  aethone.exe but the TUN's default routes still catch its sockets (the
  reason the r31 *bypass relay* exists). Loopback never enters Wintun.
  ⇒ loopback probes valid; direct-wire probes in tunnel mode would ride
  the active route → **invalid** (skipped). In proxy mode there is no TUN
  → direct is direct. Dart sockets ignore the PAC/system proxy.
* **Kill Switch (Android):** protection hold / lockdown — during a hold
  the session is not `connected` → Shadow pauses. Desktop has no kill
  switch enforcement (FEATURE_MATRIX 9.18).
* **Family Shield:** `LoopbackGuard` admits own-process sockets; Psiphon
  and Lantern listeners demand the session secret → Shadow presents
  `TunnelProbe.sessionCredentials` exactly like the adapter's own probe.
  Shadow never reads or changes Shield state.

### 2.6 Auto subsystems
IAPE (`iape/`) = evidence-ordered AUTO tile ladder + per-session learning
(`aethone.iape.store.v1`). AHRE (`ahre/`) = route model, scorer, Policy
Gate (privacy never drops, battery saver, H2/H3 lock …), preflight (WARP
edge TCP-443 + QUIC VN only, never Tor/Psiphon/Lantern servers — they
would disclose the user's choice), supervisor with hysteresis. Shadow
reuses: IAPE's network sensor (`readContext`) and power read
(`readPower`), AHRE's preflight prober, the adapter's trace and the
`SocksReader`.

## 3. Capability map

| Route | Category | How | Limits / mitigation |
|---|---|---|---|
| **Active route** (any family) | (1) independent | SOCKS5 through its own listener (`activePort`) + trace attestation | shares the user's traffic (that *is* the route) |
| **WARP leg** inside Tor/Psiphon/Lantern-over-WARP | (1) independent | SOCKS5 on 1819; trace must say `warp=on/plus` else invalid | measured under the active traffic's contention (shown in UI) |
| **Lantern leg** inside WARP-over-Lantern | (1) independent | SOCKS5 on 1822 (+ Shield auth) | same |
| **WARP outer wire** when WARP is not otherwise measured | (2) health check only | AHRE preflight: TCP 443 handshake + QUIC VN to the WARP edge | only Android, or desktop proxy mode; never compared with (1) |
| Tor alone / Psiphon alone / Lantern alone / other WARP legs (not part of the session) | (3) not evaluable now | — | in-process core shares env + state dirs; Lantern single instance; probing their servers directly would disclose their use |
| Reverse modes' carrier (Tor/Psiphon under WARP) | (3) | — | carrier port not reported by the core |
| Any route while disconnected / recovering / battery saver | paused | — | — |

**Mitigations / roadmap for category 3** (deferred, see §12):
1. Out-of-process shadow core: Android `:shadow` process service loading
   `libaether.so` with its own env/state dir, its own listener on a
   random loopback port, sockets outside the TUN (app uid); Windows a
   second `aethone-core` process pinned to the physical interface via the
   existing bypass relay. Needs native work + device validation.
2. Windows Tor: a shadow `tor.exe` with its own `DataDirectory`/`SocksPort`
   and `Socks5Proxy` = bypass relay (already a separate process; most
   promising first step).
3. Lantern: a second sidecar instance needs `LanternSidecar` to become
   multi-instance (separate data dir, ports, control token).
4. Reverse carriers: patch the core to report the carrier socks address.
Each needs an explicit per-family **opt-in with disclosure** (probing Tor
or Psiphon from the physical network reveals their use).

**Reusable infrastructure:** adapter listener map + walk generation (path
binding), `TunnelProbe.sessionCredentials` (Shield), `SocksReader`, AHRE
`SocketPreflightProber`, IAPE network/power sensors, the adapter's health
trace (dedupe), the settings sub-page kit and l10n tables.

## 4. Implementation (v1)

`lib/connection/shadow/`:

| File | Role |
|---|---|
| `shadow_model.dart` | measurement kinds, validity, failure taxonomy, samples, statuses, limits |
| `shadow_destinations.dart` | the neutral endpoint catalog |
| `shadow_probe.dart` | staged SOCKS probe, reply-code taxonomy, attestation, wire probe |
| `shadow_capability.dart` | the capability map as a pure function of the session |
| `shadow_scorer.dart` | decayed Wilson / EWMA / jitter / confidence |
| `shadow_history.dart` | bounded store, round analysis, anomaly tracker |
| `shadow_policy.dart` | adaptive scheduler, advisory, recommender hysteresis |
| `shadow_hub.dart` | orchestration, cancellation, persistence, UI/Auto feed |
| `shadow_environment.dart` | IAPE network/power sensors + app visibility |

Adapter: `PlatformEngineAdapter.shadowSnapshot()` (read-only: resolved
mode, ports, connection mode, generation/tunnel stamp, recovering);
state emissions call `ShadowHub.onSessionChanged()`; the existing health
trace is passed to `recordActiveTrace()` (no second probe of the same
thing). `main.dart` binds and loads the hub. UI:
`features/settings/shadow_mode_page.dart` + an entry on the connection
page; strings in `l10n/app_strings_shadow.dart` (fa/en/ru/zh/tk).

## 5. Probing

### 5.1 Stages = distinct metrics
`listener accept → proxyReachability`, `SOCKS greeting → engineHealth`,
`CONNECT reply → destinationConnect`, `request→first byte → pathQuality
(latency)`, `known answer → experience`. Never averaged together.
`wireReachability` is its own kind.

### 5.2 Destinations
OS connectivity checks / CDN trace of four operators: `cf-trace`
(www.cloudflare.com/cdn-cgi/trace — attestation), `gstatic-204`,
`cf-204` (cp.cloudflare.com), `msft-ncsi`, `apple-hotspot`. Each round =
trace + 2 checks of *different* operators, rotated. Plain HTTP/80, < 2 KB.
The engine resolves the name (ATYP=domain) → no local DNS. A test asserts
no catalog host is DIRECT-routed by any routing-area profile
(`assets/routing/direct-*.txt`), so a probe can never bypass the route.

### 5.3 Path attestation and validity
* Every round is bound to `ShadowSessionSnapshot.stamp`
  (generation/tunnel session/mode/port/connection mode). Changed during
  the round → every sample `invalid:sessionChanged`.
* Network key (IAPE) re-read after the round; changed → `networkChanged`.
* WARP-exit routes must answer `warp=on|plus`; otherwise the route's whole
  round is `attestationMismatch`. Tor exits (`loc=T1`) are recorded, not
  enforced (exit lists lag).
* Direct-wire probes only where §2.5 proves the path.

### 5.4 Failure taxonomy
SOCKS 0x04 → hostUnreachable, 0x05 → destinationRefused (not counted),
others → protocolFailure; listener refused → listenerDown; greeting
refused → engineRefused; budget → timeout; wrong answer (block page,
captive portal) → badResponse. Round analysis: engine answers but every
name fails 0x04 → **dnsFailure**; some destinations pass, others fail →
**destinationOutage** (not counted); every route fails everything while
engines answer → **networkOffline** (not counted, back-off).

## 6. Scoring (why this algorithm)

* weight `w = 0.5^(age/30 min)`, 24 h horizon → n_eff = Σw.
* success = **Wilson lower bound** on decayed counts (robust at small n
  and near 0/1, no arbitrary prior). Point estimate shown, bound compared.
* latency = EWMA(α 0.25) of TTFB + recent median; jitter = EWMA(1/8) of
  |Δ| (RFC 3550 shape); stability = 1 − min(1, jitter/latency).
* **loss is not reported** — TCP hides packet loss from user space; the
  recent failure rate is reported instead.
* confidence = (1 − e^(−n_eff/6)) × freshness(0.5^(age/15 min)) ×
  coverage(distinct destinations / 3). Score shown only when ≥ 0.45 —
  i.e. at least ~2 fresh rounds over 3 destinations.
* quality = 100 × (0.6 × WilsonLB + 0.4 × latency term) × steadiness;
  unmeasured latency is neutral, never "fast". Stale after 45 min.
* Only valid samples of the current network count.

## 7. History and anomalies
On-device (`aethone.shadow.history.v1`, not part of settings backup),
≤ 1500 samples, ≤ 400/route, 24 h TTL, clearable. Samples hold catalog
ids and IAPE's hashed network key only. Anomaly = short window (10 min)
vs. baseline (10 min–6 h): success drop ≥ 30 pts from ≥ 80 %, or median
latency > 2× and +150 ms. Transient until 3 consecutive rounds or 10 min →
persistent.

## 8. Resource management
* Activity levels: low 20/5 min, balanced 10/2 min (default), high 5/1
  min (stable/degraded). ×2 metered, ×3 when the UI is hidden/backgrounded,
  ×1.5 when power is unreadable, exponential back-off when the network
  looks down; floor 45 s, ceiling 60 min, ±10 % jitter (no fixed rhythm).
* Battery saver → paused. Metered → active route only, trace + 1 check.
* One round at a time (dedupe); ≤ 2 routes in parallel; destinations of
  a route sequential; 12 s per probe; dead listener → stop that route's
  round, then probe it only every 4th round.
* No new service, alarm, WorkManager job, wakelock or process. It lives
  in the process the VpnService / CoreHold foreground service already
  keeps alive, so Android background limits are respected by construction.
* Off/dispose cancels the round and destroys its sockets immediately.

**Estimated data** (upper bounds, not device-measured): ≤ 2 KB per probe;
a balanced round on a composite session = 6 probes ≈ ≤ 12 KB → ≤ 72 KB/h
stable (≤ 24 KB/h in background), ≤ 360 KB/h while degraded. A plain
single-route session: ≤ 6 KB + 1.6 KB wire per round. The adapter's own
health trace is reused, so the active route costs Shadow little extra.
CPU: a few socket connects per round, no polling loop.

**Host micro-benchmark** (Linux sandbox, JIT `flutter test`, fake engines on
loopback — indicative only, not a device measurement): a full round on a
composite session (active + leg, 6 probes) ≈ 18 ms wall time; re-deriving
scores/advisory at the history cap ≈ 0.15 ms; persisted store ≈ 105 KB at
800 samples (≈ 200 KB at the 1500 cap), written at most once per 5 min;
estimated traffic 12 KB per round. **Battery/CPU/RAM/data on a real device:
NOT MEASURED.**

## 9. Auto (AHRE/IAPE) integration
Shadow exposes `ShadowHub.advisory` (always, for the UI) and
`advisoryForAuto()` which returns **null** unless the compile-time flag
`AETHONE_SHADOW_AUTO_FEED` is on, Shadow is on, the advisory belongs to the
current session stamp and is fresher than 45 min. No IAPE/AHRE code reads
it in v1 (no coupling). The recommender only names an alternative when:
it is category 1, measured, confidence ≥ 0.6 on **both** sides, leads by
≥ 15 points with a Wilson bound ≥ the active route's, has no persistent
anomaly, has led for ≥ 3 rounds **and** ≥ 10 min, outside a 30 min
cooldown, ≤ 2 per hour, and is not a **privacy downgrade** (never Tor →
non-Tor, the Policy Gate rule). The UI says it is only a suggestion.

## 10. UX
Connection settings → «حالت سایه»: toggle; activity level with its real
cadence; status (measuring / active / waiting for connection / paused for
recovery or battery saver / network down), last & next check, data
estimate, «check now»; current route (quality bar in the accent, quality,
success, latency, jitter, confidence); «which is better now?» (the
recommendation or the honest reason: not enough fresh data / no
independently measurable alternative / none clearly better); alternatives
with measured / checking / unknown / stale / failing / not measurable now
(+ the exact reason). Clear history + privacy note + "Auto does not use
this yet". Same sub-page kit → Night/Light, every accent, all three looks.

## 11. Tests
`test/shadow_probe_test.dart`, `shadow_scoring_test.dart`,
`shadow_hub_test.dart`, `shadow_ui_test.dart`, `shadow_adapter_test.dart`
(+ `zz_shadow_shots_test.dart`, gated). Fake engines on ephemeral loopback
ports cover: success, timeout, engine crash/listener gone, SOCKS reply
codes, block page, attestation mismatch, cancel mid-probe (socket
released), stop Shadow mid-round (nothing recorded), session/protocol
change mid-round, network change mid-round, dedupe, not-connected /
recovering / battery saver / metered gating, wire check only on proven
paths (Windows tunnel never), no platform-channel call (VpnService, Kill
Switch, Family Shield untouched), Auto-feed gating, stale/partial data,
DNS vs destination vs network classification, score/confidence math,
history bounds/TTL/corruption, l10n completeness, page states.

NOT TESTED (needs a device): real engines (Tor/Psiphon/Lantern/WARP)
under Shadow, Android background/Doze behaviour, Always-on lockdown,
Windows Wintun/WFP with a live session, real battery/CPU/RAM/data impact.

## 12. Deferred
Out-of-process shadow engines (§3 mitigations), per-family opt-in with
disclosure, Auto consuming the advisory (behind the flag, AHRE prior at
weak weight first), HTTPS/TLS-handshake timing, throughput sampling from
passive counters, home-screen indicator, export of diagnostics.
