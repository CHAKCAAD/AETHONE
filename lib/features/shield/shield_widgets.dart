/// Family Shield — the shared pieces of the shield pages, drawn with the
/// default branch's settings design system (SubPageFrame, SubSectionCard,
/// SettingRowLayout / SettingsMetrics, the accent-container chips, AethSwitch,
/// the settings dialog) and only the app's own linear icon set.
library;

import 'package:flutter/material.dart';

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../shield/shield_client.dart';
import '../../shield/shield_controller.dart';
import '../../shield/shield_models.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import 'shield_pin_page.dart';

/// Pushes a shield page with the app's one page-route factory.
Future<T?> shieldPush<T>(BuildContext context, ConnectionStore store, Widget page) {
  return Navigator.of(context).push<T>(
    aethPageRoute<T>(style: store.effectiveMotionStyle(context), builder: (_) => page),
  );
}

/// The unlock hook every gated call gets: pushes the parent-lock page in
/// unlock mode (pattern, a legacy PIN, or biometrics when enabled) and
/// answers whether a session opened.
ShieldUnlock shieldUnlocker(BuildContext context, ShieldController c, ConnectionStore store) {
  return () async {
    if (!context.mounted) return false;
    final ok = await shieldPush<bool>(
      context,
      store,
      ShieldPinPage(store: store, controller: c, mode: ShieldPinMode.unlock),
    );
    return ok == true && c.hasSession;
  };
}

/// One line telling the parent what a call did (live apply / next connect /
/// the localized error).
String shieldAnswerText(AppStrings t, ShieldAnswer a) {
  if (!a.ok) return t.fsError(a.error, a.detail);
  final applied = a['applied'];
  if (applied == 'ok') return t.fsAppliedLive;
  if (applied == null || applied == 'not-running') return t.fsSavedNextConnect;
  return t.fsApplyFailed('$applied');
}

void shieldToast(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)
    ?..removeCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// State → glyph + accent + words.
({String icon, Color color, String title, String desc}) shieldStateLook(AppStrings t, ShieldUiState s) {
  return switch (s) {
    ShieldUiState.protected => (
        icon: AppAssets.iconShieldTick,
        color: AethColors.accentConnected,
        title: t.fsStateProtected,
        desc: t.fsStateProtectedDesc,
      ),
    ShieldUiState.degraded => (
        icon: AppAssets.iconDangerTriangle,
        color: AethColors.autoShieldAmber,
        title: t.fsStateDegraded,
        desc: t.fsStateDegradedDesc,
      ),
    ShieldUiState.inactive => (
        icon: AppAssets.iconShield1,
        color: AethSurface.inkSecondary,
        title: t.fsStateInactive,
        desc: t.fsStateInactiveDesc,
      ),
    ShieldUiState.validationFailed => (
        icon: AppAssets.iconShieldCross,
        color: AethColors.statusDisconnected,
        title: t.fsStateFailed,
        desc: t.fsStateFailedDesc,
      ),
  };
}

/// The soft container behind a state's glyph (accent / amber / red / quiet).
Color shieldStateContainer(ShieldUiState st) => switch (st) {
      ShieldUiState.protected => AethColors.accentContainer,
      ShieldUiState.degraded => AethColors.autoShieldAmber.withValues(alpha: 0.16),
      ShieldUiState.validationFailed => AethColors.statusDisconnected.withValues(alpha: 0.14),
      ShieldUiState.inactive => AethSurface.inset,
    };

/// The status card (settings redesign language): the state glyph in the
/// login's rounded icon box on its state container, the title + a state
/// chip, the description, and every reason on a hairline-separated list.
class ShieldStatusCard extends StatelessWidget {
  const ShieldStatusCard({super.key, required this.status});

  final ShieldStatusView status;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final look = shieldStateLook(t, status.state);
    final glyphInk = status.state == ShieldUiState.protected ? AethColors.accentInk : look.color;
    final titleInk = status.state == ShieldUiState.inactive ? AethSurface.ink : look.color;
    final recipe = MotionScope.of(context).recipe;
    return SubSectionCard(
      key: ValueKey('shield-status-${status.state.name}'),
      padding: EdgeInsets.all(SettingsMetrics.lg * s),
      child: Directionality(
        textDirection: appContentDirection(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AnimatedContainer(
                  duration: Duration(milliseconds: recipe.controlMs),
                  curve: ClampedCurve(recipe.controlCurve),
                  decoration: BoxDecoration(
                    color: shieldStateContainer(status.state),
                    borderRadius: BorderRadius.circular(17 * s),
                  ),
                  child: SettingsIconBox(
                    asset: look.icon,
                    size: 56 * s,
                    glyph: 28 * s,
                    color: const Color(0x00000000),
                    glyphColor: glyphInk,
                  ),
                ),
                SizedBox(width: SettingsMetrics.md * s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        look.title,
                        key: const ValueKey('shield-status-title'),
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontWeight: FontWeight.w700,
                          fontSize: 16 * s,
                          height: 1.35,
                          color: titleInk,
                        ),
                      ),
                      SizedBox(height: 3 * s),
                      Text(look.desc, style: settingsDescStyle(s)),
                    ],
                  ),
                ),
              ],
            ),
            if (status.reasons.isNotEmpty) ...[
              const SubSectionDivider(),
              Text(t.fsReasonsTitle, style: settingsTitleStyle(s).copyWith(fontSize: 12 * s)),
              for (final r in status.reasons)
                Padding(
                  key: ValueKey('shield-reason-${r.key}'),
                  padding: EdgeInsets.only(top: SettingsMetrics.sm * s),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 22 * s,
                        height: 22 * s,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: shieldStateContainer(status.state),
                          borderRadius: BorderRadius.circular(7 * s),
                        ),
                        child: SvgGlyph(asset: AppAssets.iconWarning, size: 12 * s, color: look.color),
                      ),
                      SizedBox(width: SettingsMetrics.sm * s),
                      Expanded(
                        child: Text(
                          t.fsReason(r.key, r.detail),
                          style: settingsDescStyle(s).copyWith(color: AethSurface.ink, fontSize: 11.5 * s),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The 1–6 rule priority, optionally highlighting one level — numbered
/// chips in the heading's accent-container vocabulary.
class ShieldPriorityCard extends StatelessWidget {
  const ShieldPriorityCard({super.key, this.highlight});

  /// 1-based level to highlight (null = none).
  final int? highlight;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final lines = [t.fsPri1, t.fsPri2, t.fsPri3, t.fsPri4, t.fsPri5, t.fsPri6];
    return SubSectionCard(
      child: Directionality(
        textDirection: appContentDirection(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < lines.length; i++) ...[
              if (i > 0) SizedBox(height: SettingsMetrics.xs * s),
              Padding(
                key: ValueKey('shield-priority-${i + 1}'),
                padding: EdgeInsets.symmetric(vertical: 3 * s),
                child: Row(
                  children: [
                    Container(
                      width: 26 * s,
                      height: 26 * s,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: highlight == i + 1 ? AethColors.accentConnected : AethColors.accentContainer,
                        borderRadius: BorderRadius.circular(26 * s * 0.30),
                      ),
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontWeight: FontWeight.w700,
                          fontSize: 12 * s,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: highlight == i + 1 ? AethColors.onAccent : AethColors.accentInk,
                        ),
                      ),
                    ),
                    SizedBox(width: SettingsMetrics.md * s),
                    Expanded(
                      child: Text(
                        lines[i],
                        style: settingsDescStyle(s).copyWith(
                          fontSize: 12 * s,
                          color: AethSurface.ink,
                          fontWeight: highlight == i + 1 ? FontWeight.w700 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A note line (info glyph chip + text), the section-heading chip look.
class ShieldNote extends StatelessWidget {
  const ShieldNote(this.text, {super.key, this.icon, this.tone});

  final String text;
  final String? icon;

  /// glyph ink (default: the accent ink on the accent container)
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Padding(
        padding: EdgeInsetsDirectional.only(start: 4 * s, end: 4 * s),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsIconBox(
              asset: icon ?? AppAssets.iconInformationCircle,
              size: 24 * s,
              glyph: 13 * s,
              color: tone == null ? AethColors.accentContainer : tone!.withValues(alpha: 0.14),
              glyphColor: tone ?? AethColors.accentInk,
            ),
            SizedBox(width: SettingsMetrics.sm * s),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: 2 * s),
                child: SettingInfoText(text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The parent-session strip: locked / open-until + lock / unlock action,
/// on the shared row metrics.
class ShieldSessionStrip extends StatelessWidget {
  const ShieldSessionStrip({super.key, required this.controller, required this.onUnlock});

  final ShieldController controller;
  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final open = controller.hasSession;
    String hhmm(int ms) {
      final d = DateTime.fromMillisecondsSinceEpoch(ms);
      String two(int v) => v.toString().padLeft(2, '0');
      return '${two(d.hour)}:${two(d.minute)}';
    }

    return SubSectionCard(
      key: ValueKey('shield-session-${open ? 'open' : 'locked'}'),
      child: Directionality(
        textDirection: appContentDirection(context),
        child: SettingRowLayout(
          icon: open ? AppAssets.iconUnlock1 : AppAssets.iconLock1,
          iconColor: open ? AethColors.accentConnected : AethSurface.inkSecondary,
          title: open ? t.fsSessionOpen(hhmm(controller.sessionExpiresAt)) : t.fsSessionLocked,
          trailing: ShieldSmallButton(
            key: ValueKey('shield-session-${open ? 'lock' : 'unlock'}'),
            label: open ? t.fsLockNow : t.fsUnlock,
            icon: open ? AppAssets.iconLock1 : AppAssets.iconUnlock1,
            accent: !open,
            onTap: open ? () => controller.lock() : onUnlock,
          ),
        ),
      ),
    );
  }
}

/// A small secondary button for in-card actions — the stepper buttons'
/// surface (inset fill + hairline); [accent] = the accent-container
/// variant, [danger] = red ink.
class ShieldSmallButton extends StatelessWidget {
  const ShieldSmallButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.danger = false,
    this.accent = false,
  });

  final String label;
  final VoidCallback? onTap;
  final String? icon;
  final bool danger;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final ink = danger
        ? AethColors.statusDisconnected
        : accent
            ? AethColors.accentInk
            : AethSurface.ink;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap == null
            ? null
            : () {
                AethHaptics.tap();
                onTap!();
              },
        child: Container(
          constraints: BoxConstraints(minHeight: 36 * s),
          padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 7 * s),
          decoration: BoxDecoration(
            color: accent ? AethColors.accentContainer : AethSurface.inset,
            borderRadius: BorderRadius.circular(SettingsMetrics.iconRadius * s),
            border: Border.all(
              color: danger
                  ? AethColors.statusDisconnected.withValues(alpha: 0.35)
                  : accent
                      ? AethColors.accentBorder
                      : AethSurface.inputBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                SvgGlyph(asset: icon!, size: 14 * s, color: ink),
                SizedBox(width: 6 * s),
              ],
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w600,
                  fontSize: 12 * s,
                  color: ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Plain body text inside a card (the shared title / description styles).
class ShieldText extends StatelessWidget {
  const ShieldText(this.text, {super.key, this.bold = false, this.secondary = false, this.size = 12});

  final String text;
  final bool bold;
  final bool secondary;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Text(
      text,
      textDirection: appContentDirection(context),
      style: TextStyle(
        fontFamily: 'IRANYekanX',
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        fontSize: size * s,
        height: 1.6,
        color: secondary ? AethSurface.inkSecondary : AethSurface.ink,
      ),
    );
  }
}

/// The text-field decoration of the settings sub-pages (SettingField):
/// inset fill, no underline, the accent ring on focus.
InputDecoration shieldFieldDecoration(double s, {String? hint}) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12 * s),
    borderSide: BorderSide(color: AethSurface.inputBorder),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(fontFamily: 'IRANYekanX', fontSize: 12 * s, color: AethSurface.inkSecondary),
    filled: true,
    fillColor: AethSurface.inset,
    contentPadding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 11 * s),
    border: border,
    enabledBorder: border,
    disabledBorder: border,
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12 * s),
      borderSide: BorderSide(color: AethColors.accentConnected, width: 1.2),
    ),
  );
}

/// The settings dialog (general page's reset dialog): a card-surface panel,
/// a centred title, the body, a primary and a quiet secondary button.
Future<bool> shieldConfirm(
  BuildContext context,
  ConnectionStore store, {
  required String title,
  required String body,
  required String confirm,
  required String cancel,
  String? icon,
  bool danger = false,
  String keyPrefix = 'shield-confirm',
}) async {
  final ok = await showAethDialog<bool>(
    context: context,
    style: store.effectiveMotionStyle(context),
    builder: (ctx) {
      final s = MediaQuery.sizeOf(ctx).width / AethGeometry.refWidth;
      Widget button(String key, String label, bool primary, VoidCallback onTap) => GestureDetector(
            key: ValueKey(key),
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              height: 44 * s,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: primary
                    ? (danger ? AethColors.statusDisconnected : AethColors.accentConnected)
                    : AethSurface.inset,
                borderRadius: BorderRadius.circular(14 * s),
                border: primary ? null : Border.all(color: AethSurface.inputBorder),
                // UI polish 12-11 r2 — the spec primary-button shadow.
                boxShadow: primary
                    ? AethShadows.primary(
                        danger ? AethColors.statusDisconnected : null,
                      )
                    : null,
              ),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 13 * s,
                  color: primary
                      ? (danger ? AethColors.onPillDisconnected : AethColors.onAccent)
                      : AethSurface.ink,
                ),
              ),
            ),
          );
      return Directionality(
        textDirection: appContentDirection(ctx),
        child: Dialog(
          backgroundColor: const Color(0x00000000),
          child: Container(
            width: 326 * s,
            padding: EdgeInsets.all(20 * s),
            decoration: BoxDecoration(
              color: AethSurface.card,
              borderRadius: BorderRadius.circular(21 * s),
              // UI polish 12-11 r2 — no stroke: the spec card shadow.
              boxShadow: AethShadows.card,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (icon != null) ...[
                  Center(
                    child: SettingsIconBox(
                      asset: icon,
                      size: 48 * s,
                      glyph: 24 * s,
                      color: danger
                          ? AethColors.autoShieldAmber.withValues(alpha: 0.16)
                          : AethColors.accentContainer,
                      glyphColor: danger ? AethColors.autoShieldAmber : AethColors.accentInk,
                    ),
                  ),
                  SizedBox(height: 12 * s),
                ],
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'IRANYekanX',
                    fontWeight: FontWeight.w700,
                    fontSize: 16 * s,
                    color: AethSurface.ink,
                  ),
                ),
                SizedBox(height: 8 * s),
                Text(
                  body,
                  textAlign: TextAlign.start,
                  style: settingsDescStyle(s).copyWith(fontSize: 12 * s, height: 1.7),
                ),
                SizedBox(height: 18 * s),
                button('$keyPrefix-yes', confirm, true, () => Navigator.of(ctx).pop(true)),
                SizedBox(height: 10 * s),
                button('$keyPrefix-no', cancel, false, () => Navigator.of(ctx).pop(false)),
              ],
            ),
          ),
        ),
      );
    },
  );
  return ok == true;
}
