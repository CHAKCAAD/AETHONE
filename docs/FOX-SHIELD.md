# Family Shield × Fox port 1824 (M4.3 Workstream C1)

## What was missing

`SocksAuth.Listener.FOX` (1824) was listed and Family Shield probed it, but no runtime
guard was ever recorded for it: `FamilyShield.probeListenerSet` resolved `guard = null`
for 1824, so a running Fox listener would always have been reported *exposed*, and
nothing tied the port's state to the Fox session lifecycle.

## Core facts (source-verified, AETHONE-fox-core @ 2ebf39d)

* `internal/socks5/server.go` `Listen`: refuses any host but `127.0.0.1`
  (`ErrNotLoopback`) **before** opening a socket; binds `net.Listen("tcp4", "127.0.0.1:N")`
  (IPv4 loopback only, no `::`/`0.0.0.0`).
* `internal/host/host.go` `parse`: `listen_host must be 127.0.0.1`; username 1..255,
  password 16..255 bytes.
* RFC 1929 mandatory: only method 0x02 is offered; a greeting without it gets
  `[5, 0xFF]`; credentials compared with `crypto/subtle`.
* Bind failure (port in use) → `ok:false`, `E_CONFIG`, message
  `listen tcp4 127.0.0.1:N: bind: address already in use`.
* App side, before IPC: `FoxConfigRules.startProblem` refuses a non-127.0.0.1 host;
  after START: `FoxIpc.boundPort` refuses a reply not on `127.0.0.1` or on another port.

## Design (`fox/FoxPortGuard.kt`)

| event | guard |
|---|---|
| START ok + port contract passed (`FoxCoreClient.armSession`) | **armed** for the bound port (`fox-core-auth`) |
| STOP | released (`stop`) |
| unbind / SHUTDOWN | released (`unbind`) |
| `:fox` binder death / disconnect | released (`fox-died`) |
| port contract violation | released (`port-contract`), listener stopped |
| START fails (busy port or any error) | never armed |

* Family Shield: `guard = FoxPortGuard.guardFor(port)`; a port is **guarded only if armed
  AND the foreign no-auth probe (toybox nc, another process) was refused**
  (`LoopbackSession.guarded`) — the record never stands alone.
* `:fox` crash: the kernel closes the listener with the process; the client's death
  handling releases the guard. If another app later takes 1824, the status shows it
  listening **without** a guard → exposed (fail-closed).
* Busy port: `FoxPortGuard.busyPortError` rewrites the core's bind failure to
  `E_CONFIG: port_busy: 127.0.0.1:1824 is already in use by another listener; Fox did not start …`
  (class stays `E_CONFIG` = usage → never counts toward the crash-loop hold). Works for
  the api-2 `error_code` form and the api-1 PoC JSON `error` form.
* Kill switch: independent by design. The kill switch holds the TUN; the guard describes
  the loopback listener. Neither arms nor releases the other. (Fox is not wired into the
  tunnel yet — feature flag off — so there is no Fox-specific kill-switch path to test.)

## Tests

* JVM `FoxPortGuardTest` (18 + 2 host-core cases): lifecycle, owner scoping, status rule,
  real loopback `ServerSocket` listeners (auth-required vs. open foreign proxy), busy-port
  mapping and classification, and — with `-Dfox.hostlib` — the **real core**: busy port
  error recognised, `127.0.0.1` only (not reachable on a non-loopback address), no-auth
  refused (`05 FF`), closed after stop, `0.0.0.0` refused by core and by `FoxIpc`.
* Emulator `fox-r8-emulator` (minified APK, `scripts/fox-r8-emulator.sh`): S1–S10
  (start on 1824, `/proc/net/tcp` shows `127.0.0.1` only, shell-uid no-auth probe refused,
  guard armed/released on stop, `adb reverse` holds 1824 → `port_busy`, `kill -9` of `:fox`
  → guard `fox-died` and listener gone).
