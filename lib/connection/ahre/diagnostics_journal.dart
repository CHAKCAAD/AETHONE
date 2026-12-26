/// AHRE — Diagnostics Journal (M2): a bounded, redacted, structured log.
///
/// Every entry is built from enums, opaque route keys, coarse network
/// classes and integers. There is no free-text field anywhere, so a host,
/// address, SSID, server, app name or error message cannot reach the
/// journal by construction. Keys and classes are re-validated on the way
/// in; anything that does not match its pattern is replaced by '?'.
///
/// In-memory ring buffer; nothing is persisted unless the user exports it.
library;

import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import 'ahre_build_config.dart';
import 'route_model.dart';

enum JournalKind {
  walkStart,
  attempt,
  attemptFailed,
  connected,
  walkExhausted,
  walkDeadline,
  breakerOpen,
  policyExcluded,
  recoveryStart,
  recoveryDone,
  failedClosed,
  userStop,
  walkNetworkDown,

  /// M8: a preflight probe finished (code = ProbeVerdict, ms = duration).
  preflightTcp,
  preflightQuic,

  /// M8: the walk ran without a preflight (code = PreflightSkip).
  preflightSkipped,
}

class JournalEntry {
  JournalEntry._(
    this.atMs,
    this.kind,
    this.route,
    this.stage,
    this.ms,
    this.netClass,
    this.code,
  );

  final int atMs;
  final JournalKind kind;

  /// A route key that parses as a [RouteCandidate], else '?'.
  final String? route;
  final RouteStage? stage;
  final int? ms;

  /// Coarse class only (`c:wifi:dual`), never a network id.
  final String? netClass;

  /// The NAME of an enum value (an [ExclusionReason], a failure kind):
  /// the parameter is typed [Enum], so no free text can be passed.
  final String? code;

  Map<String, dynamic> toJson() => {
    't': atMs,
    'k': kind.name,
    if (route != null) 'r': route,
    if (stage != null) 's': stage!.name,
    if (ms != null) 'ms': ms,
    if (netClass != null) 'n': netClass,
    if (code != null) 'c': code,
  };
}

class DiagnosticsJournal {
  DiagnosticsJournal({this.capacity = 256});

  final int capacity;
  final Queue<JournalEntry> _q = Queue();

  static final RegExp _classRe = RegExp(r'^c:[a-z]{2,12}:(v4|v6|dual)$');

  static String? _clean(String? v, RegExp re) =>
      v == null ? null : (re.hasMatch(v) ? v : '?');

  void add(
    JournalKind kind, {
    required int atMs,
    String? route,
    RouteStage? stage,
    int? ms,
    String? netClass,
    Enum? code,
  }) {
    _q.addLast(
      JournalEntry._(
        atMs,
        kind,
        route == null
            ? null
            : (RouteCandidate.fromKey(route, null) != null ? route : '?'),
        stage,
        ms?.clamp(0, 3600000),
        _clean(netClass, _classRe),
        code?.name,
      ),
    );
    // Build B only (compile-time false in release and in every build
    // without AHRE_TEST_BUILD): mirror the already-redacted entry to logcat
    // (tag «flutter») — the journal has no UI, so device acceptance could
    // not observe it otherwise.
    if (AhreBuildConfig.testBuild) {
      debugPrint('ahre-journal: ${jsonEncode(_q.last.toJson())}');
    }
    while (_q.length > capacity) {
      _q.removeFirst();
    }
  }

  List<JournalEntry> get entries => List.unmodifiable(_q);
  int get length => _q.length;
  void clear() => _q.clear();

  String export() => jsonEncode({
    'v': 1,
    'e': [for (final e in _q) e.toJson()],
  });
}
