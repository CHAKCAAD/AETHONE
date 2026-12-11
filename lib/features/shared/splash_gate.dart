/// UI polish 12-11 — THE ONE-STAGE SPLASH (owner: «اسپلش اسکرین دو مرحله
/// داره … رنگ‌ها قشنگ نیست»; reference: splash.svg, 402×874).
///
/// Why it looked like two stages: the native launch screen followed the
/// SYSTEM night mode while this gate followed the APP's own theme pick
/// (a night phone with a light app showed a dark native frame, then a
/// white Flutter frame — two different splashes), and the glyph-only art
/// had nothing that carried over between them. Now:
///
///  * the native launch window (pre-12 `launch_background`) and the
///    API-31 `windowSplashScreen*` draw the APP TILE (the brand-gradient
///    squircle, white mark, signal ring, cyan spark — rendered by
///    scripts/brand/build_splash_tile.py) at [AethGeometry.splashTileSize]
///    dp, dead centre, on the flat [AethColors.splashBg];
///
///  * this gate's FIRST frame is that exact picture ([SplashTilePainter]
///    paints the same geometry/colours at the same fixed dp), and both
///    sides read the SYSTEM brightness (the native `-night` qualifiers ↔
///    `MediaQuery.platformBrightness`) — they can never disagree;
///
///  * from there the ONE stage simply comes alive inside the hold: the
///    flat field blooms into the brand gradient, the concentric rings and
///    the cyan glow fade in, the tile gains its soft shadow, the wordmark
///    and tagline rise in under it and the loading dots tick — then the
///    whole splash fades while the tile eases up ~6 %, revealing the
///    already-built app.
///
/// The master kill-switch ([MotionStyle.off]) mounts no overlay at all.
/// The overlay is [IgnorePointer]-wrapped and the child stays mounted.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../../connection/connection_store.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';

/// Wraps the app's first screen for the splash beat. Constructed ONCE at
/// the root (see `AethoneApp.home`); the overlay unmounts itself when its
/// clock completes and never returns for the life of the process.
class SplashGate extends StatefulWidget {
  const SplashGate({super.key, required this.store, required this.child});

  final ConnectionStore store;
  final Widget child;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate>
    with SingleTickerProviderStateMixin {
  /// The single clock for the whole beat (null until the style resolves —
  /// and forever under the kill-switch).
  AnimationController? _clock;

  /// The beat is done — the overlay never mounts again.
  bool _done = false;

  /// Guards the one-time arm (didChangeDependencies can re-fire).
  bool _armed = false;

  /// The hold, in ms (the composition's entrance plays INSIDE it). NOT
  /// style-scaled — it is a pause, not motion.
  static const int _holdMs = MotionDurations.splashHold;

  /// The tile's gentle rise while the splash fades out.
  static const double _exitScale = 0.06;

  late Duration _intro;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_armed) return;
    _armed = true;
    // The style needs MediaQuery (the reduce-motion clamp), so it resolves
    // here rather than initState.
    final style = widget.store.effectiveMotionStyle(context);
    if (style == MotionStyle.off) {
      _done = true; // the kill-switch: no splash layer at all
      return;
    }
    _intro = motionDuration(style, MotionDurations.splashIntro);
    final out = motionDuration(style, MotionDurations.splashOut);
    _clock =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: _holdMs) + out,
          )
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed) {
              setState(() => _done = true);
            }
          })
          ..forward();
  }

  @override
  void dispose() {
    _clock?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clock = _clock;
    if (_done || clock == null) return widget.child;
    final totalMs = clock.duration!.inMilliseconds;
    final holdEnd = _holdMs / totalMs;
    final introEnd = math.min(_intro.inMilliseconds, _holdMs) / totalMs;
    final night = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final strings = AppStrings.of(context);
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: clock,
              builder: (context, _) {
                final v = clock.value;
                // [0, introEnd]: the composition blooms in from the
                // native frame (staggered slices of the intro).
                double inAt(double from, double to) => introEnd <= 0
                    ? 1
                    : Curves.easeOutCubic.transform(
                        Interval(
                          (from * introEnd).clamp(0.0, 1.0),
                          (to * introEnd).clamp(0.0, 1.0),
                        ).transform(v),
                      );
                // [holdEnd, 1]: the reveal.
                final exit = Interval(
                  holdEnd,
                  1,
                  curve: Curves.easeInOut,
                ).transform(v);
                return AnnotatedRegion<SystemUiOverlayStyle>(
                  // The field is a dark brand blue in both modes.
                  value: SystemUiOverlayStyle.light,
                  child: Opacity(
                    opacity: 1 - exit,
                    child: SplashScene(
                      key: const ValueKey('splash-surface'),
                      night: night,
                      field: inAt(0, 0.8),
                      rings: inAt(0.1, 1),
                      shadow: inAt(0.2, 1),
                      wordmark: inAt(0.3, 1),
                      footer: inAt(0.5, 1),
                      dotsPhase: v / holdEnd,
                      exit: exit,
                      exitScale: _exitScale,
                      tagline: strings.splashTagline,
                      footerText: strings.splashLoading,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// The splash picture at one instant. Every progress is 0 → 1; with all
/// of them at 0 it is EXACTLY the native launch frame (flat field + tile).
class SplashScene extends StatelessWidget {
  const SplashScene({
    super.key,
    required this.night,
    this.field = 1,
    this.rings = 1,
    this.shadow = 1,
    this.wordmark = 1,
    this.footer = 1,
    this.dotsPhase = 0,
    this.exit = 0,
    this.exitScale = 0.06,
    this.tagline = '',
    this.footerText = '',
  });

  final bool night;
  final double field;
  final double rings;
  final double shadow;
  final double wordmark;
  final double footer;

  /// 0 → 1 across the hold: which loading dot is lit.
  final double dotsPhase;
  final double exit;
  final double exitScale;
  final String tagline;
  final String footerText;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // Decorations scale with the screen (reference 402 wide); the TILE is
    // fixed dp (the native handoff).
    final s = size.width / AethGeometry.refWidth;
    final center = Offset(size.width / 2, size.height / 2);
    const tile = AethGeometry.splashTileSize;
    final textTop = center.dy + tile / 2 + 30;
    final lift = (1 - wordmark) * 14;
    // The overlay sits above the app's Scaffold (no Material ancestor):
    // a plain text style, never the debug underline.
    return ColoredBox(
      color: AethColors.splashBg(night: night),
      child: DefaultTextStyle(
        style: const TextStyle(decoration: TextDecoration.none),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // The brand gradient + rings + glows, blooming in.
            Opacity(
              opacity: field,
              child: CustomPaint(
                painter: _SplashFieldPainter(
                  night: night,
                  rings: rings,
                  center: center,
                  s: s,
                ),
              ),
            ),
            // The tile — dead centre, fixed dp.
            Positioned(
              left: center.dx - tile / 2,
              top: center.dy - tile / 2,
              width: tile,
              height: tile,
              child: Transform.scale(
                scale: 1 + exitScale * exit,
                child: SplashTile(shadow: shadow),
              ),
            ),
            // The wordmark + tagline, rising in under the tile.
            Positioned(
              left: 0,
              right: 0,
              top: textTop + lift,
              child: Opacity(
                opacity: wordmark,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'AETHONE',
                      key: const ValueKey('splash-wordmark'),
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontWeight: FontWeight.w800,
                        fontSize: 34 * s,
                        letterSpacing: 3 * s,
                        height: 1.2,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                    SizedBox(height: 8 * s),
                    Text(
                      tagline,
                      textAlign: TextAlign.center,
                      textDirection: appContentDirection(context),
                      style: TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontWeight: FontWeight.w400,
                        fontSize: 15 * s,
                        color: const Color(0xD1FFFFFF),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // The loading dots + the quiet footer line.
            Positioned(
              left: 0,
              right: 0,
              bottom: math.max(
                48 * s,
                MediaQuery.paddingOf(context).bottom + 28 * s,
              ),
              child: Opacity(
                opacity: footer,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SplashDots(phase: dotsPhase, s: s),
                    SizedBox(height: 18 * s),
                    Text(
                      footerText,
                      textAlign: TextAlign.center,
                      textDirection: appContentDirection(context),
                      style: TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontWeight: FontWeight.w400,
                        fontSize: 13 * s,
                        color: const Color(0xCCFFFFFF),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The three loading marks (reference: 8×8 dots @40 %, the lit one a
/// 22-wide pill): the lit pill walks once per ~third of the hold.
class _SplashDots extends StatelessWidget {
  const _SplashDots({required this.phase, required this.s});

  final double phase;
  final double s;

  @override
  Widget build(BuildContext context) {
    final lit = (phase.clamp(0.0, 0.999) * 3).floor();
    return Row(
      mainAxisSize: MainAxisSize.min,
      textDirection: TextDirection.ltr,
      children: [
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) SizedBox(width: 6 * s),
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: (i == lit ? 22 : 8) * s,
            height: 8 * s,
            decoration: BoxDecoration(
              color: i == lit
                  ? const Color(0xFFFFFFFF)
                  : const Color(0x66FFFFFF),
              borderRadius: BorderRadius.circular(4 * s),
            ),
          ),
        ],
      ],
    );
  }
}

class _SplashFieldPainter extends CustomPainter {
  _SplashFieldPainter({
    required this.night,
    required this.rings,
    required this.center,
    required this.s,
  });

  final bool night;
  final double rings;
  final Offset center;
  final double s;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // The diagonal brand gradient, its midpoint at the screen centre (=
    // the flat native colour).
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: const Alignment(-0.62, -0.78),
          end: const Alignment(0.62, 0.78),
          colors: AethColors.splashGradient(night: night),
        ).createShader(rect),
    );
    // The cyan glow (top-end) and the soft white disc (bottom-start).
    canvas.drawCircle(
      Offset(330 * s, 30 * s),
      150 * s,
      Paint()
        ..color = AethColors.splashSpark.withValues(
          alpha: (night ? 0.08 : 0.12) * rings,
        ),
    );
    canvas.drawCircle(
      Offset(30 * s, size.height - 124 * s),
      130 * s,
      Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.06 * rings),
    );
    // The three concentric rings around the tile, settling outward.
    final grow = 0.92 + 0.08 * rings;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xFFFFFFFF)
          .withValues(alpha: (night ? 0.08 : 0.12) * rings);
    for (final r in const [169.25, 239.25, 309.25]) {
      canvas.drawCircle(center, r * s * grow, ring);
    }
  }

  @override
  bool shouldRepaint(_SplashFieldPainter old) =>
      old.night != night ||
      old.rings != rings ||
      old.center != center ||
      old.s != s;
}

/// The app tile at [AethGeometry.splashTileSize] dp — the same picture the
/// native splash PNGs carry, plus a Flutter-only soft shadow ([shadow]).
class SplashTile extends StatelessWidget {
  const SplashTile({super.key, this.shadow = 0});

  /// 0 → 1: the reference drop shadow fading in (0 = the native frame).
  final double shadow;

  @override
  Widget build(BuildContext context) {
    const size = AethGeometry.splashTileSize;
    return DecoratedBox(
      key: const ValueKey('splash-glyph'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AethGeometry.splashTileRadius),
        boxShadow: shadow <= 0
            ? null
            : [
                BoxShadow(
                  color: AethColors.splashTileShadow.withValues(
                    alpha: AethColors.splashTileShadow.a * shadow,
                  ),
                  offset: const Offset(0, 20),
                  blurRadius: 40,
                ),
              ],
      ),
      child: const SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: SplashTilePainter()),
      ),
    );
  }
}

/// Paints the tile exactly like scripts/brand/build_splash_tile.py: the
/// r35 squircle in the #3D9EFF → #0347D9 diagonal, the white 25 % signal
/// ring, the white AETHONE mark (50 dp tall, centred) and the cyan spark.
class SplashTilePainter extends CustomPainter {
  const SplashTilePainter();

  static const double _x0 = 32.5667, _x1 = 145.384;
  static const double _y0 = 25.7725, _y1 = 152.187;

  /// The mark's width ÷ height.
  static const double aspect = (_x1 - _x0) / (_y1 - _y0);

  static const List<Offset> _big = [
    Offset(145.384, 58.2384),
    Offset(145.384, 129.896),
    Offset(107.889, 152.187),
    Offset(107.889, 81.2598),
    Offset(70.0611, 62.0675),
    Offset(66.1993, 60.1085),
    Offset(44.0259, 48.8598),
    Offset(81.3942, 25.7725),
  ];
  static const List<Offset> _small = [
    Offset(96.7484, 118.975),
    Offset(60.9782, 142.672),
    Offset(32.5667, 127.956),
    Offset(32.5667, 96.024),
    Offset(70.0611, 72.6083),
    Offset(70.0611, 105.149),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / AethGeometry.splashTileSize;
    final rect = Offset.zero & size;
    final c = rect.center;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect,
        Radius.circular(AethGeometry.splashTileRadius * k),
      ),
      Paint()
        ..isAntiAlias = true
        ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight, const [
          AethColors.splashTileFrom,
          AethColors.splashTileTo,
        ]),
    );
    canvas.drawCircle(
      c,
      AethGeometry.splashRingRadius * k,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = AethGeometry.splashRingWidth * k
        ..color = const Color(0x40FFFFFF),
    );
    final gh = AethGeometry.splashTileGlyphH * k;
    final g = gh / (_y1 - _y0);
    final gw = (_x1 - _x0) * g;
    final ox = c.dx - gw / 2 - _x0 * g;
    final oy = c.dy - gh / 2 - _y0 * g;
    final path = Path();
    for (final poly in [_big, _small]) {
      path.addPolygon([
        for (final p in poly) Offset(p.dx * g + ox, p.dy * g + oy),
      ], true);
    }
    canvas.drawPath(path, Paint()..color = const Color(0xFFFFFFFF));
    final spark =
        c +
        Offset(AethGeometry.splashSparkDx * k, AethGeometry.splashSparkDy * k);
    canvas.drawCircle(
      spark,
      AethGeometry.splashSparkRadius * k,
      Paint()..color = AethColors.splashSpark,
    );
    canvas.drawCircle(
      spark,
      AethGeometry.splashSparkRadius * k,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = AethGeometry.splashSparkStroke * k
        ..color = const Color(0xFFFFFFFF),
    );
  }

  @override
  bool shouldRepaint(SplashTilePainter old) => false;
}
