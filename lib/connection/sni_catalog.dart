/// SNI Manager 2.0 — the data side of the MASQUE server-name list.
///
/// Three independent concepts (never merged in one model):
///
///  * AVAILABLE — every name the user can pick: the app's recommended
///    presets ([kMasqueSniPresets], the core default
///    [kCoreDefaultMasqueSni] among them) plus the user's own custom
///    entries ([CustomSni], persisted in [CoreSettings.customSnis]).
///  * SELECTED — [CoreSettings.masqueSnis], the ordered list the core
///    receives as `--masque-sni a,b,c` (Aether 2.5.0 sni.rs: the names are
///    tried IN ORDER, a scan probes some gateways with the others and the
///    run adopts the one that answered). The core itself has no cap; the
///    app caps the list at [kMaxMasqueSnis] (6) — enforced here, in
///    [CoreSettings.fromJson] and in [CoreSettings.effectiveMasqueSnis].
///  * SCAN RESULTS — `sni_scan.dart`, keyed by canonical host name, kept
///    apart from both lists: a result never changes a selection.
///
/// Input validation mirrors the pinned core (Aether 2.5.0 quic.rs
/// `masque_sni_of` + dns.rs `valid_domain`: ASCII labels of
/// `[A-Za-z0-9_-]`, 1..63 bytes, ≤253 bytes, never an IP address, a single
/// trailing root dot stripped) and explains WHY a name is refused. Unicode
/// (IDN) input is validated under IDNA2008 and converted to its ASCII
/// A-label form (RFC 3492 punycode), which is the only form the core
/// accepts (SNI Scanner 2.1, `sni_idna.dart`).
library;

import 'dart:io' show InternetAddress;
import 'dart:math';

import 'core_settings.dart';
import 'sni_idna.dart';

export 'sni_idna.dart' show punycodeEncode, punycodeDecode;

/// Where an available name comes from.
enum SniSource {
  /// The pinned core's own built-in name (consts.rs DEFAULT_MASQUE_SNI).
  core,

  /// The app's recommended preset list.
  recommended,

  /// Added by the user.
  custom,
}

/// Why a typed name was refused (each maps to its own message).
enum SniInputError {
  empty,
  scheme,
  path,
  query,
  port,
  wildcard,
  ipLiteral,
  whitespace,
  tooLong,
  emptyLabel,
  labelTooLong,
  badCharacter,
  hyphenEdge,
  noDot,
  numericTld,
  badIdn,
  duplicate,
}

/// The outcome of [validateSniInput]: either a canonical [host] or an
/// [error].
class SniInputResult {
  const SniInputResult._(this.host, this.error);
  const SniInputResult.ok(String host) : this._(host, null);
  const SniInputResult.fail(SniInputError error) : this._(null, error);

  final String? host;
  final SniInputError? error;
  bool get ok => host != null;
}

/// Canonical form used for duplicate detection: trimmed, the ideographic
/// full stops mapped to '.', lower-cased, NFC-normalised, one trailing root
/// dot removed, Unicode labels → `xn--` A-labels (SNI Scanner 2.1: only
/// labels that are valid under IDNA2008, see `sni_idna.dart`; an `xn--`
/// label must round-trip). Returns null when a label is not a valid IDN.
String? canonicalSni(String raw) {
  var v = idnaMapDomain(raw.trim());
  if (v.endsWith('.')) v = v.substring(0, v.length - 1);
  if (v.isEmpty) return v;
  final out = <String>[];
  for (final l in v.split('.')) {
    if (l.isEmpty) {
      out.add(l); // reported as an empty label by the caller
      continue;
    }
    final r = idnaLabelToAscii(l);
    if (!r.ok) return null;
    out.add(r.ascii!);
  }
  return out.join('.');
}

/// Validates a user-typed name and returns its canonical form, or the
/// precise reason it is refused. [existing] are canonical names already
/// available (duplicates are refused after canonicalisation).
SniInputResult validateSniInput(
  String raw, {
  Iterable<String> existing = const [],
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const SniInputResult.fail(SniInputError.empty);
  if (RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(trimmed)) {
    return const SniInputResult.fail(SniInputError.scheme);
  }
  if (RegExp(r'\s').hasMatch(trimmed)) {
    return const SniInputResult.fail(SniInputError.whitespace);
  }
  if (trimmed.contains('?') || trimmed.contains('#')) {
    return const SniInputResult.fail(SniInputError.query);
  }
  if (trimmed.contains('/') || trimmed.contains(r'\')) {
    return const SniInputResult.fail(SniInputError.path);
  }
  if (trimmed.contains('*')) {
    return const SniInputResult.fail(SniInputError.wildcard);
  }
  final bare = trimmed.startsWith('[') && trimmed.contains(']')
      ? trimmed.substring(1, trimmed.indexOf(']'))
      : trimmed;
  if (InternetAddress.tryParse(bare) != null ||
      InternetAddress.tryParse(
            bare.endsWith('.') ? bare.substring(0, bare.length - 1) : bare,
          ) !=
          null) {
    return const SniInputResult.fail(SniInputError.ipLiteral);
  }
  final colon = trimmed.lastIndexOf(':');
  if (colon >= 0) {
    final after = trimmed.substring(colon + 1);
    final before = trimmed.substring(0, colon);
    if (RegExp(r'^\d+$').hasMatch(after) &&
        InternetAddress.tryParse(before) != null) {
      return const SniInputResult.fail(SniInputError.ipLiteral);
    }
    if (RegExp(r'^\d*$').hasMatch(after)) {
      return const SniInputResult.fail(SniInputError.port);
    }
    return const SniInputResult.fail(SniInputError.badCharacter);
  }
  final canon = canonicalSni(trimmed);
  if (canon == null) return const SniInputResult.fail(SniInputError.badIdn);
  if (canon.isEmpty) return const SniInputResult.fail(SniInputError.empty);
  if (canon.length > 253) {
    return const SniInputResult.fail(SniInputError.tooLong);
  }
  final labels = canon.split('.');
  if (labels.any((l) => l.isEmpty)) {
    return const SniInputResult.fail(SniInputError.emptyLabel);
  }
  if (labels.any((l) => l.length > 63)) {
    return const SniInputResult.fail(SniInputError.labelTooLong);
  }
  final ok = RegExp(r'^[a-z0-9_-]+$');
  if (!labels.every(ok.hasMatch)) {
    return const SniInputResult.fail(SniInputError.badCharacter);
  }
  if (labels.any((l) => l.startsWith('-') || l.endsWith('-'))) {
    return const SniInputResult.fail(SniInputError.hyphenEdge);
  }
  if (labels.length < 2) return const SniInputResult.fail(SniInputError.noDot);
  if (!RegExp(r'[a-z]').hasMatch(labels.last)) {
    return const SniInputResult.fail(SniInputError.numericTld);
  }
  // Belt and braces: the long-standing app check must agree.
  if (!isValidSni(canon)) {
    return const SniInputResult.fail(SniInputError.badCharacter);
  }
  for (final e in existing) {
    if (normalizeSni(e) == canon) {
      return const SniInputResult.fail(SniInputError.duplicate);
    }
  }
  return SniInputResult.ok(canon);
}

/// One user-added name. [id] is stable across edits (the host name is
/// not an identity: an edit changes it).
class CustomSni {
  const CustomSni({required this.id, required this.host, this.addedAt});

  final String id;
  final String host;
  final DateTime? addedAt;

  CustomSni copyWith({String? host}) =>
      CustomSni(id: id, host: host ?? this.host, addedAt: addedAt);

  Map<String, dynamic> toJson() => {
        'id': id,
        'host': host,
        if (addedAt != null) 'at': addedAt!.toUtc().toIso8601String(),
      };

  static CustomSni? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final host = raw['host'];
    if (id is! String || id.isEmpty || host is! String) return null;
    if (!isValidSni(host)) return null;
    final at = raw['at'];
    return CustomSni(
      id: id,
      host: normalizeSni(host),
      addedAt: at is String ? DateTime.tryParse(at) : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CustomSni && other.id == id && other.host == host;

  @override
  int get hashCode => Object.hash(id, host);
}

final Random _rng = Random();

/// A fresh, collision-resistant custom-entry id.
String newCustomSniId() {
  final t = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final r = _rng.nextInt(1 << 30).toRadixString(36);
  return 'c-$t-$r';
}

/// One row of the AVAILABLE list (a view: selection and scan state are
/// looked up separately).
class SniAvailable {
  const SniAvailable({required this.host, required this.source, this.customId});

  final String host;
  final SniSource source;
  final String? customId;
  bool get isCustom => source == SniSource.custom;
}

/// Every available name: the custom entries first (newest last), then the
/// recommended presets in their curated order, the core default last.
List<SniAvailable> availableSnis(CoreSettings c) {
  final out = <SniAvailable>[];
  final seen = <String>{};
  for (final e in c.customSnis) {
    if (seen.add(e.host)) {
      out.add(SniAvailable(host: e.host, source: SniSource.custom, customId: e.id));
    }
  }
  for (final p in kMasqueSniPresets) {
    if (seen.add(p)) {
      out.add(SniAvailable(
        host: p,
        source: p == kCoreDefaultMasqueSni ? SniSource.core : SniSource.recommended,
      ));
    }
  }
  return out;
}

/// The canonical names currently selected (valid, de-duplicated, ≤ cap) —
/// exactly what the user picked, WITHOUT the connect-time fallback.
List<String> selectedSnis(CoreSettings c) {
  final out = <String>[];
  for (final raw in c.masqueSnis) {
    if (!isValidSni(raw)) continue;
    final n = normalizeSni(raw);
    if (!out.contains(n)) out.add(n);
    if (out.length == kMaxMasqueSnis) break;
  }
  return out;
}

enum SniToggleOutcome { selected, deselected, capReached, unknown }

/// Selects or deselects ONE name; nothing else in the list changes. A
/// new selection is appended (the core tries names in list order, so the
/// order the user picked is kept). Refuses a 7th name.
SniToggleOutcome toggleSni(CoreSettings c, String host) {
  final name = normalizeSni(host);
  if (!availableSnis(c).any((a) => a.host == name)) {
    return SniToggleOutcome.unknown;
  }
  final current = selectedSnis(c);
  if (current.contains(name)) {
    c.masqueSnis = [for (final n in current) if (n != name) n];
    return SniToggleOutcome.deselected;
  }
  if (current.length >= kMaxMasqueSnis) return SniToggleOutcome.capReached;
  c.masqueSnis = [...current, name];
  return SniToggleOutcome.selected;
}

/// Adds a custom entry (NOT selected). Returns the validation result; on
/// success the canonical host is in [SniInputResult.host].
SniInputResult addCustomSni(CoreSettings c, String raw, {DateTime? now}) {
  final r = validateSniInput(
    raw,
    existing: availableSnis(c).map((a) => a.host),
  );
  if (!r.ok) return r;
  c.customSnis = [
    ...c.customSnis,
    CustomSni(id: newCustomSniId(), host: r.host!, addedAt: now ?? DateTime.now()),
  ];
  return r;
}

/// Renames a custom entry. A selected entry keeps its place in the
/// selected list under the new name.
SniInputResult editCustomSni(CoreSettings c, String id, String raw) {
  final idx = c.customSnis.indexWhere((e) => e.id == id);
  if (idx < 0) return const SniInputResult.fail(SniInputError.empty);
  final old = c.customSnis[idx].host;
  final r = validateSniInput(
    raw,
    existing: availableSnis(c).map((a) => a.host).where((h) => h != old),
  );
  if (!r.ok) return r;
  final next = [...c.customSnis];
  next[idx] = next[idx].copyWith(host: r.host);
  c.customSnis = next;
  c.masqueSnis = [
    for (final n in selectedSnis(c)) n == old ? r.host! : n,
  ];
  return r;
}

/// Deletes a custom entry and drops it from the selection. Presets can
/// not be deleted (only deselected). Returns the removed host, or null.
String? deleteCustomSni(CoreSettings c, String id) {
  final idx = c.customSnis.indexWhere((e) => e.id == id);
  if (idx < 0) return null;
  final host = c.customSnis[idx].host;
  c.customSnis = [...c.customSnis]..removeAt(idx);
  c.masqueSnis = [for (final n in selectedSnis(c)) if (n != host) n];
  return host;
}
