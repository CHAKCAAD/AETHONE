/// Home Look 2 — the minimalist live-location map in the upper half of
/// the background.
///
/// Drawn on-device from the bundled Natural Earth outlines (no tiles, no
/// key, no network): accent-tinted land at very low contrast, hairline
/// borders, a faint graticule, ONE marker with a soft pulse, a fade into
/// the screen background at the bottom edge. No caption is drawn on
/// screen (owner round 25); the honest label (exit point · approximate /
/// approximate location, IP-based) rides the layer's semantics. The
/// layer never takes touches and sits BELOW the home column in z-order,
/// so it can never cover the connect button.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../core/app_assets.dart';
import '../../../core/app_theme.dart';
import '../../../core/design_tokens.dart';
import '../../../core/motion.dart';
import '../../../l10n/app_strings.dart';
import 'home_map_controller.dart';
import 'home_map_state.dart';
import 'world_map_data.dart';
import '../../../core/app_activity.dart';

/// A camera: the world-unit point shown at the anchor + the horizontal
/// span (world units) the box shows.
@immutable
class MapCamera {
  const MapCamera(this.center, this.span);
  final Offset center;
  final double span;

  static MapCamera lerp(MapCamera a, MapCamera b, double t) => MapCamera(
    Offset.lerp(a.center, b.center, t)!,
    math.exp(_lerp(math.log(a.span), math.log(b.span), t)),
  );

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  @override
  bool operator ==(Object other) =>
      other is MapCamera && other.center == center && other.span == span;

  @override
  int get hashCode => Object.hash(center, span);
}

/// Degrees of longitude → world units.
double _deg(double d) => d / 360 * kWorldSize;

/// The neutral (no location) view: a calm, wide world frame.
final MapCamera kNeutralCamera = MapCamera(mercator(24, 30), _deg(200));

/// The camera a state asks for.
MapCamera cameraFor(HomeMapState s, WorldMapData? data) {
  if (s.lat != null && s.lng != null) {
    return MapCamera(mercator(s.lat!, s.lng!), _deg(26));
  }
  final c = data?.country(s.countryCode);
  if (c != null &&
      (s.kind == HomeMapKind.exitCountry || s.transitional)) {
    final b = c.mainBounds;
    final span = (math.max(b.width, b.height) * 1.9).clamp(_deg(9), _deg(90));
    return MapCamera(b.center, span);
  }
  return kNeutralCamera;
}

/// 2026-12-22 (owner) — the world drawn on a TALL band (look 3: the whole
/// screen) must reach its bottom edge: a wide camera (the neutral world
/// frame, a country frame while connecting) shows less latitude than the
/// band is tall, which left the lower screen empty. This zooms the camera
/// in — never moves its centre, so the marker stays on the anchor — just
/// enough that the band's top and bottom stay inside the drawn latitudes.
MapCamera fitCameraToBand(MapCamera cam, Size size) {
  if (size.width <= 0 || size.height <= 0) return cam;
  final north = mercator(82, 0).dy;
  final south = mercator(-72, 0).dy;
  final a = HomeMapLayer.anchor.dy;
  final cy = cam.center.dy.clamp(north + 1, south - 1);
  // World units the band shows vertically at this span.
  final tall = cam.span * size.height / size.width;
  final room = math.min((cy - north) / a, (south - cy) / (1 - a));
  if (tall <= room) return cam;
  return MapCamera(cam.center, room * size.width / size.height);
}

class HomeMapLayer extends StatefulWidget {
  const HomeMapLayer({
    super.key,
    required this.controller,
    required this.height,
    this.showCity = false,
    this.cityAbove = false,
    this.fillHeight = false,
    this.cityLift = 0,
  });

  /// Look 3 — the map covers the whole band down to its bottom edge (the
  /// camera zooms in as needed and the bottom fade is only a short lip).
  final bool fillHeight;

  final HomeMapController controller;

  /// 2026-12-21 (owner) — looks 2 and 3 name the exit city under the
  /// marker once the tunnel is up.
  final bool showCity;

  /// Look 3 — the city tag sits above the marker instead of under it.
  final bool cityAbove;

  /// S3.11 item 9 — extra lift (logical px, already scaled) of the city tag
  /// ABOVE its normal spot. Look 3 sets it only while the proxy address
  /// chip is shown (the orb rises to make room for the chip); 0 everywhere
  /// else, so every other mode keeps the tag exactly where it was.
  final double cityLift;

  /// The band the map occupies from the top of the screen.
  final double height;

  /// Where the target sits inside the band (fractions of width/height).
  static const Offset anchor = Offset(0.5, 0.245);

  @override
  State<HomeMapLayer> createState() => _HomeMapLayerState();
}

class _HomeMapLayerState extends State<HomeMapLayer>
    with TickerProviderStateMixin, LoopGate {
  late final AnimationController _cam = AnimationController(vsync: this);
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: MotionDurations.mapPulse),
  );
  /// Battery (round 34): the halo breathes once, then rests for
  /// [_pulseRest] with no frames at all, instead of repainting every frame
  /// for as long as the home is open (2.6 s on / 3.4 s off ≈ 57 % fewer
  /// frames from the map).
  static const Duration _pulseRest = Duration(milliseconds: 3400);
  Timer? _rest;
  bool _pulsing = false;
  MapCamera _from = kNeutralCamera;
  MapCamera _to = kNeutralCamera;
  MotionStyle _style = MotionStyle.standard;

  MapCamera get _camera =>
      MapCamera.lerp(_from, _to, Curves.easeInOutCubic.transform(_cam.value));

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onMap);
    _to = _from = cameraFor(widget.controller.state, widget.controller.data);
    _cam.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _style = MotionScope.of(context);
    _syncPulse();
  }

  @override
  void didUpdateWidget(HomeMapLayer old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onMap);
      widget.controller.addListener(_onMap);
      _onMap();
    }
  }

  void _onMap() {
    if (!mounted) return;
    final next = cameraFor(widget.controller.state, widget.controller.data);
    if (next != _to) {
      final current = _camera;
      _from = current;
      _to = next;
      final ms = _style == MotionStyle.off
          ? 0
          : (MotionDurations.mapCamera * _style.durationMultiplier).round();
      if (ms == 0) {
        _cam.value = 1;
      } else {
        _cam.duration = Duration(milliseconds: ms);
        _cam.forward(from: 0);
      }
    }
    _syncPulse();
    setState(() {});
  }

  @override
  void onLoopGateChanged() => _syncPulse();

  void _syncPulse() {
    final s = widget.controller.state;
    final want = loopsAllowed &&
        s.hasPoint &&
        !s.transitional &&
        _style != MotionStyle.off;
    if (want && !_pulsing) {
      _pulsing = true;
      _breathe();
    } else if (!want && _pulsing) {
      _pulsing = false;
      _rest?.cancel();
      _rest = null;
      _pulse.stop();
      _pulse.value = 0.35; // a calm, static halo
    }
  }

  /// One breath, then a frameless rest, then the next breath.
  void _breathe() {
    if (!mounted || !_pulsing) return;
    _pulse.forward(from: 0).whenCompleteOrCancel(() {
      if (!mounted || !_pulsing) return;
      _rest?.cancel();
      _rest = Timer(_pulseRest, _breathe);
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onMap);
    _pulsing = false;
    _rest?.cancel();
    _cam.dispose();
    _pulse.dispose();
    super.dispose();
  }

  /// The camera the painters draw with (fitted to the band in look 3).
  MapCamera _drawCamera(Size band) =>
      widget.fillHeight ? fitCameraToBand(_camera, band) : _camera;

  @override
  Widget build(BuildContext context) {
    final band = Size(MediaQuery.sizeOf(context).width, widget.height);
    final pal = AethThemeSync.palette;
    final light = AethThemeSync.light;
    final st = widget.controller.state;
    final data = widget.controller.data;
    final colors = MapInk.of(pal, light);
    final strings = AppStrings.of(context);
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: Semantics(
              key: const ValueKey('home-map-semantics'),
              label: st.label(strings),
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (r) => LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: const [
                    Color(0x33000000),
                    Color(0xFF000000),
                    Color(0xFF000000),
                    Color(0x00000000),
                  ],
                  stops: widget.fillHeight
                      ? const [0.0, 0.18, 0.9, 1.0]
                      : const [0.0, 0.22, 0.58, 1.0],
                ).createShader(r),
                child: AnimatedOpacity(
                  duration: motionDuration(_style, MotionDurations.mapDim),
                  opacity: st.transitional ? 0.55 : 1,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: CustomPaint(
                          key: const ValueKey('home-map-paint'),
                          painter: WorldMapPainter(
                            data: data,
                            camera: _cam,
                            cameraOf: () => _drawCamera(band),
                            ink: colors,
                            highlight: st.countryCode,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Battery (round 34): the pulsing marker sits OUTSIDE the
          // ShaderMask, in its own RepaintBoundary, so a pulse frame repaints
          // only the marker — not the map band's full-width mask layer (and
          // not the rest of the home). It rests at the anchor, where the
          // mask is fully opaque, so it looks the same.
          if (st.hasPoint)
            IgnorePointer(
              child: AnimatedOpacity(
                duration: motionDuration(_style, MotionDurations.mapDim),
                opacity: st.transitional ? 0.55 : 1,
                child: RepaintBoundary(
                  child: CustomPaint(
                    key: const ValueKey('home-map-marker'),
                    painter: MapMarkerPainter(
                      repaint: Listenable.merge([_cam, _pulse]),
                      pulse: _pulse,
                      cameraOf: () => _drawCamera(band),
                      point: mercator(st.lat!, st.lng!),
                      ink: colors,
                      device: st.kind == HomeMapKind.device,
                    ),
                  ),
                ),
              ),
            ),
          if (widget.showCity) _cityTag(st),
        ],
      ),
    );
  }

  /// The exit city, a small tag just under the marker (the camera rests the
  /// marker on [HomeMapLayer.anchor]). It fades in once the point is known
  /// and dims with the map while reconnecting.
  Widget _cityTag(HomeMapState st) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final city = st.kind == HomeMapKind.exitPoint ? st.city : null;
    final duration = motionDuration(_style, MotionDurations.state);
    final h = 26 * s;
    final markerY = widget.height * HomeMapLayer.anchor.dy;
    return Positioned(
      left: 0,
      right: 0,
      top: (widget.cityAbove ? markerY - 14 * s - h : markerY + 14 * s) - widget.cityLift,
      child: IgnorePointer(
        child: Center(
          child: AnimatedSwitcher(
            duration: duration,
            switchInCurve: _style.curve,
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: ScaleTransition(
                scale: Tween(begin: 0.85, end: 1.0).animate(a),
                alignment: widget.cityAbove
                    ? Alignment.bottomCenter
                    : Alignment.topCenter,
                child: child,
              ),
            ),
            child: city == null
                ? const SizedBox.shrink(key: ValueKey('home-map-city-none'))
                : AnimatedOpacity(
                    key: ValueKey('home-map-city-$city'),
                    duration: motionDuration(_style, MotionDurations.mapDim),
                    opacity: st.transitional ? 0.55 : 1,
                    child: Container(
                      key: const ValueKey('home-map-city'),
                      height: h,
                      padding: EdgeInsets.symmetric(horizontal: 10 * s),
                      decoration: BoxDecoration(
                        color: AethColors.topTile.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(
                          AethShape.field(h, 9 * s),
                        ),
                        border: Border.all(color: AethColors.hairline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SvgPicture.asset(
                            AppAssets.iconLocation,
                            width: 14 * s,
                            height: 14 * s,
                            colorFilter: ColorFilter.mode(
                              AethColors.accentConnected,
                              BlendMode.srcIn,
                            ),
                          ),
                          SizedBox(width: 5 * s),
                          Text(
                            city.replaceAll('-', ' '),
                            maxLines: 1,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(
                              fontFamily: 'IRANYekanX',
                              fontWeight: FontWeight.w600,
                              fontSize: 12 * s,
                              height: 1.2,
                              color: AethColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The map's palette — derived from the live accent + light/night.
@immutable
class MapInk {
  const MapInk({
    required this.land,
    required this.border,
    required this.grid,
    required this.highlightFill,
    required this.highlightBorder,
    required this.marker,
    required this.markerRing,
    required this.pulse,
  });

  final Color land;
  final Color border;
  final Color grid;
  final Color highlightFill;
  final Color highlightBorder;
  final Color marker;
  final Color markerRing;
  final Color pulse;

  static MapInk of(AethPal pal, bool light) {
    final tint = light ? pal.accent : pal.accentLight;
    return MapInk(
      land: Color.lerp(pal.bgScreen, tint, light ? 0.09 : 0.11)!,
      border: tint.withValues(alpha: light ? 0.20 : 0.18),
      grid: tint.withValues(alpha: light ? 0.06 : 0.07),
      highlightFill: tint.withValues(alpha: light ? 0.13 : 0.16),
      highlightBorder: tint.withValues(alpha: light ? 0.45 : 0.42),
      marker: pal.accent,
      markerRing: light ? Colors.white : pal.bgScreen,
      pulse: tint,
    );
  }
}

Offset _project(Offset world, MapCamera cam, Size size) {
  final scale = size.width / cam.span;
  final a = Offset(
    size.width * HomeMapLayer.anchor.dx,
    size.height * HomeMapLayer.anchor.dy,
  );
  return a + (world - cam.center) * scale;
}

class WorldMapPainter extends CustomPainter {
  WorldMapPainter({
    required this.data,
    required Listenable camera,
    required this.cameraOf,
    required this.ink,
    required this.highlight,
  }) : super(repaint: camera);

  final WorldMapData? data;
  final MapCamera Function() cameraOf;
  final MapInk ink;
  final String? highlight;

  @override
  void paint(Canvas canvas, Size size) {
    final cam = cameraOf();
    final scale = size.width / cam.span;
    final topLeft = _project(Offset.zero, cam, size);
    final visible = Rect.fromLTWH(
      -topLeft.dx / scale,
      -topLeft.dy / scale,
      size.width / scale,
      size.height / scale,
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(topLeft.dx, topLeft.dy);
    canvas.scale(scale);

    // Faint graticule every 10° (the «map» cue without any map clutter).
    final grid = Paint()
      ..color = ink.grid
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7 / scale;
    for (var lng = -180; lng <= 180; lng += 10) {
      final x = mercator(0, lng.toDouble()).dx;
      if (x < visible.left || x > visible.right) continue;
      canvas.drawLine(Offset(x, visible.top), Offset(x, visible.bottom), grid);
    }
    for (var lat = -80; lat <= 80; lat += 10) {
      final y = mercator(lat.toDouble(), 0).dy;
      if (y < visible.top || y > visible.bottom) continue;
      canvas.drawLine(Offset(visible.left, y), Offset(visible.right, y), grid);
    }

    final d = data;
    if (d != null) {
      final fill = Paint()..color = ink.land;
      final stroke = Paint()
        ..color = ink.border
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 0.8 / scale;
      MapCountry? hi;
      for (final c in d.countries) {
        if (!c.bounds.overlaps(visible)) continue;
        if (c.iso2 == highlight) hi = c;
        canvas.drawPath(c.path, fill);
        canvas.drawPath(c.path, stroke);
      }
      if (hi != null) {
        canvas.drawPath(hi.path, Paint()..color = ink.highlightFill);
        canvas.drawPath(
          hi.path,
          Paint()
            ..color = ink.highlightBorder
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 1.1 / scale,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(WorldMapPainter old) =>
      old.data != data || old.ink != ink || old.highlight != highlight;
}

class MapMarkerPainter extends CustomPainter {
  MapMarkerPainter({
    required Listenable repaint,
    required this.pulse,
    required this.cameraOf,
    required this.point,
    required this.ink,
    required this.device,
  }) : super(repaint: repaint);

  final Animation<double> pulse;
  final MapCamera Function() cameraOf;
  final Offset point;
  final MapInk ink;
  final bool device;

  @override
  void paint(Canvas canvas, Size size) {
    final p = _project(point, cameraOf(), size);
    final t = pulse.value;
    // Soft pulse: one ring breathing outward and fading.
    final r = 7 + 22 * Curves.easeOut.transform(t);
    canvas.drawCircle(
      p,
      r,
      Paint()..color = ink.pulse.withValues(alpha: 0.28 * (1 - t)),
    );
    canvas.drawCircle(
      p,
      12,
      Paint()
        ..color = ink.marker.withValues(alpha: 0.22)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawCircle(p, 6.5, Paint()..color = ink.markerRing);
    canvas.drawCircle(
      p,
      device ? 3.6 : 4.6,
      Paint()..color = ink.marker,
    );
    if (device) {
      canvas.drawCircle(
        p,
        4.6,
        Paint()
          ..color = ink.marker
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(MapMarkerPainter old) =>
      old.point != point || old.ink != ink || old.device != device;
}
