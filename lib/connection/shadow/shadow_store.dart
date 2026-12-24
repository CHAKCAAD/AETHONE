/// Shadow Mode v2 — storage (docs/shadow-mode.md §14.7).
///
/// v1 kept the whole history as ONE shared_preferences string (~200 KB at
/// its cap). shared_preferences is the app's SETTINGS file: on Windows the
/// durable store rewrites the whole JSON for every setting change, on
/// Android the XML is parsed into memory on every cold start — a 200 KB
/// measurement log made every setting write and every start pay for it.
///
/// v2:
///  * its OWN file, `<filesDir>/shadow/history.json` (filesDir from the
///    existing `paths` platform call — the same private app directory the
///    cores use; no new dependency, no new permission), written atomically
///    (temp file flushed → previous file kept as `.bak` → temp renamed);
///    a corrupt file falls back to `.bak`, then to empty — never guessed;
///  * a COMPACT codec (string tables + positional arrays, seconds): ~30 B
///    per sample instead of ~110 B → ≤ ~50 KB at the 1500-sample cap;
///  * a one-time MIGRATION: the v1 prefs key is read once, re-encoded into
///    the file and then REMOVED from the settings file;
///  * no writable directory (tests, a broken platform call) → memory only
///    (it never falls back to the settings file).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'shadow_history.dart' show ShadowKv;
import 'shadow_model.dart';

/// Compact (de)serialization of the sample list (schema 2).
abstract final class ShadowCodec {
  static const int schema = 2;

  static Map<String, Object?> encode(List<ShadowSample> samples,
      {Object? memory, Object? calibration, int? savedAtMs}) {
    final routes = <String, int>{};
    final nets = <String, int>{};
    final dests = <String, int>{};
    int idx(Map<String, int> t, String k) => t.putIfAbsent(k, () => t.length);
    final base = samples.isEmpty ? 0 : samples.first.atMs ~/ 1000;
    return {
      'v': schema,
      't0': base,
      'K': [for (final k in MeasurementKind.values) k.name],
      'F': [for (final f in FailureClass.values) f.name],
      'V': [for (final r in InvalidReason.values) r.name],
      's': [
        for (final s in samples)
          [
            idx(routes, s.routeKey),
            idx(dests, s.destinationId),
            s.kind.index,
            s.atMs ~/ 1000 - base,
            s.ok ? 1 : 0,
            s.failure.index,
            s.validity.reason?.index ?? -1,
            idx(nets, s.networkKey),
            s.latencyMs,
            s.round,
          ],
      ],
      'r': routes.keys.toList(),
      'n': nets.keys.toList(),
      'd': dests.keys.toList(),
      'm': ?memory,
      // docs §17.9: the calibration window + when the document was written
      // (a calibration older than the history TTL is not restored).
      'c': ?calibration,
      'w': ?(savedAtMs == null ? null : savedAtMs ~/ 1000),
    };
  }

  /// Decodes schema 2 (and the v1 map-per-sample list). Malformed entries
  /// are dropped one by one; an unknown schema yields nothing.
  static ({List<ShadowSample> samples, Object? memory}) decode(Object? doc) {
    final out = <ShadowSample>[];
    if (doc is! Map) return (samples: out, memory: null);
    final v = doc['v'];
    if (v == 1) {
      final list = doc['s'];
      if (list is List) {
        for (final e in list) {
          final s = ShadowSample.fromJson(e);
          if (s != null) out.add(s);
        }
      }
      return (samples: out, memory: null);
    }
    if (v != schema) return (samples: out, memory: null);
    try {
      final r = (doc['r'] as List).cast<String>();
      final n = (doc['n'] as List).cast<String>();
      final d = (doc['d'] as List).cast<String>();
      final kn = (doc['K'] as List).cast<String>();
      final fn = (doc['F'] as List).cast<String>();
      final vn = (doc['V'] as List).cast<String>();
      final base = (doc['t0'] as num).toInt();
      T? byName<T extends Enum>(List<T> values, String name) {
        for (final x in values) {
          if (x.name == name) return x;
        }
        return null;
      }

      for (final e in (doc['s'] as List)) {
        try {
          final a = e as List;
          final kind = byName(MeasurementKind.values, kn[a[2] as int]);
          final fail = byName(FailureClass.values, fn[a[5] as int]);
          final vi = a[6] as int;
          final reason = vi < 0 ? null : byName(InvalidReason.values, vn[vi]);
          if (kind == null || fail == null || (vi >= 0 && reason == null)) {
            continue; // an enum this build does not know: drop, never guess
          }
          out.add(ShadowSample(
            routeKey: r[a[0] as int],
            destinationId: d[a[1] as int],
            kind: kind,
            atMs: (base + (a[3] as num).toInt()) * 1000,
            ok: a[4] == 1,
            failure: fail,
            validity: reason == null
                ? const Validity.valid()
                : Validity.invalid(reason),
            networkKey: n[a[7] as int],
            latencyMs: (a[8] as num?)?.toInt(),
            round: (a[9] as num?)?.toInt(),
          ));
        } catch (_) {
          // one malformed row is dropped
        }
      }
      return (samples: out, memory: doc['m']);
    } catch (_) {
      return (samples: <ShadowSample>[], memory: null);
    }
  }
}

/// The v1 location (a shared_preferences string) — read once for the
/// migration, then removed.
class LegacyPrefsShadowKv implements ShadowKv {
  static const key = 'aethone.shadow.history.v1';
  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(key);
  @override
  Future<void> write(String value) async =>
      (await SharedPreferences.getInstance()).setString(key, value);
  @override
  Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove(key);
}

/// The v2 file store: atomic writes, `.bak` fallback, memory-only when no
/// directory is available, one-time migration from [legacy].
class FileShadowKv implements ShadowKv {
  FileShadowKv({
    required this.directory,
    this.legacy,
    this.fileName = 'history.json',
  });

  /// Resolves the folder (null = no writable location → memory only).
  final Future<String?> Function() directory;
  final ShadowKv? legacy;
  final String fileName;

  File? _file;
  bool _resolved = false;
  String? _memory; // memory-only fallback

  /// The app's private files dir from the existing `paths` call
  /// (Android `filesDir`, Windows runner's data dir) + `/shadow`.
  static Future<String?> platformDirectory() async {
    try {
      final raw = await const MethodChannel('aethone/engine')
          .invokeMethod<Map<Object?, Object?>>('paths')
          .timeout(const Duration(seconds: 2));
      final base = raw?['filesDir'];
      if (base is! String || base.isEmpty) return null;
      return '$base${Platform.pathSeparator}shadow';
    } catch (_) {
      return null;
    }
  }

  Future<File?> _resolve() async {
    if (_resolved) return _file;
    _resolved = true;
    try {
      final dir = await directory();
      if (dir == null) return null;
      final d = Directory(dir);
      if (!d.existsSync()) d.createSync(recursive: true);
      _file = File('${d.path}${Platform.pathSeparator}$fileName');
    } catch (_) {
      _file = null;
    }
    return _file;
  }

  File _sibling(File f, String suffix) => File('${f.path}$suffix');

  /// Whether the last [read] migrated the v1 prefs history.
  bool migrated = false;

  @override
  Future<String?> read() async {
    final f = await _resolve();
    if (f == null) return _memory ?? await _migrate(null);
    // v3 (docs §15.4): a write that failed on disk (full / read-only
    // storage) left the newest history in memory — it wins over the older
    // file for the rest of this process.
    if (_memory != null) return _memory;
    String? good(File x) {
      try {
        if (!x.existsSync()) return null;
        final s = x.readAsStringSync();
        jsonDecode(s); // must parse
        return s;
      } catch (_) {
        return null;
      }
    }

    final cur = good(f);
    if (cur != null) return cur;
    if (f.existsSync()) {
      try {
        f.renameSync(_sibling(f, '.corrupt').path);
      } catch (_) {}
    }
    // v3: a crash BETWEEN the two renames of [write] leaves no main file,
    // the previous one as .bak and the NEWER, fully flushed one as .tmp.
    // v2 returned the older .bak; the complete .tmp is newer. Promote it.
    if (!f.existsSync()) {
      final tmp = _sibling(f, '.tmp');
      final t = good(tmp);
      if (t != null) {
        try {
          tmp.renameSync(f.path);
        } catch (_) {}
        return t;
      }
    }
    final bak = good(_sibling(f, '.bak'));
    if (bak != null) return bak;
    return _migrate(f);
  }

  /// One-time: v1 prefs string → v2 file, then the prefs key is removed.
  Future<String?> _migrate(File? f) async {
    final l = legacy;
    if (l == null) return null;
    String? raw;
    try {
      raw = await l.read();
    } catch (_) {
      return null;
    }
    if (raw == null) return null;
    String? encoded;
    try {
      final dec = ShadowCodec.decode(jsonDecode(raw));
      encoded = jsonEncode(ShadowCodec.encode(dec.samples));
    } catch (_) {
      encoded = null; // corrupt v1 store: dropped, never guessed
    }
    if (encoded != null) await write(encoded);
    try {
      await l.clear();
    } catch (_) {}
    migrated = true;
    return encoded;
  }

  @override
  Future<void> write(String value) async {
    final f = await _resolve();
    if (f == null) {
      _memory = value;
      return;
    }
    try {
      final tmp = _sibling(f, '.tmp');
      tmp.writeAsStringSync(value, flush: true);
      if (f.existsSync()) f.renameSync(_sibling(f, '.bak').path);
      tmp.renameSync(f.path);
    } catch (_) {
      _memory = value;
    }
  }

  @override
  Future<void> clear() async {
    _memory = null;
    final f = await _resolve();
    if (f != null) {
      for (final x in [f, _sibling(f, '.bak'), _sibling(f, '.tmp'),
          _sibling(f, '.corrupt')]) {
        try {
          if (x.existsSync()) x.deleteSync();
        } catch (_) {}
      }
    }
    try {
      await legacy?.clear();
    } catch (_) {}
  }

  /// Bytes on disk (resource reporting / tests).
  Future<int> sizeOnDisk() async {
    final f = await _resolve();
    if (f == null) return _memory?.length ?? 0;
    try {
      return f.existsSync() ? f.lengthSync() : 0;
    } catch (_) {
      return 0;
    }
  }
}
