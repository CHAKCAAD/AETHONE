/// Aether Pro settings — the rest of the pinned core's configuration
/// surface (Aether v2.5.0, cli.rs USAGE + parser), exposed in the core
/// page's Pro mode (owner: «همه چیزی که هسته برای تنظیم ارائه میده رو
/// اضافه کن … به شکلی که برای کاربر قابل فهم تر و ساده تر باشه»).
///
/// Every field here is NEW in blob schema 4 and lives under the blob's
/// `pro` key, so a 1.0.6 build (blob v3 reader) ignores it. Every field's
/// default is the CORE's own default, and [AetherArguments] folds a field
/// ONLY when it differs from that default and only on the
/// protocol/transport/overlay where the core reads it — a fresh object
/// adds nothing to the argument list or the environment.
///
/// Values are validated here (pure functions mirroring the core's own
/// parsers, cited per function) and an invalid value is never folded: the
/// core refuses to start on a malformed value of most of these options
/// (tls.rs check_tls_options, account.rs check_api_settings, nat64.rs
/// check_setting, modes/endpoints.rs nested_endpoints_of).
library;

import 'dart:io' show InternetAddress, InternetAddressType;

import 'core_settings.dart' show isValidPeer, isValidSni, normalizeSni;

/// `--nat64` beyond the main wheel (nat64.rs parse): follow the main
/// page's pick (auto / one country), always dial directly (`off`), a list
/// of countries, or the user's own /96 prefixes.
enum Nat64ProMode { follow, off, countries, prefixes }

/// The countries nat64.rs carries public NAT64 prefixes for (PUBLIC).
const List<String> kNat64Countries = <String>['NL', 'GB', 'FI', 'US'];

/// `--opener` (opener.rs choices): auto (default) | stun | quic-v2 | off.
enum MasqueOpener { auto, stun, quicV2, off }

String openerValue(MasqueOpener o) => switch (o) {
  MasqueOpener.auto => 'auto',
  MasqueOpener.stun => 'stun',
  MasqueOpener.quicV2 => 'quic-v2',
  MasqueOpener.off => 'off',
};

/// `--tls-alps` (tls.rs alps_new_codepoint): none (not passed) | new | old.
enum TlsAlps { none, current, legacy }

String? tlsAlpsValue(TlsAlps a) => switch (a) {
  TlsAlps.none => null,
  TlsAlps.current => 'new',
  TlsAlps.legacy => 'old',
};

/// `--tor-relays` (bridges.rs relay_policy): auto (default, alongside
/// bridgedb), only, off; a count rides on auto / only.
enum TorRelayMode { auto, only, off }

/// Default loopback ports the Tor / Psiphon HTTP CONNECT fronts propose.
/// The Tor front's default moved from 1824 to 1826 in Fox cycle 2 (owner
/// decision, M4.3): 1824 is Fox's fixed SOCKS port ([kFoxSocksPort]). A
/// stored value is NEVER rewritten on load — see [TorHttpPortOrigin] and
/// [resolveStoredTorHttpPort] for the provenance-aware migration.
const int kDefaultTorHttpPort = 1826;
const int kDefaultPsiphonHttpPort = 1825;

/// The Fox engine's fixed loopback SOCKS5 port (owner decision, Fox cycle 2).
/// Mirrors `FoxPorts.FOX_SOCKS` in android/.../fox/FoxPorts.kt (a JVM test
/// pins the two together). Never 1823: that is [kDefaultHttpProxyPort].
const int kFoxSocksPort = 1824;

/// The Tor HTTP front's pre-cycle-2 default, now Fox's port (see
/// [kFoxSocksPort]). A stored legacy value equal to it can not be told apart
/// from a user who typed 1824, so it is kept as [TorHttpPortOrigin.legacy]
/// and resolved at runtime (front not started + visible notice), never
/// silently rewritten.
const int kLegacyTorHttpPort = 1824;

/// Port plan 2 (M4.3): where the stored Tor HTTP front port came from.
/// Persisted in the pro map as `torHttpPortOrigin`; a blob without the key
/// predates port plan 2 (any build before M4.3, or an older build that
/// re-saved the blob after a downgrade — older `toJson` drops unknown keys).
enum TorHttpPortOrigin {
  /// Never edited by the user: the value FOLLOWS this build's
  /// [kDefaultTorHttpPort] (so a default move is not a user-setting change).
  appDefault('default'),

  /// Typed by the user: kept exactly, whatever this build's default is.
  user('user'),

  /// Carried over from a pre-plan-2 blob holding the old default
  /// [kLegacyTorHttpPort]: provenance unknown. Kept as stored; the Tor page
  /// names the conflict and offers an explicit one-tap fix.
  legacy('legacy');

  const TorHttpPortOrigin(this.wire);

  /// The persisted spelling.
  final String wire;

  static TorHttpPortOrigin? parse(Object? raw) {
    for (final o in values) {
      if (o.wire == raw) return o;
    }
    return null;
  }
}

/// The provenance-aware load of the Tor HTTP front port (pure; the only
/// place the 1824 → 1826 move is decided). [storedPort] is the stored value
/// after range clamping (null = absent or not an int); [storedOrigin] the
/// raw `torHttpPortOrigin` value (null = absent).
///
/// | stored origin | stored port      | result                                   |
/// |---------------|------------------|------------------------------------------|
/// | default       | any              | (kDefaultTorHttpPort, default)           |
/// | user          | p                | (p, user) — never touched                |
/// | legacy        | p                | (p, legacy) — sticky until the user acts |
/// | absent/unknown| absent           | (kDefaultTorHttpPort, default)           |
/// | absent/unknown| 1824 (old default)| (1824, legacy) — NOT rewritten          |
/// | absent/unknown| any other p      | (p, user) — must have been typed         |
///
/// Idempotent: feeding a result back (as [TorHttpPortOrigin.wire]) returns
/// the same pair.
({int port, TorHttpPortOrigin origin}) resolveStoredTorHttpPort({
  required int? storedPort,
  required Object? storedOrigin,
}) {
  final origin = TorHttpPortOrigin.parse(storedOrigin);
  switch (origin) {
    case TorHttpPortOrigin.appDefault:
      return (port: kDefaultTorHttpPort, origin: TorHttpPortOrigin.appDefault);
    case TorHttpPortOrigin.user:
    case TorHttpPortOrigin.legacy:
      if (storedPort == null) {
        return (
          port: kDefaultTorHttpPort,
          origin: TorHttpPortOrigin.appDefault,
        );
      }
      return (port: storedPort, origin: origin!);
    case null:
      if (storedPort == null) {
        return (
          port: kDefaultTorHttpPort,
          origin: TorHttpPortOrigin.appDefault,
        );
      }
      if (storedPort == kLegacyTorHttpPort) {
        return (port: storedPort, origin: TorHttpPortOrigin.legacy);
      }
      return (port: storedPort, origin: TorHttpPortOrigin.user);
  }
}

/// Why a loopback HTTP front port is not passed to the core (null = it is).
enum LocalPortIssue {
  /// Fox's fixed SOCKS port ([kFoxSocksPort]).
  foxReserved,

  /// One of the app's other fixed engine ports (1819..1822).
  appReserved,

  /// Outside 1024..65535.
  outOfRange,

  /// Equal to the main `--http-proxy` port.
  clashesHttpProxy,
}

/// The issue of a Tor / Psiphon HTTP front [port] next to the main HTTP
/// proxy port [httpProxyPort] (mirrors exactly what the adapter refuses to
/// pass: [isValidHttpProxyPort] and `!= httpProxyPort`).
LocalPortIssue? localFrontPortIssue(int port, int httpProxyPort) {
  if (port == kFoxSocksPort) return LocalPortIssue.foxReserved;
  if (kReservedLocalPorts.contains(port)) return LocalPortIssue.appReserved;
  if (port < 1024 || port > 65535) return LocalPortIssue.outOfRange;
  if (port == httpProxyPort) return LocalPortIssue.clashesHttpProxy;
  return null;
}

/// `host:port` for AETHER_TOR_CHECK (tor.rs proof_target).
bool isValidHostPort(String raw) {
  final v = raw.trim();
  final colon = v.lastIndexOf(':');
  if (colon <= 0) return false;
  final host = v.substring(0, colon);
  final port = int.tryParse(v.substring(colon + 1));
  if (port == null || port < 1 || port > 65535) return false;
  return isValidSni(host) || InternetAddress.tryParse(host) != null;
}

/// `--perf` (sysprofile.rs detect_tier): auto = not passed.
enum PerfProfile { auto, low, medium, high }

/// The app's fixed loopback ports (SOCKS, tor-bind, psiphon-bind, Lantern,
/// Fox) a user `--http-proxy` / `--tor-http` / `--psiphon-http` port may
/// never take.
const Set<int> kReservedLocalPorts = <int>{
  1819,
  1820,
  1821,
  1822,
  kFoxSocksPort,
};

/// The default HTTP CONNECT port the Pro page proposes (free of the fixed
/// ports above; it is NOT Fox's port).
const int kDefaultHttpProxyPort = 1823;

// ---------------------------------------------------------------------------
// Validation (pure; each mirrors the core's own parser)
// ---------------------------------------------------------------------------

/// `ip:port` the way modes/endpoints.rs parse_endpoint (Rust SocketAddr)
/// takes it — IPv4 `a.b.c.d:port` or IPv6 `[addr]:port`.
bool isValidEndpoint(String raw) => isValidPeer(raw);

String? _endpointIp(String raw) {
  final v = raw.trim();
  if (v.startsWith('[')) return v.substring(1, v.indexOf(']'));
  return v.substring(0, v.lastIndexOf(':'));
}

/// A classic-gool / MIM hop pair: each one valid when given, and the two
/// different addresses (endpoints.rs checked(): SameEdge refuses equal IPs).
enum HopPairError { outerInvalid, innerInvalid, sameAddress }

HopPairError? hopPairError(String outer, String inner) {
  final o = outer.trim();
  final i = inner.trim();
  if (o.isNotEmpty && !isValidEndpoint(o)) return HopPairError.outerInvalid;
  if (i.isNotEmpty && !isValidEndpoint(i)) return HopPairError.innerInvalid;
  if (o.isNotEmpty && i.isNotEmpty) {
    final a = InternetAddress.tryParse(_endpointIp(o)!);
    final b = InternetAddress.tryParse(_endpointIp(i)!);
    if (a != null && b != null && a == b) return HopPairError.sameAddress;
  }
  return null;
}

/// A local port the app may hand to `--http-proxy 127.0.0.1:<port>`.
bool isValidHttpProxyPort(int port) =>
    port >= 1024 && port <= 65535 && !kReservedLocalPorts.contains(port);

/// One `--nat64` /96 prefix (nat64.rs parse_prefix): an IPv6 address,
/// optionally bracketed, optionally followed by `/96` (no other length).
bool isValidNat64Prefix(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return false;
  final slash = t.indexOf('/');
  var addr = slash < 0 ? t : t.substring(0, slash);
  if (slash >= 0 && t.substring(slash + 1).trim() != '96') return false;
  addr = addr.trim();
  if (addr.startsWith('[')) addr = addr.substring(1);
  if (addr.endsWith(']')) addr = addr.substring(0, addr.length - 1);
  final ip = InternetAddress.tryParse(addr);
  return ip != null && ip.type == InternetAddressType.IPv6;
}

/// The prefix list split on commas / whitespace / newlines (empty items
/// dropped).
List<String> splitNat64Prefixes(String raw) => raw
    .split(RegExp(r'[,\s]+'))
    .map((e) => e.trim())
    .where((e) => e.isNotEmpty)
    .toList();

bool isValidNat64PrefixList(String raw) {
  final items = splitNat64Prefixes(raw);
  return items.isNotEmpty && items.every(isValidNat64Prefix);
}

/// zerotrust.rs normalize_team: a team name (or its
/// `<team>.cloudflareaccess.com` URL) → the bare name; null when unusable.
String? normalizeTeam(String raw) {
  var v = raw.trim().toLowerCase();
  if (v.isEmpty) return null;
  for (final p in const ['https://', 'http://']) {
    if (v.startsWith(p)) v = v.substring(p.length);
  }
  while (v.endsWith('/')) {
    v = v.substring(0, v.length - 1);
  }
  v = v.split('/').first;
  const suffix = 'cloudflareaccess.com';
  if (v.endsWith(suffix)) {
    v = v.substring(0, v.length - suffix.length);
    while (v.endsWith('.')) {
      v = v.substring(0, v.length - 1);
    }
  }
  if (v.isEmpty) return null;
  if (!RegExp(r'^[a-z0-9_-]+$').hasMatch(v)) return null;
  return v;
}

/// zerotrust.rs looks_like_jwt: three non-empty base64url segments, at
/// least 32 characters.
bool looksLikeJwt(String raw) {
  final t = raw.trim();
  if (t.length < 32) return false;
  final parts = t.split('.');
  if (parts.length != 3 || parts.any((p) => p.isEmpty)) return false;
  return RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(t);
}

/// A free-form credential the core reads verbatim (service-token id /
/// secret): non-empty, one line, no spaces.
bool isValidCredential(String raw) {
  final t = raw.trim();
  return t.isNotEmpty && !RegExp(r'\s').hasMatch(t);
}

/// account.rs api_name_of: a domain name, never an address.
bool isValidApiName(String raw) => isValidSni(raw);

/// account.rs api_address (dns::host_and_port): an IP address or domain
/// name, `:port` optional (IPv6 then bracketed).
bool isValidApiAddress(String raw) {
  final v = raw.trim();
  if (v.isEmpty) return false;
  String host = v;
  String? port;
  if (v.startsWith('[')) {
    final close = v.indexOf(']');
    if (close < 0) return false;
    host = v.substring(1, close);
    final rest = v.substring(close + 1);
    if (rest.isNotEmpty) {
      if (!rest.startsWith(':')) return false;
      port = rest.substring(1);
    }
    final ip = InternetAddress.tryParse(host);
    if (ip == null || ip.type != InternetAddressType.IPv6) return false;
  } else {
    final colons = ':'.allMatches(v).length;
    if (colons > 1) {
      // A bare IPv6 address without a port.
      final ip = InternetAddress.tryParse(v);
      return ip != null && ip.type == InternetAddressType.IPv6;
    }
    if (colons == 1) {
      host = v.substring(0, v.indexOf(':'));
      port = v.substring(v.indexOf(':') + 1);
    }
    if (InternetAddress.tryParse(host) == null && !isValidSni(host)) {
      return false;
    }
  }
  if (port != null) {
    final n = int.tryParse(port);
    if (n == null || n < 1 || n > 65535 || '$n' != port) return false;
  }
  return true;
}

// ---- TLS fingerprint lists (tls.rs; BoringSSL names) ----

/// Group names BoringSSL takes in `--tls-groups` (with the OpenSSL-style
/// aliases tls.rs's own tests use: x25519, prime256v1), mapped to one
/// canonical name so key shares can be matched against the groups.
const Map<String, String> kTlsGroups = <String, String>{
  'P-256': 'P-256',
  'prime256v1': 'P-256',
  'P-384': 'P-384',
  'secp384r1': 'P-384',
  'P-521': 'P-521',
  'secp521r1': 'P-521',
  'X25519': 'X25519',
  'x25519': 'X25519',
  'X25519MLKEM768': 'X25519MLKEM768',
};

/// The core's own groups (tls.rs CHROME_GROUPS).
const String kChromeGroups = 'P-256:X25519:P-384';

/// TLS 1.3 suites by standard name (tls.rs tls13_cipher_ids).
const Set<String> kTls13Ciphers = <String>{
  'TLS_AES_128_GCM_SHA256',
  'TLS_AES_256_GCM_SHA384',
  'TLS_CHACHA20_POLY1305_SHA256',
};

/// Signature algorithms by BoringSSL name (SSL_get_signature_algorithm_name;
/// rsa_pkcs1_md5_sha1 is refused by tls.rs).
const Set<String> kTlsSigalgs = <String>{
  'rsa_pkcs1_sha1',
  'rsa_pkcs1_sha256',
  'rsa_pkcs1_sha384',
  'rsa_pkcs1_sha512',
  'ecdsa_sha1',
  'ecdsa_secp256r1_sha256',
  'ecdsa_secp384r1_sha384',
  'ecdsa_secp521r1_sha512',
  'rsa_pss_rsae_sha256',
  'rsa_pss_rsae_sha384',
  'rsa_pss_rsae_sha512',
  'ed25519',
  'mldsa44',
  'mldsa65',
  'mldsa87',
};

/// Certificate compression algorithms (tls.rs CERT_COMPRESSIONS).
const List<String> kTlsCertCompressions = <String>['zlib', 'brotli', 'zstd'];

/// BoringSSL TLS 1.2 cipher names and rule keywords a strict cipher string
/// takes (ssl_cipher.cc kCiphers + kCipherAliases). A token is an optional
/// `!`/`-`/`+` prefix and one or more of these joined by `+`.
const Set<String> kTls12CipherWords = <String>{
  'ECDHE-ECDSA-AES128-GCM-SHA256',
  'ECDHE-RSA-AES128-GCM-SHA256',
  'ECDHE-ECDSA-AES256-GCM-SHA384',
  'ECDHE-RSA-AES256-GCM-SHA384',
  'ECDHE-ECDSA-CHACHA20-POLY1305',
  'ECDHE-RSA-CHACHA20-POLY1305',
  'ECDHE-ECDSA-AES128-SHA',
  'ECDHE-RSA-AES128-SHA',
  'ECDHE-ECDSA-AES256-SHA',
  'ECDHE-RSA-AES256-SHA',
  'AES128-GCM-SHA256',
  'AES256-GCM-SHA384',
  'AES128-SHA',
  'AES256-SHA',
  'DES-CBC3-SHA',
  'ALL',
  'DEFAULT',
  'HIGH',
  'FIPS',
  'kRSA',
  'RSA',
  'kECDHE',
  'kEECDH',
  'ECDHE',
  'EECDH',
  'kPSK',
  'aRSA',
  'aECDSA',
  'ECDSA',
  'aPSK',
  'PSK',
  '3DES',
  'AES128',
  'AES256',
  'AES',
  'AESGCM',
  'CHACHA20',
  'SHA1',
  'SHA',
  'SHA256',
  'SHA384',
  'TLSv1',
  'TLSv1.2',
  'SSLv3',
};

List<String>? _colonList(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return null;
  final items = t.split(':');
  if (items.any((e) => e.isEmpty)) return const [];
  return items;
}

bool isValidTls12Ciphers(String raw) {
  final items = _colonList(raw);
  if (items == null || items.isEmpty) return false;
  for (final item in items) {
    var w = item;
    if (w.startsWith('!') || w.startsWith('-') || w.startsWith('+')) {
      w = w.substring(1);
    }
    if (w.isEmpty) return false;
    if (!w.split('+').every(kTls12CipherWords.contains)) return false;
  }
  return true;
}

bool isValidTls13Ciphers(String raw) {
  final items = _colonList(raw);
  if (items == null || items.isEmpty) return false;
  return items.every(kTls13Ciphers.contains) &&
      items.toSet().length == items.length;
}

bool isValidTlsGroups(String raw) {
  final items = _colonList(raw);
  if (items == null || items.isEmpty) return false;
  if (!items.every(kTlsGroups.containsKey)) return false;
  final canon = items.map((e) => kTlsGroups[e]!).toList();
  return canon.toSet().length == canon.length;
}

/// tls.rs set_key_shares: each one of the groups, in their order, once.
bool isValidTlsKeyShares(String raw, String groups) {
  final items = _colonList(raw);
  if (items == null || items.isEmpty) return false;
  if (!items.every(kTlsGroups.containsKey)) return false;
  final g = (groups.trim().isEmpty || !isValidTlsGroups(groups)
          ? kChromeGroups
          : groups.trim())
      .split(':')
      .map((e) => kTlsGroups[e]!)
      .toList();
  var last = -1;
  for (final item in items) {
    final at = g.indexOf(kTlsGroups[item]!);
    if (at <= last) return false; // not a group, out of order, or twice
    last = at;
  }
  return true;
}

bool isValidTlsSigalgs(String raw) {
  final items = _colonList(raw);
  if (items == null || items.isEmpty) return false;
  return items.every(kTlsSigalgs.contains) &&
      items.toSet().length == items.length;
}

bool isValidTlsCertCompression(String raw) {
  final items = _colonList(raw);
  if (items == null || items.isEmpty) return false;
  return items.every(kTlsCertCompressions.contains) &&
      items.toSet().length == items.length;
}

/// tls.rs trust_anchor_ids: relative OIDs in dotted decimal, `:`-separated,
/// no empty arc, no leading zero, each arc a u64.
bool isValidTlsTrustAnchors(String raw) {
  final items = _colonList(raw);
  if (items == null || items.isEmpty) return false;
  for (final id in items) {
    for (final arc in id.split('.')) {
      if (arc.isEmpty || !RegExp(r'^[0-9]+$').hasMatch(arc)) return false;
      if (arc.length > 1 && arc.startsWith('0')) return false;
      if (arc.length > 19) return false;
      if (BigInt.parse(arc) > BigInt.parse('18446744073709551615')) {
        return false;
      }
    }
  }
  return true;
}

/// tls.rs server_padding: 0 to 65535.
bool isValidTlsServerPadding(String raw) {
  final t = raw.trim();
  final n = int.tryParse(t);
  return n != null && '$n' == t && n >= 0 && n <= 65535;
}

// ---------------------------------------------------------------------------
// TLS fingerprint presets (tls.rs, the ClientHello captures its own tests
// pin: `the_client_hello_carries_the_extensions_of_the_options`)
// ---------------------------------------------------------------------------

enum TlsPreset { chromeDefault, fullerChrome, chromeModern, chrome120, firefox, custom }

/// Chrome's signature algorithms of October 2026 (tls.rs test CHROME_SIGALGS).
const String kChromeSigalgs =
    'mldsa44:mldsa65:mldsa87:ecdsa_secp256r1_sha256:rsa_pss_rsae_sha256:'
    'rsa_pkcs1_sha256:ecdsa_secp384r1_sha384:rsa_pss_rsae_sha384:'
    'rsa_pkcs1_sha384:rsa_pss_rsae_sha512:rsa_pkcs1_sha512';

/// Chrome 120's eight (tls.rs test CHROME_120_SIGALGS).
const String kChrome120Sigalgs =
    'ecdsa_secp256r1_sha256:rsa_pss_rsae_sha256:rsa_pkcs1_sha256:'
    'ecdsa_secp384r1_sha384:rsa_pss_rsae_sha384:rsa_pkcs1_sha384:'
    'rsa_pss_rsae_sha512:rsa_pkcs1_sha512';

/// Firefox's of October 2026 (tls.rs test FIREFOX_SIGALGS).
const String kFirefoxSigalgs =
    'ecdsa_secp256r1_sha256:ecdsa_secp384r1_sha384:ecdsa_secp521r1_sha512:'
    'rsa_pss_rsae_sha256:rsa_pss_rsae_sha384:rsa_pss_rsae_sha512:'
    'rsa_pkcs1_sha256:rsa_pkcs1_sha384:rsa_pkcs1_sha512:ecdsa_sha1:'
    'rsa_pkcs1_sha1';

/// The trust anchor IDs of Chrome's ClientHello of October 2026 (tls.rs
/// test CHROME_TRUST_ANCHORS).
const String kChromeTrustAnchors =
    '44947.2.1:44947.2.6:44947.2.13:44947.2.14:44947.2.15:44947.2.18:'
    '44947.2.19:44947.2.20:52580.200109.1.7:52580.200109.1.8:'
    '52580.200109.1.9:52580.200109.1.10:52580.200109.1.11:'
    '52580.200109.1.12:52580.200109.1.13:52580.200109.1.18:'
    '52580.200109.1.19:11129.9.1:11129.9.4:11129.9.5:11129.9.6:11129.9.7:'
    '11129.9.8:11129.9.10:11129.9.11:11129.9.12:11129.9.13:11129.9.15';

// ---------------------------------------------------------------------------
// The model
// ---------------------------------------------------------------------------

class CoreProSettings {
  // ---- Network & endpoints ----
  bool httpProxy = false; // ⇒ --http-proxy 127.0.0.1:<port>
  int httpProxyPort = kDefaultHttpProxyPort;
  int exitLocSecs = 60; // ≠ 60 ⇒ --exit-loc-secs (exitloc.rs, 1..86400)
  String wgPeer = ''; // --wg-peer

  // ---- Protocol hops ----
  String goolPeer = ''; // --gool-peer (gool over MASQUE)
  Nat64ProMode nat64Mode = Nat64ProMode.follow;
  List<String> nat64Countries = <String>[];
  String nat64Prefixes = '';
  String wiwOuter = ''; // --wiw-outer (classic gool)
  String wiwInner = ''; // --wiw-inner
  bool wiwScan = false; // --wiw-scan
  String mimOuter = ''; // --mim-outer
  String mimInner = ''; // --mim-inner
  bool mimScan = false; // --mim-scan
  int wgKeepalive = 5; // ≠ 5 ⇒ --keepalive (modes/wireguard.rs)
  bool wgProfileRetry = true; // false ⇒ --no-profile-retry
  int wgStaleSecs = 10; // env AETHER_WG_STALE_SECS
  int wgCooldownSecs = 300; // env AETHER_WG_ENDPOINT_COOLDOWN_SECS

  // ---- MASQUE transport & timing ----
  MasqueOpener opener = MasqueOpener.auto; // --opener
  String h2Peer = ''; // --h2-peer
  bool dataCheck = true; // false ⇒ --no-data-check
  int validateSecs = 10; // --validate-secs
  int startupSecs = 30; // --startup-secs
  int reconnectSecs = 2; // --reconnect-secs
  int h2KeepaliveSecs = 15; // env AETHER_MASQUE_H2_KEEPALIVE_SECS
  int h2KeepaliveTimeoutSecs = 20; // env …_TIMEOUT_SECS

  // ---- Encryption & TLS ----
  bool insecure = false; // --insecure
  String echDomain = ''; // --ech-domain (ech auto only)

  // ---- TLS fingerprint lab ----
  String tlsCiphers = '';
  String tls13Ciphers = '';
  String tlsGroups = '';
  String tlsKeyShares = '';
  String tlsSigalgs = '';
  String tlsCertCompression = '';
  TlsAlps tlsAlps = TlsAlps.none;
  String tlsTrustAnchors = '';
  String tlsServerPadding = '';
  bool disableGrease = false;
  bool greaseSigalgs = false;
  bool echGrease = false;
  bool disableOcsp = false;
  bool disableSct = false;
  bool disableSessionTicket = false;
  bool disableExtPermutation = false;

  // ---- Zero Trust ----
  String ztTeam = '';
  String ztAccessId = '';
  String ztAccessSecret = '';
  String ztAccessToken = '';
  bool ztGateway = false;

  // ---- WARP API ----
  String apiAddress = '';
  String apiSni = '';
  String apiHost = '';

  // ---- Performance & limits ----
  PerfProfile perf = PerfProfile.auto;
  int maxClients = 0; // 0 = by resources (env AETHER_MAX_CLIENTS)
  int halfCloseSecs = 30;
  int tcpKeepaliveSecs = 60;
  int tcpConnectSecs = 30;
  bool routeSniff = true;
  int routeSniffMs = 400;
  int ironcladPort = 80;
  bool reprovision = true;

  // ---- Diagnostics ----
  bool stats = false;
  int statsSecs = 60;

  // ---- Tor / Psiphon gaps (shown on those pages) ----
  TorRelayMode torRelays = TorRelayMode.auto; // --tor-relays
  int torRelayCount = 0; // 0 = the core's own count
  bool torRelayPortsAny = false; // --tor-relay-ports any
  bool torBridgesFirst = false; // --tor-bridges (policy auto only)
  int torStallSecs = 75; // env AETHER_TOR_STALL_SECS
  String torCountry = ''; // env AETHER_TOR_COUNTRY
  String torCheck = ''; // env AETHER_TOR_CHECK
  bool torHttp = false; // --tor-http 127.0.0.1:<port>
  int torHttpPort = kDefaultTorHttpPort;

  /// Port plan 2: where [torHttpPort] came from (see [TorHttpPortOrigin]).
  /// The UI sets it through [setTorHttpPortByUser] / [useDefaultTorHttpPort].
  TorHttpPortOrigin torHttpPortOrigin = TorHttpPortOrigin.appDefault;
  bool psiphonHttp = false; // --psiphon-http 127.0.0.1:<port>
  int psiphonHttpPort = kDefaultPsiphonHttpPort;

  /// The user typed a Tor HTTP front port (the only path that marks it
  /// user-chosen).
  void setTorHttpPortByUser(int port) {
    torHttpPort = port;
    torHttpPortOrigin = TorHttpPortOrigin.user;
  }

  /// The user accepted this build's default (the one-tap fix of a legacy
  /// 1824): the value follows [kDefaultTorHttpPort] again.
  void useDefaultTorHttpPort() {
    torHttpPort = kDefaultTorHttpPort;
    torHttpPortOrigin = TorHttpPortOrigin.appDefault;
  }

  /// The origin as persisted. A value that no longer matches what its
  /// origin implies (a field set directly, not through the setters) is
  /// written as user-chosen, so a non-default value is never lost to a
  /// later default move.
  TorHttpPortOrigin get effectiveTorHttpPortOrigin => switch (torHttpPortOrigin) {
    TorHttpPortOrigin.appDefault => torHttpPort == kDefaultTorHttpPort
        ? TorHttpPortOrigin.appDefault
        : TorHttpPortOrigin.user,
    TorHttpPortOrigin.legacy => torHttpPort == kLegacyTorHttpPort
        ? TorHttpPortOrigin.legacy
        : TorHttpPortOrigin.user,
    TorHttpPortOrigin.user => TorHttpPortOrigin.user,
  };

  /// Why the Tor HTTP front would not be passed (null = it would, when on).
  LocalPortIssue? get torHttpPortIssue =>
      localFrontPortIssue(torHttpPort, httpProxyPort);

  /// Why the Psiphon HTTP front would not be passed (null = it would).
  LocalPortIssue? get psiphonHttpPortIssue =>
      localFrontPortIssue(psiphonHttpPort, httpProxyPort);

  /// The Tor front is ON but parked on Fox's port: the core is not given
  /// `--tor-http` (Fox and Tor never both bind 1824), and the Tor page and
  /// the session log name it.
  bool get torHttpBlockedByFox =>
      torHttp && torHttpPortIssue == LocalPortIssue.foxReserved;

  /// `--tor-relays` value (null = not passed).
  String? get torRelaysValue => switch (torRelays) {
    TorRelayMode.off => 'off',
    TorRelayMode.only => torRelayCount > 0 ? 'only:$torRelayCount' : 'only',
    TorRelayMode.auto => torRelayCount > 0 ? '$torRelayCount' : null,
  };

  /// The tor family's env-only tunables that differ from the defaults.
  Map<String, String> get torEnv => <String, String>{
    if (torStallSecs != 75) 'AETHER_TOR_STALL_SECS': '$torStallSecs',
    if (RegExp(r'^[a-z]{2}$').hasMatch(torCountry.trim().toLowerCase()))
      'AETHER_TOR_COUNTRY': torCountry.trim().toLowerCase(),
    if (isValidHostPort(torCheck)) 'AETHER_TOR_CHECK': torCheck.trim(),
  };

  // ---- TLS preset helpers ----

  /// The preset the current lab values equal (custom when none does).
  TlsPreset get tlsPreset {
    for (final p in TlsPreset.values) {
      if (p == TlsPreset.custom) continue;
      final probe = CoreProSettings()..applyTlsPreset(p);
      if (probe._tlsKey == _tlsKey) return p;
    }
    return TlsPreset.custom;
  }

  String get _tlsKey => [
    tlsCiphers, tls13Ciphers, tlsGroups, tlsKeyShares, tlsSigalgs,
    tlsCertCompression, tlsAlps.name, tlsTrustAnchors, tlsServerPadding,
    disableGrease, greaseSigalgs, echGrease, disableOcsp, disableSct,
    disableSessionTicket, disableExtPermutation,
  ].join('|');

  /// Resets every lab field to the core's Chrome default (nothing passed).
  void resetTls() {
    tlsCiphers = '';
    tls13Ciphers = '';
    tlsGroups = '';
    tlsKeyShares = '';
    tlsSigalgs = '';
    tlsCertCompression = '';
    tlsAlps = TlsAlps.none;
    tlsTrustAnchors = '';
    tlsServerPadding = '';
    disableGrease = false;
    greaseSigalgs = false;
    echGrease = false;
    disableOcsp = false;
    disableSct = false;
    disableSessionTicket = false;
    disableExtPermutation = false;
  }

  /// Sets the lab to one of the named ClientHellos (tls.rs captures).
  void applyTlsPreset(TlsPreset p) {
    resetTls();
    switch (p) {
      case TlsPreset.chromeDefault:
      case TlsPreset.custom:
        break;
      case TlsPreset.fullerChrome:
        // The v1.1 «fuller Chrome fingerprint» switch.
        tlsCertCompression = 'brotli';
        tlsAlps = TlsAlps.current;
      case TlsPreset.chromeModern:
        tlsGroups = 'X25519MLKEM768:X25519:P-256:P-384';
        greaseSigalgs = true;
        tlsSigalgs = kChromeSigalgs;
        tlsCertCompression = 'brotli';
        tlsAlps = TlsAlps.current;
        tlsTrustAnchors = kChromeTrustAnchors;
        tlsServerPadding = '6000';
        echGrease = true;
      case TlsPreset.chrome120:
        tlsGroups = 'X25519:P-256:P-384';
        tlsSigalgs = kChrome120Sigalgs;
        tlsCertCompression = 'brotli';
        tlsAlps = TlsAlps.legacy;
        echGrease = true;
      case TlsPreset.firefox:
        disableGrease = true;
        tlsSigalgs = kFirefoxSigalgs;
        tlsCertCompression = 'zlib:brotli:zstd';
        echGrease = true;
        disableSessionTicket = true;
        disableExtPermutation = true;
    }
  }

  // ---- serialization (the blob's `pro` map) ----

  Map<String, dynamic> toJson() => {
    'httpProxy': httpProxy,
    'httpProxyPort': httpProxyPort,
    'exitLocSecs': exitLocSecs,
    'wgPeer': wgPeer,
    'goolPeer': goolPeer,
    'nat64Mode': nat64Mode.name,
    // Canonical order (the order nat64.rs lists them), as fromJson reads.
    'nat64Countries': [
      for (final c in kNat64Countries)
        if (nat64Countries.contains(c)) c,
    ],
    'nat64Prefixes': nat64Prefixes,
    'wiwOuter': wiwOuter,
    'wiwInner': wiwInner,
    'wiwScan': wiwScan,
    'mimOuter': mimOuter,
    'mimInner': mimInner,
    'mimScan': mimScan,
    'wgKeepalive': wgKeepalive,
    'wgProfileRetry': wgProfileRetry,
    'wgStaleSecs': wgStaleSecs,
    'wgCooldownSecs': wgCooldownSecs,
    'opener': opener.name,
    'h2Peer': h2Peer,
    'dataCheck': dataCheck,
    'validateSecs': validateSecs,
    'startupSecs': startupSecs,
    'reconnectSecs': reconnectSecs,
    'h2KeepaliveSecs': h2KeepaliveSecs,
    'h2KeepaliveTimeoutSecs': h2KeepaliveTimeoutSecs,
    'insecure': insecure,
    'echDomain': echDomain,
    'tlsCiphers': tlsCiphers,
    'tls13Ciphers': tls13Ciphers,
    'tlsGroups': tlsGroups,
    'tlsKeyShares': tlsKeyShares,
    'tlsSigalgs': tlsSigalgs,
    'tlsCertCompression': tlsCertCompression,
    'tlsAlps': tlsAlps.name,
    'tlsTrustAnchors': tlsTrustAnchors,
    'tlsServerPadding': tlsServerPadding,
    'disableGrease': disableGrease,
    'greaseSigalgs': greaseSigalgs,
    'echGrease': echGrease,
    'disableOcsp': disableOcsp,
    'disableSct': disableSct,
    'disableSessionTicket': disableSessionTicket,
    'disableExtPermutation': disableExtPermutation,
    'ztTeam': ztTeam,
    'ztAccessId': ztAccessId,
    'ztAccessSecret': ztAccessSecret,
    'ztAccessToken': ztAccessToken,
    'ztGateway': ztGateway,
    'apiAddress': apiAddress,
    'apiSni': apiSni,
    'apiHost': apiHost,
    'perf': perf.name,
    'maxClients': maxClients,
    'halfCloseSecs': halfCloseSecs,
    'tcpKeepaliveSecs': tcpKeepaliveSecs,
    'tcpConnectSecs': tcpConnectSecs,
    'routeSniff': routeSniff,
    'routeSniffMs': routeSniffMs,
    'ironcladPort': ironcladPort,
    'reprovision': reprovision,
    'stats': stats,
    'statsSecs': statsSecs,
    'torRelays': torRelays.name,
    'torRelayCount': torRelayCount,
    'torRelayPortsAny': torRelayPortsAny,
    'torBridgesFirst': torBridgesFirst,
    'torStallSecs': torStallSecs,
    'torCountry': torCountry,
    'torCheck': torCheck,
    'torHttp': torHttp,
    'torHttpPort': torHttpPort,
    'torHttpPortOrigin': effectiveTorHttpPortOrigin.wire,
    'psiphonHttp': psiphonHttp,
    'psiphonHttpPort': psiphonHttpPort,
  };

  /// Forward-compatible: unknown keys ignored, missing/mistyped keys keep
  /// the defaults, numbers clamped into their [kProRanges].
  static CoreProSettings fromJson(Object? raw) {
    final p = CoreProSettings();
    if (raw is! Map) return p;
    final m = raw.cast<String, dynamic>();
    T? en<T extends Enum>(List<T> values, Object? v) {
      if (v is! String) return null;
      for (final t in values) {
        if (t.name == v) return t;
      }
      return null;
    }

    bool b(String k, bool d) => m[k] is bool ? m[k] as bool : d;
    String str(String k) => m[k] is String ? (m[k] as String) : '';
    int n(String k, int d) {
      final v = m[k];
      if (v is! int) return d;
      final r = kProRanges[k];
      return r == null ? v : v.clamp(r.min, r.max);
    }

    p.httpProxy = b('httpProxy', false);
    p.httpProxyPort = n('httpProxyPort', kDefaultHttpProxyPort);
    p.exitLocSecs = n('exitLocSecs', 60);
    p.wgPeer = str('wgPeer');
    p.goolPeer = str('goolPeer');
    p.nat64Mode = en(Nat64ProMode.values, m['nat64Mode']) ?? p.nat64Mode;
    final nc = m['nat64Countries'];
    p.nat64Countries = <String>[
      if (nc is List)
        for (final c in kNat64Countries)
          if (nc.contains(c)) c,
    ];
    p.nat64Prefixes = str('nat64Prefixes');
    p.wiwOuter = str('wiwOuter');
    p.wiwInner = str('wiwInner');
    p.wiwScan = b('wiwScan', false);
    p.mimOuter = str('mimOuter');
    p.mimInner = str('mimInner');
    p.mimScan = b('mimScan', false);
    p.wgKeepalive = n('wgKeepalive', 5);
    p.wgProfileRetry = b('wgProfileRetry', true);
    p.wgStaleSecs = n('wgStaleSecs', 10);
    p.wgCooldownSecs = n('wgCooldownSecs', 300);
    p.opener = en(MasqueOpener.values, m['opener']) ?? p.opener;
    p.h2Peer = str('h2Peer');
    p.dataCheck = b('dataCheck', true);
    p.validateSecs = n('validateSecs', 10);
    p.startupSecs = n('startupSecs', 30);
    p.reconnectSecs = n('reconnectSecs', 2);
    p.h2KeepaliveSecs = n('h2KeepaliveSecs', 15);
    p.h2KeepaliveTimeoutSecs = n('h2KeepaliveTimeoutSecs', 20);
    p.insecure = b('insecure', false);
    p.echDomain = str('echDomain');
    p.tlsCiphers = str('tlsCiphers');
    p.tls13Ciphers = str('tls13Ciphers');
    p.tlsGroups = str('tlsGroups');
    p.tlsKeyShares = str('tlsKeyShares');
    p.tlsSigalgs = str('tlsSigalgs');
    p.tlsCertCompression = str('tlsCertCompression');
    p.tlsAlps = en(TlsAlps.values, m['tlsAlps']) ?? p.tlsAlps;
    p.tlsTrustAnchors = str('tlsTrustAnchors');
    p.tlsServerPadding = str('tlsServerPadding');
    p.disableGrease = b('disableGrease', false);
    p.greaseSigalgs = b('greaseSigalgs', false);
    p.echGrease = b('echGrease', false);
    p.disableOcsp = b('disableOcsp', false);
    p.disableSct = b('disableSct', false);
    p.disableSessionTicket = b('disableSessionTicket', false);
    p.disableExtPermutation = b('disableExtPermutation', false);
    p.ztTeam = str('ztTeam');
    p.ztAccessId = str('ztAccessId');
    p.ztAccessSecret = str('ztAccessSecret');
    p.ztAccessToken = str('ztAccessToken');
    p.ztGateway = b('ztGateway', false);
    p.apiAddress = str('apiAddress');
    p.apiSni = str('apiSni');
    p.apiHost = str('apiHost');
    p.perf = en(PerfProfile.values, m['perf']) ?? p.perf;
    p.maxClients = n('maxClients', 0);
    p.halfCloseSecs = n('halfCloseSecs', 30);
    p.tcpKeepaliveSecs = n('tcpKeepaliveSecs', 60);
    p.tcpConnectSecs = n('tcpConnectSecs', 30);
    p.routeSniff = b('routeSniff', true);
    p.routeSniffMs = n('routeSniffMs', 400);
    p.ironcladPort = n('ironcladPort', 80);
    p.reprovision = b('reprovision', true);
    p.stats = b('stats', false);
    p.statsSecs = n('statsSecs', 60);
    p.torRelays = en(TorRelayMode.values, m['torRelays']) ?? p.torRelays;
    p.torRelayCount = n('torRelayCount', 0);
    p.torRelayPortsAny = b('torRelayPortsAny', false);
    p.torBridgesFirst = b('torBridgesFirst', false);
    p.torStallSecs = n('torStallSecs', 75);
    p.torCountry = str('torCountry');
    p.torCheck = str('torCheck');
    p.torHttp = b('torHttp', false);
    // Port plan 2 (M4.3): provenance-aware, never a blind rewrite of 1824.
    final tor = resolveStoredTorHttpPort(
      storedPort: m['torHttpPort'] is int ? n('torHttpPort', 0) : null,
      storedOrigin: m['torHttpPortOrigin'],
    );
    p.torHttpPort = tor.port;
    p.torHttpPortOrigin = tor.origin;
    p.psiphonHttp = b('psiphonHttp', false);
    p.psiphonHttpPort = n('psiphonHttpPort', kDefaultPsiphonHttpPort);
    return p;
  }

  // ---- derived, validated values the adapter folds (null = pass nothing) --

  String? get nat64Value {
    switch (nat64Mode) {
      case Nat64ProMode.follow:
        return null; // the main wheel's own fold
      case Nat64ProMode.off:
        return 'off';
      case Nat64ProMode.countries:
        final c = [
          for (final k in kNat64Countries)
            if (nat64Countries.contains(k)) k,
        ];
        return c.isEmpty ? null : c.join(',');
      case Nat64ProMode.prefixes:
        if (!isValidNat64PrefixList(nat64Prefixes)) return null;
        return splitNat64Prefixes(nat64Prefixes).join(',');
    }
  }

  /// The env-only tunables that differ from the core's defaults (name →
  /// value), in a stable order. Injected into the process environment by
  /// the adapter after its inventory cleanup.
  Map<String, String> get envTunables => <String, String>{
    if (!routeSniff) 'AETHER_ROUTE_SNIFF': '0',
    if (routeSniff && routeSniffMs != 400)
      'AETHER_ROUTE_SNIFF_MS': '$routeSniffMs',
    if (wgCooldownSecs != 300)
      'AETHER_WG_ENDPOINT_COOLDOWN_SECS': '$wgCooldownSecs',
    if (wgStaleSecs != 10) 'AETHER_WG_STALE_SECS': '$wgStaleSecs',
    if (h2KeepaliveSecs != 15)
      'AETHER_MASQUE_H2_KEEPALIVE_SECS': '$h2KeepaliveSecs',
    if (h2KeepaliveTimeoutSecs != 20)
      'AETHER_MASQUE_H2_KEEPALIVE_TIMEOUT_SECS': '$h2KeepaliveTimeoutSecs',
    if (ironcladPort != 80) 'AETHER_IRONCLAD_PORT': '$ironcladPort',
    if (maxClients > 0) 'AETHER_MAX_CLIENTS': '$maxClients',
    if (halfCloseSecs != 30) 'AETHER_HALF_CLOSE_SECS': '$halfCloseSecs',
    if (tcpKeepaliveSecs != 60)
      'AETHER_TCP_KEEPALIVE_SECS': '$tcpKeepaliveSecs',
    if (tcpConnectSecs != 30) 'AETHER_TCP_CONNECT_SECS': '$tcpConnectSecs',
    if (!reprovision) 'AETHER_REPROVISION': '0',
  };

  /// The TLS lab as `flag → value` pairs (null value = a bare switch), in
  /// the order they are passed. cert-compression + ALPS come first so the
  /// v1.1 «fuller Chrome» switch keeps its exact argument bytes.
  List<(String, String?)> get tlsArgs {
    final out = <(String, String?)>[];
    if (isValidTlsCertCompression(tlsCertCompression)) {
      out.add(('--tls-cert-compression', tlsCertCompression.trim()));
    }
    final alps = tlsAlpsValue(tlsAlps);
    if (alps != null) out.add(('--tls-alps', alps));
    if (isValidTls12Ciphers(tlsCiphers)) {
      out.add(('--tls-ciphers', tlsCiphers.trim()));
    }
    if (isValidTls13Ciphers(tls13Ciphers)) {
      out.add(('--tls13-ciphers', tls13Ciphers.trim()));
    }
    final groupsOk = isValidTlsGroups(tlsGroups);
    if (groupsOk) out.add(('--tls-groups', tlsGroups.trim()));
    if (isValidTlsKeyShares(tlsKeyShares, groupsOk ? tlsGroups : '')) {
      out.add(('--tls-key-shares', tlsKeyShares.trim()));
    }
    if (disableGrease) out.add(('--disable-grease', null));
    if (greaseSigalgs) out.add(('--enable-grease-sigalgs', null));
    if (isValidTlsSigalgs(tlsSigalgs)) {
      out.add(('--tls-sigalgs', tlsSigalgs.trim()));
    }
    if (isValidTlsTrustAnchors(tlsTrustAnchors)) {
      out.add(('--tls-trust-anchors', tlsTrustAnchors.trim()));
    }
    if (isValidTlsServerPadding(tlsServerPadding)) {
      out.add(('--tls-server-padding', tlsServerPadding.trim()));
    }
    if (echGrease) out.add(('--enable-ech-grease', null));
    if (disableOcsp) out.add(('--disable-ocsp-stapling', null));
    if (disableSct) out.add(('--disable-sct', null));
    if (disableSessionTicket) out.add(('--disable-session-ticket', null));
    if (disableExtPermutation) {
      out.add(('--disable-extension-permutation', null));
    }
    return out;
  }

  /// The same lab as the env the SNI health test plants (cli.rs maps each
  /// flag to exactly this variable).
  Map<String, String> get tlsEnv {
    const names = <String, String>{
      '--tls-cert-compression': 'AETHER_TLS_CERT_COMPRESSION',
      '--tls-alps': 'AETHER_TLS_ALPS',
      '--tls-ciphers': 'AETHER_TLS_CIPHERS',
      '--tls13-ciphers': 'AETHER_TLS13_CIPHERS',
      '--tls-groups': 'AETHER_TLS_GROUPS',
      '--tls-key-shares': 'AETHER_TLS_KEY_SHARES',
      '--disable-grease': 'AETHER_DISABLE_GREASE',
      '--enable-grease-sigalgs': 'AETHER_ENABLE_GREASE_SIGALGS',
      '--tls-sigalgs': 'AETHER_TLS_SIGALGS',
      '--tls-trust-anchors': 'AETHER_TLS_TRUST_ANCHORS',
      '--tls-server-padding': 'AETHER_TLS_SERVER_PADDING',
      '--enable-ech-grease': 'AETHER_ENABLE_ECH_GREASE',
      '--disable-ocsp-stapling': 'AETHER_DISABLE_OCSP_STAPLING',
      '--disable-sct': 'AETHER_DISABLE_SCT',
      '--disable-session-ticket': 'AETHER_DISABLE_SESSION_TICKET',
      '--disable-extension-permutation':
          'AETHER_DISABLE_EXTENSION_PERMUTATION',
    };
    return {
      for (final (flag, value) in tlsArgs) names[flag]!: value ?? '1',
    };
  }

  /// Zero Trust is configured (a usable team name).
  String? get ztTeamName => normalizeTeam(ztTeam);
}

/// The numeric ranges the Pro steppers offer (and blobs are clamped into):
/// the core accepts 1..86400 for most seconds values; the app keeps each
/// to a range that makes sense for the knob.
typedef ProRange = ({int min, int max, int step});

const Map<String, ProRange> kProRanges = <String, ProRange>{
  'httpProxyPort': (min: 1024, max: 65535, step: 1),
  'exitLocSecs': (min: 10, max: 3600, step: 10),
  'wgKeepalive': (min: 1, max: 120, step: 1),
  'wgStaleSecs': (min: 3, max: 300, step: 1),
  'wgCooldownSecs': (min: 10, max: 3600, step: 10),
  'validateSecs': (min: 1, max: 120, step: 1),
  'startupSecs': (min: 5, max: 300, step: 5),
  'reconnectSecs': (min: 1, max: 60, step: 1),
  'h2KeepaliveSecs': (min: 1, max: 300, step: 1),
  'h2KeepaliveTimeoutSecs': (min: 1, max: 300, step: 1),
  'maxClients': (min: 0, max: 16384, step: 256),
  'halfCloseSecs': (min: 1, max: 600, step: 5),
  'tcpKeepaliveSecs': (min: 5, max: 3600, step: 5),
  'tcpConnectSecs': (min: 3, max: 120, step: 1),
  'routeSniffMs': (min: 50, max: 5000, step: 50),
  'ironcladPort': (min: 1, max: 65535, step: 1),
  'statsSecs': (min: 5, max: 3600, step: 5),
  'torRelayCount': (min: 0, max: 400, step: 10),
  'torStallSecs': (min: 15, max: 900, step: 15),
  'torHttpPort': (min: 1024, max: 65535, step: 1),
  'psiphonHttpPort': (min: 1024, max: 65535, step: 1),
};

/// The normalized SNI form, re-exported for the API name fields.
String normalizeApiName(String raw) => normalizeSni(raw);
