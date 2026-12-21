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

import 'package:flutter/material.dart';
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

// The wireframes' own inks.
const Color _idleTop = Color(0xFF363636);
const Color _idleBottom = Color(0xFF9F9F9F);
const Color _walkTop = Color(0xFF9F9F9F);
const Color _blue = Color(0xFF1F57E0);
const Color _blueTop = Color(0xFF4C8EF5);
const Color _greyShadow = Color(0xFF9F9F9F);
const Color _greyBlueShadow = Color(0xFF6E8BC9);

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
            final warm = k.clamp(0.0, 1.0);
            final side =
                (AethGeometry.look3OrbSize +
                    (AethGeometry.look3OrbSizeConnected -
                            AethGeometry.look3OrbSize) *
                        grow) *
                s *
                (1 + 0.06 * b);
            final top = Color.lerp(
              Color.lerp(_idleTop, _walkTop, warm),
              _blueTop,
              grow,
            )!;
            final bottom = Color.lerp(
              Color.lerp(_idleBottom, _blue, warm),
              _blue,
              grow,
            )!;
            final shadow = Color.lerp(
              Color.lerp(_greyShadow, _greyBlueShadow, warm),
              _blue,
              grow,
            )!;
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

  bool get _locked => widget.state == VpnState.disconnecting;

  @override
  void didUpdateWidget(covariant Look3Slide old) {
    super.didUpdateWidget(old);
    if (look3SlideOn(old.state) != look3SlideOn(widget.state) && !_dragging) {
      _settle();
    }
  }

  void _settle() {
    final target = look3SlideOn(widget.state) ? 0.0 : 1.0;
    final d = motionDuration(widget.style, MotionDurations.state);
    if (d == Duration.zero) {
      _pos.value = target;
    } else {
      _pos.animateTo(target, duration: d, curve: widget.style.curve);
    }
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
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
                  : (_) {
                      _dragging = false;
                      final wasOn = look3SlideOn(widget.state);
                      // A FULL slide to the far end acts (a hair of slack
                      // for the finger); anything less springs back.
                      final done = wasOn
                          ? _pos.value >= 0.96
                          : _pos.value <= 0.04;
                      if (done) {
                        HapticFeedback.mediumImpact();
                        _pos.value = wasOn ? 1 : 0;
                        _act();
                      } else {
                        _settle();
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
                        Positioned(
                          left: on ? h : 0,
                          right: on ? 0 : h,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: Opacity(
                              opacity: (1 - fade * 1.6).clamp(0.0, 1.0),
                              child: Directionality(
                                textDirection: appContentDirection(context),
                                child: Text(
                                  label,
                                  key: const ValueKey('look3-slide-label'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'IRANYekanX',
                                    fontWeight: FontWeight.w500,
                                    fontSize: 14 * s,
                                    color: AethColors.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: inset + x,
                          top: inset,
                          width: knob,
                          height: knob,
                          child: _Knob(
                            size: knob,
                            on: on,
                            connected: connected,
                            style: widget.style,
                          ),
                        ),
                      ],
                    );
                  },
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
    required this.connected,
    required this.style,
  });

  final double size;
  final bool on;
  final bool connected;
  final MotionStyle style;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final duration = motionDuration(style, MotionDurations.state);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: connected ? 1.0 : 0.0),
      duration: duration,
      curve: style.curve,
      builder: (context, t, child) => Container(
        key: const ValueKey('look3-knob'),
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.lerp(AethColors.homeIdleCore, _blueTop, t)!,
              Color.lerp(AethColors.homeIdleCore, _blue, t)!,
            ],
          ),
        ),
        child: child,
      ),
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
