/// Family Shield (phase 3) — the shared pieces of the shield pages, drawn
/// with the settings sub-page vocabulary (SubPageFrame, SubSectionCard,
/// SettingToggleRow …) and only the app's own linear icon set.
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

/// The unlock hook every gated call gets: pushes the PIN page in unlock
/// mode and answers whether a session opened.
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
        color: AethColors.textSecondary,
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

/// The status card: state glyph + title + description + every reason.
class ShieldStatusCard extends StatelessWidget {
  const ShieldStatusCard({super.key, required this.status});

  final ShieldStatusView status;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final look = shieldStateLook(t, status.state);
    final titleInk = status.state == ShieldUiState.inactive ? AethColors.textPrimary : look.color;
    return SubSectionCard(
      key: ValueKey('shield-status-${status.state.name}'),
      child: Directionality(
        textDirection: appContentDirection(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SettingsIconBox(asset: look.icon, size: 48 * s, glyph: 26 * s, glyphColor: look.color),
                SizedBox(width: 12 * s),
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
                          fontSize: 15 * s,
                          color: titleInk,
                        ),
                      ),
                      SizedBox(height: 4 * s),
                      Text(
                        look.desc,
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontWeight: FontWeight.w400,
                          fontSize: 11 * s,
                          height: 1.6,
                          color: AethColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (status.reasons.isNotEmpty) ...[
              const SubSectionDivider(),
              Text(
                t.fsReasonsTitle,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w600,
                  fontSize: 12 * s,
                  color: AethColors.textPrimary,
                ),
              ),
              SizedBox(height: 2 * s),
              for (final r in status.reasons)
                Padding(
                  key: ValueKey('shield-reason-${r.key}'),
                  padding: EdgeInsets.only(top: 6 * s),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(top: 2 * s),
                        child: SvgGlyph(asset: AppAssets.iconWarning, size: 14 * s, color: look.color),
                      ),
                      SizedBox(width: 8 * s),
                      Expanded(
                        child: Text(
                          t.fsReason(r.key, r.detail),
                          style: TextStyle(
                            fontFamily: 'IRANYekanX',
                            fontWeight: FontWeight.w400,
                            fontSize: 11.5 * s,
                            height: 1.6,
                            color: AethColors.textPrimary,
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

/// The 1–6 rule priority, optionally highlighting one level.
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
            for (var i = 0; i < lines.length; i++)
              Padding(
                key: ValueKey('shield-priority-${i + 1}'),
                padding: EdgeInsets.symmetric(vertical: 4 * s),
                child: Row(
                  children: [
                    Container(
                      width: 22 * s,
                      height: 22 * s,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: highlight == i + 1 ? AethColors.accentConnected : AethColors.sheetDescCard,
                        borderRadius: BorderRadius.circular(8 * s),
                      ),
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontWeight: FontWeight.w700,
                          fontSize: 11 * s,
                          color: highlight == i + 1 ? AethColors.onCoreDark : AethColors.textPrimary,
                        ),
                      ),
                    ),
                    SizedBox(width: 10 * s),
                    Expanded(
                      child: Text(
                        lines[i],
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontWeight: highlight == i + 1 ? FontWeight.w700 : FontWeight.w400,
                          fontSize: 11.5 * s,
                          color: AethColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A note line (info glyph + text).
class ShieldNote extends StatelessWidget {
  const ShieldNote(this.text, {super.key, this.icon});

  final String text;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 4 * s),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: 2 * s),
              child: SvgGlyph(
                asset: icon ?? AppAssets.iconInformationCircle,
                size: 15 * s,
                color: AethColors.textSecondary,
              ),
            ),
            SizedBox(width: 8 * s),
            Expanded(child: SettingInfoText(text)),
          ],
        ),
      ),
    );
  }
}

/// The parent-session strip: locked / open-until + lock / unlock action.
class ShieldSessionStrip extends StatelessWidget {
  const ShieldSessionStrip({super.key, required this.controller, required this.onUnlock});

  final ShieldController controller;
  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final open = controller.hasSession;
    String hhmm(int ms) {
      final d = DateTime.fromMillisecondsSinceEpoch(ms);
      String two(int v) => v.toString().padLeft(2, '0');
      return '${two(d.hour)}:${two(d.minute)}';
    }

    return SubSectionCard(
      key: ValueKey('shield-session-${open ? 'open' : 'locked'}'),
      padding: EdgeInsets.symmetric(horizontal: 14 * s, vertical: 12 * s),
      child: Directionality(
        textDirection: appContentDirection(context),
        child: Row(
          children: [
            SvgGlyph(
              asset: open ? AppAssets.iconUnlock1 : AppAssets.iconLock1,
              size: 18 * s,
              color: open ? AethColors.accentConnected : AethColors.textSecondary,
            ),
            SizedBox(width: 10 * s),
            Expanded(
              child: Text(
                open ? t.fsSessionOpen(hhmm(controller.sessionExpiresAt)) : t.fsSessionLocked,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w500,
                  fontSize: 11.5 * s,
                  color: AethColors.textPrimary,
                ),
              ),
            ),
            ShieldSmallButton(
              key: ValueKey('shield-session-${open ? 'lock' : 'unlock'}'),
              label: open ? t.fsLockNow : t.fsUnlock,
              onTap: open ? () => controller.lock() : onUnlock,
            ),
          ],
        ),
      ),
    );
  }
}

/// A small secondary button (the pills' look) for in-card actions.
class ShieldSmallButton extends StatelessWidget {
  const ShieldSmallButton({super.key, required this.label, required this.onTap, this.icon, this.danger = false});

  final String label;
  final VoidCallback? onTap;
  final String? icon;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final ink = danger ? AethColors.statusDisconnected : AethColors.textPrimary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 7 * s),
        decoration: BoxDecoration(
          color: AethColors.sheetDescCard,
          borderRadius: BorderRadius.circular(12 * s),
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
                fontSize: 11.5 * s,
                color: ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Plain body text inside a card.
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
        color: secondary ? AethColors.textSecondary : AethColors.textPrimary,
      ),
    );
  }
}
