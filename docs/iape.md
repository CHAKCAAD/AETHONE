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
