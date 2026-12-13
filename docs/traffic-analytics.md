# Traffic Analytics (Android)

Status: implemented on branch `feature/motion-phase3-lantern`, **not device
tested**, not released. Design research: `docs/traffic-analytics-design-research.md`.

## 1. Architecture

```
app socket ──TUN──▶ zeptun (patched)                         Android (Kotlin)                       Flutter
                    ├─ new TCP/UDP flow ──route cb──▶ HybridRouter.route ──▶ TrafficMeter.onFlowOpen
                    │                                  (policy + owner uid)    (uid→package, domain)
                    ├─ per-flow payload bytes ─meter cb─▶ Zeptun.meter ──────▶ TrafficMeter.onMeter
                    │   (every 2 s / 256 KiB, idle sweep,                      in-memory hour buckets
                    │    last report on close/shutdown)                        │ every 15 s, 1 transaction
                    └─ global counters 28/29 ◀── 1 s sampler ──────────────────┤
                                                                               ▼
                                                                  TrafficStore (SQLite) ◀─ trafficQuery ─ TrafficClient
                                                                                          ◀─ trafficLive ── (1 s poll on page)
```

No parallel capture exists: both events come from the engine that moves the
bytes, and the route recorded is the one zeptun **dialled** (`Conn.up.dial.route`),
not the one stored in settings.

### Single-tunnel vs hybrid
* Hybrid profile: unchanged routed start; the meter rides the same callbacks.
  Routes are the profile's tunnels (`psiphonChain`: `psiphon` = «WARP → Psiphon»,
  `warp` = «WARP»).
* Single-tunnel profile: when analytics is on, zeptun is started through
  `nativeStartRouted(…, servers = "")` with **no policy** — every flow
  answers route 0 (the same listener `nativeStart` uses) — only so the
  flow-open and meter callbacks run. The route id is the protocol id.
  Analytics off ⇒ the plain v1.0.2 `nativeStart`, no callbacks.
* A protocol change on the same tunnel target opens a new session under
  the new profile; history is never merged across profiles.

## 2. Measuring point

* **Upload** = payload bytes zeptun wrote to the flow's SOCKS5 stream (app → tunnel listener).
* **Download** = payload bytes zeptun read from that stream (tunnel listener → app).
* These are the exact places zeptun increments its own `upstream_tx_bytes` /
  `upstream_rx_bytes` (`src/stack/tcp.zig`: dial early data, `onUpstreamSent`,
  dial leftover, `upstreamData`). They are **payload** bytes: no IP/TCP
  headers, no TLS/QUIC/WireGuard overhead of the tunnel itself, no SOCKS
  framing. Interface counters (Android's own data usage) will read higher.
* **Transport overhead / per-hop load is not measured** (Not Implemented):
  the hops of a chain live inside the Aether / Psiphon / Tor cores, beyond
  the SOCKS listener. Because each flow is counted once at the single
  app-side point, a WARP → Psiphon flow is never counted twice.

## 3. Attribution

* App: `ConnectivityManager.getConnectionOwnerUid` at flow open (API 29+),
  the same lookup app rules use (looked up once, shared). uid → first
  package of `PackageManager.getPackagesForUid`; a uid without packages is
  `uid:N`; unknown owner (Android < 10, socket gone, lookup error) is
  `~unattributed`.
* Domain: the fake-IP table's name for the destination (zeptun fake-IP DNS).
  No name ⇒ no domain row (never invented). Host name only.
* Flow key: `proto|src:sport>dst:dport` (TUN addresses), dropped on the
  flow's last report or after 30 min without one.

## 4. Storage (`traffic_analytics.db`, app-private)

| table | key | values |
|---|---|---|
| usage_hour | UTC hour, profile, route, app | up, down, flows |
| rate_hour | hour, profile, kind (total/route/app), key | peak_down, peak_up (B/s, 2-s windows), active_s |
| domain_day | local day, profile, route, app, domain | up, down |
| usage_day / rate_day | local day … | rollup of hours older than 45 days |
| session | id | profile, started, ended, up, down, unmeasured |

* Writes: one transaction every 15 s from the meter thread (UPDATE-then-
  INSERT; SQLite UPSERT needs API 30, minSdk is 24). Nothing per packet or
  per flow is written.
* Compaction at each tunnel start: hours > 45 days → days; everything older
  than the retention (30 / 90 / 365 days / forever; default 90) deleted.
* Persists across app kill and reboot (SQLite, WAL). Up to 15 s of the last
  session can be lost if the process is killed hard.
* `~unmeasured` (route ""): bytes the engine's global counters moved that no
  flow report carried — UDP, DNS, and bytes of flows a hard stop cut. Computed
  against the global counter as of 10 s ago so in-flight reports are never
  booked as unmeasured; never attributed to an app or route.

## 5. Native ⇄ Flutter contract (`aethone/engine` channel)

| method | args | result |
|---|---|---|
| `trafficQuery` | `query`: JSON `{from,to,bucketMs,tzOffsetMs,profile?,app?,route?,compareWith?,appSeries?}` | JSON: `series[{t,up,down,unmeasured}]`, `apps[{app,up,down,flows,routes}]`, `routes[{profile,route,up,down,flows,apps}]`, `up,down,unmeasuredUp,unmeasuredDown,flows,peakDown,peakUp,activeS,firstRecord`, `domains[]` (app/route scoped), `compare{…}`, `appChanges[]`, `appSeries{app:{t:bytes}}` |
| `trafficLive` | — | `{running,enabled,profile,routes,down[60],up[60],routeRates{id:[up,down]},appRates{…},openFlows,startedAt}` |
| `trafficConfig` | `enabled?,domains?,retentionDays?` | current config |
| `trafficClear` | — | true |
| `trafficLabels` | `apps[]` | `{package: label}` |
| `trafficExport` | `format` csv/json | opens the system save picker; `{ok}` |
| `startVpn` (+) | `analyticsProfile` | — |

zeptun JNI (patch): `Zeptun.meter(proto,family,src,sport,dst,dport,route,up,down,closed)`.

## 6. Export formats
* CSV: `granularity,bucket_start_utc_ms,profile,route,app,upload_bytes,download_bytes,flows` (day rows then hour rows).
* JSON: `{format:"aethone-traffic-analytics",version:1,usage:[…],sessions:[…]}`.
Export only through the user's own save picker; nothing leaves the phone otherwise.

## 7. Limits (honest)
* **TCP:** measured per flow.
* **UDP:** not measured per flow (hybrid routes refuse non-DNS UDP; single-
  tunnel UDP goes through zeptun's UDP handler, not metered per flow) —
  counted only in `~unmeasured`.
* **IPv6:** the TUN carries no IPv6 route today, so IPv6 traffic bypasses
  the tunnel and AETHONE never sees it; it is neither counted nor shown.
* **DNS:** answered locally by fake-IP; not counted per app.
* **Per-hop / transport overhead:** not measured.
* **Peak speed** is the max of 2-second windows (per app / route / total);
  **average speed** = bytes / active seconds.
* Per-app needs Android 10+.

## 8. Feature status

| Feature | Status |
|---|---|
| zeptun per-flow meter (TCP), close/shutdown flush, idle sweep | Implemented — zig unit test of the record; **not device tested** |
| Flow attribution (uid, package, domain, real route) | Implemented but not fully tested (needs device) |
| SQLite store, rollup, retention, sessions, export, clear | Implemented but not fully tested (no Android instrumentation run) |
| Dashboard, apps, app details, route details, history UI | Implemented; Dart unit tests + render harness with a test-only mock channel |
| Live traffic | Implemented but not device tested |
| Range compare + app changes | Implemented; logic unit tested |
| UDP per-flow, per-hop transport load | Not Implemented |
| ru / zh / tk strings for this module | Not Implemented (fall back to en) |
| Acceptance scenarios 1–7 (device) | Not run |

## 9. Tests run (2026-11-26)
* `flutter analyze` — clean.
* `flutter test test/traffic_analytics_test.dart` — 25/25 (units, windows,
  bucket fill, downsampling, reconciliation apps = routes = total, unattributed
  vs unmeasured, compare guards, live parsing).
* `test/zz_traffic_analytics_shots_test.dart` — renders the screens with a
  **test-only** mock channel (fixture numbers live in the test file only).
* zeptun `zig build test` on the patched tree — see §10 of the PR / CI.

## 10. Family Shield interaction (phase 1, 2026-11-26)

Flows rejected by Family Shield are answered with RST / ICMP before any dial and are never handed to
`TrafficMeter.onFlowOpen`; they move no SOCKS bytes, so they are not counted as tunnel traffic
(unit-tested in `ShieldPolicyTest.routeGateRejectsBeforeHybridAndNeverMeters`). DNS answers (including
NXDOMAIN for blocked names) are local and stay outside per-app accounting as before. The owner uid is
now looked up once per flow in `HybridRouter.route` and passed to the meter (the meter's own lookup is
only a fallback). Not device tested.

## 11. Adaptive meter cadence (battery, 2026-12-13)

| State | Meter tick |
|---|---:|
| Screen on | 1 s |
| Screen off, bytes moving | 1 s |
| Screen off, 10 consecutive quiet ticks | 15 s |
| Screen ON event / first metered byte while slow | immediate tick, then 1 s |
| `end()` | scheduler stopped, receiver unregistered |

* Policy lives in `AdaptiveTicker` (Android-free, unit-tested with a
  virtual-time scheduler: `AdaptiveTickerTest`). `TrafficMeter` registers a
  `SCREEN_ON/OFF` receiver only between `begin()` and `end()`; the receiver
  flips a flag and queues one wake on the meter thread. No polling of the
  power state, no wake lock.
* Wake sources: `onMeter` and the screen receiver. `onMeter` is TCP ONLY:
  the pinned patch (`scripts/zeptun-hybrid-routing.patch`) meters per flow in
  `stack/tcp.zig` (`meterAdd` / `meterFlush`, flushed by time or volume);
  `stack/udp.zig` has no meter hook. UDP (DNS included) is therefore
  aggregate-only: it appears in the global counters, is booked as
  `~unmeasured`, carries no app or route attribution, and does not wake the
  meter. With the screen off and the meter idle it is noticed at the next
  slow tick (worst case ~15 s). Per-flow UDP metering is out of scope (a
  separate native project: counting, route attribution, NAT sessions, DNS,
  JNI cost).

### Accuracy under slow sampling

* Byte totals (session, upload/download, route, app): unchanged. Per-flow
  TCP bytes are added by `onMeter` independent of the tick; the unmeasured
  remainder is booked from the global-counter history with `bookedUp/Down`,
  so a longer gap delays it but never double-counts or drops it; the final
  flush books against the latest counters (`final = true`).
* Peak rate: a window is divided by its REAL length. A wake from slow mode
  opens a fresh window, so the burst that woke the meter is rated over
  ~2 s. Only counter-only traffic in a slow window is rated over up to
  15 s: there the stored peak is a lower bound (never inflated).
* Active seconds: a window with traffic adds `min(window, 2)` s — a lower
  bound for a slow window (the exact active span inside it is unknown and
  is not invented).

### What the numbers in an audit mean

Scheduler ticks (e.g. 86,400/day at 1 s) are an upper bound on meter-thread
runs, not Android wakeups. Kernel wakeups, alarm wakeups, CPU time and
wake-lock time must come from `dumpsys batterystats` / Perfetto on a real
device. No mAh or wakeup reduction is claimed without that measurement.

### Session end: final counter snapshot (battery 2.1)

* Root cause fixed: the final flush used the newest PERIODIC sample. Bytes
  that moved after it (up to 1 s, or up to 15 s in slow mode) and reached
  only the global counters (UDP, DNS) were never booked, because
  `nativeCounter` answers -1 once `nativeStop` destroyed the engine
  (`zeptun_jni.c`: `stop()` NULLs `context.tun`, `counter()` checks it).
* Order now (`AethoneVpnService.stopTunnel`):
  1. `TrafficMeter.snapshotCounters()` — last valid RX/TX, read on the
     stopping thread while the engine exists;
  2. `Zeptun.nativeStop()` — stop + join: the engine thread delivers every
     open TCP flow's last `onMeter` report before it returns;
  3. `TrafficMeter.end()` — hands the snapshot (immutable, this session
     only) to the meter thread, which appends it to the counter history
     and runs the final flush.
* Double counting: the remainder is `counters - metered - booked`, booked
  amounts only grow, the snapshot is consumed once, and an older snapshot
  never replaces a newer periodic sample. TCP bytes counted by the
  snapshot and reported during step 2 are metered, so they leave the
  remainder.
* Protocol switch on a live engine: the old session is snapshotted and
  closed, the new one records the live counters as its base, so neither
  books the other's bytes (before 2.1 the new session would have booked
  the engine's earlier totals as unmeasured).
* Reader failure (-1 or exception): nothing is invented. The final flush
  uses the last valid periodic sample, the failure is logged and
  `lastFinalSnapshotOk = false`; bytes after that sample stay unbooked.
* Limit: bytes moved between step 1 and the engine stopping (a few ms) are
  not in the snapshot. "No byte is lost" is therefore NOT claimed.
* Residual (pre-existing, unchanged): a periodic `nativeCounter` read on
  the meter thread can overlap `nativeStop`'s destroy; JNI has no lock
  there.

### Counter read gate and session bases (battery 2.2)

* `CounterReadGate` is the only path to `Zeptun.nativeCounter` (call sites:
  `AethoneVpnService.readCounter` -> `gate.read`, used by the meter's
  periodic samples, `snapshotCounters()` and a live `begin()`; the stop
  path's final read -> `gate.finalRead`). `zeptun_jni.c` has no lock between
  `counter()` and `stop()`'s `zeptun_destroy`, so the gate provides it.
* States: OPEN (reads enter), QUIESCING (no read enters, reads inside
  finish), CLOSED (none inside, none enters; only the closing thread may do
  the final read). The JNI call runs outside the gate's monitor, so the
  gate never waits on native code while holding it.
* Stop order: quiesce (bounded 2 s) -> final snapshot (closing thread) ->
  `nativeStop` (stop + `pthread_join`: open flows' last `onMeter` reports
  are delivered on the engine thread before it returns) -> `end()` ->
  final flush. Gate reopens only after a new engine started (`open()`
  refuses while an old read is inside).
* Timeout: the gate stays QUIESCING (never declared CLOSED), no snapshot
  is taken (`lastFinalSnapshotOk = false`), and `nativeStop` is run by the
  thread whose read leaves last (`whenClosed`), never during a read. The
  rest of teardown proceeds meanwhile; a restart while such a deferred
  stop is pending is not handled (not observed; a counter read is a stats
  copy).
* Bases: fresh engine (`begin` before `nativeStart`; `start()` creates a
  new `context.tun`) -> 0, inferred from the engine being new, not checked
  in the Zig stats code. Live engine (protocol switch) -> one gated read,
  used as the old session's final snapshot and the new session's base. An
  unreadable base refuses the new session (`begin` returns false, old
  session continues, `lastBeginRefused`); nothing is set to 0.
* A counter below the session base is dropped (`regressions`), never
  booked negative and never assumed to have wrapped or reset.
* Still not claimed: zero byte loss (bytes between the final read and the
  engine stopping are outside the snapshot).

### Engine stop serialization (battery 2.3)

* `EngineLifecycle`: STOPPED -> STARTING -> RUNNING -> STOPPING -> STOPPED,
  or RUNNING -> STOP_PENDING -> STOPPING -> STOPPED, or -> STOP_FAILED.
* Quiesce only shuts the counter door; the real stop is `nativeStop`
  returning. `TrafficMeter.end()`, closing the TUN fd and clearing service
  state run in one teardown, exactly once, only after that.
* Quiesce timeout: STOP_PENDING. Meter, fd and state stay as they are. The
  last reader leaving only hands the job to a one-shot `aethone-engine-stop`
  thread (shut down after it), which runs `nativeStop` and the teardown.
* Starts are refused (`engine-stopping:<state>`) while STOP_PENDING,
  STOPPING or STOP_FAILED, before a descriptor is established; the gate
  opens only from STOPPED, i.e. after `nativeStop` returned
  (`markStopped`), never during a final read.
* Repeated or concurrent stops (user stop, revoke, destroy, port change)
  are JOINED: one `nativeStop`, one teardown. A revoke or destroy during
  STOP_PENDING tears nothing down itself; the stop thread finishes it.
* `nativeStop` throwing -> STOP_FAILED: gate stays shut, fd and meter are
  NOT released (the engine may still use them), no new engine starts.
  Recovery is a process restart; this is logged.
* Final TCP reports: `stop()` in `zeptun_jni.c` calls `zeptun_stop` then
  `pthread_join` on the engine thread, so reports emitted on that thread
  during shutdown arrive before `nativeStop` returns.
* Fresh-engine base 0: `engine.zig` allocates `e.counters` per engine and
  sets each to `.{}`, whose `values` default to `@splat(.init(0))`
  (`stats.zig` `Counters`); `zeptun_stats` merges only this engine's
  counters. Verified in the vendored source, not in the patched build.
* Still not claimed: zero byte loss.

### Start reservation and stop during STARTING (battery 2.4)

State machine (`EngineLifecycle`, one monitor, every transition atomic; no
JNI call and no caller callback ever runs while it is held):

```text
STOPPED --reserveStart(token)--> STARTING
STARTING --enterNative false (a stop came first)--> cleanup --> STOPPED
STARTING --startSucceeded, no stop asked--> RUNNING (gate OPEN)
STARTING --startSucceeded, stop asked-----> STOPPING (gate CLOSED, final-read
         permit only, never OPEN) -> nativeStop -> teardown -> STOPPED
STARTING --startFailed NO_ENGINE----------> cleanup -> STOPPED
STARTING --startFailed UNKNOWN (threw)----> nativeStop (idempotent) -> cleanup
         -> STOPPED          (nativeStop throws -> STOP_FAILED)
STARTING --startFailed FOREIGN_ENGINE-----> own fd/meter released -> STOP_FAILED
RUNNING  --stop----------------------------> STOPPING / STOP_PENDING -> STOPPED
nativeStop throws anywhere ----------------> STOP_FAILED (terminal)
```

* Root cause fixed: a stop in STARTING used to return NOT_RUNNING and
  `stopTunnel()` (keyed on `zeptunUp`, still false) then ran a plain
  teardown — closing the TUN fd and ending the meter session UNDER a native
  start still in flight, after which the start published a RUNNING engine
  that nobody owned. `onRevoke` runs on a binder thread
  (`VpnService.Callback.onTransact`), so it really can overlap
  `onStartCommand` (main thread). A nativeStart that threw also left the
  lifecycle in STARTING forever (every later start refused).
* Reservation: `reserveStart()` takes STOPPED -> STARTING and hands out a
  token BEFORE `prepare()`/`establish()`. The TUN fd, the meter session and
  the routed policy belong to that token. A second start is refused there
  (`engine-stopping:<state>`), so no descriptor is ever established beside a
  start or stop in flight. There is one atomic check, not two loose ones.
* Every stop goes through the lifecycle, whatever `zeptunUp` says. In
  STARTING the first stop is recorded (`AFTER_START`), later ones JOIN. Up to
  `enterNative()` a recorded stop means nativeStart is never called. After
  it, the starting thread runs the recorded stop itself once nativeStart
  returned: so nativeStart and nativeStop never overlap and no extra thread
  or executor is created.
* Start success with a recorded stop: the service state is published while
  still STARTING, then `startSucceeded` closes the gate for a final read
  only (no periodic reader is admitted), takes the final snapshot, runs
  `nativeStop` once (its join delivers the last TCP reports), then the
  single teardown (`TrafficMeter.end()`, fd close, state), then STOPPED. No
  `up` event and no CONNECTED widget are published; `onStartCommand` reports
  `down` with `stopped-during-start` (or the shield's own reason).
* Start failure: by the bridge contract (`zeptun_jni.c` `start_with` after
  `scripts/zeptun-hybrid-routing.patch`) every error after create destroys
  the engine and NULLs `context.tun`, and create never publishes a handle
  on error, so an error code means no engine: only the start's own fd and
  meter session are released (once), with no nativeStop. The exception is
  `ZEPTUN_ERR_ALREADY_RUNNING` (-7): an engine nobody owns exists. That is
  fail-closed (STOP_FAILED). If nativeStart throws, its effect is unknown:
  the idempotent nativeStop (a no-op when `context.tun` is NULL) runs before
  the cleanup. A recorded stop is satisfied by that cleanup.
* Publication race: the commit is the last step. A stop that begins after it
  but before the `up` event and widget push is caught by an `isRunning(token)`
  re-check, which restates `down` and IDLE after them.
* Tokens: a completion (`startSucceeded`/`startFailed`/`enterNative`) for a
  token that is not the current start is STALE and changes nothing. Gates
  are reopened only from STOPPED, so no read of an old engine reaches a new
  one.
* STOP_FAILED visibility: a failed nativeStop now emits `down` with
  `engine-stop-failed:<cause>` (shown as a failed tunnel when it happens
  while connected). `vpnStatus` reports `running:false, stopFailed:true,
  engine:STOP_FAILED, error:…` instead of `running:true`, so a resync never
  adopts it as Connected. Every later start fails visibly with
  `engine-stopping:STOP_FAILED`. Recovery is still a process restart.
  Limits: the Dart UI does not render `stopFailed` from `vpnStatus` yet,
  and a `down` that arrives during a user disconnect is suppressed by Dart
  as before. The widget keeps its last state.
* Events from non-main threads (binder `onRevoke`, the stop thread) are
  posted to the main looper (`EngineBridge`); the channel is main-thread
  only. Calls already on the main thread stay synchronous.
* Android limits: `onDestroy` runs on the main thread and does not wait for
  a deferred stop. If the process is killed while nativeStart, nativeStop or
  a deferred stop runs, the engine, the TUN fd and the meter session die
  with the process. The service is START_NOT_STICKY and the next session
  closes the orphan row (`closeOrphans`). Nothing here survives process
  death and nothing claims to.
* Hybrid patch and counter bases: the pinned patch touches `engine.zig`
  only to add the shield state (field, allocator, its `deinit` in `destroy`) and the route,
  meter and shield setters. It does not touch `e.counters` (allocated per
  engine and zeroed in `setup`, freed in `destroy`), `Engine.snapshot` /
  `stats.merge`, or `zeptun_stats` (its `ffi.zig` hunks add only shield
  exports). A fresh engine's base stays 0 in the patched build too.
* Tests: `EngineLifecycleStartRaceTest` (J1–J11) with a fake native engine
  and latches/barriers (J11 is a 400-iteration start/stop interleaving
  sweep), and `TrafficMeterTest` h3/h4 with the real meter. The service
  itself (Android `VpnService`, JNI) is not exercised by JVM tests; that
  needs instrumentation on a device.
