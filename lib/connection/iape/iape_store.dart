/// IAPE — persistent, versioned, size-bounded learning store.
///
/// One small JSON document behind a key-value seam ([IapeKv]); the
/// Flutter side backs it with shared_preferences (iape_prefs.dart), the
/// tests with a map. Writes are BATCHED by the caller (the engine marks
/// the store dirty and flushes at session boundaries / a debounce), so
/// the steady connected state never writes per tick.
library;

import 'dart:convert';

import 'iape_model.dart';
import 'network_identity.dart';

/// The storage seam.
abstract class IapeKv {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

/// In-memory backend (tests, platforms without storage).
class MemoryIapeKv implements IapeKv {
  String? value;
  int writes = 0;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async {
    value = v;
    writes++;
  }

  @override
  Future<void> clear() async => value = null;
}

/// The coarse, privacy-safe description of the network a session ran on.
///
/// [id] is an OPAQUE salted hash computed on the platform side (the raw
/// gateway/DNS/operator material never reaches Dart, and the salt is
/// per-install, so ids are not linkable across devices). [transport] and
/// the IP families are coarse classes only.
class NetworkContext {
  const NetworkContext({
    required this.transport,
    this.id,
    this.ipv4 = true,
    this.ipv6 = false,
    this.metered = false,
    this.tier,
    this.settled = true,
    this.epoch,
    this.reason,
  });

  /// 'wifi' | 'cellular' | 'ethernet' | 'other' | 'unknown'.
  final String transport;
  final String? id;

  /// The tier the platform tracker decided (null = legacy read).
  final NetIdQuality? tier;

  /// docs §17 — the identity tier. Legacy (Android) reads carry no tier:
  /// a platform id is strong (same key as before, no learning reset), no
  /// id is none.
  NetIdQuality get quality =>
      tier ??
      (id != null && id!.isNotEmpty ? NetIdQuality.strong : NetIdQuality.none);

  /// docs §17.5 — a strong id that is not in flux (Windows tracker).
  final bool settled;

  /// The native change counter at the read (Windows), else null.
  final int? epoch;

  /// The tracker's reason code (privacy-safe), else null.
  final String? reason;
  final bool ipv4;
  final bool ipv6;
  final bool metered;

  static const unknown = NetworkContext(transport: 'unknown');

  String get ipFamily => ipv4 && ipv6
      ? 'dual'
      : ipv6
          ? 'v6'
          : 'v4';

  /// The store key: a concrete network when the platform identified one,
  /// else the coarse class (transport + IP family) — still better than
  /// one global bucket.
  String get key {
    final hashed = id;
    if (hashed != null && hashed.isNotEmpty) {
      switch (quality) {
        case NetIdQuality.strong:
          return 'n:$hashed';
        case NetIdQuality.weak:
          return 'w:$hashed'; // docs §17.2: separates, never feeds
        case NetIdQuality.none:
          break;
      }
    }
    return 'c:$transport:$ipFamily';
  }

  /// The coarse class key, the engine's first fallback level.
  String get classKey => 'c:$transport:$ipFamily';

  static NetworkContext fromPlatform(Map<Object?, Object?>? m) {
    if (m == null) return unknown;
    final t = m['transport'];
    final id = m['id'];
    return NetworkContext(
      transport: t is String && t.isNotEmpty && t.length <= 12 ? t : 'unknown',
      id: id is String && RegExp(r'^[0-9a-f]{8,32}$').hasMatch(id) ? id : null,
      ipv4: m['ipv4'] != false,
      ipv6: m['ipv6'] == true,
      metered: m['metered'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NetworkContext && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// The whole learned state.
class IapeStore {
  IapeStore(this._kv);

  static const int schemaVersion = 1;

  /// At most this many concrete networks are remembered (LRU by last
  /// seen). Class buckets and the global bucket are always kept.
  static const int maxNetworks = 24;

  /// The global (all-networks) bucket key — the prior a new network
  /// borrows from.
  static const String globalKey = '*';

  final IapeKv _kv;
  final Map<String, ContextStats> contexts = {};

  /// Auto-decision counters for the info card (real, counted events).
  int autoDecisions = 0;
  int autoFirstTryWins = 0;
  int autoSuccesses = 0;
  int? lastLearnedAt;
  String? lastAutoPick; // candidate key
  String? lastAutoReason; // reason code (see IapeReason)
  bool dirty = false;

  /// Tracks load integrity for diagnostics: 'empty' | 'ok' | 'corrupt' |
  /// 'migrated'.
  String loadState = 'empty';

  /// Audit D7 — the pre-split gool/mim records (one key for both MASQUE
  /// transports) become a half-weight seed of each per-transport key, once:
  /// the old evidence is kept as general knowledge about the protocol, but
  /// no longer decides between H2 and H3 by itself. Breakers are not
  /// carried (they described one unknown transport). Returns whether any
  /// record was split.
  bool splitLegacyTransportKeys() {
    var any = false;
    for (final ctx in contexts.values) {
      for (final old in const ['gool', 'mim']) {
        final legacy = ctx.protocols.remove(old);
        if (legacy == null) continue;
        any = true;
        for (final k in ['$old-h3', '$old-h2']) {
          if (ctx.protocols.containsKey(k)) continue;
          final seed = ProtocolStats.fromJson(legacy.toJson());
          if (seed == null) continue;
          seed
            ..successes *= 0.5
            ..failures *= 0.5
            ..drops *= 0.5
            ..connectedHours *= 0.5
            ..consecutiveFailures = 0
            ..breakerLevel = 0
            ..breakerOpenUntil = null;
          ctx.protocols[k] = seed;
        }
      }
    }
    return any;
  }

  ContextStats bucket(String key) => contexts.putIfAbsent(key, ContextStats.new);

  Future<void> load() async {
    String? raw;
    try {
      raw = await _kv.read();
    } catch (_) {
      raw = null;
    }
    contexts.clear();
    if (raw == null || raw.isEmpty) {
      loadState = 'empty';
      return;
    }
    try {
      final m = jsonDecode(raw);
      if (m is! Map) throw const FormatException('not a map');
      final v = m['v'];
      if (v is! int || v > schemaVersion) {
        // A FUTURE schema (downgrade) or garbage: start clean rather than
        // misread — learning rebuilds within a few sessions.
        loadState = 'corrupt';
        return;
      }
      final c = m['c'];
      if (c is Map) {
        for (final e in c.entries) {
          if (e.key is! String) continue;
          final ctx = ContextStats.fromJson(e.value);
          if (ctx != null) contexts[e.key as String] = ctx;
        }
      }
      int? n(String k) => m[k] is int && (m[k] as int) >= 0 ? m[k] as int : null;
      autoDecisions = n('ad') ?? 0;
      autoFirstTryWins = n('aw') ?? 0;
      autoSuccesses = n('as') ?? 0;
      lastLearnedAt = n('ll');
      lastAutoPick = m['lp'] is String ? m['lp'] as String : null;
      lastAutoReason = m['lr'] is String ? m['lr'] as String : null;
      loadState = 'ok';
      if (splitLegacyTransportKeys()) dirty = true;
    } catch (_) {
      contexts.clear();
      loadState = 'corrupt';
    }
  }

  /// Keeps the document bounded: the [maxNetworks] most recently seen
  /// concrete networks survive; class/global buckets always stay.
  void prune() {
    // docs §17: weak (`w:`) network buckets are bounded with the concrete
    // ones (they would otherwise grow without limit).
    final nets = contexts.entries
        .where((e) => e.key.startsWith('n:') || e.key.startsWith('w:'))
        .toList()
      ..sort((a, b) => b.value.lastSeenAt.compareTo(a.value.lastSeenAt));
    for (final e in nets.skip(maxNetworks)) {
      contexts.remove(e.key);
    }
  }

  String encode() => jsonEncode({
        'v': schemaVersion,
        'c': {for (final e in contexts.entries) e.key: e.value.toJson()},
        'ad': autoDecisions,
        'aw': autoFirstTryWins,
        'as': autoSuccesses,
        if (lastLearnedAt != null) 'll': lastLearnedAt,
        if (lastAutoPick != null) 'lp': lastAutoPick,
        if (lastAutoReason != null) 'lr': lastAutoReason,
      });

  Future<void> flush() async {
    if (!dirty) return;
    prune();
    dirty = false;
    try {
      await _kv.write(encode());
    } catch (_) {
      dirty = true; // retried at the next boundary; never blocks a connect
    }
  }

  Future<void> reset() async {
    contexts.clear();
    autoDecisions = 0;
    autoFirstTryWins = 0;
    autoSuccesses = 0;
    lastLearnedAt = null;
    lastAutoPick = null;
    lastAutoReason = null;
    dirty = false;
    try {
      await _kv.clear();
    } catch (_) {}
  }
}
