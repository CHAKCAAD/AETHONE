/// «مدیریت داده» — Smart Data Manager (docs/data-manager.md).
///
/// The Traffic Analytics entry of Settings now opens this page; the tunnel
/// dashboard (live speed, routes, domains) is unchanged and one tap away.
///   * Overview — today / this month / remaining budget, Mobile vs Wi-Fi,
///     30-day trend, insights, limits & alerts, top apps;
///   * Apps — every app with its usage, limit %, status; sort and search;
///   * Data Saver — profile, schedule, auto-Economy, budgets, exemptions;
///   * [DmAppDetailPage] — one app: chart per range, Mobile/Wi-Fi split,
///     its limits (add / edit / pause / release / extra), alert history.
/// Every figure is a read of the native side; an absent figure is «—» /
/// «not measured», never zero. No string is hard-coded (DmStrings).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../analytics/traffic_client.dart';
import '../../connection/app_catalog.dart';
import '../../connection/connection_store.dart';
import '../../core/app_assets.dart';
import '../../core/design_tokens.dart';
import '../../core/motion.dart';
import '../../datamanager/dm_client.dart';
import '../../datamanager/dm_models.dart';
import '../../datamanager/dm_strings.dart';
import '../analytics/traffic_analytics_page.dart' show AppIconBox, TrafficAnalyticsPage;
import '../settings/settings_controls.dart';
import '../settings/subpage_frame.dart';
import 'dm_widgets.dart';

List<Widget> _dir(BuildContext context, List<Widget> blocks) {
  final d = appContentDirection(context);
  return [for (final b in blocks) Directionality(textDirection: d, child: b)];
}

void _push(BuildContext context, ConnectionStore store, Widget page) {
  Navigator.of(context).push(aethPageRoute<void>(style: store.effectiveMotionStyle(context), builder: (_) => page));
}

String _label(BuildContext context, String app) {
  final s = DmStrings.of(context);
  if (app == '~removed') return s.g('removedApps');
  if (app == '~tethering') return s.g('tethering');
  return TrafficClient.instance.labelOf(app) ?? app;
}

void _toast(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      content: Text(text, style: dmText(context, 12, color: Colors.white)),
    ),
  );
}

/// Most constrained active status of an app (highest %), or null.
DmStatus? _worst(List<DmStatus> st) {
  final act = [
    for (final s in st)
      if (!const {'DISABLED', 'EXPIRED'}.contains(s.state)) s,
  ];
  if (act.isEmpty) return null;
  act.sort((a, b) => b.percent.compareTo(a.percent));
  return act.first;
}

// ---------------------------------------------------------------------------
// The page
// ---------------------------------------------------------------------------

class DataManagerPage extends StatefulWidget {
  const DataManagerPage({super.key, required this.store, this.client, this.catalog});
  final ConnectionStore store;

  /// Test seams (null = the real channel).
  final DmClient? client;
  final AppCatalogChannel? catalog;

  @override
  State<DataManagerPage> createState() => _DataManagerPageState();
}

enum _Sort { usage, percent, remaining }

class _DataManagerPageState extends State<DataManagerPage> {
  late final DmClient _c = widget.client ?? DmClient.instance;
  late final AppCatalogChannel _cat = widget.catalog ?? MethodChannelAppCatalog();
  late final AppLifecycleListener _life;
  DmState? _st;
  DmOverview _ov = DmOverview.empty;
  List<({String pkg, String label})> _installed = const [];
  bool _loading = true;
  bool _error = false;
  int _tab = 0;
  _Sort _sort = _Sort.usage;
  String _q = '';

  @override
  void initState() {
    super.initState();
    // reload after returning from the Usage Access screen
    _life = AppLifecycleListener(onResume: () => unawaited(_load()));
    unawaited(_load());
  }

  String? _stringsFor;

  /// Native notifications follow the in-app language: hand the texts over
  /// whenever the language (and so this dependency) changes.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = DmStrings.of(context);
    final code = Localizations.maybeLocaleOf(context)?.languageCode;
    if (_c.supported && code != _stringsFor) {
      _stringsFor = code;
      unawaited(_c.setStrings(s.notificationStrings()));
    }
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_c.supported) {
      setState(() => _loading = false);
      return;
    }
    try {
      final st = await _c.state();
      final ov = await _c.overview(days: 31);
      final apps = await _cat.installedApps();
      await TrafficClient.instance.resolveLabels({...ov.apps.map((a) => a.app), ...?st?.rules.map((r) => r.rule.app)});
      if (!mounted) return;
      setState(() {
        _st = st;
        _ov = ov;
        _installed = [for (final a in apps) (pkg: a.packageName, label: a.label)];
        _loading = false;
        _error = false;
      });
    } catch (e) {
      debugPrint('DataManager: load failed: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  void _apply(DmState st) => setState(() => _st = st);

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    return SubPageFrame(
      store: widget.store,
      title: s.g('title'),
      icon: AppAssets.iconChart,
      subtitle: s.g('subtitle'),
      children: () => _dir(context, [
        if (!_c.supported)
          DmNote(s.g('notAvailable'))
        else ...[
          SettingSegmented<int>(
            keyId: 'dm-tab',
            options: [(0, s.g('tabOverview')), (1, s.g('tabApps')), (2, s.g('tabSaver'))],
            selected: _tab,
            onSelect: (t) => setState(() => _tab = t),
          ),
          SizedBox(height: 14 * sc),
          if (_loading)
            Padding(
              padding: EdgeInsets.all(24 * sc),
              child: Center(child: Text('…', style: dmText(context, 14))),
            )
          else if (_error)
            DmNote(s.g('errorLoading'), icon: Icons.error_outline_rounded)
          else
            ...switch (_tab) {
              0 => _overview(context),
              1 => _apps(context),
              _ => _saver(context),
            },
          SizedBox(height: 24 * sc),
        ],
      ]),
    );
  }

  // ------------------------------------------------------------ overview --

  List<Widget> _overview(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final st = _st ?? DmState.empty;
    final days = _ov.days;
    final today = days.isNotEmpty ? days.last : null;
    final month = days
        .where((d) => d.t >= _ov.monthStart)
        .fold<DmUsage>(
          const DmUsage(),
          (a, b) => DmUsage(
            mobileUp: a.mobileUp + b.mobileUp,
            mobileDown: a.mobileDown + b.mobileDown,
            wifiUp: a.wifiUp + b.wifiUp,
            wifiDown: a.wifiDown + b.wifiDown,
          ),
        );
    final mb = st.budgetOf(DmNet.mobile);
    final totals = [for (final d in days) d.total];
    final spikes = DmInsights.spikes(totals);
    final shown = days.length > 30 ? days.length - 30 : 0;
    final avg = DmInsights.dailyAverage(totals);
    final now = DateTime.now().millisecondsSinceEpoch;
    final monthEnd = DateTime(DateTime.now().year, DateTime.now().month + 1).millisecondsSinceEpoch;
    final cur = _ov.apps.fold<int>(0, (a, b) => a + b.total);
    final prev = _ov.prevApps.fold<int>(0, (a, b) => a + b.total);
    final change = DmInsights.changePct(cur, prev);
    final near = DmInsights.nearLimit(st.rules);
    return [
      if (!st.usageAccess) ...[_UsageAccessCard(onGrant: () => unawaited(_c.openUsageAccess())), const SubSectionGap.cardToHeading()],
      if (st.degraded != null) DmNote(s.g('cap_store-degraded'), icon: Icons.warning_amber_rounded, color: AethColors.semanticWarning),
      if (st.enforcementError != null) DmNote(s.g('enforcementError'), icon: Icons.warning_amber_rounded, color: AethColors.semanticWarning),
      if (st.unresolvedOpenFlows > 0)
        DmNote(s.f('partialEnforcement', {'n': st.unresolvedOpenFlows}), icon: Icons.info_outline_rounded, color: AethColors.semanticWarning),
      if (!st.usageAccess && !st.analytics) DmNote(s.g('um_analytics-off'), icon: Icons.help_outline_rounded, color: AethColors.semanticWarning),
      if (st.usageAccess) ...[
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: DmStat(s.g('today'), today == null ? '—' : dmBytes(today.total), big: true)),
                  Expanded(child: DmStat(s.g('thisMonth'), dmBytes(month.total), big: true)),
                ],
              ),
              SizedBox(height: 12 * sc),
              Row(
                children: [
                  Expanded(child: DmStat(s.g('mobile'), dmBytes(month.mobile), dot: DmPalette.mobile)),
                  Expanded(child: DmStat(s.g('wifi'), dmBytes(month.wifi), dot: DmPalette.wifi)),
                ],
              ),
              if (mb != null) ...[
                SizedBox(height: 12 * sc),
                DmStat('${s.g('remaining')} · ${s.g('mobileBudget')}', dmBytes(mb.remaining)),
                SizedBox(height: 6 * sc),
                DmProgress(pct: mb.percent),
              ],
            ],
          ),
        ),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconGraphUp, title: s.g('trend')),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: DmStackedBars(
            days: days.length > 30 ? days.sublist(days.length - 30) : days,
            mobileLabel: s.g('mobile'),
            wifiLabel: s.g('wifi'),
            marks: {
              for (final i in spikes)
                if (i >= shown) i - shown,
            },
          ),
        ),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconActivity4, title: s.g('insights')),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (avg != null) DmNote(s.f('avgDay', {'x': dmBytes(avg.round())}), icon: Icons.calendar_today_rounded),
              if (_ov.monthStart > 0)
                DmNote(
                  s.f('monthEstimate', {'x': dmBytes(DmInsights.periodEstimate(used: month.total, start: _ov.monthStart, end: monthEnd, now: now))}),
                  icon: Icons.trending_up_rounded,
                ),
              if (change != null) DmNote(s.f(change <= 0 ? 'lessThanLast' : 'moreThanLast', {'n': change.abs().round()}), icon: Icons.compare_arrows_rounded),
              if (spikes.isNotEmpty) DmNote(s.f('spike', {'d': dmDay(days[spikes.last].t)}), icon: Icons.bolt_rounded, color: AethColors.semanticWarning),
            ],
          ),
        ),
      ] else
        DmNote(s.g('tunnelOnlyNote')),
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconNotification, title: s.g('quotaStatus')),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: st.rules.isEmpty
            ? Column(
                children: [
                  Icon(Icons.data_usage_rounded, size: 28 * sc, color: AethColors.textSecondary.withValues(alpha: 0.5)),
                  SizedBox(height: 8 * sc),
                  Text(
                    s.g('noRules'),
                    textAlign: TextAlign.center,
                    style: dmText(context, 13, w: FontWeight.w600),
                  ),
                  SizedBox(height: 4 * sc),
                  Text(
                    s.g('noRulesBody'),
                    textAlign: TextAlign.center,
                    style: dmText(context, 10.5, color: AethColors.textSecondary, height: 1.6),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final r in (near.isEmpty ? st.rules.take(4) : near.take(6))) _StatusRow(st: r, onTap: () => _openApp(r.rule.app)),
                  if (st.refusedFlows > 0) DmNote(s.f('refused', {'n': st.refusedFlows}), icon: Icons.block_rounded),
                ],
              ),
      ),
      if (st.usageAccess && _ov.apps.isNotEmpty) ...[
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconFilter5, title: s.g('topConsumers')),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            children: [
              for (final a in DmInsights.top(_ov.apps, DmNet.any)) _UsageRow(app: a.app, usage: a, statuses: st.rulesOf(a.app), onTap: () => _openApp(a.app)),
            ],
          ),
        ),
      ],
      const SubSectionGap.cardToHeading(),
      SubSectionCard(
        child: SettingNavRow(
          keyId: 'dm-tunnel-analytics',
          icon: AppAssets.iconGraphUp,
          title: s.g('tunnelAnalytics'),
          description: s.g('tunnelAnalyticsDesc'),
          onTap: () => _push(context, widget.store, TrafficAnalyticsPage(store: widget.store)),
        ),
      ),
    ];
  }

  void _openApp(String app) {
    if (app.startsWith('~') || app.startsWith('uid:')) return;
    _push(context, widget.store, DmAppDetailPage(store: widget.store, app: app, client: _c, initial: _st ?? DmState.empty, onChanged: (st) => _apply(st)));
  }

  // ---------------------------------------------------------------- apps --

  List<Widget> _apps(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final st = _st ?? DmState.empty;
    final usage = {for (final a in _ov.apps) a.app: a};
    final pkgs = <String>{
      ...st.rules.map((r) => r.rule.app),
      ...usage.keys.where((k) => !k.startsWith('~') && !k.startsWith('uid:')),
      ..._installed.map((i) => i.pkg),
    };
    final labels = {for (final i in _installed) i.pkg: i.label};
    String label(String p) => labels[p] ?? _label(context, p);
    final q = _q.trim().toLowerCase();
    final rows = [
      for (final p in pkgs)
        if (q.isEmpty || label(p).toLowerCase().contains(q) || p.contains(q)) (pkg: p, use: usage[p], worst: _worst(st.rulesOf(p))),
    ];
    int used(({String pkg, DmUsage? use, DmStatus? worst}) r) => r.use?.total ?? r.worst?.used ?? 0;
    rows.sort(
      (a, b) => switch (_sort) {
        _Sort.usage => used(b).compareTo(used(a)),
        _Sort.percent => (b.worst?.percent ?? -1).compareTo(a.worst?.percent ?? -1),
        _Sort.remaining => (a.worst?.remaining ?? 1 << 62).compareTo(b.worst?.remaining ?? 1 << 62),
      },
    );
    return [
      if (!st.usageAccess) ...[DmNote(s.g('tunnelOnlyNote')), SizedBox(height: 8 * sc)],
      _SearchField(hint: s.g('searchApps'), onChanged: (v) => setState(() => _q = v)),
      SizedBox(height: 10 * sc),
      SettingPills<_Sort>(
        keyId: 'dm-sort',
        options: [(_Sort.usage, s.g('sortUsage')), (_Sort.percent, s.g('sortPercent')), (_Sort.remaining, s.g('sortRemaining'))],
        selected: _sort,
        onSelect: (v) => setState(() => _sort = v),
      ),
      SizedBox(height: 12 * sc),
      SubSectionCard(
        child: Column(
          children: [
            for (final r in rows.take(150)) _UsageRow(app: r.pkg, label: label(r.pkg), usage: r.use, statuses: st.rulesOf(r.pkg), onTap: () => _openApp(r.pkg)),
          ],
        ),
      ),
    ];
  }

  // ---------------------------------------------------------------- saver --

  List<Widget> _saver(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final st = _st ?? DmState.empty;
    final sv = st.saver;
    final night = sv.schedules.any((x) => x.profile == 'economy' && x.fromMin == 0 && x.toMin == 7 * 60);
    final reason = switch (st.profileReason) {
      'auto' => s.g('reasonAuto'),
      'schedule' => s.g('reasonSchedule'),
      _ => s.g('reasonManual'),
    };
    Future<void> save(DmSaver n) async {
      try {
        _apply(await _c.setSaver(n));
      } catch (_) {
        if (context.mounted) _toast(context, s.g('invalid'));
      }
    }

    final monthlyDays = [for (final d in _ov.days) d.mobile];
    return [
      SubSectionHeading(icon: AppAssets.iconFilter1, title: s.g('profile'), subtitle: '${s.g(st.profileId)} · $reason'),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingPills<String>(
              keyId: 'dm-profile',
              options: [('economy', s.g('economy')), ('balanced', s.g('balanced')), ('unlimited', s.g('unlimited'))],
              selected: sv.manual,
              onSelect: (p) => unawaited(save(sv.copyWith(manual: p))),
            ),
            SizedBox(height: 8 * sc),
            DmNote(switch (sv.manual) {
              'economy' => s.f('economyDesc', {'n': sv.economyScalePct}),
              'unlimited' => s.g('unlimitedDesc'),
              _ => s.g('balancedDesc'),
            }),
            SizedBox(height: 6 * sc),
            Text(s.g('economyScale'), style: dmText(context, 11, color: AethColors.textSecondary)),
            SizedBox(height: 6 * sc),
            SettingPills<int>(
              keyId: 'dm-scale',
              options: [
                for (final p in const [60, 70, 80, 90]) (p, '$p%'),
              ],
              selected: sv.economyScalePct,
              onSelect: (p) => unawaited(save(sv.copyWith(economyScalePct: p))),
            ),
            const SubSectionDivider(),
            SettingToggleRow(
              keyId: 'dm-auto-economy',
              title: s.g('autoEconomy'),
              description: s.f('autoEconomyDesc', {'n': sv.autoEconomyPct}),
              value: sv.autoEconomy,
              onChanged: (v) => unawaited(save(sv.copyWith(autoEconomy: v))),
            ),
            if (sv.autoEconomy) ...[
              SizedBox(height: 6 * sc),
              SettingPills<int>(
                keyId: 'dm-auto-pct',
                options: [
                  for (final p in const [75, 80, 90, 95]) (p, s.f('autoAtPct', {'n': p})),
                ],
                selected: sv.autoEconomyPct,
                onSelect: (p) => unawaited(save(sv.copyWith(autoEconomyPct: p))),
              ),
            ],
            const SubSectionDivider(),
            SettingToggleRow(
              keyId: 'dm-night',
              title: s.g('scheduleNight'),
              description: s.g('scheduleNightDesc'),
              value: night,
              onChanged: (v) => unawaited(
                save(
                  sv.copyWith(
                    schedules: v
                        ? [...sv.schedules, const DmSchedule(profile: 'economy', fromMin: 0, toMin: 7 * 60)]
                        : [
                            for (final x in sv.schedules)
                              if (!(x.profile == 'economy' && x.fromMin == 0 && x.toMin == 7 * 60)) x,
                          ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconWifi, title: s.g('budgets'), subtitle: s.g('budgetsDesc')),
      const SubSectionGap.headingToCard(),
      if (!st.usageAccess) _UsageAccessCard(onGrant: () => unawaited(_c.openUsageAccess())),
      if (st.usageAccess)
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final net in const [DmNet.mobile, DmNet.wifi]) ...[
                _BudgetRow(
                  net: net,
                  status: st.budgetOf(net),
                  config: st.budgetConfig.where((b) => b.net == net).firstOrNull,
                  suggestion: DmInsights.suggestQuota(net == DmNet.mobile ? monthlyDays : [for (final d in _ov.days) d.wifi], DmPeriod.monthly),
                  onEdit: (b) async {
                    try {
                      _apply(await _c.setBudget(b));
                      if (context.mounted) _toast(context, s.g('saved'));
                    } catch (_) {
                      if (context.mounted) _toast(context, s.g('invalid'));
                    }
                  },
                  onDelete: () async => _apply(await _c.deleteBudget(net)),
                ),
                if (net == DmNet.mobile) const SubSectionDivider(),
              ],
            ],
          ),
        ),
      const SubSectionGap.cardToHeading(),
      SubSectionHeading(icon: AppAssets.iconShield1, title: s.g('exempt'), subtitle: s.g('exemptDesc')),
      const SubSectionGap.headingToCard(),
      SubSectionCard(
        child: st.exempt.isEmpty
            ? DmNote(s.g('exemptDesc'))
            : Column(
                children: [
                  for (final e in st.exempt)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: 4 * sc),
                      child: Row(
                        children: [
                          AppIconBox(app: e, size: 28),
                          SizedBox(width: 10 * sc),
                          Expanded(
                            child: Text(_label(context, e), overflow: TextOverflow.ellipsis, style: dmText(context, 12)),
                          ),
                          DmPillButton(
                            s.g('delete'),
                            danger: true,
                            onTap: () async => _apply(
                              await _c.setExempt([
                                for (final x in st.exempt)
                                  if (x != e) x,
                              ]),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
      if (st.evalMs > 0) ...[
        SizedBox(height: 8 * sc),
        DmNote(s.f('perfNote', {'n': st.evalMs}), icon: Icons.speed_rounded),
      ],
    ];
  }
}

// ---------------------------------------------------------------------------
// Pieces
// ---------------------------------------------------------------------------

class _UsageAccessCard extends StatelessWidget {
  const _UsageAccessCard({required this.onGrant});
  final VoidCallback onGrant;

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.lock_open_rounded, size: 18 * sc, color: AethColors.accentInk),
              SizedBox(width: 8 * sc),
              Expanded(
                child: Text(s.g('usageAccessTitle'), style: dmText(context, 13, w: FontWeight.w700)),
              ),
            ],
          ),
          SizedBox(height: 6 * sc),
          Text(s.g('usageAccessBody'), style: dmText(context, 11, color: AethColors.textSecondary, height: 1.6)),
          SizedBox(height: 4 * sc),
          Text(s.g('usageAccessSteps'), style: dmText(context, 11, color: AethColors.textSecondary, height: 1.6)),
          SizedBox(height: 10 * sc),
          SettingActionButton(keyId: 'dm-usage-access', label: s.g('usageAccessGrant'), onTap: onGrant),
        ],
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.hint, required this.onChanged});
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final sc = dmScale(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12 * sc),
      decoration: BoxDecoration(color: AethColors.sheetDescCard, borderRadius: BorderRadius.circular(14 * sc)),
      child: Row(
        children: [
          Icon(Icons.search_rounded, size: 18 * sc, color: AethColors.textSecondary),
          SizedBox(width: 6 * sc),
          Expanded(
            child: TextField(
              key: const ValueKey('dm-search'),
              onChanged: onChanged,
              style: dmText(context, 12.5),
              cursorColor: AethColors.accentConnected,
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: dmText(context, 12.5, color: AethColors.textSecondary),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 11 * sc),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// An app row: icon, name, month usage (Mobile/Wi-Fi), its tightest limit.
class _UsageRow extends StatelessWidget {
  const _UsageRow({required this.app, this.label, this.usage, required this.statuses, required this.onTap});
  final String app;
  final String? label;
  final DmUsage? usage;
  final List<DmStatus> statuses;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final w = _worst(statuses);
    final u = usage;
    return GestureDetector(
      key: ValueKey('dm-app-$app'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 7 * sc),
        child: Row(
          children: [
            AppIconBox(app: app, size: 34),
            SizedBox(width: 10 * sc),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          label ?? _label(context, app),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: dmText(context, 12.5, w: FontWeight.w600),
                        ),
                      ),
                      if (w != null) ...[SizedBox(width: 6 * sc), Flexible(child: DmChip(s.g('st${w.state}'), color: DmPalette.state(w.state)))],
                    ],
                  ),
                  SizedBox(height: 3 * sc),
                  Text(
                    w != null
                        ? '${s.f('ofLimit', {'used': dmBytes(w.used), 'limit': dmBytes(w.effLimit)})} · ${dmNetName(s, w.rule.net)}'
                        : u != null
                        ? '${dmBytes(u.total)} · ${s.g('mobile')} ${dmBytes(u.mobile)} · ${s.g('wifi')} ${dmBytes(u.wifi)}'
                        : s.g('noLimit'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: dmText(context, 10.5, color: AethColors.textSecondary),
                  ),
                  if (w != null) ...[SizedBox(height: 5 * sc), DmProgress(pct: w.percent, height: 4)],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.st, required this.onTap});
  final DmStatus st;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _UsageRow(app: st.rule.app, statuses: [st], onTap: onTap);
}

class _BudgetRow extends StatelessWidget {
  const _BudgetRow({required this.net, this.status, this.config, this.suggestion, required this.onEdit, required this.onDelete});
  final DmNet net;
  final DmStatus? status;
  final DmBudget? config;
  final int? suggestion;
  final ValueChanged<DmBudget> onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final st = status;
    final name = net == DmNet.mobile ? s.g('mobileBudget') : s.g('wifiBudget');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(name, style: dmText(context, 12.5, w: FontWeight.w700)),
            ),
            if (st != null) Flexible(child: DmChip(s.f('used', {'pct': st.percent.round()}), color: DmPalette.state(st.state))),
          ],
        ),
        SizedBox(height: 6 * sc),
        if (st != null) ...[
          DmProgress(pct: st.percent),
          SizedBox(height: 6 * sc),
          Text(
            '${s.f('ofLimit', {'used': dmBytes(st.used), 'limit': dmBytes(st.effLimit)})} · ${s.f('left', {'x': dmBytes(st.remaining)})}',
            style: dmText(context, 10.5, color: AethColors.textSecondary),
          ),
          Text(
            '${s.f('cycleStart', {'n': config?.startDay ?? 1})} · ${s.f('resets', {'t': dmTime(st.windowEnd)})}',
            style: dmText(context, 10.5, color: AethColors.textSecondary),
          ),
          if (st.forecast > st.effLimit)
            DmNote(s.f('forecast', {'x': dmBytes(st.forecast)}), icon: Icons.trending_up_rounded, color: AethColors.semanticWarning),
        ] else
          Text(s.g('noBudget'), style: dmText(context, 10.5, color: AethColors.textSecondary)),
        if (suggestion != null) Text(s.f('suggested', {'x': dmBytes(suggestion!)}), style: dmText(context, 10.5, color: AethColors.textSecondary)),
        SizedBox(height: 8 * sc),
        Wrap(
          spacing: 8 * sc,
          runSpacing: 6 * sc,
          children: [
            DmPillButton(
              config == null ? s.g('setBudget') : s.g('budgetEdit'),
              keyId: 'budget-${net.name}',
              onTap: () async {
                final b = await showBudgetEditor(context, net: net, initial: config, suggestion: suggestion);
                if (b != null) onEdit(b);
              },
            ),
            if (config != null) DmPillButton(s.g('deleteBudget'), danger: true, onTap: onDelete),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Editors (bottom sheets)
// ---------------------------------------------------------------------------

Widget _sheet(BuildContext context, List<Widget> children) {
  final sc = dmScale(context);
  return Directionality(
    textDirection: appContentDirection(context),
    child: Container(
      decoration: BoxDecoration(
        color: AethColors.bgScreen,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22 * sc)),
      ),
      padding: EdgeInsets.fromLTRB(18 * sc, 14 * sc, 18 * sc, 18 * sc + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    ),
  );
}

Widget _caption(BuildContext context, String t) => Padding(
  padding: EdgeInsets.only(top: 12 * dmScale(context), bottom: 6 * dmScale(context)),
  child: Text(
    t,
    style: dmText(context, 11, w: FontWeight.w600, color: AethColors.textSecondary),
  ),
);

class _AmountField extends StatefulWidget {
  const _AmountField({super.key, required this.bytes, required this.onChanged});
  final int bytes;
  final ValueChanged<int> onChanged;

  @override
  State<_AmountField> createState() => _AmountFieldState();
}

class _AmountFieldState extends State<_AmountField> {
  late (double, String) _v = widget.bytes > 0 ? unitValueOf(widget.bytes) : (0, 'MB');
  late final TextEditingController _t = TextEditingController(text: _v.$1 == 0 ? '' : _fmt(_v.$1));

  static String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');

  void _emit() {
    final x = double.tryParse(_t.text.replaceAll(',', '.').trim()) ?? -1;
    widget.onChanged(bytesOf(x, _v.$2));
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: 12 * sc),
            decoration: BoxDecoration(color: AethColors.sheetDescCard, borderRadius: BorderRadius.circular(12 * sc)),
            child: TextField(
              key: const ValueKey('dm-amount'),
              controller: _t,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              textDirection: TextDirection.ltr,
              style: dmText(context, 14, w: FontWeight.w700),
              onChanged: (_) => _emit(),
              decoration: InputDecoration(
                border: InputBorder.none,
                hintText: s.g('limitHint'),
                hintStyle: dmText(context, 12, color: AethColors.textSecondary),
              ),
            ),
          ),
        ),
        SizedBox(width: 10 * sc),
        // the 2-option pills render as a segmented track that needs a width
        SizedBox(
          width: 132 * sc,
          child: SettingPills<String>(
            keyId: 'dm-unit',
            options: [('MB', s.g('unitMB')), ('GB', s.g('unitGB'))],
            selected: _v.$2,
            onSelect: (u) {
              setState(() => _v = (_v.$1, u));
              _emit();
            },
          ),
        ),
      ],
    );
  }
}

Future<DmBudget?> showBudgetEditor(BuildContext context, {required DmNet net, DmBudget? initial, int? suggestion}) {
  var limit = initial?.limitBytes ?? 0;
  var day = initial?.startDay ?? 1;
  return showModalBottomSheet<DmBudget>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final s = DmStrings.of(ctx);
        return _sheet(ctx, [
          Text(net == DmNet.mobile ? s.g('mobileBudget') : s.g('wifiBudget'), style: dmText(ctx, 15, w: FontWeight.w700)),
          _caption(ctx, s.g('limit')),
          _AmountField(key: ValueKey('b$limit'), bytes: limit, onChanged: (b) => limit = b),
          if (suggestion != null) ...[
            SizedBox(height: 6 * dmScale(ctx)),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DmPillButton('${s.g('useSuggested')} · ${dmBytes(suggestion)}', onTap: () => set(() => limit = suggestion)),
            ),
          ],
          SettingStepperRow(icon: AppAssets.iconTimeCircle1, label: s.g('billingDay'), value: day, min: 1, max: 31, onChanged: (v) => set(() => day = v)),
          DmNote(s.g('billingDayNote')),
          SizedBox(height: 12 * dmScale(ctx)),
          SettingActionButton(
            keyId: 'dm-budget-save',
            label: s.g('save'),
            onTap: () {
              if (limit <= 0) return;
              Navigator.of(ctx).pop(DmBudget(net: net, limitBytes: limit, startDay: day, thresholds: initial?.thresholds ?? const [50, 75, 90, 100]));
            },
          ),
        ]);
      },
    ),
  );
}

/// The rule editor; returns the rule to save, or `null` (cancel). A rule
/// with id and `limitBytes == -1` is the delete request.
Future<DmRule?> showRuleEditor(BuildContext context, {required DmRule initial, int? suggestion}) {
  var r = initial;
  return showModalBottomSheet<DmRule>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final s = DmStrings.of(ctx);
        final sc = dmScale(ctx);
        return _sheet(ctx, [
          Text(initial.id.isEmpty ? s.g('addRule') : s.g('editRule'), style: dmText(ctx, 15, w: FontWeight.w700)),
          _caption(ctx, s.g('limit')),
          _AmountField(
            key: ValueKey('r${r.limitBytes}'),
            bytes: r.limitBytes,
            onChanged: (b) => r = r.copyWith(limitBytes: b),
          ),
          if (suggestion != null) ...[
            SizedBox(height: 6 * sc),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DmPillButton('${s.g('useSuggested')} · ${dmBytes(suggestion)}', onTap: () => set(() => r = r.copyWith(limitBytes: suggestion))),
            ),
          ],
          _caption(ctx, s.g('period')),
          SettingPills<DmPeriod>(
            keyId: 'dm-period',
            options: [for (final p in DmPeriod.values) (p, dmPeriodName(s, p))],
            selected: r.period,
            onSelect: (p) => set(() => r = r.copyWith(period: p)),
          ),
          if (r.period == DmPeriod.billing) ...[
            SettingStepperRow(
              icon: AppAssets.iconTimeCircle1,
              label: s.g('billingDay'),
              value: r.startDay,
              min: 1,
              max: 31,
              onChanged: (v) => set(() => r = r.copyWith(startDay: v)),
            ),
            DmNote(s.g('billingDayNote')),
          ],
          if (r.period == DmPeriod.weekly) ...[
            _caption(ctx, s.g('weekStart')),
            SettingPills<int>(
              keyId: 'dm-week',
              options: [
                for (final d in const [7, 1, 2]) (d, s.g('d$d')),
              ],
              selected: r.weekStart,
              onSelect: (d) => set(() => r = r.copyWith(weekStart: d)),
            ),
          ],
          if (r.period == DmPeriod.custom) ...[
            SizedBox(height: 8 * sc),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DmPillButton(
                r.customTo > r.customFrom ? '${dmDay(r.customFrom)} – ${dmDay(r.customTo - 1)}' : s.g('pickDates'),
                onTap: () async {
                  final now = DateTime.now();
                  final p = await showDateRangePicker(
                    context: ctx,
                    firstDate: now.subtract(const Duration(days: 365)),
                    lastDate: now.add(const Duration(days: 365)),
                  );
                  if (p == null) return;
                  set(
                    () => r = r.copyWith(
                      customFrom: DateTime(p.start.year, p.start.month, p.start.day).millisecondsSinceEpoch,
                      customTo: DateTime(p.end.year, p.end.month, p.end.day + 1).millisecondsSinceEpoch,
                    ),
                  );
                },
              ),
            ),
          ],
          _caption(ctx, s.g('network')),
          SettingPills<DmNet>(
            keyId: 'dm-net',
            options: [for (final n in DmNet.values) (n, dmNetName(s, n))],
            selected: r.net,
            onSelect: (n) => set(() => r = r.copyWith(net: n)),
          ),
          _caption(ctx, s.g('overAction')),
          SettingPills<DmAction>(
            keyId: 'dm-action',
            options: [for (final a in DmAction.values) (a, dmActionName(s, a))],
            selected: r.action,
            onSelect: (a) => set(() => r = r.copyWith(action: a)),
          ),
          DmNote(switch (r.action) {
            DmAction.notify => s.g('actNotifyDesc'),
            DmAction.block => s.g('actBlockDesc'),
            DmAction.guide => s.g('actGuideDesc'),
          }),
          _caption(ctx, s.g('alertsAt')),
          Wrap(
            spacing: 6 * sc,
            runSpacing: 6 * sc,
            children: [
              for (final t in const [50, 75, 90, 100])
                FilterChip(
                  key: ValueKey('dm-th-$t'),
                  label: Text(
                    '$t%',
                    textDirection: TextDirection.ltr,
                    style: dmText(ctx, 11, w: FontWeight.w600),
                  ),
                  selected: r.thresholds.contains(t),
                  selectedColor: AethColors.accentContainer,
                  checkmarkColor: AethColors.accentInk,
                  backgroundColor: AethColors.sheetDescCard,
                  side: BorderSide(color: AethColors.hairline),
                  onSelected: (on) => set(() {
                    final ts = {...r.thresholds};
                    on ? ts.add(t) : ts.remove(t);
                    r = r.copyWith(thresholds: (ts.toList()..sort()));
                  }),
                ),
            ],
          ),
          SizedBox(height: 16 * sc),
          SettingActionButton(
            keyId: 'dm-rule-save',
            label: s.g('save'),
            onTap: () {
              if (r.problem() != null) {
                _toast(ctx, s.g('invalid'));
                return;
              }
              Navigator.of(ctx).pop(r);
            },
          ),
          if (initial.id.isNotEmpty) ...[
            SizedBox(height: 10 * sc),
            Center(
              child: DmPillButton(s.g('deleteRule'), danger: true, keyId: 'rule-delete', onTap: () => Navigator.of(ctx).pop(r.copyWith(limitBytes: -1))),
            ),
          ],
        ]);
      },
    ),
  );
}

// ---------------------------------------------------------------------------
// App details
// ---------------------------------------------------------------------------

class DmAppDetailPage extends StatefulWidget {
  const DmAppDetailPage({super.key, required this.store, required this.app, required this.client, required this.initial, required this.onChanged});
  final ConnectionStore store;
  final String app;
  final DmClient client;
  final DmState initial;
  final ValueChanged<DmState> onChanged;

  @override
  State<DmAppDetailPage> createState() => _DmAppDetailPageState();
}

class _DmAppDetailPageState extends State<DmAppDetailPage> {
  late DmState _st = widget.initial;
  int _days = 7;
  String _source = 'none';
  List<DmUsage> _series = const [];
  List<({int t, int bytes})> _tunnel = const [];
  List<String> _shared = const [];
  List<DmEvent> _history = const [];

  DmClient get _c => widget.client;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final now = DateTime.now();
      final from = DateTime(now.year, now.month, now.day - (_days - 1)).millisecondsSinceEpoch;
      final to = DateTime(now.year, now.month, now.day + 1).millisecondsSinceEpoch;
      final r = await _c.appSeries(widget.app, from: from, to: to, bucketMs: dayMsDm);
      final h = await _c.history(app: widget.app, limit: 50);
      if (!mounted) return;
      setState(() {
        _source = r.source;
        _series = r.series;
        _tunnel = r.tunnel;
        _shared = r.sharedUid;
        _history = h;
      });
    } catch (_) {}
  }

  Future<void> _run(Future<DmState> Function() f) async {
    final s = DmStrings.of(context);
    try {
      final st = await f();
      if (!mounted) return;
      setState(() => _st = st);
      widget.onChanged(st);
      unawaited(_load());
    } catch (_) {
      if (mounted) _toast(context, s.g('invalid'));
    }
  }

  Future<void> _edit(DmRule initial) async {
    final daily = [for (final d in _series) d.of(initial.net)];
    final sug = DmInsights.suggestQuota(daily, initial.period);
    final r = await showRuleEditor(context, initial: initial, suggestion: sug);
    if (r == null || !mounted) return;
    if (r.limitBytes == -1) {
      await _run(() => _c.deleteRule(r.id));
    } else {
      await _run(() => _c.saveRule(r));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final rules = _st.rulesOf(widget.app);
    final mobile = _series.fold<int>(0, (a, b) => a + b.mobile);
    final wifi = _series.fold<int>(0, (a, b) => a + b.wifi);
    final exempt = _st.exempt.contains(widget.app);
    return SubPageFrame(
      store: widget.store,
      title: _label(context, widget.app),
      subtitle: switch (_source) {
        'netstats' => s.g('sourceNetstats'),
        'tunnel' => s.g('sourceTunnel'),
        _ => s.g('sourceNone'),
      },
      children: () => _dir(context, [
        Center(child: AppIconBox(app: widget.app, size: 52)),
        SizedBox(height: 12 * sc),
        if (_shared.isNotEmpty) DmNote(s.f('sharedUid', {'apps': _shared.join(', ')}), icon: Icons.group_work_outlined),
        SettingPills<int>(
          keyId: 'dm-range',
          options: [(7, s.g('range7')), (30, s.g('range30'))],
          selected: _days,
          onSelect: (d) {
            setState(() => _days = d);
            unawaited(_load());
          },
        ),
        SizedBox(height: 10 * sc),
        SubSectionCard(
          child: _source == 'netstats'
              ? DmStackedBars(days: _series, mobileLabel: s.g('mobile'), wifiLabel: s.g('wifi'))
              : _source == 'tunnel'
              // tunnel meter: one series, no Mobile/Wi-Fi split is known
              ? DmStackedBars(
                  days: [for (final p in _tunnel) DmUsage(t: p.t, mobileDown: p.bytes)],
                  mobileLabel: s.g('anyNetwork'),
                )
              : DmNote(s.g('sourceNone')),
        ),
        if (_source == 'netstats') ...[
          SizedBox(height: 8 * sc),
          DmNote('${s.g('split')}: ${dmBytes(mobile)} / ${dmBytes(wifi)}', icon: Icons.swap_vert_rounded),
        ],
        if (_source == 'tunnel') DmNote('${s.g('sourceTunnel')}: ${dmBytes(_tunnel.fold<int>(0, (a, b) => a + b.bytes))}'),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconNotification, title: s.g('rules')),
        const SubSectionGap.headingToCard(),
        for (final r in rules) ...[
          _RuleCard(
            st: r,
            grants: [
              for (final g in _st.grants)
                if (g.rule == r.rule.id) g,
            ],
            onEdit: () => _edit(r.rule),
            onToggle: (on) => _run(() => _c.setEnabled(r.rule.id, on)),
            onPause: () => _run(() => _c.pause(r.rule.id, r.state == 'PAUSED' ? 0 : DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch)),
            onGrant: (k, b) => _run(() => _c.grant(r.rule.id, k, bytes: b)),
            onCancelGrant: (id) => _run(() => _c.cancelGrant(id)),
            onSystem: () => unawaited(_c.openAppData(widget.app)),
          ),
          SizedBox(height: 10 * sc),
        ],
        SettingActionButton(
          keyId: 'dm-add-rule',
          label: s.g('addRule'),
          onTap: () => _edit(DmRule(app: widget.app, limitBytes: 0, net: _st.usageAccess ? DmNet.mobile : DmNet.any)),
        ),
        SizedBox(height: 10 * sc),
        SubSectionCard(
          child: Column(
            children: [
              SettingToggleRow(
                keyId: 'dm-exempt',
                title: s.g('neverBlockApp'),
                description: s.g('exemptDesc'),
                value: exempt,
                onChanged: (v) => _run(
                  () => _c.setExempt(
                    v
                        ? [..._st.exempt, widget.app]
                        : [
                            for (final e in _st.exempt)
                              if (e != widget.app) e,
                          ],
                  ),
                ),
              ),
              const SubSectionDivider(),
              SettingNavRow(
                keyId: 'dm-system-data',
                icon: AppAssets.iconSetting,
                title: s.g('openSystemData'),
                description: s.g('actGuideDesc'),
                onTap: () => unawaited(_c.openAppData(widget.app)),
              ),
            ],
          ),
        ),
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconTimeCircle1, title: s.g('history')),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: _history.isEmpty
              ? DmNote(s.g('noHistory'))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final e in _history.take(30))
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 4 * sc),
                        child: Row(
                          children: [
                            Expanded(child: Text(s.f('ev_${e.kind}', {'d': e.detail ?? ''}), style: dmText(context, 11.5))),
                            Text(
                              dmTime(e.t),
                              textDirection: TextDirection.ltr,
                              style: dmText(context, 10, color: AethColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        SizedBox(height: 24 * sc),
      ]),
    );
  }
}

const int dayMsDm = 86400000;

class _RuleCard extends StatelessWidget {
  const _RuleCard({
    required this.st,
    required this.grants,
    required this.onEdit,
    required this.onToggle,
    required this.onPause,
    required this.onGrant,
    required this.onCancelGrant,
    required this.onSystem,
  });
  final DmStatus st;
  final List<DmGrant> grants;
  final VoidCallback onEdit;
  final ValueChanged<bool> onToggle;
  final VoidCallback onPause;
  final void Function(String kind, int bytes) onGrant;
  final ValueChanged<int> onCancelGrant;
  final VoidCallback onSystem;

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final r = st.rule;
    final over = const {'OVER', 'BLOCKED', 'NEAR'}.contains(st.state);
    final release = grants.where((g) => g.kind.startsWith('release')).toList();
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${dmBytes(r.limitBytes)} · ${dmPeriodName(s, r.period)} · ${dmNetName(s, r.net)}',
                  style: dmText(context, 12.5, w: FontWeight.w700),
                ),
              ),
              AethSwitch(value: r.enabled, onChanged: onToggle, semanticLabel: s.g('enabled')),
            ],
          ),
          SizedBox(height: 4 * sc),
          Row(
            children: [
              DmChip(s.g('st${st.state}'), color: DmPalette.state(st.state)),
              SizedBox(width: 8 * sc),
              Flexible(
                child: Text(
                  dmActionName(s, r.action),
                  overflow: TextOverflow.ellipsis,
                  style: dmText(context, 10.5, color: AethColors.textSecondary),
                ),
              ),
            ],
          ),
          SizedBox(height: 8 * sc),
          DmProgress(pct: st.percent),
          SizedBox(height: 6 * sc),
          Text(
            '${s.f('ofLimit', {'used': dmBytes(st.used), 'limit': dmBytes(st.effLimit)})} (${st.percent.toStringAsFixed(0)}%) · ${s.f('left', {'x': dmBytes(st.remaining)})}',
            style: dmText(context, 10.5, color: AethColors.textSecondary),
          ),
          Text(s.f('resets', {'t': dmTime(st.windowEnd)}), style: dmText(context, 10.5, color: AethColors.textSecondary)),
          if (st.source == 'tunnel') DmNote(s.g('sourceTunnel')),
          if (st.lowerBound) DmNote(s.g('lowerBound'), icon: Icons.south_east_rounded),
          if (st.state == 'UNMEASURED')
            DmNote(s.g('um_${st.unmeasured ?? 'unmeasured'}'), icon: Icons.help_outline_rounded, color: AethColors.semanticWarning),
          if (st.sharedWith.isNotEmpty) DmNote(s.f('sharedUid', {'apps': st.sharedWith.join(', ')}), icon: Icons.group_work_outlined),
          if (r.action == DmAction.block && st.candidate) DmNote(s.g('candidateNote'), icon: Icons.swap_horiz_rounded),
          if (st.depletionAt != null)
            DmNote(s.f('depletes', {'t': dmTime(st.depletionAt!)}), icon: Icons.hourglass_bottom_rounded, color: AethColors.semanticWarning)
          else if (st.forecast > st.effLimit && st.state != 'OVER' && st.state != 'BLOCKED')
            DmNote(s.f('forecast', {'x': dmBytes(st.forecast)}), icon: Icons.trending_up_rounded),
          if (r.action == DmAction.block && st.note != null) DmNote(s.g('cap_${st.note}'), icon: Icons.shield_outlined, color: AethColors.semanticWarning),
          if (st.releasedUntil != null) ...[
            DmNote(s.f('releasedUntil', {'t': dmTime(st.releasedUntil!)}), icon: Icons.lock_open_rounded),
            for (final g in release)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: DmPillButton(s.g('cancelRelease'), onTap: () => onCancelGrant(g.id)),
              ),
          ],
          SizedBox(height: 8 * sc),
          Wrap(
            spacing: 6 * sc,
            runSpacing: 6 * sc,
            children: [
              DmPillButton(s.g('editRule'), keyId: 'edit-${r.id}', onTap: onEdit),
              DmPillButton(st.state == 'PAUSED' ? s.g('resume') : s.g('pause1h'), onTap: onPause),
              if (r.action == DmAction.guide && over) DmPillButton(s.g('openSystemData'), onTap: onSystem),
            ],
          ),
          if (over && st.releasedUntil == null && r.action == DmAction.block) ...[
            _caption(context, s.g('release')),
            Wrap(
              spacing: 6 * sc,
              runSpacing: 6 * sc,
              children: [
                DmPillButton(s.g('release15m'), keyId: 'rel15-${r.id}', onTap: () => onGrant('release-15m', 0)),
                DmPillButton(s.g('release1h'), onTap: () => onGrant('release-1h', 0)),
                DmPillButton(s.g('releaseDay'), onTap: () => onGrant('release-day', 0)),
                DmPillButton(s.g('releaseReset'), onTap: () => onGrant('release-reset', 0)),
              ],
            ),
          ],
          if (over) ...[
            _caption(context, s.g('extraTitle')),
            Wrap(
              spacing: 6 * sc,
              children: [
                DmPillButton(s.g('extra50'), keyId: 'x50-${r.id}', onTap: () => onGrant('extra', 50 * kMB)),
                DmPillButton(s.g('extra100'), onTap: () => onGrant('extra', 100 * kMB)),
              ],
            ),
          ],
          if (st.extra > 0) DmNote('${s.g('extraTitle')}: +${dmBytes(st.extra)}'),
        ],
      ),
    );
  }
}
