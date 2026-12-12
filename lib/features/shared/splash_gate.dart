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
///    API-31 `windowSplashScreen*` draw the APP'S OWN ICON (the launcher
///    artwork, cut by scripts/brand/build_splash_icon.py) at
///    [AethGeometry.splashTileSize] dp, dead centre, on the flat
///    [AethColors.splashBg];
///
///  * this gate's FIRST frame is that exact picture ([SplashTile] draws
///    the same PNG, pre-decoded, at the same fixed dp). UI polish 12-11
///    r2 (owner): there is ONE splash — the day one — in BOTH modes: no
///    `-night` native resources, and this gate ignores night mode, so
///    the two sides can never disagree;
///
///  * from there the ONE stage simply comes alive inside the hold: the
///    flat field blooms into the brand gradient, the concentric rings and
///    the cyan glow fade in, the icon gains its soft shadow, the wordmark
///    and tagline rise in under it and the loading dots tick — then the
///    whole splash fades while the tile eases up ~6 %, revealing the
///    already-built app.
///
/// The master kill-switch ([MotionStyle.off]) keeps the minimum hold (r33)
/// but drops the intro and the fade: the overlay is cut away after it.
/// The overlay is [IgnorePointer]-wrapped and the child stays mounted.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle, rootBundle;

import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../l10n/app_strings.dart';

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

  /// r33 (owner) — the minimum time the splash is on screen, counted from
  /// [markShown]: max(2 s, load time), never 2 s on top.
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

  /// The hold, in ms (the composition's entrance plays INSIDE it): the
  /// minimum-visible time still owed when the gate mounted. NOT
  /// style-scaled — it is a pause, not motion.
  int _holdMs = 0;

  /// Animations off: no intro, no fade — the overlay is cut after the hold.
  bool _cut = false;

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
    _cut = style == MotionStyle.off;
    _holdMs = SplashGate.remainingHold(
      widget.minVisible,
      SplashGate.shownFor,
    ).inMilliseconds;
    _intro = _cut
        ? Duration.zero
        : motionDuration(style, MotionDurations.splashIntro);
    final out = _cut
        ? Duration.zero
        : motionDuration(style, MotionDurations.splashOut);
    final total = Duration(milliseconds: _holdMs) + out;
    if (_holdMs <= 0 || total <= Duration.zero) {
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
    final introEnd = math.min(_intro.inMilliseconds, _holdMs) / totalMs;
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
                final exit = _cut || holdEnd >= 1
                    ? 0.0
                    : Interval(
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
      color: AethColors.splashBg,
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
    required this.rings,
    required this.center,
    required this.s,
  });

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
        ..shader = const LinearGradient(
          begin: Alignment(-0.62, -0.78),
          end: Alignment(0.62, 0.78),
          colors: AethColors.splashGradient,
        ).createShader(rect),
    );
    // The cyan glow (top-end) and the soft white disc (bottom-start).
    canvas.drawCircle(
      Offset(330 * s, 30 * s),
      150 * s,
      Paint()..color = AethColors.splashSpark.withValues(alpha: 0.12 * rings),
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
      ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.12 * rings);
    for (final r in const [169.25, 239.25, 309.25]) {
      canvas.drawCircle(center, r * s * grow, ring);
    }
  }

  @override
  bool shouldRepaint(_SplashFieldPainter old) =>
      old.rings != rings || old.center != center || old.s != s;
}

/// The app's OWN icon (the launcher artwork, [AppAssets.appIcon]) at
/// [AethGeometry.splashTileSize] dp — the same pixels the native splash
/// PNGs carry (scripts/brand/build_splash_icon.py), plus a Flutter-only
/// soft shadow ([shadow], [AethShadows.splashIcon]).
///
/// [preload] decodes the PNG before `runApp`, so the very first Flutter
/// frame already holds the icon (an async asset load would flash an
/// empty field between the native frame and the first decoded one).
class SplashTile extends StatelessWidget {
  const SplashTile({super.key, this.shadow = 0});

  /// 0 → 1: the soft drop shadow fading in (0 = the native frame).
  final double shadow;

  static ui.Image? _icon;

  /// Decodes the icon once (called from `main` before `runApp`; the
  /// test harnesses call it too). Never throws — a failure falls back to
  /// the asset image.
  static Future<void> preload() async {
    if (_icon != null) return;
    try {
      final data = await rootBundle.load(AppAssets.appIcon);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      _icon = (await codec.getNextFrame()).image;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    const size = AethGeometry.splashTileSize;
    final icon = _icon;
    return DecoratedBox(
      key: const ValueKey('splash-glyph'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AethGeometry.splashTileRadius),
        boxShadow: shadow <= 0
            ? null
            : [
                for (final b in AethShadows.splashIcon)
                  b.copyWith(
                    color: b.color.withValues(alpha: b.color.a * shadow),
                  ),
              ],
      ),
      child: SizedBox(
        width: size,
        height: size,
        child: icon != null
            ? RawImage(
                image: icon,
                width: size,
                height: size,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              )
            : Image.asset(
                AppAssets.appIcon,
                width: size,
                height: size,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
              ),
      ),
    );
  }
}
