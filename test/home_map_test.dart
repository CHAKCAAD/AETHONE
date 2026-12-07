// Home Look 2 — minimalist live-location map (spec §7 / §11 «Map»).
// Every location source here is a FAKE: no GPS, no network.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/settings_persistence.dart';
import 'package:aethone/connection/tunnel_probe.dart';
import 'package:aethone/core/app_theme.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/features/home/map/home_map_controller.dart';
import 'package:aethone/features/home/map/home_map_layer.dart';
import 'package:aethone/features/home/map/home_map_state.dart';
import 'package:aethone/features/home/map/location_provider.dart';
import 'package:aethone/features/home/map/world_map_data.dart';
import 'package:aethone/features/home/widgets/glow_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ScriptedEngine extends EngineAdapter {
  final StreamController<EngineEvent> _c =
      StreamController<EngineEvent>.broadcast(sync: true);
  void emit(EngineEvent e) => _c.add(e);
  @override
  Stream<EngineEvent> get events => _c.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}

class FakeLocation implements LocationProvider {
  FakeLocation(this.access, {this.fix, this.afterRequest});
  LocationAccess access;
  DeviceFix? fix;
  LocationAccess? afterRequest;
  int checks = 0, requests = 0, reads = 0;
  @override
  Future<LocationAccess> check() async {
    checks++;
    return access;
  }

  @override
  Future<LocationAccess> request() async {
    requests++;
    if (afterRequest != null) access = afterRequest!;
    return access;
  }

  @override
  Future<DeviceFix?> currentApproximate() async {
    reads++;
    return fix;
  }
}

final WorldMapData world = WorldMapData.parse(
  ByteData.sublistView(File('design/map/world_50m.bin').readAsBytesSync()),
);

final ExitLocation fra = ExitLocation.fromCloudflareColo('FRA')!;
bool known(String iso) => world.country(iso) != null;
final DeviceFix tehran = DeviceFix(35.6892, 51.389);

HomeMapState resolve(
  VpnState s, {
  ExitLocation? exit,
  String? country,
  DeviceLocationState device = const DeviceLocationState.idle(),
  HomeMapState? last,
}) => resolveHomeMapState(
  state: s,
  exit: exit,
  exitCountry: country,
  device: device,
  lastExit: last,
  countryKnown: known,
);

Future<void> settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('exit location source (Cloudflare colo)', () {
    test('a known colo resolves to its published data-centre point', () {
      expect(fra.countryCode, 'de');
      expect(fra.city, 'Frankfurt-am-Main');
      expect(fra.lat, closeTo(50.03, 0.1));
      expect(fra.lng, closeTo(8.56, 0.1));
      expect(fra.precision, ExitLocationPrecision.dataCenter);
      expect(fra.source, ExitLocationSource.cloudflareColo);
    });

    test('unknown / malformed / missing colo ⇒ null, never a guess', () {
      expect(ExitLocation.fromCloudflareColo(null), isNull);
      expect(ExitLocation.fromCloudflareColo('ZZZ'), isNull);
      expect(ExitLocation.fromCloudflareColo('FRAN'), isNull);
      expect(ExitLocation.fromCloudflareColo(''), isNull);
      expect(ExitLocation.fromCloudflareColo(' fra ')?.colo, 'FRA');
    });

    test('the trace parser carries colo=', () {
      final r = TunnelProbe.parseBody(
        'fl=1\nip=1.2.3.4\ncolo=FRA\nloc=DE\nwarp=on\n',
        30,
      );
      expect(r.colo, 'FRA');
      final e = PlatformEngineAdapter.exitLocationEvent(r);
      expect(e?.location, fra);
    });

    test('colo in a DIFFERENT country than loc= ⇒ no point event', () {
      final r = TunnelProbe.parseBody('ip=1.2.3.4\ncolo=FRA\nloc=US\n', 30);
      expect(PlatformEngineAdapter.exitLocationEvent(r), isNull);
    });

    test('no colo ⇒ no event; pseudo-country (Tor) keeps the colo point', () {
      final none = TunnelProbe.parseBody('ip=1.2.3.4\nloc=DE\n', 30);
      expect(none.colo, isNull);
      expect(PlatformEngineAdapter.exitLocationEvent(none), isNull);
      final tor = TunnelProbe.parseBody('ip=1.2.3.4\ncolo=AMS\nloc=T1\n', 30);
      expect(PlatformEngineAdapter.exitLocationEvent(tor)?.location.colo, 'AMS');
    });
  });

  group('world map data (bundled Natural Earth outline)', () {
    test('parses with the countries the app needs', () {
      expect(world.countries.length, greaterThan(200));
      for (final iso in ['de', 'ir', 'us', 'ru', 'cn', 'tm', 'nl', 'fr']) {
        expect(world.country(iso), isNotNull, reason: iso);
      }
      expect(world.country('de')!.mainBounds.isEmpty, isFalse);
    });

    test('a corrupt asset throws FormatException (handled by the caller)', () {
      expect(
        () => WorldMapData.parse(ByteData.sublistView(Uint8List(8))),
        throwsFormatException,
      );
    });

    test('mercator is monotonic and centred', () {
      expect(mercator(0, 0), const Offset(kWorldSize / 2, kWorldSize / 2));
      expect(mercator(50, 8).dy, lessThan(mercator(10, 8).dy));
      expect(mercator(0, 10).dx, greaterThan(mercator(0, -10).dx));
    });
  });

  group('device fix privacy', () {
    test('rounded to 0.01° on arrival', () {
      expect(tehran.lat, 35.69);
      expect(tehran.lng, 51.39);
    });
    test('invalid fixes are rejected (NaN, out of range, null island)', () {
      expect(DeviceFix.isValid(double.nan, 1), isFalse);
      expect(DeviceFix.isValid(91, 1), isFalse);
      expect(DeviceFix.isValid(1, 181), isFalse);
      expect(DeviceFix.isValid(0, 0), isFalse);
      expect(DeviceFix.isValid(35.7, 51.4), isTrue);
    });
  });

  group('map state rules', () {
    test('connected + validated exit point ⇒ pin at the data centre', () {
      final s = resolve(VpnState.connected, exit: fra, country: 'de');
      expect(s.kind, HomeMapKind.exitPoint);
      expect(s.message, HomeMapMessage.exitEdge);
      expect((s.lat, s.lng), (fra.lat, fra.lng));
      expect(s.hasPoint, isTrue);
    });

    test('connected, exit point disagrees with the exit country ⇒ '
        'country level, NO coordinates', () {
      final s = resolve(VpnState.connected, exit: fra, country: 'nl');
      expect(s.kind, HomeMapKind.exitCountry);
      expect(s.countryCode, 'nl');
      expect(s.lat, isNull);
      expect(s.hasPoint, isFalse);
      expect(s.message, HomeMapMessage.exitCountryApprox);
    });

    test('connected, country only ⇒ approximate country highlight, never '
        'a fabricated pin', () {
      final s = resolve(VpnState.connected, country: 'de');
      expect(s.kind, HomeMapKind.exitCountry);
      expect(s.hasPoint, isFalse);
      expect(s.lat, isNull);
      expect(s.lng, isNull);
    });

    test('connected, nothing reported ⇒ honest «exit unknown»', () {
      final s = resolve(
        VpnState.connected,
        device: DeviceLocationState(DeviceLocationStatus.located, tehran),
      );
      expect(s.kind, HomeMapKind.unavailable);
      expect(s.message, HomeMapMessage.exitUnknown);
      expect(s.hasPoint, isFalse, reason: 'device is never the exit');
    });

    test('reconnecting keeps the LAST exit, marked transitional; never the '
        'device', () {
      final last = resolve(VpnState.connected, exit: fra, country: 'de');
      final s = resolve(
        VpnState.reconnecting,
        device: DeviceLocationState(DeviceLocationStatus.located, tehran),
        last: last,
      );
      expect(s.transitional, isTrue);
      expect((s.lat, s.lng), (fra.lat, fra.lng));
      expect(s.message, HomeMapMessage.reconnecting);
      final none = resolve(
        VpnState.reconnecting,
        device: DeviceLocationState(DeviceLocationStatus.located, tehran),
      );
      expect(none.kind, HomeMapKind.loading);
      expect(none.hasPoint, isFalse);
    });

    test('starting / permission / connecting / disconnecting ⇒ neutral', () {
      for (final st in [
        VpnState.starting,
        VpnState.waitingForPermissions,
        VpnState.connecting,
        VpnState.disconnecting,
      ]) {
        final s = resolve(
          st,
          exit: fra,
          device: DeviceLocationState(DeviceLocationStatus.located, tehran),
        );
        expect(s.kind, HomeMapKind.loading, reason: '$st');
        expect(s.hasPoint, isFalse, reason: '$st');
      }
    });

    test('disconnected ⇒ device location / its honest fallbacks', () {
      final ok = resolve(
        VpnState.disconnected,
        device: DeviceLocationState(DeviceLocationStatus.located, tehran),
      );
      expect(ok.kind, HomeMapKind.device);
      expect((ok.lat, ok.lng), (35.69, 51.39));
      expect(
        resolve(
          VpnState.disconnected,
          device: const DeviceLocationState(DeviceLocationStatus.permissionNeeded),
        ).canRequestPermission,
        isTrue,
      );
      final denied = resolve(
        VpnState.disconnected,
        device: const DeviceLocationState(DeviceLocationStatus.permissionDenied),
      );
      expect(denied.message, HomeMapMessage.permissionDenied);
      expect(denied.canRequestPermission, isFalse);
      expect(
        resolve(
          VpnState.disconnected,
          device: const DeviceLocationState(DeviceLocationStatus.servicesOff),
        ).message,
        HomeMapMessage.servicesOff,
      );
      for (final st in [
        DeviceLocationStatus.unavailable,
        DeviceLocationStatus.disabledBySetting,
      ]) {
        final s = resolve(
          VpnState.failed,
          device: DeviceLocationState(st),
        );
        expect(s.kind, HomeMapKind.unavailable);
        expect(s.hasPoint, isFalse);
      }
      // A stale exit never shows once disconnected.
      expect(
        resolve(VpnState.disconnected, exit: fra, country: 'de').isExit,
        isFalse,
      );
    });
  });

  group('store: exit location lifecycle', () {
    test('applied while live, kept through reconnecting, cleared on '
        'disconnect; late events dropped', () async {
      final engine = ScriptedEngine();
      final store = ConnectionStore(engine: engine);
      unawaited(store.connect());
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(EngineExitLocationResolved(fra));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await settle();
      expect(store.exitLocation, fra);
      engine.emit(const EngineHealthProbeFailed());
      await settle();
      expect(store.state, VpnState.reconnecting);
      expect(store.exitLocation, fra);
      engine.emit(const EngineStateChanged(VpnState.disconnected));
      await settle();
      expect(store.exitLocation, isNull);
      engine.emit(EngineExitLocationResolved(fra));
      await settle();
      expect(store.exitLocation, isNull, reason: 'late event after session');
    });

    test('the device-location setting persists (default ON)', () async {
      SharedPreferences.setMockInitialValues({});
      final a = ConnectionStore(engine: ScriptedEngine());
      expect(a.homeMapDeviceLocation, isTrue);
      a.setHomeMapDeviceLocation(false);
      await SettingsPersistence().save(a);
      final b = ConnectionStore(engine: ScriptedEngine());
      await SettingsPersistence().restore(b);
      expect(b.homeMapDeviceLocation, isFalse);
      SharedPreferences.setMockInitialValues({
        'aethone.settings.homeMapDeviceLocation': 'garbage',
      });
      final c = ConnectionStore(engine: ScriptedEngine());
      await SettingsPersistence().restore(c);
      expect(c.homeMapDeviceLocation, isTrue, reason: 'corrupt ⇒ default');
    });
  });

  group('controller', () {
    test('one device read per disconnected entry — not per store '
        'notification', () async {
      final engine = ScriptedEngine();
      final store = ConnectionStore(engine: engine);
      final loc = FakeLocation(LocationAccess.granted, fix: tehran);
      final c = HomeMapController(store: store, provider: loc, data: world);
      await settle();
      expect(c.state.kind, HomeMapKind.device);
      expect(loc.reads, 1);
      for (var i = 0; i < 5; i++) {
        store.setShowPatterns(i.isEven); // unrelated changes
      }
      await settle();
      expect(loc.reads, 1);
      unawaited(store.connect());
      engine.emit(const EngineStateChanged(VpnState.connecting));
      await settle();
      expect(c.state.kind, HomeMapKind.loading);
      engine.emit(const EngineStatsUpdated(pingMs: 5, downBytes: 1));
      engine.emit(const EngineStatsUpdated(pingMs: 6, downBytes: 2));
      engine.emit(EngineExitLocationResolved(fra));
      engine.emit(const EngineStatsUpdated(exitCountryCode: 'de'));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await settle();
      expect(c.state.kind, HomeMapKind.exitPoint);
      expect(loc.reads, 1, reason: 'never read while connected');
      engine.emit(const EngineHealthProbeFailed());
      await settle();
      expect(c.state.transitional, isTrue);
      expect(c.state.lat, fra.lat);
      engine.emit(const EngineStateChanged(VpnState.disconnected));
      await settle();
      expect(c.state.kind, HomeMapKind.device);
      expect(loc.reads, 2);
      c.dispose();
    });

    test('never prompts on its own; prompts only via requestPermission',
        () async {
      final store = ConnectionStore(engine: ScriptedEngine());
      final loc = FakeLocation(
        LocationAccess.denied,
        fix: tehran,
        afterRequest: LocationAccess.granted,
      );
      final c = HomeMapController(store: store, provider: loc, data: world);
      await settle();
      expect(loc.requests, 0);
      expect(loc.reads, 0);
      expect(c.state.canRequestPermission, isTrue);
      await c.requestPermission();
      await settle();
      expect(loc.requests, 1);
      expect(c.state.kind, HomeMapKind.device);
      c.dispose();
    });

    test('denial / services off / setting off are handled without '
        'blocking', () async {
      final store = ConnectionStore(engine: ScriptedEngine());
      final loc = FakeLocation(LocationAccess.deniedForever);
      final c = HomeMapController(store: store, provider: loc, data: world);
      await settle();
      expect(c.state.message, HomeMapMessage.permissionDenied);
      loc.access = LocationAccess.servicesDisabled;
      c.onResumed();
      await settle();
      expect(c.state.message, HomeMapMessage.servicesOff);
      store.setHomeMapDeviceLocation(false);
      await settle();
      expect(c.state.kind, HomeMapKind.unavailable);
      final checks = loc.checks;
      store.setShowPatterns(false);
      await settle();
      expect(loc.checks, checks, reason: 'setting off ⇒ provider untouched');
      c.dispose();
    });

    test('a fix that never comes ⇒ unavailable (no fabricated point)',
        () async {
      final store = ConnectionStore(engine: ScriptedEngine());
      final c = HomeMapController(
        store: store,
        provider: FakeLocation(LocationAccess.granted),
        data: world,
      );
      await settle();
      expect(c.state.kind, HomeMapKind.unavailable);
      expect(c.state.hasPoint, isFalse);
      c.dispose();
    });
  });

  group('widget', () {
    Widget booth(ConnectionStore store, LocationProvider loc,
            {String locale = 'en'}) =>
        MaterialApp(
          locale: Locale(locale),
          supportedLocales: AethoneApp.supportedLocales,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: HomeScreen(store: store, locationProvider: loc, mapData: world),
        );

    Future<(ConnectionStore, ScriptedEngine)> mount(
      WidgetTester t,
      LocationProvider loc, {
      bool light = false,
      HomeLook look = HomeLook.two,
      String locale = 'en',
    }) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      AethThemeSync.palette = light ? AethPal.light : AethPal.night;
      AethThemeSync.light = light;
      addTearDown(() {
        AethThemeSync.palette = AethPal.night;
        AethThemeSync.light = false;
      });
      final engine = ScriptedEngine();
      final store = ConnectionStore(engine: engine)
        ..setHomeLook(look)
        // Motion OFF: no pulse ⇒ pumpAndSettle terminates.
        ..setAnimationsEnabled(false);
      await t.pumpWidget(booth(store, loc, locale: locale));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      return (store, engine);
    }

    String caption(WidgetTester t) =>
        t.widget<Text>(find.byKey(const ValueKey('home-map-caption'))).data!;

    for (final light in [true, false]) {
      testWidgets('look 2 disconnected shows the device location '
          '(${light ? 'light' : 'night'})', (t) async {
        await mount(
          t,
          FakeLocation(LocationAccess.granted, fix: tehran),
          light: light,
        );
        expect(find.byType(HomeMapLayer), findsOneWidget);
        expect(find.byKey(const ValueKey('home-map-marker')), findsOneWidget);
        expect(caption(t), 'Your approximate location');
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('denied ⇒ neutral map + explained Allow; confirm prompts',
        (t) async {
      final loc = FakeLocation(
        LocationAccess.denied,
        fix: tehran,
        afterRequest: LocationAccess.granted,
      );
      await mount(t, loc);
      expect(find.byKey(const ValueKey('home-map-marker')), findsNothing);
      expect(caption(t), 'Allow location to show where you are');
      expect(loc.requests, 0);
      await t.tap(find.byKey(const ValueKey('home-map-allow')));
      await t.pumpAndSettle();
      expect(find.text('Show your location on the map'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('map-allow-confirm')));
      await t.pumpAndSettle();
      expect(loc.requests, 1);
      expect(caption(t), 'Your approximate location');
    });

    testWidgets('«Not now» keeps the neutral map and never prompts',
        (t) async {
      final loc = FakeLocation(LocationAccess.denied);
      await mount(t, loc);
      await t.tap(find.byKey(const ValueKey('home-map-allow')));
      await t.pumpAndSettle();
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      expect(loc.requests, 0);
      expect(find.byKey(const ValueKey('home-map-allow')), findsOneWidget);
    });

    testWidgets('services off ⇒ neutral message, no action', (t) async {
      await mount(t, FakeLocation(LocationAccess.servicesDisabled));
      expect(caption(t), 'Location services are off');
      expect(find.byKey(const ValueKey('home-map-allow')), findsNothing);
    });

    testWidgets('connected ⇒ the exit point, labelled approximate; the '
        'device is not shown', (t) async {
      final (store, engine) = await mount(
        t,
        FakeLocation(LocationAccess.granted, fix: tehran),
      );
      unawaited(store.connect());
      engine.emit(const EngineStateChanged(VpnState.connecting));
      await t.pump();
      expect(caption(t), 'Waiting for the exit server…');
      engine.emit(const EngineStatsUpdated(exitCountryCode: 'de'));
      engine.emit(EngineExitLocationResolved(fra));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(caption(t), 'Cloudflare exit point • approximate');
      expect(find.byKey(const ValueKey('home-map-marker')), findsOneWidget);
      engine.emit(const EngineHealthProbeFailed());
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(caption(t), 'Reconnecting • last exit');
    });

    testWidgets('the map never takes the connect button\'s touches',
        (t) async {
      final (store, _) = await mount(t, FakeLocation(LocationAccess.denied));
      final paint = find.byKey(const ValueKey('home-map-paint'));
      expect(
        find.ancestor(of: paint, matching: find.byType(IgnorePointer)),
        findsWidgets,
      );
      // The button is ABOVE the map (z-order) and still connects.
      final button = t.getRect(find.byType(ConnectButtonGlow));
      final map = t.getRect(find.byType(HomeMapLayer));
      expect(map.overlaps(button), isTrue, reason: 'map sits behind it');
      await t.tap(find.byType(ConnectButtonGlow), warnIfMissed: false);
      await t.pump(const Duration(milliseconds: 100));
      expect(store.state, VpnState.starting);
    });

    testWidgets('look 1 builds no map at all', (t) async {
      final loc = FakeLocation(LocationAccess.granted, fix: tehran);
      await mount(t, loc, look: HomeLook.one);
      expect(find.byType(HomeMapLayer), findsNothing);
      expect(loc.checks, 0);
    });

    testWidgets('RTL (fa) renders the caption without overflow', (t) async {
      await mount(t, FakeLocation(LocationAccess.denied), locale: 'fa');
      expect(caption(t), 'برای نمایش موقعیت روی نقشه اجازه دهید');
      expect(t.takeException(), isNull);
    });

    testWidgets('motion ON: the marker pulses; motion OFF: static', (t) async {
      final (store, _) = await mount(
        t,
        FakeLocation(LocationAccess.granted, fix: tehran),
      );
      expect(t.binding.hasScheduledFrame, isFalse);
      store.setAnimationsEnabled(true);
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      expect(t.binding.hasScheduledFrame, isTrue, reason: 'pulse running');
      store.setAnimationsEnabled(false);
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      await t.pump(const Duration(seconds: 2));
      expect(t.binding.hasScheduledFrame, isFalse, reason: 'pulse stopped');
    });
  });
}

