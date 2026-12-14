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
