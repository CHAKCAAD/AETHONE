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
/// Each profile (`assets/routing/direct-<cc>.txt`) sends the country's own
/// traffic DIRECT (ccTLD + IDN TLD suffix rules covering every subdomain,
/// a curated domestic-domain list, and the country's IP space) while
/// everything else keeps tunneling. Round 33: the Iran profile is generated
/// by scripts/update_routing_ir.py from FDeghy/Iran-v2ray-rules (geoip:ir,
/// IPv4 + IPv6, and geosite:ir, ~57k Iranian services on non-.ir TLDs); the
/// cores match it through an index (scripts/aether-routing-index.patch, the
/// Lantern front, the Windows front), so its size costs no per-flow scan;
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
  'ir': 'assets/routing/direct-ir.txt',
  'tm': 'assets/routing/direct-tm.txt',
  'ru': 'assets/routing/direct-ru.txt',
  'cn': 'assets/routing/direct-cn.txt',
};

/// True when [code] is a region with a routing profile (null/none = the
/// user opted out — no file, no env var, exactly the pre-v4.41 behavior).
bool hasCountryRouteProfile(String? code) =>
    code != null && countryRouteAssets.containsKey(code);

/// The absolute path the [region]'s rules file is written to. Round 32 —
/// the Windows-tunnel variant (no `[direct]` section, see
/// [routesTextWithoutDirect]) gets its own name: the patched core
/// (scripts/aether-routes-reload.patch) rebuilds its rule set only when the
/// PATH in AETHER_ROUTES_FILE changes, so a proxy session followed by a
/// tunnel session of the same process must not share one path.
String countryRoutesFilePath(
  String filesDir,
  String region, {
  bool withDirect = true,
}) =>
    withDirect
        ? '$filesDir/aether/routes-$region.txt'
        : '$filesDir/aether/routes-$region-nodirect.txt';

/// Round 32 routing (Iran profile) — the core's share of a routes text on a
/// Windows TUNNEL: every `[direct]` section dropped, `[block]` (and any
/// other section) kept verbatim.
///
/// WHY: Windows has no per-process route (Android exempts the app with
/// `addDisallowedApplication`). The in-process core's direct socket took the
/// TUN's 0/1 + 128/1 routes straight back into Wintun, and the system
/// resolver it used answered from zeptun's fake-ip table, so a direct
/// `ipmyp.ir` became 198.18.x.y → zeptun → the core as "ipmyp.ir" → direct
/// again: a local loop with no exit that ended in a reset (Firefox
/// PR_CONNECT_RESET_ERROR) and inflated the home counters. On a Windows
/// tunnel the native system-proxy front makes the `[direct]` decision and
/// dials over the physical uplink instead (desktop_shared/windows_net.cpp
/// FrontDial); the core only proxies or blocks. A bare list (no section
/// header) is all `[direct]`, so it yields nothing.
String routesTextWithoutDirect(String text) {
  if (!text.contains('[')) return '';
  final out = StringBuffer();
  var inDirect = false;
  for (final raw in text.split('\n')) {
    final line = raw.trim().toLowerCase();
    if (line.startsWith('[')) inDirect = line == '[direct]';
    if (inDirect) continue;
    out.writeln(raw.trimRight());
  }
  return out.toString();
}

/// True when [text] carries at least one rule outside comments / headers.
bool routesTextHasRules(String text) => text
    .split('\n')
    .map((l) => l.trim())
    .any((l) => l.isNotEmpty && !l.startsWith('#') && !l.startsWith('['));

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
      // v1.2 — «Lantern over WARP»: the default route enters the sidecar
      // (its routed front enforces the area); the Aether core under it
      // gets the same rules file for the WARP alternate route. «WARP over
      // Lantern»: the default route enters Aether (aetherRouter below);
      // the sidecar's front carries the area for the Lantern alternate.
      ProtocolId.lantern ||
      ProtocolId.lanternChain => CountryRoutingPath.lanternSidecar,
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
///
/// Round 32 — [withDirect] false (a Windows tunnel) writes the profile
/// without its `[direct]` section ([routesTextWithoutDirect]) to its own
/// path, and returns null when nothing is left (the shipped profiles carry
/// only `[direct]`): the caller then plants no AETHER_ROUTES_FILE at all.
Future<String?> materializeCountryRoutes({
  required String filesDir,
  required String region,
  bool withDirect = true,
  Future<String> Function(String asset)? loadAsset,
}) async {
  final asset = countryRouteAssets[region];
  if (asset == null) {
    throw ArgumentError('no routing profile for region "$region"');
  }
  final full = await (loadAsset ?? rootBundle.loadString)(asset);
  final text = withDirect ? full : routesTextWithoutDirect(full);
  if (!withDirect && !routesTextHasRules(text)) return null;
  final dir = Directory('$filesDir/aether');
  await dir.create(recursive: true);
  // Round 27 — one file PER REGION (routes-ir.txt, routes-ru.txt …): the
  // patched core (scripts/aether-routes-reload.patch) rebuilds its rule
  // set when AETHER_ROUTES_FILE changes, so a region switch between two
  // sessions of the same process is a new path and is always picked up.
  final file =
      File(countryRoutesFilePath(filesDir, region, withDirect: withDirect));
  await file.writeAsString(text, flush: true);
  return file.path;
}
