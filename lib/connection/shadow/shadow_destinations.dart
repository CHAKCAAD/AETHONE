/// Shadow Mode — the controlled, neutral test destinations
/// (docs/shadow-mode.md §5.2).
///
/// Rules:
///  * ONLY these fixed public endpoints are ever probed. Shadow never uses
///    the user's browsing history, their domains, DNS cache or traffic.
///  * Every endpoint is an operating-system connectivity check or a CDN
///    trace that millions of devices hit every day: a probe is
///    indistinguishable from an OS captive-portal check.
///  * Each endpoint has a KNOWN answer, so a captive portal, a block page
///    or an injected response is detected ([FailureClass.badResponse])
///    instead of counted as success.
///  * Endpoints of DIFFERENT operators are mixed in one round, so one
///    operator's outage is recognised as a destination outage, not a
///    route failure.
///  * Plain HTTP on port 80 keeps the exchange to well under 2 KB; the
///    request travels INSIDE the route's engine (the engine resolves the
///    name, ATYP=domain), so no local DNS query is made.
library;

/// The category of a destination.
enum DestinationCategory {
  /// An OS connectivity check that answers a fixed tiny response.
  connectivityCheck,

  /// A CDN trace that reports the exit (used for path attestation).
  cdnTrace,
}

/// How a response is judged.
enum ExpectedResponse {
  /// HTTP status 204 with no body.
  status204,

  /// HTTP 200 whose body contains [ShadowDestination.bodyMarker].
  status200WithMarker,
}

class ShadowDestination {
  const ShadowDestination({
    required this.id,
    required this.host,
    required this.path,
    required this.category,
    required this.operator,
    required this.expected,
    this.port = 80,
    this.bodyMarker,
  });

  final String id;
  final String host;
  final int port;
  final String path;
  final DestinationCategory category;

  /// Who runs it — two destinations of one operator are not independent.
  final String operator;
  final ExpectedResponse expected;
  final String? bodyMarker;

  /// The whole request (tiny, no cookies, no identifiers).
  String get request => 'GET $path HTTP/1.1\r\n'
      'Host: $host\r\n'
      'User-Agent: aethone-shadow/1\r\n'
      'Accept: */*\r\n'
      'Connection: close\r\n'
      '\r\n';

  /// True when [status]/[body] is the endpoint's known answer.
  bool accepts(int status, String body) => switch (expected) {
        ExpectedResponse.status204 => status == 204,
        ExpectedResponse.status200WithMarker =>
          status == 200 && body.contains(bodyMarker ?? ''),
      };
}

abstract final class ShadowDestinations {
  static const gstatic204 = ShadowDestination(
    id: 'gstatic-204',
    host: 'connectivitycheck.gstatic.com',
    path: '/generate_204',
    category: DestinationCategory.connectivityCheck,
    operator: 'google',
    expected: ExpectedResponse.status204,
  );

  static const cloudflare204 = ShadowDestination(
    id: 'cf-204',
    host: 'cp.cloudflare.com',
    path: '/generate_204',
    category: DestinationCategory.connectivityCheck,
    operator: 'cloudflare',
    expected: ExpectedResponse.status204,
  );

  static const msftConnectTest = ShadowDestination(
    id: 'msft-ncsi',
    host: 'www.msftconnecttest.com',
    path: '/connecttest.txt',
    category: DestinationCategory.connectivityCheck,
    operator: 'microsoft',
    expected: ExpectedResponse.status200WithMarker,
    bodyMarker: 'Microsoft Connect Test',
  );

  static const appleHotspot = ShadowDestination(
    id: 'apple-hotspot',
    host: 'captive.apple.com',
    path: '/hotspot-detect.html',
    category: DestinationCategory.connectivityCheck,
    operator: 'apple',
    expected: ExpectedResponse.status200WithMarker,
    bodyMarker: 'Success',
  );

  /// The same host and path the adapter's own health trace uses
  /// (TunnelProbe.traceHost) — its `warp=` / `loc=` fields attest the path.
  static const cloudflareTrace = ShadowDestination(
    id: 'cf-trace',
    host: 'www.cloudflare.com',
    path: '/cdn-cgi/trace',
    category: DestinationCategory.cdnTrace,
    operator: 'cloudflare',
    expected: ExpectedResponse.status200WithMarker,
    bodyMarker: 'fl=',
  );

  static const List<ShadowDestination> all = [
    cloudflareTrace,
    gstatic204,
    cloudflare204,
    msftConnectTest,
    appleHotspot,
  ];

  static ShadowDestination? byId(String id) {
    for (final d in all) {
      if (d.id == id) return d;
    }
    return null;
  }

  /// The connectivity checks rotated through rounds (the trace is always
  /// included separately as the attestation probe).
  static const List<ShadowDestination> rotation = [
    gstatic204,
    msftConnectTest,
    cloudflare204,
    appleHotspot,
  ];

  /// One round's destinations: the trace + [extra] connectivity checks of
  /// DIFFERENT operators, rotated by [round] so every endpoint is visited
  /// over time without hitting all of them every time.
  static List<ShadowDestination> forRound(int round, {int extra = 2}) {
    final out = <ShadowDestination>[cloudflareTrace];
    final used = <String>{cloudflareTrace.operator};
    var i = 0;
    while (out.length < 1 + extra && i < rotation.length * 2) {
      final d = rotation[(round + i) % rotation.length];
      i++;
      if (used.add(d.operator)) out.add(d);
    }
    return out;
  }

  /// Upper bound of the bytes one destination probe moves (request +
  /// response headers/body, SOCKS handshake), used for the data budget.
  static const int bytesPerProbeEstimate = 2048;
}
