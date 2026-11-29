// TEST FAKE ONLY — a Dart stand-in for the Kotlin dispatcher behind
// `aethone/family_shield` (ShieldChannel.kt / ShieldAdmin.kt), used by the
// widget tests and the screenshot booth. It mirrors the native contract the
// client relies on: GATED methods refuse without a live token
// (`session-required`), pinVerify backoff answers, weak-PIN codes, profile /
// rule / app-restriction shapes and the aggregated `events` rows. Nothing in
// lib/ imports this file; the app talks to the real native side only.
import 'package:aethone/shield/shield_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeShieldNative {
  FakeShieldNative({this.now});

  int Function()? now;
  int get _now => now?.call() ?? DateTime.now().millisecondsSinceEpoch;

  String? pin;
  String recoveryCode = 'ABCD-EFGH-JKLM-NPQR';
  bool recoveryUsed = false;
  int fails = 0;
  int lockedUntil = 0;
  final Map<String, int> sessions = {};
  bool enabled = false;
  String? activeProfileId;
  bool logDomains = false;
  int retentionDays = 30;
  final List<Map<String, Object?>> profiles = [];
  final List<Map<String, Object?>> rules = [];
  final Map<String, Set<String>> apps = {};
  List<Map<String, Object?>> eventRows = [];
  Object? status = {
    'state': 'inactive',
    'reasons': <String>['shield-disabled'],
    'enabled': false,
    'tunnelUp': false,
  };
  bool throwOnStatus = false;

  /// every call as (method, args) — the tests assert exact argument names
  final List<(String, Map<Object?, Object?>)> calls = [];

  /// force the next gated call to answer session-required (native expiry)
  bool expireNextGated = false;

  static const sessionMs = 5 * 60 * 1000;
  int _tokens = 0;

  void install(WidgetTester t) {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel(ShieldClient.channelName), (call) async {
      final args = (call.arguments as Map?) ?? const {};
      calls.add((call.method, args));
      return handle(call.method, args);
    });
  }

  Map<String, Object?> _err(String code, [Map<String, Object?> extra = const {}]) =>
      {'ok': false, 'error': code, ...extra};

  String? _weak(String p) {
    if (p.length < 6 || p.length > 12) return 'length';
    if (!RegExp(r'^\d+$').hasMatch(p)) return 'digits-only';
    if (p.split('').toSet().length == 1) return 'repeated';
    if ('01234567890123'.contains(p) || '98765432109876'.contains(p)) return 'sequence';
    if (const {'123123', '121212', '112233', '696969', '131313', '123321', '654321'}.contains(p)) return 'common';
    return null;
  }

  Map<String, Object?> _issue() {
    final tok = 'tok${++_tokens}';
    sessions[tok] = _now + sessionMs;
    return {'ok': true, 'token': tok, 'expiresAt': _now + sessionMs};
  }

  Map<String, Object?> _attempt(bool good, {bool recovery = false}) {
    if (pin == null) return _err('pin-not-set');
    if (lockedUntil > _now) return _err('locked', {'lockedUntil': lockedUntil});
    if (good) {
      fails = 0;
      lockedUntil = 0;
      if (recovery) recoveryUsed = true;
      return _issue();
    }
    fails++;
    if (fails >= 5) lockedUntil = _now + (30000 << (fails - 5));
    return _err('wrong-pin', {
      'attemptsBeforeLock': (5 - fails).clamp(0, 5),
      'lockedUntil': lockedUntil > _now ? lockedUntil : 0,
    });
  }

  Map<String, Object?> _changed([Map<String, Object?> extra = const {}]) =>
      {'ok': true, 'changed': true, ...extra, 'applied': 'not-running'};

  Map<String, Object?> profile(String id, String preset, {String name = ''}) {
    const base = ['adult', 'bypass', 'chat', 'dating', 'drugs', 'gambling', 'piracy', 'social', 'violence', 'weapons'];
    const presets = {
      'toddler': [...base, 'games'],
      'child': base,
      'custom': base,
      'teen': ['adult', 'bypass', 'dating', 'drugs', 'gambling', 'piracy', 'violence', 'weapons'],
      'older_teen': ['adult', 'bypass', 'drugs', 'gambling', 'weapons'],
    };
    return {
      'id': id,
      'name': name.isEmpty ? preset : name,
      'preset': preset,
      'categories': presets[preset]!,
      'allowCategories': preset == 'toddler' ? ['kids_safe'] : <String>[],
      'unknownPolicy': preset == 'toddler' ? 'block' : 'allow',
      'strict': {'enabled': false, 'blockDot': true, 'blockQuic': true, 'blockAltDns': true, 'blockDirectIp': false},
      'updatedAt': 0,
    };
  }

  int _idx(Object? id) => profiles.indexWhere((p) => p['id'] == id);

  Object? handle(String m, Map<Object?, Object?> a) {
    if (m == 'status') {
      if (throwOnStatus) throw PlatformException(code: 'shield', message: 'boom');
      return status;
    }
    if (m == 'exclusionAudit') return {'mode': 'all', 'othersExcluded': false, 'degrading': false, 'apps': <Object>[]};
    if (m == 'flushEvents') return {'ok': true};
    if (ShieldClient.gated.contains(m)) {
      if (expireNextGated) {
        expireNextGated = false;
        sessions.clear();
        return _err('session-required');
      }
      final exp = sessions[a['token']];
      if (exp == null || exp <= _now) return _err('session-required');
    }
    switch (m) {
      case 'pinState':
        return {
          'ok': true,
          'set': pin != null,
          'biometric': false,
          'lockedUntil': lockedUntil,
          'recoveryAvailable': pin != null && !recoveryUsed,
        };
      case 'pinSetup':
        if (pin != null) return _err('pin-already-set');
        final w = _weak(a['pin'] as String);
        if (w != null) return _err('weak-pin:$w');
        pin = a['pin'] as String;
        return {'ok': true, 'recoveryCode': recoveryCode};
      case 'pinVerify':
        return _attempt(a['pin'] == pin);
      case 'pinRecover':
        final code = (a['code'] as String).toUpperCase().replaceAll('-', '');
        return _attempt(!recoveryUsed && code == recoveryCode.replaceAll('-', ''), recovery: true);
      case 'pinChange':
        final w = _weak(a['newPin'] as String);
        if (w != null) return _err('weak-pin:$w');
        pin = a['newPin'] as String;
        recoveryCode = 'WXYZ-2345-6789-ABCD';
        recoveryUsed = false;
        return {'ok': true, 'recoveryCode': recoveryCode};
      case 'endSession':
        sessions.clear();
        return {'ok': true};
      case 'config':
        return {
          'ok': true,
          'enabled': enabled,
          'activeProfileId': activeProfileId,
          'logDomains': logDomains,
          'retentionDays': retentionDays,
          'generation': 1,
        };
      case 'setEnabled':
        if (a['enabled'] == true && pin == null) return _err('pin-not-set');
        if (a['enabled'] == true && activeProfileId == null) return _err('no-active-profile');
        enabled = a['enabled'] == true;
        return _changed({'enabled': enabled, 'restartRequired': true});
      case 'setLogging':
        logDomains = a['logDomains'] as bool? ?? logDomains;
        retentionDays = a['retentionDays'] as int? ?? retentionDays;
        return _changed();
      case 'profiles':
        return {'ok': true, 'profiles': profiles, 'activeProfileId': activeProfileId};
      case 'createProfile':
        final p = profile('p${profiles.length + 1}', a['preset'] as String, name: a['name'] as String? ?? '');
        profiles.add(p);
        return _changed({'profile': p});
      case 'switchProfile':
        activeProfileId = a['id'] as String;
        return _changed({'activeProfileId': activeProfileId});
      case 'deleteProfile':
        if (a['id'] == activeProfileId) {
          return _err('invalid-state', {'detail': 'switch away from the active profile first'});
        }
        profiles.removeWhere((p) => p['id'] == a['id']);
        return _changed();
      case 'resetToPreset':
        final i = _idx(a['profileId']);
        profiles[i] = profile(a['profileId'] as String, a['preset'] as String, name: profiles[i]['name'] as String);
        return _changed({'profile': profiles[i]});
      case 'setCategory':
        final c = a['category'] as String;
        if (c == 'malware' || c == 'phishing') return _err('mandatory-category');
        final i = _idx(a['profileId']);
        final key = c == 'kids_safe' ? 'allowCategories' : 'categories';
        final set = {...(profiles[i][key] as List).cast<String>()};
        a['on'] == true ? set.add(c) : set.remove(c);
        profiles[i] = {...profiles[i], key: set.toList()..sort()};
        return _changed({'profile': profiles[i]});
      case 'setUnknownPolicy':
        final i = _idx(a['profileId']);
        profiles[i] = {...profiles[i], 'unknownPolicy': a['policy']};
        return _changed({'profile': profiles[i]});
      case 'setStrict':
        final i = _idx(a['profileId']);
        profiles[i] = {...profiles[i], 'strict': a['strict']};
        return _changed({'profile': profiles[i]});
      case 'rules':
        return {
          'ok': true,
          'rules': [
            for (final r in rules)
              if (r['profileId'] == a['profileId']) r,
          ],
        };
      case 'addRule':
        final v = (a['value'] as String).toLowerCase();
        if (!v.contains('.') && a['kind'] != 'cidr') return _err('invalid-argument', {'detail': 'invalid domain'});
        final r = {
          'id': 'r${rules.length + 1}',
          'profileId': a['profileId'],
          'kind': a['kind'],
          'value': v,
          'action': a['action'],
          'note': null,
          'createdAt': 0,
        };
        rules.add(r);
        return _changed({'rule': r});
      case 'removeRule':
        rules.removeWhere((r) => r['id'] == a['id']);
        return _changed();
      case 'appRestrictions':
        return {'ok': true, 'apps': (apps[a['profileId']] ?? <String>{}).toList()};
      case 'restrictApp':
        final s = apps.putIfAbsent(a['profileId'] as String, () => <String>{});
        a['on'] == true ? s.add(a['package'] as String) : s.remove(a['package']);
        return _changed();
      case 'events':
        return {'ok': true, 'events': eventRows};
      case 'history':
        return {'ok': true, 'history': <Object>[]};
      case 'settingsExport':
        return {'ok': true, 'bytes': 100};
      case 'settingsImport':
        if (pin != null && !sessions.containsKey(a['token'])) return _err('session-required');
        return {'ok': true, 'prefs': 3, 'shieldImported': false, 'pinRequired': false, 'restartRequired': true};
    }
    return _err('unknown-method');
  }
}
