/// Home Look 2 map — the DISCONNECTED-state location seam: an APPROXIMATE
/// position derived from the user's PUBLIC IP address (never GPS, never a
/// device sensor, never an Android location permission).
///
/// Contract (owner round 25):
///  * one HTTPS lookup per entry into the disconnected state, and only
///    while the tunnel is DOWN (the controller enforces it) — so the
///    request leaves through the normal network, outside the tunnel;
///  * a hard timeout, every failure resolves to `null` (the map falls back
///    to its neutral view) and nothing ever blocks the UI or the engine;
///  * the result is rounded to 0.1° (~11 km) on arrival, kept in memory
///    only, never persisted or logged, and always presented as
///    APPROXIMATE (IP-based) — IP geolocation is city-level at best;
///  * the service is GeoJS (`https://get.geojs.io`, keyless, HTTPS only;
///    data from MaxMind GeoLite2) — terms recorded in
///    THIRD_PARTY_NOTICES.md and docs/HOME_MAP_IP_LOCATION.md.
///
/// Tests inject a fake [IpLocationProvider]; nothing here is called by
/// the test suite against the real network.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

@immutable
class IpGeoFix {
  /// Rounds to 0.1° on construction — no more precision ever exists here.
  IpGeoFix(double lat, double lng, {String? countryCode, this.city})
    : lat = (lat * 10).roundToDouble() / 10,
      lng = (lng * 10).roundToDouble() / 10,
      countryCode = countryCode?.toLowerCase();

  final double lat;
  final double lng;

  /// Lowercase ISO alpha-2, when the service reported one.
  final String? countryCode;
  final String? city;

  static bool isValid(double lat, double lng) =>
      lat.isFinite &&
      lng.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180 &&
      !(lat == 0 && lng == 0);

  @override
  bool operator ==(Object other) =>
      other is IpGeoFix &&
      other.lat == lat &&
      other.lng == lng &&
      other.countryCode == countryCode;

  @override
  int get hashCode => Object.hash(lat, lng, countryCode);

  @override
  String toString() => 'IpGeoFix($lat, $lng, $countryCode)';
}

/// The seam. Implementations must never throw: `null` means "no honest
/// location right now".
abstract class IpLocationProvider {
  const IpLocationProvider();

  /// One approximate, IP-based position, or null.
  Future<IpGeoFix?> lookup();

  /// Abandons an in-flight [lookup] (the tunnel is coming up). Optional.
  void cancel() {}
}

/// The production provider over GeoJS (`get.geojs.io/v1/ip/geo.json`).
class GeoJsIpLocationProvider extends IpLocationProvider {
  const GeoJsIpLocationProvider({
    this.endpoint = defaultEndpoint,
    this.timeout = const Duration(seconds: 6),
  });

  static const String defaultEndpoint = 'https://get.geojs.io/v1/ip/geo.json';

  /// The response is ~0.5 KB; anything bigger is not what we asked for.
  static const int _maxBody = 16 * 1024;

  final String endpoint;
  final Duration timeout;

  static HttpClient? _inFlight;

  @override
  Future<IpGeoFix?> lookup() async {
    if (kIsWeb) return null;
    final uri = Uri.tryParse(endpoint);
    if (uri == null || uri.scheme != 'https') return null; // HTTPS only
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 1)
      ..userAgent = 'AETHONE';
    _inFlight = client;
    try {
      return await _fetch(client, uri).timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      if (identical(_inFlight, client)) _inFlight = null;
      client.close(force: true);
    }
  }

  Future<IpGeoFix?> _fetch(HttpClient client, Uri uri) async {
    final req = await client.getUrl(uri);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final res = await req.close();
    if (res.statusCode != HttpStatus.ok) {
      await res.drain<void>();
      return null;
    }
    final bytes = <int>[];
    await for (final chunk in res) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBody) return null;
    }
    return parse(utf8.decode(bytes, allowMalformed: true));
  }

  @override
  void cancel() {
    _inFlight?.close(force: true);
    _inFlight = null;
  }

  /// GeoJS → [IpGeoFix]. `latitude`/`longitude` arrive as STRINGS
  /// ("historic reasons", per the GeoJS docs); numbers are accepted too.
  @visibleForTesting
  static IpGeoFix? parse(String body) {
    try {
      final m = jsonDecode(body);
      if (m is! Map) return null;
      double? num_(Object? v) => switch (v) {
        num n => n.toDouble(),
        String s => double.tryParse(s.trim()),
        _ => null,
      };
      final lat = num_(m['latitude']);
      final lng = num_(m['longitude']);
      if (lat == null || lng == null || !IpGeoFix.isValid(lat, lng)) {
        return null;
      }
      final cc = m['country_code'];
      final city = m['city'];
      return IpGeoFix(
        lat,
        lng,
        countryCode: cc is String && cc.length == 2 ? cc : null,
        city: city is String && city.isNotEmpty ? city : null,
      );
    } catch (_) {
      return null;
    }
  }
}
