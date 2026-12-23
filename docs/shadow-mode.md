# Shadow Mode («حالت سایه») — design, audit and capability map

Branch `feature/shadow-mode-2026-12` (from `ci-bootstrap/v4.4` @ `16eba9aa`);
v2 on `feature/shadow-mode-v2-2026-12` (stacked on v1).
Status: **v2** — §1–§12 describe v1 as built; §13–§14 record what v2
found, fixed and changed (where they differ, §14 wins). Shadow Mode is
still **off by default**. It observes and suggests; it never connects,
switches or reconfigures anything. With v2, Auto (IAPE/AHRE) may use its
evidence as a weak, gated input (§14.6).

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

---

## 13. v2 at a glance

v2 is an audit of v1 against its own data plus the first, bounded Auto
consumer. Nothing in §1's non-negotiables changed: Shadow still never
starts, stops or reconfigures an engine, and it never touches the
VpnService/TUN, Kill Switch, Family Shield or routing.

| Area | v1 | v2 |
|---|---|---|
| Passive active-route traces | every adapter health trace filed (~20× the leg's density) | thinned to 1 per 2 min unless the outcome flips (§14.1, §14.3) |
| Failed SOCKS connect/greeting/listener | no `experience` sample → route «unknown» | one failed `experience` verdict per finished probe (§14.1) |
| Round with no verdict | counted as «offline» (`every` on an empty list) | not offline (§14.1) |
| «Network down» | any two failing routes | OS control (validated/usable) or two **independent** failure domains (§14.4) |
| Mid-round network disruption | not seen if the network key stayed equal | adapter network-sensor outage counter invalidates the round (§14.3) |
| «Which is better?» | scores from different moments | same-round paired comparison required (§14.5) |
| Confidence | sample count × freshness × coverage | × Brier-based calibration factor that can only lower it (§14.5) |
| Memory | 24 h samples | + per-network decayed memory, 21-day TTL, hashed ids (§14.5) |
| Auto | flag off, no consumer | weak gated evidence for IAPE/AHRE; AHRE preflight skip (§14.6) |
| Storage | one `shared_preferences` string (~200 KB) | own atomic file, compact codec, one-time migration (§14.7) |

## 14. Shadow Mode v2

### 14.1 Findings (audit of v1)

1. **Active-route oversampling (~20×).** The adapter's periodic health
   trace was filed in full via `recordActiveTrace()`. On a composite
   session the active route therefore had ~20× the samples of the leg it
   is compared with: its score looked more certain than the leg's for no
   reason, the comparison was skewed, and it filled the per-route cap
   (400) so older valid rounds were evicted. Fix: `ShadowHub.passiveEvery`
   = 2 min — one passive sample per 2 min per route, a flip of the
   outcome is always kept (detection stays timely).
2. **Bug: failed early stages produced no verdict.** `samplesOf()` emitted
   the `experience` sample only past the CONNECT stage, so a dead
   listener, a refused greeting or a SOCKS failure reply never reached the
   success rate (the route stayed «unknown» instead of «failing»). Fix:
   every finished, non-cancelled probe yields exactly one `experience`
   verdict (`shadow_probe.dart`); a cancelled probe says nothing.
3. **Bug: an empty-verdict round was «offline».** `filed.where(experience)
   .every(...)` is `true` for an empty list, so a round with no verdict
   (e.g. only a dead leg) bumped the offline back-off. Fix: offline only
   when there is at least one verdict and all are `networkOffline`
   (`shadow_hub.dart`).
4. **Wrong «network down» for WARP-dependent hybrids.** v1 accepted any
   two failing routes as proof that the network was down. «Tor over WARP»
   and its own WARP leg fail *together* when WARP fails: that is a WARP
   fault, and v1 filed it as `networkOffline` — so the failure was never
   counted against WARP. Fix: failure domains (§14.4).
5. **The adapter's network sensor is usable.** The adapter already keeps
   `_net.known / validated / usable` (Android `NET_CAPABILITY_VALIDATED`,
   usable/captive) and a disruption counter `_net.disruptions`. v2 passes
   them through `ShadowSessionSnapshot` (`netKnown`, `netValidated`,
   `netUsable`, `netEpoch`) as the OS control for the network verdict and
   as a validity check (epoch changed mid-round → round invalid).
6. **IAPE's network id is already private.** It is computed on the
   platform side (`NetworkContextProbe.kt`): first 16 hex of
   SHA-256(per-install random salt ‖ gateway/DNS material); no SSID/BSSID
   is read, and the salt makes ids unlinkable across installs. Shadow
   stores only this id (or the coarse class `c:wifi:v4`), so per-network
   memory needs no new identifier.
7. **Windows `shared_preferences` rewrite cost.** v1 stored the history as
   one prefs string (~105 KB at 800 samples, ~200 KB at the 1500 cap).
   `shared_preferences` is the app's settings file: on Windows every
   setting change rewrites the whole JSON, on Android the XML is parsed on
   every cold start — so every setting write and every start paid for a
   measurement log. Fix: own file (§14.7).

### 14.2 Decisions

**No separate-process shadow engines in v2.** §3 lists them as the way to
measure Tor/Psiphon/Lantern while the user is on something else. v2 still
does not build them, because:

* **Fingerprinting / exposure.** A shadow Tor/Psiphon/Lantern bootstrap
  from the physical network reveals to the local network (and to anyone
  watching it) that the device uses those tools — even when the user
  chose WARP precisely to avoid that. AHRE's preflight deliberately
  touches only the WARP edge for the same reason.
* **Bootstrap cost.** Tor consensus/descriptors, Psiphon server lists and
  Lantern config are megabytes per bootstrap — far beyond Shadow's data
  budget (§8), repeated per network.
* **Native work.** Android would need a `:shadow` process with a new JNI
  bridge (`libaether.so` with its own env/state dir, the in-process core
  cannot be reused, §2.3); Windows `tor.exe` would need a separate bypass
  relay so a shadow Tor does not ride the active TUN.
* **Unverifiable without a device.** Process lifetime, Doze, memory and
  Wintun/WFP behaviour cannot be validated in CI or on the host.

**WARP-edge side probe.** Beside a session whose WARP is already measured
end-to-end, the direct wire check (WARP edge: TCP 443 + QUIC VN) runs as a
*supplement* only every 3rd round (`round % 3 == 1`), and only where its
path is proven (`wirePathProven`: Android, or desktop proxy mode — never a
Windows tunnel session). It exists to give Auto per-wire (UDP vs TCP)
evidence; it is never compared with end-to-end scores.

### 14.3 Measurement validity

* Passive thinning (§14.1-1).
* A round is invalid (`sessionChanged`) if the session stamp changed, and
  (`networkChanged`) if the network key **or the network-sensor outage
  counter `netEpoch`** changed between start and end of the round.
* Exact leg identity: the WARP leg is filed under the plain route Auto
  knows (`leg:warp:<candidate>` with its MASQUE transport, from the
  adapter's `_activeLegId` / `_activeH2`), so evidence maps 1:1 to an IAPE
  candidate / AHRE route.
* Phase timing through SOCKS: the engine resolves and dials, so DNS + TCP
  are one remote «set-up» phase (CONNECT → reply), «response» = request →
  first byte. Shown separately; never summed into a fake DNS/TCP split.

### 14.4 Failure domains and the network verdict

Each target carries `dependsOn` = the families its path traverses
(`domainOf`: `torChain/torReverse` → {tor, warp}, `psiphon*` → {psiphon,
warp}, `lantern*` hybrids → {lantern, warp}, plain modes → their own
family). Two routes are independent evidence about the device network only
when these sets are disjoint. `ShadowRoundAnalysis.classifyNetwork`:

* OS says **validated** → never «network»: a failing route is a route fault;
* OS says **down** / not usable (captive) → every failure of the round is
  `networkOffline` (not counted);
* no OS verdict (desktop, sensor unknown) → `networkOffline` only when every
  probed route failed every check, an engine still answered locally, and
  at least two of the failing routes are **independent**.

### 14.5 Insight: pairing, trend, diagnosis, calibration, memory

* **Same-round paired comparison** (`ShadowPairing`, 3 h window): only
  Shadow's own rounds pair (passive traces have no round). An alternative
  is «clearly better» when it is faster in ≥ 75 % of ≥ 4 latency pairs
  with a median lead ≥ 20 ms, or it passed in ≥ 2 rounds where the active
  route failed and never the reverse. The recommender (§9 rules) now also
  requires this — scores measured at different moments are not comparable.
* **Trend**: Theil–Sen slope over round medians (90 min window, ≥ 6
  points over ≥ 20 min) → steady / degrading / improving / volatile;
  never from two points; one outlier cannot fake a trend.
* **Diagnosis** (20 min): healthy / route fault / network fault /
  destination outage / DNS / measurement (mostly invalid) / unknown.
* **Confidence calibration**: per route, the success estimate before a
  round vs. that round's pass share (last 30 rounds, memory only). Excess
  Brier = mean (p−o)² − mean p(1−p); factor = 1 − 2·excess, clamped to
  [0.6, 1]; no effect below 10 predictions. It **only lowers** confidence,
  never raises it above what the sample count earns.
* **Per-network memory** (`shadow_memory.dart`): per (network × route)
  decayed aggregates — decayed round count, pass share, latency EWMA of
  round medians, first/last seen — updated once per valid round, never raw
  samples. Half-life 3 days, TTL 21 days, ≤ 24 networks (LRU) × ≤ 12
  routes, keys = IAPE's hashed id or coarse class only, cleared with the
  history. Display/context only («usually works here»); **not fed to
  Auto** (IAPE/AHRE keep their own long-term per-network learning from
  real sessions; a second copy would double count).

### 14.6 Auto feed (IAPE / AHRE)

Shadow provides evidence; Auto decides. Implemented in
`shadow_auto_feed.dart` (`ShadowAutoPolicy`) against two Shadow-agnostic
seams: `IapeExternalEvidence` (`iape_engine.dart`) and
`RouteEvidenceSource` (`route_scorer.dart`).

* **Weight**: an observation is worth ≤ **0.5 pseudo-attempt ×
  confidence**, folded into the success posterior next to the prior
  (strength **2**) and real attempts (**1** each) — real experience always
  dominates. IAPE: `(ls + 2·prior + w·p) / (ls + lf + 2 + w)`. AHRE: on the
  route's bootstrap stage only, like the preflight's evidence. Both cap
  the weight themselves (`maxExternalWeight = 0.5`).
* **Gates**: newest valid sample ≤ **30 min** old; ≥ **3** distinct
  rounds, decayed **n_eff ≥ 3**, **confidence ≥ 0.45**; category-1
  (independent) targets only; **same network key** as the walk, else
  ignored (checked on both sides).
* **Scope**: per plan / per walk; nothing is written to IAPE's or AHRE's
  stores, nothing persisted.
* **Never fed**: the **active route** (Auto already learns it from the
  real session — feeding Shadow's copy would count it twice), health-only
  rows, family placeholders, invalid/cancelled samples, other networks,
  per-network memory.
* **Cold start**: IAPE's exploration ladder is not reordered when no
  candidate has history (a nudge would reorder by energy priors, not by
  evidence).
* **Per-wire evidence**: from the WARP-edge checks, with AHRE's control
  rule — a wire counts as blocked only when the other wire passed in the
  same window; both failing → the network is the likelier cause → nothing.
  Applies to WARP-outer candidates only.
* **AHRE preflight skip**: when fresh Shadow UDP/TCP evidence exists, the
  walk skips its own preflight (`PreflightSkip.hasEvidence`, journalled) —
  no duplicate probes; a preflight the walk does run wins over Shadow's.
* **Network-wide failure**: a fresh (≤ 10 min) network-wide verdict on
  the same network makes IAPE's `onDegraded` return `retrySame` instead
  of a protocol switch — only **after** the switch-budget / give-up rules
  (it never adds an action), and a failed retry still falls through.

### 14.7 Storage

* Own file `<filesDir>/shadow/history.json` (filesDir from the existing
  `paths` platform call — no new dependency or permission), written
  atomically: temp file flushed → previous file kept as `.bak` → rename.
  Corrupt file → `.bak` → empty; never guessed.
* Compact codec (schema 2): string tables for route/network/destination,
  positional rows, seconds since `t0`; ~30 B instead of ~110 B per sample
  (≥ 3× smaller, tested). Unknown enum names / malformed rows are dropped.
* One-time migration: the v1 prefs key `aethone.shadow.history.v1` is read
  once, re-encoded into the file and **removed** from the settings file.
* No writable directory (tests, failed platform call) → memory only; it
  never falls back to the settings file.
* Writes stay throttled to one per 5 min (v1 rule).

### 14.8 Defaults

| Switch | Default | Meaning |
|---|---|---|
| Shadow Mode (`aethone.shadow.enabled`) | **off** | opens no socket, records nothing |
| «Let Auto use these measurements» (`aethone.shadow.autoFeed`) | on | user opt-out; acts only while Shadow is on |
| `AETHONE_SHADOW_AUTO_FEED` (build flag) | **on** (v1: off) | build-time kill switch; `--dart-define=AETHONE_SHADOW_AUTO_FEED=false` removes the path |

v1 shipped the flag off because nothing consumed it. With the bounded
consumer above it is on, but Auto receives nothing unless the user turned
Shadow on — so a default install behaves exactly as without Shadow.

### 14.9 Excluded (and why)

* Separate-process shadow engines for Tor/Psiphon/Lantern (§14.2).
* Probing Tor/Psiphon/Lantern servers directly from the physical network —
  discloses their use.
* Feeding the active route or per-network memory to Auto — double count.
* Persisting Shadow evidence inside IAPE/AHRE stores — Shadow stays a
  per-walk input that the user can switch off without residue.
* Loss %, DNS/TCP split through SOCKS, throughput — not measurable
  honestly from user space through a proxy (§6, §14.3).
* Reverse-mode carriers — port still not reported by the core.
* Device-only aspects (battery/CPU/RAM/data on device, Doze, Wintun/WFP
  with a live session) — **NOT MEASURED**.

### 14.10 Tests (v2)

`test/shadow_v2_logic_test.dart` (failure domains, trend, diagnosis,
pairing, calibration, memory, codec/store/migration, Auto gates) and
`test/shadow_v2_integration_test.dart` (hub against fake loopback engines:
thinning, sensor invalidation, exact leg identity, crash/timeout cleanup,
failure domains, network/protocol change, Auto-feed gating; IAPE plan /
failover and AHRE scorer / walk with the evidence, incl. the preflight
skip). v1 suites updated for the two bug fixes.

## 15. v3 — Real-world validation & AHRE failover intelligence (2026-12)

Labels used below: **simulated** (deterministic simulator), **local** (sandbox
Linux, `flutter test`), **CI** (GitHub Actions), **physical** (a real
device). No physical-device validation was done in this round; nothing
below claims it.

### 15.1 Findings

| # | Finding | Severity | Status |
|---|---|---|---|
| F1 | CI flake «flag ON, native keeps» (port 49819): **three** test files (`ahre_m3_adapter`, `core_lifecycle_phase1`, `security_phase1_2_revoke_notice`) used port offset 48000 and bound 127.0.0.1:49819 concurrently under `flutter test`'s parallel file runner; 45000/47000/49000 were also shared, and every offset sat inside the Linux ephemeral range (32768–60999). | test infra | fixed (`test/support/test_ports.dart`) |
| F2 | AHRE supervisor failover = first admitted route not in cooldown, fixed at connect. After a shared WARP-leg failure it hopped to another route on the same dead leg and spent its 2-switch budget there → gave up (simulated: 0 % recovery). | high | fixed (§15.2) |
| F3 | Network-wide verdict raised by ANY offline sample in 10 min — including ONE inconclusive WARP-edge probe (filed as valid `networkOffline`) — and not cleared by a later successful round. IAPE then answered «retry same» on a working network for up to 10 min. | medium | fixed |
| F4 | Wall clock jumped back (NTP fix / manual change): samples stamped in the future had a negative age, passed every «age ≤ max» gate and pushed freshness > 1 → confidence inflation and «fresh» evidence for as long as the jump. | medium | fixed (2 min skew tolerance) |
| F5 | Atomic write: a crash between its two renames left the newer, complete `.tmp` and the older `.bak`; `read()` returned the older `.bak`. A failed disk write kept the newest history in memory but `read()` preferred the older file. | low | fixed |
| F6 | «X over WARP» vs «WARP over X»: only the chain shape puts the WARP edge on the physical network; a locally blocked WARP edge says nothing about reverse routes. Any shared-dependency logic must exclude reverse. | design | encoded in `FailoverRanker.warpDependency` |
| F7 | Network identity (Wi-Fi) = salted hash of gateway + DNS + search domain. Two consumer Wi-Fis with factory-default addressing (e.g. gateway = DNS = 192.168.1.1) hash to the SAME id. Mitigated in practice by the 30-min freshness gate and by the supervisor never reading evidence after a network change inside a session; not fixed (changing the material resets IAPE learning; an IPv6-prefix ingredient rotates on many ISPs). | low/medium | documented; needs device data |
| F8 | Same-route retries on a failover target look wasteful, but the simulator showed that skipping them LOSES recovery in an outage the OS cannot see (Windows; upstream ISP outage): retries are the only thing that buys time. Kept. | design | decided by simulation |
| F10 | (found while implementing) Correlating real failures without a time bound would call two failures on one WARP leg hours apart a «shared outage». Correlation now only counts failures inside 10 min. | design | fixed |
| F9 | Shadow evidence about routes Auto can measure depends on which route Auto chose (Shadow probes inner legs through the active session): selection bias, not a feedback loop — Shadow never measures the active route and never feeds it. | design | documented |

### 15.2 Failover intelligence (design)

`lib/connection/ahre/failover_intel.dart` — a pure `FailoverRanker` the
`SessionSupervisor` consults at failover time. Loose coupling: AHRE defines
the `FailoverEvidenceSource` seam; Shadow's `ShadowAutoEvidence` implements
it. AHRE never imports Shadow.

1. **Attribution** (unknown stays unknown): `network` (fresh network-wide
   verdict) › `sharedDependency` (plain WARP route failed for real; two
   DIFFERENT routes on the same outer WARP leg failed for real; or Shadow's
   gated plain-WARP observation p ≤ 0.2) › `route` (Shadow: WARP leg p ≥
   0.8) › `unknown`. A single failure of a route with no shared leg is
   `unknown`.
2. **Ranking — bounded influence**: a stable permutation of the scorer's
   admitted list. Demote (never remove) routes sharing an attributed dead
   dependency, routes with a gated Shadow observation p ≤ 0.2, and routes
   whose real dial failed in the last 3 min (quarantine). Promote a route
   with Shadow p ≥ 0.8 by at most ONE place, and only past a neighbour with
   no such evidence. Unproven routes are never promoted; the pinned route
   is never demoted or passed on Shadow evidence; ties keep the scorer's
   deterministic order. Real dial results outrank Shadow.
3. **Network-wide verdict** → up to 3 extra same-route dials 10 s apart
   instead of a protocol switch, then the normal rule (never stuck).
4. **Stale evidence**: read at decision time, only for the session's own
   network (hub returns null otherwise), and never after
   `networkSwitched`/`networkLost` inside the session; quarantine and
   correlation facts are also forgotten on a network change.
5. **Audit**: every failover writes a `FailoverDecision` (attribution, base
   and final order, reason codes per route, chosen route, whether Shadow
   evidence was used). Route keys + reason codes only; ≤ 16 per session, in
   memory, gone with the session; one `aethone/engine: AHRE failover(...)`
   debug line per decision.
6. **Kill switch**: `--dart-define=AETHONE_AHRE_FAILOVER_INTEL=false`
   restores the v2 supervisor exactly (tested). Default **on**: every
   simulated scenario is equal or better, the Shadow-dependent parts only
   act when Shadow (default off) and its Auto feed are on, and the parts
   that need no Shadow (real-failure correlation, quarantine) only reorder
   an already-admitted list.

### 15.3 Measurement fixes

* Network-wide = the NEWEST valid end-to-end round on this network (same
  round id, or ≤ 5 s apart without one) has an offline verdict and no
  success; a WARP edge that answered in the same round is counter-evidence.
* An inconclusive WARP-edge probe is `invalid(pathUncertain)`, not
  `networkOffline`.
* `ShadowScorer.withinAge` (age ≤ window AND not > 2 min in the future) is
  the single gate used by scoring, Auto evidence, the network-wide verdict
  and history pruning; freshness is clamped to ≤ 1.
* Reviewed and kept: same-round paired comparison, failure domains
  (shared-dependency failures are not counted as independent failures of
  each dependent: `classifyNetwork` requires disjoint domains), Brier
  calibration (only lowers), Theil–Sen trend, destination-specific failures
  (`destinationRefused`/`destinationOutage` never count against a route).

### 15.4 Storage recovery (local)

`.tmp` newer than a missing main file → promoted; torn `.tmp` → `.bak`;
corrupt main → `.corrupt` + `.bak`; disk write failure → newest copy kept
in memory and returned; no directory → memory only (never the settings
file). Migration prefs → file unchanged (v2 tests still pass).

### 15.5 Simulation (simulated)

`test/support/failover_sim.dart` drives the REAL `SessionSupervisor` over a
virtual clock against scripted ground truth (network, outer WARP leg,
family servers). Assumptions: health tick 5 s, successful dial 3 s, failed
dial 15 s, Shadow evidence = ground truth delayed by «lag», with an
optional error rate. Live route: Tor over WARP (h3); admitted order:
Psiphon over WARP, plain WARP, Lantern, Psiphon. Horizon 15 min. Metrics:
recovery rate, time to recover (TTR, from first failed health check),
switches, oscillations (A→B→A), wrong attribution (switch during a network
outage, or onto a route sharing a dead leg while an independent working
route was admitted), dials.

| scenario | baseline (v2) | failover intel |
|---|---|---|
| S1 Tor fails, no Shadow | rec 100% · TTR 55s · sw 1 · osc 0 · wrong 0 · dials 3 | identical |
| S1b Tor fails, Shadow (lag 30 s) | rec 100% · TTR 55s · sw 1 · osc 0 · wrong 0 · dials 3 | identical |
| S2 WARP leg fails, no Shadow | rec 0% · TTR 840s · sw 2 · wrong 2 · dials 8 | rec 100% · TTR 107s · sw 2 · wrong 1 · dials 6 |
| S2b WARP leg fails, Shadow (lag 30 s) | rec 0% · TTR 840s · sw 2 · wrong 2 · dials 8 | rec 100% · TTR 55s · sw 1 · wrong 0 · dials 3 |
| S2c WARP leg fails, Shadow (lag 180 s) | rec 0% · TTR 840s · sw 2 · wrong 2 · dials 8 | rec 100% · TTR 107s · sw 2 · wrong 1 · dials 6 |
| S3 outage 120 s, OS blind, Shadow (lag 30 s) | rec 100% · TTR 124s · sw 2 · wrong 2 · dials 7 | rec 100% · TTR 127s · sw 0 · wrong 0 · dials 5 |
| S3b outage 120 s, OS blind, no Shadow | rec 100% · TTR 124s · sw 2 · wrong 2 · dials 7 | identical |
| S3c outage 120 s, OS sees it (Android validated) | rec 100% · TTR 123s · sw 0 · dials 1 | identical |
| S4 flapping 20 s/60 s, OS blind, Shadow | rec 100% · TTR 32s · sw 0 · osc 0 · dials 14 | identical |
| S5 stale evidence (old network) after network change | rec 100% · TTR 55s · sw 1 · dials 4 | identical (evidence never read) |
| S6 under-weight noisy evidence (err 50 %, w 0.1), 100 seeds | rec 100% · TTR 55s · sw 1 | identical |
| S6b Tor fails, gated evidence wrong 20 %, 200 seeds | rec 100% · TTR 55s · sw 1 | identical |
| S6c WARP fails, gated evidence wrong 20 %, 200 seeds | rec 0% · TTR 840s · sw 2 · wrong 2 | rec 99% · TTR 77s · sw 1.22 · wrong 0.23 |
| S7 nothing fails | no switches | identical |
| S8 Tor + Psiphon servers down, Shadow saw Psiphon-over-WARP fail | rec 100% · TTR 107s · sw 2 · dials 6 | rec 100% · TTR 55s · sw 1 · dials 3 |

**Answer to the question «can Shadow improve failover ordering without
making Auto slower, less predictable or more oscillatory?»** — In the
simulator, yes, within the bounds above: never fewer recoveries, never more
switches or oscillations, TTR equal or lower in every scenario except S3,
where holding the user's route through a network-wide outage costs +3 s
(+2.4 %) and saves 2 needless protocol switches. The largest gain needs NO
Shadow at all (real correlated failures, S2). Shadow's contribution is
bounded by its lag: at 180 s lag (S2c) it adds nothing over real
correlation, and wrong-but-gated evidence (S6c) still beats the baseline
because demotion never removes a route. We did **not** increase Shadow's
weight in IAPE's posterior (still ≤ 0.5 pseudo-attempt × confidence): the
simulation supports bounded reordering, not stronger scoring. Absolute
times are model outputs, not device measurements.

### 15.6 Validation tooling

* **On-device self-test** (`ShadowSelfTest`, `ShadowHub.selfTestInputs`):
  Auto-feed gate (Shadow off ⇒ nothing fed; never another network), clock
  jump detection, history/memory bounds, fresh evidence counts, private
  storage round-trip (scratch file, deleted), data estimate, failover
  decisions. Privacy-safe text report (counts, states, route keys; no
  network id, path, host, address).
* **Benchmark harness** (`test/shadow_bench_test.dart`, local): worst-case
  history (1500 samples, 24 networks) = 48 KB on disk; encode 11 ms,
  decode 14 ms (once per process); Auto evidence build 0.12 ms; scoring 12
  routes 0.43 ms.
* **Simulator** (§15.5) and unit suites `ahre_failover_intel_test`,
  `ahre_failover_sim_test`, `shadow_v3_validation_test`,
  `shadow_selftest_test`.

### 15.7 On-device test protocol (to be run; not yet run)

Record for each run: device, OS build, app build SHA, Shadow on/off, Auto
feed on/off, self-test report before and after, `aethone/engine` log lines
(`adb logcat -s flutter`), battery % and «App battery usage» after 1 h.

1. **Gate**: Shadow off, Auto connect, self-test → `auto-feed-gate pass`;
   log has no `shadow evidence:` line.
2. **Network change**: connect on Wi-Fi A with Shadow on for ≥ 10 min, then
   switch to cellular mid-session → no `+shadow` in any `AHRE failover`
   line after the switch; self-test `other-networks=0`.
3. **WARP leg failure**: on Tor over WARP, block the WARP edge (router
   firewall: UDP 2408/500/1701/4500 + TCP 443 to 162.159.192.0/24 —
   reversible) → expect `failover(sharedDependency …)` choosing a non-WARP
   route; unblock → no flapping back within 5 min.
4. **Whole-network outage the phone cannot see**: unplug the router's WAN
   for 2 min while Wi-Fi stays associated → no protocol switch when Shadow
   has a fresh verdict (`failover(network …)`), reconnect on the same route.
5. **Doze / HyperOS**: screen off 60 min, battery saver off, AETHONE not
   whitelisted, then whitelisted; compare `roundsRun`, data estimate, and
   whether the VPN survived (Redmi Note 13 / HyperOS: autostart + «No
   restrictions» battery setting matter).
6. **Clock jump**: set the clock back 1 h with Shadow on → self-test
   `clock warn`, Shadow card shows no fresh verdict until new rounds.
7. **Storage**: fill storage to < 50 MB free → self-test `storage` result;
   kill the app during a round 10× → history readable afterwards.
8. **Windows** (proxy mode and tunnel mode separately): steps 1–4; note the
   OS gives no validated signal, so step 4 relies on Shadow's verdict.

### 15.8 Architecture review notes (no code change)

* Android: Shadow timers live in the Flutter isolate kept alive by the VPN
  foreground service; rounds stretch ×3 in background and pause under
  battery saver. Doze maintenance windows can delay rounds; freshness is
  wall-clock based, so delayed rounds only reduce evidence (fail-safe).
  Network identity is read on demand (no callback); the supervisor's
  network events come from the existing Network Sensor.
* Windows: no OS «validated» signal → the network verdict depends on
  independent-route agreement; the network-wide hold (S3) matters most
  here. WFP/Wintun/proxy paths are untouched by this round. A separate
  Tor process for Shadow on Windows remains deferred: it needs its own
  bootstrap (MBs, minutes), a second Tor fingerprint on the network and a
  loopback port outside WFP's allow-list review — evidence needed before
  building: measured bootstrap cost on a real PC, a WFP rule audit showing
  the shadow process cannot bypass the Kill Switch, and a user-visible
  data budget.
* Resource ownership: the ranker and simulator own nothing; decision logs
  are bounded and session-scoped; the self-test deletes its scratch file
  even on failure.

### 15.9 Deferred

* UI for the self-test and for «why Auto picked this fallback» (strings in
  5 locales + screenshots) — the data is exposed
  (`PlatformEngineAdapter.ahreFailoverDecisions`, `ShadowSelfTest`).
* Network identity hardening (F7) — needs device data on id collisions.
* Raising Shadow's weight in IAPE — not supported by the simulation.
* Separate-process shadow engines — unchanged reasoning (§14.9, §15.8).

## 16. Hardening round (2026-12) — audit, fixes, harder simulation

Scope: review of `lib/connection/shadow/*`, `lib/connection/ahre/*`
(supervisor, failover intelligence), the IAPE evidence seam, the Shadow UI,
`NetworkContextProbe.kt` and the adapter glue. Rule of the round: fix bugs
first (red test → fix), then make existing logic smarter only where the
simulator or tests show it, bounded and behind a kill switch. No new
probing, no new destinations, no change to VpnService / WFP / Kill Switch /
Family Shield. Physical devices: **not tested**.

### 16.1 Bugs found and fixed (each with a regression test written red first)

| id | sev | where | root cause | fix | test |
|---|---|---|---|---|---|
| B1 | high | adapter ↔ supervisor | the AHRE recovery loop never sent network events to the supervisor (only tunDown / recoveryOk / recoveryFailed), so after Wi-Fi → other network it kept reading the old network's Shadow evidence (the hub still matched the session key until its next round) and kept old quarantines / correlations | the adapter reads the device network before every decision and calls `SessionSupervisor.observeNetwork(key)`; another key ⇒ evidence never read again this session and old facts forgotten; unreadable ⇒ evidence suppressed for that decision | `ahre_hardening_test` B1 ×2, fuzz «no cross-network read», sim H4 (xnet 2 → 0) |
| B2 | med | supervisor | the minimum dwell returned «no failover» and `_recover` turned that into **giveUp** — a fresh failover target that died inside its first minute ended the session although the switch budget allowed another route | wait out the rest of the dwell once per connection with a same-route dial, then the normal rule | B2 ×3 (incl. kill switch), sim H1 |
| B3 | med | supervisor, ranker | wall-clock stamps; a backward jump made every age negative, so switch budget, return cooldown and quarantine stayed in force for the size of the jump (hours) | root cause: the adapter stamps with `MonotoneClock` (never back; sleep still counts via the wall delta). Defence in depth: the supervisor detects a backward jump and **rebases** stored stamps (ages preserved); the ranker treats a far-future stamp as not quarantined. Expiring instead of rebasing was tried first and rejected: sim H7 showed 4 switches / 2 oscillations | B3 ×4, `MonotoneClock` test, sim H7 = control H7c |
| B4 | med | Shadow hub | Auto evidence (and per-network memory) were served for `c:unknown:*`, the key every unidentified network shares (Android read failure; Windows has no network-context reader) | `ShadowAutoPolicy.identifiable()`; no evidence and no memory under that key (Shadow still measures and shows) | `shadow_v2_integration_test` B4, `shadow_hardening_test` |
| B7 | low-med | ranker | a shared-dependency verdict that rested on Shadow alone still demoted the user's pinned route (violated «pinned never demoted on Shadow evidence») | pinned is exempt when the attribution came from Shadow; real correlated failures still demote it | B7 ×2, ranker fuzz invariant 3 |
| B9 | med | adapter ↔ supervisor | a dial that failed because the network was disrupted / unusable was quarantined and correlated as a route failure (unknown treated as failure; could blame the shared WARP leg) | the adapter marks such a failure `inconclusive`; it costs retry budget but is neither quarantine nor correlation | B9 ×2 (with control) |
| B10 | low | Settings page | the self-test was called without the session's failover decisions, so it always reported «none this session» | the hub is bound to the adapter's decisions reader | `shadow_hardening_test` B10 |
| B11 | med | IAPE `onDegraded` | same class as B3: a backward jump pinned `giveUp` for the size of the jump | stamps more than 2 s in the future are clamped to now (budget still spent right after the jump; frees one window later) | `iape_engine_test` B11 |
| sim | — | `test/support/failover_sim.dart` | the OS-sensor loop jumped past an action scheduled by a transition and spun forever (latent; reached by H6) | re-plan after each sensed transition | H6 |

Reviewed and left as is (documented): IAPE's `_recentSwitches` also counts
same-candidate retries (an intentional degradation budget, bounded);
`coreDied/tunDown` after a give-up would restart recovery in the pure
supervisor, but the adapter drops the supervisor on give-up (unreachable);
Shadow point estimates with small n are gated by n_eff ≥ 3, ≥ 3 rounds,
confidence ≥ 0.45 and weigh ≤ 0.5 pseudo-attempts (no change needed).

### 16.2 Improvements (behind `AETHONE_AHRE_HARDENING`, default on)

* **Dwell wait** (B2) — bounded: once per connection, ≤ the dwell (60 s).
* **Jump-safe time** (B3/B11).
* **Failure memory (I2)** — after its 3-minute quarantine a route whose
  REAL dial failed in this session (and has not worked since) is dialled
  after clean routes for 15 minutes (`failedEarlier`): soft (never removed),
  ahead of quarantined / Shadow-bad routes, never promoted on Shadow
  «works» (real > Shadow). Justified by H7c (v3: back to the dead Tor route
  after its quarantine, 3 switches, 1 oscillation, give-up; §16: recovers,
  0 oscillations).
* **Inconclusive dials** (B9) and **network observation** (B1).

`--dart-define=AETHONE_AHRE_HARDENING=false` restores v3 exactly
(supervisor, ranker, IAPE clamp, adapter stamps); B1's network observation
and B4 only ever REMOVE evidence and stay with `AETHONE_AHRE_FAILOVER_INTEL`
/ the Shadow auto-feed switches. `AETHONE_AHRE_FAILOVER_INTEL=false` is
still v2 exactly.

### 16.3 Simulation (SIMULATED, `test/ahre_failover_sim_v4_test.dart`)

v2 = intel off; v3 = intel on, hardening off (pre-§16 adapter); §16 = both on.
rec = recovered by the horizon; TTR from first failure; sw switches; osc
A→B→A; wrong = switches against the truth; xnet = decisions that used
evidence while on another network.

| scenario | v2 | v3 | v3 + §16 |
|---|---|---|---|
| H1 fresh target dies (sweep 100–298 s, 100 runs) | rec 96% · sw 1.96 | rec 96% · sw 1.96 | **rec 100%** · sw 2 |
| H2 30% probe loss, nothing down (50 seeds) | dials 3.40 · sw 0 | same | same |
| H3 15% timeouts, Tor fails at 300 s (50) | rec 100% · TTR 54 s | same | same |
| H4 network change, stale evidence (prod path) | rec 0% · wrong 2 | rec 0% · wrong 2 · **xnet 2** | **rec 100% · TTR 92 s · wrong 1 · xnet 0** |
| H5 rapid flips A↔B ×4 | rec 100% · sw 0 | same | same |
| H6 flapping 12 s / 45 s (OS sees) | rec 100% · dials 12 | same | same |
| H7c three failures, no jump | rec 0% · osc 1 | rec 0% · sw 3 · osc 1 | **rec 100% · sw 3 · osc 0** |
| H7 same + clock −1 h at 600 s | rec 0% · osc 1 | rec 0% · sw 2 | **rec 100% (= H7c)** |
| H8 evidence appears mid-recovery | rec 0% | rec 100% · TTR 55 s | same |
| H9 Shadow says B fine, B fails for real | rec 100% · TTR 107 s | same | same |
| H10 WARP fails, evidence wrong 20% (200) | rec 0% | rec 99% · TTR 77 s | same |

The §15 table (S1–S8) is unchanged with §16 on. The simulator asserts
«never worse than v3» (recovery, oscillation, wrong attribution; switches
and TTR when recovery is equal) and xnet = 0 for every H row.

### 16.4 Property / fuzz tests (`test/ahre_hardening_test.dart`)

Ranker, 4 000 random inputs: result is a permutation of the admitted set
minus the failed route; deterministic (order + record); pinned never
`shadowBad` and never demoted by Shadow-only attribution; only routes with
Shadow «works» move ahead of a route they followed, by ≤ `maxPromote`;
no evidence + no real correlation ⇒ attribution unknown; under-weight
observations change nothing. Supervisor, 400 random storms with evidence,
network flips and inconclusive dials: never > 2 switches per 10 min, only
admitted routes, ≤ 16 decisions kept, zero evidence reads after a network
change.

### 16.5 «Why Auto last switched routes» (UI)

One sentence on the Shadow page (bottom card) for the newest decision of
the live AHRE session, from `FailoverWhy.of(record)`: network down / a part
several routes share (WARP) / background checks saw it working — «a hint,
not a guarantee», shown only when that evidence actually moved the route /
a route that just failed was tried later / usual order / no alternative.
No route, host, network id or number is shown. Strings in fa, en, ru, zh,
tk; RTL via the existing `SettingInfoText`. Shots checked: fa + en, light +
dark (the shot harness font has no CJK/Cyrillic/Turkmen glyphs, so ru/zh/tk
were checked by the string-completeness test, not visually).

### 16.6 F7 (network-id collision on default-addressed Wi-Fi) — evaluated, deferred

Candidate non-identifying discriminators: the delegated IPv6 /64 prefix
(rotates at many ISPs — would split one network into many and reset its
learning), gateway MAC / BSSID / SSID (need location permission or are not
readable on Android 10+, and are identifying), MTU / interface name (no
entropy). None is both stable and safe, and adding material to the hash
changes every existing id (learning reset) unless a two-key migration is
added, which cannot be validated without devices. Mitigations already in
place: the id needs a gateway or DNS server, Shadow evidence must be < 30
min old and ≥ 3 rounds, and §16 B1 drops evidence on any key change.

### 16.7 Security / privacy review

No new sockets, destinations, probes or DNS lookups; the adapter's extra
`networkContext` read is the existing on-demand platform call (hashed id,
800 ms timeout). Decision records, logs and the new UI line carry route
keys / reason codes only (UI: not even those). No SSID, host, address,
bridge or destination is read, stored or shown. Kill Switch, Protection
Hold, VpnService, WFP and Family Shield code paths are untouched; every
recovery action is still preceded by `holdFailClosed`.

### 16.8 Deferred

F7 (above); separate-process shadow engines (§15.9); a monotonic boot-time
clock from native (CLOCK_BOOTTIME) — `MonotoneClock` approximates it.

## 17. Windows network identity & safe Auto integration (2026-12)

Mission: give Windows a network identity good enough that Shadow evidence
may feed Auto there — **only when the identity is trustworthy**. Ground
rule: *better Auto lacks a capability than decides on another network's
evidence.* Before this round Windows had no `networkContext` reader at all:
every network was the shared bucket `c:unknown:v4`, and §16 (B4) kept Shadow
evidence and per-network memory out of Auto on Windows entirely.

### 17.1 Options evaluated

| Option | Stable | Distinguishes identical routers | Privacy | No admin / no new permission | Verdict |
|---|---|---|---|---|---|
| **Network List Manager** (`INetworkListManager` → `INetworkConnection::GetAdapterId` → `INetwork::GetNetworkId`) | yes: the NLA profile GUID persists across reconnect, sleep/wake, DHCP renewal, IP change, reboot | yes for unmanaged networks (NLA keys them on the gateway's MAC, + SSID on Wi-Fi); **no** for domain networks (keyed on the AD domain: every site of one company is one profile) | opaque GUID; hashed with the install salt before it leaves native | yes (COM, standard user, Win 7+) | **used** (component 1) |
| **Default gateway MAC** from the neighbour cache (`GetIpNetEntry2`, never `ResolveIpNetEntry2`) | yes, unless the router is replaced (= a new network: correct) | yes — two identical routers still have different MACs | identifying → salted hash in native only, never stored/logged raw | yes; cache read only, **no ARP/ND sent** | **used** (component 2) |
| Default-route interface (`GetIpForwardTable2`, /0 rows, `GetIpInterfaceEntry` metrics, `GetIfEntry2` type/hardware flag) | n/a (selection, not identity) | n/a | interface LUID hashed only for continuity checks | yes | **used** to pick the uplink and to reject TUN / tunnels / virtual adapters |
| NLA registry signatures (`HKLM\…\NetworkList\Signatures`) | yes | yes | raw SSID + gateway MAC in plain text; undocumented layout | readable, but undocumented | rejected: NLM exposes the same profile through a documented API without raw values |
| WLAN API SSID/BSSID (`WlanQueryInterface`) | SSID stable, BSSID changes when roaming between APs/mesh nodes | SSID: no (two "TP-Link_1234" homes); BSSID: yes but unstable | highly identifying | Windows 11 24H2 gates it behind the **location** privacy permission (prompt / denial) | rejected: new permission, roaming instability, Wi-Fi only |
| DNS suffix / DNS servers | DNS servers change with DHCP/ISP config | no (`192.168.1.1` everywhere, ISP resolvers shared by millions) | low | yes | rejected: no entropy; would only make the id less stable |
| IPv6 prefix | no (privacy/rotating delegations) | yes | identifying | yes | rejected (the same reasoning as §16.6) |
| Adapter GUID / ifIndex / LUID | per adapter, not per network | no (one adapter visits many networks) | low | yes | rejected as identity; used only to bind NLM ↔ route ↔ neighbour entry |
| Network category (Public/Private/Domain) | user-changeable | no | low | yes | rejected; only "domain authenticated" is reported as a fact |
| Public IP / probes | — | — | — | needs traffic | rejected: no new probes/destinations allowed |
| `NotifyRouteChange2` + `NotifyIpInterfaceChange` | change *detection*, not identity | — | none | yes | **used**: one change counter (epoch) + "quiet time", no polling |
| `NotifyNetworkConnectivityHintChange` / NLM events | fire on internet up/down (not a network change) | — | — | yes | not used: an outage must NOT look like a network change |

### 17.2 Identity = NLM profile ⊕ gateway MAC, with a quality tier

Native (`desktop_shared/win_netid.cpp`) reports **facts**, all opaque:
salted SHA-256 (first 16 hex) of the NLM network GUID, of the gateway MAC,
of the gateway IP and of the interface LUID, plus a composite
`idFull = H(salt ‖ transport ‖ NLM GUID ‖ gateway MAC)`; the transport
class, whether the uplink is a hardware interface, whether two uplinks tie,
whether a foreign tunnel holds a default route, the domain flag, metered,
the change epoch and the ms since the last relevant change. The **decision**
is pure Dart (`lib/connection/iape/network_identity.dart`):

| Tier | When | Key | Shadow evidence → Auto | Shadow per-network memory | IAPE learning |
|---|---|---|---|---|---|
| **strong** | hardware Wi-Fi/Ethernet uplink, unique best default route, no foreign tunnel default, NLM id **and** gateway MAC present (or the MAC carried, 17.4) | `n:<idFull>` | yes, if *settled* (17.5) and `AETHONE_WIN_NETID_AUTO` on | yes | per network |
| **weak** | an uplink exists but one strong condition fails (no MAC in cache, no NLM profile, virtual/vEthernet/PPP uplink, tie between two uplinks, another VPN owns the default route) | `w:<nlm or gw hash>` | **never** | never | per weak id (separate, never merged into a strong id) |
| **unknown** | no usable default route (offline, only our TUN, read failed, timeout, not Windows) | `c:<transport>:<family>` | never | never | class bucket |

Why both components: NLM alone merges domain sites (and any profile NLA
decided to reuse); the MAC alone is unknown until the neighbour cache has
the gateway. Together a merge needs the same NLA profile *and* the same
gateway MAC — i.e. physically the same router. Ethernet and Wi-Fi to the
same router get **different** ids (transport is in the composite): the
conservative split.

Android is unchanged: its platform id maps to **strong** (`n:` — same key,
no learning reset). One tightening applies to both platforms: a class key
(`c:wifi:v4` etc.) is no longer "identifiable" (before, only
`c:unknown:*` was excluded) — a class key is shared by every network the
platform could not identify.

### 17.3 Choosing the physical uplink (tunnel / proxy / multi-adapter / VMs)

* Only **/0** rows count. Zeptun puts 0/1 + 128/1 on Wintun, never /0, and
  the Wintun LUID (fixed GUID `kTunGuid`) is excluded explicitly — so in
  **tunnel mode** the identity is the physical uplink under the TUN; in
  **proxy mode** it is simply the best physical default route.
* Lowest route metric + interface metric wins (Windows' own order), IPv4
  first, IPv6 when there is no IPv4 default. Disconnected interfaces skip.
* **Tie** (two interfaces, same effective metric): weak — Windows may
  spread flows; no single network.
* **Foreign tunnel**: another interface (not ours) holding 0/1 + 128/1, or
  a best /0 on a tunnel/PPP/virtual interface type: weak — our traffic
  leaves through someone else's VPN, the physical network is not what the
  routes experience.
* **Virtual adapters** (Hyper-V vEthernet, VMware/VirtualBox host-only,
  TAP): `HardwareInterface = false` → weak if one of them carries the best
  default route (e.g. a Hyper-V *external* switch). Host-only/NAT switches
  have no default route and are simply not candidates.
* **Ethernet ↔ Wi-Fi**: a different uplink → different id → §16 B1 drops
  evidence/facts in the session; the advisory restarts.

### 17.4 Stability rules

* DHCP renewal / IP change: neither the NLM GUID nor the gateway MAC
  changes → same id.
* Sleep/wake, reconnect: same profile, same router → same id. Right after
  wake the gateway may be missing from the neighbour cache: the id is
  **carried** only when NLM hash, gateway-IP hash and interface hash all
  equal those of the last strong read and that read is < 30 min old;
  otherwise the read is weak (conservative, never merged).
* Internet down without a network change: no route/interface event, same
  id; Shadow's own §16 offline logic handles the outage.

### 17.5 Change detection, debounce, stale evidence

* Native counts `NotifyRouteChange2` (/0 rows only) and
  `NotifyIpInterfaceChange` events on any interface but our own Wintun
  (epoch + time of the last event). Callbacks only bump an atomic: no
  polling, no thread, no traffic.
* **Settled** = strong ∧ ≥ 5 s since the last relevant change ∧ not
  flapping (≥ 3 id changes within 2 min → not settled until 2 min after the
  last one). Only a settled strong key passes `NetworkTrust.permits`, the
  gate inside `ShadowHub.autoEvidence` — the single door every Auto
  consumer (IAPE walk, AHRE preflight/bootstrap, `SessionSupervisor`
  failover via `FailoverEvidenceSource`) already goes through.
* A Shadow round is invalid (`networkChanged`) if the key **or the epoch**
  differs between its start and end (A→B→A inside one round no longer
  files B's results under A).
* Change mid-recovery: the adapter calls `observeNetwork(key)` before every
  supervisor decision; a different key ends Shadow evidence for the session
  and forgets the old network's failures (§16 B1) — unchanged, now
  effective on Windows.
* Stale evidence: unchanged — ≤ 30 min, ≥ 3 rounds, same key.

### 17.6 Privacy

The salt is 16 random bytes generated in Dart (`Random.secure`), kept in
the app's settings store (`aethone.netid.salt`), passed to native on each
read and **never persisted by native**. Rotating it (Settings › Auto ›
clear history) makes every old id unmatchable. Raw inputs (NLM GUID, MAC,
gateway/interface addresses) live only on the native stack for the
duration of one read; nothing raw is cached, logged, persisted, sent over
the channel or put into self-test/diagnostics (which show tier + reason
code only). No SSID/BSSID is read; no location permission is used.

### 17.7 Kill switch

`--dart-define=AETHONE_WIN_NETID_AUTO=false`: Windows keys are still
computed (they only *separate* histories, which is never less safe), but no
Windows key ever passes the Auto gate. **Default on**, strong-and-settled
only — justified by: Shadow itself is off by default (opt-in); the evidence
weight is bounded (≤ 0.5 pseudo-attempt); every failure mode of the reader
(missing MAC, no NLM, tie, VPN, virtual adapter, timeout, exception) lands
on weak/unknown, which feeds nothing; a merge requires the same NLA profile
and the same router MAC. Real Wi-Fi hardware testing has NOT been done
(17.9).
