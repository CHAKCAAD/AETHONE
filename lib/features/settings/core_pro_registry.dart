/// Pro mode — the declarative registry of every setting the hub counts,
/// searches and resets (one [ProSpec] per control). The pages render their
/// own controls; this file answers «what is this setting, which core flag,
/// where does it apply, does it differ from the default, put it back».
library;

import 'dart:convert';

import '../../connection/connection_store.dart';
import '../../connection/core_settings.dart';
import '../../connection/platform_engine_adapter.dart';
import '../../core/app_assets.dart';
import '../../l10n/app_strings.dart';

/// The hub's categories, in their order.
enum ProCat { net, hops, masque, tls, tlsLab, zt, api, perf, diag, tor, psiphon }

/// How careful a user should be (shown as a small tag).
enum ProRisk { safe, advanced, risky }

/// Where the core reads a setting (mirrors [AetherArguments.proArgs]).
enum ProScope {
  any,
  warp,
  gool,
  goolClassic,
  mim,
  wgLegs,
  masqueLegs,
  h3,
  h2,
  echAuto,
  team,
  tor,
  psiphon,
}

class ProSpec {
  const ProSpec(
    this.id,
    this.cat,
    this.flag,
    this.paths, {
    required this.title,
    this.desc,
    this.risk = ProRisk.safe,
    this.scope = ProScope.any,
  });

  /// Stable id (widget keys, tests).
  final String id;
  final ProCat cat;

  /// The real core flag or environment variable, shown in monospace.
  final String flag;

  /// The [CoreSettings.toJson] paths this control owns (`pro.x` inside the
  /// pro map, a bare key for a pre-Pro field).
  final List<String> paths;
  final String Function(AppStrings s) title;
  final String Function(AppStrings s)? desc;
  final ProRisk risk;
  final ProScope scope;
}

String Function(AppStrings) _t(String k) => (s) => s.pro(k);

/// Every Pro control. Pre-Pro expert fields (IP version, peer, upstream,
/// QUIC v2, noize, TLS verify, ECH, log level) moved here from the old
/// expert list and keep their own strings and blob keys.
final List<ProSpec> kProSpecs = <ProSpec>[
  // ---- Network & endpoints ----
  ProSpec('ip-version', ProCat.net, '-4 / -6 / --dual', const ['ipVersion'],
      title: (s) => s.secIpVersion, desc: (s) => s.ipVersionDesc,
      risk: ProRisk.advanced),
  ProSpec('manual-peer', ProCat.net, '--peer', const ['manualPeer'],
      title: (s) => s.peerLabel, desc: _t('peer.d2'), risk: ProRisk.advanced),
  ProSpec('wg-peer', ProCat.net, '--wg-peer', const ['pro.wgPeer'],
      title: _t('wgPeer.t'), desc: _t('wgPeer.d'),
      risk: ProRisk.advanced, scope: ProScope.wgLegs),
  ProSpec('upstream', ProCat.net, '--upstream', const ['upstreamProxy'],
      title: _t('upstream.t'), desc: (s) => s.upstreamDesc,
      risk: ProRisk.advanced),
  ProSpec('http-proxy', ProCat.net, '--http-proxy',
      const ['pro.httpProxy', 'pro.httpProxyPort'],
      title: _t('httpProxy.t'), desc: _t('httpProxy.d'), scope: ProScope.warp),
  ProSpec('exit-loc-secs', ProCat.net, '--exit-loc-secs',
      const ['pro.exitLocSecs'],
      title: _t('exitLocSecs.t'), desc: _t('exitLocSecs.d'),
      scope: ProScope.warp),

  // ---- Protocol hops ----
  ProSpec('gool-peer', ProCat.hops, '--gool-peer', const ['pro.goolPeer'],
      title: _t('goolPeer.t'), desc: _t('goolPeer.d'),
      risk: ProRisk.advanced, scope: ProScope.gool),
  ProSpec('nat64', ProCat.hops, '--nat64',
      const ['pro.nat64Mode', 'pro.nat64Countries', 'pro.nat64Prefixes'],
      title: _t('nat64.t'), desc: _t('nat64.d'),
      risk: ProRisk.advanced, scope: ProScope.gool),
  ProSpec('wiw-outer', ProCat.hops, '--wiw-outer', const ['pro.wiwOuter'],
      title: _t('outer.t'), desc: _t('outer.d'),
      risk: ProRisk.advanced, scope: ProScope.goolClassic),
  ProSpec('wiw-inner', ProCat.hops, '--wiw-inner', const ['pro.wiwInner'],
      title: _t('inner.t'), desc: _t('inner.d'),
      risk: ProRisk.advanced, scope: ProScope.goolClassic),
  ProSpec('wiw-scan', ProCat.hops, '--wiw-scan', const ['pro.wiwScan'],
      title: _t('scanBoth.t'), desc: _t('scanBoth.d'),
      scope: ProScope.goolClassic),
  ProSpec('mim-outer', ProCat.hops, '--mim-outer', const ['pro.mimOuter'],
      title: _t('outer.t'), desc: _t('outer.d'),
      risk: ProRisk.advanced, scope: ProScope.mim),
  ProSpec('mim-inner', ProCat.hops, '--mim-inner', const ['pro.mimInner'],
      title: _t('inner.t'), desc: _t('inner.d'),
      risk: ProRisk.advanced, scope: ProScope.mim),
  ProSpec('mim-scan', ProCat.hops, '--mim-scan', const ['pro.mimScan'],
      title: _t('scanBoth.t'), desc: _t('scanBoth.d'), scope: ProScope.mim),
  ProSpec('keepalive', ProCat.hops, '--keepalive', const ['pro.wgKeepalive'],
      title: _t('keepalive.t'), desc: _t('keepalive.d'),
      scope: ProScope.wgLegs),
  ProSpec('profile-retry', ProCat.hops, '--no-profile-retry',
      const ['pro.wgProfileRetry'],
      title: _t('profileRetry.t'), desc: _t('profileRetry.d'),
      scope: ProScope.wgLegs),
  ProSpec('wg-stale', ProCat.hops, 'AETHER_WG_STALE_SECS',
      const ['pro.wgStaleSecs'],
      title: _t('wgStale.t'), desc: _t('wgStale.d'),
      risk: ProRisk.advanced, scope: ProScope.wgLegs),
  ProSpec('wg-cooldown', ProCat.hops, 'AETHER_WG_ENDPOINT_COOLDOWN_SECS',
      const ['pro.wgCooldownSecs'],
      title: _t('wgCooldown.t'), desc: _t('wgCooldown.d'),
      scope: ProScope.wgLegs),

  // ---- MASQUE transport & timing ----
  ProSpec('quic-v2', ProCat.masque, '--no-quic-v2', const ['quicV2'],
      title: (s) => s.quicV2, desc: (s) => s.quicV2Desc, scope: ProScope.h3),
  ProSpec('opener', ProCat.masque, '--opener', const ['pro.opener'],
      title: _t('opener.t'), desc: _t('opener.d'),
      risk: ProRisk.advanced, scope: ProScope.h3),
  ProSpec('noize', ProCat.masque, '--noize', const ['noize'],
      title: (s) => s.noizeLabel, desc: (s) => s.noizeDesc),
  ProSpec('h2-peer', ProCat.masque, '--h2-peer', const ['pro.h2Peer'],
      title: _t('h2Peer.t'), desc: _t('h2Peer.d'),
      risk: ProRisk.advanced, scope: ProScope.h2),
  ProSpec('data-check', ProCat.masque, '--no-data-check',
      const ['pro.dataCheck'],
      title: _t('dataCheck.t'), desc: _t('dataCheck.d'),
      risk: ProRisk.risky, scope: ProScope.warp),
  ProSpec('validate-secs', ProCat.masque, '--validate-secs',
      const ['pro.validateSecs'],
      title: _t('validateSecs.t'), desc: _t('validateSecs.d'),
      scope: ProScope.warp),
  ProSpec('startup-secs', ProCat.masque, '--startup-secs',
      const ['pro.startupSecs'],
      title: _t('startupSecs.t'), desc: _t('startupSecs.d'),
      scope: ProScope.masqueLegs),
  ProSpec('reconnect-secs', ProCat.masque, '--reconnect-secs',
      const ['pro.reconnectSecs'],
      title: _t('reconnectSecs.t'), desc: _t('reconnectSecs.d'),
      scope: ProScope.warp),
  ProSpec('h2-keepalive', ProCat.masque, 'AETHER_MASQUE_H2_KEEPALIVE_SECS',
      const ['pro.h2KeepaliveSecs'],
      title: _t('h2Keepalive.t'), desc: _t('h2Keepalive.d'),
      scope: ProScope.h2),
  ProSpec('h2-keepalive-timeout', ProCat.masque,
      'AETHER_MASQUE_H2_KEEPALIVE_TIMEOUT_SECS',
      const ['pro.h2KeepaliveTimeoutSecs'],
      title: _t('h2KeepaliveTimeout.t'), desc: _t('h2KeepaliveTimeout.d'),
      scope: ProScope.h2),

  // ---- Encryption & TLS ----
  ProSpec('tls-verify', ProCat.tls, '--tls-verify', const ['tlsVerify'],
      title: (s) => s.tlsVerify, desc: (s) => s.tlsVerifyDesc),
  ProSpec('insecure', ProCat.tls, '--insecure', const ['pro.insecure'],
      title: _t('insecure.t'), desc: _t('insecure.d'), risk: ProRisk.risky),
  ProSpec('ech-mode', ProCat.tls, '--ech / --ech-dns',
      const ['echMode', 'echKey', 'echDns'],
      title: (s) => s.echLabel, desc: (s) => s.echAutoDesc,
      risk: ProRisk.advanced),
  ProSpec('ech-domain', ProCat.tls, '--ech-domain', const ['pro.echDomain'],
      title: _t('echDomain.t'), desc: _t('echDomain.d'),
      risk: ProRisk.risky, scope: ProScope.echAuto),

  // ---- TLS fingerprint lab ----
  ProSpec('tls-cert-compression', ProCat.tlsLab, '--tls-cert-compression',
      const ['pro.tlsCertCompression'],
      title: _t('certComp.t'), desc: _t('certComp.d'), risk: ProRisk.risky),
  ProSpec('tls-alps', ProCat.tlsLab, '--tls-alps', const ['pro.tlsAlps'],
      title: _t('alps.t'), desc: _t('alps.d'), risk: ProRisk.risky),
  ProSpec('tls-ciphers', ProCat.tlsLab, '--tls-ciphers',
      const ['pro.tlsCiphers'],
      title: _t('ciphers.t'), desc: _t('ciphers.d'), risk: ProRisk.risky),
  ProSpec('tls13-ciphers', ProCat.tlsLab, '--tls13-ciphers',
      const ['pro.tls13Ciphers'],
      title: _t('tls13.t'), desc: _t('tls13.d'), risk: ProRisk.risky),
  ProSpec('tls-groups', ProCat.tlsLab, '--tls-groups',
      const ['pro.tlsGroups'],
      title: _t('groups.t'), desc: _t('groups.d'), risk: ProRisk.risky),
  ProSpec('tls-key-shares', ProCat.tlsLab, '--tls-key-shares',
      const ['pro.tlsKeyShares'],
      title: _t('keyShares.t'), desc: _t('keyShares.d'), risk: ProRisk.risky),
  ProSpec('tls-sigalgs', ProCat.tlsLab, '--tls-sigalgs',
      const ['pro.tlsSigalgs'],
      title: _t('sigalgs.t'), desc: _t('sigalgs.d'), risk: ProRisk.risky),
  ProSpec('tls-trust-anchors', ProCat.tlsLab, '--tls-trust-anchors',
      const ['pro.tlsTrustAnchors'],
      title: _t('anchors.t'), desc: _t('anchors.d'), risk: ProRisk.risky),
  ProSpec('tls-server-padding', ProCat.tlsLab, '--tls-server-padding',
      const ['pro.tlsServerPadding'],
      title: _t('padding.t'), desc: _t('padding.d'), risk: ProRisk.risky),
  ProSpec('disable-grease', ProCat.tlsLab, '--disable-grease',
      const ['pro.disableGrease'],
      title: _t('disableGrease.t'), desc: _t('chromeSends'),
      risk: ProRisk.risky),
  ProSpec('grease-sigalgs', ProCat.tlsLab, '--enable-grease-sigalgs',
      const ['pro.greaseSigalgs'],
      title: _t('greaseSigalgs.t'), desc: _t('chromeSends'),
      risk: ProRisk.risky),
  ProSpec('ech-grease', ProCat.tlsLab, '--enable-ech-grease',
      const ['pro.echGrease'],
      title: _t('echGrease.t'), desc: _t('echGrease.d'), risk: ProRisk.risky),
  ProSpec('disable-ocsp', ProCat.tlsLab, '--disable-ocsp-stapling',
      const ['pro.disableOcsp'],
      title: _t('disableOcsp.t'), desc: _t('chromeSends'),
      risk: ProRisk.risky),
  ProSpec('disable-sct', ProCat.tlsLab, '--disable-sct',
      const ['pro.disableSct'],
      title: _t('disableSct.t'), desc: _t('chromeSends'),
      risk: ProRisk.risky),
  ProSpec('disable-ticket', ProCat.tlsLab, '--disable-session-ticket',
      const ['pro.disableSessionTicket'],
      title: _t('disableTicket.t'), desc: _t('chromeSends'),
      risk: ProRisk.risky),
  ProSpec('disable-permutation', ProCat.tlsLab,
      '--disable-extension-permutation', const ['pro.disableExtPermutation'],
      title: _t('disablePerm.t'), desc: _t('disablePerm.d'),
      risk: ProRisk.risky),

  // ---- Zero Trust ----
  ProSpec('zt-team', ProCat.zt, '--team', const ['pro.ztTeam'],
      title: _t('team.t'), desc: _t('team.d'),
      risk: ProRisk.advanced, scope: ProScope.warp),
  ProSpec('zt-access-id', ProCat.zt, '--access-id', const ['pro.ztAccessId'],
      title: _t('accessId.t'), scope: ProScope.team),
  ProSpec('zt-access-secret', ProCat.zt, '--access-secret',
      const ['pro.ztAccessSecret'],
      title: _t('accessSecret.t'), scope: ProScope.team),
  ProSpec('zt-access-token', ProCat.zt, '--access-token',
      const ['pro.ztAccessToken'],
      title: _t('accessToken.t'), desc: _t('accessToken.d'),
      scope: ProScope.team),
  ProSpec('zt-gateway', ProCat.zt, '--gateway', const ['pro.ztGateway'],
      title: _t('gateway.t'), desc: _t('gateway.d'),
      risk: ProRisk.advanced, scope: ProScope.team),

  // ---- WARP API ----
  ProSpec('api-address', ProCat.api, '--api-address',
      const ['pro.apiAddress'],
      title: _t('apiAddress.t'), desc: _t('apiAddress.d'),
      risk: ProRisk.advanced, scope: ProScope.warp),
  ProSpec('api-sni', ProCat.api, '--api-sni', const ['pro.apiSni'],
      title: _t('apiSni.t'), desc: _t('apiSni.d'),
      risk: ProRisk.advanced, scope: ProScope.warp),
  ProSpec('api-host', ProCat.api, '--api-host', const ['pro.apiHost'],
      title: _t('apiHost.t'), desc: _t('apiHost.d'),
      risk: ProRisk.advanced, scope: ProScope.warp),

  // ---- Performance & limits ----
  ProSpec('perf', ProCat.perf, '--perf', const ['pro.perf'],
      title: _t('perf.t'), desc: _t('perf.d')),
  ProSpec('max-clients', ProCat.perf, 'AETHER_MAX_CLIENTS',
      const ['pro.maxClients'],
      title: _t('maxClients.t'), desc: _t('maxClients.d')),
  ProSpec('half-close', ProCat.perf, 'AETHER_HALF_CLOSE_SECS',
      const ['pro.halfCloseSecs'],
      title: _t('halfClose.t'), desc: _t('halfClose.d'),
      risk: ProRisk.advanced),
  ProSpec('tcp-keepalive', ProCat.perf, 'AETHER_TCP_KEEPALIVE_SECS',
      const ['pro.tcpKeepaliveSecs'],
      title: _t('tcpKeepalive.t'), desc: _t('tcpKeepalive.d'),
      risk: ProRisk.advanced),
  ProSpec('tcp-connect', ProCat.perf, 'AETHER_TCP_CONNECT_SECS',
      const ['pro.tcpConnectSecs'],
      title: _t('tcpConnect.t'), desc: _t('tcpConnect.d')),
  ProSpec('route-sniff', ProCat.perf, 'AETHER_ROUTE_SNIFF',
      const ['pro.routeSniff'],
      title: _t('routeSniff.t'), desc: _t('routeSniff.d'),
      risk: ProRisk.advanced),
  ProSpec('route-sniff-ms', ProCat.perf, 'AETHER_ROUTE_SNIFF_MS',
      const ['pro.routeSniffMs'],
      title: _t('routeSniffMs.t'), desc: _t('routeSniffMs.d')),
  ProSpec('ironclad-port', ProCat.perf, 'AETHER_IRONCLAD_PORT',
      const ['pro.ironcladPort'],
      title: _t('ironclad.t'), desc: _t('ironclad.d')),
  ProSpec('reprovision', ProCat.perf, 'AETHER_REPROVISION',
      const ['pro.reprovision'],
      title: _t('reprovision.t'), desc: _t('reprovision.d'),
      risk: ProRisk.advanced),

  // ---- Diagnostics ----
  ProSpec('log-level', ProCat.diag, '--log-level', const ['logLevel'],
      title: (s) => s.logLevelLabel, desc: _t('log.d')),
  ProSpec('stats', ProCat.diag, '--stats / --stats-secs',
      const ['pro.stats', 'pro.statsSecs'],
      title: _t('stats.t'), desc: _t('stats.d')),
];

/// The Tor / Psiphon options the pinned core offers beyond what those pages
/// had (shown ON the Tor / Psiphon pages, found by the Pro search, but not
/// counted or reset by the Pro hub, which owns the core page only).
final List<ProSpec> kFamilySpecs = <ProSpec>[
  ProSpec('tor-relays', ProCat.tor, '--tor-relays',
      const ['pro.torRelays', 'pro.torRelayCount'],
      title: _t('torRelays.t'), desc: _t('torRelays.d'),
      risk: ProRisk.advanced, scope: ProScope.tor),
  ProSpec('tor-relay-ports', ProCat.tor, '--tor-relay-ports',
      const ['pro.torRelayPortsAny'],
      title: _t('relayPorts.t'), desc: _t('relayPorts.d'), scope: ProScope.tor),
  ProSpec('tor-bridges-first', ProCat.tor, '--tor-bridges',
      const ['pro.torBridgesFirst'],
      title: _t('bridgesFirst.t'), desc: _t('bridgesFirst.d'),
      scope: ProScope.tor),
  ProSpec('tor-stall', ProCat.tor, 'AETHER_TOR_STALL_SECS',
      const ['pro.torStallSecs'],
      title: _t('torStall.t'), desc: _t('torStall.d'), scope: ProScope.tor),
  ProSpec('tor-country', ProCat.tor, 'AETHER_TOR_COUNTRY',
      const ['pro.torCountry'],
      title: _t('torCountry.t'), desc: _t('torCountry.d'), scope: ProScope.tor),
  ProSpec('tor-check', ProCat.tor, 'AETHER_TOR_CHECK', const ['pro.torCheck'],
      title: _t('torCheck.t'), desc: _t('torCheck.d'),
      risk: ProRisk.advanced, scope: ProScope.tor),
  ProSpec('tor-http', ProCat.tor, '--tor-http',
      const ['pro.torHttp', 'pro.torHttpPort'],
      title: _t('torHttp.t'), desc: _t('torHttp.d'), scope: ProScope.tor),
  ProSpec('psiphon-http', ProCat.psiphon, '--psiphon-http',
      const ['pro.psiphonHttp', 'pro.psiphonHttpPort'],
      title: _t('psiphonHttp.t'), desc: _t('psiphonHttp.d'),
      scope: ProScope.psiphon),
];

ProSpec proSpec(String id) =>
    [...kProSpecs, ...kFamilySpecs].firstWhere((p) => p.id == id);

Iterable<ProSpec> proSpecsOf(ProCat cat) =>
    [...kProSpecs, ...kFamilySpecs].where((p) => p.cat == cat);

// ---------------------------------------------------------------------------
// changed / reset (JSON-path based, against a fresh CoreSettings)
// ---------------------------------------------------------------------------

Object? _get(Map<String, dynamic> m, String path) {
  final dot = path.indexOf('.');
  if (dot < 0) return m[path];
  final sub = m[path.substring(0, dot)];
  return sub is Map ? sub[path.substring(dot + 1)] : null;
}

void _set(Map<String, dynamic> m, String path, Object? v) {
  final dot = path.indexOf('.');
  if (dot < 0) {
    m[path] = v;
    return;
  }
  final key = path.substring(0, dot);
  final sub = (m[key] as Map).cast<String, dynamic>();
  sub[path.substring(dot + 1)] = v;
  m[key] = sub;
}

final Map<String, dynamic> _defaults =
    jsonDecode(CoreSettings().encode()) as Map<String, dynamic>;

/// Whether [spec] differs from its default in [core].
bool proChanged(ProSpec spec, CoreSettings core) {
  final cur = jsonDecode(core.encode()) as Map<String, dynamic>;
  return spec.paths.any(
    (p) => jsonEncode(_get(cur, p)) != jsonEncode(_get(_defaults, p)),
  );
}

int proChangedCount(CoreSettings core, [Iterable<ProSpec>? specs]) =>
    (specs ?? kProSpecs).where((p) => proChanged(p, core)).length;

int proCatChangedCount(CoreSettings core, ProCat cat) =>
    proChangedCount(core, proSpecsOf(cat));

/// [core] with every path of [specs] put back to its default (a new
/// object; the caller swaps it into the store).
CoreSettings proReset(CoreSettings core, Iterable<ProSpec> specs) {
  final cur = jsonDecode(core.encode()) as Map<String, dynamic>;
  for (final spec in specs) {
    for (final p in spec.paths) {
      _set(cur, p, _get(_defaults, p));
    }
  }
  return CoreSettings.fromJson(cur);
}

/// Swaps [next] into the store and notifies (persistence saves it).
void proApply(ConnectionStore store, CoreSettings next) {
  store.coreSettings = next;
  store.updateCore((_) {});
}

/// The search: title, description and flag, case-insensitive, in the
/// current language.
List<ProSpec> proSearch(AppStrings s, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  return [
    for (final p in [...kProSpecs, ...kFamilySpecs])
      if (p.title(s).toLowerCase().contains(q) ||
          (p.desc?.call(s).toLowerCase().contains(q) ?? false) ||
          p.flag.toLowerCase().contains(q))
        p,
  ];
}

// ---------------------------------------------------------------------------
// where the user is (the selection the adapter would run)
// ---------------------------------------------------------------------------

class ProContext {
  ProContext._(this.aether, this.run, this.h2, this.core, [this.overlay]);

  factory ProContext.of(ConnectionStore store) {
    final sel = store.selectedProtocol;
    final core = store.coreSettings;
    if (sel == ProtocolId.lantern) {
      return ProContext._(false, null, false, core);
    }
    final overlay = sel.isTor || sel.isPsiphon ? sel : null;
    final leg = overlay == null
        ? sel
        : AetherArguments.legProtocolId(
            overlay.isTor ? core.torLegProtocol : core.psiphonLegProtocol,
          );
    return ProContext._(
      true,
      AetherArguments.runningLeg(leg, overlay),
      AetherArguments.runsHttp2(core, overlay),
      core,
      overlay,
    );
  }

  /// The selection runs the Aether core at all (not Lantern).
  final bool aether;

  /// The WARP leg the core runs (null: tor-only / psiphon-only).
  final ProtocolId? run;
  final bool h2;
  final CoreSettings core;

  /// The Tor / Psiphon family member, when one is selected.
  final ProtocolId? overlay;

  bool get _masque =>
      run == ProtocolId.masque || run == ProtocolId.gool || run == ProtocolId.mim;

  bool active(ProScope scope) {
    if (!aether) return false;
    return switch (scope) {
      ProScope.any => true,
      ProScope.warp => run != null,
      ProScope.gool => run == ProtocolId.gool,
      ProScope.goolClassic => run == ProtocolId.goolClassic,
      ProScope.mim => run == ProtocolId.mim,
      ProScope.wgLegs =>
        run == ProtocolId.wireguard || run == ProtocolId.goolClassic,
      ProScope.masqueLegs => _masque,
      ProScope.h3 => _masque && !h2,
      ProScope.h2 => _masque && h2,
      ProScope.echAuto => core.echMode == EchMode.auto,
      ProScope.team => run != null && core.pro.ztTeamName != null,
      ProScope.tor => overlay?.isTor ?? false,
      ProScope.psiphon => overlay?.isPsiphon ?? false,
    };
  }
}

/// The scope's plain-language label (null for [ProScope.any]).
String? proScopeLabel(AppStrings s, ProScope scope) => switch (scope) {
  ProScope.any => null,
  ProScope.warp => s.pro('scopeWarp'),
  ProScope.gool => s.pro('scopeGool'),
  ProScope.goolClassic => s.pro('scopeGoolClassic'),
  ProScope.mim => s.pro('scopeMim'),
  ProScope.wgLegs => s.pro('scopeWg'),
  ProScope.masqueLegs => s.pro('scopeMasque'),
  ProScope.h3 => s.pro('scopeH3'),
  ProScope.h2 => s.pro('scopeH2'),
  ProScope.echAuto => s.pro('scopeEchAuto'),
  ProScope.team => s.pro('scopeTeam'),
  ProScope.tor => s.pro('scopeTor'),
  ProScope.psiphon => s.pro('scopePsiphon'),
};

// ---------------------------------------------------------------------------
// categories (hub rows)
// ---------------------------------------------------------------------------

typedef ProCatInfo = ({String icon, String titleKey, String descKey});

const Map<ProCat, ProCatInfo> kProCats = <ProCat, ProCatInfo>{
  ProCat.net: (icon: AppAssets.iconWifi, titleKey: 'catNet', descKey: 'catNetD'),
  ProCat.hops: (icon: AppAssets.iconSwap1, titleKey: 'catHops', descKey: 'catHopsD'),
  ProCat.masque: (icon: AppAssets.iconShuffle1, titleKey: 'catMasque', descKey: 'catMasqueD'),
  ProCat.tls: (icon: AppAssets.iconLock1, titleKey: 'catTls', descKey: 'catTlsD'),
  ProCat.tlsLab: (icon: AppAssets.iconScan1, titleKey: 'lab.t', descKey: 'lab.d'),
  ProCat.zt: (icon: AppAssets.iconShieldStar, titleKey: 'catZt', descKey: 'catZtD'),
  ProCat.api: (icon: AppAssets.iconWebsite, titleKey: 'catApi', descKey: 'catApiD'),
  ProCat.perf: (icon: AppAssets.iconGraphUp, titleKey: 'catPerf', descKey: 'catPerfD'),
  ProCat.diag: (icon: AppAssets.iconActivity4, titleKey: 'catDiag', descKey: 'catDiagD'),
};

/// The masked core command for the current selection (the hub's preview).
/// Secrets (`--access-secret`, `--access-token`, proxy credentials) are
/// replaced with `****`.
({List<String> args, Map<String, String> env})? proCommandPreview(
  ConnectionStore store,
) {
  final sel = store.selectedProtocol;
  if (sel == ProtocolId.lantern) return null;
  final core = store.coreSettings;
  final overlay = sel.isTor || sel.isPsiphon ? sel : null;
  final leg = overlay == null
      ? sel
      : AetherArguments.legProtocolId(
          overlay.isTor ? core.torLegProtocol : core.psiphonLegProtocol,
        );
  final args = AetherArguments.build(
    protocol: leg,
    chain: overlay,
    scanSpeed: store.scanSpeed,
    core: core,
    filesDir: '<app>',
    nativeLibraryDir: '<lib>',
  );
  const secretFlags = {'--access-secret', '--access-token', '--ech'};
  final masked = <String>[];
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    final prev = i > 0 ? args[i - 1] : '';
    if (secretFlags.contains(prev) && !(prev == '--ech' && a == 'auto')) {
      masked.add('****');
    } else {
      // user:pass@ inside proxy URLs.
      masked.add(a.replaceAllMapped(
        RegExp(r'^([a-z0-9]+://)[^@/\s]+@'),
        (m) => '${m[1]}****@',
      ));
    }
  }
  return (args: masked, env: AetherArguments.proEnv(core));
}
