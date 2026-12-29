// M4.4 — the Fox (EXPERIMENTAL) connect walk (docs/M4.4-FOX-ENGINE-WIRING.md
// §3.3). A `part` of the adapter so it reuses the adapter's own session
// machinery (generation guard, permission, Shield arm, startVpn, cleanup)
// while the shared walk (_connectInner) stays untouched: the adapter only
// gains a dispatch line in connect(), a cleanup hook and a resync hook.
//
// Order (option C2): cleanup → gate → tunnel-only → VPN permission → Shield
// loopback arm (unchanged semantics) → Fox START (native; blocks) →
// startVpn(1824, tcpOnly) → tunnel up → native probe through 1824 (SOCKS5 +
// the session's RFC 1929 credentials — the end-to-end gate) → Connected →
// watch. A failed Fox START never creates a TUN.
part of 'platform_engine_adapter.dart';

extension FoxWalk on PlatformEngineAdapter {
  /// How often the Dart watch reads the native session status (cached on the
  /// native side; the native watch does the IPC every 5 s).
  static const Duration foxWatchEvery = Duration(seconds: 2);

  void _foxFail(int gen, FoxErrorKind kind, String? message) {
    if (_stale(gen)) return;
    _lastFailCode = foxFailureCode(kind);
    _emitFail(foxFailureCode(kind), message ?? kind.name);
  }

  Future<void> _foxConnect(int gen, EngineConfigSource config) async {
    _lastFailCode = null;
    // Like every walk: the previous session goes first (a refusal below
    // must never leave an older engine running under a «failed» state).
    await _hardCleanup(stopReason: 'reconnect', source: 'cleanup');
    if (_stale(gen)) return;
    // 0. The native gate is the only authority (flag default OFF, never on
    //    in a release build). Refused before any Fox engine or VPN work.
    final gate = await fox.gate();
    if (_stale(gen)) return;
    if (!gate.visible) {
      _foxFail(gen, FoxErrorKind.disabled,
          'Fox (Experimental) is not available in this build');
      return;
    }
    if (!gate.signedIn) {
      _foxFail(gen, FoxErrorKind.notSignedIn,
          'Fox is not signed in (vault: ${gate.vault})');
      return;
    }
    // The Fox SOCKS secret never leaves the native side: proxy mode cannot
    // offer a usable listener to other apps.
    if (config.connectionMode != ConnectionMode.tunnel) {
      _foxFail(gen, FoxErrorKind.tunnelOnly,
          'Fox (Experimental) runs in tunnel mode only');
      return;
    }

    // 1. VPN permission (before any core work, like every mode).
    if (!await _ensureVpnPermission(gen)) {
      if (_stale(gen)) return;
      if (!_disconnecting) {
        _lastFailCode = 'vpnPermissionDenied';
        _emitFail('vpnPermissionDenied', 'the VPN permission was not granted');
      } else {
        _emitState(VpnState.disconnected);
      }
      return;
    }
    if (_stale(gen)) return;
    // 1a. Family Shield — arm/disarm exactly as every tunnel walk does (the
    //     Fox tunnel itself authenticates with the Fox session's secret).
    await _armLoopbackGate(true);
    if (_stale(gen)) return;

    _activeMode = ConnectionMode.tunnel;
    _activePort = FoxEngineChannel.port;
    _activeModeId = ProtocolId.fox;
    _activeLegId = null;
    _lanternHybridSession = null;
    _emitState(VpnState.connecting);

    // 2. Fox START (native: gate + vault re-checked, FoxGuardianEngine,
    //    :fox). Marked active FIRST so a concurrent cleanup stops it.
    _foxActive = true;
    final started = await fox.start();
    if (_stale(gen)) return; // the cancel's cleanup stopped Fox
    if (!started.ok) {
      await _hardCleanup(source: 'fox-start');
      _foxFail(gen, started.kind, started.message);
      return;
    }
    if (started.port != FoxEngineChannel.port) {
      await _hardCleanup(source: 'fox-start');
      _foxFail(gen, FoxErrorKind.state,
          'Fox bound ${started.port} instead of ${FoxEngineChannel.port}');
      return;
    }

    // 3. The TUN, to 1824, TCP-only (FoxTunGate enforces it natively too).
    final tunnelUp = Completer<bool>();
    _tunnelUp = tunnelUp;
    _tunnelDownReason = null;
    _tunnelAlive = false;
    _tunnelSession = (_tunnelSession > _nativeSessionFloor
            ? _tunnelSession
            : _nativeSessionFloor) +
        1;
    _tornDownTunnelSession = null;
    try {
      await PlatformEngineAdapter._channel.invokeMethod<void>('startVpn', {
        'port': FoxEngineChannel.port,
        'session': _tunnelSession,
        'intent': ?_intent?.token,
        'tcpOnly': TransportModes.fox.tcpOnly,
        // sequential SOCKS handshake toward the Fox core (no pipelined
        // greeting/auth/request — the conservative choice for a new listener)
        'socksStrict': true,
        'analyticsProfile': ProtocolId.fox.name,
        'appTunnelMode': config.appTunnelMode.name,
        'appTunnelApps': config.appTunnelApps.toList(growable: false),
      });
    } on PlatformException catch (e) {
      if (!_stale(gen)) {
        await _hardCleanup(source: 'fox-tun');
        _lastFailCode = 'vpnStartFailed';
        // M4.5: Fox START can take tens of seconds; if the user left the app
        // meanwhile, Android (12+) refuses to start the VPN's foreground
        // service from the background. Same failure code as before, but the
        // message names the cause (the Fox session was stopped above).
        _emitFail(
            'vpnStartFailed',
            e.code == 'vpnStartBackground'
                ? 'vpnStartBackground: Android did not allow the VPN to start while '
                    'AETHONE was in the background (Fox was still connecting). '
                    'Open AETHONE and connect again. (${e.message})'
                : '${e.code}: ${e.message}');
      }
      return;
    } on MissingPluginException {
      if (!_stale(gen)) {
        await _hardCleanup(source: 'fox-tun');
        _lastFailCode = 'platformBridgeMissing';
        _emitFail('platformBridgeMissing',
            'the aethone/engine platform channel is not available in this build');
      }
      return;
    }
    if (_stale(gen)) return;
    final up = await tunnelUp.future
        .timeout(_tunnelUpWaitBudget, onTimeout: () => false);
    _tunnelUp = null;
    _tunnelAlive = up;
    if (_stale(gen)) return;
    if (!up) {
      await _hardCleanup(source: 'fox-tun');
      _lastFailCode = 'tunnelStartFailed';
      _emitFail('tunnelStartFailed', _tunnelDownReason ?? 'zeptun did not come up');
      return;
    }

    // 4. End-to-end: real traffic through 1824 with the session's
    //    credentials (native) — the only road to Connected.
    final probe = await fox.probe();
    if (_stale(gen)) return;
    if (!probe.ok) {
      await _hardCleanup(source: 'fox-probe');
      _foxFail(gen, probe.kind, probe.message);
      return;
    }
    if (!_tunnelAlive) {
      await _hardCleanup(source: 'fox-probe');
      _lastFailCode = 'tunnelDiedDuringWalk';
      _emitFail('tunnelDiedDuringWalk',
          _tunnelDownReason ?? 'the VPN service went down mid-connection');
      return;
    }
    _emitState(VpnState.connected);
    _foxStartWatch(gen);
  }

  void _foxStartWatch(int gen) {
    _foxWatch?.cancel();
    _foxWatch = Timer.periodic(foxWatchEvery, (t) async {
      if (_stale(gen) || !_foxActive) {
        t.cancel();
        return;
      }
      final st = await fox.status();
      if (_stale(gen) || !_foxActive || !t.isActive) return;
      if (!st.running) {
        t.cancel();
        _foxWatch = null;
        // Failure stop: with the kill switch on, ProtectionPolicy keeps a
        // blocking hold (no direct traffic); meanwhile zeptun's flows to the
        // dead 1824 are refused — nothing leaves outside the tunnel.
        await _hardCleanup(stopReason: 'failure', source: 'fox-watch');
        final kind = st.code == null ? FoxErrorKind.foxDied : st.kind;
        _foxFail(gen, kind, st.message ?? 'the Fox session ended');
      }
    });
  }

  /// _hardCleanup hook: the watch stops, then the Fox session (idempotent).
  Future<void> _foxStopIfActive() async {
    _foxWatch?.cancel();
    _foxWatch = null;
    if (!_foxActive) return;
    _foxActive = false;
    await fox.stop();
  }

  /// _resyncAfterRestart hook: a live Fox tunnel is not adopted by a new
  /// Dart isolate (its watch and probe state are gone) — it is stopped with
  /// a FAILURE stop (the kill switch keeps blocking) and Fox stopped.
  Future<void> _foxAbandonAfterRestart() async {
    _tornDownTunnelSession = _tunnelSession;
    try {
      await PlatformEngineAdapter._channel.invokeMethod<Object?>(
          'stopVpn', PlatformEngineAdapter._stopArgs('failure', session: _tunnelSession));
    } on PlatformException {
      // already stopped
    } on MissingPluginException {
      // no platform
    }
    _foxActive = true;
    await _foxStopIfActive();
    _emitFail(foxFailureCode(FoxErrorKind.state),
        'the Fox (Experimental) session was not resumed after the app restarted');
  }
}
