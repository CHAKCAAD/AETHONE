/// Settings → Appearance → Accent color (S3.10 item 9 redesign).
///
/// A GRAPHICAL picker, no dropdown:
///  * a «Preview» stage: a live strip (connect orb, switch, chip, progress
///    track) painted from the LIVE palette, so it cross-fades with the
///    rest of the app the moment a colour is picked;
///  * a 3 × 3 palette of tiles — the eight presets + «Custom». Each tile
///    is a rounded card (the settings radii) with a tonal drop
///    (light → primary → deep) and the colour's name; the picked tile is
///    tinted with its own colour, outlined, and carries a check badge, so
///    the choice never rests on colour alone. Every tile is ≥ 44 px tall,
///    keyboard-focusable, and announced as a selectable button in one
///    exclusive group; presses squish on the motion recipe's timing;
///  * a summary line: the picked colour's name, the word «selected» and
///    its HEX as an LTR chip;
///  * a custom colour sheet: hue + lightness sliders and a validated HEX
///    field with a live swatch.
/// There is no «Reset to default»: the owner removed it in round 27 —
/// picking Blue again is the way back.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../connection/connection_store.dart';
import '../../core/accent.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/s310_strings.dart';

/// The localized name of a preset.
String accentPresetName(AppStrings t, AccentPreset p) => switch (p) {
  AccentPreset.blue => t.accentBlue,
  AccentPreset.indigo => t.accentIndigo,
  AccentPreset.violet => t.accentViolet,
  AccentPreset.cyan => t.accentCyan,
  AccentPreset.teal => t.accentTeal,
  AccentPreset.emerald => t.accentEmerald,
  AccentPreset.orange => t.accentOrange,
  AccentPreset.rose => t.accentRose,
};

/// The smallest tap target a palette tile may have (WCAG / Material).
const double kAccentMinTarget = 44;

/// The rainbow ring of the «Custom» tile before a custom colour exists.
const SweepGradient _rainbow = SweepGradient(
  colors: [
    Color(0xFFEF4444),
    Color(0xFFF59E0B),
    Color(0xFF22C55E),
    Color(0xFF06B6D4),
    Color(0xFF3B82F6),
    Color(0xFF8B5CF6),
    Color(0xFFEC4899),
    Color(0xFFEF4444),
  ],
);

class AccentPicker extends StatelessWidget {
  const AccentPicker({super.key, required this.store});

  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final x = S310Strings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final accent = store.accent;
    final tones = accent.tones;
    final name = accent.isCustom
        ? t.accentCustom
        : accentPresetName(t, accent.preset!);
    final caption = TextStyle(
      fontFamily: 'IRANYekanX',
      fontSize: 11 * s,
      fontWeight: FontWeight.w600,
      color: AethColors.textSecondary,
    );
    return Directionality(
      textDirection: appContentDirection(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(start: 2 * s, bottom: 6 * s),
            child: Text(
              x.accentPreview,
              key: const ValueKey('accent-preview-caption'),
              style: caption,
            ),
          ),
          const AccentLivePreview(key: ValueKey('accent-preview')),
          SizedBox(height: 14 * s),
          LayoutBuilder(
            builder: (context, c) {
              const perRow = 3;
              final gap = 8 * s;
              final cell = (c.maxWidth - gap * (perRow - 1)) / perRow;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final p in AccentPreset.values)
                    SizedBox(
                      width: cell,
                      child: AccentSwatch(
                        key: ValueKey('accent-swatch-${p.name}'),
                        tones: AccentTones.forPreset(p),
                        label: accentPresetName(t, p),
                        selected: accent.preset == p,
                        onTap: () => store.setAccent(AethAccent.preset(p)),
                      ),
                    ),
                  SizedBox(
                    width: cell,
                    child: AccentSwatch(
                      key: const ValueKey('accent-custom'),
                      tones: accent.isCustom ? tones : null,
                      label: t.accentCustom,
                      selected: accent.isCustom,
                      onTap: () => _openCustom(context),
                    ),
                  ),
                ],
              );
            },
          ),
          SizedBox(height: 12 * s),
          // The summary: name · selected ············ HEX
          Container(
            key: const ValueKey('accent-summary'),
            padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 8 * s),
            decoration: BoxDecoration(
              color: AethColors.sheetDescCard,
              borderRadius: BorderRadius.circular(14 * s),
              border: Border.all(color: AethColors.hairline),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: Duration(
                    milliseconds: MotionScope.of(context).recipe.controlMs,
                  ),
                  width: 14 * s,
                  height: 14 * s,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [tones.light, tones.primary, tones.deep],
                    ),
                  ),
                ),
                SizedBox(width: 8 * s),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          key: const ValueKey('accent-selected-label'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'IRANYekanX',
                            fontSize: 12.5 * s,
                            fontWeight: FontWeight.w700,
                            color: AethColors.textPrimary,
                          ),
                        ),
                      ),
                      SizedBox(width: 6 * s),
                      Flexible(
                        child: Text(
                          x.accentSelected,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: caption.copyWith(fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: 8 * s),
                // The HEX is always an LTR run, even inside RTL rows.
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 8 * s,
                    vertical: 3 * s,
                  ),
                  decoration: BoxDecoration(
                    color: tones.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8 * s),
                    border: Border.all(
                      color: tones.primary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    AethAccent.hexOf(tones.primary),
                    key: const ValueKey('accent-selected-hex'),
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontSize: 11.5 * s,
                      fontWeight: FontWeight.w600,
                      color: AethColors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openCustom(BuildContext context) async {
    final initial = store.accent.isCustom
        ? store.accent.customSeed!
        : store.accent.tones.primary;
    final picked = await showModalBottomSheet<Color>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AethColors.surfaceFloating,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => CustomAccentSheet(initial: initial),
    );
    if (picked != null) store.setAccent(AethAccent.custom(picked));
  }
}

/// One palette tile: a rounded card with a tonal drop (light → primary →
/// deep) and the name; when picked, the card is tinted with its own
/// colour, outlined, and shows a check badge. [tones] null = the
/// «custom» tile's rainbow drop with a «+».
class AccentSwatch extends StatefulWidget {
  const AccentSwatch({
    super.key,
    required this.tones,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final AccentTones? tones;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<AccentSwatch> createState() => _AccentSwatchState();
}

class _AccentSwatchState extends State<AccentSwatch> {
  bool _pressed = false;

  void _activate() {
    AethHaptics.tap();
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    final d = Duration(milliseconds: recipe.controlMs);
    final tones = widget.tones;
    final sel = widget.selected;
    final ink = tones?.primary ?? AethColors.accentInk;
    final radius = BorderRadius.circular(14 * s);
    final drop = 24 * s;
    final height = (46 * s).clamp(kAccentMinTarget, double.infinity);
    return Semantics(
      button: true,
      selected: sel,
      inMutuallyExclusiveGroup: true,
      label: widget.label,
      onTap: _activate,
      excludeSemantics: true,
      child: AnimatedScale(
        duration: d,
        curve: recipe.controlCurve,
        scale: _pressed ? 0.95 : 1,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: _activate,
            onHighlightChanged: (v) => setState(() => _pressed = v),
            child: AnimatedContainer(
              duration: d,
              curve: ClampedCurve(recipe.controlCurve),
              height: height,
              padding: EdgeInsetsDirectional.only(start: 8 * s, end: 6 * s),
              decoration: BoxDecoration(
                borderRadius: radius,
                color: sel
                    ? ink.withValues(alpha: 0.14)
                    : AethColors.sheetDescCard,
                border: Border.all(
                  color: sel ? ink : AethColors.hairline,
                  width: sel ? 1.5 : 1,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: drop,
                    height: drop,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: tones == null
                          ? _rainbow
                          : LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [tones.light, tones.primary, tones.deep],
                              stops: const [0, 0.55, 1],
                            ),
                      boxShadow: sel
                          ? [
                              BoxShadow(
                                color: ink.withValues(alpha: 0.35),
                                blurRadius: 8,
                              ),
                            ]
                          : null,
                    ),
                    child: tones == null
                        ? Icon(
                            Icons.add_rounded,
                            size: 16 * s,
                            color: Colors.white,
                          )
                        : null,
                  ),
                  SizedBox(width: 7 * s),
                  Expanded(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontSize: 11.5 * s,
                        fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                        color: sel
                            ? AethColors.textPrimary
                            : AethColors.textSecondary,
                      ),
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: d,
                    transitionBuilder: (c, a) =>
                        ScaleTransition(scale: a, child: c),
                    child: sel
                        ? Container(
                            key: const ValueKey('accent-check'),
                            width: 18 * s,
                            height: 18 * s,
                            decoration: BoxDecoration(
                              color: ink,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.check_rounded,
                              size: 13 * s,
                              color: tones?.onAccent ?? Colors.white,
                            ),
                          )
                        : const SizedBox(key: ValueKey('off'), width: 0),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The live preview strip — painted ONLY from the lerped palette, so a
/// swatch tap visibly cross-fades it together with the whole app.
class AccentLivePreview extends StatelessWidget {
  const AccentLivePreview({super.key});

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final t = AppStrings.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 14 * s, vertical: 12 * s),
      decoration: BoxDecoration(
        color: AethColors.sheetDescCard,
        borderRadius: BorderRadius.circular(16 * s),
        border: Border.all(color: AethColors.hairline),
      ),
      child: Row(
        children: [
          // the connect orb
          Container(
            width: 46 * s,
            height: 46 * s,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: AethColors.accentConnectedGradient,
              boxShadow: [
                BoxShadow(color: AethColors.accentGlow, blurRadius: 16),
              ],
            ),
            child: Icon(
              Icons.power_settings_new_rounded,
              color: AethColors.onAccent,
              size: 22 * s,
            ),
          ),
          SizedBox(width: 12 * s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 10 * s,
                        vertical: 4 * s,
                      ),
                      decoration: BoxDecoration(
                        color: AethColors.accentContainer,
                        borderRadius: BorderRadius.circular(9 * s),
                        border: Border.all(color: AethColors.accentBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_rounded,
                            size: 12 * s,
                            color: AethColors.accentInk,
                          ),
                          SizedBox(width: 4 * s),
                          Text(
                            t.accentSelectedLabel,
                            style: TextStyle(
                              fontFamily: 'IRANYekanX',
                              fontSize: 10.5 * s,
                              fontWeight: FontWeight.w700,
                              color: AethColors.accentInk,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    // a tiny ON switch
                    Container(
                      width: 34 * s,
                      height: 20 * s,
                      padding: EdgeInsets.all(2 * s),
                      alignment: AlignmentDirectional.centerEnd,
                      decoration: BoxDecoration(
                        gradient: AethColors.accentConnectedGradient,
                        borderRadius: BorderRadius.circular(10 * s),
                      ),
                      child: Container(
                        width: 16 * s,
                        height: 16 * s,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 10 * s),
                // a progress track
                Container(
                  height: 6 * s,
                  decoration: BoxDecoration(
                    color: AethColors.speedTrack,
                    borderRadius: BorderRadius.circular(4 * s),
                    border: Border.all(color: AethColors.hairline, width: 0.5),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 62,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4 * s),
                            gradient: LinearGradient(
                              colors: [
                                AethColors.accentDeep,
                                AethColors.accentLight,
                              ],
                            ),
                          ),
                        ),
                      ),
                      const Spacer(flex: 38),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The custom color sheet: hue + lightness sliders, a validated HEX field,
/// a live swatch of the DERIVED family (what the app will actually use —
/// the seed is clamped into the legible band by [AccentTones.fromSeed]).
class CustomAccentSheet extends StatefulWidget {
  const CustomAccentSheet({super.key, required this.initial});

  final Color initial;

  @override
  State<CustomAccentSheet> createState() => _CustomAccentSheetState();
}

class _CustomAccentSheetState extends State<CustomAccentSheet> {
  late double _hue;
  late double _light;
  late double _sat;
  late final TextEditingController _hex;
  bool _hexValid = true;

  Color get _seed => HSLColor.fromAHSL(1, _hue, _sat, _light).toColor();

  @override
  void initState() {
    super.initState();
    final hsl = HSLColor.fromColor(widget.initial);
    _hue = hsl.hue;
    _sat = hsl.saturation < 0.45 ? 0.75 : hsl.saturation;
    _light = hsl.lightness.clamp(0.36, 0.56);
    _hex = TextEditingController(text: AethAccent.hexOf(widget.initial));
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _syncHex() {
    _hex.text = AethAccent.hexOf(_seed);
    _hexValid = true;
  }

  void _onHex(String v) {
    final c = AethAccent.parseHex(v);
    setState(() {
      _hexValid = c != null;
      if (c != null) {
        final hsl = HSLColor.fromColor(c);
        _hue = hsl.hue;
        _sat = hsl.saturation;
        _light = hsl.lightness.clamp(0.36, 0.56);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final tones = AccentTones.fromSeed(_seed);
    final textStyle = TextStyle(
      fontFamily: 'IRANYekanX',
      fontSize: 12 * s,
      color: AethColors.textSecondary,
    );
    return Directionality(
      textDirection: appContentDirection(context),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20 * s,
          14 * s,
          20 * s,
          20 * s + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40 * s,
                height: 4 * s,
                decoration: BoxDecoration(
                  color: AethColors.hairline,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            SizedBox(height: 14 * s),
            Row(
              children: [
                Container(
                  key: const ValueKey('accent-custom-preview'),
                  width: 52 * s,
                  height: 52 * s,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [tones.light, tones.primary, tones.deep],
                    ),
                    boxShadow: [BoxShadow(color: tones.glow, blurRadius: 14)],
                  ),
                ),
                SizedBox(width: 14 * s),
                Expanded(
                  child: Text(
                    t.accentCustomTitle,
                    style: TextStyle(
                      fontFamily: 'IRANYekanX',
                      fontWeight: FontWeight.w700,
                      fontSize: 16 * s,
                      color: AethColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: 18 * s),
            Text(t.accentHue, style: textStyle),
            _GradientSlider(
              key: const ValueKey('accent-hue'),
              value: _hue / 360,
              colors: [
                for (var h = 0; h <= 360; h += 60)
                  HSLColor.fromAHSL(1, h.toDouble(), 0.8, 0.5).toColor(),
              ],
              onChanged: (v) => setState(() {
                _hue = v * 360;
                if (_sat < 0.45) _sat = 0.75;
                _syncHex();
              }),
            ),
            SizedBox(height: 8 * s),
            Text(t.accentTone, style: textStyle),
            _GradientSlider(
              key: const ValueKey('accent-lightness'),
              value: (_light - 0.36) / 0.20,
              colors: [
                HSLColor.fromAHSL(1, _hue, _sat, 0.36).toColor(),
                HSLColor.fromAHSL(1, _hue, _sat, 0.56).toColor(),
              ],
              onChanged: (v) => setState(() {
                _light = 0.36 + v * 0.20;
                _syncHex();
              }),
            ),
            SizedBox(height: 12 * s),
            TextField(
              key: const ValueKey('accent-hex-field'),
              controller: _hex,
              onChanged: _onHex,
              textDirection: TextDirection.ltr,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
                LengthLimitingTextInputFormatter(7),
              ],
              style: TextStyle(
                fontFamily: 'IRANYekanX',
                fontSize: 14 * s,
                color: AethColors.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                hintText: t.accentHexHint,
                errorText: _hexValid ? null : t.accentHexInvalid,
                filled: true,
                fillColor: AethColors.sheetDescCard,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12 * s),
                  borderSide: BorderSide(color: AethColors.hairline),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12 * s),
                  borderSide: BorderSide(color: AethColors.hairline),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12 * s),
                  borderSide: BorderSide(color: tones.primary, width: 1.5),
                ),
              ),
            ),
            SizedBox(height: 16 * s),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    key: const ValueKey('accent-cancel'),
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: AethColors.textSecondary,
                      minimumSize: Size.fromHeight(44 * s),
                    ),
                    child: Text(
                      t.accentCancel,
                      style: const TextStyle(fontFamily: 'IRANYekanX'),
                    ),
                  ),
                ),
                SizedBox(width: 10 * s),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('accent-apply'),
                    onPressed: _hexValid
                        ? () => Navigator.of(context).pop(_seed)
                        : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: tones.primary,
                      foregroundColor: tones.onAccent,
                      minimumSize: Size.fromHeight(44 * s),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14 * s),
                      ),
                    ),
                    child: Text(
                      t.accentApply,
                      style: const TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A slider drawn on a gradient track (hue / lightness).
class _GradientSlider extends StatelessWidget {
  const _GradientSlider({
    super.key,
    required this.value,
    required this.colors,
    required this.onChanged,
  });

  final double value;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      // Color ramps read left → right in every language.
      textDirection: TextDirection.ltr,
      child: SizedBox(
        height: 40 * s,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              top: 14 * s,
              bottom: 14 * s,
              left: 12 * s,
              right: 12 * s,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6 * s),
                  gradient: LinearGradient(colors: colors),
                ),
              ),
            ),
            SliderTheme(
              data: SliderThemeData(
                trackHeight: 0,
                activeTrackColor: Colors.transparent,
                inactiveTrackColor: Colors.transparent,
                thumbColor: Colors.white,
                overlayColor: Colors.white.withValues(alpha: 0.18),
                thumbShape: RoundSliderThumbShape(
                  enabledThumbRadius: 10 * s,
                  elevation: 3,
                ),
              ),
              child: Slider(value: value.clamp(0.0, 1.0), onChanged: onChanged),
            ),
          ],
        ),
      ),
    );
  }
}
