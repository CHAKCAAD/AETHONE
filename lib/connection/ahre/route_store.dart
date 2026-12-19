/// AHRE — Learning Store v2 (M1): stage-factorized route statistics.
///
/// Separate document from IAPE's v1 store (its own key; the v1 document is
/// READ for migration and never modified or deleted — a downgrade to an
/// IAPE-only build keeps working on its own history).
///
/// Layout: context key (IAPE's NetworkContext.key / classKey / '*') →
/// stat key → [StageStats] per [RouteStage]. A stat key is either a
/// concrete route ([RouteCandidate.key], `r1:…`) or a hierarchical prior
/// bucket (`p1:<family>:<shape>` and `p1:<family>`), which is what a
/// little-known route borrows from (M2).
///
/// Privacy: only counts, durations and opaque keys. No host, address,
/// SSID, app name, server, or error text is ever stored here.
library;

import 'dart:convert';
import 'dart:math' as math;

import '../iape/iape_model.dart' show decayFactor, ProtocolStats;
import '../iape/iape_store.dart' show IapeKv, IapeStore;
import 'route_model.dart';

/// Rounds persisted numbers to 3 decimals (keeps the document small).
double _r(double v) => (v * 1000).roundToDouble() / 1000;

/// Decayed Beta evidence for one stage: of the attempts that REACHED the
/// stage, how many PASSED it, plus an EWMA of the time the stage took.
class StageStats {
  double reached = 0;
  double passed = 0;
  double? ms;

  double get failed => math.max(0, reached - passed);

  void decay(double f) {
    reached *= f;
    passed *= f;
  }

  Map<String, dynamic> toJson() => {
    'r': _r(reached),
    'p': _r(passed),
    if (ms != null) 'm': _r(ms!),
  };

  static StageStats? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    double? d(dynamic v, double max) {
      if (v is! num) return null;
      final x = v.toDouble();
      if (x.isNaN || x.isInfinite || x < 0 || x > max) return null;
      return x;
    }

    final r = d(raw['r'], 1e6) ?? 0;
    final p = math.min(d(raw['p'], 1e6) ?? 0, r); // passed ≤ reached
    final s = StageStats()
      ..reached = r
      ..passed = p
      ..ms = d(raw['m'], 600000);
    if (s.reached == 0 && s.ms == null) return null;
    return s;
  }
}

/// All stages of one stat key in one context.
class RouteStats {
  final Map<RouteStage, StageStats> stages = {};

  /// Per-stage circuit breaker (opened by M2's scorer; persisted here).
  final Map<RouteStage, int> breakerUntil = {};
  int breakerLevel = 0;
  int updatedAt = 0;
  int samples = 0;

  /// True when the evidence was seeded from the IAPE v1 store.
  bool migrated = false;

  StageStats stage(RouteStage s) => stages.putIfAbsent(s, StageStats.new);

  void decayTo(int nowMs, Duration halfLife) {
    if (updatedAt == 0) {
      updatedAt = nowMs;
      return;
    }
    if (nowMs <= updatedAt) return;
    final f = decayFactor(Duration(milliseconds: nowMs - updatedAt), halfLife);
    for (final s in stages.values) {
      s.decay(f);
    }
    updatedAt = nowMs;
  }

  Map<String, dynamic> toJson() => {
    's': {for (final e in stages.entries) e.key.name: e.value.toJson()},
    if (breakerUntil.isNotEmpty)
      'b': {for (final e in breakerUntil.entries) e.key.name: e.value},
    if (breakerLevel > 0) 'bl': breakerLevel,
    'u': updatedAt,
    'n': samples,
    if (migrated) 'mg': 1,
  };

  static RouteStats? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final rs = RouteStats();
    final s = raw['s'];
    if (s is Map) {
      for (final e in s.entries) {
        final st = RouteStage.fromName(
          e.key is String ? e.key as String : null,
        );
        final v = StageStats.fromJson(e.value);
        if (st != null && v != null) rs.stages[st] = v;
      }
    }
    final b = raw['b'];
    if (b is Map) {
      for (final e in b.entries) {
        final st = RouteStage.fromName(
          e.key is String ? e.key as String : null,
        );
        if (st != null && e.value is int && (e.value as int) > 0) {
          rs.breakerUntil[st] = e.value as int;
        }
      }
    }
    int i(String k, int max) {
      final v = raw[k];
      return v is int && v >= 0 ? math.min(v, max) : 0;
    }

    rs
      ..breakerLevel = i('bl', 16)
      ..updatedAt = i('u', 1 << 62)
      ..samples = i('n', 1 << 30)
      ..migrated = raw['mg'] == 1;
    if (rs.stages.isEmpty && rs.samples == 0) return null;
    return rs;
  }
}

class RouteStore {
  RouteStore(this._kv);

  /// v3 (audit D7): concrete route keys carry the WARP base. v2 documents
  /// were written before every attempt ran as itself (audit D1/D2) — their
  /// concrete `r1:` outcomes may describe another mode than their key —
  /// so on load each one is folded into its `p1:<family>:<shape>` prior at
  /// [migrationWeight] (kept as general knowledge, never as route
  /// evidence) and concrete-route learning restarts clean.
  static const int schemaVersion = 3;
  static const String prefsKey = 'aethone.ahre.store.v2';
  static const int maxNetworks = IapeStore.maxNetworks;
  static const int maxKeysPerContext = 96;

  /// Migrated v1 evidence counts for this fraction of a live attempt: it
  /// was recorded per PROTOCOL, not per stage, so it informs priors
  /// without dominating fresh stage evidence.
  static const double migrationWeight = 0.5;

  final IapeKv _kv;
  final Map<String, Map<String, RouteStats>> contexts = {};
  final Map<String, int> lastSeen = {};
  bool dirty = false;
  bool migratedFromV1 = false;

  /// 'empty' | 'ok' | 'corrupt' | 'migrated'.
  String loadState = 'empty';

  static String priorKey(RouteFamily f, [RouteShape? s]) =>
      s == null ? 'p1:${f.name}' : 'p1:${f.name}:${s.name}';

  static bool validStatKey(String k) =>
      k.length <= 40 && (k.startsWith('r1:') || k.startsWith('p1:'));

  RouteStats stats(String ctx, String key) =>
      contexts.putIfAbsent(ctx, () => {}).putIfAbsent(key, RouteStats.new);

  RouteStats? peek(String ctx, String key) => contexts[ctx]?[key];

  /// Loads v2; when there is no v2 document yet, seeds from [v1] (an
  /// already-loaded IAPE store) once.
  Future<void> load({IapeStore? v1}) async {
    contexts.clear();
    lastSeen.clear();
    String? raw;
    try {
      raw = await _kv.read();
    } catch (_) {
      raw = null;
    }
    if (raw == null || raw.isEmpty) {
      loadState = 'empty';
      if (v1 != null) _migrate(v1);
      return;
    }
    try {
      final m = jsonDecode(raw);
      if (m is! Map) throw const FormatException('not a map');
      final v = m['v'];
      if (v is! int || (v != schemaVersion && v != 2)) {
        loadState = 'corrupt';
        return;
      }
      final c = m['c'];
      if (c is Map) {
        for (final e in c.entries) {
          if (e.key is! String || (e.key as String).length > 80) continue;
          final inner = e.value;
          if (inner is! Map) continue;
          final out = <String, RouteStats>{};
          for (final k in inner.entries) {
            if (k.key is! String || !validStatKey(k.key as String)) continue;
            final rs = RouteStats.fromJson(k.value);
            if (rs != null) out[k.key as String] = rs;
            if (out.length >= maxKeysPerContext) break;
          }
          if (out.isNotEmpty) contexts[e.key as String] = out;
        }
      }
      final s = m['seen'];
      if (s is Map) {
        for (final e in s.entries) {
          if (e.key is String && e.value is int) {
            lastSeen[e.key as String] = e.value as int;
          }
        }
      }
      migratedFromV1 = m['mg'] == 1;
      loadState = 'ok';
      if (v == 2 && _foldV2Routes()) {
        loadState = 'migrated';
        dirty = true;
      } else if (v == 2) {
        dirty = true; // re-stamp as v3
      }
    } catch (_) {
      contexts.clear();
      lastSeen.clear();
      loadState = 'corrupt';
    }
  }

  /// v1 protocol key → (route key | prior key). v1 recorded family modes
  /// by TILE name with no transport; those seed the family-shape prior
  /// bucket, never a concrete H2/H3 route (that would invent a transport).
  static String? v1KeyToStatKey(String k) => switch (k) {
    'masque-h3' => 'r1:warp:alone:h3',
    'masque-h2' => 'r1:warp:alone:h2',
    'wireguard' => 'r1:warp:alone:wireguard',
    'lantern' => 'r1:lantern:alone:none',
    'torOnly' => 'r1:tor:alone:none',
    'psiphonOnly' => 'r1:psiphon:alone:none',
    'torChain' => priorKey(RouteFamily.tor, RouteShape.chain),
    'torReverse' => priorKey(RouteFamily.tor, RouteShape.reverse),
    'psiphonChain' => priorKey(RouteFamily.psiphon, RouteShape.chain),
    'psiphonReverse' => priorKey(RouteFamily.psiphon, RouteShape.reverse),
    'lanternChain' => priorKey(RouteFamily.lantern, RouteShape.chain),
    'lanternReverse' => priorKey(RouteFamily.lantern, RouteShape.reverse),
    _ => null, // gool / mim / gool-classic stay IAPE-only
  };

  void _migrate(IapeStore v1) {
    var any = false;
    for (final ce in v1.contexts.entries) {
      for (final pe in ce.value.protocols.entries) {
        final key = v1KeyToStatKey(pe.key);
        if (key == null) continue;
        final ps = pe.value;
        if (ps.evidence <= 0) continue;
        _seed(stats(ce.key, key), ps);
        any = true;
      }
      if (ce.value.lastSeenAt > 0) lastSeen[ce.key] = ce.value.lastSeenAt;
    }
    if (any) {
      migratedFromV1 = true;
      loadState = 'migrated';
      dirty = true;
    }
  }

  /// Audit D7 — v2 → v3: every concrete `r1:` record becomes prior
  /// evidence of its family+shape at [migrationWeight] (stage by stage;
  /// breakers dropped). Returns whether anything was folded.
  bool _foldV2Routes() {
    var any = false;
    for (final ctx in contexts.values) {
      final legacy = ctx.keys.where((k) => k.startsWith('r1:')).toList();
      for (final k in legacy) {
        final rs = ctx.remove(k)!;
        final parts = k.split(':');
        if (parts.length < 3) continue;
        final f = RouteFamily.values.where((e) => e.name == parts[1]);
        final sh = RouteShape.values.where((e) => e.name == parts[2]);
        if (f.isEmpty || sh.isEmpty) continue;
        final prior = ctx.putIfAbsent(
          priorKey(f.first, sh.first),
          RouteStats.new,
        );
        for (final e in rs.stages.entries) {
          final d = prior.stage(e.key);
          d.reached += e.value.reached * migrationWeight;
          d.passed += e.value.passed * migrationWeight;
          d.ms ??= e.value.ms;
        }
        prior
          ..migrated = true
          ..samples = math.max(prior.samples, 1)
          ..updatedAt = math.max(prior.updatedAt, rs.updatedAt);
        any = true;
      }
    }
    return any;
  }

  void _seed(RouteStats rs, ProtocolStats ps) {
    // v1 counted whole attempts: success = reached the data path. Seed the
    // dataPath stage only; earlier stages stay unknown (no invented
    // per-stage evidence).
    final dp = rs.stage(RouteStage.dataPath);
    dp.reached += ps.evidence * migrationWeight;
    dp.passed += ps.successes * migrationWeight;
    dp.ms ??= ps.connectMs;
    rs
      ..migrated = true
      ..samples = math.max(rs.samples, 1)
      ..updatedAt = ps.updatedAt;
  }

  void prune() {
    final nets = contexts.keys.where((k) => k.startsWith('n:')).toList()
      ..sort((a, b) => (lastSeen[b] ?? 0).compareTo(lastSeen[a] ?? 0));
    for (final k in nets.skip(maxNetworks)) {
      contexts.remove(k);
      lastSeen.remove(k);
    }
    for (final m in contexts.values) {
      if (m.length <= maxKeysPerContext) continue;
      final keys = m.keys.toList()
        ..sort((a, b) => m[b]!.updatedAt.compareTo(m[a]!.updatedAt));
      for (final k in keys.skip(maxKeysPerContext)) {
        m.remove(k);
      }
    }
  }

  String encode() => jsonEncode({
    'v': schemaVersion,
    'c': {
      for (final e in contexts.entries)
        e.key: {for (final k in e.value.entries) k.key: k.value.toJson()},
    },
    if (lastSeen.isNotEmpty) 'seen': lastSeen,
    if (migratedFromV1) 'mg': 1,
  });

  Future<void> flush() async {
    if (!dirty) return;
    prune();
    dirty = false;
    try {
      await _kv.write(encode());
    } catch (_) {
      dirty = true;
    }
  }

  Future<void> reset() async {
    contexts.clear();
    lastSeen.clear();
    migratedFromV1 = false;
    dirty = false;
    try {
      await _kv.clear();
    } catch (_) {}
  }
}
