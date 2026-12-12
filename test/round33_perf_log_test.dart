// r33 — Windows CPU/RAM round + «Tor over WARP» log fix.
//  * tor.exe's own output is tagged `[tor]` and its torrc `Log` severity
//    follows the user's log settings (notice / info / debug);
//  * EngineLogLine levels follow tor's severity tags;
//  * the store no longer notifies its listeners for a log line;
//  * AppActivity: desktop-only gating, Android untouched;
//  * the runner sizes the core's tokio runtime and writes tor lines whole.
import 'dart:io';

import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/tor_exe.dart';
import 'package:aethone/core/app_activity.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('tor.exe log level', () {
    test('torrcLogLevel follows the user log settings', () {
      expect(
        TorExe.torrcLogLevel(core: CoreLogLevel.info, tor: TorLogLevel.info),
        'notice',
      );
      expect(
        TorExe.torrcLogLevel(core: CoreLogLevel.debug, tor: TorLogLevel.info),
        'info',
      );
      expect(
        TorExe.torrcLogLevel(core: CoreLogLevel.trace, tor: TorLogLevel.info),
        'info',
      );
      expect(
        TorExe.torrcLogLevel(core: CoreLogLevel.info, tor: TorLogLevel.debug),
        'info',
      );
      expect(
        TorExe.torrcLogLevel(core: CoreLogLevel.info, tor: TorLogLevel.trace),
        'debug',
      );
    });

    TorExeSettings settings(String level) => TorExeSettings(
          socksPort: 1820,
          upstreamSocksPort: 1819,
          dataDir: r'C:\d',
          logLevel: level,
        );

    test('the torrc carries the picked severity (default notice)', () {
      expect(
        TorRc.build(const TorExeSettings(
          socksPort: 1820,
          upstreamSocksPort: 1819,
          dataDir: r'C:\d',
        )),
        contains('Log notice stdout\n'),
      );
      expect(TorRc.build(settings('info')), contains('Log info stdout\n'));
      expect(TorRc.build(settings('debug')), contains('Log debug stdout\n'));
      // never an arbitrary token in the torrc
      expect(
        TorRc.build(settings('info file C:/x')),
        contains('Log notice stdout\n'),
      );
    });

    test('levelOf maps tor severities', () {
      expect(TorExe.levelOf('[tor] Dec 12 [warn] x'), 'warn');
      expect(TorExe.levelOf('[tor] Dec 12 [err] x'), 'error');
      expect(TorExe.levelOf('[tor] Dec 12 [debug] x'), 'debug');
      expect(TorExe.levelOf('[tor] Dec 12 [notice] Bootstrapped 5%'), 'info');
      expect(TorExe.levelOf('[tor.exe] started (pid 7)'), 'info');
    });
  });

  group('AppActivity', () {
    tearDown(() {
      AppActivity.debugDesktop = null;
      AppActivity.foreground.value = true;
      AppActivity.mobileVisible.value = true;
    });

    test('2.5.0 mobile: paused/hidden clears mobileVisible, inactive keeps '
        'it (system dialogs), resumed restores it', () {
      AppActivity.debugDesktop = false;
      AppActivity.onLifecycle(AppLifecycleState.inactive);
      expect(AppActivity.mobileVisible.value, isTrue);
      AppActivity.onLifecycle(AppLifecycleState.paused);
      expect(AppActivity.mobileVisible.value, isFalse);
      expect(AppActivity.loopsAllowed, isTrue); // decorative gate unchanged
      AppActivity.onLifecycle(AppLifecycleState.resumed);
      expect(AppActivity.mobileVisible.value, isTrue);
    });

    test('Android/test hosts: lifecycle never gates', () {
      AppActivity.debugDesktop = false;
      AppActivity.onLifecycle(AppLifecycleState.inactive);
      expect(AppActivity.foreground.value, isTrue);
      AppActivity.onLifecycle(AppLifecycleState.hidden);
      expect(AppActivity.loopsAllowed, isTrue);
    });

    test('desktop: foreground only while resumed', () {
      AppActivity.debugDesktop = true;
      AppActivity.onLifecycle(AppLifecycleState.inactive);
      expect(AppActivity.foreground.value, isFalse);
      AppActivity.onLifecycle(AppLifecycleState.hidden);
      expect(AppActivity.loopsAllowed, isFalse);
      AppActivity.onLifecycle(AppLifecycleState.resumed);
      expect(AppActivity.foreground.value, isTrue);
    });

    test('the real-desktop default needs the runner marker', () {
      // flutter test hosts never set AETHONE_DESKTOP_ENGINE.
      expect(AppActivity.isDesktop, isFalse);
    });
  });

  group('sources (native + Dart wiring)', () {
    test('tor output is tagged [tor] and lands in the core log', () {
      final src = File('lib/connection/tor_exe.dart').readAsStringSync();
      expect(src, contains("_log('[tor] \$line')"));
      final adapter =
          File('lib/connection/platform_engine_adapter.dart').readAsStringSync();
      expect(adapter, contains('logLevel: TorExe.torrcLogLevel('));
      expect(adapter, contains("invokeMethod<void>('appendCoreLog'"));
    });

    test('appendCoreLog writes one whole line per call', () {
      final ch =
          File('windows/runner/engine_channel_windows.cpp').readAsStringSync();
      expect(ch, contains("line.push_back('\\n');"));
      expect(ch, contains('fwrite(line.data(), 1, line.size(), stderr);'));
    });

    test('the runner sizes the tokio runtime before Dart starts', () {
      final main = File('windows/runner/main.cpp').readAsStringSync();
      final env = main.indexOf('L"TOKIO_WORKER_THREADS"');
      expect(env, greaterThan(0));
      expect(env, lessThan(main.indexOf('flutter::DartProject project')));
    });

    test('the store does not notify for log lines', () {
      final store =
          File('lib/connection/connection_store.dart').readAsStringSync();
      expect(store, contains('if (event is EngineLogLine) return;'));
    });
  });
}
