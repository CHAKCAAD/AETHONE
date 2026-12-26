// S3.11 item 10 — on Windows no line names Android (and the Windows-only
// wording never reaches Android).

import 'package:aethone/analytics/traffic_strings.dart';
import 'package:aethone/features/settings/updates_page.dart';
import 'package:aethone/l10n/app_strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

final _android = RegExp(r'Android|اندروید|Андроид|安卓', caseSensitive: false);
const _locales = ['fa', 'en', 'ru', 'zh', 'tk'];

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('Windows: the notification line and the unattributed hint never name Android', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    for (final l in _locales) {
      final t = AppStrings.forLocale(l);
      expect(t.notificationsComing, isNot(matches(_android)), reason: l);
      expect(t.notificationsComing, isNotEmpty);
      final ts = TrafficStrings.forCode(l);
      expect(ts.unattributedHint, isNot(matches(_android)), reason: l);
    }
    expect(TrafficStrings.forCode('fa').unattributedHint, contains('ویندوز'));
    expect(TrafficStrings.forCode('en').unattributedHint, contains('Windows'));
  });

  test('Android keeps its own wording (no Windows line there)', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    for (final l in _locales) {
      expect(AppStrings.forLocale(l).notificationsComing, matches(_android), reason: l);
      expect(TrafficStrings.forCode(l).unattributedHint, isNot(contains('Windows')), reason: l);
    }
  });

  test('Windows: hybrid routing limits speak of TUN + System Proxy, not Android', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    for (final l in _locales) {
      final t = AppStrings.forLocale(l);
      expect(t.hybridLimits, isNot(matches(_android)), reason: l);
      expect(t.hybridLimits, contains('TUN'), reason: l);
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    for (final l in _locales) {
      expect(AppStrings.forLocale(l).hybridLimits, matches(_android), reason: l);
    }
  });

  test('Windows: the all-unattributed analytics note names Windows, not Android 10', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    for (final l in _locales) {
      expect(TrafficStrings.forCode(l).android10, isNot(matches(_android)), reason: l);
    }
    expect(TrafficStrings.forCode('fa').android10, contains('ویندوز'));
    for (final l in _locales) {
      expect(TrafficStrings.forCode(l).historyDesc,
          isNot(matches(RegExp(r'phone|گوشی|телефон|手机|telefon', caseSensitive: false))),
          reason: l);
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(TrafficStrings.forCode('en').android10, contains('Android 10'));
  });

  test('Android: the notification line no longer talks about the desktop tray', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    for (final l in _locales) {
      final x = AppStrings.forLocale(l).notificationsComing;
      expect(x, isNot(matches(RegExp(r'tray|desktop|سینی|دسکتاپ|трей|десктоп|托盘|桌面|treý|iş stol', caseSensitive: false))), reason: l);
    }
  });

  test('Windows updater wording: every step in all five locales, no Android / APK', () {
    for (final e in windowsUpdaterStrings.entries) {
      for (final l in _locales) {
        final v = e.value[l];
        expect(v, isNotNull, reason: '${e.key}/$l');
        expect(v, isNotEmpty);
        expect(v, isNot(matches(_android)), reason: '${e.key}/$l');
        expect(v, isNot(contains('APK')), reason: '${e.key}/$l');
      }
    }
    expect(windowsUpdaterStrings.keys,
        containsAll(['verifying', 'verified', 'opening', 'opened', 'note', 'install', 'errInstall', 'errNoAsset', 'errNoChecksum', 'errVersion']));
  });
}
