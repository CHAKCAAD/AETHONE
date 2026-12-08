/// «تنظیمات ظاهری» — the appearance sub-page. Round 26 order: display
/// mode · app language · home look · protocol picker style · accent ·
/// animation (the patterns and map-location switches are retired).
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
import 'preview_picker.dart';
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
        // Round 26 — the owner's order: 1) display mode 2) app language
        // 3) home screen look 4) protocol picker style 5) accent colour
        // 6) animation. (The background-patterns and Look 2 map-location
        // switches are retired.)

        // ---- 1. Display mode (the owner's «انتخاب تم» design) ----
        SubSectionHeading(
          icon: AppAssets.iconMoon,
          title: strings.secThemeMode,
        ),
        const SubSectionGap.headingToCard(),
        SettingPreviewPicker<AethThemePick>(
          keyId: 'theme-pick',
          options: [
            for (final p in const [
              AethThemePick.light,
              AethThemePick.night,
              AethThemePick.auto,
            ])
              PreviewOption(
                value: p,
                label: switch (p) {
                  AethThemePick.light => strings.themePickLight,
                  AethThemePick.night => strings.themePickNight,
                  AethThemePick.auto => strings.themePickAuto,
                },
                preview: (u) => ThemeModePreview(pick: p, u: u),
              ),
          ],
          selected: store.themePick,
          onSelect: store.setThemePick,
        ),
        SizedBox(height: 8 * s),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 6 * s),
          child: SettingInfoText(strings.themeAutoNote),
        ),

        // ---- 2. App language ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconWebsite,
          title: strings.secAppLanguage,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(child: _LanguagePicker(store: store)),

        // ---- 3. Home screen look (same language as the owner's designs) ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconHome1,
          title: strings.secHomeLook,
        ),
        const SubSectionGap.headingToCard(),
        SettingPreviewPicker<HomeLook>(
          keyId: 'home-look',
          options: [
            for (final l in HomeLook.values)
              PreviewOption(
                value: l,
                label: l == HomeLook.one ? strings.lookOne : strings.lookTwo,
                preview: (u) => HomeLookStylePreview(look: l, u: u),
              ),
          ],
          selected: store.homeLook,
          onSelect: store.setHomeLook,
        ),

        // ---- 4. Protocol picker style (the owner's design; + «Button») ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconCategory,
          title: strings.secProtocolPicker,
        ),
        const SubSectionGap.headingToCard(),
        SettingPreviewPicker<ProtocolPickerStyle>(
          keyId: 'protocol-picker-style',
          options: [
            for (final st in ProtocolPickerStyle.values)
              PreviewOption(
                value: st,
                label: switch (st) {
                  ProtocolPickerStyle.tiles => strings.protoStyleTiles,
                  ProtocolPickerStyle.gallery => strings.protoStyleGallery,
                  ProtocolPickerStyle.button => strings.protoStyleButton,
                },
                preview: (u) => ProtocolStylePreview(style: st, u: u),
              ),
          ],
          selected: store.protocolPickerStyle,
          onSelect: store.setProtocolPickerStyle,
        ),

        // ---- 5. Accent colour ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconPalette,
          title: strings.secAccent,
          subtitle: strings.accentDesc,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(child: AccentPicker(store: store)),

        // ---- 6. Animation ----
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
              // Round 26 — four distinct motion characters (motion.dart):
              // Standard = Material 3 emphasized · Smooth = long
              // decelerating fades/slides · Dynamic = springs with
              // overshoot and scale · Minimal = short fades only.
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
              // The master kill-switch: ON = every animation in the app
              // stops instantly, whatever the style pick above.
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
