/// The updater's engine: check (GitHub Releases API, ETag-cached, 24 h
/// auto-check throttle), resumable download, and fail-closed verification
/// (published SHA-256 + GitHub digest cross-check + package name +
/// versionCode + signing certificate == installed signer == pinned).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_meta.dart';
import 'signing_pin.dart';
import 'update_http.dart';
import 'update_models.dart';
import 'update_platform.dart';

/// Every way an update can stop. The UI maps each to a localized message.
enum UpdateFailure {
  network,
  rateLimited,
  github,
  noRelease,
  noApkForDevice,
  noChecksumFile,
  checksumMissingForAsset,
  checksumConflict,
  checksumMismatch,
  githubDigestMismatch,
  sizeMismatch,
  unreadableApk,
  packageMismatch,
  versionNotHigher,
  multipleSigners,
  signerMismatch,
  installedSignerNotPinned,
  storage,
  installFailed,
  unsupported,
}

class UpdateException implements Exception {
  const UpdateException(this.failure, [this.detail = '']);
  final UpdateFailure failure;
  final String detail;
  @override
  String toString() => 'UpdateException(${failure.name}: $detail)';
}

class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

class CancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];
  bool get isCancelled => _cancelled;
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  void onCancel(void Function() l) => _listeners.add(l);
}

/// At most one AUTOMATIC check per [autoCheckInterval]. A last-check time
/// in the future (clock moved back) allows a check, which then re-stamps.
const Duration autoCheckInterval = Duration(hours: 24);

bool shouldAutoCheck({
  required bool enabled,
  required DateTime now,
  DateTime? lastCheck,
}) {
  if (!enabled) return false;
  if (lastCheck == null) return true;
  if (lastCheck.isAfter(now.add(const Duration(minutes: 5)))) return true;
  return now.difference(lastCheck) >= autoCheckInterval;
}

/// Max APK size accepted (a sanity bound; 1.0.5 APKs are ~70 MB).
const int maxApkBytes = 400 * 1024 * 1024;

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.installed,
    required this.installedVersion,
    required this.release,
    required this.updateAvailable,
    required this.apkAsset,
    required this.fromCache,
  });

  final InstalledAppInfo installed;
  final SemVer installedVersion;
  final ReleaseInfo? release;
  final bool updateAvailable;

  /// The APK for this device's ABI (null on desktop / none published).
  final ReleaseAsset? apkAsset;
  final bool fromCache;
}

abstract final class UpdatePrefKeys {
  static const autoCheck = 'updater.autoCheck';
  static const lastCheckMs = 'updater.lastCheckMs';
  static const etag = 'updater.etag';
  static const releaseJson = 'updater.releaseJson';
}

class UpdateService {
  UpdateService({
    UpdateHttp? http,
    UpdaterPlatform? platform,
    Future<SharedPreferences>? prefs,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
    String pinnedSigner = pinnedReleaseSignerSha256,
  }) : _http = http ?? IoUpdateHttp(),
       _platform = platform ?? UpdaterPlatform.instance,
       _prefs = prefs ?? SharedPreferences.getInstance(),
       _clock = clock ?? DateTime.now,
       _sleep = sleep ?? ((d) => Future<void>.delayed(d)),
       _pinned = normalizeCertDigest(pinnedSigner);

  final UpdateHttp _http;
  final UpdaterPlatform _platform;
  final Future<SharedPreferences> _prefs;
  final DateTime Function() _clock;
  final Future<void> Function(Duration) _sleep;
  final String _pinned;

  UpdaterPlatform get platform => _platform;

  Map<String, String> get _apiHeaders => {
    'accept': 'application/vnd.github+json',
    'x-github-api-version': '2022-11-28',
    'user-agent': 'AETHONE-Updater/$appVersion',
  };

  // ---------------------------------------------------------------- prefs

  Future<bool> autoCheckEnabled() async =>
      (await _prefs).getBool(UpdatePrefKeys.autoCheck) ?? true;

  Future<void> setAutoCheckEnabled(bool v) async =>
      (await _prefs).setBool(UpdatePrefKeys.autoCheck, v);

  Future<DateTime?> lastCheck() async {
    final ms = (await _prefs).getInt(UpdatePrefKeys.lastCheckMs);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<bool> autoCheckDue() async => shouldAutoCheck(
    enabled: await autoCheckEnabled(),
    now: _clock(),
    lastCheck: await lastCheck(),
  );

  // ---------------------------------------------------------------- check

  Future<SemVer> installedVersion(InstalledAppInfo info) async {
    final base = SemVer.tryParse(info.versionName) ??
        SemVer.tryParse(appVersion)!;
    return SemVer(base.major, base.minor, base.patch, build: info.versionCode);
  }

  /// Queries releases/latest (stable only). Uses If-None-Match with the
  /// cached ETag: a 304 costs no rate limit and re-uses the cached JSON.
  Future<UpdateCheckResult> check() async {
    final info = await _platform.installedInfo();
    final installed = await installedVersion(info);
    final prefs = await _prefs;
    await prefs.setInt(
      UpdatePrefKeys.lastCheckMs,
      _clock().millisecondsSinceEpoch,
    );
    final cachedJson = prefs.getString(UpdatePrefKeys.releaseJson);
    final etag = prefs.getString(UpdatePrefKeys.etag);
    final headers = Map.of(_apiHeaders);
    if (cachedJson != null && etag != null) headers['if-none-match'] = etag;

    UpdateHttpResponse res;
    try {
      res = await _http.get(Uri.parse(updaterLatestApi), headers: headers);
    } on TimeoutException catch (e) {
      throw UpdateException(UpdateFailure.network, '$e');
    } on SocketException catch (e) {
      throw UpdateException(UpdateFailure.network, e.message);
    } on HandshakeException catch (e) {
      throw UpdateException(UpdateFailure.network, e.message);
    } on HttpException catch (e) {
      throw UpdateException(UpdateFailure.network, e.message);
    }

    String jsonText;
    var fromCache = false;
    switch (res.statusCode) {
      case 200:
        try {
          jsonText = utf8.decode(await res.readAll(maxBytes: 2 << 20));
        } on Object catch (e) {
          throw UpdateException(UpdateFailure.network, '$e');
        }
        final newTag = res.headers['etag'];
        if (newTag != null && jsonText.length < 512 * 1024) {
          await prefs.setString(UpdatePrefKeys.etag, newTag);
          await prefs.setString(UpdatePrefKeys.releaseJson, jsonText);
        } else {
          await prefs.remove(UpdatePrefKeys.etag);
          await prefs.remove(UpdatePrefKeys.releaseJson);
        }
      case 304 when cachedJson != null:
        await res.body.drain<void>().catchError((_) {});
        jsonText = cachedJson;
        fromCache = true;
      case 404:
        await res.body.drain<void>().catchError((_) {});
        throw const UpdateException(UpdateFailure.noRelease);
      case 403 || 429
          when res.statusCode == 429 ||
              res.headers['x-ratelimit-remaining'] == '0':
        await res.body.drain<void>().catchError((_) {});
        throw UpdateException(
          UpdateFailure.rateLimited,
          res.headers['x-ratelimit-reset'] ?? '',
        );
      default:
        await res.body.drain<void>().catchError((_) {});
        throw UpdateException(UpdateFailure.github, 'HTTP ${res.statusCode}');
    }

    final ReleaseInfo release;
    try {
      release = ReleaseInfo.fromJson(jsonDecode(jsonText));
    } on FormatException catch (e) {
      await prefs.remove(UpdatePrefKeys.etag);
      await prefs.remove(UpdatePrefKeys.releaseJson);
      throw UpdateException(UpdateFailure.github, e.message);
    }
    if (!release.isStable) {
      // /latest never returns drafts/prereleases; guard anyway.
      return UpdateCheckResult(
        installed: info,
        installedVersion: installed,
        release: null,
        updateAvailable: false,
        apkAsset: null,
        fromCache: fromCache,
      );
    }
    final available = isNewerVersion(release.version!, installed);
    final apk = _platform.supportsInstall
        ? selectApkAsset(release, info.supportedAbis)
        : null;
    return UpdateCheckResult(
      installed: info,
      installedVersion: installed,
      release: release,
      updateAvailable: available,
      apkAsset: apk,
      fromCache: fromCache,
    );
  }

  // ------------------------------------------------------------ checksums

  /// Downloads every SHA256SUMS* asset and returns the expected hash of
  /// [asset]. Fails closed: no checksum file, no entry for the APK, or
  /// conflicting entries all throw — BEFORE the APK is downloaded.
  Future<String> expectedSha256(ReleaseInfo release, ReleaseAsset asset) async {
    final files = release.checksumAssets;
    if (files.isEmpty) {
      throw const UpdateException(UpdateFailure.noChecksumFile);
    }
    final parsed = <Map<String, String>>[];
    for (final f in files) {
      if (f.size > 256 * 1024) continue;
      final uri = Uri.tryParse(f.downloadUrl);
      if (uri == null) continue;
      final text = await _fetchSmallText(uri);
      try {
        parsed.add(parseChecksums(text));
      } on FormatException catch (e) {
        throw UpdateException(UpdateFailure.checksumConflict, e.message);
      }
    }
    Map<String, String> all;
    try {
      all = mergeChecksums(parsed);
    } on FormatException catch (e) {
      throw UpdateException(UpdateFailure.checksumConflict, e.message);
    }
    final hex = all[asset.name];
    if (hex == null) {
      throw UpdateException(UpdateFailure.checksumMissingForAsset, asset.name);
    }
    if (asset.githubSha256 != null && asset.githubSha256 != hex) {
      throw UpdateException(UpdateFailure.githubDigestMismatch, asset.name);
    }
    return hex;
  }

  Future<String> _fetchSmallText(Uri uri) async {
    Object? last;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final res = await _http.get(
          uri,
          headers: {'user-agent': 'AETHONE-Updater/$appVersion'},
        );
        if (res.statusCode == 200) {
          return utf8.decode(
            await res.readAll(maxBytes: 256 * 1024),
            allowMalformed: true,
          );
        }
        await res.body.drain<void>().catchError((_) {});
        last = 'HTTP ${res.statusCode}';
        if (res.statusCode == 404) break;
      } on Object catch (e) {
        if (e is UpdateException) rethrow;
        last = e;
      }
      await _sleep(Duration(seconds: 1 << attempt));
    }
    throw UpdateException(UpdateFailure.network, '$last');
  }

  // ------------------------------------------------------------- download

  /// Downloads [asset] into [dir] with resume: a `<name>.part` file grows
  /// across interruptions (Range requests; a server that ignores Range
  /// restarts cleanly), retries with backoff on network / 5xx / 403 CDN
  /// hiccups, an idle timeout per chunk, and [cancel] keeps the partial
  /// file so the next attempt resumes. Returns the completed file.
  Future<File> download(
    ReleaseAsset asset,
    String dir, {
    required void Function(int received, int total) onProgress,
    CancelToken? cancel,
    int maxAttempts = 5,
    Duration idleTimeout = const Duration(seconds: 30),
  }) async {
    if (asset.size <= 0 || asset.size > maxApkBytes) {
      throw UpdateException(UpdateFailure.sizeMismatch, '${asset.size}');
    }
    if (!RegExp(r'^[A-Za-z0-9._\-]+$').hasMatch(asset.name)) {
      throw const UpdateException(UpdateFailure.github, 'bad asset name');
    }
    final uri = Uri.tryParse(asset.downloadUrl);
    if (uri == null ||
        !asset.downloadUrl.startsWith(
          'https://github.com/$updaterRepoOwner/$updaterRepoName/releases/download/',
        )) {
      throw const UpdateException(UpdateFailure.github, 'unexpected asset url');
    }
    final directory = Directory(dir);
    try {
      await directory.create(recursive: true);
      // Old downloads of other versions are dropped (cache hygiene).
      await for (final e in directory.list()) {
        final base = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (base != asset.name && base != '${asset.name}.part') {
          await e.delete(recursive: true).catchError((_) => e);
        }
      }
    } on FileSystemException catch (e) {
      throw UpdateException(UpdateFailure.storage, e.message);
    }
    final target = File('$dir/${asset.name}');
    final part = File('$dir/${asset.name}.part');
    if (await target.exists()) {
      if (await target.length() == asset.size) {
        onProgress(asset.size, asset.size);
        return target;
      }
      await target.delete();
    }

    Object? lastError;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (cancel?.isCancelled ?? false) throw const DownloadCancelled();
      var have = await part.exists() ? await part.length() : 0;
      if (have > asset.size) {
        await part.delete();
        have = 0;
      }
      if (have == asset.size) {
        await part.rename(target.path);
        onProgress(asset.size, asset.size);
        return target;
      }
      final headers = <String, String>{
        'accept': 'application/octet-stream',
        'user-agent': 'AETHONE-Updater/$appVersion',
        if (have > 0) 'range': 'bytes=$have-',
      };
      UpdateHttpResponse res;
      try {
        res = await _http.get(uri, headers: headers);
      } on Object catch (e) {
        lastError = e;
        await _backoff(attempt, cancel);
        continue;
      }
      var append = false;
      if (res.statusCode == 206) {
        final range = res.headers['content-range'] ?? '';
        final m = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)').firstMatch(range);
        final start = m == null ? -1 : int.parse(m.group(1)!);
        final total = m == null || m.group(3) == '*'
            ? asset.size
            : int.parse(m.group(3)!);
        if (start != have || total != asset.size) {
          await res.body.drain<void>().catchError((_) {});
          await part.delete().catchError((_) => part);
          lastError = 'bad content-range "$range"';
          continue; // restart from zero next attempt
        }
        append = true;
      } else if (res.statusCode == 200) {
        if (res.contentLength >= 0 && res.contentLength != asset.size) {
          await res.body.drain<void>().catchError((_) {});
          throw UpdateException(
            UpdateFailure.sizeMismatch,
            'content-length ${res.contentLength} != ${asset.size}',
          );
        }
        have = 0;
      } else if (res.statusCode == 416) {
        await res.body.drain<void>().catchError((_) {});
        await part.delete().catchError((_) => part);
        lastError = 'HTTP 416';
        continue;
      } else if (res.statusCode == 404 || res.statusCode == 410) {
        await res.body.drain<void>().catchError((_) {});
        throw UpdateException(UpdateFailure.github, 'HTTP ${res.statusCode}');
      } else {
        // 403 (CDN token / rate), 429, 5xx, anything else: retry.
        await res.body.drain<void>().catchError((_) {});
        lastError = 'HTTP ${res.statusCode}';
        await _backoff(attempt, cancel);
        continue;
      }

      IOSink sink;
      try {
        sink = part.openWrite(mode: append ? FileMode.append : FileMode.write);
      } on FileSystemException catch (e) {
        await res.body.drain<void>().catchError((_) {});
        throw UpdateException(UpdateFailure.storage, e.message);
      }
      var received = have;
      onProgress(received, asset.size);
      final done = Completer<void>();
      late StreamSubscription<List<int>> sub;
      cancel?.onCancel(() {
        if (!done.isCompleted) {
          sub.cancel();
          done.completeError(const DownloadCancelled());
        }
      });
      sub = res.body
          .timeout(
            idleTimeout,
            onTimeout: (s) {
              s.addError(TimeoutException('download idle', idleTimeout));
              s.close();
            },
          )
          .listen(
            (chunk) {
              received += chunk.length;
              if (received > asset.size) {
                sub.cancel();
                if (!done.isCompleted) {
                  done.completeError(
                    const UpdateException(UpdateFailure.sizeMismatch, 'too long'),
                  );
                }
                return;
              }
              sink.add(chunk);
              onProgress(received, asset.size);
            },
            onError: (Object e) {
              sub.cancel();
              if (!done.isCompleted) done.completeError(e);
            },
            onDone: () {
              if (!done.isCompleted) done.complete();
            },
            cancelOnError: true,
          );
      try {
        await done.future;
        await sink.flush();
        await sink.close();
      } on DownloadCancelled {
        await sink.flush().catchError((_) {});
        await sink.close().catchError((_) {});
        rethrow; // the .part stays for the next resume
      } on UpdateException {
        await sink.close().catchError((_) {});
        await part.delete().catchError((_) => part);
        rethrow;
      } on Object catch (e) {
        await sink.flush().catchError((_) {});
        await sink.close().catchError((_) {});
        lastError = e;
        await _backoff(attempt, cancel);
        continue; // resume from what reached the disk
      }
      final len = await part.length();
      if (len == asset.size) {
        await part.rename(target.path);
        return target;
      }
      lastError = 'short body ($len/${asset.size})';
      await _backoff(attempt, cancel);
    }
    throw UpdateException(UpdateFailure.network, '$lastError');
  }

  Future<void> _backoff(int attempt, CancelToken? cancel) async {
    if (cancel?.isCancelled ?? false) throw const DownloadCancelled();
    await _sleep(Duration(seconds: 1 << attempt.clamp(0, 4)));
    if (cancel?.isCancelled ?? false) throw const DownloadCancelled();
  }

  // ------------------------------------------------------------- verify

  /// Fail-closed verification of a downloaded APK. Any mismatch deletes
  /// the file and throws.
  Future<void> verify(
    File apk,
    ReleaseAsset asset, {
    required String expectedSha256,
    required InstalledAppInfo installed,
  }) async {
    Future<Never> fail(UpdateFailure f, [String d = '']) async {
      await apk.delete().catchError((_) => apk);
      throw UpdateException(f, d);
    }

    final len = await apk.length();
    if (len != asset.size) await fail(UpdateFailure.sizeMismatch, '$len');

    final actual = (await _platform.sha256File(apk.path)).toLowerCase();
    if (actual.isEmpty || actual != expectedSha256.toLowerCase()) {
      await fail(UpdateFailure.checksumMismatch);
    }
    if (asset.githubSha256 != null && asset.githubSha256 != actual) {
      await fail(UpdateFailure.githubDigestMismatch);
    }

    final archive = await _platform.inspectApk(apk.path);
    if (archive == null) await fail(UpdateFailure.unreadableApk);
    if (archive.packageName.isEmpty ||
        archive.packageName != installed.packageName) {
      await fail(UpdateFailure.packageMismatch, archive.packageName);
    }
    if (archive.versionCode <= installed.versionCode) {
      await fail(
        UpdateFailure.versionNotHigher,
        '${archive.versionCode} <= ${installed.versionCode}',
      );
    }
    final installedSigners = installed.signers.map(normalizeCertDigest).toSet();
    if (!installedSigners.contains(_pinned) || installedSigners.length != 1) {
      await fail(UpdateFailure.installedSignerNotPinned);
    }
    final apkSigners = archive.signers.map(normalizeCertDigest).toSet();
    if (apkSigners.length > 1) await fail(UpdateFailure.multipleSigners);
    if (apkSigners.length != 1 ||
        apkSigners.single != _pinned ||
        !installedSigners.contains(apkSigners.single)) {
      await fail(UpdateFailure.signerMismatch);
    }
  }

  /// Hands the verified APK to the system installer (user confirms there).
  Future<void> launchInstaller(
    File apk, {
    required String sha256,
    required InstalledAppInfo installed,
  }) async {
    final r = await _platform.launchInstaller(
      apk.path,
      sha256: sha256,
      minVersionCode: installed.versionCode + 1,
    );
    if (r == 'started') return;
    throw UpdateException(UpdateFailure.installFailed, r);
  }
}
