/// «مصرف داده» — Smart Data Manager, merged into the Traffic Analytics hub
/// (docs/data-manager.md §14).
///
/// One place for everything about data:
///   * [TrafficAnalyticsPage] (the hub) — tab «مصرف»: what the phone used
///     ([DmDeviceCard]: current network, today / this month, Mobile vs
///     Wi-Fi, the mobile plan) above the tunnel dashboard; tab
///     «محدودیت‌ها»: [DmLimitsView];
///   * [DmLimitsView] — the mobile data plan (size + renewal day), the app
///     limits list, «add a limit» (pick an app → a short form), and only
///     the notices that need the user (alerts muted, optional Usage Access);
///   * [DmAppDetailPage] — one app: chart, its limits (add / edit / pause /
///     release / extra), alert history.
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
import '../analytics/traffic_analytics_page.dart' show AppIconBox;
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

/// The thresholds a limit created from the simple form alerts at: one
/// early warning and the limit itself (every alert is a heads-up now, so
/// four of them per period would be noise).
const List<int> kSimpleThresholds = [80, 100];

/// The current network as the user knows it.
String dmNetNow(DmStrings s, DmNet? n) => n == null ? s.g('netUnknown') : dmNetName(s, n);

IconData _netIcon(DmNet? n) => switch (n) {
  DmNet.wifi => Icons.wifi_rounded,
  DmNet.mobile => Icons.signal_cellular_alt_rounded,
  DmNet.roaming => Icons.public_rounded,
  DmNet.any => Icons.all_inclusive_rounded,
  DmNet.ethernet => Icons.settings_ethernet_rounded,
  DmNet.cellular => Icons.signal_cellular_alt_rounded,
  DmNet.unknown => Icons.help_outline_rounded,
  null => Icons.signal_wifi_off_rounded,
};

/// «Now on: Wi-Fi» — the live underlying network (never the tunnel).
class DmNetNowChip extends StatelessWidget {
  const DmNetNowChip({super.key, required this.net});
  final DmNet? net;

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final color = net == null
        ? AethColors.textSecondary
        : net == DmNet.wifi
        ? DmPalette.wifi
        : DmPalette.mobile;
    return Container(
      key: const ValueKey('dm-net-now'),
      padding: EdgeInsets.symmetric(horizontal: 10 * sc, vertical: 6 * sc),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12 * sc),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_netIcon(net), size: 15 * sc, color: color),
          SizedBox(width: 6 * sc),
          Flexible(
            child: Text(
              s.f('netNow', {'net': dmNetNow(s, net)}),
              overflow: TextOverflow.ellipsis,
              style: dmText(context, 11.5, w: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Device card (the hub's «Usage» tab)
// ---------------------------------------------------------------------------

/// What the PHONE used (every app, in or out of the tunnel): the current
/// network, today / this month, Mobile vs Wi-Fi and the mobile plan. Reads
/// Android's own counters; without Usage Access the mobile total still
/// comes from the permission-free counter (no Wi-Fi split then).
class DmDeviceCard extends StatefulWidget {
  const DmDeviceCard({super.key, this.client, this.onOpenLimits});
  final DmClient? client;

  /// Switches the hub to its «Limits» tab.
  final VoidCallback? onOpenLimits;

  @override
  State<DmDeviceCard> createState() => _DmDeviceCardState();
}

class _DmDeviceCardState extends State<DmDeviceCard> {
  late final DmClient _c = widget.client ?? DmClient.instance;
  late final AppLifecycleListener _life;
  DmState? _st;
  DmOverview _ov = DmOverview.empty;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: () => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_c.supported) return;
    try {
      final st = await _c.state();
      final ov = await _c.overview(days: 31);
      if (!mounted) return;
      setState(() {
        _st = st;
        _ov = ov;
      });
    } catch (e) {
      debugPrint('DataManager: device card load failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    final st = _st;
    if (!_c.supported || st == null) return const SizedBox.shrink();
    final days = _ov.days;
    final today = days.isNotEmpty ? days.last : null;
    final month = days
        .where((d) => d.t >= _ov.monthStart)
        .fold<DmUsage>(
          const DmUsage(),
          (a, b) => DmUsage(mobileUp: a.mobileUp + b.mobileUp, mobileDown: a.mobileDown + b.mobileDown, wifiUp: a.wifiUp + b.wifiUp, wifiDown: a.wifiDown + b.wifiDown),
        );
    final split = _ov.source != 'counter';
    final mb = st.budgetOf(DmNet.mobile);
    final hasDays = days.isNotEmpty;
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(s.g('devicePhone'), style: dmText(context, 13, w: FontWeight.w700))),
              Flexible(child: DmNetNowChip(net: st.currentNet)),
            ],
          ),
          SizedBox(height: 12 * sc),
          if (hasDays) ...[
            Row(
              children: [
                Expanded(child: DmStat(split ? s.g('today') : '${s.g('today')} · ${s.g('mobile')}', today == null ? '—' : dmBytes(split ? today.total : today.mobile), big: true)),
                Expanded(child: DmStat(split ? s.g('thisMonth') : '${s.g('thisMonth')} · ${s.g('mobile')}', dmBytes(split ? month.total : month.mobile), big: true)),
              ],
            ),
            if (split) ...[
              SizedBox(height: 12 * sc),
              DmSplitBar(mobile: month.mobile, wifi: month.wifi, mobileLabel: s.g('mobile'), wifiLabel: s.g('wifi')),
            ],
          ] else
            Text(s.g('deviceNoData'), style: dmText(context, 11, color: AethColors.textSecondary, height: 1.6)),
          if (mb != null && mb.state != 'UNMEASURED') ...[
            SizedBox(height: 12 * sc),
            DmStat('${s.g('mobilePlan')} · ${s.f('left', {'x': dmBytes(mb.remaining)})}', s.f('ofLimit', {'used': dmBytes(mb.used), 'limit': dmBytes(mb.effLimit)})),
            SizedBox(height: 6 * sc),
            DmProgress(pct: mb.percent, height: 9),
          ],
          if (widget.onOpenLimits != null) ...[
            SizedBox(height: 10 * sc),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DmPillButton(mb == null ? s.g('setPlan') : s.g('manageLimits'), keyId: 'open-limits', onTap: widget.onOpenLimits!),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Limits (the hub's «Limits» tab, and the standalone [DataManagerPage])
// ---------------------------------------------------------------------------

/// The standalone page (kept for deep links and tests): the same
/// [DmLimitsView] the hub shows in its «Limits» tab.
class DataManagerPage extends StatelessWidget {
  const DataManagerPage({super.key, required this.store, this.client, this.catalog});
  final ConnectionStore store;

  /// Test seams (null = the real channel).
  final DmClient? client;
  final AppCatalogChannel? catalog;

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    return SubPageFrame(
      store: store,
      title: s.g('title'),
      icon: AppAssets.iconChart,
      subtitle: s.g('subtitle'),
      children: () => _dir(context, [DmLimitsView(store: store, client: client, catalog: catalog)]),
    );
  }
}

class DmLimitsView extends StatefulWidget {
  const DmLimitsView({super.key, required this.store, this.client, this.catalog});
  final ConnectionStore store;
  final DmClient? client;
  final AppCatalogChannel? catalog;

  @override
  State<DmLimitsView> createState() => _DmLimitsViewState();
}

class _DmLimitsViewState extends State<DmLimitsView> {
  late final DmClient _c = widget.client ?? DmClient.instance;
  late final AppCatalogChannel _cat = widget.catalog ?? MethodChannelAppCatalog();
  late final AppLifecycleListener _life;
  DmState? _st;
  DmOverview _ov = DmOverview.empty;
  List<({String pkg, String label})> _installed = const [];
  bool _loading = true;
  bool _error = false;
  String? _stringsFor;

  @override
  void initState() {
    super.initState();
    // reload after returning from a system screen (Usage Access, App info,
    // notification settings)
    _life = AppLifecycleListener(onResume: () => unawaited(_load()));
    unawaited(_load());
  }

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
      if (mounted) setState(() => _loading = false);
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

  void _openApp(String app) {
    if (app.startsWith('~') || app.startsWith('uid:')) return;
    _push(context, widget.store, DmAppDetailPage(store: widget.store, app: app, client: _c, initial: _st ?? DmState.empty, onChanged: (st) => _apply(st)));
  }

  /// «Add a limit»: pick an app, then the short form; saved at once.
  Future<void> _addLimit() async {
    final s = DmStrings.of(context);
    final st = _st ?? DmState.empty;
    final usage = {for (final a in _ov.apps) a.app: a.total};
    final apps = [..._installed]..sort((a, b) => (usage[b.pkg] ?? 0).compareTo(usage[a.pkg] ?? 0));
    final pkg = await showAppPicker(context, apps: apps, usage: usage);
    if (pkg == null || !mounted) return;
    final r = await showRuleEditor(
      context,
      initial: DmRule(app: pkg, limitBytes: 0, net: DmNet.mobile, period: DmPeriod.daily, thresholds: kSimpleThresholds),
      usageAccess: st.usageAccess,
      appLabel: apps.where((a) => a.pkg == pkg).firstOrNull?.label ?? _label(context, pkg),
      existing: [for (final x in st.rulesOf(pkg)) x.rule],
    );
    if (r == null || r.limitBytes <= 0 || !mounted) return;
    try {
      _apply(await _c.saveRule(r));
      if (mounted) _toast(context, s.g('saved'));
    } catch (_) {
      if (mounted) _toast(context, s.g('invalid'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = DmStrings.of(context);
    final sc = dmScale(context);
    if (!_c.supported) return DmNote(s.g('notAvailable'));
    if (_loading) {
      return Padding(
        padding: EdgeInsets.all(24 * sc),
        child: Center(child: Text('…', style: dmText(context, 14))),
      );
    }
    if (_error) return DmNote(s.g('errorLoading'), icon: Icons.error_outline_rounded);
    final st = _st ?? DmState.empty;
    final sv = st.saver;
    final saverOn = sv.manual != 'balanced' || sv.autoEconomy || sv.schedules.isNotEmpty;
    final apps = <String>{for (final r in st.rules) r.rule.app}.toList();
    final usage = {for (final a in _ov.apps) a.app: a};
    final labels = {for (final i in _installed) i.pkg: i.label};
    apps.sort((a, b) => (_worst(st.rulesOf(b))?.percent ?? -1).compareTo(_worst(st.rulesOf(a))?.percent ?? -1));
    final mobileDays = [for (final d in _ov.days) d.mobile];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(alignment: AlignmentDirectional.centerStart, child: DmNetNowChip(net: st.currentNet)),
        SizedBox(height: 10 * sc),
        if (st.degraded != null) DmNote(s.g('cap_store-degraded'), icon: Icons.warning_amber_rounded, color: AethColors.semanticWarning),
        if (st.enforcementError != null) DmNote(s.g('enforcementError'), icon: Icons.warning_amber_rounded, color: AethColors.semanticWarning),
        if (st.unresolvedOpenFlows > 0)
          DmNote(s.f('partialEnforcement', {'n': st.unresolvedOpenFlows}), icon: Icons.info_outline_rounded, color: AethColors.semanticWarning),
        // app limits without Usage Access are counted by the tunnel meter,
        // which only exists while Traffic Analytics records
        if (!st.usageAccess && !st.analytics && st.rules.isNotEmpty)
          DmNote(s.g('um_analytics-off'), icon: Icons.help_outline_rounded, color: AethColors.semanticWarning),
        if (!st.notifications) ...[
          _NoticeCard(
            icon: Icons.notifications_off_outlined,
            title: s.g('notifOffTitle'),
            body: s.g('notifOffBody'),
            button: s.g('notifOffButton'),
            keyId: 'dm-notifications',
            warn: true,
            onTap: () => unawaited(_c.openNotifications()),
          ),
          const SubSectionGap.cardToHeading(),
        ],
        // --- the mobile data plan -------------------------------------
        SubSectionHeading(icon: AppAssets.iconWifi, title: s.g('mobilePlan'), subtitle: s.g('mobilePlanDesc')),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final net in const [DmNet.mobile, DmNet.wifi])
                if (net == DmNet.mobile || st.budgetConfig.any((b) => b.net == DmNet.wifi)) ...[
                  if (net == DmNet.wifi) const SubSectionDivider(),
                  _BudgetRow(
                    net: net,
                    status: st.budgetOf(net),
                    config: st.budgetConfig.where((b) => b.net == net).firstOrNull,
                    suggestion: _ov.source == 'netstats' || net == DmNet.mobile
                        ? DmInsights.suggestQuota(net == DmNet.mobile ? mobileDays : [for (final d in _ov.days) d.wifi], DmPeriod.monthly)
                        : null,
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
                ],
            ],
          ),
        ),
        // --- app limits -------------------------------------------------
        const SubSectionGap.cardToHeading(),
        SubSectionHeading(icon: AppAssets.iconNotification, title: s.g('appLimits'), subtitle: s.g('appLimitsDesc')),
        const SubSectionGap.headingToCard(),
        SubSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (apps.isEmpty)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 6 * sc),
                  child: Column(
                    children: [
                      Icon(Icons.data_usage_rounded, size: 28 * sc, color: AethColors.textSecondary.withValues(alpha: 0.5)),
                      SizedBox(height: 8 * sc),
                      Text(s.g('noRules'), textAlign: TextAlign.center, style: dmText(context, 13, w: FontWeight.w600)),
                      SizedBox(height: 4 * sc),
                      Text(s.g('appLimitsEmpty'), textAlign: TextAlign.center, style: dmText(context, 10.5, color: AethColors.textSecondary, height: 1.6)),
                    ],
                  ),
                )
              else
                for (final a in apps)
                  _UsageRow(app: a, label: labels[a], usage: usage[a], statuses: st.rulesOf(a), onTap: () => _openApp(a)),
              if (st.refusedFlows > 0) DmNote(s.f('refused', {'n': st.refusedFlows}), icon: Icons.block_rounded),
              SizedBox(height: 10 * sc),
              SettingActionButton(keyId: 'dm-add-app-limit', label: s.g('addAppLimit'), onTap: () => unawaited(_addLimit())),
            ],
          ),
        ),
        if (saverOn) ...[
          const SubSectionGap.cardToHeading(),
          _NoticeCard(
            icon: Icons.tune_rounded,
            title: s.f('saverOnTitle', {'p': s.g(st.profileId)}),
            body: s.g('saverOnBody'),
            button: s.g('saverOff'),
            keyId: 'dm-saver-off',
            onTap: () async {
              try {
                _apply(await _c.setSaver(DmSaver(economyScalePct: sv.economyScalePct, autoEconomyPct: sv.autoEconomyPct, customs: sv.customs)));
              } catch (_) {
                if (context.mounted) _toast(context, s.g('invalid'));
              }
            },
          ),
        ],
        // --- optional precision (Usage Access) ---------------------------
        if (!st.usageAccess) ...[
          const SubSectionGap.cardToHeading(),
          _UsageAccessCard(
            restricted: st.usageRestricted,
            onGrant: () => unawaited(st.usageRestricted ? _c.openAppInfo() : _c.openUsageAccess()),
          ),
        ],
        SizedBox(height: 8 * sc),
      ],
    );
  }
}

/// A notice that needs one tap from the user.
class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.icon, required this.title, required this.body, required this.button, required this.onTap, this.keyId, this.warn = false});
  final IconData icon;
  final String title;
  final String body;
  final String button;
  final VoidCallback onTap;
  final String? keyId;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final sc = dmScale(context);
    final color = warn ? AethColors.semanticWarning : AethColors.accentInk;
    return SubSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18 * sc, color: color),
              SizedBox(width: 8 * sc),
              Expanded(child: Text(title, style: dmText(context, 13, w: FontWeight.w700))),
            ],
          ),
          SizedBox(height: 6 * sc),
          Text(body, style: dmText(context, 11, color: AethColors.textSecondary, height: 1.6)),
          SizedBox(height: 10 * sc),
          SettingActionButton(keyId: keyId, label: button, onTap: onTap),
        ],
      ),
    );
  }
}

/// Pick the app a new limit is for (most used this month first).
Future<String?> showAppPicker(BuildContext context, {required List<({String pkg, String label})> apps, Map<String, int> usage = const {}}) {
  var q = '';
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final s = DmStrings.of(ctx);
        final sc = dmScale(ctx);
        final ql = q.trim().toLowerCase();
        final rows = [
          for (final a in apps)
            if (ql.isEmpty || a.label.toLowerCase().contains(ql) || a.pkg.contains(ql)) a,
        ];
        return _sheet(ctx, [
          Text(s.g('pickApp'), style: dmText(ctx, 15, w: FontWeight.w700)),
          SizedBox(height: 10 * sc),
          _SearchField(hint: s.g('searchApps'), onChanged: (v) => set(() => q = v)),
          SizedBox(height: 8 * sc),
          for (final a in rows.take(80))
            GestureDetector(
              key: ValueKey('dm-pick-${a.pkg}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(ctx).pop(a.pkg),
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 7 * sc),
                child: Row(
                  children: [
                    AppIconBox(app: a.pkg, size: 32),
                    SizedBox(width: 10 * sc),
                    Expanded(
                      child: Text(a.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: dmText(ctx, 12.5, w: FontWeight.w600)),
                    ),
                    if ((usage[a.pkg] ?? 0) > 0) Text(dmBytes(usage[a.pkg]!), style: dmText(ctx, 10.5, color: AethColors.textSecondary)),
                  ],
                ),
              ),
            ),
        ]);
      },
    ),
  );
}

// ---------------------------------------------------------------------------
// Pieces
// ---------------------------------------------------------------------------

/// Optional precision: Usage Access. Nothing on this page needs it; it adds
/// each app's Mobile / Wi-Fi split (also outside the tunnel). On Android
/// 13+ a side-loaded install must first «Allow restricted settings» on its
/// App info page — the card walks through exactly that.
class _UsageAccessCard extends StatelessWidget {
  const _UsageAccessCard({required this.onGrant, this.restricted = false});
  final VoidCallback onGrant;
  final bool restricted;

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
              Icon(Icons.insights_rounded, size: 18 * sc, color: AethColors.accentInk),
              SizedBox(width: 8 * sc),
              Expanded(
                child: Text(s.g('usageAccessTitle'), style: dmText(context, 13, w: FontWeight.w700)),
              ),
            ],
          ),
          SizedBox(height: 6 * sc),
          Text(s.g('accessOptional'), style: dmText(context, 11, color: AethColors.textSecondary, height: 1.6)),
          SizedBox(height: 4 * sc),
          Text(restricted ? s.g('restrictedSteps') : s.g('usageAccessSteps'), style: dmText(context, 11, color: AethColors.textSecondary, height: 1.6)),
          SizedBox(height: 10 * sc),
          SettingActionButton(keyId: 'dm-usage-access', label: restricted ? s.g('openAppInfo') : s.g('usageAccessGrant'), onTap: onGrant),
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
Color _netColor(DmNet n) => switch (n) {
  DmNet.mobile || DmNet.roaming || DmNet.cellular => DmPalette.mobile,
  DmNet.wifi => DmPalette.wifi,
  DmNet.any || DmNet.ethernet || DmNet.unknown => AethColors.textSecondary,
};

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
                  if (statuses.isEmpty) ...[
                    SizedBox(height: 3 * sc),
                    Text(
                      u != null ? '${dmBytes(u.total)} · ${s.g('mobile')} ${dmBytes(u.mobile)} · ${s.g('wifi')} ${dmBytes(u.wifi)}' : s.g('noLimit'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: dmText(context, 10.5, color: AethColors.textSecondary),
                    ),
                  ],
                  // owner round 2: EVERY limit of the app on its own line
                  // (a Mobile and a Wi-Fi limit are two different things)
                  for (final x in [...statuses]..sort((a, b) => b.percent.compareTo(a.percent))) ...[
                    SizedBox(height: 6 * sc),
                    Row(
                      children: [
                        Icon(_netIcon(x.rule.net), size: 13 * sc, color: _netColor(x.rule.net)),
                        SizedBox(width: 5 * sc),
                        Expanded(
                          child: Text(
                            '${dmNetName(s, x.rule.net)} · ${dmPeriodName(s, x.rule.period)} · ${s.f('ofLimit', {'used': dmBytes(x.used), 'limit': dmBytes(x.effLimit)})}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: dmText(context, 10.5, color: AethColors.textSecondary),
                          ),
                        ),
                        if (x.rule.action == DmAction.block) Icon(Icons.block_rounded, size: 12 * sc, color: AethColors.textSecondary),
                      ],
                    ),
                    SizedBox(height: 4 * sc),
                    DmProgress(pct: x.percent, height: 5),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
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
    final name = net == DmNet.mobile ? s.g('mobilePlan') : s.g('wifiBudget');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(name, style: dmText(context, 12.5, w: FontWeight.w700)),
            ),
            if (st != null && st.state != 'UNMEASURED') Flexible(child: DmChip(s.f('used', {'pct': st.percent.round()}), color: DmPalette.state(st.state))),
          ],
        ),
        SizedBox(height: 6 * sc),
        if (st != null && st.state == 'UNMEASURED')
          DmNote(s.g('um_${st.unmeasured ?? 'unmeasured'}'), icon: Icons.help_outline_rounded, color: AethColors.semanticWarning)
        else if (st != null) ...[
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
          if (st.source == 'counter') DmNote(s.g('counterNote'), icon: Icons.verified_outlined),
        ] else
          Text(net == DmNet.mobile ? s.g('noPlan') : s.g('noBudget'), style: dmText(context, 10.5, color: AethColors.textSecondary, height: 1.6)),
        if (suggestion != null && config == null) Text(s.f('suggested', {'x': dmBytes(suggestion!)}), style: dmText(context, 10.5, color: AethColors.textSecondary)),
        SizedBox(height: 8 * sc),
        Wrap(
          spacing: 8 * sc,
          runSpacing: 6 * sc,
          children: [
            DmPillButton(
              config == null ? (net == DmNet.mobile ? s.g('setPlan') : s.g('setBudget')) : s.g('budgetEdit'),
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
  const _AmountField({super.key, required this.bytes, required this.onChanged, this.presets = const []});
  final int bytes;
  final ValueChanged<int> onChanged;

  /// One-tap sizes under the field (owner round 2: most users pick a round
  /// number; typing stays possible).
  final List<int> presets;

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
    final field = Row(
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
    if (widget.presets.isEmpty) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field,
        SizedBox(height: 8 * sc),
        Wrap(
          spacing: 6 * sc,
          runSpacing: 6 * sc,
          children: [
            for (final p in widget.presets)
              DmPillButton(
                dmBytes(p),
                keyId: 'preset-$p',
                onTap: () {
                  final v = unitValueOf(p);
                  setState(() => _v = v);
                  _t.text = _fmt(v.$1);
                  widget.onChanged(p);
                },
              ),
          ],
        ),
      ],
    );
  }
}

Future<DmBudget?> showBudgetEditor(BuildContext context, {required DmNet net, DmBudget? initial, int? suggestion}) {
  var limit = initial?.limitBytes ?? 0;
  var day = initial?.startDay ?? 1;
  var restart = false;
  return showModalBottomSheet<DmBudget>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final s = DmStrings.of(ctx);
        return _sheet(ctx, [
          Text(net == DmNet.mobile ? s.g('mobilePlan') : s.g('wifiBudget'), style: dmText(ctx, 15, w: FontWeight.w700)),
          SizedBox(height: 4 * dmScale(ctx)),
          Text(s.g('mobilePlanDesc'), style: dmText(ctx, 11, color: AethColors.textSecondary, height: 1.6)),
          _caption(ctx, s.g('planSize')),
          _AmountField(key: ValueKey('b$limit'), bytes: limit, onChanged: (b) => limit = b, presets: const [kGB, 3 * kGB, 5 * kGB, 10 * kGB, 20 * kGB]),
          if (suggestion != null) ...[
            SizedBox(height: 6 * dmScale(ctx)),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DmPillButton('${s.g('useSuggested')} · ${dmBytes(suggestion)}', onTap: () => set(() => limit = suggestion)),
            ),
          ],
          SettingStepperRow(icon: AppAssets.iconTimeCircle1, label: s.g('planRenewDay'), value: day, min: 1, max: 31, onChanged: (v) => set(() => day = v)),
          DmNote(s.g('billingDayNote')),
          // owner round 2: a new plan counts from now; an edited one keeps
          // its start unless the user restarts the count (a renewed plan)
          if (initial != null) ...[
            _caption(ctx, s.g('countFrom')),
            SettingPills<bool>(
              keyId: 'dm-plan-from',
              options: [(false, s.g('countKeep')), (true, s.g('countNow'))],
              selected: restart,
              onSelect: (v) => set(() => restart = v),
            ),
          ] else
            DmNote(s.g('countNewPlan'), icon: Icons.restart_alt_rounded),
          SizedBox(height: 12 * dmScale(ctx)),
          SettingActionButton(
            keyId: 'dm-budget-save',
            label: s.g('save'),
            onTap: () {
              if (limit <= 0) return;
              Navigator.of(ctx).pop(DmBudget(net: net, limitBytes: limit, startDay: day, thresholds: initial?.thresholds ?? const [75, 90, 100], restart: restart));
            },
          ),
        ]);
      },
    ),
  );
}

/// Same app, period and network (mirrors DataManagerChannel.sameSlot).
bool dmSameSlot(DmRule a, DmRule b) =>
    a.app == b.app &&
    a.net == b.net &&
    a.period == b.period &&
    switch (a.period) {
      DmPeriod.billing => a.startDay == b.startDay,
      DmPeriod.custom => a.customFrom == b.customFrom && a.customTo == b.customTo,
      DmPeriod.weekly => a.weekStart == b.weekStart,
      _ => true,
    };

/// The rule editor; returns the rule to save, or `null` (cancel). A rule
/// with id and `limitBytes == -1` is the delete request.
///
/// Simple by default — how much, how often, which network, and «just
/// alert» or «cut its internet»; the rarely needed choices (billing cycle /
/// custom dates, roaming, «open system settings», alert steps) sit behind
/// «More options» and open by themselves when the rule already uses one.
Future<DmRule?> showRuleEditor(BuildContext context, {required DmRule initial, int? suggestion, bool usageAccess = true, String? appLabel, List<DmRule> existing = const []}) {
  var r = initial;
  const simplePeriods = [DmPeriod.daily, DmPeriod.weekly, DmPeriod.monthly];
  const simpleNets = [DmNet.mobile, DmNet.wifi, DmNet.any];
  const simpleActions = [DmAction.notify, DmAction.block];
  var more = !simplePeriods.contains(initial.period) ||
      (usageAccess ? !simpleNets.contains(initial.net) : initial.net != DmNet.any) ||
      !simpleActions.contains(initial.action) ||
      (initial.id.isNotEmpty && initial.thresholds.join(',') != kSimpleThresholds.join(','));
  return showModalBottomSheet<DmRule>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final s = DmStrings.of(ctx);
        final sc = dmScale(ctx);
        final periods = more ? DmPeriod.values : simplePeriods;
        final nets = more ? kDmAndroidNets : simpleNets;
        final actions = more ? DmAction.values : simpleActions;
        return _sheet(ctx, [
          Text(initial.id.isEmpty ? s.g('addRule') : s.g('editRule'), style: dmText(ctx, 15, w: FontWeight.w700)),
          if (appLabel != null) ...[
            SizedBox(height: 4 * sc),
            Row(
              children: [
                AppIconBox(app: initial.app, size: 24),
                SizedBox(width: 8 * sc),
                Expanded(child: Text(appLabel, overflow: TextOverflow.ellipsis, style: dmText(ctx, 12.5, w: FontWeight.w600))),
              ],
            ),
          ],
          _caption(ctx, s.g('limitHowMuch')),
          _AmountField(
            key: ValueKey('r${r.limitBytes}'),
            bytes: r.limitBytes,
            onChanged: (b) => r = r.copyWith(limitBytes: b),
            presets: const [20 * kMB, 50 * kMB, 100 * kMB, 200 * kMB, 500 * kMB, kGB],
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
            options: [for (final p in periods) (p, dmPeriodName(s, p))],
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
          if (r.period == DmPeriod.weekly && more) ...[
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
            options: [for (final n in nets) (n, dmNetName(s, n))],
            selected: r.net,
            onSelect: (n) => set(() => r = r.copyWith(net: n)),
          ),
          // without Usage Access Aethone counts the app itself, per network,
          // inside the tunnel (owner round 2)
          if (!usageAccess) DmNote(s.g('netNeedsAccess'), icon: Icons.info_outline_rounded),
          _caption(ctx, s.g('overAction')),
          SettingPills<DmAction>(
            keyId: 'dm-action',
            options: [for (final a in actions) (a, dmActionName(s, a))],
            selected: r.action,
            onSelect: (a) => set(() => r = r.copyWith(action: a)),
          ),
          DmNote(switch (r.action) {
            DmAction.notify => s.g('actNotifyDesc'),
            DmAction.block => s.g('actBlockDesc'),
            DmAction.guide => s.g('actGuideDesc'),
          }),
          if (more) ...[
            _caption(ctx, s.g('alertsAt')),
            Wrap(
              spacing: 6 * sc,
              runSpacing: 6 * sc,
              children: [
                for (final t in const [50, 75, 80, 90, 100])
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
          ] else ...[
            SizedBox(height: 8 * sc),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DmPillButton(s.g('moreOptions'), keyId: 'more-options', onTap: () => set(() => more = true)),
            ),
          ],
          SizedBox(height: 16 * sc),
          SettingActionButton(
            keyId: 'dm-rule-save',
            label: s.g('save'),
            onTap: () {
              if (r.problem() != null) {
                _toast(ctx, s.g('invalid'));
                return;
              }
              // one limit per app × period × network (owner round 2)
              if (existing.any((e) => e.id != r.id && dmSameSlot(e, r))) {
                _toast(ctx, s.g('duplicateRule'));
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
      // opened from the tunnel dashboard there is no state yet: read it
      final st = identical(_st, DmState.empty) ? await _c.state() : null;
      if (!mounted) return;
      setState(() {
        if (st != null) _st = st;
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
    final r = await showRuleEditor(context, initial: initial, suggestion: sug, usageAccess: _st.usageAccess, existing: [for (final x in _st.rulesOf(widget.app)) x.rule]);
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
    return SubPageFrame(
      store: widget.store,
      title: _label(context, widget.app),
      subtitle: switch (_source) {
        'netstats' => s.g('sourceNetstats'),
        'meter' => s.g('sourceMeter'),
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
          child: _source == 'netstats' || _source == 'meter'
              ? DmStackedBars(days: _series, mobileLabel: s.g('mobile'), wifiLabel: s.g('wifi'))
              : _source == 'tunnel'
              // tunnel meter: one series, no Mobile/Wi-Fi split is known
              ? DmStackedBars(
                  days: [for (final p in _tunnel) DmUsage(t: p.t, mobileDown: p.bytes)],
                  mobileLabel: s.g('anyNetwork'),
                )
              : DmNote(s.g('sourceNone')),
        ),
        if (_source == 'netstats' || _source == 'meter') ...[
          SizedBox(height: 10 * sc),
          DmSplitBar(mobile: mobile, wifi: wifi, mobileLabel: s.g('mobile'), wifiLabel: s.g('wifi')),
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
          onTap: () => _edit(DmRule(app: widget.app, limitBytes: 0, net: DmNet.mobile, thresholds: kSimpleThresholds)),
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
                    for (final e in _history.take(15))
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
          if (st.source == 'meter') DmNote(s.g('sourceMeter'), icon: Icons.info_outline_rounded),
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
