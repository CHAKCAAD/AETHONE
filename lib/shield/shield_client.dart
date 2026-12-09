/// Family Shield — the Dart client of the `aethone/family_shield` method
/// channel (ShieldChannel.kt → ShieldAdmin.kt / FamilyShield.kt).
///
/// Every method here is a 1:1 call of a REAL native method with the exact
/// argument names the Kotlin dispatcher reads. There is no mock or fallback
/// data in this file: off Android every call answers `unsupported`, and a
/// channel failure answers `channel-failed` — never a made-up value.
///
/// Gated methods (ShieldAdmin.GATED) carry the parent session `token`; the
/// caller (ShieldController) owns the session and handles
/// `session-required` (expired / missing token).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One channel answer: `ok` + the native map, or a stable error code.
class ShieldAnswer {
  const ShieldAnswer(this.data);

  factory ShieldAnswer.error(String code, [String? detail]) =>
      ShieldAnswer(<String, Object?>{'ok': false, 'error': code, 'detail': ?detail});

  final Map<String, Object?> data;

  bool get ok => data['ok'] == true;
  String? get error => ok ? null : (data['error'] as String? ?? ShieldErrors.invalidAnswer);
  String? get detail => data['detail'] as String?;
  Object? operator [](String k) => data[k];

  bool get sessionRequired => error == ShieldErrors.sessionRequired;
}

abstract final class ShieldErrors {
  static const unsupported = 'unsupported';
  static const channelFailed = 'channel-failed';
  static const invalidAnswer = 'invalid-answer';
  static const sessionRequired = 'session-required';
}

class ShieldClient {
  ShieldClient({MethodChannel? channel, bool? supported})
      : _ch = channel ?? const MethodChannel(channelName),
        _supportedOverride = supported;

  static const channelName = 'aethone/family_shield';

  /// Methods the native admin refuses without a live parent session
  /// (ShieldAdmin.GATED, verbatim — a test compares it with the Kotlin
  /// source).
  static const gated = {
    'setEnabled',
    'createProfile',
    'switchProfile',
    'deleteProfile',
    'setCategory',
    'setUnknownPolicy',
    'setStrict',
    'resetToPreset',
    'addRule',
    'removeRule',
    'restrictApp',
    'setLogging',
    'events',
    'history',
    'pinChange',
    'setBiometric',
  };

  final MethodChannel _ch;
  final bool? _supportedOverride;

  /// The shield exists on Android only (the VpnService + zeptun hook).
  bool get supported => _supportedOverride ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  Future<Object?> _raw(String method, [Map<String, Object?>? args]) =>
      _ch.invokeMethod<Object?>(method, args ?? const <String, Object?>{});

  Future<ShieldAnswer> call(String method, [Map<String, Object?>? args]) async {
    if (!supported) return ShieldAnswer.error(ShieldErrors.unsupported);
    try {
      final r = await _raw(method, args);
      if (r is! Map) return ShieldAnswer.error(ShieldErrors.invalidAnswer);
      return ShieldAnswer({for (final e in r.entries) '${e.key}': e.value});
    } on PlatformException catch (e) {
      return ShieldAnswer.error(ShieldErrors.channelFailed, e.message);
    } on MissingPluginException {
      return ShieldAnswer.error(ShieldErrors.channelFailed, 'missing-plugin');
    }
  }

  Future<Object?> _rawOrNull(String method) async {
    if (!supported) return null;
    try {
      return await _raw(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  // ---------------------------------------------------------------- status

  /// The raw `status` map (no `ok` key on this one) or null on failure —
  /// ShieldStatusView.fromNative maps null to Security Validation Failed.
  Future<Object?> statusRaw() => _rawOrNull('status');

  Future<Object?> exclusionAuditRaw() => _rawOrNull('exclusionAudit');

  Future<ShieldAnswer> flushEvents() => call('flushEvents');

  // ------------------------------------------------------------------- PIN

  Future<ShieldAnswer> pinState() => call('pinState');

  /// Parent PATTERN lock: [pattern] is the ordered dot sequence ("1".."9",
  /// row-major, e.g. "14753"), validated and hashed natively.
  Future<ShieldAnswer> patternSetup(String pattern) => call('pinSetup', {'pattern': pattern});
  Future<ShieldAnswer> patternVerify(String pattern) => call('pinVerify', {'pattern': pattern});
  Future<ShieldAnswer> patternChange(String token, String newPattern) =>
      call('pinChange', {'token': token, 'newPattern': newPattern});

  /// Legacy numeric PIN (installs set up before the pattern lock).
  Future<ShieldAnswer> pinSetup(String pin) => call('pinSetup', {'pin': pin});
  Future<ShieldAnswer> pinVerify(String pin) => call('pinVerify', {'pin': pin});
  Future<ShieldAnswer> pinRecover(String code) => call('pinRecover', {'code': code});
  Future<ShieldAnswer> pinChange(String token, String newPin) =>
      call('pinChange', {'token': token, 'newPin': newPin});

  /// Biometric unlock can only be switched OFF here; ON is [bioEnable].
  Future<ShieldAnswer> setBiometric(String token, bool on) => call('setBiometric', {'token': token, 'on': on});

  /// Enrolls biometric unlock through the system prompt (class-3 only,
  /// never the device credential). Needs a live session [token]. The
  /// localized prompt texts travel with the call.
  Future<ShieldAnswer> bioEnable(String token, {required String title, required String subtitle, required String negative}) =>
      call('bioEnable', {'token': token, 'title': title, 'subtitle': subtitle, 'negative': negative});

  /// Opens a parent session through the system biometric prompt.
  Future<ShieldAnswer> bioUnlock({required String title, required String subtitle, required String negative}) =>
      call('bioUnlock', {'title': title, 'subtitle': subtitle, 'negative': negative});
  Future<ShieldAnswer> endSession() => call('endSession');

  // --------------------------------------------------------------- config

  Future<ShieldAnswer> config() => call('config');
  Future<ShieldAnswer> setEnabled(String token, bool enabled) =>
      call('setEnabled', {'token': token, 'enabled': enabled});
  Future<ShieldAnswer> setLogging(String token, {bool? logDomains, int? retentionDays}) =>
      call('setLogging', {'token': token, 'logDomains': ?logDomains, 'retentionDays': ?retentionDays});

  // ------------------------------------------------------------- profiles

  Future<ShieldAnswer> profiles() => call('profiles');
  Future<ShieldAnswer> createProfile(String token, String preset, String name) =>
      call('createProfile', {'token': token, 'preset': preset, 'name': name});
  Future<ShieldAnswer> switchProfile(String token, String id) => call('switchProfile', {'token': token, 'id': id});
  Future<ShieldAnswer> deleteProfile(String token, String id) => call('deleteProfile', {'token': token, 'id': id});
  Future<ShieldAnswer> resetToPreset(String token, String profileId, String preset) =>
      call('resetToPreset', {'token': token, 'profileId': profileId, 'preset': preset});
  Future<ShieldAnswer> setCategory(String token, String profileId, String category, bool on) =>
      call('setCategory', {'token': token, 'profileId': profileId, 'category': category, 'on': on});
  Future<ShieldAnswer> setUnknownPolicy(String token, String profileId, String policy) =>
      call('setUnknownPolicy', {'token': token, 'profileId': profileId, 'policy': policy});
  Future<ShieldAnswer> setStrict(String token, String profileId, Map<String, Object?> strict) =>
      call('setStrict', {'token': token, 'profileId': profileId, 'strict': strict});

  // ---------------------------------------------------------------- rules

  Future<ShieldAnswer> rules(String profileId) => call('rules', {'profileId': profileId});
  Future<ShieldAnswer> addRule(
    String token,
    String profileId,
    String kind,
    String value,
    String action, {
    String? note,
  }) =>
      call('addRule', {
        'token': token,
        'profileId': profileId,
        'kind': kind,
        'value': value,
        'action': action,
        'note': ?note,
      });
  Future<ShieldAnswer> removeRule(String token, String id) => call('removeRule', {'token': token, 'id': id});
  Future<ShieldAnswer> appRestrictions(String profileId) => call('appRestrictions', {'profileId': profileId});
  Future<ShieldAnswer> restrictApp(String token, String profileId, String package, bool on) =>
      call('restrictApp', {'token': token, 'profileId': profileId, 'package': package, 'on': on});

  // --------------------------------------------------------------- events

  Future<ShieldAnswer> events(String token, {required int from, required int to}) =>
      call('events', {'token': token, 'from': from, 'to': to});
  Future<ShieldAnswer> history(String token, {int limit = 50}) => call('history', {'token': token, 'limit': limit});

  // ------------------------------------------------------ export / import

  /// System «save as» picker (MainActivity.settingsPicker). The PIN is never
  /// exported.
  Future<ShieldAnswer> settingsExport() => call('settingsExport');

  /// System «open» picker; needs a live session when a PIN is set.
  Future<ShieldAnswer> settingsImport(String? token) => call('settingsImport', {'token': ?token});
}
