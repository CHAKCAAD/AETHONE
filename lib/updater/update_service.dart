/// The updater's engine: check (GitHub Releases API, ETag-cached, single
/// flight, success / attempt split with failure backoff), resumable
/// download (strict Range handling, classified retries, free-space check,
/// hash-before-rename) and fail-closed verification (published SHA-256 +
/// GitHub digest cross-check + package name + versionName + versionCode +
/// exactly one signing certificate == installed signer == pinned).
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
import 'update_policy.dart';

export 'update_policy.dart'
    show autoCheckInterval, shouldAutoCheck, backoffForFailures;

/// Every way an update can stop. The UI maps each to a localized message.
enum UpdateFailure {
  network,
  rateLimited,
  github,
  invalidResponse,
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
  versionNameMismatch,
  versionNotHigher,
  multipleSigners,
  signerMismatch,
  installedSignerNotPinned,
  storage,
  insufficientSpace,
  disallowedRedirect,
  assetGone,
  installPermissionMissing,
  permissionSettingsUnavailable,
  installFailed,
  unsupported,
}

class UpdateException implements Exception {
  const UpdateException(this.failure, [this.detail = '', this.retryAt]);
  final UpdateFailure failure;
  final String detail;

  /// When the server said a retry makes sense (Retry-After / rate reset).
  final DateTime? retryAt;

  @override
  String toString() => 'UpdateException(${failure.name}: $detail)';
}

class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

class CancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];
  final Completer<void> _done = Completer<void>();

  bool get isCancelled => _cancelled;

  /// Completes once [cancel] is called (never errors).
  Future<void> get whenCancelled => _done.future;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _done.complete();
    for (final l in List.of(_listeners)) {
      l();
    }
    _listeners.clear();
  }

  void onCancel(void Function() l) {
    if (_cancelled) {
      l();
      return;
    }
    _listeners.add(l);
  }

  void removeListener(void Function() l) => _listeners.remove(l);
}

/// Max APK size accepted (a sanity bound; 1.0.5 APKs are ~70 MB).
const int maxApkBytes = 400 * 1024 * 1024;

/// Max bytes of the releases/latest JSON (1.0.5's is ~12 KB).
const int maxReleaseJsonBytes = 1024 * 1024;

/// Max bytes of one SHA256SUMS* file.
const int maxChecksumFileBytes = 64 * 1024;

/// Free space kept beyond the bytes still to download.
const int freeSpaceMargin = 32 * 1024 * 1024;

/// A server retry hint longer than this stops the download (rate limited)
/// instead of blocking the progress bar.
const Duration maxInlineDownloadWait = Duration(minutes: 2);

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.installed,
    required this.installedVersion,
    required this.release,
    required this.updateAvailable,
    required this.apkAsset,
    required this.fromCache,
    this.noStableRelease = false,
    this.installedSignerPinned = true,
  });

  final InstalledAppInfo installed;
  final SemVer installedVersion;
  final ReleaseInfo? release;
  final bool updateAvailable;

  /// The APK for this device's ABI (null on desktop / none published).
  final ReleaseAsset? apkAsset;
  final bool fromCache;

  /// GitHub answered 404 for releases/latest: no stable release exists.
  final bool noStableRelease;

  /// The INSTALLED app is signed by exactly the pinned key. false (debug
  /// build, old ≤1.0.3 key) → in-place upgrade impossible; reinstall.
  final bool installedSignerPinned;
}

abstract final class UpdatePrefKeys {
  static const autoCheck = 'updater.autoCheck';

  /// Phase 1 key (stamped on every ATTEMPT). Read once as the last
  /// attempt, never as a success, then removed.
  static const legacyLastCheckMs = 'updater.lastCheckMs';
  static const lastAttemptMs = 'updater.lastAttemptMs';
  static const lastSuccessMs = 'updater.lastSuccessMs';
  static const failures = 'updater.failures';
  static const nextRetryMs = 'updater.nextRetryMs';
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

  static const String _ua = 'AETHONE-Updater/$appVersion';

  Map<String, String> get _apiHeaders => {
    'accept': 'application/vnd.github+json',
    'x-github-api-version': '2022-11-28',
    'user-agent': _ua,
  };

  // ---------------------------------------------------------------- prefs

  Future<bool> autoCheckEnabled() async =>
      (await _prefs).getBool(UpdatePrefKeys.autoCheck) ?? true;

  Future<void> setAutoCheckEnabled(bool v) async =>
      (await _prefs).setBool(UpdatePrefKeys.autoCheck, v);

  Future<DateTime?> _time(String key) async {
    final ms = (await _prefs).getInt(key);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// The last check that got a VALID answer (200 + valid JSON, 304 + valid
  /// cache, 404 = no stable release).
  Future<DateTime?> lastSuccessfulCheck() => _time(UpdatePrefKeys.lastSuccessMs);

  /// The last check attempt, successful or not.
  Future<DateTime?> lastCheckAttempt() async =>
      await _time(UpdatePrefKeys.lastAttemptMs) ??
      await _time(UpdatePrefKeys.legacyLastCheckMs);

  /// Compatibility alias (phase 1 API): the last SUCCESSFUL check.
  Future<DateTime?> lastCheck() => lastSuccessfulCheck();

  Future<DateTime?> nextRetryAt() => _time(UpdatePrefKeys.nextRetryMs);

  Future<int> consecutiveFailures() async =>
      (await _prefs).getInt(UpdatePrefKeys.failures) ?? 0;

  Future<bool> autoCheckDue() async => shouldAutoCheck(
    enabled: await autoCheckEnabled(),
    now: _clock(),
    lastSuccess: await lastSuccessfulCheck(),
    nextRetryAt: await nextRetryAt(),
  );

  Future<void> _recordSuccess(SharedPreferences p, DateTime now) async {
    await p.setInt(UpdatePrefKeys.lastSuccessMs, now.millisecondsSinceEpoch);
    await p.remove(UpdatePrefKeys.failures);
    await p.remove(UpdatePrefKeys.nextRetryMs);
  }

  Future<void> _recordFailure(
    SharedPreferences p,
    DateTime now,
    DateTime? hint,
  ) async {
    final n = (p.getInt(UpdatePrefKeys.failures) ?? 0) + 1;
    await p.setInt(UpdatePrefKeys.failures, n);
    final at = nextRetryAfterFailure(now: now, failures: n, serverHint: hint);
    await p.setInt(UpdatePrefKeys.nextRetryMs, at.millisecondsSinceEpoch);
  }

  Future<void> _clearCache(SharedPreferences p) async {
    await p.remove(UpdatePrefKeys.etag);
    await p.remove(UpdatePrefKeys.releaseJson);
  }

  // ---------------------------------------------------------------- check

  /// The installed version: versionName + the pubspec build number derived
  /// from the real versionCode ([buildNumberFromVersionCode]).
  Future<SemVer> installedVersion(InstalledAppInfo info) async {
    final base =
        SemVer.tryParse(info.versionName) ?? SemVer.tryParse(appVersion)!;
    final code = info.versionCode > 0 ? info.versionCode : appBuildNumber;
    return SemVer(
      base.major,
      base.minor,
      base.patch,
      build: buildNumberFromVersionCode(code),
    );
  }

  /// True when the installed app carries exactly the pinned certificate.
  bool installedSignerIsPinned(InstalledAppInfo info) {
    final s = info.signers.map(normalizeCertDigest).toSet();
    return s.length == 1 && s.single == _pinned;
  }

  Future<UpdateCheckResult>? _inflight;

  /// Queries releases/latest (stable only). Concurrent calls share ONE
  /// request (single flight). Uses If-None-Match with the cached ETag: a
  /// 304 costs no rate limit and re-uses the cached JSON.
  Future<UpdateCheckResult> check() =>
      _inflight ??= _check().whenComplete(() => _inflight = null);

  Future<UpdateCheckResult> _check() async {
    final info = await _platform.installedInfo();
    final installed = await installedVersion(info);
    final prefs = await _prefs;
    final now = _clock();
    await prefs.setInt(UpdatePrefKeys.lastAttemptMs, now.millisecondsSinceEpoch);
    await prefs.remove(UpdatePrefKeys.legacyLastCheckMs);
    try {
      final (release, fromCache, none) = await _fetchLatest(prefs, now);
      await _recordSuccess(prefs, now);
      return _result(info, installed, release, fromCache, none);
    } on UpdateException catch (e) {
      await _recordFailure(prefs, now, e.retryAt);
      rethrow;
    }
  }

  UpdateCheckResult _result(
    InstalledAppInfo info,
    SemVer installed,
    ReleaseInfo? release,
    bool fromCache,
    bool noStable,
  ) {
    // S3.11 item 5 — a Windows host has no APK signer to pin: its
    // installer's integrity rests on SHA256SUMS + GitHub's digest instead
    final windows = info.supportedAbis.any(isWindowsAbi);
    final pinned = !_platform.supportsInstall || windows || installedSignerIsPinned(info);
    if (release == null || !release.isStable) {
      // /latest never returns drafts/prereleases; guard anyway.
      return UpdateCheckResult(
        installed: info,
        installedVersion: installed,
        release: null,
        updateAvailable: false,
        apkAsset: null,
        fromCache: fromCache,
        noStableRelease: noStable || release != null,
        installedSignerPinned: pinned,
      );
    }
    final available = isNewerVersion(release.version!, installed);
    final apk = !_platform.supportsInstall
        ? null
        : windows
            ? selectWindowsAsset(release, info.supportedAbis)
            : selectApkAsset(release, info.supportedAbis);
    return UpdateCheckResult(
      installed: info,
      installedVersion: installed,
      release: release,
      updateAvailable: available,
      apkAsset: apk,
      fromCache: fromCache,
      installedSignerPinned: pinned,
    );
  }

  /// (release, fromCache, noStableRelease). Throws [UpdateException] for
  /// every failure class; nothing here records success.
  Future<(ReleaseInfo?, bool, bool)> _fetchLatest(
    SharedPreferences prefs,
    DateTime now,
  ) async {
    final cachedJson = prefs.getString(UpdatePrefKeys.releaseJson);
    final etag = prefs.getString(UpdatePrefKeys.etag);
    final headers = Map.of(_apiHeaders);
    if (cachedJson != null && etag != null) headers['if-none-match'] = etag;
    final UpdateHttpResponse res;
    try {
      res = await _http.get(Uri.parse(updaterLatestApi), headers: headers);
    } on DisallowedUpdateUrl catch (e) {
      throw UpdateException(UpdateFailure.disallowedRedirect, e.message);
    } on TimeoutException catch (e) {
      throw UpdateException(UpdateFailure.network, '$e');
    } on IOException catch (e) {
      throw UpdateException(UpdateFailure.network, '$e');
    }
    final code = res.statusCode;
    if (code == 200) {
      final String text;
      try {
        text = utf8.decode(await res.readAll(maxBytes: maxReleaseJsonBytes));
      } on FormatException catch (e) {
        throw UpdateException(UpdateFailure.invalidResponse, e.message);
      } on HttpException catch (e) {
        throw UpdateException(UpdateFailure.invalidResponse, e.message);
      } on Object catch (e) {
        throw UpdateException(UpdateFailure.network, '$e');
      }
      final release = _parseRelease(text);
      if (release == null) {
        await _clearCache(prefs);
        throw const UpdateException(
          UpdateFailure.invalidResponse,
          'invalid or incomplete release JSON',
        );
      }
      final newTag = res.headers['etag'];
      if (newTag != null && text.length < 512 * 1024) {
        await prefs.setString(UpdatePrefKeys.etag, newTag);
        await prefs.setString(UpdatePrefKeys.releaseJson, text);
      } else {
        await _clearCache(prefs);
      }
      return (release, false, false);
    }
    await res.drain();
    if (code == 304) {
      final release = cachedJson == null ? null : _parseRelease(cachedJson);
      if (release == null) {
        await _clearCache(prefs);
        throw const UpdateException(
          UpdateFailure.invalidResponse,
          '304 without a valid cache',
        );
      }
      return (release, true, false);
    }
    if (code == 404) {
      await _clearCache(prefs);
      return (null, false, true);
    }
    final hint = retryHintFromHeaders(res.headers, now, statusCode: code);
    if (isRateLimitResponse(code, res.headers)) {
      throw UpdateException(UpdateFailure.rateLimited, 'HTTP $code', hint);
    }
    throw UpdateException(UpdateFailure.github, 'HTTP $code', hint);
  }

  /// A complete release object, or null (bad JSON, no tag, no asset list).
  static ReleaseInfo? _parseRelease(String text) {
    try {
      final j = jsonDecode(text);
      if (j is! Map || j['assets'] is! List || j['tag_name'] is! String) {
        return null;
      }
      return ReleaseInfo.fromJson(j);
    } on FormatException {
      return null;
    }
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
      if (f.size <= 0 || f.size > maxChecksumFileBytes) continue;
      final uri = Uri.tryParse(f.downloadUrl);
      if (uri == null || !_isOwnReleaseUrl(f.downloadUrl)) continue;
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
          headers: {'user-agent': _ua, 'accept': 'application/octet-stream'},
        );
        if (res.statusCode == 200) {
          return utf8.decode(
            await res.readAll(maxBytes: maxChecksumFileBytes),
            allowMalformed: true,
          );
        }
        await res.drain();
        last = 'HTTP ${res.statusCode}';
        if (res.statusCode == 404 || res.statusCode == 410) break;
      } on DisallowedUpdateUrl catch (e) {
        throw UpdateException(UpdateFailure.disallowedRedirect, e.message);
      } on Object catch (e) {
        if (e is UpdateException) rethrow;
        last = e;
      }
      await _sleep(Duration(seconds: 1 << attempt));
    }
    throw UpdateException(UpdateFailure.network, '$last');
  }

  static bool _isOwnReleaseUrl(String url) => url.startsWith(
    'https://github.com/$updaterRepoOwner/$updaterRepoName/releases/download/',
  );

  // ------------------------------------------------------------- download

  /// Removes everything in [dir] except the current asset and its `.part`
  /// (cache hygiene). Symlinks are removed as links (never followed);
  /// nothing outside [dir] is touched.
  Future<void> _cleanStale(Directory dir, String keepName) async {
    // list() without recursion yields only DIRECT children of [dir], and
    // followLinks:false reports a symlink as a Link (deleting a Link
    // removes the link itself, never its target).
    await for (final e in dir.list(followLinks: false)) {
      final base = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final isLink = e is Link;
      if (!isLink && (base == keepName || base == '$keepName.part')) continue;
      try {
        if (e is Directory) {
          await e.delete(recursive: true);
        } else {
          await e.delete();
        }
      } on FileSystemException {
        // best effort; the final checks still run
      }
    }
  }

  /// Downloads [asset] into [dir] with resume: a `<name>.part` file grows
  /// across interruptions (strict Range / Content-Range handling; a server
  /// that ignores Range restarts cleanly), classified retries with
  /// backoff (Retry-After honoured), an idle timeout per chunk, and
  /// [cancel] keeps the partial file so the next attempt resumes. When
  /// [expectedSha256] is given the completed `.part` is hashed BEFORE the
  /// atomic rename to the final name — a corrupt download never appears
  /// under an `.apk` name. Returns the completed file.
  Future<File> download(
    ReleaseAsset asset,
    String dir, {
    required void Function(int received, int total) onProgress,
    CancelToken? cancel,
    int maxAttempts = 5,
    Duration idleTimeout = const Duration(seconds: 30),
    String? expectedSha256,
  }) async {
    if (asset.size <= 0 || asset.size > maxApkBytes) {
      throw UpdateException(UpdateFailure.sizeMismatch, '${asset.size}');
    }
    // S3.11 item 5 — an APK, or the Windows installer (.exe)
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._\-]*\.(apk|exe)$').hasMatch(asset.name)) {
      throw const UpdateException(UpdateFailure.github, 'bad asset name');
    }
    final uri = Uri.tryParse(asset.downloadUrl);
    if (uri == null || !_isOwnReleaseUrl(asset.downloadUrl)) {
      throw const UpdateException(UpdateFailure.github, 'unexpected asset url');
    }
    final directory = Directory(dir);
    try {
      await directory.create(recursive: true);
      await _cleanStale(directory, asset.name);
    } on FileSystemException catch (e) {
      throw UpdateException(UpdateFailure.storage, e.message);
    }
    final target = File('${directory.path}/${asset.name}');
    final part = File('${directory.path}/${asset.name}.part');

    Future<File> finalize() async {
      if (expectedSha256 != null) {
        final got = (await _platform.sha256File(part.path)).toLowerCase();
        if (got.isEmpty || got != expectedSha256.toLowerCase()) {
          await _delete(part);
          throw const UpdateException(UpdateFailure.checksumMismatch);
        }
      }
      try {
        await part.rename(target.path); // same directory → atomic
      } on FileSystemException catch (e) {
        throw UpdateException(UpdateFailure.storage, e.message);
      }
      onProgress(asset.size, asset.size);
      return target;
    }

    if (await target.exists()) {
      final ok = await target.length() == asset.size &&
          (expectedSha256 == null ||
              (await _platform.sha256File(target.path)).toLowerCase() ==
                  expectedSha256.toLowerCase());
      if (ok) {
        onProgress(asset.size, asset.size);
        return target;
      }
      await _delete(target);
    }

    var have = await part.exists() ? await part.length() : 0;
    if (have > asset.size) {
      await _delete(part);
      have = 0;
    }
    final free = await _platform.freeSpace(directory.path);
    if (free != null && free < asset.size - have + freeSpaceMargin) {
      throw UpdateException(UpdateFailure.insufficientSpace, '$free');
    }

    Object? lastError;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (cancel?.isCancelled ?? false) throw const DownloadCancelled();
      have = await part.exists() ? await part.length() : 0;
      if (have > asset.size) {
        await _delete(part);
        have = 0;
      }
      if (have == asset.size) return finalize();
      final headers = <String, String>{
        'accept': 'application/octet-stream',
        'accept-encoding': 'identity',
        'user-agent': _ua,
        if (have > 0) 'range': 'bytes=$have-',
      };
      UpdateHttpResponse res;
      try {
        res = await _http.get(uri, headers: headers);
      } on DisallowedUpdateUrl catch (e) {
        throw UpdateException(UpdateFailure.disallowedRedirect, e.message);
      } on Object catch (e) {
        lastError = e;
        await _backoff(attempt, cancel);
        continue;
      }
      final code = res.statusCode;
      var append = false;
      var expectBody = asset.size;
      if (code == 206) {
        final cr = ContentRange.tryParse(res.headers['content-range']);
        final valid = have > 0 &&
            cr != null &&
            cr.start == have &&
            cr.end == asset.size - 1 &&
            cr.total == asset.size &&
            (res.contentLength < 0 || res.contentLength == cr.length);
        if (!valid) {
          await res.drain();
          await _delete(part);
          lastError = 'bad content-range "${res.headers['content-range']}"';
          await _backoff(attempt, cancel);
          continue; // restart from zero next attempt
        }
        append = true;
        expectBody = cr.length;
      } else if (code == 200) {
        if (res.contentLength >= 0 && res.contentLength != asset.size) {
          await res.drain();
          throw UpdateException(
            UpdateFailure.sizeMismatch,
            'content-length ${res.contentLength} != ${asset.size}',
          );
        }
        have = 0; // a Range-ignoring server: restart cleanly (truncate)
      } else if (code == 416) {
        await res.drain();
        // Range not satisfiable: either the .part is already complete
        // (hash + rename decide), or it is stale → restart from zero.
        if (have == asset.size) return finalize();
        await _delete(part);
        lastError = 'HTTP 416';
        continue;
      } else if (code == 404 || code == 410) {
        await res.drain();
        throw UpdateException(UpdateFailure.assetGone, 'HTTP $code');
      } else if (code == 403 || code == 408 || code == 429 || code >= 500) {
        // CDN token expiry / rate / transient server trouble: retry.
        await res.drain();
        final hint = retryHintFromHeaders(res.headers, _clock(), statusCode: code);
        if (hint != null &&
            hint.difference(_clock()) > maxInlineDownloadWait) {
          throw UpdateException(UpdateFailure.rateLimited, 'HTTP $code', hint);
        }
        lastError = 'HTTP $code';
        await _backoff(attempt, cancel, hint: hint);
        continue;
      } else {
        await res.drain();
        throw UpdateException(UpdateFailure.github, 'HTTP $code');
      }

      final IOSink sink;
      try {
        sink = part.openWrite(mode: append ? FileMode.append : FileMode.write);
      } on FileSystemException catch (e) {
        await res.drain();
        throw _storageFailure(e);
      }
      var received = have;
      var bodyBytes = 0;
      onProgress(received, asset.size);
      final done = Completer<void>();
      StreamSubscription<List<int>>? sub;
      void onCancelled() {
        if (!done.isCompleted) {
          unawaited(sub?.cancel());
          done.completeError(const DownloadCancelled());
        }
      }

      cancel?.onCancel(onCancelled);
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
              if (done.isCompleted) return;
              bodyBytes += chunk.length;
              received += chunk.length;
              if (bodyBytes > expectBody || received > asset.size) {
                unawaited(sub?.cancel());
                done.completeError(
                  const UpdateException(UpdateFailure.sizeMismatch, 'too long'),
                );
                return;
              }
              sink.add(chunk);
              onProgress(received, asset.size);
            },
            onError: (Object e) {
              unawaited(sub?.cancel());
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
        await _closeSink(sink);
        rethrow; // the .part stays for the next resume
      } on UpdateException {
        await _closeSink(sink);
        await _delete(part);
        rethrow;
      } on FileSystemException catch (e) {
        await _closeSink(sink);
        await _delete(part);
        throw _storageFailure(e);
      } on Object catch (e) {
        await _closeSink(sink);
        lastError = e;
        await _backoff(attempt, cancel);
        continue; // resume from what reached the disk
      } finally {
        cancel?.removeListener(onCancelled);
      }
      if (cancel?.isCancelled ?? false) throw const DownloadCancelled();
      final len = await part.length();
      if (len == asset.size && bodyBytes == expectBody) return finalize();
      lastError = 'short body ($len/${asset.size})';
      await _backoff(attempt, cancel);
    }
    throw UpdateException(UpdateFailure.network, '$lastError');
  }

  static UpdateException _storageFailure(FileSystemException e) {
    final errno = e.osError?.errorCode;
    // ENOSPC (28 on Linux/Android), EDQUOT (122).
    if (errno == 28 || errno == 122) {
      return UpdateException(UpdateFailure.insufficientSpace, e.message);
    }
    return UpdateException(UpdateFailure.storage, e.message);
  }

  static Future<void> _closeSink(IOSink sink) async {
    try {
      await sink.flush();
    } on Object {
      // ignore
    }
    try {
      await sink.close();
    } on Object {
      // ignore
    }
  }

  static Future<void> _delete(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // ignore
    }
  }

  Future<void> _backoff(
    int attempt,
    CancelToken? cancel, {
    DateTime? hint,
  }) async {
    if (cancel?.isCancelled ?? false) throw const DownloadCancelled();
    var wait = Duration(seconds: 1 << attempt.clamp(0, 4));
    if (hint != null) {
      final d = hint.difference(_clock());
      if (d > wait) wait = d;
    }
    final sleep = _sleep(wait);
    if (cancel != null) {
      await Future.any([sleep, cancel.whenCancelled]);
    } else {
      await sleep;
    }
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
    String? expectedVersionName,
  }) async {
    Future<Never> fail(UpdateFailure f, [String d = '']) async {
      await _delete(apk);
      throw UpdateException(f, d);
    }

    // S3.11 item 5 — the Windows installer: size, the published SHA-256,
    // GitHub's digest and the version in its name. There is no package
    // signature to read (the installer is not code-signed).
    if (installed.supportedAbis.any(isWindowsAbi)) {
      final len = await apk.length();
      if (len != asset.size) await fail(UpdateFailure.sizeMismatch, '$len');
      final actual = (await _platform.sha256File(apk.path)).toLowerCase();
      if (actual.isEmpty || actual != expectedSha256.toLowerCase()) {
        await fail(UpdateFailure.checksumMismatch);
      }
      if (asset.githubSha256 != null && asset.githubSha256 != actual) {
        await fail(UpdateFailure.githubDigestMismatch);
      }
      final m = RegExp(r'^aethone-(\d+\.\d+\.\d+)-windows-').firstMatch(asset.name);
      if (m == null) await fail(UpdateFailure.unreadableApk, asset.name);
      if (expectedVersionName != null && m.group(1) != expectedVersionName) {
        await fail(UpdateFailure.versionNameMismatch, '${m.group(1)} != $expectedVersionName');
      }
      final v = SemVer.tryParse(m.group(1)!);
      final mine = SemVer.tryParse(installed.versionName);
      if (v == null || mine == null || !isNewerVersion(v, SemVer(mine.major, mine.minor, mine.patch))) {
        await fail(UpdateFailure.versionNotHigher, '${m.group(1)} <= ${installed.versionName}');
      }
      return;
    }
    if (!installedSignerIsPinned(installed)) {
      await fail(UpdateFailure.installedSignerNotPinned);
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
    if (expectedVersionName != null &&
        archive.versionName != expectedVersionName) {
      await fail(
        UpdateFailure.versionNameMismatch,
        '${archive.versionName} != $expectedVersionName',
      );
    }
    if (archive.versionCode <= installed.versionCode) {
      await fail(
        UpdateFailure.versionNotHigher,
        '${archive.versionCode} <= ${installed.versionCode}',
      );
    }
    final apkSigners = archive.signers.map(normalizeCertDigest).toSet();
    if (apkSigners.length > 1) await fail(UpdateFailure.multipleSigners);
    final installedSigners = installed.signers.map(normalizeCertDigest).toSet();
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
    int? expectedSize,
  }) async {
    final r = await _platform.launchInstaller(
      apk.path,
      sha256: sha256,
      minVersionCode: installed.versionCode + 1,
      expectedSize: expectedSize ?? await apk.length(),
    );
    if (r == 'started') return;
    if (r == 'needs-permission') {
      throw const UpdateException(UpdateFailure.installPermissionMissing);
    }
    if (r == 'signer' || r == 'installed-signer' || r == 'multiple-signers') {
      throw UpdateException(UpdateFailure.signerMismatch, r);
    }
    throw UpdateException(UpdateFailure.installFailed, r);
  }
}
