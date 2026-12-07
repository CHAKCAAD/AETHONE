/// Home Look 2 — the minimalist live-location map in the upper half of
/// the background.
///
/// Drawn on-device from the bundled Natural Earth outlines (no tiles, no
/// key, no network): accent-tinted land at very low contrast, hairline
/// borders, a faint graticule, ONE marker with a soft pulse, a fade into
/// the screen background at the bottom edge and one understated caption.
/// The layer never takes touches except its own small «Allow» action,
/// and it sits BELOW the home column in z-order, so it can never cover
/// the connect button.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/app_theme.dart';
import '../../../core/motion.dart';
import '../../../l10n/app_strings.dart';
import 'home_map_controller.dart';
import 'home_map_state.dart';
import 'world_map_data.dart';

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

/// The map's explained permission flow: the rationale dialog first; the
/// OS prompt only after the user taps «Allow» in it.
Future<void> askHomeMapPermission(
  BuildContext context,
  HomeMapController controller,
) async {
  final strings = AppStrings.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(strings.mapRationaleTitle),
      content: Text(strings.mapRationaleBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(strings.mapNotNow),
        ),
        FilledButton(
          key: const ValueKey('map-allow-confirm'),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(strings.mapAllow),
        ),
      ],
    ),
  );
  if (ok == true) await controller.requestPermission();
}

class HomeMapLayer extends StatefulWidget {
  const HomeMapLayer({
    super.key,
    required this.controller,
    required this.height,
  });

  final HomeMapController controller;

  /// The band the map occupies from the top of the screen.
  final double height;

  /// Where the target sits inside the band (fractions of width/height).
  static const Offset anchor = Offset(0.5, 0.245);

  @override
  State<HomeMapLayer> createState() => _HomeMapLayerState();
}

class _HomeMapLayerState extends State<HomeMapLayer>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _cam = AnimationController(vsync: this);
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  MapCamera _from = kNeutralCamera;
  MapCamera _to = kNeutralCamera;
  MotionStyle _style = MotionStyle.standard;

  MapCamera get _camera =>
      MapCamera.lerp(_from, _to, Curves.easeInOutCubic.transform(_cam.value));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.controller.onResumed();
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
          : (1100 * _style.durationMultiplier).round();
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

  void _syncPulse() {
    final s = widget.controller.state;
    final want = s.hasPoint && !s.transitional && _style != MotionStyle.off;
    if (want && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!want && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0.35; // a calm, static halo
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onMap);
    _cam.dispose();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
              label: st.label(strings),
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (r) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x33000000),
                    Color(0xFF000000),
                    Color(0xFF000000),
                    Color(0x00000000),
                  ],
                  stops: [0.0, 0.22, 0.58, 1.0],
                ).createShader(r),
                child: AnimatedOpacity(
                  duration: Duration(
                    milliseconds: _style == MotionStyle.off ? 0 : 450,
                  ),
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
                            cameraOf: () => _camera,
                            ink: colors,
                            highlight: st.countryCode,
                          ),
                        ),
                      ),
                      if (st.hasPoint)
                        CustomPaint(
                          key: const ValueKey('home-map-marker'),
                          painter: MapMarkerPainter(
                            repaint: Listenable.merge([_cam, _pulse]),
                            pulse: _pulse,
                            cameraOf: () => _camera,
                            point: mercator(st.lat!, st.lng!),
                            ink: colors,
                            device: st.kind == HomeMapKind.device,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The map's caption: one understated line + the optional «Allow»
/// action. Placed by the home screen where it can never meet the button.
class HomeMapCaption extends StatelessWidget {
  const HomeMapCaption({super.key, required this.controller, this.onAllow});

  final HomeMapController controller;
  final VoidCallback? onAllow;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final pal = AethThemeSync.palette;
    final light = AethThemeSync.light;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final st = controller.state;
        final style = MotionScope.of(context);
        final dot = switch (st.kind) {
          HomeMapKind.exitPoint || HomeMapKind.exitCountry => pal.accent,
          HomeMapKind.device => pal.accentLight,
          _ => pal.textSecondary.withValues(alpha: 0.6),
        };
        final text = Row(
          key: ValueKey(st.message),
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: st.transitional ? dot.withValues(alpha: 0.5) : dot,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                st.label(strings),
                key: const ValueKey('home-map-caption'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'IRANYekanX',
                  fontSize: 11,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                  color: pal.textSecondary.withValues(alpha: 0.9),
                ),
              ),
            ),
            if (st.canRequestPermission && onAllow != null) ...[
              const SizedBox(width: 8),
              Semantics(
                button: true,
                child: InkWell(
                  key: const ValueKey('home-map-allow'),
                  borderRadius: BorderRadius.circular(20),
                  onTap: onAllow,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 28),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: pal.accent.withValues(alpha: light ? 0.12 : 0.22),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: pal.accent.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      strings.mapAllow,
                      style: TextStyle(
                        fontFamily: 'IRANYekanX',
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: light ? pal.accentDeep : pal.accentLight,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
        return AnimatedSwitcher(
          duration: Duration(milliseconds: style == MotionStyle.off ? 0 : 260),
          child: Container(
            key: ValueKey((st.message, st.canRequestPermission)),
            padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 4, 4),
            decoration: BoxDecoration(
              color: pal.bgScreen.withValues(alpha: light ? 0.72 : 0.6),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: pal.accentBorder.withValues(alpha: 0.5)),
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                end: st.canRequestPermission ? 0 : 6,
              ),
              child: text,
            ),
          ),
        );
      },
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
