/// M4.4 — Fox (EXPERIMENTAL) on the Dart side: the `aethone/fox` channel,
/// the native gate, and the typed error mapping (docs/M4.4-FOX-ENGINE-
/// WIRING.md §3.2–3.3).
///
/// The native side is the only authority on whether Fox exists for this
/// user (`FoxFeature`: default OFF, never on in a release build) and whether
/// it is signed in (a committed vault credential). Nothing secret crosses
/// this channel: every reply is flags, typed codes, ports and counters.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core_pro_settings.dart' show kFoxSocksPort;

/// What went wrong, typed (Kotlin `E_*` code → kind; §3.2).
enum FoxErrorKind {
  disabled,
  notSignedIn,
  vault,
  auth,
  upstream,
  timeout,
  quota,
  region,
  portBusy,
  config,
  held,
  unsupported,
  state,
  ipc,
  foxDied,

  /// Proxy mode: the Fox SOCKS secret never leaves the native side.
  tunnelOnly,

  /// No `aethone/fox` channel on this platform/build.
  unavailable,
  unknown,
}

/// Kotlin E_* code → [FoxErrorKind]. Total: anything unknown is [unknown].
FoxErrorKind foxErrorKindOf(String? code) => switch (code) {
      'E_DISABLED' => FoxErrorKind.disabled,
      'E_NOT_SIGNED_IN' => FoxErrorKind.notSignedIn,
      'E_VAULT' => FoxErrorKind.vault,
      'E_AUTH' => FoxErrorKind.auth,
      'E_UPSTREAM' => FoxErrorKind.upstream,
      'E_NET_TIMEOUT' => FoxErrorKind.timeout,
      'E_QUOTA' => FoxErrorKind.quota,
      'E_REGION' => FoxErrorKind.region,
      'E_PORT_BUSY' => FoxErrorKind.portBusy,
      'E_CONFIG' => FoxErrorKind.config,
      'E_HELD' => FoxErrorKind.held,
      'E_UNSUPPORTED' ||
      'E_API' ||
      'E_LOAD' ||
      'E_NO_CORE' ||
      'E_START' =>
        FoxErrorKind.unsupported,
      'E_STATE' => FoxErrorKind.state,
      'E_IPC' || 'E_RESTART_REQUIRED' => FoxErrorKind.ipc,
      'E_FOX_DIED' => FoxErrorKind.foxDied,
      'E_UNAVAILABLE' => FoxErrorKind.unavailable,
      _ => FoxErrorKind.unknown,
    };

/// The failure code the connection store sees: `fox.<kind>`.
String foxFailureCode(FoxErrorKind k) => 'fox.${k.name}';

/// The native gate's answer.
@immutable
class FoxGate {
  const FoxGate({
    required this.visible,
    required this.signedIn,
    required this.vault,
    this.debuggable = false,
  });

  /// Fox does not exist (off / no channel / release build).
  static const FoxGate hidden =
      FoxGate(visible: false, signedIn: false, vault: 'not_checked');

  final bool visible;
  final bool signedIn;
  final String vault;
  final bool debuggable;

  static FoxGate fromMap(Map<Object?, Object?>? m) {
    if (m == null) return hidden;
    return FoxGate(
      visible: m['visible'] == true,
      signedIn: m['signedIn'] == true,
      vault: (m['vault'] as String?) ?? 'unknown',
      debuggable: m['debuggable'] == true,
    );
  }
}

/// One start/stop/status/probe reply.
@immutable
class FoxReply {
  const FoxReply({
    required this.ok,
    this.code,
    this.message,
    this.port,
    this.running = false,
    this.pingMs,
    this.ip,
    this.loc,
  });

  final bool ok;
  final String? code;
  final String? message;
  final int? port;
  final bool running;
  final int? pingMs;
  final String? ip;
  final String? loc;

  FoxErrorKind get kind => foxErrorKindOf(code);

  static FoxReply fromMap(Map<Object?, Object?>? m) {
    if (m == null) {
      return const FoxReply(ok: false, code: 'E_IPC', message: 'no reply');
    }
    return FoxReply(
      ok: m['ok'] == true,
      code: m['code'] as String?,
      message: m['message'] as String?,
      port: (m['port'] as num?)?.toInt(),
      running: m['running'] == true,
      pingMs: (m['pingMs'] as num?)?.toInt(),
      ip: m['ip'] as String?,
      loc: m['loc'] as String?,
    );
  }
}

/// The `aethone/fox` channel. A missing channel (tests, desktop) is the
/// hidden gate / an `unavailable` failure — never an exception.
class FoxEngineChannel {
  FoxEngineChannel([MethodChannel? channel])
      : _ch = channel ?? const MethodChannel(name);

  static const String name = 'aethone/fox';

  /// Fox's only listener (reserved; core_pro_settings).
  static const int port = kFoxSocksPort;

  final MethodChannel _ch;

  Future<Map<Object?, Object?>?> _call(String method,
      [Map<String, Object?>? args]) async {
    try {
      return await _ch.invokeMethod<Map<Object?, Object?>>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      return {'ok': false, 'code': 'E_IPC', 'message': '${e.code}: ${e.message}'};
    }
  }

  Future<FoxGate> gate() async {
    final m = await _call('gate');
    final g = FoxGate.fromMap(m);
    FoxExperimental.visible.value = g.visible;
    return g;
  }

  Future<FoxReply> start() async =>
      FoxReply.fromMap(await _call('start') ?? _unavailable);

  Future<FoxReply> stop() async =>
      FoxReply.fromMap(await _call('stop') ?? const {'ok': true});

  Future<FoxReply> status() async => FoxReply.fromMap(
      await _call('status') ?? const {'ok': false, 'running': false});

  Future<FoxReply> probe({int timeoutMs = 15000}) async => FoxReply.fromMap(
      await _call('probe', {'timeoutMs': timeoutMs}) ?? _unavailable);

  /// M4.6.1 — opens the native Fox sign-in screen (debug builds only; the
  /// native side refuses everywhere else and says why in `code`).
  Future<FoxReply> signInBegin() async =>
      FoxReply.fromMap(await _call('signInBegin') ?? _unavailable);

  /// M4.6.1 — the sign-in's non-secret state (no token ever crosses here).
  Future<FoxSignInState> signInState() async =>
      FoxSignInState.fromMap(await _call('signInState'));

  Future<FoxSignInState> signInCancel() async =>
      FoxSignInState.fromMap(await _call('signInCancel'));

  static const Map<Object?, Object?> _unavailable = {
    'ok': false,
    'code': 'E_UNAVAILABLE',
    'message': 'the aethone/fox channel is not available in this build',
  };
}

/// M4.6.1 — what Dart may know about a Fox browser sign-in. By contract the
/// native side sends states, codes and a MASKED email only; unknown keys
/// (and anything token-shaped) are ignored, never kept.
class FoxSignInState {
  const FoxSignInState({
    required this.attempt,
    required this.state,
    this.reason,
    this.retryable = false,
    this.accountHint,
    this.sessionLeftOpen = false,
    this.policy,
  });

  factory FoxSignInState.fromMap(Map<Object?, Object?>? m) {
    if (m == null) {
      return const FoxSignInState(attempt: 0, state: 'idle', policy: 'unavailable');
    }
    final a = m['attempt'];
    final s = m['state'];
    final r = m['reason'];
    final h = m['accountHint'];
    final p = m['policy'];
    return FoxSignInState(
      attempt: a is int ? a : 0,
      state: s is String ? s : 'idle',
      reason: r is String ? r : null,
      retryable: m['retryable'] == true,
      accountHint: h is String && h.contains('***') ? h : null,
      sessionLeftOpen: m['sessionLeftOpen'] == true,
      policy: p is String ? p : null,
    );
  }

  final int attempt;
  final String state;
  final String? reason;
  final bool retryable;
  final String? accountHint;
  final bool sessionLeftOpen;
  final String? policy;

  /// "done" means the account is stored — NOT that Fox is connected.
  bool get signedIn => state == 'done';
}

/// UI visibility of the experimental Fox tile. False until the native gate
/// answered `visible: true` (so release builds, desktop and tests that never
/// ask show nothing).
abstract final class FoxExperimental {
  static final ValueNotifier<bool> visible = ValueNotifier<bool>(false);
}
