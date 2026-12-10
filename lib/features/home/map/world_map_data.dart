/// Home Look 2 map — the bundled OFFLINE world outline (Natural Earth
/// 1:50m admin-0 countries, public domain; built by
/// scripts/map/build_map_assets.py into `assets/map/world_50m.bin`).
///
/// No tile server, no API key, no network: the outlines are parsed once
/// per process, projected once into Web-Mercator "world units" and cached
/// as [Path]s, so a repaint is a canvas transform + a handful of
/// `drawPath` calls.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Path, Rect;

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// The asset the build script writes.
const String kWorldMapAsset = 'assets/map/world_50m.bin';

/// Web-Mercator world size in "world units" (x, y ∈ [0, kWorldSize]).
const double kWorldSize = 1024;

/// Web-Mercator projection of (lat, lng) into world units.
Offset mercator(double lat, double lng) {
  final clamped = lat.clamp(-85.0, 85.0);
  final x = (lng + 180) / 360 * kWorldSize;
  final r = clamped * math.pi / 180;
  final y =
      (1 - math.log(math.tan(math.pi / 4 + r / 2)) / math.pi) / 2 * kWorldSize;
  return Offset(x, y);
}

class MapCountry {
  MapCountry(this.iso2, this.labelLat, this.labelLng, this.rings);

  /// ISO-3166 alpha-2, lowercase (`--` when Natural Earth has none).
  final String iso2;
  final double labelLat;
  final double labelLng;

  /// Rings as interleaved (lng, lat) pairs, degrees.
  final List<Float32List> rings;

  Path? _path;
  Rect? _bounds;
  Rect? _mainBounds;

  /// All rings, projected (world units). Built once, cached.
  Path get path => _path ??= _buildPath();

  /// Bounds of [path] (world units).
  Rect get bounds => _bounds ??= path.getBounds();

  /// Bounds of the LARGEST ring (world units) — the camera frame for a
  /// country-level view (keeps e.g. Alaska or overseas islands from
  /// zooming the map out to the whole planet).
  Rect get mainBounds => _mainBounds ??= _buildMainBounds();

  Path _buildPath() {
    final p = Path();
    for (final r in rings) {
      for (var i = 0; i < r.length; i += 2) {
        final o = mercator(r[i + 1], r[i]);
        if (i == 0) {
          p.moveTo(o.dx, o.dy);
        } else {
          p.lineTo(o.dx, o.dy);
        }
      }
      p.close();
    }
    return p;
  }

  Rect _buildMainBounds() {
    Float32List? best;
    for (final r in rings) {
      if (best == null || r.length > best.length) best = r;
    }
    if (best == null) return bounds;
    var l = double.infinity, t = double.infinity;
    var rt = -double.infinity, b = -double.infinity;
    for (var i = 0; i < best.length; i += 2) {
      final o = mercator(best[i + 1], best[i]);
      l = math.min(l, o.dx);
      rt = math.max(rt, o.dx);
      t = math.min(t, o.dy);
      b = math.max(b, o.dy);
    }
    return Rect.fromLTRB(l, t, rt, b);
  }
}

class WorldMapData {
  WorldMapData(this.countries)
    : _byIso = {
        for (final c in countries)
          if (c.iso2 != '--') c.iso2: c,
      };

  final List<MapCountry> countries;
  final Map<String, MapCountry> _byIso;

  MapCountry? country(String? iso2) =>
      iso2 == null ? null : _byIso[iso2.toLowerCase()];

  /// Parses the "AEM1" binary (see the build script for the format).
  /// Throws [FormatException] on a corrupt asset.
  static WorldMapData parse(ByteData data) {
    if (data.lengthInBytes < 6 ||
        data.getUint8(0) != 0x41 || // A
        data.getUint8(1) != 0x45 || // E
        data.getUint8(2) != 0x4D || // M
        data.getUint8(3) != 0x31) {
      // 1
      throw const FormatException('not an AEM1 world map');
    }
    var o = 4;
    int u16() {
      final v = data.getUint16(o, Endian.little);
      o += 2;
      return v;
    }

    int i16() {
      final v = data.getInt16(o, Endian.little);
      o += 2;
      return v;
    }

    final count = u16();
    final out = <MapCountry>[];
    for (var c = 0; c < count; c++) {
      final iso = String.fromCharCodes([data.getUint8(o), data.getUint8(o + 1)])
          .toLowerCase();
      o += 2;
      final lx = i16() / 100;
      final ly = i16() / 100;
      final ringCount = u16();
      final rings = <Float32List>[];
      for (var r = 0; r < ringCount; r++) {
        final n = u16();
        final pts = Float32List(n * 2);
        for (var i = 0; i < n * 2; i++) {
          pts[i] = i16() / 100;
        }
        rings.add(pts);
      }
      out.add(MapCountry(iso, ly, lx, rings));
    }
    return WorldMapData(out);
  }

  static Future<WorldMapData>? _cached;

  /// Loads + parses the bundled asset once per process.
  static Future<WorldMapData> load([AssetBundle? bundle]) =>
      _cached ??= (bundle ?? rootBundle)
          .load(kWorldMapAsset)
          .then(parse);
}
