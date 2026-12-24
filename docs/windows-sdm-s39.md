# Windows Smart Data Manager — S3.9: quota accuracy (overshoot)

Status: S3.9 builds on S3.8 (`docs/windows-sdm-s38.md`, still the full
description of how SDM works). This file covers what S3.9 found and changed.
Every number below says where it comes from: **sim/Host**, **sim/Runner**
(GitHub windows-latest), **real ETW on the Runner** (probe), or **hardware**.
There is **no hardware result** for S3.9 (or S3.7, see §7).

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
  while a cap is watched (crash loses ≤ 30 s). The span is a gap ⇒ «at least».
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
Same benches on the PR head 55f4dea (another runner instance): 142.7 ms /
75.3 ns / 2.5 ns / 23.3 MB / cold 549 µs — runner-to-runner variance; the
bench code paths are unchanged by S3.9.

**Real ETW on the Runner — probe E17 (PR head 55f4dea, n = 1): PASS.** Timed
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
template and procedure: `docs/sdm-hardware-test-template.md`. Hardware =
**NOT TESTED**.

## 8. Boundaries (unchanged)

Enforcement default off; scope empty; per-app opt-in; protected apps; SDM
independent of routing rules; unknown / ambiguous owner never blocks;
at-least / none never upgraded; D3 (no predictive blocking); D5 / D6 off and
engine-locked; D7 out; no new WFP / persistent / BOOTTIME filters; Kill
Switch, System Proxy, TUN and Android untouched; no system-wide blocking.
