/// Smart Data Manager — the Flutter side of the native contract
/// (docs/data-manager.md §7). Every call goes to DataManagerChannel.kt over
/// the app's engine channel; on a platform without it (desktop, tests) the
/// reads answer «unsupported», never a made-up figure.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'dm_models.dart';

class DmClient {
  DmClient({MethodChannel? channel}) : _ch = channel ?? const MethodChannel('aethone/engine');

  final MethodChannel _ch;

  static DmClient instance = DmClient();

  bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<Map<String, dynamic>> _call(String method, [Map<String, Object?>? args]) async {
    final raw = await _ch.invokeMethod<String>(method, args);
    final j = raw == null ? const <String, dynamic>{} : (jsonDecode(raw) as Map).cast<String, dynamic>();
    if (j['error'] != null) throw PlatformException(code: j['error'] as String);
    return j;
  }

  Future<DmState> _state(String method, [Map<String, Object?>? args]) async => DmState.fromJson(await _call(method, args));

  Future<DmState?> state() async => supported ? _state('dmState') : null;

  Future<DmState> saveRule(DmRule r) => _state('dmUpsertRule', {'rule': jsonEncode(r.toJson())});
  Future<DmState> deleteRule(String id) => _state('dmDeleteRule', {'id': id});
  Future<DmState> setEnabled(String id, bool on) => _state('dmSetRuleEnabled', {'id': id, 'enabled': on});
  Future<DmState> pause(String id, int until) => _state('dmPauseRule', {'id': id, 'until': until});

  /// [kind]: release-15m | release-1h | release-day | release-reset | extra
  Future<DmState> grant(String id, String kind, {int bytes = 0}) => _state('dmGrant', {'id': id, 'kind': kind, 'bytes': bytes});
  Future<DmState> cancelGrant(int grantId) => _state('dmCancelGrant', {'grantId': grantId});
  Future<DmState> setBudget(DmBudget b) => _state('dmSetBudget', {'budget': jsonEncode(b.toJson()), 'restart': b.restart});
  Future<DmState> deleteBudget(DmNet net) => _state('dmDeleteBudget', {'net': net.name.toUpperCase()});
  Future<DmState> setSaver(DmSaver s) => _state('dmSetSaver', {'saver': jsonEncode(s.toJson())});
  Future<DmState> setExempt(List<String> apps) => _state('dmSetExempt', {'apps': apps});

  /// Notification texts in the app's language (native notifications follow
  /// the in-app language, not the system one).
  Future<void> setStrings(Map<String, String> strings) async {
    if (!supported) return;
    try {
      await _ch.invokeMethod<String>('dmSetStrings', {'strings': strings});
    } catch (_) {}
  }

  Future<List<DmEvent>> history({String? app, int limit = 100}) async {
    if (!supported) return const [];
    final raw = await _ch.invokeMethod<String>('dmHistory', {'app': app, 'limit': limit});
    return [for (final e in (jsonDecode(raw ?? '[]') as List)) DmEvent.fromJson((e as Map).cast<String, dynamic>())];
  }

  Future<DmOverview> overview({int days = 30}) async {
    if (!supported) return DmOverview.empty;
    return DmOverview.fromJson(await _call('dmOverview', {'days': days}));
  }

  /// One app's buckets. source `netstats` → [series] with the Mobile/Wi-Fi
  /// split; `tunnel` → [tunnel] (in-tunnel bytes only, no network split is
  /// known); `not-installed` → both empty.
  Future<({String source, List<DmUsage> series, List<({int t, int bytes})> tunnel, List<String> sharedUid})> appSeries(
    String app, {
    required int from,
    required int to,
    required int bucketMs,
  }) async {
    final j = await _call('dmAppSeries', {'app': app, 'from': from, 'to': to, 'bucketMs': bucketMs});
    final src = j['source'] as String? ?? 'none';
    final rows = (j['series'] as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
    return (
      source: src,
      series: src == 'netstats' || src == 'meter' ? [for (final r in rows) DmUsage.fromJson(r)] : const <DmUsage>[],
      tunnel: src == 'tunnel'
          ? [for (final r in rows) (t: (r['t'] as num).toInt(), bytes: ((r['up'] as num?) ?? 0).toInt() + ((r['down'] as num?) ?? 0).toInt())]
          : const <({int t, int bytes})>[],
      sharedUid: [for (final s in (j['sharedUid'] as List? ?? const [])) s as String],
    );
  }

  Future<bool> openUsageAccess() async => supported && (await _ch.invokeMethod<bool>('dmOpenUsageAccess') ?? false);
  /// Aethone's own App info page (⋮ › «Allow restricted settings»).
  Future<bool> openAppInfo() async => supported && (await _ch.invokeMethod<bool>('dmOpenAppInfo') ?? false);

  /// The system page where the limit alerts can be switched back on.
  Future<bool> openNotifications() async => supported && (await _ch.invokeMethod<bool>('dmOpenNotifications') ?? false);

  Future<bool> openAppData(String app) async => supported && (await _ch.invokeMethod<bool>('dmOpenAppData', {'app': app}) ?? false);
}
