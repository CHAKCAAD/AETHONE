# Windows Smart Data Manager — stage S3.5: integration, enforcement, validation (2026-12-23)

> **Historical stage record.** The current behaviour, defaults and limits
> are in [`windows-sdm-s38.md`](windows-sdm-s38.md). Since S3.8: blocking
> needs the master switch **and** the app explicitly allowed on its Block
> limit (enforcement scope, empty by default); **D5 / D6 are not approved
> and the engine refuses to switch them on**. Test plans below are
> validation plans for a test machine, not usage instructions.

Base: `feature/windows-parity` @ `8a5a49e` (S3, local). This round ran with
**no GitHub access** (connector disconnected by the owner): every commit is
local, nothing pushed, no CI ran. Host tests: aarch64 Linux, zig 0.13 `c++`
(clang 18) with UBSan (ASan / TSan are not in that toolchain). Windows code
was compiled with the same clang for `x86_64-windows-gnu` (mingw headers,
`-Wall -Wextra -Wshadow -Werror`, `-fno-exceptions` for the SDM sources).
MSVC `/W4 /WX`, the Flutter desktop build and every real-Windows test were
**not** run.

Owner decisions applied: D1 = REJECT in TUN + refuse at the System Proxy
front, no WFP for quotas, the route callback only when really needed;
D2 = a verified verdict holds until window end / rule change / explicit
release; D3 = `at-least` blocks only once the recorded figure reached the
cap; D4 = `none` warns only. The global enforcement switch stays **OFF**.

## 1. What is wired now

```
 ETW / Ledger / front ─► usage_store (sdm_windows Service, flush 15 s)
                                │ Query(rule)
 sdm_config.tsv ─► Controller ──┤ planner thread: 5 s tick, full pass when a
 (rules, grants,   (S3.5)       │ flush / path / hook changed or 30 s, and at
  verdicts, D1-D6)              │ once after a user change
                                ▼
                 Evaluate (S1) ► MakePlan (S3) ► immutable Snapshot (atomic_store)
                                                        │ lock-free
        RouteTunFlow (TUN) ◄── Refuse(app) ──► FrontDial (System Proxy)
        SdmRevalidateFlow (D6, zeptun_revalidate_flows)
                                ▼
        sdm* channel ► SdmWinClient ► Windows «Limits» tab (WinQuotaView)
```

| Piece | Where | State |
|---|---|---|
| Controller (config + evaluator + planner + snapshot + hooks) | `sdm_controller.{h,cpp}` | new, host-tested (82 checks) |
| Strict owner (unique PID; v4, v6, dual-stack v4-mapped) | `owner_match.*`, `flow_owner_windows.cpp` | new, matcher host-tested (24), Windows read compiled only |
| Planner thread, SdmStart/Stop, save on change | `desktop_engine.cpp` | wired, compiled (mingw) |
| TUN REJECT before the routing decision | `RouteTunFlow` | wired, compiled |
| Route callback without a routing policy (only when needed) | `InstallTunnelRouting` | wired, compiled |
| Revalidate of open flows (D6, switch OFF) | `SdmRevalidateFlow` + `zeptun_revalidate_flows` | wired, compiled |
| Front refuse (System Proxy) | `windows_net.cpp` `FrontQuotaFn` | wired, compiled |
| Channel: `sdmQuotaState / sdmQuotaHistory / sdmOverview / sdmUpsertRule / sdmRuleOp / sdmGrant / sdmSetExempt / sdmSetSwitches` | `engine_channel_windows.cpp` | written, **not compiled** (needs Flutter headers) |
| Overview JSON (per app / network, trend, projection, daily) | `Service::OverviewJson` | wired, compiled |
| UI: Windows «Limits» tab | `lib/features/datamanager/win_quota_view.dart`, `lib/datamanager/sdm_win_client.dart` | written, **not analyzed / built** (no Flutter SDK) |
| D5 / D6 switches (both OFF) | `sdm_config` S line (6 fields; S3 files load) | host-tested |

`sdm_direct` (critical apps) is used for protection; its «direct apps»
explanation is still reached through `sdmStatus.directApps` (unchanged) and
the planner's `proxy-unaware` reason; `sdm_insights` feeds `sdmOverview`.
The Android `DmClient` stays Android-only: its contract is NetworkStats
shaped; Windows gets its own small client instead of a fake of that one.

## 2. Thread-safety and cost on the traffic path

* Hooks never lock and never touch a file: `AnyRefuse()` (one atomic load)
  answers the usual case; otherwise one `std::atomic_load` of the snapshot
  and a map lookup. Host bench: 3.4 ns / 35 ns per call.
* The strict owner lookup (IP Helper tables, rate-limited re-read 40 ms on
  a miss) runs **only while some app is refused** — then for every new flow
  of every app (the owner must be known to decide). That is a syscall on
  zeptun's engine thread on a cache miss; the routing lookup already does
  the same for per-app policies. Real-Windows cost under heavy connection
  churn: **NOT TESTED**.
* The controller lives for the whole process (never freed) and is gated by
  `g_sdm_ctl_active`, so a hook on another thread can never use a freed
  object and a stopped service refuses nothing.
* Lock order: `g_sdm_mutex` → controller mutex; the tunnel mutex is only
  `try_lock`ed by the planner (never waits on a bring-up).
* A full pass: 71.5 ms for 300 apps × 30 days (123,840 buckets) and 100
  BLOCK rules on the host; it runs about once per 15 s flush → ≈ 0.5 % of
  one core in that extreme, far less with a handful of rules.

## 3. Enforcement coverage (what is really decided)

| Path / traffic | New flows | Open flows | Notes |
|---|---|---|---|
| TUN, IPv4 TCP/UDP, owner unique | REJECT (RST / ICMP-style refuse by zeptun) | ended only with D6 ON and the DLL exporting revalidate | strict owner incl. dual-stack v4-mapped |
| TUN, IPv6 | REJECT only with D5 ON | with D5 + D6 | otherwise `partial · ipv6-unowned` |
| TUN, owner unknown / ambiguous | never refused | never ended | counted in `engine.ownerUnknown` |
| TUN started before quotas needed the hook (no routing policy) | not decided | — | `no-route-callback`; next connect restarts with the hook (`|sdm-quota` in the route key) |
| System Proxy, proxy-aware app (127.0.0.1 client) | refused at the front | **not ended** (no revalidation in the front) | `[::1]` clients unchecked |
| System Proxy, proxy-unaware app | not reachable | — | `partial · proxy-unaware` (ETW direct apps) |
| VPN off | nothing | — | `vpn-off`; never a system-wide block |

Coverage the UI shows comes from the snapshot (`coverage.ipv6`,
`coverage.openFlows`, `tunHook`) — never wider than what is installed.

## 4. Data quality in the running path

Unchanged rules of S3 (table in `windows-sdm-s3.md` §2), now end-to-end:
`none` → `unmeasured-warn-only`, never refused; `at-least` < cap → no block;
`at-least` ≥ cap → block (D3, switchable); verified verdicts persisted in
`sdm_config.tsv` and held through ETW loss (D2); dropped on window end,
rule change / limit raised, release, pause or an exact contradicting read.

**Bug found and fixed (f137ce8):** the planner's degraded-store gate read
only the FIRST capability reason, so with the VPN off, no route callback or
an exempt app an overage from a degraded store still became a persisted
verdict that could block later. Gate on `Health::storeDegraded` directly;
regression test added.

Found, documented, not changed (need a decision or a real-Windows check):

1. **Overshoot past a cap:** figures move at the service flush (now 15 s,
   was 60 s) and the planner adds ≤ 5 s: ≈ 20 s at line rate — about 250 MB
   at 100 Mbit/s, 2.5 GB at 1 Gbit/s. Blocking on a *projection* would break
   D3 (blocking before the recorded figure reached the cap) and is not done.
2. **New flows only by default:** a running download / QUIC session goes on
   until D6 is enabled (TUN) — and the front cannot end open requests.
3. **A rule created mid-window** counts from its creation; the first
   15-minute bucket's base is not read from the store (`SetBase` is not
   called yet), so the figure is «at least» for that window. Conservative,
   but it hides an exact figure; fix = read `BucketBytes` at creation.
4. **Unknown owner never blocked:** a blocked app whose owner lookup races
   (socket already gone) or is ambiguous (two processes on one port) goes
   through. That is the brief's rule (never attribute to another app); the
   counter `ownerUnknown` makes it visible.
5. **TUN restart on connect** when the need for the hook changes (route key
   carries `|sdm-quota`) — a reconnect, not a silent change.
6. `Health.coveredUntil` is the service's last flush: a stalled service
   reads as a gap; quality itself always comes from the store's coverage.

## 5. Compatibility review

* **Kill Switch / dynamic WFP:** untouched; no WFP object, no Option E, no
  Persistent / BOOTTIME filter. A quota REJECT happens inside zeptun (the
  app gets a refused connection); the guard's permits are unchanged.
* **Hybrid / per-app routing:** the quota check runs before `Decide` and
  returns only REJECT for a refused app; every other answer is the routing
  engine's own. `[direct]` / excluded apps still pass the callback and stay
  enforceable on TUN. Routing's own owner lookup is unchanged.
* **Traffic Ledger / SDM measurement:** no new counting; ETW and Ledger
  are still never summed (integration test with the real store).
* **Reconnect / network events:** the network is re-published every 5 s
  tick; a rule scoped to a network applies at the next flow; an unknown
  network never refuses a scoped rule.
* **Lifecycle:** SdmStart publishes the first plan before any flow (a held
  verdict is back after a crash); SdmStop turns the hooks off first, joins
  the planner, saves. Nothing is left in the OS by a crash (no WFP).
* **Protected:** AETHONE's own exes and the Windows-critical list cannot
  carry a BLOCK rule (`protected-app`) and are re-checked in `Refuse`;
  user exemptions honored. Family Shield untouched on Windows. Raw core
  port not exposed.

## 6. D5 / D6 / D7 analysis

* **D5 IPv6 owner:** implemented (strict v6 tables) behind the `ipv6Owner`
  switch, OFF. Risk: the TUN source address must equal the socket's local
  address (true for Wintun's address; temporary / privacy addresses are not
  on the TUN). S3.5 recommendation (superseded): enable after a real-Windows
  `curl -6` test. **S3.8: not approved; the engine refuses to switch it on.**
* **D6 open flows:** implemented behind `endOpenFlows`, OFF; ends only
  flows whose owner is certain and refused; one revalidation per new block.
  S3.5 recommendation (superseded): enable together with enforcement after
  the real test. **S3.8: not approved; the engine refuses to switch it on.**
* **D7 whole-network budget:** not implemented. Recommendation: notify-only
  from the store's network totals (GetIfTable2 for the adapter view), never
  a system-wide block (that would be the forbidden system-wide blocking).

## 7. Tests (this round)

Host, UBSan, all PASS: sdm_model 161, usage_store 68, sdm_s2 84,
traffic_ledger 41, sdm_policy 62 (+6), sdm_direct 33, sdm_config 58 (+3),
sdm_insights 25, **sdm_controller 82 (new)**, **owner_match 24 (new)**,
route_policy 111 — 749 checks, 11 suites.
Cross-compile `x86_64-windows-gnu -Werror`: sdm_controller, sdm_policy,
sdm_config, owner_match, flow_owner_windows, sdm_windows, windows_net,
desktop_engine — OK. Host (Linux) compile of desktop_engine — OK.
Not run: MSVC /W4 /WX, engine_channel_windows.cpp, Flutter analyze / build,
probes E2 / E11, every real-Windows scenario (`.github/workflows/windows-sdm-s35.yml`
is ready for when CI is reachable).

## 8. Manual test plan additions (real laptop, enforcement switched ON)

In addition to `windows-sdm-s3.md` §10:
1. `sdmQuotaState.engine.tunHook` true after connect with one BLOCK rule
   and no routing policy; `tunRefused` grows when curl is over its cap.
2. Dual-stack: a browser (dual-stack sockets) over its cap is refused;
   `ownerUnknown` stays low.
3. ~~D6 on~~ — cannot be run in an S3.8 build (D6 not approved). Kept as the
   evidence a future approval needs: a running `curl` download over the cap
   ends within one planner tick; other apps' connections survive.
4. ~~D5 on~~ — cannot be run in an S3.8 build (D5 not approved). With D5 off
   (the only state): `curl -6` over its cap is allowed and shown partial.
5. System Proxy: Telegram (proxy-aware) refused at the front; an open
   request continues (documented).
6. Engine-thread latency with an app refused: page-load time of another
   app before / after (owner lookups per flow).
7. Kill `aethone.exe` while blocked → restart → blocked again before the
   first flow; `netsh wfp show filters` shows nothing from SDM.
