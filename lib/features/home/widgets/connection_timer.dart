/// Home Look 2 — the live connection duration that replaces the power
/// glyph inside the connect button while the session is GENUINELY
/// connected: minutes on top, seconds below — just the two large tabular
/// figures, no unit labels.
///
/// Performance: only this small widget rebuilds, once per second. The
/// tick is a one-shot [Timer] re-armed for the NEXT whole-second boundary
/// of the session (computed from the start timestamp), so the display
/// never drifts and never polls faster than it changes. The timer is
/// released while the app is paused/hidden and the value is recomputed
/// from the timestamp the moment it resumes.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/design_tokens.dart';
import '../../../l10n/app_strings.dart';

class ConnectionTimerFace extends StatefulWidget {
  const ConnectionTimerFace({
    super.key,
    required this.start,
    required this.now,
    required this.size,
    this.color,
  });

  /// The session start (the store's [ConnectionStore.sessionStartedAt]).
  final DateTime start;

  /// The clock (injectable for tests).
  final DateTime Function() now;

  /// The box the face must fit (the button core's side, logical px).
  final double size;

  /// Ink (default: the on-accent foreground).
  final Color? color;

  /// Splits an elapsed duration into the (minutes, seconds) the face shows.
  /// Minutes are NOT wrapped at 60 — a 2-hour session reads «120».
  /// IRANYekanX digit-ink correction (em): box centre 0.5 minus the ink
  /// centre (0.750 − (0.721 − 0.010) / 2 = 0.3945). See build().
  static const double digitInkShiftEm = 0.5 - (0.750 - (0.721 - 0.010) / 2);

  static (String, String) split(Duration d) {
    final total = d.isNegative ? 0 : d.inSeconds;
    final m = total ~/ 60;
    final s = total % 60;
    return (m.toString().padLeft(2, '0'), s.toString().padLeft(2, '0'));
  }

  @override
  State<ConnectionTimerFace> createState() => _ConnectionTimerFaceState();
}

class _ConnectionTimerFaceState extends State<ConnectionTimerFace>
    with WidgetsBindingObserver {
  Timer? _tick;
  bool _foreground = true;

  Duration get _elapsed {
    final d = widget.now().difference(widget.start);
    return d.isNegative ? Duration.zero : d;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _arm();
  }

  @override
  void didUpdateWidget(covariant ConnectionTimerFace old) {
    super.didUpdateWidget(old);
    if (old.start != widget.start) _arm();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg == _foreground) return;
    _foreground = fg;
    if (fg) {
      // Recompute from the timestamp — the background time counts.
      setState(() {});
      _arm();
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  void _arm() {
    _tick?.cancel();
    if (!_foreground) return;
    final ms = _elapsed.inMilliseconds % 1000;
    _tick = Timer(Duration(milliseconds: 1000 - ms + 5), () {
      if (!mounted) return;
      setState(() {});
      _arm();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final (mm, ss) = ConnectionTimerFace.split(_elapsed);
    final ink = widget.color ?? AethColors.onAccent;
    final side = widget.size;
    // Owner: numbers ONLY (no unit labels) — minutes on top, seconds
    // below, one equal tabular size so the pair reads as a balanced stack.
    final digit = TextStyle(
      fontFamily: 'IRANYekanX',
      fontWeight: FontWeight.w700,
      fontSize: side * 0.30,
      height: 1.0,
      leadingDistribution: TextLeadingDistribution.even,
      color: ink,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // Owner round 25 — OPTICAL centring. With `height: 1.0` + even
    // leading the line box is exactly one font-size tall, but IRANYekanX's
    // digit INK does not sit in its middle (ascent 900 / descent 400 per
    // 1000 em ⇒ baseline at 0.750 em; digits span 0.721 em above to
    // 0.010 em below it ⇒ ink centre at 0.3945 em, 0.1055 em ABOVE the
    // box centre). Each number is nudged down by exactly that, so the
    // pair's ink is centred in the button both ways. The strut pins the
    // line metrics so a fallback font can never change the box.
    final fontSize = digit.fontSize!;
    final strut = StrutStyle(
      fontFamily: 'IRANYekanX',
      fontSize: fontSize,
      height: 1.0,
      leadingDistribution: TextLeadingDistribution.even,
      forceStrutHeight: true,
    );
    Widget number(String value, String key, {double alpha = 1}) =>
        Transform.translate(
          offset: Offset(0, fontSize * ConnectionTimerFace.digitInkShiftEm),
          child: Text(
            value,
            key: ValueKey('timer-$key'),
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            strutStyle: strut,
            textHeightBehavior: const TextHeightBehavior(
              applyHeightToFirstAscent: true,
              applyHeightToLastDescent: true,
              leadingDistribution: TextLeadingDistribution.even,
            ),
            style: alpha == 1
                ? digit
                : digit.copyWith(color: ink.withValues(alpha: alpha)),
          ),
        );
    final semantics = t.timerSemantics
        .replaceAll('{m}', int.parse(mm).toString())
        .replaceAll('{s}', int.parse(ss).toString());
    return Semantics(
      label: semantics,
      liveRegion: false,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: side,
        child: Padding(
          padding: EdgeInsets.all(side * 0.14),
          // Large minute counts (hours-long sessions) scale down instead of
          // overflowing the squircle.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                number(mm, 'minutes'),
                SizedBox(height: side * 0.03),
                number(ss, 'seconds', alpha: 0.86),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
