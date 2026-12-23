// docs §15.7 — lightweight benchmark harness (LOCAL / CI numbers, not a
// device). Worst-case history: 1500 samples over 24 networks × 12 routes.
// Bounds are loose (10× headroom) so CI noise never flakes them; the printed
// numbers are what the docs quote.
import 'dart:convert';

import 'package:aethone/connection/shadow/shadow_auto_feed.dart';
import 'package:aethone/connection/shadow/shadow_history.dart';
import 'package:aethone/connection/shadow/shadow_model.dart';
import 'package:aethone/connection/shadow/shadow_scorer.dart';
import 'package:aethone/connection/shadow/shadow_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('worst-case history: size and CPU per Auto evidence build', () {
    const now = 20000000000;
    final samples = <ShadowSample>[
      for (var i = 0; i < ShadowHistory.maxSamples; i++)
        ShadowSample(
          routeKey: 'r1:warp:alone:h${i % 12}',
          destinationId: 'd${i % 5}',
          kind: i % 4 == 0
              ? MeasurementKind.wireReachability
              : MeasurementKind.experience,
          atMs: now - (i * 60000) % (3 * 24 * 3600000),
          ok: i % 7 != 0,
          failure: i % 7 != 0 ? FailureClass.none : FailureClass.timeout,
          validity: const Validity.valid(),
          networkKey: 'net${i % 24}',
          latencyMs: i % 7 != 0 ? 50 + i % 300 : null,
          round: i ~/ 6,
        ),
    ];
    final sw = Stopwatch()..start();
    final doc = jsonEncode(ShadowCodec.encode(samples));
    final encMs = sw.elapsedMicroseconds / 1000;
    sw.reset();
    final back = ShadowCodec.decode(jsonDecode(doc)).samples;
    final decMs = sw.elapsedMicroseconds / 1000;
    expect(back.length, samples.length);
    sw.reset();
    const runs = 50;
    for (var r = 0; r < runs; r++) {
      ShadowAutoPolicy.build(
          entries: const [], samples: samples, nowMs: now, networkKey: 'net3');
    }
    final buildMs = sw.elapsedMicroseconds / 1000 / runs;
    sw.reset();
    const sc = ShadowScorer();
    for (var r = 0; r < runs; r++) {
      for (var k = 0; k < 12; k++) {
        sc.score('r1:warp:alone:h$k', samples, nowMs: now, networkKey: 'net3');
      }
    }
    final scoreMs = sw.elapsedMicroseconds / 1000 / runs;
    // ignore: avoid_print
    print('BENCH history.json=${(doc.length / 1024).toStringAsFixed(1)} KB '
        'encode=${encMs.toStringAsFixed(1)} ms decode=${decMs.toStringAsFixed(1)} ms '
        'autoEvidence.build=${buildMs.toStringAsFixed(2)} ms '
        'score(12 routes)=${scoreMs.toStringAsFixed(2)} ms');
    expect(doc.length, lessThan(400 * 1024));
    expect(buildMs, lessThan(100));
    expect(scoreMs, lessThan(200));
  });
}
