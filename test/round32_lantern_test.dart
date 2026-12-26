/// Round 32 — Lantern on Windows: the platform gate, its localized note,
/// and source checks of the native / CI wiring this host cannot build
/// (the C++ is clang-syntax-checked and host-tested separately:
/// scripts/check_proxy_text.sh runs desktop_shared/tests/lantern_text_test).
library;

import 'dart:io';

import 'package:aethone/connection/lantern_platform.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  tearDown(() => LanternPlatform.debugSupported = null);

  group('r32 LanternPlatform', () {
    test('Android and Windows carry the sidecar; Linux does not', () {
      expect(LanternPlatform.supportedOn(android: true, windows: false), isTrue);
      expect(LanternPlatform.supportedOn(android: false, windows: true), isTrue);
      expect(
        LanternPlatform.supportedOn(android: false, windows: false),
        isFalse,
      );
    });

    test('the debug seam forces the answer', () {
      LanternPlatform.debugSupported = true;
      expect(LanternPlatform.supported, isTrue);
      LanternPlatform.debugSupported = false;
      expect(LanternPlatform.supported, isFalse);
    });

    test('the Android-only gate is gone from the walk', () {
      final src = _read('lib/connection/platform_engine_adapter.dart');
      expect(src, isNot(contains('lantern && !Platform.isAndroid')));
      expect(src, contains('lantern && !LanternPlatform.supported'));
      expect(src, contains("'socksAuthFile': socksAuthFile ?? ''"));
    });

    test('the platform note is localized in fa/en/ru/zh/tk and names '
        'Windows', () {
      final want = {
        'fa': 'ویندوز',
        'en': 'Windows',
        'ru': 'Windows',
        'zh': 'Windows',
        'tk': 'Windows',
      };
      final seen = <String>{};
      want.forEach((lang, mark) {
        final note = AppStrings.forLocale(lang).lanternPlatformNote;
        expect(note, contains(mark), reason: lang);
        seen.add(note);
      });
      expect(seen.length, 5, reason: 'each language has its own text');
      expect(
        _read('lib/l10n/app_strings.dart'),
        isNot(contains('lanternAndroidOnly')),
      );
    });
  });

  group('r32 Lantern native + CI wiring (source checks)', () {
    test('the Windows channel hosts the four Kotlin twins off-thread', () {
      final ch = _read('windows/runner/engine_channel_windows.cpp');
      for (final m in [
        'lanternStart',
        'lanternStop',
        'lanternStatus',
        'lanternControl',
      ]) {
        expect(ch, contains('name == "$m"'), reason: m);
      }
      expect(ch, contains('RunOffPlatformThread'));
      expect(ch, contains('HWND_MESSAGE'));
      expect(ch, contains('"socksAuthFile"'));
      expect(ch, contains('"lanternPath"'));
    });

    test('the sidecar process: own kill-on-close job, one inherited handle, '
        'graceful /shutdown before TerminateProcess', () {
      final src = _read('desktop_shared/lantern_windows.cpp');
      expect(src, contains('JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE'));
      expect(src, contains('CREATE_SUSPENDED'));
      expect(src, contains('PROC_THREAD_ATTRIBUTE_HANDLE_LIST'));
      expect(src, contains('CREATE_NO_WINDOW'));
      expect(src, contains('"/shutdown"'));
      expect(
        src.indexOf('"/shutdown"'),
        lessThan(src.indexOf('TerminateProcess(proc, 1)')),
      );
      expect(src, contains('BCryptGenRandom'));
      expect(_read('desktop_shared/lantern_text.cpp'),
          contains('"--bypass-physical"'));
    });

    test('routing + lifecycle: WFP allow_app, the reaper and shutdown know '
        'lantern.exe', () {
      final eng = _read('desktop_shared/desktop_engine.cpp');
      expect(eng, contains('TomlString(p.lanternBin)'));
      expect(eng, contains('L"lantern.exe"'));
      expect(eng, contains('cached.lanternBin = cached.exeDir + "\\\\lantern.exe"'));
      final shutdown = eng.substring(eng.indexOf('void ShutdownCleanup()'));
      expect(
        shutdown.indexOf('lantern::Stop()'),
        lessThan(shutdown.indexOf('ReapChildCores()')),
      );
      expect(_read('windows/runner/CMakeLists.txt'),
          contains('desktop_shared/lantern_windows.cpp'));
    });

    test('the sidecar bypasses the TUN on Windows (radiance/bypass port + '
        'IP_UNICAST_IF)', () {
      final proxy =
          _read('native/lanternbridge/cmd/lanternsidecar/bypassproxy.go');
      expect(proxy, contains('"127.0.0.1:14985"'));
      final win =
          _read('native/lanternbridge/cmd/lanternsidecar/physical_windows.go');
      expect(win, contains('//go:build windows'));
      expect(win, contains('ipUnicastIf'));
      expect(win, contains('PreferGo: true'));
      final main = _read('native/lanternbridge/cmd/lanternsidecar/main.go');
      expect(main, contains('"bypass-physical"'));
      expect(main, contains('request.Path == "/shutdown"'));
    });

    test('CI builds lantern.exe from the Android pin + socks-auth patch and '
        'ships it through every installer gate', () {
      final wf = _read('.github/workflows/windows-installer.yml');
      expect(wf, contains('bash scripts/build_lantern_windows.sh'));
      expect(wf, contains('needs: [native-windows, lantern-windows, tgproxy-windows]'));
      expect(wf, contains('cp lantern-out/lantern.exe "\$B/lantern.exe"'));
      expect(wf, contains('audit "lantern.exe"'));
      expect(wf, contains('"lantern.exe", "vcruntime140.dll"'));
      expect(wf, contains('LANTERN_GO_VERSION: "1.26.10"'));
      final sh = _read('scripts/build_lantern_windows.sh');
      expect(sh, contains('scripts/radiance-socks-auth.patch'));
      expect(sh, contains('go mod verify'));
      expect(sh, contains('-modfile='));
      expect(sh, contains('GOOS=windows GOARCH=amd64 GOAMD64=v1 CGO_ENABLED=0'));
      // the same tags as the Android build
      final android = _read('scripts/build_lantern.sh');
      final tags = RegExp(r'TAGS="([^"]+)"');
      expect(tags.firstMatch(sh)!.group(1), tags.firstMatch(android)!.group(1));
    });
  });
}
