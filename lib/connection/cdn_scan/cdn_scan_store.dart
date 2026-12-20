/// Psiphon CDN-only scanner — results, persistence, and the one-tap
/// apply (with its undo).
///
/// Apply writes exactly the existing Psiphon CDN settings — nothing new
/// reaches the core:
///  * `cdnIps`  ← the top usable edges (≤ 10), best first, comma list
///    (`--psiphon-cdn-ips`; the core tries them before anything else);
///  * `cdnSni`  ← the server names those edges passed with (≤ 3)
///    (`--psiphon-cdn-sni`; the core pairs every edge with every name and
///    once without one);
///  * `cdnSets` ← psiphon's built-in lists of the same CDNs
///    (`--psiphon-cdn-sets`), so when the scanned edges age out the core
///    still falls back to its own corpus of THOSE CDNs (with addresses
///    alone the core would drop every built-in list);
///  * `psiphonFronting` ← cdn (`--psiphon-mode cdn`).
/// The values replaced are kept (memory + disk) so the user can undo.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core_settings.dart';
import 'cdn_edge_catalog.dart';

/// Bumped on every apply / undo / restore: the Psiphon page keys its CDN
/// text fields on it, so they show the values the scanner wrote (a field
/// keeps its own text otherwise) without being rebuilt while typed into.
final ValueNotifier<int> cdnScanApplyRevision = ValueNotifier<int>(0);

/// How a result row grades (latency of its passes, median).
enum CdnEdgeQuality { excellent, good, fair }

class CdnEdgeResult {
  CdnEdgeResult({
    required this.ip,
    required this.family,
    required this.sni,
    List<int>? samples,
    this.attempts = 0,
  }) : samples = samples ?? <int>[];

  final String ip;
  final CdnFamily family;

  /// The server name this edge passed with (the first pass's).
  String sni;

  /// Latencies (ms) of the passing probes.
  final List<int> samples;
  int attempts;

  int get passes => samples.length;

  /// Usable = confirmed: at least two passes and ≥ 2/3 of the attempts.
  bool get usable => passes >= 2 && passes * 3 >= attempts * 2;

  /// One pass so far — waiting for its stability retest.
  bool get pending => passes >= 1 && !usable;

  int get latencyMs {
    if (samples.isEmpty) return 1 << 30;
    final s = [...samples]..sort();
    return s[s.length ~/ 2];
  }

  CdnEdgeQuality get quality => latencyMs < 350
      ? CdnEdgeQuality.excellent
      : (latencyMs < 800 ? CdnEdgeQuality.good : CdnEdgeQuality.fair);

  /// The ranking order: usable first, then fewer failures, then latency.
  static int compare(CdnEdgeResult a, CdnEdgeResult b) {
    if (a.usable != b.usable) return a.usable ? -1 : 1;
    final fa = a.attempts - a.passes, fb = b.attempts - b.passes;
    if (fa != fb) return fa.compareTo(fb);
    final la = a.latencyMs, lb = b.latencyMs;
    if (la != lb) return la.compareTo(lb);
    return a.ip.compareTo(b.ip);
  }

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'f': family.name,
        'sni': sni,
        'ms': samples,
        'n': attempts,
      };

  static CdnEdgeResult? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final ip = raw['ip'], f = raw['f'], sni = raw['sni'], ms = raw['ms'];
    if (ip is! String || f is! String || sni is! String || ms is! List) {
      return null;
    }
    CdnFamily? fam;
    for (final v in CdnFamily.values) {
      if (v.name == f) fam = v;
    }
    if (fam == null) return null;
    final n = raw['n'];
    final samples = ms.whereType<int>().toList();
    return CdnEdgeResult(
      ip: ip,
      family: fam,
      sni: sni,
      samples: samples,
      attempts: n is int && n >= samples.length ? n : samples.length,
    );
  }
}

/// The values an apply replaced (what undo restores).
class CdnSettingsSnapshot {
  const CdnSettingsSnapshot({
    required this.fronting,
    required this.ips,
    required this.sni,
    required this.sets,
  });

  factory CdnSettingsSnapshot.of(CoreSettings c) => CdnSettingsSnapshot(
        fronting: c.psiphonFronting,
        ips: c.cdnIps,
        sni: c.cdnSni,
        sets: c.cdnSets,
      );

  final PsiphonFronting fronting;
  final String ips;
  final String sni;
  final String sets;

  void restoreInto(CoreSettings c) {
    c.psiphonFronting = fronting;
    c.cdnIps = ips;
    c.cdnSni = sni;
    c.cdnSets = sets;
  }

  Map<String, dynamic> toJson() =>
      {'fronting': fronting.name, 'ips': ips, 'sni': sni, 'sets': sets};

  static CdnSettingsSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    PsiphonFronting? f;
    for (final v in PsiphonFronting.values) {
      if (v.name == raw['fronting']) f = v;
    }
    final ips = raw['ips'], sni = raw['sni'], sets = raw['sets'];
    if (f == null || ips is! String || sni is! String || sets is! String) {
      return null;
    }
    return CdnSettingsSnapshot(fronting: f, ips: ips, sni: sni, sets: sets);
  }
}

/// What one tap on «Use these» writes.
class CdnApplyPlan {
  const CdnApplyPlan({
    required this.ips,
    required this.sni,
    required this.sets,
    required this.count,
  });
  final String ips;
  final String sni;
  final String sets;
  final int count;

  /// True when [c] already carries exactly this plan.
  bool appliedIn(CoreSettings c) =>
      c.psiphonFronting == PsiphonFronting.cdn &&
      c.cdnIps.trim() == ips &&
      c.cdnSni.trim() == sni &&
      c.cdnSets.trim() == sets;
}

/// How many CDN edges the CDN-only mode runs on now (0 = not in CDN mode
/// or no addresses of one's own) — the Psiphon page's scanner row summary.
int cdnEdgesInUse(CoreSettings c) => c.psiphonFronting == PsiphonFronting.cdn
    ? c.cdnIps.split(RegExp(r'[\s,;]+')).where((p) => p.trim().isNotEmpty).length
    : 0;

const int kCdnApplyMaxEdges = 10;
const int kCdnApplyMaxSnis = 3;

/// The plan for the usable edges of [ranked] (already in rank order), or
/// null when none is usable.
CdnApplyPlan? planCdnApply(
  List<CdnEdgeResult> ranked, {
  int maxEdges = kCdnApplyMaxEdges,
}) {
  final use = ranked.where((r) => r.usable).take(maxEdges).toList();
  if (use.isEmpty) return null;
  final snis = <String>[];
  final fams = <CdnFamily>[];
  for (final r in use) {
    if (!snis.contains(r.sni) && snis.length < kCdnApplyMaxSnis) {
      snis.add(r.sni);
    }
    if (!fams.contains(r.family)) fams.add(r.family);
  }
  // A family whose own name did not make the cut still needs one: bunny's
  // certificate only covers its own names.
  for (final f in fams) {
    if (!use.any((r) => r.family == f && snis.contains(r.sni))) {
      final own = use.firstWhere((r) => r.family == f).sni;
      if (snis.length >= kCdnApplyMaxSnis) snis.removeLast();
      snis.add(own);
    }
  }
  return CdnApplyPlan(
    ips: use.map((r) => r.ip).join(','),
    sni: snis.join(','),
    sets: [for (final f in fams) ...cdnSpecOf(f).coreSets].join(','),
    count: use.length,
  );
}

/// Writes [plan] into [c]; returns the values it replaced.
CdnSettingsSnapshot applyCdnPlan(CoreSettings c, CdnApplyPlan plan) {
  final before = CdnSettingsSnapshot.of(c);
  c.psiphonFronting = PsiphonFronting.cdn;
  c.cdnIps = plan.ips;
  c.cdnSni = plan.sni;
  c.cdnSets = plan.sets;
  return before;
}

/// The last scan as saved (reopening the page shows it).
class CdnScanRecord {
  const CdnScanRecord({
    required this.at,
    required this.tested,
    required this.results,
    this.previous,
  });

  final DateTime at;
  final int tested;
  final List<CdnEdgeResult> results;

  /// The settings the last apply replaced (null = never applied).
  final CdnSettingsSnapshot? previous;

  CdnScanRecord copyWith({CdnSettingsSnapshot? previous, bool clearPrevious = false}) =>
      CdnScanRecord(
        at: at,
        tested: tested,
        results: results,
        previous: clearPrevious ? null : (previous ?? this.previous),
      );

  String encode() => jsonEncode({
        'v': 1,
        'at': at.toUtc().toIso8601String(),
        'tested': tested,
        'results': [for (final r in results) r.toJson()],
        if (previous != null) 'previous': previous!.toJson(),
      });

  static CdnScanRecord? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map || m['v'] != 1) return null;
      final at = DateTime.tryParse('${m['at']}');
      final tested = m['tested'];
      final list = m['results'];
      if (at == null || tested is! int || list is! List) return null;
      return CdnScanRecord(
        at: at,
        tested: tested,
        results: [
          for (final r in list) ?CdnEdgeResult.fromJson(r),
        ],
        previous: CdnSettingsSnapshot.fromJson(m['previous']),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Where the last scan lives (a seam: tests keep it in memory).
abstract class CdnScanPersistence {
  Future<String?> read();
  Future<void> write(String value);
}

class MemoryCdnScanPersistence implements CdnScanPersistence {
  MemoryCdnScanPersistence([this.value]);
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
}

class PrefsCdnScanPersistence implements CdnScanPersistence {
  const PrefsCdnScanPersistence();
  static const String key = 'psiphon_cdn_scan_v1';
  @override
  Future<String?> read() async {
    try {
      return (await SharedPreferences.getInstance()).getString(key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String v) async {
    try {
      await (await SharedPreferences.getInstance()).setString(key, v);
    } catch (_) {}
  }
}
