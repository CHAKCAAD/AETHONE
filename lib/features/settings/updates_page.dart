/// «به‌روزرسانی» — the in-app updater page (GitHub issue #16 item 3).
///
/// Installed vs latest version, the release notes as PLAIN text, a manual
/// check, and on Android: download (resumable, cancellable, progress),
/// fail-closed verification (published SHA-256 + signer == installed ==
/// pinned key + package + versionCode) and the hand-off to the SYSTEM
/// installer (the user confirms there; never a silent install). Windows /
/// Linux show the versions and the release page link only.
library;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/app_meta.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../updater/update_controller.dart';
import '../../updater/update_models.dart';
import '../../updater/update_service.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class UpdatesSettingsPage extends StatefulWidget {
  const UpdatesSettingsPage({super.key, required this.store, this.controller});

  final ConnectionStore store;

  /// Injected by tests; the app uses [UpdateController.instance].
  final UpdateController? controller;

  @override
  State<UpdatesSettingsPage> createState() => _UpdatesSettingsPageState();
}

String updateFailureText(AppStrings t, UpdateFailure f) => switch (f) {
  UpdateFailure.network => t.updErrNetwork,
  UpdateFailure.rateLimited => t.updErrRateLimited,
  UpdateFailure.github => t.updErrGithub,
  UpdateFailure.invalidResponse => t.updErrInvalidResponse,
  UpdateFailure.disallowedRedirect => t.updErrRedirect,
  UpdateFailure.assetGone => t.updErrAssetGone,
  UpdateFailure.noRelease => t.updErrNoRelease,
  UpdateFailure.noApkForDevice => t.updErrNoApk,
  UpdateFailure.noChecksumFile ||
  UpdateFailure.checksumMissingForAsset ||
  UpdateFailure.checksumConflict => t.updErrNoChecksum,
  UpdateFailure.checksumMismatch ||
  UpdateFailure.githubDigestMismatch => t.updErrChecksum,
  UpdateFailure.sizeMismatch => t.updErrSize,
  UpdateFailure.unreadableApk => t.updErrUnreadable,
  UpdateFailure.packageMismatch => t.updErrPackage,
  UpdateFailure.versionNotHigher ||
  UpdateFailure.versionNameMismatch => t.updErrVersion,
  UpdateFailure.multipleSigners ||
  UpdateFailure.signerMismatch => t.updErrSigner,
  UpdateFailure.installedSignerNotPinned => t.updErrInstalledSigner,
  UpdateFailure.storage => t.updErrStorage,
  UpdateFailure.insufficientSpace => t.updErrSpace,
  UpdateFailure.installPermissionMissing => t.updPermissionNeeded,
  UpdateFailure.permissionSettingsUnavailable => t.updErrPermissionSettings,
  UpdateFailure.installFailed => t.updErrInstall,
  UpdateFailure.unsupported => t.updErrUnsupported,
};

/// `70302243` → `67.0 MB` (binary MB, one decimal; digits stay ASCII).
String formatApkSize(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// Local `yyyy-MM-dd HH:mm` (locale-neutral digits; no intl dependency).
String formatCheckTime(DateTime t) {
  final l = t.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

class _UpdatesSettingsPageState extends State<UpdatesSettingsPage>
    with WidgetsBindingObserver {
  UpdateController get c => widget.controller ?? UpdateController.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_changed);
    c.load();
  }

  @override
  void didUpdateWidget(covariant UpdatesSettingsPage old) {
    super.didUpdateWidget(old);
    final was = old.controller ?? UpdateController.instance;
    if (!identical(was, c)) {
      was.removeListener(_changed);
      c.addListener(_changed);
      c.load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.removeListener(_changed);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the «install unknown apps» screen: re-check the grant.
    if (state == AppLifecycleState.resumed) c.onResumed();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _openRelease() async {
    final url = c.release?.safeHtmlUrl ?? updaterReleasesPage;
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      // no browser on the device — the row stays a row
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final installed = c.installedVersion?.core ?? appVersion;
    final latest = c.release?.version?.core;
    final phase = c.phase;
    final notes = c.release == null ? null : plainReleaseNotes(c.release!.body);
    final showUpdate = c.result?.updateAvailable ?? false;

    // Download / verify / install errors are shown once, in the install
    // card; the version card only carries check errors.
    final installBlockShown =
        c.canInstall && showUpdate && c.result?.apkAsset != null;
    String? status;
    var statusIsError = false;
    switch (phase) {
      case UpdatePhase.checking:
        status = t.updChecking;
      case UpdatePhase.upToDate:
        status = (c.result?.noStableRelease ?? false)
            ? t.updNoStableRelease
            : t.updUpToDate;
      case UpdatePhase.notUpgradeable:
        status = t.updNotUpgradeable;
        statusIsError = true;
      case UpdatePhase.error when !installBlockShown:
        status = _failText(t, c.failure ?? UpdateFailure.network);
        statusIsError = true;
      case UpdatePhase.idle:
        status = null;
      default:
        status = latest == null ? null : t.updAvailable(latest);
    }

    return SubPageFrame(
      store: widget.store,
      title: t.updTitle,
      icon: AppAssets.iconDownload,
      subtitle: t.updSubtitle,
      children: () => [
        // ---- Section: versions ----
        SubSectionHeading(
          icon: AppAssets.iconInformationCircle,
          title: t.updSecVersions,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingNavRow(
                keyId: 'upd-installed',
                icon: AppAssets.iconSetting,
                title: t.updInstalled,
                trailingValue: installed,
                chevron: false,
                onTap: () {},
              ),
              const SubSectionDivider(),
              SettingNavRow(
                keyId: 'upd-latest',
                icon: AppAssets.iconDownload,
                title: t.updLatest,
                trailingValue: latest ?? '—',
                chevron: false,
                onTap: () {},
              ),
              const SubSectionDivider(),
              SettingNavRow(
                keyId: 'upd-last-check',
                icon: AppAssets.iconInformationCircle,
                title: t.updLastCheck,
                trailingValue: c.lastSuccessfulCheck == null
                    ? t.updNever
                    : formatCheckTime(c.lastSuccessfulCheck!),
                chevron: false,
                onTap: () {},
              ),
              if (status != null) ...[
                const SubSectionDivider(),
                _StatusText(
                  key: const ValueKey('upd-status'),
                  text: status,
                  error: statusIsError,
                ),
              ],
              SizedBox(height: 12 * s),
              SettingActionButton(
                keyId: 'upd-check',
                label: t.updCheckNow,
                busy: phase == UpdatePhase.checking,
                busyLabel: t.updChecking,
                onTap: c.busy ? () {} : c.checkNow,
              ),
            ],
          ),
        ),

        // ---- Section: download & install (Android) ----
        if (installBlockShown) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconShieldTick,
            title: t.updSecInstall,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingNavRow(
                  keyId: 'upd-apk',
                  icon: AppAssets.iconDownload,
                  title: t.updApkInfo,
                  trailingValue:
                      '${_abiOf(c.result!.apkAsset!.name)} · ${formatApkSize(c.result!.apkAsset!.size)}',
                  chevron: false,
                  onTap: () {},
                ),
                const SubSectionDivider(),
                SizedBox(height: 8 * s),
                ..._installBlock(t, s),
                SizedBox(height: 12 * s),
                SettingInfoText(_w('note', t.updInstallNote)),
                // S3.11 item 10 — the old signing key is an Android matter
                if (!_win) ...[
                  SizedBox(height: 8 * s),
                  SettingInfoText(t.updOldKeyNote),
                ],
              ],
            ),
          ),
        ],

        // ---- Section: start-up notification (Android) ----
        if (c.canInstall) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconNotification,
            title: t.updSecOptions,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: SettingToggleRow(
              keyId: 'upd-auto',
              icon: AppAssets.iconNotification,
              title: t.updAutoCheck,
              description: t.updAutoCheckDesc,
              value: c.autoCheck,
              onChanged: c.setAutoCheck,
            ),
          ),
        ],

        // ---- Release page link (every platform) ----
        SizedBox(height: 24 * s),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingNavRow(
                keyId: 'upd-release-page',
                icon: AppAssets.logoGithub,
                title: t.updOpenRelease,
                trailingValue: c.release?.tagName,
                chevron: false,
                onTap: _openRelease,
              ),
              if (!c.canInstall) ...[
                const SubSectionDivider(),
                SettingInfoText(t.updDesktopNote),
              ],
            ],
          ),
        ),

        // ---- Section: release notes (S3.13 item 1: below the release-page
        // button, on every platform) ----
        if (notes != null && showUpdate) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconMenuFries,
            title: t.updSecNotes,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: SettingInfoText(
              notes.isEmpty ? t.updNoNotes : notes,
              key: const ValueKey('upd-notes'),
            ),
          ),
        ],
      ],
    );
  }

  static String _abiOf(String apkName) {
    final m = RegExp(r'-(arm64-v8a|armeabi-v7a|x86_64|x86|universal)\.apk$')
        .firstMatch(apkName);
    // S3.11 item 5 — the Windows installer's architecture
    final w = RegExp(r'-windows-(x64|arm64)-setup\.exe$').firstMatch(apkName);
    return m?.group(1) ?? (w == null ? '—' : 'Windows ${w.group(1)}');
  }

  /// S3.11 items 5 + 10 — the Windows wording of the failures that speak
  /// of the Android installer / an APK.
  String _failText(AppStrings t, UpdateFailure f) => switch (f) {
        UpdateFailure.installFailed when _win => _w('errInstall', ''),
        UpdateFailure.noApkForDevice when _win => _w('errNoAsset', ''),
        UpdateFailure.unreadableApk when _win => _w('errNoAsset', ''),
        UpdateFailure.noChecksumFile ||
        UpdateFailure.checksumMissingForAsset ||
        UpdateFailure.checksumConflict when _win => _w('errNoChecksum', ''),
        UpdateFailure.versionNotHigher ||
        UpdateFailure.versionNameMismatch when _win => _w('errVersion', ''),
        _ => updateFailureText(t, f),
      };

  /// S3.11 item 5 — this host updates through the Windows installer.
  bool get _win => c.installed?.supportedAbis.any(isWindowsAbi) ?? false;

  /// The Windows wording of the steps (the shared strings speak of the
  /// Android installer and APK signatures).
  String _w(String key, String fallback) {
    if (!_win) return fallback;
    final code = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    final v = windowsUpdaterStrings[key]!;
    return v[code] ?? v['en']!;
  }


  List<Widget> _installBlock(AppStrings t, double s) {
    final failureText =
        c.failure == null ? null : _failText(t, c.failure!);
    switch (c.phase) {
      case UpdatePhase.downloading:
        final pct = ((c.progress ?? 0) * 100).floor().clamp(0, 100);
        return [
          _ProgressBar(value: c.progress ?? 0),
          SizedBox(height: 8 * s),
          _StatusText(
            key: const ValueKey('upd-progress'),
            text: c.cancelled ? t.updCancelling : t.updDownloading('$pct'),
            error: false,
          ),
          SizedBox(height: 12 * s),
          SettingActionButton(
            keyId: 'upd-cancel',
            label: t.updCancel,
            onTap: c.cancelDownload,
          ),
        ];
      case UpdatePhase.verifying:
        return [
          const _ProgressBar(value: 1),
          SizedBox(height: 8 * s),
          _StatusText(text: _w('verifying', t.updVerifying), error: false),
        ];
      case UpdatePhase.ready:
      case UpdatePhase.installing:
      case UpdatePhase.needsPermission:
        return [
          _StatusText(
            key: const ValueKey('upd-verified'),
            text: _w('verified', t.updVerified),
            error: false,
          ),
          if (c.phase == UpdatePhase.installing) ...[
            SizedBox(height: 8 * s),
            _StatusText(text: _w('opening', t.updOpeningInstaller), error: false),
          ],
          if (c.phase == UpdatePhase.ready && c.installerOpened) ...[
            SizedBox(height: 8 * s),
            _StatusText(
              key: const ValueKey('upd-installer-opened'),
              text: _w('opened', t.updInstallerOpened),
              error: false,
            ),
          ],
          if (c.phase == UpdatePhase.needsPermission) ...[
            SizedBox(height: 8 * s),
            _StatusText(
              key: const ValueKey('upd-permission-text'),
              text: failureText ?? t.updPermissionNeeded,
              error: true,
            ),
            SizedBox(height: 12 * s),
            SettingActionButton(
              keyId: 'upd-permission',
              label: t.updGrantPermission,
              onTap: c.openPermissionSettings,
            ),
          ],
          SizedBox(height: 12 * s),
          SettingActionButton(
            keyId: 'upd-install',
            label: t.updInstall,
            onTap: c.phase == UpdatePhase.installing ? () {} : c.install,
          ),
        ];
      case UpdatePhase.notUpgradeable:
        return [
          _StatusText(
            key: const ValueKey('upd-not-upgradeable'),
            text: t.updNotUpgradeable,
            error: true,
          ),
        ];
      default:
        final String? line;
        final bool lineIsError;
        switch (c.phase) {
          case UpdatePhase.paused:
            line = '${t.updPaused}${failureText == null ? '' : '\n$failureText'}';
            lineIsError = true;
          case UpdatePhase.cancelled:
            line = t.updCancelled;
            lineIsError = false;
          case UpdatePhase.installFailed:
          case UpdatePhase.error:
            line = failureText;
            lineIsError = true;
          default:
            line = null;
            lineIsError = false;
        }
        final resume = c.phase == UpdatePhase.paused ||
            c.phase == UpdatePhase.cancelled;
        return [
          if (line != null) ...[
            _StatusText(
              key: const ValueKey('upd-install-status'),
              text: line,
              error: lineIsError,
            ),
            SizedBox(height: 12 * s),
          ],
          SettingActionButton(
            keyId: 'upd-download',
            label: resume
                ? t.updResume
                : (c.phase == UpdatePhase.error ||
                          c.phase == UpdatePhase.installFailed)
                      ? t.updRetry
                      : t.updDownload,
            onTap: c.download,
          ),
        ];
    }
  }
}

class _StatusText extends StatelessWidget {
  const _StatusText({super.key, required this.text, required this.error});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: appContentDirection(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          text,
          textAlign: TextAlign.start,
          style: TextStyle(
            fontFamily: 'IRANYekanX',
            fontWeight: FontWeight.w500,
            fontSize: 12,
            height: 1.7,
            color: error
                ? AethColors.statusDisconnected
                : AethColors.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      key: const ValueKey('upd-progress'),
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 8,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: AethColors.bgScreen),
            FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: value.clamp(0.0, 1.0),
              child: ColoredBox(color: AethColors.accentConnected),
            ),
          ],
        ),
      ),
    );
  }
}

/// S3.11 items 5 + 10 — the Windows wording of the update steps (the
/// shared strings speak of the Android installer and APK signatures).
const windowsUpdaterStrings = <String, Map<String, String>>{
  'verifying': {
    'en': 'Checking the installer against the published SHA-256 and GitHub\'s digest…',
    'fa': 'در حال تطبیق نصب‌کننده با SHA-256 منتشرشده و چکیدهٔ GitHub…',
    'ru': 'Проверяем установщик по опубликованному SHA-256 и дайджесту GitHub…',
    'zh': '正在根据发布的 SHA-256 和 GitHub 摘要校验安装程序…',
    'tk': 'Gurnaýjy çap edilen SHA-256 we GitHub-yň jemi bilen barlanýar…',
  },
  'verified': {
    'en': 'Installer verified: it matches the published SHA-256 and GitHub\'s digest.',
    'fa': 'نصب‌کننده تأیید شد: با SHA-256 منتشرشده و چکیدهٔ GitHub یکسان است.',
    'ru': 'Установщик проверен: совпадает с опубликованным SHA-256 и дайджестом GitHub.',
    'zh': '安装程序已校验：与发布的 SHA-256 和 GitHub 摘要一致。',
    'tk': 'Gurnaýjy barlandy: çap edilen SHA-256 we GitHub-yň jemi bilen gabat gelýär.',
  },
  'opening': {
    'en': 'Starting the installer… AETHONE closes so its files can be replaced.',
    'fa': 'در حال اجرای نصب‌کننده… ایتن بسته می‌شود تا فایل‌هایش جایگزین شوند.',
    'ru': 'Запускаем установщик… AETHONE закроется, чтобы его файлы можно было заменить.',
    'zh': '正在启动安装程序… AETHONE 将关闭以便替换其文件。',
    'tk': 'Gurnaýjy işledilýär… Faýllaryny çalyşmak üçin AETHONE ýapylýar.',
  },
  'opened': {
    'en': 'The installer is running; confirm the Windows prompt (UAC) and follow it.',
    'fa': 'نصب‌کننده اجرا شد؛ پیام ویندوز (UAC) را تأیید کنید و مراحل را ادامه دهید.',
    'ru': 'Установщик запущен; подтвердите запрос Windows (UAC) и следуйте шагам.',
    'zh': '安装程序正在运行；请确认 Windows 提示（UAC）并按步骤操作。',
    'tk': 'Gurnaýjy işleýär; Windows-yň soragyny (UAC) tassyklaň we ädimlere eýeriň.',
  },
  'note': {
    'en': 'The installer asks Windows for permission (UAC); AETHONE closes while it installs and can be started again from its last page. The installer is not code-signed: SmartScreen may warn — the checksum above is what vouches for it.',
    'fa': 'نصب‌کننده از ویندوز اجازه می‌خواهد (UAC)؛ ایتن هنگام نصب بسته می‌شود و از صفحهٔ آخر نصب‌کننده دوباره باز می‌شود. نصب‌کننده امضای دیجیتال ندارد و ممکن است SmartScreen هشدار دهد — آنچه درستی آن را تضمین می‌کند checksum بالاست.',
    'ru': 'Установщик запрашивает разрешение Windows (UAC); на время установки AETHONE закрывается и может быть снова запущен с последней страницы установщика. Установщик не подписан: SmartScreen может предупредить — его подлинность подтверждает контрольная сумма выше.',
    'zh': '安装程序会向 Windows 请求权限（UAC）；安装期间 AETHONE 会关闭，可在安装程序最后一页重新启动。安装程序没有代码签名：SmartScreen 可能发出警告——上方的校验和才是它的可信依据。',
    'tk': 'Gurnaýjy Windows-dan rugsat soraýar (UAC); gurnalýan wagty AETHONE ýapylýar we gurnaýjynyň soňky sahypasyndan täzeden açylyp bilner. Gurnaýjynyň kod goly ýok: SmartScreen duýduryp biler — onuň dogrulygyny ýokardaky barlag jemi kepillendirýär.',
  },
  'install': {
    'en': 'Install update',
    'fa': 'نصب به‌روزرسانی',
    'ru': 'Установить обновление',
    'zh': '安装更新',
    'tk': 'Täzelenmäni gurna',
  },
  'errInstall': {
    'en': 'The installer did not start (was the Windows permission prompt declined?). Try again.',
    'fa': 'نصب‌کننده اجرا نشد (آیا پیام اجازهٔ ویندوز رد شد؟). دوباره امتحان کنید.',
    'ru': 'Установщик не запустился (запрос разрешения Windows был отклонён?). Попробуйте ещё раз.',
    'zh': '安装程序未能启动（是否拒绝了 Windows 权限提示？）。请重试。',
    'tk': 'Gurnaýjy işe girmedi (Windows-yň rugsat soragy ret edildimi?). Gaýtadan synanyşyň.',
  },
  'errNoAsset': {
    'en': 'This release has no Windows installer for this PC.',
    'fa': 'این انتشار نصب‌کنندهٔ ویندوز مناسب این رایانه را ندارد.',
    'ru': 'В этом выпуске нет установщика Windows для этого компьютера.',
    'zh': '此版本没有适用于这台电脑的 Windows 安装程序。',
    'tk': 'Bu çykarylyşda bu kompýuter üçin Windows gurnaýjysy ýok.',
  },
  'errNoChecksum': {
    'en': 'This release publishes no checksum for the installer — for your safety it will not be run.',
    'fa': 'این انتشار checksum نصب‌کننده را منتشر نکرده است — برای امنیت شما اجرا نمی‌شود.',
    'ru': 'Для установщика в этом выпуске не опубликована контрольная сумма — ради вашей безопасности он не будет запущен.',
    'zh': '此版本未发布安装程序的校验和——为了您的安全，不会运行它。',
    'tk': 'Bu çykarylyş gurnaýjy üçin barlag jemini çap etmeýär — howpsuzlygyňyz üçin ol işledilmez.',
  },
  'errVersion': {
    'en': 'This installer is not newer than the installed version.',
    'fa': 'این نصب‌کننده از نسخهٔ نصب‌شده جدیدتر نیست.',
    'ru': 'Этот установщик не новее установленной версии.',
    'zh': '此安装程序并不比已安装的版本更新。',
    'tk': 'Bu gurnaýjy gurnalan wersiýadan täze däl.',
  },
};
