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
