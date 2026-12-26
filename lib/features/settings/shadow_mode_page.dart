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
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../connection/ahre/failover_intel.dart' show FailoverWhy;
import '../../connection/connection_store.dart';
import '../../connection/shadow/shadow_hub.dart';
import '../../connection/shadow/shadow_selftest.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart' show appContentDirection;
import '../../l10n/app_strings.dart';
import 'settings_controls.dart';
import 'subpage_frame.dart';
import '../../core/app_message.dart';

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
  bool _advanced = false;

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
    final active = adv.active;
    // v2: the wire check beside a WARP route is Auto's data, not a row.
    final alts = adv.entries
        .where((e) => !e.target.isActive && !e.target.supplement)
        .toList();
    final connected = hub.session.connected;
    final now = DateTime.now().millisecondsSinceEpoch;
    final memory = _memoryLines(t, hub);

    return SubPageFrame(
      store: widget.store,
      title: t.shadowTitle,
      icon: AppAssets.iconScan1,
      subtitle: t.shadowSub,
      children: () => [
        // ---- on/off + what it is doing right now ----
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
              const SubSectionDivider(),
              _info('state', AppAssets.iconActivity4, t.shadowSecNow,
                  _stateText(t, hub)),
            ],
          ),
        ),

        // ---- 1. «is my connection stable? degrading? why? how sure?» ----
        if (hub.enabled && connected && active != null) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
              icon: AppAssets.iconShieldTick, title: t.shadowSecSummary),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: _SummaryCard(
              t: t,
              hub: hub,
              entry: active,
              nowMs: now,
            ),
          ),
        ],

        // ---- 2. «is there a better alternative? why?» ----
        if (hub.enabled && connected) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
              icon: AppAssets.iconGraphUp, title: t.shadowSecVerdict),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              key: const ValueKey('shadow-verdict'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingInfoText(_verdict(t, adv)),
                if (_why(t, adv) case final why?) ...[
                  const SubSectionDivider(),
                  SettingInfoText(why),
                ],
              ],
            ),
          ),
        ],

        // ---- 3. alternatives (plain status; numbers in «details») ----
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
                  _RouteTile(entry: alts[i], t: t, detailed: false, hub: hub),
                ],
              ],
            ),
          ),
        ],

        // ---- 4. «on this network» (per-network memory) ----
        if (hub.enabled && memory.isNotEmpty) ...[
          SizedBox(height: 24 * s),
          SubSectionHeading(
              icon: AppAssets.iconWifi, title: t.shadowSecNetwork),
          const SubSectionGap.headingToCard(),
          SubSectionCard(
            child: Column(
              key: const ValueKey('shadow-network-memory'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final l in memory) SettingInfoText(l),
                const SubSectionDivider(),
                SettingInfoText(t.shadowNetMemoryNote),
              ],
            ),
          ),
        ],

        // ---- settings: activity + Auto feed ----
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
              if (ShadowFlags.autoFeed) ...[
                const SubSectionDivider(),
                SettingToggleRow(
                  keyId: 'shadow-autofeed',
                  icon: AppAssets.iconShuffle1,
                  title: t.shadowAutoFeed,
                  description: t.shadowAutoFeedDesc,
                  value: hub.autoFeedEnabled,
                  onChanged: (v) => hub.setAutoFeed(v),
                ),
              ],
              // v4 (docs §17): the separate probe engine — an informed,
              // explicit opt-in (off by default).
              if (ProbeEngineFlags.engine) ...[
                const SubSectionDivider(),
                SettingToggleRow(
                  keyId: 'shadow-probe-engine',
                  icon: AppAssets.iconScan1,
                  title: t.shadowProbeOptIn,
                  description: t.shadowProbeOptInDesc,
                  value: hub.probeOptIn,
                  onChanged: (v) => hub.setProbeOptIn(v),
                ),
              ],
            ],
          ),
        ),

        // ---- technical details (collapsed) ----
        SizedBox(height: 24 * s),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingNavRow(
                keyId: 'shadow-advanced',
                icon: AppAssets.iconSetting,
                title: t.shadowSecAdvanced,
                description: t.shadowAdvancedDesc,
                trailingValue: _advanced ? '−' : '+',
                chevron: false,
                onTap: () => setState(() => _advanced = !_advanced),
              ),
              if (_advanced) ..._details(t, hub, active, alts, now),
            ],
          ),
        ),

        // ---- clear + privacy ----
        SizedBox(height: 24 * s),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // docs §16 — «why Auto chose this fallback»: one plain
              // sentence for the newest automatic switch of this session
              // (no route, host, network or number is shown).
              if (_switchWhy(t, hub) case final why?) ...[
                SettingInfoText('${t.shadowWhyTitle}\n$why'),
                const SubSectionDivider(),
              ],
              // docs §15.6 — repeatable on-device check; the report is
              // privacy-safe (counts, states, route keys only).
              SettingActionButton(
                keyId: 'shadow-selftest',
                label: t.shadowSelfTest,
                onTap: () async {
                  final dir = await FileShadowKv.platformDirectory();
                  final r = await ShadowSelfTest.run(
                    hub.selfTestInputs(),
                    nowMs: DateTime.now().millisecondsSinceEpoch,
                    storageDirectory: dir,
                  );
                  await Clipboard.setData(ClipboardData(text: r.toText()));
                  final msg = switch (r.worst) {
                    SelfCheckStatus.fail => t.shadowSelfTestFail,
                    SelfCheckStatus.warn => t.shadowSelfTestWarn,
                    _ => t.shadowSelfTestPass,
                  };
                  if (!context.mounted) return;
                  AppMessage.show(
                    context,
                    msg,
                    tone: switch (r.worst) {
                      SelfCheckStatus.fail => AppMessageTone.error,
                      SelfCheckStatus.warn => AppMessageTone.warning,
                      _ => AppMessageTone.success,
                    },
                  );
                },
              ),
              const SubSectionDivider(),
              SettingActionButton(
                keyId: 'shadow-clear',
                label: t.shadowClear,
                onTap: () async {
                  final done = t.shadowClearDone;
                  await hub.clearHistory();
                  if (!context.mounted) return;
                  AppMessage.show(context, done, tone: AppMessageTone.success);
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

  List<Widget> _details(AppStrings t, ShadowHub hub, ShadowAdvisoryEntry? active,
      List<ShadowAdvisoryEntry> alts, int now) {
    final wire = _wireLine(t, hub, now);
    return [
      const SubSectionDivider(),
      _info('last', AppAssets.iconTimeCircle1, t.shadowLastRound,
          _ago(t, hub.lastRoundAtMs)),
      const SubSectionDivider(),
      _info('next', AppAssets.iconRedo, t.shadowNextRound, _next(t, hub)),
      const SubSectionDivider(),
      _info('data', AppAssets.iconDownload, t.shadowDataUsed,
          t.shadowKb((hub.bytesEstimate / 1024).ceil())),
      const SubSectionDivider(),
      _info('store', AppAssets.iconChart, t.shadowStoreSize,
          t.shadowKb((hub.history.lastPersistBytes / 1024).ceil())),
      if (hub.enabled && active != null) ...[
        const SubSectionDivider(),
        _RouteTile(entry: active, t: t, detailed: true, hub: hub),
      ],
      if (hub.enabled)
        for (final a in alts.where((e) => e.target.probeable)) ...[
          const SubSectionDivider(),
          _RouteTile(entry: a, t: t, detailed: true, hub: hub),
        ],
      if (wire != null) ...[
        const SubSectionDivider(),
        SettingInfoText(wire),
      ],
      const SubSectionDivider(),
      SettingInfoText(t.shadowPhaseNote),
    ];
  }

  String? _wireLine(AppStrings t, ShadowHub hub, int now) {
    final net = hub.advisory.networkKey;
    if (!hub.enabled || net.isEmpty) return null;
    final has = hub.samples.any((x) =>
        x.kind == MeasurementKind.wireReachability && x.networkKey == net);
    if (!has) return null;
    final e = ShadowAutoPolicy.build(
      entries: hub.advisory.entries,
      samples: hub.samples,
      nowMs: now,
      networkKey: net,
    );
    String v(ShadowObservation? o) => o == null
        ? t.shadowNa
        : o.p >= 0.8
            ? t.shadowYes
            : o.p <= 0.2
                ? t.shadowNo
                : t.shadowNa;
    return t.shadowWireLine(v(e.udp), v(e.tcp));
  }

  List<String> _memoryLines(AppStrings t, ShadowHub hub) {
    final net = hub.advisory.networkKey;
    if (!hub.enabled || net.isEmpty) return const [];
    final routes = hub.history.memory.routesOf(net).entries
        .where((e) => e.value.n >= 3 && e.value.successRate != null)
        .toList()
      ..sort((a, b) => b.value.n.compareTo(a.value.n));
    return [
      for (final e in routes.take(4))
        if (memoryRouteName(t, e.key) case final name?)
          e.value.latencyMs == null
              ? t.shadowNetMemoryNoLat(
                  name, (e.value.successRate! * 100).round())
              : t.shadowNetMemory(name, (e.value.successRate! * 100).round(),
                  e.value.latencyMs!.round()),
    ];
  }

  String? _switchWhy(AppStrings t, ShadowHub hub) {
    final d = hub.failoverDecisions;
    return switch (FailoverWhy.of(d.isEmpty ? null : d.last)) {
      null => null,
      FailoverWhy.networkDown => t.shadowWhyNetworkDown,
      FailoverWhy.sharedPart => t.shadowWhySharedPart,
      FailoverWhy.shadowSawWorking => t.shadowWhyShadowSaw,
      FailoverWhy.avoidedRecentFailure => t.shadowWhyAvoidedFailure,
      FailoverWhy.usualOrder => t.shadowWhyUsualOrder,
      FailoverWhy.noAlternative => t.shadowWhyNoAlternative,
    };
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

  /// The same-round evidence behind a recommendation, in words.
  String? _why(AppStrings t, ShadowAdvisory adv) {
    final rec = adv.recommendation;
    if (rec == null) return null;
    final p = adv.paired[rec.routeKey];
    if (p == null) return null;
    final e = adv.entries.firstWhere((x) => x.target.route.key == rec.routeKey);
    final name = routeName(t, e.target);
    if (p.latencyPairs >= PairedComparison.minPairs &&
        p.altFasterShare >= 0.75 &&
        p.medianDeltaMs != null) {
      return t.shadowRecWhy(p.latencyPairs, name,
          (p.altFasterShare * 100).round(), (-p.medianDeltaMs!).round());
    }
    if (p.altOnlyOk >= 2) return t.shadowRecWhyWorks(name);
    return null;
  }
}

/// The summary: verdict, trend, likely cause, confidence, a sparkline of
/// the active route's response time, and «check now».
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.t,
    required this.hub,
    required this.entry,
    required this.nowMs,
  });

  final AppStrings t;
  final ShadowHub hub;
  final ShadowAdvisoryEntry entry;
  final int nowMs;

  @override
  Widget build(BuildContext context) {
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final sc = entry.score;
    final net = hub.advisory.networkKey;
    final verdict = ShadowSummaryBuilder.verdict(
      sc,
      trend: entry.trend.trend,
      persistentAnomaly:
          entry.anomaly.persistence == AnomalyPersistence.persistent,
    );
    final title = switch (verdict) {
      StabilityVerdict.unknown => t.shadowVerdictUnknown,
      StabilityVerdict.stable => t.shadowVerdictStable,
      StabilityVerdict.mostlyStable => t.shadowVerdictMostly,
      StabilityVerdict.unstable => t.shadowVerdictUnstable,
      StabilityVerdict.failing => t.shadowVerdictFailing,
    };
    final trend = switch (entry.trend.trend) {
      ShadowTrend.unknown => t.shadowTrendUnknown,
      ShadowTrend.steady => t.shadowTrendSteady,
      ShadowTrend.improving => t.shadowTrendImproving,
      ShadowTrend.degrading =>
        t.shadowTrendDegrading(math.max(1, entry.trend.spanMinutes)),
      ShadowTrend.volatile => t.shadowTrendVolatile,
    };
    final cause = switch (entry.diagnosis.fault) {
      ShadowFault.route => t.shadowCauseRoute,
      ShadowFault.network => t.shadowCauseNetwork,
      ShadowFault.destination => t.shadowCauseDestination,
      ShadowFault.dns => t.shadowCauseDns,
      ShadowFault.measurement => t.shadowCauseMeasurement,
      ShadowFault.none || ShadowFault.unknown => null,
    };
    final rounds = ShadowRounds.of(entry.target.route.key, hub.samples,
        networkKey: net, sinceMs: nowMs - const Duration(hours: 3).inMilliseconds);
    final conf = sc == null
        ? null
        : '${switch (bandOf(sc.confidence)) {
            ConfidenceBand.low => t.shadowConfLow,
            ConfidenceBand.medium => t.shadowConfMedium,
            ConfidenceBand.high => t.shadowConfHigh,
          }}\n${t.shadowBasedOn(ShadowRounds.of(entry.target.route.key, hub.samples, networkKey: net, sinceMs: nowMs - const Duration(hours: 24).inMilliseconds).length)}';
    final icon = switch (verdict) {
      StabilityVerdict.failing ||
      StabilityVerdict.unstable =>
        AppAssets.iconDangerTriangle,
      StabilityVerdict.unknown => AppAssets.iconInformationCircle,
      _ => AppAssets.iconShieldTick,
    };
    return Column(
      key: const ValueKey('shadow-summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingRowLayout(
          icon: icon,
          title: title,
          description: [
            routeName(t, entry.target),
            trend,
            ?cause,
            ?conf,
          ].join('\n'),
        ),
        if (rounds.length >= 2) ...[
          SizedBox(height: 10 * s),
          Directionality(
            textDirection: appContentDirection(context),
            child: Text(
              '${t.shadowChartLabel}\n${t.shadowChartFails}',
              textAlign: TextAlign.start,
              style: settingsDescStyle(s),
            ),
          ),
          SizedBox(height: 6 * s),
          SizedBox(
            key: const ValueKey('shadow-sparkline'),
            height: 56 * s,
            child: CustomPaint(
              painter: ShadowSparklinePainter(
                points: rounds,
                fromMs: nowMs - const Duration(hours: 3).inMilliseconds,
                toMs: nowMs,
                line: AethColors.accent,
                fail: AethColors.semanticError,
                grid: AethColors.hairline,
              ),
            ),
          ),
        ],
        const SubSectionDivider(),
        SettingActionButton(
          keyId: 'shadow-check-now',
          label: t.shadowCheckNow,
          busy: hub.running,
          busyLabel: t.shadowRunning,
          onTap: () => hub.runRoundNow(),
        ),
      ],
    );
  }
}

/// A tiny time-series of round response times (accent line) with failed
/// rounds as dots along the top (error colour). Time runs left → right on
/// every locale (a chart axis, not text).
class ShadowSparklinePainter extends CustomPainter {
  ShadowSparklinePainter({
    required this.points,
    required this.fromMs,
    required this.toMs,
    required this.line,
    required this.fail,
    required this.grid,
  });

  final List<RoundPoint> points;
  final int fromMs, toMs;
  final Color line, fail, grid;

  @override
  void paint(Canvas canvas, Size size) {
    final lat = [
      for (final p in points)
        if (p.latencyMs != null) p.latencyMs!,
    ];
    final gp = Paint()
      ..color = grid
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height - 0.5),
        Offset(size.width, size.height - 0.5), gp);
    double x(int at) =>
        size.width * ((at - fromMs) / math.max(1, toMs - fromMs)).clamp(0.0, 1.0);
    if (lat.isNotEmpty) {
      final lo = lat.reduce(math.min).toDouble();
      final hi = lat.reduce(math.max).toDouble();
      final span = math.max(1.0, hi - lo);
      double y(int ms) =>
          size.height - 6 - (size.height - 14) * ((ms - lo) / span);
      final path = Path();
      var first = true;
      for (final p in points) {
        if (p.latencyMs == null) continue;
        final o = Offset(x(p.atMs), y(p.latencyMs!));
        if (first) {
          path.moveTo(o.dx, o.dy);
          first = false;
        } else {
          path.lineTo(o.dx, o.dy);
        }
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = line
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round);
    }
    final fp = Paint()..color = fail;
    for (final p in points) {
      if (p.ok != null && p.ok! < 0.5) {
        canvas.drawCircle(Offset(x(p.atMs), 4), 3, fp);
      }
    }
  }

  @override
  bool shouldRepaint(ShadowSparklinePainter o) =>
      o.points != points || o.line != line || o.toMs != toMs;
}

/// The user-facing name of a Shadow route.
String routeName(AppStrings t, ShadowTarget target) {
  final k = target.route.key;
  if (target.isActive) return t.protocolName(target.route.protocol);
  if (k == 'leg:warp' || k.startsWith('leg:warp:')) {
    return t.shadowRouteLegWarp;
  }
  if (k == 'leg:lantern') return t.shadowRouteLegLantern;
  if (k == 'wire:warp') return t.shadowRouteWire;
  // v4: the separate probe engine's rows.
  if (k == 'probe:warp') return t.shadowRouteProbeBlock;
  if (target.viaProbeEngine) {
    final tile = target.tile ?? target.route.protocol;
    final name = tile == ProtocolId.masque
        ? '${t.protocolName(tile)} (${target.h2 ? 'HTTP/2' : 'HTTP/3'})'
        : t.protocolName(tile);
    return t.shadowRouteProbe(name);
  }
  return switch (target.family) {
    ShadowFamily.tor => t.shadowFamTor,
    ShadowFamily.psiphon => t.shadowFamPsiphon,
    ShadowFamily.lantern => t.shadowFamLantern,
    _ => t.shadowFamWarp,
  };
}

/// A remembered route's name (per-network memory keys); null = not shown.
String? memoryRouteName(AppStrings t, String key) {
  if (key.startsWith('active:')) {
    final m = key.substring('active:'.length);
    for (final p in ProtocolId.values) {
      if (p.name == m) return t.protocolName(p);
    }
    return null;
  }
  if (key.startsWith('leg:warp')) return t.shadowRouteLegWarp;
  if (key == 'leg:lantern') return t.shadowRouteLegLantern;
  return null; // wire checks are not «routes» to the user
}

String limitText(AppStrings t, ShadowLimit l) => switch (l) {
      ShadowLimit.sharedInProcessCore => t.shadowLimitShared,
      ShadowLimit.singleInstanceSidecar => t.shadowLimitSidecar,
      ShadowLimit.privacyDisclosure => t.shadowLimitPrivacy,
      ShadowLimit.platformPath => t.shadowLimitPlatform,
      ShadowLimit.listenerUnknown => t.shadowLimitListener,
      ShadowLimit.platformUnsupported => t.shadowLimitUnsupported,
      ShadowLimit.notConnected => t.shadowLimitNotConnected,
      ShadowLimit.needsIsolatedEngine => t.shadowLimitIsolated,
      ShadowLimit.probeOptInOff => t.shadowLimitOptIn,
      ShadowLimit.resourcePolicy => t.shadowLimitResource,
      ShadowLimit.probeIdentityPending => t.shadowLimitIdentity,
      ShadowLimit.explicitOptInRequired => t.shadowLimitTorOptIn,
      ShadowLimit.incompleteProbe => t.shadowLimitIncomplete,
      ShadowLimit.none => '',
    };

/// v4 (docs §17.5) — WHAT a row's measurement proves, in words. Rows of
/// different levels are shown as such and never ranked against each other.
String? levelText(AppStrings t, ShadowAdvisoryEntry e, ShadowHub? hub) {
  final x = e.target;
  if (e.status == ShadowRouteStatus.unavailable) return null; // the reason
  if (x.isActive) return t.shadowLvlActive;
  if (x.category == ShadowCategory.healthCheckOnly) return t.shadowLvlHealth;
  if (x.sharesActiveEngine) return t.shadowLvlLeg;
  if (x.viaProbeEngine) {
    final r = hub?.engineResults[x.route.key];
    if (r == null) return t.shadowLvlNotYet;
    if (r.invalid != null) return t.shadowLimitIncomplete;
    if (r.limit == ProbeLimit.identityPending) return t.shadowLimitIdentity;
    return switch (r.level) {
      MeasurementLevel.endToEnd => t.shadowLvlEndToEnd,
      MeasurementLevel.tunnelUp => t.shadowLvlTunnelOnly,
      _ => r.bringUpMs == null ? t.shadowLvlNotYet : t.shadowLvlNotUp,
    };
  }
  return t.shadowLvlEndToEnd;
}

/// v4 — «last measured N min ago», plus the stale note past the Auto
/// freshness window (an old result is never shown as current).
List<String> freshnessLines(AppStrings t, ShadowScore? sc, int nowMs) {
  final at = sc?.newestAtMs;
  if (at == null) return const [];
  final min = ((nowMs - at) / 60000).floor();
  return [
    if (min <= 0) t.shadowLastMeasuredNow else t.shadowLastMeasured(min),
    if (nowMs - at > ShadowAutoPolicy.maxAge.inMilliseconds) t.shadowStaleNote,
  ];
}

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
  const _RouteTile({
    required this.entry,
    required this.t,
    this.detailed = false,
    this.hub,
  });

  final ShadowAdvisoryEntry entry;
  final AppStrings t;

  /// v2: the alternatives list shows plain status (and the confidence in
  /// words); the numbers live in «technical details».
  final bool detailed;
  final ShadowHub? hub;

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
      final lvl = levelText(t, e, hub);
      if (lvl != null) lines.add(lvl);
      lines.addAll(freshnessLines(
          t, sc, DateTime.now().millisecondsSinceEpoch));
      if (sc != null && sc.samples > 0 && !detailed) {
        if (!health && sc.known) {
          lines.add(switch (bandOf(sc.confidence)) {
            ConfidenceBand.low => t.shadowConfLow,
            ConfidenceBand.medium => t.shadowConfMedium,
            ConfidenceBand.high => t.shadowConfHigh,
          });
        }
        final f = failureText(t, sc.dominantFailure);
        if (f != null && e.status == ShadowRouteStatus.failing) lines.add(f);
      }
      if (sc != null && sc.samples > 0 && detailed) {
        final h = hub;
        final ph = h == null
            ? null
            : ShadowPhases.medians(e.target.route.key, h.samples,
                nowMs: DateTime.now().millisecondsSinceEpoch,
                networkKey: h.advisory.networkKey);
        final parts = <String>[
          if (!health && sc.quality != null)
            t.shadowQuality(sc.quality!.round()),
          if (health && sc.successRate != null)
            t.shadowReach((sc.successRate! * 100).round())
          else if (sc.successRate != null)
            t.shadowSuccess((sc.successRate! * 100).round()),
          if (sc.latencyEwmaMs != null)
            t.shadowLatency(sc.latencyEwmaMs!.round()),
          if (ph?.setupMs != null) t.shadowSetupMs(ph!.setupMs!),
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
      if (e.target.viaProbeEngine) lines.add(t.shadowProbeNote);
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
        key: ValueKey(detailed
            ? 'shadow-route-detail-${e.target.route.key}'
            : 'shadow-route-${e.target.route.key}'),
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
