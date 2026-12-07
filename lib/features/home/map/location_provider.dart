/// Home Look 2 map — the DEVICE location seam.
///
/// Privacy contract (spec §7):
///  * foreground only, APPROXIMATE only (Android `ACCESS_COARSE_LOCATION`;
///    no fine, no background permission is ever declared or requested);
///  * the permission is requested only after the user taps the map's own
///    explained «Allow» action — never at launch;
///  * one read per disconnected state entry (no polling, no listener);
///  * the fix is rounded to 0.01° (~1 km) the moment it arrives, lives in
///    memory only, is never persisted, logged or sent anywhere.
///
/// Tests inject a fake [LocationProvider]; nothing here touches real GPS.
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum LocationAccess {
  /// Coarse location permission granted and services on.
  granted,

  /// Not granted yet (askable).
  denied,

  /// Denied with "don't ask again" — only the system settings can change it.
  deniedForever,

  /// The OS location services are switched off.
  servicesDisabled,

  /// No location support on this platform/build.
  unsupported,
}

@immutable
class DeviceFix {
  /// Rounds to 0.01° on construction — no more precision ever exists here.
  DeviceFix(double lat, double lng)
    : lat = (lat * 100).roundToDouble() / 100,
      lng = (lng * 100).roundToDouble() / 100;

  final double lat;
  final double lng;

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
      other is DeviceFix && other.lat == lat && other.lng == lng;

  @override
  int get hashCode => Object.hash(lat, lng);
}

abstract class LocationProvider {
  /// Current access WITHOUT prompting.
  Future<LocationAccess> check();

  /// Shows the OS permission prompt (coarse, foreground) and returns the
  /// resulting access.
  Future<LocationAccess> request();

  /// One approximate fix, or null when none is available in time.
  Future<DeviceFix?> currentApproximate();
}

/// The Android implementation over the host app's own `aethone/location`
/// MethodChannel (MainActivity — LocationManager, no Play Services, no
/// plugin). Every other platform reports [LocationAccess.unsupported].
class PlatformLocationProvider implements LocationProvider {
  const PlatformLocationProvider();

  static const MethodChannel _channel = MethodChannel('aethone/location');

  bool get _supported => !kIsWeb && Platform.isAndroid;

  static LocationAccess _parse(Object? v) => switch (v) {
    'granted' => LocationAccess.granted,
    'denied' => LocationAccess.denied,
    'deniedForever' => LocationAccess.deniedForever,
    'servicesDisabled' => LocationAccess.servicesDisabled,
    _ => LocationAccess.unsupported,
  };

  Future<LocationAccess> _call(String method) async {
    if (!_supported) return LocationAccess.unsupported;
    try {
      return _parse(await _channel.invokeMethod<String>(method));
    } on MissingPluginException {
      return LocationAccess.unsupported;
    } on PlatformException {
      return LocationAccess.unsupported;
    }
  }

  @override
  Future<LocationAccess> check() => _call('check');

  @override
  Future<LocationAccess> request() => _call('request');

  @override
  Future<DeviceFix?> currentApproximate() async {
    if (!_supported) return null;
    try {
      final m = await _channel
          .invokeMapMethod<String, Object?>('current')
          .timeout(const Duration(seconds: 12));
      final lat = (m?['lat'] as num?)?.toDouble();
      final lng = (m?['lng'] as num?)?.toDouble();
      if (lat == null || lng == null || !DeviceFix.isValid(lat, lng)) {
        return null;
      }
      return DeviceFix(lat, lng);
    } catch (_) {
      return null;
    }
  }
}
