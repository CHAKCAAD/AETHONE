/// «مسیریابی‌ها» — the routing sub-page (v4.22): the routing-area pick
/// (the status card's own source, IR/TM/RU/CN/None) plus the expert
/// domain lists the pinned core consumes (--route-block/--route-direct,
/// cli.rs L323-324: "never let these reach the network at all" /
/// "send these straight out, bypassing the tunnel").
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../../connection/app_catalog.dart';
import '../../../connection/app_tunnel.dart';
import '../../../connection/hybrid_app_selection.dart';
import '../../../l10n/hybrid_ux_strings.dart';
import 'hybrid_route_widgets.dart';
import 'hybrid_routing_page.dart';
import '../../../connection/connection_store.dart';
import '../../../core/app_assets.dart';
import '../../../core/design_tokens.dart';
import '../../../core/country_names.dart';
import '../../../l10n/app_strings.dart';
import 'app_icon_image.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';
import '../../core/motion.dart';

/// Tests render the hybrid-routing entry off-device (it is Android-only).
@visibleForTesting
bool debugShowHybridRouting = false;

/// Tests render the per-app tunnel section off-device (Android-only).
@visibleForTesting
bool debugShowAppTunnel = false;

class RoutingSettingsPage extends StatelessWidget {
  const RoutingSettingsPage({super.key, required this.store});

  final ConnectionStore store;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;

    // The store keeps null = None; the pills speak the sentinel form.
    final current = store.routingRegion ?? 'none';
    return SubPageFrame(
      store: store,
      title: strings.settingsRouting,
      icon: AppAssets.iconRedo,
      subtitle: strings.settingsRoutingSub,
      children: () => [
        // ---- Section: the routing area ----
        SubSectionHeading(
          icon: AppAssets.iconMap,
          title: strings.settingsRoutingArea,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Round 27 (item 4) — the App language section's flag row
              // (greyscale → colour when picked); «None» is a glyph disc.
              SettingFlagChoices<String>(
                options: [
                  for (final code in const ['ir', 'tm', 'ru', 'cn'])
                    FlagChoice<String>(
                      value: code,
                      // v6 — the names read the ACTIVE LOCALE's own table.
                      label: countryName(code, locale: _lang(context))!,
                      keyId: 'routing-area-$code',
                      flag: code,
                    ),
                  FlagChoice<String>(
                    value: 'none',
                    label: strings.routingNone,
                    keyId: 'routing-area-none',
                    icon: AppAssets.iconCloseCircle,
                  ),
                ],
                selected: current,
                onSelect: (code) => store.setRoutingRegion(
                  code == 'none' ? null : code,
                ),
              ),
              const SubSectionDivider(),
              // v4.41 (round 17, item 3) — the profile now really routes:
              // the picked country's own domains + IP space go DIRECT, the
              // rest tunnels. Stated plainly so the pick is an informed one.
              SettingInfoText(strings.routingAreaDesc),
            ],
          ),
        ),

        // ---- Hybrid routing (hybrid routing UX) — ALWAYS listed on
        // Android: the six hybrid protocols (v1.2: + the Lantern pair), each with its own app picks
        // and an Active / Not active state, so an inactive protocol can be
        // prepared ahead of time (configuring never activates it). ----
        // Windows parity — the same section drives the Windows routing
        // engine (patched zeptun route callback + the system-proxy front).
        if (Platform.isAndroid || Platform.isWindows || debugShowHybridRouting) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconShuffle1,
            title: strings.hybridRouting,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingInfoText(HybridUxStrings.of(context).sectionIntro),
                const SubSectionDivider(),
                for (final p in HybridAppSelection.profiles) ...[
                  HxProfileTile(
                    profile: p,
                    active: HybridAppSelection.activeOf(store.selectedProtocol) == p,
                    chosen: HybridAppSelection.chosenRules(p, store.hybridRulesFor(p)),
                    onTap: () => Navigator.of(context).push(
                      aethPageRoute<void>(
                        style: store.effectiveMotionStyle(context),
                        builder: (_) => HybridRoutingPage(store: store, profile: p),
                      ),
                    ),
                  ),
                  if (p != HybridAppSelection.profiles.last) const SubSectionDivider(),
                ],
              ],
            ),
          ),
        ],

        // ---- Section: direct & blocked routes (expert) ----
        SizedBox(height: 24 * s),
        SubSectionHeading(
          icon: AppAssets.iconFilter5,
          title: strings.secRoutes,
        ),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingField(
                keyId: 'route-block',
                label: strings.routeBlockLabel,
                hint: strings.routeBlockHint,
                initial: store.coreSettings.routeBlock,
                maxLines: 2,
                onChanged: (v) =>
                    store.updateCore((c) => c.routeBlock = v.trim()),
              ),
              const SubSectionDivider(),
              SettingField(
                keyId: 'route-direct',
                label: strings.routeDirectLabel,
                hint: strings.routeDirectHint,
                initial: store.coreSettings.routeDirect,
                maxLines: 2,
                onChanged: (v) =>
                    store.updateCore((c) => c.routeDirect = v.trim()),
              ),
              const SubSectionDivider(),
              SettingInfoText(strings.routesDesc),
            ],
          ),
        ),
        // ---- Section: per-app tunneling (Android, tunnel mode) —
        // v4.42: moved to the END of the page (the owner's decree:
        // «این بخش باید بخش آخر صفحه مسیریابی قرار بگیره»). ----
        // v4.41 (owner round 17, item 4): «قابلیت مثتثنی کردن برنامه ها
        // از تونل در اندروید … دو حالت داشته باشه 1. فقط برنامه های
        // انتخاب شده تونل بشن 2. برنامه های انتخاب شده تونل نشن این
        // قسمت با زبان طراحی اپ هماهنگ باشه». Android only — the TUN's
        // per-app scoping is a VpnService.Builder capability; desktop
        // builds (and tests) hide the section entirely.
        // Windows parity — per-app tunneling on Windows: the flow's owning
        // executable (IP Helper owner tables), applied to the TUN and the
        // System Proxy front alike.
        if (Platform.isAndroid || Platform.isWindows || debugShowAppTunnel) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconCategory,
            title: strings.tunnelApps,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingPills<String>(
                  keyId: 'tunnel-apps-mode',
                  options: [
                    ('all', strings.tunnelAppsModeAll),
                    ('allow', strings.tunnelAppsModeAllow),
                    ('disallow', strings.tunnelAppsModeDisallow),
                  ],
                  selected: store.appTunnelMode.name,
                  onSelect: (name) =>
                      store.setAppTunnelMode(AppTunnelMode.fromName(name)),
                ),
                if (store.appTunnelMode != AppTunnelMode.all) ...[
                  const SubSectionDivider(),
                  _AppPickerList(store: store),
                ],
                const SubSectionDivider(),
                SettingInfoText(Platform.isWindows
                    ? strings.tunnelAppsDescWindows
                    : strings.tunnelAppsDesc),
              ],
            ),
          ),
        ],

        SizedBox(height: 16 * s),
        SettingInfoText(strings.appliesNextConnect),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// v4.41 (round 17, item 4) — the per-app tunneling picker: the launchable
// apps as checkable rows in the settings cards' own language (rounded
// rows, selected = the accent-green tile + the Tick glyph, exactly like
// the pill selection semantics).
// ---------------------------------------------------------------------------

class _AppPickerList extends StatefulWidget {
  const _AppPickerList({required this.store});

  final ConnectionStore store;

  @override
  State<_AppPickerList> createState() => _AppPickerListState();
}

/// Round 25 (item 9) — the list loads FIRST (labels + packages), each
/// visible row then asks [AppCatalog] for its icon (batched, cached,
/// rendered natively off the main thread). The rows live in a bounded,
/// lazily built list so a phone with hundreds of apps only decodes the
/// icons on screen.
class _AppPickerListState extends State<_AppPickerList> {
  List<InstalledApp>? _apps;
  bool _failed = false;
  String _query = '';

  static const double _rowH = 60;
  static const int _visibleRows = 7;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final apps = await AppCatalog.instance.apps();
      if (mounted) setState(() => _apps = apps);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final apps = _apps;
    if (apps == null) {
      return SettingInfoText(
        _failed ? strings.tunnelAppsLoadFailed : strings.tunnelAppsLoading,
      );
    }
    if (apps.isEmpty) {
      return SettingInfoText(strings.tunnelAppsLoadFailed);
    }
    final q = _query.trim().toLowerCase();
    final shown = q.isEmpty
        ? apps
        : apps
              .where(
                (a) =>
                    a.label.toLowerCase().contains(q) ||
                    a.packageName.toLowerCase().contains(q),
              )
              .toList(growable: false);
    final picked = widget.store.appTunnelApps;
    final rows = shown.length < _visibleRows ? shown.length : _visibleRows;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('tunnel-app-search'),
            onChanged: (v) => setState(() => _query = v),
            style: settingsTitleStyle(s).copyWith(fontWeight: FontWeight.w500),
            decoration: InputDecoration(
              isDense: true,
              hintText: strings.hybridSearchApps,
              hintStyle: settingsDescStyle(s).copyWith(fontSize: 12.5 * s),
              prefixIcon: Padding(
                padding: EdgeInsetsDirectional.only(start: 12 * s, end: 8 * s),
                child: SvgGlyph(
                  asset: AppAssets.iconSearch,
                  size: 18 * s,
                  color: AethColors.textSecondary,
                ),
              ),
              prefixIconConstraints: BoxConstraints(minWidth: 38 * s),
              filled: true,
              fillColor: AethColors.sheetDescCard,
              contentPadding: EdgeInsets.symmetric(vertical: 12 * s),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12 * s),
                borderSide: BorderSide(color: AethColors.hairline),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12 * s),
                borderSide: BorderSide(color: AethColors.hairline),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12 * s),
                borderSide: BorderSide(color: AethColors.accentConnected),
              ),
            ),
          ),
          SizedBox(height: 10 * s),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 2 * s),
            child: Text(
              strings.tunnelAppsSelected.replaceAll('{n}', '${picked.length}'),
              key: const ValueKey('tunnel-app-count'),
              style: settingsDescStyle(s).copyWith(
                fontWeight: FontWeight.w600,
                color: picked.isEmpty
                    ? AethColors.textSecondary
                    : AethColors.accentInk,
              ),
            ),
          ),
          SizedBox(height: 6 * s),
          if (shown.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 12 * s),
              child: SettingInfoText(strings.tunnelAppsNoMatch),
            )
          else
            SizedBox(
              height: rows * _rowH * s,
              child: ListView.builder(
                key: const ValueKey('tunnel-app-list'),
                padding: EdgeInsets.zero,
                itemExtent: _rowH * s,
                itemCount: shown.length,
                itemBuilder: (context, i) {
                  final app = shown[i];
                  return _AppRow(
                    key: ValueKey('tunnel-app-${app.packageName}'),
                    app: app,
                    selected: picked.contains(app.packageName),
                    onToggle: (value) => widget.store.toggleAppTunnelApp(
                      app.packageName,
                      selected: value,
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _AppRow extends StatelessWidget {
  const _AppRow({
    super.key,
    required this.app,
    required this.selected,
    required this.onToggle,
  });

  final InstalledApp app;
  final bool selected;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    final duration = Duration(milliseconds: recipe.controlMs);
    return Semantics(
      button: true,
      selected: selected,
      label: app.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          AethHaptics.tap();
          onToggle(!selected);
        },
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 3 * s),
          child: AnimatedContainer(
            duration: duration,
            curve: ClampedCurve(recipe.controlCurve),
            padding: EdgeInsets.symmetric(horizontal: 10 * s),
            decoration: BoxDecoration(
              color: selected
                  ? AethColors.accentContainer
                  : const Color(0x00000000),
              borderRadius: BorderRadius.circular(14 * s),
              border: Border.all(
                color: selected
                    ? AethColors.accentBorder
                    : const Color(0x00000000),
              ),
            ),
            child: Row(
              children: [
                AppIconImage(
                  packageName: app.packageName,
                  label: app.label,
                  size: 38 * s,
                ),
                SizedBox(width: 12 * s),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        app.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: settingsTitleStyle(s).copyWith(
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                      Text(
                        app.packageName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textDirection: TextDirection.ltr,
                        style: settingsDescStyle(s).copyWith(
                          fontSize: 10.5 * s,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: 12 * s),
                // The check indicator: a hairline ring → an accent disc
                // with a tick (shape + colour, never colour-only).
                AnimatedContainer(
                  duration: duration,
                  curve: ClampedCurve(recipe.controlCurve),
                  width: 22 * s,
                  height: 22 * s,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected
                        ? AethColors.accentConnected
                        : const Color(0x00000000),
                    border: Border.all(
                      width: 1.6,
                      color: selected
                          ? AethColors.accentConnected
                          : AethColors.textSecondary.withValues(alpha: 0.5),
                    ),
                  ),
                  child: selected
                      ? Icon(
                          Icons.check_rounded,
                          size: 15 * s,
                          color: AethColors.onAccent,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The routing pills' country names read the ACTIVE LOCALE's own table —
/// v6 (owner round 23): the location names follow the app's language
/// everywhere, this page included.
String? _lang(BuildContext context) =>
    Localizations.maybeLocaleOf(context)?.languageCode;
