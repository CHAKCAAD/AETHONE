/// Family Shield — the UI state holder (phase 3).
///
/// Holds what the pages show, every value read from the native channel
/// ([ShieldClient]); owns the parent session (token + expiry from
/// pinVerify / pinRecover) and the gated-call protocol:
///
///   1. no live session → ask the UI to unlock (PIN page);
///   2. run the call with the token;
///   3. native answers `session-required` (expired / ended) → drop the
///      session, ask the UI to unlock ONCE more, retry once.
///
/// The session expiry is enforced by native (ParentPin.SESSION_MS); the
/// local expiry only drives the UI («locked» strip) — native stays the
/// authority on every call.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'shield_client.dart';
import 'shield_models.dart';

/// Asks the UI for a parent session; true when one was opened.
typedef ShieldUnlock = Future<bool> Function();

class ShieldController extends ChangeNotifier {
  ShieldController({ShieldClient? client, DateTime Function()? clock, this.expiryTimer = true})
      : client = client ?? ShieldClient(),
        _clock = clock ?? DateTime.now;

  final ShieldClient client;
  final DateTime Function() _clock;

  /// Re-render when the session runs out (widget tests turn it off so no
  /// 5-minute timer outlives a test).
  final bool expiryTimer;

  ShieldStatusView status = ShieldStatusView.fromNative(null);
  PinStateView? pin;
  bool enabled = false;
  String? activeProfileId;
  bool logDomains = false;
  int retentionDays = 30;
  List<ShieldProfileView> profiles = const [];
  List<ShieldRuleView> rules = const [];
  Set<String> restrictedApps = const {};
  bool loaded = false;
  bool loading = false;

  /// Draw the parent pattern without a visible line (a display preference
  /// of this phone, kept in the app's local preferences; not a secret).
  bool hidePatternPath = false;

  static const hidePatternPathKey = 'aethone.shield.hidePatternPath';

  /// the last refresh's channel error (null = every read answered)
  String? loadError;

  /// set when a gated call found the session expired; the PIN page shows
  /// the «session expired» line once and clears it
  bool expiredNotice = false;

  String? _token;
  int _expiresAt = 0;
  Timer? _expiry;
  bool _disposed = false;

  bool get supported => client.supported;

  ShieldProfileView? get activeProfile {
    for (final p in profiles) {
      if (p.id == activeProfileId) return p;
    }
    return null;
  }

  bool get hasSession => _token != null && _clock().millisecondsSinceEpoch < _expiresAt;
  int get sessionExpiresAt => hasSession ? _expiresAt : 0;
  String? get token => hasSession ? _token : null;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _expiry?.cancel();
    super.dispose();
  }

  void _openSession(ShieldAnswer a) {
    final t = a['token'];
    final exp = a['expiresAt'];
    if (t is! String || exp is! num) return;
    _token = t;
    _expiresAt = exp.toInt();
    _expiry?.cancel();
    final left = _expiresAt - _clock().millisecondsSinceEpoch;
    if (expiryTimer && left > 0) _expiry = Timer(Duration(milliseconds: left + 50), _notify);
    _notify();
  }

  void dropSession() {
    _token = null;
    _expiresAt = 0;
    _expiry?.cancel();
    _notify();
  }

  // ---------------------------------------------------------------- reads

  Future<void> refreshStatus() async {
    status = client.supported ? ShieldStatusView.fromNative(await client.statusRaw()) : ShieldStatusView.unsupported;
    _notify();
  }

  Future<void> refresh() async {
    if (!client.supported) {
      status = ShieldStatusView.unsupported;
      loaded = true;
      _notify();
      return;
    }
    loading = true;
    _notify();
    String? err;
    status = ShieldStatusView.fromNative(await client.statusRaw());
    final ps = await client.pinState();
    pin = PinStateView.fromMap(ps.data);
    await _loadLocalPrefs();
    if (!ps.ok) err ??= ps.error;
    final cfg = await client.config();
    if (cfg.ok) {
      enabled = cfg['enabled'] == true;
      activeProfileId = cfg['activeProfileId'] as String?;
      logDomains = cfg['logDomains'] == true;
      retentionDays = (cfg['retentionDays'] as num?)?.toInt() ?? retentionDays;
    } else {
      err ??= cfg.error;
    }
    await loadProfiles();
    loadError = err;
    loading = false;
    loaded = true;
    _notify();
  }

  Future<void> loadProfiles() async {
    final a = await client.profiles();
    if (a.ok) {
      profiles = [
        if (a['profiles'] is List)
          for (final p in a['profiles'] as List) ?ShieldProfileView.fromMap(p),
      ];
      activeProfileId = a['activeProfileId'] as String? ?? activeProfileId;
    }
    _notify();
  }

  Future<void> loadRules() async {
    final id = activeProfileId;
    if (id == null) {
      rules = const [];
      _notify();
      return;
    }
    final a = await client.rules(id);
    if (a.ok) {
      rules = [
        if (a['rules'] is List)
          for (final r in a['rules'] as List) ?ShieldRuleView.fromMap(r),
      ];
    }
    _notify();
  }

  Future<void> loadAppRestrictions() async {
    final id = activeProfileId;
    if (id == null) {
      restrictedApps = const {};
      _notify();
      return;
    }
    final a = await client.appRestrictions(id);
    if (a.ok) {
      restrictedApps = {
        if (a['apps'] is List)
          for (final p in a['apps'] as List)
            if (p is String) p,
      };
    }
    _notify();
  }

  Future<void> _loadLocalPrefs() async {
    try {
      final p = await SharedPreferences.getInstance();
      hidePatternPath = p.getBool(hidePatternPathKey) ?? false;
    } catch (_) {
      // no preferences plugin (bare test harness): keep the default
    }
  }

  Future<void> setHidePatternPath(bool on) async {
    hidePatternPath = on;
    _notify();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(hidePatternPathKey, on);
    } catch (_) {}
  }

  // ------------------------------------------------------------------ PIN

  Future<ShieldAnswer> verifyPin(String pinCode) async {
    final a = await client.pinVerify(pinCode);
    if (a.ok) _openSession(a);
    await _reloadPin();
    return a;
  }

  Future<ShieldAnswer> recover(String code) async {
    final a = await client.pinRecover(code);
    if (a.ok) _openSession(a);
    await _reloadPin();
    return a;
  }

  Future<ShieldAnswer> verifyPattern(String pattern) async {
    final a = await client.patternVerify(pattern);
    if (a.ok) _openSession(a);
    await _reloadPin();
    return a;
  }

  /// First-time setup (legacy PIN); answers the one-time recovery code. A
  /// session is opened right after so onboarding can go on without asking
  /// again.
  Future<ShieldAnswer> setupPin(String pinCode) async {
    final a = await client.pinSetup(pinCode);
    if (a.ok) await verifyPin(pinCode);
    await _reloadPin();
    return a;
  }

  /// First-time setup with the parent PATTERN (every new install).
  Future<ShieldAnswer> setupPattern(String pattern) async {
    final a = await client.patternSetup(pattern);
    if (a.ok) await verifyPattern(pattern);
    await _reloadPin();
    return a;
  }

  Future<ShieldAnswer> changePin(String newPin) async {
    final t = token;
    if (t == null) return ShieldAnswer.error(ShieldErrors.sessionRequired);
    final a = await client.pinChange(t, newPin);
    if (a.sessionRequired) dropSession();
    if (a.ok) await verifyPin(newPin); // native ended every session on change
    return a;
  }

  /// Sets a new pattern (also the PIN → pattern switch). Native ends every
  /// session on a change; one is reopened with the new pattern.
  Future<ShieldAnswer> changePattern(String newPattern) async {
    final t = token;
    if (t == null) return ShieldAnswer.error(ShieldErrors.sessionRequired);
    final a = await client.patternChange(t, newPattern);
    if (a.sessionRequired) dropSession();
    if (a.ok) await verifyPattern(newPattern);
    await _reloadPin();
    return a;
  }

  // ------------------------------------------------------------ biometric

  /// Opens a session through the system prompt (pattern stays the fallback).
  Future<ShieldAnswer> unlockBiometric({required String title, required String subtitle, required String negative}) async {
    final a = await client.bioUnlock(title: title, subtitle: subtitle, negative: negative);
    if (a.ok) _openSession(a);
    await _reloadPin();
    return a;
  }

  /// Enrolls biometric unlock (gated: the pattern first, then the prompt).
  Future<ShieldAnswer> enableBiometric(
    ShieldUnlock u, {
    required String title,
    required String subtitle,
    required String negative,
  }) async {
    final a = await gated(u, (t) => client.bioEnable(t, title: title, subtitle: subtitle, negative: negative));
    await _reloadPin();
    return a;
  }

  Future<ShieldAnswer> disableBiometric(ShieldUnlock u) async {
    final a = await gated(u, (t) => client.setBiometric(t, false));
    await _reloadPin();
    return a;
  }

  Future<void> lock() async {
    await client.endSession();
    dropSession();
  }

  Future<void> _reloadPin() async {
    final v = PinStateView.fromMap((await client.pinState()).data);
    if (v != null) pin = v;
    _notify();
  }

  // --------------------------------------------------------------- gating

  /// Runs a gated call: unlocks first when needed, retries once after a
  /// native `session-required`.
  Future<ShieldAnswer> gated(ShieldUnlock unlock, Future<ShieldAnswer> Function(String token) op) async {
    if (!client.supported) return ShieldAnswer.error(ShieldErrors.unsupported);
    if (!hasSession) {
      // a token that timed out locally = an expired session (say so)
      if (_token != null) expiredNotice = true;
      if (!await unlock() || !hasSession) return ShieldAnswer.error(ShieldErrors.sessionRequired);
    }
    var a = await op(_token!);
    if (a.sessionRequired) {
      dropSession();
      expiredNotice = true;
      if (!await unlock() || !hasSession) return a;
      a = await op(_token!);
    }
    return a;
  }

  // ------------------------------------------------------ gated mutations

  Future<ShieldAnswer> _mutate(ShieldUnlock unlock, Future<ShieldAnswer> Function(String) op) async {
    final a = await gated(unlock, op);
    if (a.ok) await refresh();
    return a;
  }

  Future<ShieldAnswer> setEnabled(ShieldUnlock u, bool on) => _mutate(u, (t) => client.setEnabled(t, on));

  Future<ShieldAnswer> createAndActivate(ShieldUnlock u, String preset, String name) async {
    final a = await gated(u, (t) => client.createProfile(t, preset, name));
    if (!a.ok) return a;
    final p = ShieldProfileView.fromMap(a['profile']);
    if (p == null) return ShieldAnswer.error(ShieldErrors.invalidAnswer);
    final s = await gated(u, (t) => client.switchProfile(t, p.id));
    await refresh();
    return s;
  }

  Future<ShieldAnswer> switchProfile(ShieldUnlock u, String id) => _mutate(u, (t) => client.switchProfile(t, id));
  Future<ShieldAnswer> deleteProfile(ShieldUnlock u, String id) => _mutate(u, (t) => client.deleteProfile(t, id));
  Future<ShieldAnswer> resetToPreset(ShieldUnlock u, String profileId, String preset) =>
      _mutate(u, (t) => client.resetToPreset(t, profileId, preset));
  Future<ShieldAnswer> setCategory(ShieldUnlock u, String profileId, String category, bool on) =>
      _mutate(u, (t) => client.setCategory(t, profileId, category, on));
  Future<ShieldAnswer> setUnknownPolicy(ShieldUnlock u, String profileId, String policy) =>
      _mutate(u, (t) => client.setUnknownPolicy(t, profileId, policy));
  Future<ShieldAnswer> setStrict(ShieldUnlock u, String profileId, StrictView s) =>
      _mutate(u, (t) => client.setStrict(t, profileId, s.toMap()));
  Future<ShieldAnswer> setLogging(ShieldUnlock u, {bool? logDomains, int? retentionDays}) =>
      _mutate(u, (t) => client.setLogging(t, logDomains: logDomains, retentionDays: retentionDays));

  Future<ShieldAnswer> addRule(ShieldUnlock u, String kind, String value, String action) async {
    final id = activeProfileId;
    if (id == null) return ShieldAnswer.error('no-active-profile');
    final a = await gated(u, (t) => client.addRule(t, id, kind, value, action));
    if (a.ok) await loadRules();
    await refreshStatus();
    return a;
  }

  Future<ShieldAnswer> removeRule(ShieldUnlock u, String ruleId) async {
    final a = await gated(u, (t) => client.removeRule(t, ruleId));
    if (a.ok) await loadRules();
    await refreshStatus();
    return a;
  }

  Future<ShieldAnswer> restrictApp(ShieldUnlock u, String package, bool on) async {
    final id = activeProfileId;
    if (id == null) return ShieldAnswer.error('no-active-profile');
    final a = await gated(u, (t) => client.restrictApp(t, id, package, on));
    if (a.ok) await loadAppRestrictions();
    await refreshStatus();
    return a;
  }

  /// Aggregated events for [from, to) (gated: the event log is private).
  Future<(ShieldAnswer, List<ShieldEventView>)> events(ShieldUnlock u, {required int from, required int to}) async {
    final a = await gated(u, (t) => client.events(t, from: from, to: to));
    final list = <ShieldEventView>[
      if (a.ok && a['events'] is List)
        for (final e in a['events'] as List) ?ShieldEventView.fromMap(e),
    ];
    return (a, list);
  }

  Future<ShieldAnswer> settingsImport(ShieldUnlock u) async {
    if (pin?.set == true) return gated(u, (t) => client.settingsImport(t));
    return client.settingsImport(null);
  }
}
