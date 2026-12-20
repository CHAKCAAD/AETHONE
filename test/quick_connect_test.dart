// v1.0.1 — the phone surfaces' quick-connect delegation (the home-screen
// widget's «اتصال» button and the QS tile): those surfaces launch
// MainActivity with the quick-connect extra, the activity parks the ask in
// its companion, and the shell PULLS it over the engine channel
// (`takeQuickConnect`) — routing it into the store's normal single-flight
// connect, exactly like the in-app button. The ask is consumed even when
// the wizard owns the first run (never left armed for a later resume).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/app.dart';
import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/connection/connection_state.dart';
import 'package:aethone/connection/engine.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/quick_connect.dart';

/// Records connect() calls without running a walk.
class _RecordingEngine implements EngineAdapter {
  final StreamController<EngineEvent> _controller =
      StreamController<EngineEvent>.broadcast();

  int connects = 0;
  int disconnects = 0;

  /// When set, connect() stays in flight until it completes (a walk).
  Completer<void>? hold;

  void emit(EngineEvent e) => _controller.add(e);

  @override
  void bind(EngineConfigSource config) {}

  @override
  Stream<EngineEvent> get events => _controller.stream;

  @override
  Future<void> connect() async {
    connects++;
    final h = hold;
    if (h != null) await h.future;
  }

  @override
  Future<void> disconnect() async {
    disconnects++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The shell pulls twice on a cold start (initState + the first resumed
  // tick); the mock answers "true" exactly ONCE, then false — the ask is
  // consumed by whoever pulls first.
  void mockChannel({required int truePulls}) {
    var served = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('aethone/engine'), (
          call,
        ) async {
          if (call.method == 'takeQuickConnect') {
            served++;
            return <String, Object?>{'connect': served <= truePulls};
          }
          if (call.method == 'widgetState') return null;
          throw MissingPluginException('unmocked: ${call.method}');
        });
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('aethone/engine'), null);
  });

  testWidgets(
    'an armed quick-connect ask routes into the store connect (once)',
    (tester) async {
      tester.view.physicalSize = const Size(402 * 3, 874 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = _RecordingEngine();
      final store = ConnectionStore(engine: engine);
      store.onboardingComplete = true; // the shell owns the connect
      mockChannel(truePulls: 1);

      await tester.pumpWidget(AethoneApp(store: store));
      // The armed ask lands the home screen in `starting`, which plays the
      // repeating scan halo — bounded pumps, never pumpAndSettle (v4.11
      // discipline).
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        engine.connects,
        1,
        reason: 'the widget/tile ask must run the normal connect flow',
      );
    },
  );

  testWidgets('a consumed ask behind the wizard never connects', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final engine = _RecordingEngine();
    final store = ConnectionStore(engine: engine);
    store.onboardingComplete = false; // the wizard owns the first run
    mockChannel(truePulls: 1);

    await tester.pumpWidget(AethoneApp(store: store));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(
      engine.connects,
      0,
      reason: 'the wizard owns the first run — consumed, not armed',
    );
  });

  testWidgets('no ask, no connect (the everyday cold start)', (tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final engine = _RecordingEngine();
    final store = ConnectionStore(engine: engine);
    store.onboardingComplete = true;
    mockChannel(truePulls: 0);

    await tester.pumpWidget(AethoneApp(store: store));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(engine.connects, 0);
  });

  // ---------------------------------------------------------------------
  // fix/quick-connect-cold-start — the REAL native contract.
  //
  // MainActivity answers `takeQuickConnect` with the contract map
  // {connect: Boolean} (QuickConnectHandoff.take() — an atomic
  // test-and-clear). The v2.1.0 cold-start pull in main() read a bare
  // bool: the cast threw an unhandled Future error AFTER the flag had been
  // cleared natively, so the tile/widget cold-start connect was lost
  // (Redmi, 2026-12-16 16:19:01). The fake below mirrors the native side
  // exactly: a pending flag, cleared on read, answered as the map.
  // ---------------------------------------------------------------------

  group('QuickConnectContract.parseAnswer — the only reader', () {
    test('the real Kotlin map with connect=true is a request', () {
      expect(
        QuickConnectContract.parseAnswer(<Object?, Object?>{'connect': true}),
        isTrue,
      );
      expect(
        QuickConnectContract.parseAnswer(<String, Object?>{'connect': true}),
        isTrue,
      );
    });
    test('connect=false is no request', () {
      expect(
        QuickConnectContract.parseAnswer(<Object?, Object?>{'connect': false}),
        isFalse,
      );
    });
    test('null / non-map / missing key / wrong type are no request', () {
      expect(QuickConnectContract.parseAnswer(null), isFalse);
      expect(
        QuickConnectContract.parseAnswer(true),
        isFalse,
        reason: 'a bare bool is not the contract',
      );
      expect(QuickConnectContract.parseAnswer('connect'), isFalse);
      expect(QuickConnectContract.parseAnswer(1), isFalse);
      expect(QuickConnectContract.parseAnswer(<Object?>[true]), isFalse);
      expect(QuickConnectContract.parseAnswer(<Object?, Object?>{}), isFalse);
      expect(
        QuickConnectContract.parseAnswer(<Object?, Object?>{'other': true}),
        isFalse,
      );
      expect(
        QuickConnectContract.parseAnswer(<Object?, Object?>{'connect': 'true'}),
        isFalse,
      );
      expect(
        QuickConnectContract.parseAnswer(<Object?, Object?>{'connect': 1}),
        isFalse,
      );
      expect(
        QuickConnectContract.parseAnswer(<Object?, Object?>{'connect': null}),
        isFalse,
      );
    });
  });

  group('PlatformEngineAdapter.takeQuickConnect over the channel', () {
    Future<bool> takeWith(Future<Object?> Function(MethodCall) answer) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('aethone/engine'),
            answer,
          );
      return PlatformEngineAdapter.takeQuickConnect();
    }

    test('the method name is the contract one', () async {
      final seen = <String>[];
      await takeWith((call) async {
        seen.add(call.method);
        return <String, Object?>{'connect': false};
      });
      expect(seen, [QuickConnectContract.takeMethod]);
      expect(QuickConnectContract.takeMethod, 'takeQuickConnect');
    });
    test('Map connect=true → true', () async {
      expect(
        await takeWith((_) async => <String, Object?>{'connect': true}),
        isTrue,
      );
    });
    test('Map connect=false → false', () async {
      expect(
        await takeWith((_) async => <String, Object?>{'connect': false}),
        isFalse,
      );
    });
    test('null / bare bool / garbage / missing key / wrong type → false, never throws', () async {
      expect(await takeWith((_) async => null), isFalse);
      expect(await takeWith((_) async => true), isFalse);
      expect(await takeWith((_) async => 'garbage'), isFalse);
      expect(await takeWith((_) async => <String, Object?>{}), isFalse);
      expect(
        await takeWith((_) async => <String, Object?>{'connect': 'yes'}),
        isFalse,
      );
    });
    test('PlatformException → false, never throws', () async {
      expect(
        await takeWith((_) async => throw PlatformException(code: 'boom')),
        isFalse,
      );
    });
    test(
      'no native method (desktop runners: NotImplemented) → false',
      () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('aethone/engine'),
              null,
            );
        expect(await PlatformEngineAdapter.takeQuickConnect(), isFalse);
        expect(
          await takeWith((_) async => throw MissingPluginException('n/a')),
          isFalse,
        );
      },
    );
  });

  group('QuickConnectConsumer — one request, one connect', () {
    late _RecordingEngine engine;
    late ConnectionStore store;
    late _NativeQuickConnect native;

    setUp(() {
      engine = _RecordingEngine();
      store = ConnectionStore(engine: engine)..onboardingComplete = true;
      native = _NativeQuickConnect();
    });

    QuickConnectConsumer consumer() =>
        QuickConnectConsumer(store: store, take: native.take);

    test('a pending request connects; the next pulls are empty', () async {
      native.arm();
      final c = consumer();
      expect(await c.consume(), isTrue);
      expect(await c.consume(), isFalse);
      expect(await c.consume(), isFalse);
      await pumpEventQueue();
      expect(engine.connects, 1);
      expect(native.pending, isFalse);
    });

    test('no request → no connect', () async {
      expect(await consumer().consume(), isFalse);
      await pumpEventQueue();
      expect(engine.connects, 0);
    });

    test(
      'concurrent pulls (cold start + resume + poke) → exactly one connect',
      () async {
        native.arm();
        final c = consumer();
        final results = await Future.wait([
          c.consume(),
          c.consume(),
          c.consume(),
        ]);
        await pumpEventQueue();
        expect(results.where((r) => r).length, 1);
        expect(engine.connects, 1);
      },
    );

    test('a take that throws → no connect, no error', () async {
      final c = QuickConnectConsumer(
        store: store,
        take: () async => throw PlatformException(code: 'boom'),
      );
      expect(await c.consume(), isFalse);
      await pumpEventQueue();
      expect(engine.connects, 0);
    });

    test(
      'already starting/connecting → the request is consumed, no second walk',
      () async {
        engine.hold = Completer<void>();
        unawaited(store.connect()); // the in-app button's walk is in flight
        await pumpEventQueue();
        expect(engine.connects, 1);
        native.arm();
        expect(await consumer().consume(), isFalse);
        engine.emit(const EngineStateChanged(VpnState.connecting));
        await pumpEventQueue();
        native.arm();
        expect(await consumer().consume(), isFalse);
        expect(native.pending, isFalse, reason: 'consumed, never left armed');
        await pumpEventQueue();
        expect(engine.connects, 1);
        engine.hold!.complete();
      },
    );

    test('already connected → no duplicate connect', () async {
      await store.connect();
      engine.emit(const EngineStateChanged(VpnState.connecting));
      engine.emit(const EngineStateChanged(VpnState.connected));
      await pumpEventQueue();
      expect(store.state, VpnState.connected);
      native.arm();
      expect(await consumer().consume(), isFalse);
      await pumpEventQueue();
      expect(engine.connects, 1);
    });

    test('sequential independent requests are each processed', () async {
      final c = consumer();
      native.arm();
      expect(await c.consume(), isTrue);
      await pumpEventQueue();
      expect(engine.connects, 1);
      // The first walk fails — the store is back at a connectable state.
      engine.emit(const EngineStateChanged(VpnState.failed));
      await pumpEventQueue();
      expect(store.state, VpnState.failed);
      native.arm(); // a second, independent tap
      expect(await c.consume(), isTrue);
      await pumpEventQueue();
      expect(engine.connects, 2);
    });

    test('onboarding not complete → consumed, no connect', () async {
      store.onboardingComplete = false;
      native.arm();
      expect(await consumer().consume(), isFalse);
      expect(native.pending, isFalse);
      await pumpEventQueue();
      expect(engine.connects, 0);
    });
  });

  group('the app shell against the real native contract', () {
    Future<(_RecordingEngine, ConnectionStore)> boot(
      WidgetTester tester,
      _NativeQuickConnect native,
    ) async {
      tester.view.physicalSize = const Size(402 * 3, 874 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      native.install();
      final engine = _RecordingEngine();
      final store = ConnectionStore(engine: engine);
      store.onboardingComplete = true;
      await tester.pumpWidget(AethoneApp(store: store));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));
      return (engine, store);
    }

    Future<void> resume(WidgetTester tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 100));
    }

    for (final surface in ['QS tile', 'home widget']) {
      testWidgets('cold start from the $surface → exactly one connect', (
        tester,
      ) async {
        // MainActivity.onCreate armed the request before the Dart
        // entrypoint ran (same native path for both surfaces — their
        // intents are pinned by QuickConnectHandoffRobolectricTest).
        final native = _NativeQuickConnect()..arm();
        final (engine, _) = await boot(tester, native);
        await resume(tester); // the first resumed tick pulls again
        await resume(tester);
        expect(
          engine.connects,
          1,
          reason: 'the $surface cold-start request must connect once',
        );
        expect(native.pending, isFalse);
        expect(native.pulls, greaterThanOrEqualTo(2));
      });

      testWidgets(
        'warm start from the $surface (onNewIntent poke + resume) → one connect',
        (tester) async {
          final native = _NativeQuickConnect();
          final (engine, _) = await boot(tester, native);
          expect(engine.connects, 0);
          // onNewIntent: arm + poke (the adapter dispatches the native
          // `quickConnect` call to onQuickConnect), then the resume pull.
          native.arm();
          expect(PlatformEngineAdapter.onQuickConnect, isNotNull);
          PlatformEngineAdapter.onQuickConnect!.call();
          await resume(tester);
          await tester.pump(const Duration(milliseconds: 100));
          expect(engine.connects, 1);
          expect(native.pending, isFalse);
        },
      );
    }

    testWidgets(
      'warm start with the poke lost (resume pull only) still connects once',
      (tester) async {
        final native = _NativeQuickConnect();
        final (engine, _) = await boot(tester, native);
        native.arm();
        await resume(tester);
        expect(engine.connects, 1);
      },
    );

    testWidgets(
      'native PlatformException on the cold pull → no error, no connect',
      (tester) async {
        final native = _NativeQuickConnect()..throwOnTake = true;
        final (engine, _) = await boot(tester, native);
        await resume(tester);
        expect(engine.connects, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a bare-bool answer (the pre-fix mismatch) → no error, no connect',
      (tester) async {
        final native = _NativeQuickConnect()
          ..bareBool = true
          ..arm();
        final (engine, _) = await boot(tester, native);
        await resume(tester);
        expect(engine.connects, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('the poke hook is released with the shell', (tester) async {
      final native = _NativeQuickConnect();
      await boot(tester, native);
      expect(PlatformEngineAdapter.onQuickConnect, isNotNull);
      await tester.pumpWidget(const SizedBox());
      expect(PlatformEngineAdapter.onQuickConnect, isNull);
    });
  });
}

/// The native side, exactly: MainActivity's pending flag
/// (QuickConnectHandoff), cleared on read, answered as {connect: bool}.
class _NativeQuickConnect {
  bool pending = false;
  int pulls = 0;
  bool throwOnTake = false;
  bool bareBool = false;

  void arm() => pending = true;

  Map<String, Object?> _takeMap() {
    final ask = pending;
    pending = false;
    return <String, Object?>{QuickConnectContract.connectKey: ask};
  }

  Future<bool> take() async {
    pulls++;
    return QuickConnectContract.parseAnswer(_takeMap());
  }

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('aethone/engine'), (
          call,
        ) async {
          if (call.method == QuickConnectContract.takeMethod) {
            pulls++;
            if (throwOnTake) throw PlatformException(code: 'boom');
            final answer = _takeMap();
            return bareBool ? answer[QuickConnectContract.connectKey] : answer;
          }
          if (call.method == 'widgetState') return null;
          throw MissingPluginException('unmocked: ${call.method}');
        });
  }
}
