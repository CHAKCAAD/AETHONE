/// Shadow Mode v3 — on-device self-test and privacy-safe report
/// (docs/shadow-mode.md §15.6).
///
/// Repeatable checks a tester (or a user asked by support) can run ON THE
/// PHONE OR PC, so the conditions we cannot reproduce in CI (HyperOS
/// background limits, scoped storage, clock changes, Windows profiles) get
/// an honest, comparable answer. Every check is local and read-only except
/// the storage round-trip, which writes and deletes its own scratch file.
///
/// Privacy: the report carries counts, coarse states and route keys only —
/// never a network id (not even hashed), SSID, address, host, bridge,
/// destination or file path.
library;

import 'dart:convert';
import 'dart:io';

import 'shadow_auto_feed.dart';
import 'shadow_history.dart';
import '../iape/network_identity.dart' show NetIdState, NetworkTrust;
import 'shadow_memory.dart';
import 'shadow_model.dart';
import 'shadow_scorer.dart';

enum SelfCheckStatus { pass, warn, fail, skipped }

class SelfCheck {
  const SelfCheck(this.id, this.status, [this.detail = '']);
  final String id;
  final SelfCheckStatus status;

  /// Coarse, privacy-safe detail (counts / states only).
  final String detail;

  @override
  String toString() => '${status.name.padRight(7)} $id${detail.isEmpty ? '' : ' — $detail'}';
}

class ShadowSelfReport {
  const ShadowSelfReport(this.atMs, this.checks, {this.label = ''});
  final int atMs;
  final List<SelfCheck> checks;

  /// Build label (platform / flags), never a device id.
  final String label;

  bool get ok => checks.every((c) => c.status != SelfCheckStatus.fail);
  SelfCheckStatus get worst => checks.any((c) => c.status == SelfCheckStatus.fail)
      ? SelfCheckStatus.fail
      : checks.any((c) => c.status == SelfCheckStatus.warn)
          ? SelfCheckStatus.warn
          : SelfCheckStatus.pass;

  String toText() => [
    'AETHONE Shadow self-test v3 · ${DateTime.fromMillisecondsSinceEpoch(atMs, isUtc: true).toIso8601String()}'
        '${label.isEmpty ? '' : ' · $label'}',
    for (final c in checks) c.toString(),
    'result: ${worst.name}',
  ].join('\n');
}

/// What the self-test reads (a view of the hub, so it is testable).
class ShadowSelfInputs {
  const ShadowSelfInputs({
    required this.enabled,
    required this.autoFeedFlag,
    required this.autoFeedToggle,
    required this.samples,
    required this.memory,
    required this.evidenceFor,
    required this.currentNetworkKey,
    this.bytesEstimate = 0,
    this.roundsRun = 0,
    this.failoverDecisions = const [],
    this.identity,
  });

  /// docs §17 — the tracked network identity (Windows), tier + reason only.
  final NetIdState? identity;
  final bool enabled;
  final bool autoFeedFlag;
  final bool autoFeedToggle;
  final List<ShadowSample> samples;
  final ShadowNetworkMemory memory;

  /// The hub's Auto evidence for a network key (null = nothing fed).
  final ShadowAutoEvidence? Function(String networkKey) evidenceFor;
  final String? currentNetworkKey;
  final int bytesEstimate;
  final int roundsRun;
  final List<Map<String, Object?>> failoverDecisions;
}

abstract final class ShadowSelfTest {
  static Future<ShadowSelfReport> run(
    ShadowSelfInputs i, {
    required int nowMs,
    String? storageDirectory,
    String label = '',
  }) async {
    final checks = <SelfCheck>[];

    // 1. Auto feed gate — Shadow OFF must contribute NOTHING, whatever the
    //    toggle and the build flag say (and for any network key).
    final keys = <String>{
      ?i.currentNetworkKey,
      for (final s in i.samples) s.networkKey,
    };
    final fed = [for (final k in keys) if (i.evidenceFor(k) != null) k];
    if (!i.enabled) {
      checks.add(SelfCheck('auto-feed-gate',
          fed.isEmpty ? SelfCheckStatus.pass : SelfCheckStatus.fail,
          fed.isEmpty ? 'Shadow off → nothing fed' : 'Shadow off but evidence fed'));
    } else {
      final other = fed.where((k) => k != i.currentNetworkKey).length;
      checks.add(SelfCheck(
        'auto-feed-gate',
        other == 0 ? SelfCheckStatus.pass : SelfCheckStatus.fail,
        'flag=${i.autoFeedFlag} toggle=${i.autoFeedToggle} '
            'fed-current=${fed.contains(i.currentNetworkKey)} other-networks=$other',
      ));
    }

    // 1b. docs §17: only a concrete strong identity may ever be fed.
    final unidentified = fed.where((k) => !NetworkTrust.identifiable(k)).length;
    if (unidentified > 0) {
      checks.add(SelfCheck('identity-gate', SelfCheckStatus.fail,
          'evidence fed for $unidentified unidentified network key(s)'));
    }
    final id = i.identity;
    checks.add(id == null
        ? const SelfCheck('network-identity', SelfCheckStatus.skipped,
            'platform id (no tier tracker)')
        : SelfCheck(
            'network-identity',
            SelfCheckStatus.pass,
            'tier=${id.quality.name} settled=${id.settled} reason=${id.reason}',
          ));

    // 2. Clock: samples from the future mean the wall clock jumped back.
    final future = i.samples
        .where((s) => s.atMs - nowMs > ShadowScorer.futureSkew.inMilliseconds)
        .length;
    checks.add(SelfCheck('clock',
        future == 0 ? SelfCheckStatus.pass : SelfCheckStatus.warn,
        future == 0 ? 'no future samples' : '$future future samples (ignored)'));

    // 3. Bounds.
    final nets = i.samples.map((s) => s.networkKey).toSet().length;
    final within = i.samples.length <= ShadowHistory.maxSamples;
    checks.add(SelfCheck('history-bounds',
        within ? SelfCheckStatus.pass : SelfCheckStatus.fail,
        'samples=${i.samples.length}/${ShadowHistory.maxSamples} networks=$nets'));
    final memNets = i.memory.networks;
    checks.add(SelfCheck('memory-bounds',
        memNets <= ShadowNetworkMemory.maxNetworks
            ? SelfCheckStatus.pass
            : SelfCheckStatus.fail,
        'networks=$memNets/${ShadowNetworkMemory.maxNetworks}'));

    // 4. Freshness / evidence on THIS network (counts only).
    if (i.currentNetworkKey == null) {
      checks.add(const SelfCheck('evidence', SelfCheckStatus.skipped,
          'no network identity yet'));
    } else {
      final fresh = i.samples
          .where((s) =>
              s.networkKey == i.currentNetworkKey &&
              s.validity.isValid &&
              ShadowScorer.withinAge(nowMs, s.atMs, ShadowAutoPolicy.maxAge))
          .length;
      final invalid = i.samples.where((s) => !s.validity.isValid).length;
      checks.add(SelfCheck('evidence', SelfCheckStatus.pass,
          'fresh-valid=$fresh invalid-total=$invalid rounds=${i.roundsRun}'));
    }

    // 5. Storage round-trip (scratch file, deleted afterwards).
    if (storageDirectory == null) {
      checks.add(const SelfCheck('storage', SelfCheckStatus.warn,
          'no private directory → memory only'));
    } else {
      final f = File('$storageDirectory${Platform.pathSeparator}selftest.json');
      try {
        Directory(storageDirectory).createSync(recursive: true);
        final probe = jsonEncode({'t': nowMs});
        f.writeAsStringSync(probe, flush: true);
        final back = f.readAsStringSync();
        f.deleteSync();
        checks.add(SelfCheck('storage',
            back == probe ? SelfCheckStatus.pass : SelfCheckStatus.fail,
            back == probe ? 'write/read/delete ok' : 'read-back mismatch'));
      } catch (e) {
        try {
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
        checks.add(SelfCheck('storage', SelfCheckStatus.fail,
            'unavailable (${e.runtimeType})'));
      }
    }

    // 6. Data budget (Shadow's own estimate).
    checks.add(SelfCheck('data', SelfCheckStatus.pass,
        '~${(i.bytesEstimate / 1024).round()} KB this process'));

    // 7. Failover decisions (route keys + reason codes only).
    final d = i.failoverDecisions;
    checks.add(SelfCheck('failover-decisions', SelfCheckStatus.pass,
        d.isEmpty
            ? 'none this session'
            : '${d.length}, last: ${d.last['attribution']} → ${d.last['chosen']}'));

    return ShadowSelfReport(nowMs, checks, label: label);
  }
}
