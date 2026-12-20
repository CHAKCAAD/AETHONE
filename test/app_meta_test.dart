/// v4.22 — meta tests: the version const stays in lockstep with
/// pubspec.yaml, and every AppStrings getter resolves in ALL four locales
/// (a missing key in any table would crash at runtime with the `!`).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:aethone/core/app_meta.dart';
import 'package:aethone/l10n/app_strings.dart';

void main() {
  test('appVersion mirrors pubspec.yaml (single source, two mirrors)', () {
    final pubspec = File('pubspec.yaml').readAsLinesSync();
    final line = pubspec.firstWhere((l) => l.startsWith('version:'));
    final value = line.split(':')[1].trim(); // e.g. 4.22.0+1
    expect(value.startsWith('$appVersion+'), isTrue,
        reason: 'pubspec says $value but the About row renders $appVersion');
    expect(value, '$appVersion+$appBuildNumber',
        reason: 'pubspec says $value but appBuildNumber is $appBuildNumber');
  });

  test('every string getter resolves in all four locales', () {
    final locales = ['fa', 'en', 'ru', 'zh'];
    for (final l in locales) {
      final s = AppStrings.forLocale(l);
      // v4.22 getters — any missing table entry throws here.
      s.subCoreTitle;
      s.expertMode;
      s.expertModeDesc;
      s.appliesNextConnect;
      s.secFragment;
      s.fragOff;
      s.fragStandard;
      s.fragBalanced;
      s.fragAggressive;
      s.fragCustom;
      s.fragOffDesc;
      s.fragStandardDesc;
      s.fragBalancedDesc;
      s.fragAggressiveDesc;
      s.fragCustomDesc;
      s.fragSizeLabel;
      s.fragDelayLabel;
      s.fragSizeHint;
      s.fragDelayHint;
      s.secTls;
      s.tlsVerify;
      s.tlsVerifyDesc;
      s.secTransport;
      s.h2Transport;
      s.h2TransportDesc;
      s.quicV2;
      s.quicV2Desc;
      s.secEngine;
      s.noizeLabel;
      s.noizeDesc;
      s.noizeDefault;
      s.noizeOff;
      s.noizeLight;
      s.noizeFirewall;
      s.noizeBalanced;
      s.noizeGfw;
      s.noizeAggressive;
      s.logLevelLabel;
      s.logInfo;
      s.logDebug;
      s.logTrace;
      s.secRoutes;
      s.routeBlockLabel;
      s.routeBlockHint;
      s.routeDirectLabel;
      s.routeDirectHint;
      s.routesDesc;
      s.routingNone;
      s.secProtocolMode;
      s.protoModeSmart;
      s.smartNote;
      s.coreRowDesc;
      s.secAbout;
      s.appVersionLabel;
      s.telegramRow;
      s.githubRow;
      s.instagramRow;
      s.secNotifications;
      s.notificationsComing;
      s.secAppLanguage;
      s.langSystem;
      s.langDesc;
      s.secHomeLook;
      s.lookOne;
      s.lookTwo;
      s.secMotion;
      s.motionStandard;
      s.motionSmooth;
      s.motionDynamic;
      s.motionMinimal;
      s.animationsOffTitle;
      s.animationsOffDesc;
      s.secKillSwitch;
      s.killSwitchDesc;
      s.secDiagnostics;
      s.secExitLocation;
      s.psiphonLocationDesc;
      s.secFronting;
      s.frontingModeLabel;
      s.frontingAuto;
      s.frontingCdn;
      s.frontingDirect;
      s.frontingAutoDesc;
      s.frontingCdnDesc;
      s.frontingDirectDesc;
      s.cdnSniLabel;
      s.cdnSniHint;
      s.cdnIpsLabel;
      s.cdnIpsHint;
      s.torLocationDesc;
      s.secTorBridges;
      s.bridgesLabel;
      s.bridgesAuto;
      s.bridgesOff;
      s.bridgesAutoDesc;
      s.bridgesOffDesc;
      s.torLogLevelLabel;
      // UI polish 12-11 getters — the ping readout.
      s.pingRefresh;
      s.pingMeasuring;
      s.pingUnavailable;
      s.splashTagline;
      s.splashLoading;
      // v1.1 (SNI round) getters — the core page + the SNI page.
      s.secSni;
      s.sniRowTitle;
      s.sniRowDesc;
      s.sniDesc;
      s.sniPageSub;
      s.sniAppDefaultTag;
      s.sniCoreDefaultTag;
      s.sniCustomTag;
      s.sniSecCustom;
      s.sniCustomLabel;
      s.sniCustomHint;
      s.sniCustomApply;
      s.sniInvalid;
      s.sniSecTest;
      s.sniTestAll;
      s.sniTesting;
      s.sniStop;
      s.sniPickBest;
      s.sniTest;
      s.sniTestDesc;
      s.sniSecList;
      s.sniUntested;
      s.sniHealthy(120);
      s.sniBlocked;
      s.sniTimeout;
      s.sniError;
      s.sniViaCore;
      s.sniViaTls;
      s.sniNoneHealthy;
      s.secScanReuse;
      s.scanReuseOn;
      s.scanReuseOff;
      s.scanReuseOnDesc;
      s.scanReuseOffDesc;
      s.secNetworkAdv;
      s.peerLabel;
      s.peerHint;
      s.peerDesc;
      s.peerInvalid;
      s.chromeFp;
      s.chromeFpDesc;
      s.secTransportAdv;
      // v4.24 getters — the speed test page.
      s.speedTestTitle;
      s.speedPhasePing;
      s.speedPhaseDownload;
      s.speedPhaseUpload;
      s.speedStart;
      s.speedStarted;
      s.speedRestart;
    }
  });

  test('Phase 1.2 × IAPE finalization: the vpnConsentLost strings resolve in '
      'all five locales (tk included)', () {
    for (final l in ['fa', 'en', 'ru', 'zh', 'tk']) {
      final s = AppStrings.forLocale(l);
      expect(s.vpnConsentLostHint, isNotEmpty);
      expect(s.vpnConsentLostDetail, isNotEmpty);
      s.vpnPermissionDeniedHint;
    }
  });

  test('v1.1 core-page strings resolve in all five locales (tk included)',
      () {
    for (final l in ['fa', 'en', 'ru', 'zh', 'tk']) {
      final s = AppStrings.forLocale(l);
      s.secSni;
      s.sniRowTitle;
      s.sniRowDesc;
      s.sniDesc;
      s.sniPageSub;
      s.sniAppDefaultTag;
      s.sniCoreDefaultTag;
      s.sniCustomTag;
      s.sniSecCustom;
      s.sniCustomLabel;
      s.sniCustomHint;
      s.sniCustomApply;
      s.sniInvalid;
      s.sniSecTest;
      s.sniTestAll;
      s.sniTesting;
      s.sniStop;
      s.sniPickBest;
      s.sniTest;
      s.sniTestDesc;
      s.sniSecList;
      s.sniUntested;
      s.sniHealthy(120);
      s.sniBlocked;
      s.sniTimeout;
      s.sniError;
      s.sniViaCore;
      s.sniViaTls;
      s.sniNoneHealthy;
      s.secScanReuse;
      s.scanReuseOn;
      s.scanReuseOff;
      s.scanReuseOnDesc;
      s.scanReuseOffDesc;
      s.secNetworkAdv;
      s.peerLabel;
      s.peerHint;
      s.peerDesc;
      s.peerInvalid;
      s.chromeFp;
      s.chromeFpDesc;
      s.secTransportAdv;
      expect(s.sniHealthy(120), contains('120'));
    }
  });
}
