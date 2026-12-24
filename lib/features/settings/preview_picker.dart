/// Round 26 — the owner's own picker design («انتخاب تم» / «انتخاب شکل
/// انتخاب پروتکل»), used by the Display mode, Home screen look and
/// Protocol picker style sections of the Appearance page.
///
/// GEOMETRY — read from the owner's SVGs (902-wide artboard, everything
/// below in those units and scaled by u = cardWidth / 902):
///  * the card: 77 side padding, 55 top, 59 bottom, corner 43.5;
///  * a row of 199×252 preview tiles (corner 41), spaced edge to edge
///    across the 747-wide content (75 between three tiles);
///  * 63 between the tiles' bottoms and the segmented track;
///  * the track: 747×113, corner 39, inner inset 11 (vertical) / 13
///    (horizontal); the pill 178×91, corner 34 — the end pills hug the
///    track ends and every label rides its pill's centre.
///
/// The SELECTED state is NOT the artboard's flat blue: it is the
/// Animation section's own selection treatment ([SettingSegmented] +
/// [segmentPillDecoration]: the accent gradient pill, the accent glow,
/// the on-accent bold label and the motion style's control timing), so
/// every picker on the page selects the same way and follows the accent.
/// The previews are drawn from the live palette (light/night tones), not
/// from the artboard's literal colours. The card itself carries no shadow.
library;

import 'package:flutter/material.dart';

import '../../connection/connection_store.dart';
import '../../core/app_theme.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import 'settings_controls.dart';

/// Artboard units → the card's own width.
const double _artW = 902;
const double _contentW = 747;

/// One option: its value, label and preview painter.
class PreviewOption<T> {
  const PreviewOption({
    required this.value,
    required this.label,
    required this.preview,
  });

  final T value;
  final String label;

  /// Builds the 199×252 (artboard units) preview tile at scale `u`.
  final Widget Function(double u) preview;
}

class SettingPreviewPicker<T> extends StatelessWidget {
  const SettingPreviewPicker({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    required this.keyId,
  });

  final List<PreviewOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final String keyId;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return LayoutBuilder(
      builder: (context, c) {
        final u = c.maxWidth / _artW;
        // Round 27 (item 2) — a TWO-option picker (Home screen look) no
        // longer stretches its tiles to the card's edges: the tiles sit
        // side by side as compact tiles (the three-tile pitch: 199 wide,
        // 75 apart) and the segmented track narrows to them, centred.
        final n = options.length;
        final contentW = n >= 3 ? _contentW : n * 199 + (n - 1) * 75.0;
        return Container(
          key: ValueKey('preview-picker-$keyId'),
          decoration: BoxDecoration(
            color: AethColors.cardDark,
            borderRadius: BorderRadius.circular(43.5 * u),
            border: Border.all(color: AethColors.hairline),
            // Owner: settings cards carry NO shadow.
          ),
          padding: EdgeInsets.fromLTRB(77 * u, 55 * u, 77 * u, 59 * u),
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: contentW * u,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Directionality(
                  textDirection: appContentDirection(context),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final o in options)
                        ExcludeSemantics(
                          child: GestureDetector(
                            key: ValueKey('preview-$keyId-${o.label}'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              AethHaptics.tap();
                              onSelect(o.value);
                            },
                            child: SizedBox(
                              width: 199 * u,
                              height: 252 * u,
                              child: o.preview(u),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(height: 63 * u),
                SettingSegmented<T>(
                  keyId: keyId,
                  options: [for (final o in options) (o.value, o.label)],
                  selected: selected,
                  onSelect: onSelect,
                  height: 113 * u,
                  trackRadius: 39 * u,
                  pillRadius: 34 * u,
                  inset: EdgeInsets.symmetric(
                    horizontal: 13 * u,
                    vertical: 11 * u,
                  ),
                  pillWidthFraction: 178 / (contentW - 26),
                  fontSize: 14 * s,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// The previews — every geometry below is the artboard's, relative to the
// tile's own top-left corner.
// ---------------------------------------------------------------------------

/// The rounded tile every preview sits on (199×252, corner 41).
class PreviewTile extends StatelessWidget {
  const PreviewTile({
    super.key,
    required this.u,
    required this.children,
    this.color,
    this.gradient,
  });

  final double u;
  final List<Widget> children;
  final Color? color;
  final Gradient? gradient;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      // The sketches are pictures — LTR-locked like the artboard.
      textDirection: TextDirection.ltr,
      child: Container(
        width: 199 * u,
        height: 252 * u,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: gradient == null ? (color ?? _tileColor) : null,
          gradient: gradient,
          borderRadius: BorderRadius.circular(41 * u),
        ),
        child: Stack(children: children),
      ),
    );
  }
}

/// The tile ground of the current palette (the artboard's #F4F5F9 on a
/// white card — the page ground on the card tier, light or night).
Color get _tileColor => AethColors.bgScreen;

/// The sketch bar fill: from the card tier into the tile (the artboard's
/// white → #F4F5F9 fade).
LinearGradient _barFade({
  required Color from,
  required Color to,
  bool vertical = false,
}) => LinearGradient(
  begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
  end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
  colors: [from, to],
);

Widget _bar(
  double u, {
  required double x,
  required double y,
  required double w,
  required double h,
  required Gradient fill,
  double r = 8,
}) => Positioned(
  left: x * u,
  top: y * u,
  width: w * u,
  height: h * u,
  child: DecoratedBox(
    decoration: BoxDecoration(
      gradient: fill,
      borderRadius: BorderRadius.circular(r * u),
    ),
  ),
);

/// «حالت نمایش» — light / night / auto. The tiles show the REAL light and
/// night grounds of the current accent's palettes.
class ThemeModePreview extends StatelessWidget {
  const ThemeModePreview({super.key, required this.pick, required this.u});

  final AethThemePick pick;
  final double u;

  @override
  Widget build(BuildContext context) {
    final tones = AethThemeSync.accent;
    final light = AethPal.lightFor(tones);
    final night = AethPal.nightFor(tones);
    final lightGround = light.bgScreen;
    final nightGround = night.bgScreen;
    // Four list bars at x 33, y 36 + 51·i, 134×27.
    List<Widget> bars(Gradient fill) => [
      for (var i = 0; i < 4; i++)
        _bar(u, x: 33, y: 36 + 51.0 * i, w: 134, h: 27, fill: fill),
    ];
    switch (pick) {
      case AethThemePick.light:
        return PreviewTile(
          u: u,
          color: lightGround,
          children: bars(_barFade(from: light.cardDark, to: lightGround)),
        );
      case AethThemePick.night:
        return PreviewTile(
          u: u,
          color: nightGround,
          children: bars(
            _barFade(
              from: Color.lerp(nightGround, Colors.white, 0.16)!,
              to: nightGround,
            ),
          ),
        );
      case AethThemePick.auto:
        // The artboard's hard diagonal: night top-end, light bottom-start
        // (gradient (182.5, 0) → (0, 236), split at 50 %).
        return PreviewTile(
          u: u,
          gradient: LinearGradient(
            begin: const Alignment(0.834, -1),
            end: const Alignment(-1, 0.873),
            colors: [nightGround, nightGround, lightGround, lightGround],
            stops: const [0, 0.5, 0.5, 1],
          ),
          children: bars(
            _barFade(
              from: Color.lerp(lightGround, const Color(0xFF8A8F99), 0.25)!,
              to: lightGround,
            ),
          ),
        );
    }
  }
}

/// «سبک انتخاب پروتکل» — compact tiles / gallery / button.
class ProtocolStylePreview extends StatelessWidget {
  const ProtocolStylePreview({super.key, required this.style, required this.u});

  final ProtocolPickerStyle style;
  final double u;

  @override
  Widget build(BuildContext context) {
    final from = AethColors.cardDark;
    final to = _tileColor;
    final h = _barFade(from: from, to: to);
    final v = _barFade(from: from, to: to, vertical: true);
    return PreviewTile(
      u: u,
      children: switch (style) {
        // 2 × 4 cells 54×32 at x 33 / 113, y 38 + 48·i.
        ProtocolPickerStyle.tiles => [
          for (var r = 0; r < 4; r++)
            for (final x in const [33.0, 113.0])
              _bar(u, x: x, y: 38 + 48.0 * r, w: 54, h: 32, fill: h),
        ],
        // 3 × 3 cells 33×44 at x 32 / 83 / 134, y 38 + 66·i (vertical fade).
        ProtocolPickerStyle.gallery => [
          for (var r = 0; r < 3; r++)
            for (final x in const [32.0, 83.0, 134.0])
              _bar(u, x: x, y: 38 + 66.0 * r, w: 33, h: 44, fill: v),
        ],
        // One bar 134×32 at the bottom (x 33, y 182).
        ProtocolPickerStyle.button => [
          _bar(u, x: 33, y: 182, w: 134, h: 32, fill: h),
        ],
      },
    );
  }
}

/// «نمای صفحهٔ اصلی» — Look 1 / Look 2, in the same sketch language.
class HomeLookStylePreview extends StatelessWidget {
  const HomeLookStylePreview({super.key, required this.look, required this.u});

  final HomeLook look;
  final double u;

  @override
  Widget build(BuildContext context) {
    final from = AethColors.cardDark;
    final to = _tileColor;
    final h = _barFade(from: from, to: to);
    final v = _barFade(from: from, to: to, vertical: true);
    final accent = AethColors.accentConnected;
    Widget dot(double cx, double cy, double d, Color c) => Positioned(
      left: (cx - d / 2) * u,
      top: (cy - d / 2) * u,
      width: d * u,
      height: d * u,
      child: DecoratedBox(
        decoration: BoxDecoration(color: c, shape: BoxShape.circle),
      ),
    );
    return PreviewTile(
      u: u,
      children: switch (look) {
        // Look 1: the centred hero disc, the status pill under it, the
        // two stacked cards at the bottom.
        HomeLook.one => [
          Positioned(
            left: (99.5 - 34) * u,
            top: 34 * u,
            width: 68 * u,
            height: 68 * u,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: v, shape: BoxShape.circle),
            ),
          ),
          dot(99.5, 68, 14, accent.withValues(alpha: 0.55)),
          _bar(u, x: 64.5, y: 116, w: 70, h: 16, fill: h, r: 8),
          _bar(u, x: 33, y: 150, w: 134, h: 32, fill: h),
          _bar(u, x: 33, y: 194, w: 134, h: 32, fill: h),
        ],
        // Look 2: the map band with its pin, the big rounded connect
        // button and the bottom sheet.
        HomeLook.two => [
          _bar(u, x: 33, y: 30, w: 134, h: 70, fill: v, r: 18),
          dot(118, 58, 12, accent.withValues(alpha: 0.55)),
          _bar(u, x: 72.5, y: 104, w: 54, h: 54, fill: v, r: 18),
          Positioned(
            left: 0,
            right: 0,
            top: 176 * u,
            bottom: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: v,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(30 * u),
                ),
              ),
            ),
          ),
          _bar(u, x: 33, y: 200, w: 134, h: 24, fill: h),
        ],
        // Look 3 («سایفون»): the round status orb, the round speed dot
        // and the bottom row — the protocol disc beside the slide track.
        HomeLook.psiphon => [
          Positioned(
            left: (99.5 - 38) * u,
            top: 40 * u,
            width: 76 * u,
            height: 76 * u,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: v, shape: BoxShape.circle),
            ),
          ),
          dot(99.5, 142, 16, accent.withValues(alpha: 0.55)),
          dot(45, 206, 24, from),
          _bar(u, x: 63, y: 194, w: 104, h: 24, fill: h, r: 12),
          dot(155, 206, 20, accent.withValues(alpha: 0.55)),
        ],
      },
    );
  }
}
