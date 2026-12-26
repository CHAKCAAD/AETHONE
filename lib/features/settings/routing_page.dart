/// «مسیریابی‌ها» — the routing sub-page (v4.22): the routing-area pick
/// (the status card's own source, IR/TM/RU/CN/None) plus the expert
/// domain lists the pinned core consumes (--route-block/--route-direct,
/// cli.rs L323-324: "never let these reach the network at all" /
/// "send these straight out, bypassing the tunnel").
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../../connection/hybrid_app_selection.dart';
import '../../../l10n/hybrid_ux_strings.dart';
import 'hybrid_route_widgets.dart';
import 'hybrid_routing_page.dart';
import '../../../connection/connection_store.dart';
import '../../../core/app_assets.dart';
import '../../../core/design_tokens.dart';
import '../../../core/country_names.dart';
import '../../../l10n/app_strings.dart';
import 'app_tunnel_page.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';
import '../../core/motion.dart';

/// Tests render the hybrid-routing entry off-device (it is Android-only).
@visibleForTesting
bool debugShowHybridRouting = false;

/// Tests render the tunnel-apps row off-device (Android-only).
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

        // ---- Tunnel apps (Android, tunnel mode) — 2026-12-21 (owner):
        // the page's SECOND row, opening its own page (app_tunnel_page). ----
        // Windows parity — per-app tunneling on Windows: the flow's owning
        // executable (IP Helper owner tables), applied to the TUN and the
        // System Proxy front alike.
        if (Platform.isAndroid || Platform.isWindows || debugShowAppTunnel) ...[
          SizedBox(height: 24 * s),
          SubSectionCard(
            child: AppTunnelRow(
              store: store,
              onTap: () => Navigator.of(context).push(
                aethPageRoute<void>(
                  style: store.effectiveMotionStyle(context),
                  builder: (_) => AppTunnelPage(store: store),
                ),
              ),
            ),
          ),
        ],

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
        SizedBox(height: 16 * s),
        SettingInfoText(strings.appliesNextConnect),
      ],
    );
  }
}

/// The routing pills' country names read the ACTIVE LOCALE's own table —
/// v6 (owner round 23): the location names follow the app's language
/// everywhere, this page included.
String? _lang(BuildContext context) =>
    Localizations.maybeLocaleOf(context)?.languageCode;
