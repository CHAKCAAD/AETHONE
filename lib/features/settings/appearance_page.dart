/// «تنظیمات ظاهری» — the appearance sub-page: the home look (the two
/// designs of §11.2), the motion style, and the v4.22 background-patterns
/// switch every page honors.
///
/// v4.25 — the owner's «انیمیشن‌های اختصاصی» round: the style picker now
/// offers ALL FOUR personalities (استاندارد SILK · نرم TIDE · پویا SPRING ·
/// حداقلی BLINK — each with its own choreography, see [MotionRecipe]) and
/// the section gains the master kill-switch row «خاموش کردن همهٔ
/// انیمیشن‌ها»: flipping it clamps the whole app to [MotionStyle.off]
/// instantly (the pick itself stays remembered — flipping back restores
/// it).
library;

import 'package:flutter/material.dart';

import '../../../connection/connection_store.dart';
import '../../../core/app_assets.dart';
import '../../../core/app_theme.dart';
import '../../../core/design_tokens.dart';
import '../../../core/motion.dart';
import '../../../l10n/app_strings.dart';
import '../onboarding/login_steps.dart' show LoginFlagButton;
import 'accent_picker.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class AppearanceSettingsPage extends StatelessWidget {
  const AppearanceSettingsPage({super.key, required this.store});

  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return SubPageFrame(
      store: store,
      title: strings.settingsLookLangTitle,
      icon: AppAssets.iconPalette,
      subtitle: strings.settingsLookLangSub,
      children: () => [
        // ---- Section: the display mode (night / light / AUTO) ----
        // v4.40 (owner round 15: «یه مکانیزم میخوام برای حالت دارک و لایت
        // اضافه کنی به اسم حالت خودکار و به تنظیمات ضاهری اضافه کنی»).
        SubSectionHeading(
          icon: AppAssets.iconMoon,
          title: strings.secThemeMode,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Redesign: radio-style selection cards with the set's own
              // moon / sun / watch glyphs (was a row of plain pills).
              SettingChoiceCards<AethThemePick>(
                keyId: 'theme-pick',
                options: [
                  ChoiceOption(
                    value: AethThemePick.night,
                    label: strings.themePickNight,
                    description: strings.themePickNightDesc,
                    icon: AppAssets.iconMoon,
                  ),
                  ChoiceOption(
                    value: AethThemePick.light,
                    label: strings.themePickLight,
                    description: strings.themePickLightDesc,
                    icon: AppAssets.iconSun1,
                  ),
                  ChoiceOption(
                    value: AethThemePick.auto,
                    label: strings.themePickAuto,
                    description: strings.themePickAutoDesc,
                    icon: AppAssets.iconWatch1,
                  ),
                ],
                selected: store.themePick,
                onSelect: store.setThemePick,
              ),
              const SubSectionDivider(),
              SettingInfoText(strings.themeAutoNote),
            ],
          ),
        ),

        // ---- Section: the dynamic accent (blue-identity redesign) ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconPalette,
          title: strings.secAccent,
          subtitle: strings.accentDesc,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(child: AccentPicker(store: store)),

        // ---- Section: the home screen look ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconHome1,
          title: strings.secHomeLook,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          // Redesign: selection cards with a compact visual preview of
          // each home layout.
          child: SettingChoiceCards<HomeLook>(
            keyId: 'home-look',
            options: [
              ChoiceOption(
                value: HomeLook.one,
                label: strings.lookOne,
                preview: const HomeLookPreview(look: HomeLook.one),
              ),
              ChoiceOption(
                value: HomeLook.two,
                label: strings.lookTwo,
                preview: const HomeLookPreview(look: HomeLook.two),
              ),
            ],
            selected: store.homeLook,
            onSelect: store.setHomeLook,
          ),
        ),

        // ---- Section: animation ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconActivity4,
          title: strings.secMotion,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // v4.25 — the four styles; each one is a distinct personality
              // (rise/zoom/curve/stagger/sway all differ — motion.dart).
              SettingSegmented<MotionStyle>(
                keyId: 'motion',
                options: [
                  (MotionStyle.standard, strings.motionStandard),
                  (MotionStyle.smooth, strings.motionSmooth),
                  (MotionStyle.dynamic, strings.motionDynamic),
                  (MotionStyle.minimal, strings.motionMinimal),
                ],
                selected: store.animationStyle,
                onSelect: store.setMotionStyle,
              ),
              const SubSectionGap.betweenRows(),
              // v4.25 — the master kill-switch (owner: «یه دکمه هم برای
              // خاموش کردن همه انیمیشن ها بزار»): ON = every animation in
              // the app stops instantly, whatever the style pick above.
              SettingToggleRow(
                keyId: 'animations-off',
                icon: AppAssets.iconCloseCircle,
                title: strings.animationsOffTitle,
                description: strings.animationsOffDesc,
                value: !store.animationsEnabled,
                onChanged: (off) => store.setAnimationsEnabled(!off),
              ),
            ],
          ),
        ),

        // ---- Section: background patterns ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconPalette,
          title: strings.secPatterns,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: SettingToggleRow(
            keyId: 'show-patterns',
            icon: AppAssets.iconPalette,
            title: strings.showPatterns,
            description: strings.showPatternsDesc,
            value: store.showPatterns,
            onChanged: store.setShowPatterns,
          ),
        ),

        // ---- Section: home map (Look 2) ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconLocation,
          title: strings.secHomeMap,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: SettingToggleRow(
            keyId: 'home-map-device',
            icon: AppAssets.iconLocation,
            title: strings.homeMapDeviceTitle,
            description: strings.homeMapDeviceDesc,
            value: store.homeMapDeviceLocation,
            onChanged: store.setHomeMapDeviceLocation,
          ),
        ),

        // v1.1.0 (settings redesign) — the language page folds in here,
        // with the login's own flag buttons (color = picked, gray = not).
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconWebsite,
          title: strings.secAppLanguage,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(child: _LanguagePicker(store: store)),
      ],
    );
  }
}

class _LanguagePicker extends StatelessWidget {
  const _LanguagePicker({required this.store});

  final ConnectionStore store;

  static const List<(String, String, String)> _langs = [
    ('ir', 'fa', 'فارسی'),
    ('us', 'en', 'English'),
    ('tm', 'tk', 'Türkmen'),
    ('ru', 'ru', 'Русский'),
    ('cn', 'zh', '中文'),
  ];

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final current = store.appLocale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Directionality(
          textDirection: appContentDirection(context),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final (flag, code, name) in _langs)
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LoginFlagButton(
                          keyId: 'settings-lang-$code',
                          code: flag,
                          selected: current == code,
                          onTap: () => store.setAppLocale(code),
                        ),
                        SizedBox(height: 6 * s),
                        Text(
                          name,
                          style: TextStyle(
                            fontFamily: 'IRANYekanX',
                            fontWeight: current == code
                                ? FontWeight.w700
                                : FontWeight.w400,
                            fontSize: 11 * s,
                            color: current == code
                                ? AethColors.textPrimary
                                : AethColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SubSectionDivider(),
        SettingToggleRow(
          keyId: 'lang-system',
          icon: AppAssets.iconSetting,
          title: strings.langSystem,
          description: strings.langDesc,
          value: current == null,
          onChanged: (on) => store.setAppLocale(
            on ? null : Localizations.localeOf(context).languageCode,
          ),
        ),
      ],
    );
  }
}

/// A compact, schematic preview of a home layout (redesign): look 1 = the
/// centered hero + pill + card stack; look 2 = the map-topped canvas with
/// the big connect button and the bottom sheet. Drawn from the live
/// palette, so it follows mode and accent.
class HomeLookPreview extends StatelessWidget {
  const HomeLookPreview({super.key, required this.look});

  final HomeLook look;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final w = 54 * s;
    final h = 78 * s;
    final ink = AethColors.textSecondary.withValues(alpha: 0.35);
    Widget bar(double width, double height, Color c) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(height / 2),
      ),
    );
    return Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: AethColors.bgScreen,
        borderRadius: BorderRadius.circular(10 * s),
        border: Border.all(color: AethColors.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: look == HomeLook.one
          ? Column(
              children: [
                SizedBox(height: 10 * s),
                Container(
                  width: 22 * s,
                  height: 22 * s,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: AethColors.accentConnectedGradient,
                  ),
                ),
                SizedBox(height: 6 * s),
                bar(26 * s, 5 * s, AethColors.accentConnected),
                const Spacer(),
                bar(40 * s, 9 * s, ink),
                SizedBox(height: 4 * s),
                bar(40 * s, 9 * s, ink),
                SizedBox(height: 7 * s),
              ],
            )
          : Column(
              children: [
                // the map band
                Container(
                  height: 30 * s,
                  width: double.infinity,
                  color: AethColors.accentConnected.withValues(alpha: 0.10),
                  alignment: Alignment.center,
                  child: Container(
                    width: 6 * s,
                    height: 6 * s,
                    decoration: BoxDecoration(
                      color: AethColors.accentConnected,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                Transform.translate(
                  offset: Offset(0, -6 * s),
                  child: Container(
                    width: 24 * s,
                    height: 24 * s,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8 * s),
                      gradient: AethColors.accentConnectedGradient,
                    ),
                  ),
                ),
                const Spacer(),
                Container(
                  height: 18 * s,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AethColors.cardDark,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(8 * s),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
