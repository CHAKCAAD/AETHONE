/// UI state for the «به‌روزرسانی» page and the once-a-day start-up prompt.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'update_models.dart';
import 'update_platform.dart';
import 'update_service.dart';

enum UpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  ready,
  needsPermission,
  installing,
  error,
}

class UpdateController extends ChangeNotifier {
  UpdateController({UpdateService? service})
    : _serviceOverride = service;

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
  int received = 0;
  int total = 0;
  bool autoCheck = true;
  bool _loaded = false;

  File? _apk;
  String? _sha;
  CancelToken? _cancel;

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

  Future<void> checkNow() async {
    if (busy) return;
    failure = null;
    cancelled = false;
    _set(UpdatePhase.checking);
    try {
      final r = await service.check();
      result = r;
      installed = r.installed;
      installedVersion = r.installedVersion;
      if (!r.updateAvailable) {
        _set(UpdatePhase.upToDate);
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

  /// The start-up path: at most once per 24 h, only when enabled. Returns
  /// the result when an update is available (the caller shows the prompt).
  Future<UpdateCheckResult?> autoCheckOnStart() async {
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

  Future<void> download() async {
    final r = result;
    final asset = r?.apkAsset;
    final rel = r?.release;
    final dir = r?.installed.updatesDir;
    if (!canInstall || r == null || asset == null || rel == null || dir == null) {
      failure = UpdateFailure.unsupported;
      _set(UpdatePhase.error);
      return;
    }
    if (busy) return;
    failure = null;
    cancelled = false;
    received = 0;
    total = asset.size;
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
        onProgress: (got, all) {
          received = got;
          total = all;
          notifyListeners();
        },
      );
      _set(UpdatePhase.verifying);
      await service.verify(
        file,
        asset,
        expectedSha256: sha,
        installed: r.installed,
      );
      _apk = file;
      _sha = sha;
      _set(UpdatePhase.ready);
    } on DownloadCancelled {
      cancelled = true;
      _set(UpdatePhase.available);
    } on UpdateException catch (e) {
      failure = e.failure;
      _set(UpdatePhase.error);
    } on Object {
      failure = UpdateFailure.network;
      _set(UpdatePhase.error);
    } finally {
      _cancel = null;
    }
  }

  void cancelDownload() => _cancel?.cancel();

  Future<void> install() async {
    final apk = _apk;
    final sha = _sha;
    final info = result?.installed;
    if (apk == null || sha == null || info == null) return;
    if (!await service.platform.canRequestInstalls()) {
      _set(UpdatePhase.needsPermission);
      await service.platform.openInstallPermissionSettings();
      return;
    }
    _set(UpdatePhase.installing);
    try {
      await service.launchInstaller(apk, sha256: sha, installed: info);
      // The system installer is on screen; the user confirms there.
      _set(UpdatePhase.ready);
    } on UpdateException catch (e) {
      failure = e.failure;
      _set(UpdatePhase.error);
    } on Object {
      failure = UpdateFailure.installFailed;
      _set(UpdatePhase.error);
    }
  }
}
