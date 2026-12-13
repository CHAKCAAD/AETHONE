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
  UpdateFailure.versionNotHigher => t.updErrVersion,
  UpdateFailure.multipleSigners ||
  UpdateFailure.signerMismatch => t.updErrSigner,
  UpdateFailure.installedSignerNotPinned => t.updErrInstalledSigner,
  UpdateFailure.storage => t.updErrStorage,
  UpdateFailure.installFailed => t.updErrInstall,
  UpdateFailure.unsupported => t.updErrUnsupported,
};

class _UpdatesSettingsPageState extends State<UpdatesSettingsPage> {
  UpdateController get c => widget.controller ?? UpdateController.instance;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    c.load();
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    super.dispose();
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

    String? status;
    var statusIsError = false;
    switch (phase) {
      case UpdatePhase.checking:
        status = t.updChecking;
      case UpdatePhase.upToDate:
        status = t.updUpToDate;
      case UpdatePhase.error:
        status = updateFailureText(t, c.failure ?? UpdateFailure.network);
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

        // ---- Section: release notes ----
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

        // ---- Section: download & install (Android) ----
        if (c.canInstall && showUpdate && c.result?.apkAsset != null) ...[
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
                ..._installBlock(t, s),
                SizedBox(height: 12 * s),
                SettingInfoText(t.updInstallNote),
                SizedBox(height: 8 * s),
                SettingInfoText(t.updOldKeyNote),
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
      ],
    );
  }

  List<Widget> _installBlock(AppStrings t, double s) {
    switch (c.phase) {
      case UpdatePhase.downloading:
        final pct = ((c.progress ?? 0) * 100).floor().clamp(0, 100);
        return [
          _ProgressBar(value: c.progress ?? 0),
          SizedBox(height: 8 * s),
          _StatusText(text: t.updDownloading('$pct'), error: false),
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
          _StatusText(text: t.updVerifying, error: false),
        ];
      case UpdatePhase.ready:
      case UpdatePhase.installing:
      case UpdatePhase.needsPermission:
        return [
          _StatusText(
            key: const ValueKey('upd-verified'),
            text: t.updVerified,
            error: false,
          ),
          if (c.phase == UpdatePhase.needsPermission) ...[
            SizedBox(height: 8 * s),
            _StatusText(text: t.updPermissionNeeded, error: true),
            SizedBox(height: 12 * s),
            SettingActionButton(
              keyId: 'upd-permission',
              label: t.updGrantPermission,
              onTap: c.service.platform.openInstallPermissionSettings,
            ),
          ],
          SizedBox(height: 12 * s),
          SettingActionButton(
            keyId: 'upd-install',
            label: t.updInstall,
            onTap: c.phase == UpdatePhase.installing ? () {} : c.install,
          ),
        ];
      default:
        return [
          if (c.cancelled) ...[
            _StatusText(text: t.updCancelled, error: false),
            SizedBox(height: 12 * s),
          ],
          SettingActionButton(
            keyId: 'upd-download',
            label: c.phase == UpdatePhase.error ? t.updRetry : t.updDownload,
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
