# Windows Smart Data Manager — S3.8: production closure (2026-12-24)

This is the **current** description of the Windows quota feature (SDM). The
stage documents before it (`windows-sdm-s3.md`, `windows-sdm-s35.md`,
`windows-sdm-s36.md`) are the historical record of how it was built; where
they disagree with this file, this file and the code win.

Environments are never mixed in this file: **Host** = aarch64 Linux, zig
0.13 (clang 18) with UBSan / TSan; **Cross** = compile-only for
`x86_64-windows-gnu` (`-Werror`); **Windows runner** = GitHub Actions
`windows-latest` (a cloud VM, not a laptop); **real hardware** = a user's
Windows machine.

**Real-hardware evidence (stage S3.7):** no S3.7 report, log, artifact or
commit exists in this repository. The project owner stated that the S3.7
field tests were successful; S3.8 proceeds on that statement. Every
"real hardware" figure below is therefore **not present** — nothing is
inferred or estimated in its place.

## 0. Stages S0 … S3.8 (where each is recorded)

| Stage | What | Record |
|---|---|---|
| S0 | ETW feasibility probe (per-process bytes, cost) | `desktop_shared/tests/sdm_s0/`, `.github/workflows/windows-sdm-s0.yml` |
| S1 | pure quota model + usage store (quality: exact / at least / none) | `sdm_model.h`, `usage_store.h`, `windows-sdm.yml` |
| S2 / S2.5 | measuring service (ETW + ledger fallback, network, time zone) | `sdm_windows.h`, `windows-sdm-s2.yml`, probe E1…E16 |
| S3 | planner, configuration, insights, design decisions D1–D7 | `windows-sdm-s3.md` |
| S3.5 | wiring into TUN / System Proxy, controller, channel, UI | `windows-sdm-s35.md` |
| S3.6 | integration + first Windows-runner CI | `windows-sdm-s36.md` |
| S3.7 | real-hardware / field tests | **no record in this repository** (owner statement: successful) |
| S3.8 | production closure (this file) | this file |

## 1. How it works

```
ETW (per-app bytes) ─┐
TUN / proxy ledger ──┼─► usage_store (15-min buckets, quality per bucket)
                     │        │
                     │        ▼
config (rules, grants, ── Controller.RunCycle (planner thread, ≤ every 5 s)
scope, exemptions,          Evaluate (S1) ► MakePlan (S3) ► immutable Snapshot
switches)                                                     │
                                                              ▼
              new TUN flow  ── RouteTunFlow ── Refuse(owner) ◄─┤ (lock-free)
              proxy request ── SdmFrontQuota ─ Refuse(owner) ◄─┘
```

* Measuring runs for the whole life of the app. A closed AETHONE is a
  coverage **gap**, never zero.
* Figures are flushed every **15 s**, and every **5 s** while an enforced,
  scoped BLOCK limit is near its cap (≥ 80 %, < 2 min to the cap, or ≤ 3
  more flushes at the measured pace). Only the measuring cadence changes:
  nothing is ever blocked on a forecast (D3).
* A decision is made per **new** connection (TUN route callback, before
  routing) or per **new** request (System Proxy front, before the dial).
  Open connections continue (D6 is off).
* The owner of a connection is found with a strict lookup in the Windows
  owner tables (IPv4 and the v4-mapped rows of dual-stack sockets).
  **Unknown or ambiguous owner ⇒ the connection is let through** (fail-open)
  and counted in `ownerUnknown`.

## 2. When, and on which app, AETHONE blocks

All of these must hold. If any does not, the limit only warns
(«would block») and the card says which one:

1. The limit's action is **Block** and the limit is enabled, not paused,
   not released by a grant, and its period has not ended.
2. **Blocking is switched on** ("Block apps over their limit", D1).
   Default: **off**.
3. **The app is in the enforcement scope** — the user turned on «Allow
   AETHONE to block this app» on that app's Block limit (S3.8). Default:
   **no app**. Nothing enters the scope because it is installed, detected,
   routed or tunneled: only the user's own switch. The scope is separate
   from routing rules / app tunneling and changing it changes nothing else
   (no rule, counting, grant or exemption).
4. The measured figure has **reached** the limit with quality **exact**, or
   **at least** while «Block on an at-least figure» (D3) is on. A figure
   with quality **none** never blocks (warn-only). A verified overage may
   be **held** while measuring is interrupted (D2, default on) until the
   period ends, the rule changes or the user releases it.
5. The app is not protected: AETHONE's own executables, the Windows-critical
   list and the user's exemptions are never blocked, even in scope (the
   engine refuses to put AETHONE / Windows components in the scope at all:
   `protected-app`).
6. AETHONE is connected: **TUN** with the quota hook installed (installed
   only when 2 + 3 hold for an enabled Block limit; after turning it on in
   a running TUN session the UI says «reconnect»), or **System Proxy**
   (only apps that use the system proxy).
7. The current network matches the limit's network / metered scope; an
   unknown network does not block.

There is **no system-wide block**: VPN off ⇒ nothing is enforced; an app
without a Block limit in scope is never refused; unknown owners pass.

## 3. Data quality — what the figures mean

| Quality | Meaning shown to the user | Alerts | Blocks |
|---|---|---|---|
| exact | every byte of the counted window was seen | yes | yes |
| at least | part of the traffic was missed (AETHONE closed, measuring stopped, ETW events lost, ledger fallback, unknown network): the real use is **this or more** | yes | only with D3 on (default on): a lower bound can make a block late, never early |
| none | not measured | never (warn «not measured») | never |

Quality is never upgraded on the way to the UI (store → evaluator →
planner → channel → Dart client → view). Measuring states in the status
strip: *complete*, *partial («at least»)*, *interrupted (gap)*,
*history lost (no new blocks)*.

## 4. Overshoot — how far past a limit an app can go

A limit is checked on **measured** figures, so an app can pass its limit by
what it downloads before the next flush is planned. Flush simulation (the
real controller, synthetic constant-rate traffic, random phase of flush and
planner; numbers are **simulated, not measured on hardware**). Windows
runner, S3.8 final head (the ubuntu CI host prints the same table; the local
aarch64 host differs by a few % in the 1 Gbit/s rows):

| Rate | Cap | Overshoot avg / max | Time to block avg / max |
|---|---|---|---|
| 1 Mbit/s | 100 MB | 0.4 / 0.7 MB | 3.5 / 5.6 s |
| 10 Mbit/s | 100 MB | 4.6 / 6.9 MB | 3.9 / 5.8 s |
| 100 Mbit/s | 100 MB | 51.9 / 104.9 MB | 4.4 / 8.8 s |
| 100 Mbit/s | 1 GB | 40.9 / 70.3 MB | 3.4 / 5.9 s |
| 1 Gbit/s | 100 MB | 906.6 / 1609.3 MB | 7.6 / 13.5 s |
| 1 Gbit/s | 1 GB | 529.3 / 1084.8 MB | 4.4 / 9.1 s |

So **no exact cap is claimed**: at very high speed with a small cap the
overshoot can be several times the cap. The UI says this next to Block
limits («checked about every 15 s, every 5 s near the cap; an app can pass
its limit by what it downloads in that time — never blocked on a guess»).
Open connections continue after a block (D6 off), which adds to the
overshoot of a single long download.

## 5. Coverage and what is not supported

* **IPv6 flows on TUN are never refused** (D5 off): coverage is shown as
  *partial*. Dual-stack sockets doing IPv4 are covered (v4-mapped rows).
* **System Proxy:** only proxy-aware apps reach the front; a proxy-unaware
  app (seen going direct by ETW) is shown *partial · proxy-unaware* and is
  never reported as covered. Open requests continue.
* **`[::1]` clients:** the System Proxy front listens on an IPv4 socket
  bound to `127.0.0.1` only and the OS proxy names `127.0.0.1`, so no
  client can reach it over `[::1]`; a dual-stack client appears as a
  v4-mapped row, which the strict lookup reads. Guarded by a contract test
  (if the front ever listens on IPv6, the test fails).
* **Open connections** of a blocked app are not ended (D6 off).
* **Whole-network budgets** (D7): out of scope; any future version is
  warning-only.
* **Windows Filtering Platform / persistent / BOOTTIME filters:** not used
  by SDM. A crash leaves nothing in the OS. The Kill Switch is unchanged.
* **Proxy-unaware apps, other VPNs, traffic outside AETHONE:** cannot be
  blocked by SDM; they are measured (ETW) and warned about only.

## 6. Switches and defaults

| Switch | Default | Notes |
|---|---|---|
| Block apps over their limit (D1, `enforce`) | **off** | master switch |
| Enforcement scope (per app, S3.8) | **empty** | user's explicit per-app choice |
| Block on an «at least» figure (D3) | on | sound: real use ≥ figure ≥ limit |
| Keep a verified block while measuring is interrupted (D2) | on | ends with the period / rule change / release |
| IPv6 per-app decisions (D5, `ipv6Owner`) | **off — not approved** | `sdmSetSwitches` refuses `ipv6Owner=true` (`d5-not-approved`); a config with it on is switched off at start |
| End open connections (D6, `endOpenFlows`) | **off — not approved** | refused (`d6-not-approved`); cleared at start |

D5 / D6 are gated in code by `kD5Approved` / `kD6Approved` (`sdm_config.h`,
both `false`). Turning either on needs an owner decision **and** a build
change **and** field evidence (`curl -6` / dual-stack refusals on a real
machine for D5; ending a running download without touching other apps for
D6). No document in this repository is an instruction to switch them on.

## 7. When the service stops or measuring breaks

* **AETHONE closed / crashed:** nothing stays in the OS (no WFP). On start
  the configuration and held verdicts are loaded and the first plan is
  published **before** the first flow is decided; the closed time is a
  coverage gap («at least»).
* **SdmStop:** hooks are switched off first, in-flight users of the
  service are drained, the planner is joined, the configuration saved. A
  change that arrives during a stop is refused (`not-running`) and nothing
  is shown as done. A hook still inside `Refuse()` during a re-Init reads
  only the published snapshot (S3.8 race fix).
* **ETW stopped / access denied (standard user):** no admin prompt; the
  service falls back to the TUN ledger (quality «at least») and says so.
  Nothing new is verified on a degraded store.
* **Corrupt configuration file:** set aside (never deleted), the store
  starts empty — no rule, nothing blocks — and the UI says the settings
  were lost.
* **Network change:** the network is re-published at once; a
  network-scoped limit applies to the next connection.

## 8. Engineering changes in S3.8

| Change | Why | Evidence |
|---|---|---|
| Enforcement scope (config `E` lines, `SetScope`, `PlanInput::enforceScope`, `sdmSetScope`, per-card switch) | blocking must be an explicit per-app opt-in (brief §3); previously one global switch enabled blocking for every app with a Block limit | sdm_policy +11, sdm_config +13, sdm_controller +41 checks; 6 Dart tests |
| D5 / D6 approval gate in the engine | UI-only locking could be bypassed by the channel or by an old config | sdm_config / controller checks; contract test |
| `Refuse()` reads own / critical / scope from the snapshot | TSan: 7 data races between a hook thread and a re-Init on the S3.6 code; 0 after | `TestReinitWhileHooksRun` (TSan) |
| Limit dialog owns its controllers | «TextEditingController used after being disposed» when the dialog closed (S3.5/S3.6 bug) | widget test |
| UI wording: states / periods / history in words; «at least» and gaps explained; edit a limit; validation messages; release end | a normal user must not need ETW / TUN / PID | widget tests |
| `ping_readout_test` on the fake clock | real 40 ms timers raced the assertions under full-suite load (reproduced) | 37 expectations unchanged; mutation still caught |
| Owner lookup cost on the engine thread (assessed, unchanged) | cold table read 0.43–0.65 ms (Windows runner), at most once per 40 ms per table and only while some scoped app is refused | §9 |

## 9. Performance

| Metric | Host (aarch64) | Windows runner | Real hardware |
|---|---|---|---|
| Planner pass, 300 apps / 123,840 buckets / 100 rules | 79.9 ms | 109.3 ms | not present |
| Hook, nothing refused | 3.2 ns | 1.9 ns | not present |
| Hook, refusing (S3.8: + scope / protected lookups in the snapshot) | 54.0 ns | 60.5 ns | not present |
| Peak RSS of the bench process | 13.9 MB | 23.3 MB | not present |
| CPU at the 5 s near-cap cadence (heavy load) | 1.6 % of one core | 2.2 % of one core | not present |
| Owner lookup cold / warm hit / miss | — | 425 µs / 1.62 µs / 0.12 µs (S3.6: 649 / 2.19 / 0.20) | not present |

(Windows runner = MSVC `/O2`, `windows-latest`, S3.8 final head; one run —
the S3.6 runs ranged 100–126 ms per pass.)

**Owner lookup on the engine thread:** the strict lookup is reached only
when `AnyRefuse()` is true (enforcement on, a scoped app over its cap). A
miss re-reads an owner table at most once per 40 ms per table (TCP/UDP ×
v4/v6); an IPv4 flow consults the v4 table and the v4-mapped rows of the v6
table. Worst case during a burst of new connections while a block is
active: two 0.43–0.65 ms reads per 40 ms ≈ 2–3 % of the engine thread, on
the runner. No change was made: moving the read off the engine thread would add
a layer (and staleness) for a cost bounded by design; it is listed as a
risk to watch on real hardware.

## 10. Tests (S3.8)

Counts and links for the final head are in the PR description and the
stage report. Host (local, UBSan): 11 suites, 919 checks, 0 FAIL
(model 161, usage_store 68, s2 84, ledger 41, route_policy 111,
policy 73, direct 33, config 71, insights 25, controller 228,
owner_match 24); controller under TSan 228 PASS, 0 warnings. Cross
(`x86_64-windows-gnu -Werror`): sdm_controller, sdm_policy, sdm_config,
desktop_engine, engine_channel_windows — PASS. Flutter (local): analyze
clean on the changed files; SDM channel + view tests 36 PASS;
`ping_readout_test` 5/5 (4 under CPU load). The whole Flutter suite runs
in CI (`windows-sdm-s36.yml` job `flutter-full`, ubuntu): **2257 PASS /
0 FAIL / 1 SKIP** on `bbfd032` (push and pull_request runs), then
`ping_readout_test` five times in a row, PASS. Windows runner (`bbfd032`):
MSVC `/W4 /WX` 8 binaries — 683 checks PASS, 0 FAIL; desktop build PASS;
probe 15 PASS / 0 FAIL / 2 BLOCKED (E3 no IPv6 on the runner, E7 no loss
provokable) / 2 NOT TESTED (E6b, E9b).

## 11. Real-hardware validation plan (for a test machine — not usage instructions)

The plans in `windows-sdm-s3.md` §10, `windows-sdm-s35.md` §8 and
`windows-sdm-s36.md` §7 stay valid as **validation** plans with these
S3.8 changes: before any blocking test, switch blocking on **and** allow
the test app on its Block limit; D5 / D6 cases cannot be run in this build
(the switches are refused). Add: an app with a Block limit over its cap but
**not** allowed is never blocked (status: «no app is allowed to be blocked
yet»); removing an app from the scope lifts its block within one planner
pass; AETHONE / Windows components cannot be allowed (`protected-app`).
