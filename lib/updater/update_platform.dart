/// The native side of the updater (Android: `aethone/updater`, see
/// android/.../update/UpdateChannel.kt). Desktop builds get a stub that
/// reports the app_meta version and never installs anything.
library;

import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;

import '../core/app_meta.dart';

class InstalledAppInfo {
  const InstalledAppInfo({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
    required this.supportedAbis,
    required this.signers,
    required this.updatesDir,
  });

  final String packageName;
  final String versionName;
  final int versionCode;

  /// Build.SUPPORTED_ABIS — most preferred first.
  final List<String> supportedAbis;

  /// SHA-256 of the INSTALLED app's current signing certificate(s).
  final List<String> signers;

  /// Private cache directory the downloads live in (null on desktop).
  final String? updatesDir;
}

class ApkArchiveInfo {
  const ApkArchiveInfo({
    required this.packageName,
    required this.versionCode,
    required this.versionName,
    required this.signers,
  });

  final String packageName;
  final int versionCode;
  final String versionName;

  /// SHA-256 of every certificate the archive's APK contents are signed by.
  final List<String> signers;
}

abstract class UpdaterPlatform {
  /// True only where an APK can be handed to the system installer.
  bool get supportsInstall;

  Future<InstalledAppInfo> installedInfo();

  /// Lower-case hex SHA-256 of a file (native, off the UI thread).
  Future<String> sha256File(String path);

  /// Reads package name / versionCode / signer of a downloaded APK
  /// (PackageManager.getPackageArchiveInfo). null = not a readable APK.
  Future<ApkArchiveInfo?> inspectApk(String path);

  /// PackageManager.canRequestPackageInstalls() (API 26+; true below).
  Future<bool> canRequestInstalls();

  /// Opens the «install unknown apps» screen for this app. false = no
  /// settings screen could be opened (never reported as success).
  Future<bool> openInstallPermissionSettings();

  /// Usable bytes on the volume of [dir] (StatFs). null = unknown.
  Future<int?> freeSpace(String dir);

  /// Re-verifies natively (canonical path inside cache/updates, no
  /// symlink, .apk, exact [expectedSize], SHA-256, package, versionCode >
  /// installed, exactly one signer == installed signer == pin, install
  /// permission) and only then opens the SYSTEM package installer, which
  /// asks the user to confirm. Returns 'started' or a failure code
  /// (docs/updater.md «Native checks»).
  Future<String> launchInstaller(
    String path, {
    required String sha256,
    required int minVersionCode,
    required int expectedSize,
  });

  static UpdaterPlatform? _instance;
  static UpdaterPlatform get instance =>
      _instance ??= Platform.isAndroid
          ? MethodChannelUpdaterPlatform()
          : const DesktopUpdaterPlatform();
  static set instance(UpdaterPlatform p) => _instance = p;
}

class MethodChannelUpdaterPlatform implements UpdaterPlatform {
  MethodChannelUpdaterPlatform({MethodChannel? channel})
    : _ch = channel ?? const MethodChannel('aethone/updater');

  final MethodChannel _ch;

  @override
  bool get supportsInstall => true;

  static List<String> _strings(Object? v) => [
    if (v is List)
      for (final e in v)
        if (e is String) e,
  ];

  @override
  Future<InstalledAppInfo> installedInfo() async {
    final m = await _ch.invokeMapMethod<String, Object?>('info') ?? const {};
    return InstalledAppInfo(
      packageName: (m['packageName'] as String?) ?? '',
      versionName: (m['versionName'] as String?) ?? appVersion,
      versionCode: (m['versionCode'] as num?)?.toInt() ?? appBuildNumber,
      supportedAbis: _strings(m['abis']),
      signers: _strings(m['signers']),
      updatesDir: m['updatesDir'] as String?,
    );
  }

  @override
  Future<String> sha256File(String path) async =>
      (await _ch.invokeMethod<String>('sha256', {'path': path})) ?? '';

  @override
  Future<ApkArchiveInfo?> inspectApk(String path) async {
    final m = await _ch.invokeMapMethod<String, Object?>(
      'inspectApk',
      {'path': path},
    );
    if (m == null) return null;
    return ApkArchiveInfo(
      packageName: (m['packageName'] as String?) ?? '',
      versionCode: (m['versionCode'] as num?)?.toInt() ?? -1,
      versionName: (m['versionName'] as String?) ?? '',
      signers: _strings(m['signers']),
    );
  }

  @override
  Future<bool> canRequestInstalls() async =>
      (await _ch.invokeMethod<bool>('canRequestInstalls')) ?? false;

  @override
  Future<bool> openInstallPermissionSettings() async =>
      (await _ch.invokeMethod<bool>('openInstallSettings')) ?? false;

  @override
  Future<int?> freeSpace(String dir) async =>
      (await _ch.invokeMethod<num>('freeSpace', {'path': dir}))?.toInt();

  @override
  Future<String> launchInstaller(
    String path, {
    required String sha256,
    required int minVersionCode,
    required int expectedSize,
  }) async =>
      (await _ch.invokeMethod<String>('install', {
        'path': path,
        'sha256': sha256,
        'minVersionCode': minVersionCode,
        'size': expectedSize,
      })) ??
      'error';
}

/// Windows / Linux / test hosts: version info only.
class DesktopUpdaterPlatform implements UpdaterPlatform {
  const DesktopUpdaterPlatform();

  @override
  bool get supportsInstall => false;

  @override
  Future<InstalledAppInfo> installedInfo() async => const InstalledAppInfo(
    packageName: 'com.chakcaad.aethone',
    versionName: appVersion,
    versionCode: appBuildNumber,
    supportedAbis: [],
    signers: [],
    updatesDir: null,
  );

  @override
  Future<String> sha256File(String path) =>
      throw UnsupportedError('desktop: no in-app install');

  @override
  Future<ApkArchiveInfo?> inspectApk(String path) async => null;

  @override
  Future<bool> canRequestInstalls() async => false;

  @override
  Future<bool> openInstallPermissionSettings() async => false;

  @override
  Future<int?> freeSpace(String dir) async => null;

  @override
  Future<String> launchInstaller(
    String path, {
    required String sha256,
    required int minVersionCode,
    required int expectedSize,
  }) async => 'unsupported';
}
