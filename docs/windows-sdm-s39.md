# Windows Smart Data Manager — S3.9: quota accuracy (overshoot)

Status: S3.9 builds on S3.8 (`docs/windows-sdm-s38.md`, still the full
description of how SDM works). This file covers what S3.9 found and changed.
Every number below says where it comes from: **sim/Host**, **sim/Runner**
(GitHub windows-latest), **real ETW on the Runner** (probe), or **hardware**.
There is **no hardware result** for S3.9 / S3.9.1 (or S3.7, see §7).
S3.9.1 (end-to-end validation on a real Windows runner, the strict owner
lookup fix and cap-watch reliability) is §9.

## 1. Summary

* The S3.8 figure «~907 MB average overshoot at 1 Gbit/s with a 100 MB cap»
  is a *simulated* number: MiB moved between the moment the app's true use
  reached the cap and the moment `Refuse()` first answered true, averaged over
  40 runs with random flush / planner phase, one app, constant rate, ETW
  delivery modeled as a continuous 1 s lag, planner pass instant, every
  connection assumed to stop at once when refused.
* **Root cause: the recording delay.** Figures are recorded only at a flush
  (15 s; 5 s «near the cap»). At 1 Gbit/s a 100 MiB cap is consumed in
  ~0.84 s — inside a single interval — so the near-cap cadence never engages:
  the first flush that sees the app already sees it far over. The planner
  (ms–~120 ms), the hook (~60 ns) and ETW delivery (≤ 1 s) are small next to
  that.
* **Fix (S3.9): a cap watch.** The planner hands the measuring service, per
  scoped app with an enforced BLOCK rule below its cap, the bytes left to that
  cap (limit − *recorded* use). The meter keeps an in-memory running count of
  that app's attributed but unrecorded bytes; when it reaches the headroom the
  service records (flushes) at once, and the flush listener runs the planner.
  **Nothing is blocked on a forecast:** a block still needs the *recorded*
  figure to reach the cap (D3). Only *when* figures are recorded changes.
* Result (sim/Host, 40 runs, same seeds, decomposed definition of §2):
  1 Gbit/s, 100 MiB cap: decision-time overshoot **969 → 65 MiB avg
  (p95 1633 → 117, max 1762 → 119)**; time to decision **8.1 → 0.54 s**.
  Everywhere else in §4. Runner numbers: CI job of this PR (same program).
* What S3.9 does **not** fix: connections already open keep running (D6 off,
  not approved). For one long download this tail dominates (§4, «few»).
* **S3.9.1** (§9): the whole chain ETW → meter → cap watch → wake → early
  flush → store → listener → planner → plan → front refusal PASSES end to end
  on a real Windows runner (28/28 samples per run, push and PR). It found and
  fixed a production defect: the strict owner lookup answered «unknown»
  (fail-open) for sockets opened < 40 ms after its last table read, letting
  every other request of a fast-reconnecting app through a reached cap
  (§9.5). Crossing → refusal on the runner: mean 468 / 498 ms, max 986 /
  1077 ms (push / PR, n = 28 each). Hardware: NOT TESTED.

## 2. The benchmark, defined (`desktop_shared/tests/sdm_overshoot_sim.cpp`)

Reproducible: fixed seeds (39000+k), `sdm_overshoot_sim [runs=40] [csv]`.

**Real code exercised:** `Controller` (evaluate, plan, NearCap, CapHeadroom),
`CapWatch`. **Modeled:** traffic (rate, bursts, N flows of a lifetime, a new
flow consults `Refuse()`), ETW delivery (1 s batches at random phase = the
real-time session FlushTimer), ETW loss (a share of bytes never delivered ⇒
«at least»), planner pass duration, service tick (1 s), timed flush (15 s /
5 s, random phase), the planner timer (5 s, skipped without a new flush),
network change, service restart, crash (store back to its last save). TUN and
System Proxy share one model: both consult the lock-free `Refuse()` at a new
flow / request; open ones continue.

From the moment the app's **true** use reaches the cap (t_cap):

| Mark | Meaning | Latency component |
|---|---|---|
| deliv | ETW has delivered bytes worth the cap | (1) measurement error + ETW delivery |
| rec | a flush recorded a figure ≥ cap | (2) recording / aggregation (meter → store) |
| plan | a planner pass published `Refuse(app)=true` | (3) planner decision |
| (enforce) | next new flow / request refused | (4) enforcement: ~60 ns hook, lock-free — 0 in the model |
| stop | the last flow open at *plan* ended | (4) open flows (D6 off) |

* **O_dec** = MiB moved in [t_cap, plan] — what S3.6/S3.8 called overshoot.
* **O_tot** = MiB moved in [t_cap, stop] — adds the open-flow tail (5).
* Units are MiB (2^20). The S3.6/S3.8 tables said «MB» for the same MiB.

`sdm_flush_sim.cpp` (the S3.6/S3.8 program) is kept unchanged as the reference.

## 3. Why the old figure looked the way it did

| Question | Answer |
|---|---|
| Overshoot past the cap, or total? | Past the cap: bytes after the true crossing until `Refuse()` is true. Not total. |
| Runs | 40 per row (random flush phase 0–15 s, planner phase 0–5 s). |
| Cap / speed | 100 MiB / 1e9 bit/s (119.2 MiB/s); the app starts at 0. |
| Flush | 15 s, 5 s while NearCap. NearCap needs a *recorded* figure ≥ 80 %, a forecast < 2 min, or measured growth reaching the cap within 3 flushes — all need a flush first. |
| Connections | none modeled: a refused app moved nothing new (all traffic stops at the decision). |
| Main delay | the wait for the next flush: on average half an interval plus the phase, ×119 MiB/s. |
| Sim vs engine | same controller; ETW delivery, planner duration, open flows and restarts were not modeled. |
| Attribution | the sim attributes every byte exactly; real attribution is checked separately (probe E1–E8: within 0.0 % on the Runner). |

## 4. Results (sim/Host — aarch64 Linux, clang 18, 40 runs per row)

O_dec MiB avg / p95 / max · O_tot MiB avg / max · t_plan s avg / p95 / max.
The CI host job (ubuntu) and the Windows runner (MSVC) print the **identical**
table (the program is deterministic), so the sim adds no Runner-specific
information; the Runner-specific evidence is the real-ETW probe E17 (§6).

| Scenario | S3.8 cadence O_dec | S3.9 O_dec | S3.8 O_tot | S3.9 O_tot | S3.8 t_plan | S3.9 t_plan |
|---|---|---|---|---|---|---|
| 1 Gbit/s, 100 MiB, 64 flows | 969 / 1633 / 1762 | **65 / 117 / 119** | 1088 / 1882 | 183 / 250 | 8.13 / 13.7 / 14.8 | 0.54 / 0.98 / 1.00 |
| 1 Gbit/s, 1 GiB | 433 / 838 / 1016 | **65 / 178 / 218** | 551 / 1143 | 184 / 344 | 3.63 | 0.54 |
| 1 Gbit/s, 10 GiB | 381 / 612 / 668 | **84 / 186 / 238** | 497 / 789 | 205 / 346 | 3.20 | 0.71 |
| 100 Mbit/s, 100 MiB | 44 / 86 / 104 | **6.2 / 10.7 / 23.7** | 56 / 117 | 18 / 35 | 3.71 | 0.52 |
| 100 Mbit/s, 1 GiB | 38 / 61 / 67 | **8.4 / 18.6 / 23.8** | 50 / 79 | 21 / 35 | 3.20 | 0.71 |
| 10 Mbit/s, 100 MiB | 3.4 / 6.3 / 6.8 | **0.9 / 2.3 / 2.4** | 4.6 / 8.0 | 2.1 / 3.6 | 2.83 | 0.74 |
| 10 Mbit/s, 10 MiB | 4.4 / 8.6 / 10.4 | **0.6 / 1.1 / 2.4** | 5.6 / 11.7 | 1.8 / 3.5 | 3.71 | 0.52 |
| 1 Mbit/s, 100 MiB | 0.3 / 0.6 / 0.7 | **0.1 / 0.2 / 0.2** | 0.4 / 0.8 | 0.2 / 0.3 | 2.73 | 0.71 |
| 1 Gbit/s, 100 MiB, every request new (S3.8 traffic) | 969 | **65** | 0 | 0 | 8.13 | 0.54 |
| 1 Gbit/s, 100 MiB, **2 long flows (30 s)** | 969 | **65** | 2884 / 5181 | **1767 / 3368** | 8.13 | 0.54 |
| 100 Mbit/s, 1 GiB, 2 long flows | 38 | 8.4 | 204 / 396 | 173 / 301 | 3.20 | 0.71 |
| 1 Gbit/s, 100 MiB, bursts 2 s on / 3 s off | 317 / 615 | **59 / 118** | 364 | 113 | 6.50 | 0.54 |
| 100 Mbit/s, 100 MiB, bursts | 15.6 / 23.2 | **5.9 / 14.8** | 20 | 13 | 2.75 | 0.56 |
| 1 Gbit/s, 100 MiB, planner pass 110 ms (Runner heavy store) | 981 | **77** | 1099 | 194 | 8.23 | 0.64 |
| 1 Gbit/s, 100 MiB, planner pass 500 ms (CPU pressure) | 1028 | **123** | 1148 | 241 | 8.62 | 1.03 |
| 1 Gbit/s, 100 MiB, ETW loses 20 % | 969 | **89** | 1088 | 207 | 8.13 | 0.74 |
| 100 Mbit/s, 100 MiB, ETW loses 20 % | 68 | **33** | 80 | 45 | 5.71 | 2.79 |
| 1 Gbit/s, 100 MiB, two scoped apps | 969 | **65** | 1088 | 183 | 8.13 | 0.54 |
| 100 Mbit/s, 100 MiB, System Proxy (same model) | 44 | **6.2** | 56 | 18 | 3.71 | 0.52 |
| 100 Mbit/s, 1 GiB, network change (2 s outage) | 32 | **7.8** | 43 | 21 | 2.70 | 0.66 |
| 100 Mbit/s, 1 GiB, service restart (3 s down) | 92 | **48** | 104 | 60 | 7.71 | 4.03 |
| 100 Mbit/s, 1 GiB, **crash** (3 s down) | 999 / 1105 | **371 / 450** | 1011 | 383 | 83.8 | 31.1 |

Decomposition, 1 Gbit/s / 100 MiB (avg s after t_cap): S3.8 cadence
deliv 0.53 → rec 8.12 → plan 8.13; S3.9 deliv 0.53 → rec 0.53 → plan 0.54.
So with S3.9 the decision is dominated by **ETW delivery (≤ 1 s batches)**;
recording and planning add ~0.01 s (0.1 s with a 110 ms pass).

Reading it:
* **ETW loss** delays the record by the lost share (the figure is «at least»
  and reaches the cap only when the true use is cap / (1 − loss)): 100 Mbit/s,
  20 % loss ⇒ ~2.5 s. Nothing is ever blocked early because of loss.
* **Crash:** the store comes back from its last save. S3.8 saved every 300 s,
  so a crash could forget up to 5 min of recorded use. S3.9 saves every 30 s
  while a cap is watched. **The 30 s bound covers *recorded (flushed)* use
  only**: bytes still in the meter (not yet flushed — up to one flush
  interval, 15 s far from a cap) and bytes ETW had not yet delivered are lost
  on a kill as well, whatever the save interval. The span is a gap ⇒ «at
  least». Runner measurement of each part: §9.6.
* **Open flows** (D6 off) are the largest remaining term for long single
  downloads. Not changed (D6 not approved).

Cadence cost (sim, 1 h trickle, never reaching the cap): flushes/h and planner
passes/h are **identical** in S3.8 and S3.9 (far: 240/241, near: 720/721; 0
early flushes). A 1 Gbit/s download to a 10 GiB cap: 1 early flush in total.

## 5. Options considered

| Option | Overshoot | Cost / risk | Decision |
|---|---|---|---|
| Shorter fixed flush (e.g. 1 s always) | ≈ same as S3.9 | 15× planner passes for everyone (a heavy pass is ~110–123 ms on the Runner ⇒ ~10 % of a core) | rejected |
| Rate-aware scheduling (next flush before projected crossing) | close to S3.9 when the rate is steady; misses bursts and the first interval (no rate yet) | rate estimator, more tuning | rejected: the watch is simpler and exact on bytes |
| **Cap watch: running per-app counter vs headroom, early flush** | as above | 1 map lookup per attributed ETW event only while something is watched; ≥ 1 s between early flushes; no new thread | **chosen** |
| Block on a projection | lowest | violates D3 | not allowed |
| End open flows (D6) | removes the tail | not approved; needs real-Windows validation | documented only |
| Event-driven planner wake | already present (S3.6 flush listener) | — | kept |

Watch details: up + down counted (a rule counting one direction only makes
the record early, never late); only rules that could block now (enforcement
on, in scope, exact — or at-least with D3 on —, below the cap, on a network
the rule counts); unknown / unattributed / overhead bytes never counted
(fail-open unchanged); Ledger / proxy-front bytes counted too (a byte seen
twice only brings the record forward). Lock order mu → wakeMu only; the wake
flag is set under wakeMu (no lost wake-up). Channel: `engine.watchedApps`;
`ServiceStats.earlyFlushes`.

## 6. Runtime (Runner, post-merge 222ca43, real numbers from CI)

Heavy planner pass 122.9 ms; hook 62.2 ns refusing / 1.9 ns not; peak RSS
23.3 MB; owner lookup cold 447 µs / warm 1.66 µs / miss 0.12 µs; ETW E12
11,937 ev/s, CPU 0.56 s in 4.8 s incl. the traffic generator, lost 0.
S3.9 adds no per-connection cost and no work when nothing is watched.
**S3.9.1 changes the owner-lookup *miss* (§9.5):** a strict lookup that finds
no owner now re-reads the socket tables instead of answering «unknown» from a
snapshot up to 40 ms old. Runner (ownerbench, MSVC job, 8ccfe99): cold
459.0 / 337.8 µs, warm hit 1.61 / 1.17 µs (unchanged), **miss 172.81 /
106.64 µs** (was 0.12 µs) — push / PR run. A miss happens only while a quota
refuses something (AnyRefuse) and only for a socket with no unique owner; a
hit is not affected.
Same benches on the PR head 55f4dea (another runner instance): 142.7 ms /
75.3 ns / 2.5 ns / 23.3 MB / cold 549 µs — runner-to-runner variance; the
bench code paths are unchanged by S3.9.

**Real ETW on the Runner — probe E17: n = 14 samples** (one per completed
probe job of `windows-sdm-s36.yml` on this branch; the two runs of 5510802
were cancelled and have none). Definition unchanged: download start → first
early flush, minus nothing for curl's connect — an **upper bound** of the
crossing → record delay. The heads differ in code (5510802 changed the wake),
so this is a series, not one distribution:

| head | push | PR |
|---|---|---|
| 55f4dea | 2133 ms | 2422 ms |
| 157c905 | 2524 ms | 1123 ms |
| 06e8345 | 2715 ms | 2520 ms |
| dedc5ff | 2167 ms | 1310 ms |
| 5b3074f | 2541 ms | 2790 ms |
| be7c233 | 3253 ms | 3095 ms |
| 8ccfe99 | 3030 ms | 2191 ms |

All 14 PASS (control: 0 flushes, 0 early). n = 14: mean 2415.3 ms, median
2522 ms, min 1123, max 3253. The first four (S3.9 heads, n = 4) average
2050.5 ms. The end-to-end harness of §9.4 measures the same delay from the
app's own byte count (no connect time, no estimate): cross → record mean
432–451 ms, max 969 ms (n = 28 per run) — the E17 figure is dominated by its
own measuring method, not by the engine.

E17, PR head 55f4dea (n = 1): PASS. Timed
flush 1 h, so only the watch can record. Unwatched control download (5 MB):
0 flushes, 0 early. Watched (headroom 1 MiB), 10 MB download in 1879 ms:
2 early flushes, the first 2321 ms after curl started; recorded 15.0 MiB
(both downloads). Estimated crossing → record ≈ **2.1 s** (upper bound: the
estimate counts curl's connect time as transfer). This is **slower than the
sim's ≤ 1 s ETW batch model**: on this runner the Kernel-Network events of a
short download arrived around its end. So the sim's S3.9 rows are a lower
bound for fast links; at 1 Gbit/s a 2 s delivery delay would mean ~240 MiB
decision-time overshoot, still well below the ~970 MiB of the S3.8 cadence.
One run is not a distribution: hardware runs are needed (§7).

## 7. Hardware

No hardware evidence for S3.7 exists in the repository, the workspace or the
CI artifacts that were listed (sdm-s2/s36 probe logs, build artifacts only).
S3.7 remains «stated successful by the owner, not documented». S3.9 adds a
template and procedure: `docs/sdm-hardware-test-template.md` (S3.9.1:
§A2, rows H11–H15). Hardware = **NOT TESTED**.

## 8. Boundaries (unchanged)

Enforcement default off; scope empty; per-app opt-in; protected apps; SDM
independent of routing rules; unknown / ambiguous owner never blocks;
at-least / none never upgraded; D3 (no predictive blocking); D5 / D6 off and
engine-locked; D7 out; no new WFP / persistent / BOOTTIME filters; Kill
Switch, System Proxy, TUN and Android untouched; no system-wide blocking.
S3.9.1 changes only the **strict** owner lookup that quota decisions use
(re-read on a miss, §9.5): the routing owner lookup, the System Proxy
setting, the TUN, the Kill Switch and Android are unchanged; an unknown or
ambiguous owner still never blocks.

## 9. S3.9.1 — end-to-end on a real Windows runner

### 9.1 Method

`desktop_shared/tests/sdm_e2e/sdm_e2e_win.cpp` (job `e2e` of
`windows-sdm-s36.yml`, GitHub `windows-latest`, admin) links the production
engine sources and drives the same entry points the Flutter channel calls
(`SdmStart/Stop`, `SdmUpsertRuleJson`, `SdmSetScopeJson`, `SdmSetSwitchesJson`,
`SdmRuleOpJson`, `SdmQuotaStateJson`, `SdmStatusJson`, `SdmOverviewJson`) and
the production System Proxy front + bypass relay (`windows_net`). Test apps
are copies of `sdm_e2e_tgen.exe` under `C:\sdm-e2e` that download over plain
HTTP from `ipv4.download.thinkbroadband.com` through the loopback front; a
`probe` copy of the same app opens a new CONNECT every 20 ms. Nothing in the
chain is re-implemented:

real traffic → Kernel-Network ETW → Service → Meter / CapWatch → service wake
→ early flush → UsageStore → flush listener → planner (Controller::RunCycle)
→ published plan → front quota hook (owner lookup + Controller::Refuse) →
the app's new connection refused.

No system setting changes (System Proxy not set, no route / firewall / WFP),
D5 / D6 off and locked, the user's SDM files moved aside and restored,
`C:\sdm-e2e` removed. Out-of-scope control: an app with a BLOCK rule of
0.5 MiB that is never in scope downloads concurrently.

### 9.2 Root cause of «used = 0 / none» (run on dedc5ff)

Not a Query / coverage defect and not a Store defect: the harness measured a
window the rules did not count. A rule counts from its creation
(`countFrom`); the 15-minute bucket it is created in is **left out** because
its base is never read (`Rule::baseKnown` stays false — `ConfigStore::SetBase`
has no production caller; documented in `windows-sdm-s35.md` §«found» 3).
So **until the next 15-minute boundary a new (or re-scoped) rule has no
figure at all — quality `none`, never refused, never watched**; from the next
bucket on it reads «at-least» (the creation bucket stays out). The S3.5 note
called this «at least for that window»; the real effect is stronger: up to
15 min with no enforcement for a newly created rule. The old harness created
each rule seconds before its sample (and the «exact» phase created its
CUSTOM rules after their window had begun), so every figure stayed 0/none.
The fix of the harness: every rule is created before a bucket boundary; the
samples run after it. The production behaviour is unchanged and stays a
documented limitation (fix = read `BucketBytes` at creation under the
service lock and call `SetBase`; not done: a base read at a flush cannot
exclude ETW events time-stamped before `countFrom` that arrive after it
(~0.1–0.6 s on the runner), so an «exact» claim would need per-event cut-off
bookkeeping — a semantic change for a separate decision).

### 9.3 CapWatch vs rule window (finding 3, fixed)

Before a CUSTOM window starts — and between a rule's creation and the next
flush — the rule reads «exact 0» with no source. The watch took that as
headroom = cap and counted the app's bytes, which the rule does not count;
each hit flushed early again (≤ 1/s, cost only, no wrong block).
Fix (`sdm_controller.cpp`): a figure with `source == "none"` is not watched.
Rule semantics untouched (the watch only times the record).
Host test `TestCapWatchFollowsCountedWindow` (real UsageStore).

### 9.4 Stage times on the Runner (E2E, real ETW, 8ccfe99)

Runs: push **51763133328** (e2e job 160022790589) and PR **51763139020**
(e2e job 160022809328), GitHub `windows-latest`, admin. 28 samples per run
(7 scenarios × 4 repetitions: fast near / far cap, 2 Mbit/s paced, 4
connections, bursts, CPU load, and the «exact» CUSTOM-window phase), all 28
valid, all 28 with the complete chain and the record taken by a cap-watch
early flush. Time 0 = the moment the app's **own byte count** crossed the cap
(no estimate, no connect time). One clock on both sides
(`GetSystemTimePreciseAsFileTime`). Runs kept apart, never pooled:

| ms after the crossing | push: mean / p95 / min / max | PR: mean / p95 / min / max |
|---|---|---|
| first ETW event after the crossing | 36.9 / 180.5 / −126.9 / 250.4 | 39.2 / 180.2 / −127.1 / 225.4 |
| cap watch hit seen by the consumer | 432.3 / 832.5 / 142.1 / 969.0 | 451.2 / 926.3 / 102.8 / 958.5 |
| record (early flush) | 432.4 / 831.5 / 142.1 / 969.0 | 451.4 / 927.3 / 102.8 / 959.5 |
| plan built (blocking) | 432.5 / 831.5 / 142.1 / 969.0 | 451.5 / 927.3 / 102.8 / 959.5 |
| plan seen by the harness poll (10 ms) | 448.2 / 846.5 / 157.1 / 984.0 | 468.2 / 975.3 / 104.8 / 1015.5 |
| first refusal answered to the app | 468.4 / 870.1 / 179.0 / 986.0 | 497.7 / 1065.3 / 190.4 / 1076.9 |

Segments (push / PR, mean · p95): ETW event → consumer 395.3 · 726.0 /
412.0 · 927.0 (ETW batch delivery — the dominant term); consumer → record
0.1 · 1.0 / 0.2 · 1.0; record → plan built 0.1 · 1.0 / 0.1 · 1.0; plan
seen → refusal 20.2 · 75.8 / 29.5 · 101.6 (bounded below by the probe's
20 ms spacing — an upper bound of the hook's own time). Negative «ETW event»
values (≈ −127 ms in the paced 2 Mbit/s samples and one 4-connection sample,
within −1 ms elsewhere) mean the first event at or after the crossing was
stamped before the app's read of the crossing byte returned; not analysed
further.

Recorded overshoot at the block (recorded use − cap): push mean 3.2 / p95
14.0 / max 19.5 MiB; PR 3.0 / 8.0 / 14.1 MiB. App total − cap (the downloads
were not stopped: D6 off, open connections keep running): 9.7 / 36.0 / 36.0
MiB in both runs (the 4-connection 40 MiB download dominates the max).

E17 «precise» status: stage timestamps **measured** (n = 28 per run, above).
The probe E17 series (n = 14, §6) stays an upper bound.

### 9.5 «Refusal holds» — root cause and fix (run 51753111097, be7c233)

The only failing check on be7c233 was `E2E-refusal-holds`: in 24 of 28
samples (push run 51753111097) the probe saw **5–6 requests allowed after
the first refusal was answered**, while the front's quota counter showed
exactly 6 refusals; the 4 `cpu_load` samples had 0 allowed and 20–25
refusals. Not a harness artefact and not a plan flip: the plan stayed
blocking. Root cause in production code, `flow_owner_windows.cpp`
`StrictPid`: on a miss the owner table was re-read **only if the cached
snapshot was ≥ 40 ms old** (`kTableTtlMs`). A socket opened less than 40 ms
after the last read was not in the snapshot → owner «unknown» →
`SdmFrontQuota` fails open (correct for a true unknown) → **allowed**. An app
opening a connection every ~20 ms got about every other request through a
reached cap; under CPU load the attempts were slower than 40 ms apart, so
every one was refused — exactly the pattern observed.

Fix (e6f7a15): `FlowOwnerPathStrict` first answers from the cached tables
(the cheap pass, TTL unchanged); when that finds no owner it asks again in a
«fresh» pass that re-reads a table unless a read of it **began at or after
the moment the question was asked** (`StrictRereadOnMiss`, pure, host-tested
in `owner_match_test`). The socket asked about already existed at that moment
(the front accepted it, the TUN saw its packet), so a newer snapshot holds it;
concurrent askers coalesce on the mutex. A true unknown stays unknown and is
never refused (fail-open unchanged); the routing lookup is untouched. Cost:
§6 (miss 106–173 µs, hit unchanged).

Result on 8ccfe99: `E2E-refusal-holds` PASS in both runs (0 of 28 samples
with an attempt allowed after the first refusal answer), 11–12 refusals per
sample (17–25 under CPU load), `owner_unknown` delta 0 in all 56 samples (the
harness now prints it per sample).

### 9.6 Persistence on a kill — what is lost, measured (8ccfe99)

The harness runs a child engine, downloads 5 MiB with a test app, then kills
(TerminateProcess) or stops it and loads the store in a new engine. The
child reports its store (`mem`, flushed) and its meter's attributed bytes
(`metered`, all apps — runner background traffic can only make it larger, so
«metered but unflushed» is an upper bound and «never received» a lower one).
Truth = the app's own count, 5,243,264 bytes in every run. Push / PR:

| variant | wait after download | metered | in store (mem) | persisted | metered, unflushed | never received | lost |
|---|---|---|---|---|---|---|---|
| kill before any flush | 3 s | 5,248,744 / 5,259,126 | 0 / 0 | 0 / 0 | 5,248,744 / 5,259,126 | 0 / 0 | 100 % |
| kill, flushed, no cap watched (save every 300 s) | 20 s | 5,289,702 / 5,279,808 | 5,243,264 | 0 / 0 | 46,438 / 36,544 | 0 / 0 | 100 % |
| kill, cap watched (save ≥ every 30 s) | 50 s | 5,323,638 / 5,330,132 | 5,243,264 | 5,243,264 | 80,374 / 86,868 | 0 / 0 | 0 % |
| controlled stop (final flush + save) | 3 s | 5,243,264 / 5,247,067 | 0 / 0 | 5,243,264 | (flushed by the stop) | 0 / 0 | 0 % |

Every variant now has to show its loss with real non-zero figures (a run
that recorded nothing fails): «kill before any flush» needs ≥ 90 % of the
truth in the meter and nothing in the store or on disk; «no cap watched»
needs the store to hold it and the disk not; «cap watched» and «stop» need
≥ 90 % persisted. So the 30 s save bound of §4 covers **recorded** use only:
on a kill, unflushed meter bytes (up to one flush interval, 15 s far from a
cap) are lost whatever the save interval; on this runner ETW delivered every
byte of these downloads (never received = 0).

### 9.7 CUSTOM window starting mid-bucket (step 2: analysed, no change needed)

Concern: a CUSTOM window that starts inside a 15-min bucket — the store
leaves that leading part-bucket out (at-least); would the cap watch count its
bytes and flush early again and again? Analysis of `UsageStore::Query`: the
leading part-bucket is always the **first** bucket of the counted window, so
while «now» is in it the rule has no counted bucket and its figure is
`none` (no coverage) — and since 5b3074f a figure without a source is never
watched. From the boundary on the figure is «at-least» and the headroom is
cap − that figure; the watch counts only bytes after the last record, which
all fall in counted buckets. Host test `TestCapWatchCustomMidBucket` (real
store): 12 MB recorded inside the part-bucket (over a 10 MB cap) → not
watched and not refused at any of 7 passes; after the boundary headroom = 7
MB (10 − 3 counted, the 12 MB stay out), refused only when the counted
figure reaches the cap, quality stays at-least. Residual (documented, not
changed): ETW events stamped in the part-bucket but delivered after the first
post-boundary record are counted by the watch and not by the rule — at most
one extra early flush (the watch restarts at every record), never a wrong or
early block (D3).

### 9.8 D3 and quality (unchanged boundaries, checked end-to-end)

`E2E-d3-no-refuse-before-record` PASS in both runs: every sample allowed
before usage (28/28), recorded figure ≥ cap at the block (28/28), no refusal
answered before the blocking plan (0). The watch only advances the flush:
host tests `TestCapHeadroom` («watching is not blocking»),
`TestCapHeadroomRules`, `TestCapWatchFollowsCountedWindow`,
`TestCapWatchCustomMidBucket`; quality kept 28/28 (exact for the covered
CUSTOM window, at-least for DAILY; never upgraded).

### 9.9 CPU and memory (Runner, cycle-counted)

CPU of the harness process (engine + idle harness) by
`QueryProcessCycleTime`, converted with a measured cycle rate (not
`GetProcessTimes`' 15.6 ms tick). Three rounds per case, 10 MiB download
(8 × 20 MiB for «8 conn»), cpu ms per round, push | PR:

| case | push | PR |
|---|---|---|
| nothing watched | 3.4, 1.8, 1.6 | 3.8, 1.7, 1.6 |
| 1 app watched | 2.4, 2.9, 2.5 | 3.3, 4.3, 3.9 |
| 50 apps watched | 1.9, 1.9, 3.6 | 2.0, 1.7, 5.5 |
| 1 app watched, 8 connections, 160 MiB | 8.3, 10.9, 6.6 | 14.9, 14.2, 8.4 |
| near cap (1 early flush + planner pass) | 12.3 | 14.5 |

Rounds overlap between cases: no watch cost is separable from runner noise at
this size. Peak working set of the harness (engine included): 18,132 KB
push / 18,300 KB PR. Wake stress (15 rounds, 5 s hammer): 0 missed wakes,
wake → early flush mean 3.5 / 7.0 ms, max 14 / 16 ms.

### 9.10 Results (8ccfe99; Runner unless stated)

| check | push 51763133328 | PR 51763139020 |
|---|---|---|
| E2E-chain (ETW → … → front refuse) | PASS 28/28 | PASS 28/28 |
| E2E-early-flush | PASS 28/28 | PASS 28/28 |
| E2E-d3-no-refuse-before-record | PASS | PASS |
| E2E-quality-kept | PASS 28/28 | PASS 28/28 |
| E2E-refusal-holds | PASS (0) | PASS (0) |
| E2E-out-of-scope-unaffected | PASS | PASS |
| E2E-watch-follows-config | PASS | PASS |
| E2E-toggle-restart | PASS | PASS |
| E2E-persist-kill-unflushed / -unwatched / -watched / -stop | PASS ×4 | PASS ×4 |
| E2E-wake-stress | PASS | PASS |
| E2E-d5d6-locked, E2E-front-reachable, E2E-cleanup | PASS | PASS |
| probe E17 | PASS (3030 ms) | PASS (2191 ms) |
| SUMMARY | failed=0 | failed=0 |
| other jobs (Flutter suite + ping_readout ×5, MSVC /W4 /WX, analyze/contract, ASan/UBSan/TSan, probe, desktop build) | success | success |
| Host in CI (job «S1..S3.6 suites»): `sdm_controller_test` 288/0 (ASan/UBSan and TSan builds), `owner_match_test` 29/0 | PASS | PASS |
| Hardware | **NOT TESTED** | |
