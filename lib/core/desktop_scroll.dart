/// Round 32 — horizontal scrollers that a MOUSE can drive (Windows).
///
/// The owner: «پرچم‌های انتخاب لوکیشن در ویندوز با اسکرول ماوس حرکت
/// نمی‌کنن». Two root causes, both Flutter defaults:
///  * the default [ScrollBehavior.dragDevices] on desktop leave out
///    [PointerDeviceKind.mouse], so a click-drag never moves a PageView or
///    a horizontal ListView (touch was the only drag device the flag wheel
///    was ever tested with — Android);
///  * a classic mouse wheel reports a VERTICAL [PointerScrollEvent]
///    (`scrollDelta.dy`), and a horizontal [Scrollable] only reads
///    `scrollDelta.dx`, so the wheel did nothing on a horizontal strip.
///
/// [DesktopHorizontalScroll] fixes both for one subtree: it widens the drag
/// devices (mouse, trackpad, stylus, touch) and maps the wheel's dominant
/// delta onto the horizontal axis. For a [PageController] (the flag wheel)
/// each wheel notch steps exactly ONE page and lands with the page's own
/// settle (so the wheel's ScrollEndNotification → selection path is the
/// same as a swipe); MotionScope OFF jumps instead of animating. For any
/// other [ScrollController] the delta scrolls the strip directly, clamped.
///
/// Inert off desktop (Android/iOS keep their exact touch behaviour), and
/// inert while [enabled] is false (the locked wheel).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

class DesktopHorizontalScroll extends StatefulWidget {
  const DesktopHorizontalScroll({
    super.key,
    required this.controller,
    required this.child,
    this.enabled = true,
    this.animate = true,
    this.pageDuration = const Duration(milliseconds: 260),
    this.reverse = false,
    this.platform,
  });

  final ScrollController controller;
  final Widget child;
  final bool enabled;

  /// false = MotionScope OFF: each notch jumps instead of animating.
  final bool animate;
  final Duration pageDuration;

  /// true when the strip's visual direction is reversed (RTL list).
  final bool reverse;

  /// Test seam; null = [defaultTargetPlatform].
  final TargetPlatform? platform;

  /// Desktop platforms get the mouse treatment.
  static bool isDesktop(TargetPlatform p) =>
      p == TargetPlatform.windows ||
      p == TargetPlatform.linux ||
      p == TargetPlatform.macOS;

  /// The wheel's horizontal delta (pure — unit-tested): the DOMINANT axis
  /// of the event, so a vertical wheel scrolls the strip and a tilt wheel
  /// or a horizontal trackpad swipe keeps its own sign.
  static double horizontalDelta(Offset scrollDelta) =>
      scrollDelta.dx.abs() > scrollDelta.dy.abs()
      ? scrollDelta.dx
      : scrollDelta.dy;

  /// The device set every desktop strip accepts as a drag.
  static const Set<PointerDeviceKind> dragDevices = {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  };

  @override
  State<DesktopHorizontalScroll> createState() =>
      _DesktopHorizontalScrollState();
}

class _DesktopHorizontalScrollState extends State<DesktopHorizontalScroll> {
  /// Small-delta trackpads (legacy wheel emulation) accumulate to a notch.
  double _carry = 0;

  /// The page a running wheel animation is heading to — consecutive
  /// notches chain from it instead of from the half-way page.
  int? _targetPage;

  static const double _notch = 40;

  void _onSignal(PointerSignalEvent event) {
    if (!widget.enabled || event is! PointerScrollEvent) return;
    final c = widget.controller;
    if (!c.hasClients || c.positions.length != 1) return;
    final delta =
        DesktopHorizontalScroll.horizontalDelta(event.scrollDelta) *
        (widget.reverse ? -1 : 1);
    if (delta == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      if (c is PageController) {
        _carry += delta;
        if (_carry.abs() < _notch) return;
        final step = _carry > 0 ? 1 : -1;
        _carry = 0;
        final pos = c.position;
        if (!pos.haveDimensions) return;
        final from = _targetPage ?? (c.page ?? 0).round();
        final to = from + step;
        // A bounded strip stops at its ends (an unbounded wheel never does).
        final page = pos.viewportDimension * c.viewportFraction;
        if (page > 0) {
          final px = to * page;
          if (px < pos.minScrollExtent - 0.5 ||
              px > pos.maxScrollExtent + 0.5) {
            return;
          }
        }
        if (!widget.animate) {
          _targetPage = null;
          c.jumpToPage(to);
          return;
        }
        _targetPage = to;
        c
            .animateToPage(
              to,
              duration: widget.pageDuration,
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (_targetPage == to) _targetPage = null;
            });
      } else {
        final pos = c.position;
        final next = (pos.pixels + delta).clamp(
          pos.minScrollExtent,
          pos.maxScrollExtent,
        );
        if (next != pos.pixels) pos.jumpTo(next);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final platform = widget.platform ?? defaultTargetPlatform;
    if (!DesktopHorizontalScroll.isDesktop(platform)) return widget.child;
    return Listener(
      onPointerSignal: _onSignal,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: DesktopHorizontalScroll.dragDevices,
          // The wheel is mapped above; the platform scrollbar would draw
          // over the flags.
          scrollbars: false,
        ),
        child: widget.child,
      ),
    );
  }
}
