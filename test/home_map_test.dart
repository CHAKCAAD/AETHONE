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
import 'package:aethone/features/home/map/ip_location_provider.dart';
import 'package:aethone/features/home/map/world_map_data.dart';
import 'package:aethone/features/home/widgets/glow_pill.dart';
import 'package:aethone/features/home/widgets/pattern_sides.dart';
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

class FakeLocation extends IpLocationProvider {
  FakeLocation({this.fix, this.delay});
  IpGeoFix? fix;
  Duration? delay;
  int reads = 0, cancels = 0;
  @override
  Future<IpGeoFix?> lookup() async {
    reads++;
    if (delay != null) await Future<void>.delayed(delay!);
    return fix;
  }

  @override
  void cancel() => cancels++;
}

final WorldMapData world = WorldMapData.parse(
  ByteData.sublistView(File('assets/map/world_50m.bin').readAsBytesSync()),
);

final ExitLocation fra = ExitLocation.fromCloudflareColo('FRA')!;
bool known(String iso) => world.country(iso) != null;
final IpGeoFix tehran = IpGeoFix(35.6892, 51.389, countryCode: 'IR');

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

  group('IP-based fix (approximate, privacy)', () {
    test('rounded to 0.1° on arrival; country lower-cased', () {
      expect(tehran.lat, 35.7);
      expect(tehran.lng, 51.4);
      expect(tehran.countryCode, 'ir');
    });
    test('GeoJS body parses (string coordinates), junk ⇒ null', () {
      final f = GeoJsIpLocationProvider.parse(
        '{"ip":"1.2.3.4","latitude":"53.3354","longitude":"-6.252",'
        '"country_code":"IE","city":"Dublin","accuracy":20}',
      )!;
      expect((f.lat, f.lng, f.countryCode, f.city), (53.3, -6.3, 'ie', 'Dublin'));
      expect(
        GeoJsIpLocationProvider.parse('{"latitude":12.5,"longitude":7}')!.lat,
        12.5,
      );
      expect(GeoJsIpLocationProvider.parse('not json'), isNull);
      expect(GeoJsIpLocationProvider.parse('[]'), isNull);
      expect(GeoJsIpLocationProvider.parse('{"latitude":"nil"}'), isNull);
      expect(
        GeoJsIpLocationProvider.parse('{"latitude":"0","longitude":"0"}'),
        isNull,
        reason: 'null island is not a location',
      );
    });
    test('the production provider is HTTPS-only and never throws', () async {
      const http = GeoJsIpLocationProvider(endpoint: 'http://get.geojs.io/x');
      expect(await http.lookup(), isNull);
      expect(GeoJsIpLocationProvider.defaultEndpoint, startsWith('https://'));
    });
    test('invalid fixes are rejected (NaN, out of range, null island)', () {
      expect(IpGeoFix.isValid(double.nan, 1), isFalse);
      expect(IpGeoFix.isValid(91, 1), isFalse);
      expect(IpGeoFix.isValid(1, 181), isFalse);
      expect(IpGeoFix.isValid(0, 0), isFalse);
      expect(IpGeoFix.isValid(35.7, 51.4), isTrue);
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
      expect((ok.lat, ok.lng), (35.7, 51.4));
      expect(ok.message, HomeMapMessage.yourLocation);
      for (final st in [
        DeviceLocationStatus.unavailable,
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

    test('round 26: the retired map-location key is dropped on restore',
        () async {
      SharedPreferences.setMockInitialValues({
        'aethone.settings.homeMapDeviceLocation': false,
      });
      final c = ConnectionStore(engine: ScriptedEngine());
      await SettingsPersistence().restore(c);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.containsKey('aethone.settings.homeMapDeviceLocation'),
        isFalse,
      );
      await SettingsPersistence().save(c);
      expect(
        prefs.containsKey('aethone.settings.homeMapDeviceLocation'),
        isFalse,
        reason: 'nothing writes it any more',
      );
    });
  });

  group('controller', () {
    test('one device read per disconnected entry — not per store '
        'notification', () async {
      final engine = ScriptedEngine();
      final store = ConnectionStore(engine: engine);
      final loc = FakeLocation(fix: tehran);
      final c = HomeMapController(store: store, provider: loc, data: world);
      await settle();
      expect(c.state.kind, HomeMapKind.device);
      expect(loc.reads, 1);
      for (var i = 0; i < 5; i++) {
        store.setScanSpeed(i + 1); // unrelated changes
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
      expect(loc.reads, 1, reason: 'a fresh cached answer is reused');
      expect(loc.cancels, greaterThan(0), reason: 'aborted when leaving rest');
      c.dispose();
    });

    test('cache expires: a new disconnected entry after the TTL looks up '
        'again', () async {
      final engine = ScriptedEngine();
      final store = ConnectionStore(engine: engine);
      var now = DateTime(2026, 12, 7, 12);
      final loc = FakeLocation(fix: tehran);
      final c = HomeMapController(
        store: store,
        provider: loc,
        data: world,
        clock: () => now,
      );
      await settle();
      expect(loc.reads, 1);
      unawaited(store.connect());
      engine.emit(const EngineStateChanged(VpnState.connecting));
      await settle();
      engine.emit(const EngineStateChanged(VpnState.connected));
      await settle();
      now = now.add(HomeMapController.cacheTtl + const Duration(minutes: 1));
      unawaited(store.disconnect());
      engine.emit(const EngineStateChanged(VpnState.disconnected));
      await settle();
      expect(loc.reads, 2);
      c.dispose();
    });

    test('a lookup still in flight when the tunnel starts is dropped and '
        'aborted; failed never looks up', () async {
      final engine = ScriptedEngine();
      final store = ConnectionStore(engine: engine);
      final loc = FakeLocation(fix: tehran, delay: const Duration(milliseconds: 30));
      final c = HomeMapController(store: store, provider: loc, data: world);
      await settle();
      expect(c.state.message, HomeMapMessage.locating);
      unawaited(store.connect());
      engine.emit(const EngineStateChanged(VpnState.connecting));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(c.state.kind, HomeMapKind.loading, reason: 'late answer dropped');
      expect(loc.cancels, 1);
      engine.emit(const EngineStateChanged(VpnState.failed));
      await settle();
      expect(loc.reads, 1, reason: 'failed ⇒ no network lookup');
      expect(c.state.kind, HomeMapKind.unavailable);
      c.dispose();
    });

    test('round 26: the map always resolves the IP pin (no setting)',
        () async {
      final store = ConnectionStore(engine: ScriptedEngine());
      final loc = FakeLocation(fix: tehran);
      final c = HomeMapController(store: store, provider: loc, data: world);
      await settle();
      expect(loc.reads, 1);
      expect(c.state.kind, HomeMapKind.device);
      c.dispose();
    });

    test('a provider that throws never escapes', () async {
      final store = ConnectionStore(engine: ScriptedEngine());
      final c = HomeMapController(store: store, provider: _Throwing(), data: world);
      await settle();
      expect(c.state.kind, HomeMapKind.unavailable);
      c.dispose();
    });

    test('a fix that never comes ⇒ unavailable (no fabricated point)',
        () async {
      final store = ConnectionStore(engine: ScriptedEngine());
      final c = HomeMapController(
        store: store,
        provider: FakeLocation(),
        data: world,
      );
      await settle();
      expect(c.state.kind, HomeMapKind.unavailable);
      expect(c.state.hasPoint, isFalse);
      c.dispose();
    });
  });

  group('widget', () {
    Widget booth(ConnectionStore store, IpLocationProvider loc,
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
      IpLocationProvider loc, {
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

    String caption(WidgetTester t) => t
        .widget<Semantics>(find.byKey(const ValueKey('home-map-semantics')))
        .properties
        .label!;

    for (final light in [true, false]) {
      testWidgets('look 2 disconnected shows the device location '
          '(${light ? 'light' : 'night'})', (t) async {
        await mount(
          t,
          FakeLocation(fix: tehran),
          light: light,
        );
        expect(find.byType(HomeMapLayer), findsOneWidget);
        expect(find.byKey(const ValueKey('home-map-marker')), findsOneWidget);
        expect(caption(t), 'Your approximate location (IP-based)');
        // Owner round 25: nothing is drawn under the status pill.
        expect(find.text('Your approximate location (IP-based)'), findsNothing);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('lookup failure ⇒ neutral map, no marker, no on-screen '
        'action', (t) async {
      await mount(t, FakeLocation());
      expect(find.byKey(const ValueKey('home-map-marker')), findsNothing);
      expect(caption(t), 'Location unavailable');
      expect(find.byType(TextButton), findsNothing);
    });

    testWidgets('connected ⇒ the exit point, labelled approximate; the '
        'device is not shown', (t) async {
      final (store, engine) = await mount(
        t,
        FakeLocation(fix: tehran),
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
      final (store, _) = await mount(t, FakeLocation());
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

    testWidgets('owner round 25: look 2 has NO side patterns; look 1 keeps '
        'them', (t) async {
      final (store, _) = await mount(t, FakeLocation(fix: tehran));
      expect(find.byType(PatternSides), findsNothing);
      store.setHomeLook(HomeLook.one);
      await t.pump();
      expect(find.byType(PatternSides), findsOneWidget);
    });

    testWidgets('look 1 builds no map at all', (t) async {
      final loc = FakeLocation(fix: tehran);
      await mount(t, loc, look: HomeLook.one);
      expect(find.byType(HomeMapLayer), findsNothing);
      expect(loc.reads, 0);
    });

    testWidgets('RTL (fa) renders without overflow', (t) async {
      await mount(t, FakeLocation(fix: tehran), locale: 'fa');
      expect(caption(t), 'موقعیت تقریبی شما (بر اساس IP)');
      expect(t.takeException(), isNull);
    });

    testWidgets('motion ON: the marker pulses; motion OFF: static', (t) async {
      final (store, _) = await mount(
        t,
        FakeLocation(fix: tehran),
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

    testWidgets('battery: one breath, then a frameless rest, then the next',
        (t) async {
      final (store, _) = await mount(t, FakeLocation(fix: tehran));
      Animation<double> pulse() => (t
              .widget<CustomPaint>(
                  find.byKey(const ValueKey('home-map-marker')))
              .painter! as MapMarkerPainter)
          .pulse;
      store.setAnimationsEnabled(true);
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      expect(pulse().status, AnimationStatus.forward, reason: 'breathing');
      // Past one 2.6 s breath: the halo rests, its controller idle.
      await t.pump(const Duration(milliseconds: 2700));
      await t.pump();
      expect(pulse().status, AnimationStatus.completed, reason: 'resting');
      await t.pump(const Duration(milliseconds: 1000));
      expect(pulse().status, AnimationStatus.completed, reason: 'still resting');
      // After the 3.4 s rest the next breath starts.
      await t.pump(const Duration(milliseconds: 2600));
      await t.pump(const Duration(milliseconds: 16));
      expect(pulse().status, AnimationStatus.forward,
          reason: 'breathing again');
      store.setAnimationsEnabled(false);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('battery: the marker repaints in its own layer, outside the '
        'map mask', (t) async {
      await mount(t, FakeLocation(fix: tehran));
      final marker = find.byKey(const ValueKey('home-map-marker'));
      expect(marker, findsOneWidget);
      expect(
          find.ancestor(of: marker, matching: find.byType(ShaderMask)),
          findsNothing);
      expect(
          find.ancestor(of: marker, matching: find.byType(RepaintBoundary)),
          findsWidgets);
    });
  });
}


class _Throwing extends IpLocationProvider {
  @override
  Future<IpGeoFix?> lookup() async => throw StateError('boom');
}
