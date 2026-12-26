/// Core-log access (v4.21 — owner device-test round 3: «چطوره اون بخش متن
/// خطا لاگ کل هسته هارو هم بده تا بهتر بتونیم دیباگ کنیم»).
///
/// The Kotlin layer redirects the PROCESS stderr (fd 1 + fd 2) into
/// `filesDir/logs/core-log.txt` at activity start — the embedded Rust core
/// (aether) and the zeptun JNI both log to stderr, so their full startup
/// and error lines land in that ONE file. This reader tails it through the
/// `aethone/engine` MethodChannel:
///  * `readCoreLog`  → the LAST [tailBytes] of the file (plus its size);
///  * `clearCoreLog` → truncates it.
///
/// On a platform without the bridge (tests/desktop) both calls fail
/// honestly and the page shows the empty state — never a fabricated log.
library;

import 'dart:async';

import 'package:flutter/services.dart';

class CoreLogSnapshot {
  const CoreLogSnapshot({
    required this.text,
    required this.totalBytes,
    this.capture,
    this.egress,
  });

  /// The tailed text (may be empty), redacted ([CoreLogReader.redact]).
  final String text;

  /// The full size of the capture files on disk.
  final int totalBytes;

  /// The native capture switch as the platform reports it (null = an older
  /// native half that does not report it).
  final bool? capture;

  /// The last Psiphon egress-region line, kept in memory by the native
  /// reader even with capture off (null/empty = none seen).
  final String? egress;

  bool get isEmpty => text.trim().isEmpty;
}

/// Core-log capture policy (owner decision 2026-12-19, docs/core-logs.md):
/// default OFF; ON = redacted lines, 1 MiB per file, one rotation (≤ 2 MiB),
/// wiped at every app start; Lantern/Radiance side logs ≤ 6 MiB and 7 days;
/// the Linux helper log ≤ 1 MiB.
abstract final class CoreLogPolicy {
  static const int fileMaxBytes = 1 << 20;
  static const int captureMaxBytes = 2 << 20;
  static const int sideLogMaxBytes = 6 << 20;
  static const int helperLogMaxBytes = 1 << 20;
  static const int aggregateMaxBytes = captureMaxBytes + sideLogMaxBytes + helperLogMaxBytes;
  static const Duration maxAge = Duration(days: 7);
}

class CoreLogReader {
  CoreLogReader({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('aethone/engine');

  final MethodChannel _channel;

  static final List<(RegExp, String Function(Match))> _rules = [
    (
      RegExp(r'([a-zA-Z][a-zA-Z0-9+.-]*://)[^\s/@:]+:[^\s/@]*@'),
      (m) => '${m[1]}***@',
    ),
    (
      RegExp(r'(Socks5ProxyPassword|Socks5ProxyUsername)\s+\S+',
          caseSensitive: false),
      (m) => '${m[1]} ***',
    ),
    (
      RegExp(
        r'''\b(password|passwd|token|secret|api[_-]?key|private[_-]?key|license|auth)(["']?\s*[=:]\s*["']?)[^\s"',;&]+''',
        caseSensitive: false,
      ),
      (m) => '${m[1]}${m[2]}***',
    ),
    (
      RegExp(r'\bBearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
      (_) => 'Bearer ***',
    ),
    (
      RegExp(
        r'-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)',
      ),
      (_) => '[private key redacted]',
    ),
  ];

  /// Removes credentials from captured text (the native writers apply the
  /// same table; vectors: test/fixtures/core_log_redaction_vectors.tsv).
  static String redact(String text) {
    var s = text;
    for (final (re, rep) in _rules) {
      s = s.replaceAllMapped(re, rep);
    }
    return s;
  }

  /// Turns the native capture on/off (no tunnel or core restart). Returns
  /// the state the platform reports, or null without a bridge.
  Future<bool?> setCapture(bool enabled) async {
    try {
      return await _channel.invokeMethod<bool>(
        'setCoreLogCapture',
        {'enabled': enabled},
      );
    } catch (_) {
      return null;
    }
  }

  /// Reads the last [tailBytes] bytes of the captured core log.
  Future<CoreLogSnapshot> read({int tailBytes = 64 * 1024}) async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'readCoreLog',
        {'tail': tailBytes},
      );
      if (raw == null) return const CoreLogSnapshot(text: '', totalBytes: 0);
      final egress = raw['egress'] as String?;
      return CoreLogSnapshot(
        text: redact(raw['text'] as String? ?? ''),
        totalBytes: (raw['totalBytes'] as num?)?.toInt() ?? 0,
        capture: raw['capture'] as bool?,
        egress: egress == null || egress.isEmpty ? null : egress,
      );
    } on PlatformException {
      return const CoreLogSnapshot(text: '', totalBytes: 0);
    } on MissingPluginException {
      return const CoreLogSnapshot(text: '', totalBytes: 0);
    } catch (_) {
      // v4.22: newer test bindings surface an unmocked channel as
      // FlutterError, not MissingPluginException — any failure shape is
      // the honest empty snapshot, never a fabricated log.
      return const CoreLogSnapshot(text: '', totalBytes: 0);
    }
  }

  /// Truncates the capture file.
  Future<void> clear() async {
    try {
      await _channel.invokeMethod<void>('clearCoreLog');
    } on PlatformException {
      // nothing to clear / no bridge
    } on MissingPluginException {
      // tests/desktop
    } catch (_) {
      // v4.22: same as read() — newer bindings throw FlutterError.
    }
  }
}
