/// Telegram Proxy (Windows) — the Flutter side of the runner's tgProxy*
/// methods on `aethone/engine` (notes/tgproxy-contract.md, «Native API»).
///
/// The proxy is a separate local subsystem (a loopback MTProto proxy for
/// Telegram Desktop), NOT a VPN protocol: its lifecycle does not follow the
/// VPN session. Only the Windows runner answers these methods; everywhere
/// else [TelegramProxyClient.supported] is false and nothing is called
/// (Android is untouched).
///
/// Contract notes, mirrored from sdm_win_client.dart:
///  * an answer is a map (or a JSON string of one); `{"error":reason}` is a
///    failure;
///  * a missing method (an older runner) is [TgProxyError] `no-handler`, a
///    platform failure `channel`, an unreadable answer `bad-answer` — the
///    page then says the feature is unavailable instead of crashing;
///  * the secret is never part of the status: it is fetched with
///    [TelegramProxyClient.secret] only when the user asks to see / copy it
///    or a link that carries it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Why a tgProxy* call did not give a usable answer.
class TgProxyError implements Exception {
  const TgProxyError(this.code, [this.detail = '']);

  /// the runner's reason, or `channel` / `no-handler` / `bad-answer`
  final String code;
  final String detail;

  @override
  String toString() => 'TgProxyError($code${detail.isEmpty ? '' : ': $detail'})';
}

/// The supervisor's state (`tgProxyStatus.state`).
enum TgProxyState {
  off,
  starting,
  running,
  degraded,
  crashed,
  blocked,
  portConflict,
  missingBinary,

  /// a value this build does not know yet (kept, never guessed)
  unknown;

  static TgProxyState parse(Object? v) => switch (v) {
        'off' => off,
        'starting' => starting,
        'running' => running,
        'degraded' => degraded,
        'crashed' => crashed,
        'blocked' => blocked,
        'port-conflict' => portConflict,
        'missing-binary' => missingBinary,
        _ => unknown,
      };
}

/// What the state chip on the proxy page says — one headline that keeps
/// «the proxy runs» apart from «Telegram's traffic flows through it», from
/// «Telegram's servers cannot be reached» and from «stopped by a data limit».
///
/// The traffic-based chips (working / degraded / checking / reconnecting /
/// quiet) need history and come from [TgProxyHealth]
/// (telegram_proxy_health.dart); [TgProxyStatus.chipFor] is the snapshot
/// rule for a single map and never claims «connected».
enum TgProxyChip {
  off,
  starting,

  /// the local proxy listens; Telegram has not used it in this run
  proxyRunning,

  /// working: bytes come back from Telegram's servers right now
  telegramConnected,

  /// the proxy runs but Telegram's servers cannot be reached (sustained)
  upstreamFailing,

  /// traffic flows but some of Telegram's servers fail
  degraded,

  /// Telegram attached / a failure just began: too early to tell
  checking,

  /// after a network (VPN) change or an automatic restart
  reconnecting,

  /// Telegram used the proxy in this run; nothing moves right now
  quiet,

  /// stopped and held by a Smart Data Manager limit
  blockedByLimit,
  portConflict,
  crashed,
  missingBinary,
  unknown,
}

/// A read-only view over the `tgProxyStatus` map. Every field tolerates a
/// missing / mistyped value (an older or newer runner).
class TgProxyStatus {
  TgProxyStatus(Map<String, dynamic> raw) : raw = Map.unmodifiable(raw);

  final Map<String, dynamic> raw;

  bool get enabled => raw['enabled'] == true;
  String get stateName => _str('state', 'off');
  TgProxyState get state => TgProxyState.parse(raw['state'] ?? 'off');

  /// the port the proxy listens on (or will); 0 = not known yet
  int get port => _int('port');

  /// the configured port when the runner reports it apart from [port]:
  /// 0 = automatic. null = not reported (older runner).
  int? get configPort {
    final v = raw['configPort'];
    return v is num ? v.toInt() : null;
  }

  /// true / false when the runner says whether the port is automatic;
  /// null = not reported.
  bool? get portAuto {
    final v = raw['portAuto'];
    if (v is bool) return v;
    final c = configPort;
    return c == null ? null : c == 0;
  }

  String get link => _str('link');
  String get linkHttps => _str('linkHttps');
  int get pid => _int('pid');
  String get lastError => _str('lastError');
  String get lastLine => _str('lastLine');

  /// `ok` | `failing` | '' (not known yet)
  String get upstream => _str('upstream');

  /// `connected` | `idle` | '' — the launcher's «a local connection is
  /// open» flag. Telegram Desktop opens short-lived connections, so it
  /// flaps every second: a hint for retries, never proof of traffic.
  String get client => _str('client');
  int get statsUp => _int('statsUp');
  int get statsDown => _int('statsDown');
  int get restarts => _int('restarts');
  int get ifIndex => _int('ifIndex');
  bool get quotaBlocked => raw['quotaBlocked'] == true;

  /// the Smart Data Manager id of the proxy image ('' = not reported)
  String get appId => _str('appId');
  String get version => _str('version');

  /// native addendum: the supervisor gave up after repeated crashes
  bool get crashLoop => raw['crashLoop'] == true;

  /// native addendum: next automatic retry (epoch ms; 0 = none)
  int get retryAt => _int('retryAt');

  /// native addendum: whether the bundled binary is there (null = not reported)
  bool? get binaryPresent {
    final v = raw['binaryPresent'];
    return v is bool ? v : null;
  }

  /// The port the user set: [configPort] when it is a fixed one, else the
  /// port the proxy listens on, else [TgProxyPortInput.defaultPort].
  int get displayPort {
    final c = configPort;
    if (c != null && c > 0) return c;
    return port > 0 ? port : TgProxyPortInput.defaultPort;
  }

  /// the local listening address, e.g. `127.0.0.1:1443` ('' while unknown)
  String get address => port > 0 ? '${TgProxyLinks.host}:$port' : '';

  /// true while the proxy process is meant to be up
  bool get isUp =>
      state == TgProxyState.running || state == TgProxyState.degraded || state == TgProxyState.starting;

  TgProxyChip get chip => chipFor(this);

  /// The pure SNAPSHOT chip rule (tested) for one map without history. A
  /// quota block wins over everything: the proxy is down because of the
  /// user's own limit, not because it broke. A running proxy is
  /// «running» (or «servers unreachable» on the upstream flag): whether
  /// Telegram's traffic flows needs two byte samples — [TgProxyHealth].
  static TgProxyChip chipFor(TgProxyStatus s) {
    if (s.quotaBlocked || s.state == TgProxyState.blocked) return TgProxyChip.blockedByLimit;
    switch (s.state) {
      case TgProxyState.off:
        return TgProxyChip.off;
      case TgProxyState.starting:
        return TgProxyChip.starting;
      case TgProxyState.missingBinary:
        return TgProxyChip.missingBinary;
      case TgProxyState.portConflict:
        return TgProxyChip.portConflict;
      case TgProxyState.crashed:
        return TgProxyChip.crashed;
      case TgProxyState.degraded:
        return TgProxyChip.upstreamFailing;
      case TgProxyState.running:
        if (s.upstream == 'failing') return TgProxyChip.upstreamFailing;
        return TgProxyChip.proxyRunning;
      case TgProxyState.blocked:
        return TgProxyChip.blockedByLimit;
      case TgProxyState.unknown:
        return TgProxyChip.unknown;
    }
  }

  String _str(String k, [String d = '']) {
    final v = raw[k];
    return v is String ? v : d;
  }

  int _int(String k) {
    final v = raw[k];
    return v is num ? v.toInt() : 0;
  }
}

/// `tg://proxy` / `https://t.me/proxy` links (Telegram's own format). The
/// secret is the 32-hex MTProto secret; the link carries it with the `dd`
/// (padded intermediate) prefix the proxy expects.
abstract final class TgProxyLinks {
  static const String host = '127.0.0.1';

  static final RegExp _hex32 = RegExp(r'^[0-9a-fA-F]{32}$');

  /// The link form of [secret] (`dd` + 32 hex, lower case), or null when it
  /// is not a valid secret.
  static String? linkSecret(String secret) {
    var s = secret.trim();
    if (s.length == 34 && s.toLowerCase().startsWith('dd')) s = s.substring(2);
    if (!_hex32.hasMatch(s)) return null;
    return 'dd${s.toLowerCase()}';
  }

  static String _query(int port, String secret) {
    final ls = linkSecret(secret);
    if (ls == null) throw ArgumentError.value('<secret>', 'secret', 'not a 32-hex MTProto secret');
    if (port < 1 || port > 65535) throw ArgumentError.value(port, 'port');
    return 'server=$host&port=$port&secret=$ls';
  }

  static String tg(int port, String secret) => 'tg://proxy?${_query(port, secret)}';

  static String https(int port, String secret) => 'https://t.me/proxy?${_query(port, secret)}';

  /// The link as shown on screen while the secret is hidden.
  static String masked(int port) => 'tg://proxy?server=$host&port=$port&secret=dd••••••••';
}

/// The port field: empty / «auto» = automatic (0), else 1..65535.
abstract final class TgProxyPortInput {
  /// The proxy's default port (a fixed port, not an automatic pick): the
  /// page shows it, offers «Reset to 1443» and uses it while the runner
  /// has not reported a configured port yet.
  static const int defaultPort = 1443;

  /// The lowest port the page lets a user pick (below are system ports).
  static const int minUserPort = 1024;

  /// A port the user typed in the «Change port» dialog: digits only,
  /// [minUserPort]..65535; null otherwise.
  static int? parseUser(String text) {
    final v = parse(text);
    return v == null || v < minUserPort ? null : v;
  }

  /// The port to send (0 = automatic), or null when [text] is not a port.
  static int? parse(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;
    if (!RegExp(r'^[0-9]{1,5}$').hasMatch(t)) return null;
    final v = int.parse(t);
    if (v < 1 || v > 65535) return null;
    return v;
  }
}

class TelegramProxyClient {
  TelegramProxyClient({MethodChannel? channel, this.supportedOverride})
      : _ch = channel ?? const MethodChannel('aethone/engine');

  final MethodChannel _ch;

  /// tests: force [supported] (null = by platform)
  final bool? supportedOverride;

  static TelegramProxyClient instance = TelegramProxyClient();

  /// Windows only (the same gate as the SDM Windows client).
  bool get supported => supportedOverride ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows);

  // ---- events -------------------------------------------------------------

  static final StreamController<TgProxyStatus> _events = StreamController<TgProxyStatus>.broadcast();

  /// `onTgProxyState` from the runner (the status map), as it arrives.
  Stream<TgProxyStatus> get states => _events.stream;

  /// Called by the engine adapter's platform-call handler (the channel has
  /// one handler for the whole app). A malformed payload is dropped.
  static void deliverPlatformEvent(Object? args) {
    final m = _asMap(args);
    if (m == null || m['error'] != null) return;
    _events.add(TgProxyStatus(m));
  }

  // ---- calls --------------------------------------------------------------

  static Map<String, dynamic>? _asMap(Object? v) {
    Object? x = v;
    if (x is String) {
      if (x.isEmpty) return null;
      try {
        x = jsonDecode(x);
      } on FormatException {
        return null;
      }
    }
    if (x is Map) return x.map((k, val) => MapEntry('$k', val));
    return null;
  }

  Future<Map<String, dynamic>> _map(String method, [Map<String, Object?>? args]) async {
    if (!supported) throw const TgProxyError('unsupported');
    final Object? raw;
    try {
      raw = await _ch.invokeMethod<Object?>(method, args);
    } on MissingPluginException catch (e) {
      throw TgProxyError('no-handler', e.message ?? method);
    } on PlatformException catch (e) {
      throw TgProxyError('channel', '${e.code} ${e.message ?? ''}'.trim());
    }
    if (raw == null) throw TgProxyError('bad-answer', '$method: empty');
    final m = _asMap(raw);
    if (m == null) throw TgProxyError('bad-answer', '$method: not an object');
    final err = m['error'];
    if (err != null) throw TgProxyError(err is String && err.isNotEmpty ? err : 'error', method);
    return m;
  }

  Future<TgProxyStatus> _status(String method, [Map<String, Object?>? args]) async =>
      TgProxyStatus(await _map(method, args));

  Future<TgProxyStatus> status() => _status('tgProxyStatus');

  Future<TgProxyStatus> setEnabled(bool enabled) => _status('tgProxySetEnabled', {'enabled': enabled});

  Future<TgProxyStatus> restart() => _status('tgProxyRestart');

  /// [port]: 0 = automatic, else 1..65535 (a busy fixed port answers state
  /// `port-conflict`). Only the fields given are sent.
  Future<TgProxyStatus> config({int? port, bool? regenerateSecret}) {
    if (port != null && (port < 0 || port > 65535)) {
      throw ArgumentError.value(port, 'port');
    }
    return _status('tgProxyConfig', {
      'port': ?port,
      if (regenerateSecret == true) 'regenerateSecret': true,
    });
  }

  /// The 32-hex secret. Only on an explicit user request; never logged.
  Future<String> secret() async {
    final m = await _map('tgProxySecret');
    final s = m['secret'];
    if (s is! String || TgProxyLinks.linkSecret(s) == null) {
      throw const TgProxyError('bad-answer', 'tgProxySecret: no valid secret');
    }
    return s;
  }

  /// Opens the `tg://proxy` link in Telegram (ShellExecute on the runner).
  /// Throws with the runner's reason when it could not.
  Future<void> openTelegram() async {
    final m = await _map('tgProxyOpenTelegram');
    if (m['ok'] != true) {
      final e = m['error'];
      throw TgProxyError(e is String && e.isNotEmpty ? e : 'open-failed');
    }
  }

  /// The newest [maxLines] lines of the (redacted) proxy log.
  Future<List<String>> readLog({int maxLines = 200}) async {
    final m = await _map('tgProxyReadLog', {'maxLines': maxLines});
    final v = m['lines'];
    if (v is! List) return const [];
    return [for (final l in v) if (l is String) l];
  }

  /// The Smart Data Manager id of the proxy image (for sdmUpsertRule /
  /// sdmGrant / sdmSetScope). The runner answers it as a JSON string like
  /// every sdm* method; a map is accepted too.
  Future<String> sdmAppId() async {
    final m = await _map('sdmTgProxyAppId');
    final id = m['appId'];
    if (id is! String || id.isEmpty) throw const TgProxyError('bad-answer', 'sdmTgProxyAppId: no appId');
    return id;
  }
}
