# Windows Smart Data Manager — S3.6: integration & field validation

Stage S3.6 (2026-12-24). No new feature: the layers SDM Controller → engine
(desktop_engine) → MethodChannel (windows/runner/engine_channel_windows.cpp)
→ `SdmWinClient` → «Limits» view were audited against each other, the races
and contract gaps found were fixed, the overshoot past a cap was measured and
reduced, and everything that can run off Windows was run.

**Where each result comes from (never mixed):**
* **Host** = aarch64 Linux, zig 0.13 (clang 18) with UBSan, TSan for the
  controller; Flutter 3.47.9 (linux-arm64) for analyze / tests.
* **Cross** = compile-only for `x86_64-windows-gnu` (clang 18 + mingw-w64
  headers), `-Wall -Wextra -Werror` (+`-Wconversion -Wshadow` on SDM files).
* **Windows runner** (GitHub Actions) = NOT RUN (no GitHub access in this
  stage; `.github/workflows/windows-sdm-s36.yml` is ready).
* **Real hardware** = NOT TESTED.

Enforcement stays **OFF** by default; D5 / D6 stay **OFF** (and can no
longer be switched on from the UI); D7 out of scope; no WFP for quotas, no
persistent / BOOTTIME filter, Kill Switch unchanged, no system-wide block.

## 1. Repository

`feature/windows-parity`; remote head verified read-only
(`git ls-remote`, public repo) = `2aee25f`, an ancestor of the local head;
the stale tracking ref (`de2afd0`) was fast-forwarded by a fetch. Base branch
`ci-bootstrap/v4.4` has moved (`ffd3090`, PR #38); a PR will need the base
merged in (not done: needs CI).

## 2. Channel contract (after S3.6)

| method | thread | answer |
|---|---|---|
| `sdmQuotaState` | platform | state JSON; `{"ready":false}` when the service is not running |
| `sdmOverview` {period, weekStart, days} | worker | insights JSON / `{"running":false}` |
| `sdmQuotaHistory` {app, limit} | platform | JSON list (newest first) |
| `sdmUpsertRule` {id, app, limit, period, net, cost, action, enabled, thresholds, startDay?, weekStart?, customFrom?, customTo?} | worker | new state, or `{"error":reason}` |
| `sdmRuleOp` {op: delete/enable/pause/cancelGrant, id, value} | worker | new state / error |
| `sdmGrant` {id, kind, bytes} | worker | new state / error |
| `sdmSetExempt` {apps} | worker | new state / error |
| `sdmSetSwitches` {enforce?, atLeastMayBlock?, holdVerified?, ipv6Owner?, endOpenFlows?} | worker | new state / error; a switch not sent is **kept** |

Reasons: `not-running`, `unsupported`, `id`, `app`, `limit`, `period`, `net`,
`cost`, `action`, `op`, `no-such-rule`, `no-such-grant`, `grant-refused`,
`protected-app`, `duplicate-scope`, … (sdm_config). `state.generation` grows
with every planner pass of the process; the UI never replaces a newer state
with an older one. The Dart client turns every failure into
`SdmChannelError(code)`: the engine reason, `channel`, `no-handler`,
`bad-answer` (empty / not JSON / wrong shape). A change answered with
`{"ready":false}` is a failure (`not-running`).

### Found and fixed
1. **Success shown without the engine's result.** `sdmSetExempt` /
   `sdmSetSwitches` returned `void`; with the service stopped, every change
   answered `{"ready":false}` and the client treated it as success.
2. **Partial `sdmSetSwitches` reset other switches** to the channel's
   defaults (`enforce=false`, `ipv6Owner=false`, …).
3. **Error JSON not escaped**; reasons collapsed to `refused`.
4. **Change vs SdmStop race:** a change checked "active" and then mutated the
   controller; a stop in between saved first, so the change was lost — or a
   change landed on a stopped controller. Now `SdmMutate` checks, applies,
   plans and answers under `g_sdm_mutex`.
5. **Use-after-free at SdmStop:** the ledger tap (and TUN/proxy session
   start/end) loaded `g_sdm_live` and called into the service; SdmStop could
   destroy it in between. Now every such use is counted in flight and SdmStop
   drains the count after clearing the pointer (seq_cst on both sides).
6. **Re-Init kept the previous plan:** after SdmStop+SdmStart in one process
   the old snapshot / `anyRefuse` survived until the first new cycle.
   `Controller::Init` now clears them.
7. **`near` is a `<windows.h>` macro** — would have broken the build
   (found by the cross-compile).
8. **UI:** «Enforcement on» shown from the switch alone; a channel error left
   an endless spinner; a label-lookup failure hid the whole page; a raw error
   code in the snack bar; SwitchListTile on a coloured card (debug assertion).

## 3. Enforcement paths (review)

* **TUN:** quota REJECT before the routing decision; strict owner (exactly
  one process; LISTEN / PID 0 / shared port = unknown); unknown or ambiguous
  owner → allowed (`ownerUnknown` counted, now shown in the UI); own /
  critical apps re-checked in `Refuse`; with no routing policy the callback is
  installed only when enforcement is on and an enabled BLOCK rule exists;
  enforcement OFF mid-session lifts at once (`Republish`); ON mid-session
  without the hook = «reconnect» (UI says so).
* **System Proxy:** refused in `FrontDial` before routing / dial; the IPv4
  loopback client only (`[::1]` clients are not checked — documented);
  open requests continue; proxy-unaware apps reported `proxy-unaware`, never
  covered; VPN off ⇒ the front is down, nothing is enforced.
* **Degraded / lost store:** no new verdict on any path (f137ce8). Re-checked
  this stage end to end through the config file and a restart
  (`TestF137ce8ThroughRestart`, 4 paths).
* **IPv6 / dual-stack (D5):** unchanged, OFF; v4-mapped rows of dual-stack
  sockets are matched exactly. NOT TESTED on Windows (`curl -6`, adapters).
* **Open flows (D6):** unchanged, OFF; owner-certain only.

## 4. Adaptive flush (measured)

The planner was woken on its own 5 s timer and the service flushed every
15 s. Now: 15 s normally; **5 s while `Controller::NearCap()`** (enforcement
on, an enabled BLOCK rule below its cap with a measured figure ≥ 80 %, a
forecast within 2 min, or a last measured growth that reaches the cap within
3 more figures); the service wakes the planner after each flush. Only the
measuring cadence changes — **nothing is blocked before the measured figure
reaches the cap (D3)**.

Host simulation (`desktop_shared/tests/sdm_flush_sim.cpp`, the real
controller; 40 random phases per row; ETW delivery delay 1 s):

| rate / cap | S3.5 overshoot avg / max (s to block) | S3.6 avg / max (s) |
|---|---|---|
| 1 Mbit/s, 100 MB | 1.3 / 2.3 MB (10.7 / 19.4) | 0.4 / 0.7 MB (3.6 / 5.8) |
| 10 Mbit/s, 1 GB | 12.0 / 23.7 MB (10.1 / 19.9) | 3.9 / 6.9 MB (3.3 / 5.8) |
| 100 Mbit/s, 100 MB | 133 / 236 MB (11.2 / 19.8) | 57 / 113 MB (4.8 / 9.5) |
| 100 Mbit/s, 1 GB | 119 / 229 MB (9.9 / 19.2) | 50 / 70 MB (4.2 / 5.9) |
| 1 Gbit/s, 100 MB | 1248 / 2313 MB (10.5 / 19.4) | 939 / 1800 MB (7.9 / 15.1) |
| 1 Gbit/s, 1 GB | 1172 / 2205 MB (9.8 / 18.5) | 532 / 1085 MB (4.5 / 9.1) |

Cost: planner full passes 240/h far from a cap (unchanged), 720/h while near
one. Host heavy bench: one pass 83.8 ms (300 apps / 123,840 buckets / 100
BLOCK rules) ⇒ ≈ 0.56 % of a core normally, ≈ 1.7 % only while a rule is
near its cap; with a few rules both are negligible. A cap smaller than what
the app moves in one interval (1 Gbit/s vs 100 MB) still overshoots by up to
one interval: inherent to measuring-then-blocking without prediction.
Windows-side numbers (ETW CPU at 5 s, network-profile change, many apps):
NOT TESTED.

## 5. Tests this stage

* Host UBSan, all PASS — 11 suites, **854 checks**: sdm_model 161,
  usage_store 68, sdm_s2 84, traffic_ledger 41, sdm_policy 62, sdm_direct 33,
  sdm_config 58, sdm_insights 25, **sdm_controller 187 (+105)**,
  owner_match 24, route_policy 111.
* Host TSan: sdm_controller 187 PASS, 0 reports. ASan: NOT TESTED (no
  runtime in this toolchain; in the CI host job).
* Flutter (host): `flutter analyze` (whole repo) — no issues;
  `test/sdm_win_channel_contract_test.dart` 21 + `test/sdm_win_quota_view_test.dart` 7 = **28 PASS**.
* Cross `x86_64-windows-gnu -Werror` — PASS: sdm_controller, sdm_policy,
  sdm_config, owner_match, flow_owner_windows, sdm_windows, windows_net,
  desktop_engine, **engine_channel_windows.cpp** (the first compile of its S3.5/S3.6 SDM code, with
  the Flutter 3.47.9 C++ client-wrapper headers), sdm_controller_bench,
  sdm_owner_bench_win.
* NOT RUN (no CI): MSVC /W4 /WX, `flutter build windows`, probes E1–E12
  (incl. E2 / E11), the Windows-runner heavy bench and owner bench.
* NOT TESTED: every real-hardware scenario (`windows-sdm-s3.md` §10 and
  `windows-sdm-s35.md` §8), plus: adaptive flush with real ETW; the stop
  drain under load; `[::1]` clients.

## 6. Selective enablement

Not prepared beyond what exists: the brief asks for it only after the tests
pass, and the Windows runner / hardware tests did not run. Today a user can
opt in globally (switch, default OFF) and limits name one app each; a
per-app allow-list for a staged roll-out is the recommended next step once
CI and the §8 manual plan are green.
