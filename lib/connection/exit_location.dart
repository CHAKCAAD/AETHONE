/// Home Look 2 map — the typed EXIT LOCATION of the live session.
///
/// Honesty rules (spec §7):
///  * coordinates only ever come from a REAL, named source — today the
///    Cloudflare data centre (`colo=` IATA code) that answered the
///    connection probe THROUGH the tunnel, looked up in Cloudflare's own
///    public data-centre list ([kCloudflareColos]). That is the data
///    centre nearest the exit, so it is labelled "exit point ·
///    approximate", never "the server";
///  * a country code alone is NOT coordinates: it is carried as
///    [ExitLocationPrecision.country] and the map shows it as a country
///    highlight labelled approximate, never as a pin;
///  * nothing here is persisted, and the user's device position is never
///    an [ExitLocation].
library;

import 'cf_colos.dart';

/// Where the coordinates came from.
enum ExitLocationSource {
  /// The Cloudflare data centre (`colo=`) that served the in-tunnel trace.
  cloudflareColo,
}

/// How precise the coordinates are.
enum ExitLocationPrecision {
  /// A data-centre / city level point (tens of km).
  dataCenter,

  /// Country level only — never drawn as a point.
  country,
}

class ExitLocation {
  const ExitLocation({
    required this.lat,
    required this.lng,
    required this.countryCode,
    required this.source,
    required this.precision,
    this.city,
    this.colo,
  });

  final double lat;
  final double lng;

  /// ISO-3166 alpha-2, lowercase.
  final String countryCode;
  final String? city;

  /// The IATA data-centre code when [source] is [ExitLocationSource.cloudflareColo].
  final String? colo;
  final ExitLocationSource source;
  final ExitLocationPrecision precision;

  /// Looks a Cloudflare `colo=` code up in the bundled public data-centre
  /// list. Unknown / malformed codes give null — never a guess.
  static ExitLocation? fromCloudflareColo(String? colo) {
    if (colo == null) return null;
    final code = colo.trim().toUpperCase();
    if (code.length != 3) return null;
    final row = kCloudflareColos[code];
    if (row == null) return null;
    final (lat, lng, cc, city) = row;
    return ExitLocation(
      lat: lat,
      lng: lng,
      countryCode: cc,
      city: city.isEmpty ? null : city,
      colo: code,
      source: ExitLocationSource.cloudflareColo,
      precision: ExitLocationPrecision.dataCenter,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ExitLocation &&
      other.lat == lat &&
      other.lng == lng &&
      other.countryCode == countryCode &&
      other.city == city &&
      other.colo == colo &&
      other.source == source &&
      other.precision == precision;

  @override
  int get hashCode =>
      Object.hash(lat, lng, countryCode, city, colo, source, precision);

  @override
  String toString() =>
      'ExitLocation($colo $city/$countryCode $lat,$lng ${precision.name})';
}
