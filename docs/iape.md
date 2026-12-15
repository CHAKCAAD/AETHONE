# IAPE — Intelligent Adaptive Protocol Engine (Smart Auto)

Branch `feature/iape-intelligent-auto`. Replaces the v4.34 SMART tour.

## 1. What was there (audit, 1.0.5 @ 3c6723e)

| Area | Finding |
|---|---|
| Auto walk | `_smartConnect` connected **every** candidate in turn (masque H3, masque H2, wireguard, gool, mim, gool-classic), each in a fixed 25 s window, then **measured** each connector with 2 more traces, tore it down, and finally **reconnected the winner**. Worst case ≈ 6 × 25 s + measurement + one more full connect. This was the root cause of the slow Auto. |
| Learning | `SmartScorecard`: one global bucket (no per-network view), 24 h trust window, ping EWMA only; recorded **only** SMART-tour attempts — manual connects taught nothing. |
| Lantern | Already integrated as a full protocol (sidecar `liblantern.so`, `native/lanternbridge`, Android + Windows) but **not** an Auto candidate. Reused as-is (no second implementation). |
| Failover | A health failure moved the store to `reconnecting`, and nothing ever left it: the state machine has no `reconnecting → connected` edge and the adapter never retried. A transient blip left the UI stuck until the user tapped. Core death → `failed`. |
| Kotlin ↔ core | Aether core runs in-process via FFI (`libaether.so`); zeptun TUN in `AethoneVpnService`; Lantern as a child process; Dart ↔ Kotlin over the `aethone/engine` MethodChannel. |
| Battery | Steady ticker 5 s (core poll FFI + loopback connect; trace every 6th tick; 2.5.0 already slowed the trace in the background). **Bug:** the Lantern 1 s liveness `Timer.periodic` kept calling `lanternStatus` over the channel every second for the whole Lantern session. |

## 2. Architecture

```
lib/connection/iape/
  iape_model.dart   ProtocolStats / ContextStats (decayed counters, EWMAs, breaker) — pure Dart
  iape_store.dart   IapeStore (versioned JSON, LRU-bounded, corruption-safe), IapeKv seam, NetworkContext
  iape_engine.dart  IntelligentProtocolEngine: scoring, plan, adaptive timeout, breaker,
                    UDP/TCP inference, failover policy (hysteresis, switch budget) — pure Dart
  iape_hub.dart     app glue: shared_preferences backend, candidate registry
                    (ProtocolId ↔ candidate), policy persistence, platform reads
android/.../NetworkContextProbe.kt   underlying-network class + opaque salted id
```

Candidates are data (`IapeCandidate(key, wireClass, energyPrior)`); a new
protocol is one registry line in `IapeCandidates` + its tile mapping — the
engine does not change. The adapter (`platform_engine_adapter.dart`) only
feeds real measurements and executes plans.

## 3. Learning

Recorded for **every** session, manual and Auto, per network context, its
class bucket (wifi/cellular/ethernet × IPv4/IPv6/dual) and a global bucket:

| Metric | Source (all real, no synthetic traffic) |
|---|---|
| success / failure / consecutive failures | each connect attempt (a user cancel or a permission/bridge error teaches nothing) |
| connect time + its deviation | walk start → end-to-end probe passed |
| first traffic RTT | the connect probe's own round trip |
| latency | connect probe + the steady ticker's existing traces |
| download / upload | session **peak** rate from the TUN counters the ticker already reads (tunnel mode only) |
| stability | connected hours, unexpected drops (health failures, core death) |
| recovery time | drop → probe passing again |
| CPU cost | `Process.getElapsedCpuTime()` delta per connected minute (≥ 2 min sessions; Lantern excluded — it is a child process) |

Counts decay with a 3-day half-life; EWMAs (α 0.2–0.3) weight recent data.
A new network borrows its class/global history with weight `n/(n+3)`.

## 4. Scoring & selection

`utility = Σ wᵢ·xᵢ × √P(success) + UCB bonus`, components in 0..1:
success (Beta posterior, prior from broader buckets), stability
(`1/(1+drops/hour)`), connect speed, latency, throughput (log-scaled),
energy (measured CPU, else a structural prior). Unknown values are
neutral (0.5–0.6) — never "bad". Weights per policy:

| Policy | success | stability | connect | latency | throughput | energy | explore |
|---|---|---|---|---|---|---|---|
| Balanced (default) | .32 | .22 | .14 | .12 | .12 | .08 | .06 |
| Fastest | .24 | .10 | .26 | .22 | .14 | .04 | .07 |
| Most stable | .38 | .36 | .08 | .07 | .06 | .05 | .04 |
| Battery saver | .30 | .20 | .10 | .05 | .05 | .30 | .03 |

Plus: **circuit breaker** (3 straight local failures → 5 min, doubling to
6 h, half-open after); **UDP/TCP restriction** inferred from real outcomes
(≥3 UDP failures, no UDP success, a TCP success) demotes untried
candidates of the blocked class; **adaptive timeout** per candidate
= mean + 4·MAD + 3 s of its own connect history, clamped (Aether 10–25 s,
Lantern 30–120 s; unknown = the family budget).

## 5. The Auto walk (first good wins)

Plan (µs of CPU, logged separately from the tunnel's connect time) →
candidates in order, each in its adaptive window → **the first whose
end-to-end probe passes is the session**. No measurement tour, no second
reconnect, never two VPN sessions at once (VpnService constraint).

## 6. Failover

* Health failure → `reconnecting` (honest), then a 20 s transient grace
  with ≤ 2 cheap probes; a passing probe returns `connecting → connected`
  (session clock kept) — never a fake success.
* Not recovered / core died → policy: **retry same** if the session held
  ≥ 90 s and is still within the hysteresis margin of the best;
  otherwise **switch** (the dropped candidate goes behind the runner-up);
  **give up** after 3 switches in 10 min (anti-flapping) → honest failure.
* Manual sessions are never switched or restarted — the drop is learned.
* Every user setting (exit country, Family Shield, DNS, routing,
  hybrid routing) rides the same config into the recovery walk.

## 7. Privacy

Stored: quality numbers only. Not stored: traffic, URLs/hostnames,
credentials, packet content, app names, SSID/BSSID/IP. A network is a
16-hex SHA-256 of a per-install random salt + gateway/DNS/domain (or the
MCC/MNC operator code) computed in Kotlin; the raw material never leaves
`NetworkContextProbe.kt`, and Dart refuses any non-hex id. Everything is
local (`aethone.iape.store.v1`), ≤ 24 networks (LRU), schema-versioned; a
corrupt or future-schema blob loads empty.

## 8. Migration

* `aethone.iape.migrated` (one-time): `protocolModeSmart → true` for every
  install (the v4.40 decree removed the picker, so `false` was never a
  visible choice). The flag stays a test seam.
* The legacy `SmartScorecard` is still written (coarse standings).
* No package id, version scheme or release layout changed.

## 9. UI

* Settings › تنظیمات اتصال › **Auto هوشمند**: policy, what Auto learned
  (counted values only; empty → honest empty note), clear history,
  privacy note. Same sub-page kit → Light/Night + Balanced density.
* Home: the Auto pick's reason under the status while an Auto session is
  live («WireGuard انتخاب شد؛ در این شبکه بهترین سابقهٔ ثبت‌شده را دارد»).
* The attempt line («اسمارت: … (i از n)») shows the fallback chain.

## 10. Phase 2 — real-world validation (branch `feature/iape-phase2-realworld-validation`)

Base: `origin/ci-bootstrap/v4.4` @ `4f72b26` (contains `c919e53a`, the
IAPE branch head, plus the in-app updater phase 2). Build 1.0.5+8.

### 10.1 Lantern scheduling and lifecycle

* `LanternPhase` (`iape_diagnostics.dart`): `sidecarStarted → coreReady →
  tunnelEstablished → trafficVerified`, recorded per attempt, forward
  only. Only **trafficVerified** (the end-to-end probe through the
  tunnel) is a success: the walk already records `ok` only after
  `_connectInner` passes that probe, so learning and "connected" use it.
* Adaptive per-network cold-start window (unchanged, verified): mean +
  4·MAD + 3 s of Lantern's own history here (else similar networks),
  clamped 30–120 s; unknown = 120 s.
* New `_scheduleSlow` in `plan()`: a slow candidate (family floor ≥ 30 s)
  keeps its history rank unless a faster candidate with **good local
  history** (evidence ≥ 2, P(success) ≥ 0.7, breaker closed, not
  wire-demoted) is behind it — then it moves behind all of them. When it
  is the **only viable** candidate it gets its family ceiling (120 s).
* New overall connection budget (`IapePlan.budget`, 240 s): each window
  is clamped to what is left; the walk stops (`smartBudgetExhausted`)
  when < 10 s remain. Previously 6×25 s + 120 s = 270 s worst case.
* No keep-warm (no evidence it saves energy). The sidecar is stopped in
  `_hardCleanup` (every disconnect, failed attempt and failover) and the
  1 s liveness timer is cancelled once connected (phase 1). Sidecar
  cleanup after a **process crash** (app killed with the child alive) is
  NOT verified here — needs a device (see §12).

### 10.2 Failover safety (static analysis — NOT TESTED on a device)

* Finding: a failed attempt and every failover run `_hardCleanup`, which
  calls `stopVpn`. Between candidates the VpnService is down, so unless
  Android's *Always-on VPN + Block connections without VPN* is on,
  there is an **unprotected window** (IPv4/IPv6/DNS go out the
  underlying network) for the duration of the next candidate's start.
* Fix design (not implemented — needs Kotlin service work and a device
  to validate): keep `AethoneVpnService`'s TUN established across
  candidates and swap only the upstream (zeptun's SOCKS target), with
  the TUN blackholing traffic (no route out) until the new upstream's
  probe passes. The startVpn-before-core order (step 1b) already makes
  this possible architecturally; `_hardCleanup` must gain an
  "upstream only" variant used by the walk and failover.
* Present safeguards (verified in code): hysteresis 0.12, minimum
  stability 90 s, ≤ 3 switches / 10 min (giveUp), circuit breaker 5 min
  doubling to 6 h, manual sessions never switched. User settings
  (exit country, Family Shield, DNS, routing, Hybrid Routing) ride the
  same `config` into the recovery walk.

### 10.3 Selection

* "One success ≠ good": the deferral rule needs evidence ≥ 2; confidence
  with n = 1 stays < 0.3 (tested). Unknown stays neutral; data decays
  (3-day half-life).
* Tests (`test/iape_phase2_test.dart`): Lantern deferral, sole-viable
  ceiling, learned window, multi-day scenario (WireGuard good day 1,
  MASQUE poor day 2 → WireGuard; persists across an engine restart;
  then WireGuard blocked days 3–6 → MASQUE), Fastest vs Most stable
  rankings differ.

### 10.4 Diagnostics (benchmark tool)

`IapeHub.diagnostics` — in-memory ring of 50 sessions: network **class**
only (`wifi/dual`; anything else is stored as `unknown`), ranked plan with
utility/P(success)/confidence/timeout/breaker, reason, milestones
(autoRequested, selectionDone, coreStarted, tunnelEstablished,
trafficVerified, usable), attempts with fail codes and Lantern phase,
events. `summary()` = P50/P95 decision and full-connect time,
first-attempt and overall success rate (nearest-rank; `n/a` when no
data — never invented). `report()` = exportable text. **Not yet wired to
the Auto settings page** (open item; needs 5-language strings).

## 11. Battery / CPU (static audit; measurement BLOCKED — no device)

* Periodic work: one steady ticker (`_ticker`, `_statsInterval`) only
  while connected; the Lantern 1 s watch only during a Lantern start.
  No `Timer.periodic` while disconnected in `lib/connection`. Diagnostics
  add no timers and no platform-channel calls.
* Owner measurement protocol: build A = pre-IAPE (`git log` before the
  IAPE merge, e.g. `3c6723e`), build B = this branch. Per scenario
  (disconnected idle 30 min; connected idle screen-off 30 min; connected
  1 h browsing; Wi-Fi↔mobile switching 10×): `adb shell dumpsys
  batterystats --reset`, run, `adb shell dumpsys batterystats
  com.<package>` and `dumpsys power`; one Perfetto trace
  (`cpu`, `power`, `sched`) per scenario. 3 runs each, report the median.

## 12. Owner device test & benchmark plan

1. 20–30 Auto connects per condition (home Wi-Fi, mobile data, a
   UDP-blocking Wi-Fi, a network where only Lantern works), recording
   the diagnostics report after each batch: P50/P95 decision + connect,
   first-attempt and overall success.
2. Wi-Fi ↔ mobile switching while connected (10×); app restart; device
   restart: the learned plan must persist and the same network must keep
   one id (Network handle changes must not create a new network).
3. Leak tests during connect, during a forced failover (block the
   current protocol) and after reconnect: dnsleaktest.com extended,
   ipleak.net (IPv4 + IPv6 + WebRTC). Repeat with and without Always-on
   VPN lockdown — §10.2's window is expected to show WITHOUT lockdown.
4. Lantern: cold (fresh data dir) vs warm connect time, 10× each; kill
   the app while Lantern runs and confirm (`adb shell ps -A | grep
   lantern`) that no sidecar survives.
5. Family Shield / Hybrid Routing / manual protocol / MASQUE exit country
   unchanged after a failover.

## 13. NetworkContextProbe audit (phase 2)

* The id = first 16 hex of SHA-256(per-install salt ‖ transport ‖ default
  gateway(s) ‖ sorted DNS servers ‖ search domain), or for cellular the
  MCC/MNC operator code. No SSID/BSSID/MAC/public IP is read or stored.
  The Android `Network` handle is **not** part of the material, so a new
  handle for the same network keeps its id.
* Fixed: with no gateway/DNS (LinkProperties missing) every Wi-Fi hashed
  the same constant (`wifi|dom=`) and shared one bucket. Now no id is
  returned and Dart uses the class key (`c:wifi:<family>`).
* Known limitation (not changed — would reset every user's per-network
  history): ISP-assigned IPv6 DNS servers rotate with prefix changes,
  which can mint a new id for the same Wi-Fi. Device test §12.2 checks it.
* `NetworkContextProbe.kt` compiles with kotlinc against android.jar
  (sandbox stand-in); no Kotlin unit test runner exists for it here.

## 14. VPN revocation is not a protocol failure (Security Phase 1.2 × IAPE)

When Android revokes AETHONE's VPN (the user chose another VPN app, or
disconnected AETHONE in Settings) the active walk ends at once
(`tunnelRevoked`): no next candidate, no network retry, no failover — each of
them would call `prepare()`, which silently takes the VPN back. Nothing is
learned from it: no attempt, breaker, ranking, success probability or Auto
outcome, and a revoked session's length is not a stability sample
(`recordSession(endedByRevoke: true)`). Diagnostics record it apart: the open
attempt as `revoked`, the session as `endedBy: revoked` (kept out of the
P50/P95 and success-rate benchmark; `report()` counts them separately). A new
explicit Connect starts a new intent and works normally. Details:
`docs/security-network-reliability.md` §P1.2-IAPE.
