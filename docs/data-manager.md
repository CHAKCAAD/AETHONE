# Smart Data Manager & Per-App Internet Quota (Android)

Status: implemented on branch `feature/smart-data-manager`, **not device
tested**, not released. Builds on Traffic Analytics (`docs/traffic-analytics.md`),
which is unchanged and still reachable (Data Manager › «Tunnel analytics»).

## 1. What it does

| Area | What the user gets |
|---|---|
| Per-app limits | Any number of independent limits per app: **daily, weekly (start day), monthly, billing cycle (start day 1–31), custom dates**. Enable/disable, edit, delete, pause 1 h. Daily + monthly limits on the same app are enforced independently. |
| Networks | Each limit counts **Mobile, Wi-Fi, Roaming, or any network**. Mobile includes roaming; Roaming counts only roaming. |
| When a limit is reached | **Notify only**, **Block in tunnel**, or **Notify + system settings** (see §5 for exactly what each can and cannot do). |
| Temporary release | 15 min, 1 h, until end of day, until next reset; auto-restores when it ends; can be ended early. |
| Emergency extra | +50 MB / +100 MB for the current period only. |
| Alerts | Per-limit thresholds (default 50/75/90/100 %), **one notification per threshold per period**. Notifications follow the in-app language. |
| Global budgets | Separate **Mobile** and **Wi-Fi** whole-phone budgets with a cycle start day, % used, remaining, forecast, alerts, suggested size. |
| Data Saver | **Economy** (every limit scaled to 60–90 %), **Balanced** (as set), **Unlimited** (limits keep counting, alert only at 100 %, never block). Optional night schedule (00:00–07:00 Economy) and optional **Auto Economy** at X % of the Mobile budget. |
| Insights | Today / this month, Mobile vs Wi-Fi split, 30-day stacked trend, daily average, month-end estimate, spike detection, change vs the same days of last month, top apps, near-limit apps, suggested limits. |
| History | Every rule change, release, extra, alert, block/unblock, profile change (180 days / 5 000 rows). |
| Exemptions | «Never block» per app: those apps only ever get alerts. |

## 2. Where the numbers come from (single accounting source)

**Primary: Android `NetworkStatsManager`** (`datamanager/UsageSource.kt`) — the
same numbers as Settings › Network › Data usage.

* Per UID and per network type (`TYPE_MOBILE` / `TYPE_WIFI`, roaming flag per
  bucket). Wi-Fi vs Mobile is the **interface the bytes really used**, never
  the TUN, so switching networks during a VPN session cannot double count.
* Covers everything: traffic with the VPN off, apps excluded from the tunnel,
  TCP and UDP, IPv4 and IPv6.
* With a VPN up, Android re-attributes the VPN's underlying traffic to the
  apps that sent it (NetworkStatsService «migrateTun», Android 7+). An app's
  Mobile/Wi-Fi bytes therefore include its tunnelled traffic plus its share of
  tunnel overhead; Aethone's own UID keeps the rest. The TUN interface is not a
  Mobile/Wi-Fi interface, so it is never added on top.
* **Upload and download are separate** (`txBytes` / `rxBytes`) and summed once.
* Global budgets use `querySummaryForDevice` (whole phone, hotspot included).
  **App limits and budgets read the same source and are never subtracted from
  each other** — a budget's remaining = budget − whole-phone usage.

**Fallback (no Usage Access): the tunnel meter** (`TrafficStore.appTotals`,
an additive read-only helper). Only in-tunnel **TCP payload** bytes per app,
no network split. Used only for «any network» limits and labelled «Aethone
tunnel only (TCP)». It undercounts (UDP/DNS, VPN-off traffic, excluded apps are
not seen), so a block from it can only come **late, never early**.

**No counter is stored.** Every evaluation computes the period window from
the wall clock and *reads* the usage for that window. A reboot, process kill,
VPN reconnect, clock change, time-zone change or month rollover only moves the
window: no counter jumps, nothing resets, nothing is double-booked.

Byte basis (everywhere, same as Traffic Analytics): **1 KB = 1 024 B,
1 MB = 1 048 576 B, 1 GB = 1 073 741 824 B.** Limits are stored as raw bytes;
`1.5 GB` is exactly `1 610 612 736` B (input parsed as thousandths, no float drift).

## 3. Permissions and onboarding

| Permission | Why | Granted how |
|---|---|---|
| `PACKAGE_USAGE_STATS` (Usage Access) | per-app Mobile/Wi-Fi usage from NetworkStatsManager | The user turns it on in **Settings › Apps › Special app access › Usage access › Aethone**. The Data Manager shows an explanation card with a button that opens that screen and reloads when the user comes back. |
| `RECEIVE_BOOT_COMPLETED` | re-arm the 30-min alert check after a reboot | normal permission |
| `POST_NOTIFICATIONS` | alerts (already requested by the app) | runtime (Android 13+). If notifications are off, the alert is recorded in History as «not shown». |

No root, no device-owner, no system permission is assumed or requested.

Without Usage Access: Overview/Budgets show the onboarding card; app limits
for «any network» still work from the tunnel meter; Mobile/Wi-Fi/Roaming
limits stay «Not measured» (they never block or alert on invented numbers).
Revoking Usage Access later has the same effect at the next evaluation.

## 4. How Block works — and when it does not

**Enforcement point:** the per-flow route callback Aethone already owns
(`HybridRouter.route`, called by the patched zeptun for every NEW TCP/UDP flow
**before** the upstream dial). The flow's owner UID comes from
`ConnectivityManager.getConnectionOwnerUid` (the lookup Hybrid Routing and
Family Shield already use; looked up once and shared). If the app is over a
Block limit, the callback answers `ROUTE_REJECT` (TCP RST / ICMP unreachable):
the flow never leaves the phone. Order: **Family Shield first** (unchanged) →
quota → Hybrid policy → meter. Flows that were already open are aborted through
`zeptun_revalidate_flows` (the Family Shield hook), called through the VPN
service's counter gate so it can never overlap the engine's destroy.

**Never used as «block»:** `addAllowedApplication` / `addDisallowedApplication`
— an excluded app would bypass the tunnel to the normal network. The per-app
tunnel setting is untouched.

**Block degrades to Notify (and the UI says why) when:**

| Reason shown | Case |
|---|---|
| `vpn-off` | VPN off, proxy mode, tunnel starting/stopping — nothing passes through Aethone |
| `unrouted-start` | the tunnel was started before the first Block limit existed and runs without flow callbacks (analytics off, no shield, no hybrid) → applies from the next connection |
| `app-outside-tunnel` | the app is excluded by the per-app tunnel setting |
| `own-app`, `system-uid`, `critical-app`, `shared-uid-critical`, `system-app` | Aethone itself, UIDs < 10000, phone/SMS/dialer/Play services/system UI/network stack, apps sharing a UID with those, system components without a launcher |
| `shared-uid` (phase 2) | the app shares its Android UID with other (non-critical) apps: Android counts and routes them as one identity, so a block of «this app» would silently block the others and its quota is their combined usage — the UI lists the other apps |
| `exempt` | the user's «Never block» list |
| `android-too-old` | Android 9 and lower (no `getConnectionOwnerUid`) |
| `usage-unreliable`, `store-degraded` | numbers or settings could not be read safely |
| `network-unknown` / `other-network` | a Mobile/Wi-Fi/Roaming limit while the current underlying network is unknown / different |
| `profile-unlimited` | Data Saver is on Unlimited |

An unknown owner UID is **never** refused (no misattribution). A failure
inside the quota check **fails open** for that flow (the tunnel keeps working);
it never turns into «reject everything».

**Underlying network:** Aethone's own UID is always outside its own VPN (loop
prevention), so its default-network callback reports the real underlying
network (cellular/roaming/Wi-Fi), never the TUN. Phase 2: registered only while
a tunnel runs **with an enabled Block limit** (its only consumer), at most one
callback, unregistered on tunnel down / last Block rule removed. See §13 for
how a network switch is handled.

**Precision:** the loop ticks every 60 s while a tunnel runs and a Block
limit exists (15 s once such an app is ≥ 90 %, 5 min with the screen off), and
exactly at each reset / grant end / schedule edge; a tick queries NetworkStats
only when the tunnel moved ≥ ¼ of the smallest remaining headroom or 15 min
passed (§13). The
overshoot past a limit is roughly *app throughput × (evaluation interval +
platform stats freshness)*; platform freshness varies by OEM (poll-on-open is
requested but may be rate-limited). UID buckets are ~2 h; window edges inside
a bucket are pro-rated by the platform.

**IPv6:** when Family Shield captures IPv6, IPv6 flows reach the same callback
(the decision is address-family independent, tested). Otherwise the TUN has no
IPv6 route; per the platform's `VpnService.Builder.allowFamily` contract an
in-tunnel app's IPv6 is then blocked by Android, not leaked — **not
device-verified**.

**«Restrict» / throttling / background restriction:** zeptun has no shaping
hook, and Android gives no public API for one app to restrict another app's
(background) data. Not implemented. «Notify + system settings» opens the app's
system page where the user can switch background data off.

## 5. Over-limit actions — truth table

| Action | Tunnel on, app in tunnel, Android 10+ | Otherwise |
|---|---|---|
| Notify only | alert(s) | alert(s) |
| Block in tunnel | new flows refused + open flows aborted, status «Blocked in tunnel», alert | alert + the reason above; status «Over limit», **never** «Blocked» |
| Notify + system settings | alert; button opens the app's system data page | same |

## 6. Storage, migration, crash safety

* **Config** (rules, budgets, Data Saver, exemptions, grants, alert log,
  notification texts): one JSON document, key `config`, in its own
  SharedPreferences file `aethone_data_manager` (atomic temp-file + rename).
  Versioned (`v`); an older document is copied to `config_prev` before
  migration; an unreadable one is kept as `config_bad_<time>` and the store
  starts empty with **enforcement degraded** until the user saves a limit.
  Unknown future enum values are skipped, not fatal.
* **History**: `data_manager.db` (its own SQLite file, WAL). A corrupted file
  is renamed `*.corrupt-<time>` (never deleted) and recreated; only history can
  be lost. `traffic_analytics.db` is never migrated or written by this feature.
* Nothing per packet or per flow is ever written. Writes happen only on a user
  change or when an evaluation produces a new alert/transition.
* User settings are never reset. Uninstalling an app keeps its rules (shown as
  «not installed», nothing enforced); after a reinstall Android may give it a
  new UID, so usage restarts from Android's counters for the new UID (the old
  bytes stay in the whole-phone budget as «Removed apps»).

## 7. Native ⇄ Flutter contract (`aethone/engine`, prefix `dm`)

| method | args | result (JSON string) |
|---|---|---|
| `dmState` | — | full state: `usageAccess, sdk, degraded, profile{id,reason,scalePct,enforce}, tunnel{up,routed,appMode,armed,net,refusedFlows,abortedFlows}, rules[status], budgets[status], budgetConfig[], saver{}, exempt[], grants[], perf{evalMs,evals}` |
| `dmUpsertRule` | `rule` (JSON) | state |
| `dmDeleteRule` / `dmSetRuleEnabled` / `dmPauseRule` | `id` (+`enabled` / `until`) | state |
| `dmGrant` | `id, kind` (`release-15m/1h/day/reset`, `extra`), `bytes` | state |
| `dmCancelGrant` | `grantId` | state |
| `dmSetBudget` / `dmDeleteBudget` | `budget` JSON / `net` | state |
| `dmSetSaver` / `dmSetExempt` | `saver` JSON / `apps[]` | state |
| `dmSetStrings` | `strings{}` | `{}` (notification texts in the app language) |
| `dmHistory` | `app?`, `limit` | `[{t,kind,rule,app,detail}]` |
| `dmAppSeries` | `app, from, to, bucketMs` | `{source: netstats\|tunnel\|not-installed, series[], sharedUid[]}` |
| `dmOverview` | `days` | `{usageAccess, days[{t,mobileUp,mobileDown,wifiUp,wifiDown}], monthStart, apps[], prevApps[]}` (cached 60 s) |
| `dmOpenUsageAccess` / `dmOpenAppData` | — / `app` | bool (system screen opened) |

Status object: `rule, windowStart, windowEnd, used, up, down, source, effLimit,
extra, percent, state (DISABLED PAUSED EXPIRED UNMEASURED OK WARN NEAR OVER
RELEASED BLOCKED), note, releasedUntil, forecast, depletionAt, blocking,
blockable, capReason, uid`.

## 8. Cost (estimates — NOT measured on a device)

* Route callback: one hash lookup per new flow and an LRU flow→UID cache
  (≤ 4 096 entries, one-at-a-time eviction, closed TCP flows removed) only
  while a tunnel runs with an enabled Block limit; the owner-UID binder lookup
  per new flow only while some app is actually blocked (phase 2).
* Evaluation: 2 `querySummary` calls per distinct period window + 2 device
  summaries per budget, on one minimum-priority thread. Expected tens to a few
  hundred ms per pass depending on OEM and number of apps; the last pass time
  is shown on the Data Saver tab («Last check took N ms»).
* Cadence (phase 2, §13): loop only while a tunnel runs **and** an enabled
  rule exists — Block: 60 s / 15 s near / 5 min screen-off, gated by the TUN
  byte counter; Notify-only: 15 min. Otherwise only when the UI is open or the
  inexact, non-wakeup 30-min alarm fires (skipped while the loop is active).
  No service, no wakelock, no WorkManager. The guard thread exits after 30 s
  idle.
* Overview: up to 31 × 2 device-summary calls on the first open; finished days
  are kept in memory afterwards, so a later open queries only today (+ the
  apps of this / last month); cached 60 s. Identical window queries within 5 s
  are coalesced. `perf.netstatsQueries` in the state document counts them.

## 9. Per mode

| Mode | Counting | Block |
|---|---|---|
| Tunnel — Aether / WARP / MASQUE etc. | NetworkStats (all networks) | yes, in-tunnel apps |
| Tunnel — Psiphon / Tor family (TCP-only) | same | yes (their UDP is already refused by the tunnel) |
| Tunnel — Hybrid routing | same | yes; checked before the hybrid policy, hybrid rules unchanged |
| Family Shield on | same | yes; a shield block stays a shield block (checked first) |
| Proxy mode (no TUN) | NetworkStats | **no** (no per-flow hook, apps connect directly) → notify |
| VPN off | NetworkStats | **no** → notify |
| Excluded apps | NetworkStats | **no** → notify (`app-outside-tunnel`) |

## 10. Quota setup guide

1. Settings › **Data Manager**. If asked, tap **Open Usage Access settings**,
   switch Aethone on, come back.
2. **Apps** tab → pick an app → **Add limit**.
3. Enter the size (MB/GB), period (daily / weekly / monthly / billing cycle /
   custom dates), network (Mobile / Wi-Fi / Roaming / any), action, alert
   thresholds → **Save**. A suggested size from the app's own history is
   offered when there are ≥ 3 days of data.
4. Add more limits to the same app if you want (e.g. 200 MB/day **and**
   3 GB/month on Mobile) — each is enforced on its own.
5. Over the limit: **Allow for a while** (15 min / 1 h / end of day / next
   reset) or add **+50 MB / +100 MB** for this period.
6. **Data Saver** tab: Mobile/Wi-Fi budgets and cycle day, profile, night
   schedule, Auto Economy, «Never block» list.

## 11. Not implemented / limitations (honest)

* No throttling/«restrict speed» and no background-data restriction of other
  apps (no API without system privileges).
* App groups / shared budgets, category caps, background-heavy detection,
  time-of-day limits per app, saved quota profiles: **not implemented** (the
  Data Saver schedule covers time-of-day for profiles only).
* Mobile on Android ≤ 9: some OEMs return no per-UID mobile data with a null
  subscriber id (Aethone does not request READ_PHONE_STATE) — such limits then
  show «Not measured».
* OEMs that attribute all VPN traffic to the VPN app (no migrateTun) would show
  in-tunnel apps with too little usage: the limit then comes late, never early.
  Not detected automatically yet.
* Dual-SIM: mobile counts are summed over SIMs (no per-SIM split).
* Notifications need POST_NOTIFICATIONS (Android 13+).
* ru / zh / tk texts were written by the implementer — native-speaker review
  recommended. The app's fifth language is **tk (Turkmen)**, not Turkish.

## 12. Tests

* JVM (`android/app/src/test/kotlin/.../datamanager`): `PeriodsTest`,
  `QuotaEvaluatorTest`, `DataSaverAndGuardTest`, phase 2 `GuardCoreTest`,
  `QuotaGuardPhase2Test` (pure JUnit) and `ConfigStoreTest`,
  `QuotaGuardLifecycleTest` (Robolectric). CI: native-ci `android-apk` and the
  DA debug workflow run `com.chakcaad.aethone.datamanager.*`.
* Flutter phase 2: `test/data_manager_phase2_test.dart`.
* Flutter: `test/data_manager_test.dart` (models, insights, all 5 languages ×
  Dark/Light screens, editors, channel calls), `test/zz_data_manager_shots_test.dart`
  (PNG review shots, `SHOT_LOCALE=fa|en|ru|zh|tk`).
* Device/emulator scenarios (real traffic stops, NetworkStats on OEMs,
  reboot, revoked access, battery): **not run** — see the branch report.

## 13. Phase 2 — hardening and battery (2026-12)

**A. Source honesty.** The primary source stays NetworkStatsManager (Usage
Access). Without it, an «any network» rule falls back to the tunnel meter
(`TrafficStore.appTotals`) **only while Traffic Analytics records**
(`TrafficMeter.recordingEnabled`); with Analytics off the rule is `UNMEASURED`
with reason `analytics-off` — never a measured zero. The tunnel number is a
**lower bound** (TCP in the tunnel only, only while recording) and is shown as
«at least»; a block on it can be late, never wrong. Network-scoped rules
without Usage Access: `no-usage-access`. A failed platform query:
`netstats-error`; a failed tunnel read: `tunnel-error`. Nothing unmeasured can
block. No separate meter was added: Usage Access is free (the platform counts
anyway) and an always-on meter for SDM would cost battery the user already
declined by switching Analytics off.

**B. Connections opened before a block.** The flow table is a cache, not the
truth. At revalidation (`zeptun_revalidate_flows`, triggered when the block
set grows or a scoped block becomes active on a new network) a flow the table
does not know is resolved with the same platform lookup
(`getConnectionOwnerUid`), at most 512 lookups per pass (engine worker
threads). A flow still unresolved is **kept** (never attributed) and counted;
the overview then says «N connections … stay open until they reconnect». New
flows are refused by owner as before.

**C. Wi-Fi ⇄ mobile.** Blocks are published as a `BlockSet`: uid → network
scopes of the over-limit rules + `validUntil` (next reset/grant/schedule
edge). Each new flow and each revalidated flow is matched against the network
that is current at that instant (default-network callback of Aethone's own
uid). So a Wi-Fi-exhausted rule stops applying on mobile at once and a
mobile-exhausted one starts at once, without waiting for an evaluation; while
the network is unknown (between networks) only «any network» blocks apply
(fail-open). The callback tracks the `Network` handle so a late `onLost` of
the old network cannot blank the new one. Evaluations are serialized (one
lock), carry a tunnel-session generation (a pass never publishes into a later
session) and a network generation (a change during a pass re-queues one).

**D. Shared UID.** `capability()` reports `shared-uid` (+ the other packages)
for any app whose UID is shared with another non-critical package: no
independent Block; Notify still works on the combined usage; the UI lists the
other apps. Shared with a critical package stays `shared-uid-critical`.

**E. Flow map.** `FlowTable`: LRU (access order) bounded at 4 096, evicts one
entry at a time, TCP flows are removed on close (zeptun meter close report),
a new flow always overwrites or removes its 5-tuple's entry (no stale owner on
port reuse). An evicted flow costs one lookup at revalidation, never a wrong
or missing block. Blocks are keyed by the **full uid** (not appId).

**Fail-safe.** An evaluation that throws clears the block set (fail-open) and
the overview says so; a `BlockSet` past `validUntil` blocks nothing; a release
created «in the future» (clock set back afterwards) is not honoured; an alert
mark after the window end re-arms the threshold; a config document of a newer
schema is backed up to `config_newer` before this build rewrites it.

**Scheduling (`GuardSchedule`).** Event-driven: UI open, every edit, grants,
network change. Exact clock edges (`nextBoundary`). Polling only while a tunnel
runs and an enabled rule exists; Block: 60 s / 15 s near / 5 min screen-off,
Notify-only 15 min; each tick first reads the TUN byte counter (in-process)
and skips the NetworkStats query while the tunnel moved < ¼ of the smallest
remaining headroom (×4 margin for header/tunnel overhead), at most 15 min
without a full pass. Instrumentation in the state document `perf`:
`evals`, `evalMs`, `netstatsQueries`, `ticks`, `gatedSkips`.

**Not measured:** no device, emulator or battery measurement was possible in
the build sandbox. All cost statements are reasoning + unit-test counters; see
`docs/battery-measurement.md` for how to measure on a device.


## 14. Owner round — one data page, simpler limits, reliable network & alerts (2026-12)

Branch `fix/data-manager-unified`. Not device tested.

**A. One page (Traffic Analytics + Data Manager merged).** Settings › «مصرف
داده» opens `TrafficAnalyticsPage` (the hub) with two tabs:
* **مصرف (Usage)** — `DmDeviceCard` (this phone: the live network, today /
  this month, Mobile vs Wi-Fi, the mobile plan bar) above the unchanged
  tunnel dashboard («داخل تونل»: range, totals, chart, live, routes, apps).
* **محدودیت‌ها (Limits)** — `DmLimitsView`: the mobile data plan (size +
  renewal day), the list of limited apps, «افزودن محدودیت» (pick an app →
  short form), and only the notices that need the user.
The old three-tab Data Manager (Overview / Apps / Data Saver) is gone; the
tunnel app page links to the same app's limit («محدودیت مصرف این برنامه»).
`DataManagerPage` stays as a thin standalone wrapper of `DmLimitsView`.

**B. Simple limit form.** How much · every day / week / month · Mobile /
Wi-Fi / all networks · «just alert» or «block». New limits alert at 80 % and
100 %. Billing cycle / custom dates, roaming, «system settings» action and
alert steps are behind «More options» (opened automatically for a rule that
already uses one). Data Saver profiles, schedules and the «never block» list
are no longer in the UI; a Data Saver left on from older settings is shown
with a one-tap «Turn it off».

**C. Network detection (Wi-Fi vs mobile).** Fixed in `QuotaGuard`:
* a stale network: `currentNet` survived `unregisterNet()` (tunnel down /
  last Block rule removed), so later passes kept reporting the old network.
  It is now cleared, and every pass without the live callback reads the
  network fresh;
* Android 7–8: `NET_CAPABILITY_NOT_ROAMING` exists only since API 28, so
  every cellular network read as **Roaming** (Mobile rules never matched).
  Older releases now ask `TelephonyManager.isNetworkRoaming`;
* a VPN / missing default network: resolved from the VPN's underlying
  transports, else from the validated non-VPN internet networks (Wi-Fi
  preferred), instead of «unknown»; `onLost` reads the next default at once.

**D. Alerts on screen.** New channel `aethone_data_alerts_v2` with
IMPORTANCE_HIGH (heads-up; a channel's importance cannot be raised after
creation, so the old DEFAULT channel is deleted), PRIORITY_HIGH + sound /
vibration for Android 7, public on the lock screen, and no more
`setOnlyAlertOnce` (the 80 % → 100 % alerts reuse one id per rule and each
must pop up). The channel is created as soon as the page hands over its
texts. The state reports `notifications`; when alerts are muted the Limits
tab shows a card that opens the right system page (`dmOpenNotifications`).

**E. Usage Access is optional.** Android 13+ greys Usage Access out for
side-loaded apps until ⋮ › «Allow restricted settings» on the App info page.
* The mobile plan now works with **no permission**: `MobileCounter` reads
  `TrafficStats.getMobile{Rx,Tx}Bytes` (whole phone, mobile interfaces) at
  every evaluation and keeps per-day deltas (reboot-safe, 70 days). Budget
  source `counter`; the overview's days come from it too (no Wi-Fi split).
* App limits without the permission count «all networks» from the tunnel
  meter (as before; needs Traffic Analytics recording).
* The permission is offered only as an optional card at the bottom. The
  state reports `usageRestricted` (app-op `android:access_restricted_settings`
  ERRORED/IGNORED); the card then shows the three steps and opens Aethone's
  App info (`dmOpenAppInfo`) instead of the greyed-out switch.

## 15. Owner round 2 — on-time alerts, per-network limits without permission, counting from «now»

* **On time (the 20 MB / 30 MB case).** Notify rules were checked every
  15 min and Block rules every 60 s, and NetworkStats lags its platform
  poll. Now:
  * `AppMeter` (new) counts every in-tunnel TCP flow per app × network from
    the tunnel's own per-flow meter and is armed after each pass with the
    bytes each app may still move before its next alert / its limit; the
    meter report that crosses requests ONE evaluation (event-driven, no
    polling). Any enabled rule (not only Block) now starts the tunnel routed
    so these callbacks exist.
  * With Usage Access, NetworkStats stays the source but each pass adds the
    meter bytes seen since the previous pass to that pass's figure and keeps
    the larger (no double count) — the platform-poll lag no longer delays an
    alert.
  * UDP (QUIC video) has no meter hook: the loop's counter gate now covers
    Notify rules too (headroom = bytes to the next alert), the Notify base is
    2 min, and `GuardSchedule.adaptiveDelay` ticks sooner (down to 3 s) while
    the tunnel moves fast relative to what is left. A tick is one in-process
    counter read; NetworkStats only when the gate opens.
* **Mobile / Wi-Fi limits without Usage Access** come from `AppMeter`
  (source `meter`, «at least»: TCP in the tunnel). Usage Access still gives
  exact numbers (all traffic, outside the tunnel too).
* **Count from now.** A new mobile plan, or «Count usage from: now» when a
  plan is renewed, counts only traffic after that instant (`Budget.since`;
  the day-bucketed counter subtracts what the day had used at that moment).
  App limits likewise count from their creation, or from a change of their
  network / period (`QuotaRule.countFrom`, `baseRx/baseTx`).
* **One limit per app × period × network** (native `sameSlot` refuses a
  duplicate; the editor says so). The list shows every limit of an app on
  its own line with its network icon and bar.
* UI: violet (mobile) / teal (Wi-Fi) everywhere, a split bar, size presets
  in the editors, green / amber (75 %) / red bars. Light theme: text on
  filled accent buttons is white (`AethPal.lightFor` `onAccent`).

### 15.1 Follow-ups in the same round (2026-12-14)

* **Plan restart.** «Count usage from» on a renewed plan offers *keep* or
  *now*; *now* sends `restart: true` with `setBudget`, which sets
  `Budget.since` to that instant. A brand-new plan always counts from now.
* **Home wheel.** Lantern's AUTO entry is centred on short wheels; one
  flag-wheel physics for every protocol (a fling never lands short of the
  page rule, a slow release still commits the next flag); MIM follows the
  MASQUE rule; the wheel commits its pick once, at rest (`_commitAtRest`),
  so a store echo can no longer cut a fling.
