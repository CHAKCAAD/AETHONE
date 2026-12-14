# Security & Network Reliability — Phase 1 (Android)

Branch `feature/security-network-reliability-phase1`, base `2df90062`
(`feature/smart-data-manager` = `ci-bootstrap/v4.4`). Status words follow the
project rule: **Implemented** = code + automated tests; **NOT TESTED** = no
device / emulator evidence yet. Nothing here is device-tested.

## 1. Architecture (what owns what)

| Piece | File | Role |
|---|---|---|
| `TunPlan` | `android/…/net/TunPlan.kt` | Pure TUN plan: IPv4 always; IPv6 **captured atomically** or **not configured** (blocked). Applied to a `TunSink` (Builder in prod, recorder in tests). |
| `AppScopePlanner` | `net/AppScopePlanner.kt` | Pure per-app scope: allow/disallow lists, shared-UID guard, uninstalled picks, curated system exclusions, a report of what was really applied. |
| `SystemExclusions` | `net/SystemExclusions.kt` | Curated list (captive-portal sign-in app only), profile `off` / `public_wifi`. |
| `ProtectionPolicy`, `HoldState`, `ProtectionLevel` | `net/ProtectionPolicy.kt` | Pure kill-switch decisions + generation-tagged hold bookkeeping. |
| `ProtectionStore` | `net/ProtectionStore.kt` | Native copy of the kill switch + exclusion profile (usable without a Flutter engine). |
| `NetworkWatch` + `NetworkModel` | `net/NetworkWatch.kt`, `net/NetworkModel.kt` | One default-network callback for the VPN service lifetime, 1.5 s settle, change classification. |
| `AethoneVpnService` | `AethoneVpnService.kt` | Owns the TUN, the hold TUN, the engine lifecycle (unchanged `EngineLifecycle`), the network sensor. |
| `ProtectionChannel` | `lib/connection/protection_channel.dart` | Dart bridge: status, settings, open system VPN settings. |
| `NetworkRecoveryPolicy` | `lib/connection/network_recovery.dart` | Dart: usable/captive/lost/flapping, bounded cancellable waits, wake-on-change. |
| `PlatformEngineAdapter` | `lib/connection/platform_engine_adapter.dart` | Owns the connection lifecycle (unchanged walk generations); now names the stop reason and waits for a usable network before recovery/failover. |

Connection lifecycle ownership is unchanged and single: the Dart adapter's
walk generation decides; the service executes; `EngineLifecycle` serialises
native start/stop. Phase 1 adds no second owner — the hold is a service-side
*state of the TUN*, entered and left only through `requestStop(kind)`, a new
start, a user stop, revoke or destroy.

## 2. IPv6 (A)

Official contract (`VpnService.Builder.allowFamily`): when no address, route
or DNS server of a family is added, every outgoing packet of that family from
an app inside the VPN is **blocked**; once one is added the family is allowed
and anything not routed into the TUN falls through to the physical network.

* Shield off: the TUN carries no IPv6 parameter → IPv6 **blocked** for every
  tunneled app (apps fall back to IPv4 inside the tunnel). This was already
  the de-facto behaviour; it is now an explicit, tested plan.
* Shield on: IPv6 **captured** (`fdfe:dcba:9876::1/126`, `::/0`, DNS `::2`).
  If any of the three calls fails the builder is **discarded and rebuilt
  IPv4-only** → IPv6 blocked. The old sequence could leave the address added
  and `::/0` missing (family allowed, unrouted = leak).
* The hold TUN is IPv4-only → IPv6 blocked during a hold too.
* No `allowBypass()` / `allowFamily()` anywhere (the sink contract cannot
  express them — asserted by a test).
* Per-app excluded apps use the physical network by design (both families).

Why not full IPv6 through the tunnel for every mode now: zeptun's IPv6 path is
only exercised under the shield, the upstream cores' IPv6 egress is
unverified, and blocking is provably safe from the platform contract.
Phase 2 can switch the default after a device test (see §8).

## 3. Kill switch & Always-on (B)

The existing «Kill Switch» preference (default ON in the UI) enforced
**nothing** before Phase 1. It is now enforced on Android:

| Stop kind (who) | Kill switch off, no lockdown | Kill switch on **or** system lockdown |
|---|---|---|
| `user` (Disconnect, notification, tile) | teardown | teardown |
| `reconnect` (walk replaces the session, failover, protocol/mode switch) | **hold, max 60 s** | hold until the user acts |
| `failure` (terminal walk failure, core died) | teardown | hold |
| `external` (Always-on start, boot) | step aside (no TUN) | hold |
| `revoked` / `destroy` | teardown | teardown |

*Hold* = a blocking TUN established **before** the engine stops (the
documented seamless handover of `Builder.establish`: the old interface is
deactivated when the new one exists, so traffic never falls back to the
physical network). Nobody reads the hold TUN: tunneled packets are dropped.
A new start replaces the hold the same way; a failed start re-establishes the
hold before closing its own fd. A proxy-mode walk ends the tunnel with `user`
(a hold must not block proxy mode).

What Android does **not** let an app enforce: anything after AETHONE's process
dies (the TUN closes with it). Only Android's Always-on VPN + «Block
connections without VPN» covers that; the app reads `isAlwaysOn()` /
`isLockdownEnabled()` (API 29+, only on a running service; otherwise
*unknown*, never guessed) and offers a button to the system VPN page.
`ProtectionLevel` = `system-lockdown` | `app-kill-switch` | `none`.

Always-on start without UI: the service used to start zeptun on port 1819
with no core and report `running=true` (a black hole that claimed Connected).
Now it holds (kill switch / lockdown) or steps aside, and `status()` reports
a hold as `running=false, blocking=true`; the Dart resync shows
`failed(killSwitchBlocking)` with Connect / Disconnect.

Ways out of a hold that need no app UI: the notification's Disconnect (its
600 ms fallback now also releases a hold), the 60 s bound without the kill
switch.

Desktop: the preference is still not enforced; the security page says so.

## 4. Captive portal (C)

* Detection: `NET_CAPABILITY_CAPTIVE_PORTAL` / `VALIDATED` of the physical
  default network (the app's own UID is outside its TUN, so its default
  network *is* the physical one).
* During a hold the notification says the Wi-Fi needs sign-in.
* Recovery does not fail over while the portal is unsigned; once the network
  validates (or stops being captive) the waiting recovery probes at once.
* Opt-in **Public Wi-Fi sign-in** exclusion: only
  `com.android.captiveportallogin` / `com.google.android.captiveportallogin`
  (when installed) leave the tunnel, so the system sign-in page can load.
  Bounded (two named packages, `<queries>` names exactly them), traceable
  (`protection().scope.systemExcluded`), lifecycle = the setting, applied at
  the next connect. Off by default.
* Whether the system sign-in app already bypasses an app VPN on its own
  (it binds to the captive network) is device-dependent and NOT TESTED; the
  exclusion makes it deterministic. Under system lockdown Android blocks
  excluded apps anyway (platform rule).

## 5. System app exclusions (D)

* Picker visibility: launcher `<queries>` only; no `QUERY_ALL_PACKAGES`.
* Shared UID: Builder lists apply per UID. A disallow pick whose UID is shared
  with packages that are not excluded is **not applied** (stays tunneled) and
  reported; a declared `sharedUserId` with siblings hidden by package
  visibility counts as "siblings unknown" (not applied). Core system UIDs
  (< 10000) may carry siblings for the curated list only.
* Install / uninstall / update: the scope is computed at each tunnel start;
  an app installed later is tunneled until the next connect (disallow mode,
  safe direction) or outside (allow mode, the meaning of an allow-list).
* The real scope reaches Family Shield's exclusion audit and Smart Data
  Manager's `tunnelScope()`.

## 6. Network recovery (E)

* Sensor: `NetworkWatch` (service lifetime, settle 1.5 s) →
  `onNetworkEvent` → `NetworkRecoveryPolicy`.
* Usable = present and not captive (`VALIDATED` not required: many networks
  block Android's connectivity check while tunnels work).
* `_iapeRecover` / core-death failover first wait (≤ 120 s, cancellable by
  disconnect / a new walk) for a usable network; flapping (≥ 4 switches or
  losses in 60 s) needs 8 s of quiet. A usable change wakes the probe at once.
* No new retry loop was added: the existing failover is bounded by the IAPE
  switch budget; a Manual pick is still never restarted behind the user's
  back (owner rule). Every wait removes its waiter and timer.

## 7. Tests

Kotlin (JVM, `net.*`): `TunPlanTest`, `AppScopePlannerTest`,
`ProtectionPolicyTest`, `NetworkChangeClassifierTest`. Dart:
`test/security_phase1_test.dart`, `m2_engine_test.dart` group
«Security Phase 1». CI runs `net.*` in native-ci and android-debug and fails
closed if the suites are missing.

## 8. Real-device acceptance still required

1. IPv6 network (Wi-Fi + mobile with v6): `curl -6` / test-ipv6 inside a
   tunneled app — shield off must fail fast (blocked), shield on must exit
   via the tunnel; `tcpdump`/PCAPdroid on the physical interface must show no
   app IPv6 packets.
2. Protocol switch and IAPE failover while a ping runs: no packet on the
   physical interface from tunneled apps between sessions.
3. Kill switch on: kill the core (adb) → hold notification, no direct
   traffic; Disconnect releases it.
4. Always-on + lockdown on, reboot: hold notification «tap to connect»; with
   kill switch off and no lockdown the service steps aside.
5. Captive portal (hotel / airport or a local portal): sign-in with and
   without the Public Wi-Fi exclusion; reconnect after validation.
6. Shared-UID app in the disallow list: reported, still tunneled.
7. Wi-Fi ↔ mobile switching, airplane mode, Doze overnight: no reconnect
   storm, no stale «connected».

---

# Phase 1.1 — Security validation & critical fixes (Android)

Status words used here: **verified (unit/JVM)** = proven by a test in this
repo that runs without Android; **CI-only** = Robolectric/Gradle, runs in
GitHub Actions; **NOT TESTED** = needs a real device (Redmi Note 13 4G
reference) — see §P1.1-8. Nothing below claims "no leak" on a device.

## P1.1-1 TUN ownership (CRITICAL #1)

`net/TunGuard.kt` is the single owner of both descriptors the VpnService
can hold: the **session** TUN (read by zeptun) and the **hold** TUN
(blocking, unread). Invariant:

> While AETHONE intends to keep tunneled traffic blocked, it never closes
> the last interface that owns the VPN network unless a replacement already
> owns it; it never holds two blocking interfaces; every descriptor is
> closed exactly once.

| Path | Phase 1 | Phase 1.1 |
|---|---|---|
| RECONNECT/FAILURE stop, hold TUN establish OK | hold first, engine stops, session closed | unchanged |
| hold TUN establish returns **null / throws** | `enterHold` false → full stop → session closed → **direct egress** | session TUN **adopted** as the block (engine stops; fd stays open, unread) |
| port-change restart, hold fails | `stopTunnel` → gap until new establish | adoption, no gap |
| new session TUN up, `nativeStart` fails during a hold | fresh hold attempted; if it failed, fd closed → gap | fresh hold, else the failed session's TUN kept as block |
| repeated stops during a hold | new hold TUN each time | existing hold kept (one hold) |
| consent revoked (`prepare()` ≠ null) | teardown | teardown (Android already removed our interface; nothing can hold) |

Why adoption is safe: zeptun's `.fd` device never closes the descriptor it
is handed (`native/zeptun/src/engine.zig`, `.fd` branch; `destroy` closes
only `opened` for the `.tun` kind) — Java owns it. After `nativeStop` no
thread reads it; the kernel drops what enters it. Same scope and IPv6
state as the session (a shield-captured IPv6 stays captured = blocked).

Rejected: closing every fd in `onDestroy/onRevoke` (`releaseAll`) — an
asynchronous engine stop (EngineLifecycle PENDING) may still read the
session fd; closing it early risks fd-number reuse. The session closes
through the engine teardown only.

Straggler start (concurrency audit): a start intent of an old session that
arrives while a newer session/hold is live is now ignored (it used to
overwrite `sessionId`/`socksPort` and stop the live engine).

## P1.1-2 Kill switch — one source of truth (CRITICAL #2)

Confirmed defect: Dart default ON, native default OFF, unawaited sync.

Policy now: **native `ProtectionStore` is the source of truth on Android.**
Resolution: stored native Boolean → the Flutter preference of an existing
user (`FlutterSharedPreferences`, `flutter.aethone.settings.killSwitch`,
migrated and persisted) → **default ON** (the value the UI always showed;
fail-closed). Corrupt values (wrong type) never crash; they are skipped
and the default applies. A stored choice is never overwritten by a
default. Writes use `commit()`; the UI adopts the value native reports
after every write and at startup.

| Scenario | Result |
|---|---|
| fresh install, UI never opened, Always-on start | native resolves ON (persisted) → hold; UI later shows ON |
| upgrade from pre-native build, user had OFF | migrated OFF before any UI run |
| native and Dart disagree, both stored | native wins (it is what is enforced) |
| Dart prefs corrupt | not a choice; native value shown |
| change while connected | synchronous native write; ON escalates a running hold to indefinite |
| Flutter engine dead, service alive | service reads native only — unaffected |

**Default ON consequence (documented):** with Always-on but *without*
Android lockdown, a boot-time Always-on start of a fresh install holds a
blocking TUN until the user connects or taps Disconnect in the
notification. This is the kill-switch promise; the owner may choose OFF
(one constant: `KillSwitchResolver.DEFAULT` + `ConnectionStore.killSwitch`).

## P1.1-3 Protection state model (§5)

Runtime headline (`ProtectionPhase`, from native `state` + network):
active · holding traffic · waiting for network (hold + no network /
captive) · starting · configured (kill switch or lockdown on, no tunnel —
**traffic not protected now**) · disabled · error (hold wanted but no
interface open, or engine STOP_FAILED) · unavailable (no native layer).
Four separate lines: Kill switch (setting) · Always-on · Lockdown · VPN
interface (tunnel / blocking / none). Always-on/Lockdown are only readable
from a running service on API 29+; otherwise "unknown", never guessed.
The section re-reads native on kill-switch change, on app resume (return
from Android VPN settings) and every 3 s while visible.

Kill switch turned OFF during a hold: the hold is **not** released (no
accidental exposure); the UI says it stays until the user connects or
taps Disconnect.

## P1.1-4 Always-on / Lockdown

- External start (no session extra): hold iff kill switch (resolved) or
  lockdown; otherwise step aside (no fake Connected).
- Lockdown is Android's guarantee and the only one that survives process
  death; AETHONE's hold lives only while its process lives.
- `isAlwaysOn/isLockdownEnabled` are unreadable when the service is not
  running → UI "unknown".

## P1.1-5 IAPE phase 2 integration status

Separate branch `feature/security-phase1.1-iape-integration` (Phase 1.1 +
cherry-picked 7de15643, ccb6584e; one textual conflict = imports). Behaviour
resolution: the Auto walk now waits for a usable network (bounded 120 s,
cancellable) instead of failing candidates behind a captive portal; the
wait does not consume the 240 s overall budget; an attempt that spans a
network disruption (lost / switched / captive) is not learned and the same
candidate is retried (max 2 per walk). Not merged anywhere.

## P1.1-6 Captive portal / network recovery limits

Unchanged from Phase 1 §4/§6: no dynamic captive-portal exclusion (needs a
TUN re-scope); the hold without kill switch is bounded to 60 s — a longer
network wait can therefore end with traffic direct (no kill switch chosen).

## P1.1-7 IPv6

Unchanged (Phase 1 §2): IPv6 blocked for tunneled apps unless Family Shield
captures it atomically. Adoption keeps the session's IPv6 state.

## P1.1-8 Device validation — NOT TESTED

See `docs/device-test-plan-redmi-note13.md`.
