/// Round 25 (item 10) — THE SPLASH GATE: the splash shows ONLY the
/// app-icon glyph (the two facets of the AETHONE mark, no blue tile)
/// centred on a plain field that matches the theme — white under the
/// light face, the night screen #0A101D under a night/auto pick.
///
/// It continues the NATIVE launch screen exactly:
///
///  * pre-12 `launch_background` and the API-31 `windowSplashScreen*`
///    icon draw the same glyph (scripts/brand/build_splash_glyph.py —
///    same polygons, same gradient, [AethGeometry.splashGlyphHeight] dp
///    tall, dead centre) on the same `splash_bg` colour;
///
///  * this gate paints the glyph with [SplashGlyphPainter] from those very
///    polygons, so the first Flutter frame is pixel-for-pixel the native
///    frame (fixed dp height, never width-scaled — no size jump).
///
/// The beat: the glyph HOLDS still (the handoff frame), then the field
/// fades while the glyph eases up ~6 %, revealing the already-built app.
/// The overlay is [IgnorePointer]-wrapped and the child stays mounted.
///
/// r33 (owner: the app became ready so fast the splash was never seen) —
/// the splash stays up for at least [MotionDurations.splashMinVisible]
/// (2 s) measured from when it FIRST appeared ([SplashGate.markShown]:
/// main() stamps it on Android, where the native launch screen is already
/// on glass; on Windows the window first shows with the gate's own first
/// frame). Load time counts toward the minimum — max(2 s, load), never
/// 2 s added on top. Animations-off keeps the minimum (it is a pause, not
/// motion) and only drops the fade: the overlay is cut away instantly.
library;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../../connection/connection_store.dart';
import '../../core/app_theme.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';

/// Wraps the app's first screen for the splash beat. Constructed ONCE at
/// the root (see `AethoneApp.home`); the overlay unmounts itself when its
/// clock completes and never returns for the life of the process.
class SplashGate extends StatefulWidget {
  const SplashGate({
    super.key,
    required this.store,
    required this.child,
    this.minVisible = const Duration(
      milliseconds: MotionDurations.splashMinVisible,
    ),
  });

  final ConnectionStore store;
  final Widget child;

  /// The minimum time the splash is on screen, counted from [markShown].
  final Duration minVisible;

  static Stopwatch? _shownClock;

  /// Stamps the moment the splash became visible BEFORE the gate mounted
  /// (Android: main() — the native launch screen is already showing). The
  /// first stamp wins. Unstamped (Windows, the tests), the clock starts at
  /// the gate's own first frame.
  static void markShown() {
    _shownClock ??= Stopwatch()..start();
  }

  /// How long the splash has been visible already (zero before a stamp).
  static Duration get shownFor => _shownClock?.elapsed ?? Duration.zero;

  /// The hold still owed: max(0, [min] - [alreadyShown]).
  @visibleForTesting
  static Duration remainingHold(Duration min, Duration alreadyShown) {
    final left = min - alreadyShown;
    return left.isNegative ? Duration.zero : left;
  }

  @visibleForTesting
  static void debugResetShown() => _shownClock = null;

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

  /// The hold, in ms: the beat's still centre (the minimum-visible time
  /// still owed when the gate mounted). NOT style-scaled — it is a pause,
  /// not motion; only the fade-out rides the style's own tempo.
  int _holdMs = 0;

  /// Animations off: no fade — the overlay is cut away after the hold.
  bool _cut = false;

  /// The glyph's gentle rise while the field fades out.
  static const double _exitScale = 0.06;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_armed) return;
    _armed = true;
    // The style needs MediaQuery (the reduce-motion clamp), so it resolves
    // here rather than initState.
    final style = widget.store.effectiveMotionStyle(context);
    _cut = style == MotionStyle.off;
    _holdMs = SplashGate.remainingHold(
      widget.minVisible,
      SplashGate.shownFor,
    ).inMilliseconds;
    final fade = _cut
        ? Duration.zero
        : motionDuration(style, MotionDurations.quick);
    final total = Duration(milliseconds: _holdMs) + fade;
    if (total <= Duration.zero) {
      _done = true; // the minimum already passed while loading — no beat
      return;
    }
    _clock = AnimationController(vsync: this, duration: total)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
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
    final light = AethThemeSync.light;
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: clock,
              builder: (context, _) {
                // [0, holdEnd): perfectly still — the native frame.
                // [holdEnd, 1]: the field fades, the glyph eases up.
                final exit = _cut || holdEnd >= 1
                    ? 0.0
                    : Interval(holdEnd, 1, curve: Curves.easeInOut)
                        .transform(clock.value);
                return AnnotatedRegion<SystemUiOverlayStyle>(
                  // White face: dark glyphs; dark face: light glyphs —
                  // never the login's own light style leaking through.
                  value: light
                      ? SystemUiOverlayStyle.dark
                      : SystemUiOverlayStyle.light,
                  child: Opacity(
                    opacity: 1 - exit,
                    child: ColoredBox(
                      key: const ValueKey('splash-surface'),
                      color: AethColors.splashBg,
                      child: Center(
                        child: Transform.scale(
                          scale: 1 + _exitScale * exit,
                          child: SplashGlyph(night: !light),
                        ),
                      ),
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

/// The splash glyph: the AETHONE mark's two facets, no tile, at
/// [AethGeometry.splashGlyphHeight] logical px tall — the same geometry
/// and gradient the native splash PNGs are rendered with.
class SplashGlyph extends StatelessWidget {
  const SplashGlyph({super.key, required this.night});

  /// Night face: the lighter gradient (contrast on #0A101D).
  final bool night;

  @override
  Widget build(BuildContext context) {
    const h = AethGeometry.splashGlyphHeight;
    const w = h * SplashGlyphPainter.aspect;
    return SizedBox(
      key: const ValueKey('splash-glyph'),
      width: w,
      height: h,
      child: CustomPaint(painter: SplashGlyphPainter(night: night)),
    );
  }
}

/// Paints the glyph polygons (brand vector viewBox 0 0 178 178, cropped to
/// the glyph box) with the diagonal top-right → bottom-left gradient of
/// scripts/brand/build_splash_glyph.py.
class SplashGlyphPainter extends CustomPainter {
  const SplashGlyphPainter({required this.night});

  final bool night;

  static const double _x0 = 32.5667, _x1 = 145.384;
  static const double _y0 = 25.7725, _y1 = 152.187;

  /// Glyph box width ÷ height.
  static const double aspect = (_x1 - _x0) / (_y1 - _y0);

  static const List<Offset> _big = [
    Offset(145.384, 58.2384), Offset(145.384, 129.896),
    Offset(107.889, 152.187), Offset(107.889, 81.2598),
    Offset(70.0611, 62.0675), Offset(66.1993, 60.1085),
    Offset(44.0259, 48.8598), Offset(81.3942, 25.7725),
  ];
  static const List<Offset> _small = [
    Offset(96.7484, 118.975), Offset(60.9782, 142.672),
    Offset(32.5667, 127.956), Offset(32.5667, 96.024),
    Offset(70.0611, 72.6083), Offset(70.0611, 105.149),
  ];

  static const _light = [Color(0xFF60A5FA), Color(0xFF1D4ED8)];
  static const _night = [Color(0xFFBFDBFE), Color(0xFF3B82F6)];

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.height / (_y1 - _y0);
    final path = Path();
    for (final poly in [_big, _small]) {
      path.addPolygon(
        [for (final p in poly) Offset((p.dx - _x0) * k, (p.dy - _y0) * k)],
        true,
      );
    }
    // u = ((w - x)/w + y/h) / 2 — 0 at top-right, 1 at bottom-left; its
    // isolines run along the other diagonal. The gradient vector is
    // g = (-1/2w, 1/2h); u = 1 lands at p0 + g/|g|².
    final w = size.width, h = size.height;
    final gx = -1 / (2 * w), gy = 1 / (2 * h);
    final g2 = gx * gx + gy * gy;
    final p0 = Offset(w, 0);
    final p1 = p0 + Offset(gx / g2, gy / g2);
    final colors = night ? _night : _light;
    final paint = Paint()
      ..isAntiAlias = true
      ..shader = ui.Gradient.linear(p0, p1, colors);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(SplashGlyphPainter old) => old.night != night;
}
