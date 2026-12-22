/// «حالت سایه» — the Shadow Mode settings page (docs/shadow-mode.md §10).
///
/// What the user can read here, honestly:
///  * whether Shadow is on, what it is doing right now (measuring, waiting
///    for a connection, paused for battery saver / recovery) and when it
///    checks next — the activity level is visible, not hidden;
///  * the CURRENT route's measured quality, confidence, success, latency
///    and jitter — or «unknown» when there is not enough fresh data (never
///    a placeholder number);
///  * every alternative with its real state: measured / checking /
///    unknown / stale / failing / not measurable now (with the reason);
///  * «which is better now?» — a recommendation only when the hysteresis
///    in shadow_policy.dart allows it; otherwise the honest reason;
///  * the privacy promise and a clear-history button.
///
/// Built from the same sub-page kit as the Auto page, so it follows every
/// theme / look (incl. look 3 «سایفون») and the accent automatically.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../connection/connection_store.dart';
import '../../connection/shadow/shadow_hub.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart' show appContentDirection;
import '../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';

class ShadowModeSettingsPage extends StatefulWidget {
  const ShadowModeSettingsPage({super.key, required this.store, this.hub});

  final ConnectionStore store;

  /// Test seam (defaults to the app's one hub).
  final ShadowHub? hub;

  @override
  State<ShadowModeSettingsPage> createState() => _ShadowModeSettingsPageState();
}

class _ShadowModeSettingsPageState extends State<ShadowModeSettingsPage> {
  ShadowHub get _hub => widget.hub ?? ShadowHub.instance;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _hub.addListener(_changed);
    widget.store.addListener(_changed);
    // «next check in N min» stays true while the page is open.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => _changed());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _hub.removeListener(_changed);
    widget.store.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final hub = _hub;
    final adv = hub.advisory;
    final active = adv.entries.where((e) => e.target.isActive).toList();
    final alts = adv.entries.where((e) => !e.target.isActive).toList();

    return SubPageFrame(
      store: widget.store,
      title: t.shadowTitle,
      icon: AppAssets.iconScan1,
      subtitle: t.shadowSub,
      children: () => [
        // ---- on/off + activity ----
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingToggleRow(
                keyId: 'shadow-enabled',
                icon: AppAssets.iconScan1,
                title: t.shadowTitle,
                description: t.shadowToggleDesc,
                value: hub.enabled,
                onChanged: (v) => hub.setEnabled(v),
              ),
            ],
          ),
        ),
        SizedBox(height: 24 * s),
        SubSectionHeading(icon: AppAssets.iconFilter5, title: t.shadowSecActivity),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingSegmented<ShadowActivity>(
                keyId: 'shadow-activity',
                options: [
                  (ShadowActivity.low, t.shadowActLow),
                  (ShadowActivity.balanced, t.shadowActBalanced),
                  (ShadowActivity.high, t.shadowActHigh),
                ],
                selected: hub.activity,
                onSelect: (a) => hub.setActivity(a),
                slotKeyOf: (a) => 'shadow-activity-${a.name}',
              ),
              const SubSectionDivider(),
              SettingInfoText(switch (hub.activity) {
                ShadowActivity.low => t.shadowActLowDesc,
                ShadowActivity.balanced => t.shadowActBalancedDesc,
                ShadowActivity.high => t.shadowActHighDesc,
              }),
            ],
          ),
        ),

        // ---- status ----
        SizedBox(height: 24 * s),
        SubSectionHeading(icon: AppAssets.iconActivity4, title: t.shadowSecNow),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _info('state', AppAssets.iconActivity4, t.shadowSecNow,
                  _stateText(t, hub)),
              const SubSectionDivider(),
              _info('last', AppAssets.iconTimeCircle1, t.shadowLastRound,
                  _ago(t, hub.lastRoundAtMs)),
              const SubSectionDivider(),
              _info('next', AppAssets.iconRedo, t.shadowNextRound,
                  _next(t, hub)),
              const SubSectionDivider(),
              _info('data', AppAssets.iconDownload, t.shadowDataUsed,
                  t.shadowKb((hub.bytesEstimate / 1024).ceil())),
              if (hub.enabled) ...[
                const SubSectionDivider(),
                SettingActionButton(
                  keyId: 'shadow-check-now',
                  label: t.shadowCheckNow,
                  busy: hub.running,
                  busyLabel: t.shadowRunning,
                  onTap: () => hub.runRoundNow(),
                ),
              ],
            ],
          ),
        ),

        // ---- current route ----
        if (hub.enabled && active.isNotEmpty) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
              icon: AppAssets.iconShieldTick, title: t.shadowSecActiveRoute),
          const SubSectionGap.headingToCard(),
          SubSectionCard(child: _RouteTile(entry: active.first, t: t)),
        ],

        // ---- verdict ----
        if (hub.enabled) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
              icon: AppAssets.iconGraphUp, title: t.shadowSecVerdict),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: SettingInfoText(_verdict(t, adv)),
          ),
        ],

        // ---- alternatives ----
        if (hub.enabled && alts.isNotEmpty) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
              icon: AppAssets.iconCategory, title: t.shadowSecAlternatives),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < alts.length; i++) ...[
                  if (i > 0) const SubSectionDivider(),
                  _RouteTile(entry: alts[i], t: t),
                ],
              ],
            ),
          ),
        ],

        // ---- clear + privacy ----
        SizedBox(height: 24 * s),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingActionButton(
                keyId: 'shadow-clear',
                label: t.shadowClear,
                onTap: () async {
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  final done = t.shadowClearDone;
                  await hub.clearHistory();
                  messenger?.showSnackBar(SnackBar(content: Text(done)));
                },
              ),
              const SubSectionDivider(),
              SettingInfoText(t.shadowPrivacy),
              const SubSectionDivider(),
              SettingInfoText(t.shadowAutoNote),
            ],
          ),
        ),
      ],
    );
  }

  Widget _info(String key, String icon, String title, String value) =>
      SettingNavRow(
        keyId: 'shadow-info-$key',
        icon: icon,
        title: title,
        trailingValue: value,
        chevron: false,
        onTap: () {},
      );

  String _stateText(AppStrings t, ShadowHub hub) {
    if (!hub.enabled) return t.shadowPauseDisabled;
    if (hub.running) return t.shadowRunning;
    if (hub.offlineRounds > 0 && hub.session.connected) {
      return t.shadowPauseOffline;
    }
    return switch (hub.plan?.pause) {
      ShadowPause.notConnected => t.shadowPauseNotConnected,
      ShadowPause.recovering => t.shadowPauseRecovering,
      ShadowPause.batterySaver => t.shadowPauseBattery,
      ShadowPause.offline => t.shadowPauseOffline,
      ShadowPause.disabled => t.shadowPauseDisabled,
      _ => hub.session.connected
          ? t.shadowActive
          : t.shadowPauseNotConnected,
    };
  }

  String _ago(AppStrings t, int? ms) {
    if (ms == null) return t.autoInfoNone;
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (d.inMinutes < 1) return t.autoAgoNow;
    if (d.inHours < 1) return t.autoAgoMin(d.inMinutes);
    if (d.inDays < 1) return t.autoAgoHour(d.inHours);
    return t.autoAgoDay(d.inDays);
  }

  String _next(AppStrings t, ShadowHub hub) {
    final at = hub.nextRoundAtMs;
    if (!hub.enabled || at == null || !hub.session.connected) {
      return t.autoInfoNone;
    }
    final m = ((at - DateTime.now().millisecondsSinceEpoch) / 60000).ceil();
    return m <= 0 ? t.shadowSoon : t.shadowInMin(m);
  }

  String _verdict(AppStrings t, ShadowAdvisory adv) {
    final rec = adv.recommendation;
    if (rec != null) {
      final e = adv.entries.firstWhere((x) => x.target.route.key == rec.routeKey);
      return t.shadowRec(routeName(t, e.target), rec.margin.round(),
          (rec.confidence * 100).round());
    }
    final comparable = adv.entries.where((e) =>
        !e.target.isActive && e.target.category == ShadowCategory.independent);
    if (comparable.isEmpty) return t.shadowRecNoAlt;
    final known = adv.entries
        .where((e) =>
            (e.target.isActive ||
                e.target.category == ShadowCategory.independent) &&
            e.status == ShadowRouteStatus.measured)
        .length;
    if (known < 2) return t.shadowRecNotEnough;
    return t.shadowRecNone;
  }
}

/// The user-facing name of a Shadow route.
String routeName(AppStrings t, ShadowTarget target) {
  final k = target.route.key;
  if (target.isActive) return t.protocolName(target.route.protocol);
  if (k == 'leg:warp') return t.shadowRouteLegWarp;
  if (k == 'leg:lantern') return t.shadowRouteLegLantern;
  if (k == 'wire:warp') return t.shadowRouteWire;
  return switch (target.family) {
    ShadowFamily.tor => t.shadowFamTor,
    ShadowFamily.psiphon => t.shadowFamPsiphon,
    ShadowFamily.lantern => t.shadowFamLantern,
    _ => t.shadowFamWarp,
  };
}

String limitText(AppStrings t, ShadowLimit l) => switch (l) {
      ShadowLimit.sharedInProcessCore => t.shadowLimitShared,
      ShadowLimit.singleInstanceSidecar => t.shadowLimitSidecar,
      ShadowLimit.privacyDisclosure => t.shadowLimitPrivacy,
      ShadowLimit.platformPath => t.shadowLimitPlatform,
      ShadowLimit.listenerUnknown => t.shadowLimitListener,
      ShadowLimit.platformUnsupported => t.shadowLimitUnsupported,
      ShadowLimit.notConnected => t.shadowLimitNotConnected,
      ShadowLimit.none => '',
    };

String statusText(AppStrings t, ShadowRouteStatus s) => switch (s) {
      ShadowRouteStatus.unknown => t.shadowStUnknown,
      ShadowRouteStatus.checking => t.shadowStChecking,
      ShadowRouteStatus.measured => '',
      ShadowRouteStatus.stale => t.shadowStStale,
      ShadowRouteStatus.failing => t.shadowStFailing,
      ShadowRouteStatus.unavailable => t.shadowStUnavailable,
    };

String? failureText(AppStrings t, FailureClass f) => switch (f) {
      FailureClass.listenerDown || FailureClass.engineRefused =>
        t.shadowFailListener,
      FailureClass.protocolFailure || FailureClass.hostUnreachable =>
        t.shadowFailProtocol,
      FailureClass.dnsFailure => t.shadowFailDns,
      FailureClass.timeout => t.shadowFailTimeout,
      FailureClass.badResponse => t.shadowFailBadResponse,
      _ => null,
    };

/// One route: name, status line, metrics, a quality bar in the accent.
class _RouteTile extends StatelessWidget {
  const _RouteTile({required this.entry, required this.t});

  final ShadowAdvisoryEntry entry;
  final AppStrings t;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final e = entry;
    final sc = e.score;
    final lines = <String>[];
    final health = e.target.category == ShadowCategory.healthCheckOnly;
    if (e.status == ShadowRouteStatus.unavailable) {
      lines.add(limitText(t, e.target.limit));
    } else {
      final st = statusText(t, e.status);
      if (st.isNotEmpty) lines.add(st);
      if (sc != null && sc.samples > 0) {
        final parts = <String>[
          if (!health && sc.quality != null)
            t.shadowQuality(sc.quality!.round()),
          if (health && sc.successRate != null)
            t.shadowReach((sc.successRate! * 100).round())
          else if (sc.successRate != null)
            t.shadowSuccess((sc.successRate! * 100).round()),
          if (sc.latencyEwmaMs != null)
            t.shadowLatency(sc.latencyEwmaMs!.round()),
          if (sc.jitterMs != null) t.shadowJitter(sc.jitterMs!.round()),
          if (!health) t.shadowConfidence((sc.confidence * 100).round()),
        ];
        if (parts.isNotEmpty) lines.add(parts.join(' · '));
        final f = failureText(t, sc.dominantFailure);
        if (f != null && e.status == ShadowRouteStatus.failing) lines.add(f);
      }
      if (e.anomaly.kind != AnomalyKind.none) {
        lines.add(e.anomaly.persistence == AnomalyPersistence.persistent
            ? t.shadowAnomalyPersistent
            : t.shadowAnomalyTransient);
      }
      if (e.target.sharesActiveEngine) lines.add(t.shadowLegNote);
      if (health) lines.add(t.shadowWireNote);
    }
    final q = health ? null : sc?.quality;
    final barColor = switch (e.status) {
      ShadowRouteStatus.failing => AethColors.semanticError,
      ShadowRouteStatus.stale => AethColors.textSecondary,
      _ => AethColors.accent,
    };
    return Directionality(
      textDirection: appContentDirection(context),
      child: Padding(
        key: ValueKey('shadow-route-${e.target.route.key}'),
        padding: EdgeInsets.symmetric(vertical: 4 * s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingRowLayout(
              icon: e.status == ShadowRouteStatus.unavailable
                  ? AppAssets.iconInformationCircle
                  : e.status == ShadowRouteStatus.failing
                      ? AppAssets.iconDangerTriangle
                      : AppAssets.iconWifi,
              title: routeName(t, e.target),
              description: lines.where((l) => l.isNotEmpty).join('\n'),
            ),
            if (q != null) ...[
              SizedBox(height: 8 * s),
              ClipRRect(
                borderRadius: BorderRadius.circular(4 * s),
                child: Stack(
                  children: [
                    Container(height: 4 * s, color: AethColors.hairline),
                    FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: (q / 100).clamp(0.0, 1.0),
                      child: Container(height: 4 * s, color: barColor),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
