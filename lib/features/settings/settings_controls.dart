/// The settings sub-page control vocabulary (v4.22) — every control is
/// drawn from the app's own design language (dark cards, the pill family,
/// IRANYekanX, the accent green) with NO Material-widget look-alikes: the
/// toggle is a hand-drawn AnimatedContainer pill, the option chips are the
/// protocol page's segment style, the fields sit on the deeper #0C120F
/// like the descriptions popup.
///
/// Every row carries its own RTL directionality: the pages' LTR-locked
/// frames place the cards, the Persian content inside flows naturally
/// (icon/label at the visual RIGHT, the control at the visual LEFT).
library;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/app_assets.dart';
import '../../core/app_theme.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/s310_strings.dart';
import '../home/widgets/hero_logo.dart' show ScanRings;
import '../home/widgets/location_header.dart' show LocationHeader;
import '../onboarding/login_steps.dart' show LoginFlagButton;
import 'subpage_frame.dart' show SettingsIconBox;

/// A small secondary caption (option descriptions, section notes).
class SettingInfoText extends StatelessWidget {
  const SettingInfoText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      // v1.0.2 — the content follows the app's own locale (fa keeps the
      // exact rtl look; the other four languages read naturally now).
      textDirection: appContentDirection(context),
      child: Text(
        text,
        textAlign: TextAlign.start,
        style: TextStyle(
          fontFamily: 'IRANYekanX',
          fontWeight: FontWeight.w400,
          fontSize: 11,
          height: 1.7,
          color: AethColors.textSecondary,
        ),
      ),
    );
  }
}

/// A label line (12 w600 white) over its control — used above fields and
/// pill groups inside a card.
class SettingLabel extends StatelessWidget {
  const SettingLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      // v1.0.2 — the content follows the app's own locale (fa keeps the
      // exact rtl look; the other four languages read naturally now).
      textDirection: appContentDirection(context),
      child: Text(
        text,
        textAlign: TextAlign.start,
        style: TextStyle(
          fontFamily: 'IRANYekanX',
          fontWeight: FontWeight.w600,
          fontSize: 12,
          color: AethColors.textPrimary,
        ),
      ),
    );
  }
}

/// Owner round 25 (settings polish) — ONE metric set for every settings
/// row, so icon chips, row heights, title/description rhythm and the
/// trailing column line up across the main screen and every sub-page.
abstract final class SettingsMetrics {
  /// Spacing scale (dp, × the page scale `s`): 4 · 8 · 12 · 16 · 24.
  static const double xs = 4, sm = 8, md = 12, lg = 16, xl = 24;

  /// Minimum height of a row that carries an icon chip.
  static const double rowMinHeight = 52;
  static const double iconChip = 36;
  static const double iconGlyph = 18;
  static const double iconRadius = 11;
  static const double titleSize = 13.5;
  static const double descSize = 11;
  static const double descHeight = 1.5;

  /// Widest share of the row a trailing value may take.
  static const double trailingMaxShare = 0.42;
}

TextStyle settingsTitleStyle(double s) => TextStyle(
  fontFamily: 'IRANYekanX',
  fontWeight: FontWeight.w600,
  fontSize: SettingsMetrics.titleSize * s,
  height: 1.35,
  color: AethColors.textPrimary,
);

TextStyle settingsDescStyle(double s) => TextStyle(
  fontFamily: 'IRANYekanX',
  fontWeight: FontWeight.w400,
  fontSize: SettingsMetrics.descSize * s,
  height: SettingsMetrics.descHeight,
  color: AethColors.textSecondary,
);

/// The end-pointing ("deeper") chevron of the reading direction: › in LTR,
/// ‹ in RTL.
String settingsChevronAsset(BuildContext context) =>
    Directionality.of(context) == TextDirection.rtl
    ? AppAssets.iconLeft2
    : AppAssets.iconRight2;

/// leading chip · title/description (start-aligned, description directly
/// under the title) · trailing control in ONE end-aligned column. Every
/// settings row (toggle, navigation, stepper, value) is built on it.
class SettingRowLayout extends StatelessWidget {
  const SettingRowLayout({
    super.key,
    this.icon,
    this.iconColor,
    this.iconTinted = true,
    required this.title,
    this.description,
    this.trailing,
    this.titleMaxLines = 2,
  });

  final String? icon;
  final Color? iconColor;
  final bool iconTinted;
  final String title;
  final String? description;
  final Widget? trailing;
  final int titleMaxLines;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: (icon != null ? SettingsMetrics.rowMinHeight : 40) * s,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            SettingsIconBox(
              asset: icon!,
              size: SettingsMetrics.iconChip * s,
              glyph: SettingsMetrics.iconGlyph * s,
              tinted: iconTinted,
              glyphColor: iconColor,
            ),
            SizedBox(width: SettingsMetrics.md * s),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: titleMaxLines,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.start,
                  style: settingsTitleStyle(s),
                ),
                if (description != null && description!.isNotEmpty) ...[
                  SizedBox(height: 2 * s),
                  CollapsibleDescription(
                    text: description!,
                    style: settingsDescStyle(s),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            SizedBox(width: SettingsMetrics.md * s),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// S3.10 (item 7) — a settings description that never breaks the row: a
/// short one shows whole; a long one ([collapseChars]+) shows its first
/// line with a small «more» toggle that expands it in place (an animated
/// reveal; instant under reduced motion). On desktop the collapsed line
/// also shows the whole text in a hover tooltip. The Text keeps the WHOLE
/// string (only its painting is clipped), so a screen reader always reads
/// it all, and the toggle says what it does («Show / Hide description»).
class CollapsibleDescription extends StatefulWidget {
  const CollapsibleDescription({super.key, required this.text, required this.style});

  final String text;
  final TextStyle style;

  /// From this many characters on, the description starts collapsed.
  static const int collapseChars = 72;

  /// Test seam: forces every description open (or collapsible) regardless
  /// of length.
  @visibleForTesting
  static bool? debugAlwaysExpanded;

  static bool collapsible(String text) =>
      !(debugAlwaysExpanded ?? false) && text.characters.length >= collapseChars;

  @override
  State<CollapsibleDescription> createState() => _CollapsibleDescriptionState();
}

class _CollapsibleDescriptionState extends State<CollapsibleDescription> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    if (!CollapsibleDescription.collapsible(widget.text)) {
      return Text(widget.text, textAlign: TextAlign.start, style: widget.style);
    }
    final t = S310Strings.of(context);
    final desktop = AethSwitch.desktopFor(context);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final ms = reduce ? 0 : MotionScope.of(context).recipe.controlMs;
    final size = (widget.style.fontSize ?? 12) * 1.5;
    final body = Text(
      widget.text,
      key: const ValueKey('collapsible-desc-text'),
      textAlign: TextAlign.start,
      style: widget.style,
      maxLines: _open ? null : 1,
      overflow: _open ? TextOverflow.visible : TextOverflow.ellipsis,
    );
    // reduced motion / motion off: no animated reveal at all (a zero
    // AnimatedSize re-dirties itself during layout)
    Widget text = ms <= 0
        ? body
        : AnimatedSize(
            duration: Duration(milliseconds: ms),
            curve: Curves.easeOutCubic,
            alignment: AlignmentDirectional.topStart,
            child: body,
          );
    if (desktop && !_open) {
      text = Tooltip(
        message: widget.text,
        waitDuration: const Duration(milliseconds: 400),
        constraints: const BoxConstraints(maxWidth: 360),
        child: text,
      );
    }
    final label = _open ? t.hideDescription : t.showDescription;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: text),
        Semantics(
          button: true,
          expanded: _open,
          label: label,
          onTap: () => setState(() => _open = !_open),
          child: ExcludeSemantics(
            child: Tooltip(
              message: label,
              child: InkResponse(
                key: const ValueKey('collapsible-desc-toggle'),
                onTap: () => setState(() => _open = !_open),
                radius: size,
                child: Padding(
                  // a ≥ 32 px pointer / ≥ 40 px touch target around a small glyph
                  padding: EdgeInsets.symmetric(horizontal: desktop ? 6 : 10, vertical: desktop ? 2 : 6),
                  child: AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: Duration(milliseconds: ms <= 0 ? 1 : ms),
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: size,
                      color: widget.style.color ?? AethColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A toggle row: icon (accent) + title/description at the visual RIGHT,
/// the hand-drawn switch at the visual LEFT. Nothing Material — the track
/// is an AnimatedContainer pill, the knob a white circle.
class SettingToggleRow extends StatelessWidget {
  const SettingToggleRow({
    super.key,
    this.icon,
    required this.title,
    this.description,
    required this.value,
    required this.onChanged,
    this.keyId,
  });

  /// Optional leading glyph (the expert TLS rows run icon-less).
  final String? icon;
  final String title;
  final String? description;
  final bool value;
  final ValueChanged<bool> onChanged;

  /// Optional [ValueKey] id for widget tests.
  final String? keyId;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: appContentDirection(context),
      child: SettingRowLayout(
        icon: icon,
        iconColor: value
            ? AethColors.accentConnected
            : AethColors.textSecondary,
        title: title,
        description: description,
        trailing: AethSwitch(
          key: keyId == null ? null : ValueKey('toggle-$keyId'),
          value: value,
          onChanged: onChanged,
          semanticLabel: title,
        ),
      ),
    );
  }
}

/// The AETHONE switch — round 25 shape, round 27 ON state.
///
///  * OFF (owner: «looks good», unchanged): a quiet inset capsule, a round
///    knob at the start, an «O» ring mark at the free end;
///  * ON (round 27 redesign — the old gradient + sheen + «I» bar + squircle
///    morph read busy): ONE flat accent fill, the SAME round white knob as
///    OFF slid to the end, and a small accent tick inside the knob — so
///    the state is never colour-only and the two states share one shape
///    language. The knob carries a hairline on the accent so it stays
///    crisp on both palettes (white knob on a light accent in night mode,
///    on a deep accent in light mode);
///  * the knob stretches while pressed; travel follows the READING
///    direction (ON = the end side: right in LTR, left in RTL);
///  * every timing rides the ambient motion recipe (OFF style = instant),
///    the touch target is ≥ 48 dp, semantics expose `toggled` + the row
///    title.
class AethSwitch extends StatefulWidget {
  const AethSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  /// The touch (phone) track — Android / iOS.
  static const double width = 54;
  static const double height = 32;

  /// S3.10 (item 4) — the DESKTOP track (Windows / Linux / macOS): the
  /// phone track read oversized next to the desktop rows («سوئیچ‌ها نسبت
  /// به بقیهٔ المان‌ها خیلی بزرگ هستن»). A pointer needs no 48 dp finger
  /// target, so the desktop switch is compact (40×24, the proportions of
  /// the phone track) and FOLLOWS the page scale like every other control
  /// of the row (icon chip, title), within [minScale]..[maxScale].
  static const double desktopWidth = 40;
  static const double desktopHeight = 24;
  static const double minScale = 0.85;
  static const double maxScale = 1.25;

  /// The minimum hit box: 48 dp for touch, 32×40 for a pointer.
  static const double touchTarget = 48;
  static const Size pointerTarget = Size(40, 32);

  /// True on a desktop target platform (the pointer metrics apply).
  static bool desktopFor(BuildContext context) =>
      switch (Theme.of(context).platform) {
        TargetPlatform.windows ||
        TargetPlatform.linux ||
        TargetPlatform.macOS => true,
        _ => false,
      };

  /// The track size this context draws (logical px).
  static Size trackSizeFor(BuildContext context) {
    if (!desktopFor(context)) return const Size(width, height);
    final k = (MediaQuery.sizeOf(context).width / AethGeometry.refWidth)
        .clamp(minScale, maxScale);
    return Size(desktopWidth * k, desktopHeight * k);
  }

  @override
  State<AethSwitch> createState() => _AethSwitchState();
}

class _AethSwitchState extends State<AethSwitch> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final recipe = MotionScope.of(context).recipe;
    final duration = Duration(milliseconds: recipe.controlMs);
    final curve = recipe.controlCurve;
    final on = widget.value;
    final enabled = widget.onChanged != null;
    final light = AethThemeSync.light;
    final desktop = AethSwitch.desktopFor(context);
    final track = AethSwitch.trackSizeFor(context);
    // the phone track: 4 px inset, a 24 px knob; the desktop one keeps the
    // same proportions
    final pad = track.height / 8;
    final knob = track.height - pad * 2;
    final mark = track.height * 9 / 32;
    final knobW = _pressed ? knob + knob * 7 / 24 : knob;
    final trackOff = light
        ? Color.lerp(AethColors.sheetDescCard, AethColors.textSecondary, 0.10)!
        : AethColors.sheetDescCard;
    final trackOn = AethColors.accentConnected;
    const white = Color(0xFFFFFFFF);
    final knobOff = light
        ? white
        : Color.lerp(white, AethColors.textSecondary, 0.30)!;
    return Semantics(
      toggled: on,
      enabled: enabled,
      label: widget.semanticLabel,
      excludeSemantics: true,
      onTap: enabled ? () => widget.onChanged!(!on) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: enabled
            ? () {
                AethHaptics.tap();
                widget.onChanged!(!on);
              }
            : null,
        child: ConstrainedBox(
          // ≥ 48 dp touch target around the 54×32 phone track; a pointer
          // target around the compact desktop track.
          constraints: desktop
              ? BoxConstraints(
                  minHeight: AethSwitch.pointerTarget.height,
                  minWidth: AethSwitch.pointerTarget.width,
                )
              : const BoxConstraints(
                  minHeight: AethSwitch.touchTarget,
                  minWidth: 56,
                ),
          child: Center(
            widthFactor: 1,
            child: Opacity(
              opacity: enabled ? 1 : 0.45,
              child: AnimatedContainer(
                key: const ValueKey('aeth-switch-track'),
                duration: duration,
                curve: curve,
                width: track.width,
                height: track.height,
                decoration: BoxDecoration(
                  color: on ? trackOn : trackOff,
                  borderRadius: BorderRadius.circular(track.height / 2),
                  border: Border.all(color: on ? trackOn : AethColors.hairline),
                ),
                child: Stack(
                  children: [
                    // OFF only: the «O» ring mark at the free end.
                    PositionedDirectional(
                      end: track.height * 10 / 32,
                      top: 0,
                      bottom: 0,
                      child: AnimatedOpacity(
                        duration: duration,
                        opacity: on ? 0 : 1,
                        child: Center(
                          child: Container(
                            key: on
                                ? null
                                : const ValueKey('aeth-switch-mark-off'),
                            width: mark,
                            height: mark,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AethColors.textSecondary.withValues(
                                  alpha: 0.75,
                                ),
                                width: 1.6,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.all(pad - 1),
                      child: AnimatedAlign(
                        duration: duration,
                        curve: curve,
                        alignment: on
                            ? AlignmentDirectional.centerEnd
                            : AlignmentDirectional.centerStart,
                        child: AnimatedContainer(
                          key: const ValueKey('aeth-switch-thumb'),
                          duration: duration,
                          curve: curve,
                          width: knobW,
                          height: knob,
                          decoration: BoxDecoration(
                            color: on ? white : knobOff,
                            // ONE shape in both states: the round knob.
                            borderRadius: BorderRadius.circular(knob / 2),
                            border: Border.all(
                              color: on
                                  ? AethColors.accentDeep.withValues(
                                      alpha: 0.18,
                                    )
                                  : AethColors.hairline,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: AnimatedScale(
                            duration: duration,
                            curve: curve,
                            scale: on ? 1 : 0.4,
                            child: AnimatedOpacity(
                              duration: duration,
                              opacity: on ? 1 : 0,
                              child: Icon(
                                Icons.check_rounded,
                                key: on
                                    ? const ValueKey('aeth-switch-mark-on')
                                    : null,
                                size: knob * 14 / 24,
                                color: AethColors.accentConnected,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Redesign — the option PILLS: a wrap of compact chips. Selected = the
/// accent-tinted container, an accent border, a small check glyph, bold
/// accent ink and a soft glow (never color-only: the tick + weight carry
/// the state for color-blind users and the semantics flag carries it for
/// screen readers). The transition rides the ambient motion recipe.
class SettingPills<T> extends StatelessWidget {
  const SettingPills({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.keyId,
  });

  /// (value, label) in display order (first = visual RIGHT in the RTL
  /// wrap).
  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelect;

  /// Optional [ValueKey] id prefix for widget tests.
  final String? keyId;

  /// Round 27 (item 4) — the longest label that still rides the
  /// Appearance page's segmented track comfortably on a phone.
  static const int segmentedMaxLabel = 14;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    final duration = Duration(milliseconds: recipe.controlMs);
    // Round 27 (item 4) — the Appearance page is the reference: a short,
    // mutually exclusive set (2–4 short labels) IS the Animation
    // section's segmented track (same keys, same taps); longer sets keep
    // the wrap below, selected with the SAME accent pill treatment.
    if (options.length >= 2 &&
        options.length <= 4 &&
        options.every((o) => o.$2.characters.length <= segmentedMaxLabel)) {
      return SettingSegmented<T>(
        keyId: keyId,
        options: options,
        selected: selected,
        onSelect: onSelect,
      );
    }
    return Directionality(
      textDirection: appContentDirection(context),
      child: Wrap(
        spacing: 8 * s,
        runSpacing: 8 * s,
        children: [
          for (final (v, label) in options)
            Semantics(
              selected: v == selected,
              button: true,
              label: label,
              excludeSemantics: true,
              child: GestureDetector(
                key: keyId == null ? null : ValueKey('pill-$keyId-$label'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  AethHaptics.tap(); // v1.0.2 — the light word on pick
                  onSelect(v);
                },
                child: _PillFace(
                  label: label,
                  selected: v == selected,
                  duration: duration,
                  curve: recipe.controlCurve,
                  s: s,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PillFace extends StatelessWidget {
  const _PillFace({
    required this.label,
    required this.selected,
    required this.duration,
    required this.curve,
    required this.s,
  });

  final String label;
  final bool selected;
  final Duration duration;
  final Curve curve;
  final double s;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: duration,
      // Round 27 — the decoration (glow) must never overshoot.
      curve: ClampedCurve(curve),
      constraints: BoxConstraints(minHeight: 36 * s),
      padding: EdgeInsetsDirectional.only(
        start: selected ? 10 * s : 14 * s,
        end: 14 * s,
        top: 8 * s,
        bottom: 8 * s,
      ),
      // Round 27 (item 4) — selected = the Appearance page's segmented
      // pill (accent gradient + soft glow, on-accent bold label); the
      // unselected chip is the segmented track's own ground.
      decoration: selected
          ? segmentPillDecoration(
              s,
              radius: 14 * s,
            ).copyWith(border: Border.all(color: const Color(0x00000000)))
          : BoxDecoration(
              color: AethColors.sheetDescCard,
              borderRadius: BorderRadius.circular(14 * s),
              border: Border.all(color: AethColors.hairline),
            ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: duration,
            curve: curve,
            child: selected
                ? Padding(
                    padding: EdgeInsetsDirectional.only(end: 6 * s),
                    child: Icon(
                      Icons.check_rounded,
                      size: 15 * s,
                      color: AethColors.onAccent,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          // Round 25: a long label (fa / ru) wraps inside its pill
          // instead of overflowing the card.
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontFamily: 'IRANYekanX',
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                fontSize: 13 * s,
                height: 1.3,
                color: selected ? AethColors.onAccent : AethColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Redesign — the ANIMATED SEGMENTED control: one inset track, an accent
/// gradient thumb that SLIDES to the pick (motion-recipe timed; jumps when
/// animations are off), labels scale down instead of overflowing in long
/// languages. For short, mutually exclusive option sets (2–4).
class SettingSegmented<T> extends StatelessWidget {
  const SettingSegmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.keyId,
    this.height,
    this.trackRadius,
    this.pillRadius,
    this.inset,
    this.pillWidthFraction,
    this.fontSize,
    this.slotKeyOf,
  });

  /// Round 27 — an optional per-option key for the hit slot (pages that
  /// keep their own established keys, e.g. `conn-mode-tunnel`); null =
  /// `pill-<keyId>-<label>`.
  final String Function(T value)? slotKeyOf;

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final String? keyId;

  // ---- Round 26 — geometry knobs (null = the Animation section's own
  // standing geometry, byte-identical to before). The owner's picker
  // designs reuse the SAME selection treatment (accent-gradient pill,
  // accent glow, on-accent bold label, the style's control timing) on a
  // rounder, taller track with a pill narrower than its slot. ----

  /// Track height (logical px). Default 42 ref px.
  final double? height;

  /// Track corner radius. Default 14 ref px.
  final double? trackRadius;

  /// Pill corner radius. Default 11 ref px.
  final double? pillRadius;

  /// The track's inner padding around the pill. Default 3 ref px.
  final EdgeInsets? inset;

  /// The pill width as a fraction of the INNER track width. Default 1/n.
  /// When narrower than a slot, the end pills hug the track ends and the
  /// labels ride the pill centres (the owner's layout).
  final double? pillWidthFraction;

  final double? fontSize;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    final duration = Duration(milliseconds: recipe.controlMs);
    final rtl = appContentDirection(context) == TextDirection.rtl;
    final n = options.length;
    var index = options.indexWhere((o) => o.$1 == selected);
    if (index < 0) index = 0;
    final h = height ?? 42 * s;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Container(
        height: h,
        padding: inset ?? EdgeInsets.all(3 * s),
        decoration: BoxDecoration(
          color: AethColors.sheetDescCard,
          borderRadius: BorderRadius.circular(trackRadius ?? 14 * s),
          border: Border.all(color: AethColors.hairline),
        ),
        child: LayoutBuilder(
          builder: (context, c) {
            final inner = c.maxWidth;
            final pw = inner * (pillWidthFraction ?? 1 / n);
            final step = n > 1 ? (inner - pw) / (n - 1) : 0.0;
            double leftOf(int i) => (rtl ? n - 1 - i : i) * step;
            return Stack(
              children: [
                AnimatedPositioned(
                  duration: duration,
                  curve: recipe.controlCurve,
                  left: leftOf(index),
                  top: 0,
                  bottom: 0,
                  width: pw,
                  child: DecoratedBox(
                    key: keyId == null ? null : ValueKey('segment-pill-$keyId'),
                    decoration: segmentPillDecoration(s, radius: pillRadius),
                  ),
                ),
                for (var i = 0; i < n; i++)
                  Positioned(
                    left: leftOf(i),
                    top: 0,
                    bottom: 0,
                    width: pw,
                    // The label itself is tappable too (it may sit off its
                    // slot's centre when the pill is narrower than a slot).
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        AethHaptics.tap();
                        onSelect(options[i].$1);
                      },
                      child: ExcludeSemantics(
                        child: Center(
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 4 * s),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: AnimatedDefaultTextStyle(
                                duration: duration,
                                style: TextStyle(
                                  fontFamily: 'IRANYekanX',
                                  fontWeight: options[i].$1 == selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  fontSize: fontSize ?? 13 * s,
                                  color: options[i].$1 == selected
                                      ? AethColors.onAccent
                                      : AethColors.textPrimary,
                                ),
                                child: Text(options[i].$2, maxLines: 1),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                // The hit slots: equal shares of the track, in reading
                // order (the Row follows the content direction).
                Row(
                  children: [
                    for (final (v, label) in options)
                      Expanded(
                        child: Semantics(
                          selected: v == selected,
                          button: true,
                          label: label,
                          excludeSemantics: true,
                          child: GestureDetector(
                            key: slotKeyOf != null
                                ? ValueKey(slotKeyOf!(v))
                                : keyId == null
                                ? null
                                : ValueKey('pill-$keyId-$label'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              AethHaptics.tap();
                              onSelect(v);
                            },
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Round 26 — THE selection treatment of every segmented picker on the
/// appearance page (Animation, Display mode, Home look, Protocol picker):
/// the accent gradient pill with the soft accent glow.
BoxDecoration segmentPillDecoration(double s, {double? radius}) =>
    BoxDecoration(
      gradient: AethColors.accentConnectedGradient,
      borderRadius: BorderRadius.circular(radius ?? 11 * s),
      boxShadow: [
        BoxShadow(
          color: AethColors.accentGlow,
          blurRadius: 10,
          offset: const Offset(0, 2),
        ),
      ],
    );

/// One option of a [SettingChoiceCards] group.
class ChoiceOption<T> {
  const ChoiceOption({
    required this.value,
    required this.label,
    this.description,
    this.icon,
    this.preview,
  });

  final T value;
  final String label;
  final String? description;

  /// SVG glyph asset (drawn in an icon chip).
  final String? icon;

  /// Optional compact visual preview (replaces the icon chip).
  final Widget? preview;
}

/// Redesign — RADIO-STYLE SELECTION CARDS: equal-width cards in one row,
/// each with an icon chip or a compact preview, a title, an optional
/// one-line description and a check badge. Selected = accent border,
/// accent-tinted surface, check badge (scale-in) and a small glow.
class SettingChoiceCards<T> extends StatelessWidget {
  const SettingChoiceCards({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.keyId,
  });

  final List<ChoiceOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final String? keyId;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    final duration = Duration(milliseconds: recipe.controlMs);
    return Directionality(
      textDirection: appContentDirection(context),
      // Equal-height cards (IntrinsicHeight is cheap for 2–3 small cards).
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < options.length; i++) ...[
              if (i > 0) SizedBox(width: 8 * s),
              Expanded(
                child: _ChoiceCard<T>(
                  option: options[i],
                  selected: options[i].value == selected,
                  onTap: () {
                    AethHaptics.tap();
                    onSelect(options[i].value);
                  },
                  keyId: keyId == null
                      ? null
                      : 'pill-$keyId-${options[i].label}',
                  duration: duration,
                  curve: recipe.controlCurve,
                  s: s,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChoiceCard<T> extends StatelessWidget {
  const _ChoiceCard({
    required this.option,
    required this.selected,
    required this.onTap,
    required this.keyId,
    required this.duration,
    required this.curve,
    required this.s,
  });

  final ChoiceOption<T> option;
  final bool selected;
  final VoidCallback onTap;
  final String? keyId;
  final Duration duration;
  final Curve curve;
  final double s;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      inMutuallyExclusiveGroup: true,
      label: option.description == null
          ? option.label
          : '${option.label}, ${option.description}',
      excludeSemantics: true,
      child: GestureDetector(
        key: keyId == null ? null : ValueKey<String>(keyId!),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: duration,
          curve: ClampedCurve(curve),
          padding: EdgeInsets.fromLTRB(8 * s, 12 * s, 8 * s, 10 * s),
          decoration: BoxDecoration(
            color: selected
                ? AethColors.accentContainer
                : AethColors.sheetDescCard,
            borderRadius: BorderRadius.circular(16 * s),
            border: Border.all(
              color: selected ? AethColors.accentBorder : AethColors.hairline,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (option.preview != null)
                    option.preview!
                  else if (option.icon != null)
                    AnimatedContainer(
                      duration: duration,
                      width: 34 * s,
                      height: 34 * s,
                      decoration: BoxDecoration(
                        color: selected
                            ? AethColors.accentConnected
                            : AethColors.cardIconBg,
                        borderRadius: BorderRadius.circular(11 * s),
                      ),
                      alignment: Alignment.center,
                      child: SvgPicture.asset(
                        option.icon!,
                        width: 18 * s,
                        height: 18 * s,
                        colorFilter: ColorFilter.mode(
                          selected
                              ? AethColors.onAccent
                              : AethColors.textPrimary,
                          BlendMode.srcIn,
                        ),
                      ),
                    ),
                  SizedBox(height: 8 * s),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      option.label,
                      maxLines: 1,
                      style: TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                        fontSize: 12.5 * s,
                        color: selected
                            ? AethColors.accentInk
                            : AethColors.textPrimary,
                      ),
                    ),
                  ),
                  if (option.description != null) ...[
                    SizedBox(height: 2 * s),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        option.description!,
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontWeight: FontWeight.w400,
                          fontSize: 10 * s,
                          color: AethColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              PositionedDirectional(
                top: -6 * s,
                end: -2 * s,
                child: AnimatedScale(
                  duration: duration,
                  curve: curve,
                  scale: selected ? 1 : 0,
                  child: Container(
                    width: 18 * s,
                    height: 18 * s,
                    decoration: BoxDecoration(
                      color: AethColors.accentConnected,
                      shape: BoxShape.circle,
                      border: Border.all(color: AethColors.cardDark, width: 2),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.check_rounded,
                      size: 11 * s,
                      color: AethColors.onAccent,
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

/// A text field under its label — the deeper #0C120F like the
/// descriptions popup; no Material underline anywhere.
class SettingField extends StatefulWidget {
  const SettingField({
    super.key,
    required this.label,
    required this.hint,
    required this.initial,
    required this.onChanged,
    this.keyId,
    this.maxLines = 1,
  });

  final String label;
  final String hint;
  final String initial;
  final ValueChanged<String> onChanged;
  final String? keyId;
  final int maxLines;

  @override
  State<SettingField> createState() => _SettingFieldState();
}

class _SettingFieldState extends State<SettingField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.label,
            style: TextStyle(
              fontFamily: 'IRANYekanX',
              fontWeight: FontWeight.w600,
              fontSize: 12 * s,
              color: AethColors.textPrimary,
            ),
          ),
          SizedBox(height: 8 * s),
          TextField(
            key: widget.keyId == null
                ? null
                : ValueKey('field-${widget.keyId}'),
            controller: _controller,
            onChanged: widget.onChanged,
            maxLines: widget.maxLines,
            keyboardType: TextInputType.text,
            style: TextStyle(
              fontFamily: 'IRANYekanX',
              fontWeight: FontWeight.w400,
              fontSize: 12 * s,
              color: AethColors.textPrimary,
            ),
            decoration: InputDecoration(
              hintText: widget.hint,
              hintStyle: TextStyle(
                fontFamily: 'IRANYekanX',
                fontWeight: FontWeight.w400,
                fontSize: 12 * s,
                color: AethColors.textSecondary,
              ),
              filled: true,
              fillColor: AethColors.sheetDescCard,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12 * s,
                vertical: 10 * s,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12 * s),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12 * s),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12 * s),
                borderSide: BorderSide(color: AethColors.accentConnected),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A stepper row (numeric knob): icon + label at the visual RIGHT, the
/// −/value/+ cluster at the visual LEFT. LATIN digits only.
class SettingStepperRow extends StatelessWidget {
  const SettingStepperRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.keyId,
  });

  final String icon;
  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;
  final String? keyId;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: SettingRowLayout(
        icon: icon,
        title: label,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _StepButton(
              key: ValueKey('step-minus-${keyId ?? label}'),
              asset: AppAssets.iconMinus,
              enabled: value > min,
              onTap: () => onChanged(value - 1),
            ),
            SizedBox(
              width: 40 * s,
              child: Text(
                '$value',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 14 * s,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: AethColors.textPrimary,
                ),
              ),
            ),
            _StepButton(
              key: ValueKey('step-plus-${keyId ?? label}'),
              asset: AppAssets.iconAdd,
              enabled: value < max,
              onTap: () => onChanged(value + 1),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    super.key,
    required this.asset,
    required this.enabled,
    required this.onTap,
  });

  final String asset;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const size = 36.0;
    return Semantics(
      button: true,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: AethColors.sheetDescCard,
            borderRadius: BorderRadius.circular(SettingsMetrics.iconRadius),
            border: Border.all(color: AethColors.hairline),
          ),
          child: Center(
            child: _IconGlyph(
              asset: asset,
              size: 16,
              color: enabled
                  ? AethColors.textPrimary
                  : AethColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// A navigation / information row: icon + title (+ optional description
/// or trailing value) at the visual RIGHT, a LEFT-pointing chevron (the
/// mirror sibling of the back chevron — “deeper” in this RTL app) at the
/// visual LEFT. [onTap == null] renders the plain value variant.
class SettingNavRow extends StatelessWidget {
  const SettingNavRow({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.trailingValue,
    required this.onTap,
    this.keyId,
    this.chevron = true,
  });

  final String icon;
  final String title;
  final String? description;
  final String? trailingValue;
  final VoidCallback onTap;
  final String? keyId;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Semantics(
        button: true,
        child: GestureDetector(
          key: keyId == null ? null : ValueKey('nav-$keyId'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: LayoutBuilder(
            builder: (context, c) {
              Widget? trailing;
              if (trailingValue != null) {
                trailing = ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: c.maxWidth * SettingsMetrics.trailingMaxShare,
                  ),
                  child: Text(
                    trailingValue!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: settingsDescStyle(s)
                        .copyWith(fontSize: 12 * s, height: 1.3),
                  ),
                );
              } else if (chevron) {
                trailing = _IconGlyph(
                  asset: settingsChevronAsset(context),
                  size: 16 * s,
                  color: AethColors.textSecondary,
                );
              }
              return SettingRowLayout(
                icon: icon,
                title: title,
                description: description,
                trailing: trailing,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A linear icon glyph from the app's own pack.
class _IconGlyph extends StatelessWidget {
  const _IconGlyph({required this.asset, required this.size, this.color});

  final String asset;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    // Pre-rendered PNGs render through Image.asset; vectors through
    // flutter_svg (AppAssets.isRasterAsset decides — same rule as flags).
    return SvgGlyph(
      asset: asset,
      size: size,
      color: color ?? AethColors.textPrimary,
    );
  }
}

/// Renders an SVG icon tinted [color] (srcIn blend — the app's standard
/// icon treatment).
class SvgGlyph extends StatelessWidget {
  const SvgGlyph({
    super.key,
    required this.asset,
    required this.size,
    this.color,
  });

  final String asset;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      asset,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(
        color ?? AethColors.textPrimary,
        BlendMode.srcIn,
      ),
    );
  }
}

/// One entry of a [SettingFlagChoices] row.
class FlagChoice<T> {
  const FlagChoice({
    required this.value,
    required this.label,
    required this.keyId,
    this.flag,
    this.icon,
  });

  final T value;
  final String label;

  /// The button's [ValueKey] id (tests and semantics).
  final String keyId;

  /// The flag ASSET code; null = a glyph disc ([icon]) instead.
  final String? flag;

  /// The glyph for a flag-less entry (e.g. «None»).
  final String? icon;
}

/// Round 27 (item 4) — the App language section's picker, generalised:
/// one row of flag circles (greyscale → full colour when picked, the
/// onboarding's own [LoginFlagButton]) with the name under each, bold
/// when picked. Used by the App language section and by the Routing
/// page's routing region (whose «None» entry is a glyph disc that fills
/// with the accent when picked). Reading-direction aware.
class SettingFlagChoices<T> extends StatelessWidget {
  const SettingFlagChoices({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
  });

  final List<FlagChoice<T>> options;
  final T selected;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final o in options)
            Expanded(
              // Round 27 — the WHOLE entry (flag + name) is one button for
              // touch and for screen readers: the name is tappable too,
              // and the spoken label is the human name, never the key id.
              child: Semantics(
                container: true,
                button: true,
                selected: selected == o.value,
                label: o.label,
                child: ExcludeSemantics(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      AethHaptics.tap();
                      onSelect(o.value);
                    },
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (o.flag != null)
                            LoginFlagButton(
                              keyId: o.keyId,
                              code: o.flag!,
                              selected: selected == o.value,
                              onTap: () => onSelect(o.value),
                            )
                          else
                            _GlyphChoiceDisc(
                              keyId: o.keyId,
                              icon: o.icon ?? AppAssets.iconCloseCircle,
                              selected: selected == o.value,
                              onTap: () => onSelect(o.value),
                            ),
                          SizedBox(height: 6 * s),
                          Text(
                            o.label,
                            maxLines: 1,
                            style: TextStyle(
                              fontFamily: 'IRANYekanX',
                              fontWeight: selected == o.value
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                              fontSize: 11 * s,
                              color: selected == o.value
                                  ? AethColors.textPrimary
                                  : AethColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A flag-sized disc for an entry without a flag: the quiet card ground
/// with a secondary glyph, filling with the accent gradient (and an
/// on-accent glyph) when picked — the same «grey → colour» reading as the
/// flags beside it.
class _GlyphChoiceDisc extends StatelessWidget {
  const _GlyphChoiceDisc({
    required this.keyId,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String keyId;
  final String icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final size = AethGeometry.loginFlagSize * s;
    final recipe = MotionScope.of(context).recipe;
    return Semantics(
      label: keyId,
      button: true,
      selected: selected,
      child: GestureDetector(
        key: ValueKey(keyId),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          AethHaptics.tap();
          onTap();
        },
        child: AnimatedContainer(
          duration: Duration(milliseconds: recipe.controlMs),
          curve: ClampedCurve(recipe.controlCurve),
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? null : AethColors.sheetDescCard,
            gradient: selected ? AethColors.accentConnectedGradient : null,
            border: Border.all(
              color: selected ? const Color(0x00000000) : AethColors.hairline,
            ),
          ),
          alignment: Alignment.center,
          child: SvgPicture.asset(
            icon,
            width: size * 0.46,
            height: size * 0.46,
            colorFilter: ColorFilter.mode(
              selected ? AethColors.onAccent : AethColors.textSecondary,
              BlendMode.srcIn,
            ),
          ),
        ),
      ),
    );
  }
}

/// Round 27 (item 5) — the family pages' exit-location picker (Psiphon,
/// Tor, Lantern) IS the home screen's location selector: the same flag
/// wheel (52/42/35 falloff, the selection ring, the circles-selector
/// arrival pop, the drag-to-spin and tap-to-pick), laid out on the card's
/// own width, with the picked country's name under it. The round-26 flag
/// strip is retired. [codes] is the exact wheel list (AUTO first, from the
/// caller — the same list the home wheel offers for that family).
class SettingsLocationWheel extends StatelessWidget {
  const SettingsLocationWheel({
    super.key,
    required this.codes,
    required this.selected,
    required this.onSelect,
  });

  final List<String> codes;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      // Round 27 — the card's inner edges fade the outermost flags out
      // (the home wheel fades into the screen edge; a hard cut at the card
      // padding read as clipped artwork).
      builder: (context, c) => ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => const LinearGradient(
          colors: [
            Color(0x00000000),
            Color(0xFF000000),
            Color(0xFF000000),
            Color(0x00000000),
          ],
          stops: [0.0, 0.16, 0.84, 1.0],
        ).createShader(r),
        child: LocationHeader(
          // The card width is the wheel's viewport; a width change (rotation,
          // split screen) remounts it with the new pitch.
          key: ValueKey('settings-location-wheel-${c.maxWidth.round()}'),
          compact: true,
          viewportWidth: c.maxWidth,
          connected: false,
          protocolIsTorOrPsiphon: true,
          selectable: true,
          allowedCodes: codes,
          autoEntry: false,
          anchorCode: selected,
          pingMs: null,
          exitCountryCode: null,
          onCountrySelected: onSelect,
          style: MotionScope.of(context),
        ),
      ),
    );
  }
}

/// A full-width action button in the sub-page card language: the
/// accent-green pill fill of a SELECTED SettingPill entry, stretched to
/// the card width.
///
/// 1.7.0 (the owner's round 5: «وقتی روی دکمه‌ای کلیک میشه که یک عملیات
/// بک‌اند بعدش انجام میگیره … باید لودینگ نمایش داده بشه») — the optional
/// [busy] state swaps the label for the SCAN LOADING (the same ScanRings
/// the app's main entry pages use — «لودینگ آخر صفحات ورود اصلی اپ») at
/// button height and blocks further taps: the user SEES the operation is
/// running the moment they press.
class SettingActionButton extends StatelessWidget {
  const SettingActionButton({
    super.key,
    required this.label,
    required this.onTap,
    this.keyId,
    this.busy = false,
    this.busyLabel,
  });

  final String label;
  final VoidCallback onTap;

  /// Optional [ValueKey] id prefix for widget tests.
  final String? keyId;

  /// While true the button shows the scan-loading rings (and ignores
  /// taps) instead of the label — for operations that run a backend
  /// walk (the DNS test, the quota refresh).
  final bool busy;

  /// Optional text shown beside the rings while busy (e.g. «در حال
  /// آزمایش DNS…»); null = the rings alone.
  final String? busyLabel;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    return GestureDetector(
      key: keyId == null ? null : ValueKey('action-$keyId'),
      behavior: HitTestBehavior.opaque,
      onTap: busy ? null : onTap,
      child: AnimatedContainer(
        duration: Duration(milliseconds: recipe.controlMs),
        curve: ClampedCurve(recipe.controlCurve),
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: 14 * s, vertical: 12 * s),
        decoration: BoxDecoration(
          color: AethColors.accentConnected,
          borderRadius: BorderRadius.circular(14 * s),
        ),
        child: busy
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 20 * s,
                    height: 20 * s,
                    child: ScanRings(
                      color: AethColors.onAccent,
                      size: 20 * s,
                    ),
                  ),
                  if (busyLabel != null) ...[
                    SizedBox(width: 10 * s),
                    Flexible(
                      child: Text(
                        busyLabel!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontWeight: FontWeight.w600,
                          fontSize: 12 * s,
                          color: AethColors.onAccent,
                        ),
                      ),
                    ),
                  ],
                ],
              )
            : Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontWeight: FontWeight.w700,
                  fontSize: 13 * s,
                  color: AethColors.onAccent,
                ),
              ),
      ),
    );
  }
}
