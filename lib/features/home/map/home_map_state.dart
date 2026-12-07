/// Home Look 2 map — WHAT the map shows, as a pure function of the
/// connection lifecycle + the exit report + the device-location result.
/// No widgets, no I/O: every acceptance rule of spec §7 is unit-testable
/// here.
library;

import 'package:flutter/foundation.dart';

import '../../../connection/connection_state.dart';
import '../../../connection/exit_location.dart';
import '../../../l10n/app_strings.dart';
import 'location_provider.dart';

enum HomeMapKind {
  /// A real exit point (data-centre level) — pin + pulse.
  exitPoint,

  /// Country-level exit only — a country highlight, NO pin.
  exitCountry,

  /// The device's approximate location (disconnected only).
  device,

  /// Waiting (connecting / locating) — neutral map, no marker.
  loading,

  /// Nothing honest to show — neutral map + message.
  unavailable,
}

enum HomeMapMessage {
  exitEdge,
  exitCountryApprox,
  yourLocation,
  locating,
  connecting,
  reconnecting,
  unavailable,
  exitUnknown,
  permissionNeeded,
  permissionDenied,
  servicesOff,
}

/// The device side of the map (owned by the controller).
enum DeviceLocationStatus {
  idle,
  locating,
  located,
  permissionNeeded,
  permissionDenied,
  servicesOff,
  unavailable,
  disabledBySetting,
}

@immutable
class DeviceLocationState {
  const DeviceLocationState(this.status, [this.fix]);
  const DeviceLocationState.idle() : status = DeviceLocationStatus.idle, fix = null;
  final DeviceLocationStatus status;
  final DeviceFix? fix;

  static DeviceLocationStatus fromAccess(LocationAccess a) => switch (a) {
    LocationAccess.granted => DeviceLocationStatus.locating,
    LocationAccess.denied => DeviceLocationStatus.permissionNeeded,
    LocationAccess.deniedForever => DeviceLocationStatus.permissionDenied,
    LocationAccess.servicesDisabled => DeviceLocationStatus.servicesOff,
    LocationAccess.unsupported => DeviceLocationStatus.unavailable,
  };

  @override
  bool operator ==(Object other) =>
      other is DeviceLocationState && other.status == status && other.fix == fix;

  @override
  int get hashCode => Object.hash(status, fix);
}

@immutable
class HomeMapState {
  const HomeMapState({
    required this.kind,
    required this.message,
    this.lat,
    this.lng,
    this.countryCode,
    this.transitional = false,
    this.canRequestPermission = false,
  });

  const HomeMapState.loading(HomeMapMessage m)
    : this(kind: HomeMapKind.loading, message: m);

  const HomeMapState.unavailable(
    HomeMapMessage m, {
    bool canRequestPermission = false,
  }) : this(
         kind: HomeMapKind.unavailable,
         message: m,
         canRequestPermission: canRequestPermission,
       );

  final HomeMapKind kind;
  final HomeMapMessage message;

  /// The camera target (null ⇒ the neutral world view).
  final double? lat;
  final double? lng;

  /// The country to highlight (lowercase ISO alpha-2).
  final String? countryCode;

  /// True while reconnecting: the LAST exit, shown dimmed — not current.
  final bool transitional;

  /// The map may offer its explained «Allow» action.
  final bool canRequestPermission;

  bool get hasPoint =>
      (kind == HomeMapKind.exitPoint || kind == HomeMapKind.device) &&
      lat != null &&
      lng != null;

  bool get isExit =>
      kind == HomeMapKind.exitPoint || kind == HomeMapKind.exitCountry;

  HomeMapState asTransitional() => HomeMapState(
    kind: kind,
    message: HomeMapMessage.reconnecting,
    lat: lat,
    lng: lng,
    countryCode: countryCode,
    transitional: true,
  );

  /// The caption, localized. The bundled IRANYekanX has no U+00B7 (·),
  /// so the separator is drawn with its own bullet (U+2022) instead of a
  /// fallback-font glyph.
  String label(AppStrings s) => _label(s).replaceAll('·', '•');

  String _label(AppStrings s) => switch (message) {
    HomeMapMessage.exitEdge => s.mapExitEdge,
    HomeMapMessage.exitCountryApprox => s.mapExitApprox,
    HomeMapMessage.yourLocation => s.mapYourLocation,
    HomeMapMessage.locating => s.mapLocating,
    HomeMapMessage.connecting => s.mapConnecting,
    HomeMapMessage.reconnecting => s.mapReconnecting,
    HomeMapMessage.unavailable => s.mapUnavailable,
    HomeMapMessage.exitUnknown => s.mapExitUnknown,
    HomeMapMessage.permissionNeeded => s.mapPermissionNeeded,
    HomeMapMessage.permissionDenied => s.mapPermissionDenied,
    HomeMapMessage.servicesOff => s.mapServicesOff,
  };

  @override
  bool operator ==(Object other) =>
      other is HomeMapState &&
      other.kind == kind &&
      other.message == message &&
      other.lat == lat &&
      other.lng == lng &&
      other.countryCode == countryCode &&
      other.transitional == transitional &&
      other.canRequestPermission == canRequestPermission;

  @override
  int get hashCode => Object.hash(
    kind,
    message,
    lat,
    lng,
    countryCode,
    transitional,
    canRequestPermission,
  );

  @override
  String toString() =>
      'HomeMapState(${kind.name}, ${message.name}, $lat, $lng, $countryCode'
      '${transitional ? ', transitional' : ''})';
}

/// The EXIT view of a live session, or null when nothing honest exists.
///
///  * a data-centre point is used only when it agrees with the session's
///    reported exit country (when one is known) — a mismatch falls back
///    to country level;
///  * country-level: highlight only ([countryKnown] says the bundled map
///    can draw it), labelled approximate — never a pin.
HomeMapState exitView({
  required ExitLocation? exit,
  required String? exitCountry,
  required bool Function(String iso2) countryKnown,
}) {
  final country = exitCountry?.toLowerCase();
  if (exit != null &&
      exit.precision == ExitLocationPrecision.dataCenter &&
      (country == null || exit.countryCode == country)) {
    return HomeMapState(
      kind: HomeMapKind.exitPoint,
      message: HomeMapMessage.exitEdge,
      lat: exit.lat,
      lng: exit.lng,
      countryCode: exit.countryCode,
    );
  }
  if (country != null && countryKnown(country)) {
    return HomeMapState(
      kind: HomeMapKind.exitCountry,
      message: HomeMapMessage.exitCountryApprox,
      countryCode: country,
    );
  }
  return const HomeMapState.unavailable(HomeMapMessage.exitUnknown);
}

/// The device view while disconnected.
HomeMapState deviceView(DeviceLocationState d) => switch (d.status) {
  DeviceLocationStatus.located when d.fix != null => HomeMapState(
    kind: HomeMapKind.device,
    message: HomeMapMessage.yourLocation,
    lat: d.fix!.lat,
    lng: d.fix!.lng,
  ),
  DeviceLocationStatus.idle ||
  DeviceLocationStatus.locating => const HomeMapState.loading(
    HomeMapMessage.locating,
  ),
  DeviceLocationStatus.permissionNeeded => const HomeMapState.unavailable(
    HomeMapMessage.permissionNeeded,
    canRequestPermission: true,
  ),
  DeviceLocationStatus.permissionDenied => const HomeMapState.unavailable(
    HomeMapMessage.permissionDenied,
  ),
  DeviceLocationStatus.servicesOff => const HomeMapState.unavailable(
    HomeMapMessage.servicesOff,
  ),
  _ => const HomeMapState.unavailable(HomeMapMessage.unavailable),
};

/// The whole rule table (spec §7 «Transitions»).
HomeMapState resolveHomeMapState({
  required VpnState state,
  required ExitLocation? exit,
  required String? exitCountry,
  required DeviceLocationState device,
  required HomeMapState? lastExit,
  required bool Function(String iso2) countryKnown,
}) {
  switch (state) {
    case VpnState.connected:
      return exitView(
        exit: exit,
        exitCountry: exitCountry,
        countryKnown: countryKnown,
      );
    case VpnState.reconnecting:
      // The LAST valid exit, marked transitional — never the device.
      if (lastExit != null && lastExit.isExit) return lastExit.asTransitional();
      return const HomeMapState.loading(HomeMapMessage.reconnecting);
    case VpnState.starting:
    case VpnState.waitingForPermissions:
    case VpnState.connecting:
    case VpnState.disconnecting:
      return const HomeMapState.loading(HomeMapMessage.connecting);
    case VpnState.disconnected:
    case VpnState.failed:
      return deviceView(device);
  }
}
