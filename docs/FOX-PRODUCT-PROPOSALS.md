# Fox — ranked product / architecture proposals (Workstream H)

Base: `ci-bootstrap/v4.4` @ `2fab4b92`; Fox core `AETHONE-fox-core`
`m4.1-gate-username` @ `c2ce7a9` (Arman core vendored under
`third_party/arman/core`). Companion to `docs/IPV6-ROUTING-AUDIT.md`.

Facts the ranking relies on, all **[SRC]** (read in source, not run):

- Fox is TCP-only: UDP ASSOCIATE/BIND → REP 0x07; Mozilla carries only TCP
  ports `80, 443, 8080, 8443` and anything else gets REP 0x02
  (`internal/host/host.go:181, 551-553`, `internal/socks5/server.go`).
- The core classifies failures into app codes: `ECONFIG`, `EREGION`,
  `EQUOTA`, `EAUTH`, `EUPSTREAM` (`aethonebridge/bridge.go` `Classify`)
  plus finer codes (`refused, location_refused, sign_in, quota,
  not_entitled, region, no_network, unreachable`) mapped to SOCKS REPs
  (`host.go` `socksReply`).
- Guardian reports a quota (`Known, Unlimited, Limit, Remaining, ResetAt`,
  `bridge.go` `QuotaOf`), and the status carries it (`st.Quota`).
- `Refresh` handles new credential (no dropped tunnels), pass renewal, and
  network change (new upstream session) (`host.go` header).
- The app already has Hybrid routing (app/domain/wildcard/CIDR → tunnel,
  fail-closed `Refuse`), Smart Data Manager / `QuotaGuard`, IAPE failover,
  `NetworkWatch` events and fa/en/ru/tk/zh l10n.
- zeptun early-accept turns SOCKS refusals into connect-then-reset
  (audit G-2). Port 1823 collides with `kDefaultHttpProxyPort` (audit G-5) —
  **resolved in Fox cycle 2: Fox = 1824** (`FoxPorts.FOX_SOCKS` / Dart `kFoxSocksPort`,
  in `kReservedLocalPorts`; the Tor HTTP front default moved 1824 → 1826).

Scoring: **Impact** (user-visible benefit), **Cost** (engineering),
**SecRisk** (new attack/leak surface), **Rel** (reliability gain),
**Cx** (complexity), **Live** (needs a live Guardian account to build and
verify). Scale L/M/H. **Safe w/o account** = can be built and fully
unit-tested against fakes/fixtures now; live verification may still be
needed before release.

## Ranking

| Rank | Proposal | Impact | Cost | SecRisk | Rel | Cx | Live | Safe w/o account |
|---|---|---|---|---|---|---|---|---|
| 1 | H-1 Resolve the 1823 port collision + Fox mode = `tcpOnly` (port part DONE in cycle 2: Fox = 1824) | H (blocker) | L | L | H | L | none | **Yes** |
| 2 | H-2 User-facing error text (fa/en + others) from core codes | H | L | L | M | L | low | **Yes** |
| 3 | H-3 Eligibility / region preflight | H | M | L | H | M | medium | **Yes** (logic + UI on fixtures) |
| 4 | H-4 Auto auth recovery (refresh → reauth prompt) | H | M | **M** | H | M | high | Partly (state machine yes; FxA flows no) |
| 5 | H-5 Quota-aware routing + Hybrid "Fox only for selected domains when quota is low" | H | M | L | M | M | medium | **Yes** (policy on fake quotas) |
| 6 | H-6 Health scoring for Fox in IAPE | M | M | L | H | M | low | **Yes** |
| 7 | H-7 Network-change behaviour (`Refresh(network_change)`, v6-only handling) | M | L | L | H | L | low | **Yes** (wiring); device test needed |
| 8 | H-8 Lifecycle efficiency (lazy start, idle stop, `:fox` process reuse) | M | M | L | M | M | low | **Yes** |
| 9 | H-9 Fox-mode `tcp_early_accept = false` | M | L | L | M | L | none | **Yes** (device A/B needed) |
| 10 | H-10 Port allow-list hinting in UI/Hybrid | L | L | L | L | L | none | **Yes** |

## Details

### H-1 Port + mode hygiene (do first)
- **What.** Give Fox a reserved port that cannot collide: either add 1823
  to `kReservedLocalPorts` and move `kDefaultHttpProxyPort` (migrate a
  stored 1823), or use 1824 for Fox. **Decided (owner, cycle 2): 1824 for
  Fox**, `kDefaultHttpProxyPort` stays 1823, 1824 is in `kReservedLocalPorts`
  and the Tor HTTP front default moved 1824 → 1826 (M4.3 port plan 2: a
  stored 1824 is never silently rewritten; see docs/PORT-PLAN.md). Still open: start the Fox mode with
  `tcpOnly = true` so zeptun refuses UDP with ICMP at the TUN (QUIC falls
  back at once) instead of per-flow SOCKS REP 0x07.
- **Why.** A WARP user with the HTTP proxy on would break Fox (or the
  reverse) silently.
- **Where.** `lib/connection/core_pro_settings.dart:75-79`, the Fox mode
  table and SocksTarget; JVM/Dart tests for the reservation.

### H-2 Error text (fa/en first)
Map core codes to short, actionable messages; never show raw errors
(the core already redacts secrets via `errInfo`).

| Code | en | fa |
|---|---|---|
| `EREGION` / `region` / `location_refused` | Fox isn't available in your current region. Try another protocol. | فاکس در منطقهٔ فعلی شما در دسترس نیست. پروتکل دیگری را امتحان کنید. |
| `EQUOTA` / `quota` | Fox's data allowance is used up. It resets {date}. | سهمیهٔ دادهٔ فاکس تمام شده است. در {date} دوباره فعال می‌شود. |
| `EAUTH` / `sign_in` / `not_entitled` | Your Fox sign-in has expired. Sign in again to continue. | ورود شما به فاکس منقضی شده است. برای ادامه دوباره وارد شوید. |
| `no_network` | No internet connection. Fox will reconnect automatically. | اتصال اینترنت برقرار نیست. فاکس به‌طور خودکار دوباره وصل می‌شود. |
| `unreachable` / `EUPSTREAM` | Couldn't reach Fox's servers. Retrying… | دسترسی به سرورهای فاکس ممکن نشد. در حال تلاش دوباره… |
| `ECONFIG` | Fox settings are invalid. Reset Fox settings. | تنظیمات فاکس نامعتبر است. تنظیمات فاکس را بازنشانی کنید. |
| port refused (REP 0x02) | Fox carries web traffic only (ports 80/443/8080/8443). | فاکس فقط ترافیک وب را عبور می‌دهد (پورت‌های ۸۰، ۴۴۳، ۸۰۸۰ و ۸۴۴۳). |

Strings are drafts for the l10n reviewers (`docs/l10n-review-status.md`).
Safe without an account: pure mapping + golden tests.

### H-3 Eligibility / region preflight
Before offering Fox (and before IAPE picks it), run a cheap preflight:
stored credential present, last known `EREGION`/`EAUTH` within a TTL,
quota not exhausted. Show Fox as "unavailable here" instead of letting the
connect fail. The decision logic and UI states can be built on fixtures;
the real Guardian region answer needs a live account. Low security risk
(reads cached state only, no new network calls unless the user asks).

### H-4 Auto auth recovery
State machine: `EAUTH` on start or mid-session → one silent
`Refresh(credential)` with the stored refresh token → if it fails, a
single non-blocking "sign in again" prompt; never a loop. Keep tunnels open
during a credential swap (the core supports it). **Security:** tokens stay
in the existing secure store; no token in logs (core redaction already).
Rate-limit attempts so a revoked account cannot be hammered. Live account
needed to verify the FxA refresh path; the state machine and backoff are
unit-testable now.

### H-5 Quota-aware routing / Hybrid integration
- Read `Quota{Remaining, Limit, ResetAt}` from status; expose it to
  `QuotaGuard` / Data Manager.
- Policy: above a threshold Fox may be the default route; below it (e.g.
  < 15 % or < N MB) Hybrid switches to **"Fox only for selected domains"**:
  the user's chosen domains/wildcards route to Fox, everything else to the
  previous default tunnel. At 0 → Fox rules `Refuse` (fail-closed, existing
  semantics) or fall back to the default tunnel, as the user chooses
  explicitly, never silently.
- Fits the existing `HybridPolicy` model (rules name a tunnel; an absent
  tunnel → Refuse). Buildable against fake quota values now; thresholds
  must be tuned with real quota sizes (live).

### H-6 Health scoring
Score Fox per network (handle/linkKey) from connect latency, REP failures
by code, reset-after-connect rate and upstream errors. Feed IAPE so a
region/quota/auth failure removes Fox from candidates for that network
instead of burning failover budget. Pure, testable on recorded sequences.

### H-7 Network-change behaviour
On `switched` (and `link-changed` with a family change), call Fox
`Refresh(network_change)` rather than a full restart (the core keeps the
pass). On v6-only without CLAT, make sure `dns_system_fallback` is on or a
v6 DoH literal is configured (audit G-3), and use the ignored `v4`/`v6`
flags from `NetworkWatch` (audit G-4). Debounce with the existing flap
logic. Device test required on a v6-only carrier.

### H-8 Lifecycle efficiency
Start the `:fox` core only when Fox is a route (default or Hybrid target).
Stop it after an idle period when it is only a Hybrid target with no flows.
Reuse the running core across retargets (the native retarget path exists
for SOCKS targets). Measure with `docs/battery-measurement.md`.

### H-9 Early-accept off for Fox
See audit G-2: refusals become connect failures that apps can retry.
One-line TOML change in the Fox mode only; A/B on device.

### H-10 Port allow-list hinting
In Hybrid rule editing and connection details, flag that non-web ports
(SSH, mail, games) will not work through Fox, and suggest routing those
apps/domains to another tunnel.

## Buildable now without a live Guardian account
H-1, H-2, H-5 (policy part), H-6, H-7 (wiring), H-8, H-9, H-10, and the
logic/UI of H-3 and the state machine of H-4. Needs a live account before
release: H-3 real region answers, H-4 FxA refresh/re-auth, H-5 threshold
tuning, and Fox's IPv6-literal CONNECT behaviour (audit §5.6).
