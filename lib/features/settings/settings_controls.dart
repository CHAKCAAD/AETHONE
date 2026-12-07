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
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../home/widgets/hero_logo.dart' show ScanRings;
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
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Row(
        children: [
          // Optional leading glyph (icon-less for the dense expert rows).
          if (icon != null) ...[
            SettingsIconBox(
              asset: icon!,
              size: 36 * s,
              glyph: 19 * s,
              glyphColor: value
                  ? AethColors.accentConnected
                  : AethColors.textSecondary,
            ),
            SizedBox(width: 12 * s),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: 'IRANYekanX',
                    fontWeight: FontWeight.w600,
                    fontSize: 13 * s,
                    color: AethColors.textPrimary,
                  ),
                ),
                if (description != null) ...[
                  SizedBox(height: 3 * s),
                  Text(
                    description!,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontWeight: FontWeight.w400,
                      fontSize: 10 * s,
                      height: 1.6,
                      color: AethColors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          SizedBox(width: 10 * s),
          _CustomSwitch(
            key: keyId == null ? null : ValueKey('toggle-$keyId'),
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// The hand-drawn switch — 46×26 track r13, 20 white knob; ON fills the
/// track with the accent green (the connected colour). v4.25 — the snap
/// follows the ambient motion style ([MotionScope]): SPRING flicks in
/// 140 ms with an overshoot, TIDE flows in 320 ms, BLINK blinks at
/// 90 ms, OFF lands instantly.
class _CustomSwitch extends StatefulWidget {
  const _CustomSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  State<_CustomSwitch> createState() => _CustomSwitchState();
}

/// v1.1.0 — the modern switch (owner: «ضاهر سوییچ خاموش روشن رو مدرن‌تر
/// کن»): a 52×30 capsule — ON fills with the brand gradient and a soft
/// green glow, OFF is a quiet outlined track; the white knob carries a
/// drop shadow, a tick glyph when ON, and stretches while pressed (the
/// iOS/Material-3 «squish»). Every timing rides the ambient recipe.
class _CustomSwitchState extends State<_CustomSwitch> {
  bool _pressed = false;

  static const double _w = 52;
  static const double _h = 30;
  static const double _pad = 3;
  static const double _knob = _h - _pad * 2;

  @override
  Widget build(BuildContext context) {
    final recipe = MotionScope.of(context).recipe;
    final duration = Duration(milliseconds: recipe.controlMs);
    final on = widget.value;
    final knobW = _pressed ? _knob + 6 : _knob;
    return Semantics(
      toggled: on,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        // v1.0.2 — the light haptic word lands with the flip.
        onTap: () {
          AethHaptics.tap();
          widget.onChanged(!on);
        },
        child: Padding(
          // 48 dp touch target around the 30 dp capsule.
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: AnimatedContainer(
            duration: duration,
            curve: recipe.controlCurve,
            width: _w,
            height: _h,
            padding: const EdgeInsets.all(_pad),
            // Redesign: ON = the accent gradient + a controlled accent glow;
            // OFF = the inset track with a hairline. Both are the lerped
            // palette, so accent / mode changes recolor it in place.
            decoration: BoxDecoration(
              gradient: on ? AethColors.accentConnectedGradient : null,
              color: on ? null : AethColors.sheetDescCard,
              borderRadius: BorderRadius.circular(_h / 2),
              border: Border.all(
                color: on ? AethColors.accentBorder : AethColors.hairline,
              ),
              boxShadow: [
                BoxShadow(
                  color: on
                      ? AethColors.accentGlow
                      : AethColors.accentGlow.withValues(alpha: 0),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: AnimatedAlign(
              duration: duration,
              curve: recipe.controlCurve,
              // RTL row: the knob travels toward the visual LEFT when on.
              alignment: on ? Alignment.centerLeft : Alignment.centerRight,
              child: AnimatedContainer(
                duration: duration,
                curve: recipe.controlCurve,
                width: knobW,
                height: _knob,
                decoration: BoxDecoration(
                  // The knob is white in both states (OFF used a gray knob
                  // that vanished on the navy night); OFF is told apart by
                  // the knob's side, the hairline track and no tick.
                  color: on
                      ? const Color(0xFFFFFFFF)
                      : Color.lerp(
                          const Color(0xFFFFFFFF),
                          AethColors.textSecondary,
                          0.35,
                        )!,
                  borderRadius: BorderRadius.circular(_knob / 2),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 4,
                      offset: Offset(0, 1.5),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: AnimatedOpacity(
                  duration: duration,
                  opacity: on ? 1 : 0,
                  child: SvgPicture.asset(
                    AppAssets.iconTick,
                    width: 14,
                    height: 14,
                    colorFilter: ColorFilter.mode(
                      AethColors.accentConnected,
                      BlendMode.srcIn,
                    ),
                  ),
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

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    final duration = Duration(milliseconds: recipe.controlMs);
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
      curve: curve,
      constraints: BoxConstraints(minHeight: 36 * s),
      padding: EdgeInsetsDirectional.only(
        start: selected ? 10 * s : 14 * s,
        end: 14 * s,
        top: 8 * s,
        bottom: 8 * s,
      ),
      decoration: BoxDecoration(
        color: selected ? AethColors.accentContainer : AethColors.sheetDescCard,
        borderRadius: BorderRadius.circular(14 * s),
        border: Border.all(
          color: selected ? AethColors.accentBorder : AethColors.hairline,
          width: selected ? 1.4 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: selected
                ? AethColors.accentGlow.withValues(alpha: 0.18)
                : AethColors.accentGlow.withValues(alpha: 0),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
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
                      color: AethColors.accentInk,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Text(
            label,
            style: TextStyle(
              fontFamily: 'IRANYekanX',
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              fontSize: 13 * s,
              color: selected ? AethColors.accentInk : AethColors.textPrimary,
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
  });

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final String? keyId;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    final duration = Duration(milliseconds: recipe.controlMs);
    final rtl = appContentDirection(context) == TextDirection.rtl;
    final n = options.length;
    var index = options.indexWhere((o) => o.$1 == selected);
    if (index < 0) index = 0;
    final h = 42 * s;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Container(
        height: h,
        padding: EdgeInsets.all(3 * s),
        decoration: BoxDecoration(
          color: AethColors.sheetDescCard,
          borderRadius: BorderRadius.circular(14 * s),
          border: Border.all(color: AethColors.hairline),
        ),
        child: LayoutBuilder(
          builder: (context, c) {
            final w = c.maxWidth / n;
            final visual = rtl ? n - 1 - index : index;
            return Stack(
              children: [
                AnimatedPositioned(
                  duration: duration,
                  curve: recipe.controlCurve,
                  left: visual * w,
                  top: 0,
                  bottom: 0,
                  width: w,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: AethColors.accentConnectedGradient,
                      borderRadius: BorderRadius.circular(11 * s),
                      boxShadow: [
                        BoxShadow(
                          color: AethColors.accentGlow,
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),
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
                            key: keyId == null
                                ? null
                                : ValueKey('pill-$keyId-$label'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              AethHaptics.tap();
                              onSelect(v);
                            },
                            child: Center(
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 4 * s,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: AnimatedDefaultTextStyle(
                                    duration: duration,
                                    style: TextStyle(
                                      fontFamily: 'IRANYekanX',
                                      fontWeight: v == selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      fontSize: 13 * s,
                                      color: v == selected
                                          ? AethColors.onAccent
                                          : AethColors.textPrimary,
                                    ),
                                    child: Text(label, maxLines: 1),
                                  ),
                                ),
                              ),
                            ),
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
          curve: curve,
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
            boxShadow: [
              BoxShadow(
                color: selected
                    ? AethColors.accentGlow.withValues(alpha: 0.22)
                    : AethColors.accentGlow.withValues(alpha: 0),
                blurRadius: 14,
                offset: const Offset(0, 3),
              ),
            ],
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
      child: Row(
        children: [
          SettingsIconBox(asset: icon, size: 36 * s, glyph: 19 * s),
          SizedBox(width: 12 * s),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontFamily: 'IRANYekanX',
                fontWeight: FontWeight.w600,
                fontSize: 13 * s,
                color: AethColors.textPrimary,
              ),
            ),
          ),
          SizedBox(width: 10 * s),
          _StepButton(
            key: ValueKey('step-minus-${keyId ?? label}'),
            asset: AppAssets.iconMinus,
            enabled: value > min,
            onTap: () => onChanged(value - 1),
          ),
          SizedBox(width: 12 * s),
          SizedBox(
            width: 40 * s,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'IRANYekanX',
                fontWeight: FontWeight.w700,
                fontSize: 14 * s,
                color: AethColors.textPrimary,
              ),
            ),
          ),
          SizedBox(width: 12 * s),
          _StepButton(
            key: ValueKey('step-plus-${keyId ?? label}'),
            asset: AppAssets.iconAdd,
            enabled: value < max,
            onTap: () => onChanged(value + 1),
          ),
        ],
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
    const size = 34.0;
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
            borderRadius: BorderRadius.circular(10),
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
      child: GestureDetector(
        key: keyId == null ? null : ValueKey('nav-$keyId'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          children: [
            SettingsIconBox(asset: icon, size: 36 * s, glyph: 19 * s),
            SizedBox(width: 12 * s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontWeight: FontWeight.w600,
                      fontSize: 13 * s,
                      color: AethColors.textPrimary,
                    ),
                  ),
                  if (description != null) ...[
                    SizedBox(height: 3 * s),
                    Text(
                      description!,
                      style: TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontWeight: FontWeight.w400,
                        fontSize: 10 * s,
                        height: 1.6,
                        color: AethColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(width: 10 * s),
            if (trailingValue != null)
              Flexible(
                child: Text(
                  trailingValue!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'IRANYekanX',
                    fontWeight: FontWeight.w400,
                    fontSize: 12 * s,
                    color: AethColors.textSecondary,
                  ),
                ),
              )
            else if (chevron)
              _IconGlyph(
                asset: AppAssets.iconLeft2,
                size: 16 * s,
                color: AethColors.textSecondary,
              ),
          ],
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

/// The family-pages flag strip: a horizontally scrolling row of flag
/// tiles (AUTO first — the placeholder globe), the selected one ringed
/// accent green and grown, exactly like the home wheel's selected flag.
class FlagPickStrip extends StatelessWidget {
  const FlagPickStrip({
    super.key,
    required this.codes,
    required this.selected,
    required this.onSelect,
  });

  /// Display order: 'auto' first (the caller supplies it), then the codes.
  final List<String> codes;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(
        context,
      ), // first tile at the visual RIGHT
      child: SizedBox(
        height: 72 * s,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: codes.length,
          separatorBuilder: (_, _) => SizedBox(width: 10 * s),
          itemBuilder: (context, i) {
            final code = codes[i];
            final isSel = code == selected;
            // v4.25 — the selection ring snaps in the ambient style.
            final recipe = MotionScope.of(context).recipe;
            // v4.30 — the home wheel's EXACT flag look (owner round 6:
            // «از همون پرچم کشور ها که در صفحه اصلی استفاده کردیم باید
            // در تنظیمات هم استفاده کنیم با همون ظاهر و همون میزان گردی
            // گوشه ها»): the same 24 %-of-size corner radius and the same
            // cover crop as the wheel's _FlagItem; the selection ring
            // FOLLOWS the flag's rounding (radius + the 3 px padding)
            // instead of the old flat 12.
            final size =
                (isSel
                    ? AethGeometry.flagSizeSelected
                    : AethGeometry.flagSize) *
                s;
            final flagRadius = BorderRadius.circular(size * 0.24);
            return GestureDetector(
              key: ValueKey('flag-pick-$code'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelect(code),
              child: Center(
                child: AnimatedContainer(
                  duration: Duration(milliseconds: recipe.controlMs),
                  curve: recipe.controlCurve,
                  padding: EdgeInsets.all(3 * s),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(size * 0.24 + 3 * s),
                    border: Border.all(
                      width: 2,
                      color: isSel
                          ? AethColors.accentConnected
                          : Colors.transparent,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: flagRadius,
                    child: Image.asset(
                      AppAssets.flag(code),
                      width: size,
                      height: size,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              ),
            );
          },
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
        curve: recipe.controlCurve,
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
                      color: AethColors.textPrimary,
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
                          color: AethColors.textPrimary,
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
                  color: AethColors.textPrimary,
                ),
              ),
      ),
    );
  }
}
