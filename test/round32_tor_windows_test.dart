// Round 32 (Tor round) — Windows Tor family parity with Android.
//
//  * the reverse family (torReverse «وارپ اور تور», psiphonReverse) joins the
//    `-only` family on the Windows bypass relay: Tor/Psiphon come up first
//    with NO tunnel underneath and dialled straight into the TUN, back into
//    the core's own listener (a self-wait); Android exempts the app uid;
//  * the chain family (torChain «تور اور وارپ», psiphonChain) keeps no relay:
//    it dials the core's own loopback listener (WARP carrier, excluded
//    CIDRs);
//  * the Windows core-log capture points the Win32 standard handles at the
//    pipe, so the Rust core's (and arti's) lines reach core-log.txt.
import 'dart:io';

import 'package:aethone/connection/core_settings.dart';
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('r32 Tor: Windows bypass relay covers the reverse family', () {
    test('torReverse / psiphonReverse take the relay in the Windows tunnel',
        () {
      for (final overlay in [
        ProtocolId.torReverse,
        ProtocolId.psiphonReverse,
        ProtocolId.torOnly,
        ProtocolId.psiphonOnly,
      ]) {
        expect(
          AetherArguments.needsWindowsBypassRelay(
            windows: true,
            tunnel: true,
            overlay: overlay,
          ),
          isTrue,
          reason: '$overlay dials directly before any tunnel exists',
        );
        expect(
          AetherArguments.needsWindowsBypassRelay(
            windows: true,
            tunnel: false,
            overlay: overlay,
          ),
          isFalse,
          reason: 'proxy mode has no TUN to escape',
        );
        expect(
          AetherArguments.needsWindowsBypassRelay(
            windows: false,
            tunnel: true,
            overlay: overlay,
          ),
          isFalse,
          reason: 'Android/Linux exempt the app uid instead',
        );
      }
    });

    test('the chain family and plain modes never take it', () {
      for (final overlay in <ProtocolId?>[
        null,
        ProtocolId.torChain,
        ProtocolId.psiphonChain,
      ]) {
        expect(
          AetherArguments.needsWindowsBypassRelay(
            windows: true,
            tunnel: true,
            overlay: overlay,
          ),
          isFalse,
          reason: '$overlay dials the core loopback / the excluded WARP CIDRs',
        );
      }
    });

    test('a reverse build + the relay carries exactly ONE --upstream, even '
        'with a user upstream configured (the reverse family owns '
        'AETHER_UPSTREAM; lib.rs re-points it at tor once tor is up)', () {
      for (final overlay in [ProtocolId.torReverse, ProtocolId.psiphonReverse]) {
        // The adapter's walk: the relay REPLACES the user's upstream.
        final args = AetherArguments.withoutUpstream(
          AetherArguments.build(
            protocol: ProtocolId.masque,
            chain: overlay,
            core: CoreSettings(upstreamProxy: 'socks5://10.0.0.9:1080'),
            filesDir: r'C:\Users\U\AppData\Roaming\aethone',
            nativeLibraryDir: r'C:\Program Files\AETHONE',
            lyrebirdPath: r'C:\Program Files\AETHONE\lyrebird.exe',
            psiphonPath: r'C:\Program Files\AETHONE\psiphon.exe',
          ),
        )..addAll(AetherArguments.bypassRelayArgs(49731));
        expect(args.where((a) => a == '--upstream').length, 1,
            reason: '$overlay');
        final i = args.indexOf('--upstream');
        expect(args[i + 1], 'socks5://127.0.0.1:49731');
        expect(args, isNot(contains('socks5://10.0.0.9:1080')));
      }
    });

    test('in-process torChain (the builder default — Android/Linux) keeps '
        'its lyrebird PT and tor dir, Windows-style paths verbatim', () {
      final args = AetherArguments.build(
        protocol: ProtocolId.masque,
        chain: ProtocolId.torChain,
        filesDir: r'C:\Users\Ünïcode User\AppData\Roaming\aethone',
        nativeLibraryDir: r'C:\Program Files\AETHONE',
        lyrebirdPath: r'C:\Program Files\AETHONE\lyrebird.exe',
      );
      expect(args, contains('--tor'));
      expect(args, isNot(contains('--upstream')));
      expect(
        args,
        containsAllInOrder([
          '--tor-pt',
          r'obfs4=C:\Program Files\AETHONE\lyrebird.exe',
        ]),
      );
      expect(
        args,
        containsAllInOrder([
          '--tor-dir',
          r'C:\Users\Ünïcode User\AppData\Roaming\aethone/aether/tor-state',
        ]),
      );
    });
  });

  group('Tor over WARP on Windows: aether is the WARP leg only', () {
    test('externalTor torChain: no --tor, no tor PT / --tor-dir; 1819 bound',
        () {
      final args = AetherArguments.build(
        protocol: ProtocolId.masque,
        chain: ProtocolId.torChain,
        filesDir: r'C:\Users\Ünïcode User\AppData\Roaming\aethone',
        nativeLibraryDir: r'C:\Program Files\AETHONE',
        lyrebirdPath: r'C:\Program Files\AETHONE\lyrebird.exe',
        externalTor: true,
      );
      expect(args, isNot(contains('--tor')));
      expect(args, isNot(contains('--tor-pt')));
      expect(args, isNot(contains('--tor-dir')));
      expect(args, isNot(contains('--upstream')));
      expect(args, containsAllInOrder(['--bind', '127.0.0.1:1819']));
      expect(args, containsAllInOrder(['--protocol', 'masque']));
      // and the Windows walk is the one that asks for it.
      expect(
        AetherArguments.usesExternalTor(
          windows: true,
          overlay: ProtocolId.torChain,
        ),
        isTrue,
      );
      expect(
        AetherArguments.usesExternalTor(
          windows: false,
          overlay: ProtocolId.torChain,
        ),
        isFalse,
      );
    });
  });

  group('r32 Tor: Windows core-log capture reaches the Rust core', () {
    final src = File('desktop_shared/desktop_engine.cpp').readAsStringSync();
    final start = src.indexOf('void InstallCoreLogCapture()');
    final body = src.substring(start, src.indexOf('\n}\n', start));

    test('the Win32 standard handles are pointed at the capture pipe', () {
      expect(start, greaterThan(0));
      expect(body, contains('SetStdHandle(STD_ERROR_HANDLE'));
      expect(body, contains('SetStdHandle(STD_OUTPUT_HANDLE'));
      // after the CRT fds are redirected (the handles come from fd 1/2).
      expect(body.indexOf('SetStdHandle(STD_ERROR_HANDLE'),
          greaterThan(body.indexOf('_dup2(write_fd, 2)')));
      expect(body, contains('_get_osfhandle(2)'));
    });
  });
}
