/// «تنظیمات امنیت» — the security sub-page (v4.22): the Kill Switch
/// preference (the status card's own source) with its honest caption, and
/// the diagnostics block (the core-log viewer's second entry point — the
/// first sits on the settings main page).
library;

import 'package:flutter/material.dart';

import '../../../connection/connection_store.dart';
import '../../../core/app_assets.dart';
import '../../../core/design_tokens.dart';
import '../../../core/motion.dart';
import '../../../l10n/app_strings.dart';
import 'settings_screen.dart';
import 'protection_section.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class SecuritySettingsPage extends StatelessWidget {
  const SecuritySettingsPage({super.key, required this.store});

  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return SubPageFrame(
      store: store,
      title: strings.settingsSecurity,
      icon: AppAssets.iconSecuritySafe,
      subtitle: strings.settingsSecuritySub,
      children: () => [
        // ---- Section: Kill Switch ----
        SubSectionHeading(
          icon: AppAssets.iconSecuritySafe,
          title: strings.secKillSwitch,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: SettingToggleRow(
            keyId: 'kill-switch',
            icon: AppAssets.iconOff,
            title: strings.secKillSwitch,
            description: strings.killSwitchDesc,
            value: store.killSwitch,
            onChanged: store.setKillSwitch,
          ),
        ),

        // ---- Security Phase 1: what is really enforced (Android) ----
        SizedBox(height: 16 * s),
        ProtectionSection(killSwitch: store.killSwitch),

        // ---- Section: diagnostics ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconActivity4,
          title: strings.secDiagnostics,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: SettingNavRow(
            keyId: 'core-log',
            icon: AppAssets.iconInformationCircle,
            title: strings.coreLogTitle,
            // v4.25 — the style-personal route. v5.3 — no pattern params
            // (the page carries no patterns: home + speed test only).
            onTap: () => Navigator.of(context).push(
              aethPageRoute<void>(
                style: store.effectiveMotionStyle(context),
                builder: (_) => CoreLogPage(
                  style: store.effectiveMotionStyle(context),
                  store: store,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
