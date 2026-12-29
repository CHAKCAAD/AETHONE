# Aether Pro settings: every core option, classified

Core pin: **Aether v2.5.0**, commit `88393a60b4976f334446ce59f125fa7426fa4ec7`.
The source of truth is `aether/src/cli.rs` (USAGE + `parse_args`); semantics,
defaults and valid values were checked in the files named per row.

The Pro hub lives on the core settings page (Settings, Aether Core, the
expert toggle). Its category pages are `lib/features/settings/core_pro_pages.dart`;
the model is `lib/connection/core_pro_settings.dart` (blob key `pro`);
the CLI / env folding is `AetherArguments.proArgs` / `proEnv` in
`lib/connection/platform_engine_adapter.dart`.

## Rules every new option follows

* **Default = the core's own default; nothing is passed while it holds.** A fresh
  `CoreSettings` and every pre-Pro blob produce byte-identical arguments and
  environment to 1.0.6 (`test/core_pro_settings_test.dart` replays 1008 frozen
  arg lists from `095f7d4c`: 12 blobs x 6 legs x 7 overlays x 2 pins, directly
  and after a schema-4 re-save).
* **Validated before it is passed.** An invalid value shows an inline error
  and is never folded, so it cannot be the reason the core refuses to start
  (`tls.rs check_tls_options`, `account.rs check_api_settings`,
  `nat64.rs check_setting`, `modes/endpoints.rs nested_endpoints_of` all refuse
  a start on a malformed value, on every protocol).
* **Gated to where the core reads it.** "Running leg" mirrors `protocolArgs`
  (AUTO = MASQUE; reverse modes turn WireGuard / GOOL Classic into MASQUE;
  tor-only / psiphon-only have no WARP leg). HTTP/2 = the user's switch or a
  reverse mode (lib.rs sets `AETHER_MASQUE_HTTP2=1` there).
* Env-only tunables are planted with `setAetherEnvVar` **after** the
  `clearAetherEnvironment()` sweep of every connect (all names are in the
  `aetherEnvVars` inventory, so none outlives its session). The core runs
  in-process on Android and on the desktops; 2.5.0's `settings::var` falls back
  to the process environment (`std::env::var`) for every key the CLI did not
  set, which reads the bionic `setenv` on Android and `SetEnvironmentVariableW`
  on Windows (aether_env.dart's two backends).
* Blob: schema 4 is written under `schema: 4` and `pro: {...}`; the `v` key
  stays **3** on purpose, because a 1.0.6 reader resets *every* setting on an
  unknown `v` (`fromJson` accepts only 1, 2, 3). With `v: 3` it reads all its
  own keys (all still written, `chromeFingerprint` included) and ignores
  `pro` / `schema`. The new reader accepts v 1..4.

## A. Exposed new in Pro mode

| Option / variable | Where in the app | Gate (folded only when...) | Default (not passed) | Validation | Source checked |
|---|---|---|---|---|---|
| `--http-proxy 127.0.0.1:<port>` | Network & endpoints | a WARP leg runs | off; proposed port 1823 | 1024..65535, never 1819..1822 (SOCKS, tor-bind, psiphon-bind, Lantern) nor 1824 (Fox) | modes/mod.rs http_proxy_listen; socks.rs (Family Shield gate covers it: own-process only) |
| `--exit-loc-secs` | Network & endpoints | a WARP leg runs | 60 | 10..3600 | exitloc.rs interval_from_env |
| `--stats`, `--stats-secs` | Diagnostics | always | off / 60 | 5..3600 | stats.rs |
| `--wg-peer` | Network & endpoints | running leg WireGuard or GOOL Classic | scan | ip:port | modes/wireguard.rs, endpoints.rs wiw_endpoints_with_fallback |
| `--gool-peer` | Protocol hops | running leg GOOL (over MASQUE) | registration's endpoint, port 2408 | ip:port | modes/gool.rs gool_inner_peers; cli.rs also sets AETHER_PROTOCOL=gool (harmless: leg is gool) |
| `--nat64 off` / `NL,GB` / `/96` prefixes | Protocol hops (overrides the simple view's single country; a wheel pick returns it to "As simple view") | running leg GOOL | auto | countries from nat64.rs PUBLIC; IPv6 /96 only | nat64.rs parse / parse_prefix |
| `--wiw-outer`, `--wiw-inner`, `--wiw-scan` | Protocol hops | running leg GOOL Classic only (naming a hop selects classic gool, prompt.rs protocol_without_asking / gool.rs gool_classic) | scan | ip:port, the two IPs different (endpoints.rs SameEdge); scan suppresses the hops | modes/endpoints.rs |
| `--mim-outer`, `--mim-inner`, `--mim-scan` | Protocol hops | running leg MIM only | scan | as above | modes/endpoints.rs |
| `--keepalive` | Protocol hops, WireGuard | running leg WireGuard / GOOL Classic | 5 | 1..120 | modes/wireguard.rs wg_keepalive_secs |
| `--no-profile-retry` | Protocol hops, WireGuard | running leg WireGuard / GOOL Classic | retry on | | modes/wireguard.rs wg_profile_candidates |
| `--opener auto|stun|quic-v2|off` | MASQUE transport | MASQUE hop (masque, gool, mim) over HTTP/3 | auto | enum | opener.rs choices; `--no-quic-v2` (existing switch) only trims `auto`, so the two never contradict; a note says so |
| `--h2-peer` | MASQUE transport | MASQUE hop over HTTP/2 (switch or reverse mode) | scanned peer | ip:port | masque_h2.rs h2_peer |
| `--no-data-check` | MASQUE transport | a WARP leg runs | check on | | masque.rs, wireguard.rs |
| `--validate-secs` | MASQUE transport | a WARP leg runs | 10 | 1..120 | masque.rs, modes/wireguard.rs |
| `--startup-secs` | MASQUE transport | MASQUE hop | 30 | 5..300 | modes/masque.rs |
| `--reconnect-secs` | MASQUE transport | a WARP leg runs | 2 | 1..60 | modes/masque.rs, modes/wireguard.rs |
| `--insecure` | Encryption & TLS (danger note: the MASQUE gateway stays pinned) | always (Zero Trust sign-in, bridge fetches, WARP API, DoH) | off | | tls.rs insecure / verify_web |
| `--ech-domain` | Encryption & TLS | ECH = auto | cloudflare-ech.com | domain name | dns.rs domain_variable |
| `--tls-cert-compression` | TLS fingerprint lab | always (every TLS handshake: MASQUE H2/H3, WARP API, ECH DoH) | none | zlib/brotli/zstd, no repeat | tls.rs offer_cert_compression |
| `--tls-alps new|old` | TLS fingerprint lab | always | none | enum | tls.rs alps_new_codepoint |
| `--tls-ciphers` | TLS fingerprint lab | always | Chrome's `ALL:!aPSK:!ECDSA+SHA1:!3DES` | BoringSSL names / rule words (strict list) | tls.rs set_tls12_ciphers |
| `--tls13-ciphers` | TLS fingerprint lab | always | BoringSSL order | the 3 standard names, no repeat | tls.rs tls13_cipher_ids |
| `--tls-groups` | TLS fingerprint lab | always | `P-256:X25519:P-384` | P-256/384/521, X25519, X25519MLKEM768 (+ aliases), no repeat | tls.rs set_groups |
| `--tls-key-shares` | TLS fingerprint lab | always | Chrome's choice | subsequence of the groups, in order, once | tls.rs set_key_shares |
| `--tls-sigalgs` | TLS fingerprint lab | always | BoringSSL's | BoringSSL names (md5_sha1 refused) | tls.rs sigalg_ids |
| `--tls-trust-anchors` | TLS fingerprint lab | always | none | dotted relative OIDs, no leading zero, u64 arcs | tls.rs trust_anchor_ids |
| `--tls-server-padding` | TLS fingerprint lab | always | none | 0..65535 | tls.rs server_padding |
| `--disable-grease`, `--enable-grease-sigalgs`, `--enable-ech-grease`, `--disable-ocsp-stapling`, `--disable-sct`, `--disable-session-ticket`, `--disable-extension-permutation` | TLS fingerprint lab | always | Chrome's | switches | tls.rs Fingerprint::configured |
| `--team` | Zero Trust | a WARP leg runs | off | zerotrust.rs normalize_team | provision.rs: with a team, identities go to `<config>-team-<team>.toml` (warp_config_path / masque_config_path), never the consumer file, so clearing the team returns to the normal identity. No own `--config` needed |
| `--access-id` + `--access-secret` | Zero Trust | with a team; only as a pair | none | one line, no spaces | zerotrust.rs TeamSettings |
| `--access-token` | Zero Trust | with a team | none | looks_like_jwt | zerotrust.rs |
| `--gateway` | Zero Trust | with a team | off | | provision.rs adopt_team_profile |
| `--api-address` | WARP API | a WARP leg runs | the SNI name on 443 | IP or domain, port optional | account.rs api_address |
| `--api-sni`, `--api-host` | WARP API (warning when both set and they differ: Cloudflare refuses that) | a WARP leg runs | api.devices.cloudflare.com (+ the core's own api.cloudflareclient.com fallback) | domain name, not an address | account.rs api_name_of |
| `--perf low|medium|high` | Performance & limits | always | auto (not passed) | enum | sysprofile.rs detect_tier |
| `--log-level error|warn` | Diagnostics (added to info/debug/trace) | always | info | enum | lib.rs run_with |
| `AETHER_ROUTE_SNIFF=0`, `AETHER_ROUTE_SNIFF_MS` | Performance & limits | env, every Aether session | on / 400 | 50..5000 ms | socks.rs sniff_enabled / sniff_window |
| `AETHER_WG_ENDPOINT_COOLDOWN_SECS` | Protocol hops, WireGuard | env | 300 | 10..3600 | modes/wireguard.rs |
| `AETHER_WG_STALE_SECS` | Protocol hops, WireGuard | env | 10 | 3..300 | wireguard.rs |
| `AETHER_MASQUE_H2_KEEPALIVE_SECS`, `..._TIMEOUT_SECS` | MASQUE transport, HTTP/2 | env | 15 / 20 | 1..300 | masque_h2.rs |
| `AETHER_IRONCLAD_PORT` | Performance & limits | env | 80 | 1..65535 | tunnelping.rs |
| `AETHER_MAX_CLIENTS` | Performance & limits | env | by resources (512..8192) | 0 = auto, 256..16384 | socks.rs client_limit |
| `AETHER_HALF_CLOSE_SECS`, `AETHER_TCP_KEEPALIVE_SECS`, `AETHER_TCP_CONNECT_SECS` | Performance & limits | env | 30 / 60 / 30 | ranges in kProRanges | socks.rs half_close_linger, netstack.rs tcp_keepalive / tcp_connect_timeout |
| `AETHER_REPROVISION=0` | Performance & limits | env | replace on | | provision.rs keep_saved_identity |

**TLS presets** (TLS fingerprint lab), each one a ClientHello `tls.rs`'s own
test `the_client_hello_carries_the_extensions_of_the_options` pins:
Chrome (core default, nothing passed); Fuller Chrome (brotli + ALPS new, the
v1.1 switch: `chromeFingerprint` is now a view of these two lab fields and an
old `chromeFingerprint: true` blob migrates into them, byte-identical);
Chrome (Oct 2026: X25519MLKEM768 group, GREASE sigalgs, Chrome's sigalgs,
brotli, ALPS new, Chrome's trust anchors, padding 6000, ECH GREASE);
Chrome 120 (X25519:P-256:P-384, the eight sigalgs, brotli, ALPS old, ECH
GREASE); Firefox (no GREASE, Firefox sigalgs, zlib:brotli:zstd, ECH GREASE,
no session ticket, fixed extension order). Any edit reads as "Custom"; "Back
to Chrome default" clears the lab with undo. The SNI health test mirrors the
whole lab through the same `AETHER_TLS_*` variables.

## D. Tor / Psiphon gaps, added to those pages

| Option / variable | Page | Gate | Default |
|---|---|---|---|
| `--tor-relays auto|only|off|<n>|only:<n>` | Tor | tor family, in-process arti | auto (bridges.rs relay_policy) |
| `--tor-relay-ports any` | Tor | tor family | web (80, 443) |
| `--tor-bridges` (bridges first) | Tor | tor family, bridge policy = automatic | try plain Tor first |
| `--tor-http 127.0.0.1:<port>` | Tor | tor family; port not an app port nor the main HTTP proxy's | off; proposed 1826 (was 1824 until Fox cycle 2; 1824 is Fox's reserved SOCKS port; a stored 1824 is kept, not passed, and the Tor page offers a one-tap move to 1826 (docs/PORT-PLAN.md)) |
| `AETHER_TOR_STALL_SECS` | Tor | env, tor family | 75 |
| `AETHER_TOR_COUNTRY` | Tor | env, two letters | detected |
| `AETHER_TOR_CHECK` | Tor | env, host:port | check.torproject.org:443 |
| `--psiphon-http 127.0.0.1:<port>` | Psiphon | psiphon family | off; proposed 1825 |

All Tor options are stripped (with the bridges) for the Windows "Tor over
WARP" path, which runs the official tor.exe instead of arti.

## B. Already exposed elsewhere (kept where they are; linked from the hub)

| Option | Where |
|---|---|
| `--scan` (and `--turbo` ... `--ironclad`) | Core page, simple view: scan speed |
| `--quick-reconnect` / `--no-quick-reconnect` | Core page, simple view: scan reuse (always explicit) |
| `--h2` / `--h3` | Core page, simple view: HTTP/2 switch (always explicit) |
| `--handshake-via` | Core page, simple view (HTTP/3 only) |
| `--nat64 <one country>` | Core page simple view + home wheel (Pro adds off / lists / prefixes) |
| `--fragment`, `--fragment-size`, `--fragment-delay` | Core page, simple view |
| `--masque-sni` | SNI page (linked from the hub) |
| `-4` / `-6` / `--dual`, `--peer`, `--upstream` | Pro: Network & endpoints (moved from the old expert list) |
| `--no-quic-v2`, `--noize` | Pro: MASQUE transport (moved) |
| `--tls-verify`, `--ech`, `--ech-dns` | Pro: Encryption & TLS (moved) |
| `--log-level` | Pro: Diagnostics (moved; gains error/warn) |
| `--exit-loc`, `--psiphon-region` | Home location wheel |
| `--route-block`, `--route-direct` | Routing page (linked) |
| `--protocol`/`--masque`/`--wg`/`--gool`/`--gool-classic`/`--mim`, `--tor`/`--tor-reverse`/`--tor-only`, `--psiphon`/`--psiphon-reverse`/`--psiphon-only` | Protocol picker |
| `--tor-bridge`, `--no-tor-bridges`, `AETHER_TOR_DIRECT_SECS`, `AETHER_TOR_BRIDGE_SECS`, `AETHER_TOR_LOG` | Tor page |
| `--psiphon-mode`, `--psiphon-cdn-sni`, `--psiphon-cdn-ips`, `--psiphon-cdn-sets`, `--psiphon-server-entries`, `AETHER_PSIPHON_READY_SECS` | Psiphon page |

## C. Not exposed: managed by the app (listed read-only in "Managed by the app")

| Option | Why |
|---|---|
| `--bind` | the app's fixed SOCKS port 127.0.0.1:1819 |
| `--config`, `--wg-config`, `--masque-config` | identity files in the app's private folder |
| `--loopback-gate` | Family Shield |
| `--psiphon-bin`, `--native-lib-dir`, `--tor-pt`, `--tor-pt-dir` | binaries shipped with the app |
| `--tor-dir`, `--psiphon-dir` | private state folders |
| `--tor-bind`, `--psiphon-bind` | the app relies on the fixed ports 1820 / 1821 |
| `--mark` | needs root / CAP_NET_ADMIN |
| `--register` | a one-shot command, not a setting |
| `--routes` | the routing page owns the lists (the app plants `AETHER_ROUTES_FILE` for the routing area itself) |
| `--tor-bridge-file`, `--psiphon-config` | want a local file; the manual bridge lines / Psiphon fields cover them |
| `--ip`, `--verbose`, `--wiw-peers`/`--gool-peers`, `--mim-peers`, `--gool-outer`/`--outer-peer` etc., `--organization`, `--stealth`, `--http2`, `--quic`, `--warp`, `--wireguard`, `--wiw`, `--masque-in-masque` | aliases of options above |
| `-v`/`--version`, `-h`/`--help`/`help` | version / help output only |
| `RUST_LOG` | overrides `--log-level`; use the log level instead |
| `--access-email` | **not exposed**: zerotrust.rs `prompt_login_code` reads the emailed one-time code from stdin (300 s, `CODE_PROMPT_MARKER` when not a terminal). The app is headless, so the connect would hang and fail. |
| `--dns` | **retired by the owner's decree** ("DNS is gone from the app entirely"): a user resolver could not answer inside the WARP tunnel and poisoned the exit-location check (the WireGuard reconnect loop of 2026-11-17). Not re-added; listed so the owner can decide. |

Internal variables the core sets for itself or test-only (`AETHER_TEAM_ENDPOINT`,
`AETHER_DOH_*_TEST_*`, `AETHER_NETSTACK_TCP_RX/TX`, `AETHER_PROBE_*`,
`AETHER_MASQUE_MTU`, `AETHER_PSIPHON_INTERFACE`, `AETHER_PSIPHON_PROPAGATION_CHANNEL_ID`,
`AETHER_PSIPHON_SPONSOR_ID`, `AETHER_PSIPHON_SERVER_LIST`, `AETHER_CONFIG_DIR`,
`AETHER_SOCKS`) are not in cli.rs USAGE and are only swept by the env cleanup.

## Secrets

The app has no secure keystore wired for Dart (no flutter_secure_storage; the
Android Keystore is used only for the Family Shield PIN pepper on the Kotlin
side). The Zero Trust service-token secret and the enrolment token are stored
in the settings blob (SharedPreferences) and the UI says so; they are masked in
the command preview and in the fields until "Show". The app never logs the core
argument list.

## Findings for the owner (not changed here)

* `--psiphon-server-entries` takes a **file path** (psiphon.rs `server_entries`
  keeps it only when `is_file()`), but the Psiphon page passes the pasted text
  itself, so pasted entries are silently ignored by the core. A fix would write
  the text to a file and pass its path; it changes args, so it was left for a
  decision.
* The simple view's HTTP/2 description (`h2TransportDesc`, fa and en) contains
  an em dash, a glyph IRANYekanX lacks (tofu). The simple view was left as is.
