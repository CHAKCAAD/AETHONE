/// v4.41 — the country routing profiles (owner round 17, item 3):
/// «قابلیت مسیریابی رو چک کن که واقعا کار کنن مخصوصا پروفایل ایران. یک بار
/// بازبینی کن و اگه قوانین مسیریابی کشورها به درستی وجود نداشت ایجادشون کن»
///
/// THE AUDIT FINDING this file fixes: the IR/TM/RU/CN routing-area pills
/// (settings + onboarding) only ever persisted `routingRegion` — the value
/// NEVER reached the engine, so no profile routed anything. The engine hook
/// is the pinned aether core's `AETHER_ROUTES_FILE` (routing.rs from_env):
/// the file's `[direct]` section is APPENDED to the `--route-direct` list
/// the user's own expert fields flow through, and its `[block]` section to
/// `--route-block` — so this file only needs to carry the COUNTRY rules.
///
/// Each profile (`design/routing/direct-<cc>.txt`) sends the country's own
/// traffic DIRECT (ccTLD + IDN TLD suffix rules covering every subdomain,
/// a curated domestic-domain list, and the country's aggregated IPv4 space
/// from the RIR delegation data) while everything else keeps tunneling;
/// `private` keeps LAN/loopback/CGNAT local. SNI sniffing is on by default
/// in the pinned core (AETHER_ROUTE_SNIFF), so the domain rules apply to
/// real traffic through the TUN, not just explicit SOCKS names.
library;

import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

import '../core/app_assets.dart' show ProtocolId;

/// The per-country profile assets (the routing-area pills' codes). The
/// files' [direct] rules ship verbatim — data sources and dates are
/// recorded in each file's header.
const Map<String, String> countryRouteAssets = <String, String>{
  'ir': 'design/routing/direct-ir.txt',
  'tm': 'design/routing/direct-tm.txt',
  'ru': 'design/routing/direct-ru.txt',
  'cn': 'design/routing/direct-cn.txt',
};

/// True when [code] is a region with a routing profile (null/none = the
/// user opted out — no file, no env var, exactly the pre-v4.41 behavior).
bool hasCountryRouteProfile(String? code) =>
    code != null && countryRouteAssets.containsKey(code);

/// The absolute path the [region]'s rules file is written to.
String countryRoutesFilePath(String filesDir, String region) =>
    '$filesDir/aether/routes-$region.txt';

/// Where the routing area is enforced for a mode's user traffic.
enum CountryRoutingPath {
  /// Aether's own SOCKS router (the main listener, and the Tor family's
  /// connector listener with scripts/aether-routes-reload.patch).
  aetherRouter,

  /// Round 28 — the listener the core holds for Psiphon (Psiphon only on
  /// --bind, AETHER → PSIPHON on --psiphon-bind). It used to be a raw relay
  /// into psiphon-tunnel-core; with scripts/aether-psiphon-routing.patch it
  /// reads each socks5 request, dials direct-rule targets itself, refuses
  /// block-rule ones and hands the rest to Psiphon. Same rules file
  /// (AETHER_ROUTES_FILE) and rule language as [aetherRouter].
  psiphonListener,

  /// Round 28 — Lantern runs no Aether core. Its sidecar
  /// (native/lanternbridge, routefront.go) gets the rules file through
  /// `--routes-file`, moves Radiance's inbound to a private loopback port and
  /// serves the user-facing port with a routed front in the same rule
  /// language (see [composeLanternRoutes]).
  lanternSidecar,
}

/// Which enforcement point carries the routing area for [protocol].
CountryRoutingPath countryRoutingPath(ProtocolId protocol) =>
    switch (protocol) {
      ProtocolId.lantern => CountryRoutingPath.lanternSidecar,
      ProtocolId.psiphonOnly ||
      ProtocolId.psiphonChain => CountryRoutingPath.psiphonListener,
      _ => CountryRoutingPath.aetherRouter,
    };

/// Whether the routing area can reach [protocol]'s user traffic. Round 27
/// found three modes that bypassed Aether's router (Lantern, Psiphon only,
/// AETHER → PSIPHON); round 28 routes them too (see [CountryRoutingPath]),
/// so every mode honours the area and the Routing page no longer carries a
/// bypass note.
bool routingAreaAppliesTo(ProtocolId protocol) =>
    switch (countryRoutingPath(protocol)) {
      CountryRoutingPath.aetherRouter ||
      CountryRoutingPath.psiphonListener ||
      CountryRoutingPath.lanternSidecar => true,
    };

/// The rules file the Lantern sidecar routes by: the country profile (its
/// [direct]/[block] sections verbatim) plus the user's own expert block /
/// direct lists — the same two inputs the Aether core combines from
/// AETHER_ROUTES_FILE and --route-block/--route-direct. Null when there is
/// nothing to route (no area and no lists): the sidecar then runs exactly as
/// before, Radiance on the user-facing port.
String? composeLanternRoutes({
  String? countryProfile,
  String routeBlock = '',
  String routeDirect = '',
}) {
  final out = StringBuffer();
  final profile = countryProfile?.trim() ?? '';
  if (profile.isNotEmpty) out.writeln(profile);
  final block = routeBlock.trim();
  if (block.isNotEmpty) {
    out
      ..writeln('[block]')
      ..writeln(block);
  }
  final direct = routeDirect.trim();
  if (direct.isNotEmpty) {
    out
      ..writeln('[direct]')
      ..writeln(direct);
  }
  return out.isEmpty ? null : out.toString();
}

/// The absolute path the Lantern sidecar's rules file is written to.
String lanternRoutesFilePath(String filesDir) => '$filesDir/lantern/routes.txt';

/// Writes the Lantern rules file for this session and returns its absolute
/// path, or null (and removes a previous session's file) when there is
/// nothing to route. Rewritten on every connect, like the Aether file.
Future<String?> materializeLanternRoutes({
  required String filesDir,
  String? region,
  String routeBlock = '',
  String routeDirect = '',
  Future<String> Function(String asset)? loadAsset,
}) async {
  final asset = region == null ? null : countryRouteAssets[region];
  final profile = asset == null
      ? null
      : await (loadAsset ?? rootBundle.loadString)(asset);
  final text = composeLanternRoutes(
    countryProfile: profile,
    routeBlock: routeBlock,
    routeDirect: routeDirect,
  );
  final file = File(lanternRoutesFilePath(filesDir));
  if (text == null) {
    if (await file.exists()) await file.delete();
    return null;
  }
  await file.parent.create(recursive: true);
  await file.writeAsString(text, flush: true);
  return file.path;
}

/// Materializes the selected country's routes file inside the app's
/// writable engine directory and returns its ABSOLUTE path — the value the
/// adapter plants into `AETHER_ROUTES_FILE` right before `aether_core_start`
/// (the core appends the file's sections to the env/CLI rule lists; see
/// routing.rs `RuleSet::from_env` + `push_list`).
///
/// The file is (re)written on EVERY connect: a profile update shipped with
/// an app release takes effect without stale-file bookkeeping, and the
/// previous session's file can never leak into the next one.
Future<String> materializeCountryRoutes({
  required String filesDir,
  required String region,
}) async {
  final asset = countryRouteAssets[region];
  if (asset == null) {
    throw ArgumentError('no routing profile for region "$region"');
  }
  final text = await rootBundle.loadString(asset);
  final dir = Directory('$filesDir/aether');
  await dir.create(recursive: true);
  // Round 27 — one file PER REGION (routes-ir.txt, routes-ru.txt …): the
  // patched core (scripts/aether-routes-reload.patch) rebuilds its rule
  // set when AETHER_ROUTES_FILE changes, so a region switch between two
  // sessions of the same process is a new path and is always picked up.
  final file = File(countryRoutesFilePath(filesDir, region));
  await file.writeAsString(text, flush: true);
  return file.path;
}
