# SNI Manager 2.0 (MASQUE server names)

Settings → Core → «SNI اتصال» opens «مدیریت SNI». This page manages the
names the MASQUE handshakes send (`--masque-sni`).

## Core facts (pinned Aether v2.5.0, `88393a60`)

| Question | Answer (source) |
| --- | --- |
| Where does multi-SNI live? | `aether/src/sni.rs` (`parse`, `order`, `candidates`, `adopt`); read through `AETHER_MASQUE_SNI` / `--masque-sni a,b,c`. |
| How does the list behave? | The names are tried **in order**. A scan tries some gateways with the other names of the list, and the run adopts the one that answered (`adopt` moves it first). So **order matters**. The app keeps the order the user picked. |
| Is the cap of 6 enforced natively? | **No.** The core has no cap. It parses any number of names and drops duplicates. The cap (`kMaxMasqueSnis = 6`) is enforced by the app in three places: `toggleSni`, `CoreSettings.fromJson` and `CoreSettings.effectiveMasqueSnis`. |
| What does the core accept? | `quic.rs masque_sni_of` + `dns.rs valid_domain`: ASCII labels `[A-Za-z0-9_-]`, 1..63 bytes each, ≤253 bytes total, one trailing root dot stripped. An IP address, a port, a scheme or a wildcard is refused (the core refuses to start). |
| Is there a native "scan SNIs" API? | **No.** There is no batch SNI scan, no progress callback and no event stream. Each name is checked with the existing FFI call `aether_verify_start(identity, {peer, transport:"masque"})`, with `AETHER_MASQUE_SNI=<name>` planted for that call. The result is read with `aether_job_poll` (100 ms polls, bounded) and cancelled with `aether_job_cancel`. |
| Concurrency | **1.** The variable is process-wide, so two checks cannot run at the same time. |
| Does the SNI change the Host/authority? | No. The core test `the_masque_handshakes_send_the_masque_sni_and_keep_the_authority` (modes/masque.rs) covers this. The app does not touch the authority, the peer or certificate pinning. |

## Three separate states

* **Available**: the recommended presets (`kMasqueSniPresets`, the core
  default `www.cloudflare.com` among them) plus `CoreSettings.customSnis`
  (`CustomSni{id, host, addedAt}`). The id stays the same when the name is
  edited.
* **Selected**: `CoreSettings.masqueSnis`, the single source of truth.
  It is ordered, canonical, has no duplicates and holds at most 6 names.
  It may be empty (0/6). A connect then still sends the app default
  `chatgpt.com`, because the core needs a name.
* **Scan results**: `SniScanController` records, keyed by canonical host
  name. They are stored under the separate prefs key
  `aethone.sni.results.v1` with host, status, latency, method, a short
  detail and the time. Nothing else is stored: no SSID, BSSID, MAC or IP.
  A result reads as **stale** after 30 minutes. A result never changes the
  selection.

## Validation (before anything reaches the core)

`validateSniInput` rejects each of these with its own message: empty,
scheme, path, query or fragment, port, wildcard, IP literal (v4, v6,
bracketed, or with a port), whitespace, too long (>253), empty label,
label too long (>63), a bad character, a hyphen at the edge of a label, no
dot, an all-numeric TLD, and duplicates.

Duplicates are checked after canonicalisation: trim, lower-case, strip the
root dot, and convert IDN to an `xn--` A-label with RFC 3492 punycode. The
core only accepts ASCII, so Unicode names are converted rather than
refused.

## Scan

* A single test and a group scan ("scan selected names") share one runner.
* While a run is going, a test request joins that run. The same name is
  never queued twice, so no second job starts.
* Statuses:
  * `valid`: the core's gateway verify passed.
  * `reachable`: only the TLS fallback ran, and its handshake completed.
    This is reachability, not validation.
  * `blocked`, `timeout`, `networkError`, `coreError`, `cancelled`.
* The verify timeout is 15 s by default, clamped to 5–30 s.
* After a network error the runner retries once. It never retries
  endlessly.
* Cancel calls `aether_job_cancel` on the running job, or destroys the
  socket on the TLS fallback. Finished results stay. The name that was
  running and the queued names read `cancelled`. The run's generation
  token moves on, so a late answer is dropped. A new run waits until the
  cancelled probe has unwound, so two probes never run at once.
* Leaving the page cancels the run. No scan runs in the background, and
  nothing scans automatically.

### TLS fallback note

The fallback is used when there is no saved identity, a tunnel is up, or
the core is not embedded. It has always accepted the gateway's
certificate: the MASQUE gateway never holds a certificate for an arbitrary
front name, so it is a DPI reachability probe. SNI Manager 2.0 does not
change this. It also never shows such a pass as "valid". The real connect
keeps the core's own pinning (`--tls-verify`).

## What "valid" does not mean

"Core verified" means the core's quick gateway check (TLS with that SNI
plus h2 CONNECT-IP plus the data-plane check against the pinned gateway)
passed on the current network at that time. It does not prove that a full
tunnel will work later or on another network. The page says this.

## Migration

* An older v3 blob with a selected name that is neither a preset nor a
  known custom entry turns that name into a custom entry, with the
  deterministic id `m-<host>`. It stays available after it is deselected.
  The order and all six picks are kept.
* An older v3 blob's empty or garbage list still falls back to the
  default. Only a blob written by the manager (one that carries
  `customSnis`) can hold an empty selection.
* v1 and v2 migrations are unchanged.
