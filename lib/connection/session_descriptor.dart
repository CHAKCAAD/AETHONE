/// Audit D5 — the ACTIVE session descriptor: what the running session was
/// started as (the user's tile), what it really runs (the resolved
/// protocol and base), and the native identity it runs under (port, mode,
/// native session id). Written by the engine adapter when a fresh session
/// reaches Connected (and again when its resolved route is announced),
/// cleared when the session ends.
///
/// It is NOT the user's saved choice (that is the protocol tile + LegMode in
/// settings): the saved Auto stays Auto across restarts, while this record
/// says what one live session ran. After the app is reopened over a live
/// service the adapter restores the label (and the Lantern hybrid flag)
/// from it ONLY when port, mode and native session id all match the
/// service it adopted; otherwise nothing is restored. Either way an adopted
/// session gets no automatic recovery (manual-pick semantics): no engine
/// re-dials a session it did not start in this process.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_assets.dart' show ProtocolId;
import 'connection_state.dart' show ConnectionMode;
import 'iape/iape_store.dart' show IapeKv;

class SessionDescriptor {
  const SessionDescriptor({
    required this.tile,
    required this.port,
    required this.mode,
    this.session,
    this.resolved,
    this.leg,
    this.lanternHybrid,
    this.owner = 'manual',
  });

  /// The tile the user pressed Connect with.
  final ProtocolId tile;

  /// What the session really runs (AUTO / AHRE resolution), if announced.
  final ProtocolId? resolved;

  /// The WARP base of a combined session, if announced.
  final ProtocolId? leg;

  /// The Lantern ⇄ WARP hybrid the session runs (two processes), if any.
  final ProtocolId? lanternHybrid;

  /// 'manual' | 'iape' | 'ahre' — who decided the route.
  final String owner;

  final int port;
  final ConnectionMode mode;

  /// The native tunnel session id (tunnel mode); null in proxy mode.
  final int? session;

  /// Whether this record describes the live service the adapter adopted.
  bool matches({
    required int port,
    required ConnectionMode mode,
    int? session,
  }) =>
      this.port == port &&
      this.mode == mode &&
      (mode != ConnectionMode.tunnel || this.session == session);

  Map<String, Object?> toJson() => {
    'v': 1,
    'tile': tile.name,
    if (resolved != null) 'resolved': resolved!.name,
    if (leg != null) 'leg': leg!.name,
    if (lanternHybrid != null) 'lanternHybrid': lanternHybrid!.name,
    'owner': owner,
    'port': port,
    'mode': mode.name,
    if (session != null) 'session': session,
  };

  static ProtocolId? _id(Object? n) {
    if (n is! String) return null;
    for (final p in ProtocolId.values) {
      if (p.name == n) return p;
    }
    return null;
  }

  /// Strict decode: anything malformed is no descriptor (never a guess).
  static SessionDescriptor? fromJson(Object? raw) {
    if (raw is! Map || raw['v'] != 1) return null;
    final tile = _id(raw['tile']);
    final port = raw['port'];
    final mode = ConnectionMode.values
        .where((m) => m.name == raw['mode'])
        .firstOrNull;
    if (tile == null || port is! int || mode == null) return null;
    final session = raw['session'];
    return SessionDescriptor(
      tile: tile,
      resolved: _id(raw['resolved']),
      leg: _id(raw['leg']),
      lanternHybrid: _id(raw['lanternHybrid']),
      owner: raw['owner'] is String ? raw['owner'] as String : 'manual',
      port: port,
      mode: mode,
      session: session is int ? session : null,
    );
  }

  static SessionDescriptor? decode(String? s) {
    if (s == null || s.isEmpty) return null;
    try {
      return fromJson(jsonDecode(s));
    } catch (_) {
      return null;
    }
  }

  String encode() => jsonEncode(toJson());
}

class PrefsSessionKv implements IapeKv {
  static const prefsKey = 'aethone.session.active.v1';
  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(prefsKey);
  @override
  Future<void> write(String value) async =>
      (await SharedPreferences.getInstance()).setString(prefsKey, value);
  @override
  Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove(prefsKey);
}
