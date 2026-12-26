/// Security Phase 1 — the protection status / settings bridge (Android).
///
/// Native (AethoneVpnService + ProtectionStore) is the source of truth for
/// what is ENFORCED; this file only reads it and forwards the two settings:
///  * the kill switch (the existing «Kill Switch» preference, which until
///    Phase 1 enforced nothing — the store now syncs it here);
///  * the system connectivity exclusion profile ('off' | 'public_wifi').
///
/// Every call degrades to null / false off Android, without a platform
/// (tests), or on an older native half — never throws. Windows answers the
/// same contract natively (Kill Switch stage 2) but stays disabled here
/// behind [ProtectionChannel.windowsPreviewOverride] until approved.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What protects the device, as reported by the running service.
class ProtectionStatus {
  const ProtectionStatus({
    required this.state,
    required this.killSwitch,
    required this.systemExclusions,
    required this.level,
    this.alwaysOn,
    this.lockdown,
    this.holdReason,
    this.ipv6,
    this.scope = const {},
    this.network = const {},
    this.killSwitchSource,
    this.tunSession = false,
    this.tunHold = false,
    this.holdAdoptions = 0,
    this.tunHoldUnverified = false,
    this.consentLost = false,
  });

  /// Security Phase 1.1 — where native took the kill switch from:
  /// 'stored' | 'migrated' (an existing user's Flutter preference) |
  /// 'default' | 'default-after-corrupt'; null = older native half.
  final String? killSwitchSource;

  /// Runtime truth (TunGuard): a session TUN / a VERIFIED blocking hold TUN
  /// (Phase 1.2: established, no revoke since — an open fd alone is not
  /// proof) is open.
  final bool tunSession;
  final bool tunHold;

  /// Security Phase 1.2 — a hold descriptor is kept open but nothing proves
  /// it still owns the VPN network (establish() threw): never "blocking".
  final bool tunHoldUnverified;

  /// Security Phase 1.2 — Android revoked AETHONE's VPN or another VPN took
  /// over; nothing of AETHONE's protects or blocks.
  final bool consentLost;

  /// How often a hold TUN could not be built and the session TUN was kept
  /// open as the block instead (diagnostics).
  final int holdAdoptions;

  /// 'protected' (engine serving the TUN) | 'blocking' (protection hold on a
  /// VERIFIED interface: tunneled traffic is dropped) | 'unknown' (a hold is
  /// kept but unproven — Phase 1.2) | 'revoked' (Android revoked the VPN /
  /// another VPN owns it — Phase 1.2) | 'starting' | 'error' (a hold is
  /// wanted but no interface is open, or the engine failed to stop) | 'off'.
  final String state;
  final bool killSwitch;
  final String systemExclusions;

  /// 'system-lockdown' | 'app-kill-switch' | 'none'.
  final String level;

  /// VpnService.isAlwaysOn / isLockdownEnabled — null = unknown (service not
  /// running, or Android < 10). Never guessed.
  final bool? alwaysOn;
  final bool? lockdown;
  final String? holdReason;

  /// 'captured' | 'blocked' for the running TUN; null when none runs.
  final String? ipv6;
  final Map<String, Object?> scope;
  final Map<String, Object?> network;

  bool get blocking => state == 'blocking';
  bool get captivePortal => network['captive'] == true;

  static ProtectionStatus? fromMap(Map<Object?, Object?>? m) {
    if (m == null) return null;
    Map<String, Object?> sub(Object? v) =>
        v is Map ? v.map((k, val) => MapEntry('$k', val)) : const {};
    return ProtectionStatus(
      state: m['state'] as String? ?? 'off',
      killSwitch: m['killSwitch'] == true,
      systemExclusions: m['systemExclusions'] as String? ?? 'off',
      level: m['level'] as String? ?? 'none',
      alwaysOn: m['alwaysOn'] as bool?,
      lockdown: m['lockdown'] as bool?,
      holdReason: m['holdReason'] as String?,
      ipv6: m['ipv6'] as String?,
      scope: sub(m['scope']),
      network: sub(m['network']),
      killSwitchSource: m['killSwitchSource'] as String?,
      tunSession: m['tunSession'] == true,
      tunHold: m['tunHold'] == true,
      holdAdoptions: (m['holdAdoptions'] as num?)?.toInt() ?? 0,
      tunHoldUnverified: m['tunHoldUnverified'] == true,
      consentLost: m['consentLost'] == true,
    );
  }

  /// Security Phase 1.1 — the ONE protection phase the UI shows, derived
  /// from the RUNTIME state (never from settings alone).
  ProtectionPhase get phase => ProtectionPhase.of(this);

  /// A user-stored (or migrated) value — as opposed to a default.
  bool get killSwitchIsUserChoice =>
      killSwitchSource == 'stored' || killSwitchSource == 'migrated';
}

/// Security Phase 1.1 — the protection state model. Four concepts stay
/// SEPARATE in the UI (kill switch setting, Always-on, Lockdown, TUN
/// state); this enum is only the runtime headline.
enum ProtectionPhase {
  /// No native protection layer (desktop / tests / older native half).
  unavailable,

  /// Engine serving an open session TUN.
  active,

  /// A blocking TUN is open and nothing passes (protection hold).
  holdingTraffic,

  /// Holding, and the underlying network is gone / unvalidated / captive.
  waitingForNetwork,

  /// Tunnel coming up.
  starting,

  /// No tunnel; the kill switch or system lockdown is configured, but
  /// NOTHING blocks traffic right now (unless Android lockdown is on).
  configured,

  /// No tunnel and nothing configured.
  disabled,

  /// A hold is wanted but no interface is open, or the engine failed to
  /// stop — the UI must not claim protection.
  error,

  /// Security Phase 1.2 — a hold descriptor is kept but nothing proves it
  /// blocks (the blocking TUN could not be re-created). Distinct from
  /// [error] (nothing open) and [disabled] (nothing wanted).
  unknown,

  /// Security Phase 1.2 — Android revoked AETHONE's VPN (system settings) or
  /// another VPN took over: AETHONE neither protects nor blocks.
  revoked;

  static ProtectionPhase of(ProtectionStatus? s) {
    if (s == null) return ProtectionPhase.unavailable;
    switch (s.state) {
      case 'protected':
        return ProtectionPhase.active;
      case 'blocking':
        final n = s.network;
        // Same rule as NetworkRecoveryPolicy: VALIDATED is not required
        // (networks that block the connectivity check are usable); an
        // absent network or a captive portal is not. Unknown = not waiting.
        final noNet = n['present'] == false || n['captive'] == true;
        return noNet
            ? ProtectionPhase.waitingForNetwork
            : ProtectionPhase.holdingTraffic;
      case 'starting':
        return ProtectionPhase.starting;
      case 'error':
        return ProtectionPhase.error;
      case 'unknown':
        return ProtectionPhase.unknown;
      case 'revoked':
        return ProtectionPhase.revoked;
      default:
        return (s.killSwitch || s.lockdown == true)
            ? ProtectionPhase.configured
            : ProtectionPhase.disabled;
    }
  }
}

class ProtectionChannel {
  ProtectionChannel._();

  static const MethodChannel _channel = MethodChannel('aethone/engine');

  /// Test seam: the native protection layer exists only on Android.
  @visibleForTesting
  static bool? supportedOverride;

  /// Windows Kill Switch stage 2 (docs/windows-killswitch.md) — the Win32
  /// runner answers the same contract (protectionStatus /
  /// setProtectionConfig / vpnTerminalFailure, `blocking` + `holdReason` in
  /// vpnStatus) over a dynamic WFP guard, but the channel stays OFF on
  /// Windows until the owner approves the public rollout. Only tests (and a
  /// deliberate local test build) flip this; it never ships true.
  @visibleForTesting
  static bool windowsPreviewOverride = false;

  /// Pure, for tests: whether the protection channel is live on a platform.
  @visibleForTesting
  static bool supportedOn({
    required bool android,
    required bool windows,
    required bool web,
    required bool windowsPreview,
  }) =>
      !web && (android || (windows && windowsPreview));

  static bool get supported =>
      supportedOverride ??
      supportedOn(
        android: !kIsWeb && Platform.isAndroid,
        windows: !kIsWeb && Platform.isWindows,
        web: kIsWeb,
        windowsPreview: windowsPreviewOverride,
      );

  static Future<ProtectionStatus?> status() async {
    if (!supported) return null;
    try {
      return ProtectionStatus.fromMap(
        await _channel.invokeMethod<Map<Object?, Object?>>('protectionStatus'),
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Writes the given settings natively (null = unchanged) and returns the
  /// fresh status.
  static Future<ProtectionStatus?> setConfig({
    bool? killSwitch,
    String? systemExclusions,
  }) async {
    if (!supported) return null;
    try {
      return ProtectionStatus.fromMap(
        await _channel.invokeMethod<Map<Object?, Object?>>(
          'setProtectionConfig',
          <String, Object?>{
            'killSwitch': ?killSwitch,
            'systemExclusions': ?systemExclusions,
          },
        ),
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Security Phase 1.1 (CRITICAL #2) — the startup reconciliation. Native
  /// ([ProtectionStore]) is the single source of truth on Android: it has
  /// already resolved its value (stored > migrated Flutter preference >
  /// default ON) and the VpnService enforces exactly that. Returns the
  /// value the UI must show (null = no native layer: keep the Dart value).
  ///  * native holds a user choice ('stored' / 'migrated') -> native wins;
  ///  * native fell back to a default but Dart holds a stored choice (a
  ///    migration native could not read) -> Dart's choice is written to
  ///    native and the written-back value is returned;
  ///  * an older native half (no source) -> Dart's value is pushed (the
  ///    Phase 1 behaviour).
  static Future<bool?> reconcileKillSwitch({
    required bool dartValue,
    required bool dartStored,
  }) async {
    if (!supported) return null;
    final st = await status();
    if (st == null) return null;
    if (st.killSwitchIsUserChoice) return st.killSwitch;
    if (st.killSwitchSource == null || dartStored) {
      final w = await setConfig(killSwitch: dartValue);
      return w?.killSwitch ?? dartValue;
    }
    return st.killSwitch;
  }

  /// Opens Android's VPN settings (Always-on + «Block connections without
  /// VPN» can only be switched on there, by the user).
  static Future<bool> openVpnSettings() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('openVpnSettings') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
