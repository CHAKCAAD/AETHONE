/// Aether core settings — the fine-grained layer the settings sub-pages
/// expose (owner round: «تنظیمات جزیی … بخش فرگمنت و tls هسته aether خیلی
/// مهمه … چند تا پروفایل فرگمنت معمول توی ایران که جواب میده رو هم برای
/// انتخاب بزار»).
///
/// Every field maps to a REAL CLI flag / environment variable of the pinned
/// Aether commit (`docs/CLI_REFERENCE.md`, frozen pin) and is injected by
/// [AetherArguments.build] ONLY when it differs from the core's built-in
/// default — the arg list stays as quiet as the evidence table.
///
/// The model is a plain mutable object owned by [ConnectionStore]; every
/// mutation goes through `store.updateCore(...)` so the store notifies and
/// the persistence layer saves. Serialization is one JSON blob under a
/// single prefs key — forward-compatible (unknown keys ignored, missing
/// keys keep the built-in defaults).
///
/// FRAGMENT PRESETS — the Iran-proven profiles the owner asked for. The
/// core's own USAGE blesses the feature for this exact market:
///   `--fragment … it helps where a firewall resets a whole ClientHello
///    whose SNI ends in cloudflareclient.com, as Iran's does` (cli.rs L133).
///   * standard   — `--fragment` alone; the core's own defaults apply
///                  (size 8-16 bytes, delay 2-10 ms).
///   * balanced   — 40-100 bytes / 10-20 ms; the Hiddify-family default the
///                  Persian community runs on mid-filtered networks.
///   * aggressive — 1-3 bytes / 1-3 ms; the smallest shards, for the
///                  strictest DPI (Irancell-style whole-SNI resets).
///   * custom     — the expert fields below, free-form.
library;

import 'dart:convert';
import 'dart:io' show InternetAddress, InternetAddressType;

import 'core_pro_settings.dart';
import 'sni_catalog.dart' show CustomSni;

/// The core's own built-in MASQUE server name (consts.rs
/// DEFAULT_MASQUE_SNI). Kept in the picker, labelled as the core default —
/// masque-h2 with this name is now blocked on several Iranian networks.
const String kCoreDefaultMasqueSni = 'www.cloudflare.com';

/// v1.1 — the APP default SNI (the first preset of the community list
/// that carries masque-h2 on the networks that block the core default).
const String kDefaultMasqueSni = 'chatgpt.com';

/// S3.11 item 3 — kill switch (`--dart-define=AETHONE_SNI_FIRST6=false`):
/// the default SELECTION is the first [kMaxMasqueSnis] presets (more names
/// to try = a better first connection). Off = the pre-S3.11 single name.
const bool kSniFirstSixDefault =
    bool.fromEnvironment('AETHONE_SNI_FIRST6', defaultValue: true);

/// S3.11 item 4 — kill switch (`--dart-define=AETHONE_H2_DEFAULT=false`):
/// MASQUE over HTTP/2 is ON by default. Off = the 1.0.5 default (H3/QUIC).
const bool kH2TransportDefault =
    bool.fromEnvironment('AETHONE_H2_DEFAULT', defaultValue: true);

/// The selection a fresh install (or a user who never touched it) gets.
List<String> defaultSniSelection() => kSniFirstSixDefault
    ? kMasqueSniPresets.take(kMaxMasqueSnis).toList()
    : <String>[kDefaultMasqueSni];

/// v1.1 — the SNI picker's preset list (owner's list, de-duplicated, the
/// app default first and the core default last).
const List<String> kMasqueSniPresets = [
  'chatgpt.com',
  'www.chatgpt.com',
  'chat.openai.com',
  'ws.chatgpt.com',
  'android.chat.openai.com',
  'tcr9i.chat.openai.com',
  'chess.com',
  'cloudflareinsights.com',
  'grok.com',
  'elsevier.com',
  'qaraati.ir',
  'iranva.ir',
  'app.hubspot.com',
  'masterwow.ir',
  'ilovepdf.com',
  'tgju.org',
  'hcaptcha.com',
  'github.com',
  'sciencedirect.com',
  'researchgate.net',
  'hyundai.com',
  'verizon.com',
  'scopus.com',
  'sourceforge.net',
  'speedtest.net',
  'npmjs.com',
  'tandfonline.com',
  'speedtest.org',
  'yahoo.com',
  kCoreDefaultMasqueSni,
];

/// Aether 2.5.0 — `--masque-sni` takes a comma list (sni.rs parse: the
/// names are tried in order, a scan tries about one gateway in four with
/// another name of the list and the run keeps the one that answered). The
/// app caps the list so a scan still spends most of its probes on the
/// user's first pick.
const int kMaxMasqueSnis = 6;

/// Aether 2.5.0 — the gool exit countries of `--nat64` (cli.rs: «a public
/// NAT64 in NL, GB, FI or US»; nat64.rs). [auto] passes nothing (the
/// core's own automatic choice).
enum Nat64Exit { auto, nl, gb, fi, us }

/// The NAT64 exits as wheel codes ('auto' + lowercase alpha-2), in the
/// order the home wheel and the Core page picker offer them.
const List<String> nat64WheelCodes = <String>['auto', 'nl', 'gb', 'fi', 'us'];

/// [Nat64Exit] → its wheel code ('auto' = the core's own choice).
String nat64WheelCode(Nat64Exit e) => e.name;

/// A wheel code → [Nat64Exit]; null for anything that is not one.
Nat64Exit? nat64ExitFromCode(String code) {
  final c = code.trim().toLowerCase();
  for (final e in Nat64Exit.values) {
    if (e.name == c) return e;
  }
  return null;
}

/// Aether 2.5.0 — why the home location wheel is locked for MASQUE (it
/// picks the `--handshake-via` region: HTTP/3 + the «country» mode only).
/// [needsIpv4]: the core refuses `--handshake-via` with `-6` (handoff.rs
/// check_setting HandoffError::Ipv6Only), so the adapter drops it in
/// IPv6-only mode and the wheel must not offer a country it cannot honour.
enum MasqueWheelLock { none, needsHttp3, needsCountryMode, needsIpv4 }

/// Aether 2.5.0 — `--handshake-via` (handoff.rs parse): off, a two-letter
/// region (Psiphon starts there for the HTTP/3 handshake, then QUIC
/// connection migration moves the traffic to the direct path — the exit
/// stays in that region), or the user's own `socks5://` / `http://` proxy.
/// HTTP/3 only (handoff.rs NeedsHttp3).
enum HandshakeViaMode { off, country, proxy }

/// The default region the «handshake via» country picker opens on
/// (cli.rs USAGE: «from Iran, DE does»).
const String kDefaultHandshakeCountry = 'de';

/// Mirrors handoff.rs parse + upstream.rs Upstream::parse closely enough to
/// refuse typos before a connect: `socks5://host:port` / `socks5h://…` /
/// `http://host:port`, optional `user:pass@`.
bool isValidHandshakeProxy(String raw) {
  final v = raw.trim();
  final m = RegExp(r'^(socks5h?|socks|http)://(?:[^@/\s]+@)?([^@/\s:]+|\[[0-9a-fA-F:]+\]):(\d{1,5})/?$')
      .firstMatch(v);
  if (m == null) return false;
  final port = int.parse(m.group(3)!);
  return port >= 1 && port <= 65535;
}

/// Lower-cased, trimmed, without the trailing root dot (RFC 6066 SNI).
String normalizeSni(String raw) {
  var v = raw.trim().toLowerCase();
  if (v.endsWith('.')) v = v.substring(0, v.length - 1);
  return v;
}

/// Mirrors the core's own check (quic.rs masque_sni_of + dns.rs
/// valid_domain — the core REFUSES to start on anything else): a domain
/// name of 1..63-byte labels of [A-Za-z0-9_-], ≤253 bytes, never an IP
/// address. The app additionally wants a dot and a non-numeric last label
/// (a bare word or an address-looking name is a typo, not a server name).
bool isValidSni(String raw) {
  final v = normalizeSni(raw);
  if (v.isEmpty || v.length > 253 || v.endsWith('.')) return false;
  if (InternetAddress.tryParse(v) != null) return false;
  final labels = v.split('.');
  if (labels.length < 2) return false;
  final label = RegExp(r'^[a-z0-9_-]{1,63}$');
  if (!labels.every(label.hasMatch)) return false;
  if (labels.any((l) => l.startsWith('-') || l.endsWith('-'))) return false;
  return RegExp(r'[a-z]').hasMatch(labels.last);
}

/// `--peer` takes `ip:port` (IPv6 in brackets) — Rust's SocketAddr parse.
bool isValidPeer(String raw) {
  final v = raw.trim();
  if (v.isEmpty) return false;
  String host;
  String port;
  if (v.startsWith('[')) {
    final close = v.indexOf(']');
    if (close < 0 || close + 1 >= v.length || v[close + 1] != ':') {
      return false;
    }
    host = v.substring(1, close);
    port = v.substring(close + 2);
    final ip = InternetAddress.tryParse(host);
    if (ip == null || ip.type != InternetAddressType.IPv6) return false;
  } else {
    final colon = v.lastIndexOf(':');
    if (colon <= 0 || v.indexOf(':') != colon) return false;
    host = v.substring(0, colon);
    port = v.substring(colon + 1);
    final ip = InternetAddress.tryParse(host);
    if (ip == null || ip.type != InternetAddressType.IPv4) return false;
  }
  final n = int.tryParse(port);
  return n != null && n >= 1 && n <= 65535 && '$n' == port;
}

/// TLS-ClientHello fragmentation preset (owner: the Iran profiles above).
enum FragmentPreset { off, standard, balanced, aggressive, custom }

/// Endpoint-scan obfuscation profile (`--noize`); `defaultValue` keeps the
/// core's per-protocol choice (firewall for MASQUE, balanced for WG/GOOL).
enum NoizeProfile {
  defaultValue,
  off,
  light,
  firewall,
  balanced,
  gfw,
  aggressive,
}

/// Core log verbosity (`--log-level`; the app default stays `info`, the
/// value every previous build shipped). Pro mode (Aether 2.5.0 lib.rs
/// run_with accepts error | warn | info | debug | trace) adds the two
/// quieter levels — appended so the persisted names never move.
enum CoreLogLevel { info, debug, trace, warn, error }

/// Psiphon fronting shape (`--psiphon-mode`).
enum PsiphonFronting { auto, cdn, direct }

/// Tor bridge policy (`--tor-bridges auto` / `--no-tor-bridges` / the
/// manual lines, `--tor-bridge`-per-line — owner round 7: «وارد کردن دستی
/// پل های تور»). `custom` feeds [CoreSettings.torBridgeLines] into
/// `AETHER_TOR_BRIDGES` verbatim (tor.rs splits on `;`/newline →
/// `Bridges::Manual`).
enum TorBridgePolicy { auto, off, custom }

enum AetherLegProtocol { wireguard, masque, gool, goolClassic, mim }

/// AHRE — how a combined-mode family's base (its WARP leg) is chosen:
/// [manual] = the family's [AetherLegProtocol] pick, exactly as before;
/// [auto] = AHRE picks the leg per network (the structure — family and
/// direction — never changes). The manual pick is KEPT while Auto is on,
/// so switching back restores it. The default is [auto] (owner decision
/// 2026-12-19): a fresh install, an unset value and a value that was only
/// the earlier implicit default (manual, never chosen by the user) read as
/// Auto; a value the user explicitly chose ([CoreSettings.legModeExplicit])
/// is kept exactly. Auto is honored only where the AHRE orchestrator is
/// compiled in (AhreFlags.orchestrator — test builds); elsewhere the manual
/// pick runs and the UI shows no Auto.
enum LegMode { manual, auto }

/// v4.31 — the IP version the core dials with (`-4` default / `-6` /
/// `--dual`, CLI_REFERENCE #11-13). Some Iranian mobile carriers carry
/// broken IPv6 — an explicit v4 pin is a real fix there.
enum IpVersion { v4, v6, dual }

/// v4.31 — Encrypted Client Hello on the MASQUE handshakes and the WARP
/// API calls (`--ech auto|base64`, cli.rs L154-167): the SNI travels
/// encrypted, the direct anti-SNI-blocking answer. `auto` looks the key
/// up over DoH (`--ech-dns` resolver, default udp://1.1.1.1), `manual`
/// takes a base64 key verbatim; without a usable key the handshake
/// neither leaks the name nor proceeds — honest.
enum EchMode { off, auto, manual }

/// Tor log verbosity — environment-only in the pinned core
/// (`AETHER_TOR_LOG`, no CLI flag) → injected as a process env var by the
/// adapter, not an arg.
enum TorLogLevel { info, debug, trace }

/// Routing-mode choice for the routing page («منطقهٔ مسیریابی») — the
/// store's legacy `routingRegion` field stays the source of truth; this
/// enum is only the UI vocabulary.
enum RoutingArea { iran, turkmenistan, russia, china, none }

/// The Aether core fine-grained settings.
///
/// v4.34 — the APP defaults now deliberately DIFFER from the core's own
/// on the two knobs the owner re-decreed (owner round 10):
///  * [h2Transport] = false — 1.0.5: MASQUE defaults to HTTP/3 (QUIC),
///    the core's own default, so a fresh object passes no `--h2` (the
///    v4.34 HTTP/2 default is retired; HTTP/2 stays a Core-settings
///    switch). A persisted `h2Transport` is kept as saved;
///  * [noize] = balanced — «پروفایل دیفالت حالت اغتشاش رو بزار روی
///    متعادل» (the core default carried `firewall` for MASQUE;
///    `balanced` is the mid-filtered-network pick).
/// Existing installs keep their persisted picks — only fresh objects
/// (and keys missing from a blob) take these.
class CoreSettings {
  CoreSettings({
    this.fragmentSize = '40-100',
    this.fragmentDelay = '10-20',
    this.tlsVerify = false,
    // v1.1 (SNI round) — the core's own default name (www.cloudflare.com)
    // is now blocked for masque-h2 on several Iranian networks; the APP
    // default moves to [kDefaultMasqueSni] (chatgpt.com).
    List<String>? masqueSnis,
    // SNI Manager 2.0 — the user's own names (available, NOT selected).
    List<CustomSni>? customSnis,
    // SNI Scanner 2.2 — the FIFO selection order (oldest first).
    List<String>? masqueSniOrder,
    // v1.1 — scan reuse: true ⇒ `--quick-reconnect` (verify + reuse the
    // last working gateway), false ⇒ `--no-quick-reconnect` (fresh scan
    // on every connect). Both are explicit, so the core never asks stdin.
    this.reuseLastScan = true,
    this.manualPeer = '',
    bool chromeFingerprint = false,
    CoreProSettings? pro,
    // v4.34 — MASQUE's default transport is HTTP/2 over TCP (owner
    // round 10: «راستی حالت دیفالت مسک رو بزار روی HTTP2»); H3/QUIC is
    // now the OPT-IN. Existing installs keep their persisted pick.
    // S3.11 item 4 — HTTP/2 is the default again (kill switch
    // [kH2TransportDefault]); an explicit user pick ([h2Explicit]) is kept.
    bool? h2Transport,
    this.h2Explicit = false,
    this.sniExplicit = false,
    this.quicV2 = true,
    // v2.1.0 — the custom-resolver field is RETIRED (the owner's
    // decree: DNS is gone from the app entirely). The core's own
    // built-in resolver (1.1.1.1 / 1.0.0.1) serves every tunnel; a
    // user-selected resolver could never answer from inside the WARP
    // tunnel and poisoned the exit-location check (the WireGuard
    // reconnect loop of 2026-11-17).
    // v4.34 — the obfuscation profile defaults to متعادل (owner round
    // 10: «پروفایل دیفالت حالت اغتشاش رو بزار روی متعادل»); the core's
    // own per-protocol choice is now the OPT-IN.
    this.noize = NoizeProfile.balanced,
    this.logLevel = CoreLogLevel.info,
    this.psiphonFronting = PsiphonFronting.auto,
    this.cdnSni = '',
    this.cdnIps = '',
    this.cdnSets = '',
    this.psiphonReadySecs = 180,
    this.psiphonServerEntries = '',
    this.torBridges = TorBridgePolicy.auto,
    this.torBridgeLines = '',
    this.torDirectSecs = 75,
    this.torBridgeSecs = 360,
    this.torLog = TorLogLevel.info,
    this.lanternConnectSecs = 180,
    this.lanternUdp = true,
    this.lanternStrictSocks = true,
    this.systemProxy = false,
    // v1.0.1 — the combined Tor and Psiphon modes' AETHER leg defaults to
    // MASQUE (owner decree: «پروتکل دیفالت حالت های ترکیبی سایفون و تور
    // رو هم ماسک قرار بده») — the v4.31c WireGuard leg default retired.
    this.torLegProtocol = AetherLegProtocol.masque,
    this.psiphonLegProtocol = AetherLegProtocol.masque,
    // v1.2 — the Lantern hybrids' own Aether leg, MASQUE like the other
    // combined families (owner brief: «default consistent with current
    // hybrid families (MASQUE)»).
    this.lanternLegProtocol = AetherLegProtocol.masque,
    this.torLegMode = LegMode.auto,
    this.psiphonLegMode = LegMode.auto,
    this.lanternLegMode = LegMode.auto,
    Set<String>? legModeExplicit,
    this.ipVersion = IpVersion.v4,
    this.upstreamProxy = '',
    this.echMode = EchMode.off,
    this.echKey = '',
    this.echDns = '',
    this.routeBlock = '',
    this.routeDirect = '',
    this.expertRevealed = false,
    this.handshakeViaMode = HandshakeViaMode.off,
    this.handshakeViaCountry = kDefaultHandshakeCountry,
    this.handshakeViaProxy = '',
    this.nat64Exit = Nat64Exit.auto,
  })  : masqueSnis = masqueSnis ?? defaultSniSelection(),
        h2Transport = h2Transport ?? kH2TransportDefault,
        customSnis = customSnis ?? <CustomSni>[],
        masqueSniOrder = masqueSniOrder ?? <String>[],
        legModeExplicit = legModeExplicit ?? <String>{},
        pro = pro ?? CoreProSettings() {
    if (chromeFingerprint) this.chromeFingerprint = true;
  }

  /// Pro mode (blob schema 4) — every remaining option of the pinned core
  /// (see core_pro_settings.dart). Its defaults are the core's own, so a
  /// fresh object folds nothing.
  CoreProSettings pro;

  // ---- TLS ClientHello fragmentation — REMOVED (S3.10, item 15) ----
  // The owner: «TLS Fragment … پیش‌فرض خاموش و کلاً از اپ حذف بشه». The
  // option is gone from the UI and the engine: the preset is ALWAYS off,
  // a stored «on» value from an older build is read as off (and written
  // back as off on the next save), and neither the core's argument list
  // (`--fragment*`) nor the SNI probe's environment
  // (`AETHER_MASQUE_H2_FRAGMENT*`) ever carries it again. The getter
  // stays so the older readers keep finding the key ('off').
  FragmentPreset get fragmentPreset => FragmentPreset.off;

  /// Ignored — the fragment option no longer exists (S3.10, item 15).
  set fragmentPreset(FragmentPreset _) {}

  /// Custom-mode shard size, `n` or `a-b` bytes (cli.rs `--fragment-size`).
  String fragmentSize;

  /// Custom-mode inter-shard delay, `n` or `a-b` ms (`--fragment-delay`).
  String fragmentDelay;

  // ---- TLS ----
  // v1.1 — the hand-tuned fingerprint switches (GREASE, sigalgs, OCSP,
  // SCT, session ticket, extension permutation, groups, key shares, the
  // cipher lists) are RETIRED: every one of them could only move the
  // ClientHello AWAY from the Chrome fingerprint the core mimics by
  // default — never a censorship win, often a self-inflicted block. Old
  // blobs carrying them are ignored (= the core's Chrome default).

  /// true ⇒ `--tls-verify`: pin the MASQUE gateway certificate.
  bool tlsVerify;

  /// Aether 2.5.0 — the server names of the MASQUE handshakes, in the
  /// user's order (`--masque-sni a,b,c`, always passed explicitly — see
  /// [effectiveMasqueSnis]). The first entry is the primary name.
  ///
  /// SNI Manager 2.0 — the single source of truth of the SELECTION. It may
  /// be empty (0/6); a connect then sends the app default
  /// ([effectiveMasqueSnis]) because the core needs one name.
  List<String> masqueSnis;

  /// SNI Manager 2.0 — the user's custom names (part of the AVAILABLE
  /// list; selecting one is a separate act). Stable ids survive edits.
  List<CustomSni> customSnis;

  /// SNI Scanner 2.2 — WHEN each selected name was picked, oldest first
  /// (the FIFO order that decides which name a 7th pick evicts). It is a
  /// separate list from [masqueSnis] on purpose: [masqueSnis] is the
  /// order the CORE tries the names in (best first after «Select Top 6»),
  /// this is the order the USER picked them in. Never read it raw — use
  /// [sniSelectionOrder], which reconciles it with the selection (a name
  /// no longer selected is dropped, a selected name it lacks — an old blob,
  /// or a write that only touched [masqueSnis] — is appended in
  /// [masqueSnis] order).
  List<String> masqueSniOrder;

  /// The reconciled FIFO order: exactly the selected names, oldest first.
  List<String> get sniSelectionOrder {
    final sel = <String>[];
    for (final raw in masqueSnis) {
      if (!isValidSni(raw)) continue;
      final n = normalizeSni(raw);
      if (!sel.contains(n)) sel.add(n);
      if (sel.length == kMaxMasqueSnis) break;
    }
    final out = <String>[];
    for (final raw in masqueSniOrder) {
      final n = normalizeSni(raw);
      if (sel.contains(n) && !out.contains(n)) out.add(n);
    }
    for (final n in sel) {
      if (!out.contains(n)) out.add(n);
    }
    return out;
  }

  /// The primary (first) MASQUE server name. Setting it replaces the
  /// whole list with that one name (the pre-2.5.0 single-name model).
  String get masqueSni => masqueSnis.isEmpty ? kDefaultMasqueSni : masqueSnis.first;
  set masqueSni(String v) => masqueSnis = <String>[v];

  // ---- Aether 2.5.0: HTTP/3 handshake hand-off + gool NAT64 exit ----

  /// `--handshake-via` mode; only folded on HTTP/3 (see
  /// [AetherArguments.handshakeViaValue]).
  HandshakeViaMode handshakeViaMode;

  /// The lower-case region for [HandshakeViaMode.country] (it is also the
  /// exit country: the adapter pins `--exit-loc` to it).
  String handshakeViaCountry;

  /// The user's own proxy URL for [HandshakeViaMode.proxy].
  String handshakeViaProxy;

  /// `--nat64` for gool (auto = nothing passed).
  Nat64Exit nat64Exit;

  /// v1.1 — true ⇒ `--tls-cert-compression brotli --tls-alps new`: the two
  /// extensions real Chrome sends that the core leaves out by default, so
  /// the ClientHello reads closer to a real browser.
  ///
  /// Pro mode (schema 4) — the switch is now a VIEW of the TLS fingerprint
  /// lab ([CoreProSettings]): on ⇔ the lab offers brotli + ALPS «new»
  /// (any other lab field may be set on top). Setting it writes those two
  /// lab fields, so the argument bytes are exactly the v1.1 ones.
  bool get chromeFingerprint =>
      pro.tlsCertCompression.trim() == 'brotli' &&
      pro.tlsAlps == TlsAlps.current;
  set chromeFingerprint(bool on) {
    if (on) {
      pro.tlsCertCompression = 'brotli';
      pro.tlsAlps = TlsAlps.current;
    } else if (chromeFingerprint) {
      pro.tlsCertCompression = '';
      pro.tlsAlps = TlsAlps.none;
    }
  }

  // ---- scan / endpoint ----

  /// v1.1 — reuse the last successful scan result (`--quick-reconnect`) or
  /// scan fresh on every connect (`--no-quick-reconnect`).
  bool reuseLastScan;

  /// v1.1 — a manual MASQUE/WireGuard endpoint (`--peer ip:port`, skips
  /// the scan). Empty = scan as usual.
  String manualPeer;

  // ---- transport ----
  bool h2Transport; // true ⇒ `--h2` (HTTP/2 over TCP); false = H3/QUIC

  /// S3.11 item 4 — true once the USER moved the HTTP/2 switch. Only then
  /// is a saved [h2Transport] restored as saved; otherwise the current
  /// default applies (same rule as [legModeExplicit]).
  bool h2Explicit;

  /// S3.11 item 3 — true once the USER changed the SNI selection (pick,
  /// unpick, «Select top 6», rename / delete of a selected name). Without
  /// it a saved selection equal to the old one-name default migrates to
  /// [defaultSniSelection].
  bool sniExplicit;
  bool quicV2; // false ⇒ `--no-quic-v2`

  // ---- engine-wide ----
  NoizeProfile noize; // ≠ default ⇒ `--noize`
  CoreLogLevel logLevel; // ≠ info ⇒ `--log-level`

  // ---- psiphon family ----
  PsiphonFronting psiphonFronting; // ≠ auto ⇒ `--psiphon-mode`
  String cdnSni; // non-empty ⇒ `--psiphon-cdn-sni`
  String cdnIps; // non-empty ⇒ `--psiphon-cdn-ips`

  /// v4.31 — `--psiphon-cdn-sets` (#91): which of the built-in fronting
  /// edge lists to use (e.g. `psiphon-akamai,vercel`); empty = all of
  /// them (the core's own default).
  String cdnSets;

  /// v4.31 — `AETHER_PSIPHON_READY_SECS` (env-only, default 180): how long
  /// the core waits for psiphon to tunnel. The adapter also widens its
  /// own walk budget past this so a slower psiphon is not failed by the
  /// app before the core itself gives up.
  int psiphonReadySecs;

  /// v4.31 — `--psiphon-server-entries` (#94): pasted psiphon server
  /// entries (the JSON blob the official clients export); empty = the
  /// built-in discovery.
  String psiphonServerEntries;

  // ---- tor family ----
  TorBridgePolicy torBridges; // off ⇒ `--no-tor-bridges`

  /// v4.31 — the MANUAL bridge lines (one per line, `obfs4 …` /
  /// `webtunnel …`); joined with `;` into `AETHER_TOR_BRIDGES` when
  /// [torBridges] == custom — exactly what repeated `--tor-bridge` args
  /// produce (cli.rs append(), tor.rs splits on `;`/newline).
  String torBridgeLines;

  /// v4.31 — `AETHER_TOR_DIRECT_SECS` (env-only, default 75): how long tor
  /// tries the plain direct path before bridges.
  int torDirectSecs;

  /// v4.31 — `AETHER_TOR_BRIDGE_SECS` (env-only, default 360): the longest
  /// any ONE bridge may take.
  int torBridgeSecs;

  TorLogLevel torLog; // ≠ info ⇒ env `AETHER_TOR_LOG` (env-only in the pin)

  /// Lantern — the sidecar's `--connect-timeout` budget in seconds
  /// (30–300, default 180): how long Radiance may take to fetch its config
  /// and reach a Lantern server before the walk fails.
  int lanternConnectSecs;

  /// Lantern tunnel — relay the device's UDP through Lantern's SOCKS
  /// (default on). Off ⇒ zeptun's `udp = false`: every UDP flow is
  /// refused at open with ICMP port-unreachable, so apps fall back to TCP
  /// at once instead of waiting on a UDP path.
  bool lanternUdp;

  /// Windows parity (2026-12-21) — the System Proxy connection mode: with
  /// [ConnectionMode.proxy] on Windows, the OS proxy points at AETHONE's
  /// routing front (never at a core's raw port) for the session, and the
  /// previous Windows proxy state is restored on disconnect / exit. Off
  /// (default) keeps the plain local-SOCKS proxy mode. Ignored elsewhere.
  bool systemProxy;

  /// Lantern tunnel — zeptun speaks strictly sequential SOCKS5 to the
  /// sidecar (`pipeline = false` + `optimistic_data = false`), the same
  /// shape Telegram's own SOCKS client uses on 1822 (owner round: the
  /// TUN stalled Telegram while the direct 1822 proxy connected at once).
  /// Default on; one loopback round trip per flow is the whole cost.
  bool lanternStrictSocks;

  // ---- v4.31: the family-mode WARP legs + the dial layer ----

  /// v4.31c — the Aether protocol under the TOR family's combined modes
  /// (chain + reverse; the owner's deferred «انتخاب پروتکل هسته ایتر»
  /// option, per family since round 8). Default MASQUE (v1.0.1 decree;
  /// the v4.19 WireGuard default is retired).
  AetherLegProtocol torLegProtocol;

  /// v4.31c — the Aether protocol under the PSIPHON family's combined
  /// modes. Default MASQUE (v1.0.1).
  AetherLegProtocol psiphonLegProtocol;

  /// v1.2 — the Aether protocol under BOTH Lantern combined modes («Lantern
  /// over WARP» + «WARP over Lantern»), the Lantern family's own pick on the
  /// Lantern settings page — independent of [torLegProtocol] and
  /// [psiphonLegProtocol] (its own JSON key; an older blob has no key and
  /// takes the default, MASQUE — never another family's value: the legacy
  /// single `aetherLegProtocol` predates the Lantern hybrids and is NOT
  /// migrated into it). In «WARP over Lantern» the UDP-needing legs
  /// (WireGuard, GOOL Classic) map to MASQUE and MASQUE runs over HTTP/2
  /// (AetherArguments.protocolArgs / lanternHybridCore).
  AetherLegProtocol lanternLegProtocol;

  /// AHRE — Manual/Auto per family for the combined-mode base (see
  /// [LegMode]); default Auto.
  LegMode torLegMode;
  LegMode psiphonLegMode;
  LegMode lanternLegMode;

  /// The families ('tor' / 'psiphon' / 'lantern') whose base mode the user
  /// explicitly chose on its settings page: only those survive a load as
  /// saved; any other saved mode was the old implicit default and reads as
  /// the current default (Auto).
  final Set<String> legModeExplicit;

  /// The user's explicit base-mode choice for [family] (the settings pages
  /// call this; it records the choice as explicit).
  void setLegMode(String family, LegMode mode) {
    switch (family) {
      case 'tor':
        torLegMode = mode;
      case 'psiphon':
        psiphonLegMode = mode;
      case 'lantern':
        lanternLegMode = mode;
      default:
        return;
    }
    legModeExplicit.add(family);
  }

  /// The IP version of the dial (`-4`/`-6`/`--dual`); default = the
  /// core's own v4.
  IpVersion ipVersion;

  /// `--upstream` (#3, e.g. `socks5://host:port`): dial THROUGH another
  /// proxy. Only folded for PLAIN Aether modes — the reverse family modes
  /// own this variable internally for their carrier (lib.rs L203-244) and
  /// a user value there would fight the chain itself. Empty = off.
  String upstreamProxy;

  // ---- v4.31: ECH (encrypted SNI) ----
  EchMode echMode;

  /// base64 ECH key (`--ech <base64>`; only in [EchMode.manual]).
  String echKey;

  /// The DoH resolver `--ech auto` asks for the key (`--ech-dns`, e.g.
  /// `https://1.1.1.1/dns-query` or `udp://1.1.1.1`); empty = the core
  /// default (udp://1.1.1.1).
  String echDns;

  // v1.1 — `--ech-domain` is retired: only cloudflare-ech.com carries the
  // key Cloudflare's edges decrypt, which is the core's own default.

  // ---- routing (expert) ----
  String routeBlock; // non-empty ⇒ `--route-block` (comma/newline list)
  String routeDirect; // non-empty ⇒ `--route-direct`

  /// v4.22 — UI-only: the core page's expert toggle (reveals the TLS +
  /// engine panels). Persisted with the rest so the page reopens the way
  /// the user left it; NEVER read by the engine layer.
  bool expertRevealed;

  /// The effective shard size/delay for the CURRENT preset (custom fields
  /// only matter in custom mode) — what the UI preview and the adapter
  /// both read, so they can never disagree.
  ({String size, String delay}) get effectiveFragment {
    switch (fragmentPreset) {
      case FragmentPreset.off:
        return (size: '', delay: '');
      case FragmentPreset.standard:
        return (size: '', delay: ''); // bare --fragment: core defaults
      case FragmentPreset.balanced:
        return (size: '40-100', delay: '10-20');
      case FragmentPreset.aggressive:
        return (size: '1-3', delay: '1-3');
      case FragmentPreset.custom:
        return (size: fragmentSize.trim(), delay: fragmentDelay.trim());
    }
  }

  /// The name `--masque-sni` carries: the user's pick when it is a valid
  /// domain, else the app default. Always explicit on the arg list so a
  /// leftover `AETHER_MASQUE_SNI` (the SNI health test sets it in-process)
  /// can never outlive a connect.
  String get effectiveMasqueSni => effectiveMasqueSnis.first;

  /// Aether 2.5.0 — the valid, normalized, de-duplicated names in the
  /// user's order (capped at [kMaxMasqueSnis]); the app default when none
  /// survives. `--masque-sni` carries them comma-joined.
  List<String> get effectiveMasqueSnis {
    final out = <String>[];
    for (final raw in masqueSnis) {
      if (!isValidSni(raw)) continue;
      final n = normalizeSni(raw);
      if (!out.contains(n)) out.add(n);
      if (out.length == kMaxMasqueSnis) break;
    }
    return out.isEmpty ? <String>[kDefaultMasqueSni] : out;
  }

  /// The `--handshake-via` value this layer asks for, before the
  /// transport/protocol gating of the adapter: null = off or invalid.
  String? get handshakeViaSetting {
    switch (handshakeViaMode) {
      case HandshakeViaMode.off:
        return null;
      case HandshakeViaMode.country:
        final c = handshakeViaCountry.trim().toLowerCase();
        return RegExp(r'^[a-z]{2}$').hasMatch(c) ? c.toUpperCase() : null;
      case HandshakeViaMode.proxy:
        final p = handshakeViaProxy.trim();
        return isValidHandshakeProxy(p) ? p : null;
    }
  }

  // ---- serialization (one JSON blob; unknown/missing keys fall back) ----

  /// Blob format version. v2 (SNI round) retired the fingerprint/perf/
  /// keepalive keys and made [masqueSni] always explicit; v1 blobs are
  /// migrated by [fromJson].
  ///
  /// v3 (Aether 2.5.0) — [masqueSnis] (a list) replaces the single
  /// `masqueSni`, plus the handshake-via and NAT64 keys. A v2 blob's
  /// `masqueSni` seeds the list; v1 keeps its own migration.
  ///
  /// v4 (Pro mode) — the `pro` map ([CoreProSettings]) and the two quieter
  /// log levels. The schema number lives under `schema`; the `v` key stays
  /// [legacyReaderVersion] (3) on purpose: a 1.0.6 build accepts only
  /// v ∈ {1,2,3} and would reset EVERY setting on an unknown `v`, while
  /// with `v: 3` it reads all its own keys (they are all still written,
  /// `chromeFingerprint` included) and simply ignores `pro`/`schema`.
  static const int blobVersion = 4;

  /// The `v` a schema-4 blob carries for the older readers (see above).
  static const int legacyReaderVersion = 3;

  Map<String, dynamic> toJson() => {
        'v': legacyReaderVersion,
        'schema': blobVersion,
        'fragmentPreset': fragmentPreset.name,
        'fragmentSize': fragmentSize,
        'fragmentDelay': fragmentDelay,
        'tlsVerify': tlsVerify,
        'chromeFingerprint': chromeFingerprint,
        'reuseLastScan': reuseLastScan,
        'manualPeer': manualPeer,
        'masqueSnis': masqueSnis,
        // SNI Manager 2.0 — its presence also marks an explicit (possibly
        // empty) selection list; older builds ignore the key.
        'customSnis': [for (final c in customSnis) c.toJson()],
        // SNI Scanner 2.2 — the FIFO pick order (oldest first), always the
        // reconciled form; older builds ignore the key.
        'masqueSniOrder': sniSelectionOrder,
        // Kept for a downgrade to a pre-2.5.0 build (it reads this key).
        'masqueSni': masqueSni,
        'h2Transport': h2Transport,
        // S3.11 items 3 + 4 — explicit-choice markers (older builds ignore)
        // A value that differs from the current default was chosen (by
        // the user, or migrated from a choice): it is written as explicit,
        // so a reload never swaps it for the default (round-trip stable).
        'h2Explicit': h2Explicit || h2Transport != kH2TransportDefault,
        'sniExplicit': sniExplicit ||
            !_sameList(sniSelectionOrder, defaultSniSelection()),
        'quicV2': quicV2,
        'noize': noize.name,
        'logLevel': logLevel.name,
        'psiphonFronting': psiphonFronting.name,
        'cdnSni': cdnSni,
        'cdnIps': cdnIps,
        'cdnSets': cdnSets,
        'psiphonReadySecs': psiphonReadySecs,
        'psiphonServerEntries': psiphonServerEntries,
        'torBridges': torBridges.name,
        'torBridgeLines': torBridgeLines,
        'torDirectSecs': torDirectSecs,
        'torBridgeSecs': torBridgeSecs,
        'torLog': torLog.name,
        'lanternConnectSecs': lanternConnectSecs,
        'lanternUdp': lanternUdp,
        'systemProxy': systemProxy,
        'lanternStrictSocks': lanternStrictSocks,
        'torLegProtocol': torLegProtocol.name,
        'psiphonLegProtocol': psiphonLegProtocol.name,
        'lanternLegProtocol': lanternLegProtocol.name,
        'torLegMode': torLegMode.name,
        'psiphonLegMode': psiphonLegMode.name,
        'lanternLegMode': lanternLegMode.name,
        'legModeExplicit': (legModeExplicit.toList()..sort()),
        'ipVersion': ipVersion.name,
        'upstreamProxy': upstreamProxy,
        'echMode': echMode.name,
        'echKey': echKey,
        'echDns': echDns,
        'routeBlock': routeBlock,
        'routeDirect': routeDirect,
        'expertRevealed': expertRevealed,
        'handshakeViaMode': handshakeViaMode.name,
        'handshakeViaCountry': handshakeViaCountry,
        'handshakeViaProxy': handshakeViaProxy,
        'nat64Exit': nat64Exit.name,
        // Schema 4 — Pro mode (older builds ignore the key).
        'pro': pro.toJson(),
      };

  /// Parses a persisted blob; a malformed/old blob returns the built-in
  /// defaults (persistence must never crash the startup).
  static CoreSettings fromJson(dynamic raw) {
    if (raw is! Map) return CoreSettings();
    final m = raw.cast<String, dynamic>();
    final version = m['v'];
    if (version != 1 &&
        version != 2 &&
        version != legacyReaderVersion &&
        version != blobVersion) {
      return CoreSettings();
    }
    // v3 and later share the list-shaped SNI keys (schema 4 writes v: 3).
    final modern = version == legacyReaderVersion || version == blobVersion;
    final s = CoreSettings();
    T? pickEnum<T extends Enum>(Iterable<T> values, Object? v) {
      if (v is! String) return null;
      for (final t in values) {
        if (t.name == v) return t;
      }
      return null;
    }

    // S3.10 (item 15) — migration: a stored fragment preset (any value,
    // «on» included) is dropped; the setting is always off now.
    if (m['fragmentSize'] is String) s.fragmentSize = m['fragmentSize'];
    if (m['fragmentDelay'] is String) s.fragmentDelay = m['fragmentDelay'];
    // v1.1 — the retired fingerprint keys (tlsCustom, disableGrease,
    // greaseSigalgs, echGrease, sessionTicket, ocsp, sct, extPermutation,
    // tlsGroups, keyShares, ciphers12/13), perf and keepalive are ignored.
    if (m['tlsVerify'] is bool) s.tlsVerify = m['tlsVerify'];
    // Schema 4 — the Pro map. A blob without it (every pre-Pro install, or
    // one an older build re-wrote) migrates the v1.1 switch into the TLS
    // lab, so its argument bytes stay exactly what they were.
    final rawPro = m['pro'];
    if (rawPro is Map) {
      s.pro = CoreProSettings.fromJson(rawPro);
    } else if (m['chromeFingerprint'] == true) {
      s.chromeFingerprint = true;
    }
    if (m['reuseLastScan'] is bool) s.reuseLastScan = m['reuseLastScan'];
    if (m['manualPeer'] is String &&
        isValidPeer(m['manualPeer'] as String)) {
      s.manualPeer = (m['manualPeer'] as String).trim();
    }
    // SNI migration. v1 only applied `masqueSni` under the old «custom TLS»
    // switch, and an empty value meant the core default — now blocked on
    // several networks. A v1 value that was really in effect (custom TLS
    // on, a valid domain) is kept; anything else takes the new app
    // default. A v2 blob carries the user's explicit pick.
    // v3 (Aether 2.5.0) — the list; invalid entries are dropped, an empty
    // result falls back to the v2 single key, then to the app default.
    final rawList = m['masqueSnis'];
    final fromList = <String>[
      if (modern && rawList is List)
        for (final e in rawList)
          if (e is String && isValidSni(e)) normalizeSni(e),
    ];
    // SNI Manager 2.0 — a blob that carries `customSnis` was written by
    // the manager, whose selection may legitimately be empty (0/6).
    final managerBlob = modern && m['customSnis'] is List;
    if (fromList.isNotEmpty) {
      s.masqueSnis = fromList.toSet().take(kMaxMasqueSnis).toList();
    } else if (managerBlob && rawList is List && rawList.isEmpty) {
      s.masqueSnis = <String>[];
    } else {
      final rawSni = m['masqueSni'];
      if (rawSni is String && isValidSni(rawSni)) {
        final inEffect = version != 1 || m['tlsCustom'] == true;
        if (inEffect) s.masqueSni = normalizeSni(rawSni);
      }
    }
    // SNI Manager 2.0 — custom entries (invalid / duplicate ones dropped,
    // presets never duplicated as custom). Migration: a selected name that
    // is neither a preset nor a known custom entry (a pre-2.0 custom pick,
    // which only lived in the selection) becomes a custom entry, so it
    // stays available after it is deselected.
    final customs = <CustomSni>[];
    final seenHosts = <String>{...kMasqueSniPresets};
    final seenIds = <String>{};
    final rawCustoms = m['customSnis'];
    if (rawCustoms is List) {
      for (final e in rawCustoms) {
        final c = CustomSni.fromJson(e);
        if (c == null || !seenIds.add(c.id) || !seenHosts.add(c.host)) continue;
        customs.add(c);
      }
    }
    for (final n in s.masqueSnis) {
      final h = normalizeSni(n);
      if (seenHosts.add(h)) {
        customs.add(CustomSni(id: 'm-$h', host: h)); // deterministic: stable across restores
      }
    }
    s.customSnis = customs;
    // SNI Scanner 2.2 — the FIFO pick order. A blob without it (every
    // pre-2.2 install) migrates deterministically to the selection order
    // itself (the order the names were appended in by the 2.0 toggle), so
    // the earliest-listed name is the oldest pick; the getter reconciles
    // anything partial or invalid the same way.
    final rawOrder = m['masqueSniOrder'];
    s.masqueSniOrder = <String>[
      if (rawOrder is List)
        for (final e in rawOrder)
          if (e is String && isValidSni(e)) normalizeSni(e),
    ];
    s.masqueSniOrder = s.sniSelectionOrder;
    // S3.11 item 4 — a saved transport is restored only when the user
    // chose it (h2Explicit) or the new default is switched off; a blob
    // from before the marker (the user never moved it, as far as the app
    // can tell) takes the current default.
    s.h2Explicit = m['h2Explicit'] == true;
    if (m['h2Transport'] is bool && (s.h2Explicit || !kH2TransportDefault)) {
      s.h2Transport = m['h2Transport'];
    }
    // S3.11 item 3 — SNI selection migration: a blob without the marker
    // whose selection is still the old one-name default ([chatgpt.com], or
    // nothing saved at all) takes [defaultSniSelection]; any other
    // selection (the user's own picks, or an explicitly emptied list) is
    // the user's choice: kept, and marked explicit from now on.
    s.sniExplicit = m['sniExplicit'] == true;
    if (!s.sniExplicit && kSniFirstSixDefault) {
      final sel = s.sniSelectionOrder;
      final untouched = sel.length == 1 && sel.single == kDefaultMasqueSni;
      final emptiedByUser = managerBlob && rawList is List && rawList.isEmpty;
      if (untouched) {
        s.masqueSnis = defaultSniSelection();
        s.masqueSniOrder = s.sniSelectionOrder;
      } else if (_sameList(sel, defaultSniSelection())) {
        // already the current default: keeps following it (unmarked)
      } else if (sel.isNotEmpty || emptiedByUser) {
        s.sniExplicit = true;
      }
    }
    if (m['quicV2'] is bool) s.quicV2 = m['quicV2'];
    // v2.1.0 — the retired custom-resolver key ('dns') is deliberately
    // ignored: a legacy blob carrying a poisoned resolver must NOT keep
    // breaking the core after the field's removal.
    s.noize = pickEnum(NoizeProfile.values, m['noize']) ?? s.noize;
    s.logLevel = pickEnum(CoreLogLevel.values, m['logLevel']) ?? s.logLevel;
    s.psiphonFronting =
        pickEnum(PsiphonFronting.values, m['psiphonFronting']) ?? s.psiphonFronting;
    if (m['cdnSni'] is String) s.cdnSni = m['cdnSni'];
    if (m['cdnIps'] is String) s.cdnIps = m['cdnIps'];
    if (m['cdnSets'] is String) s.cdnSets = m['cdnSets'];
    if (m['psiphonReadySecs'] is int && (m['psiphonReadySecs'] as int) > 0) {
      s.psiphonReadySecs = m['psiphonReadySecs'];
    }
    if (m['psiphonServerEntries'] is String) {
      s.psiphonServerEntries = m['psiphonServerEntries'];
    }
    s.torBridges = pickEnum(TorBridgePolicy.values, m['torBridges']) ?? s.torBridges;
    if (m['torBridgeLines'] is String) s.torBridgeLines = m['torBridgeLines'];
    if (m['torDirectSecs'] is int && (m['torDirectSecs'] as int) > 0) {
      s.torDirectSecs = m['torDirectSecs'];
    }
    if (m['torBridgeSecs'] is int && (m['torBridgeSecs'] as int) > 0) {
      s.torBridgeSecs = m['torBridgeSecs'];
    }
    s.torLog = pickEnum(TorLogLevel.values, m['torLog']) ?? s.torLog;
    if (m['lanternConnectSecs'] is int) {
      s.lanternConnectSecs = (m['lanternConnectSecs'] as int).clamp(30, 300);
    }
    if (m['lanternUdp'] is bool) s.lanternUdp = m['lanternUdp'];
    if (m['systemProxy'] is bool) s.systemProxy = m['systemProxy'];
    if (m['lanternStrictSocks'] is bool) {
      s.lanternStrictSocks = m['lanternStrictSocks'];
    }
    // v4.31c — the per-family legs, with the v4.31 single-field migration:
    // an old blob's aetherLegProtocol seeds BOTH families (the value the
    // user picked once applies to each family's own page from now on).
    final legacyLeg =
        pickEnum(AetherLegProtocol.values, m['aetherLegProtocol']);
    s.torLegProtocol =
        pickEnum(AetherLegProtocol.values, m['torLegProtocol']) ??
        legacyLeg ??
        s.torLegProtocol;
    s.psiphonLegProtocol =
        pickEnum(AetherLegProtocol.values, m['psiphonLegProtocol']) ??
        legacyLeg ??
        s.psiphonLegProtocol;
    // v1.2 — the Lantern family's own leg. Absent (every pre-1.2 blob) or
    // unknown → the default MASQUE; deliberately NOT seeded from the legacy
    // aetherLegProtocol nor from the tor/psiphon picks (independent family).
    s.lanternLegProtocol =
        pickEnum(AetherLegProtocol.values, m['lanternLegProtocol']) ??
        s.lanternLegProtocol;
    // AHRE — only an EXPLICIT user choice is restored as saved; an absent,
    // unknown or merely implicit (pre-2026-12-19 default) value takes the
    // current default, Auto.
    final explicit = m['legModeExplicit'];
    if (explicit is List) {
      for (final f in explicit) {
        if (f == 'tor' || f == 'psiphon' || f == 'lantern') {
          s.legModeExplicit.add(f as String);
        }
      }
    }
    LegMode mode(String f, Object? v, LegMode d) =>
        s.legModeExplicit.contains(f) ? (pickEnum(LegMode.values, v) ?? d) : d;
    s.torLegMode = mode('tor', m['torLegMode'], s.torLegMode);
    s.psiphonLegMode = mode('psiphon', m['psiphonLegMode'], s.psiphonLegMode);
    s.lanternLegMode = mode('lantern', m['lanternLegMode'], s.lanternLegMode);
    s.ipVersion = pickEnum(IpVersion.values, m['ipVersion']) ?? s.ipVersion;
    if (m['upstreamProxy'] is String) s.upstreamProxy = m['upstreamProxy'];
    s.echMode = pickEnum(EchMode.values, m['echMode']) ?? s.echMode;
    if (m['echKey'] is String) s.echKey = m['echKey'];
    if (m['echDns'] is String) s.echDns = m['echDns'];
    if (m['routeBlock'] is String) s.routeBlock = m['routeBlock'];
    if (m['routeDirect'] is String) s.routeDirect = m['routeDirect'];
    if (m['expertRevealed'] is bool) s.expertRevealed = m['expertRevealed'];
    // Aether 2.5.0 keys (absent from v1/v2 blobs → the defaults: off/auto).
    s.handshakeViaMode =
        pickEnum(HandshakeViaMode.values, m['handshakeViaMode']) ??
        s.handshakeViaMode;
    final hvc = m['handshakeViaCountry'];
    if (hvc is String && RegExp(r'^[a-z]{2}$').hasMatch(hvc.toLowerCase())) {
      s.handshakeViaCountry = hvc.toLowerCase();
    }
    if (m['handshakeViaProxy'] is String) {
      s.handshakeViaProxy = (m['handshakeViaProxy'] as String).trim();
    }
    s.nat64Exit = pickEnum(Nat64Exit.values, m['nat64Exit']) ?? s.nat64Exit;
    return s;
  }

  /// The exact prefs payload (a JSON string under one key).
  String encode() => jsonEncode(toJson());

  @override
  bool operator ==(Object other) {
    if (other is! CoreSettings) return false;
    return other.encode() == encode();
  }

  @override
  int get hashCode => encode().hashCode;
}

/// S3.11 items 3 + 4 — order-insensitive equality of two SNI selections.
bool _sameList(List<String> a, List<String> b) =>
    a.length == b.length && a.toSet().containsAll(b);
