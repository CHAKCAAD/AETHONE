# native/tgproxy: AETHONE Telegram Proxy sidecar (Windows)

`aethone-tgproxy.exe` is a headless, loopback-only MTProto proxy that
Telegram Desktop connects to. It is built with PyInstaller (onedir) from the
pinned upstream core and the AETHONE launcher in this folder. The native
supervisor (`desktop_shared/telegram_proxy_*`) runs it from
`<exeDir>\tgproxy\aethone-tgproxy.exe` with `CREATE_NO_WINDOW`. The binding
specification is `notes/tgproxy-contract.md`, section "Process protocol".

## Provenance

| | |
|---|---|
| Upstream | https://github.com/Flowseal/tg-ws-proxy |
| Tag / commit | `v1.12.0` = `3fc8b9ee984fc36f52d59b2323735dc8d681864d` |
| License | MIT, "Copyright (c) 2026 Flowseal" (shipped as `tgproxy\LICENSE-tg-ws-proxy.txt`) |
| Files used | `proxy/*.py` + `LICENSE`, verified against `upstream-files.sha256` |
| AETHONE version | `1.12.0+aethone.1` (`aethone_tgproxy.VERSION`) |

**Upstream is not vendored.** `fetch_upstream.py` fetches it at build time and
checks three things, failing closed if any check fails:
1. The remote tag points to the pinned commit.
2. The fetched object is that commit.
3. Every extracted file matches its sha256 in `upstream-files.sha256`.

That last check does not depend on git's SHA-1, and no file may be added or
missing. The repository therefore holds 17 hashes, not 5,000 lines of
third-party code. A bump becomes a reviewable diff of the pin and the manifest,
and nothing in the shipped tree can drift unnoticed. We never use the upstream
Windows release exe, which is a tray GUI that updates itself.

## Files

| File | Purpose |
|---|---|
| `aethone_tgproxy.py` | The only entry point. It implements the contract by wrapping upstream at runtime seams and edits no upstream file |
| `fetch_upstream.py` | Fetches, verifies and extracts into `build/upstream/`, then applies `patches/*.patch` |
| `upstream-files.sha256` | Per-file sha256 of the pinned tree |
| `patches/` | Numbered `NNNN-*.patch` files, applied in order. **Empty today**; see `patches/README.md` |
| `requirements-win.in/.txt` | Runtime dependencies, hash-pinned (`--require-hashes`), CPython 3.12, win_amd64 and win_arm64 |
| `requirements-build-win.in/.txt` | PyInstaller 6.22.3 and its dependencies, hash-pinned |
| `aethone-tgproxy.spec` | PyInstaller ONEDIR spec: console, no UPX, version resource, `tgproxy/` layout |
| `version_info.py` | Generates the Windows VERSIONINFO resource from `aethone_tgproxy.VERSION` |
| `tests/` | Launcher tests that need no network (unittest; pytest also works) |
| `UPSTREAM_NOTES.md` | Verified v1.12.0 facts: CLI, dial sites, TLS behaviour, non-DC network, dependencies, seams |

The build is driven by `scripts/build_tgproxy_windows.ps1` and CI by
`.github/workflows/windows-installer*.yml` (job `tgproxy-windows`) plus
`windows-tgproxy.yml` (tests). See
`docs/windows-telegram-proxy-packaging.md`.

## Command line (what native passes)

```
aethone-tgproxy.exe --host 127.0.0.1 --port <p> --secret <32 hex> --aethone-control stdin
                    [--dc-ip <dc>:<ipv4> ...] [--ifindex <n>] [--dns <ipv4> ...]
                    [--doh | --no-doh] [--no-cfproxy] [--no-h2] [--verbose]
```

- `--host` must be `127.0.0.1`. Any other value is bad-args (exit 2).
- `--port` takes 0..65535. 0 means an OS-chosen port, which the `ready` event
  reports.
- `--secret` must be exactly 32 hex characters, in any case.
- `--aethone-control` takes `stdin` (production) or `none` (manual or dev runs:
  no stdin protocol; SIGINT/SIGTERM stop it).
- `--dc-ip` must be IPv4. With no `--dc-ip`, upstream's defaults
  `2:149.154.167.220` and `4:149.154.167.220` apply.
- `--ifindex <n>` (**packaging addendum**) is optional and gives the initial pin
  index. It closes the race between process start and the first `IFINDEX`
  line, because the pool warm-up dials right after the listener binds.
- `--no-cfproxy` / `--no-h2` are **real switches** (CF fallback addendum,
  2026-12-26). By default the Cloudflare-fronted fallback and its H2 media
  path are **on**. `--no-cfproxy` turns off both, and `--no-h2` turns off only
  H2 media. Native passes neither (`FixedFlags()` is empty).
- `--dns <ipv4>` (repeatable; CF DNS addendum) gives the physical adapter's
  IPv4 DNS servers for the CF fallback names. A value that is not a dotted
  IPv4 is bad-args; loopback, `198.18/15`, link-local, unspecified and
  non-unicast values are dropped with a warning; at most 8 are kept.
- `--doh` / `--no-doh` force the DoH fallback (1.1.1.1 / 1.0.0.1) on or off.
  The default is on when running on Windows or when `--dns` is given. The OS
  resolver is used only when there is neither a `--dns` server nor DoH.
- Optional tuning: `--pool-size 0..16` (default 4) and `--buf-kb 4..4096`
  (default 256).
- `--version` prints the version and exits 0.
- Upstream-only flags are bad-args (exit 2): `--fake-tls-domain`,
  `--cfproxy-domain`, `--cfproxy-worker-domain`, `--log-file`,
  `--proxy-protocol`, `--force-test-dc` and `--no-secure`.

## Process protocol (implemented exactly)

- **stdin**, UTF-8 lines:
  - `IFINDEX <n>` sets the `IP_UNICAST_IF` index for new dials (0 means
    unpinned).
  - `DNS [<ipv4> ...]` replaces the physical DNS servers (none = DoH only).
    A token that is not a dotted IPv4 voids the line; excluded ranges are
    dropped one by one.
  - `SHUTDOWN` makes a graceful stop that exits 0, with a hard
    `os._exit(0)` backstop at 1.8 s.
  - **EOF** means the parent is gone: `os._exit(0)` immediately.
  - Unknown or bad lines are logged and ignored.
- **stdout**: every line comes from one locked writer.
  - JSON events: `AETHONE-TGP {"ev":…}`: `ready`, `stats` (every 10 s),
    `upstream` ok/failing, `client` connected/idle, and `error`
    (`port-in-use` | `bad-args` | `fatal`).
  - Plain log lines: `YYYY-MM-DD HH:MM:SS  LEVEL  message`.
  - stderr, tracebacks and warnings are routed to the same writer.
  - Every line, including event fields, has the secret replaced by
    `<secret>`, in any case. Before the secret is parsed, any 32-hex token is
    redacted.
- **Exit codes**: 0 clean, 2 bad args, 3 port in use (`EADDRINUSE`, and on
  Windows `WSAEADDRINUSE` 10048 / `WSAEACCES` 10013 for excluded port ranges),
  4 fatal (including a listener that is lost and cannot be re-bound).
- `upstream` reports `ok` on the first successful WSS handshake (or TCP
  fallback connect). It reports `failing` after 3 consecutive failed upstream
  dials. It is emitted only when the state changes.
- `stats.errors` = upstream `ws_errors` + failed dials + refused dials.
  `up`/`down` are upstream payload bytes, for diagnostics only.

## Routing guarantees

The launcher enforces these; `UPSTREAM_NOTES.md` has the details.

- Every upstream TCP socket goes through one guard, which:
  - creates an `AF_INET` socket;
  - applies `setsockopt(IPPROTO_IP=0, IP_UNICAST_IF=31, htonl(ifindex))` before
    `connect` (Windows only; on other OSes the call is skipped unless a test
    injects a fake);
  - dials literal Telegram DC IPv4 addresses, plus (CF fallback, on unless
    `--no-cfproxy`) the hostnames `^(?:kws\d{1,4}(?:-1)?\.)?<base>$` where
    `<base>` is one of upstream's baked `CFPROXY_DEFAULT_DOMAINS` (20 domains at
    the pin; a test pins their sha256). Those are resolved by the launcher's
    own DNS client (`CfResolver`, A records only) on sockets pinned like the
    dials: first the physical adapter's DNS servers (`--dns` / `DNS`) over
    UDP 53 (all in parallel, 2 s, TCP 53 retry on truncation, random ID and
    source port, ID/question/QR/opcode/RCODE checked), then DoH (RFC 8484
    GET, wire format) to the literal IPs `1.1.1.1` / `1.0.0.1` on 443 with SNI
    `cloudflare-dns.com` and the certifi bundle (5 s each). A source whose
    answers hold no Cloudflare IPv4 counts as failed. The OS resolver
    (`getaddrinfo`, `AF_INET`) is used only when neither is configured.
    Answers are cached by TTL, clamped to 60 s .. 1 h. Only answers inside Cloudflare's
    published IPv4 ranges (hard-coded `CLOUDFLARE_IPV4_RANGES`) are dialled,
    in order, each on its own pinned socket, on port 443 (TLS, SNI = the
    hostname, full certificate verification) or 80 (upstream's no-TLS retry).
    A poisoned answer (for example `10.10.34.x`) is refused and logged. Any other
    hostname, IPv6 and any other IP are refused.
- If the pin fails (for example a stale index), the dial goes ahead unpinned
  and a warning is logged. The native forced-direct list is the safety net.
- Turned off: the GitHub CF-domain refresh (start and hourly), which v1.12.0
  runs even with `--no-cfproxy`, along with the CF-worker fallback, Fake TLS
  and the 8.8.8.8 link-host probe. When CF is on, the launcher seeds
  upstream's balancer with the baked list itself
  (`balancer.update_domains_list(CFPROXY_DEFAULT_DOMAINS)`), so the list is
  frozen at the pinned commit.
- The listener is `127.0.0.1` only, with `SO_EXCLUSIVEADDRUSE` on Windows, so
  another local process cannot share the port.

## Run the tests (Linux, no network)

```
python3.12 -m venv .venv && .venv/bin/pip install --require-hashes --only-binary=:all: -r native/tgproxy/requirements-win.txt
python3 native/tgproxy/fetch_upstream.py            # network: github.com
.venv/bin/python -m unittest discover -s native/tgproxy/tests -v
```

`requirements-win.txt` carries the hashes of every published file for each
pinned version, so the same lock also installs on Linux for the tests.
