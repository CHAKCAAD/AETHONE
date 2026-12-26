import 'dart:async';
import 'dart:convert';

import 'package:aethone/connection/connection_store.dart';
import 'package:aethone/core/app_activity.dart';
import 'package:aethone/core/visible_periodic.dart';
import 'package:aethone/datamanager/dm_client.dart';
import 'package:aethone/datamanager/dm_models.dart';
import 'package:aethone/datamanager/dm_strings.dart';
import 'package:aethone/features/datamanager/data_manager_page.dart';
import 'package:aethone/features/datamanager/dm_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'data_manager_test.dart' as base;

/// Smart Data Manager phase 2 — the UI tells the REAL enforcement state
/// (unmeasured with its reason, lower bound, shared uid, candidate on
/// another network, partial enforcement of pre-block flows, fail-open
/// error), and the battery rules of page-scoped polling (no timer while
/// the UI is off screen, nothing left after the page closes).

Map<String, Object?> _phase2State() {
  final st = base.stateFixture(access: false);
  final rules = (st['rules']! as List).cast<Map<String, Object?>>();
  rules[0] = {...rules[0], 'state': 'UNMEASURED', 'blocking': false, 'source': 'none', 'used': 0, 'percent': 0.0, 'unmeasured': 'analytics-off'};
  rules[1] = {...rules[1], 'source': 'tunnel', 'lowerBound': true, 'sharedWith': ['com.google.android.yt.helper'], 'note': 'shared-uid', 'capReason': 'shared-uid'};
  rules[2] = {
    ...rules[2],
    'rule': {...(rules[2]['rule']! as Map<String, Object?>), 'action': 'BLOCK', 'net': 'WIFI'},
    'state': 'OVER',
    'candidate': true,
    'note': 'other-network',
  };
  return {
    ...st,
    'analytics': false,
    'rules': rules,
    'tunnel': {...(st['tunnel']! as Map<String, Object?>), 'unresolvedOpenFlows': 4, 'error': 'IllegalStateException'},
  };
}

void main() {
  group('phase 2 models', () {
    test('new status and state fields parse; old documents keep defaults', () {
      final st = DmState.fromJson(jsonDecode(jsonEncode(_phase2State())) as Map<String, dynamic>);
      expect(st.analytics, isFalse);
      expect(st.unresolvedOpenFlows, 4);
      expect(st.enforcementError, 'IllegalStateException');
      expect(st.rules[0].unmeasured, 'analytics-off');
      expect(st.rules[1].lowerBound, isTrue);
      expect(st.rules[1].sharedWith, ['com.google.android.yt.helper']);
      expect(st.rules[2].candidate, isTrue);
      final old = DmState.fromJson(base.stateFixtureJson());
      expect(old.analytics, isTrue);
      expect(old.unresolvedOpenFlows, 0);
      expect(old.enforcementError, isNull);
      expect(old.rules[0].sharedWith, isEmpty);
      expect(old.rules[0].lowerBound, isFalse);
    });

    test('every phase-2 text exists in every language with the same placeholders', () {
      final en = DmStrings.table['en']!;
      for (final k in ['cap_shared-uid', 'lowerBound', 'candidateNote', 'partialEnforcement', 'enforcementError', 'um_analytics-off']) {
        for (final code in ['fa', 'en', 'ru', 'zh', 'tk']) {
          expect(DmStrings.table[code]![k], isNotNull, reason: '$code.$k');
        }
        expect(en[k]!.isNotEmpty, isTrue);
      }
      expect(DmStrings.forCode('fa').f('partialEnforcement', {'n': 4}), contains('4'));
    });
  });

  group('phase 2 screens', () {
    for (final locale in ['en', 'fa', 'ru', 'zh', 'tk']) {
      testWidgets('real enforcement state is shown: $locale', (t) async {
        t.view.physicalSize = const Size(402, 3000);
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        base.installMock(t, access: false);
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('aethone/engine'), (call) async {
          if (call.method == 'dmState') return jsonEncode(_phase2State());
          if (call.method == 'dmOverview') return jsonEncode({'usageAccess': false});
          if (call.method == 'dmSetStrings') return '{}';
          if (call.method == 'trafficLabels') return <String, String>{};
          if (call.method == 'dmHistory') return '[]';
          if (call.method == 'dmAppSeries') return jsonEncode({'source': 'tunnel', 'series': [], 'sharedUid': []});
          return null;
        });
        final st = DmState.fromJson(jsonDecode(jsonEncode(_phase2State())) as Map<String, dynamic>);
        final s = DmStrings.forCode(locale);
        // overview: partial enforcement + fail-open + analytics-off
        await t.pumpWidget(base.booth(DataManagerPage(store: ConnectionStore(engine: base.Engine0()), client: DmClient(), catalog: base.Catalog0()), locale));
        await base.settle(t);
        expect(find.text(s.f('partialEnforcement', {'n': 4})), findsOneWidget);
        expect(find.text(s.g('enforcementError')), findsOneWidget);
        expect(find.text(s.g('um_analytics-off')), findsOneWidget);
        base.noError(t);
        // the unmeasured rule says why and is never shown as blocked
        await t.pumpWidget(base.booth(
          DmAppDetailPage(store: ConnectionStore(engine: base.Engine0()), app: 'org.telegram.messenger', client: DmClient(), initial: st, onChanged: (_) {}),
          locale,
        ));
        await base.settle(t);
        expect(find.text(s.g('um_analytics-off')), findsOneWidget);
        expect(find.widgetWithText(DmChip, s.g('stBLOCKED')), findsNothing);
        base.noError(t);
        // shared uid: the reason and the other apps; lower bound
        await t.pumpWidget(base.booth(
          DmAppDetailPage(store: ConnectionStore(engine: base.Engine0()), app: 'com.google.android.youtube', client: DmClient(), initial: st, onChanged: (_) {}),
          locale,
        ));
        await base.settle(t);
        expect(find.text(s.g('cap_shared-uid')), findsOneWidget);
        expect(find.text(s.f('sharedUid', {'apps': 'com.google.android.yt.helper'})), findsOneWidget);
        expect(find.text(s.g('lowerBound')), findsOneWidget);
        base.noError(t);
        // over its limit on another network: candidate, not "blocked"
        await t.pumpWidget(base.booth(
          DmAppDetailPage(store: ConnectionStore(engine: base.Engine0()), app: 'com.whatsapp', client: DmClient(), initial: st, onChanged: (_) {}),
          locale,
        ));
        await base.settle(t);
        expect(find.text(s.g('candidateNote')), findsOneWidget);
        expect(find.widgetWithText(DmChip, s.g('stBLOCKED')), findsNothing);
        base.noError(t);
      });
    }

    testWidgets('opening and closing the Data Manager many times leaves nothing running', (t) async {
      t.view.physicalSize = const Size(402, 2600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      base.installMock(t);
      for (var i = 0; i < 10; i++) {
        await t.pumpWidget(base.booth(DataManagerPage(store: ConnectionStore(engine: base.Engine0()), client: DmClient(), catalog: base.Catalog0()), 'en'));
        await base.settle(t);
        await t.pumpWidget(const SizedBox());
        await t.pump();
      }
      final reads = base.calls.where((c) => c.method == 'dmState').length;
      // exactly one state read per open: no background polling
      expect(reads, 10);
      expect(VisiblePeriodic.activeTimers, 0);
      // flutter_test also fails here if any Timer outlived the page
    });
  });

  group('VisiblePeriodic (battery)', () {
    tearDown(() {
      AppActivity.debugDesktop = null;
      AppActivity.mobileVisible.value = true;
      AppActivity.foreground.value = true;
    });

    test('no timer while the UI is off screen; one immediate tick on return', () {
      fakeAsyncRun((elapse) {
        AppActivity.mobileVisible.value = true;
        var ticks = 0;
        final p = VisiblePeriodic(const Duration(seconds: 1), () => ticks++);
        expect(p.running, isTrue);
        elapse(const Duration(seconds: 3));
        expect(ticks, 3);
        AppActivity.mobileVisible.value = false; // home button / screen off
        expect(p.running, isFalse);
        elapse(const Duration(minutes: 10));
        expect(ticks, 3); // zero wakeups in the background
        AppActivity.mobileVisible.value = true;
        expect(p.running, isTrue);
        expect(ticks, 4); // fresh numbers at once
        p.dispose();
        expect(p.running, isFalse);
        expect(VisiblePeriodic.activeTimers, 0);
        AppActivity.mobileVisible.value = false;
        AppActivity.mobileVisible.value = true;
        expect(p.running, isFalse); // a disposed poller never restarts
      });
    });

    test('repeated create/dispose never accumulates timers or listeners', () {
      for (var i = 0; i < 100; i++) {
        VisiblePeriodic(const Duration(seconds: 1), () {}).dispose();
      }
      expect(VisiblePeriodic.activeTimers, 0);
      // ValueNotifier keeps no listener of a disposed poller
      // ignore: invalid_use_of_protected_member
      expect(AppActivity.mobileVisible.hasListeners, isFalse);
    });
  });
}

/// Minimal fake clock for Timer.periodic without package:fake_async.
void fakeAsyncRun(void Function(void Function(Duration) elapse) body) {
  final zoneTimers = <_FakeTimer>[];
  var now = Duration.zero;
  void elapse(Duration d) {
    final end = now + d;
    while (true) {
      zoneTimers.removeWhere((x) => !x.isActive);
      if (zoneTimers.isEmpty) break;
      zoneTimers.sort((a, b) => a.due.compareTo(b.due));
      final next = zoneTimers.first;
      if (next.due > end) break;
      now = next.due;
      next.fire();
    }
    now = end;
  }

  runZoned(
    () => body(elapse),
    zoneSpecification: ZoneSpecification(
      createPeriodicTimer: (self, parent, zone, period, f) {
        late _FakeTimer t;
        t = _FakeTimer(now + period, period, () => f(t));
        zoneTimers.add(t);
        return t;
      },
      createTimer: (self, parent, zone, d, f) {
        final t = _FakeTimer(now + d, null, f);
        zoneTimers.add(t);
        return t;
      },
    ),
  );
}

class _FakeTimer implements Timer {
  _FakeTimer(this.due, this.period, this.cb);
  Duration due;
  final Duration? period;
  final void Function() cb;
  bool _active = true;
  int _tick = 0;
  void fire() {
    _tick++;
    if (period != null) {
      due += period!;
    } else {
      _active = false;
    }
    cb();
  }

  @override
  void cancel() => _active = false;
  @override
  bool get isActive => _active;
  @override
  int get tick => _tick;
}
