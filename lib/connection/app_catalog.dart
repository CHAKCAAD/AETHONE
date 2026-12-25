/// Owner round 25 (item 9) — the per-app tunnel picker's app list + icons,
/// fetched from Android's PackageManager over the `aethone/engine`
/// channel ([AppCatalogChannel] — faked in tests).
///
///  * the LIST loads first (labels + packages, one call);
///  * icons load LAZILY: each row asks for its icon when it is built, the
///    asks are coalesced into BATCHES (≤ [batchSize] packages per
///    `appIcons` call, run one batch at a time) and every answer — hit or
///    miss — is cached in memory, so scrolling back or reopening the page
///    never re-asks;
///  * rendering happens natively on a background executor (AppCatalog.kt);
///  * an old host without `appIcons` falls back to the single `appIcon`.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_tunnel.dart';

/// The platform seam.
abstract class AppCatalogChannel {
  Future<List<InstalledApp>> installedApps();

  /// package → PNG bytes for the packages that have an icon.
  Future<Map<String, Uint8List>> appIcons(List<String> packages, int sizePx);
}

/// S3.10 (item 6) — a channel that can show the system «Open» dialog for a
/// program (Windows). Null when cancelled.
abstract class ExecutablePicker {
  Future<InstalledApp?> pickExecutable();
}

class MethodChannelAppCatalog implements AppCatalogChannel, ExecutablePicker {
  MethodChannelAppCatalog([this._channel = const MethodChannel('aethone/engine')]);

  final MethodChannel _channel;

  @override
  Future<List<InstalledApp>> installedApps() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('installedApps');
      return (raw ?? const [])
          .whereType<Map<Object?, Object?>>()
          .map(InstalledApp.fromMap)
          .where((a) => a.packageName.isNotEmpty)
          .toList(growable: false);
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<InstalledApp?> pickExecutable() async {
    try {
      final m = await _channel.invokeMethod<Map<Object?, Object?>>('pickExecutable');
      if (m == null) return null;
      final a = InstalledApp.fromMap(m);
      if (a.packageName.isEmpty) return null;
      return InstalledApp(
        packageName: a.packageName,
        label: a.label.isEmpty ? AppCatalog.fileLabel(a.packageName) : a.label,
        isCustom: true,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  bool _batchUnsupported = false;

  @override
  Future<Map<String, Uint8List>> appIcons(List<String> packages, int sizePx) async {
    if (!_batchUnsupported) {
      try {
        final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
          'appIcons',
          {'packages': packages, 'size': sizePx},
        );
        final out = <String, Uint8List>{};
        raw?.forEach((k, v) {
          if (k is String && v is Uint8List && v.isNotEmpty) out[k] = v;
        });
        return out;
      } on MissingPluginException {
        return const {};
      } on PlatformException catch (e) {
        if (e.code != 'notImplemented') return const {};
        _batchUnsupported = true;
      }
    }
    // Older host: one call per package.
    final out = <String, Uint8List>{};
    for (final p in packages) {
      try {
        final b = await _channel.invokeMethod<Uint8List>('appIcon', {'package': p});
        if (b != null && b.isNotEmpty) out[p] = b;
      } on PlatformException {
        // skip
      } on MissingPluginException {
        return out;
      }
    }
    return out;
  }
}

class AppCatalog {
  AppCatalog({
    AppCatalogChannel? channel,
    this.batchSize = 24,
    this.iconPx = 96,
    this.batchDelay = const Duration(milliseconds: 16),
  }) : channel = channel ?? MethodChannelAppCatalog();

  /// The app-wide instance (its cache survives page re-opens).
  static AppCatalog instance = AppCatalog();

  final AppCatalogChannel channel;
  final int batchSize;
  final int iconPx;

  /// How long asks are collected before a batch is sent (one frame).
  final Duration batchDelay;

  Future<List<InstalledApp>>? _apps;

  /// Resolved icons (null = asked, none exists).
  final Map<String, Uint8List?> _icons = {};
  final Map<String, Completer<Uint8List?>> _pending = {};
  final List<String> _queue = [];
  Timer? _flushTimer;
  bool _pumping = false;

  /// Calls made to the channel (tests assert batching).
  @visibleForTesting
  int iconCalls = 0;

  /// The launchable apps (cached after the first successful, non-empty
  /// answer; a failure or empty answer is retried on the next ask).
  /// S3.10 (item 6): the user's own «Add app…» programs are merged in
  /// (marked [InstalledApp.isCustom]; a scanned entry for the same path
  /// wins, so nothing is listed twice).
  Future<List<InstalledApp>> apps() {
    final f = _apps ??= channel.installedApps();
    return f.then((list) async {
      if (list.isEmpty) _apps = null;
      // added programs exist only where they can be picked (Windows)
      if (!canPickExecutable) return list;
      return mergeCustom(list, await customApps());
    }, onError: (Object e) {
      _apps = null;
      throw e;
    });
  }

  // ---- S3.10 (item 6) — «Add app…» ----------------------------------------

  /// SharedPreferences key of the user's added programs (JSON list).
  static const String customPrefsKey = 'custom_apps_v1';

  /// True where a program can be picked from disk (Windows). Test seam:
  /// [debugCanPick].
  static bool get canPickExecutable =>
      debugCanPick ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows);
  @visibleForTesting
  static bool? debugCanPick;

  /// The display name of a path with no FileDescription: «Foo» of
  /// `C:\Tools\Foo.exe`.
  static String fileLabel(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    return name.toLowerCase().endsWith('.exe') ? name.substring(0, name.length - 4) : name;
  }

  static String _key(String pkg) => pkg.toLowerCase().replaceAll('/', '\\');

  /// [scanned] plus every [custom] program the scan did not list.
  static List<InstalledApp> mergeCustom(List<InstalledApp> scanned, List<InstalledApp> custom) {
    if (custom.isEmpty) return scanned;
    final seen = {for (final a in scanned) _key(a.packageName)};
    return [
      ...scanned,
      for (final c in custom)
        if (seen.add(_key(c.packageName))) c,
    ];
  }

  /// The user's added programs (persisted).
  Future<List<InstalledApp>> customApps() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(customPrefsKey);
      if (raw == null || raw.isEmpty) return const [];
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [
        for (final e in list)
          if (e is Map && e['package'] is String && (e['package'] as String).isNotEmpty)
            InstalledApp(
              packageName: e['package'] as String,
              label: (e['label'] as String?)?.isNotEmpty == true
                  ? e['label'] as String
                  : fileLabel(e['package'] as String),
              isCustom: true,
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveCustom(List<InstalledApp> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      customPrefsKey,
      jsonEncode([
        for (final a in list) {'package': a.packageName, 'label': a.label},
      ]),
    );
  }

  /// Adds [app] to the user's programs (a path already there is kept once).
  Future<void> addCustom(InstalledApp app) async {
    final list = [...await customApps()];
    if (list.any((a) => _key(a.packageName) == _key(app.packageName))) return;
    list.add(InstalledApp(packageName: app.packageName, label: app.label, isCustom: true));
    await _saveCustom(list);
  }

  /// Removes an added program (a scanned app is never affected).
  Future<void> removeCustom(String pkg) async {
    final list = [...await customApps()]..removeWhere((a) => _key(a.packageName) == _key(pkg));
    await _saveCustom(list);
  }

  /// «Add app…»: the picker, then the program is remembered. Null when
  /// cancelled.
  Future<InstalledApp?> pickAndAdd() async {
    final ch = channel;
    if (ch is! ExecutablePicker) return null;
    final picked = await (ch as ExecutablePicker).pickExecutable();
    if (picked == null) return null;
    await addCustom(picked);
    return InstalledApp(packageName: picked.packageName, label: picked.label, isCustom: true);
  }

  /// A cached icon synchronously (null when unknown or none).
  Uint8List? cachedIcon(String pkg) => _icons[pkg];
  bool hasResolved(String pkg) => _icons.containsKey(pkg);

  /// The icon for [pkg], batched with every other ask of this frame.
  Future<Uint8List?> icon(String pkg) {
    if (_icons.containsKey(pkg)) return SynchronousFuture(_icons[pkg]);
    final existing = _pending[pkg];
    if (existing != null) return existing.future;
    final c = Completer<Uint8List?>();
    _pending[pkg] = c;
    _queue.add(pkg);
    _flushTimer ??= Timer(batchDelay, _pump);
    return c.future;
  }

  Future<void> _pump() async {
    _flushTimer = null;
    if (_pumping) return;
    _pumping = true;
    try {
      while (_queue.isNotEmpty) {
        final n = _queue.length < batchSize ? _queue.length : batchSize;
        final batch = _queue.sublist(0, n);
        _queue.removeRange(0, n);
        Map<String, Uint8List> got;
        try {
          iconCalls++;
          got = await channel.appIcons(batch, iconPx);
        } catch (_) {
          got = const {};
        }
        for (final p in batch) {
          final bytes = got[p];
          _icons[p] = bytes;
          _pending.remove(p)?.complete(bytes);
        }
      }
    } finally {
      _pumping = false;
    }
  }

  /// Drops every cached answer (tests).
  @visibleForTesting
  void clear() {
    _apps = null;
    _icons.clear();
  }
}
