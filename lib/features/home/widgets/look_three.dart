/// «نمای ۳ (سایفون)» — the third home look (owner, 2026-12-21).
///
/// Look 3 is look 2 with a few parts re-cut from the owner's wireframes
/// («حالت قطع / تلاش برای اتصال / متصل», 402×874); everything the owner
/// did not describe stays look 2's own (the map behind the column, the
/// top bar, the status pill, the flag wheel's behaviour, the speed-test
/// ink logic, the DOWN/UP show/hide logic). The parts this file owns:
///
///  * [Look3StatusOrb] — the centre circle. NOT a button any more: it only
///    narrates the connection. Disconnected Ø192, the grey gradient
///    (#363636 → #9F9F9F) on a grey shadow; walking, look 2's connect-
///    button breath on a grey → blue gradient (#9F9F9F → #1F57E0) with a
///    grey-blue shadow; connected Ø224, blue (#4C8EF5 → #1F57E0) on a blue
///    shadow. Every edge between the three is a smooth tween.
///  * [Look3StatsRow] — the DOWN/UP readouts re-dressed (a round chip +
///    the two-line text) around the flat speed-test circle.
///  * [Look3BottomRow] — the protocol disc (the protocol's icon alone), the
///    status disc that slides in while walking/connected, and the SLIDE
///    control that replaces the connect button: drag the knob fully LEFT
///    to connect, fully RIGHT to stop / disconnect. The row is LTR-locked
///    (the owner's left/right are physical).
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../connection/connection_state.dart';
import '../../../core/app_activity.dart';
import '../../../core/app_assets.dart';
import '../../../core/design_tokens.dart';
import '../../../core/motion.dart';
import '../../../core/motion_widgets.dart';
import '../../../l10n/app_strings.dart';
import '../../shared/hyper_text.dart';
import '../../shared/protocol_glyph.dart';
import 'bottom_panel.dart' show BottomPanel;
import 'connect_core.dart' show connectGlyphFor;
import 'glow_pill.dart' show SpeedTestButton;

/// 2026-12-21 (owner) — the protocol disc's glyph size, optically
/// balanced: the wide WireGuard / MASQUE marks and the solid Auto crown set
/// the visual weight at 20px; the narrower or lighter marks are scaled up
/// until they read as the same size (measured on the rendered sheet).
double look3ProtocolGlyphSize(ProtocolId id) =>
    20 *
    switch (id) {
      ProtocolId.auto || ProtocolId.masque || ProtocolId.wireguard => 1.0,
      ProtocolId.mim => 1.45,
      ProtocolId.psiphonOnly || ProtocolId.psiphonReverse => 1.45,
      ProtocolId.lantern || ProtocolId.lanternReverse => 1.5,
      _ => 1.35, // Gool / Gool classic, the Tor marks, the Chain marks
    };

/// The engine is walking toward a session.
bool look3Walking(VpnState s) =>
    s == VpnState.starting ||
    s == VpnState.waitingForPermissions ||
    s == VpnState.connecting ||
    s == VpnState.reconnecting;

/// The slide sits on its «on» (left) side.
bool look3SlideOn(VpnState s) => look3Walking(s) || s == VpnState.connected;

/// 2026-12-22 (owner) — the orb and the slide knob follow the app's own
/// inks instead of the wireframes' fixed blue: disconnected = the speed-
/// test button's idle grey ([AethColors.homeIdleCore]); walking = a
/// gradient from that grey to the chosen ACCENT; connected = the accent
/// (the speed-test button's connected ink). Shadows take the colour of
/// the surface they sit under. [k] is the one state axis: 0 idle ·
/// 1 walking · 2 connected.
/// The darker partner of the chosen accent for the connected orb's
/// gradient: the palette's deep tone when it is darker than the accent,
/// else the accent pulled 30 % toward black.
Color look3AccentDark() {
  final accent = AethColors.accentConnected;
  final deep = AethColors.accentDeep;
  return deep.computeLuminance() < accent.computeLuminance() - 0.02
      ? deep
      : Color.lerp(accent, const Color(0xFF000000), 0.3)!;
}

({Color top, Color bottom, Color shadow}) look3Inks(double k) {
  final grey = AethColors.homeIdleCore;
  final accent = AethColors.accentConnected;
  final warm = k.clamp(0.0, 1.0);
  final grow = (k - 1).clamp(0.0, 1.0);
  return (
    // The top end stays grey while walking and turns accent on landing.
    top: Color.lerp(grey, accent, grow)!,
    // The bottom end leads: accent as soon as the walk starts.
    bottom: Color.lerp(grey, accent, warm)!,
    // Grey → the grey/accent mix → accent.
    shadow: Color.lerp(grey, accent, 0.5 * warm + 0.5 * grow)!,
  );
}

// ---------------------------------------------------------------------------
// The status orb
// ---------------------------------------------------------------------------

class Look3StatusOrb extends StatefulWidget {
  const Look3StatusOrb({
    super.key,
    required this.state,
    required this.style,
    this.center,
  });

  final VpnState state;
  final MotionStyle style;

  /// Drawn on the orb (the live session duration while connected).
  final Widget? center;

  @override
  State<Look3StatusOrb> createState() => _Look3StatusOrbState();
}

class _Look3StatusOrbState extends State<Look3StatusOrb>
    with SingleTickerProviderStateMixin, LoopGate {
  /// Look 2's walk breath clock (ConnectButtonGlow's own recipe).
  late final AnimationController _walk = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    _retune();
  }

  @override
  void didUpdateWidget(covariant Look3StatusOrb old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state || old.style != widget.style) _retune();
  }

  @override
  void onLoopGateChanged() => _retune();

  void _retune() {
    final period = widget.style.recipe.connectMarchMs;
    final run =
        loopsAllowed &&
        look3Walking(widget.state) &&
        widget.style != MotionStyle.off &&
        period > 0;
    if (run) {
      _walk.duration = Duration(milliseconds: period);
      if (!_walk.isAnimating) _walk.repeat();
    } else if (widget.style == MotionStyle.off) {
      _walk
        ..stop()
        ..value = 0;
    } else {
      _walk.animateTo(
        0,
        duration: motionDuration(widget.style, MotionDurations.loopSettle),
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  void dispose() {
    _walk.dispose();
    super.dispose();
  }

  double _breath() {
    if (!_walk.isAnimating) return 0;
    final p = _walk.value;
    final up = p < 0.5 ? p * 2 : (1 - p) * 2;
    return Curves.easeInOut.transform(up.clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final duration = motionDuration(widget.style, MotionDurations.state);
    final connected = widget.state == VpnState.connected;
    final walking = look3Walking(widget.state);
    final maxSide = AethGeometry.look3OrbSizeConnected * s;
    return SizedBox.square(
      // The box is the CONNECTED size in every state, so the orb grows in
      // place and nothing around it moves.
      dimension: maxSide,
      child: TweenAnimationBuilder<double>(
        // 0 idle · 1 walking · 2 connected — one continuous axis.
        tween: Tween(end: connected ? 2.0 : (walking ? 1.0 : 0.0)),
        duration: duration,
        curve: widget.style.curve,
        builder: (context, k, _) => AnimatedBuilder(
          animation: _walk,
          builder: (context, _) {
            final b = _breath();
            final grow = (k - 1).clamp(0.0, 1.0);
            final side =
                (AethGeometry.look3OrbSize +
                    (AethGeometry.look3OrbSizeConnected -
                            AethGeometry.look3OrbSize) *
                        grow) *
                s *
                (1 + 0.06 * b);
            final ink = look3Inks(k);
            final top = ink.top;
            // 2026-12-22 (owner) — connected, the orb is a GRADIENT: the
            // accent on top, a darker shade of the same accent below
            // (the palette's own deep tone). Walking keeps grey → accent.
            final bottom = Color.lerp(ink.bottom, look3AccentDark(), grow)!;
            final shadow = ink.shadow;
            return Center(
              child: Container(
                key: const ValueKey('look3-orb'),
                width: side,
                height: side,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [top, bottom],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: shadow.withValues(alpha: 0.35 + 0.1 * b),
                      blurRadius: AethGeometry.look3OrbShadowBlur * s,
                    ),
                  ],
                ),
                child: AnimatedSwitcher(
                  duration: duration,
                  child: widget.center ?? const SizedBox.shrink(),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The stats row
// ---------------------------------------------------------------------------

class Look3StatsRow extends StatelessWidget {
  const Look3StatsRow({
    super.key,
    required this.connected,
    required this.style,
    required this.downBytes,
    required this.upBytes,
    required this.onSpeedTap,
  });

  final bool connected;
  final MotionStyle style;
  final int downBytes;
  final int upBytes;
  final VoidCallback onSpeedTap;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final duration = motionDuration(style, MotionDurations.state);
    // Look 2's show/hide logic: hidden until the tunnel lands.
    Widget gate(Key key, Widget child) => AnimatedScale(
      key: key,
      scale: connected ? 1.0 : 0.0,
      duration: duration,
      curve: style.curve,
      child: AnimatedOpacity(
        opacity: connected ? 1.0 : 0.0,
        duration: duration,
        curve: style.curve,
        child: child,
      ),
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        height: AethGeometry.look3StatChip * s,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: AethGeometry.pageHPadding * s,
          ),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: gate(
                    const ValueKey('look3-stat-down'),
                    _StatChip(
                      asset: AppAssets.iconGraphDown,
                      label: 'DOWN:',
                      value: BottomPanel.formatBytesAdaptive(downBytes),
                      style: style,
                    ),
                  ),
                ),
              ),
              SpeedTestButton(
                visible: true,
                connected: connected,
                style: style,
                onTap: onSpeedTap,
                // 2026-12-22 (owner) — fully round in look 3.
                circle: true,
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: gate(
                    const ValueKey('look3-stat-up'),
                    _StatChip(
                      asset: AppAssets.iconGraphUp,
                      label: 'UP:',
                      value: BottomPanel.formatBytesAdaptive(upBytes),
                      style: style,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({
    required this.asset,
    required this.label,
    required this.value,
    required this.style,
  });

  final String asset;
  final String label;
  final String value;
  final MotionStyle style;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Owner 2026-12-21: the glyph alone (no circle behind it).
        SvgPicture.asset(
          asset,
          width: AethGeometry.statGlyphSize * s,
          height: AethGeometry.statGlyphSize * s,
        ),
        SizedBox(width: 10 * s),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'IRANYekanX',
                    fontWeight: FontWeight.w200,
                    fontSize: 13 * s,
                    height: 18 / 13,
                    color: AethColors.statLabel,
                  ),
                ),
                HyperText(
                  value,
                  style: style,
                  textDirection: TextDirection.ltr,
                  textStyle: TextStyle(
                    fontFamily: 'IRANYekanX',
                    fontWeight: FontWeight.w400,
                    fontSize: 14 * s,
                    height: 18 / 14,
                    color: AethColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// The bottom row: protocol disc · status disc · slide-to-connect
// ---------------------------------------------------------------------------

class Look3BottomRow extends StatelessWidget {
  const Look3BottomRow({
    super.key,
    required this.state,
    required this.style,
    required this.protocol,
    required this.protocolLabel,
    required this.onProtocolTap,
    required this.onConnect,
    required this.onDisconnect,
    this.onStatusTap,
  });

  final VpnState state;
  final MotionStyle style;
  final ProtocolId protocol;

  /// Opens the connection details (the status disc is look 3's status
  /// control).
  final VoidCallback? onStatusTap;

  /// Spoken only (the disc shows the icon alone).
  final String protocolLabel;
  final VoidCallback onProtocolTap;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final h = AethGeometry.look3RowHeight * s;
    final gap = AethGeometry.look3RowGap * s;
    final duration = motionDuration(style, MotionDurations.state);
    final on = look3SlideOn(state);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AethGeometry.pageHPadding * s,
        ),
        child: SizedBox(
          height: h,
          child: Row(
            children: [
              // The protocol picker: the icon alone (looks 1/2 print the
              // name too).
              Semantics(
                button: true,
                label: protocolLabel,
                child: PressSpring(
                  style: style,
                  onTap: onProtocolTap,
                  child: Container(
                    key: const ValueKey('look3-protocol'),
                    width: h,
                    height: h,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AethColors.topTile,
                      shape: BoxShape.circle,
                    ),
                    child: ProtocolGlyph(
                      id: protocol,
                      size: look3ProtocolGlyphSize(protocol) * s,
                    ),
                  ),
                ),
              ),
              // The status disc slides in while walking / connected and the
              // slide track gives it room (one size tween).
              AnimatedContainer(
                duration: duration,
                curve: style.curve,
                width: on ? gap + h + gap : gap,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.centerRight,
                    minWidth: 0,
                    maxWidth: gap + h + gap,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: gap),
                      child: AnimatedOpacity(
                        opacity: on ? 1 : 0,
                        duration: duration,
                        child: AnimatedScale(
                          scale: on ? 1 : 0.6,
                          duration: duration,
                          curve: style.curve,
                          child: GestureDetector(
                            key: const ValueKey('look3-status-tap'),
                            behavior: HitTestBehavior.opaque,
                            onTap: onStatusTap,
                            child: _StatusDisc(
                              state: state,
                              size: h,
                              style: style,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Look3Slide(
                  state: state,
                  style: style,
                  onConnect: onConnect,
                  onDisconnect: onDisconnect,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusDisc extends StatelessWidget {
  const _StatusDisc({
    required this.state,
    required this.size,
    required this.style,
  });

  final VpnState state;
  final double size;
  final MotionStyle style;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Container(
      key: const ValueKey('look3-status'),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AethColors.topTile,
        shape: BoxShape.circle,
      ),
      child: AnimatedSwitcher(
        duration: motionDuration(style, MotionDurations.state),
        // The retired status pill's own per-state icons.
        child: SvgPicture.asset(
          connectGlyphFor(state),
          key: ValueKey(state),
          width: 30 * s,
          height: 30 * s,
          colorFilter: ColorFilter.mode(
            AethColors.textPrimary,
            BlendMode.srcIn,
          ),
        ),
      ),
    );
  }
}

/// How long the wheel must stay quiet before a wheel-driven slide is
/// judged (S3.10 item 11).
const Duration look3WheelSettle = Duration(milliseconds: 220);

/// The slide control. The knob rests on the RIGHT while off (arrow «<»,
/// «slide to connect») and on the LEFT while walking or connected (arrow
/// «>», «stop» / «disconnect»). Only a FULL slide acts; a partial one
/// springs back. Taps do nothing (screen readers get a button action).
class Look3Slide extends StatefulWidget {
  const Look3Slide({
    super.key,
    required this.state,
    required this.style,
    required this.onConnect,
    required this.onDisconnect,
  });

  final VpnState state;
  final MotionStyle style;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;

  @override
  State<Look3Slide> createState() => _Look3SlideState();
}

class _Look3SlideState extends State<Look3Slide>
    with SingleTickerProviderStateMixin {
  /// 0 = knob at the LEFT end (on), 1 = at the RIGHT end (off).
  late final AnimationController _pos = AnimationController(
    vsync: this,
    value: look3SlideOn(widget.state) ? 0 : 1,
  );
  bool _dragging = false;

  /// S3.10 item 11 — the mouse wheel (and a trackpad's two-finger scroll
  /// signal) drives the knob too. S3.11 item 8: wheel DOWN pushes toward
  /// CONNECT (off), wheel UP toward DISCONNECT / stop (on); the other
  /// direction only pulls the knob back (or does nothing at rest). When the wheel goes quiet for [look3WheelSettle] the same rule
  /// as a released drag decides: past 80 % acts, otherwise it springs back.
  bool _wheeling = false;
  Timer? _wheelIdle;

  /// After a wheel slide has acted, the rest of that same wheel burst is
  /// swallowed (a spinning wheel must not connect and then at once
  /// disconnect). Cleared when the state flips or the wheel stays quiet.
  bool _wheelSpent = false;

  bool get _locked => widget.state == VpnState.disconnecting;

  @override
  void didUpdateWidget(covariant Look3Slide old) {
    super.didUpdateWidget(old);
    if (look3SlideOn(old.state) != look3SlideOn(widget.state)) {
      _wheelSpent = false;
      if (!_dragging) _settle();
    }
  }

  /// 2026-12-22 (owner: «کشیدن دکمه swip باید نرم تر باشه») — the knob
  /// settles on a critically-damped SPRING that starts from the finger's
  /// own release velocity, instead of a fixed-length tween that restarted
  /// from rest (the visible «hitch» on release).
  void _settle({double velocity = 0}) {
    final target = look3SlideOn(widget.state) ? 0.0 : 1.0;
    _springTo(target, velocity: velocity);
  }

  void _springTo(double target, {double velocity = 0}) {
    if (widget.style == MotionStyle.off) {
      _pos.value = target;
      return;
    }
    _pos.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 260, damping: 32),
        _pos.value,
        target,
        velocity,
      )..tolerance = const Tolerance(distance: 0.001, velocity: 0.01),
    );
  }

  @override
  void dispose() {
    _wheelIdle?.cancel();
    _pos.dispose();
    super.dispose();
  }

  void _onPointerSignal(PointerSignalEvent e, double travel) {
    if (e is! PointerScrollEvent || _locked || travel <= 0) return;
    // Claim the signal so a scrollable ancestor does not scroll as well.
    GestureBinding.instance.pointerSignalResolver.register(e, (event) {
      if (_wheelSpent) {
        _wheelIdle?.cancel();
        _wheelIdle = Timer(look3WheelSettle, () => _wheelSpent = false);
        return;
      }
      final d = (event as PointerScrollEvent).scrollDelta;
      final on = look3SlideOn(widget.state);
      // S3.11 item 8 (owner): wheel DOWN connects, wheel UP disconnects —
      // a fixed direction per action, not «toward the far end». Off: down
      // (dy > 0) advances, up only pulls a pushed knob back (at rest: no-op).
      // On (connecting / connected): up (dy < 0) advances toward
      // stop / disconnect, down only pulls back (connected + down = no-op).
      // scrollDelta is the OS's own delta, so Windows' wheel direction
      // setting (and natural scrolling on a trackpad that reports wheel
      // signals) is already applied. Sideways (shift+wheel / tilt) still
      // pushes toward the end that acts.
      final advance = d.dy.abs() >= d.dx.abs() ? (on ? -d.dy : d.dy) : (on ? d.dx : -d.dx);
      if (advance == 0) return;
      if (!_wheeling) {
        _wheeling = true;
        _dragging = true;
        _pos.stop();
      }
      final step = advance / travel;
      _pos.value = (_pos.value + (on ? step : -step)).clamp(0.0, 1.0);
      _wheelIdle?.cancel();
      final p = on ? _pos.value : 1 - _pos.value;
      if (p >= 1.0) {
        _wheelEnd();
      } else {
        _wheelIdle = Timer(look3WheelSettle, _wheelEnd);
      }
    });
  }

  void _wheelEnd() {
    _wheelIdle?.cancel();
    _wheelIdle = null;
    if (!_wheeling || !mounted) return;
    _wheeling = false;
    _dragging = false;
    if (_locked) {
      _settle();
      return;
    }
    final wasOn = look3SlideOn(widget.state);
    final p = wasOn ? _pos.value : 1 - _pos.value;
    if (p >= 0.8) {
      HapticFeedback.mediumImpact();
      _wheelSpent = true;
      _wheelIdle = Timer(look3WheelSettle, () => _wheelSpent = false);
      _springTo(wasOn ? 1 : 0);
      _act();
    } else {
      _settle();
    }
  }

  void _act() {
    if (look3SlideOn(widget.state)) {
      widget.onDisconnect();
    } else {
      widget.onConnect();
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final h = AethGeometry.look3RowHeight * s;
    final on = look3SlideOn(widget.state);
    final connected = widget.state == VpnState.connected;
    final label = !on
        ? strings.swipeToConnect
        : (connected ? strings.swipeDisconnect : strings.swipeStop);
    return LayoutBuilder(
      builder: (context, box) {
        // 2026-12-21 (owner trial): the knob sits INSIDE the track with a
        // small inset all round, so the track reads as a rail around it.
        final inset = 6 * s;
        final knob = h - 2 * inset;
        final travel = (box.maxWidth - knob - 2 * inset).clamp(
          0.0,
          double.infinity,
        );
        return Semantics(
          button: true,
          label: label,
          onTap: _locked ? null : _act,
          child: ExcludeSemantics(
            child: Listener(
              onPointerSignal: (e) => _onPointerSignal(e, travel),
              child: GestureDetector(
                key: const ValueKey('look3-slide'),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: _locked
                    ? null
                    : (_) {
                        _dragging = true;
                        _pos.stop();
                      },
                onHorizontalDragUpdate: _locked
                    ? null
                    : (d) {
                        if (travel <= 0) return;
                        _pos.value = (_pos.value + d.delta.dx / travel).clamp(
                          0.0,
                          1.0,
                        );
                      },
                onHorizontalDragEnd: _locked
                    ? null
                    : (d) {
                        _dragging = false;
                        final wasOn = look3SlideOn(widget.state);
                        // Release velocity in track units per second.
                        final v = travel > 0
                            ? d.velocity.pixelsPerSecond.dx / travel
                            : 0.0;
                        // Past 80 % of the way — or a confident flick toward
                        // the far end from past the middle — acts; the knob
                        // glides the rest of the way on the spring.
                        final p = wasOn ? _pos.value : 1 - _pos.value;
                        final flick = wasOn ? v > 1.6 : v < -1.6;
                        final done = p >= 0.8 || (flick && p >= 0.45);
                        if (done) {
                          HapticFeedback.mediumImpact();
                          _springTo(wasOn ? 1 : 0, velocity: v);
                          _act();
                        } else {
                          _settle(velocity: v);
                        }
                      },
                onHorizontalDragCancel: () {
                  _dragging = false;
                  _settle();
                },
                child: Container(
                  height: h,
                  decoration: BoxDecoration(
                    color: AethColors.topTile,
                    borderRadius: BorderRadius.circular(h / 2),
                  ),
                  child: AnimatedBuilder(
                    animation: _pos,
                    builder: (context, _) {
                      final x = _pos.value * travel;
                      // The words sit in the free part of the track and fade
                      // as the knob runs over them.
                      final fade = on ? _pos.value : 1 - _pos.value;
                      return Stack(
                        children: [
                          // 2026-12-22 (owner, 2nd pass) — the words are
                          // centred in the EMPTY part of the track beside
                          // the resting knob (knob edge → far end of the
                          // track), not on the whole track.
                          Builder(
                            builder: (context) {
                              final textStyle = TextStyle(
                                fontFamily: 'IRANYekanX',
                                fontWeight: FontWeight.w500,
                                fontSize: 14 * s,
                                color: AethColors.textPrimary,
                              );
                              final dir = appContentDirection(context);
                              final width = box.maxWidth;
                              final knobEdge = inset + knob;
                              final double left = on ? knobEdge : 0.0;
                              final double w = (width - knobEdge)
                                  .clamp(0.0, width)
                                  .toDouble();
                              return Positioned(
                                left: left,
                                width: w,
                                top: 0,
                                bottom: 0,
                                child: Center(
                                  child: Opacity(
                                    opacity: (1 - fade * 1.6).clamp(0.0, 1.0),
                                    child: Directionality(
                                      textDirection: dir,
                                      child: Text(
                                        label,
                                        key: const ValueKey(
                                          'look3-slide-label',
                                        ),
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: textStyle,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                          Positioned(
                            left: inset + x,
                            top: inset,
                            width: knob,
                            height: knob,
                            child: RepaintBoundary(
                              child: _Knob(
                                size: knob,
                                on: on,
                                state: widget.state,
                                style: widget.style,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Knob extends StatelessWidget {
  const _Knob({
    required this.size,
    required this.on,
    required this.state,
    required this.style,
  });

  final double size;
  final bool on;
  final VpnState state;
  final MotionStyle style;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final duration = motionDuration(style, MotionDurations.state);
    final connected = state == VpnState.connected;
    final walking = look3Walking(state);
    return TweenAnimationBuilder<double>(
      // The orb's axis: 0 idle (grey) · 1 walking (grey → accent) ·
      // 2 connected (accent) — the knob wears the same inks.
      tween: Tween(end: connected ? 2.0 : (walking ? 1.0 : 0.0)),
      duration: duration,
      curve: style.curve,
      builder: (context, k, child) {
        final ink = look3Inks(k);
        return Container(
          key: const ValueKey('look3-knob'),
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [ink.top, ink.bottom],
            ),
            boxShadow: [
              BoxShadow(
                color: ink.shadow.withValues(alpha: 0.35),
                blurRadius: 12 * s,
                offset: Offset(0, 3 * s),
              ),
            ],
          ),
          child: child,
        );
      },
      child: AnimatedSwitcher(
        duration: duration,
        child: SvgPicture.asset(
          on ? AppAssets.iconRight2 : AppAssets.iconLeft2,
          key: ValueKey(on),
          width: 30 * s,
          height: 30 * s,
          colorFilter: const ColorFilter.mode(
            Color(0xFFFFFFFF),
            BlendMode.srcIn,
          ),
        ),
      ),
    );
  }
}
