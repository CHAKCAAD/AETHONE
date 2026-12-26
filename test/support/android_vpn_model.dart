// Security Phase 1.2 × IAPE — a model of Android's VPN OWNERSHIP for the
// Dart adapter tests, written from the AOSP contract (Vpn.java /
// VpnService.java; notes in docs/security-phase1.2.md), not from the
// adapter's implementation:
//
//  * exactly one package is the prepared VPN owner (mPackage); a package
//    the user consented to once (appop ACTIVATE_VPN) becomes owner again
//    by calling prepare() — prepare() is a TAKEOVER, not a query
//    (Vpn.prepare → prepareInternal), and the previous owner's interface is
//    reset and it gets a one-way onRevoke;
//  * establish() succeeds only for the owner;
//  * "the user chose another VPN" = that app's prepareInternal; Settings ›
//    Disconnect = prepareInternal(LEGACY_VPN);
//  * our onRevoke is delivered after the takeover (binder, one-way): the
//    model can deliver it to native immediately and hold its EVENT to Dart
//    back (the window the native intent gate closes).
//
// The app's native half (MainActivity.prepareVpn / AethoneVpnService start
// gate / onRevoke with net/VpnIntentGate.kt) is mirrored by the channel
// handler below, in the same order as the Kotlin code (pinned by the
// source guards in VpnIntentRevocationTest.kt).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aethone/connection/aether_ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const String engineChannelName = 'aethone/engine';

class AndroidVpnModel {
  static const me = 'aethone';
  static const other = 'com.other.vpn';
  static const legacy = '[Legacy VPN]';

  String owner = legacy;
  final Set<String> consented = {me};

  // ---- AETHONE's native half -------------------------------------------
  int revocations = 0; // VpnIntentGate
  int _noteRevocations = 0;
  int nativeSession = 0; // AethoneVpnService.sessionId
  bool sessionUp = false; // our session TUN carries the VPN network
  bool holdUp = false; // our protection-hold TUN

  // ---- observation -------------------------------------------------------
  int prepareCalls = 0; // VpnService.prepare() by AETHONE
  int takeoversByUs = 0; // ... that took the VPN from ANOTHER app
  int startRequests = 0;
  final List<String> calls = [];

  /// Every startVpn argument map, in order (AHRE M7: the nativeRetarget key).
  final List<Map<Object?, Object?>> startArgs = [];
  final List<String> stopReasons = [];

  /// Core Lifecycle Phase 1 — the session each APPLIED stop carried, the
  /// latest noted start (AethoneVpnService.liveSession) and the stops the
  /// native StopGate rule ignored as stale (a stop of an older session than
  /// the latest noted start never touches the newer session).
  final List<int?> stopSessions = [];

  /// AHRE M6 — net/RecoveryKeep.kt: native grants a keep only for the
  /// verified live session (noted == running, our session TUN up, no hold,
  /// still the owner). [keepAllowed] = false models any other refusal.
  bool keepAllowed = true;
  final List<String> keepOutcomes = [];
  int? keptSession;
  final List<int?> staleStops = [];
  int noted = 0;

  /// Core Lifecycle Phase 1 — what `vpnStatus` answers (process recreation).
  Map<String, Object?> status = <String, Object?>{'running': false, 'port': null};
  final List<Map<String, Object?>> sentToDart = [];

  /// Dart events not yet delivered (onRevoke ran natively, its event is
  /// still on its way to Dart).
  final List<Map<String, Object?>> heldEvents = [];
  bool holdRevokeEvents = false;

  /// The consent dialog: when [consented] lacks us, prepareVpn answers
  /// needsPermission and the user's answer is [dialogAnswer] after
  /// [dialogDelay] (null = the user never answers).
  bool? dialogAnswer = true;
  Duration dialogDelay = const Duration(milliseconds: 200);

  /// The consent dialog is showing (opened by prepareVpn, closed by the
  /// user's answer or dismissed by `cancelVpnConsent`).
  bool dialogOpen = false;
  int _dialogSerial = 0;

  /// Dialogs dismissed natively (MainActivity.cancelVpnConsent).
  int consentDismissals = 0;

  /// The user taps the dialog NOW (a tap that races the dismissal):
  /// grant = the system dialog's own prepareInternal(us).
  void answerDialogNow(bool grant) {
    _dialogSerial++;
    dialogOpen = false;
    if (grant) {
      consented.add(me);
      _prepareInternal(me);
    }
    _emitLater({
      'event': 'permission',
      'granted': grant,
      'revocations': revocations,
    });
  }

  /// How long the service takes from startVpn to `up`.
  Duration upDelay = const Duration(milliseconds: 120);

  /// A stop that takes this long (by stop reason) before it takes effect
  /// (a slow onDestroy / engine stop).
  final Map<String, Duration> stopDelay = {};

  /// The next start fails natively with this `down` reason (e.g.
  /// 'start-threw:…' — an engine/start failure, not ownership).
  String? failNextStart;

  /// Revoke events reach Dart in the same turn (microtask) instead of a
  /// later timer — lands them inside the awaiting cleanup that follows.
  bool fastRevokeEvents = false;

  /// Hooks the tests use to land an event at an exact point.
  void Function(String reason)? onStop;
  void Function(int session)? onStart;

  bool get oursActive => owner == me && (sessionUp || holdUp);

  // ---- Android (system) ----------------------------------------------------

  bool _prepare() {
    prepareCalls++;
    if (owner == me && !consented.contains(me)) {
      // the current prepared package lost its consent: unprepare it
      _prepareInternal(legacy);
      return false;
    }
    if (owner != me) {
      if (consented.contains(me)) {
        if (owner != legacy) takeoversByUs++;
        _prepareInternal(me);
        return true;
      }
      return false;
    }
    return true;
  }

  void _prepareInternal(String pkg) {
    final hadOurs = owner == me && (sessionUp || holdUp);
    if (owner == me) {
      sessionUp = false;
      holdUp = false;
    }
    owner = pkg;
    if (hadOurs) _onRevoke();
  }

  /// AethoneVpnService.onRevoke (count first, then the event).
  void _onRevoke() {
    revocations++;
    final ev = <String, Object?>{
      'event': 'revoked',
      'session': nativeSession,
      'revocations': revocations,
    };
    if (holdRevokeEvents) {
      heldEvents.add(ev);
    } else if (fastRevokeEvents) {
      sentToDart.add(ev);
      scheduleMicrotask(() => unawaited(emitToDart(ev)));
    } else {
      _emitLater(ev);
    }
  }

  /// The user chose another VPN app (its consent dialog / prepare()).
  void otherVpnTakesOver() {
    consented.add(other);
    _prepareInternal(other);
  }

  /// Settings › VPN › AETHONE › Disconnect.
  void settingsDisconnect() {
    if (owner == me) _prepareInternal(legacy);
  }

  /// Settings › Forget / consent withdrawn: our appop is gone.
  void consentWithdrawn() {
    consented.remove(me);
    if (owner == me) _prepareInternal(legacy);
  }

  void releaseHeldEvents() {
    final evs = List.of(heldEvents);
    heldEvents.clear();
    for (final e in evs) {
      _emitLater(e);
    }
  }

  /// A native event to Dart (later, never re-entrantly inside a call).
  void emitLater(Map<String, Object?> ev) => _emitLater(ev);

  void _emitLater(Map<String, Object?> ev) {
    Timer(Duration.zero, () {
      sentToDart.add(ev);
      unawaited(emitToDart(ev));
    });
  }

  // ---- the channel ------------------------------------------------------------

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(engineChannelName),
            (call) async {
      calls.add(call.method);
      final args = (call.arguments as Map?)?.cast<Object?, Object?>();
      switch (call.method) {
        case 'paths':
          return <String, Object?>{
            'filesDir': '/data/test/files',
            'nativeLibraryDir': '/data/test/lib',
          };
        case 'prepareVpn':
          // MainActivity.prepareVpn(result, intent)
          final token = (args?['intent'] as int?) ?? revocations;
          if (token != revocations) {
            return <String, Object?>{
              'needsPermission': false,
              'revoked': true,
              'revocations': token,
            };
          }
          final prepared = _prepare();
          if (prepared) {
            return <String, Object?>{
              'needsPermission': false,
              'revocations': token,
            };
          }
          final answer = dialogAnswer;
          final dialog = ++_dialogSerial;
          dialogOpen = true;
          if (answer != null) {
            Timer(dialogDelay, () {
              if (dialog != _dialogSerial || !dialogOpen) return; // dismissed
              dialogOpen = false;
              if (answer) {
                consented.add(me);
                // the dialog's own prepareInternal(us): the user's consent
                _prepareInternal(me);
              }
              _emitLater({
                'event': 'permission',
                'granted': answer,
                'revocations': revocations, // MainActivity: intentGate.mint()
              });
            });
          }
          return <String, Object?>{
            'needsPermission': true,
            'revocations': token,
          };
        case 'cancelVpnConsent':
          // MainActivity.cancelVpnConsent: finishActivity → RESULT_CANCELED
          // (no prepareInternal: the user never confirmed).
          if (dialogOpen) {
            dialogOpen = false;
            consentDismissals++;
            _emitLater({
              'event': 'permission',
              'granted': false,
              'revocations': revocations,
            });
          }
          return null;
        case 'startVpn':
          startRequests++;
          startArgs.add(Map<Object?, Object?>.of(args ?? const {}));
          keptSession = null; // an accepted start ends a keep
          final session = args?['session'] as int? ?? 0;
          noted = session; // AethoneVpnService.noteStart
          // MainActivity.startVpn → AethoneVpnService.noteStart(session, intent)
          final walkPrepared = args?['intent'] != null;
          _noteRevocations = (args?['intent'] as int?) ?? revocations;
          onStart?.call(session);
          final failWith = failNextStart;
          failNextStart = null;
          Timer(upDelay, () {
            nativeSession = session;
            if (failWith != null) {
              _emitLater({'event': 'down', 'reason': failWith, 'session': session});
              return;
            }
            // startReserved: the intent gate, then prepare(), then establish
            if (_noteRevocations != revocations) {
              _emitLater({'event': 'down', 'reason': 'revoked', 'session': session});
              return;
            }
            // a start of a Dart walk (intent token) never re-prepares
            if ((!walkPrepared && !_prepare()) || owner != me) {
              _emitLater({
                'event': 'down',
                'reason': 'establish-failed',
                'session': session,
              });
              return;
            }
            sessionUp = true;
            holdUp = false;
            _emitLater({'event': 'up', 'port': args?['port'], 'session': session});
          });
          return null;
        case 'stopVpn':
          final reason = args?['reason'] as String? ?? 'user';
          // Core Lifecycle Phase 1 — net/StopGate.kt
          final stopSession = args?['session'] as int?;
          if (stopSession != null && stopSession > 0 && stopSession < noted) {
            staleStops.add(stopSession);
            return <String, Object?>{'outcome': 'stale'};
          }
          stopSessions.add(stopSession);
          stopReasons.add(reason);
          keptSession = null; // every applied stop ends a keep
          final delay = stopDelay[reason];
          if (delay != null) await Future<void>.delayed(delay);
          // Phase 1.2: no prepare() on any stop path. A reconnect keeps a
          // blocking hold — only possible while we are the owner.
          if (reason == 'reconnect' && owner == me && (sessionUp || holdUp)) {
            holdUp = true;
          } else {
            holdUp = false;
          }
          sessionUp = false;
          onStop?.call(reason);
          return null;
        case 'keepTunnelForRecovery':
          final session = args?['session'] as int? ?? 0;
          final ok = keepAllowed &&
              session > 0 &&
              session == noted &&
              session == nativeSession &&
              sessionUp &&
              !holdUp &&
              owner == me;
          keepOutcomes.add(ok ? 'kept' : 'refused');
          if (ok) keptSession = session;
          return ok
              ? <String, Object?>{'outcome': 'kept', 'session': session}
              : <String, Object?>{'outcome': 'refused', 'reason': 'model'};
        case 'vpnTerminalFailure':
          // AHRE M6: a failure while a keep is active is the FAILURE stop of
          // the kept session (AethoneVpnService.terminalFailure).
          if (keptSession != null) {
            keptSession = null;
            stopReasons.add('failure');
            sessionUp = false;
            holdUp = false; // the kill-switch hold is not modelled here
          }
          return null;
        case 'vpnStatus':
          return status;
        case 'coreHoldStatus':
          return <String, Object?>{'running': false, 'port': null};
        case 'getCoreJob':
          return <String, Object?>{'job': null};
        case 'zeptunCounters':
          return <String, Object?>{'rxBytes': 1, 'txBytes': 1};
      }
      return null;
    });
  }
}

/// Native → Dart (`onTunnelEvent`).
Future<void> emitToDart(Map<String, Object?> args) async {
  final data = const StandardMethodCodec()
      .encodeMethodCall(MethodCall('onTunnelEvent', args));
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(engineChannelName, data, (ByteData? _) {});
}

/// The core: each start follows its scripted outcome — 'ok' (its SOCKS
/// listener serves the trace), 'hang' (listener up, the data path never
/// answers: the walk sits in its probe), 'dead' (exits at once). The
/// listener lives exactly as long as the job (bind on start, close on
/// cancel), like the real in-process core.
class ScriptedCore implements AetherCoreApi {
  ScriptedCore(this.port, this.outcomes);
  final int port;
  final List<String> outcomes;
  int starts = 0;
  final List<int> cancelled = [];
  bool _done = false;

  /// Core Lifecycle Phase 1 — registry frees, a poll that throws (the FFI
  /// poll failing while the job may still run) and a free that throws.
  final List<int> freed = [];
  bool pollThrows = false;
  bool freeThrows = false;

  /// The core dies on its own (process/thread death): the job reports
  /// `done` and its listener goes away.
  void kill() {
    _done = true;
    _closeServer();
  }
  ServerSocket? _server;

  /// Listener binds that failed even after retries (tests may assert empty).
  final List<SocketException> bindErrors = [];
  Future<void> _ops = Future<void>.value();
  final List<Socket> _parked = [];
  void Function(int n)? onStart;

  String get _outcome =>
      outcomes.isEmpty ? 'ok' : outcomes[(starts - 1).clamp(0, outcomes.length - 1)];

  /// Every coreStart's argv, in order (connection-model tests read what
  /// REALLY ran: the overlay flag and the `--protocol` leg).
  final List<List<String>> startArgs = [];

  @override
  int coreStart(List<String> args) {
    starts++;
    startArgs.add(List<String>.of(args));
    final o = _outcome;
    _done = o == 'dead';
    if (!_done) {
      final hang = o == 'hang';
      _ops = _ops.then((_) async {
        // A previous listener of this core may still be closing (the chain
        // serialises that), and another process may briefly hold the port:
        // retry a few times, then RECORD the failure instead of throwing into
        // a detached future (a swallowed bind error used to surface only as
        // an unrelated timeout or an «Address already in use» far away).
        ServerSocket? s;
        for (var i = 0; s == null && i < 8; i++) {
          try {
            s = await ServerSocket.bind(InternetAddress.loopbackIPv4, port,
                shared: true);
          } on SocketException catch (e) {
            if (i == 7) {
              bindErrors.add(e);
              return;
            }
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        }
        _server = s;
        s!.listen((c) => _serve(c, hang: hang), onError: (Object _) {});
      });
    }
    onStart?.call(starts);
    return 40 + starts;
  }

  void _closeServer() {
    _ops = _ops.then((_) async {
      for (final c in _parked) {
        c.destroy();
      }
      _parked.clear();
      await _server?.close();
      _server = null;
    });
  }

  Future<void> dispose() async {
    _closeServer();
    await _ops;
  }

  @override
  AetherReply jobPoll(int id) {
    if (pollThrows) throw const AetherFfiException('pollFailed', 'scripted poll failure');
    return _done
        ? AetherReply(true, const {'state': 'done', 'result': {'state': 'closed'}})
        : AetherReply(true, const {'state': 'running'});
  }

  @override
  bool jobCancel(int id) {
    cancelled.add(id);
    _done = true;
    _closeServer();
    return true;
  }

  @override
  bool jobFree(int id) {
    freed.add(id);
    if (freeThrows) throw StateError('scripted free failure');
    return true;
  }

  Future<void> _serve(Socket socket, {required bool hang}) async {
    final reader = StreamIterator<List<int>>(socket);
    try {
      if (!await reader.moveNext()) return; // greeting
      socket.add(const [0x05, 0x00]);
      await socket.flush();
      if (!await reader.moveNext()) return; // CONNECT
      if (hang) {
        _parked.add(socket);
        return; // never answers: the probe times out / is cancelled
      }
      socket.add(const [0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
      await socket.flush();
      final http = BytesBuilder();
      while (await reader.moveNext()) {
        http.add(reader.current);
        if (ascii.decode(http.toBytes(), allowInvalid: true).contains('\r\n\r\n')) {
          break;
        }
      }
      socket.add(ascii.encode(
        'HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: close\r\n'
        '\r\nfl=x\nh=www.cloudflare.com\nip=162.158.1.1\ncolo=FRA\nloc=DE\n'
        'tls=TLSv1.3\nsni=plaintext\nwarp=on\ngateway=off\nrbi=off\nkex=X25519\n',
      ));
      await socket.flush();
      await socket.close();
    } catch (_) {
      // listener checks (connect + destroy) land here
    } finally {
      if (!_parked.contains(socket)) {
        await reader.cancel();
        socket.destroy();
      }
    }
  }
}
