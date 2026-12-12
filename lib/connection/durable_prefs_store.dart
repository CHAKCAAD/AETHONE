/// r33 — the DURABLE prefs store (Windows). Owner report: «بعد از بستن و
/// باز کردن دوباره، صفحات معرفی از اول نمایش داده میشه» — the onboarding,
/// the language and every other setting were lost across restarts.
///
/// Root cause (shared_preferences_windows 2.4.1): every single `setX`
/// rewrites the WHOLE `shared_preferences.json` in place
/// (`writeAsStringSync` = truncate + write, never flushed, never atomic),
/// and [SettingsPersistence.save] issues ~25 of them per snapshot. A
/// process that dies inside one of those windows — the app quit / killed
/// from the tray or Task Manager, a Windows shutdown or restart, the
/// installer's Restart-Manager close during an upgrade — leaves an EMPTY
/// or HALF-WRITTEN file. On the next start the plugin's `json.decode`
/// throws, `SharedPreferences.getInstance()` throws on EVERY call, the
/// restore falls back to the built-in defaults (English = the system
/// locale, proxy mode, onboarding not done) and no save can ever succeed
/// again — the install is stuck re-running the onboarding forever.
///
/// This store replaces the plugin's on Windows (same file, so an existing
/// install keeps its settings):
///
///  * WRITE = coalesced + atomic: a change lands in the in-memory map at
///    once and ONE write runs on the next event-loop turn (a 25-key
///    snapshot = one write). The JSON goes to `<file>.tmp` (flushed to
///    disk), the previous good file becomes `<file>.bak`, the temp file is
///    renamed over the real one. A kill at any point leaves a whole file:
///    the old one, the `.bak`, or the new one.
///  * READ = self-healing: an unreadable / truncated / non-map file is
///    moved aside to `<file>.corrupt` and the `.bak` is used; with neither
///    readable the store starts EMPTY instead of throwing — the app
///    restores its fresh-install defaults and every later save works.
///  * [flushNow] writes any pending change synchronously (the quit path
///    calls it before the runner tears the process down).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

class DurablePrefsStore extends SharedPreferencesStorePlatform {
  /// [directory] resolves the folder holding `<fileName>.json` (null = no
  /// writable location: the store then lives in memory only).
  DurablePrefsStore({
    required this.directory,
    this.fileName = 'shared_preferences',
  });

  /// Resolves the folder holding `<fileName>.json`.
  final Future<String?> Function() directory;

  /// The base name — the stock Windows plugin's own default, so the swap
  /// reads the file every earlier build wrote.
  final String fileName;

  static const String _defaultPrefix = 'flutter.';

  Map<String, Object>? _cache;
  Future<Map<String, Object>>? _loading;
  File? _file;
  bool _dirty = false;
  Timer? _flushTimer;

  /// The live store when installed by [installOnWindows] (the quit path
  /// flushes through it).
  static DurablePrefsStore? _installed;

  /// Installs the durable store as the process's prefs backend on the
  /// Windows runner. Call in main() BEFORE the first
  /// `SharedPreferences.getInstance()`. No-op on every other platform —
  /// Android keeps its own platform SharedPreferences untouched.
  static void installOnWindows() {
    if (kIsWeb || !Platform.isWindows) return;
    final store = DurablePrefsStore(
      // The plugin's own resolver: %APPDATA%\<CompanyName>\<ProductName>
      // from the exe's version resource (com.chakcaad\aethone).
      directory: () => PathProviderWindows().getApplicationSupportPath(),
    );
    SharedPreferencesStorePlatform.instance = store;
    _installed = store;
  }

  /// Writes any pending change of the installed store NOW (synchronous
  /// I/O). Safe to call anywhere; a no-op when nothing is pending or no
  /// durable store is installed.
  static void flushInstalled() => _installed?.flushNow();

  // ---- file plumbing ----

  Future<File?> _resolveFile() async {
    if (_file != null) return _file;
    try {
      final dir = await directory();
      if (dir == null || dir.isEmpty) return null;
      final d = Directory(dir);
      if (!d.existsSync()) d.createSync(recursive: true);
      return _file = File('${d.path}${Platform.pathSeparator}$fileName.json');
    } catch (e) {
      debugPrint('DurablePrefsStore: no storage directory ($e)');
      return null;
    }
  }

  File _sibling(File f, String suffix) => File('${f.path}$suffix');

  /// Decodes [f] into a prefs map; null = missing, empty, unreadable or
  /// not a JSON object.
  static Map<String, Object>? _readMap(File f) {
    try {
      if (!f.existsSync()) return null;
      final raw = f.readAsStringSync();
      if (raw.trim().isEmpty) return null;
      final doc = jsonDecode(raw);
      if (doc is! Map) return null;
      final out = <String, Object>{};
      doc.forEach((k, v) {
        if (k is! String || v == null) return;
        // The stock format: lists decode as List<dynamic>; the legacy
        // SharedPreferences layer expects List<String> for StringList.
        out[k] = v is List ? v.map((e) => '$e').toList() : v as Object;
      });
      return out;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object>> _prefs() {
    final cached = _cache;
    if (cached != null) return Future.value(cached);
    return _loading ??= _load();
  }

  Future<Map<String, Object>> _load() async {
    final f = await _resolveFile();
    Map<String, Object> loaded = <String, Object>{};
    if (f != null) {
      final main = _readMap(f);
      if (main != null) {
        loaded = main;
      } else {
        // The main file is missing or damaged — a kill mid-write in an
        // older build, or between the two renames of ours. Keep a damaged
        // copy for diagnosis, then fall back to the last good snapshot.
        try {
          if (f.existsSync() && f.lengthSync() > 0) {
            f.renameSync(_sibling(f, '.corrupt').path);
            debugPrint('DurablePrefsStore: damaged prefs moved aside');
          }
        } catch (_) {}
        final bak = _readMap(_sibling(f, '.bak'));
        if (bak != null) {
          loaded = bak;
          _dirty = true; // re-materialise the main file from the backup
          _scheduleFlush();
        }
      }
    }
    _cache = loaded;
    _loading = null;
    return loaded;
  }

  void _scheduleFlush() {
    _dirty = true;
    _flushTimer ??= Timer(Duration.zero, flushNow);
  }

  /// Writes the in-memory map to disk now if it changed (atomic: temp file
  /// flushed → current file to `.bak` → temp renamed over the file).
  /// Returns false when the write failed (logged; the change stays in
  /// memory and the next change retries).
  bool flushNow() {
    _flushTimer?.cancel();
    _flushTimer = null;
    final data = _cache;
    final f = _file;
    if (!_dirty || data == null || f == null) return true;
    try {
      final tmp = _sibling(f, '.tmp');
      tmp.writeAsStringSync(jsonEncode(data), flush: true);
      final bak = _sibling(f, '.bak');
      if (f.existsSync()) {
        // Keep the previous good snapshot (rename replaces an old .bak).
        f.renameSync(bak.path);
      }
      tmp.renameSync(f.path);
      _dirty = false;
      return true;
    } catch (e) {
      debugPrint('DurablePrefsStore: write failed ($e)');
      return false;
    }
  }

  /// Test seam: the pending-write state.
  @visibleForTesting
  bool get hasPendingWrite => _dirty;

  // ---- SharedPreferencesStorePlatform ----

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final prefs = await _prefs();
    prefs[key] = value is List ? List<String>.from(value) : value;
    _scheduleFlush();
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    final prefs = await _prefs();
    if (prefs.remove(key) != null) _scheduleFlush();
    return true;
  }

  @override
  Future<bool> clear() => clearWithParameters(
    ClearParameters(filter: PreferencesFilter(prefix: _defaultPrefix)),
  );

  @override
  // ignore: deprecated_member_use
  Future<bool> clearWithPrefix(String prefix) => clearWithParameters(
    ClearParameters(filter: PreferencesFilter(prefix: prefix)),
  );

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) async {
    final prefs = await _prefs();
    final filter = parameters.filter;
    prefs.removeWhere(
      (k, _) =>
          k.startsWith(filter.prefix) &&
          (filter.allowList == null || filter.allowList!.contains(k)),
    );
    _scheduleFlush();
    return true;
  }

  @override
  Future<Map<String, Object>> getAll() => getAllWithParameters(
    GetAllParameters(filter: PreferencesFilter(prefix: _defaultPrefix)),
  );

  @override
  // ignore: deprecated_member_use
  Future<Map<String, Object>> getAllWithPrefix(String prefix) =>
      getAllWithParameters(
        GetAllParameters(filter: PreferencesFilter(prefix: prefix)),
      );

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) async {
    final filter = parameters.filter;
    final out = Map<String, Object>.from(await _prefs());
    out.removeWhere(
      (k, _) =>
          !(k.startsWith(filter.prefix) &&
              (filter.allowList?.contains(k) ?? true)),
    );
    return out;
  }
}
