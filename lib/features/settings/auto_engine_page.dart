/// «Auto هوشمند» — the IAPE settings page (docs/iape.md §UI):
///
///  * the selection policy (Balanced default · Fastest · Most stable ·
///    Battery saver) — it only re-weights the engine's scoring;
///  * «آنچه Auto یاد گرفته» — ONLY counted/measured values: the last Auto
///    pick, successful Auto connects, first-pick success, the best
///    protocol with real history on the current network, the last time
///    it learned, how many protocols have history. Nothing measured ⇒
///    «هنوز ثبت نشده», never a placeholder number;
///  * clear the learning history; the privacy note.
///
/// Built from the same sub-page kit as the protocol pages, so it follows
/// the Light/Night themes and the Balanced density automatically. Manual
/// protocol selection is untouched (the protocol sheet).
library;

import 'package:flutter/material.dart';

import '../../../connection/ahre/ahre_coordinator.dart';
import '../../../connection/ahre/route_policy.dart';
import '../../../connection/connection_store.dart';
import '../../../connection/iape/iape_hub.dart';
import '../../../core/app_assets.dart';
import '../../../core/design_tokens.dart';
import '../../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';
import '../../core/app_message.dart';

class AutoEngineSettingsPage extends StatefulWidget {
  const AutoEngineSettingsPage({super.key, required this.store, this.hub});

  final ConnectionStore store;

  /// Test seam (defaults to the app's one hub).
  final IapeHub? hub;

  /// The display name of a candidate (MASQUE carries its transport).
  static String candidateName(AppStrings t, IapeCandidate c) {
    final tile = IapeCandidates.tileOf(c);
    final base = t.protocolName(tile.tile);
    if (tile.h2 == null) return base;
    return '$base (${tile.h2! ? 'HTTP/2' : 'HTTP/3'})';
  }


  @override
  State<AutoEngineSettingsPage> createState() => _AutoEngineSettingsPageState();
}

class _AutoEngineSettingsPageState extends State<AutoEngineSettingsPage> {
  IapeHub get _hub => widget.hub ?? IapeHub.instance;

  @override
  void initState() {
    super.initState();
    _hub.addListener(_changed);
    // The current network, so «best on this network» is about where the
    // user is now (one platform read; nothing on non-Android).
    _hub.readContext().then((_) => _changed());
  }

  @override
  void dispose() {
    _hub.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  String _ago(AppStrings t, int? ms) {
    if (ms == null) return t.autoInfoNone;
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (d.inMinutes < 1) return t.autoAgoNow;
    if (d.inHours < 1) return t.autoAgoMin(d.inMinutes);
    if (d.inDays < 1) return t.autoAgoHour(d.inHours);
    return t.autoAgoDay(d.inDays);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final hub = _hub;
    final st = hub.store;
    final engine = hub.engine;
    // The ladder for the user's own transport default (the info card's
    // view of the candidates; the walk sets its own the same way).
    engine.candidates = IapeCandidates.ladder(
      h2First: widget.store.coreSettings.h2Transport,
      allowTransportSwitch: widget.store.ahreAllowTransportSwitch,
    );

    String policyDesc(AutoPolicy p) => switch (p) {
          AutoPolicy.balanced => t.policyBalancedDesc,
          AutoPolicy.fastest => t.policyFastestDesc,
          AutoPolicy.stable => t.policyStableDesc,
          AutoPolicy.battery => t.policyBatteryDesc,
        };

    final lastPick = st.lastAutoPick == null
        ? null
        : engine.candidateByKey(st.lastAutoPick!) ??
            IapeCandidate(st.lastAutoPick!, WireClass.tcp);
    final best = engine.bestHere(hub.lastContext);
    final known = engine.candidatesWithHistory();
    final hasAny = st.autoDecisions > 0 || st.lastLearnedAt != null;

    Widget info(String key, String icon, String title, String value) =>
        SettingNavRow(
          keyId: 'auto-info-$key',
          icon: icon,
          title: title,
          trailingValue: value,
          chevron: false,
          onTap: () {},
        );

    return SubPageFrame(
      store: widget.store,
      title: t.autoEngineTitle,
      icon: AppAssets.iconActivity4,
      subtitle: t.autoEngineSub,
      children: () => [
        // ---- Section: policy ----
        SubSectionHeading(icon: AppAssets.iconFilter5, title: t.secAutoPolicy),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingSegmented<AutoPolicy>(
                keyId: 'auto-policy',
                options: [
                  (AutoPolicy.balanced, t.policyBalanced),
                  (AutoPolicy.fastest, t.policyFastest),
                  (AutoPolicy.stable, t.policyStable),
                  (AutoPolicy.battery, t.policyBattery),
                ],
                selected: hub.policy,
                onSelect: (p) => hub.setPolicy(p),
                slotKeyOf: (p) => 'auto-policy-${p.name}',
              ),
              const SubSectionDivider(),
              SettingInfoText(policyDesc(hub.policy)),
            ],
          ),
        ),

        // ---- Section: AHRE Auto scope (M4; behind AhreFlags.orchestrator) ----
        if (AhreFlags.orchestrator) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
            icon: AppAssets.iconFilter5,
            title: t.ahreSecScope,
          ),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingSegmented<AutoScope>(
                  keyId: 'ahre-scope',
                  options: [
                    (AutoScope.fixed, t.ahreScopeFixed),
                    (AutoScope.shape, t.ahreScopeShape),
                    (AutoScope.compatible, t.ahreScopeCompatible),
                    (AutoScope.extended, t.ahreScopeExtended),
                  ],
                  selected: widget.store.ahreAutoScope,
                  onSelect: (v) => setState(
                    () => widget.store.setAhreAutoScope(v),
                  ),
                  slotKeyOf: (v) => 'ahre-scope-${v.name}',
                ),
                const SubSectionDivider(),
                SettingInfoText(switch (widget.store.ahreAutoScope) {
                  AutoScope.fixed => t.ahreScopeFixedDesc,
                  AutoScope.shape => t.ahreScopeShapeDesc,
                  AutoScope.compatible => t.ahreScopeCompatibleDesc,
                  AutoScope.extended => t.ahreScopeExtendedDesc,
                }),
                const SubSectionDivider(),
                SettingToggleRow(
                  keyId: 'ahre-transport-switch',
                  title: t.ahreTransportSwitch,
                  description: t.ahreTransportSwitchDesc,
                  value: widget.store.ahreAllowTransportSwitch,
                  onChanged: (v) => setState(
                    () => widget.store.setAhreAllowTransportSwitch(v),
                  ),
                ),
                const SubSectionDivider(),
                SettingInfoText(t.ahrePrivacyGuard),
                const SubSectionDivider(),
                SettingInfoText(t.ahreScopeAutoTileNote),
              ],
            ),
          ),
        ],

        // ---- Section: what Auto learned (real counters only) ----
        SizedBox(height: 24 * s),
        SubSectionHeading(icon: AppAssets.iconChart, title: t.secAutoInfo),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!hasAny) SettingInfoText(t.autoInfoEmpty),
              if (hasAny) ...[
                info(
                  'last-pick',
                  AppAssets.iconTickCircle,
                  t.autoInfoLastPick,
                  lastPick == null ? t.autoInfoNone : AutoEngineSettingsPage.candidateName(t, lastPick),
                ),
                const SubSectionDivider(),
                info(
                  'successes',
                  AppAssets.iconGraphUp,
                  t.autoInfoSuccesses,
                  t.autoOfTotal(st.autoSuccesses, st.autoDecisions),
                ),
                const SubSectionDivider(),
                info(
                  'rate',
                  AppAssets.iconActivity4,
                  t.autoInfoRate,
                  st.autoDecisions == 0
                      ? t.autoInfoNone
                      : '${(100 * st.autoFirstTryWins / st.autoDecisions).round()}%',
                ),
                const SubSectionDivider(),
                info(
                  'best-here',
                  AppAssets.iconWifi,
                  t.autoInfoBestHere,
                  best == null ? t.autoInfoNone : AutoEngineSettingsPage.candidateName(t, best.candidate),
                ),
                const SubSectionDivider(),
                info(
                  'learned',
                  AppAssets.iconTimeCircle1,
                  t.autoInfoLastLearned,
                  _ago(t, st.lastLearnedAt),
                ),
                const SubSectionDivider(),
                info(
                  'known',
                  AppAssets.iconCategory,
                  t.autoInfoKnown,
                  t.autoOfTotal(known, engine.candidates.length),
                ),
              ],
            ],
          ),
        ),

        // ---- Section: clear + privacy ----
        SizedBox(height: 24 * s),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingActionButton(
                keyId: 'auto-clear',
                label: t.autoClear,
                onTap: () async {
                  final done = t.autoClearDone;
                  await hub.clearHistory();
                  if (!context.mounted) return;
                  AppMessage.show(context, done, tone: AppMessageTone.success);
                },
              ),
              const SubSectionDivider(),
              SettingInfoText(t.autoPrivacyNote),
            ],
          ),
        ),
      ],
    );
  }
}
