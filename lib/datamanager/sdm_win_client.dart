/// Smart Data Manager — Windows (S3.5). The Flutter side of the sdm* methods
/// of windows/runner/engine_channel_windows.cpp (desktop_engine.h). Only the
/// Windows runner answers them; everywhere else [supported] is false and
/// nothing is called. Figures are passed through with their quality —
/// never upgraded to exact on this side.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class SdmWinClient {
  SdmWinClient({MethodChannel? channel}) : _ch = channel ?? const MethodChannel('aethone/engine');

  final MethodChannel _ch;

  static SdmWinClient instance = SdmWinClient();

  bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  Future<Map<String, dynamic>> _map(String method, [Map<String, Object?>? args]) async {
    final raw = await _ch.invokeMethod<String>(method, args);
    if (raw == null || raw.isEmpty) return const <String, dynamic>{};
    return (jsonDecode(raw) as Map).cast<String, dynamic>();
  }

  /// The quota state (rules + status, plan per app, switches, coverage).
  Future<SdmQuotaState> state() async => SdmQuotaState(await _map('sdmQuotaState'));

  /// Usage overview: [period] day | week | month.
  Future<Map<String, dynamic>> overview(String period, {int days = 30, int weekStart = 7}) =>
      _map('sdmOverview', {'period': period, 'days': days, 'weekStart': weekStart});

  Future<List<Map<String, dynamic>>> history({String app = '', int limit = 40}) async {
    final raw = await _ch.invokeMethod<String>('sdmQuotaHistory', {'app': app, 'limit': limit});
    final list = jsonDecode(raw ?? '[]') as List;
    return [for (final e in list) (e as Map).cast<String, dynamic>()];
  }

  /// Every change answers the new state, or throws with the reason.
  Future<SdmQuotaState> _change(String method, Map<String, Object?> args) async {
    final m = await _map(method, args);
    final err = m['error'];
    if (err is String) throw PlatformException(code: err);
    return SdmQuotaState(m);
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

  Future<SdmQuotaState> setSwitches({
    required bool enforce,
    required bool atLeastMayBlock,
    required bool holdVerified,
    required bool ipv6Owner,
    required bool endOpenFlows,
  }) =>
      _change('sdmSetSwitches', {
        'enforce': enforce,
        'atLeastMayBlock': atLeastMayBlock,
        'holdVerified': holdVerified,
        'ipv6Owner': ipv6Owner,
        'endOpenFlows': endOpenFlows,
      });
}

/// A thin read-only view over the state JSON (field names as in
/// sdm_controller.cpp StateJson).
class SdmQuotaState {
  SdmQuotaState(this.raw);

  final Map<String, dynamic> raw;

  bool get ready => raw['ready'] == true;
  String get path => raw['path'] as String? ?? 'off';
  String get dataState => raw['dataState'] as String? ?? 'gap';
  String get configLost => raw['configLost'] as String? ?? '';
  Map<String, dynamic> get switches => (raw['switches'] as Map? ?? const {}).cast<String, dynamic>();
  Map<String, dynamic> get coverage => (raw['coverage'] as Map? ?? const {}).cast<String, dynamic>();
  Map<String, dynamic> get health => (raw['health'] as Map? ?? const {}).cast<String, dynamic>();
  Map<String, dynamic> get net => (raw['net'] as Map? ?? const {}).cast<String, dynamic>();
  bool get enforce => switches['enforce'] == true;

  List<Map<String, dynamic>> _list(String k) =>
      [for (final e in (raw[k] as List? ?? const [])) (e as Map).cast<String, dynamic>()];
  List<Map<String, dynamic>> get rules => _list('rules');
  List<Map<String, dynamic>> get apps => _list('apps');
  List<Map<String, dynamic>> get grants => _list('grants');
  List<String> get exempt => [for (final e in (raw['exempt'] as List? ?? const [])) e as String];

  Map<String, dynamic>? planFor(String app) {
    for (final a in apps) {
      if (a['app'] == app) return a;
    }
    return null;
  }
}
