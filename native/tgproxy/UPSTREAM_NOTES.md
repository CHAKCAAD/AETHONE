# tg-ws-proxy v1.12.0: verified upstream facts for AETHONE

Pin: **Flowseal/tg-ws-proxy `v1.12.0` = `3fc8b9ee984fc36f52d59b2323735dc8d681864d`** (MIT).
These notes were re-verified on 2026-12-25 against the tree that `fetch_upstream.py` extracts.
File:line references are to that commit. They replace the v1.9.1 analysis in
`notes/upstream-tg-ws-proxy.md` wherever the two disagree.

## What we ship from upstream

We ship only `proxy/*.py` (17 files including `LICENSE`, with sha256 values in
`upstream-files.sha256`), byte-identical to the pin.

None of the following is shipped:
- `utils/`
- `ui/`
- `windows.py`, `linux.py`, `macos.py`
- `packaging/`

The core imports `utils.logging_setup` only from upstream `main()`
(`tg_ws_proxy.py:727`, `--log-file`), and AETHONE never calls upstream `main()`.
The update checker (`utils/update_check.py`, `utils/windows_update.py`) and every
tray feature (single-instance mutex, HKCU Run key, self-update) live outside
`proxy/`, so they are absent by construction. `grep` of `proxy/` for
`update_check|api.github|releases|check_updates` finds nothing.

## Upstream CLI (`proxy/tg_ws_proxy.py:616-745`), for reference only

Flags:
- `--port` (default 1443)
- `--host` (default 127.0.0.1)
- `--secret` (32 hex characters, random if omitted)
- `--dc-ip DC:IP` (repeatable; the bare flag means "none")
- `-v/--verbose`
- `--log-file`, `--log-max-mb`, `--log-backups`
- `--buf-kb` (256)
- `--pool-size` (4; 0 turns off direct WS)
- `--cfproxy-domain` (repeatable; in v1.12 it means **H2 media + WS fallback**)
- `--cfproxy-worker-domain` (repeatable)
- `--no-h2` / hidden `--cfproxy-h2-media` (mutually exclusive)
- `--no-cfproxy`
- `--no-secure` (port 80 for CF)
- `--fake-tls-domain`
- `--force-test-dc`
- `--proxy-protocol`

Exit behaviour of upstream `main()`:
- Bad secret or bad `--dc-ip` exits 1.
- A busy port raises an uncaught `OSError` traceback (exit 1).
- Ctrl-C exits 0.
- Its banner logs the secret in clear (`:463`, `:452`).
- With no `--secret`, it logs "Generated secret" (`:698`).

**AETHONE does not use this CLI.** `aethone_tgproxy.py` has its own parser, which
implements the contract exactly (see README, "Command line"). It writes
`proxy_config` itself and drives `proxy.tg_ws_proxy._run(stop_event)`.

## Finding: `--no-cfproxy` does NOT stop the GitHub fetch in v1.12.0

`_run()` (`tg_ws_proxy.py:406-410`) calls `start_cfproxy_domain_refresh()`
**whenever no `--cfproxy-domain` is given, regardless of `--no-cfproxy`**. That
call does three things:
- It starts the `cfproxy-domains-refresh` daemon thread (`config.py:191-204`).
- That thread GETs
  `https://raw.githubusercontent.com/Flowseal/tg-ws-proxy/main/.github/cfproxy-domains.txt`
  at start and then hourly.
- The request goes to a hard-pinned IP, `185.199.109.133` (`utils.py:40-43`,
  `116-143`), with the system CA store plus certifi.

v1.9.1 behaved differently: there the call sat inside `if
proxy_config.fallback_cfproxy:` (`v1.9.1 tg_ws_proxy.py:477-482`), and the old
analysis assumed `--no-cfproxy` covered this. v1.12.0 removed that gate. The launcher replaces `start_cfproxy_domain_refresh`,
`refresh_cfproxy_domains`, `_fetch_cfproxy_domain_list` and `build_github_opener`
in both `proxy.config` and `proxy.tg_ws_proxy` with no-ops or refusals. A test
proves the thread never starts and that no "pool updated from GitHub" line
appears.

## Dial sites: every place upstream can open a network socket

| # | Site | What | AETHONE status |
|---|---|---|---|
| 1 | `raw_websocket.py:126` `asyncio.open_connection(host, 443\|80, ssl=…)` | Every WSS: the DC pool (`pool.py:178`, host = DC IP), CF domains (`cf_websocket.py:66`), CF worker (`pool.py:399`) | Through `DialGuard` (pinned). DC IPs, plus CF hosts `[kwsN[-1].]<baked base>` resolved to Cloudflare IPv4 only (CF fallback, default on). Worker is off |
| 2 | `bridge.py:265` `asyncio.open_connection(dst, 443)` | TCP fallback to `DC_DEFAULT_IPS` / `DC_TEST_IPS` | Through `DialGuard` (pinned) |
| 3 | `h2_transport.py:341` `asyncio.open_connection` | CF HTTP/2 media | On by default (`--no-h2` / `--no-cfproxy` turn it off). Host is `kwsN.<baked base>`: through `DialGuard`'s CF path (pinned, Cloudflare IPv4 only, SNI = host) |
| 4 | `fake_tls.py:331`, `:462` `asyncio.open_connection(domain)` | Fake-TLS profile probe and masking relay | Off (no `--fake-tls-domain`). `DialGuard` would refuse it |
| 5 | `utils.py:129` `socket.create_connection((185.199.109.133, 443))` | GitHub domain-list opener | Disabled (opener replaced, refresh never starts) |
| 6 | `utils.py:83-84` UDP `connect(('8.8.8.8', 80))` | `get_link_host('0.0.0.0')` (sends no packet) | Disabled (`get_link_host` returns the host; the listener is always 127.0.0.1) |
| 7 | `event_loop.py:95` `socket.socketpair()` | Windows self-pipe recovery (loopback, local only) | Not network. Left as is |
| — | `tg_ws_proxy.py:439`, `:562` `loop.create_server` | Listener (and the watchdog re-bind) | Through `DialGuard.create_server`: 127.0.0.1 only, `SO_EXCLUSIVEADDRUSE` on Windows |

Sites 1 to 4 all reach `loop.create_connection`. The launcher replaces that
method on the process's only event loop. The guard:
- requires either a **literal IPv4** address in the allow-list
  (`DC_DEFAULT_IPS` ∪ `DC_TEST_IPS` ∪ the `--dc-ip` values) or, with the CF
  fallback on, a hostname matching `^(?:kws\d{1,4}(?:-1)?\.)?<base>$` for a
  `<base>` in the baked `CFPROXY_DEFAULT_DOMAINS`. Such a hostname is resolved
  by the launcher's own pinned DNS client (physical DNS over UDP 53, then DoH
  to 1.1.1.1 / 1.0.0.1; `loop.getaddrinfo(AF_INET)` only when neither is
  configured), and only answers inside Cloudflare's
  IPv4 ranges are dialled (ports 443/80 only). No IPv6, no other hosts;
- creates the `AF_INET` socket itself;
- applies `IP_UNICAST_IF` before `sock_connect`;
- then hands the connected socket to the original `create_connection`, so TLS
  and SNI are unchanged.

`tests/test_aethone_tgproxy.py::TestUpstreamDialInventory` counts these
primitives in the pinned tree. A bump that adds a dial site therefore fails CI
until someone reviews it.

## TLS certificate verification (v1.12.0 changed this)

- `utils.create_ssl_context()` (`:153-166`) starts from
  `ssl.create_default_context()`, so it uses `CERT_REQUIRED` and the OS trust
  store. It also loads the certifi bundle; frozen builds read it from
  `sys._MEIPASS/certifi/cacert.pem`, which PyInstaller's certifi hook collects.
- **Direct WS** (`raw_websocket.py:27`): `check_hostname=True` with SNI and Host
  set to `kws{N}[-1].web.telegram.org`. This is full verification.
- **Domain-fronting retry** (`raw_websocket.py:28`, `pool.py:180`): SNI is
  `sprinthost.ru`, `check_hostname=False`, and the **chain is still verified**.
  The TCP destination is still the DC IP, so AETHONE keeps it. It is upstream's
  censorship-resistance path and sends no traffic to any other host.
- The Fake-TLS probe (`fake_tls.py:313-316`) uses `CERT_NONE`. That path is off.
- The v1.9.1 finding "TLS verification disabled" no longer applies.

## Dependencies the headless core really imports

Module-level imports:
- `certifi` (`utils.py:10`)
- `httpx` + `h2` (`cf_h2.py:12`, `h2_transport.py:8-17`). These are imported
  even when H2 is off.

Optional imports:
- `cryptography` (`_aes.py`, `fake_tls.py`). On Windows `_aes.py` has no
  ctypes fallback, so `cryptography` is mandatory there.

The transitive set, hash-pinned in `requirements-win.txt`:
- anyio, certifi, cffi, cryptography, h11, h2, hpack, httpcore, httpx,
  hyperframe, idna, pycparser, typing-extensions

Not imported, so not shipped:
- pyperclip, psutil, Pillow, customtkinter, pystray

**Pin deviation:** cryptography is **51.0.1**, while upstream has 46.0.5. 46.0.5
has no `win_arm64` wheel; 51.0.1 has `cp311-abi3` wheels for both win_amd64 and
win_arm64. Upstream's own core test suite (`tests/`, excluding the tray, update
and h2_settings tests that need psutil) passes against it: 239 passed, 9
skipped.

## Seams AETHONE wraps (no upstream file is edited)

| Seam | Why |
|---|---|
| `loop.create_connection` / `loop.create_server` (instance attrs on our loop) | Pinning, DC-only allow-list, loopback listener, port-in-use detection, the `ready` event |
| `proxy.config.{start_cfproxy_domain_refresh, refresh_cfproxy_domains, _fetch_cfproxy_domain_list, build_github_opener}`, `proxy.utils.{build_github_opener, get_link_host}`, `proxy.tg_ws_proxy.{start_cfproxy_domain_refresh, get_link_host}` | No non-DC network |
| `proxy.raw_websocket.RawWebSocket.connect` | `upstream ok/failing` events (the first successful WS handshake means ok) |
| `proxy.bridge.bridge_ws_reencrypt` (and the `tg_ws_proxy` alias) | `ws_active` count |
| `proxy.tg_ws_proxy._handle_client` | `client connected/idle` |
| `proxy_config` fields | Forced: no cfproxy, worker, H2, Fake TLS, PROXY protocol or test DC; host 127.0.0.1 |

On a version bump, re-check these points:
- These names still exist.
- `_run(stop_event)` still honours the event.
- The dial inventory test is green.
- `start_cfproxy_domain_refresh` is still the only background fetcher.

## Runtime behaviour notes

- The pool warm-up opens `pool_size` WSS per (DC, main/media) bucket to the
  `--dc-ip` targets right after the listener binds. The defaults (DC2 and DC4
  both pointing at 149.154.167.220, pool 4) give 16 idle TLS connections, and
  they rotate every ~120 s. These are new dials, so after an `IFINDEX` change
  the pool moves to the new interface within one rotation.
- DCs absent from `--dc-ip` (DC 1, 3 and 5 by default) go straight to the TCP
  fallback on `DC_DEFAULT_IPS` port 443. That is MTProto obfuscated2 over plain
  TCP, still end-to-end encrypted by MTProto.
- If the listener dies and cannot be re-bound, `_run` returns, and the launcher
  reports `error/fatal` with exit 4.
