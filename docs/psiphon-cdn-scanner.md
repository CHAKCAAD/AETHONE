# Psiphon «CDN only» — the one-tap edge scanner

Research notes and design for the scanner on the Psiphon settings page
(`lib/connection/cdn_scan/`, `lib/features/settings/psiphon_cdn_scanner_page.dart`).
Research snapshot: 2026-12-20.

## 1. What the core actually does with an edge

### Aether 2.5.0 (`aether/src/psiphon.rs`, `cli.rs`)

* `--psiphon-mode cdn` → `Shape::Cdn`: `LimitTunnelProtocols` =
  `FRONTED-MEEK-CDN-OSSH`, `FRONTED-MEEK-CDN-HTTP-OSSH`,
  `FRONTED-MEEK-CDN-QUIC-OSSH` (QUIC dropped when chained through a
  tunnel), `DisableTactics = true`.
* `put_cdn_fronting()` turns the three app settings into psiphon config:
  * `--psiphon-cdn-ips` (split on space/comma/semicolon) →
    `FrontedMeekCDNScanSpec.IPCandidates`;
  * `--psiphon-cdn-sni` → `FrontedMeekCDNScanSpec.SNIServerNames`
    (only when addresses are given);
  * `--psiphon-cdn-sets` → `FrontedMeekCDNScanBuiltInSets`;
  * `FrontedMeekCDNScanUseBuiltInSpec = true` **only when no addresses are
    given, or when sets are named**. *Addresses alone switch every built-in
    edge list off* — important for the apply design (§4).

### The pinned psiphon (CluvexStudio/psiphon-tunnel-core @ `2956a96`, `scripts/build_native.sh`)

Sources read:
* <https://github.com/CluvexStudio/psiphon-tunnel-core/blob/2956a96b56fe09b99e72a8eb4bed3e79d29e3543/psiphon/frontedMeekCDNScan.go>
* <https://github.com/CluvexStudio/psiphon-tunnel-core/blob/2956a96b56fe09b99e72a8eb4bed3e79d29e3543/psiphon/frontedMeekCDNScanBuiltIn.go>
* <https://github.com/CluvexStudio/psiphon-tunnel-core/blob/2956a96b56fe09b99e72a8eb4bed3e79d29e3543/psiphon/common/parameters/frontingSpec.go>
* <https://github.com/CluvexStudio/psiphon-tunnel-core/blob/2956a96b56fe09b99e72a8eb4bed3e79d29e3543/psiphon/dialParameters.go> (`applyFrontedMeekDialOverride`)

(The vendored `native/psiphon-tunnel-core` in this repo is an older tree
without the CDN scan; the build uses the fork above.)

Facts that decide the scanner:

1. **Candidate space** = every IP (single IPv4 or IPv4 CIDR) × (every SNI +
   one try *without* SNI). User candidates are tried first, then (if
   enabled) the built-in sets; candidates that succeeded in the last 7 days
   on this network are preferred, failures are skipped for 2 h.
2. **The dial**: `IP:443`, TLS profile `Chrome-83`, ALPN `http/1.1`, SNI =
   the candidate's name, Host header = the *server entry's own fronted
   host* (unchanged). Certificate verification accepts a chain valid for
   **any** of: the SNI, the IP, `a248.e.akamai.net`, `a.akamaized.net`,
   `a.akamaized-staging.net`, `a.akamaihd.net`, `a.akamaihd-staging.net`,
   `www.akamai.com` (`makeFrontedMeekCDNScanVerifyServerNames`).
   → On Akamai *any* SNI works as long as the edge answers with its default
   `a248.e.akamai.net` certificate — which it does for unknown names
   (measured: SNI `digikala.com` to `2.21.2.9` returns
   `CN=a248.e.akamai.net, O=Akamai Technologies` and `Server: AkamaiGHost`).
3. **Built-in sets** (names usable in `--psiphon-cdn-sets`):
   `legacy-android-overrides` (9 Akamai IPs from Shirokhorshid),
   `curated-fronting` (95 Akamai IPs + field-tested SNIs incl. Iranian
   names `digikala.com`, `aparat.com`, `snapp.ir`, `varzesh3.com`,
   `telewebion.com`, `bmi.ir`), `psiphon-akamai` (8 × /24), `fastly`,
   `psiphon-bunny` (bunny edge IPs, SNI `b-cdn.net` + two pull zones),
   `cloudflare`, `cloudfront`, `vercel`, `github`, `google`.

### Which CDNs still allow fronting (so are worth scanning)

The Host the core sends belongs to a Psiphon origin, the SNI to someone
else: the edge must route by Host regardless of SNI.

* Cloudflare blocks it (2015), Amazon CloudFront (2018, returns 421),
  Google (2018), Azure (2021/22), Fastly (Feb 2024; 421 on SNI≠Host):
  <https://www.risky.biz/fastly-to-block-domain-fronting-in-2024/>,
  <https://github.com/net4people/bbs/issues/309>,
  <https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/CNAMEs.html>,
  <https://faq.idcf.jp/faq/show/1582?site_domain=default> (Fastly 421).
  Measured here: Cloudflare edge, SNI `cdnjs.cloudflare.com`, Host
  `lickbash-nonal-nonink.psiphon3.net` → `403`.
* Akamai still serves fronted requests (meek's original front
  `a248.e.akamai.net`: <https://www.icir.org/vern/papers/meek-PETS-2015.pdf>;
  WWW'24 measurement: fronting feasible on Akamai,
  <https://dl.acm.org/doi/10.1145/3589334.3645656>). Psiphon's CDN mode, the
  Shirokhorshid overrides
  (<https://github.com/shirokhorshid/shirokhorshid-android>, `TunnelManager.java`)
  and the core's verify-name list are all Akamai-centred.
* bunny.net routes by Host: measured SNI `b-cdn.net` + Host
  `megram-supg-instem.b-cdn.net` (a pull zone from the fork's bunny set) →
  `Server: BunnyCDN-…`, `CDN-RequestPullSuccess: True`, origin body
  `404 page not found` (Go's default — a meek server's answer to a bare GET).

**Decision**: scan **Akamai** (primary) and **bunny.net** only. Cloudflare,
Fastly, CloudFront, Vercel, GitHub and Google edges would pass a TLS test
but cannot carry psiphon's fronted Host, so ranking them would mislead.

## 2. Candidate sources (`lib/connection/cdn_scan/cdn_edge_data.dart`)

| Source | Size | Why |
|---|---|---|
| Akamai seeds | 104 IPs | fork's curated + legacy lists (field-tested edges) |
| Akamai neighbours | random host in a seed's /24 | edges cluster; ~20 % hit rate measured |
| psiphon-akamai blocks | 8 × /24 | fork's own Akamai blocks |
| Akamai broad | 20 blocks of AS20940 (RIPEstat announced prefixes, ≥ /19, Apple relay 172.224/12 excluded) | diversity when known edges are blocked by address; ~10 % hit rate measured |
| bunny edges | 603 IPs | <https://bunnycdn.com/api/system/edgeserverlist/plain> |

Prefix source: <https://stat.ripe.net/data/announced-prefixes/data.json?resource=AS20940>.
Hit rates measured from the build sandbox (EU egress): seeds 18/48, seed
neighbours 10/48, broad AS20940 5/48 (TLS + `Server: AkamaiGHost`).

Sampling is random across subnets (never sequential): a source is chosen by
weight = prior × max(0.12, (hits+1)/(tries+3)) — a smoothed bandit, so the
sources that answer *on this network* get the probes, none starves — then a
random /24 inside the block, then a random host 1–254. At most 2 addresses
per /24 outside the curated lists; no address twice.

## 3. Probe (`cdn_probe.dart`) — what a «pass» proves

In-process, `dart:io` only (`RawSocket` + `RawSecureSocket`, the same
pattern as the SNI scanner's TLS fallback):

1. TCP connect `IP:443` (3 s).
2. TLS with `host: SNI`, ALPN `http/1.1` (4 s). Certificate: the platform
   verification for the SNI; when that fails, accepted only if the leaf is
   in date, not self-signed and its CN is one the **core** accepts (the SNI
   or an Akamai name). Dart exposes no SAN/chain verdict in
   `onBadCertificate`, so this second path is name-only — the HTTP check
   below then requires the CDN's own server software, which a censor's
   block page does not imitate.
3. `GET /` with `Host:` = another customer of the same CDN
   (`www.akamai.com` on Akamai, the bunny pull zone on bunny) (3 s); the
   reply must be HTTP/1.x with `Server:` containing `AkamaiGHost` /
   `BunnyCDN`. That proves the edge routes a *fronted* Host — what meek
   needs.

Latency = time to the reply headers (TCP + TLS + first HTTP round trip).
Each probe moves ~5–8 KB (TLS handshake with certificates + a small reply).

Outcomes: ok, timeout, unreachable, reset (DPI-style close), tlsError,
certRejected, httpError, wrongServer, cancelled.

Limitation: Dart's ClientHello is BoringSSL's, not the core's Chrome-83
uTLS one. A DPI that fingerprints the ClientHello could treat them
differently; in practice SNI/IP blocking dominates, which the probe does
measure.

## 4. Run, ranking, apply (`cdn_scanner.dart`, `cdn_scan_store.dart`)

1. **Names** (~20 probes): every SNI of each CDN against 2 known edges.
   Names that pass are used for the sweep (best first, every 4th probe the
   runner-up). A CDN with no passing name is dropped (bunny), except Akamai,
   whose sweep then rotates all names.
2. **Sweep**: 16 concurrent probes. A first pass queues a **retest** of that
   edge, served before new addresses; usable = ≥ 2 passes and ≥ 2/3 of the
   tries (one slip gets a tie-break try).
3. **Stop** (deterministic, first hit): 12 usable edges, 420 probes, 3 min,
   or no candidate left. Retests drain, then the top 10 get one more probe
   (stability). Offline: ≥ 90 % «unreachable» and nothing found.
4. **Rank**: usable first → fewer failures → median latency.
   Quality: < 350 ms excellent, < 800 ms good, else fair.
5. **Apply** (one tap, enabled from the first usable edge, also mid-scan):
   * `cdnIps` = top ≤ 10 usable, best first;
   * `cdnSni` = the names those edges passed with (≤ 3; a bunny edge always
     brings `b-cdn.net`, since bunny's certificate only covers its names —
     Akamai edges accept any name);
   * `cdnSets` = cleared (owner decision, 2026-12-20): with addresses set
     and no lists named, the core tries only the scanned edges, so no
     `--psiphon-cdn-sets` flag is passed. (An earlier version kept the
     CDN's built-in lists as a fallback.)
   * `psiphonFronting = cdn`.
   Snackbar «Undo» restores the exact previous four values; «Restore previous
   settings» (persisted) restores what the scanner first replaced.
6. **Persistence**: `shared_preferences` key `psiphon_cdn_scan_v1` — the top
   rows, probe count, time, and the replaced settings. Nothing about the
   network (SSID, public IP) is stored.

### Live check (build sandbox, EU egress, 2026-12-20)

The real `TlsCdnEdgeProber` + controller (`maxProbes: 150`) against the
internet: finished in **7.4 s**, 88 probes, 22 edges answered, 19 usable;
every Akamai name passed the name check here (an uncensored network). The
plan it produced:
`--psiphon-cdn-ips 169.150.249.163,23.62.230.175,…` (10),
`--psiphon-cdn-sni b-cdn.net,www.akamai.com,snapp.ir`,
and (at the time) `--psiphon-cdn-sets psiphon-bunny,psiphon-akamai,curated-fronting,legacy-android-overrides`;
apply now leaves the sets empty.
A Cloudflare address probed with an Akamai name fails at the handshake, as
it must. (The first live run used `Host: www.akamai.com` for the check and
every Akamai edge read «wrong server»: that site sits behind a bot wall that
drops the `Server` header — the check Host is now `a248.e.akamai.net`.)

Mixed results (Akamai + bunny) are applied together: the core pairs every
IP with every name, so a bunny edge with an Akamai name fails its
certificate check and costs one quick attempt, while an Akamai edge with
`b-cdn.net` still passes (Akamai's default certificate is on the core's
accepted list). The core's own 7-day success cache then prefers the pairs
that worked.

## 5. Routing while connected

Android: `TunPlan.applyScope` / `AppScopePlanner` always put the app's own
package outside the VPN (`addDisallowedApplication(self)` in all/disallow
mode; not in the allow-list in allow mode), so the scanner's sockets go
direct even while a tunnel runs — scanning is allowed while connected, the
apply takes effect from the next connect (the page says so).
Desktop builds in **tunnel** mode can capture the app's own sockets, so
there the scanner refuses to start (and stops a run) unless disconnected or
in proxy mode («Disconnect first» state).

## 6. Not changed

Default args for users who never open the scanner are byte-identical
(`test/fixtures/core_args_v106.json`); the scanner only writes the four
existing settings, and only on the user's tap.

## 7. mahsang

MahsaNG (GFW-knocker) v17 added «a powerful IP scanner designed for psiphon
cdn_fronting» on top of the Shirokhorshid/patterniha fronting work
(<https://github.com/GFW-knocker/MahsaNG/releases>). Its app source with
the scanner is not public; nothing was copied. What we take as an idea is
only the general shape (scan edges for the psiphon fronting core, feed the
winners back as overrides); the differences here are: no inputs at all,
name check first, retest-before-use, bounded run, one-tap apply with undo.
