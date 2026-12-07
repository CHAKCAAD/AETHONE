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
import 'location_provider.dart';
import 'world_map_data.dart';

class HomeMapController extends ChangeNotifier {
  HomeMapController({
    required this.store,
    required this.provider,
    WorldMapData? data,
    Future<WorldMapData> Function()? loadData,
  }) {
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
  final LocationProvider provider;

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

  /// How many device reads were started (tests assert "once per edge").
  int deviceReads = 0;

  bool _isRest(VpnState s) =>
      s == VpnState.disconnected || s == VpnState.failed;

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
    if (restNow && (!restBefore || settingChanged)) {
      unawaited(_resolveDevice());
    } else if (!restNow) {
      _deviceGen++; // drop any in-flight read
    }
    _recompute();
  }

  Future<void> _resolveDevice({bool prompt = false}) async {
    final gen = ++_deviceGen;
    if (!store.homeMapDeviceLocation) {
      _setDevice(
        const DeviceLocationState(DeviceLocationStatus.disabledBySetting),
      );
      return;
    }
    _setDevice(const DeviceLocationState(DeviceLocationStatus.locating));
    final access = prompt ? await provider.request() : await provider.check();
    if (gen != _deviceGen || _disposed) return;
    if (access != LocationAccess.granted) {
      _setDevice(DeviceLocationState(DeviceLocationState.fromAccess(access)));
      return;
    }
    deviceReads++;
    final fix = await provider.currentApproximate();
    if (gen != _deviceGen || _disposed) return;
    _setDevice(
      fix == null
          ? const DeviceLocationState(DeviceLocationStatus.unavailable)
          : DeviceLocationState(DeviceLocationStatus.located, fix),
    );
  }

  /// The map's explained «Allow» action (after the rationale dialog).
  Future<void> requestPermission() => _resolveDevice(prompt: true);

  /// Re-check after the app returns to the foreground (the user may have
  /// changed the permission / services in system settings). Only acts
  /// while the device view is blocked.
  void onResumed() {
    if (!_isRest(store.state)) return;
    final st = _device.status;
    if (st == DeviceLocationStatus.permissionNeeded ||
        st == DeviceLocationStatus.permissionDenied ||
        st == DeviceLocationStatus.servicesOff) {
      unawaited(_resolveDevice());
    }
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
    store.removeListener(_onStore);
    super.dispose();
  }
}
