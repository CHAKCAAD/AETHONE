/// UI state for the «به‌روزرسانی» page and the once-a-day start-up prompt.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'update_models.dart';
import 'update_platform.dart';
import 'update_service.dart';

/// Distinct, user-visible states (docs/updater.md «States»). Error-like
/// outcomes that need a specific message (network, GitHub, rate limit,
/// checksum missing, invalid signature, …) are [error] + [UpdateController.failure].
enum UpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  downloading,

  /// The download stopped on a network problem; the partial file is kept
  /// and «resume» continues it.
  paused,

  /// The user cancelled; the partial file is kept for a later resume.
  cancelled,
  verifying,

  /// Verified and ready for the system installer.
  ready,
  needsPermission,

  /// Handing off to the system installer.
  installing,
  installFailed,

  /// The installed app is not signed by the pinned key (debug build / the
  /// old ≤1.0.3 key): Android can never upgrade it in place. Reinstall.
  notUpgradeable,
  error,
}

class UpdateController extends ChangeNotifier {
  UpdateController({UpdateService? service}) : _serviceOverride = service;

  static UpdateController? _instance;
  static UpdateController get instance => _instance ??= UpdateController();

  final UpdateService? _serviceOverride;
  UpdateService? _lazyService;
  UpdateService get service =>
      _serviceOverride ?? (_lazyService ??= UpdateService());

  UpdatePhase phase = UpdatePhase.idle;
  InstalledAppInfo? installed;
  SemVer? installedVersion;
  UpdateCheckResult? result;
  UpdateFailure? failure;
  bool cancelled = false;

  /// True after the system installer was opened (the user confirms there).
  bool installerOpened = false;

  /// S3.11 item 5 — run once the installer has started (Windows: quit the
  /// app so no file stays locked). null = nothing (Android: the system
  /// installer replaces the app itself).
  Future<void> Function()? onInstallerStarted;
  int received = 0;
  int total = 0;
  bool autoCheck = true;
  DateTime? lastSuccessfulCheck;
  bool _loaded = false;
  File? _apk;
  String? _sha;
  CancelToken? _cancel;
  Future<void>? _checkFuture;
  Future<void>? _downloadFuture;
  int _downloadGen = 0;

  /// The automatic start-up check runs at most once per process.
  bool _autoRan = false;

  bool get canInstall => service.platform.supportsInstall;
  ReleaseInfo? get release => result?.release;
  double? get progress => total > 0 ? received / total : null;

  bool get busy =>
      phase == UpdatePhase.checking ||
      phase == UpdatePhase.downloading ||
      phase == UpdatePhase.verifying ||
      phase == UpdatePhase.installing;

  void _set(UpdatePhase p) {
    phase = p;
    notifyListeners();
  }

  /// Loads the installed version + the toggle (no network).
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      installed = await service.platform.installedInfo();
      installedVersion = await service.installedVersion(installed!);
      autoCheck = await service.autoCheckEnabled();
      lastSuccessfulCheck = await service.lastSuccessfulCheck();
    } on Object {
      // the page still renders the app_meta version
    }
    notifyListeners();
  }

  Future<void> setAutoCheck(bool v) async {
    autoCheck = v;
    notifyListeners();
    await service.setAutoCheckEnabled(v);
  }

  /// Manual check (never throttled). A second call while one runs joins
  /// it instead of sending another request.
  Future<void> checkNow() {
    final running = _checkFuture;
    if (running != null) return running;
    if (busy) return Future.value();
    return _checkFuture = _check().whenComplete(() => _checkFuture = null);
  }

  Future<void> _check() async {
    failure = null;
    cancelled = false;
    _set(UpdatePhase.checking);
    try {
      final r = await service.check();
      result = r;
      installed = r.installed;
      installedVersion = r.installedVersion;
      lastSuccessfulCheck = await service.lastSuccessfulCheck();
      if (!r.updateAvailable) {
        _set(UpdatePhase.upToDate);
      } else if (canInstall && !r.installedSignerPinned) {
        failure = UpdateFailure.installedSignerNotPinned;
        _set(UpdatePhase.notUpgradeable);
      } else if (canInstall && r.apkAsset == null) {
        failure = UpdateFailure.noApkForDevice;
        _set(UpdatePhase.error);
      } else {
        _set(UpdatePhase.available);
      }
    } on UpdateException catch (e) {
      failure = e.failure;
      _set(UpdatePhase.error);
    } on Object {
      failure = UpdateFailure.network;
      _set(UpdatePhase.error);
    }
  }

  /// The start-up path: once per app run, only when enabled and due
  /// (≤ 1 successful automatic check per 24 h, failure backoff honoured).
  /// Returns the result when an update is available (the caller shows the
  /// prompt). Rebuilds, locale changes and resumes never call it again.
  Future<UpdateCheckResult?> autoCheckOnStart() async {
    if (_autoRan) return null;
    _autoRan = true;
    try {
      await load();
      if (!await service.autoCheckDue()) return null;
      if (busy) return null;
      await checkNow();
      return phase == UpdatePhase.available ? result : null;
    } on Object {
      return null;
    }
  }

  /// Starts (or resumes) the download. A cancelled download that is still
  /// unwinding is awaited first, so two downloads never write one file.
  Future<void> download() async {
    // A running download is joined, unless it is being cancelled: then
    // the new one waits for it to unwind (below) and resumes its .part.
    if ((phase == UpdatePhase.downloading || phase == UpdatePhase.verifying) &&
        !(_cancel?.isCancelled ?? false)) {
      return;
    }
    final previous = _downloadFuture;
    if (previous != null) await previous;
    final f = _downloadFuture = _download();
    try {
      await f;
    } finally {
      if (identical(_downloadFuture, f)) _downloadFuture = null;
    }
  }

  Future<void> _download() async {
    final r = result;
    final asset = r?.apkAsset;
    final rel = r?.release;
    final dir = r?.installed.updatesDir;
    if (!canInstall || r == null || asset == null || rel == null || dir == null) {
      failure = UpdateFailure.unsupported;
      _set(UpdatePhase.error);
      return;
    }
    if (!r.installedSignerPinned) {
      failure = UpdateFailure.installedSignerNotPinned;
      _set(UpdatePhase.notUpgradeable);
      return;
    }
    if (busy) return;
    failure = null;
    cancelled = false;
    installerOpened = false;
    received = 0;
    total = asset.size;
    final gen = ++_downloadGen;
    _set(UpdatePhase.downloading);
    final token = _cancel = CancelToken();
    try {
      // The checksum is fetched FIRST: no published checksum → no download.
      final sha = await service.expectedSha256(rel, asset);
      if (token.isCancelled) throw const DownloadCancelled();
      final file = await service.download(
        asset,
        dir,
        cancel: token,
        expectedSha256: sha,
        onProgress: (got, all) {
          if (gen != _downloadGen || token.isCancelled) return;
          received = got;
          total = all;
          notifyListeners();
        },
      );
      if (token.isCancelled) throw const DownloadCancelled();
      _set(UpdatePhase.verifying);
      await service.verify(
        file,
        asset,
        expectedSha256: sha,
        installed: r.installed,
        expectedVersionName: rel.version?.core,
      );
      _apk = file;
      _sha = sha;
      _set(UpdatePhase.ready);
    } on DownloadCancelled {
      cancelled = true;
      _set(UpdatePhase.cancelled);
    } on UpdateException catch (e) {
      failure = e.failure;
      final resumable = e.failure == UpdateFailure.network ||
          e.failure == UpdateFailure.rateLimited;
      _set(resumable && received > 0 ? UpdatePhase.paused : UpdatePhase.error);
    } on Object {
      failure = UpdateFailure.network;
      _set(received > 0 ? UpdatePhase.paused : UpdatePhase.error);
    } finally {
      if (identical(_cancel, token)) _cancel = null;
    }
  }

  void cancelDownload() {
    final t = _cancel;
    if (t == null) return;
    cancelled = true;
    t.cancel();
    notifyListeners();
  }

  /// Opens the «install unknown apps» screen. A screen that cannot be
  /// opened is reported, never treated as success.
  Future<void> openPermissionSettings() async {
    final opened = await service.platform.openInstallPermissionSettings();
    if (!opened) {
      failure = UpdateFailure.permissionSettingsUnavailable;
    } else {
      failure = null;
    }
    _set(UpdatePhase.needsPermission);
  }

  /// Called when the app returns to the foreground: re-checks the install
  /// permission after a trip to the settings screen.
  Future<void> onResumed() async {
    if (phase != UpdatePhase.needsPermission) return;
    if (await service.platform.canRequestInstalls()) {
      failure = null;
      _set(UpdatePhase.ready);
    }
  }

  Future<void> install() async {
    final apk = _apk;
    final sha = _sha;
    final info = result?.installed;
    if (apk == null || sha == null || info == null) return;
    if (phase == UpdatePhase.installing) return;
    if (!await service.platform.canRequestInstalls()) {
      _set(UpdatePhase.needsPermission);
      await openPermissionSettings();
      return;
    }
    failure = null;
    _set(UpdatePhase.installing);
    try {
      await service.launchInstaller(
        apk,
        sha256: sha,
        installed: info,
        expectedSize: result?.apkAsset?.size,
      );
      // The system installer is on screen; the user confirms there.
      installerOpened = true;
      _set(UpdatePhase.ready);
      // S3.11 item 5 — Windows: the app leaves so the installer can
      // replace its files (set by the app; null on Android / in tests)
      final after = onInstallerStarted;
      if (after != null) await after();
    } on UpdateException catch (e) {
      failure = e.failure;
      if (e.failure == UpdateFailure.installPermissionMissing) {
        _set(UpdatePhase.needsPermission);
      } else {
        _apk = null; // the native side deleted a file it rejected
        _set(UpdatePhase.installFailed);
      }
    } on Object {
      failure = UpdateFailure.installFailed;
      _set(UpdatePhase.installFailed);
    }
  }
}
