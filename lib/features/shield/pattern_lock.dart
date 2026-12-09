/// Family Shield — the parent PATTERN lock: a 3×3 dot grid drawn like the
/// phone's own lock screen, in the settings design language (accent ink on
/// the card surface, the motion recipe's timings, the app's three haptic
/// words).
///
///  * dots are numbered 1..9 row-major (top-left = 1) in EVERY locale — the
///    grid is geometry, not text, so it never mirrors in RTL and a pattern
///    drawn in fa equals the same pattern drawn in en;
///  * a stroke that passes over an unvisited dot picks it up (the phone's
///    rule — ParentPin.patternProblem mirrors it natively);
///  * [PatternLockController.error] paints the path red, shakes the grid
///    (the recipe's shakeAmpRef; no shake when animations are OFF) and
///    clears it; [PatternLockController.success] flashes the accent;
///  * [hidePath] draws nothing while the parent draws (a child looking over
///    the shoulder sees no line) — each dot still answers with a tick.
///
/// The widget only reports the dot sequence; every check (length, weak,
/// right / wrong) is native.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import '../../core/motion.dart';

/// Drives the grid's feedback from the page (wrong pattern, mismatch, ok).
class PatternLockController extends ChangeNotifier {
  _PatternFeedback _feedback = _PatternFeedback.none;
  int _nonce = 0;

  int get nonce => _nonce;

  /// Red path + shake + failure haptic, then the grid clears itself.
  void error() => _set(_PatternFeedback.error);

  /// Accent flash, then the grid clears itself.
  void success() => _set(_PatternFeedback.success);

  /// Clears the drawn path at once.
  void clear() => _set(_PatternFeedback.none);

  void _set(_PatternFeedback f) {
    _feedback = f;
    _nonce++;
    notifyListeners();
  }
}

enum _PatternFeedback { none, error, success }

class PatternLock extends StatefulWidget {
  const PatternLock({
    super.key,
    required this.onComplete,
    this.controller,
    this.enabled = true,
    this.hidePath = false,
    this.minDots = 4,
    this.onTooShort,
    this.size,
    this.semanticLabel,
  });

  /// The finished pattern as its dot sequence ("14753"), at least
  /// [minDots] dots.
  final ValueChanged<String> onComplete;

  /// A stroke with fewer than [minDots] dots (the grid shows the error).
  final VoidCallback? onTooShort;
  final PatternLockController? controller;
  final bool enabled;
  final bool hidePath;
  final int minDots;

  /// Side of the square grid; defaults to 260 dp × the page scale.
  final double? size;
  final String? semanticLabel;

  /// Centre of dot [dot] (1..9) inside a grid of [side] — shared by the
  /// painter, the hit test and the widget tests.
  static Offset dotCenter(double side, int dot) {
    final i = dot - 1;
    final cell = side / 3;
    return Offset(cell * (i % 3) + cell / 2, cell * (i ~/ 3) + cell / 2);
  }

  /// The dot a straight stroke from [a] to [b] passes over (same rule as
  /// ParentPin.patternMiddle), or null.
  static int? middle(int a, int b) {
    final ar = (a - 1) ~/ 3, ac = (a - 1) % 3, br = (b - 1) ~/ 3, bc = (b - 1) % 3;
    if ((ar + br).isOdd || (ac + bc).isOdd) return null;
    final m = ((ar + br) ~/ 2) * 3 + (ac + bc) ~/ 2 + 1;
    return (m == a || m == b) ? null : m;
  }

  @override
  State<PatternLock> createState() => _PatternLockState();
}

class _PatternLockState extends State<PatternLock> with TickerProviderStateMixin {
  final List<int> _dots = [];
  Offset? _finger;
  _PatternFeedback _feedback = _PatternFeedback.none;
  Timer? _clearTimer;

  /// per-dot «picked up» pop (0 → 1)
  final Map<int, AnimationController> _pops = {};
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final AnimationController _flash = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));

  double _side = 0;

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_onFeedback);
  }

  @override
  void didUpdateWidget(PatternLock old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?.removeListener(_onFeedback);
      widget.controller?.addListener(_onFeedback);
    }
    if (!widget.enabled && _finger != null) _finger = null;
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onFeedback);
    _clearTimer?.cancel();
    for (final c in _pops.values) {
      c.dispose();
    }
    _shake.dispose();
    _flash.dispose();
    super.dispose();
  }

  MotionRecipe get _recipe => MotionScope.of(context).recipe;
  bool get _animate => _recipe.controlMs > 0;

  void _onFeedback() {
    final f = widget.controller!._feedback;
    _clearTimer?.cancel();
    setState(() {
      _feedback = f;
      _finger = null;
      if (f == _PatternFeedback.none) _dots.clear();
    });
    switch (f) {
      case _PatternFeedback.error:
        AethHaptics.failure();
        if (_animate) _shake.forward(from: 0);
        _clearTimer = Timer(const Duration(milliseconds: 950), _reset);
      case _PatternFeedback.success:
        AethHaptics.commit();
        if (_animate) _flash.forward(from: 0);
        _clearTimer = Timer(const Duration(milliseconds: 600), _reset);
      case _PatternFeedback.none:
        break;
    }
  }

  void _reset() {
    if (!mounted) return;
    setState(() {
      _dots.clear();
      _finger = null;
      _feedback = _PatternFeedback.none;
    });
  }

  int? _hit(Offset p) {
    final cell = _side / 3;
    // a generous but not overlapping target: 38 % of a cell around a dot
    final r = cell * 0.38;
    for (var d = 1; d <= 9; d++) {
      if ((PatternLock.dotCenter(_side, d) - p).distance <= r) return d;
    }
    return null;
  }

  void _add(int d) {
    if (_dots.contains(d)) return;
    if (_dots.isNotEmpty) {
      final m = PatternLock.middle(_dots.last, d);
      if (m != null && !_dots.contains(m)) _pick(m);
    }
    _pick(d);
  }

  void _pick(int d) {
    _dots.add(d);
    AethHaptics.tap();
    final c = _pops.putIfAbsent(
      d,
      () => AnimationController(vsync: this, duration: const Duration(milliseconds: 260)),
    );
    if (_animate) {
      c.forward(from: 0);
    } else {
      c.value = 1;
    }
  }

  void _start(Offset p) {
    if (!widget.enabled) return;
    _clearTimer?.cancel();
    setState(() {
      _feedback = _PatternFeedback.none;
      _dots.clear();
      _finger = p;
      final d = _hit(p);
      if (d != null) _add(d);
    });
  }

  void _move(Offset p) {
    if (!widget.enabled || _finger == null) return;
    setState(() {
      _finger = p;
      final d = _hit(p);
      if (d != null) _add(d);
    });
  }

  void _end() {
    if (!widget.enabled || _finger == null) return;
    setState(() => _finger = null);
    if (_dots.isEmpty) return;
    if (_dots.length < widget.minDots) {
      widget.onTooShort?.call();
      widget.controller == null ? _reset() : widget.controller!.error();
      return;
    }
    widget.onComplete(_dots.join());
  }

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final side = widget.size ?? 260 * s;
    _side = side;
    final ink = switch (_feedback) {
      _PatternFeedback.error => AethColors.statusDisconnected,
      _ => AethColors.accentConnected,
    };
    final amp = _recipe.shakeAmpRef * s;
    return Semantics(
      label: widget.semanticLabel,
      enabled: widget.enabled,
      child: Directionality(
        // geometry, not text: never mirrored (dot 1 is top-left everywhere)
        textDirection: TextDirection.ltr,
        child: AnimatedBuilder(
          animation: Listenable.merge([_shake, _flash, ..._pops.values]),
          builder: (context, _) {
            // a damped sine: three swings, settling at 0
            final t = _shake.value;
            final dx = _shake.isAnimating ? math.sin(t * math.pi * 6) * amp * (1 - t) : 0.0;
            return Transform.translate(
              offset: Offset(dx, 0),
              child: GestureDetector(
                key: const ValueKey('shield-pattern-grid'),
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onPanStart: (d) => _start(d.localPosition),
                onPanUpdate: (d) => _move(d.localPosition),
                onPanEnd: (_) => _end(),
                onPanCancel: _end,
                child: CustomPaint(
                  size: Size.square(side),
                  painter: _PatternPainter(
                    dots: List.unmodifiable(_dots),
                    finger: _finger,
                    hidePath: widget.hidePath && _feedback == _PatternFeedback.none,
                    ink: ink,
                    halo: _feedback == _PatternFeedback.error
                        ? AethColors.statusDisconnected.withValues(alpha: 0.16)
                        : AethColors.accentContainer,
                    idle: AethColors.textSecondary.withValues(alpha: widget.enabled ? 0.55 : 0.25),
                    track: AethColors.sheetDescCard,
                    pop: {for (final e in _pops.entries) e.key: e.value.value},
                    flash: _flash.isAnimating ? math.sin(_flash.value * math.pi) : 0,
                    s: s,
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

class _PatternPainter extends CustomPainter {
  _PatternPainter({
    required this.dots,
    required this.finger,
    required this.hidePath,
    required this.ink,
    required this.halo,
    required this.idle,
    required this.track,
    required this.pop,
    required this.flash,
    required this.s,
  });

  final List<int> dots;
  final Offset? finger;
  final bool hidePath;
  final Color ink;
  final Color halo;
  final Color idle;
  final Color track;
  final Map<int, double> pop;
  final double flash;
  final double s;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final cell = side / 3;
    final trackR = cell * 0.23;
    final dotR = 5.5 * s;

    // the soft round wells every dot sits in (the card's inset surface)
    final well = Paint()..color = track;
    for (var d = 1; d <= 9; d++) {
      canvas.drawCircle(PatternLock.dotCenter(side, d), trackR, well);
    }

    final showPath = !hidePath && dots.isNotEmpty;
    if (showPath) {
      final line = Paint()
        ..color = ink.withValues(alpha: 0.85)
        ..strokeWidth = 5 * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo(PatternLock.dotCenter(side, dots.first).dx, PatternLock.dotCenter(side, dots.first).dy);
      for (final d in dots.skip(1)) {
        final c = PatternLock.dotCenter(side, d);
        path.lineTo(c.dx, c.dy);
      }
      if (finger != null) path.lineTo(finger!.dx, finger!.dy);
      canvas.drawPath(path, line);
    }

    for (var d = 1; d <= 9; d++) {
      final c = PatternLock.dotCenter(side, d);
      final on = showPath && dots.contains(d);
      if (on) {
        final p = Curves.easeOutBack.transform((pop[d] ?? 1).clamp(0.0, 1.0));
        canvas.drawCircle(c, trackR * (0.7 + 0.3 * p) + flash * 6 * s, Paint()..color = halo);
        canvas.drawCircle(c, dotR * (1 + 0.5 * p), Paint()..color = ink);
      } else {
        canvas.drawCircle(c, dotR, Paint()..color = idle);
      }
    }
  }

  @override
  bool shouldRepaint(_PatternPainter old) => true;
}
