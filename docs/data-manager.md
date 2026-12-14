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
network (cellular/roaming/Wi-Fi), never the TUN. Registered only while a
tunnel runs.

**Precision:** NetworkStats is read every 60 s while a tunnel runs and a Block
limit exists (15 s once such an app is ≥ 90 %, 5 min with the screen off). The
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

* Route callback: one hash-set lookup per new flow; a flow→UID map (≤ 4 096
  entries, cleared when full) only while a tunnel runs and a limit exists.
* Evaluation: 2 `querySummary` calls per distinct period window + 2 device
  summaries per budget, on one minimum-priority thread. Expected tens to a few
  hundred ms per pass depending on OEM and number of apps; the last pass time
  is shown on the Data Saver tab («Last check took N ms»).
* Cadence: 60 s / 15 s / 5 min only while a tunnel runs **and** a Block limit
  exists; otherwise only when the UI is open or the inexact, non-wakeup 30-min
  alarm fires. No service, no wakelock, no WorkManager.
* Overview: up to 31 × 2 device-summary calls per open, cached 60 s.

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
  `QuotaEvaluatorTest`, `DataSaverAndGuardTest` (pure JUnit) and
  `ConfigStoreTest` (Robolectric).
* Flutter: `test/data_manager_test.dart` (models, insights, all 5 languages ×
  Dark/Light screens, editors, channel calls), `test/zz_data_manager_shots_test.dart`
  (PNG review shots, `SHOT_LOCALE=fa|en|ru|zh|tk`).
* Device/emulator scenarios (real traffic stops, NetworkStats on OEMs,
  reboot, revoked access, battery): **not run** — see the branch report.
