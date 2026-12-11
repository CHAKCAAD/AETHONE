/// UI polish 12-11 — the home ping readout (owner: «پینگی که بلافاصله
/// بعد از اتصال نشون داده میشه همیشه بالاست … فقط یک بار پینگ گرفته بشه و
/// بعد فقط با لمس کاربر به‌روز بشه … با انیمیشن مناسب»).
///
///  * warming (the session just landed, the one sample is pending): a
///    soft accent SKELETON bar with a travelling shimmer — the app's own
///    loading language (the accent tint, a rounded capsule);
///  * ready: the measured value through the existing [HyperText] decode
///    (the value CHANGE animates; the resting render is the old Text);
///  * measuring (a tap-to-refresh with a value on screen): the value
///    breathes and a small accent arc spins beside it;
///  * unavailable: «— ms», tappable to retry.
///
/// The [HyperText] stays mounted the whole session so the skeleton →
/// value landing is a real decode, not a hard swap. [MotionStyle.off]
/// keeps every state (colors/texts) but drops the shimmer travel and the
/// breathing — the app's accessibility rule.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/design_tokens.dart';
import '../../../core/motion.dart';
import '../../shared/hyper_text.dart';

class PingReadoutView extends StatefulWidget {
  const PingReadoutView({
    super.key,
    required this.text,
    required this.textStyle,
    required this.style,
    required this.scale,
    required this.loading,
    required this.hasValue,
    this.onTap,
    this.semanticsLabel,
    this.gradientInk = false,
  });

  /// The resolved readout text («146 ms», «— ms», or '' while warming).
  final String text;
  final TextStyle textStyle;
  final MotionStyle style;

  /// The home's reference scale (screen width / 402).
  final double scale;

  /// A sample is in flight (warming or a tap refresh).
  final bool loading;

  /// [text] is a measured value.
  final bool hasValue;

  /// Tap-to-refresh; null ⇒ not tappable right now.
  final VoidCallback? onTap;
  final String? semanticsLabel;

  /// Paint the value through the accent gradient sweep (the v5.2 ink).
  final bool gradientInk;

  @override
  State<PingReadoutView> createState() => _PingReadoutViewState();
}

class _PingReadoutViewState extends State<PingReadoutView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: AethPing.loopMs),
  );

  bool get _animate => widget.loading && widget.style != MotionStyle.off;
  bool _looping = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant PingReadoutView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (_animate) {
      // Bounded: the connected home never loops forever (the owner's
      // connected-state stillness) — a sample that outlives
      // [AethPing.maxLaps] laps rests on the static skeleton/arc.
      if (!_looping) {
        _looping = true;
        _loop.repeat(count: AethPing.maxLaps);
      }
    } else if (_looping || _loop.value != 0) {
      _looping = false;
      _loop.stop();
      _loop.value = 0;
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.scale;
    final fade = motionDuration(widget.style, AethPing.fadeMs);
    final showSkeleton = widget.loading && !widget.hasValue;
    final refreshing = widget.loading && widget.hasValue;

    Widget value = HyperText(
      widget.text,
      style: widget.style,
      textStyle: widget.textStyle,
      textDirection: TextDirection.ltr,
    );
    if (widget.gradientInk) {
      value = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: AethColors.accentStops,
        ).createShader(bounds),
        child: value,
      );
    }

    // The refresh breath: the value dims and recovers while the new
    // sample is taken (static half-dim under OFF).
    value = AnimatedBuilder(
      animation: _loop,
      builder: (context, child) {
        final double o;
        if (!refreshing) {
          o = 1;
        } else if (!_animate) {
          o = 0.55;
        } else {
          o = 0.45 + 0.55 * (0.5 + 0.5 * math.cos(_loop.value * 2 * math.pi));
        }
        return Opacity(opacity: o, child: child);
      },
      child: value,
    );

    final content = Stack(
      alignment: AlignmentDirectional.centerStart,
      clipBehavior: Clip.none,
      children: [
        value,
        // The skeleton capsule — sits on the readout's own baseline box.
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: showSkeleton ? 1 : 0,
            duration: fade,
            curve: Curves.easeOutCubic,
            child: AnimatedBuilder(
              animation: _loop,
              builder: (context, _) => CustomPaint(
                key: const ValueKey('ping-skeleton'),
                size: Size(AethPing.skeletonW * s, AethPing.skeletonH * s),
                painter: _SkeletonPainter(
                  t: _animate ? _loop.value : 0.35,
                  base: AethColors.accent.withValues(
                    alpha: AethPing.skeletonBaseAlpha,
                  ),
                  glow: AethColors.accent.withValues(
                    alpha: AethPing.skeletonGlowAlpha,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    final row = Row(
      mainAxisSize: MainAxisSize.min,
      textDirection: TextDirection.ltr,
      children: [
        content,
        AnimatedSize(
          duration: fade,
          curve: Curves.easeOutCubic,
          child: refreshing
              ? Padding(
                  padding: EdgeInsets.only(left: 6 * s),
                  child: AnimatedBuilder(
                    animation: _loop,
                    builder: (context, _) => CustomPaint(
                      key: const ValueKey('ping-refresh-arc'),
                      size: Size.square(AethPing.arcSize * s),
                      painter: _ArcPainter(
                        t: _animate ? _loop.value : 0,
                        color: AethColors.accent,
                        stroke: 1.6 * s,
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );

    return Semantics(
      button: widget.onTap != null,
      label: widget.semanticsLabel,
      child: GestureDetector(
        key: const ValueKey('ping-readout'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap == null
            ? null
            : () {
                AethHaptics.tap();
                widget.onTap!();
              },
        // A comfortable touch target around a short text.
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 4 * s, horizontal: 6 * s),
          child: row,
        ),
      ),
    );
  }
}

class _SkeletonPainter extends CustomPainter {
  _SkeletonPainter({required this.t, required this.base, required this.glow});

  final double t;
  final Color base;
  final Color glow;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height / 2),
    );
    canvas.drawRRect(r, Paint()..color = base);
    // A travelling highlight band (−40 % → 140 % of the width).
    final w = size.width;
    final cx = -0.4 * w + t * 1.8 * w;
    final band = Rect.fromLTWH(cx - w * 0.35, 0, w * 0.7, size.height);
    final shader = LinearGradient(
      colors: [glow.withValues(alpha: 0), glow, glow.withValues(alpha: 0)],
    ).createShader(band);
    canvas.save();
    canvas.clipRRect(r);
    canvas.drawRect(band, Paint()..shader = shader);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SkeletonPainter old) =>
      old.t != t || old.base != base || old.glow != glow;
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.t, required this.color, required this.stroke});

  final double t;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(stroke / 2);
    canvas.drawCircle(
      rect.center,
      rect.width / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = color.withValues(alpha: 0.18),
    );
    canvas.drawArc(
      rect,
      -math.pi / 2 + t * 2 * math.pi,
      math.pi * 0.9,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _ArcPainter old) =>
      old.t != t || old.color != color || old.stroke != stroke;
}
