/// IAPE phase 2 — lightweight local diagnostics (docs/iape.md §10).
///
/// A bounded ring buffer of connect sessions: network CLASS (never the
/// network id, SSID, IP or any traffic), the ranked plan with scores and
/// confidence, the choice reason, timing milestones, every attempt's
/// outcome and the Lantern lifecycle phase it reached. It doubles as the
/// owner's on-device benchmark: [summary] computes P50/P95 decision and
/// full-connection times plus first-attempt and overall success rates
/// from REAL recorded sessions only. Pure Dart, in memory, no timers.
library;

import 'dart:math' as math;

/// Lantern lifecycle, strictly ordered. Only [trafficVerified] (the
/// end-to-end probe through the tunnel passed) counts as success — in
/// IAPE learning and in the "connected" status.
enum LanternPhase { none, sidecarStarted, coreReady, tunnelEstablished, trafficVerified }

/// Timing milestones of one Auto/manual connect.
enum IapeMilestone {
  autoRequested,
  selectionDone,
  coreStarted,
  tunnelEstablished,
  trafficVerified,
  usable,
}

class IapeAttemptRecord {
  IapeAttemptRecord(this.candidate, this.startMs);
  final String candidate;
  final int startMs;
  int? endMs;
  bool? ok;
  String? failCode;
  LanternPhase lanternPhase = LanternPhase.none;

  Map<String, Object?> toJson(int t0) => {
        'candidate': candidate,
        'startMs': startMs - t0,
        if (endMs != null) 'durationMs': endMs! - startMs,
        'ok': ok,
        if (failCode != null) 'fail': failCode,
        if (lanternPhase != LanternPhase.none) 'lanternPhase': lanternPhase.name,
      };
}

class IapeSessionRecord {
  IapeSessionRecord({
    required this.startMs,
    required this.auto,
    required this.networkClass,
  });
  final int startMs;
  final bool auto;

  /// e.g. `wifi/dual` — the class bucket, never the network's own id.
  String networkClass;
  String? reason;
  final List<String> ranking = [];
  final Map<IapeMilestone, int> milestones = {};
  final List<IapeAttemptRecord> attempts = [];
  final List<String> events = []; // health / failover / breaker notes
  bool? success;

  /// Security Phase 1.2 × IAPE — why the session ended when it was neither
  /// a success nor a protocol failure: 'revoked' (Android took the VPN
  /// away — another VPN, Settings). Such a session keeps [success] null, so
  /// the benchmark never counts it as a failure.
  String? endedBy;

  /// Phase 1.2 × IAPE finalization (decision 3) — the revocation itself:
  /// why ('revoked' = onRevoke / native gate, 'establish-failed' = no longer
  /// the prepared owner), when, and the VPN ownership state it left.
  String? revokeReason;
  int? revokedAtMs;

  /// What the revoked session really measured (diagnostics only — never
  /// read by IAPE learning, ranking, breaker or scorecard).
  IapeRevokedSession? revokedSession;

  /// Decision 3 (2026-12-15) — a VPN consent GRANT reached AETHONE after
  /// this session's revoke had already made its intent terminal (the user
  /// tapped OK on a dialog that raced its dismissal). Android may have
  /// moved VPN ownership to AETHONE at that tap (the other VPN loses its
  /// tunnel) while AETHONE creates no tunnel and never retakes anything.
  /// Diagnostics only; real OS behaviour is unverified on a device.
  bool lateGrantAfterRevoke = false;

  int? at(IapeMilestone m) {
    final v = milestones[m];
    return v == null ? null : v - startMs;
  }

  Map<String, Object?> toJson() => {
        'auto': auto,
        'network': networkClass,
        if (reason != null) 'reason': reason,
        'ranking': ranking,
        'milestonesMs': {
          for (final e in milestones.entries) e.key.name: e.value - startMs,
        },
        'attempts': [for (final a in attempts) a.toJson(startMs)],
        if (events.isNotEmpty) 'events': events,
        'success': success,
        if (endedBy != null) 'endedBy': endedBy,
        if (revokeReason != null) 'revokeReason': revokeReason,
        if (revokedAtMs != null) 'revokedAtMs': revokedAtMs! - startMs,
        if (revokedSession != null) 'revokedSession': revokedSession!.toJson(),
        if (lateGrantAfterRevoke) 'lateGrantAfterRevoke': true,
      };
}

/// Phase 1.2 × IAPE finalization (decision 3) — the measurements of a
/// connected session that ended by a VPN revocation. Kept for
/// troubleshooting only: the learning store never sees them.
class IapeRevokedSession {
  const IapeRevokedSession({
    required this.candidate,
    required this.connectedMs,
    required this.drops,
    this.avgPingMs,
    this.peakDownKbps,
    this.peakUpKbps,
    this.recoveryMs,
    this.tunnel = true,
    this.ownership = 'lost',
  });
  final String candidate;
  final int connectedMs;
  final int drops;
  final double? avgPingMs;
  final double? peakDownKbps, peakUpKbps;
  final int? recoveryMs;
  final bool tunnel;

  /// The VPN ownership the revocation left: 'lost' (another app / the
  /// system holds the VPN; AETHONE holds nothing — no session, no hold).
  final String ownership;

  Map<String, Object?> toJson() => {
        'candidate': candidate,
        'connectedMs': connectedMs,
        'drops': drops,
        if (avgPingMs != null) 'avgPingMs': avgPingMs!.round(),
        if (peakDownKbps != null) 'peakDownKbps': peakDownKbps!.round(),
        if (peakUpKbps != null) 'peakUpKbps': peakUpKbps!.round(),
        if (recoveryMs != null) 'recoveryMs': recoveryMs,
        'tunnel': tunnel,
        'ownership': ownership,
      };
}

class IapeDiagnostics {
  IapeDiagnostics({this.capacity = 50, int Function()? clockMs})
      : _now = clockMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int capacity;
  final int Function() _now;
  final List<IapeSessionRecord> _ring = [];

  List<IapeSessionRecord> get sessions => List.unmodifiable(_ring);
  IapeSessionRecord? get current => _ring.isEmpty ? null : _ring.last;

  IapeSessionRecord begin({required bool auto, required String networkClass}) {
    final s = IapeSessionRecord(
      startMs: _now(),
      auto: auto,
      networkClass: _safeClass(networkClass),
    )..milestones[IapeMilestone.autoRequested] = _now();
    _ring.add(s);
    while (_ring.length > capacity) {
      _ring.removeAt(0);
    }
    return s;
  }

  void setNetworkClass(String c) => current?.networkClass = _safeClass(c);

  void mark(IapeMilestone m) {
    final s = current;
    if (s != null) s.milestones.putIfAbsent(m, _now);
  }

  void plan(String reason, List<String> ranking) {
    final s = current;
    if (s == null) return;
    s
      ..reason = reason
      ..ranking.clear()
      ..ranking.addAll(ranking.take(12));
    mark(IapeMilestone.selectionDone);
  }

  IapeAttemptRecord? attemptStart(String candidate) {
    final s = current;
    if (s == null) return null;
    final a = IapeAttemptRecord(candidate, _now());
    s.attempts.add(a);
    if (s.attempts.length > 16) s.attempts.removeAt(0);
    return a;
  }

  /// Advances the live attempt's Lantern phase; never moves backwards.
  void lantern(LanternPhase p) {
    final s = current;
    if (s == null || s.attempts.isEmpty) return;
    final a = s.attempts.last;
    if (p.index > a.lanternPhase.index) a.lanternPhase = p;
  }

  void attemptEnd({required bool ok, String? failCode}) {
    final s = current;
    if (s == null || s.attempts.isEmpty) return;
    final a = s.attempts.last;
    if (a.endMs != null) return;
    a
      ..endMs = _now()
      ..ok = ok
      ..failCode = failCode;
    if (ok) {
      mark(IapeMilestone.trafficVerified);
      mark(IapeMilestone.usable);
    }
  }

  void finish({required bool success}) {
    final s = current;
    if (s == null || s.endedBy != null) return; // a revoked session stays apart
    s.success ??= success;
  }

  /// Security Phase 1.2 × IAPE — Android revoked the VPN (another VPN was
  /// chosen / the user disconnected in Settings): the open attempt ends as
  /// 'revoked' — not a protocol failure — and the session is set apart
  /// ([IapeSessionRecord.endedBy] = 'revoked', with the reason and time).
  /// A connect that had already succeeded keeps its success for the
  /// benchmark's connect-time numbers (the revoke came later, while
  /// connected); the session itself still ends 'revoked'.
  void revoked(String reason, {IapeSessionRecord? record}) {
    final s = record ?? current;
    if (s == null) return;
    if (s.endedBy == 'revoked') return; // once per session
    if (s.attempts.isNotEmpty && s.attempts.last.endMs == null) {
      s.attempts.last
        ..endMs = _now()
        ..ok = false
        ..failCode = 'revoked';
    }
    s
      ..endedBy = 'revoked'
      ..revokeReason = reason
      ..revokedAtMs = _now();
    _event(s, 'vpn revoked ($reason) — terminal, not learned');
  }

  /// Decision 3 — the measurements of a connected session that ended by a
  /// revocation, kept on its record (or a new one when the session had
  /// none, e.g. a manual pick) for troubleshooting. Never learned.
  IapeSessionRecord revokedSession(
    IapeRevokedSession m, {
    IapeSessionRecord? record,
    required bool auto,
    required String networkClass,
    String reason = 'revoked',
  }) {
    final s = record ?? begin(auto: auto, networkClass: networkClass);
    revoked(reason, record: s);
    s.revokedSession = m;
    return s;
  }

  /// Sessions that ended by a revocation before their connect completed
  /// (kept out of [summary]).
  int get revocations =>
      _ring.where((s) => s.endedBy == 'revoked' && s.success == null).length;

  /// Sessions revoked AFTER their connect succeeded: the connect stays in
  /// [summary]; the session's own measurements are diagnostics only.
  int get revokedAfterConnect =>
      _ring.where((s) => s.endedBy == 'revoked' && s.success == true).length;

  /// Decision 3 — records (once) that a consent grant arrived after the
  /// current session was revoked: "VPN ownership may have moved to
  /// AETHONE; no tunnel was created and nothing was retaken". No-op when
  /// the current session did not end by a revocation.
  void lateGrantAfterRevoke() {
    final s = current;
    if (s == null || s.endedBy != 'revoked' || s.lateGrantAfterRevoke) return;
    s.lateGrantAfterRevoke = true;
    _event(s, 'late consent grant after revoke: ownership may have moved; '
        'no tunnel, no retake');
  }

  void event(String note) {
    final s = current;
    if (s == null) return;
    _event(s, note);
  }

  void _event(IapeSessionRecord s, String note) {
    s.events.add(note.length > 80 ? note.substring(0, 80) : note);
    if (s.events.length > 20) s.events.removeAt(0);
  }

  void clear() => _ring.clear();

  static String _safeClass(String c) =>
      RegExp(r'^[a-z0-9/_-]{1,24}$').hasMatch(c) ? c : 'unknown';

  /// Benchmark numbers from the finished sessions only.
  IapeBenchmark summary() {
    final done = _ring.where((s) => s.success != null).toList();
    final decision = <int>[];
    final full = <int>[];
    var first = 0, okAll = 0;
    for (final s in done) {
      final d = s.at(IapeMilestone.selectionDone);
      if (d != null) decision.add(d);
      if (s.success == true) {
        okAll++;
        final u = s.at(IapeMilestone.usable);
        if (u != null) full.add(u);
        if (s.attempts.isNotEmpty && s.attempts.first.ok == true) first++;
      }
    }
    return IapeBenchmark(
      sessions: done.length,
      decisionP50: percentile(decision, 50),
      decisionP95: percentile(decision, 95),
      connectP50: percentile(full, 50),
      connectP95: percentile(full, 95),
      firstAttemptRate: done.isEmpty ? null : first / done.length,
      successRate: done.isEmpty ? null : okAll / done.length,
    );
  }

  /// Nearest-rank percentile; null for no data (never a made-up number).
  static int? percentile(List<int> xs, int p) {
    if (xs.isEmpty) return null;
    final s = [...xs]..sort();
    final rank = (p / 100 * s.length).ceil().clamp(1, s.length);
    return s[rank - 1];
  }

  /// Exportable plain-text report (no PII by construction).
  String report() {
    final b = summary();
    String ms(int? v) => v == null ? 'n/a' : '$v ms';
    String pct(double? v) => v == null ? 'n/a' : '${(v * 100).round()}%';
    final out = StringBuffer()
      ..writeln('AETHONE IAPE diagnostics')
      ..writeln('sessions: ${b.sessions}')
      ..writeln('decision P50/P95: ${ms(b.decisionP50)} / ${ms(b.decisionP95)}')
      ..writeln('connect  P50/P95: ${ms(b.connectP50)} / ${ms(b.connectP95)}')
      ..writeln('first-attempt success: ${pct(b.firstAttemptRate)}')
      ..writeln('overall success: ${pct(b.successRate)}')
      ..writeln('ended by VPN revocation (not counted): $revocations')
      ..writeln('revoked after connecting (session not learned): '
          '$revokedAfterConnect');
    for (final s in _ring.skip(math.max(0, _ring.length - 20))) {
      out.writeln(s.toJson());
    }
    return out.toString();
  }
}

class IapeBenchmark {
  const IapeBenchmark({
    required this.sessions,
    this.decisionP50,
    this.decisionP95,
    this.connectP50,
    this.connectP95,
    this.firstAttemptRate,
    this.successRate,
  });
  final int sessions;
  final int? decisionP50, decisionP95, connectP50, connectP95;
  final double? firstAttemptRate, successRate;
}
