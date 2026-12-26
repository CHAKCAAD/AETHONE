/// «تنظیمات عمومی» — the general sub-page. v4.40 (owner round 15: «قسمت
/// تنطیمات عمومی واقعا تنطیمات زیادی رو ارایه نمیکنه. باید یه سری
/// تنطیمات به این بخش اضافه کنیم»): the page now carries REAL settings —
/// the desktop close behavior (the ask-dialog's remembered pick, the
/// round-15 decree), the login auto-start, and the reset-to-defaults —
/// beside the standing version row. The v4.35 About card (beta window:
/// the version row only) stays as shipped.
library;

import 'dart:io';

import 'package:flutter/material.dart';

import 'package:url_launcher/url_launcher.dart';

import '../../../connection/auto_start_controller.dart';
import '../../../connection/connection_state.dart';
import '../../../connection/connection_store.dart';
import '../../../connection/desktop_window.dart';
import '../../../core/app_assets.dart';
import '../../../core/app_meta.dart';
import '../../../core/design_tokens.dart';
import '../../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'settings_screen.dart' show CoreLogPage;
import 'subpage_frame.dart';
import '../../core/motion.dart';

class GeneralSettingsPage extends StatefulWidget {
  const GeneralSettingsPage({super.key, required this.store, this.autoStart});

  final ConnectionStore store;

  /// The shared login auto-start state (test seam; null = the app's one —
  /// the Telegram Proxy page shows the same switch).
  final AutoStartController? autoStart;

  @override
  State<GeneralSettingsPage> createState() => _GeneralSettingsPageState();
}

class _GeneralSettingsPageState extends State<GeneralSettingsPage> {
  static bool get _isDesktop => Platform.isLinux || Platform.isWindows;
  static bool get _isAndroid => Platform.isAndroid;

  AutoStartController get _auto => widget.autoStart ?? AutoStartController.instance;

  @override
  void initState() {
    super.initState();
    if (_isDesktop) {
      _auto.addListener(_onAuto);
      _auto.ensureLoaded();
    }
  }

  @override
  void dispose() {
    _auto.removeListener(_onAuto);
    super.dispose();
  }

  void _onAuto() {
    if (mounted) setState(() {});
  }

  /// One state for every auto-start switch (AutoStartController): a
  /// refused write rolls the switch back and says why.
  Future<void> _writeAutoStart(bool enabled) async {
    final e = await _auto.set(enabled);
    if (e != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${AppStrings.of(context).autoStartFailed}: $e'),
        ),
      );
    }
  }

  /// v1.0.0 (round 18) — the About-card link rows open EXTERNALLY (the
  /// openTelegramChannel precedent: never an in-app webview).
  Future<void> _openLink(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      // no handler on the device — the honest no-op (the row stays a row)
    }
  }

  Future<void> _confirmReset() async {
    final strings = AppStrings.of(context);
    // v1.0.2 — the app's OWN style-aware dialog transition (fade + a soft
    // 0.94→1 zoom; OFF lands instantly) — was Material's default, the
    // audit's «دیالوگ تأیید ریست بی‌شخصیت» finding.
    final confirmed = await showAethDialog<bool>(
      context: context,
      style: widget.store.effectiveMotionStyle(context),
      builder: (dialogContext) => _ResetConfirmDialog(strings: strings),
    );
    if (confirmed != true) return;
    widget.store.resetToDefaults();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return SubPageFrame(
      store: widget.store,
      title: strings.settingsGeneral,
      icon: AppAssets.iconFilter5,
      subtitle: strings.settingsAboutSub,
      children: () => [
        // ---- Section: about the app ----
        SubSectionHeading(
          icon: AppAssets.iconInformationCircle,
          title: strings.secAbout,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingNavRow(
                keyId: 'app-version',
                icon: AppAssets.iconSetting,
                title: strings.appVersionLabel,
                // v1.0.0 (round 18): «در قسمت تنظیمات عمومی نسخه برنامه
                // رو بنویس طبیعتا نسخه 1.0.0 باید باشه» — the REAL number
                // (kept locked to pubspec by app_meta_test).
                trailingValue: appVersion,
                chevron: false,
                onTap: () {}, // a value row — not a navigation target
              ),
              const SubSectionDivider(),
              // v1.0.0 (round 18) — «آدرس ریپو رو اضافه کن»: the repo row
              // (the committed GitHub logo rides it).
              SettingNavRow(
                keyId: 'repository',
                icon: AppAssets.logoGithub,
                title: strings.githubRow,
                trailingValue: 'CHAKCAAD/AETHONE',
                chevron: false,
                onTap: () => _openLink(repositoryUrl),
              ),
              const SubSectionDivider(),
              // «آدرس تلگرام: t.me/AETHONE … برای تلگرام از آیکون: Send 3
              // استفاده کن» — the owner-named glyph.
              SettingNavRow(
                keyId: 'telegram',
                icon: AppAssets.iconSend3,
                title: strings.telegramRow,
                trailingValue: '@AETHONE',
                chevron: false,
                onTap: () => _openLink(telegramChannelUrl),
              ),
              const SubSectionDivider(),
              // «آدرس اینستاگرام … برای اینستاگرام از Instagram.svg استفاده
              // کن که توی پوشه آیکون های اپ هست».
              SettingNavRow(
                keyId: 'instagram',
                icon: AppAssets.iconInstagram,
                title: strings.instagramRow,
                trailingValue: '@aethoneiran',
                chevron: false,
                onTap: () => _openLink(instagramUrl),
              ),
            ],
          ),
        ),

        // ---- Section: notifications (owner round 17, item 12) ----
        // «این قابلیت رو اضافه کن که کاربر بتونه از نوتیفیکشن اتصال رو
        // قطع کنه» — the connection notification now carries the
        // Disconnect action; the section states it (Android shows the
        // notification reality, the desktop shows the tray reality — one
        // description covers both).
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconNotification,
          title: strings.secNotifications,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingNavRow(
                keyId: 'connection-notification',
                icon: _isAndroid
                    ? AppAssets.iconNotification
                    : AppAssets.iconShieldTick,
                title: strings.notificationsRow,
                trailingValue: strings.notificationsOn,
                chevron: false,
                onTap: () {}, // a value row — not a navigation target
              ),
              const SubSectionDivider(),
              SettingInfoText(strings.notificationsComing),
            ],
          ),
        ),

        // ---- Section: the desktop close behavior (owner round 15) ----
        if (_isDesktop) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconCloseCircle,
            title: strings.secCloseBehavior,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingPills<CloseBehavior>(
                  keyId: 'close-behavior',
                  options: [
                    (CloseBehavior.ask, strings.closeBehaviorAsk),
                    (CloseBehavior.tray, strings.closeBehaviorTray),
                    (CloseBehavior.close, strings.closeBehaviorClose),
                  ],
                  selected: widget.store.closeBehavior,
                  onSelect: widget.store.setCloseBehavior,
                ),
                const SubSectionDivider(),
                SettingInfoText(strings.closeBehaviorDesc),
              ],
            ),
          ),
        ],

        // ---- Section: the login auto-start (desktop) ----
        if (_isDesktop) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconActivity4,
            title: strings.secAutoStart,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: SettingToggleRow(
              keyId: 'auto-start',
              icon: AppAssets.iconShieldStar,
              title: strings.autoStartTitle,
              description: strings.autoStartDesc,
              value: _auto.value,
              onChanged: _writeAutoStart,
            ),
          ),
        ],

        // ---- Section: support & diagnostics (v1.1.0 — moved here from
        // the settings main page: the core log + the two core repos) ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconActivity4,
          title: strings.settingsSupportSection,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Connection details — open the sheet by itself on every
              // connect (the summary under the status pill always opens it).
              SettingToggleRow(
                keyId: 'connection-details-on-connect',
                icon: AppAssets.iconInformationCircle,
                title: strings.cdAutoShowTitle,
                description: strings.cdAutoShowDesc,
                value: widget.store.showConnectionDetailsOnConnect,
                onChanged: widget.store.setShowConnectionDetailsOnConnect,
              ),
              const SubSectionDivider(),
              SettingNavRow(
                keyId: 'core-log',
                icon: AppAssets.iconInformationCircle,
                title: strings.coreLogTitle,
                description: strings.coreLogOpen,
                onTap: () => Navigator.of(context).push(
                  aethPageRoute<void>(
                    style: widget.store.effectiveMotionStyle(context),
                    builder: (_) => CoreLogPage(
                      style: widget.store.effectiveMotionStyle(context),
                      store: widget.store,
                    ),
                  ),
                ),
              ),
              const SubSectionDivider(),
              SettingNavRow(
                keyId: 'repo-zeptun',
                icon: AppAssets.logoGithub,
                title: 'Zeptun Tunnel',
                trailingValue: 'Noisemux/zeptun',
                chevron: false,
                onTap: () => _openLink(zeptunRepoUrl),
              ),
              const SubSectionDivider(),
              SettingNavRow(
                keyId: 'repo-aether',
                icon: AppAssets.logoGithub,
                title: 'Aether Core',
                trailingValue: 'CluvexStudio/Aether',
                chevron: false,
                onTap: () => _openLink(aetherRepoUrl),
              ),
            ],
          ),
        ),

        // ---- Section: reset to defaults ----
        SizedBox(height: 24 * s),
        SubSectionHeading(icon: AppAssets.iconRedo, title: strings.secReset),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: SettingNavRow(
            keyId: 'reset-settings',
            icon: AppAssets.iconRedo,
            title: strings.resetTitle,
            description: strings.resetDesc,
            onTap: _confirmReset,
          ),
        ),
      ],
    );
  }
}

/// The thin channel proxy for the two auto-start methods (kept here so the
/// page reads as UI; the window bridge owns the other channel traffic).
class MethodChannelProxy {
  const MethodChannelProxy();

  Future<bool> autoStartStatus() async =>
      await DesktopWindowChannel.invokeBool('autoStartStatus', 'enabled');

  Future<void> setAutoStart(bool enabled) async =>
      await DesktopWindowChannel.invokeVoid('setAutoStart', {
        'enabled': enabled,
      });
}

/// The reset confirm — the app's own dialog language (matches the close
/// ask-dialog of the round-15 decree).
class _ResetConfirmDialog extends StatelessWidget {
  const _ResetConfirmDialog({required this.strings});

  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      // v1.0.2 — the content follows the app's own locale.
      textDirection: appContentDirection(context),
      child: Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          width: 326 * s,
          padding: EdgeInsets.all(20 * s),
          decoration: BoxDecoration(
            color: AethColors.cardDark,
            borderRadius: BorderRadius.circular(21 * s),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                strings.resetTitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 16 * s,
                  color: AethColors.textPrimary,
                ),
              ),
              SizedBox(height: 6 * s),
              Text(
                strings.resetConfirmBody,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w400,
                  fontSize: 12 * s,
                  color: AethColors.textSecondary,
                ),
              ),
              SizedBox(height: 18 * s),
              GestureDetector(
                key: const ValueKey('reset-confirm-yes'),
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(true),
                child: Container(
                  height: 44 * s,
                  decoration: BoxDecoration(
                    color: AethColors.statusDisconnected,
                    borderRadius: BorderRadius.circular(14 * s),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    strings.resetConfirmYes,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontWeight: FontWeight.w700,
                      fontSize: 13 * s,
                      color: AethColors.onPillDisconnected,
                    ),
                  ),
                ),
              ),
              SizedBox(height: 12 * s),
              GestureDetector(
                key: const ValueKey('reset-confirm-no'),
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(false),
                child: Container(
                  height: 44 * s,
                  decoration: BoxDecoration(
                    color: AethColors.sheetDescCard,
                    borderRadius: BorderRadius.circular(14 * s),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    strings.closeDialogCancel,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontWeight: FontWeight.w700,
                      fontSize: 13 * s,
                      color: AethColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
