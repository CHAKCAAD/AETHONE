# AETHONE — Core Lifecycle Phase 1

Branch `feature/core-lifecycle-phase1`, based on the exact integration SHA
`666b606ffa0b2e157c8956c19db57ebfbce3a197` (`integration/security-phase1.2-iape-1.0.7`,
verified equal to the remote ref before branching). Dates are Asia/Tehran.
Started 2026-12-16. No merge, cherry-pick, tag, release, version or package-ID
change; no UI change. The three independent fix branches
(`fix/revoke-lifecycle-cleanup` f29aa982, `fix/quick-connect-cold-start` 2926d4b4,
`fix/lyrebird-16kb-sigsegv` 25c56bb6) are NOT in this branch.

Status words: **PASS**, **FAIL**, **NOT TESTED**, **BLOCKED** only. Nothing in
this document claims "no leak" or production readiness. Physical-device
behavior is **NOT TESTED**.

---

## 1. Initial architecture and findings

### 1.1 Lifecycle owners (as found at 666b606f)

| Resource | Created by | Owner | Stopped by | Death detected by |
|---|---|---|---|---|
| Dart walk / session (`_walkGeneration`, `_intent`, `_iapeSession`) | `connect()`, IAPE failover, restart resync | `PlatformEngineAdapter` | `disconnect()`, terminal roads, a newer walk (generation bump) | — |
| In-process core job (FFI registry entry, SOCKS 1819/1820/1821 listeners, engine threads) | `core.coreStart` in the walk | adapter (`_jobId`; durable copy in `MainActivity.coreJobId`) | `_hardCleanup` (cancel → poll grace → free) | ticker `jobPoll` (`done`, `!ok`, throw) |
| Lantern sidecar process (port 1822) | walk (`lanternStart`) | adapter (`_lanternActive`) + `LanternSidecar` (Kotlin, `@Synchronized` start/stop, SIGTERM → wait 3 s → SIGKILL → wait 2 s) | `_stopLantern` (all cleanup roads), stale walk | ticker (`_lanternExitReason`) |
| VPN service + TUN fd + zeptun engine thread (JNI, pthread) | `startVpn` → `AethoneVpnService.onStartCommand` | service instance (`EngineLifecycle` STARTING/RUNNING/STOP_FAILED…, `TunGuard` owns session + hold fds) | `requestStop` (Dart `stopVpn`), `onRevoke`, `onDestroy`, notification Disconnect, straggler gate | `onTunnelEvent down` to Dart |
| Protection hold TUN (kill switch / lockdown) | `holdInsteadOfStop` (RECONNECT always; FAILURE with kill switch/lockdown) | `HoldState` + `TunGuard` | user stop, revoke, terminal failure without kill switch, expiry timer (generation-tagged) | — |
| Core-hold FGS (proxy mode) | `startCoreHold` | `CoreHoldService` | `stopCoreHold` | — |
| Foreground notification (id 1) | service `startForegroundCompat` | service | `stopForeground(REMOVE)` / service death | — |
| Analytics / quota / Family Shield / hybrid routing live state | service start | service (`meteredLive`, `liveShield`, `liveScope`, `liveRoutingKey`) | service `teardown()` | — |
| Ticker, tick re-entrancy, Lantern watch | `_startTicker(gen)` | adapter, tagged with its walk generation | `_hardCleanup`, terminal roads | — |
| Env lease (SNI scanner gate) | walk | adapter (`_envLease`) | `_releaseEnvLeaseIfIdle` | — |
| Windows tor.exe / bypass relay / child cores | walk (desktop) | adapter | `_hardCleanup` | ticker |

### 1.2 Findings (root causes, from the code at 666b606f)

| # | Finding | Severity | Where |
|---|---|---|---|
| F1 | **Engine-death road was a separate, partial teardown.** `_onEngineDied` nulled `_jobId` without `jobCancel`/`jobFree` (native registry entry leaked on every death), never stopped the Lantern sidecar, never released the env lease, never ran tor/relay/child reap, did not close a manual IAPE session, did not bump the walk generation and was not registered as `_terminalTeardown`. | High | `platform_engine_adapter.dart` `_onEngineDied` |
| F2 | **`enginePollFailed` orphaned a possibly-live core.** When `jobPoll` threw, the job was declared dead and its id dropped: if the job was in fact alive its SOCKS listeners stayed bound with no id left to cancel. | High | same |
| F3 | **Engine death had no session identity.** Its awaits (`_clearCoreJob`, `stopVpn`, IAPE network wait) were not generation-checked: a death observed for session N could, after the user reconnected, null session N+1's `_jobId` (orphaning the NEW core), stop N+1's service and emit `failed` into N+1. The IAPE wait-cancel predicate only compared `_iapeSession` identity. | High | same |
| F4 | **Death vs user disconnect produced two terminal outcomes.** `_onEngineDied` checked `_disconnecting` only on entry; a disconnect arriving during its awaits emitted `disconnected` and then the death road emitted `failed` after it. | Medium | same |
| F5 | **`stopVpn` carried no session at the native boundary.** `requestStop` bumped the stop generation to the LATEST noted start and stopped whatever instance was live. A cleanup stop of session N that reached native after the start of N+1 was noted therefore stopped N+1 or made its start refuse itself as a straggler. Only Dart ordering prevented it. (Known follow-up from the revoke work.) | High (latent) | `AethoneVpnService.requestStop`, `MainActivity.stopVpn` |
| F6 | **`_hardCleanup` was not failure-isolated.** A `jobPoll` throwing during the cancel grace jumped to the outer catch and **skipped `jobFree`** (registry leak); any unexpected throw in an early step skipped every later release (durable job, sidecar, reap). | Medium | `_hardCleanup` |
| F7 | **Native `teardown()` was not failure-isolated.** A throw from the Family Shield / shield-list / analytics release skipped `tun.onEngineStopped(fd)` — the TUN descriptor close — and the widget reset. | Medium | `AethoneVpnService.teardown` |
| F8 | **Process recreation broke session numbering.** The Dart isolate restarts `_tunnelSession` at 0 while the process-wide native `liveSession` / `stopGeneration` keep their values; after a recreated isolate stopped the adopted session (stop generation = old N), its next start (session 1) was refused natively as a "stale tunnel start" until the process died. The adopted session's own events were also filtered out (stamp mismatch). | Medium | `_resyncAfterRestart`, `onStartCommand` straggler gate |
| F9 | Lifecycle diagnostics were free-text and not session-aware. | Low | — |

Verified as already correct at the base (kept, pinned by tests): revoke road
(`_onOwnershipLost`: generation bump, IAPE end, full stop, terminal teardown);
tunnel-lost road (`_onTunnelLostWhileConnected`, C1–C4); straggler start gate;
`TunGuard` idempotent close; `LanternSidecar` stop+join; hold generations.

### 1.3 Reproducible failure scenarios (deterministic in the test rig)

* **F1/F2** — connect, make the scripted core die (or make its poll throw), run one tick: before, no `jobCancel`/`jobFree`; with a throwing poll the listener stayed bound (tests R1, R2).
* **F3** — connect (gen g1), disconnect, connect again, deliver an engine-death report observed by g1: before, the new session lost its job id, its service was stopped and it failed (S1, P2).
* **F4** — slow failure stop (300 ms), kill the core, tick and disconnect concurrently: before, `failed` landed after `disconnected` (C1).
* **F5** — native: `noteStart(2)` then a `stopVpn(session=1)`: before, the live service is stopped / stop generation 2 refuses session 2 (CoreLifecycleRobolectricTest, StopGateTest s1).
* **F6** — `jobPoll` throws during the cancel grace: before, `jobFree` skipped (R2); `jobFree` throws: later steps still run (K1).
* **F8** — `vpnStatus` floor 7 after a recreation: next start must be stamped 8 (X1).

## 2. Root causes

1. Terminal roads grew independently (`_onEngineDied` predates the `_hardCleanup` consolidation); there was no single "end this session" primitive.
2. Session identity existed only as a Dart convention (`_tunnelSession` filter for inbound events, walk generation for Dart awaits) and was not part of the outbound native contract (`stopVpn`), nor re-established after process recreation.
3. Cleanup sequences used one try-block for several independent releases.

## 3. Lifecycle state-transition map

```
                       connect() [gen++ , intent new, stamp > floor]
   idle/disconnected ─────────────────────────────────────────────► connecting
        ▲   ▲                                                         │  │
        │   │ disconnect() [gen++; _hardCleanup('user', session)]     │  │ start fails / timeout
        │   └───────────────────────────────────────────────┐        │  ▼
        │                                                    │     failed ◄───────────────┐
        │                                     connected ◄────┴────────┘                    │
        │                                        │  │  │                                   │
        │   engine death (gen-checked) ──────────┘  │  └─ tunnel lost (down, current stamp)│
        │     Auto: failover walk (gen++) or ───────┼──► TERMINAL TEARDOWN (one per session)┤
        │     manual / declined ────────────────────┘     gen++; capture stamp S;           │
        │   ownership lost (revoke/consent) ─────────────► IAPE end; _hardCleanup(kind, S); │
        │                                                  report ONE failed after the      │
        │                                                  service stop unless superseded ──┘
        │                                                  registered as _terminalTeardown
        │                                                  (next connect awaits it)
        └── late/duplicate event of an older stamp / gen ──► ignored (logged ignored=stale)
```

Native per stop: `StopGate.decide(session, liveSession, stopGeneration)` →
`stale` (older than latest noted start: no-op, generation fences only the old
session) | `hold` (ProtectionPolicy: RECONNECT, or FAILURE with kill
switch/lockdown) | `applied` (stopFromUser + stopService). Every native
teardown runs its release steps through `CleanupRunner`.

## 4. Resource ownership table (after this phase)

| Resource | Owner | Release condition | Released by | Idempotent / failure-isolated |
|---|---|---|---|---|
| Core job + listeners | adapter `_jobId` (nulled before release; one releaser) | session end (any road) | `_hardCleanup`: cancel → poll grace (a throwing poll ends the wait) → **free always** | yes / yes |
| Durable job id | MainActivity companion | session end | `_hardCleanup` step `durable-job` | yes / yes |
| Lantern sidecar | adapter + `LanternSidecar` | session end, **now incl. engine death** | step `lantern` | yes / yes |
| Env lease | adapter | no job left | step `env-lease` | yes / yes |
| tor.exe / relay / child cores (Windows) | adapter | session end, **now incl. engine death** | steps `tor`, `bypass-relay`, `reap-child-cores` | yes / yes |
| VPN service / zeptun / TUN fd | service instance; **stop owned by session stamp** | stop of the live (or newer-than-noted) session; revoke; destroy | `requestStop` + `StopGate`; `teardown` via `CleanupRunner` (`tun` step always runs) | yes / yes |
| Protection hold | `HoldState` | user stop / revoke / terminal failure without kill switch | unchanged ProtectionPolicy | unchanged |
| Core-hold FGS (proxy) | CoreHoldService | session end, **now incl. engine death via `_hardCleanup`** | step `core-hold` | yes (no session stamp — see risks) |
| Ticker / Lantern watch | adapter, generation-tagged | terminal road / cleanup | cancelled in `_terminate` and `_hardCleanup` | yes |
| IAPE session | adapter `_iapeSession` | session end, **now incl. manual engine death** | `_iapeEndSession(unexpected: true)` | yes |
| Analytics / quota / Family Shield / hybrid live state | service | teardown | `CleanupRunner` steps | yes / yes |
| Foreground notification id 1 | service | applied stop / destroy | `stopFromUser` / service death | unchanged |

## 5. Design decisions and rejected alternatives

* **D1 — one terminal primitive (`_terminate`) for engine death**, modelled on the already-reviewed tunnel-lost and revoke roads (generation bump, IAPE end, `_hardCleanup`, `_terminalTeardown`). Rejected: patching the old `_onEngineDied` with the missing calls one by one (keeps two divergent teardowns).
* **D2 — `failed` is reported right after the service stop** (`afterServiceStop` hook), not after the 5 s core cancel grace: keeps the previous UI timing and the previous kill-switch ordering (FAILURE stop → hold decision → `_emitFail` → `vpnTerminalFailure` makes the hold indefinite). Rejected: emitting first (would reach `vpnTerminalFailure` before a hold exists) or after the full cleanup (UI stuck on "connected" up to 5 s).
* **D3 — session ownership enforced natively (`StopGate`)** with the session captured at the terminal decision point, not read when the stop is sent. Stale stops are no-ops but still fence the old session's straggler start. Rejected: a stop token / per-session Binder object (larger contract change for the same guarantee); making Dart serialization the only guard (not enforceable at the boundary).
* **D4 — backward-safe contract.** `stopVpn` gains an optional `session` key (absent or ≤ 0 = legacy behavior); it now returns a map (`outcome`) — Dart reads it with `invokeMethod<Object?>`. `vpnStatus` gains `sessionFloor` and `session`. Dart and Kotlin ship in one APK, so both halves always match in production; the legacy branch exists for safety only.
* **D5 — session floor for process recreation** instead of resetting native counters (resetting would re-open the straggler window the counters close).
* **D6 — failure isolation** with small step runners (`step()` in Dart, `CleanupRunner` in Kotlin) that record and log failures and never rethrow. Rejected: reordering steps (any order leaves something after a throwing step).
* **D7 — structured lifecycle log** (`aethone/lifecycle: session=… gen=… event=… source=… state=a->b cleanup=ok|partial(…) ignored=stale reason=…`, bounded 200-line ring in memory; native `lifecycle:` lines). No addresses, config or user data.
* Not changed (out of scope / no proven necessity): protocols, engines, UI, ProtectionPolicy, revoke road semantics, notification channels, version / package ID.

## 6. Implementation details

Commits (in order):
1. `c88bfa3d` fix(vpn): session-owned stopVpn at the native boundary + fail-safe service teardown — `net/StopGate.kt` (StopGate + CleanupRunner), `AethoneVpnService.requestStop/status/sessionFloor/teardown`, `MainActivity.stopVpn`.
2. `8a413166` fix(engine): engine death runs the single session-owned terminal teardown — `_onEngineDied(gen)`, `_terminate`, resilient `_hardCleanup(tunnelSession, afterServiceStop, source)`, `_stopArgs(session)`, stamps above `_nativeSessionFloor`, `_seedSessionFrom(vpnStatus)`, `_lifecycle` log, terminal roads capture the stamp, test seams.
3. `2e4bcca2` test(lifecycle): Dart suite + Kotlin JVM + Robolectric suites; model mirrors StopGate.
4. `900066e7` ci: pin the new suites (fail closed) in `native-ci.yml` and `android-debug.yml`.
5. (this document) docs.

## 7. Test cases and results

Local environment: aarch64 sandbox, Flutter 3.47.9, kotlinc 2.4.0 + JDK 17
against android.jar 36 (not Gradle/AGP; Robolectric runtime not available
locally — compiled only).

### 7.1 New Dart suite `test/core_lifecycle_phase1_test.dart` — 19/19 PASS (local)

| Brief requirement | Test(s) | Result |
|---|---|---|
| Old session stop after new session starts | S3 (stamps), R5, native suites | PASS |
| Old engine-death callback after reconnect | S1, P2 | PASS |
| Old revoke / down after new session connected | S2 | PASS |
| Old timeout/tick after a new session | K2, S1 | PASS |
| Duplicate session termination | S4 | PASS |
| Stop and engine death simultaneously | C1, C2 | PASS |
| Reconnect while cleanup is running | R5 | PASS |
| Startup fails while stop requested | C3 | PASS |
| Engine dies while connected / during startup / proxy | R1, R4, R3 | PASS |
| Poll fails with a possibly-live job | R2 | PASS |
| Listener ports released | R1, R2, R3, C1 | PASS (scripted loopback listener) |
| Cleanup continues if one release fails | K1 | PASS |
| Timers / ticker cancelled | K2 | PASS |
| Kill switch: failure stop precedes failed / terminal notice | P1 | PASS (ordering in Dart; native hold behavior covered by existing ProtectionPolicy tests) |
| No re-prepare after ownership loss (+ later death) | P3 | PASS |
| New session after incomplete previous cleanup | R5 | PASS |
| Process recreated (session floor) | X1, X2 | PASS |

### 7.2 Kotlin

| Suite | Local | CI |
|---|---|---|
| `StopGateTest` (15: StopGate rules, CleanupRunner, concurrency, 3 source guards) | PASS 15/15 (JVM; total non-Robolectric 375/375 = 360 existing + 15) | see §8 |
| `CoreLifecycleRobolectricTest` (8: stale stop never stops the live service, stale USER stop, applied stop, legacy stop, duplicate stops, failure stop without TUN, sessionFloor with/without instance) | compile PASS; run NOT TESTED locally | see §8 |
| Kotlin main compile (all sources) | PASS | see §8 |

### 7.3 Mutation checks (local)

| Mutation | Result |
|---|---|
| Kotlin StopGate: stale branch disabled | 2 JVM tests fail (s1, concurrency) — killed |
| Dart M1: stale-generation guard in `_onEngineDied` removed | S1, P2, S4 fail — killed |
| Dart M2: `jobFree` step removed from `_hardCleanup` | R1, R2, R3, C1, K1, S4 fail — killed |
| Dart M3: terminal report not superseded by a user action | C1 fails — killed |
| Dart M4: session-floor seeding removed | X1 fails — killed |

### 7.4 Existing regression suites (local)

| Suite | Result |
|---|---|
| `security_phase1_2_iape_revocation_test` (41) | PASS 41/41 |
| full `flutter test` (whole project, `--concurrency=2`) | PASS — 1435 passed, 1 skipped (pre-existing env skip), 0 failed (`All tests passed!`, EXIT=0); base 666b606f: 1416 + 1 skip |
| `flutter analyze` (whole project) | PASS — "No issues found!" (after the lint fix commit; the first CI run caught 2 `info` lints in the new test code — a real FAIL of this branch, fixed, not an infra issue) |

## 8. CI evidence

First dispatch on `900066e7` (code + tests + CI pins):
* AETHONE Native CI (`publish=false`): https://github.com/CHAKCAAD/AETHONE/actions/runs/49841138446 — **FAIL (code, lint)**: job "Flutter UI" step "Static analysis (warnings fatal)": `2 issues found` (unnecessary `dart:async` import in the new test; missing `const` in the test model). Fixed in the next commit.
* AETHONE DA — Debug APK (`abi=arm64-v8a`): https://github.com/CHAKCAAD/AETHONE/actions/runs/49841147588

Re-dispatch on the final SHA: see the summary report.

Results are recorded in `/workspace/aethone/CORE_LIFECYCLE_PHASE1_REPORT.md`
(the run was still in progress when this document was committed; it is not
claimed as passing here).

## 9. Remaining risks

* **Proxy mode `stopCoreHold` has no session stamp** — a stale proxy stop is still prevented only by Dart ordering (`_terminalTeardown`, generations). Follow-up.
* **Revoke branch interplay** — `fix/revoke-lifecycle-cleanup` adds a native `SessionEndLatch` with an unused `forSession` path; with this branch's `session` on `stopVpn` the latch can become session-exact. Textual conflicts expected in `native-ci.yml` (suite list) and `platform_engine_adapter.dart`; `AethoneVpnService.kt`/`MainActivity.kt` auto-merge per `git merge-tree`. Quick-connect and Lyrebird branches: no conflict.
* **Manual IAPE session is now closed on engine death** (learning sees the session end) — consistent with tunnel-lost; learning suites must stay green in CI.
* **Kill switch** — ordering preserved and unit-tested; real TUN hold during engine death on a device is NOT TESTED. No packet-level leak claim.
* `EngineLifecycle.STOP_FAILED` (native engine stop failure) is still reported via `vpnStatus` only; Dart does not yet surface a distinct "stop failed" state (plan item engine-stop-failed).
* Robolectric legs are exposed to Maven Central HTTP 429 (infra).

## 10. Follow-up work

1. Session stamp for proxy mode (`startCoreHold`/`stopCoreHold`).
2. Integrate with the revoke branch's `SessionEndLatch.forSession` once both land.
3. Surface `STOP_FAILED` as an explicit Dart diagnostic + port-free proof before the next connect.
4. Device validation (runbook in the summary report): engine kill while connected (tunnel + proxy), 20× death/connect native-memory trend, listeners 1819–1822, sidecar process, kill switch PCAP — all NOT TESTED.
