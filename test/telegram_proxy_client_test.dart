// Telegram Proxy (Windows) — the typed client over aethone/engine:
// status parsing, the state chip rule, link building, the port validator,
// and graceful failure on a runner without the methods / with {"error"}.
import 'dart:convert';

import 'package:aethone/connection/telegram_proxy_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _ch = MethodChannel('aethone/engine');
const _secret = '0123456789abcdef0123456789ABCDEF';

Map<String, Object?> _status({
  String state = 'running',
  String upstream = 'ok',
  String client = 'idle',
  bool quotaBlocked = false,
}) =>
    {
      'enabled': true,
      'state': state,
      'port': 1443,
      'link': 'tg://proxy?server=127.0.0.1&port=1443&secret=dd<redacted>',
      'linkHttps': 'https://t.me/proxy?server=127.0.0.1&port=1443&secret=dd<redacted>',
      'pid': 4242,
      'lastError': '',
      'lastLine': 'listening',
      'upstream': upstream,
      'client': client,
      'statsUp': 1000,
      'statsDown': 2000,
      'restarts': 1,
      'ifIndex': 7,
      'quotaBlocked': quotaBlocked,
      'appId': 'c:\\program files\\aethone\\tgproxy\\aethone-tgproxy.exe',
      'version': '1.12.0+aethone.1',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late Future<Object?> Function(MethodCall) handler;
  final client = TelegramProxyClient(channel: _ch, supportedOverride: true);

  setUp(() {
    calls.clear();
    handler = (c) async => _status();
    messenger.setMockMethodCallHandler(_ch, (c) {
      calls.add(c);
      return handler(c);
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_ch, null));

  group('status parsing', () {
    test('every field of a map answer', () async {
      final s = await client.status();
      expect(s.enabled, isTrue);
      expect(s.state, TgProxyState.running);
      expect(s.port, 1443);
      expect(s.address, '127.0.0.1:1443');
      expect(s.pid, 4242);
      expect(s.upstream, 'ok');
      expect(s.client, 'idle');
      expect(s.statsUp, 1000);
      expect(s.statsDown, 2000);
      expect(s.restarts, 1);
      expect(s.ifIndex, 7);
      expect(s.quotaBlocked, isFalse);
      expect(s.appId, endsWith('aethone-tgproxy.exe'));
      expect(s.version, '1.12.0+aethone.1');
      expect(s.lastLine, 'listening');
      expect(s.portAuto, isNull); // not reported by this runner
      expect(calls.single.method, 'tgProxyStatus');
    });

    test('a JSON-string answer is accepted too', () async {
      handler = (c) async => jsonEncode(_status(state: 'port-conflict'));
      final s = await client.status();
      expect(s.state, TgProxyState.portConflict);
    });

    test('every contract state is known; a new one stays unknown', () {
      const names = {
        'off': TgProxyState.off,
        'starting': TgProxyState.starting,
        'running': TgProxyState.running,
        'degraded': TgProxyState.degraded,
        'crashed': TgProxyState.crashed,
        'blocked': TgProxyState.blocked,
        'port-conflict': TgProxyState.portConflict,
        'missing-binary': TgProxyState.missingBinary,
      };
      names.forEach((k, v) => expect(TgProxyState.parse(k), v));
      expect(TgProxyState.parse('hibernating'), TgProxyState.unknown);
    });

    test('mistyped / missing fields never throw', () {
      final s = TgProxyStatus({'state': 3, 'port': 'x', 'enabled': 'yes'});
      expect(s.state, TgProxyState.unknown);
      expect(s.port, 0);
      expect(s.address, '');
      expect(s.enabled, isFalse);
      expect(s.appId, '');
    });

    test('native addendum keys: crashLoop / retryAt / binaryPresent', () {
      final s = TgProxyStatus({'crashLoop': true, 'retryAt': 1767000000000, 'binaryPresent': false});
      expect(s.crashLoop, isTrue);
      expect(s.retryAt, 1767000000000);
      expect(s.binaryPresent, isFalse);
      expect(TgProxyStatus(const {}).binaryPresent, isNull);
    });

    test('configPort 0 means automatic', () {
      expect(TgProxyStatus({'configPort': 0}).portAuto, isTrue);
      expect(TgProxyStatus({'configPort': 1443}).portAuto, isFalse);
      expect(TgProxyStatus({'portAuto': true, 'configPort': 1443}).portAuto, isTrue);
    });
  });

  group('state chip', () {
    TgProxyChip chip(Map<String, Object?> m) => TgProxyStatus(m.cast<String, dynamic>()).chip;

    test('snapshot: proxy running vs upstream failing — the flapping client flag never says «connected»', () {
      expect(chip(_status()), TgProxyChip.proxyRunning);
      // whether Telegram's traffic flows needs history (TgProxyHealth)
      expect(chip(_status(client: 'connected')), TgProxyChip.proxyRunning);
      expect(chip(_status(client: 'connected', upstream: 'failing')), TgProxyChip.upstreamFailing);
      expect(chip(_status(state: 'degraded')), TgProxyChip.upstreamFailing);
    });

    test('a data-limit block wins over every other state', () {
      expect(chip(_status(state: 'blocked')), TgProxyChip.blockedByLimit);
      expect(chip(_status(state: 'off', quotaBlocked: true)), TgProxyChip.blockedByLimit);
      expect(chip(_status(client: 'connected', quotaBlocked: true)), TgProxyChip.blockedByLimit);
    });

    test('the failure states', () {
      expect(chip(_status(state: 'off')), TgProxyChip.off);
      expect(chip(_status(state: 'starting')), TgProxyChip.starting);
      expect(chip(_status(state: 'crashed')), TgProxyChip.crashed);
      expect(chip(_status(state: 'port-conflict')), TgProxyChip.portConflict);
      expect(chip(_status(state: 'missing-binary')), TgProxyChip.missingBinary);
      expect(chip(_status(state: '???')), TgProxyChip.unknown);
    });
  });

  group('links', () {
    test('tg:// and t.me carry the dd-prefixed lower-case secret', () {
      expect(TgProxyLinks.tg(1443, _secret),
          'tg://proxy?server=127.0.0.1&port=1443&secret=dd0123456789abcdef0123456789abcdef');
      expect(TgProxyLinks.https(2000, _secret),
          'https://t.me/proxy?server=127.0.0.1&port=2000&secret=dd0123456789abcdef0123456789abcdef');
    });

    test('an already dd-prefixed secret is not prefixed twice', () {
      expect(TgProxyLinks.linkSecret('dd$_secret'), 'dd${_secret.toLowerCase()}');
    });

    test('a bad secret or port is refused, never put in a link', () {
      expect(TgProxyLinks.linkSecret('xyz'), isNull);
      expect(TgProxyLinks.linkSecret('${_secret}00'), isNull);
      expect(() => TgProxyLinks.tg(1443, 'nothex'), throwsArgumentError);
      expect(() => TgProxyLinks.tg(0, _secret), throwsArgumentError);
      expect(() => TgProxyLinks.tg(70000, _secret), throwsArgumentError);
    });

    test('the masked link shows no secret', () {
      expect(TgProxyLinks.masked(1443), isNot(contains('0123')));
    });
  });

  test('port input validation', () {
    expect(TgProxyPortInput.parse('1443'), 1443);
    expect(TgProxyPortInput.parse(' 65535 '), 65535);
    for (final bad in ['', '0', '65536', '-1', '14 43', 'abc', '1e3', '123456']) {
      expect(TgProxyPortInput.parse(bad), isNull, reason: bad);
    }
  });

  group('changes', () {
    test('setEnabled / restart / config send exactly the contract args', () async {
      await client.setEnabled(true);
      await client.restart();
      await client.config(port: 0);
      await client.config(regenerateSecret: true);
      expect(calls.map((c) => c.method),
          ['tgProxySetEnabled', 'tgProxyRestart', 'tgProxyConfig', 'tgProxyConfig']);
      expect(calls[0].arguments, {'enabled': true});
      expect(calls[2].arguments, {'port': 0});
      expect(calls[3].arguments, {'regenerateSecret': true});
    });

    test('secret / log / open / appId', () async {
      handler = (c) async => switch (c.method) {
            'tgProxySecret' => {'secret': _secret},
            'tgProxyReadLog' => {'lines': ['a', 3, 'b']},
            'tgProxyOpenTelegram' => {'ok': true},
            'sdmTgProxyAppId' => jsonEncode({'appId': 'c:\\x\\tgproxy\\aethone-tgproxy.exe'}),
            _ => null,
          };
      expect(await client.secret(), _secret);
      expect(await client.readLog(maxLines: 50), ['a', 'b']);
      expect(calls.last.arguments, {'maxLines': 50});
      await client.openTelegram();
      expect(await client.sdmAppId(), 'c:\\x\\tgproxy\\aethone-tgproxy.exe');
    });

    test('open in Telegram failure carries the runner reason', () async {
      handler = (c) async => {'ok': false, 'error': 'no-handler-for-tg'};
      await expectLater(client.openTelegram(),
          throwsA(isA<TgProxyError>().having((e) => e.code, 'code', 'no-handler-for-tg')));
    });
  });

  group('tolerance', () {
    test('an older runner without the method: no-handler, no crash', () async {
      messenger.setMockMethodCallHandler(_ch, null);
      await expectLater(client.status(), throwsA(isA<TgProxyError>().having((e) => e.code, 'code', 'no-handler')));
    });

    test('a refused change: the status map carrying "error" is a failure', () async {
      handler = (c) async => {..._status(), 'error': 'bad-port'};
      await expectLater(client.config(port: 1), throwsA(isA<TgProxyError>().having((e) => e.code, 'code', 'bad-port')));
    });

    test('{"error"} is a failure with the reason', () async {
      handler = (c) async => {'error': 'not-running'};
      await expectLater(client.restart(), throwsA(isA<TgProxyError>().having((e) => e.code, 'code', 'not-running')));
    });

    test('a platform exception / empty / garbage answer', () async {
      handler = (c) async => throw PlatformException(code: 'boom');
      await expectLater(client.status(), throwsA(isA<TgProxyError>().having((e) => e.code, 'code', 'channel')));
      handler = (c) async => null;
      await expectLater(client.status(), throwsA(isA<TgProxyError>().having((e) => e.code, 'code', 'bad-answer')));
      handler = (c) async => '{not json';
      await expectLater(client.status(), throwsA(isA<TgProxyError>().having((e) => e.code, 'code', 'bad-answer')));
      handler = (c) async => {'secret': 'short'};
      await expectLater(client.secret(), throwsA(isA<TgProxyError>()));
    });

    test('unsupported platform calls nothing', () async {
      final off = TelegramProxyClient(channel: _ch, supportedOverride: false);
      await expectLater(off.status(), throwsA(isA<TgProxyError>()));
      expect(calls, isEmpty);
    });
  });

  test('onTgProxyState events reach the stream; bad payloads are dropped', () async {
    final got = <TgProxyStatus>[];
    final sub = client.states.listen(got.add);
    TelegramProxyClient.deliverPlatformEvent(_status(upstream: 'failing'));
    TelegramProxyClient.deliverPlatformEvent('garbage');
    TelegramProxyClient.deliverPlatformEvent(jsonEncode(_status(state: 'off')));
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(got.map((s) => s.chip), [TgProxyChip.upstreamFailing, TgProxyChip.off]);
  });
}
