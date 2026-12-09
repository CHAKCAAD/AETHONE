/// Family Shield — the Dart view of the native contract (phase 3 UI).
///
/// Native (android/.../shield/*.kt) is the source of truth; every value here
/// is parsed from a real `aethone/family_shield` answer. Nothing in this file
/// invents a state, a count or an event: a missing / malformed answer maps to
/// the honest failure state, never to «protected».
library;

/// The four honest protection states (ShieldStatus.State on the native side).
enum ShieldUiState { protected, degraded, inactive, validationFailed }

/// Client-side reason codes (the native ones arrive verbatim).
abstract final class ShieldClientReasons {
  /// the status call threw / timed out / answered nothing
  static const statusUnavailable = 'status-unavailable';

  /// the native `state` was missing or not one of the four known wires
  static const unknownState = 'unknown-state';

  /// desktop / web: the shield exists only on Android
  static const unsupportedPlatform = 'unsupported-platform';

  /// native said «protected» but also listed reasons — never shown as
  /// Protected (defensive; ShieldStatus.compute never does this)
  static const inconsistent = 'inconsistent-state';
}

/// One reason code split into its stable key and optional detail
/// (`local-socks-exposed:1819,1822` → key `local-socks-exposed`, detail
/// `1819,1822`; `shield-snapshot-rejected:rc=3` → `shield-snapshot-rejected`,
/// `rc=3`).
class ShieldReason {
  const ShieldReason(this.raw, this.key, this.detail);

  factory ShieldReason.parse(String raw) {
    final i = raw.indexOf(':');
    if (i < 0) return ShieldReason(raw, raw, null);
    return ShieldReason(raw, raw.substring(0, i), raw.substring(i + 1));
  }

  final String raw;
  final String key;
  final String? detail;
}

int? _int(Object? v) => v is num ? v.toInt() : null;

/// A parsed `status` answer.
class ShieldStatusView {
  const ShieldStatusView({
    required this.state,
    required this.reasons,
    this.tunnelUp = false,
    this.engineHook = false,
    this.profileId,
    this.dnsBlocked,
    this.flowBlocked,
    this.flowsKilled,
    this.snapshotRejected,
    this.appBlockingSupported = true,
    this.listeners = const [],
    this.exclusionMode,
    this.excludedApps = const [],
    this.raw = const {},
  });

  final ShieldUiState state;
  final List<ShieldReason> reasons;
  final bool tunnelUp;
  final bool engineHook;
  final String? profileId;

  /// real engine event counters (null = engine not running / not reported)
  final int? dnsBlocked;
  final int? flowBlocked;
  final int? flowsKilled;
  final int? snapshotRejected;
  final bool appBlockingSupported;
  final List<({int port, bool listening, bool guarded})> listeners;
  final String? exclusionMode;
  final List<({String package, String state})> excludedApps;
  final Map<String, Object?> raw;

  bool get isProtected => state == ShieldUiState.protected;

  /// The ONLY mapping from a native answer to a UI state.
  ///
  ///  * Protected only for `state == "protected"` with an EMPTY reasons list;
  ///    the `enabled` flag is never read for the state.
  ///  * null / not a map / unknown state → Security Validation Failed.
  static ShieldStatusView fromNative(Object? answer) {
    if (answer is! Map) {
      return const ShieldStatusView(
        state: ShieldUiState.validationFailed,
        reasons: [
          ShieldReason(ShieldClientReasons.statusUnavailable, ShieldClientReasons.statusUnavailable, null),
        ],
      );
    }
    final m = <String, Object?>{for (final e in answer.entries) '${e.key}': e.value};
    final rawReasons = m['reasons'];
    final reasons = <ShieldReason>[
      if (rawReasons is List)
        for (final r in rawReasons)
          if (r is String && r.isNotEmpty) ShieldReason.parse(r),
    ];
    ShieldUiState state;
    switch (m['state']) {
      case 'protected':
        // A malformed (non-string / empty) entry is still a reason: only a
        // literally empty native list is Protected.
        if (rawReasons is List && rawReasons.isEmpty) {
          state = ShieldUiState.protected;
        } else {
          state = ShieldUiState.degraded;
          if (reasons.isEmpty) reasons.add(ShieldReason.parse(ShieldClientReasons.inconsistent));
        }
      case 'degraded':
        state = ShieldUiState.degraded;
      case 'inactive':
        state = ShieldUiState.inactive;
      case 'validation_failed':
        state = ShieldUiState.validationFailed;
      default:
        state = ShieldUiState.validationFailed;
        reasons.insert(0, ShieldReason.parse(ShieldClientReasons.unknownState));
    }
    final listeners = <({int port, bool listening, bool guarded})>[
      if (m['listeners'] is List)
        for (final l in m['listeners'] as List)
          if (l is Map && _int(l['port']) != null)
            (port: _int(l['port'])!, listening: l['listening'] == true, guarded: l['guarded'] == true),
    ];
    final ex = m['exclusions'];
    final apps = <({String package, String state})>[
      if (ex is Map && ex['apps'] is List)
        for (final a in ex['apps'] as List)
          if (a is Map && a['package'] is String) (package: a['package'] as String, state: '${a['state']}'),
    ];
    int? counter(String k) {
      final v = _int(m[k]);
      return (v == null || v < 0) ? null : v;
    }

    return ShieldStatusView(
      state: state,
      reasons: reasons,
      tunnelUp: m['tunnelUp'] == true,
      engineHook: m['engineHook'] == true,
      profileId: m['profile'] as String?,
      dnsBlocked: counter('dnsBlocked'),
      flowBlocked: counter('flowBlocked'),
      flowsKilled: counter('flowsKilled'),
      snapshotRejected: counter('snapshotRejected'),
      appBlockingSupported: m['appBlockingSupported'] != false,
      listeners: listeners,
      exclusionMode: ex is Map ? ex['mode'] as String? : null,
      excludedApps: apps,
      raw: m,
    );
  }

  static const unsupported = ShieldStatusView(
    state: ShieldUiState.inactive,
    reasons: [
      ShieldReason(ShieldClientReasons.unsupportedPlatform, ShieldClientReasons.unsupportedPlatform, null),
    ],
  );
}

/// Content categories, in the native enum's order (ShieldCategories.kt).
abstract final class ShieldCategoryKeys {
  static const mandatory = ['malware', 'phishing'];
  static const blocking = [
    'adult',
    'gambling',
    'dating',
    'social',
    'games',
    'chat',
    'violence',
    'drugs',
    'weapons',
    'bypass',
    'piracy',
  ];

  /// positive list (never blocks; counts as «allowed» like the allowlist)
  static const allowList = ['kids_safe'];
  static const all = [...mandatory, ...blocking, ...allowList];
}

/// Age presets (AgePreset.kt) — product presets, not official ratings.
abstract final class ShieldPresets {
  static const keys = ['toddler', 'child', 'teen', 'older_teen', 'custom'];
}

class StrictView {
  const StrictView({
    this.enabled = false,
    this.blockDot = true,
    this.blockQuic = true,
    this.blockAltDns = true,
    this.blockDirectIp = false,
  });

  factory StrictView.fromMap(Object? m) {
    if (m is! Map) return const StrictView();
    return StrictView(
      enabled: m['enabled'] == true,
      blockDot: m['blockDot'] != false,
      blockQuic: m['blockQuic'] != false,
      blockAltDns: m['blockAltDns'] != false,
      blockDirectIp: m['blockDirectIp'] == true,
    );
  }

  final bool enabled;
  final bool blockDot;
  final bool blockQuic;
  final bool blockAltDns;
  final bool blockDirectIp;

  Map<String, Object?> toMap() => {
        'enabled': enabled,
        'blockDot': blockDot,
        'blockQuic': blockQuic,
        'blockAltDns': blockAltDns,
        'blockDirectIp': blockDirectIp,
      };

  StrictView copyWith({bool? enabled, bool? blockDot, bool? blockQuic, bool? blockAltDns, bool? blockDirectIp}) =>
      StrictView(
        enabled: enabled ?? this.enabled,
        blockDot: blockDot ?? this.blockDot,
        blockQuic: blockQuic ?? this.blockQuic,
        blockAltDns: blockAltDns ?? this.blockAltDns,
        blockDirectIp: blockDirectIp ?? this.blockDirectIp,
      );
}

class ShieldProfileView {
  const ShieldProfileView({
    required this.id,
    required this.name,
    required this.preset,
    required this.categories,
    required this.allowCategories,
    required this.unknownPolicy,
    required this.strict,
  });

  static ShieldProfileView? fromMap(Object? m) {
    if (m is! Map || m['id'] is! String) return null;
    List<String> strs(Object? v) => [
          if (v is List)
            for (final x in v)
              if (x is String) x,
        ];
    return ShieldProfileView(
      id: m['id'] as String,
      name: (m['name'] as String?) ?? '',
      preset: (m['preset'] as String?) ?? 'custom',
      categories: strs(m['categories']).toSet(),
      allowCategories: strs(m['allowCategories']).toSet(),
      unknownPolicy: (m['unknownPolicy'] as String?) == 'block' ? 'block' : 'allow',
      strict: StrictView.fromMap(m['strict']),
    );
  }

  final String id;
  final String name;
  final String preset;
  final Set<String> categories;
  final Set<String> allowCategories;

  /// 'allow' | 'block' (level 6)
  final String unknownPolicy;
  final StrictView strict;

  /// Whether [category] is on for this profile (mandatory ones always are).
  bool categoryOn(String category) {
    if (ShieldCategoryKeys.mandatory.contains(category)) return true;
    if (ShieldCategoryKeys.allowList.contains(category)) return allowCategories.contains(category);
    return categories.contains(category);
  }
}

class ShieldRuleView {
  const ShieldRuleView({required this.id, required this.kind, required this.value, required this.action, this.note});

  static ShieldRuleView? fromMap(Object? m) {
    if (m is! Map || m['id'] is! String || m['value'] is! String) return null;
    return ShieldRuleView(
      id: m['id'] as String,
      kind: (m['kind'] as String?) ?? 'exact',
      value: m['value'] as String,
      action: (m['action'] as String?) == 'allow' ? 'allow' : 'block',
      note: m['note'] as String?,
    );
  }

  final String id;

  /// exact | root | wildcard | cidr
  final String kind;
  final String value;

  /// block (level 2, locked blocklist) | allow (level 5)
  final String action;
  final String? note;
}

/// One aggregated event row (ShieldAdmin.aggregate) — never a URL.
class ShieldEventView {
  const ShieldEventView({
    required this.kind,
    required this.level,
    required this.count,
    this.category,
    this.app,
    this.domain,
    this.first,
    this.last,
  });

  static ShieldEventView? fromMap(Object? m) {
    if (m is! Map || m['kind'] is! String) return null;
    final c = _int(m['count']);
    if (c == null || c < 0) return null;
    return ShieldEventView(
      kind: m['kind'] as String,
      level: _int(m['level']) ?? 0,
      count: c,
      category: m['category'] as String?,
      app: m['app'] as String?,
      domain: m['domain'] as String?,
      first: _int(m['first']),
      last: _int(m['last']),
    );
  }

  /// flow_block | dns_block | flow_killed | pin_fail | config_change |
  /// vpn_revoked | snapshot_rejected
  final String kind;
  final int level;
  final int count;
  final String? category;
  final String? app;
  final String? domain;
  final int? first;
  final int? last;
}

/// The parent lock's credential kind (ParentPin.CredentialKind).
enum ShieldLockKind {
  /// the 3x3 pattern lock — every new setup
  pattern,

  /// a numeric PIN set before the pattern lock existed (kept working until
  /// the parent switches; the UI offers the switch)
  pin,
}

class PinStateView {
  const PinStateView({
    required this.set,
    this.kind = ShieldLockKind.pattern,
    this.biometric = false,
    this.lockedUntil = 0,
    this.recoveryAvailable = false,
    this.biometricAvailability = 'unavailable',
    this.biometricInvalidated = false,
  });

  static PinStateView? fromMap(Object? m) {
    if (m is! Map || m['ok'] != true) return null;
    return PinStateView(
      set: m['set'] == true,
      // a set lock without a kind is a pre-pattern (v1) answer: a PIN
      kind: m['kind'] == 'pattern' || (m['set'] != true) ? ShieldLockKind.pattern : ShieldLockKind.pin,
      biometric: m['biometric'] == true,
      lockedUntil: _int(m['lockedUntil']) ?? 0,
      recoveryAvailable: m['recoveryAvailable'] == true,
      biometricAvailability: m['biometricAvailability'] as String? ?? 'unavailable',
      biometricInvalidated: m['biometricInvalidated'] == true,
    );
  }

  final bool set;
  final ShieldLockKind kind;

  /// biometric unlock is enrolled (prompt-bound Keystore key)
  final bool biometric;
  final int lockedUntil;
  final bool recoveryAvailable;

  /// ok | unsupported-os | no-hardware | none-enrolled | unavailable
  final String biometricAvailability;

  /// a new fingerprint / face was enrolled, so biometric unlock was switched off
  final bool biometricInvalidated;

  bool get isPattern => kind == ShieldLockKind.pattern;
  bool get biometricOffered => biometricAvailability == 'ok';
}
