# Family Shield — content sources (phase 1 + phase 2 updater)

Status: pipeline code + registry implemented and unit-tested (`ContentSources.kt`). **No list is
bundled into the APK.** Phase 2 (section 3): the lists are fetched and updated on the device through
the user's tunnel (`ShieldListUpdater.kt`, `ShieldLists.kt`, `ShieldHttp.kt`).

## 1. Sources and licences

All URLs answered HTTP 200 on 2026-11-26. Licences were read on the projects' own pages during phase 0
(HaGeZi `LICENSE`, OISD FAQ + `sjhgvr/oisd`, StevenBlack `license.txt`, Phishing.Database `LICENSE`,
UT1 official page).

| Source | Licence | Used for (category) | Format → semantics | Bundle in APK? |
|---|---|---|---|---|
| HaGeZi TIF `wildcard/tif-onlydomains.txt` | GPL-3.0 | malware (mandatory) | domains → name + subdomains | allowed (GPL-3.0 ⊂ AGPL-3.0 app) |
| HaGeZi `gambling`, `nsfw`, `social`, `doh-vpn-proxy-bypass`, `anti.piracy` (`-onlydomains.txt`) | GPL-3.0 | gambling, adult, social, bypass, piracy | domains → root | allowed |
| HaGeZi compact cuts `tif.mini`, `tif.medium`, `gambling.mini` (added 2026-12-09) | GPL-3.0 | malware, gambling | domains → root | allowed |
| OISD nsfw `https://nsfw.oisd.nl/domainswild2` | GPL-3.0 | adult | domains (wildcard, "blocks subdomains") → root | allowed |
| StevenBlack `alternates/{gambling,porn,social}-only/hosts` | MIT | gambling, adult, social | hosts → exact name | allowed |
| Phishing.Database `phishing-domains-ACTIVE.txt` | MIT | phishing (mandatory) | one host per line → exact | allowed |
| UT1 (Université Toulouse Capitole) via `olbat/ut1-blacklists` mirror: adult, gambling, dating, drogue, agressif, dangerous_material, games, chat, vpn, doh, phishing, malware, warez, social_networks, **child** (positive list) | **CC BY-SA 4.0** | all age categories; `child` → `kids_safe` | domains → root | **no** — built on the device; any distributed derivative must be CC BY-SA 4.0 with attribution |
| URLhaus (abuse.ch) | terms of use, not an open licence | — | — | **never** (not fetched, not bundled) |

Attribution strings are stored per source (`Source.attribution`) and recorded in every DB manifest.

## 2. Pipeline

```
fetch (through the user's tunnel) → parse(format) → validate → dedupe → CategoryDatabase
   → ShieldCompiler (active profile) → snapshot → native validate → atomic swap
```

* **parse:** comments (`#`, `!`), blank lines, localhost/broadcast entries skipped; every name through
  `DomainNames.normalize` (IDN → punycode, lower case, label rules); single-label names dropped.
* **validate:** per-source minimum entry count (a truncated download is refused) and a shrink guard
  (a list that lost more than half of its previous size is refused). Refused sources keep their
  previous version.
* **dedupe:** category masks OR-ed per name across lists; exact (hosts) entries already covered by a
  root entry with the same categories are dropped.
* **versioning:** per-source SHA-256 + count + fetch time + licence in a manifest; DB version = first
  16 hex of SHA-256 over the sorted per-source digests.
* **rollback:** `ContentSources.Versions` keeps the active and the previous version; a new DB becomes
  active only after it compiled into a valid snapshot.
* **size:** the compiler keeps only bits the active profile can act on (enabled + positive categories),
  so a snapshot never carries categories the child's profile ignores.

## 3. Phase 2 — on-device list updater (implemented 2026-12-09)

Root cause it fixes: `FamilyShield.categoryDb` was never assigned, so every armed snapshot held the
parent's rules only (device log `shield armed: profile=child gen=5 domains=0 cidrs=0 apps=0`).

### 3.1 Transport — through the user's tunnel

AETHONE's own uid is **outside** its VPN (`AethoneVpnService`: `addDisallowedApplication(packageName)`;
in per-app "allow" mode it is implicitly outside; zeptun's `protect()` is the second loop guard). A
plain `HttpURLConnection` would therefore leave through the physical network — unfiltered by the
tunnel and visible to the local network. The updater instead dials the running core's **local
SOCKS5 listener** (`127.0.0.1:<tunnel port>`, the port zeptun relays the TUN into), offering
no-auth + RFC 1929 with the loopback-gate session credentials (`LoopbackSession.current().credentials`,
user `aethone` + session secret): Aether's in-core gate admits our socket as own-process and answers
"no auth"; Psiphon's / Lantern's listeners demand the secret and get it. CONNECT is by **name**
(ATYP 3), so DNS also resolves at the far end. Then TLS (SNI, endpoint identification `HTTPS` +
Android's default hostname verifier) and a minimal HTTP/1.1 GET (`ShieldHttp`: chunked / length /
close bodies, gzip, `If-None-Match` / `If-Modified-Since`, ≤3 https-only redirects, 64 MiB cap).

**No tunnel → no fetch.** The design fetches only through the user's own tunnel; with no tunnel the
caches stay in force and the next tunnel start re-checks. Proxy mode (no TUN) does not fetch.

### 3.2 Update run (`ShieldListUpdater.update`)

1. Sources come from `DEFAULT_PLAN` (priority order, below) — every one is a registry entry; URLhaus
   is never fetched. Downloads whose estimated size can not fit the budget (plan estimate, or the
   cached count; 30 % overlap headroom) are skipped (`not-fetched:over-budget`).
2. The body is **streamed**: line → `ContentSources.parseLine` → normalized name → `<id>.new.gz`;
   raw SHA-256 computed on the fly. No list is ever held in memory as text.
3. Validation: `ContentSources.rejectReason` (minEntries + shrink guard vs. the cached count). A
   failed / truncated / shrunk / refused source keeps its previous cache.
4. Database: caches merged in plan order (masks OR-ed, exact entries under a root of the same
   categories dropped) within the entry budget; a source that does not fit is `over-budget` (its
   cache is kept for a larger budget).
5. Install: `FamilyShield.categoryDb = db` + `FamilyShield.applyLive(event = null)` (compile →
   native validate → atomic swap → `zeptun_revalidate_flows`). With no running shield the database is
   compile-checked against the active profile. Refused → staged files dropped, the previous caches
   rebuilt and installed again.
6. Commit: `<id>.list.gz` → `<id>.list.gz.prev` (rollback slot, `ShieldListUpdater.rollback`), staged
   → current; `manifest.json` (DB version + previous version via `ContentSources.Versions`, per
   source: url, licence, attribution, raw sha256, entries, inDb, status, ETag / Last-Modified) and
   `ATTRIBUTION.txt` (every list in the DB). Log: `lists updated: … <id>=<entries>/<inDb>:<status>`.

Storage: `filesDir/shield-lists/` (app-private; ~3 MB gzip for the 256 MB-heap plan, ~5 MB for 512 MB).

### 3.3 Start-up and scheduling

* **Load before arming:** `ShieldLists.preload` (VpnService.onCreate, ShieldChannel.register; only when
  the shield is enabled) reads the caches on a background thread; `FamilyShield.prepareStart` waits
  for it (`awaitLoaded`, ≤ 8 s) before compiling, so the first armed snapshot already has the lists. A
  load that finishes later applies live.
* **Scheduler:** in-process, tied to the tunnel (not WorkManager: a job woken with no tunnel could not
  fetch by design, and the app has no WorkManager dependency). On every tunnel up: a check after
  20 s, then every 6 h; an update runs when the shield is enabled and the DB is empty or the last
  success is ≥ 24 h old. Enabling the shield (`setEnabled`) with an empty DB triggers a run at once.
* Status: `status().lists` and channel method `listsStatus`; self-test receiver `lists-update` /
  `lists-status`.

### 3.4 Size budget and source choice

There is no hard snapshot limit below 4 GiB (native `Snapshot.parse` checks u32 counts and exact
layout; the Kotlin builder refuses > `Int.MAX_VALUE`), so **memory** is the limit. Measured on a JVM
with the real lists (2026-12-09): ~110 B per name in the database, ~250 B more at the compile peak
(TreeMap spec + snapshot bytes; the builder no longer keeps per-name byte arrays / stream copies and
the reader checksums without copying), and an update briefly holds the old and the new database.
Budget = heap limit / 600 B, clamped to 150k–1.5M names (`budgetFor`): ~447k names on a 256 MB heap,
~895k on 512 MB.

Full lists would not fit: HaGeZi TIF 825k, HaGeZi gambling 696k, OISD nsfw 449k,
Phishing.Database 393k, UT1 adult several million (the mirror split it into `domains.0/.1/.2`;
the registry URL answers 404). Priority order for the child profile:

| tier | sources |
|---|---|
| core (fits 256 MB) | HaGeZi TIF **mini** (mandatory malware/threats, also covers much phishing) → HaGeZi NSFW → HaGeZi gambling **mini** → HaGeZi bypass → HaGeZi social → UT1 dating, drogue, agressif, dangerous_material, chat, social_networks, vpn, doh, child → StevenBlack gambling, social, porn → HaGeZi anti-piracy → UT1 warez, gambling, games |
| large heaps | HaGeZi TIF medium → Phishing.Database → OISD nsfw → HaGeZi gambling (full) → HaGeZi TIF (full) |
| not planned | UT1 adult (size + 404), UT1 phishing / malware (~245k each, duplicate the mandatory feeds), URLhaus (licence) |

Result at 256 MB: ~409k names (snapshot ~27 MB, update ~3 s on a desktop JVM); HaGeZi anti-piracy
falls out of the budget there. At 512 MB: ~670k names incl. TIF medium. Phishing.Database (the only
dedicated phishing feed) only fits large heaps — on smaller ones phishing relies on HaGeZi TIF.

### 3.5 Still open

HaGeZi DoH **IP** lists (path not verified), UI for licences/attribution (data is in the manifest
and `ATTRIBUTION.txt`), false-positive reporting, an on-disk compiled snapshot cache (would avoid
re-reading the lists at start), device / emulator proof of the SOCKS path on every core.
