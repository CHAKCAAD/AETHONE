/// Smart Data Manager — Windows (S3.5, contract hardened in S3.6). The
/// Flutter side of the sdm* methods of windows/runner/engine_channel_windows.cpp
/// (desktop_engine.h). Only the Windows runner answers them; everywhere else
/// [supported] is false and nothing is called. Figures are passed through
/// with their quality — never upgraded to exact on this side.
///
/// The contract (docs/windows-sdm-s36.md §2):
///  * every sdm* answer is a JSON string; reads answer the state / overview /
///    history, every change answers the NEW engine state or `{"error":reason}`;
///  * a change succeeds ONLY when the engine answered a ready state —
///    anything else (an error, `{"ready":false}`, an empty / malformed answer,
///    a channel failure) is a [SdmChannelError] and the caller shows nothing
///    as done;
///  * [SdmQuotaState.generation] grows with every planner pass of the
///    process, so an older answer can never overwrite a newer one.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Why an sdm* call did not give a usable answer. [code] is the engine's
/// reason (`protected-app`, `not-running`, ...) or one of this client's own:
/// `channel` (the platform call failed), `no-handler` (the runner has no such
/// method), `bad-answer` (empty / not JSON / wrong shape).
class SdmChannelError implements Exception {
  const SdmChannelError(this.code, [this.detail = '']);

  final String code;
  final String detail;

  @override
  String toString() => 'SdmChannelError($code${detail.isEmpty ? '' : ': $detail'})';
}

class SdmWinClient {
  SdmWinClient({MethodChannel? channel, this.supportedOverride}) : _ch = channel ?? const MethodChannel('aethone/engine');

  final MethodChannel _ch;

  /// tests: force [supported] (null = by platform)
  final bool? supportedOverride;

  static SdmWinClient instance = SdmWinClient();

  bool get supported => supportedOverride ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows);

  Future<Object?> _raw(String method, [Map<String, Object?>? args]) async {
    final String? raw;
    try {
      raw = await _ch.invokeMethod<String>(method, args);
    } on MissingPluginException catch (e) {
      throw SdmChannelError('no-handler', e.message ?? method);
    } on PlatformException catch (e) {
      throw SdmChannelError('channel', '${e.code} ${e.message ?? ''}'.trim());
    } on TypeError catch (e) {
      // the runner answered something that is not a String
      throw SdmChannelError('bad-answer', '$method: $e');
    }
    if (raw == null || raw.isEmpty) throw SdmChannelError('bad-answer', '$method: empty');
    try {
      return jsonDecode(raw);
    } on FormatException catch (e) {
      throw SdmChannelError('bad-answer', '$method: ${e.message}');
    }
  }

  Future<Map<String, dynamic>> _map(String method, [Map<String, Object?>? args]) async {
    final v = await _raw(method, args);
    if (v is! Map) throw SdmChannelError('bad-answer', '$method: not an object');
    final m = v.cast<String, dynamic>();
    final err = m['error'];
    if (err != null) throw SdmChannelError(err is String && err.isNotEmpty ? err : 'error');
    return m;
  }

  /// The quota state (rules + status, plan per app, switches, coverage).
  /// `ready == false` is a valid answer here (the service is not running).
  Future<SdmQuotaState> state() async => SdmQuotaState(await _map('sdmQuotaState'));

  /// Usage overview: [period] day | week | month.
  Future<Map<String, dynamic>> overview(String period, {int days = 30, int weekStart = 7}) =>
      _map('sdmOverview', {'period': period, 'days': days, 'weekStart': weekStart});

  Future<List<Map<String, dynamic>>> history({String app = '', int limit = 40}) async {
    final v = await _raw('sdmQuotaHistory', {'app': app, 'limit': limit});
    if (v is! List) throw const SdmChannelError('bad-answer', 'sdmQuotaHistory: not a list');
    return [
      for (final e in v)
        if (e is Map) e.cast<String, dynamic>(),
    ];
  }

  /// Every change answers the new engine state, or throws [SdmChannelError]
  /// with the engine's reason. A `{"ready":false}` answer is a failure
  /// (`not-running`): nothing is shown as done.
  Future<SdmQuotaState> _change(String method, Map<String, Object?> args) async {
    final st = SdmQuotaState(await _map(method, args));
    if (!st.ready) throw const SdmChannelError('not-running');
    return st;
  }

  Future<SdmQuotaState> upsertRule({
    required String id,
    required String app,
    required int limitBytes,
    String period = 'DAILY',
    String net = 'ANY',
    String cost = 'ANY',
    String action = 'NOTIFY',
    bool enabled = true,
    List<int> thresholds = const [80, 100],
    // S3.8: an edit keeps the rule's own period anchors (a BILLING start day,
    // a CUSTOM range, the week start) instead of the engine's defaults
    int? startDay,
    int? weekStart,
    int? customFrom,
    int? customTo,
  }) =>
      _change('sdmUpsertRule', {
        'id': id,
        'app': app,
        'limit': limitBytes,
        'period': period,
        'net': net,
        'cost': cost,
        'action': action,
        'enabled': enabled,
        'thresholds': thresholds,
        'startDay': ?startDay,
        'weekStart': ?weekStart,
        'customFrom': ?customFrom,
        'customTo': ?customTo,
      });

  Future<SdmQuotaState> deleteRule(String id) => _change('sdmRuleOp', {'op': 'delete', 'id': id});
  Future<SdmQuotaState> setEnabled(String id, bool on) =>
      _change('sdmRuleOp', {'op': 'enable', 'id': id, 'value': on ? 1 : 0});
  Future<SdmQuotaState> pause(String id, int untilMs) =>
      _change('sdmRuleOp', {'op': 'pause', 'id': id, 'value': untilMs});
  Future<SdmQuotaState> cancelGrant(int grantId) => _change('sdmRuleOp', {'op': 'cancelGrant', 'value': grantId});

  /// [kind]: release-15m | release-1h | release-day | release-reset | extra
  Future<SdmQuotaState> grant(String ruleId, String kind, {int bytes = 0}) =>
      _change('sdmGrant', {'id': ruleId, 'kind': kind, 'bytes': bytes});

  Future<SdmQuotaState> setExempt(List<String> apps) => _change('sdmSetExempt', {'apps': apps});

  /// S3.8 selective enforcement: the WHOLE set of apps the user allowed
  /// AETHONE to block (replaces the previous one). Empty by default; an app
  /// outside it is never blocked. The engine refuses AETHONE itself and
  /// Windows components (`protected-app`) and changes nothing else.
  Future<SdmQuotaState> setScope(List<String> apps) => _change('sdmSetScope', {'apps': apps});

  /// Only the switches named are sent; the engine keeps every other one
  /// (a partial request never resets them).
  Future<SdmQuotaState> setSwitches({
    bool? enforce,
    bool? atLeastMayBlock,
    bool? holdVerified,
    bool? ipv6Owner,
    bool? endOpenFlows,
  }) =>
      _change('sdmSetSwitches', {
        'enforce': ?enforce,
        'atLeastMayBlock': ?atLeastMayBlock,
        'holdVerified': ?holdVerified,
        'ipv6Owner': ?ipv6Owner,
        'endOpenFlows': ?endOpenFlows,
      });
}

/// What the enforcement really does right now — derived ONLY from what the
/// engine reports (switch, session path, installed hook, BLOCK rules), never
/// from the switch alone: a switch that is on is not an active enforcement.
enum SdmEnforcement {
  /// the switch is off: limits warn only («would block»)
  off,

  /// on, but no enabled BLOCK rule: nothing to enforce
  idle,

  /// S3.8: on, Block limits exist, but the user has allowed no app with one
  /// to be blocked (the enforcement scope): nothing is blocked
  noScope,

  /// on, VPN off: nothing can be refused (never a system-wide block)
  vpnOff,

  /// on, TUN session started without the quota hook: reconnect to apply
  reconnect,

  /// on and the TUN hook is installed: new connections of a capped app are refused
  activeTun,

  /// on, System Proxy: only proxy-aware apps' new requests are refused
  activeProxy,
}

/// A thin read-only view over the state JSON (field names as in
/// sdm_controller.cpp StateJson + desktop_engine.cpp SdmQuotaStateJson).
class SdmQuotaState {
  SdmQuotaState(this.raw);

  final Map<String, dynamic> raw;

  bool get ready => raw['ready'] == true;
  int get generation => (raw['generation'] as num?)?.toInt() ?? 0;
  String get path => raw['path'] as String? ?? 'off';
  String get dataState => raw['dataState'] as String? ?? 'gap';
  String get configLost => raw['configLost'] as String? ?? '';
  Map<String, dynamic> get switches => _obj('switches');
  Map<String, dynamic> get coverage => _obj('coverage');
  Map<String, dynamic> get health => _obj('health');
  Map<String, dynamic> get net => _obj('net');
  Map<String, dynamic> get engine => _obj('engine');
  bool get enforce => switches['enforce'] == true;

  Map<String, dynamic> _obj(String k) {
    final v = raw[k];
    return v is Map ? v.cast<String, dynamic>() : const <String, dynamic>{};
  }

  List<Map<String, dynamic>> _list(String k) {
    final v = raw[k];
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e is Map) e.cast<String, dynamic>(),
    ];
  }

  List<Map<String, dynamic>> get rules => _list('rules');
  List<Map<String, dynamic>> get apps => _list('apps');
  List<Map<String, dynamic>> get grants => _list('grants');
  List<String> get exempt => _strings('exempt');

  /// S3.8: the apps the user allowed to be blocked (missing = none).
  List<String> get scope => _strings('scope');

  bool inScope(String app) => scope.contains(app);

  /// S3.8: whether this build lets the user switch an experimental switch
  /// (`ipv6Owner` D5, `endOpenFlows` D6) ON at all. Missing = not approved.
  bool approved(String sw) => _obj('approved')[sw] == true;

  List<String> _strings(String k) {
    final v = raw[k];
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e is String) e,
    ];
  }

  bool get hasEnabledBlockRule => rules.any((r) => r['enabled'] == true && r['action'] == 'BLOCK');

  /// S3.8: an enabled BLOCK rule whose app the user allowed to be blocked.
  bool get hasEnforceableRule =>
      rules.any((r) => r['enabled'] == true && r['action'] == 'BLOCK' && inScope(r['app'] as String? ?? ''));

  /// The TUN hook as the engine reports it (the live flag; the snapshot's
  /// coverage.tunHook as the fallback).
  bool get tunHookInstalled => engine['tunHook'] == true || (engine['tunHook'] == null && coverage['tunHook'] == true);

  SdmEnforcement get enforcement {
    if (!enforce) return SdmEnforcement.off;
    if (!hasEnabledBlockRule) return SdmEnforcement.idle;
    if (!hasEnforceableRule) return SdmEnforcement.noScope;
    switch (path) {
      case 'tun':
        return tunHookInstalled ? SdmEnforcement.activeTun : SdmEnforcement.reconnect;
      case 'proxy':
        return SdmEnforcement.activeProxy;
      default:
        return SdmEnforcement.vpnOff;
    }
  }

  /// Connections let through because their owner was unknown / ambiguous
  /// (fail-open), since the app started.
  int get ownerUnknown => (engine['ownerUnknown'] as num?)?.toInt() ?? 0;

  /// The measuring cadence now (seconds; 0 = not reported).
  int get flushSeconds => (engine['flushSeconds'] as num?)?.toInt() ?? 0;

  Map<String, dynamic>? planFor(String app) {
    for (final a in apps) {
      if (a['app'] == app) return a;
    }
    return null;
  }
}
