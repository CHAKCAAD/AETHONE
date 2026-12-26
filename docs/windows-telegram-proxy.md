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
stdin [--dc-ip DC:IP …] --no-cfproxy --no-h2 [--verbose]`.
The fixed flags come from `tgproxy::FixedFlags()`. The secret appears only on
the child's command line, which is wiped from memory after `CreateProcessW`.
It never appears in a log line, status, or event.

**Control (stdin)**: `IFINDEX <n>` on start, on every change of the best
physical IPv4 interface (`winnet::PhysicalIfIndexV4()` = the same
`BestPhysicalIndex` the bypass relay pins to), on a net-watcher event, and
after a resume from sleep. Resume is detected when the gap between
`GetTickCount64` and `QueryUnbiasedInterruptTime` grows. `SHUTDOWN` starts a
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
- **Ports**: a fixed port is used exactly. If it is busy, the state is
  `port-conflict`; the proxy never silently moves. With port 0 (auto) the
  order is: the last auto-chosen port (so a saved Telegram link stays valid),
  then 1443, then an OS-chosen free loopback port.

**Persistence**: `<filesDir>\tgproxy\config.tsv` is a versioned header with an
FNV-1a checksum and an atomic replace, the `sdm_config` style. It holds
enabled / port / last auto port / dc-ips / verbose. The secret is stored as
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
   only literal Telegram DC IPs (`--no-cfproxy`, no refresh / update checks),
   so it needs no DNS (zeptun's fake-IP DNS is never involved), and IPv6
   upstream is off. With the VPN on, the TUN's 0/1 + 128/1 routes do not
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
is the point of a VPN-independent Telegram path. Consequences:

- No zeptun `allow_app` is added. That would be a hard permit, which defeats
  the quota block, and it is not needed: no DNS, no IPv6.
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
   another app id. The guard's permits are soft and zeptun's hard permits
   cover only `aethone.exe`/`allow_app`, so this block wins. It is removed on
   release and at shutdown, and BFE removes it with the process anyway.
3. **TUN REJECT**: the proxy id is in the normal refuse set, so
   `RouteTunFlow` rejects its new TUN flows too.

**Release** (a grant, a window roll-over, a rule or limit change, scope or D1
off): the WFP block is removed and, if TGP is enabled, the proxy restarts at
once with no back-off. Creating a BLOCK limit from the proxy's UI must also
add it to the scope (`sdmSetScope`, an explicit user act; Flutter side).

## 6. Lifecycle

- **App start** (`main.cpp`): `SdmStart()` (first plan) → `TgProxyStartup()`.
  This wires the hooks, loads the config, makes the secret on first run,
  applies forced-direct and the guard image when enabled, and auto-starts the
  proxy unless it is blocked.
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
| `tgProxyConfig` | `port?: int` (absent = keep, 0 = auto), `regenerateSecret?: bool` | status map (+`error` on a refused change) |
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
| `telegram_proxy_text_test` (new) | 259 |
| `sdm_policy_test` (kSidecar any path, gates, release) | 73 → 140 |
| `sdm_controller_test` (VPN off, restart, v1 file, concurrent) | 228 → 259 |
| `route_policy_test` (forced-direct first, others unchanged, live) | 111 → 140 |
| `guard_lifecycle_test` (own image, live reconfigure, hold kept) | 81 → 107 |

`telegram_proxy_text_test` runs in `scripts/check_proxy_text.sh` and the SDM
S3.6–S3.8 workflow (g++ and MSVC).

The Win32 half cannot be run off Windows. It was syntax-checked with
mingw-w64 (`-Wall -Wextra -Wconversion -Wshadow -Werror`). MSVC `/W4 /WX`
and runtime behaviour on a real Windows host are **not tested** yet.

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
  crash-loop cap. Auto mode avoids this.
- **The Kill Switch exemption is deliberate**: while TGP is enabled, Telegram
  traffic leaves through the physical NIC even during a Kill Switch hold. Only
  Telegram DCs are reachable through it, and only with the secret.
