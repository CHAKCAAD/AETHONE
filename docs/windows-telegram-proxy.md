# Windows Telegram Proxy (TGP) — native integration

Status: native workstream of the TGP integration (contract v1,
`notes/tgproxy-contract.md`). Packaging (the `aethone-tgproxy.exe` onedir build)
and the Flutter UI are separate workstreams.

The Telegram Proxy is a **separate subsystem**, not a VPN protocol: a local
MTProto proxy (`tg-ws-proxy` v1.12.0 + an AETHONE launcher layer) that Telegram
Desktop uses through a `tg://proxy` link. It starts when the user enables it
(and again on every app start while enabled), and it runs with the VPN on or
off. Its lifecycle never follows a VPN session.

## 1. Architecture

| Piece | File | Notes |
|---|---|---|
| pure half | `desktop_shared/telegram_proxy_text.{h,cpp}` | command line, control lines, event parser, exit classes, redaction, links, **supervisor state machine**, config.tsv, log rotation, status JSON, SDM kind tag, WFP block plan. Host-tested (`tests/telegram_proxy_text_test.cpp`). |
| Win32 half | `desktop_shared/telegram_proxy_windows.{h,cpp}` | process, pipes, job, supervisor thread, DPAPI, log file, WFP block, ShellExecute. |
| engine glue | `desktop_shared/desktop_engine.cpp` (`TgProxyStartup`, `SdmStart`, `SdmCycleLocked`, `GuardConfigLocked`, `ShutdownCleanup`, `ReapChildCores`) | wires SDM, guard, routing, lifecycle. |
| channel | `windows/runner/engine_channel_windows.cpp` | `tgProxy*`, `sdmTgProxyAppId`, event `onTgProxyState`. |

**Binary**: `<exeDir>\tgproxy\aethone-tgproxy.exe` (`Paths().tgProxyBin`). The
subfolder keeps it out of `SdmStart`'s `<exeDir>\*.exe` overhead glob; the
engine also removes it from that set explicitly.

**Process** (the Lantern sidecar pattern): `CreateProcessW(CREATE_NO_WINDOW |
CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT)`, assigned to its own
kill-on-close job before the first instruction (nested under `main.cpp`'s
process-wide job), then resumed. Exactly two handles are inherited
(`PROC_THREAD_ATTRIBUTE_HANDLE_LIST`): the write end of one stdout+stderr pipe
and the read end of a stdin pipe.

Command line: `--host 127.0.0.1 --port P --secret <32 hex> --aethone-control
stdin [--dc-ip DC:IP …] [--verbose]`.
`tgproxy::FixedFlags()` is empty since the CF fallback addendum (§2a): native
no longer passes `--no-cfproxy --no-h2`, so the launcher's Cloudflare-fronted
fallback and its H2 media path are on. Both flags are still real launcher
switches for manual or diagnostic runs. The secret appears only on
the child's command line, which is wiped from memory after `CreateProcessW`.
It never appears in a log line, status, or event.

**Control (stdin)**: `IFINDEX <n>` on start, on every REAL change of the best
physical IPv4 interface (`winnet::PhysicalIfIndexV4()` = the same
`BestPhysicalIndex` the bypass relay pins to), and after a resume from sleep.
A net-watcher event (a VPN connect / disconnect / mode switch is one) only
makes the supervisor re-read at once; unchanged values are not re-sent, and a
transient index 0 never replaces a known index (`tgproxy::PlanPinUpdate`,
§2b). Resume is detected when the gap between
`GetTickCount64` and `QueryUnbiasedInterruptTime` grows. Each `IFINDEX` is
followed by `DNS <ip> [<ip>...]`, the IPv4 DNS servers of that same
interface (§2a, CF DNS); `DNS` is also sent when only the servers change.
The spawn command line carries them as repeated `--dns`. `SHUTDOWN` starts a
graceful stop. Closing stdin (EOF) tells the child that the parent is gone,
so an orphan exits at once.

**Events (stdout)**: `AETHONE-TGP {json}` lines (ready / stats / upstream /
client / error). Every other line is a plain log line. All lines are redacted
again natively before they reach the log.

**Supervisor** (`tgproxy::Supervisor`, pure; one native thread executes it):

| state | meaning |
|---|---|
| `off` | disabled by the user |
| `starting` | spawned, waiting for `ready` (20 s timeout = a failed start), or about to spawn |
| `running` / `degraded` | ready; `degraded` while the upstream reports `failing` |
| `crashed` | waiting out a back-off, the crash-loop cap reached, or bad arguments (exit 2, no retry) |
| `blocked` | the SDM quota refuses the proxy: stopped and held |
| `port-conflict` | exit 3 / `error port-in-use` (retried with back-off) |
| `missing-binary` | the exe is not bundled (no retry until restart / enable) |

- **Back-off**: 1 s, 2 s, 4 s … capped at 60 s. It resets after 2 minutes
  ready. After 8 consecutive failures the supervisor stops trying (crash loop)
  until the user restarts or re-enables the proxy.
- **Exit codes**: 0 is clean (unexpected unless we stopped it), 2 is bad
  arguments, 3 is port in use, 4 is a fatal error, and any other code is a
  crash.
- **Stop**: `SHUTDOWN`, a 2 s grace period, then `TerminateProcess`. Closing
  the job reaps anything left over.
- **Ports**: the default is a **fixed 1443** (2026-12-26). A fixed port is
  used exactly. If it is busy, the state is `port-conflict`, the proxy never
  silently moves, and the UI offers "change port" (`tgProxyConfig {port}`).
  Port 0 (auto) is still accepted, but **only as an explicit choice**. With
  auto, the order is: the last auto-chosen port (so a saved Telegram link
  stays valid), then 1443, then an OS-chosen free loopback port. Why keep
  auto: the Flutter settings page already shows `configPort 0` as
  "automatic", so dropping it would break that control. Migration:
  `config.tsv` gains an `M 1` line. A version-1 file without it was written
  when auto was the untouched default, so its `P 0` loads as 1443. With
  `M 1`, `P 0` is an explicit auto and is kept. Older builds keep `M` as an
  unknown line, so there is no version bump and a downgrade is safe.

**Persistence**: `<filesDir>\tgproxy\config.tsv` is a versioned header with an
FNV-1a checksum and an atomic replace, the `sdm_config` style. It holds
enabled / port / last auto port / port mode (`M`) / dc-ips / verbose. The secret is stored as
the hex of a **DPAPI** blob (`CryptProtectData`, user scope,
`CRYPTPROTECT_LOCAL_MACHINE` off). Unknown lines from a newer minor build are
kept and written back. A newer version or a corrupt file is set aside, never
deleted, and the defaults are used instead. A blob that cannot be unprotected
(another user or machine) yields a new secret, and the status says so.
Logs go to `<filesDir>\tgproxy\logs\tgproxy.log` (redacted, timestamped). They
rotate at 1 MiB, with 3 files in total (`.log`, `.log.1`, `.log.2`).

## 2. Routing: pinned egress plus a forced-direct safety net

1. **Primary (pinned egress)**: the proxy pins each upstream IPv4 socket to
   the physical interface (`IP_UNICAST_IF`, index from `IFINDEX`). It dials
   literal Telegram DC IPs, plus (CF fallback, §2a) allow-listed
   Cloudflare-fronted hostnames that resolve to Cloudflare IPv4 only. There
   are no refresh / update checks, and IPv6 upstream is off. The DC path needs no DNS. The CF path
   resolves its names itself on pinned sockets (physical DNS, then DoH),
   never through the OS resolver; see §2a. With the VPN on, the TUN's 0/1 + 128/1 routes do not
   capture a socket pinned to another interface. This is the same mechanism
   the bypass relay and `lantern.exe --bypass-physical` use. With index 0
   the proxy dials unpinned.
2. **Safety net (forced-direct)**: `routing::Policy::Build(…, forcedDirect)`
   holds a built-in, non-user-editable list of **exact absolute image paths**
   (bare names are refused). `Decide` evaluates it **first**, before per-app
   tunneling, `[block]`/`[direct]` and hybrid rules. The engine seeds it with
   `Paths().tgProxyBin` while the subsystem is enabled
   (`desktop_routing::SetForcedDirect`, applied to the live policy at once).
   A proxy flow that still enters the TUN goes to the bypass relay (physical
   NIC), or is rejected when the layout has no relay. It never goes to a VPN
   tunnel. Every other app decides exactly as before (tested against the same
   rules without the list). The cost: `NeedsApp()` turns true, so TUN flows
   pay the owner lookup while TGP is enabled.

## 2a. CF fallback addendum (2026-12-26)

**Why.** A user on Windows in Iran had the proxy running, but every Telegram
DC was unreachable: `WS pool refill failed for DC2/DC4`, `TCP fallback to
149.154.x:443 failed: ConnectionRefusedError(… 1225)`, `DCn no fallback
available`, and stats `up=0 down=0`. Telegram's IPs are blocked there. Upstream's
answer is the Cloudflare-fronted fallback: WSS (or HTTP/2 for media) to
`kws<N>.<domain>`, where `<domain>` is a Cloudflare-proxied domain run by
third parties that relays to Telegram. The launcher used to force
`--no-cfproxy --no-h2` and allow literal DC IPs only, which removed that
path. The user approved turning it on.

**What changed.**
- The launcher turns on the CF proxy fallback and CF H2 media by default.
  `--no-cfproxy` (both off) and `--no-h2` (H2 off) are real switches; native
  passes neither.
- These stay off: CF worker domains, Fake TLS, the GitHub domain-list
  refresh (start and hourly; `start_cfproxy_domain_refresh`,
  `refresh_cfproxy_domains`, `_fetch_cfproxy_domain_list` and
  `build_github_opener` are all replaced), and the link-host probe.
- The domain pool is seeded explicitly with
  `balancer.update_domains_list(config.CFPROXY_DEFAULT_DOMAINS)`. That is
  the list baked into the pinned commit `3fc8b9ee`: 20 `*.co.uk` domains,
  whose sha256 a test pins.
- **Allow-list (DialGuard)**: in addition to literal DC IPv4s, a hostname
  must fully match `^(?:kws\d{1,4}(?:-1)?\.)?<base>$` (case-insensitive),
  where `<base>` is in the baked list. The port must be 443 (TLS) or 80
  (upstream's no-TLS retry). Every other hostname is refused without a DNS
  lookup, and the refusal is logged with its reason.
- **Cloudflare-range filter**: the hostname is resolved by the launcher's
  own DNS client (A records only; see "CF DNS" below). Only answers inside Cloudflare's published IPv4 ranges are dialled. The
  ranges are hard-coded from cloudflare.com/ips-v4 as of 2026-12-26: 15
  CIDRs. Any other answer is refused and logged. That covers a poisoned answer
  such as Iran's `10.10.34.x`, a fake-ip answer `198.18/15` (logged with its
  own reason), IPv6, and anything else. Acceptable IPs are tried in order,
  each on a new socket pinned with `IP_UNICAST_IF` before `connect`. TLS
  SNI is the hostname, never the IP, and certificates are fully verified
  (upstream `create_ssl_context()`, `check_hostname=True`).
- **Events**: CF WSS dials are counted by the existing `RawWebSocket.connect`
  hook (handshake level, dc from `kwsN`). CF H2 dials are counted by
  DialGuard (TLS-connect level, dc from `kwsN`). A context variable keeps a
  dial from being counted twice.

**CF DNS (2026-12-26, second change): the launcher resolves CF names
itself.** The first version used the OS resolver (Dnscache). That made the CF
fallback dead exactly where it is needed: with the AETHONE VPN connected,
zeptun's `[dns] fake_ip + hijack` makes Dnscache answer every name from
`198.18/15` (refused by the range filter), and during a Kill Switch hold
Dnscache's own queries are not the proxy image's, so the guard blocks them.
Now `CfResolver` in the launcher resolves the allow-listed names, A records
only, on sockets pinned with the same `Pinner` (`IP_UNICAST_IF`, the
`IFINDEX` interface) as the dials:

1. **Physical DNS, UDP 53.** Native reads the IPv4 DNS servers of the
   interface whose index it already sends (`GetAdaptersAddresses`
   `FirstDnsServerAddress` for that `IfIndex`,
   `winnet::DnsServersV4Of`). It drops loopback, `0/8`, link-local, fake-ip
   `198.18/15`, multicast/reserved/broadcast, and every address of the
   Wintun adapter (its unicast and DNS addresses), keeps at most 8
   (`FilterDnsServers`), and passes them as `--dns` at spawn and as
   `DNS <ip> ...` on stdin (with `IFINDEX`, and whenever they change).
   The launcher queries all of them in parallel: random 16-bit ID, random
   source port, 2 s; it checks ID, QR, opcode, RCODE and that the question
   echoes the query; it ignores a stray ID and keeps waiting; it follows a
   CNAME chain to the A records; on TC it retries on a pinned TCP 53 socket.
2. **DoH fallback.** When no physical server gives a Cloudflare address
   (timeout, error, NXDOMAIN, or poisoned/fake-ip answers), it uses
   RFC 8484 GET (`/dns-query?dns=<base64url>`, `application/dns-message`)
   to the literal IPs `1.1.1.1`, then `1.0.0.1`, on 443. That is a pinned TCP
   socket, TLS with SNI `cloudflare-dns.com`, the certificate verified
   against the certifi bundle (hostname checked, TLS ≥ 1.2), 5 s per
   endpoint. These two `(ip, 443)` pairs are the only literal non-DC
   destinations in the process, and only the resolver can open them:
   `DialGuard.create_connection` still refuses `1.1.1.1` / `1.0.0.1` for
   upstream code.
3. **OS resolver** only when neither source is configured. DoH is on by
   default on Windows (and whenever `--dns` is given; `--doh` / `--no-doh`
   override), so on Windows the OS resolver is never used. The Linux tests
   and smoke without flags still use it.

A source whose answers hold no Cloudflare IPv4 counts as failed and the next
one is tried. If every source answers only with non-Cloudflare addresses,
those reach DialGuard, which refuses and logs them as before (fake-ip with
its own reason). Answers holding a Cloudflare address are cached by TTL,
clamped to 60 s … 1 h. Concurrent lookups of one name share one query. When
every physical server times out, UDP is skipped for 30 s (straight to DoH)
until the next `DNS` line.

What works where:

| situation | physical DNS (UDP 53) | DoH 1.1.1.1/1.0.0.1 (TCP 443) |
|---|---|---|
| VPN off, no hold | yes | yes |
| AETHONE VPN connected (system proxy) | yes (no zeptun filters) | yes |
| AETHONE VPN connected (TUN) | yes since §2b: zeptun's `soft_allow_app` soft-permits the proxy image past its port-53 block (before: **blocked**, times out after 2 s, then UDP skipped for 30 s) | yes (pinned to the physical NIC; zeptun only blocks port 53 and IPv6) |
| Kill Switch hold (no TUN, no zeptun) | yes (the guard's TGP permit is app-path only) | yes |
| Kill Switch armed + VPN connected | yes (zeptun soft permit + guard permit) | yes |

So the CF fallback resolves the same way with the VPN on or off (§2b). Before
§2b, with a TUN up it ran on DoH alone.

**Iran.** ISP resolvers poison blocked names (`10.10.34.x`). Such answers are
refused and DoH is tried. If the ISP also blocks or resets `1.1.1.1` /
`1.0.0.1` on 443, the CF fallback works only if the ISP's DNS answers the
baked CF domains truthfully. Those domains are obscure `*.co.uk` names
that may not be on a block list, but nothing guarantees it. Since §2b this
holds with the VPN on as well (before, zeptun blocked UDP 53 locally and DoH
was the only path: the reported total loss in TUN mode). The DC literal path
needs no DNS and is unchanged.

**Kill Switch and routing.** The guard's TGP permit is an `ALE_APP_ID`
exact-path permit with no remote-address condition (`guard_plan.cpp`, rows
of weight 14). It therefore already covers connections from the proxy image
to Cloudflare destinations; no guard change is needed. Forced-direct
(`routing::Policy`) is per image, so it also applies to CF flows that would
enter the TUN. No zeptun `allow_app` is added; the proxy gets a zeptun SOFT
permit instead (§2b).

**Privacy.** With the CF fallback, Telegram traffic, which is still MTProto
end-to-end encrypted, can pass through Cloudflare and through Workers or
origins behind the **third-party domains on upstream's baked list**. AETHONE
does not run these domains. Their operators and Cloudflare can see the
user's IP, timing and volume, and which DC is used (`kwsN`). On upstream's
port-80 retry they also see the obfuscated MTProto stream without TLS. The
DNS lookups for these names go to the physical adapter's DNS servers
(normally the ISP's or the router's, which then see them) or, as fallback,
to Cloudflare's DoH resolver (1.1.1.1 / 1.0.0.1, which sees them over TLS;
the ISP sees a TLS connection to 1.1.1.1 with SNI `cloudflare-dns.com`). `--no-cfproxy` turns all of this off.

**Limitation: the list is frozen at the pinned commit.** The runtime
refresh from GitHub stays off on purpose (no third-party network fetch, and
a reviewed list). When baked domains die or get blocked, the CF fallback
degrades until the next upstream bump. That bump re-reviews the list,
because the sha256 test fails. The Cloudflare ranges are also hard-coded.
If Cloudflare adds a range, answers inside it are refused until the
constant is updated.

## 2b. VPN isolation (2026-12-26)

**Requirement.** The Telegram Proxy is completely unaffected by the VPN:
connect, disconnect and a mode switch never interrupt it (same process, same
pid, established connections kept).

**Report (Windows, Iran).** VPN off: perfect. System Proxy mode: when the VPN
connected, the proxy connection dropped once and came back. TUN mode: when the
VPN connected, Telegram lost connectivity completely.

**Root cause 1 — the session reaper killed the proxy (both modes).** Every
connect walk starts with `_hardCleanup` (`lib/connection/platform_engine_adapter.dart`,
the "Stale-state hygiene" call before a session), which also runs after every
failed candidate and on disconnect. Its last step is the channel's
`reapChildCores` → `ReapChildCores()` (`desktop_engine.cpp`), whose list
included `tgproxy\aethone-tgproxy.exe`. It `TerminateProcess(h, 1)`-ed the
LIVE, supervised proxy. The supervisor read that as a crash (exit 1, not
requested) and respawned after the 1 s back-off: every Telegram connection
dropped, and the new process started with an empty CF-name cache.
Fix: `ReapChildCores(bool includeTgProxy)`. The session reap passes `false`
and never touches the proxy; app start (`SystemProxyHygiene`, before
`TgProxyStartup`), quit (`ShutdownCleanup`, after `tgproxy::Shutdown`) and
uninstall pass `true` for orphans, and skip the supervised pid even then
(`tgproxy::ReapMayKillTgProxy`, `tgproxy::SupervisedPid`).

**Root cause 2 — zeptun's strict filters blocked the proxy's own DNS (TUN
mode).** zeptun's WFP sublayer (weight 0xFFFF, `native/zeptun/src/route/wfp.zig`
`install`): weight 13 hard permits (`FWPM_FILTER_FLAG_CLEAR_ACTION_RIGHT`) for
aethone.exe and `allow_app`, 12 block IPv6 (the TUN has none), 11 permit the
TUN interface, 10 block remote port 53 (`[dns] hijack`). It has **no** IPv4
block off the TUN: the proxy's pinned TCP 443 to DCs and Cloudflare always
passed. But in Iran the DC IPs are blocked, so Telegram depends on the CF
fallback, whose names the launcher resolves on pinned UDP/TCP 53 to the
physical DNS, then DoH to `1.1.1.1` / `1.0.0.1`:443. The port-53 filter
blocked the first, Iran blocks the second: no CF name resolved, no upstream at
all. (`IP_UNICAST_IF` pinning itself is unaffected by the TUN's 0/1 + 128/1
routes; loopback 127.0.0.1:1443 is never filtered by zeptun, the guard or the
quota block.)
Fix: `[route] soft_allow_app = ["<exeDir>\tgproxy\aethone-tgproxy.exe"]` in
the zeptun TOML (`BuildZeptunToml`, whenever the binary is bundled; the
subsystem can be enabled while the tunnel is up, and zeptun installs its
filters once per session). `soft_allow_app` is AETHONE's zeptun patch
`scripts/zeptun-windows-soft-permit.patch` (Windows leg, after the
hybrid-routing patch): the same `ALE_APP_ID` permit at weight 13 as
`allow_app`, v4 and v6, **without** clearing the action right.

**Why not `allow_app`.** WFP arbitration (Microsoft, "Filter Arbitration"):
sublayers are evaluated from the highest weight down; a block overrides a
soft permit and is final; a hard permit can be overridden by a lower sublayer
only through a CALLOUT veto. zeptun's sublayer (0xFFFF) outranks the TGP quota
sublayer (0xFFFE), and the quota block is a static filter, so with the proxy
in `allow_app` the quota block would silently lose. With the soft permit:
zeptun's sublayer says "permit" (its own port-53 / IPv6 blocks are not
reached), the quota sublayer says "block", block wins. The Kill Switch guard
(0xFFFF, soft permits) is unchanged. Modelled and tested:
`tgproxy::WfpArbitrate` / `TgpWfpPermits` (`telegram_proxy_text_test`:
before = DNS blocked; after = permitted; quota block wins in either sublayer
order; a hard permit would defeat it; other apps still meet zeptun's blocks;
Kill Switch armed / hold; loopback untouched). The model is conservative: it
treats a static block below a hard permit as losing.

**Pin and DNS updates never touch live connections.** The supervisor sends
`IFINDEX` / `DNS` only on spawn, on a real change and after a resume
(`PlanPinUpdate`); a transient index 0 (a link flap, a tunnel coming up) keeps
the known index, so dials never go unpinned into a TUN. The launcher applies
both to new dials only; established upstream connections and the CF-name
cache are kept (`TestControlKeepsLiveSessions`). Guard reconfigures stay
add-new-before-delete-old in one transaction (`windows_guard.cpp`
`Reconfigure` / `SetTun`); the TGP permit is in every plan while enabled.

**Not changed (verified):** no Dart or native code restarts the proxy on a
VPN event (`tgProxyRestart` / `tgProxySetEnabled` are user actions only); the
SDM verdict refuses the proxy only for a real BLOCK rule in scope
(`Controller::SidecarRefused`); forced-direct and the own-image guard permit
apply only to flows that would otherwise be cut.

## 3. Kill Switch exemption

When the subsystem is enabled, `guard_lifecycle::BuildConfig` adds a fixed
own-image `telegram-proxy` (`ConfigInputs::telegramProxy`). This is an
`ALE_APP_ID` exact-path permit for the bundled image, resolved natively. It is
never a Dart-supplied path and never declarable through `guardCores`. A
missing binary is skipped and never refuses the VPN.

Toggling at runtime reconfigures an armed guard in place
(`Lifecycle::OnSidecarChange`, no gap). The TUN permit, or a hold, stays
exactly as it was. When the guard is not armed, the change is only remembered.

Why this is acceptable: the user enabled the subsystem explicitly, and only
one binary is exempt (exact path, under admin-writable Program Files, onedir
so the path is stable). The proxy dials only Telegram DCs over a pinned
socket, so a Kill Switch hold (reconnect, no TUN) does not cut Telegram. That
is the point of a VPN-independent Telegram path. The proxy also dials the
allow-listed Cloudflare-fronted fallback hosts (§2a). The permit has no
remote-address, protocol or port condition (`guard_plan.cpp` rows of weight
14 carry only `ALE_APP_ID`, on connect and recv/accept, v4 and v6;
`guard_lifecycle_test` asserts it). It therefore also covers the
launcher's own CF DNS: UDP 53 (and TCP 53) to the physical DNS servers and
TCP 443 to the DoH IPs. No guard change was needed. Consequences:

- No zeptun `allow_app` is added. That would be a hard permit, which defeats
  the quota block. Instead (§2b) the proxy is a zeptun `soft_allow_app`: a
  soft permit past zeptun's own port-53 / IPv6 blocks, which the quota block
  still overrides. The guard needs nothing new: its TGP permit already covers
  the CF DNS.
- The listener is 127.0.0.1 and requires the random per-install secret.
  Without the secret, a local program cannot use the proxy to get around the
  Kill Switch.

## 4. Accounting (SDM) and why nothing is counted twice

- **Identity**: the normalized path id of the proxy image (the existing model;
  no schema change, no version bump). `sdmQuotaState` and `sdmOverview` app
  entries for that id carry `"kind":"telegram-proxy"`. The tag is added to the
  JSON only and never persisted. `sdmTgProxyAppId` gives Dart the id for
  `sdmUpsertRule` / `sdmGrant` / `sdmSetScope`. A file written by this build
  is a plain version-1 `sdm_config.tsv`, tested line type by line type, and
  `sdm_config.{h,cpp}` are unchanged.
- **Not overhead, not protected**: the proxy image is removed from
  `overheadApps`, and therefore from the controller's own set. Its bytes are
  its own and it can be limited.
- **Source**: ETW `kEtw` per process. Telegram.exe → 127.0.0.1 is loopback,
  dropped by `sdm_meter`, so it is not counted for Telegram. The proxy's
  upstream sockets are charged once, to the proxy id, including TLS/WS
  framing. If a flow goes through the forced-direct relay, the relay's re-dial
  from `aethone.exe` is `~aethone-overhead`, which is reserved and never
  summed into an app. The zeptun ledger copy is used only for buckets ETW did
  not cover; ETW and the ledger are never summed. Upstream's own
  `up`/`down` stats are payload-only diagnostics (status `statsUp/Down`) and
  never feed a quota.

## 5. Enforcement

`sdm_policy` has a new **`Mechanism::kSidecar`** (`"sidecar-stop"`, coverage
full) for the apps in `PolicyConfig::sidecarApps`, which today is only the
proxy id. It is path-independent: VPN off (`Path::kOff`), TUN with or without
the route callback, or System Proxy. Gating is unchanged: D1 (enforce) **and**
the S3.8 scope, and every protection (own, critical, exempt) still wins.
Unmeasured usage never blocks.

When a block is active:

1. **Supervisor**: the verdict (`Controller::SidecarRefused`, lock-free on the
   published snapshot) is read before **every** spawn, on every supervisor
   tick (≤ 2 s), and right after every planner cycle (`SdmCycleLocked` wakes
   it). On refuse the proxy is stopped, which ends Telegram's long-lived
   WebSockets (new-flow REJECT alone would not), and it is held in `blocked`.
   It is never spawned while refused. This survives an app restart because
   verdicts, scope and switches persist and the first planner cycle runs
   before `TgProxyStartup`.
2. **WFP (belt and braces)**: a dynamic session with its own sublayer
   `{8f2b6e3a-5c1d-4b7e-9a41-AE7400000002}` holds one BLOCK filter per layer
   (ALE connect v4/v6, recv-accept v4/v6). Each filter has exactly one
   condition: the proxy's `ALE_APP_ID`. `BlockPlan` refuses anything but an
   absolute path, so the block is never unconditioned and never touches
   another app id. The guard's permits are soft, zeptun's hard permits
   cover only `aethone.exe`/`allow_app`, and zeptun's permit for the proxy is
   a SOFT one (`soft_allow_app`, §2b), so this block wins (sublayer 0xFFFE
   under zeptun's 0xFFFF; `TgpWfpPermits` in `telegram_proxy_text_test`). It is removed on
   release and at shutdown, and BFE removes it with the process anyway.
3. **TUN REJECT**: the proxy id is in the normal refuse set, so
   `RouteTunFlow` rejects its new TUN flows too.

**Release** (a grant, a window roll-over, a rule or limit change, scope or D1
off): the WFP block is removed and, if TGP is enabled, the proxy restarts at
once with no back-off.

**UI (merge into ci-bootstrap/v4.4, S3.12):** Windows has no data-limit UI
(the Windows Limits screen was removed on the default branch). The proxy page
shows a plain usage counter only: no limit card, no set/edit-limit controls,
no release actions.

**Usage sync with the Data Manager (S3.13 item 4):** the proxy page's «Data
usage» and the Windows Data Manager read the proxy's usage through ONE reader,
`lib/datamanager/tgp_usage.dart` (`TgpUsageReader`): `sdmOverview(period)`,
the entry of the proxy's SDM identity (`sdmTgProxyAppId`, falling back to the
`"kind":"telegram-proxy"` tag), quality passed through. The tunnel ledger
behind the rest of the Data Manager never sees the proxy (it is
forced-direct), so this is the proxy's only figure and nothing is summed
twice. The Data Manager (Windows only) shows a «Telegram Proxy» usage row
(name, send glyph on the accent disc, a «Proxy» badge, the period's figure
with sent/received; «today» → `day`, «this month» → `month`, every other range
shows today and says so) that opens the proxy page; the proxy page's
«Open in Data Manager» opens it on «today», scrolled to that row and marked,
and the row's tap then goes back. Usage only: still no limit UI for the proxy. Nothing in
the app can create, change or release a rule for the proxy any more. The
native enforcement above is unchanged: a rule already persisted in
`sdm_config.tsv` would still be enforced, and the page then names the state
(«Stopped by data limit») without offering an action.

## 6. Lifecycle

- **App start** (`main.cpp`): `SdmStart()` (first plan) → `TgProxyStartup()`.
  This wires the hooks, loads the config, makes the secret on first run,
  applies forced-direct and the guard image when enabled, and auto-starts the
  proxy unless it is blocked.
- **VPN connect / disconnect / mode switch**: nothing. The proxy keeps its
  process and pid; the session cleanup's reaper skips it (§2b); a network
  nudge re-sends `IFINDEX` / `DNS` only if they really changed.
- **Enable / disable / config**: the channel calls run off the platform
  thread and return the status at once. The supervisor thread does the
  spawn / stop and emits `onTgProxyState` on every visible change (state,
  port, pid, upstream, client, error, ifIndex, quota). The 10-s stats tick
  does not emit.
- **Quit / WM_ENDSESSION**: `ShutdownCleanup` stops the proxy **first**
  (graceful, 2 s), removes the WFP block, joins the supervisor, then does the
  rest as before. `ReapChildCores` also matches `aethone-tgproxy.exe` by
  image name **and** full path.
- **Crash of aethone.exe**: the job objects kill the proxy, stdin EOF also
  makes it exit, and both dynamic WFP sessions die with the process.

## 7. Channel (all off the platform thread)

| method | args | answer |
|---|---|---|
| `tgProxyStatus` | – | status map |
| `tgProxySetEnabled` | `enabled: bool` | status map (+`error` if `enabled` is missing) |
| `tgProxyRestart` | – | status map |
| `tgProxyConfig` | `port?: int` (absent = keep, 0 = auto, explicit only; default 1443), `regenerateSecret?: bool` | status map (+`error` on a refused change) |
| `tgProxySecret` | – | `{secret}` |
| `tgProxyOpenTelegram` | – | `{ok, error?}` |
| `tgProxyReadLog` | `maxLines` (default 200, max 5000) | `{lines:[…]}` (redacted) |
| `sdmTgProxyAppId` | – | `{appId}` |
| event `onTgProxyState` | – | status map |

Status map keys: `enabled, state, port, link, linkHttps, pid, lastError,
lastLine, upstream, client, statsUp, statsDown, restarts, ifIndex,
quotaBlocked, appId, version`. These are additive: `crashLoop`, `retryAt`
(epoch ms, 0 = none) and `binaryPresent`. The secret is never a member.

## 8. Tests

Pure parts, host-tested with the CI flags (ASan/UBSan, `-Wconversion
-Wshadow -Werror`; the controller also runs under TSan):

| suite | before → after |
|---|---|
| `telegram_proxy_text_test` (new) | 259 → 286 (CF addendum: no fixed flags, fixed-1443 default + `M` migration) → 329 (CF DNS: `--dns`, `DNS` line, server filter) → 689 (VPN isolation: reap scope, pin updates, a 10-min VPN on/off/mode-switch run of the supervisor, WFP arbitration model) |
| `sdm_policy_test` (kSidecar any path, gates, release) | 73 → 140 |
| `sdm_controller_test` (VPN off, restart, v1 file, concurrent) | 228 → 259 |
| `route_policy_test` (forced-direct first, others unchanged, live) | 111 → 140 |
| `guard_lifecycle_test` (own image, live reconfigure, hold kept) | 81 → 107 → 108 (TGP permit is app-path only) |

`telegram_proxy_text_test` runs in `scripts/check_proxy_text.sh` and the SDM
S3.6–S3.8 workflow (g++ and MSVC).

Launcher (Python, `native/tgproxy/tests`): 44 → 78 → 80 (VPN isolation:
`TestControlKeepsLiveSessions`, IFINDEX / DNS lines keep established
connections and the CF cache) (`test_cf_dns.py`: DNS
wire format, ID/RCODE/QR/question checks, fake-ip and poisoned answers,
physical DNS before the OS resolver, DoH on UDP timeout, certificate
checks, TCP retry on TC, TTL cache, pinning, `DNS` line, `--dns`).

zeptun soft-permit patch: `config_json` / `config_toml` (`soft_allow_app`) and
`wfp.permitFlags` (hard = CLEAR_ACTION_RIGHT, soft = 0) tests; the patched
tree (pin + hybrid + soft-permit) runs 132 passed / 8 skipped / 0 failed with
Zig 0.16.0 (129 before the patch), and `wfp.install` / `windows.zig` pass
semantic analysis for `x86_64-windows-gnu`.

The Win32 half cannot be run off Windows. It was syntax-checked with
mingw-w64 (`-Wall -Wextra -Wconversion -Wshadow -Werror`). MSVC `/W4 /WX`
and runtime behaviour on a real Windows host are **not tested** yet.
The CF DNS change (`telegram_proxy_windows.cpp`, `windows_net.cpp`) was
compiled with zig's mingw target (`-target x86_64-windows-gnu -Wall -Wextra
-Wconversion -Wshadow -Werror`, both files clean).

## 9. Limitations and open risks

- **Not proven on Windows**: process spawn, the pipes, DPAPI, the WFP block,
  `IP_UNICAST_IF` under an active Wintun session, and ETW attribution of a
  PyInstaller onedir process. None of these has been run on a real host.
- **Forced-direct needs a routed TUN session** (a routing policy installed).
  It is only a safety net; the pinned egress is the primary path.
- **IPv4 owner lookup only**: the safety net and TUN REJECT cover IPv4 flows.
  The proxy dials IPv4 only.
- **A same-path binary replaced by an admin** would inherit the permit.
  Program Files ACLs are the protection here, as for the other cores.
- **Moving the install directory changes the SDM app id**. Rules keyed to the
  old path stay listed but do not match. This is the existing model's
  limitation for every app.
- **A fixed port that stays busy** ends in `port-conflict` after the
  crash-loop cap. Since 1443 is now the default, a machine where 1443 is
  taken starts in `port-conflict` until the user changes the port (or picks
  auto).
- **CF fallback** (§2a): its DNS no longer depends on the OS resolver, so
  it works with the VPN on (physical DNS through zeptun's soft permit, §2b,
  then DoH) and during a Kill Switch hold. Residual risk: where `1.1.1.1` / `1.0.0.1`
  on 443 are blocked **and** the ISP's DNS poisons the baked CF domains,
  the CF fallback has no DNS and is unavailable. It also relies on
  third-party domains frozen at the pin, and on hard-coded Cloudflare ranges.
  The runtime path (Windows sockets, `IP_UNICAST_IF` on UDP, zeptun's port
  53 block) is not proven on a real host.
- **VPN isolation (§2b) is not proven on a real host**: the soft-permit
  arbitration is modelled from Microsoft's documentation, not observed. WFP
  leaves the order of the two 0xFFFF sublayers (zeptun, guard) undefined; the
  tests cover both orders. The soft permit also lets the proxy image past
  zeptun's IPv6 block; the launcher dials IPv4 only. A Windows build without
  the zeptun soft-permit patch would reject the TOML key (zeptun refuses
  unknown keys): the patch and the TOML change ship together.
- **The Kill Switch exemption is deliberate**: while TGP is enabled, Telegram
  traffic leaves through the physical NIC even during a Kill Switch hold. Only
  Telegram DCs and the allow-listed CF hosts that resolve to Cloudflare are
  reachable through it, and only with the secret.
