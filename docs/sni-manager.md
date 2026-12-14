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

Duplicates are checked after canonicalisation: trim, map the ideographic
full stops, lower-case, NFC, strip the root dot, and convert IDN to an
`xn--` A-label. The core only accepts ASCII, so valid Unicode names are
converted. Since 2.1, invalid ones are refused (see "IDN" below).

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

The fallback is used when there is no saved identity or the core is not
embedded. Since SNI Scanner 2.1, no probe of any kind runs while a tunnel
is up or starting. It has always accepted the gateway's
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

## SNI Scanner 2.1 hardening

### Environment gate (`aether_process_gate.dart`)

What the pinned core (Aether v2.5.0, `88393a60`) actually does:

| Call | What happens on the calling thread | When the environment is read |
|---|---|---|
| `aether_identity_open` | parses JSON, spawns a job | inside the job (`api::open_identity`, through `settings::var`). The job ignores cancellation (`spawn_job(move \|_\| …)`). |
| `aether_verify_start` | parses JSON, spawns a job | inside the job, lazily (e.g. `quic.rs masque_sni()` per handshake). Cancel is honoured at once (`api.rs guard`, biased select). |
| `aether_core_start` | parses the JSON argument list, spawns a job | `run_with` resets the settings table, parses the CLI **inside the job**, then reads the environment for every key the CLI did not set, for the whole run. |

`settings.rs` falls back to `std::env::var` (libc `getenv`), and a
`setenv`/`unsetenv` that races a `getenv` is not thread-safe. Returning
from an FFI call is therefore **not** enough to release a lock.

One process-wide gate is shared by the connect path
(`PlatformEngineAdapter`) and the SNI probe:

* **Probe:** takes the gate before `aether_identity_open` and keeps it
  until the verify job is `done` (or `cancelGrace`, 3 s, after
  `aether_job_cancel`) and its plants are restored. A cancelled or
  timed-out identity open goes to a bounded reaper, which frees the
  identity and the job. The gate stays held until the reaper finishes.
* **Connect:** takes the gate before `clearAetherEnvironment()` and keeps
  it while its core job exists (the core reads the environment for the
  whole run). It is released in `_hardCleanup` after the job is
  freed, and on every failure that leaves no job (`_emitFail`).
* A connect **preempts** a probe: the probe's job is cancelled at once and
  the connect waits for the release. After `coreWaitBudget` (8 s) the
  connect takes the gate over: the stuck probe's lease stops being current,
  so its late `finally` neither restores the environment nor releases the
  connect's gate.
* A probe is refused while a core holds or waits for the gate.
* The probe restores exactly the names it planted, to the values they had
  before. It does this only while its lease is current.

### Lifecycle and VPN state

* The identity-open job and the verify job are both the probe's active job,
  so Cancel reaches both. Waits race the abort signal.
* `aether_job_free` runs on every road. A late identity is freed and never
  used, and no verify starts after a cancel.
* The SNI page listens to the `ConnectionStore`. As soon as the state leaves
  `disconnected`, the scan is cancelled. No probe (core or TLS) starts in
  any other state, and the scan card says why. The listener is removed on
  dispose.

### TLS fallback classification

* `networkError`: no route, unreachable network or host, network down,
  DNS failure, refused TCP connect.
* `timeout`: TCP connect or handshake ran out of time.
* `blocked`: the handshake was reset (ECONNRESET/EPIPE) or closed by the
  path right after the ClientHello.
* `handshakeError` (new): any other TLS failure (alert, protocol, unknown).
  It is not claimed to be a block.
* Cancel closes the `RawSocket` under a pending handshake at once. Before
  2.1, a `Socket` handed to `SecureSocket.secure` was detached and was not
  released until the handshake timeout.

### IDN

* `sni_idna.dart` implements the IDNA2008 validity rules (RFC 5891–5893):
  PVALID by category and NFKC stability, the §2.6 exceptions, CONTEXTO,
  conservative CONTEXTJ (ZWNJ only between joining-script letters, ZWJ
  refused), and the Bidi Rule. It uses `unorm_dart` 0.3.4 (MIT, pure Dart,
  no dependencies, about 256 KB of source) for NFC/NFKC. pub.dev has no
  maintained pure-Dart IDNA2008/UTS 46 package, only Punycode codecs and
  the native-ICU `icu_kit`.
* `test/sni_idna_corpus.dart` holds about 90 hand-picked and 500 random
  labels with reference outcomes from Python `idna` 3.21 (strict IDNA2008,
  after `lower()` + NFC). Two documented divergences, both on the safe
  side or the UTS 46 mapping: Σ → σ (Python applies Final_Sigma), and
  U+037F, which Dart cannot lower-case and therefore refuses.

