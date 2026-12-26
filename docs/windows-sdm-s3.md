# Windows Smart Data Manager — stage S3 (2026-12-23)

> **Historical stage record.** The current behaviour, defaults and limits
> are in [`windows-sdm-s38.md`](windows-sdm-s38.md). Since S3.8: blocking
> needs the master switch **and** the app explicitly allowed on its Block
> limit (enforcement scope, empty by default); **D5 / D6 are not approved
> and the engine refuses to switch them on**. Test plans below are
> validation plans for a test machine, not usage instructions.

Base: `feature/windows-parity` @ `2aee25f` (S2.5). This round ran with **no
GitHub access** (connector disconnected by the owner on 2026-12-22): every
commit is local, nothing was pushed, no CI ran. Host tests ran locally
(aarch64 Linux, zig 0.13 `c++` = clang 18, UBSan; ASan is not available in
that toolchain) and the S3 files were compiled for `x86_64-windows-gnu`
(clang + mingw headers, `-Wall -Wextra -Wshadow -Werror -fno-exceptions`).
MSVC `/W4 /WX` was **not** run.

## 1. What S3 adds (implemented, host-tested, not yet wired)

| Module | Role | Host test |
|---|---|---|
| `sdm_policy` | enforcement planner: per app «may AETHONE refuse its new flows now, on this path, and why (not)» | 56 checks |
| `sdm_config` | quota configuration + planner memory + history (`sdm_config.tsv`) | 55 checks |
| `sdm_direct` | explains apps that go around the System Proxy; never-block list | 33 checks |
| `sdm_insights` | overview per app / network, daily series, trend, projection, all with quality | 25 checks |

S1/S2 suites re-run unchanged: model 161, store 68, S2 84, ledger 41 — all PASS.

### Data flow (target)

```
ETW / Ledger / front ──► usage_store ──► Query(rule) ──► Evaluate (S1) ──► MakePlan (S3) ──► refuse set
                                   └──► insights (S3) ──► dm* channel ──► Flutter page          │
config (S3: rules, grants, verdicts, switches) ───────────────────────────┘          RouteTunFlow / front
```

The planner runs on a timer (proposed 15 s, and at once on a rule change, a
grant, a network change or ETW state change). Its output is an immutable
`refuse` map swapped atomically; the route callback and the front only read
it (`ShouldRefuse(plan, ownerApp, net)` — O(log n), no I/O on the engine
thread).

## 2. Data quality → decisions (the core of S3)

| Data for the rule | Alert | Block | Shown as |
|---|---|---|---|
| `exact`, used ≥ limit | yes | yes (if enforceable) | exact figure |
| `at-least`, used ≥ limit | yes («at least») | yes — **D3** (a lower bound can only make a block late) | «at least N» |
| `at-least`, used < limit | thresholds only on the figure | no | «at least N» |
| `none` | «limit not enforced: no measurement» once | **never** — **D4** | «not measured» + reason |
| verified overage, then data degrades | — | held until window end / rule change / release — **D2** | «blocked (verified at 14:05)» |
| unknown / unattributed owner | never charged | never refused | separate «unattributed» line |
| unknown network, network-scoped rule | — | not refused | «network unknown» |
| store degraded | — | no NEW verdict; held ones per D2 | banner «history lost» |

A verdict is persisted (`V` line) with the window, rule version and the
quality it was verified with; it is dropped on window roll-over, a rule
change, a release/pause, a limit raised above its figure, or an exact read
that contradicts it. It is never created from `none` data or a degraded
store.

## 3. Enforcement options (D1 — owner decision needed)

| | A. TUN REJECT + front refuse (recommended) | B. A + WFP dynamic per-app filter | C. WFP only |
|---|---|---|---|
| Scope | only the rule's app, only new flows on AETHONE's path | + direct traffic of a blocked app (proxy-unaware, VPN off) | everything |
| Precision of app id | route-callback owner lookup (IPv4 today) / front socket owner | WFP app id (exact, all families) | exact |
| Kill Switch interplay | none (inside zeptun) | second dynamic WFP session; must not share/alter the KS sublayer | high |
| Behaviour if AETHONE crashes | nothing left behind | dynamic session dies with the process (no Persistent / BOOTTIME) | same |
| VPN off | notify only | can keep blocking while AETHONE runs | can |
| Risk | low | medium (filter weights vs KS permits) | high, system-wide |

Recommendation: **A now**, with the plan reporting `coverage: partial` and
the reason (`ipv6-unowned`, `proxy-unaware`) instead of claiming a block it
cannot deliver. B only after a separate approval, dynamic session only.

Wiring prerequisites found while reviewing the engine:
1. `RouteTunFlow` is installed **only when a routing policy exists**
   (`InstallTunnelRouting`). With quota block rules and no routing policy the
   callback is absent → planner reason `no-route-callback`. Fix: install the
   callback when any enabled BLOCK rule exists (default route answers
   unchanged). Touches the routing path → part of D1.
2. Owner lookup runs only for `family == 4`. IPv6 flows have no owner and
   cannot be refused per app (D5: add IPv6 owner tables; also improves
   per-app routing).
3. `zeptun_revalidate_flows` exists in the patch but is not bound on
   Windows: without it a block stops NEW flows only; a running download
   continues (D6: bind it to end open flows of a newly blocked app).
4. Apps the per-app mode keeps outside AETHONE must be reported
   `app-outside-tunnel` (to be passed into `Protected` / the plan input).

## 4. Integration review

* **Kill Switch / dynamic WFP:** option A adds no WFP object. No Option E, no
  Persistent / BOOTTIME filter anywhere in S3.
* **Hybrid / per-app routing:** quota REJECT is evaluated before the routing
  decision only for an app in the refuse set; routing decisions for other
  apps are unchanged. A `[direct]` app's traffic still passes the callback
  (relay) and stays enforceable.
* **Double counting:** the planner counts nothing; usage_store rules hold
  (ETW and Ledger never summed; front hops additive and disjoint).
* **Bypass paths:** proxy-unaware apps (System Proxy), IPv6 (TUN), VPN off,
  apps excluded by the user — all surfaced as `partial` / not enforceable.
* **Lifecycle:** the plan is recomputed on connect, reconnect, mode switch,
  network change and service restart; verdicts survive a crash (config file),
  so a crash cannot be used to reset a block.
* **Family Shield:** untouched on Windows.

## 5. Direct traffic in System Proxy mode

`sdm_direct` classifies `DirectApps()` entries: Windows Update / Defender /
svchost & other `C:\Windows` components / the user's `[direct]` and excluded
apps are *expected* (collapsed), browsers *info* (WebRTC/QUIC), anything else
*attention* — «this app ignores the system proxy; TUN mode covers it». A
`svchost.exe` look-alike outside the Windows folder is not trusted. Nothing
is re-routed; the suggestion is a button.

## 6. UX design (Windows page, not yet built)

* Header: period switch (Today / Week / Month / Billing / Custom) + one total
  with a quality badge (Exact / At least / Not measured, tooltip lists the
  reasons in plain words).
* Network chips: Wi-Fi / Ethernet / Mobile / Metered; unknown-network bytes
  called out, never silently dropped.
* Daily bars with coverage gaps hatched; trend vs the same elapsed time of
  the previous period; projection line «at this pace: 18.2 GB by Dec 31».
* App table (desktop): icon, name, usage, per-network columns, share, quota
  bar, state chip (OK / 80% / Blocked / Would block — enforcement off /
  Not enforceable: VPN off …). Right-click «Set a limit…», multi-select.
* Quota editor: limit, period + reset day/week start, network + metered,
  thresholds (default 80/100), action (notify / block), live preview of
  «you are at 61%, projected to hit the cap on Dec 28».
* Blocked app sheet: why, since when, verified with which quality; actions
  +15 min / +1 h / rest of day / +500 MB / pause.
* Data health panel: ETW on/off and why, coverage of the period, unattributed
  bytes, store state.
* Tray: balloon at thresholds, quick «Usage today» flyout. CSV export.

## 7. Owner decisions (waiting)

* **D1** enforcement mechanism/scope (§3) — recommended A; install the route
  callback when a BLOCK rule exists.
* **D2** verified verdict during data loss — recommended hold (until window
  end / rule change / release). Alternatives: release at once (fail-open);
  hold at most N minutes.
* **D3** `at-least` ≥ limit may block — recommended yes.
* **D4** `none` — recommended warn-only, never block (the brief's
  conservative default). Alternative (not recommended): fail-closed after N
  minutes without data.
* **D5** IPv6 owner lookup (routing path change).
* **D6** end open flows of a newly blocked app (`zeptun_revalidate_flows`).
* **D7** whole-network budget from interface counters (GetIfTable2):
  recommended notify-only, never a system-wide block.

The planner already has switches for D1–D3 (`PolicyConfig` /
`EnforceSwitches`); **enforcement defaults to OFF** until D1.

## 8. S2.5 flaky tests (E2, E11) — analysis, fixes not yet confirmed

* **E2 (UDP/IPv4 DNS exact):** the oracle compared app-side `recv` bytes to
  ETW. An answer that arrives after its 2 s `recv` timeout is still delivered
  to the socket (ETW counts it) but was never read → ETW > truth. Probe now
  drains late answers before closing.
* **E11 (crash + restart):** curl exits before its packets' events are
  consumed; their bytes wait in `Meter` pending (10 s) for the late
  Kernel-Process start event. The child saved after 2 s → the first 5 MB
  could be partly missing (u.down < 5,000,000). The child now waits past the
  pending window and prints pending / unattributed counters.

Both need a runner to confirm (commit `0395572`).

## 9. Performance (host micro-benchmark, not Windows)

300 apps, 30 days, 123,840 buckets, 100 BLOCK rules: one full plan pass
(100 store queries + Evaluate + MakePlan) **25.8 ms**; overview of a day
**3.9 ms**; peak RSS **15.7 MB** for the whole benchmark process. At a 15 s
cadence ≈ 0.2 % of one core. The S0 runner numbers for ETW itself stand
(2.2–4.5 % of one core at 165–440 k events/s, 25–56 MB peak working set).
Windows CPU/RAM of the integrated service: NOT TESTED.

## 10. Manual test plan (real laptop, after wiring)

Preconditions: AETHONE build with S3 wired, admin, ETW on (Data health shows
«Measuring: complete»). Tools: `curl.exe`, a speed-test site, a second app
(e.g. Telegram), `netsh`/Settings for metered toggling.

1. **One app hits its cap (TUN):** rule curl.exe 50 MB/day, block. Run
   `curl -o NUL https://speed.cloudflare.com/__down?bytes=80000000`.
   Expect: alert at 80 %, block at 100 %, new `curl` requests fail fast;
   Telegram unaffected; history shows block-start with quality.
2. **Two independent caps:** curl 50 MB, browser 200 MB; push curl over →
   only curl blocked; push browser over → both; release curl +15 min → only
   browser blocked.
3. **TCP / UDP / IPv4 / IPv6:** repeat 1 with `curl -6` (expect
   `coverage: partial · ipv6-unowned`; D5 is not approved — S3.8) and a UDP
   tool (iperf3 -u).
4. **Wi-Fi / Ethernet / metered:** rule «metered only»; on unmetered Wi-Fi
   no block; mark the network metered → next flow refused without restart.
5. **Network change while connected:** unplug Ethernet → Wi-Fi; plan
   recomputed, no stale block for a network-scoped rule.
6. **ETW loss / stop:** stop the session (`logman stop AETHONE-SDM -ets`):
   figures turn «at least», a verified block stays (D2), a rule with no data
   shows «not enforced».
7. **exact / at-least / none:** close AETHONE for 1 h mid-day → today «at
   least»; fresh rule with no data → «not measured».
8. **Stop / crash / restart:** kill aethone.exe in Task Manager while an app
   is blocked; restart → block restored from the verdict; nothing left in
   `netsh wfp show filters` from SDM.
9. **Kill Switch on and off:** with KS on, block an app, disconnect/reconnect:
   KS behaviour unchanged (no leaks), quota block persists.
10. **TUN vs System Proxy:** in proxy mode a proxy-unaware app shows
    `partial · proxy-unaware`, Direct traffic panel lists it as *attention*;
    Windows Update listed as *expected*.
11. **No collateral blocks:** Windows Update, Defender, explorer, AETHONE
    itself never blocked even with a rule (UI refuses / shows protected).
12. **CPU / RAM:** Task Manager over 10 min idle and during a 1 Gbit
    download: record aethone.exe CPU and working set.
