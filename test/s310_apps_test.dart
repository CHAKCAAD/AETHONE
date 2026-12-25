/// S3.10 (items 5 + 6) — app icons through ONE catalog (Traffic / Data
/// usage share the routing pickers' cache) and «Add app…»: a picked
/// program is persisted, merged once into the list, offered in the
/// pickers (Windows only), and the «Running» filter.
library;

import 'dart:typed_data';

import 'package:aethone/analytics/traffic_client.dart';
import 'package:aethone/connection/app_catalog.dart';
import 'package:aethone/connection/app_tunnel.dart';
import 'package:aethone/features/settings/add_app_button.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _png = Uint8List.fromList(List.filled(8, 1));

class _Channel implements AppCatalogChannel, ExecutablePicker {
  _Channel(this.apps);
  final List<InstalledApp> apps;
  final List<List<String>> asked = [];
  InstalledApp? next;

  @override
  Future<List<InstalledApp>> installedApps() async => apps;

  @override
  Future<Map<String, Uint8List>> appIcons(List<String> packages, int sizePx) async {
    asked.add(packages);
    return {for (final p in packages) if (p.endsWith('.exe')) p: _png};
  }

  @override
  Future<InstalledApp?> pickExecutable() async => next;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    AppCatalog.debugCanPick = null;
    debugDefaultTargetPlatformOverride = null;
  });

  test('custom apps merge once (a scanned path wins) and persist', () async {
    AppCatalog.debugCanPick = true;
    final ch = _Channel(const [
      InstalledApp(packageName: r'C:\Apps\Tool.exe', label: 'Tool', isRunning: true),
    ]);
    final cat = AppCatalog(channel: ch);
    await cat.addCustom(const InstalledApp(packageName: r'c:\apps\tool.exe', label: 'dup'));
    await cat.addCustom(const InstalledApp(packageName: r'D:\Portable\Foo.exe', label: 'Foo'));
    await cat.addCustom(const InstalledApp(packageName: r'D:\Portable\Foo.exe', label: 'Foo'));
    final list = await cat.apps();
    expect(list.map((a) => a.packageName), [r'C:\Apps\Tool.exe', r'D:\Portable\Foo.exe']);
    expect(list.first.isRunning, isTrue);
    expect(list.last.isCustom, isTrue);
    // a fresh catalog (app restart) reads them back
    final again = await AppCatalog(channel: ch).customApps();
    expect(again.map((a) => a.label), ['dup', 'Foo']);
    await cat.removeCustom(r'd:\portable\foo.exe');
    expect((await cat.customApps()).map((a) => a.label), ['dup']);
  });

  test('pickAndAdd: cancel adds nothing; a pick is remembered', () async {
    final ch = _Channel(const []);
    final cat = AppCatalog(channel: ch);
    expect(await cat.pickAndAdd(), isNull);
    ch.next = const InstalledApp(packageName: r'E:\x\Game.exe', label: 'Game');
    final a = await cat.pickAndAdd();
    expect(a?.isCustom, isTrue);
    expect((await cat.customApps()).single.packageName, r'E:\x\Game.exe');
  });

  test('fileLabel: the program name without .exe', () {
    expect(AppCatalog.fileLabel(r'C:\Tools\My App.EXE'), 'My App');
    expect(AppCatalog.fileLabel('/opt/x/tool'), 'tool');
  });

  test('Traffic / Data usage icons come from the shared catalog', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final ch = _Channel(const []);
    final client = TrafficClient()..iconSource = AppCatalog(channel: ch, batchDelay: Duration.zero);
    final b = await client.iconOf(r'c:\program files\app-*\x.exe');
    expect(b, _png);
    expect(await client.iconOf(r'c:\noicon'), isNull);
    expect(ch.asked.expand((e) => e), contains(r'c:\program files\app-*\x.exe'));
  });

  testWidgets('Add app… is built only where a program can be picked', (tester) async {
    Future<void> pump() => tester.pumpWidget(MaterialApp(
          home: Scaffold(body: AddAppButton(onAdded: (_) {})),
        ));
    AppCatalog.debugCanPick = false;
    await pump();
    expect(find.byKey(const ValueKey('add-app-button')), findsNothing);
    AppCatalog.debugCanPick = true;
    await pump();
    expect(find.byKey(const ValueKey('add-app-button')), findsOneWidget);
  });

  testWidgets('Add app…: a pick is reported and confirmed', (tester) async {
    AppCatalog.debugCanPick = true;
    final ch = _Channel(const [])..next = const InstalledApp(packageName: r'E:\p\Z.exe', label: 'Z');
    final cat = AppCatalog(channel: ch);
    InstalledApp? got;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: AddAppButton(catalog: cat, onAdded: (a) => got = a)),
    ));
    await tester.tap(find.byKey(const ValueKey('add-app-button')));
    await tester.pumpAndSettle();
    expect(got?.packageName, r'E:\p\Z.exe');
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });
}
