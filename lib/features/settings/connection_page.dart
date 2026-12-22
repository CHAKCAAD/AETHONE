/// «تنظیمات اتصال» — the connection sub-page: the connection mode
/// (تونل/پروکسی — the same segment look the protocol page uses) and the
/// entry row into the Aether core page (the owner's fragment/TLS layer).
///
/// v4.40 (owner round 15: «صمت حالت پروتکل در تنظیمات اتصال برنامه رو
/// کلا حذف کن») — the AUTO/SMART protocol-mode section is GONE from this
/// page (and from the wizard's step 4): the setting no longer has any
/// picker; the engine keeps its persisted value.
///
/// v4.31c — the family-leg section MOVED OUT (owner round 8: «قسمت پایه
/// حالت های ترکیبی باید توی زیرمجموعه تنطیمات تور و سایفون قرار بگیره»):
/// the base of the combined modes lives on the TOR and PSIPHON pages now,
/// one pick per family — where the modes it configures actually live.
library;

import 'package:flutter/material.dart';

import '../../../connection/connection_store.dart';
import '../../../connection/connection_state.dart';
import '../../../core/app_assets.dart';
import '../../../core/design_tokens.dart';
import '../../../l10n/app_strings.dart';
import '../../core/motion.dart';
import 'auto_engine_page.dart';
import 'shadow_mode_page.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class ConnectionSettingsPage extends StatelessWidget {
  const ConnectionSettingsPage({super.key, required this.store});

  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return SubPageFrame(
      store: store,
      title: strings.settingsConnSecTitle,
      icon: AppAssets.iconLock1,
      subtitle: strings.settingsConnSecSub,
      children: () => [
        // IAPE — the intelligent Auto engine (policy, what it learned,
        // clear history). Manual protocol selection stays on the sheet.
        SubSectionHeading(
          icon: AppAssets.iconActivity4,
          title: strings.autoEngineTitle,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: SettingNavRow(
            keyId: 'auto-engine',
            icon: AppAssets.iconActivity4,
            title: strings.autoEngineTitle,
            description: strings.autoEngineSub,
            onTap: () => Navigator.of(context).push(
              aethPageRoute<void>(
                style: store.effectiveMotionStyle(context),
                builder: (_) => AutoEngineSettingsPage(store: store),
              ),
            ),
          ),
        ),
        SizedBox(height: 24 * s),
        // Shadow Mode — background, read-only evaluation of the routes the
        // live session exposes (docs/shadow-mode.md). Observes; never acts.
        SubSectionHeading(
          icon: AppAssets.iconScan1,
          title: strings.shadowTitle,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: SettingNavRow(
            keyId: 'shadow-mode',
            icon: AppAssets.iconScan1,
            title: strings.shadowTitle,
            description: strings.shadowSub,
            onTap: () => Navigator.of(context).push(
              aethPageRoute<void>(
                style: store.effectiveMotionStyle(context),
                builder: (_) => ShadowModeSettingsPage(store: store),
              ),
            ),
          ),
        ),
        SizedBox(height: 24 * s),
        // v1.1.0 (settings redesign) — the security page folds in here:
        // Kill Switch is a connection decision, one tap from the mode.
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
        SizedBox(height: 24 * s),
        // ---- Section: connection mode (تونل/پروکسی) ----
        SubSectionHeading(
          icon: AppAssets.iconPassword1,
          title: strings.sheetHeadingMode,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          // Round 27 (item 4) — the Appearance page's segmented track
          // (the Animation section's selection treatment).
          child: SettingSegmented<ConnectionMode>(
            keyId: 'conn-mode',
            options: [
              (ConnectionMode.tunnel, strings.modeTunnel),
              (ConnectionMode.proxy, strings.modeProxy),
            ],
            selected: store.connectionMode,
            onSelect: store.setConnectionMode,
            slotKeyOf: (m) => 'conn-mode-${m.name}',
          ),
        ),
      ],
    );
  }
}
