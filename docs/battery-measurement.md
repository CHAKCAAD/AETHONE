# Battery & performance measurement guide (Android)

Why this file exists: the SDM phase 2 battery audit (2026-12) was done in a
build sandbox with **no device, no emulator and no battery**. Every effect it
describes is reasoned from source and checked by unit-test counters, **not
measured**. This guide is how to measure it on a real phone, before/after a
change, so the numbers in a report are real.

## 0. Ground rules

* Same phone, same Android build, same charge range (e.g. 80 → 60 %), same
  network, same apps installed, airplane-mode baseline recorded once.
* Compare **builds**, not memories: install build A, run the scenario, export;
  install build B, repeat. At least 3 runs per scenario; report the median.
* Never report an estimate as a measurement. Write «NOT MEASURED» when a value
  was not measured.

## 1. Scenarios

| # | Scenario | Duration | What it isolates |
|---|---|---|---|
| S1 | Idle, VPN off, SDM rules present | 60 min screen off | QuotaAlarm only (30-min inexact, non-wakeup) |
| S2 | Idle, VPN on, no SDM rule | 60 min screen off | tunnel + meter baseline |
| S3 | Idle, VPN on, 1 Block rule (not near) | 60 min screen off | SDM loop gated by the TUN counter (expect ~0 NetworkStats queries) |
| S4 | VPN on, Block rule, streaming 1 app | 30 min screen on | full evaluations + per-flow lookups while blocked |
| S5 | S3 + Wi-Fi ⇄ mobile switch every 5 min | 30 min | network callback, revalidation |
| S6 | Open/close Data Manager and Traffic Analytics 20× then screen off | 30 min | page timers released (VisiblePeriodic) |
| S7 | Lantern session idle | 60 min screen off | lanternStatus watch at the 5 s stats cadence |

## 2. batterystats + Battery Historian

```sh
adb shell dumpsys batterystats --reset
adb shell dumpsys batterystats --enable full-wake-history
# unplug (or simulate it):
adb shell dumpsys battery unplug
# ... run the scenario ...
adb shell dumpsys battery reset
adb bugreport bugreport-<build>-<scenario>.zip
```

Open the zip in Battery Historian (`docker run -p 9999:9999
gcr.io/android-battery-historian/stable:3.1 --port 9999`). Per app
(`com.chakcaad.aethone[.da]`) read: estimated power use (mAh), CPU user/system
time, wakeups (alarms, `*alarm*`, `*walarm*`), wakelocks (expect none from
Aethone besides the VPN service's foreground), job/sync counts (expect 0),
mobile/Wi-Fi radio active time.

Quick text checks without Historian:

```sh
adb shell dumpsys batterystats --charged com.chakcaad.aethone | grep -iE "cpu|wake|alarm|radio"
adb shell dumpsys alarm | grep -A3 -i aethone        # DM_CHECK: one inexact ELAPSED_REALTIME alarm
adb shell dumpsys connectivity | grep -ci "NetworkRequest.*aethone"   # callbacks must not grow
```

## 3. Perfetto (threads, wakeups, binder calls)

```sh
adb shell perfetto -o /data/misc/perfetto-traces/aethone.pftrace -t 10m \
  sched freq idle am wm binder_driver power -a com.chakcaad.aethone
adb pull /data/misc/perfetto-traces/aethone.pftrace
```

In ui.perfetto.dev: filter the process; count `aethone-dm`, `aethone-meter`,
`aethone-shield-*` thread wakeups per minute; binder transactions to
`netstats` (NetworkStatsService) — S3 should show ~0 per minute once the first
pass ran; `connectivity` binder calls (`getConnectionOwnerUid`) — only while an
app is blocked (S4) and ≤ 512 per revalidation.

## 4. In-app counters (no root, no tools)

The Data Manager state document carries `perf`: `evals`, `evalMs`,
`netstatsQueries`, `ticks`, `gatedSkips`. Read them through the channel or a
debug build before and after a scenario: `netstatsQueries` should not grow
during S3; `gatedSkips / ticks` should approach 1 on an idle tunnel.

## 5. Android Studio Profiler

CPU (sample Java/Kotlin methods) for S4: time in `QuotaGuard.evaluate`,
`UsageSource.perUid`; Memory: heap after 10 000 flows (the flow table is
bounded at 4 096 entries); Energy profiler (API 26+) for wakeups/alarms.

## 6. What the unit tests already pin (not a substitute for the above)

* `GuardCoreTest`: no loop without tunnel or rules; idle tunnel ⇒ no
  NetworkStats query; staleness bound; exact reset timing; flow table bounded
  over 200 000 flows.
* `QuotaGuardLifecycleTest` (Robolectric): VPN stop leaves no loop/callback/
  queued task; 25 reconnects never multiply the callback or the loop; 30
  network changes + evaluations never accumulate callbacks; Notify-only rules
  register nothing.
* `data_manager_phase2_test.dart`: 10× open/close of the Data Manager = 10
  state reads, 0 timers left; `VisiblePeriodic` makes zero wakeups while the
  UI is off screen.

## Round 34 — tunnel cores (2026-12-14)

Field report (owner device, 2026-12-14, NOT a controlled measurement):
Psiphon over WARP, ~15 min mostly in the background, Android showed 8m51s
CPU for the app; MASQUE with ~10 min of YouTube showed 4m14s. Per minute,
the near-idle Psiphon-over-WARP session cost more than MASQUE under a video
load, so the idle paths were audited.

Changes (`scripts/aether-battery.patch`, applied after the routing index in
`build_native.sh`, `build_native_desktop.sh` and `native-ci.yml`):

| Where | Before | After |
|---|---|---|
| WARP (`wireguard.rs` health task) | a DNS probe through the tunnel every ~3 s for the whole session, idle or not: the radio never rests | no probe while the peer is already sending; idle (20 s with nothing sent) backs off 3 → 6 → 12 → 24 s; the first user packet resets it. A dead tunnel is still found within `AETHER_WG_STALE_SECS` (10 s) of the first unanswered probe |
| Psiphon (`psiphon.rs`) | diagnostic notices and network parameters always on, every line parsed as JSON by the core | only when `AETHER_LOG_LEVEL` is debug/trace, or `AETHER_PSIPHON_DIAGNOSTICS=1`. `Tunnels` and `ListeningSocksProxyPort` are not diagnostic, so connection tracking is unchanged |
| Tor (`tor.rs`, arti) | background work (directory refresh, preemptive circuits, channel padding) all session | after 2 min with no new stream arti goes to `DormantMode::Soft`; the next stream wakes it (`Normal`) |
| Lantern (`lanternbridge/bridge.go`) | retention poller every 150 ms for the whole session | 150 ms while a connection is open; 1 s after ~3 s with none open |

Not changed: WireGuard's 250 ms timer tick (boringtun's own cadence),
persistent keepalive 25 s (NAT), MASQUE's 20 s QUIC keepalive, the netstack's
250 ms idle tick. To verify, repeat S2 for Psiphon over WARP and for Tor on
builds before and after round 34 and compare the app's CPU time.

### Round 34 — retest (owner device, 2026-12-15, not controlled)

| Session | Before | After |
|---|---|---|
| Psiphon over WARP | 8m51s CPU in ~13 min (~41 s/min) | 2m15s in 15 min (~9 s/min) |
| MASQUE | 4m14s in ~10 min of YouTube (~25 s/min) | 2m05s in 15 min (~8 s/min, lighter load) |

Psiphon over WARP is now on par with MASQUE.

### Home map (look 2)

The location marker's halo used to `repeat()` for as long as the home was
open, inside the map band's full-width `ShaderMask`. Now it breathes once
(2.6 s) and rests 3.4 s with no frames (a `Timer`, cancelled on dispose /
stop), and the marker paints in its own `RepaintBoundary` outside the mask.
The map already stops in the background (LoopGate) and its IP lookup is
cached for 30 min.
