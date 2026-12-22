// Windows Kill Switch stage 2 — the Dart half: the protection channel stays
// OFF on Windows unless the test override is set (public rollout awaits the
// owner's approval), and the startVpn `guardCores` list names exactly the
// child cores a Tunnel session runs (the native guard permits only those).
import 'package:aethone/connection/platform_engine_adapter.dart';
import 'package:aethone/connection/protection_channel.dart';
import 'package:aethone/core/app_assets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ProtectionChannel on Windows', () {
    test('off on Windows by default, on only behind the preview override', () {
      expect(
        ProtectionChannel.supportedOn(
            android: false, windows: true, web: false, windowsPreview: false),
        isFalse,
      );
      expect(
        ProtectionChannel.supportedOn(
            android: false, windows: true, web: false, windowsPreview: true),
        isTrue,
      );
    });

    test('Android unchanged; Linux / web never', () {
      expect(
        ProtectionChannel.supportedOn(
            android: true, windows: false, web: false, windowsPreview: false),
        isTrue,
      );
      expect(
        ProtectionChannel.supportedOn(
            android: false, windows: false, web: false, windowsPreview: true),
        isFalse,
      );
      expect(
        ProtectionChannel.supportedOn(
            android: false, windows: true, web: true, windowsPreview: true),
        isFalse,
      );
    });

    test('the override ships false', () {
      expect(ProtectionChannel.windowsPreviewOverride, isFalse);
    });

    test('a Windows status map parses; lost is an error, never protected', () {
      final s = ProtectionStatus.fromMap(<Object?, Object?>{
        'state': 'error',
        'killSwitch': true,
        'killSwitchSource': 'stored',
        'level': 'app-kill-switch',
        'tunSession': true,
        'tunHold': false,
        'systemExclusions': 'off',
        'alwaysOn': null,
        'lockdown': null,
        'holdReason': null,
        'guard': 'lost',
        'guardLost': true,
        'platform': 'windows',
      })!;
      expect(s.phase, ProtectionPhase.error);
      expect(s.blocking, isFalse);
      final hold = ProtectionStatus.fromMap(<Object?, Object?>{
        'state': 'blocking',
        'killSwitch': true,
        'level': 'app-kill-switch',
        'tunHold': true,
        'holdReason': 'failure',
      })!;
      expect(hold.blocking, isTrue);
      expect(hold.holdReason, 'failure');
      expect(hold.phase, ProtectionPhase.holdingTraffic);
    });
  });

  group('AetherArguments.windowsGuardCores', () {
    List<String> cores({
      ProtocolId? overlay,
      bool externalTor = false,
      bool lantern = false,
      ProtocolId? lanternHybrid,
      bool psiphonHandshake = false,
    }) => AetherArguments.windowsGuardCores(
      overlay: overlay,
      externalTor: externalTor,
      lantern: lantern,
      lanternHybrid: lanternHybrid,
      psiphonHandshake: psiphonHandshake,
    );

    test('a plain WARP tile runs no child core', () {
      expect(cores(), isEmpty);
    });

    test('psiphon family and the handshake-via region run psiphon', () {
      expect(cores(overlay: ProtocolId.psiphonChain), ['psiphon']);
      expect(cores(overlay: ProtocolId.psiphonOnly), ['psiphon']);
      expect(cores(psiphonHandshake: true), ['psiphon']);
    });

    test('in-process Tor runs lyrebird; Tor over WARP runs tor.exe only', () {
      expect(cores(overlay: ProtocolId.torOnly), ['lyrebird']);
      expect(cores(overlay: ProtocolId.torReverse, externalTor: false), ['lyrebird']);
      expect(cores(overlay: ProtocolId.torChain, externalTor: true), ['tor']);
    });

    test('Lantern and its hybrids run lantern', () {
      expect(cores(lantern: true), ['lantern']);
      expect(cores(lanternHybrid: ProtocolId.lanternChain), ['lantern']);
    });
  });
}
