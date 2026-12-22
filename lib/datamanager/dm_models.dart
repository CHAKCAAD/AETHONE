/// Smart Data Manager — pure models and math (no Flutter, no channel), so
/// every number the Data Manager shows is unit-tested
/// (test/data_manager_test.dart). The data itself always comes from the
/// native side (docs/data-manager.md); nothing here invents a value.
///
/// BYTE BASIS — the same everywhere (and the same as Traffic Analytics'
/// formatBytes): 1 KB = 1 024 B, 1 MB = 1 048 576 B, 1 GB = 1 073 741 824 B.
library;

import 'dart:math' as math;

const int kKB = 1024;
const int kMB = 1048576;
const int kGB = 1073741824;

/// Exact bytes for a user value in MB / GB (taken as thousandths, so 1.5 GB
/// is exactly 1 610 612 736 B — no float drift). -1 when invalid.
int bytesOf(double value, String unit) {
  if (value.isNaN || value.isInfinite || value < 0) return -1;
  final mult = switch (unit.toUpperCase()) {
    'B' => 1,
    'KB' => kKB,
    'MB' => kMB,
    'GB' => kGB,
    _ => 0,
  };
  if (mult == 0) return -1;
  final milli = (value * 1000).round();
  return milli * mult ~/ 1000;
}

/// The inverse for editing: (value, unit) that shows [bytes] exactly when
/// possible (GB if it divides into whole thousandths of a GB, else MB).
(double, String) unitValueOf(int bytes) {
  if (bytes >= kGB && (bytes * 1000) % kGB == 0) return (bytes / kGB, 'GB');
  return (bytes / kMB, 'MB');
}

enum DmPeriod { daily, weekly, monthly, billing, custom }

/// Networks of a rule. any / mobile / wifi / roaming are the Android set;
/// ethernet / cellular are the Windows contract (a separate METERED cost
/// attribute lives on the native side). [unknown] is what a value this build
/// does not know becomes: it is NEVER read as [any] (that would silently
/// widen a rule), the rule is not editable and [DmRule.problem] says 'net'.
enum DmNet { any, mobile, wifi, roaming, ethernet, cellular, unknown }

/// The networks the Android rule editor offers (Windows values never appear
/// there; the native Android store refuses them).
const kDmAndroidNets = [DmNet.any, DmNet.mobile, DmNet.wifi, DmNet.roaming];

enum DmAction { notify, block, guide }

T _enum<T extends Enum>(List<T> values, Object? raw, T fallback) {
  // a non-string value (a newer / broken native document) is not a crash
  final s = raw is String ? raw.toLowerCase() : null;
  return values.where((v) => v.name == s).firstOrNull ?? fallback;
}

int _i(Object? v) => (v as num?)?.toInt() ?? 0;
double _d(Object? v) => (v as num?)?.toDouble() ?? 0;

class DmRule {
  const DmRule({
    this.id = '',
    required this.app,
    required this.limitBytes,
    this.period = DmPeriod.daily,
    this.net = DmNet.any,
    this.action = DmAction.notify,
    this.enabled = true,
    this.startDay = 1,
    this.weekStart = 7, // java.util.Calendar.SATURDAY
    this.customFrom = 0,
    this.customTo = 0,
    this.thresholds = const [50, 75, 90, 100],
    this.pausedUntil = 0,
  });

  final String id;
  final String app;
  final int limitBytes;
  final DmPeriod period;
  final DmNet net;
  final DmAction action;
  final bool enabled;
  final int startDay;
  final int weekStart;
  final int customFrom;
  final int customTo;
  final List<int> thresholds;
  final int pausedUntil;

  /// null = valid; else the field at fault (mirrors QuotaRule.problem()).
  String? problem() {
    if (app.isEmpty) return 'app';
    if (net == DmNet.unknown) return 'net';
    if (limitBytes <= 0) return 'limit';
    if (period == DmPeriod.billing && (startDay < 1 || startDay > 31)) return 'startDay';
    if (period == DmPeriod.custom && (customFrom <= 0 || customTo <= customFrom)) return 'custom';
    if (thresholds.any((t) => t < 1 || t > 100)) return 'thresholds';
    return null;
  }

  DmRule copyWith({
    int? limitBytes,
    DmPeriod? period,
    DmNet? net,
    DmAction? action,
    bool? enabled,
    int? startDay,
    int? weekStart,
    int? customFrom,
    int? customTo,
    List<int>? thresholds,
  }) => DmRule(
    id: id,
    app: app,
    limitBytes: limitBytes ?? this.limitBytes,
    period: period ?? this.period,
    net: net ?? this.net,
    action: action ?? this.action,
    enabled: enabled ?? this.enabled,
    startDay: startDay ?? this.startDay,
    weekStart: weekStart ?? this.weekStart,
    customFrom: customFrom ?? this.customFrom,
    customTo: customTo ?? this.customTo,
    thresholds: thresholds ?? this.thresholds,
    pausedUntil: pausedUntil,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'app': app,
    'limit': limitBytes,
    'period': period.name.toUpperCase(),
    'net': net.name.toUpperCase(),
    'action': action.name.toUpperCase(),
    'enabled': enabled,
    'startDay': startDay,
    'weekStart': weekStart,
    'customFrom': customFrom,
    'customTo': customTo,
    'thresholds': thresholds,
    'pausedUntil': pausedUntil,
  };

  factory DmRule.fromJson(Map<String, dynamic> j) => DmRule(
    id: j['id'] as String? ?? '',
    app: j['app'] as String? ?? '',
    limitBytes: _i(j['limit']),
    period: _enum(DmPeriod.values, j['period'], DmPeriod.daily),
    net: _enum(DmNet.values.where((n) => n != DmNet.unknown).toList(), j['net'], DmNet.unknown),
    action: _enum(DmAction.values, j['action'], DmAction.notify),
    enabled: j['enabled'] as bool? ?? true,
    startDay: _i(j['startDay'] ?? 1),
    weekStart: _i(j['weekStart'] ?? 7),
    customFrom: _i(j['customFrom']),
    customTo: _i(j['customTo']),
    thresholds: [
      for (final t in (j['thresholds'] as List? ?? const [50, 75, 90, 100])) _i(t),
    ],
    pausedUntil: _i(j['pausedUntil']),
  );
}

/// One rule (or budget) as the native evaluation left it.
class DmStatus {
  const DmStatus({
    required this.rule,
    required this.windowStart,
    required this.windowEnd,
    required this.used,
    required this.up,
    required this.down,
    required this.source,
    required this.effLimit,
    required this.extra,
    required this.percent,
    required this.state,
    this.note,
    this.releasedUntil,
    required this.forecast,
    this.depletionAt,
    required this.blocking,
    required this.blockable,
    this.capReason,
    this.unmeasured,
    this.lowerBound = false,
    this.candidate = false,
    this.sharedWith = const [],
  });

  final DmRule rule;
  final int windowStart;
  final int windowEnd;
  final int used;
  final int up;
  final int down;

  /// netstats | tunnel | none
  final String source;
  final int effLimit;
  final int extra;
  final double percent;

  /// DISABLED PAUSED EXPIRED UNMEASURED OK WARN NEAR OVER RELEASED BLOCKED
  final String state;

  /// Why a Block rule cannot block here (null = it can / not a Block rule).
  final String? note;
  final int? releasedUntil;
  final int forecast;
  final int? depletionAt;
  final bool blocking;
  final bool blockable;
  final String? capReason;

  /// UNMEASURED: why (no-usage-access, analytics-off, netstats-error, …).
  final String? unmeasured;

  /// The usage is a lower bound (tunnel meter): shown as «at least».
  final bool lowerBound;

  /// Over its limit on its own network, which is not the current one: the
  /// VPN path blocks it the moment that network becomes current.
  final bool candidate;

  /// Packages Android counts under the same (shared) uid.
  final List<String> sharedWith;

  int get remaining => math.max(0, effLimit - used);

  factory DmStatus.fromJson(Map<String, dynamic> j) => DmStatus(
    rule: DmRule.fromJson((j['rule'] as Map).cast<String, dynamic>()),
    windowStart: _i(j['windowStart']),
    windowEnd: _i(j['windowEnd']),
    used: _i(j['used']),
    up: _i(j['up']),
    down: _i(j['down']),
    source: j['source'] as String? ?? 'none',
    effLimit: _i(j['effLimit']),
    extra: _i(j['extra']),
    percent: _d(j['percent']),
    state: j['state'] as String? ?? 'UNMEASURED',
    note: j['note'] as String?,
    releasedUntil: (j['releasedUntil'] as num?)?.toInt(),
    forecast: _i(j['forecast']),
    depletionAt: (j['depletionAt'] as num?)?.toInt(),
    blocking: j['blocking'] as bool? ?? false,
    blockable: j['blockable'] as bool? ?? false,
    capReason: j['capReason'] as String?,
    unmeasured: j['unmeasured'] as String?,
    lowerBound: j['lowerBound'] as bool? ?? false,
    candidate: j['candidate'] as bool? ?? false,
    sharedWith: [for (final x in (j['sharedWith'] as List? ?? const [])) x as String],
  );
}

class DmBudget {
  const DmBudget({required this.net, required this.limitBytes, this.startDay = 1, this.enabled = true, this.thresholds = const [50, 75, 90, 100], this.since = 0, this.restart = false});
  final DmNet net;

  /// When the plan was added / its count restarted (0 = the cycle start).
  final int since;

  /// Ask the native side to count from now (not stored).
  final bool restart;
  final int limitBytes;
  final int startDay;
  final bool enabled;
  final List<int> thresholds;

  Map<String, Object?> toJson() => {'net': net.name.toUpperCase(), 'limit': limitBytes, 'startDay': startDay, 'enabled': enabled, 'thresholds': thresholds};

  factory DmBudget.fromJson(Map<String, dynamic> j) => DmBudget(
    net: _enum(DmNet.values.where((n) => n != DmNet.unknown).toList(), j['net'], DmNet.unknown),
    limitBytes: _i(j['limit']),
    startDay: _i(j['startDay'] ?? 1),
    enabled: j['enabled'] as bool? ?? true,
    thresholds: [
      for (final t in (j['thresholds'] as List? ?? const [50, 75, 90, 100])) _i(t),
    ],
    since: _i(j['since'] ?? 0),
  );
}

class DmSchedule {
  const DmSchedule({required this.profile, this.days = 127, required this.fromMin, required this.toMin, this.enabled = true});
  final String profile;
  final int days;
  final int fromMin;
  final int toMin;
  final bool enabled;

  Map<String, Object?> toJson() => {'profile': profile, 'days': days, 'fromMin': fromMin, 'toMin': toMin, 'enabled': enabled};
  factory DmSchedule.fromJson(Map<String, dynamic> j) => DmSchedule(
    profile: j['profile'] as String? ?? 'economy',
    days: _i(j['days'] ?? 127),
    fromMin: _i(j['fromMin']),
    toMin: _i(j['toMin']),
    enabled: j['enabled'] as bool? ?? true,
  );
}

class DmSaver {
  const DmSaver({
    this.manual = 'balanced',
    this.economyScalePct = 80,
    this.autoEconomy = false,
    this.autoEconomyPct = 90,
    this.autoEconomyNet = DmNet.mobile,
    this.schedules = const [],
    this.customs = const [],
  });
  final String manual;
  final int economyScalePct;
  final bool autoEconomy;
  final int autoEconomyPct;
  final DmNet autoEconomyNet;
  final List<DmSchedule> schedules;

  /// Custom profiles are carried through unchanged (raw JSON).
  final List<Map<String, dynamic>> customs;

  DmSaver copyWith({String? manual, int? economyScalePct, bool? autoEconomy, int? autoEconomyPct, List<DmSchedule>? schedules}) => DmSaver(
    manual: manual ?? this.manual,
    economyScalePct: economyScalePct ?? this.economyScalePct,
    autoEconomy: autoEconomy ?? this.autoEconomy,
    autoEconomyPct: autoEconomyPct ?? this.autoEconomyPct,
    autoEconomyNet: autoEconomyNet,
    schedules: schedules ?? this.schedules,
    customs: customs,
  );

  Map<String, Object?> toJson() => {
    'manual': manual,
    'economyScalePct': economyScalePct,
    'autoEconomy': autoEconomy,
    'autoEconomyPct': autoEconomyPct,
    'autoEconomyNet': autoEconomyNet.name.toUpperCase(),
    'schedules': [for (final s in schedules) s.toJson()],
    'customs': customs,
  };

  factory DmSaver.fromJson(Map<String, dynamic> j) => DmSaver(
    manual: j['manual'] as String? ?? 'balanced',
    economyScalePct: _i(j['economyScalePct'] ?? 80),
    autoEconomy: j['autoEconomy'] as bool? ?? false,
    autoEconomyPct: _i(j['autoEconomyPct'] ?? 90),
    autoEconomyNet: _enum(DmNet.values, j['autoEconomyNet'], DmNet.mobile),
    schedules: [for (final s in (j['schedules'] as List? ?? const [])) DmSchedule.fromJson((s as Map).cast<String, dynamic>())],
    customs: [for (final c in (j['customs'] as List? ?? const [])) (c as Map).cast<String, dynamic>()],
  );
}

class DmGrant {
  const DmGrant({required this.id, required this.rule, required this.kind, required this.until, this.extra = 0});
  final int id;
  final String rule;
  final String kind;
  final int until;
  final int extra;
  factory DmGrant.fromJson(Map<String, dynamic> j) =>
      DmGrant(id: _i(j['id']), rule: j['rule'] as String, kind: j['kind'] as String, until: _i(j['until']), extra: _i(j['extra']));
}

class DmState {
  const DmState({
    required this.usageAccess,
    required this.sdk,
    this.degraded,
    required this.profileId,
    required this.profileReason,
    required this.tunnelUp,
    required this.tunnelRouted,
    required this.tunnelArmed,
    this.tunnelNet,
    required this.refusedFlows,
    this.analytics = true,
    this.unresolvedOpenFlows = 0,
    this.enforcementError,
    required this.rules,
    required this.budgets,
    required this.budgetConfig,
    required this.saver,
    required this.exempt,
    required this.grants,
    required this.evalMs,
    this.usageRestricted = false,
    this.notifications = true,
    this.mobileCounter = false,
  });

  final bool usageAccess;

  /// Android 13+: Usage Access is greyed out until «Allow restricted
  /// settings» is turned on in Aethone's App info (side-loaded installs).
  final bool usageRestricted;

  /// Limit alerts can reach the screen (app notifications + the channel).
  final bool notifications;

  /// The permission-free whole-phone mobile counter works on this phone.
  final bool mobileCounter;

  /// The network the phone uses right now: MOBILE | WIFI | ROAMING | null.
  DmNet? get currentNet => switch (tunnelNet) {
    'MOBILE' => DmNet.mobile,
    'WIFI' => DmNet.wifi,
    'ROAMING' => DmNet.roaming,
    _ => null,
  };
  final int sdk;
  final String? degraded;
  final String profileId;
  final String profileReason;
  final bool tunnelUp;
  final bool tunnelRouted;
  final bool tunnelArmed;
  final String? tunnelNet;
  final int refusedFlows;

  /// Traffic Analytics records (the tunnel fallback source exists).
  final bool analytics;

  /// Open flows a block could not attribute (partial until reconnect).
  final int unresolvedOpenFlows;

  /// The last evaluation failed: nothing is blocked (fail-open) — why.
  final String? enforcementError;
  final List<DmStatus> rules;
  final List<DmStatus> budgets;
  final List<DmBudget> budgetConfig;
  final DmSaver saver;
  final List<String> exempt;
  final List<DmGrant> grants;
  final int evalMs;

  static const empty = DmState(
    usageAccess: false,
    sdk: 0,
    profileId: 'balanced',
    profileReason: 'manual',
    tunnelUp: false,
    tunnelRouted: false,
    tunnelArmed: false,
    refusedFlows: 0,
    rules: [],
    budgets: [],
    budgetConfig: [],
    saver: DmSaver(),
    exempt: [],
    grants: [],
    evalMs: 0,
  );

  List<DmStatus> rulesOf(String app) => [
    for (final r in rules)
      if (r.rule.app == app) r,
  ];

  DmStatus? budgetOf(DmNet net) => budgets.where((b) => b.rule.net == net).firstOrNull;

  factory DmState.fromJson(Map<String, dynamic> j) {
    final p = (j['profile'] as Map? ?? const {}).cast<String, dynamic>();
    final t = (j['tunnel'] as Map? ?? const {}).cast<String, dynamic>();
    List<DmStatus> st(Object? a) => [for (final x in (a as List? ?? const [])) DmStatus.fromJson((x as Map).cast<String, dynamic>())];
    return DmState(
      usageAccess: j['usageAccess'] as bool? ?? false,
      sdk: _i(j['sdk']),
      degraded: j['degraded'] as String?,
      profileId: p['id'] as String? ?? 'balanced',
      profileReason: p['reason'] as String? ?? 'manual',
      tunnelUp: t['up'] as bool? ?? false,
      tunnelRouted: t['routed'] as bool? ?? false,
      tunnelArmed: t['armed'] as bool? ?? false,
      tunnelNet: t['net'] as String?,
      refusedFlows: _i(t['refusedFlows']),
      analytics: j['analytics'] as bool? ?? true,
      unresolvedOpenFlows: _i(t['unresolvedOpenFlows']),
      enforcementError: t['error'] as String?,
      rules: st(j['rules']),
      budgets: st(j['budgets']),
      budgetConfig: [
        for (final b in (j['budgetConfig'] as List? ?? const []))
          // a budget on a network this build does not know is dropped, never
          // shown as (or saved back as) another network's budget
          if (DmBudget.fromJson((b as Map).cast<String, dynamic>()) case final x when x.net != DmNet.unknown) x,
      ],
      saver: DmSaver.fromJson((j['saver'] as Map? ?? const {}).cast<String, dynamic>()),
      exempt: [for (final e in (j['exempt'] as List? ?? const [])) e as String],
      grants: [for (final g in (j['grants'] as List? ?? const [])) DmGrant.fromJson((g as Map).cast<String, dynamic>())],
      evalMs: _i((j['perf'] as Map?)?['evalMs']),
      usageRestricted: j['usageRestricted'] as bool? ?? false,
      notifications: j['notifications'] as bool? ?? true,
      mobileCounter: j['mobileCounter'] as bool? ?? false,
    );
  }
}

/// Bytes on one day / bucket or for one app, split Mobile / Wi-Fi.
class DmUsage {
  const DmUsage({this.t = 0, this.app = '', this.mobileUp = 0, this.mobileDown = 0, this.wifiUp = 0, this.wifiDown = 0, this.roam = 0});
  final int t;
  final String app;
  final int mobileUp;
  final int mobileDown;
  final int wifiUp;
  final int wifiDown;
  final int roam;

  int get mobile => mobileUp + mobileDown;
  int get wifi => wifiUp + wifiDown;
  int get total => mobile + wifi;
  int get up => mobileUp + wifiUp;
  int get down => mobileDown + wifiDown;

  int of(DmNet n) => switch (n) {
    DmNet.any => total,
    DmNet.mobile => mobile,
    DmNet.wifi => wifi,
    DmNet.roaming => roam,
    // the Android overview has no such split: nothing is reported
    DmNet.ethernet || DmNet.cellular || DmNet.unknown => 0,
  };

  factory DmUsage.fromJson(Map<String, dynamic> j) => DmUsage(
    t: _i(j['t']),
    app: j['app'] as String? ?? '',
    mobileUp: _i(j['mobileUp']),
    mobileDown: _i(j['mobileDown']),
    wifiUp: _i(j['wifiUp']),
    wifiDown: _i(j['wifiDown']),
    roam: _i(j['roam']),
  );
}

class DmOverview {
  const DmOverview({required this.usageAccess, required this.days, required this.monthStart, required this.apps, required this.prevApps, this.source = 'netstats'});
  final bool usageAccess;

  /// netstats (per network, per app) | counter (whole-phone mobile only,
  /// no permission) — the days of a `counter` overview carry no Wi-Fi.
  final String source;
  final List<DmUsage> days;
  final int monthStart;
  final List<DmUsage> apps;
  final List<DmUsage> prevApps;

  static const empty = DmOverview(usageAccess: false, days: [], monthStart: 0, apps: [], prevApps: []);

  factory DmOverview.fromJson(Map<String, dynamic> j) => DmOverview(
    usageAccess: j['usageAccess'] as bool? ?? false,
    source: j['source'] as String? ?? 'netstats',
    days: [for (final d in (j['days'] as List? ?? const [])) DmUsage.fromJson((d as Map).cast<String, dynamic>())],
    monthStart: _i(j['monthStart']),
    apps: [for (final d in (j['apps'] as List? ?? const [])) DmUsage.fromJson((d as Map).cast<String, dynamic>())],
    prevApps: [for (final d in (j['prevApps'] as List? ?? const [])) DmUsage.fromJson((d as Map).cast<String, dynamic>())],
  );
}

class DmEvent {
  const DmEvent({required this.t, required this.kind, this.rule, this.app, this.detail});
  final int t;
  final String kind;
  final String? rule;
  final String? app;
  final String? detail;
  factory DmEvent.fromJson(Map<String, dynamic> j) =>
      DmEvent(t: _i(j['t']), kind: j['kind'] as String, rule: j['rule'] as String?, app: j['app'] as String?, detail: j['detail'] as String?);
}

// ---------------------------------------------------------------------------
// Insights — pure functions over the measured series
// ---------------------------------------------------------------------------

abstract final class DmInsights {
  /// Mean of complete days (today excluded when [skipLast]); null if none.
  static double? dailyAverage(List<int> totals, {bool skipLast = true}) {
    final xs = skipLast && totals.isNotEmpty ? totals.sublist(0, totals.length - 1) : totals;
    if (xs.isEmpty) return null;
    return xs.fold<int>(0, (a, b) => a + b) / xs.length;
  }

  /// Days (indexes) whose total is a spike: above mean + 3σ of the up-to-14
  /// days before it AND at least [minBytes] (default 50 MB) AND at least
  /// twice that mean. Needs 5 prior days.
  static List<int> spikes(List<int> totals, {int minBytes = 50 * kMB}) {
    final out = <int>[];
    for (var i = 5; i < totals.length; i++) {
      final prior = totals.sublist(math.max(0, i - 14), i);
      final mean = prior.fold<int>(0, (a, b) => a + b) / prior.length;
      final varc = prior.fold<double>(0, (a, b) => a + (b - mean) * (b - mean)) / prior.length;
      final sd = math.sqrt(varc);
      final x = totals[i];
      if (x >= minBytes && x > mean + 3 * sd && x >= 2 * mean) out.add(i);
    }
    return out;
  }

  /// Linear end-of-period estimate: used + pace × remaining (elapsed at
  /// least one hour, so the first minutes do not explode).
  static int periodEstimate({required int used, required int start, required int end, required int now}) {
    if (now >= end) return used;
    final elapsed = math.max(now - start, 3600000);
    return used + (used / elapsed * (end - now)).round();
  }

  /// Change vs the previous period in % (negative = saved). null when the
  /// previous period has no data (never a made-up comparison).
  static double? changePct(int current, int previous) {
    if (previous <= 0) return null;
    return (current - previous) * 100 / previous;
  }

  /// A suggested limit from history: the 90th percentile of [dailyTotals]
  /// (daily) or the mean × period days (weekly 7 / monthly 30), plus 20 %
  /// headroom, rounded UP to a readable step. null with < 3 days of data.
  static int? suggestQuota(List<int> dailyTotals, DmPeriod period) {
    final xs = [
      for (final x in dailyTotals)
        if (x > 0) x,
    ];
    if (xs.length < 3) return null;
    final sorted = [...xs]..sort();
    final p90 = sorted[((sorted.length - 1) * 0.9).floor()];
    final mean = xs.fold<int>(0, (a, b) => a + b) / xs.length;
    final base = switch (period) {
      DmPeriod.daily => p90.toDouble(),
      DmPeriod.weekly => mean * 7,
      _ => mean * 30,
    };
    return niceCeil((base * 1.2).round());
  }

  /// Rounds up to 10/25/50/100/250/500 MB, then 0.5 GB steps.
  static int niceCeil(int bytes) {
    if (bytes <= 0) return 10 * kMB;
    for (final mb in [10, 25, 50, 100, 250, 500]) {
      if (bytes <= mb * kMB) return mb * kMB;
    }
    const half = kGB ~/ 2;
    return ((bytes + half - 1) ~/ half) * half;
  }

  /// Rules at or above [pct] that are still counting (no paused / disabled).
  static List<DmStatus> nearLimit(List<DmStatus> st, {double pct = 90}) => [
    for (final s in st)
      if (s.percent >= pct && const {'NEAR', 'OVER', 'BLOCKED', 'RELEASED'}.contains(s.state)) s,
  ]..sort((a, b) => b.percent.compareTo(a.percent));

  /// Top [n] apps by bytes on [net] (special keys excluded).
  static List<DmUsage> top(List<DmUsage> apps, DmNet net, {int n = 5}) => ([
    for (final a in apps)
      if (!a.app.startsWith('~') && a.of(net) > 0) a,
  ]..sort((a, b) => b.of(net).compareTo(a.of(net)))).take(n).toList();
}
