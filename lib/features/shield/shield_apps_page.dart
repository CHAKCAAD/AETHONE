/// Family Shield — app restrictions (level 3) of the active profile. The
/// app list is the device's launchable apps (`installedApps` on the engine
/// channel); the restricted set is the native `appRestrictions` answer.
library;

import 'package:flutter/material.dart';

import '../../connection/app_tunnel.dart';
import '../../connection/connection_store.dart';
import '../../connection/platform_engine_adapter.dart';
import '../../core/app_assets.dart';
import '../../l10n/app_strings.dart';
import '../../shield/shield_controller.dart';
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import 'shield_widgets.dart';

class ShieldAppsPage extends StatefulWidget {
  const ShieldAppsPage({super.key, required this.store, required this.controller, this.loadApps});

  final ConnectionStore store;
  final ShieldController controller;

  /// test seam; the app reads PlatformEngineAdapter.installedApps
  final Future<List<InstalledApp>> Function()? loadApps;

  @override
  State<ShieldAppsPage> createState() => _ShieldAppsPageState();
}

class _ShieldAppsPageState extends State<ShieldAppsPage> {
  List<InstalledApp>? _apps;
  String _query = '';

  ShieldController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
    _c.loadAppRestrictions();
    (widget.loadApps ?? PlatformEngineAdapter.installedApps)().then((a) {
      if (mounted) setState(() => _apps = a);
    });
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _set(String pkg, bool on) async {
    final t = AppStrings.of(context);
    final a = await _c.restrictApp(shieldUnlocker(context, _c, widget.store), pkg, on);
    if (mounted) shieldToast(context, shieldAnswerText(t, a));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return SubPageFrame(
      store: widget.store,
      title: t.fsNavApps,
      icon: AppAssets.iconFilter5,
      subtitle: t.fsAppsNote,
      children: () => _body(t),
    );
  }

  List<Widget> _body(AppStrings t) {
    if (_c.activeProfile == null) return [ShieldNote(t.fsNoProfileFirst)];
    final apps = _apps;
    final q = _query.toLowerCase();
    final restricted = _c.restrictedApps;
    final shown = [
      for (final a in apps ?? const <InstalledApp>[])
        if (q.isEmpty || a.label.toLowerCase().contains(q) || a.packageName.toLowerCase().contains(q)) a,
    ]..sort((x, y) {
        final rx = restricted.contains(x.packageName) ? 0 : 1;
        final ry = restricted.contains(y.packageName) ? 0 : 1;
        return rx != ry ? rx - ry : x.label.toLowerCase().compareTo(y.label.toLowerCase());
      });
    // restricted packages that are not (or no longer) installed stay listed
    final missing = [
      for (final p in restricted)
        if (apps != null && !apps.any((a) => a.packageName == p)) p,
    ];
    return [
      if (!_c.status.appBlockingSupported) ...[
        ShieldNote(t.fsAppsUnsupported, icon: AppAssets.iconDangerTriangle),
        const SubSectionGap.betweenRows(),
      ],
      SubSectionCard(
        child: SettingField(
          keyId: 'shield-apps-search',
          label: t.fsAppsRestricted(restricted.length),
          hint: t.fsAppsSearch,
          initial: _query,
          onChanged: (v) => setState(() => _query = v),
        ),
      ),
      const SubSectionGap.betweenRows(),
      SubSectionCard(
        child: apps == null
            ? const SizedBox(height: 40)
            : (shown.isEmpty && missing.isEmpty)
                ? ShieldText(t.fsAppsEmpty, secondary: true)
                : Column(
                    children: [
                      for (var i = 0; i < missing.length; i++) ...[
                        if (i > 0) const SubSectionDivider(),
                        SettingToggleRow(
                          keyId: 'shield-app-${missing[i]}',
                          title: missing[i],
                          value: true,
                          onChanged: (v) => _set(missing[i], v),
                        ),
                      ],
                      for (var i = 0; i < shown.length; i++) ...[
                        if (i > 0 || missing.isNotEmpty) const SubSectionDivider(),
                        SettingToggleRow(
                          keyId: 'shield-app-${shown[i].packageName}',
                          title: shown[i].label.isEmpty ? shown[i].packageName : shown[i].label,
                          description: shown[i].packageName,
                          value: restricted.contains(shown[i].packageName),
                          onChanged: (v) => _set(shown[i].packageName, v),
                        ),
                      ],
                    ],
                  ),
      ),
      const SubSectionGap.cardToHeading(),
      const ShieldPriorityCard(highlight: 3),
    ];
  }
}
