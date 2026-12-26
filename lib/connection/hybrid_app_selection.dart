/// Hybrid routing UX — the plain-language view of a hybrid profile's APP
/// rules («which apps take the second route»), on top of the unchanged
/// rule model of [HybridRouting] (lib/connection/hybrid_routing.dart).
///
/// Every hybrid protocol has exactly two real routes (HybridRouting
/// .profileOf): the protocol's own chain, which EVERY flow takes by
/// default, and one second route (a single tunnel of that chain):
///
/// | protocol              | main route (all apps)  | second route (chosen apps) |
/// |-----------------------|------------------------|----------------------------|
/// | psiphonChain (POW)    | WARP → Psiphon :1821   | WARP    :1819              |
/// | psiphonReverse (WOP)  | Psiphon → WARP :1819   | Psiphon :1821              |
/// | torChain (TOW)        | WARP → Tor     :1820   | WARP    :1819              |
/// | torReverse (WOT)      | Tor → WARP     :1819   | Tor     :1820              |
/// | lanternChain (LOW)    | WARP → Lantern :1822   | WARP    :1819              |
/// | lanternReverse (WOL)  | Lantern → WARP :1819   | Lantern :1822              |
///
/// «Choosing an app» = an ENABLED app rule of that package on the second
/// route — exactly the rule the old per-app route picker wrote when the
/// user tapped the non-default segment, so the native engine
/// (HybridPolicy.kt: app rule → its tunnel, else destination rules, else
/// route 0) sees the same documents as before. Nothing here adds a route,
/// changes route order or touches the engine: this file only reads and
/// writes `List<HybridRule>` for ONE profile, and every profile keeps its
/// own list in [ConnectionStore.hybridRules] (`profile name → rules`, the
/// unchanged v1.1.0 storage key `aethone.settings.hybridRules.v110`).
///
/// App rules made by the older editor that do not fit «chosen» (an enabled
/// app rule pinned to the MAIN route, or a switched-off app rule) are never
/// rewritten or dropped silently: they are reported by [legacyAppRules] so
/// the UI can show them as they are and let the user remove them.
library;

import '../core/app_assets.dart';
import 'hybrid_routing.dart';

abstract final class HybridAppSelection {
  /// The six hybrid protocols, in the order the settings show them
  /// (the Psiphon pair, the Tor pair, then — v1.2 — the Lantern pair;
  /// chain before reverse).
  static const List<ProtocolId> profiles = [
    ProtocolId.psiphonChain,
    ProtocolId.psiphonReverse,
    ProtocolId.torChain,
    ProtocolId.torReverse,
    ProtocolId.lanternChain,
    ProtocolId.lanternReverse,
  ];

  /// The protocol's main route — the one every app takes by default.
  static HybridTunnel mainRoute(ProtocolId profile) =>
      HybridRouting.profileOf(profile)!.firstWhere((t) => t.isDefault);

  /// The protocol's second route — where a chosen app goes instead.
  /// Every hybrid profile has exactly one non-default route.
  static HybridTunnel secondRoute(ProtocolId profile) =>
      HybridRouting.profileOf(profile)!.firstWhere((t) => !t.isDefault);

  /// The tunnel hops of a route, in traffic order («WARP → Psiphon» →
  /// [warp, psiphon]): what the route map draws as chips.
  static List<String> hopsOf(HybridTunnel route) =>
      [for (final h in route.label.split('→')) h.trim().toLowerCase()];

  /// The hybrid protocol the user has active, or null when the selected
  /// protocol is a single-tunnel one (then every hybrid profile is only
  /// «configured», never applied).
  static ProtocolId? activeOf(ProtocolId selected) =>
      HybridRouting.isHybrid(selected) ? selected : null;

  /// Stable id of the app rule this selection writes for [package].
  /// Deterministic (one app rule per package per profile), so the policy
  /// document for a given selection is always byte-identical.
  static String ruleIdFor(String package) => 'app:$package';

  static bool _isChosen(ProtocolId profile, HybridRule r) =>
      r.kind == HybridRuleKind.app && r.enabled && r.tunnel == secondRoute(profile).id;

  /// The packages that take the second route (enabled app rules on it),
  /// in rule order.
  static List<String> chosenPackages(ProtocolId profile, List<HybridRule> rules) {
    final seen = <String>{};
    return [
      for (final r in rules)
        if (_isChosen(profile, r) && seen.add(r.value)) r.value,
    ];
  }

  static Set<String> chosen(ProtocolId profile, List<HybridRule> rules) =>
      chosenPackages(profile, rules).toSet();

  /// The chosen apps' rules (one per package, first wins — the engine's
  /// own `putIfAbsent`), for showing labels.
  static List<HybridRule> chosenRules(ProtocolId profile, List<HybridRule> rules) {
    final seen = <String>{};
    return [
      for (final r in rules)
        if (_isChosen(profile, r) && seen.add(r.value)) r,
    ];
  }

  /// App rules from the older editor that are not «chosen»: pinned to
  /// the main route, switched off, or on a route this profile does not
  /// have. Left exactly as they are; the UI lists them for removal.
  static List<HybridRule> legacyAppRules(ProtocolId profile, List<HybridRule> rules) {
    final chosenSet = chosen(profile, rules);
    return [
      for (final r in rules)
        if (r.kind == HybridRuleKind.app && !_isChosen(profile, r) && !chosenSet.contains(r.value)) r,
    ];
  }

  /// Non-app rules (websites and IPs) — untouched by every app operation.
  static List<HybridRule> destinationRules(List<HybridRule> rules) =>
      [for (final r in rules) if (r.kind != HybridRuleKind.app) r];

  /// [rules] with [package] chosen (or not). Choosing reuses an existing
  /// app rule of that package in place (retargeted to the second route
  /// and switched on), so rule order and ids stay stable; un-choosing
  /// removes the package's app rules. Destination rules never change.
  static List<HybridRule> withApp(
    ProtocolId profile,
    List<HybridRule> rules,
    String package, {
    required bool chosen,
    String? label,
  }) {
    final alt = secondRoute(profile).id;
    if (!chosen) {
      return [
        for (final r in rules)
          if (!(r.kind == HybridRuleKind.app && r.value == package)) r,
      ];
    }
    var placed = false;
    final out = <HybridRule>[];
    for (final r in rules) {
      if (r.kind == HybridRuleKind.app && r.value == package) {
        if (placed) continue; // one app rule per package
        placed = true;
        out.add(HybridRule(
          id: r.id,
          kind: HybridRuleKind.app,
          value: package,
          tunnel: alt,
          label: label ?? r.label,
        ));
      } else {
        out.add(r);
      }
    }
    if (!placed) {
      out.add(HybridRule(
        id: ruleIdFor(package),
        kind: HybridRuleKind.app,
        value: package,
        tunnel: alt,
        label: label,
      ));
    }
    return out;
  }

  /// [rules] with the chosen set replaced by [next]: only the packages
  /// that changed are touched (added → [withApp] chosen, dropped →
  /// removed); legacy rules of packages the user did not touch stay.
  static List<HybridRule> withChosen(
    ProtocolId profile,
    List<HybridRule> rules,
    Set<String> next, {
    Map<String, String> labels = const {},
  }) {
    final before = chosen(profile, rules);
    var out = List<HybridRule>.of(rules);
    for (final p in before.difference(next)) {
      out = withApp(profile, out, p, chosen: false);
    }
    // deterministic order for additions: as given by the caller's set
    // iteration order (LinkedHashSet in the UI), then package name.
    final added = next.difference(before).toList();
    for (final p in added) {
      out = withApp(profile, out, p, chosen: true, label: labels[p]);
    }
    return out;
  }

  /// Every chosen app back on the main route (the profile's «clear»);
  /// legacy app rules and destination rules are kept.
  static List<HybridRule> clearChosen(ProtocolId profile, List<HybridRule> rules) =>
      [for (final r in rules) if (!_isChosen(profile, r)) r];

  /// The chosen apps of [from] applied to [to] (replacing [to]'s chosen
  /// set): the same apps, on [to]'s OWN second route.
  static List<HybridRule> copyChosen({
    required ProtocolId from,
    required List<HybridRule> fromRules,
    required ProtocolId to,
    required List<HybridRule> toRules,
  }) {
    final src = chosenRules(from, fromRules);
    return withChosen(
      to,
      toRules,
      {for (final r in src) r.value},
      labels: {for (final r in src) if (r.label != null) r.value: r.label!},
    );
  }

  /// What the Settings main page summarises for hybrid routing, with the
  /// three kinds of rule kept apart (never one merged «rules» total):
  /// chosen apps (on the second route), app rules from an earlier version
  /// ([legacyAppRules]) and switched-on website / IP rules. Counted for the
  /// ACTIVE hybrid protocol only — the one whose rules the engine gets.
  /// With no hybrid protocol active nothing is applied, so only the number
  /// of protocols that hold saved rules is reported.
  static HybridSummary summaryOf(
    ProtocolId selected,
    List<HybridRule> Function(ProtocolId profile) rulesFor,
  ) {
    final active = activeOf(selected);
    if (active == null) {
      return HybridSummary(
        active: null,
        savedProfiles: profiles.where((p) => rulesFor(p).isNotEmpty).length,
      );
    }
    final rules = rulesFor(active);
    return HybridSummary(
      active: active,
      chosen: chosenPackages(active, rules).length,
      legacy: legacyAppRules(active, rules).length,
      destinations: destinationRules(rules).where((r) => r.enabled).length,
    );
  }

  /// The route id an app's traffic takes under [rules] when no website /
  /// IP rule is involved — the same first-match answer HybridPolicy.decide
  /// gives for an app-owned flow (enabled app rule → its tunnel; else the
  /// main route). Used by the UI and by the boundary tests.
  static String routeOfApp(ProtocolId profile, List<HybridRule> rules, String package) {
    for (final r in rules) {
      if (r.kind == HybridRuleKind.app && r.enabled && r.value == package) return r.tunnel;
    }
    return mainRoute(profile).id;
  }
}

/// The Settings main-page summary of hybrid routing ([HybridAppSelection
/// .summaryOf]). [active] = the active hybrid protocol (its counts below)
/// or null (then only [savedProfiles] is meaningful).
class HybridSummary {
  const HybridSummary({
    required this.active,
    this.chosen = 0,
    this.legacy = 0,
    this.destinations = 0,
    this.savedProfiles = 0,
  });

  final ProtocolId? active;

  /// Apps on the active protocol's second route.
  final int chosen;

  /// The active protocol's app rules from an earlier version.
  final int legacy;

  /// The active protocol's switched-on website / IP rules.
  final int destinations;

  /// With no hybrid protocol active: how many hybrid protocols hold
  /// saved rules (prepared, not applied).
  final int savedProfiles;

  /// Nothing worth a line on the Settings page.
  bool get isEmpty => active == null
      ? savedProfiles == 0
      : chosen == 0 && legacy == 0 && destinations == 0;
}
