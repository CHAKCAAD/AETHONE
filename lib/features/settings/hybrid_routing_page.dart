/// Hybrid routing — the settings of ONE hybrid protocol (the profile),
/// redesigned around the plain-language model (hybrid routing UX):
///
///  * every app uses the protocol's MAIN route (its own chain);
///  * the user only picks the apps that take the SECOND route instead;
///  * each of the four hybrid protocols keeps its own picks — the chips at
///    the top switch which protocol is being EDITED, never which one is
///    active, so an inactive protocol can be prepared ahead of time.
///
/// Every control still edits [ConnectionStore.hybridRules] for the edited
/// profile through [ConnectionStore.setHybridRules] (unchanged): the store
/// pushes the ACTIVE profile's rules to the live native engine
/// (HybridRouter.kt via the patched zeptun) when its tunnel is up, and the
/// technical-details card shows what the ENGINE reports as applied. The
/// advanced website / IP rules keep the v1.1.0 editor unchanged.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../connection/connection_state.dart';
import '../../connection/connection_store.dart';
import '../../connection/hybrid_app_selection.dart';
import '../../connection/hybrid_routing.dart';
import '../../core/app_activity.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../core/visible_periodic.dart';
import '../../l10n/app_strings.dart';
import '../../l10n/hybrid_ux_strings.dart';
import '../shared/protocol_glyph.dart';
import 'app_icon_image.dart';
import 'hybrid_app_picker_page.dart';
import 'hybrid_route_widgets.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class HybridRoutingPage extends StatefulWidget {
  const HybridRoutingPage({super.key, required this.store, required this.profile});

  final ConnectionStore store;

  /// The protocol the page opens on (the user can switch to another
  /// hybrid protocol's settings in place).
  final ProtocolId profile;

  @override
  State<HybridRoutingPage> createState() => _HybridRoutingPageState();
}

class _HybridRoutingPageState extends State<HybridRoutingPage> {
  VisiblePeriodic? _poll;
  late ProtocolId _profile = widget.profile;

  ConnectionStore get store => widget.store;
  ProtocolId get profile => _profile;
  List<HybridTunnel> get tunnels => HybridRouting.profileOf(profile) ?? const [];
  List<HybridRule> get rules => store.hybridRulesFor(profile);
  ProtocolId? get _active => HybridAppSelection.activeOf(store.selectedProtocol);

  @override
  void initState() {
    super.initState();
    _refresh();
    // The live counters: refreshed while the page is open (cheap channel
    // read of in-memory counters — no network).
    // battery: the 3 s timer exists only while the UI is on screen
    _poll = VisiblePeriodic(const Duration(seconds: 3), _refresh);
  }

  void _refresh() {
    // Battery audit — no channel read while the UI is off screen.
    if (!AppActivity.uiOnScreen) return;
    if (store.hybridLive(profile)) unawaited(store.refreshHybridStatus());
  }

  @override
  void dispose() {
    _poll?.dispose();
    super.dispose();
  }

  Future<void> _save(List<HybridRule> next) => store.setHybridRules(profile, next);

  void _upsert(HybridRule rule) {
    final list = List.of(rules);
    final i = list.indexWhere((r) => r.id == rule.id);
    i < 0 ? list.add(rule) : list[i] = rule;
    unawaited(_save(list));
  }

  void _remove(HybridRule rule) {
    unawaited(_save([for (final r in rules) if (r.id != rule.id) r]));
  }

  void _toast(String text, {List<HybridRule>? undoTo, ProtocolId? undoProfile}) {
    final s = hxScale(context);
    final hx = HybridUxStrings.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AethColors.surfaceFloating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14 * s)),
        content: Directionality(
          textDirection: appContentDirection(context),
          child: Text(text, style: hxText(s, size: 12.5, w: FontWeight.w600)),
        ),
        action: undoTo == null
            ? null
            : SnackBarAction(
                key: const ValueKey('hx-undo'),
                label: hx.undo,
                textColor: AethColors.accentConnected,
                onPressed: () => unawaited(store.setHybridRules(undoProfile ?? profile, undoTo)),
              ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final hx = HybridUxStrings.of(context);
    final s = hxScale(context);
    return SubPageFrame(
      store: store,
      title: strings.hybridRouting,
      icon: AppAssets.iconArrowSwapHorizontal,
      subtitle: hx.sectionIntro,
      children: () {
        final all = rules;
        final invalid = HybridRouting.invalidRules(profile, all).map((r) => r.id).toSet();
        final status = store.hybridLive(profile) ? store.hybridStatus : null;
        final engineRejected = <String, String>{
          for (final r in (status?['rejected'] as List?) ?? const [])
            if (r is Map) r['id'].toString(): r['reason'].toString(),
        };
        final hits = (status?['hits'] as Map?) ?? const {};
        final routed = (status?['routed'] as Map?) ?? const {};
        final appSupported = status?['appRoutingSupported'] != false;
        _RuleState stateOf(HybridRule r) {
          if (invalid.contains(r.id)) return _RuleState.invalidTunnel;
          if (engineRejected.containsKey(r.id) && engineRejected[r.id] != 'tunnel-unavailable') {
            return _RuleState.engineRejected;
          }
          if (!r.enabled) return _RuleState.off;
          return _RuleState.active;
        }

        Widget ruleList(Iterable<HybridRule> list, {required bool app}) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final r in list)
                  Padding(
                    padding: EdgeInsets.only(bottom: 8 * s),
                    child: _RuleRow(
                      key: ValueKey('hybrid-rule-${r.id}'),
                      rule: r,
                      app: app,
                      tunnels: tunnels,
                      state: stateOf(r),
                      hits: (hits[r.id] as num?)?.toInt(),
                      onTunnel: (t) => _upsert(r.copyWith(tunnel: t)),
                      onEnabled: (v) => _upsert(r.copyWith(enabled: v)),
                      onDelete: () => _remove(r),
                      onEdit: app ? null : () => _openEditor(context, existing: r),
                    ),
                  ),
              ],
            );

        final chosen = HybridAppSelection.chosenRules(profile, all);
        final legacy = HybridAppSelection.legacyAppRules(profile, all);
        final domains = all.where((r) =>
            r.kind == HybridRuleKind.domain || r.kind == HybridRuleKind.wildcard);
        final ips = all.where((r) => r.kind == HybridRuleKind.cidr);
        final active = _active;
        final isActive = active == profile;
        final main = hxMainName(context, profile);
        final alt = hxAltName(context, profile);
        final counts = {
          for (final p in HybridAppSelection.profiles)
            p: HybridAppSelection.chosen(p, store.hybridRulesFor(p)).length,
        };
        final copySources = [
          for (final p in HybridAppSelection.profiles)
            if (p != profile && (counts[p] ?? 0) > 0) p,
        ];

        return [
          // ---- whose settings: the four hybrid protocols ----
          Directionality(
            textDirection: appContentDirection(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(hx.settingsFor,
                    style: hxText(s, size: 11.5, w: FontWeight.w600, color: AethColors.textSecondary)),
                SizedBox(height: 8 * s),
                HxProfileSwitcher(
                  editing: profile,
                  active: active,
                  counts: counts,
                  onSelect: (p) => setState(() => _profile = p),
                ),
              ],
            ),
          ),
          SizedBox(height: 16 * s),

          // ---- the edited protocol: state + route map ----
          AnimatedSwitcher(
            duration: Duration(milliseconds: MotionScope.of(context).recipe.controlMs * 2),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(a),
                child: child,
              ),
            ),
            child: SubSectionCard(
              key: ValueKey('hx-overview-${profile.name}'),
              child: Directionality(
                textDirection: appContentDirection(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        ProtocolGlyph(id: profile, size: 30 * s),
                        SizedBox(width: 10 * s),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(strings.protocolName(profile), style: hxText(s, size: 15, w: FontWeight.w800)),
                              SizedBox(height: 2 * s),
                              Text(
                                isActive ? hx.activeLong : hx.notActiveLong,
                                style: hxText(s, size: 11, w: FontWeight.w500, color: AethColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(width: 8 * s),
                        HxStatusBadge(key: const ValueKey('hx-status-badge'), active: isActive),
                      ],
                    ),
                    SizedBox(height: 14 * s),
                    HxRouteMap(profile: profile, chosen: chosen),
                    SizedBox(height: 12 * s),
                    Text(
                      hx.explain(main, alt),
                      key: const ValueKey('hx-explain'),
                      style: hxText(s, size: 12, w: FontWeight.w500, height: 1.55, color: AethColors.textSecondary),
                    ),
                    SizedBox(height: 10 * s),
                    _Notice(
                      keyId: 'hx-apply-note',
                      text: !isActive
                          ? hx.editingInactive(strings.protocolName(profile))
                          : (store.connectionMode != ConnectionMode.tunnel
                              ? hx.proxyModeNote
                              : (store.hybridLive(profile) ? hx.activeLive : hx.activeIdle)),
                      strong: !isActive,
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ---- the chosen apps ----
          SizedBox(height: 24 * s),
          SubSectionHeading(icon: AppAssets.iconCategory, title: hx.chosenApps),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Directionality(
              textDirection: appContentDirection(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!appSupported)
                    SettingInfoText(strings.hybridAppUnsupported)
                  else ...[
                    if (chosen.isEmpty)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 6 * s),
                        child: Text(hx.noneChosen(main),
                            key: const ValueKey('hx-none-chosen'),
                            style: hxText(s, size: 12, w: FontWeight.w500, color: AethColors.textSecondary)),
                      )
                    else
                      for (final r in chosen)
                        _ChosenRow(
                          key: ValueKey('hx-chosen-${r.value}'),
                          rule: r,
                          altName: alt,
                          error: invalid.contains(r.id) ||
                              (engineRejected.containsKey(r.id) && engineRejected[r.id] != 'tunnel-unavailable'),
                          hits: (hits[r.id] as num?)?.toInt(),
                          onRemove: () {
                            final before = rules;
                            unawaited(_save(HybridAppSelection.withApp(profile, before, r.value, chosen: false)));
                          },
                        ),
                    SizedBox(height: 10 * s),
                    SettingActionButton(
                      keyId: 'hybrid-add-apps',
                      label: chosen.isEmpty ? hx.chooseApps : hx.editApps,
                      onTap: () => _openAppPicker(context),
                    ),
                    SizedBox(height: 8 * s),
                    Row(
                      children: [
                        Expanded(
                          child: HxGhostButton(
                            keyId: 'hybrid-copy-from',
                            label: hx.copyFrom,
                            icon: AppAssets.iconSwap1,
                            onTap: () => _openCopy(context, copySources),
                          ),
                        ),
                        SizedBox(width: 8 * s),
                        HxGhostButton(
                          keyId: 'hybrid-clear-apps',
                          label: hx.clear,
                          icon: AppAssets.iconDelete1,
                          onTap: chosen.isEmpty
                              ? null
                              : () {
                                  final before = rules;
                                  final p = profile;
                                  unawaited(_save(HybridAppSelection.clearChosen(p, before)));
                                  _toast(hx.cleared(chosen.length), undoTo: before, undoProfile: p);
                                },
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

          // ---- app rules from the older editor (kept as they are) ----
          if (legacy.isNotEmpty) ...[
            SizedBox(height: 24 * s),
            SubSectionHeading(icon: AppAssets.iconTimeCircle1, title: hx.legacyTitle),
            const SubSectionGap.headingToCard(),
            SubSectionCard(
              child: Directionality(
                textDirection: appContentDirection(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingInfoText(hx.legacyNote),
                    SizedBox(height: 8 * s),
                    for (final r in legacy)
                      _LegacyRow(
                        key: ValueKey('hx-legacy-${r.id}'),
                        rule: r,
                        note: invalid.contains(r.id)
                            ? hx.legacyBadRoute
                            : (!r.enabled ? hx.legacyOff : hx.legacyPinned(main)),
                        error: invalid.contains(r.id),
                        removeLabel: hx.remove,
                        onRemove: () => _remove(r),
                      ),
                    SizedBox(height: 4 * s),
                    HxGhostButton(
                      keyId: 'hybrid-legacy-clean',
                      label: hx.legacyCleanUp,
                      icon: AppAssets.iconDelete1,
                      onTap: () {
                        final ids = {for (final r in legacy) r.id};
                        unawaited(_save([for (final r in rules) if (!ids.contains(r.id)) r]));
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],

          // ---- advanced: websites + IPs (the v1.1.0 editor) ----
          SizedBox(height: 28 * s),
          SubSectionHeading(icon: AppAssets.iconWebsite, title: hx.advanced),
          const SubSectionGap.headingToCard(),
          SettingInfoText(hx.advancedDesc),
          SizedBox(height: 10 * s),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingLabel(strings.hybridDomains),
                SizedBox(height: 8 * s),
                if (domains.isEmpty) SettingInfoText(strings.hybridEmpty) else ruleList(domains, app: false),
                SizedBox(height: 4 * s),
                SettingActionButton(
                  keyId: 'hybrid-add-domain',
                  label: strings.hybridAddDomain,
                  onTap: () => _openEditor(context, kind: HybridRuleKind.domain),
                ),
                const SubSectionDivider(),
                SettingInfoText(strings.hybridWildcardNote),
              ],
            ),
          ),
          SizedBox(height: 12 * s),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingLabel(strings.hybridIps),
                SizedBox(height: 8 * s),
                if (ips.isEmpty) SettingInfoText(strings.hybridEmpty) else ruleList(ips, app: false),
                SizedBox(height: 4 * s),
                SettingActionButton(
                  keyId: 'hybrid-add-ip',
                  label: strings.hybridAddIp,
                  onTap: () => _openEditor(context, kind: HybridRuleKind.cidr),
                ),
              ],
            ),
          ),

          // ---- technical details: the real listeners + engine state ----
          SizedBox(height: 28 * s),
          SubSectionHeading(icon: AppAssets.iconShuffle1, title: hx.technical),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final t in tunnels)
                  Padding(
                    padding: EdgeInsets.only(bottom: 6 * s),
                    child: _TunnelLine(
                      tunnel: t,
                      flows: (routed[t.id] as num?)?.toInt(),
                      defaultLabel: strings.hybridDefaultRoute,
                    ),
                  ),
                const SubSectionDivider(),
                _StatusLine(store: store, profile: profile, status: status),
                const SubSectionDivider(),
                _InfoArrowText(strings.hybridPriority),
                SizedBox(height: 8 * s),
                _InfoArrowText(strings.hybridLimits),
              ],
            ),
          ),

          // ---- reset this protocol (only this one) ----
          SizedBox(height: 20 * s),
          HxGhostButton(
            keyId: 'hybrid-reset-profile',
            label: hx.resetProfile,
            icon: AppAssets.iconRedo,
            danger: true,
            onTap: all.isEmpty ? null : () => _confirmReset(context),
          ),
          SizedBox(height: 16 * s),
        ];
      },
    );
  }

  // ---- reset --------------------------------------------------------------

  Future<void> _confirmReset(BuildContext context) async {
    final hx = HybridUxStrings.of(context);
    final name = AppStrings.of(context).protocolName(profile);
    final p = profile;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => hxConfirmDialog(
        ctx,
        title: hx.resetTitle(name),
        body: hx.resetBody(hxMainName(ctx, p)),
        confirm: hx.reset,
        cancel: hx.cancel,
        danger: true,
      ),
    );
    if (ok != true || !mounted) return;
    final before = store.hybridRulesFor(p);
    await store.setHybridRules(p, const []);
    if (mounted) _toast(hx.resetDone, undoTo: before, undoProfile: p);
  }

  // ---- copy from another protocol -----------------------------------------

  Future<void> _openCopy(BuildContext context, List<ProtocolId> sources) async {
    final hx = HybridUxStrings.of(context);
    if (sources.isEmpty) {
      _toast(hx.nothingToCopy);
      return;
    }
    final to = profile;
    final from = await showModalBottomSheet<ProtocolId>(
      context: context,
      backgroundColor: AethColors.bgScreen,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _CopySheet(store: store, to: to, sources: sources),
    );
    if (from == null || !mounted) return;
    final before = store.hybridRulesFor(to);
    final next = HybridAppSelection.copyChosen(
      from: from,
      fromRules: store.hybridRulesFor(from),
      to: to,
      toRules: before,
    );
    await store.setHybridRules(to, next);
    if (mounted) {
      _toast(hx.copied(HybridAppSelection.chosen(to, next).length), undoTo: before, undoProfile: to);
    }
  }

  // ---- domain / IP editor -------------------------------------------------

  Future<void> _openEditor(BuildContext context, {HybridRuleKind? kind, HybridRule? existing}) async {
    final result = await showModalBottomSheet<HybridRule>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AethColors.bgScreen,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _RuleEditor(
        profile: profile,
        tunnels: tunnels,
        rules: rules,
        kind: existing?.kind ?? kind!,
        existing: existing,
      ),
    );
    if (result != null) _upsert(result);
  }

  // ---- app picker ---------------------------------------------------------

  Future<void> _openAppPicker(BuildContext context) async {
    final p = profile;
    final picked = await Navigator.of(context).push<HybridPickResult>(
      aethPageRoute<HybridPickResult>(
        style: store.effectiveMotionStyle(context),
        builder: (_) => HybridAppPickerPage(
          store: store,
          profile: p,
          initial: HybridAppSelection.chosen(p, store.hybridRulesFor(p)),
        ),
      ),
    );
    if (picked == null) return;
    await store.setHybridRules(
      p,
      HybridAppSelection.withChosen(p, store.hybridRulesFor(p), picked.chosen, labels: picked.labels),
    );
  }
}

/// A one-line notice under the route map: where / when the choices apply.
class _Notice extends StatelessWidget {
  const _Notice({required this.keyId, required this.text, required this.strong});

  final String keyId;
  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    return Container(
      key: ValueKey(keyId),
      padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 10 * s),
      decoration: BoxDecoration(
        color: strong ? AethColors.accentContainer : AethColors.sheetDescCard,
        borderRadius: BorderRadius.circular(12 * s),
        border: strong ? Border.all(color: AethColors.accentBorder) : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SvgGlyph(
            asset: AppAssets.iconInformationCircle,
            size: 16 * s,
            color: strong ? AethColors.accentInk : AethColors.textSecondary,
          ),
          SizedBox(width: 8 * s),
          Expanded(
            child: Text(text,
                style: hxText(s,
                    size: 11.5,
                    w: FontWeight.w500,
                    height: 1.5,
                    color: strong ? AethColors.accentInk : AethColors.textSecondary)),
          ),
        ],
      ),
    );
  }
}

/// One chosen app: icon, name, «via WARP», remove.
class _ChosenRow extends StatelessWidget {
  const _ChosenRow({
    super.key,
    required this.rule,
    required this.altName,
    required this.error,
    required this.hits,
    required this.onRemove,
  });

  final HybridRule rule;
  final String altName;
  final bool error;
  final int? hits;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final strings = AppStrings.of(context);
    final hx = HybridUxStrings.of(context);
    final name = rule.label ?? rule.value;
    return Padding(
      padding: EdgeInsets.only(bottom: 8 * s),
      child: Container(
        padding: EdgeInsetsDirectional.only(start: 10 * s, top: 8 * s, bottom: 8 * s, end: 2 * s),
        decoration: BoxDecoration(
          color: AethColors.sheetDescCard,
          borderRadius: BorderRadius.circular(14 * s),
          border: error ? Border.all(color: AethColors.statusDisconnected, width: 1.2) : null,
        ),
        child: Row(
          children: [
            AppIconImage(packageName: rule.value, label: name, size: 32 * s),
            SizedBox(width: 10 * s),
            Expanded(
              child: Semantics(
                label: hx.semChosen(name, altName),
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: hxText(s, size: 13)),
                      SizedBox(height: 2 * s),
                      Text(
                        [
                          error ? strings.hybridEngineRejected : '${hx.viaLabel} $altName',
                          if (hits != null && !error) strings.hybridFlows.replaceAll('{n}', '$hits'),
                        ].join('  |  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: hxText(s,
                            size: 10.5,
                            w: FontWeight.w600,
                            color: error ? AethColors.statusDisconnected : AethColors.accentInk),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              key: ValueKey('hx-remove-${rule.value}'),
              tooltip: '${hx.remove} $name',
              constraints: BoxConstraints(minWidth: 44 * s, minHeight: 44 * s),
              onPressed: onRemove,
              icon: SvgGlyph(asset: AppAssets.iconClose, size: 18 * s, color: AethColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// An app rule from the older editor, shown as it is (with what it does).
class _LegacyRow extends StatelessWidget {
  const _LegacyRow({
    super.key,
    required this.rule,
    required this.note,
    required this.error,
    required this.removeLabel,
    required this.onRemove,
  });

  final HybridRule rule;
  final String note;
  final bool error;
  final String removeLabel;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final name = rule.label ?? rule.value;
    return Padding(
      padding: EdgeInsets.only(bottom: 8 * s),
      child: Container(
        padding: EdgeInsetsDirectional.only(start: 10 * s, top: 8 * s, bottom: 8 * s, end: 2 * s),
        decoration: BoxDecoration(
          color: AethColors.sheetDescCard,
          borderRadius: BorderRadius.circular(14 * s),
          border: error ? Border.all(color: AethColors.statusDisconnected, width: 1.2) : null,
        ),
        child: Row(
          children: [
            Opacity(
              opacity: rule.enabled ? 1 : 0.55,
              child: AppIconImage(packageName: rule.value, label: name, size: 30 * s),
            ),
            SizedBox(width: 10 * s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: hxText(s, size: 12.5)),
                  SizedBox(height: 2 * s),
                  Text(note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: hxText(s,
                          size: 10.5,
                          w: FontWeight.w500,
                          color: error ? AethColors.statusDisconnected : AethColors.textSecondary)),
                ],
              ),
            ),
            IconButton(
              key: ValueKey('hx-legacy-remove-${rule.id}'),
              tooltip: '$removeLabel $name',
              constraints: BoxConstraints(minWidth: 44 * s, minHeight: 44 * s),
              onPressed: onRemove,
              icon: SvgGlyph(asset: AppAssets.iconClose, size: 18 * s, color: AethColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// «Copy the chosen apps of …» — the other protocols that have picks.
class _CopySheet extends StatelessWidget {
  const _CopySheet({required this.store, required this.to, required this.sources});

  final ConnectionStore store;
  final ProtocolId to;
  final List<ProtocolId> sources;

  @override
  Widget build(BuildContext context) {
    final s = hxScale(context);
    final strings = AppStrings.of(context);
    final hx = HybridUxStrings.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20 * s, 20 * s, 20 * s, 16 * s),
        child: Directionality(
          textDirection: appContentDirection(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(hx.copyFromTitle, style: hxText(s, size: 15, w: FontWeight.w700)),
              SizedBox(height: 6 * s),
              Text(hx.copyNote(hxAltName(context, to)),
                  style: hxText(s, size: 11.5, w: FontWeight.w500, height: 1.5, color: AethColors.textSecondary)),
              SizedBox(height: 14 * s),
              for (final p in sources)
                Padding(
                  padding: EdgeInsets.only(bottom: 8 * s),
                  child: Semantics(
                    button: true,
                    onTap: () => Navigator.of(context).pop(p),
                    label: '${strings.protocolName(p)}, ${hx.chosenCount(HybridAppSelection.chosen(p, store.hybridRulesFor(p)).length)}',
                    child: ExcludeSemantics(
                      child: GestureDetector(
                        key: ValueKey('hybrid-copy-src-${p.name}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => Navigator.of(context).pop(p),
                        child: Container(
                          constraints: BoxConstraints(minHeight: 56 * s),
                          padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 10 * s),
                          decoration: BoxDecoration(
                            color: AethColors.cardDark,
                            borderRadius: BorderRadius.circular(14 * s),
                            border: Border.all(color: AethColors.hairline),
                          ),
                          child: Row(
                            children: [
                              ProtocolGlyph(id: p, size: 26 * s),
                              SizedBox(width: 10 * s),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(strings.protocolName(p), style: hxText(s, size: 13, w: FontWeight.w700)),
                                    Text(
                                      hx.chosenCount(HybridAppSelection.chosen(p, store.hybridRulesFor(p)).length),
                                      style: hxText(s, size: 11, w: FontWeight.w500, color: AethColors.accentInk),
                                    ),
                                  ],
                                ),
                              ),
                              HxAppStack(rules: HybridAppSelection.chosenRules(p, store.hybridRulesFor(p)), size: 22),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _RuleState { active, off, invalidTunnel, engineRejected }

// ---------------------------------------------------------------------------
// rows
// ---------------------------------------------------------------------------

TextStyle _t(double s, {double size = 13, FontWeight w = FontWeight.w600, Color? color}) => TextStyle(
      fontFamily: 'IRANYekanX',
      fontWeight: w,
      fontSize: size * s,
      color: color ?? AethColors.textPrimary,
    );

class _TunnelLine extends StatelessWidget {
  const _TunnelLine({required this.tunnel, required this.flows, required this.defaultLabel});

  final HybridTunnel tunnel;
  final int? flows;
  final String defaultLabel;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    return Directionality(
      textDirection: appContentDirection(context),
      child: Row(
        children: [
          Container(
            width: 8 * s,
            height: 8 * s,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: tunnel.isDefault ? AethColors.accentConnected : AethColors.textSecondary,
            ),
          ),
          SizedBox(width: 8 * s),
          // the hops with the route map's chevrons (the font has no → / ·)
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: HxRouteLabel(
                route: tunnel,
                suffix: tunnel.isDefault ? defaultLabel : null,
                style: _t(s, size: 12),
              ),
            ),
          ),
          Text('127.0.0.1:${tunnel.port}',
              textDirection: TextDirection.ltr,
              style: _t(s, size: 10, w: FontWeight.w400, color: AethColors.textSecondary)),
          if (flows != null) ...[
            SizedBox(width: 8 * s),
            Text('\u2022 $flows', style: _t(s, size: 10, w: FontWeight.w400, color: AethColors.textSecondary)),
          ],
        ],
      ),
    );
  }
}

/// [SettingInfoText]'s look for the technical notes, with their arrows
/// drawn as chevrons and the font-missing dashes replaced ([HxArrowText]).
class _InfoArrowText extends StatelessWidget {
  const _InfoArrowText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final dir = appContentDirection(context);
    return Directionality(
      textDirection: dir,
      child: SizedBox(
        width: double.infinity,
        child: HxArrowText(
          text,
          textDirection: dir,
          style: TextStyle(
            fontFamily: 'IRANYekanX',
            fontWeight: FontWeight.w400,
            fontSize: 11,
            height: 1.7,
            color: AethColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.store, required this.profile, required this.status});

  final ConnectionStore store;
  final ProtocolId profile;
  final Map<String, Object?>? status;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final String text;
    if (!store.hybridLive(profile)) {
      text = strings.hybridAppliedNext;
    } else if (store.hybridApplyError != null) {
      text = strings.hybridApplyFailed.replaceAll('{error}', store.hybridApplyError!);
    } else if (status == null || status!['live'] != true) {
      text = strings.hybridNotRouted;
    } else {
      text = strings.hybridStatusLive.replaceAll('{n}', '${status!['activeRules'] ?? 0}');
    }
    return SettingInfoText(text);
  }
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({
    super.key,
    required this.rule,
    required this.app,
    required this.tunnels,
    required this.state,
    required this.hits,
    required this.onTunnel,
    required this.onEnabled,
    required this.onDelete,
    this.onEdit,
  });

  final HybridRule rule;
  final bool app;
  final List<HybridTunnel> tunnels;
  final _RuleState state;
  final int? hits;
  final ValueChanged<String> onTunnel;
  final ValueChanged<bool> onEnabled;
  final VoidCallback onDelete;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    final error = state == _RuleState.invalidTunnel || state == _RuleState.engineRejected;
    final off = state == _RuleState.off;
    final note = switch (state) {
      _RuleState.invalidTunnel => strings.hybridInvalidTunnel,
      _RuleState.engineRejected => strings.hybridEngineRejected,
      _RuleState.off => strings.hybridRuleOff,
      _RuleState.active => hits == null ? null : strings.hybridFlows.replaceAll('{n}', '$hits'),
    };
    return AnimatedOpacity(
      duration: Duration(milliseconds: recipe.controlMs),
      opacity: off ? 0.55 : 1,
      child: AnimatedContainer(
        duration: Duration(milliseconds: recipe.controlMs),
        curve: ClampedCurve(recipe.controlCurve),
        padding: EdgeInsets.all(10 * s),
        decoration: BoxDecoration(
          color: AethColors.sheetDescCard,
          borderRadius: BorderRadius.circular(14 * s),
          border: error ? Border.all(color: AethColors.statusDisconnected, width: 1.2) : null,
        ),
        child: Directionality(
          textDirection: appContentDirection(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (app) ...[
                    AppIconImage(packageName: rule.value, label: rule.label ?? rule.value, size: 30 * s),
                    SizedBox(width: 10 * s),
                  ],
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onEdit,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            app ? (rule.label ?? rule.value) : rule.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: app ? Directionality.of(context) : TextDirection.ltr,
                            style: _t(s),
                          ),
                          if (app || note != null) ...[
                            SizedBox(height: 2 * s),
                            Text(
                              [if (app) rule.value, ?note].join(' \u2022 '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: _t(s,
                                  size: 10,
                                  w: FontWeight.w400,
                                  color: error ? AethColors.statusDisconnected : AethColors.textSecondary),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  SizedBox(width: 6 * s),
                  _MiniSwitch(
                    keyId: 'hybrid-enable-${rule.id}',
                    value: rule.enabled,
                    onChanged: onEnabled,
                  ),
                  SizedBox(width: 6 * s),
                  GestureDetector(
                    key: ValueKey('hybrid-delete-${rule.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onDelete,
                    child: Padding(
                      padding: EdgeInsets.all(4 * s),
                      child: SvgGlyph(asset: AppAssets.iconClose, size: 18 * s, color: AethColors.textSecondary),
                    ),
                  ),
                ],
              ),
              SizedBox(height: 8 * s),
              _TunnelChooser(
                keyId: 'hybrid-tunnel-${rule.id}',
                tunnels: tunnels,
                selected: rule.tunnel,
                onSelect: onTunnel,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The route picker: one segment per REAL route of the profile, the
/// default route marked. Nothing that cannot be dialed is ever offered.
class _TunnelChooser extends StatelessWidget {
  const _TunnelChooser({
    required this.keyId,
    required this.tunnels,
    required this.selected,
    required this.onSelect,
  });

  final String keyId;
  final List<HybridTunnel> tunnels;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    return Row(
      children: [
        for (final t in tunnels) ...[
          Expanded(
            child: GestureDetector(
              key: ValueKey('$keyId-${t.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelect(t.id),
              child: AnimatedContainer(
                duration: Duration(milliseconds: recipe.controlMs),
                curve: ClampedCurve(recipe.controlCurve),
                padding: EdgeInsets.symmetric(vertical: 7 * s),
                decoration: BoxDecoration(
                  color: t.id == selected ? AethColors.accentConnected : AethColors.bgScreen,
                  borderRadius: BorderRadius.circular(10 * s),
                ),
                child: HxRouteLabel(
                  route: t,
                  center: true,
                  style: _t(s,
                      size: 11,
                      w: t.id == selected ? FontWeight.w700 : FontWeight.w500),
                ),
              ),
            ),
          ),
          if (t != tunnels.last) SizedBox(width: 6 * s),
        ],
      ],
    );
  }
}

class _MiniSwitch extends StatelessWidget {
  const _MiniSwitch({required this.keyId, required this.value, required this.onChanged});

  final String keyId;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final recipe = MotionScope.of(context).recipe;
    return GestureDetector(
      key: ValueKey(keyId),
      behavior: HitTestBehavior.opaque,
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: Duration(milliseconds: recipe.controlMs),
        curve: ClampedCurve(recipe.controlCurve),
        width: 34 * s,
        height: 20 * s,
        padding: EdgeInsets.all(2 * s),
        alignment: value ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
        decoration: BoxDecoration(
          color: value ? AethColors.accentConnected : AethColors.bgScreen,
          borderRadius: BorderRadius.circular(10 * s),
        ),
        child: Container(
          width: 16 * s,
          height: 16 * s,
          decoration: BoxDecoration(shape: BoxShape.circle, color: AethColors.textPrimary),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// domain / IP editor sheet
// ---------------------------------------------------------------------------

class _RuleEditor extends StatefulWidget {
  const _RuleEditor({
    required this.profile,
    required this.tunnels,
    required this.rules,
    required this.kind,
    this.existing,
  });

  final ProtocolId profile;
  final List<HybridTunnel> tunnels;
  final List<HybridRule> rules;
  final HybridRuleKind kind;
  final HybridRule? existing;

  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late final TextEditingController _c = TextEditingController(text: widget.existing?.value ?? '');
  late String _tunnel = widget.existing?.tunnel ??
      widget.tunnels.firstWhere((t) => !t.isDefault, orElse: () => widget.tunnels.first).id;
  HybridInputError? _error;

  bool get _ip => widget.kind == HybridRuleKind.cidr;

  HybridRuleKind get _kind => _ip ? HybridRuleKind.cidr : HybridRouting.domainKindOf(_c.text);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  HybridRule? _candidate() {
    final v = HybridRouting.canonical(_kind, _c.text);
    if (v == null) return null;
    return HybridRule(
      id: widget.existing?.id ?? HybridRouting.newId(),
      kind: _kind,
      value: v,
      tunnel: _tunnel,
      enabled: widget.existing?.enabled ?? true,
    );
  }

  void _submit() {
    final err = HybridRouting.validate(widget.rules, _kind, _c.text, editingId: widget.existing?.id);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.of(context).pop(_candidate());
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final cand = _candidate();
    final overlaps = cand == null ? const <HybridRule>[] : HybridRouting.overlaps(widget.rules, cand);
    final errText = switch (_error) {
      HybridInputError.empty => strings.hybridErrEmpty,
      HybridInputError.invalid => strings.hybridErrInvalid,
      HybridInputError.duplicate => strings.hybridErrDuplicate,
      null => null,
    };
    return Padding(
      padding: EdgeInsets.only(
        left: 20 * s,
        right: 20 * s,
        top: 20 * s,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20 * s,
      ),
      child: Directionality(
        textDirection: appContentDirection(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_ip ? strings.hybridAddIp : strings.hybridAddDomain, style: _t(s, size: 15, w: FontWeight.w700)),
            SizedBox(height: 14 * s),
            TextField(
              key: const ValueKey('hybrid-editor-field'),
              controller: _c,
              autofocus: true,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _submit(),
              style: _t(s, size: 13, w: FontWeight.w500),
              decoration: InputDecoration(
                hintText: _ip ? strings.hybridIpHint : strings.hybridDomainHint,
                hintTextDirection: TextDirection.ltr,
                hintStyle: _t(s, size: 12, w: FontWeight.w400, color: AethColors.textSecondary),
                filled: true,
                fillColor: AethColors.sheetDescCard,
                errorText: errText,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12 * s),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12 * s),
                  borderSide: BorderSide(color: AethColors.accentConnected),
                ),
              ),
            ),
            SizedBox(height: 12 * s),
            Text(strings.hybridPickTunnel, style: _t(s, size: 12)),
            SizedBox(height: 8 * s),
            _TunnelChooser(
              keyId: 'hybrid-editor-tunnel',
              tunnels: widget.tunnels,
              selected: _tunnel,
              onSelect: (t) => setState(() => _tunnel = t),
            ),
            if (overlaps.isNotEmpty) ...[
              SizedBox(height: 10 * s),
              SettingInfoText(
                strings.hybridConflict.replaceAll('{rules}', overlaps.map((r) => r.value).join('، ')),
              ),
            ],
            SizedBox(height: 16 * s),
            SettingActionButton(keyId: 'hybrid-editor-save', label: strings.hybridSave, onTap: _submit),
          ],
        ),
      ),
    );
  }
}
