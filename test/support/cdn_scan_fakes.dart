// Psiphon CDN-only scanner — fakes shared by the widget tests and the
// screenshot harness (no network anywhere).
import 'dart:async';
import 'dart:math';

import 'package:aethone/connection/cdn_scan/cdn_edge_catalog.dart';
import 'package:aethone/connection/cdn_scan/cdn_probe.dart';
import 'package:aethone/connection/cdn_scan/cdn_scan_store.dart';
import 'package:aethone/connection/cdn_scan/cdn_scanner.dart';

/// Answers from [rule]; after [hangAfter] probes every further probe hangs
/// until the run aborts it (freezes a run mid-scan for a screenshot).
class ScriptedCdnProber implements CdnEdgeProber {
  ScriptedCdnProber(this.rule, {this.hangAfter, this.step = const Duration(milliseconds: 5)});

  final (CdnProbeOutcome, int) Function(String ip, String sni, CdnFamily f, int n) rule;
  final int? hangAfter;
  final Duration step;
  final Map<String, int> calls = {};
  int total = 0;

  @override
  Future<CdnProbeResult> probe(
    String ip,
    String sni,
    CdnFamilySpec spec, {
    Future<void>? abort,
  }) async {
    total++;
    final n = calls[ip] = (calls[ip] ?? 0) + 1;
    CdnProbeResult cancelled() => CdnProbeResult(
        ip: ip, sni: sni, family: spec.family, outcome: CdnProbeOutcome.cancelled);
    if (hangAfter != null && total > hangAfter!) {
      if (abort == null) return Completer<CdnProbeResult>().future;
      await abort;
      return cancelled();
    }
    final done = Completer<bool>();
    final timer = Timer(step, () {
      if (!done.isCompleted) done.complete(false);
    });
    abort?.then((_) {
      if (!done.isCompleted) done.complete(true);
    });
    if (await done.future) {
      timer.cancel();
      return cancelled();
    }
    final (o, ms) = rule(ip, sni, spec.family, n);
    return CdnProbeResult(
      ip: ip,
      sni: sni,
      family: spec.family,
      outcome: o,
      tlsMs: o == CdnProbeOutcome.ok ? ms ~/ 2 : null,
      totalMs: o == CdnProbeOutcome.ok ? ms : null,
    );
  }
}

/// Edges with an even last octet answer, the latency varies by address.
(CdnProbeOutcome, int) evenEdgesWork(String ip, String sni, CdnFamily f, int n) {
  final last = int.parse(ip.split('.').last);
  if (last.isOdd) return (CdnProbeOutcome.timeout, 0);
  return (CdnProbeOutcome.ok, 140 + (last * 7) % 600);
}

CdnScanController fakeCdnScan({
  required CdnEdgeProber prober,
  CdnScanPersistence? persistence,
  bool Function()? allowed,
  int maxProbes = 200,
  int targetUsable = 8,
}) =>
    CdnScanController(
      prober: prober,
      persistence: persistence ?? MemoryCdnScanPersistence(),
      random: Random(11),
      concurrency: 6,
      maxProbes: maxProbes,
      targetUsable: targetUsable,
      allowed: allowed,
    );

/// A saved scan with [n] confirmed edges (and one still confirming).
MemoryCdnScanPersistence savedCdnScan(DateTime at, {int n = 10}) {
  final rows = <CdnEdgeResult>[
    for (var i = 0; i < n; i++)
      CdnEdgeResult(
        ip: i == 3 ? '185.93.1.${40 + i}' : '23.${48 + i}.203.${10 + i * 7}',
        family: i == 3 ? CdnFamily.bunny : CdnFamily.akamai,
        sni: i == 3 ? 'b-cdn.net' : (i.isEven ? 'a248.e.akamai.net' : 'digikala.com'),
        samples: [180 + i * 70, 190 + i * 70, 175 + i * 70],
        attempts: 3,
      ),
  ];
  final rec = CdnScanRecord(at: at, tested: 214, results: rows);
  return MemoryCdnScanPersistence(rec.encode());
}
