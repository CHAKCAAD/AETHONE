/// docs/shadow-mode.md §17 — network identity quality and the trust gate
/// for Shadow evidence in Auto.
///
/// Pure Dart (no platform calls, no clock of its own): the Windows reader
/// (desktop_shared/win_netid.cpp) reports opaque, salted FACTS about the
/// physical uplink; [NetworkIdentityPolicy] turns one read into a tier and
/// [NetworkIdentityTracker] adds what one read cannot know — continuity
/// (carrying a strong id across a missing neighbour-cache entry), flapping
/// and settling. [NetworkTrust] is the single gate `ShadowHub.autoEvidence`
/// consults, so every Auto consumer (IAPE walk, AHRE preflight/bootstrap,
/// the SessionSupervisor's FailoverEvidenceSource) obeys it.
///
/// Ground rule: better Auto lacks a capability than decides on another
/// network's evidence. Every doubtful case lands on weak/unknown.
library;

import 'dart:math' as math;

/// The quality of a network identity.
///  * [strong] — one physical network, stable and distinguishing: may feed
///    Shadow evidence into Auto (when also settled) and per-network memory.
///  * [weak] — probably one network, but a merge with another one or an
///    unstable id cannot be excluded: separates histories, feeds nothing.
///  * [none] — no identity (offline, unreadable, only our own TUN).
enum NetIdQuality { strong, weak, none }

/// Build-time kill switch (docs §17.7). Off: Windows keys still separate
/// histories, but none passes the Auto gate.
abstract final class NetIdFlags {
  static const bool winAuto =
      bool.fromEnvironment('AETHONE_WIN_NETID_AUTO', defaultValue: true);
}

/// Reason codes (privacy-safe: no value, only which rule decided).
abstract final class NetIdReason {
  static const strong = 'strong';
  static const carried = 'carriedMac';
  static const noUplink = 'noUplink';
  static const ownTunOnly = 'ownTunOnly';
  static const readFailed = 'readFailed';
  static const noMac = 'noGatewayMac';
  static const noNlm = 'noNlmProfile';
  static const virtualUplink = 'virtualUplink';
  static const tie = 'uplinkTie';
  static const foreignTunnel = 'foreignTunnel';
  static const notPhysicalTransport = 'notWifiOrEthernet';
  static const unsettled = 'unsettled';
  static const flapping = 'flapping';
  static const killSwitch = 'killSwitch';
}

final RegExp _hex16 = RegExp(r'^[0-9a-f]{16}$');
String? _h(Object? v) => v is String && _hex16.hasMatch(v) ? v : null;

/// One Windows read, as the native side reports it. Every identifying value
/// is already a salted hash (16 hex); nothing raw ever reaches Dart.
class WinNetRead {
  const WinNetRead({
    this.transport = 'unknown',
    this.ipv4 = false,
    this.ipv6 = false,
    this.metered = false,
    this.kind = 'none',
    this.hardware = false,
    this.tie = false,
    this.foreignTunnel = false,
    this.uplinks = 0,
    this.nlm,
    this.nlmDomain = false,
    this.gw,
    this.gwIp,
    this.ifc,
    this.idFull,
    this.epoch,
    this.quietMs,
    this.err,
  });

  /// 'wifi' | 'ethernet' | 'cellular' | 'other' | 'unknown'.
  final String transport;
  final bool ipv4;
  final bool ipv6;
  final bool metered;

  /// 'physical' | 'virtual' | 'tunnel' | 'none' — the selected uplink.
  final String kind;
  final bool hardware;
  final bool tie;
  final bool foreignTunnel;
  final int uplinks;
  final String? nlm;
  final bool nlmDomain;
  final String? gw;
  final String? gwIp;
  final String? ifc;

  /// H(salt ‖ transport ‖ NLM GUID ‖ gateway MAC) — present only when both.
  final String? idFull;

  /// Native change counter (route /0 + interface events, own TUN excluded).
  final int? epoch;

  /// ms since the last such event (null: never seen one / unknown).
  final int? quietMs;
  final String? err;

  static const WinNetRead failed = WinNetRead(err: 'read');

  /// Whether [m] is a Windows identity read (and not the Android shape).
  static bool isWindowsShape(Map<Object?, Object?>? m) =>
      m != null && m['platform'] == 'windows';

  static WinNetRead fromPlatform(Map<Object?, Object?> m) {
    final t = m['transport'];
    final k = m['kind'];
    int? i(Object? v) => v is int ? v : null;
    return WinNetRead(
      transport: t is String && const {
        'wifi',
        'ethernet',
        'cellular',
        'other',
        'unknown',
      }.contains(t)
          ? t
          : 'unknown',
      ipv4: m['ipv4'] == true,
      ipv6: m['ipv6'] == true,
      metered: m['metered'] == true,
      kind: k is String && const {'physical', 'virtual', 'tunnel', 'none'}
              .contains(k)
          ? k
          : 'none',
      hardware: m['hardware'] == true,
      tie: m['tie'] == true,
      foreignTunnel: m['foreignTunnel'] == true,
      uplinks: i(m['uplinks']) ?? 0,
      nlm: _h(m['nlm']),
      nlmDomain: m['nlmDomain'] == true,
      gw: _h(m['gw']),
      gwIp: _h(m['gwIp']),
      ifc: _h(m['ifc']),
      idFull: _h(m['idFull']),
      epoch: i(m['epoch']),
      quietMs: i(m['quietMs']),
      err: m['err'] is String ? m['err'] as String : null,
    );
  }
}

/// The verdict for one read (before continuity/settling).
class NetIdVerdict {
  const NetIdVerdict(this.quality, this.id, this.reason);
  final NetIdQuality quality;

  /// strong: the composite id; weak: a component id; none: null.
  final String? id;
  final String reason;
}

abstract final class NetworkIdentityPolicy {
  /// One read → tier. Pure; the order of the checks is the order of
  /// severity (the first failing rule names the reason).
  static NetIdVerdict classify(WinNetRead r) {
    if (r.err != null && r.kind == 'none') {
      return const NetIdVerdict(NetIdQuality.none, null, NetIdReason.readFailed);
    }
    if (r.kind == 'none' || r.uplinks <= 0 || r.ifc == null) {
      return const NetIdVerdict(NetIdQuality.none, null, NetIdReason.noUplink);
    }
    // A weak id needs SOME network-specific material: the NLM profile or the
    // gateway MAC. The interface hash alone names an adapter, not a network.
    final weakId = r.nlm ?? r.gw;
    NetIdVerdict weak(String why) => weakId == null
        ? NetIdVerdict(NetIdQuality.none, null, why)
        : NetIdVerdict(NetIdQuality.weak, weakId, why);
    if (r.foreignTunnel) return weak(NetIdReason.foreignTunnel);
    if (r.kind != 'physical' || !r.hardware) {
      return weak(NetIdReason.virtualUplink);
    }
    if (r.transport != 'wifi' && r.transport != 'ethernet') {
      return weak(NetIdReason.notPhysicalTransport);
    }
    if (r.tie) return weak(NetIdReason.tie);
    if (r.nlm == null) return weak(NetIdReason.noNlm);
    if (r.gw == null || r.idFull == null) return weak(NetIdReason.noMac);
    return NetIdVerdict(NetIdQuality.strong, r.idFull, NetIdReason.strong);
  }
}

/// The tracked identity the rest of the app sees.
class NetIdState {
  const NetIdState({
    required this.quality,
    required this.id,
    required this.reason,
    required this.settled,
    this.epoch,
  });

  static const NetIdState unknown = NetIdState(
    quality: NetIdQuality.none,
    id: null,
    reason: NetIdReason.noUplink,
    settled: false,
  );

  final NetIdQuality quality;
  final String? id;
  final String reason;

  /// strong ∧ quiet ≥ [NetworkIdentityTracker.quiet] ∧ not flapping.
  final bool settled;
  final int? epoch;

  /// The store key fragment: strong `n:`, weak `w:`, none → null (class).
  String? get keyPrefix => switch (quality) {
        NetIdQuality.strong => 'n:',
        NetIdQuality.weak => 'w:',
        NetIdQuality.none => null,
      };
}

/// Continuity + debounce over successive reads (one per app process; the
/// tracked state is intentionally NOT persisted: it describes this
/// process's view of the uplink, and a restart re-derives it from the
/// first read — ids themselves are stable because the salt persists).
class NetworkIdentityTracker {
  NetworkIdentityTracker({
    this.quiet = const Duration(seconds: 5),
    this.carryFor = const Duration(minutes: 30),
    this.flapWindow = const Duration(minutes: 2),
    this.flapChanges = 3,
  });

  /// A strong id is settled only this long after the last route/interface
  /// event the native side saw.
  final Duration quiet;

  /// How long a strong id may be carried over a missing gateway MAC.
  final Duration carryFor;
  final Duration flapWindow;
  final int flapChanges;

  ({String id, String nlm, String gwIp, String ifc, int atMs})? _lastStrong;
  String? _lastKeyId;
  final List<int> _changes = [];
  int? _lastEpoch;
  NetIdState _state = NetIdState.unknown;

  NetIdState get state => _state;

  /// Feeds one read taken at [nowMs] (a monotone clock).
  NetIdState observe(WinNetRead r, int nowMs) {
    var v = NetworkIdentityPolicy.classify(r);
    // Continuity: right after wake the gateway may be missing from the
    // neighbour cache. Same NLA profile + same gateway IP + same interface
    // as the last strong read (and recent) = Windows itself says this is
    // that network; keep its id instead of splitting.
    final ls = _lastStrong;
    if (v.quality == NetIdQuality.weak &&
        v.reason == NetIdReason.noMac &&
        ls != null &&
        r.nlm == ls.nlm &&
        r.gwIp != null &&
        r.gwIp == ls.gwIp &&
        r.ifc == ls.ifc &&
        nowMs - ls.atMs >= 0 &&
        nowMs - ls.atMs <= carryFor.inMilliseconds) {
      v = NetIdVerdict(NetIdQuality.strong, ls.id, NetIdReason.carried);
    }
    if (v.quality == NetIdQuality.strong && v.reason == NetIdReason.strong) {
      _lastStrong = (
        id: v.id!,
        nlm: r.nlm!,
        gwIp: r.gwIp ?? '',
        ifc: r.ifc!,
        atMs: nowMs,
      );
    }
    // (a carry refreshes nothing: the window counts from the last REAL
    // strong read.)

    final keyId = v.quality == NetIdQuality.none
        ? null
        : '${v.quality.name}:${v.id}';
    if (_lastKeyId != null && keyId != _lastKeyId) {
      _changes.add(nowMs);
    }
    _lastKeyId = keyId;
    _changes.removeWhere((t) => nowMs - t > flapWindow.inMilliseconds || nowMs < t);
    final flapping = _changes.length >= flapChanges;

    final quietOk = r.quietMs == null || r.quietMs! >= quiet.inMilliseconds;
    final settled =
        v.quality == NetIdQuality.strong && quietOk && !flapping;
    final reason = v.quality != NetIdQuality.strong
        ? v.reason
        : flapping
            ? NetIdReason.flapping
            : !quietOk
                ? NetIdReason.unsettled
                : v.reason;
    _lastEpoch = r.epoch ?? _lastEpoch;
    return _state = NetIdState(
      quality: v.quality,
      id: v.id,
      reason: reason,
      settled: settled,
      epoch: _lastEpoch,
    );
  }

  void reset() {
    _lastStrong = null;
    _lastKeyId = null;
    _changes.clear();
    _lastEpoch = null;
    _state = NetIdState.unknown;
  }
}

/// The gate between network keys and Shadow evidence in Auto.
///
/// Keys from a platform with an identity tracker (Windows) pass only when
/// they are the CURRENT key, strong, settled and the kill switch is on.
/// Keys from the legacy reader (Android) pass when they are a concrete
/// network id (`n:`) — the Android behaviour of §16, minus class keys.
class NetworkTrust {
  /// A private gate (tests); the app uses [instance].
  NetworkTrust();
  static final NetworkTrust instance = NetworkTrust();

  /// The last tracked decision (Windows), or null (no tracker: Android /
  /// tests / platforms without a reader).
  ({String key, NetIdState state})? _tracked;

  /// Overridable in tests (the build flag is compile-time).
  bool? debugWinAutoFlag;
  bool get _winAuto => debugWinAutoFlag ?? NetIdFlags.winAuto;

  void record(String key, NetIdState state) =>
      _tracked = (key: key, state: state);

  /// Forget the tracked state (tests; a salt rotation).
  void reset() {
    _tracked = null;
    debugWinAutoFlag = null;
  }

  /// The last tracked state (self-test / diagnostics: tier + reason only).
  NetIdState? get tracked => _tracked?.state;

  /// Whether a concrete-network key names ONE network at all (memory
  /// filing, Shadow evidence). Class keys and weak keys never do.
  static bool identifiable(String key) =>
      key.startsWith('n:') && key.length > 2;

  /// Whether Shadow evidence filed under [key] may reach Auto now.
  bool permitsAutoFeed(String key) {
    if (!identifiable(key)) return false;
    final t = _tracked;
    if (t == null) return true; // legacy reader (Android): §16 behaviour
    if (!_winAuto) return false;
    return t.key == key &&
        t.state.quality == NetIdQuality.strong &&
        t.state.settled;
  }
}

/// A per-install random salt (hex). Generated once, kept by the caller's
/// store, rotatable (rotation = every old id becomes unmatchable).
abstract final class NetIdSalt {
  static String generate([math.Random? rnd]) {
    final r = rnd ?? math.Random.secure();
    final b = StringBuffer();
    for (var i = 0; i < 16; i++) {
      b.write(r.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return b.toString();
  }

  static bool valid(String? s) =>
      s != null && RegExp(r'^[0-9a-f]{32}$').hasMatch(s);
}
