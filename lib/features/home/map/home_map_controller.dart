/// Home Look 2 map — the controller between the connection store and the
/// map layer. Isolated from connection logic: it only LISTENS to the
/// store; it never calls into the engine. Work happens per STATE CHANGE
/// (a lifecycle edge, a new exit report, the setting) — never per
/// rebuild, never on a timer.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../connection/connection_state.dart';
import '../../../connection/connection_store.dart';
import 'home_map_state.dart';
import 'ip_location_provider.dart';
import 'world_map_data.dart';

class HomeMapController extends ChangeNotifier {
  HomeMapController({
    required this.store,
    required this.provider,
    WorldMapData? data,
    Future<WorldMapData> Function()? loadData,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _data = data;
    if (_data == null) {
      unawaited(
        (loadData ?? WorldMapData.load)().then((d) {
          if (_disposed) return;
          _data = d;
          _recompute(force: true);
        }, onError: (_) {}),
      );
    }
    store.addListener(_onStore);
    _onStore();
  }

  final ConnectionStore store;
  final IpLocationProvider provider;
  final DateTime Function() _clock;

  /// How long a successful IP lookup is reused across disconnected
  /// entries (the public IP rarely changes within it).
  static const Duration cacheTtl = Duration(minutes: 30);

  IpGeoFix? _cached;
  DateTime? _cachedAt;

  WorldMapData? _data;
  WorldMapData? get data => _data;

  DeviceLocationState _device = const DeviceLocationState.idle();
  DeviceLocationState get device => _device;

  HomeMapState? _lastExit;
  HomeMapState _state = const HomeMapState.loading(HomeMapMessage.connecting);
  HomeMapState get state => _state;

  Object? _key;
  bool _disposed = false;
  int _deviceGen = 0;

  /// How many network lookups were started (tests assert "at most once
  /// per disconnected entry" and "never while the tunnel is up").
  int deviceReads = 0;

  bool _isRest(VpnState s) =>
      s == VpnState.disconnected || s == VpnState.failed;

  /// Only a plain DISCONNECTED state guarantees no tunnel is up, so only
  /// it may touch the network (the request then leaves OUTSIDE the
  /// tunnel). `failed` reuses the cache and never looks up.
  bool _mayLookUp(VpnState s) => s == VpnState.disconnected;

  void _onStore() {
    final s = store.state;
    final key = (
      s,
      store.exitLocation,
      store.exitCountryCode,
      store.homeMapDeviceLocation,
    );
    if (key == _key) return; // unrelated store change (bytes, ping, …)
    final prev = _key as (VpnState, Object?, Object?, bool)?;
    _key = key;
    final restNow = _isRest(s);
    final restBefore = prev != null && _isRest(prev.$1);
    final settingChanged =
        prev != null && prev.$4 != store.homeMapDeviceLocation;
    final lookupNow = _mayLookUp(s);
    final lookupBefore = prev != null && _mayLookUp(prev.$1);
    if (restNow && (!restBefore || settingChanged || lookupNow != lookupBefore)) {
      unawaited(_resolveDevice());
    } else if (!restNow) {
      _deviceGen++; // drop any in-flight lookup …
      provider.cancel(); // … and abort it: the tunnel is coming up
    }
    _recompute();
  }

  bool get _cacheFresh =>
      _cached != null &&
      _cachedAt != null &&
      _clock().difference(_cachedAt!) < cacheTtl;

  Future<void> _resolveDevice() async {
    final gen = ++_deviceGen;
    if (!store.homeMapDeviceLocation) {
      _setDevice(
        const DeviceLocationState(DeviceLocationStatus.disabledBySetting),
      );
      return;
    }
    if (_cacheFresh) {
      _setDevice(DeviceLocationState(DeviceLocationStatus.located, _cached));
      return;
    }
    if (!_mayLookUp(store.state)) {
      _setDevice(const DeviceLocationState(DeviceLocationStatus.unavailable));
      return;
    }
    _setDevice(const DeviceLocationState(DeviceLocationStatus.locating));
    deviceReads++;
    IpGeoFix? fix;
    try {
      fix = await provider.lookup();
    } catch (_) {
      fix = null; // a provider must not throw — but never let it escape
    }
    if (gen != _deviceGen || _disposed) return;
    if (fix != null) {
      _cached = fix;
      _cachedAt = _clock();
    }
    _setDevice(
      fix == null
          ? const DeviceLocationState(DeviceLocationStatus.unavailable)
          : DeviceLocationState(DeviceLocationStatus.located, fix),
    );
  }

  void _setDevice(DeviceLocationState d) {
    if (_disposed || d == _device) return;
    _device = d;
    _recompute();
  }

  void _recompute({bool force = false}) {
    if (_disposed) return;
    final s = store.state;
    if (s == VpnState.disconnected ||
        s == VpnState.connecting ||
        s == VpnState.starting) {
      _lastExit = null;
    }
    final data = _data;
    final next = resolveHomeMapState(
      state: s,
      exit: store.exitLocation,
      exitCountry: store.exitCountryCode,
      device: _device,
      lastExit: _lastExit,
      countryKnown: (iso) => data?.country(iso) != null,
    );
    if (s == VpnState.connected && next.isExit) _lastExit = next;
    if (!force && next == _state) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    provider.cancel();
    store.removeListener(_onStore);
    super.dispose();
  }
}
