/// Psiphon CDN-only scanner — WHAT is scanned and how an answer is judged.
///
/// The pinned psiphon (CluvexStudio fork @2956a96, frontedMeekCDNScan.go)
/// dials a scanned edge as: TCP to `IP:443`, TLS with ALPN `http/1.1`
/// presenting the chosen SNI (or none), the certificate accepted when it is
/// valid for the SNI, the IP or one of Akamai's own names
/// (`a248.e.akamai.net`, `*.akamaized.net`, `*.akamaihd.net`,
/// `www.akamai.com`), then meek over HTTP/1.1 with the server entry's own
/// fronted Host. So an edge is worth giving the core when
///  1. it completes that TLS handshake for an SNI the local network lets
///     through, with a certificate the core accepts, and
///  2. it is an edge of a CDN that still routes a foreign Host header
///     (domain fronting) — Akamai and bunny.net do; Cloudflare, CloudFront,
///     Fastly and Google block it (docs/psiphon-cdn-scanner.md).
///
/// Two families are scanned. Every IP is paired with every SNI by the core
/// (plus one try without SNI), so the scanner writes ONE short SNI list that
/// suits the edges it found.
library;

import 'package:flutter/foundation.dart';

part 'cdn_edge_data.dart';

enum CdnFamily { akamai, bunny }

/// Where a candidate address came from (the sampler keeps a running hit
/// rate per source and spends more probes on the sources that answer).
enum CdnSource {
  /// A known Akamai edge (psiphon's curated + legacy overrides).
  akamaiSeed,

  /// Another address in a known edge's /24 (edges cluster).
  akamaiNeighbor,

  /// psiphon's own "psiphon-akamai" blocks.
  akamaiPsiphon,

  /// The wider Akamai address space (AS20940).
  akamaiBroad,

  /// bunny.net's published edge servers.
  bunnyEdge,
}

extension CdnSourceFamily on CdnSource {
  CdnFamily get family =>
      this == CdnSource.bunnyEdge ? CdnFamily.bunny : CdnFamily.akamai;
}

@immutable
class CdnFamilySpec {
  const CdnFamilySpec({
    required this.family,
    required this.snis,
    required this.httpHost,
    required this.serverSignature,
    required this.coreSets,
    required this.label,
  });

  final CdnFamily family;

  /// The server names tried, most promising first. Akamai answers any SNI
  /// with its own `a248.e.akamai.net` certificate — which the core accepts
  /// — so local names that a whitelist-only network still lets through
  /// (psiphon's curated field list) are worth trying there. Bunny's
  /// certificate only covers its own names.
  final List<String> snis;

  /// The Host header of the check request: a name the CDN routes by Host
  /// whatever the SNI was (a fronted request when the SNI is another name),
  /// so a reply proves the edge serves fronted Hosts — what meek needs.
  final String httpHost;

  /// A lower-case fragment the edge's `Server:` header must carry.
  final String serverSignature;

  /// The psiphon built-in edge lists of this family
  /// (`--psiphon-cdn-sets`). Reference only: apply leaves the sets empty.
  final List<String> coreSets;

  /// Short label shown on a result row.
  final String label;
}

/// The names the core always accepts (frontedMeekCDNScan.go
/// makeFrontedMeekCDNScanVerifyServerNames).
const List<String> kCoreAkamaiCertNames = [
  'a248.e.akamai.net',
  'a.akamaized.net',
  'a.akamaized-staging.net',
  'a.akamaihd.net',
  'a.akamaihd-staging.net',
  'www.akamai.com',
];

const CdnFamilySpec kAkamaiSpec = CdnFamilySpec(
  family: CdnFamily.akamai,
  snis: [
    // Akamai's own fronting names — the classic meek fronts.
    'a248.e.akamai.net',
    'a.akamaized.net',
    'a.akamaihd.net',
    'www.akamai.com',
    // Local names from psiphon's curated field list: on a network that
    // only lets domestic names through, these still reach the edge (it
    // answers with its own a248 certificate, which the core accepts).
    'digikala.com',
    'aparat.com',
    'snapp.ir',
    'varzesh3.com',
  ],
  // Akamai's own fronting name: every edge answers it from AkamaiGHost
  // (www.akamai.com sits behind a bot wall that drops the Server header).
  httpHost: 'a248.e.akamai.net',
  serverSignature: 'akamaighost',
  coreSets: ['psiphon-akamai', 'curated-fronting', 'legacy-android-overrides'],
  label: 'Akamai',
);

const CdnFamilySpec kBunnySpec = CdnFamilySpec(
  family: CdnFamily.bunny,
  snis: ['b-cdn.net'],
  // A bunny pull zone psiphon's fork lists for its bunny fronting.
  httpHost: 'megram-supg-instem.b-cdn.net',
  serverSignature: 'bunnycdn',
  coreSets: ['psiphon-bunny'],
  label: 'Bunny',
);

CdnFamilySpec cdnSpecOf(CdnFamily f) =>
    f == CdnFamily.akamai ? kAkamaiSpec : kBunnySpec;

/// True when a certificate name ([certName], possibly `*.wildcard`)
/// covers the concrete [host] — a TLS wildcard covers exactly one label.
bool cdnCertCovers(String certName, String host) {
  final c = certName.toLowerCase().trim();
  final h = host.toLowerCase().trim();
  if (c.isEmpty || h.isEmpty) return false;
  if (c == h) return true;
  if (c.startsWith('*.')) {
    final suffix = c.substring(1); // ".akamaihd.net"
    if (!h.endsWith(suffix)) return false;
    final head = h.substring(0, h.length - suffix.length);
    return head.isNotEmpty && !head.contains('.');
  }
  return false;
}

/// The core's own rule: a certificate is accepted when it covers the SNI
/// or any of Akamai's names (frontedMeekCDNScan.go adds them for every
/// scanned edge, whatever its CDN).
bool cdnCertAccepted(String sni, Iterable<String> certNames) {
  final hosts = [if (sni.isNotEmpty) sni, ...kCoreAkamaiCertNames];
  for (final name in certNames) {
    for (final h in hosts) {
      if (cdnCertCovers(name, h)) return true;
    }
  }
  return false;
}
