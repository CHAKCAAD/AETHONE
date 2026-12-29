/// M4.4 — Fox (EXPERIMENTAL) wiring on the Dart side
/// (docs/M4.4-FOX-ENGINE-WIRING.md): the typed error mapping, the
/// TCP-only 1824 mode, the hidden-unless-gated selection, and the connect
/// walk against mocked `aethone/fox` + `aethone/engine` channels — gate /
/// not-signed-in / proxy refusals BEFORE any engine or VPN work, a failed
/// Fox START never starts a TUN, a successful one starts the TUN to 1824
/// TCP-only, and a dead :fox ends the session with a failure stop.
library;

import 'dart:async';

import 'package:aethone/app.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/core_pro_settings.dart';
import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/fox/fox_engine.dart';
import 'package:aethone/connection/hybrid_routing.dart';
import 'package:aethone/connection/iape/iape_hub.dart';
import 'package:aethone/connection/lantern_platform.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/transport_modes.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:aethone/features/home/home_screen.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const _engine = 'aethone/engine';
const _fox = 'aethone/fox';

class _Config implements EngineConfigSource {
  _Config({this.connectionMode = ConnectionMode.tunnel});
  @override
  List<HybridRule> hybridRulesFor(ProtocolId profile) => const [];
  @override
  String? get routingRegion => null;
  @override
  AppTunnelMode get appTunnelMode => AppTunnelMode.all;
  @override
  Set<String> get appTunnelApps => const <String>{};
  @override
  ProtocolId get selectedProtocol => ProtocolId.fox;
  @override
  final ConnectionMode connectionMode;
  @override
  String? get selectedCountryCode => null;
  @override
  String get psiphonLocation => 'auto';
  @override
  String get torLocation => 'auto';
  @override
  String get lanternLocation => 'auto';
  @override
  int get scanSpeed => 5;
  @override
  bool get protocolModeSmart => false;
  @override
  final CoreSettings coreSettings = CoreSettings();
}

/// Both channels, one ordered call log.
class _Platform {
  final calls = <String>[];
  final startVpnArgs = <Map<Object?, Object?>>[];
  final stopReasons = <String?>[];
  Map<String, Object?> gate = {'visible': true, 'signedIn': true, 'vault': 'ready'};
  Map<String, Object?> start = {'ok': true, 'port': 1824, 'tcpOnly': true};
  Map<String, Object?> probe = {'ok': true, 'pingMs': 120, 'ip': '198.51.100.7', 'loc': 'NL'};
  Map<String, Object?> status = {'running': true, 'port': 1824};
  bool foxChannel = true;
  // M4.5: a startVpn refusal (e.g. Android's background-start limit) and a
  // Fox START that blocks until the test releases it (Stop-during-START).
  PlatformException? startVpnError;
  Completer<void>? holdStart;

  void install() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel(_engine), (call) async {
      calls.add('engine.${call.method}');
      switch (call.method) {
        case 'prepareVpn':
          return <String, Object?>{'needsPermission': false};
        case 'startVpn':
          final a = ((call.arguments as Map?) ?? const {}).cast<Object?, Object?>();
          startVpnArgs.add(a);
          if (startVpnError != null) throw startVpnError!;
          final port = a['port'] as int? ?? 0;
          Timer(const Duration(milliseconds: 50), () {
            unawaited(_emit({'event': 'up', 'port': port}));
          });
          return null;
        case 'stopVpn':
          stopReasons.add((call.arguments as Map?)?['reason'] as String?);
          return <String, Object?>{'outcome': 'applied'};
        case 'vpnStatus':
          return <String, Object?>{'running': false, 'port': null};
        case 'coreHoldStatus':
          return <String, Object?>{'running': false, 'port': null};
        case 'getCoreJob':
          return <String, Object?>{'job': null};
      }
      return null;
    });
    m.setMockMethodCallHandler(const MethodChannel(_fox), !foxChannel
        ? null
        : (call) async {
            calls.add('fox.${call.method}');
            switch (call.method) {
              case 'gate':
                return gate;
              case 'start':
                if (holdStart != null) await holdStart!.future;
                return start;
              case 'stop':
                return <String, Object?>{'ok': true, 'stopped': true};
              case 'status':
                return status;
              case 'probe':
                return probe;
            }
            return null;
          });
  }

  static Future<void> _emit(Map<String, Object?> args) async {
    final data = const StandardMethodCodec().encodeMethodCall(MethodCall('onTunnelEvent', args));
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(_engine, data, (ByteData? _) {});
  }

  List<String> get fox => calls.where((c) => c.startsWith('fox.')).toList();
}

List<VpnState> _states(List<EngineEvent> e) => e.whereType<EngineStateChanged>().map((x) => x.state).toList();
EngineStateChanged _lastFail(List<EngineEvent> e) =>
    e.whereType<EngineStateChanged>().lastWhere((x) => x.state == VpnState.failed);

Future<(PlatformEngineAdapter, List<EngineEvent>)> _adapter(_Platform p, {ConnectionMode mode = ConnectionMode.tunnel}) async {
  p.install();
  final a = PlatformEngineAdapter(iape: IapeHub.memory());
  final events = <EngineEvent>[];
  a.events.listen(events.add);
  a.bind(_Config(connectionMode: mode));
  return (a, events);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel(_engine), null);
    m.setMockMethodCallHandler(const MethodChannel(_fox), null);
    FoxExperimental.visible.value = false;
  });

  group('error mapping (Kotlin E_* → FoxErrorKind)', () {
    test('every native code maps to its kind; unknown stays unknown', () {
      const table = {
        'E_DISABLED': FoxErrorKind.disabled,
        'E_NOT_SIGNED_IN': FoxErrorKind.notSignedIn,
        'E_VAULT': FoxErrorKind.vault,
        'E_AUTH': FoxErrorKind.auth,
        'E_UPSTREAM': FoxErrorKind.upstream,
        'E_NET_TIMEOUT': FoxErrorKind.timeout,
        'E_QUOTA': FoxErrorKind.quota,
        'E_REGION': FoxErrorKind.region,
        'E_PORT_BUSY': FoxErrorKind.portBusy,
        'E_CONFIG': FoxErrorKind.config,
        'E_HELD': FoxErrorKind.held,
        'E_UNSUPPORTED': FoxErrorKind.unsupported,
        'E_API': FoxErrorKind.unsupported,
        'E_LOAD': FoxErrorKind.unsupported,
        'E_NO_CORE': FoxErrorKind.unsupported,
        'E_START': FoxErrorKind.unsupported,
        'E_STATE': FoxErrorKind.state,
        'E_IPC': FoxErrorKind.ipc,
        'E_RESTART_REQUIRED': FoxErrorKind.ipc,
        'E_FOX_DIED': FoxErrorKind.foxDied,
        'E_UNAVAILABLE': FoxErrorKind.unavailable,
      };
      table.forEach((code, kind) => expect(foxErrorKindOf(code), kind, reason: code));
      expect(foxErrorKindOf(null), FoxErrorKind.unknown);
      expect(foxErrorKindOf('E_SOMETHING_NEW'), FoxErrorKind.unknown);
      expect(foxFailureCode(FoxErrorKind.notSignedIn), 'fox.notSignedIn');
    });

    test('a reply map carries no secret fields through FoxReply', () {
      final r = FoxReply.fromMap({'ok': false, 'code': 'E_UPSTREAM', 'message': 'dial failed'});
      expect(r.kind, FoxErrorKind.upstream);
      expect(r.ok, isFalse);
    });
  });

  group('TransportModes.fox — TCP-only, reserved 1824, outside the standard table', () {
    test('port 1824 (kFoxSocksPort), tcpOnly, foxExit; not in all; byId resolves it', () {
      final m = TransportModes.fox;
      expect(m.id, ProtocolId.fox);
      expect(m.socksEndpoint.port, kFoxSocksPort);
      expect(kFoxSocksPort, 1824);
      expect(m.socksEndpoint.host, '127.0.0.1');
      expect(m.tcpOnly, isTrue);
      expect(m.exitKind, ExitKind.foxExit);
      expect(m.label, contains('EXPERIMENTAL'));
      expect(TransportModes.all.map((x) => x.id), isNot(contains(ProtocolId.fox)));
      expect(TransportModes.all.length, 14);
      expect(TransportModes.byId(ProtocolId.fox), same(m));
      expect(TransportModes.byId(ProtocolId.masque).socksEndpoint.port, 1819);
    });

    test('1824 stays reserved for Fox (no other mode, no user front port)', () {
      for (final mode in TransportModes.all) {
        expect(mode.socksEndpoint.port, isNot(kFoxSocksPort), reason: mode.label);
      }
      expect(localFrontPortIssue(kFoxSocksPort, 1823), LocalPortIssue.foxReserved);
    });

    test('Fox is never an IAPE candidate, never in the button cycle', () {
      expect(IapeCandidates.ofTile(ProtocolId.fox, h2: false), isNull);
      expect(protocolCycleOrder, isNot(contains(ProtocolId.fox)));
      expect(LocationWheelPolicy.selectable(ProtocolId.fox), isFalse);
      expect(HybridRouting.isHybrid(ProtocolId.fox), isFalse);
    });

    test('the label says Experimental in every language', () {
      for (final l in const ['fa', 'en', 'ru', 'zh', 'tk']) {
        final name = AppStrings.forLocale(l).protocolName(ProtocolId.fox);
        expect(name, isNot(AppStrings.forLocale(l).protocolName(ProtocolId.masque)), reason: l);
        expect(name.toUpperCase(), contains(l == 'fa' ? 'فاکس' : 'FOX'), reason: l);
      }
      expect(AppStrings.forLocale('en').protocolName(ProtocolId.fox), contains('EXPERIMENTAL'));
      expect(AppStrings.forLocale('fa').protocolName(ProtocolId.fox), contains('آزمایشی'));
    });
  });

  group('FoxEngineChannel — gate', () {
    test('no channel (desktop / tests / older build) = hidden, never throws', () async {
      final g = await FoxEngineChannel().gate();
      expect(g.visible, isFalse);
      expect(FoxExperimental.visible.value, isFalse);
      final s = await FoxEngineChannel().start();
      expect(s.ok, isFalse);
      expect(s.kind, FoxErrorKind.unavailable);
    });

    test('the native answer drives FoxExperimental.visible', () async {
      final p = _Platform()..install();
      expect((await FoxEngineChannel().gate()).visible, isTrue);
      expect(FoxExperimental.visible.value, isTrue);
      p.gate = {'visible': false, 'signedIn': false, 'vault': 'not_checked'};
      expect((await FoxEngineChannel().gate()).visible, isFalse);
      expect(FoxExperimental.visible.value, isFalse);
    });
  });

  group('connect walk (mocked channels)', () {
    test('gate OFF: fox.disabled, no Fox start, no VPN work', () async {
      final p = _Platform()..gate = {'visible': false, 'signedIn': false, 'vault': 'not_checked'};
      final (a, events) = await _adapter(p);
      await a.connect();
      await pumpEventQueue();
      expect(_lastFail(events).errorCode, 'fox.disabled');
      expect(p.fox, ['fox.gate']);
      expect(p.calls, isNot(contains('engine.startVpn')));
      expect(p.calls, isNot(contains('engine.prepareVpn')));
    });

    test('NOT SIGNED IN: fox.notSignedIn before any engine/VPN work', () async {
      final p = _Platform()..gate = {'visible': true, 'signedIn': false, 'vault': 'empty'};
      final (a, events) = await _adapter(p);
      await a.connect();
      await pumpEventQueue();
      final f = _lastFail(events);
      expect(f.errorCode, 'fox.notSignedIn');
      expect(f.message, contains('not signed in'));
      expect(p.fox, ['fox.gate']);
      expect(p.calls, isNot(contains('engine.startVpn')));
      expect(p.calls, isNot(contains('engine.prepareVpn')));
    });

    test('proxy mode is refused (the Fox SOCKS secret never leaves native)', () async {
      final p = _Platform();
      final (a, events) = await _adapter(p, mode: ConnectionMode.proxy);
      await a.connect();
      await pumpEventQueue();
      expect(_lastFail(events).errorCode, 'fox.tunnelOnly');
      expect(p.fox, ['fox.gate']);
    });

    test('Fox START fails (E_UPSTREAM against a mock): fox.upstream, NO TUN', () async {
      final p = _Platform()..start = {'ok': false, 'code': 'E_UPSTREAM', 'kind': 'upstream', 'message': 'guardian unreachable'};
      final (a, events) = await _adapter(p);
      await a.connect();
      await pumpEventQueue();
      expect(_lastFail(events).errorCode, 'fox.upstream');
      expect(p.calls, isNot(contains('engine.startVpn')));
      expect(p.startVpnArgs, isEmpty);
      // gate → start, then the cleanup stops the (failed) session again
      expect(p.fox, ['fox.gate', 'fox.start', 'fox.stop']);
      expect(p.calls.indexOf('engine.prepareVpn'), lessThan(p.calls.indexOf('fox.start')));
    });

    test('E_AUTH maps to fox.auth (never an account verdict here)', () async {
      final p = _Platform()..start = {'ok': false, 'code': 'E_AUTH', 'message': 'guardian 401'};
      final (a, events) = await _adapter(p);
      await a.connect();
      await pumpEventQueue();
      expect(_lastFail(events).errorCode, 'fox.auth');
      expect(p.startVpnArgs, isEmpty);
    });

    test('success: Fox first, then the TUN to 1824 TCP-only, probe, Connected; disconnect stops both', () async {
      final p = _Platform();
      final (a, events) = await _adapter(p);
      await a.connect();
      await pumpEventQueue();
      expect(_states(events), contains(VpnState.connected));
      expect(p.startVpnArgs, hasLength(1));
      final args = p.startVpnArgs.single;
      expect(args['port'], 1824);
      expect(args['tcpOnly'], isTrue);
      expect(args['socksStrict'], isTrue);
      expect(args['analyticsProfile'], 'fox');
      expect(args.containsKey('hybridRouting'), isFalse);
      expect(p.calls.indexOf('fox.start'), lessThan(p.calls.indexOf('engine.startVpn')));
      expect(p.calls.indexOf('engine.startVpn'), lessThan(p.calls.indexOf('fox.probe')));
      await a.disconnect();
      await pumpEventQueue();
      expect(p.fox.last, 'fox.stop');
      expect(p.calls.lastIndexOf('engine.stopVpn'), lessThan(p.calls.lastIndexOf('fox.stop')));
      expect(_states(events).last, VpnState.disconnected);
    });

    test('M4.5: Android refuses the VPN start (app went to the background during Fox START): '
        'vpnStartFailed names the background cause, Fox stopped, no Connected', () async {
      final p = _Platform()
        ..startVpnError = PlatformException(
            code: 'vpnStartBackground',
            message: 'ForegroundServiceStartNotAllowedException: startForegroundService() not allowed');
      final (a, events) = await _adapter(p);
      await a.connect();
      await pumpEventQueue();
      final f = _lastFail(events);
      expect(f.errorCode, 'vpnStartFailed');
      expect(f.message, contains('background'));
      expect(_states(events), isNot(contains(VpnState.connected)));
      expect(p.calls, isNot(contains('fox.probe')));
      expect(p.fox.last, 'fox.stop');
    });

    test('M4.5: Stop during Fox START: the walk is abandoned, no TUN is started, Fox is stopped, '
        'the state ends disconnected', () async {
      final p = _Platform()..holdStart = Completer<void>();
      final (a, events) = await _adapter(p);
      final walk = a.connect();
      // wait until the native START is in flight
      for (var i = 0; i < 50 && !p.calls.contains('fox.start'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(p.calls, contains('fox.start'));
      final stop = a.disconnect();
      await pumpEventQueue();
      p.holdStart!.complete(); // the core's START returns (success) after the stop
      await walk;
      await stop;
      await pumpEventQueue();
      expect(p.startVpnArgs, isEmpty, reason: 'a START that returns after Stop must never get a TUN');
      expect(p.calls, isNot(contains('fox.probe')));
      expect(p.fox.where((c) => c == 'fox.stop'), isNotEmpty);
      expect(p.calls.lastIndexOf('fox.stop'), greaterThan(p.calls.indexOf('fox.start')));
      expect(_states(events), isNot(contains(VpnState.connected)));
      expect(_states(events).last, VpnState.disconnected);
    });

    test('probe through 1824 fails: fox.upstream, TUN + Fox torn down', () async {
      final p = _Platform()..probe = {'ok': false, 'code': 'E_UPSTREAM', 'message': 'no HTTP answer through Fox'};
      final (a, events) = await _adapter(p);
      await a.connect();
      await pumpEventQueue();
      expect(_lastFail(events).errorCode, 'fox.upstream');
      expect(_states(events), isNot(contains(VpnState.connected)));
      expect(p.calls, contains('engine.stopVpn'));
      expect(p.fox.last, 'fox.stop');
    });

    test(':fox dies while connected: fox.foxDied + a FAILURE stop (kill switch keeps blocking)', () async {
      final p = _Platform();
      final (a, events) = await _adapter(p);
      await a.connect();
      await pumpEventQueue();
      expect(_states(events).last, VpnState.connected);
      p.status = {'running': false, 'code': 'E_FOX_DIED', 'kind': 'foxDied', 'message': 'fox died'};
      await Future<void>.delayed(const Duration(milliseconds: 2300));
      await pumpEventQueue();
      expect(_lastFail(events).errorCode, 'fox.foxDied');
      expect(p.stopReasons, contains('failure'));
      expect(p.fox.last, 'fox.stop');
      await a.disconnect();
    });

    test('a live Fox tunnel is not adopted after an isolate restart', () async {
      final p = _Platform();
      p.install();
      final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final reasons = <String?>[];
      m.setMockMethodCallHandler(const MethodChannel(_engine), (call) async {
        p.calls.add('engine.${call.method}');
        if (call.method == 'vpnStatus') return <String, Object?>{'running': true, 'port': 1824};
        if (call.method == 'stopVpn') reasons.add((call.arguments as Map?)?['reason'] as String?);
        return null;
      });
      final a = PlatformEngineAdapter(iape: IapeHub.memory());
      final events = <EngineEvent>[];
      a.events.listen(events.add);
      await a.debugResync();
      await pumpEventQueue();
      expect(reasons, ['failure']);
      expect(p.fox, contains('fox.stop'));
      expect(_lastFail(events).errorCode, 'fox.state');
    });
  });

  group('selection UI', () {
    setUpAll(() {
      LanternPlatform.debugSupported = true;
      LanternPlatform.debugHybridSupported = true;
    });
    tearDownAll(() {
      LanternPlatform.debugSupported = null;
      LanternPlatform.debugHybridSupported = null;
    });

    Widget booth(Widget child) => MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AethoneApp.supportedLocales,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: child,
        );

    Future<void> openSheet(WidgetTester tester, ConnectionStore store) async {
      tester.view.physicalSize = const Size(402 * 3, 874 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(booth(HomeScreen(store: store)));
      await tester.pumpAndSettle();
      final label = AppStrings.forLocale('en').protocolName(store.smartDisplayProtocol);
      await tester.tap(find.text(label).first);
      await tester.pump();
      await tester.pumpAndSettle();
    }

    testWidgets('flag OFF (default): no Fox tile in the sheet', (tester) async {
      final store = ConnectionStore(engine: _Scripted());
      await openSheet(tester, store);
      expect(find.byKey(const ValueKey('proto-sheet-panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('proto-tile-masque')), findsOneWidget);
      expect(find.byKey(const ValueKey('proto-tile-fox')), findsNothing);
      expect(find.textContaining('Experimental'), findsNothing);
    });

    testWidgets('gate visible: one Fox tile labelled Experimental; selecting it commits ProtocolId.fox', (tester) async {
      FoxExperimental.visible.value = true;
      final store = ConnectionStore(engine: _Scripted());
      await openSheet(tester, store);
      expect(find.byKey(const ValueKey('proto-tile-fox')), findsOneWidget);
      expect(find.textContaining('Experimental'), findsWidgets);
      expect(tester.takeException(), isNull); // the panel grew by one row, no overflow
      await tester.tap(find.byKey(const ValueKey('proto-tile-fox')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pumpAndSettle();
      expect(store.selectedProtocol, ProtocolId.fox);
    });
  });
}

class _Scripted extends EngineAdapter {
  final StreamController<EngineEvent> _c = StreamController<EngineEvent>.broadcast();
  @override
  Stream<EngineEvent> get events => _c.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  void bind(EngineConfigSource config) {}
}
