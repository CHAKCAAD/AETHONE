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

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_tunnel.dart';

/// The platform seam.
abstract class AppCatalogChannel {
  Future<List<InstalledApp>> installedApps();

  /// package → PNG bytes for the packages that have an icon.
  Future<Map<String, Uint8List>> appIcons(List<String> packages, int sizePx);
}

class MethodChannelAppCatalog implements AppCatalogChannel {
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
  Future<List<InstalledApp>> apps() {
    final f = _apps ??= channel.installedApps();
    return f.then((list) {
      if (list.isEmpty) _apps = null;
      return list;
    }, onError: (Object e) {
      _apps = null;
      throw e;
    });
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
