/// Family Shield — onboarding: what the shield does and does not do, then
/// the parent PIN (no default PIN exists), then the age profile. The
/// shield itself stays OFF until the parent switches it on.
library;

import 'package:flutter/material.dart';

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../shield/shield_controller.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import 'shield_pin_page.dart';
import 'shield_profile_page.dart';
import 'shield_widgets.dart';

class ShieldOnboardingPage extends StatefulWidget {
  const ShieldOnboardingPage({super.key, required this.store, required this.controller});

  final ConnectionStore store;
  final ShieldController controller;

  @override
  State<ShieldOnboardingPage> createState() => _ShieldOnboardingPageState();
}

class _ShieldOnboardingPageState extends State<ShieldOnboardingPage> {
  bool _done = false;

  ShieldController get _c => widget.controller;

  Future<void> _start() async {
    if (_c.pin?.set != true) {
      await shieldPush<bool>(
        context,
        widget.store,
        ShieldPinPage(store: widget.store, controller: _c, mode: ShieldPinMode.setup),
      );
      await _c.refresh();
      if (!mounted || _c.pin?.set != true) return;
    }
    if (_c.activeProfile == null) {
      await shieldPush<bool>(
        context,
        widget.store,
        ShieldProfilePage(store: widget.store, controller: _c, onboarding: true),
      );
      await _c.refresh();
      if (!mounted || _c.activeProfile == null) return;
    }
    setState(() => _done = true);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return SubPageFrame(
      store: widget.store,
      title: _done ? t.fsObDoneTitle : t.fsObTitle,
      subtitle: _done ? t.fsObDoneBody : null,
      icon: _done ? AppAssets.iconShieldTick : AppAssets.iconShieldPlus,
      children: () => _done ? _doneView(t) : _introView(t),
    );
  }

  List<Widget> _doneView(AppStrings t) => [
        const ShieldPriorityCard(),
        const SubSectionGap.cardToHeading(),
        SettingActionButton(
          keyId: 'shield-ob-finish',
          label: t.fsObFinish,
          onTap: () => Navigator.of(context).pop(),
        ),
      ];

  List<Widget> _introView(AppStrings t) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final points = [
      (AppAssets.iconOff, t.fsObPoint1),
      (AppAssets.iconWebsite, t.fsObPoint2),
      (AppAssets.iconLock1, t.fsObPoint3),
      (AppAssets.iconDangerTriangle, t.fsObPoint4),
    ];
    return [
      SubSectionCard(
        child: Directionality(
          textDirection: appContentDirection(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ShieldText(t.fsObBody),
              for (final (icon, text) in points) ...[
                SizedBox(height: 12 * s),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SettingsIconBox(
                      asset: icon,
                      size: 32 * s,
                      glyph: 16 * s,
                      color: AethColors.accentContainer,
                      glyphColor: AethColors.accentInk,
                    ),
                    SizedBox(width: 10 * s),
                    Expanded(child: ShieldText(text, secondary: true, size: 11.5)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      const SubSectionGap.cardToHeading(),
      SettingActionButton(keyId: 'shield-ob-start', label: t.fsObStart, onTap: _start),
    ];
  }
}
