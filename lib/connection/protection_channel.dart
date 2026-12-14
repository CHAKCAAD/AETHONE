/// Security Phase 1 — the protection status / settings bridge (Android).
///
/// Native (AethoneVpnService + ProtectionStore) is the source of truth for
/// what is ENFORCED; this file only reads it and forwards the two settings:
///  * the kill switch (the existing «Kill Switch» preference, which until
///    Phase 1 enforced nothing — the store now syncs it here);
///  * the system connectivity exclusion profile ('off' | 'public_wifi').
///
/// Every call degrades to null / false off Android, without a platform
/// (tests), or on an older native half — never throws.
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
  });

  /// 'protected' (engine serving the TUN) | 'blocking' (protection hold:
  /// tunneled traffic is dropped) | 'off'.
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
    );
  }
}

class ProtectionChannel {
  ProtectionChannel._();

  static const MethodChannel _channel = MethodChannel('aethone/engine');

  /// Test seam: the native protection layer exists only on Android.
  @visibleForTesting
  static bool? supportedOverride;

  static bool get supported =>
      supportedOverride ?? (!kIsWeb && Platform.isAndroid);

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
