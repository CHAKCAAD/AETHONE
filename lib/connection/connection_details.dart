/// Connection details — the entry point a session really uses (gateway IP,
/// port, SNI, carrier) next to the exit the end-to-end probe measured.
///
/// Sources, best first (all read AFTER the session is Connected):
///  1. the `[+] [connection] hop=… carrier=… transport=… peer=… sni=…` lines
///     the patched core logs once a MASQUE hop's data plane answered
///     (scripts/aether-connection-info.patch, modes/masque.rs
///     connection_line) — one per hop, so MASQUE, gool's outer hop and both
///     masque-in-masque hops; the SNI is the one the handshake really sent;
///  2. the core's own `*lastconn.toml` (lastconn.rs save / save_masque):
///     the gateway, and for MASQUE the SNI, carrier and obfuscation profile;
///     WireGuard writes the gateway only;
///  3. the core's stock log lines: `[+] using cloudflare edge <ip:port>` and
///     `[+] psiphon reached a server at <ip>` (no port, no SNI).
///
/// Every reader is limited to THIS session: the log text is only the bytes
/// the capture grew by since the connect began ([sessionSlice]), and a
/// lastconn file only counts when it was written after the connect began.
/// Nothing found ⇒ null: the sheet says so, it never shows a guess.
library;

import 'dart:convert';

/// Where a [ConnectionDetails] came from (shown as a footnote).
enum ConnectionDetailsSource { coreLine, lastconn, logLine }

/// One hop of the path the session uses to leave the device.
class ConnectionHop {
  const ConnectionHop({
    required this.role,
    required this.host,
    this.port,
    this.carrier,
    this.transport,
    this.sni,
  });

  /// `masque` (the only hop), `outer` / `inner` (gool, masque-in-masque),
  /// `wireguard` or `psiphon`.
  final String role;

  /// The gateway's IP address (IPv6 without brackets).
  final String host;

  final int? port;

  /// `masque-h3`, `masque-h2` or `wireguard` when known.
  final String? carrier;

  /// `udp` / `tcp` when known.
  final String? transport;

  /// The TLS server name the handshake sent (MASQUE only).
  final String? sni;

  /// `host:port`, IPv6 bracketed; the bare host without a port.
  String get address {
    final h = host.contains(':') ? '[$host]' : host;
    return port == null ? h : '$h:$port';
  }

  @override
  bool operator ==(Object other) =>
      other is ConnectionHop &&
      other.role == role &&
      other.host == host &&
      other.port == port &&
      other.carrier == carrier &&
      other.transport == transport &&
      other.sni == sni;

  @override
  int get hashCode => Object.hash(role, host, port, carrier, transport, sni);

  @override
  String toString() => 'ConnectionHop($role $address $carrier $transport $sni)';
}

/// What the details sheet shows for the live session.
class ConnectionDetails {
  const ConnectionDetails({
    required this.hops,
    required this.source,
    this.obfsProfile,
    this.exitIp,
    this.exitColo,
    this.exitCountryCode,
    this.pingMs,
  });

  /// Entry hops, outermost first. May be empty when only the exit is known.
  final List<ConnectionHop> hops;
  final ConnectionDetailsSource? source;

  /// The obfuscation (noize) profile the core saved with the gateway.
  final String? obfsProfile;

  final String? exitIp;
  final String? exitColo;
  final String? exitCountryCode;
  final int? pingMs;

  bool get hasEntry => hops.isNotEmpty;

  ConnectionDetails withExit({
    String? exitIp,
    String? exitColo,
    String? exitCountryCode,
    int? pingMs,
  }) =>
      ConnectionDetails(
        hops: hops,
        source: source,
        obfsProfile: obfsProfile,
        exitIp: exitIp ?? this.exitIp,
        exitColo: exitColo ?? this.exitColo,
        exitCountryCode: exitCountryCode ?? this.exitCountryCode,
        pingMs: pingMs ?? this.pingMs,
      );

  /// Plain text for the clipboard (labels in English on purpose: it is
  /// meant for bug reports and config sharing).
  String toClipboardText() {
    final b = StringBuffer();
    for (final h in hops) {
      b.writeln('[${h.role}]');
      b.writeln('ip: ${h.host}');
      if (h.port != null) b.writeln('port: ${h.port}');
      if (h.sni != null) b.writeln('sni: ${h.sni}');
      if (h.carrier != null) b.writeln('carrier: ${h.carrier}');
      if (h.transport != null) b.writeln('transport: ${h.transport}');
    }
    if (obfsProfile != null) b.writeln('profile: $obfsProfile');
    if (exitIp != null) b.writeln('exit ip: $exitIp');
    if (exitColo != null) b.writeln('exit colo: $exitColo');
    if (exitCountryCode != null) b.writeln('exit country: $exitCountryCode');
    if (pingMs != null) b.writeln('ping: $pingMs ms');
    return b.toString().trimRight();
  }
}

abstract final class ConnectionDetailsParser {
  static final RegExp _coreLine = RegExp(
    r'\[\+\] \[connection\] hop=(\S+) carrier=(\S+) transport=(\S+) '
    r'peer=(\S+) sni=(\S+)',
  );

  static final RegExp _edgeLine =
      RegExp(r'\[\+\] using cloudflare edge (\S+)');

  static final RegExp _psiphonLine =
      RegExp(r'\[\+\] psiphon reached a server at (\S+)');

  /// The text the capture grew by since the connect began: [tailText] is the
  /// LAST bytes of the capture (as read now), [startTotal] / [nowTotal] the
  /// capture's total size when the connect began and now.
  ///
  /// A capture that shrank (rotated or cleared) since the start leaves no
  /// exact boundary: the whole tail is returned, and the callers keep only
  /// the LAST line of each kind, which is this session's.
  static String sessionSlice(String tailText, int? startTotal, int nowTotal) {
    if (startTotal == null || nowTotal < startTotal) return tailText;
    final grown = nowTotal - startTotal;
    if (grown == 0) return '';
    final bytes = utf8.encode(tailText);
    if (grown >= bytes.length) return tailText;
    return utf8.decode(
      bytes.sublist(bytes.length - grown),
      allowMalformed: true,
    );
  }

  /// `1.2.3.4:443` / `[2606:4700::1]:443` / `1.2.3.4` → (host, port).
  static (String, int?)? splitHostPort(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    if (s.startsWith('[')) {
      final close = s.indexOf(']');
      if (close < 0) return null;
      final host = s.substring(1, close);
      final rest = s.substring(close + 1);
      if (rest.isEmpty) return (host, null);
      if (!rest.startsWith(':')) return null;
      final port = int.tryParse(rest.substring(1));
      return port == null ? null : (host, port);
    }
    final colons = ':'.allMatches(s).length;
    if (colons == 1) {
      final at = s.indexOf(':');
      final port = int.tryParse(s.substring(at + 1));
      if (port == null || at == 0) return null;
      return (s.substring(0, at), port);
    }
    // A bare IPv4 address, or a bare IPv6 address (several colons).
    return (s, null);
  }

  /// The hops the patched core reported, the LAST line of each hop label,
  /// outer hops first.
  static List<ConnectionHop> parseCoreLines(String logText) {
    final byRole = <String, ConnectionHop>{};
    for (final m in _coreLine.allMatches(logText)) {
      final hp = splitHostPort(m.group(4)!);
      if (hp == null) continue;
      final role = m.group(1)!;
      // A later line for the same hop (a reconnect) replaces the earlier one;
      // remove first so the map's order follows the latest lines.
      byRole.remove(role);
      byRole[role] = ConnectionHop(
        role: role,
        host: hp.$1,
        port: hp.$2,
        carrier: m.group(2),
        transport: m.group(3),
        sni: m.group(5),
      );
    }
    final hops = byRole.values.toList();
    hops.sort((a, b) => _rank(a.role).compareTo(_rank(b.role)));
    return hops;
  }

  static int _rank(String role) => role == 'inner' ? 1 : 0;

  /// The core's `*lastconn.toml` (flat `key = "value"` lines; `recent` is
  /// an array and ignored). Null without a usable `peer`.
  static ({ConnectionHop hop, String? profile})? parseLastconn(String toml) {
    final values = <String, String>{};
    for (final line in const LineSplitter().convert(toml)) {
      final m = RegExp(r'^\s*([a-z_]+)\s*=\s*"([^"]*)"\s*$').firstMatch(line);
      if (m != null) values[m.group(1)!] = m.group(2)!;
    }
    final hp = splitHostPort(values['peer'] ?? '');
    if (hp == null) return null;
    final carrier = _nonEmpty(values['carrier']);
    final transport = switch (carrier) {
      'masque-h2' => 'tcp',
      'masque-h3' || 'wireguard' => 'udp',
      _ => null,
    };
    return (
      hop: ConnectionHop(
        role: carrier == 'wireguard' ? 'wireguard' : 'masque',
        host: hp.$1,
        port: hp.$2,
        carrier: carrier,
        transport: transport,
        sni: _nonEmpty(values['sni']),
      ),
      profile: _nonEmpty(values['profile']),
    );
  }

  /// The stock `[+] using cloudflare edge …` line (the last one).
  static ConnectionHop? parseEdgeLine(String logText) {
    final matches = _edgeLine.allMatches(logText).toList();
    if (matches.isEmpty) return null;
    final hp = splitHostPort(matches.last.group(1)!);
    if (hp == null) return null;
    return ConnectionHop(role: 'masque', host: hp.$1, port: hp.$2);
  }

  /// The stock `[+] psiphon reached a server at …` line (the last one).
  static ConnectionHop? parsePsiphonLine(String logText) {
    final matches = _psiphonLine.allMatches(logText).toList();
    if (matches.isEmpty) return null;
    final hp = splitHostPort(matches.last.group(1)!);
    if (hp == null) return null;
    return ConnectionHop(role: 'psiphon', host: hp.$1, port: hp.$2);
  }

  /// Puts the sources together for one session: [sessionLog] is the
  /// session's slice of the core log, [lastconnToml] a lastconn file
  /// written during the session (null when none was). Null when no source
  /// names any hop.
  static ConnectionDetails? resolve({
    required String sessionLog,
    String? lastconnToml,
  }) {
    final saved = lastconnToml == null ? null : parseLastconn(lastconnToml);
    var hops = parseCoreLines(sessionLog);
    ConnectionDetailsSource? source;
    String? profile;
    if (hops.isNotEmpty) {
      source = ConnectionDetailsSource.coreLine;
      // The saved profile belongs to the gateway it was saved with.
      if (saved != null &&
          hops.any((h) => h.host == saved.hop.host && h.port == saved.hop.port)) {
        profile = saved.profile;
      }
    } else if (saved != null) {
      hops = [saved.hop];
      source = ConnectionDetailsSource.lastconn;
      profile = saved.profile;
    } else {
      final edge = parseEdgeLine(sessionLog);
      if (edge != null) {
        hops = [edge];
        source = ConnectionDetailsSource.logLine;
      }
    }
    // Psiphon rides on top of the WARP leg (or alone): its server is one
    // more hop, after the ones it is carried by.
    final psiphon = parsePsiphonLine(sessionLog);
    if (psiphon != null) {
      hops = [...hops, psiphon];
      source ??= ConnectionDetailsSource.logLine;
    }
    if (hops.isEmpty) return null;
    return ConnectionDetails(hops: hops, source: source, obfsProfile: profile);
  }

  static String? _nonEmpty(String? v) =>
      (v == null || v.trim().isEmpty) ? null : v.trim();
}
