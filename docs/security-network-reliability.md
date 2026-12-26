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
| consent revoked (`prepare()` ≠ null) | teardown | teardown (Android already removed our interface; nothing can hold) — **superseded by Phase 1.2**: `prepare()` is no longer called on this path, and `establish()==null` is no longer adopted (see §P1.2) |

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

---

# Phase 1.2 — VPN consent race, TUN ownership & revocation safety (Android)

Branch `feature/security-vpn-consent-race` (base `9f1d732d`). Status words as
in Phase 1.1. Nothing here claims "no leak": that needs PCAP on the physical
interface of the reference device (§P1.2-8).

## P1.2-1 The Android contract (AOSP source, not assumptions)

Read from `frameworks/base` (`services/.../connectivity/Vpn.java`,
`core/java/android/net/VpnService.java`, `VpnManagerService.java`):

| Call / event | What really happens |
|---|---|
| `VpnService.prepare(ctx)` | `Vpn.prepare(ourPkg, null)`. Current owner + consented → `null` (no-op). **Not the owner but pre-consented (appop) and no other always-on package → `prepareInternal(ourPkg)`: the current VPN's interface is reset, that app gets `onRevoke`, and `null` is returned.** Owner but appop revoked → `prepareInternal(LEGACY)` (we are torn down) + intent. So `prepare()` is a **takeover**, not a query. |
| `Builder.establish()` → `null` | Only when `callingUid != mOwnerUID` (another package was prepared / not prepared) or our consent appop is gone. Never a transient failure. |
| `Builder.establish()` throws | `SecurityException` / `IllegalArgumentException` / `IllegalStateException` (also `RemoteException` wrapped, and `throwIfLockdownEnabled` for the legacy lockdown VPN). The catch block restores `mInterface`/`mNetworkAgent`, **but** steps already run are not undone: `startNewNetworkAgent` may have disconnected the old agent and `jniReset(oldInterface)` may have run. "The existing interface remains untouched" holds for early failures only. |
| Another VPN activated | its prepare → `prepareInternal(other)`: our interface `agentDisconnect` + `jniReset`, then a **ONE-WAY** `onRevoke` to us. |
| `onRevoke()` | "the VPN interface is already deactivated by the system"; delivered on a **binder thread**; the system does not wait for it. |
| Old TUN after revoke / handover | the fd stays **open and valid**, the interface carries nothing. An open `ParcelFileDescriptor` proves nothing. Closing it only removes a dead interface. |
| Always-on | `prepare(other)` cannot dethrone an always-on package; the user must change the setting first (then `prepareVpn(LEGACY)` → our `onRevoke`). |
| Lockdown | system-level block of every uid except the VPN app/allowlist whenever no VPN network is up — the only guarantee that survives AETHONE's process. |

## P1.2-2 Root cause (verdict: CONFIRMED, refined)

1. **The race exists.** Phase 1.1 sampled `consent = prepare()==null`, then
   called `establish()`, and adopted the session fd on **any** `null`.
   Because `null` means "not owner / no consent" (P1.2-1), a `null` after a
   `true` sample *is* a consent loss in between. In the takeover path our
   interface was already reset before `establish()` ran, so AETHONE adopted
   a dead fd and reported `blocking` (status, card, Dart resync
   `killSwitchBlocking`, notification "traffic blocked") until `onRevoke`
   arrived. Traffic itself was decided by Android (other VPN, Lockdown, or
   direct) — the bug was a **false BLOCKING claim**, not an extra egress
   path created by AETHONE.
2. **Worse, adjacent: the "consent check" was a takeover.** `consentOk()`
   ran on `enterHold`, `stopSelfUnlessHolding` and — evaluated eagerly — on
   **every** `startCleanup`. After the user switched to another VPN (or
   tapped Disconnect in Android settings), a reconnect/failure stop or a
   failed start could silently re-prepare AETHONE, revoke the user's chosen
   VPN and establish a blocking hold.
3. **fd closed under a live reader.** `onRevoke` / `stopFromUser` /
   `onDestroy` call `releaseHold()` right after `stopTunnel()`, which may
   return PENDING/JOINED; when the hold was an *adopted session*, native
   could still read it (the hazard Phase 1.1 rejected for `releaseAll`).

## P1.2-3 Fix

* **No `prepare()` on any stop / hold / cleanup path.** `establish()` is the
  authority. `prepare()` stays only in the explicit start (`startReserved`,
  the v4.29 cold-start adoption), behind a gate: a start whose request
  (`noteStart`) predates a revoke never re-prepares (`abort("revoked")`).
* **Typed establish** (`TunGuard.Establish`): `Ok` / `NotPrepared` (null) /
  `Threw`.
* **Covers** (`TunGuard.Cover`): `NEW_HOLD` (verified), `KEPT_HOLD`
  (verified), `ADOPTED_UNVERIFIED` (establish threw: the session fd is kept —
  closing it could only open a path — but nothing proves it blocks),
  `CONSENT_LOST` (null, a latched revoke, or a result that raced a revoke),
  `NO_INTERFACE`.
* **Revoke latch + epoch.** `onRevoke` calls `tun.onRevoked()` **first**
  (epoch++, `consentLost`, hold released). A cover whose ticket is stale
  drops its result (a fresh fd is closed) and never re-latches (so a newer
  explicit session is not clobbered). A start's own `establish()==null`
  latches too (`onEstablishRefused`). Only `installSession` under the current
  ticket (an explicit start) clears the latch. `enterHold` re-checks the
  latch after its bookkeeping.
* **I2 — no close under a live reader.** The fd handed to the engine is
  tracked; releasing it before `onEngineStopped` (teardown after
  `nativeStop`, or an abandoned start whose engine is gone) defers the close
  to that moment. STOP_FAILED leaves it open (fail-closed, as before).
* **State** (`net/ProtectionState.kt`, pure): `protected`, `revoked`,
  `blocking` (verified hold only), `unknown` (unverified hold), `error`,
  `starting`, `off`. `status()` never says `blocking` for an unverified hold
  and says `revoked` after a revoke; the notification says "protection state
  unknown" for an unverified hold. Dart maps `revoked`/`unknown` to their own
  `ProtectionPhase` values (card text in en/fa/ru/zh, tk→en); no redesign.

Binder / deadlock analysis: `establish()`, `prepare()`, `isAlwaysOn()` and
`isLockdownEnabled()` are never called under `TunGuard.lock` or `holdLock`;
descriptors are closed outside the lock; the system sends `onRevoke` one-way
and never waits for AETHONE, so no cross-process lock cycle exists.

## P1.2-4 Outcome per failure path

| Path | Phase 1.1 | Phase 1.2 |
|---|---|---|
| hold `establish()` OK | new hold, engine stops, session closed | unchanged (verified `blocking`) |
| hold `establish()` → `null` | session adopted, `blocking` | `CONSENT_LOST`: no hold; full teardown; state `revoked` |
| hold `establish()` throws (early) | session adopted, `blocking` | session kept, **`unknown`** (never `blocking`) |
| hold `establish()` throws (late, old iface reset) | session adopted, `blocking` (false) | session kept, `unknown` |
| revoke between check and establish | adopted dead fd, `blocking` | `CONSENT_LOST`, `revoked` |
| revoke while the hold callback runs | fresh fd kept / dead fd adopted | result dropped (fresh fd closed), `revoked` |
| reconnect stop / failed start after another VPN took over | `prepare()` took the VPN back | no takeover; `revoked` |
| `onRevoke` while the stop is PENDING (adopted hold) | adopted fd closed under the reader | close deferred to the engine teardown |
| `onRevoke` during STARTING | stop recorded; status could show `starting`/`blocking` | same lifecycle; status `revoked` |
| stale callback after a new explicit session | — | cannot touch the new session or the latch |
| Kill switch OFF during a hold | hold kept | unchanged (hold kept) |

## P1.2-5 FD ownership model

| Transition | session fd | hold fd | VPN owner (system) |
|---|---|---|---|
| explicit start, establish OK | new fd, engine reads it | previous hold released (handover) | AETHONE (new session iface) |
| RECONNECT/FAILURE stop, hold OK | closed by teardown after `nativeStop` | new fd, verified | AETHONE (hold iface) |
| stop, establish null | closed by teardown after `nativeStop` | none | another app / none |
| stop, establish threw | moved to hold role (unverified); never closed early | = former session | unknown (AETHONE or none) |
| `onRevoke` | stays with the engine; closed by teardown | fresh hold closed at once; adopted one deferred to the teardown | another app / none |
| new session over a hold | new fd | released after the new iface owns the network | AETHONE |
| start abandoned during a hold | closed after a new/kept verified hold, kept if establish threw, closed on consent loss | new / kept / former session | AETHONE / unknown / other |
| user stop / destroy | closed by teardown | closed (deferred if the engine may read it) | none |
| STOP_FAILED | left open (engine state unknown) | left as is | AETHONE (fail-closed) |

## P1.2-6 Tests

JVM (run locally; `notes/compilecheck` harness): **337 tests, 0 failures**
(290 before + 47): `VpnConsentRaceTest` 22 (the 16 brief scenarios +
variants), `TunOwnershipPropertyTest` 9 (300 × 40 randomised lifecycle with
revoke / takeover / null / early+late exceptions / PENDING stops / stale
callbacks, invariants S1–S9, plus one test per FD-ownership rule),
`ProtectionStateTest` 12 (every state row + two source-level guards),
`TunGuardTest` 22 (18 → 22, rewritten to the AOSP contract). The fake
(`AospVpnFake`) models the AOSP contract above, not AETHONE's code.

Mutation testing: 16 deliberate mutants (re-adopting on null, no staleness
check, unverified-as-verified, closing under a reader, no revoke latch,
re-latching from a stale callback, ticket-less install, latch order, stale
teardown close, ignored refused establish, REVOKED row removed, unknown as
blocking, snapshot ignoring the latch, `prepare()` re-check reintroduced,
revoke gate removed, onRevoke latching late) — **16/16 killed**.

Robolectric (`VpnRevokeRobolectricTest`, 4, CI-only — compiled locally
against Robolectric 4.14.1): the real service's `onRevoke` / `requestStop`
/ `status()` / `protection()`. Robolectric has no system VpnManager:
`establish()`, `prepareInternal` and interface resets are not simulated
there; that contract lives in `AospVpnFake` and on the device.

Flutter: `security_phase1_2_test` 10 (state mapping + card, en/fa/ru/zh).

CI: all four new suites are in the fail-closed `need` list of both
workflows, with a minimum test count per suite.

## P1.2-7 OS limits (documented, not fixable in-app)

* Between Android resetting our interface and `onRevoke` being delivered
  (one-way, binder thread) the process cannot know; status may still say
  `protected`/`blocking` for that window. The property test states this as
  the only exception to S1/S2.
* An explicit connect still calls `prepare()` (it must, v4.29) and therefore
  takes the VPN from another non-always-on app — that is the user's connect.
  (Phase 1.2 × IAPE, below: an automatic step never re-prepares after a
  revoke any more.)
* A ROM that returned `null` while AETHONE still owned an active interface
  (contrary to AOSP) would now get a full teardown instead of adoption —
  fail-safe for reporting, a possible gap for traffic. Device test 19.
* The hold is in-process only; after process death only Lockdown protects.

## P1.2-8 Device validation — NOT TESTED

No device / emulator was available. New Redmi rows: 18–24 in
`docs/device-test-plan-redmi-note13.md`.

## P1.2-IAPE Revocation-aware Auto recovery (branch `feature/security-phase1.2-iape-revocation`)

**Root cause (verified in code, 2026-12-15).** With IAPE phase 2 on top of
Phase 1.2, a revoke during an Auto walk was handled as a candidate failure:

1. `onTunnelEvent('revoked')` during a walk only completed `_tunnelUp(false)` /
   cleared `_tunnelAlive`; the walk then failed the candidate with
   `tunnelStartFailed` / `tunnelDiedDuringWalk` through `onCandidateFail`, and
   `_smartConnect` moved on to the next candidate.
2. Every tunnel candidate starts with `_ensureVpnPermission` → `prepareVpn` →
   `VpnService.prepare()`. For a pre-consented app that is a **takeover**
   (AOSP `Vpn.prepare` → `prepareInternal(ourPkg)`): the app the user had just
   chosen was revoked and AETHONE took the VPN back, silently.
3. Between candidates the previous candidate's cleanup keeps a protection hold
   (`stopVpn('reconnect')`) and stamps `_tornDownTunnelSession`; a revoke of
   that hold (same session stamp) was dropped as "a teardown we initiated" —
   the revoke vanished and the next candidate re-prepared.
4. The Phase 1.2 native gate (`revocations != noteRevocations`) only refused a
   start *requested before* a revoke; the next candidate's request is newer,
   so it passed and the service's own `prepare()` took over too.
5. The failure was LEARNED (attempt, breaker, scorecard) and a later
   `recordAutoOutcome(null)` counted an Auto failure; a connected session's
   revoke truncated `sessionMin`. An IAPE recovery in flight when a connected
   session was revoked could still reach `_iapeFailover` → a new walk →
   `prepare()`.
6. Adjacent: a start of a walk that had already prepared still called
   `prepare()` in `startReserved`; another VPN activated before our first
   `establish()` sends us no revoke (we are not bound yet), so that
   `prepare()` took it back too.

**Model.** One *intent* per explicit user action (Connect, tile/widget,
dialog grant). Native `VpnIntentGate` counts revokes; an explicit
`prepareVpn` mints the intent's token (the count it supersedes) before
`prepare()`; every later automatic step presents the token, and native refuses
(`revoked: true`, no `prepare()`, start aborted `revoked`) once a revoke
happened since — this also covers the window where `onRevoke` ran but its
event has not reached Dart. A start carrying a token never calls `prepare()`
(the walk did); `establish() == null` reports the loss. Dart ends the intent on
a revoke that postdates its token (or, without counts, on the current session
stamp — including the held one): the walk's generation is bumped (every await
returns silently, no further candidate / retry / failover), the core and the
service are torn down (`stopVpn('user')`, no hold), and the session ends
`failed(tunnelRevoked)` (or `vpnConsentLost` for `establish-failed`). Nothing
is learned; diagnostics mark the attempt `revoked` and the session
`endedBy: revoked` (excluded from the benchmark). A new explicit Connect waits
for that teardown and then may prepare (the user's choice). While the user
answers OUR consent dialog a revoke does not end the intent: a grant is the
newer explicit decision (token re-minted), a denial ends it.

**Unchanged:** 120 s cancellable network/captive wait (outside the 240 s
budget), the 240 s Auto budget, no learning from network-change failures,
≤ 2 same-candidate retries per walk, flapping detection, TunGuard + revoke
latch, FD ownership / EngineLifecycle stop, `revoked`/`unknown` states, manual
picks never restarted.

**Limit (Android):** `onRevoke` is a one-way binder call delivered after the
takeover; a step that runs between another app's `prepare()` and the delivery
of our `onRevoke` cannot know. The walk's own steps take hundreds of ms to
seconds, so in practice the revoke is seen first; device rows 25–30.
