/// Settings → Appearance → Accent color (S3.11 item 2 — a new concept,
/// replacing the S3.10 tile grid).
///
/// «Spotlight + tonal discs»:
///  * a SPOTLIGHT card on top carries the hierarchy: the picked colour's
///    name (largest type on the card), «selected», its HEX as an LTR chip,
///    the accent's tonal scale (pale · light · primary · deep) and a live
///    preview of real controls (filled button, switch, check chip,
///    progress) painted from the LIVE palette, so it cross-fades with the
///    whole app the moment a colour is picked;
///  * below it, one row of TONAL DISCS (Material You's wallpaper-colour
///    swatches; macOS / Fluent accent rows): each preset is a circle split
///    into its own tones — primary over light | deep. Discs are ≥ 44 px,
///    named by tooltip + Semantics, keyboard-focusable with a visible
///    focus ring, one exclusive selectable group. The picked disc gets an
///    outer ring and a check in its centre, so the choice never rests on
///    colour alone; the last disc is «Custom» (a conic rainbow with + / a
///    pen once a custom colour exists) which opens the custom sheet.
/// There is no «Reset to default»: the owner removed it in round 27 —
/// picking Blue again is the way back.
library;

import 'dart:math' as math;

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

/// The smallest tap target a disc may have (WCAG / Material).
const double kAccentMinTarget = 44;

/// The largest disc (a wide desktop window does not blow them up).
const double kAccentMaxDisc = 56;

/// The conic rainbow of the «Custom» disc.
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
    final s = (MediaQuery.sizeOf(context).width / AethGeometry.refWidth).clamp(
      0.85,
      1.25,
    );
    final accent = store.accent;
    final tones = accent.tones;
    final name = accent.isCustom
        ? t.accentCustom
        : accentPresetName(t, accent.preset!);
    final d = Duration(milliseconds: MotionScope.of(context).recipe.controlMs);
    return Directionality(
      textDirection: appContentDirection(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ---- the spotlight ----
          AnimatedContainer(
            key: const ValueKey('accent-summary'),
            duration: d,
            padding: EdgeInsets.fromLTRB(14 * s, 12 * s, 14 * s, 12 * s),
            decoration: BoxDecoration(
              color: tones.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(18 * s),
              border: Border.all(color: tones.primary.withValues(alpha: 0.30)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            key: const ValueKey('accent-selected-label'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'IRANYekanX',
                              fontSize: 17 * s,
                              fontWeight: FontWeight.w800,
                              color: AethColors.textPrimary,
                            ),
                          ),
                          SizedBox(height: 2 * s),
                          Row(
                            children: [
                              Icon(
                                Icons.check_circle_rounded,
                                size: 13 * s,
                                color: AethColors.accentInk,
                              ),
                              SizedBox(width: 4 * s),
                              Flexible(
                                child: Text(
                                  x.accentSelected,
                                  key: const ValueKey('accent-selected-word'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'IRANYekanX',
                                    fontSize: 11.5 * s,
                                    fontWeight: FontWeight.w600,
                                    color: AethColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: 8 * s),
                    // The HEX is always an LTR run, even inside RTL rows.
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 9 * s,
                        vertical: 4 * s,
                      ),
                      decoration: BoxDecoration(
                        color: AethColors.sheetDescCard,
                        borderRadius: BorderRadius.circular(9 * s),
                        border: Border.all(color: AethColors.hairline),
                      ),
                      child: Text(
                        AethAccent.hexOf(tones.primary),
                        key: const ValueKey('accent-selected-hex'),
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          fontFamily: 'IRANYekanX',
                          fontSize: 12 * s,
                          fontWeight: FontWeight.w700,
                          color: AethColors.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 10 * s),
                // the tonal scale of the picked accent
                ExcludeSemantics(
                  child: ClipRRect(
                    key: const ValueKey('accent-scale'),
                    borderRadius: BorderRadius.circular(6 * s),
                    child: SizedBox(
                      height: 10 * s,
                      child: Row(
                        children: [
                          for (final c in [
                            tones.pale,
                            tones.light,
                            tones.primary,
                            tones.deep,
                          ])
                            Expanded(
                              child: AnimatedContainer(duration: d, color: c),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 12 * s),
                Text(
                  x.accentPreview,
                  key: const ValueKey('accent-preview-caption'),
                  style: TextStyle(
                    fontFamily: 'IRANYekanX',
                    fontSize: 11 * s,
                    fontWeight: FontWeight.w600,
                    color: AethColors.textSecondary,
                  ),
                ),
                SizedBox(height: 6 * s),
                const AccentLivePreview(key: ValueKey('accent-preview')),
              ],
            ),
          ),
          SizedBox(height: 14 * s),
          // ---- the tonal discs ----
          FocusTraversalGroup(
            child: LayoutBuilder(
              builder: (context, c) {
                const count = 9; // 8 presets + Custom
                final gap = 6 * s;
                // one row when it fits at ≥ 44 px; else two balanced rows
                var perRow = count;
                if ((c.maxWidth - gap * (count - 1)) / count <
                    kAccentMinTarget + 4) {
                  perRow = 5;
                }
                final cell = math.min(
                  kAccentMaxDisc + 12,
                  (c.maxWidth - gap * (perRow - 1)) / perRow,
                );
                final disc = cell.clamp(kAccentMinTarget, kAccentMaxDisc);
                return Wrap(
                  alignment: WrapAlignment.center,
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final p in AccentPreset.values)
                      SizedBox(
                        width: cell,
                        child: Center(
                          child: AccentSwatch(
                            key: ValueKey('accent-swatch-${p.name}'),
                            tones: AccentTones.forPreset(p),
                            label: accentPresetName(t, p),
                            selected: accent.preset == p,
                            diameter: disc,
                            onTap: () => store.setAccent(AethAccent.preset(p)),
                          ),
                        ),
                      ),
                    SizedBox(
                      width: cell,
                      child: Center(
                        child: AccentSwatch(
                          key: const ValueKey('accent-custom'),
                          tones: null,
                          customDone: accent.isCustom,
                          label: t.accentCustom,
                          selected: accent.isCustom,
                          diameter: disc,
                          onTap: () => _openCustom(context),
                        ),
                      ),
                    ),
                  ],
                );
              },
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

/// One tonal disc: a circle split into its tones (primary over light |
/// deep). Picked = an outer ring + a check in the centre. [tones] null =
/// the «Custom» disc (conic rainbow with + , or a pen once [customDone]).
class AccentSwatch extends StatefulWidget {
  const AccentSwatch({
    super.key,
    required this.tones,
    required this.label,
    required this.selected,
    required this.onTap,
    this.diameter = 48,
    this.customDone = false,
  });

  final AccentTones? tones;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double diameter;
  final bool customDone;

  @override
  State<AccentSwatch> createState() => _AccentSwatchState();
}

class _AccentSwatchState extends State<AccentSwatch> {
  bool _pressed = false;
  bool _focused = false;
  bool _hover = false;

  void _activate() {
    AethHaptics.tap();
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final recipe = MotionScope.of(context).recipe;
    final d = Duration(milliseconds: recipe.controlMs);
    final tones = widget.tones;
    final sel = widget.selected;
    final size = widget.diameter;
    const ringGap = 3.0;
    final ringW = sel ? 2.5 : (_focused ? 2.0 : 0.0);
    final inner = size - 2 * (ringGap + 2.5);
    final ringColor = _focused && !sel
        ? AethColors.accentInk
        : AethColors.textPrimary;
    return Semantics(
      button: true,
      selected: sel,
      inMutuallyExclusiveGroup: true,
      label: widget.label,
      onTap: _activate,
      excludeSemantics: true,
      child: Tooltip(
        message: widget.label,
        excludeFromSemantics: true,
        child: AnimatedScale(
          duration: d,
          curve: recipe.controlCurve,
          scale: _pressed ? 0.92 : (_hover && !sel ? 1.04 : 1),
          child: Material(
            type: MaterialType.transparency,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _activate,
              onHighlightChanged: (v) => setState(() => _pressed = v),
              onFocusChange: (v) => setState(() => _focused = v),
              onHover: (v) => setState(() => _hover = v),
              child: AnimatedContainer(
                duration: d,
                curve: ClampedCurve(recipe.controlCurve),
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: ringW == 0
                      ? null
                      : Border.all(color: ringColor, width: ringW),
                ),
                child: SizedBox(
                  width: inner,
                  height: inner,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: tones == null
                            ? const DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: _rainbow,
                                ),
                              )
                            : CustomPaint(
                                painter: _TonalDiscPainter(
                                  tones,
                                  AethColors.hairline,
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
                                width: inner * 0.46,
                                height: inner * 0.46,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.22,
                                      ),
                                      blurRadius: 4,
                                    ),
                                  ],
                                ),
                                child: Icon(
                                  Icons.check_rounded,
                                  size: inner * 0.34,
                                  color: tones?.deep ?? const Color(0xFF111827),
                                ),
                              )
                            : tones == null
                            ? Container(
                                key: const ValueKey('custom-glyph'),
                                width: inner * 0.46,
                                height: inner * 0.46,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.9),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  widget.customDone
                                      ? Icons.edit_rounded
                                      : Icons.add_rounded,
                                  size: inner * 0.32,
                                  color: const Color(0xFF111827),
                                ),
                              )
                            : const SizedBox(key: ValueKey('off')),
                      ),
                    ],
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

/// primary over the top half; light (start) | deep (end) below — the
/// Material You wallpaper-colour swatch shape. A hairline rim keeps pale
/// tones visible on a light card.
class _TonalDiscPainter extends CustomPainter {
  _TonalDiscPainter(this.tones, this.rim);

  final AccentTones tones;
  final Color rim;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    final p = Paint()..isAntiAlias = true;
    canvas.drawArc(r, math.pi, math.pi, true, p..color = tones.primary);
    canvas.drawArc(r, math.pi / 2, math.pi / 2, true, p..color = tones.light);
    canvas.drawArc(r, 0, math.pi / 2, true, p..color = tones.deep);
    canvas.drawCircle(
      r.center,
      size.width / 2 - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = rim,
    );
  }

  @override
  bool shouldRepaint(_TonalDiscPainter old) =>
      old.tones != tones || old.rim != rim;
}

/// The live preview — real control shapes painted ONLY from the lerped
/// palette, so a pick visibly cross-fades it together with the whole app.
class AccentLivePreview extends StatelessWidget {
  const AccentLivePreview({super.key});

  @override
  Widget build(BuildContext context) {
    final s = (MediaQuery.sizeOf(context).width / AethGeometry.refWidth).clamp(
      0.85,
      1.25,
    );
    final t = AppStrings.of(context);
    return ExcludeSemantics(
      child: Container(
        padding: EdgeInsets.all(10 * s),
        decoration: BoxDecoration(
          color: AethColors.sheetDescCard,
          borderRadius: BorderRadius.circular(14 * s),
          border: Border.all(color: AethColors.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                // a filled button
                Container(
                  height: 30 * s,
                  padding: EdgeInsets.symmetric(horizontal: 12 * s),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: AethColors.accentConnectedGradient,
                    borderRadius: BorderRadius.circular(15 * s),
                    boxShadow: [
                      BoxShadow(color: AethColors.accentGlow, blurRadius: 10),
                    ],
                  ),
                  child: Icon(
                    Icons.power_settings_new_rounded,
                    color: AethColors.onAccent,
                    size: 17 * s,
                  ),
                ),
                SizedBox(width: 8 * s),
                // a check chip
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Container(
                      height: 30 * s,
                      padding: EdgeInsets.symmetric(horizontal: 10 * s),
                      decoration: BoxDecoration(
                        color: AethColors.accentContainer,
                        borderRadius: BorderRadius.circular(10 * s),
                        border: Border.all(color: AethColors.accentBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_rounded,
                            size: 13 * s,
                            color: AethColors.accentInk,
                          ),
                          SizedBox(width: 4 * s),
                          Flexible(
                            child: Text(
                              t.accentSelectedLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'IRANYekanX',
                                fontSize: 11 * s,
                                fontWeight: FontWeight.w700,
                                color: AethColors.accentInk,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(width: 8 * s),
                // an ON switch
                Container(
                  width: 36 * s,
                  height: 21 * s,
                  padding: EdgeInsets.all(2 * s),
                  alignment: AlignmentDirectional.centerEnd,
                  decoration: BoxDecoration(
                    gradient: AethColors.accentConnectedGradient,
                    borderRadius: BorderRadius.circular(11 * s),
                  ),
                  child: Container(
                    width: 17 * s,
                    height: 17 * s,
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
