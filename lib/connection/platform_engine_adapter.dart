/// PlatformEngineAdapter — the M2 production adapter that wires the REAL
/// cores to the UI (architecture B+, prompt §3/§7):
///
///  * **Aether (Rust/WARP)** runs IN-PROCESS through its C API
///    (`libaether.so`, see [AetherCore]) with the exact CLI flags of the
///    pinned commit — the mapping lives in [AetherArguments] below and is
///    evidence-locked to `docs/CLI_REFERENCE.md` + `transport_modes.dart`.
///  * **zeptun (Zig/TUN)** is started by the Android `VpnService` through its
///    own JNI bridge (`libzeptun-jni.so`, class `dev.zeptun.Zeptun`) — only
///    in «تونل» mode.
///  * **Connected** is emitted ONLY after the end-to-end probe
///    ([TunnelProbe]) succeeded through the tunnel (§6.6) — the probe also
///    produces the real ping and exit-country values.
///
/// Honest gaps (documented, not hidden): SMART auto mode is not implemented
/// in the pinned core (SMART_AUTO_SPEC.md). Security Phase 1: the Android
/// kill switch / Always-on integration lives in the VPN service's protection
/// hold (docs/security-network-reliability.md) — this adapter names the stop
/// reason ('user' | 'reconnect' | 'failure'). Proxy mode serves the local SOCKS
/// listener only. The core's own log lines are captured process-wide by the
/// Kotlin layer (stderr → filesDir/logs/core-log.txt) and shown by the
/// settings diagnostics page.
///
/// v4.21 lifecycle hardening (owner device-test round 3):
///  * every coreStart is preceded by a full `AETHER_*` environment cleanup
///    (aether_env.dart — the in-process core's CLI parser only ever SETS
///    env vars, so session N+1 inherited session N's mode and died at
///    startup: engineClosed, state: null);
///  * the core's REAL exit reason (`result.error` of a done job) is carried
///    into the failed screen instead of the anonymous "state: null";
///  * tunnel platform events are SESSION-TAGGED — a stale service
///    instance's late `down/destroy` can no longer kill the next walk;
///  * the connect walk waits for the previous session's listener port to
///    actually come free before starting the new core (bind-race guard).
///
/// v4.26 connection-logic round (owner device-test round 4 — «منطق اتصال رو
/// چک کن و عملکرد برنامه رو طبق منطق اتصال اصلاح کن»):
///  * WALK GENERATIONS replace the boolean `_disconnecting` cancellation —
///    a cancelled walk can never resume, never emit a late failure, never
///    kill the NEXT session's engines, and a cancel during the walk's own
///    startup cleanup can no longer be LOST (the old bug established a
///    tunnel while the UI showed «disconnected»);
///  * the job id is PROCESS-DURABLE (Kotlin companion): a recreated
///    isolate adopts it on resync, so a disconnect after reopening the app
///    actually CANCELS the core (no more orphaned listener blocking the
///    next connect until a force-close);
///  * the resume sets the holder identity BEFORE its probe (a disconnect
///    during the resume probe used to stop the core hold instead of the
///    VPN service and left the tunnel running);
///  * the expected `down: destroy` of OUR OWN stop is filtered (no spurious
///    failed screen after a clean disconnect);
///  * the stats ticker is generation-scoped and non-reentrant.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform, SocketException;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/app_activity.dart';
import '../core/app_assets.dart';
import 'ahre/ahre_coordinator.dart';
import 'ahre/connection_orchestrator.dart';
import 'ahre/network_intelligence.dart';
import 'ahre/route_model.dart';
import 'ahre/route_policy.dart';
import 'ahre/failover_intel.dart' show FailoverIntelFlags, MonotoneClock;
import 'ahre/session_supervisor.dart';
import 'aether_env.dart';
import 'aether_ffi.dart';
import 'aether_process_gate.dart';
import 'app_tunnel.dart';
import 'connection_details.dart';
import 'connection_state.dart';
import 'country_routes.dart';
import 'core_log.dart';
import 'core_pro_settings.dart';
import 'core_settings.dart';
import 'egress_locations.dart';
import 'engine.dart';
import 'hybrid_routing.dart';
import 'iape/iape_hub.dart';
import 'lantern_platform.dart';
import 'iape/iape_diagnostics.dart';
import 'network_recovery.dart';
import 'protection_channel.dart';
import 'quick_connect.dart';
import 'revoke_notice.dart';
import 'session_descriptor.dart';
import 'shadow/shadow_hub.dart';
import 'smart_scorecard.dart';
import 'tor_exe.dart';
import 'tunnel_probe.dart';
import 'transport_modes.dart';
import 'fox/fox_engine.dart';

part 'fox_walk.dart';

/// Builds the Aether CLI arguments (evidence-locked; pure and unit-tested).
///
/// v4.20 — the selection is TWO independent knobs (owner device test:
/// «منظورم این بود اول وایرگارد وصل شه و بعد سایفون نه اینکه کلا وایرگارد
/// به جاش وصل شه»):
///  * [protocol] — the WARP-leg tile (AUTO..MIM; WireGuard is the cold
///    default per the v4.19 decree). In a CHAIN mode this is the protocol
///    of the WARP tunnel the inner exit rides on — the core combines
///    `--protocol wg --psiphon` into "WireGuard WARP first, Psiphon over
///    it" (lib.rs L222-227: run_chain dials the held --bind listener).
///  * [chain] — the overlay family member (torChain…psiphonOnly) or null
///    for a plain connection.
/// Round 32 routing (Iran profile) — may the in-process core dial the
/// routing area's `[direct]` targets itself?
///
/// Everywhere but a Windows TUNNEL, yes: Android exempts the app from its
/// VpnService (`addDisallowedApplication`), Linux excludes the app's uid,
/// and proxy mode has no TUN at all. On a Windows tunnel, no: Windows has
/// no per-process route, so the core's direct socket followed zeptun's
/// 0/1 + 128/1 back into Wintun, and its system-resolver lookup came back
/// from zeptun's fake-ip table — `ipmyp.ir` → 198.18.x.y → zeptun → the
/// core → direct again, a loop with no exit (the owner's Firefox
/// PR_CONNECT_RESET_ERROR on Iranian sites; foreign sites unaffected). The
/// native system-proxy front takes those targets instead and dials them
/// over the physical uplink with the physical adapter's DNS.
bool coreDialsDirect({required bool isWindows, required bool tunnel}) =>
    !(isWindows && tunnel);

class AetherArguments {
  /// r31 — the Windows whole-device tunnel of a `-only` family (tor alone /
  /// psiphon alone) needs the runner's bypass relay: the core's direct leg
  /// must leave through the physical uplink, not the TUN it feeds.
  ///
  /// r32 (Tor round) — the REVERSE family members need it for exactly the
  /// same reason, and r31 missed them. In «وارپ اور تور» (torReverse) and
  /// «وارپ اور سایفون» (psiphonReverse) Tor / Psiphon comes up FIRST with
  /// no tunnel underneath it (aether/src/tor.rs `start_reverse` →
  /// `establish(state, None, …)`; psiphon.rs `start_reverse` →
  /// `upstream_url()`), dialling relays / Psiphon servers DIRECTLY — IPs
  /// that are not in the WARP exclude list. Windows has no per-process
  /// route (zeptun's `allow_app` is a WFP permit, not a route), so those
  /// dials entered the TUN, came back to the core's own 1819 listener —
  /// which only serves once the WARP leg dialled THROUGH Tor/Psiphon is up
  /// — and the bootstrap waited on itself until the walk's budget ran out.
  /// Android exempts the whole app uid (AethoneVpnService
  /// addDisallowedApplication), Linux the exclude_uid rule, so the same
  /// modes connect there. The core's own design takes the relay as-is:
  /// tor/psiphon dial through `--upstream` until they are up, and lib.rs
  /// then re-points AETHER_UPSTREAM at their socks port for the WARP leg.
  ///
  /// The CHAIN members (torChain «تور اور وارپ», psiphonChain) keep NO
  /// relay: Tor/Psiphon dial the core's own loopback 1819 (lib.rs
  /// `run_chain(held, …)`; arti also hands that proxy to its PT as
  /// TOR_PT_PROXY), and the WARP leg underneath goes to the excluded
  /// Cloudflare CIDRs. Plain modes and proxy mode never need it.
  static bool needsWindowsBypassRelay({
    required bool windows,
    required bool tunnel,
    required ProtocolId? overlay,
  }) =>
      windows &&
      tunnel &&
      (overlay == ProtocolId.torOnly ||
          overlay == ProtocolId.psiphonOnly ||
          overlay == ProtocolId.torReverse ||
          overlay == ProtocolId.psiphonReverse);

  /// «Tor over WARP» on Windows — the Se7en-Pro pattern: aether runs the
  /// WARP leg ONLY (no `--tor`, no tor PT / state dir / bridge args) and
  /// the official C Tor (tor.exe, beside aethone.exe) rides its 1819 SOCKS
  /// listener as a separate process, serving the torChain exit port 1820
  /// (see tor_exe.dart for the why: the in-process arti stalled at 15% on
  /// Windows). Every other platform and every other mode keeps the core's
  /// own in-process Tor exactly as before.
  static bool usesExternalTor({
    required bool windows,
    required ProtocolId? overlay,
  }) =>
      windows && overlay == ProtocolId.torChain;

  /// Windows Kill Switch stage 2 — the child cores a Tunnel session REALLY
  /// runs beside aethone.exe, by their fixed names (the runner resolves
  /// them to the bundled binaries and permits exactly those images in the
  /// guard). Mirrors [build]: lyrebird for the in-process Tor PT, tor.exe
  /// for «Tor over WARP», psiphon for the psiphon family or a
  /// `--handshake-via` region, lantern.exe for Lantern and its hybrids.
  static List<String> windowsGuardCores({
    required ProtocolId? overlay,
    required bool externalTor,
    required bool lantern,
    required ProtocolId? lanternHybrid,
    required bool psiphonHandshake,
  }) {
    final inProcessTor = overlay != null &&
        overlay.isTor &&
        !(externalTor && overlay == ProtocolId.torChain);
    return <String>[
      if ((overlay != null && overlay.isPsiphon) || psiphonHandshake) 'psiphon',
      if (inProcessTor) 'lyrebird',
      if (lantern || lanternHybrid != null) 'lantern',
      if (externalTor) 'tor',
    ];
  }

  /// `args` without the core's tor-family bridge switches (each
  /// `--tor-bridge` with its line, and `--no-tor-bridges`) — the external
  /// tor.exe takes no bridges when chained over WARP.
  static List<String> withoutTorBridgeArgs(List<String> args) {
    final out = <String>[];
    for (var i = 0; i < args.length; i++) {
      // Pro mode — tor's own relay / HTTP options belong to the in-process
      // arti too, never to the external tor.exe.
      if (args[i] == '--tor-bridge' ||
          args[i] == '--tor-relays' ||
          args[i] == '--tor-relay-ports' ||
          args[i] == '--tor-http') {
        i++; // skip its value too
        continue;
      }
      if (args[i] == '--no-tor-bridges' || args[i] == '--tor-bridges') {
        continue;
      }
      out.add(args[i]);
    }
    return out;
  }

  /// Round 32 routing (Iran profile) — `args` without any
  /// `--route-direct <list>` pair. On a Windows tunnel the user's own
  /// [direct] list reaches the native front instead (startVpn's
  /// `directRoutes`), which dials those targets over the physical uplink;
  /// the core would dial them back into Wintun (see [coreDialsDirect]).
  static List<String> withoutRouteDirect(List<String> args) {
    final out = <String>[];
    for (var i = 0; i < args.length; i++) {
      if (args[i] == '--route-direct') {
        i++; // skip its value too
        continue;
      }
      out.add(args[i]);
    }
    return out;
  }

  /// `args` without any `--upstream <url>` pair (the Windows bypass relay
  /// owns the core's upstream for its session).
  static List<String> withoutUpstream(List<String> args) {
    final out = <String>[];
    for (var i = 0; i < args.length; i++) {
      if (args[i] == '--upstream') {
        i++;
        continue;
      }
      out.add(args[i]);
    }
    return out;
  }

  /// Audit D9 — why the user's upstream proxy is NOT used by [tile] (null =
  /// it is used): the settings page shows the reason instead of pretending.
  static UpstreamGap? upstreamNotAppliedReason(
    CoreSettings core,
    ProtocolId tile, {
    required bool windows,
    required bool tunnel,
  }) {
    final upstream = core.upstreamProxy.trim();
    if (upstream.isEmpty) return null;
    if (tile == ProtocolId.lantern || tile.isLanternHybrid) {
      return UpstreamGap.lantern;
    }
    if (needsWindowsBypassRelay(windows: windows, tunnel: tunnel, overlay: tile)) {
      return UpstreamGap.windowsRelay;
    }
    if ((tile == ProtocolId.torOnly || tile == ProtocolId.torReverse) &&
        !RegExp(r'^socks5h?://', caseSensitive: false).hasMatch(upstream)) {
      return UpstreamGap.torNeedsSocks5;
    }
    return null;
  }

  /// Audit D9 — whether `--handshake-via` can apply to [tile] at all (the
  /// MASQUE-carried H3 handshake of a plain WARP session). The combined
  /// modes never take it: it starts a Psiphon helper outside the chosen
  /// chain, would re-pin psiphonChain's own region, and the core refuses it
  /// on reverses, H2 and the UDP legs (handoff.rs check_setting).
  static bool handshakeViaApplies(ProtocolId tile) =>
      tile == ProtocolId.auto ||
      tile == ProtocolId.masque ||
      tile == ProtocolId.gool ||
      tile == ProtocolId.mim;

  /// r31 — the core's upstream for the bypass relay: plain `socks5://`
  /// without credentials (the only form arti's channel proxy accepts —
  /// aether/src/tor.rs refuses anything else for tor).
  static List<String> bypassRelayArgs(int port) => <String>[
    '--upstream',
    'socks5://127.0.0.1:$port',
  ];

  static List<String> build({
    required ProtocolId protocol,
    ProtocolId? chain,
    String? countryCode,
    int scanSpeed = 5,
    CoreSettings? core,
    required String filesDir,
    required String nativeLibraryDir,
    String? lyrebirdPath,
    String? psiphonPath,
    String? loopbackGateFile,
    bool routeDirectInCore = true,
    bool externalTor = false,
    ProtocolId? lanternHybrid,
  }) {
    final overlay = chain;
    // v1.2 — the Lantern hybrids run the Aether core as their WARP half:
    // the leg [protocol] with the family's core adjustments (see
    // [lanternHybridCore]); never with a tor/psiphon overlay.
    assert(lanternHybrid == null || lanternHybrid.isLanternHybrid);
    assert(lanternHybrid == null || overlay == null);
    if (lanternHybrid != null && core != null) {
      core = lanternHybridCore(core, lanternHybrid);
    }
    // Windows «Tor over WARP» (see [usesExternalTor]): the core runs the
    // plain WARP leg; tor.exe supplies the Tor half on 1820.
    final inProcessTor =
        overlay != null && overlay.isTor &&
        !(externalTor && overlay == ProtocolId.torChain);
    final modeId = lanternHybrid ?? effectiveMode(protocol, overlay);
    final mode = TransportModes.byId(modeId);
    final args = <String>[
      // Listener + identity storage (writable app dir — the core creates
      // parents itself, config.rs write_private).
      '--bind', '127.0.0.1:1819',
      '--config', '$filesDir/aether/warp.toml',
      '--log-level', 'info',
      // Endpoint-scan profile («سرعت اسکن», 1..5 → the five pinned modes).
      '--scan', scanProfile(scanSpeed),
      // v4.37 — the last interactive prompt, killed the same way: with a
      // saved last-connection gateway the core asks «Reconnect to it now
      // without rescanning? [Y/n]» on stdin (want_quick_reconnect, lib.rs)
      // — a TTY launch hung there from the SECOND connect on.
      // v1.1 — the answer is now the USER's «scan reuse» setting, and it
      // stays explicit BOTH ways, so the prompt can never come back:
      //  * reuse (default) → `--quick-reconnect` (AETHER_QUICK_RECONNECT=1,
      //    the value the non-TTY default produced): the saved gateways
      //    (<config>-masque-lastconn.toml / <config>-lastconn.toml) are
      //    VERIFIED first and reused; a dead one falls through to a scan;
      //  * fresh → `--no-quick-reconnect` (=0): want_quick_reconnect
      //    returns false before any prompt, the saved gateway is ignored
      //    and the user's scan profile runs from scratch. The file itself
      //    is kept (the core rewrites it after the next success), so
      //    switching back to reuse works at once — nothing to delete.
      // A null core (tests / the core's own defaults) keeps the v4.37 reuse.
      (core?.reuseLastScan ?? true)
          ? '--quick-reconnect'
          : '--no-quick-reconnect',
    ];

    // --- the WARP-leg protocol FIRST, then the overlay on top of it —
    // the args read exactly like the owner's decree («اول وایرگارد وصل شه
    // و بعد سایفون»): --protocol wg --psiphon = WireGuard WARP first,
    // Psiphon over it.
    args.addAll(protocolArgs(protocol, overlay, lanternHybrid: lanternHybrid));

    // --- the overlay family's own flag (cli.rs L584-600) ---
    if (overlay != null) {
      switch (overlay) {
        case ProtocolId.torChain:
          if (inProcessTor) args.add('--tor');
        case ProtocolId.torReverse:
          args.add('--tor-reverse');
        case ProtocolId.torOnly:
          args.add('--tor-only');
        case ProtocolId.psiphonChain:
          args.add('--psiphon');
        case ProtocolId.psiphonReverse:
          args.add('--psiphon-reverse');
        case ProtocolId.psiphonOnly:
          args.add('--psiphon-only');
        default:
          break; // a plain tile — no overlay flag
      }
    }

    // --- tor family: the pluggable transport + a writable state dir.
    // The packaged PT is lyrebird (aether's own pt-build.sh builds
    // gitlab.torproject.org/.../lyrebird). bridges.rs search_dirs() only
    // scans DESKTOP paths (/usr/lib/tor/…, $HOME/.local/share/…) and the
    // binary is renamed liblyrebird.so for jniLibs extraction — without an
    // explicit --tor-pt the auto-bridge plan finds NO transport on Android
    // and Tor can never bootstrap (owner: «تور وصل نمیشه»). The protocol
    // claims mirror aether's own PT_BINARIES row for lyrebird
    // (bridges.rs L32-52); arti uses only the methods the binary itself
    // reports over the PT protocol, so an over-claim costs one failed
    // bridge, never a fake exit.
    if (inProcessTor) {
      // v4.36 — the desktop runners resolve the binary's own name
      // (lyrebird / lyrebird.exe beside the executable); Android keeps the
      // jniLibs name verbatim (liblyrebird.so, extractNativeLibs).
      final lyrebird = lyrebirdPath ?? '$nativeLibraryDir/liblyrebird.so';
      for (final pt in const [
        'obfs4',
        'snowflake',
        'webtunnel',
        'meek_lite',
        'obfs3',
        'scramblesuit',
      ]) {
        args.addAll(['--tor-pt', '$pt=$lyrebird']);
      }
      // Explicit (not the warp.toml-sibling default) so tests + logs read
      // the same path the core uses.
      args.addAll(['--tor-dir', '$filesDir/aether/tor-state']);
    }

    // --- psiphon family: binary + writable state dir. The Go binary is
    // packaged renamed to libpsiphon.so so the installer extracts it with
    // the exec bit (extractNativeLibs) — evidence: psiphon.rs BINARY_NAMES
    // = psiphon-tunnel-core/psiphon and `--psiphon-bin` is "the
    // psiphon-tunnel-core binary to run" (cli.rs). v4.18 shipped
    // liblyrebird.so here — lyrebird is Tor's obfs4 PT, NOT the psiphon
    // client; fixed in v4.19 (owner device test: «از کارکرد تور و سایفون
    // مطمن نیستم»).
    // Aether 2.5.0 — `--handshake-via <region>` starts Psiphon in that
    // region for the HTTP/3 handshake (handoff.rs open_region_helper →
    // psiphon::start_for_region), so the plain MASQUE/gool/mim session
    // needs the psiphon binary + its state dir too (handoff check_setting
    // refuses a region without a psiphon binary).
    final handshakeVia = core == null ? null : handshakeViaValue(core, protocol, overlay);
    final handshakeRegion =
        handshakeVia != null && RegExp(r'^[A-Z]{2}$').hasMatch(handshakeVia)
            ? handshakeVia
            : null;
    if ((overlay != null && overlay.isPsiphon) || handshakeRegion != null) {
      // v4.36 — same desktop resolution as the tor PT above; Android keeps
      // libpsiphon.so verbatim.
      final psiphon = psiphonPath ?? '$nativeLibraryDir/libpsiphon.so';
      args.addAll([
        '--psiphon-bin', psiphon,
        '--psiphon-dir', '$filesDir/aether/psiphon',
      ]);
    }

    // Country pinning — only where the core can actually honor it:
    //  * WARP-exit modes → --exit-loc (allow-list policy, exitloc.rs);
    //  * Psiphon-exit modes → --psiphon-region (lyrebird egress region);
    //  * Tor exits are what they are — passing a pin would be a lie.
    //  * Aether 2.5.0 — with `--handshake-via <region>` the exit IS that
    //    region (the handshake is made there and QUIC migration keeps the
    //    exit), so `--exit-loc` is pinned to it instead of the wheel pick
    //    (the core would default it to the region anyway; an explicit
    //    different pick would only make the policy refuse the tunnel).
    final country =
        (handshakeRegion ?? countryCode)?.trim().toUpperCase();
    if (country != null && country.length == 2) {
      if (mode.exitKind == ExitKind.warp) {
        args.addAll(['--exit-loc', country]);
      } else if (mode.exitKind == ExitKind.psiphonExit) {
        args.addAll(['--psiphon-region', country.toLowerCase()]);
      }
    }

    // --- v4.22 — the fine-grained core layer (the settings sub-pages).
    // Folded ONLY when a layer was handed in: a null core means the CORE's
    // OWN defaults, arg-silent (v4.34 — the `?? CoreSettings()` fallback is
    // gone: a fresh CoreSettings now deliberately carries the APP defaults
    // — `--h2` + `--noize balanced`, owner round 10 — which must never leak
    // into a null-core build; the adapter always passes the store's layer).
    if (core != null) {
      final folded = routeDirectInCore
          ? coreArgs(core, protocol, overlay)
          : withoutRouteDirect(coreArgs(core, protocol, overlay));
      args.addAll(
        overlay != null && overlay.isTor && !inProcessTor
            ? withoutTorBridgeArgs(folded)
            : folded,
      );
    }
    // Family Shield 2.1 — the loopback accept gate (tunnel mode with the
    // shield on): only this process (and, on the socks5 listener, holders of
    // the session secret in this app-private file) may use the core's
    // loopback listeners. The secret itself never enters the argument list.
    if (loopbackGateFile != null) {
      args.addAll(['--loopback-gate', loopbackGateFile]);
    }
    return args;
  }

  /// The [CoreSettings] → CLI folding (v4.22). Every entry cites its
  /// pinned-core arm in docs/CLI_REFERENCE.md; skipped when the value
  /// equals the core's own default (the evidence-locked arg list stays
  /// as quiet as before for a fresh CoreSettings).
  ///
  /// The tor family's log verbosity has NO CLI flag in the pin
  /// (AETHER_TOR_LOG, cli.rs L432 — env-only): the adapter injects it
  /// through the process environment instead.
  static List<String> coreArgs(
    CoreSettings core,
    ProtocolId leg,
    ProtocolId? overlay,
  ) {
    final a = <String>[];

    // -- TLS ClientHello fragmentation: REMOVED (S3.10, item 15) — the
    // engine always receives fragmentation disabled (no `--fragment*`).

    // -- transport (#35-37, #40).
    // v4.37 — the MASQUE transport is EXPLICIT both ways. `--h2` alone left
    // AETHER_MASQUE_HTTP2 unset on the H3 side, so `select_masque_transport()`
    // (lib.rs) printed "MASQUE transport:" and waited on stdin (same
    // non-interactive decree as -4 above). `--h3` sets AETHER_MASQUE_HTTP2=0,
    // which masque_h2::enabled() treats exactly like unset — same behavior,
    // no hidden prompt.
    // Audit D9 — the reverse modes always run HTTP/2 (lib.rs forces
    // AETHER_MASQUE_HTTP2=1 once the carrier is up): the argv says so too,
    // so the logged command line is the one that really runs.
    if (core.h2Transport ||
        overlay == ProtocolId.torReverse ||
        overlay == ProtocolId.psiphonReverse) {
      a.add('--h2');
    } else {
      a.add('--h3');
    }
    if (!core.quicV2) a.add('--no-quic-v2');
    // v2.1.0 — the custom `--dns` flag is RETIRED with the app's DNS
    // feature: the core's own built-in resolver (1.1.1.1 / 1.0.0.1)
    // serves every tunnel. A user-selected resolver could never answer
    // from inside the WARP tunnel and poisoned the exit-location check
    // (the WireGuard reconnect loop of 2026-11-17).

    // -- v4.31 dial layer: the IP version (#11-13; v4 = the core's own
    // default — pass nothing) and the upstream proxy (#3, PLAIN modes
    // only: the reverse family modes own AETHER_UPSTREAM internally for
    // their carrier, lib.rs L203-244 — a user value there would fight
    // the chain itself).
    switch (core.ipVersion) {
      // v4.37 — the NON-INTERACTIVE decree (owner round 13): every prompt
      // the pinned core asks stdin for is now answered by an explicit flag.
      // The old "v4 = the core's own default, pass nothing" left AETHER_IP
      // unset, so `select_ip_version()` (lib.rs) printed "IP version to
      // scan:" and WAITED on stdin whenever the app was launched from a
      // terminal (prompt_line: is_terminal → read_line — the owner's sudo
      // run hung exactly there). `-4` sets AETHER_IP=v4 — the same value the
      // prompt's default would produce, so behavior is unchanged on every
      // platform; only the hidden stdin dependency is gone.
      case IpVersion.v4:
        a.add('-4');
      case IpVersion.v6:
        a.add('-6');
      case IpVersion.dual:
        a.add('--dual');
    }
    // Audit D9 — the user's upstream reaches EVERY Aether mode the core
    // dials through it (Aether v2.5.0): plain modes; the chain modes (the
    // WARP leg underneath dials through it); the -only modes and the
    // reverse modes (Tor/Psiphon come up through it first — tor.rs
    // start_reverse/announce_upstream, psiphon.rs build_config_in — and
    // only then does lib.rs re-point AETHER_UPSTREAM at their carrier for
    // the WARP leg). Tor dials only a socks5 upstream and otherwise fails
    // closed (never directly); the settings page says so. The Lantern
    // hybrids get a copy with no upstream ([lanternHybridCore]) and the
    // Windows bypass relay replaces it ([build] callers): both are shown
    // as not applied by [upstreamNotAppliedReason].
    final upstream = core.upstreamProxy.trim();
    if (upstream.isNotEmpty) a.addAll(['--upstream', upstream]);

    // -- v4.31 ECH — encrypted SNI (#45-47), independent of the TLS
    // fingerprint switches: `--ech auto` looks the key up over DoH
    // (`--ech-dns`, default udp://1.1.1.1), `manual` takes the base64
    // key verbatim. Without a usable key the handshake neither leaks
    // the name nor proceeds (cli.rs L154-167) — honest.
    switch (core.echMode) {
      case EchMode.off:
        break;
      case EchMode.auto:
        a.addAll(['--ech', 'auto']);
      case EchMode.manual:
        final key = core.echKey.trim();
        if (key.isNotEmpty) a.addAll(['--ech', key]);
    }
    if (core.echMode != EchMode.off) {
      final echDns = core.echDns.trim();
      if (echDns.isNotEmpty) a.addAll(['--ech-dns', echDns]);
    }

    // -- engine-wide: noize (#34), log level (#113).
    // v1.1 — `--perf` (the core's cpu/ram auto-detection is right on every
    // phone) and `--keepalive` (WireGuard only, the core's 5 s is the WARP
    // client's own value) are retired from the app.
    if (core.noize != NoizeProfile.defaultValue) {
      a.addAll(['--noize', core.noize.name]);
    }
    if (core.logLevel != CoreLogLevel.info) {
      a.addAll(['--log-level', core.logLevel.name]);
    }

    // -- v1.1 MASQUE server name — ALWAYS explicit (cli.rs --masque-sni):
    // the core default www.cloudflare.com is blocked for masque-h2 on
    // several networks, so the app default is kDefaultMasqueSni; and the
    // SNI health test plants AETHER_MASQUE_SNI in-process, which an
    // explicit flag always overrides. Harmless on WireGuard (no TLS).
    // Aether 2.5.0 — a comma list (sni.rs parse): the first name is sent
    // first, the scan tries the others on some gateways and keeps the one
    // that answers for the next start.
    a.addAll(['--masque-sni', core.effectiveMasqueSnis.join(',')]);

    // -- Aether 2.5.0 `--handshake-via` (HTTP/3 only, see
    // [handshakeViaValue]) and gool's `--nat64` exit country.
    final via = handshakeViaValue(core, leg, overlay);
    if (via != null) a.addAll(['--handshake-via', via]);
    final nat64 = nat64Value(core, leg);
    if (nat64 != null) a.addAll(['--nat64', nat64]);

    // -- v1.1 TLS: the fingerprint customizer is retired (every switch only
    // moved the ClientHello away from the Chrome one the core mimics).
    if (core.tlsVerify) a.add('--tls-verify');
    // The two Chrome extensions the core leaves out by default — opt-in.
    // Pro mode — the whole TLS fingerprint lab folds here (tls.rs reads it
    // for every handshake of every protocol: MASQUE H2/H3, the WARP API,
    // the ECH DoH lookup), cert-compression + ALPS first, so the v1.1
    // «fuller Chrome» switch keeps its exact bytes.
    for (final (flag, value) in core.pro.tlsArgs) {
      a.add(flag);
      if (value != null) a.add(value);
    }

    // -- v1.1 manual endpoint (`--peer ip:port`, skips the scan) — only
    // where a MASQUE/WireGuard WARP leg actually dials it: not gool/mim
    // (their own hop flags) and not the tunnel-less *-only modes.
    final peer = core.manualPeer.trim();
    final peerLeg = leg == ProtocolId.masque ||
        leg == ProtocolId.wireguard ||
        leg == ProtocolId.auto;
    final tunnelLess =
        overlay == ProtocolId.torOnly || overlay == ProtocolId.psiphonOnly;
    if (peer.isNotEmpty && isValidPeer(peer) && peerLeg && !tunnelLess) {
      a.addAll(['--peer', peer]);
    }

    // -- routing lists (#101-102).
    final block = core.routeBlock.trim();
    if (block.isNotEmpty) a.addAll(['--route-block', block]);
    final direct = core.routeDirect.trim();
    if (direct.isNotEmpty) a.addAll(['--route-direct', direct]);

    // -- psiphon family (#87-94).
    if (overlay != null && overlay.isPsiphon) {
      if (core.psiphonFronting != PsiphonFronting.auto) {
        a.addAll(['--psiphon-mode', core.psiphonFronting.name]);
      }
      final cdnSni = core.cdnSni.trim();
      if (cdnSni.isNotEmpty) a.addAll(['--psiphon-cdn-sni', cdnSni]);
      final cdnIps = core.cdnIps.trim();
      if (cdnIps.isNotEmpty) a.addAll(['--psiphon-cdn-ips', cdnIps]);
      // v4.31 — the built-in fronting edge lists (#91); empty = all.
      final cdnSets = core.cdnSets.trim();
      if (cdnSets.isNotEmpty) a.addAll(['--psiphon-cdn-sets', cdnSets]);
      // v4.31 — pasted server entries (#94); empty = built-in discovery.
      final entries = core.psiphonServerEntries.trim();
      if (entries.isNotEmpty) {
        a.addAll(['--psiphon-server-entries', entries]);
      }
    }

    // -- tor family (#70-72).
    if (overlay != null && overlay.isTor) {
      if (core.torBridges == TorBridgePolicy.off) {
        a.add('--no-tor-bridges');
      } else if (core.torBridges == TorBridgePolicy.custom) {
        // v4.31 — the owner's manual bridge lines (round 7: «وارد کردن
        // دستی پل های تور»): one `--tor-bridge` per non-empty line — the
        // core's append() joins them with ';' into AETHER_TOR_BRIDGES,
        // which tor.rs parses as Bridges::Manual(lines). Comment/empty
        // lines are skipped.
        for (final raw in core.torBridgeLines.split('\n')) {
          final line = raw.trim();
          if (line.isEmpty || line.startsWith('#')) continue;
          a.addAll(['--tor-bridge', line]);
        }
      }
    }

    // -- Pro mode (blob schema 4): every remaining option of the core,
    // appended LAST so every pre-Pro argument keeps its exact position.
    a.addAll(proArgs(core, leg, overlay));

    return a;
  }

  /// The WARP leg the core actually runs for this selection (null = no
  /// WARP tunnel at all: tor-only / psiphon-only). Mirrors [protocolArgs]:
  /// AUTO resolves to MASQUE, the reverse family forces the TCP-capable
  /// legs (WireGuard / GOOL Classic → MASQUE).
  static ProtocolId? runningLeg(ProtocolId leg, ProtocolId? overlay) {
    if (overlay == ProtocolId.torOnly || overlay == ProtocolId.psiphonOnly) {
      return null;
    }
    final reverse = overlay == ProtocolId.torReverse ||
        overlay == ProtocolId.psiphonReverse;
    if (leg == ProtocolId.auto) return ProtocolId.masque;
    if (reverse &&
        (leg == ProtocolId.wireguard || leg == ProtocolId.goolClassic)) {
      return ProtocolId.masque;
    }
    return leg;
  }

  /// Whether the session's MASQUE hops run over HTTP/2 (the user's switch,
  /// or forced by a reverse family mode — lib.rs sets AETHER_MASQUE_HTTP2=1
  /// for --tor-reverse / --psiphon-reverse).
  static bool runsHttp2(CoreSettings core, ProtocolId? overlay) =>
      core.h2Transport ||
      overlay == ProtocolId.torReverse ||
      overlay == ProtocolId.psiphonReverse;

  /// gool's `--nat64` for this session (gool over MASQUE only — nat64.rs;
  /// lib.rs warns it is ignored elsewhere): the Pro mode's own spec when it
  /// is set, else the main page's single-country pick.
  static String? nat64Value(CoreSettings core, ProtocolId leg) {
    if (leg != ProtocolId.gool) return null;
    if (core.pro.nat64Mode != Nat64ProMode.follow) return core.pro.nat64Value;
    if (core.nat64Exit == Nat64Exit.auto) return null;
    return core.nat64Exit.name.toUpperCase();
  }

  /// Port plan 2 (M4.3) — the loopback front ports this session will NOT
  /// pass although the user switched them on, each as one log line naming
  /// why (the Tor page shows the same in the UI). Empty when nothing is
  /// withheld. Only where the core would read the option ([proArgs] scope).
  static List<String> proPortNotices(CoreSettings core, ProtocolId? overlay) {
    final p = core.pro;
    final out = <String>[];
    String why(LocalPortIssue i) => switch (i) {
      LocalPortIssue.foxReserved =>
        'reserved for Fox SOCKS ($kFoxSocksPort); choose another port',
      LocalPortIssue.appReserved => 'one of the app\'s fixed engine ports',
      LocalPortIssue.outOfRange => 'outside 1024..65535',
      LocalPortIssue.clashesHttpProxy => 'equal to the HTTP proxy port',
    };
    if (overlay != null && overlay.isTor && p.torHttp) {
      final i = p.torHttpPortIssue;
      if (i != null) {
        out.add('tor-http front NOT started: 127.0.0.1:${p.torHttpPort} is '
            '${why(i)} (origin ${p.torHttpPortOrigin.wire})');
      }
    }
    if (overlay != null && overlay.isPsiphon && p.psiphonHttp) {
      final i = p.psiphonHttpPortIssue;
      if (i != null) {
        out.add('psiphon-http front NOT started: 127.0.0.1:'
            '${p.psiphonHttpPort} is ${why(i)}');
      }
    }
    return out;
  }

  /// Pro mode → CLI (Aether 2.5.0 cli.rs). Each flag folds only when its
  /// value differs from the core's own default, is valid, and only where
  /// the core reads it, so it can never be the reason a start is refused.
  static List<String> proArgs(
    CoreSettings core,
    ProtocolId leg,
    ProtocolId? overlay,
  ) {
    final p = core.pro;
    final a = <String>[];
    final run = runningLeg(leg, overlay);
    final warp = run != null; // a WARP tunnel runs (not tor/psiphon-only)
    final masqueHops = run == ProtocolId.masque ||
        run == ProtocolId.gool ||
        run == ProtocolId.mim;
    final wgHops = run == ProtocolId.wireguard || run == ProtocolId.goolClassic;
    final h2 = runsHttp2(core, overlay);

    // -- Connection.
    if (warp && p.httpProxy && isValidHttpProxyPort(p.httpProxyPort)) {
      a.addAll(['--http-proxy', '127.0.0.1:${p.httpProxyPort}']);
    }
    if (warp && p.exitLocSecs != 60) {
      a.addAll(['--exit-loc-secs', '${p.exitLocSecs}']);
    }
    if (p.stats) {
      a.add('--stats');
      if (p.statsSecs != 60) a.addAll(['--stats-secs', '${p.statsSecs}']);
    }
    // --wg-peer: the WireGuard dial (modes/wireguard.rs) and the classic
    // gool outer hop fallback (endpoints.rs wiw_endpoints_with_fallback).
    final wgPeer = p.wgPeer.trim();
    if (wgHops && wgPeer.isNotEmpty && isValidEndpoint(wgPeer)) {
      a.addAll(['--wg-peer', wgPeer]);
    }

    // -- Protocol hops. Each set only for its own protocol: naming a wiw /
    // mim hop SELECTS that protocol in the core (prompt.rs
    // protocol_without_asking, gool.rs gool_classic), and a malformed one
    // refuses the start on every protocol (lib.rs wiw/mim_endpoints_from_env).
    final goolPeer = p.goolPeer.trim();
    if (run == ProtocolId.gool &&
        goolPeer.isNotEmpty &&
        isValidEndpoint(goolPeer)) {
      a.addAll(['--gool-peer', goolPeer]);
    }
    if (run == ProtocolId.goolClassic) {
      if (p.wiwScan) {
        a.add('--wiw-scan');
      } else if (hopPairError(p.wiwOuter, p.wiwInner) == null) {
        if (p.wiwOuter.trim().isNotEmpty) {
          a.addAll(['--wiw-outer', p.wiwOuter.trim()]);
        }
        if (p.wiwInner.trim().isNotEmpty) {
          a.addAll(['--wiw-inner', p.wiwInner.trim()]);
        }
      }
    }
    if (run == ProtocolId.mim) {
      if (p.mimScan) {
        a.add('--mim-scan');
      } else if (hopPairError(p.mimOuter, p.mimInner) == null) {
        if (p.mimOuter.trim().isNotEmpty) {
          a.addAll(['--mim-outer', p.mimOuter.trim()]);
        }
        if (p.mimInner.trim().isNotEmpty) {
          a.addAll(['--mim-inner', p.mimInner.trim()]);
        }
      }
    }
    if (wgHops) {
      if (p.wgKeepalive != 5) a.addAll(['--keepalive', '${p.wgKeepalive}']);
      if (!p.wgProfileRetry) a.add('--no-profile-retry');
    }

    // -- MASQUE transport & timing.
    // --opener goes ahead of every HTTP/3 handshake (opener.rs): HTTP/3
    // MASQUE hops only. --no-quic-v2 (the existing switch) only trims
    // `auto`, so the two never contradict.
    if (masqueHops && !h2 && p.opener != MasqueOpener.auto) {
      a.addAll(['--opener', openerValue(p.opener)]);
    }
    final h2Peer = p.h2Peer.trim();
    if (masqueHops && h2 && h2Peer.isNotEmpty && isValidEndpoint(h2Peer)) {
      a.addAll(['--h2-peer', h2Peer]);
    }
    if (warp && !p.dataCheck) a.add('--no-data-check');
    if (warp && p.validateSecs != 10) {
      a.addAll(['--validate-secs', '${p.validateSecs}']);
    }
    if (masqueHops && p.startupSecs != 30) {
      a.addAll(['--startup-secs', '${p.startupSecs}']);
    }
    if (warp && p.reconnectSecs != 2) {
      a.addAll(['--reconnect-secs', '${p.reconnectSecs}']);
    }

    // -- Encryption & TLS. --insecure covers the Zero Trust sign-in, the
    // bridge fetches, the WARP API and the DoH lookup — every mode.
    if (p.insecure) a.add('--insecure');
    final echDomain = p.echDomain.trim();
    if (core.echMode == EchMode.auto &&
        echDomain.isNotEmpty &&
        isValidSni(echDomain)) {
      a.addAll(['--ech-domain', normalizeSni(echDomain)]);
    }

    // -- Zero Trust (zerotrust.rs / provision.rs). Enrolment keeps its own
    // identity files (<config>-team-<team>.toml), never the consumer one.
    // --access-email is NOT offered: it waits for a one-time code on stdin.
    final team = p.ztTeamName;
    if (warp && team != null) {
      a.addAll(['--team', team]);
      final id = p.ztAccessId.trim();
      final secret = p.ztAccessSecret.trim();
      if (isValidCredential(id) && isValidCredential(secret)) {
        a.addAll(['--access-id', id, '--access-secret', secret]);
      }
      final token = p.ztAccessToken.trim();
      if (looksLikeJwt(token)) a.addAll(['--access-token', token]);
      if (p.ztGateway) a.add('--gateway');
    }

    // -- WARP API (account.rs check_api_settings refuses anything else).
    if (warp) {
      final address = p.apiAddress.trim();
      if (address.isNotEmpty && isValidApiAddress(address)) {
        a.addAll(['--api-address', address]);
      }
      final sni = p.apiSni.trim();
      if (sni.isNotEmpty && isValidApiName(sni)) {
        a.addAll(['--api-sni', normalizeSni(sni)]);
      }
      final host = p.apiHost.trim();
      if (host.isNotEmpty && isValidApiName(host)) {
        a.addAll(['--api-host', normalizeSni(host)]);
      }
    }

    // -- Advanced.
    if (p.perf != PerfProfile.auto) a.addAll(['--perf', p.perf.name]);

    // -- Tor family gaps (tor.rs / bridges.rs; shown on the Tor page). The
    // external tor.exe path strips these with the bridges
    // ([withoutTorBridgeArgs]).
    if (overlay != null && overlay.isTor) {
      final relays = p.torRelaysValue;
      if (relays != null) a.addAll(['--tor-relays', relays]);
      if (p.torRelayPortsAny) a.addAll(['--tor-relay-ports', 'any']);
      if (p.torBridgesFirst && core.torBridges == TorBridgePolicy.auto) {
        a.add('--tor-bridges');
      }
      if (p.torHttp && isValidHttpProxyPort(p.torHttpPort) &&
          p.torHttpPort != p.httpProxyPort) {
        a.addAll(['--tor-http', '127.0.0.1:${p.torHttpPort}']);
      }
    }
    // -- Psiphon family gap (psiphon.rs http_listen_address).
    if (overlay != null && overlay.isPsiphon) {
      if (p.psiphonHttp && isValidHttpProxyPort(p.psiphonHttpPort) &&
          p.psiphonHttpPort != p.httpProxyPort) {
        a.addAll(['--psiphon-http', '127.0.0.1:${p.psiphonHttpPort}']);
      }
    }
    return a;
  }

  /// Pro mode — the env-only tunables (cli.rs «the last few have no flag of
  /// their own»), only those that differ from the core's defaults. The
  /// adapter plants them after its inventory cleanup; 2.5.0's settings.rs
  /// falls back to the process environment for every key the CLI did not
  /// set, on Android (bionic setenv) and the desktops (setenv /
  /// SetEnvironmentVariableW) alike.
  static Map<String, String> proEnv(CoreSettings core) => core.pro.envTunables;

  /// Aether 2.5.0 — the `--handshake-via` value for this session, or null.
  /// Only where the core can honor it (handoff.rs check_setting /
  /// check_protocol): HTTP/3 selected, a WARP leg that carries an HTTP/3
  /// MASQUE hop (MASQUE, gool, mim — never WireGuard/gool-classic), no
  /// Tor/Psiphon family overlay (reverse modes force HTTP/2; the chain and
  /// only modes run Psiphon/Tor themselves), not IPv6-only, and — for a
  /// proxy — no `--upstream` (ProxyWithUpstream). Anything else passes
  /// nothing, so the core never refuses to start over it.
  static String? handshakeViaValue(
    CoreSettings core,
    ProtocolId leg,
    ProtocolId? overlay,
  ) {
    final value = core.handshakeViaSetting;
    if (value == null) return null;
    if (core.h2Transport) return null;
    if (overlay != null) return null;
    final carriesH3 = leg == ProtocolId.masque ||
        leg == ProtocolId.auto ||
        leg == ProtocolId.gool ||
        leg == ProtocolId.mim;
    if (!carriesH3) return null;
    if (core.ipVersion == IpVersion.v6) return null;
    if (core.handshakeViaMode == HandshakeViaMode.proxy &&
        core.upstreamProxy.trim().isNotEmpty) {
      return null;
    }
    return value;
  }

  /// v4.31 — the family-leg setting → the [ProtocolId] the arg builder
  /// speaks (the enum order mirrors the protocol sheet's own tiles).
  static ProtocolId legProtocolId(AetherLegProtocol leg) => switch (leg) {
    AetherLegProtocol.wireguard => ProtocolId.wireguard,
    AetherLegProtocol.masque => ProtocolId.masque,
    AetherLegProtocol.gool => ProtocolId.gool,
    AetherLegProtocol.goolClassic => ProtocolId.goolClassic,
    AetherLegProtocol.mim => ProtocolId.mim,
  };

  /// v1.2 — the Aether leg a Lantern hybrid really runs for the family pick
  /// [leg] (the Lantern settings page shows it): «WARP over Lantern» maps
  /// the UDP-needing legs to MASQUE (see [protocolArgs]); «Lantern over
  /// WARP» runs the pick verbatim.
  static ProtocolId lanternEffectiveLeg(
    AetherLegProtocol leg,
    ProtocolId hybrid,
  ) {
    final id = legProtocolId(leg);
    if (hybrid != ProtocolId.lanternReverse) return id;
    return id == ProtocolId.wireguard || id == ProtocolId.goolClassic
        ? ProtocolId.masque
        : id;
  }

  /// v1.2 — the core layer of a Lantern hybrid's Aether job (a COPY; the
  /// user's settings are never written):
  ///  * no user `--upstream`: in «WARP over Lantern» the core's upstream IS
  ///    Lantern (AETHER_UPSTREAM, set by the walk) and a second value would
  ///    fight the chain; in «Lantern over WARP» WARP is the bottom of the
  ///    chain, exactly like the tor/psiphon chain modes (coreArgs drops it
  ///    there for every overlay);
  ///  * no `--handshake-via`: it starts Psiphon for the HTTP/3 handshake —
  ///    a third core outside the chosen chain (the family modes refuse it
  ///    the same way);
  ///  * «WARP over Lantern» forces MASQUE over HTTP/2: WARP is reached over
  ///    Lantern's TCP only (the reverse modes' rule — lib.rs sets
  ///    AETHER_MASQUE_HTTP2 itself for --tor/--psiphon-reverse).
  static CoreSettings lanternHybridCore(CoreSettings core, ProtocolId hybrid) {
    final c = CoreSettings.fromJson(core.toJson())
      ..upstreamProxy = ''
      ..handshakeViaMode = HandshakeViaMode.off;
    if (hybrid == ProtocolId.lanternReverse) c.h2Transport = true;
    return c;
  }

  /// v1.2 «WARP over Lantern» — the core's AETHER_UPSTREAM: the sidecar's
  /// loopback mixed inbound, with the loopback gate's session credentials
  /// when the walk armed it (the sidecar's inbound then demands them —
  /// scripts/radiance-socks-auth.patch). Planted in the PROCESS
  /// ENVIRONMENT (never argv, never a log line: the core logs only
  /// «dialling out through the socks5 proxy at 127.0.0.1:1822»; its
  /// Debug form redacts the password). The secret is 64 hex digits, so no
  /// percent-encoding is ever needed; anything else is refused.
  static String lanternUpstreamUrl({
    required int port,
    SocksCredentials? credentials,
  }) {
    if (credentials == null) return 'socks5://127.0.0.1:$port';
    final ok = RegExp(r'^[A-Za-z0-9]+$');
    if (!ok.hasMatch(credentials.username) ||
        !ok.hasMatch(credentials.password)) {
      throw ArgumentError('the session credentials are not URL-safe');
    }
    return 'socks5://${credentials.username}:${credentials.password}'
        '@127.0.0.1:$port';
  }

  /// The mode the ENGINE actually runs: the overlay when one is selected,
  /// else the leg tile (AUTO resolves to the core's own default, MASQUE).
  static ProtocolId effectiveMode(ProtocolId leg, ProtocolId? overlay) {
    if (overlay != null) return overlay;
    return leg == ProtocolId.auto ? ProtocolId.masque : leg;
  }

  /// The `--protocol` argument pair(s) for the WARP leg, mapped per overlay
  /// family (evidence: lib.rs L131-139, L203-218, L229-244; cli.rs L637-653):
  ///  * ONLY modes return before the protocol session ever runs — pass the
  ///    core default so `select_protocol()`'s INTERACTIVE menu (lib.rs
  ///    L3281-3337) can never hang the headless job;
  ///  * REVERSE modes carry TCP only: the core REFUSES the UDP-to-WARP legs
  ///    (WireGuard, GOOL Classic) with its own error and forces the HTTP/2
  ///    carrier regardless — map those legs to MASQUE honestly (the
  ///    core's own error text blesses "--masque or --gool");
  ///  * CHAIN modes take the leg VERBATIM: `--protocol wg --psiphon` is
  ///    exactly "WireGuard WARP first, Psiphon over it".
  ///  * v1.2 «WARP over Lantern» ([lanternHybrid] = lanternReverse) maps
  ///    exactly like the reverse modes: WARP is dialled through Lantern's
  ///    TCP (AETHER_UPSTREAM + HTTP/2), so the UDP-to-WARP legs can never
  ///    be reached through it; «Lantern over WARP» takes the leg verbatim
  ///    (WARP dials Cloudflare itself, under Lantern).
  static List<String> protocolArgs(
    ProtocolId leg,
    ProtocolId? overlay, {
    ProtocolId? lanternHybrid,
  }) {
    if (overlay == ProtocolId.torOnly || overlay == ProtocolId.psiphonOnly) {
      return const ['--protocol', 'masque'];
    }
    var l = leg;
    if (overlay == ProtocolId.torReverse ||
        overlay == ProtocolId.psiphonReverse ||
        lanternHybrid == ProtocolId.lanternReverse) {
      if (l == ProtocolId.auto ||
          l == ProtocolId.wireguard ||
          l == ProtocolId.goolClassic) {
        l = ProtocolId.masque;
      }
    }
    return switch (l) {
      ProtocolId.wireguard => const ['--protocol', 'wg'],
      ProtocolId.gool => const ['--protocol', 'gool'],
      // GOOL classic is NOT a protocol value: parser sets
      // AETHER_PROTOCOL=gool AND AETHER_GOOL_MODE=classic (cli.rs L644-647).
      ProtocolId.goolClassic => const ['--protocol', 'gool', '--gool-classic'],
      ProtocolId.mim => const ['--protocol', 'mim'],
      // masque + auto (auto = the core's own default) + unreachable family
      // members (the overlay, not the leg, carries those) all land on the
      // core default.
      _ => const ['--protocol', 'masque'],
    };
  }

  /// «سرعت اسکن» 1..5 → the five pinned scan profiles (CLI_REFERENCE #28-33).
  /// 5 = fastest (turbo, the sheet's default) … 1 = deepest (ironclad).
  static String scanProfile(int speed) => switch (speed.clamp(1, 5)) {
    5 => 'turbo',
    4 => 'balanced',
    3 => 'thorough',
    2 => 'verified',
    _ => 'ironclad',
  };
}

/// The zeptun TOML handed to `nativeStart` (zeptun config keys, frozen pin:
/// preset mobile + socks5 handler + fake-IP DNS = remote resolution through
/// the core; the fd is injected by the JNI bridge itself).
///
/// v4.31 — [tcpOnly] adds `handler.socks5.udp = false` for the
/// tor/psiphon family modes: zeptun then refuses every UDP flow at open
/// and answers ICMP port-unreachable (src/stack/udp.zig →
/// icmp.sendUnreachable), the honest "this network has no UDP" that apps
/// fall back from — instead of relaying into the core's silent
/// drop-everything UDP relay (socks.rs accepts the ASSOCIATE, drops all
/// non-DNS datagrams). Fake-IP DNS keeps working: zeptun answers it
/// locally in front of the handler (src/stack/dns.zig).
///
/// v4.31b — the VALUE FORM is the document schema's bool, not the enum
/// tag: the TOML/JSON document layer (config_json.zig L59) declares
/// `udp: ?bool` and maps it `if (u) .enabled else .disabled`; the parser
/// (config_toml.zig scalar) accepts ONLY the bare words `true`/`false`
/// for it. v4.31 shipped `udp = "disabled"` — a quoted string — so
/// `zeptun_create_from_toml` failed with ConfigError and nativeStart's
/// rc≠0 surfaced as «establish-failed» on EVERY tcpOnly mode (owner
/// round 8: psiphon/tor fail immediately, aether modes fine — they omit
/// the line). The `enabled`/`disabled` enum tags exist only on the
/// in-process Config struct and the CLI flags (--socks5-no-udp), never
/// in a config document.
///
/// v4.38 — [socksStrict] adds `pipeline = false` + `optimistic_data =
/// false` for the psiphon family's tunnel modes (psiphonChain/psiphonOnly):
/// their SOCKS target is psiphon-tunnel-core's goptlib server, whose
/// `socksFlushReadBuffer` (psiphon/common/goptlib/socks.go) rejects ANY
/// byte left buffered after a SOCKS message — zeptun's pipelined
/// handshake (greeting+request in one write; handler.zig `d.pipelined`,
/// auto→on without auth) and its optimistic data (request + early
/// payload, `sendWithEarly`) each tripped it, so every TCP flow of the
/// psiphon TUNNEL died at the handshake while the same port's proxy-mode
/// probe (strictly sequential) passed — the owner's round-13 addendum
/// defect, in every version. Byte-level proof:
/// scripts/psiphon_socks_pipeline_check.py. Both keys are ?bool in the
/// document schema (config_json.zig socks5 struct), same bool form as
/// `udp`. The mobile preset here matches AethoneVpnService.kt; the
/// desktop preset variant lives in desktop_shared/desktop_engine.cpp.
class ZeptunConfigToml {
  static String build({
    required int socksPort,
    required bool tcpOnly,
    bool socksStrict = false,
  }) =>
      '''
preset = "mobile"

[handler]
kind = "socks5"

[handler.socks5]
server = "127.0.0.1:$socksPort"
${tcpOnly ? 'udp = false' : ''}
${socksStrict ? 'pipeline = false\noptimistic_data = false' : ''}

[dns]
fake_ip = true
''';
}

/// The production adapter. Talks to the platform over the `aethone/engine`
/// MethodChannel (see MainActivity.kt / AethoneVpnService.kt) and to Aether
/// over dart:ffi. One active connection at a time; disconnect always cleans
/// BOTH engines even if connect failed halfway.
class PlatformEngineAdapter implements EngineAdapter, EnginePingProbe {
  /// M4.4 — Fox (EXPERIMENTAL) channel + session state (fox_walk.dart).
  @visibleForTesting
  FoxEngineChannel fox = FoxEngineChannel();
  bool _foxActive = false;
  Timer? _foxWatch;

  PlatformEngineAdapter({
    Duration? statsInterval,
    this._coreFactory,
    SmartScorecard? scorecard,
    this.portOffset = 0,
    IapeHub? iape,
    RevokeNotice? revokeNotice,
  })  : _statsInterval = statsInterval ?? const Duration(seconds: 5),
        _scorecard = scorecard ?? SmartScorecard(),
        _iape = iape ?? IapeHub.instance,
        _revokeNotice = revokeNotice ?? RevokeNotice.instance;

  /// Decision 4 (2026-12-15) — the one user notice after a valid revoke
  /// (in-app in the foreground, an Android notification in the
  /// background). Fire-and-forget: never awaited on the teardown path.
  final RevokeNotice _revokeNotice;

  /// IAPE — the Intelligent Adaptive Protocol Engine hub (docs/iape.md):
  /// learns from EVERY session (manual and Auto) and plans the Auto walk.
  final IapeHub _iape;

  /// The live session the engine is learning from (null when none).
  _IapeSession? _iapeSession;

  /// The last failure code [_emitFail] or a candidate failure carried
  /// (separates protocol failures from permission/bridge failures).
  String? _lastFailCode;

  /// TEST-ONLY port displacement (production is ALWAYS 0 — the
  /// evidence-locked 1819/1820/1821 map). `flutter test` runs every file
  /// in its own isolate but ONE process: the suite's fake SOCKS servers
  /// and the cross-file adapter walks share the very ports the real app
  /// pins. A test that needs a port DEAD (a core-failure walk) or a port
  /// EXCLUSIVE (a deterministic connect schedule) displaces its walk off
  /// the pinned map; nothing else in the suite ever binds the displaced
  /// numbers, so no parallel-file listener or stray probe can poison it.
  final int portOffset;

  /// v4.32 — the SMART scorecard: engine-owned truth (attempts, failure
  /// streaks, EWMA probe ping) ordering the plain-Aether candidates. The
  /// store hands the SAME instance it later restores from disk (an
  /// in-place [SmartScorecard.loadFrom] keeps the reference live).
  final SmartScorecard _scorecard;

  static const MethodChannel _channel = MethodChannel('aethone/engine');

  /// v4.41 (round 17, item 4) — the launchable-app list for the per-app
  /// tunneling picker (label + package). Android only; every other
  /// platform (and tests) reports an empty list — the routing page hides
  /// the section there.
  static Future<List<InstalledApp>> installedApps() async {
    try {
      final raw = await _channel
          .invokeMethod<List<Object?>>('installedApps');
      return (raw ?? const [])
          .map((e) => InstalledApp.fromMap(e as Map<Object?, Object?>))
          .toList(growable: false);
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Listener-bind budget: the core binds its listeners at START for every
  /// mode (lib.rs L128) — this wait is a cheap sanity bound; the real
  /// end-to-end wait lives in the probe-retry loop below.
  static const Duration _listenerBudget = Duration(seconds: 120);

  /// Lantern: the sidecar's autoconnect budget (CoreSettings
  /// .lanternConnectSecs, default 180 s — Radiance fetches its config, then
  /// dials); its listener appears only after that, so the wait gets 20 s
  /// of slack on top.
  Duration get _lanternListenerBudget => Duration(
        seconds: (_config?.coreSettings.lanternConnectSecs ?? 180) + 20,
      );
  static const Duration _tunnelUpBudget = Duration(seconds: 30);

  /// v4.37 — the Linux desktop tunnelUp budget: the helper path shows a
  /// Polkit password prompt DURING the up wait (pkexec can sit on the
  /// dialog for minutes), so the budget widens to the permission round's
  /// own 180 s — the exact precedent of `_permissionBudget` for Android's
  /// VPN consent dialog. Every other platform (Windows zeptun, Android
  /// VpnService, tests) keeps the 30 s default.
  static bool get _isLinuxDesktopEngine =>
      Platform.isLinux &&
      Platform.environment['AETHONE_DESKTOP_ENGINE'] == '1';
  Duration get _tunnelUpWaitBudget =>
      _isLinuxDesktopEngine ? _permissionBudget : _tunnelUpBudget;
  static const Duration _probeTimeout = Duration(seconds: 20);
  static const Duration _permissionBudget = Duration(seconds: 180);
  /// v4.19 — how often the connect walk re-checks the core's health while
  /// waiting (owner device test #2: the app must FOLLOW the core — a core
  /// that dies during registration must fail the walk with the CORE's own
  /// error, not a generic listener timeout).
  static const Duration _coreHealthInterval = Duration(seconds: 1);

  /// v4.20 — pause between end-to-end probe attempts. The chain/only
  /// listeners are held-bound BEFORE their inner protocol is ready (a
  /// SOCKS greeting on them simply hangs — socks.rs L1931 test) — the walk
  /// RETRIES the probe until the mode's own ready budget runs out instead
  /// of failing on the first 20 s attempt (owner: «تور وصل نمیشه»,
  /// «سایفون وصل نمیشه» — both were this walk bug, not core failures).
  static const Duration _probeRetryInterval = Duration(seconds: 2);

  /// v4.21 — how long the walk waits for the previous session's SOCKS
  /// port to come free after a cancel (bind-race guard). The job's abort
  /// is asynchronous on the Rust runtime; 4 s is generous — a listener
  /// release takes milliseconds once the task is polled.
  static const Duration _portFreeBudget = Duration(seconds: 4);

  /// v4.21 — how long a DISCONNECT waits for the core job to reach `done`
  /// after `jobCancel` before freeing the registry entry (the v4.19 code
  /// waited only 1 s — a slow abort left the job running with its
  /// listeners bound while the UI already showed `disconnected`, and the
  /// NEXT connect lost the bind race).
  static const Duration _cancelGrace = Duration(seconds: 5);

  // ---- IAPE (docs/iape.md) — the v4.34 SMART TOUR (connect + measure
  // EVERY candidate, then reconnect the winner: up to 6 × 25 s plus the
  // measurement phases) is REPLACED by the engine's history-ranked,
  // first-good-wins walk with adaptive per-candidate windows. ----------

  /// How long a degraded session gets to recover on its own before the
  /// failover policy acts.
  static const Duration _recoveryGrace = Duration(seconds: 20);

  /// Security Phase 1 (E) — how long a recovery waits for a usable
  /// physical network (lost / captive portal) before it falls back to the
  /// normal probe-and-failover path. Bounded: never an endless wait.
  static const Duration _networkWaitBudget = Duration(seconds: 120);

  /// Security Phase 1 (C + E) — the underlying network as the VPN service
  /// reports it (`onNetworkEvent`); see network_recovery.dart.
  final NetworkRecoveryPolicy _net = NetworkRecoveryPolicy();

  @visibleForTesting
  NetworkRecoveryPolicy get networkPolicy => _net;

  /// v4.34 — a trace failure over a LIVE listener is DEGRADED, not dead
  /// (tor circuits legitimately exceed the 20 s trace budget while real
  /// traffic flows — owner round 10: «روی حالت تور اپ میره روی اتصال مجدد
  /// ولی اتصال برقراره و دیتا داره جا به جا میشه»). This many
  /// CONTINUOUS degraded ticks (~5 s each) still declare the session
  /// unhealthy — a tunnel that cannot complete a single trace for a
  /// minute is genuinely unusable, whatever the listener says.
  static const int _degradedTicksBudget = 12;

  /// UI polish 12-11 (owner: «پینگ به صورت مداوم اندازه گیری میشه و
  /// دیتا مصرف میکنه») — the in-tunnel trace is the only part of the
  /// stats tick that spends tunnel data, so it no longer rides EVERY 5 s
  /// tick: the core-liveness poll, the TUN counters and a LOCAL listener
  /// check still run every tick (zero tunnel bytes), the end-to-end trace
  /// runs on the first tick and then every [_traceEveryTicks]-th one
  /// (~30 s). Once a trace fails (or the listener refuses) every tick
  /// traces again until the session recovers, so the v4.34 graded-health
  /// budgets are unchanged; a refused listener is also caught by the
  /// 2-strike rule on the local ticks.
  /// The home ping readout is no longer fed by this tick at all — see
  /// [measurePing].
  static const int _traceEveryTicks = 6;

  /// One on-demand ping (the store's post-connect sample and the user's
  /// tap-to-refresh) — a short budget: a readout, not a health verdict.
  static const Duration _pingProbeTimeout = Duration(seconds: 10);

  /// v4.34 — how many times the Tor exit-country resolution may retry
  /// from the stats tick (the walk-time fetch races the circuit build;
  /// owner round 10: Tor showed «انتخاب خودکار» while the exit was
  /// actually the Netherlands).
  /// v4.40 — raised 4 → 10 (owner round 15: tor AUTO kept showing «خودکار»
  /// after connect): with the ip-api fallback each retry now has TWO
  /// independent resolvers, and a slow Tor circuit deserves more than
  /// ~20 s of chances while the connection itself works fine.
  static const int _exitResolveMaxTries = 10;

  /// The end-to-end ready budget per effective mode, mirroring the core's
  /// own timeouts (psiphon.rs READY_TIMEOUT 180 s; tor.rs DIRECT_PROBE 75 s
  /// + BRIDGE_PROBE 360 s; plain WARP = registration + scan ≈ listener
  /// budget). v4.31 — the family TIMEOUT settings widen their own budget
  /// (the app must never give up on a core it is still giving time to).
  ///
  /// v4.44 (the owner's round 7, the WireGuard report: «پروتکل وایرگارد
  /// متصل نمیشه … همین هسته در اپ دیگه به راحتی وصل میشه») — the PLAIN
  /// budget now follows the CHOSEN SCAN PROFILE's own deadline: the core's
  /// scanners run to profile-dependent overall deadlines (prober.rs /
  /// wg_prober.rs: turbo 45/30 s · balanced 120/80 s · verified 60/60 s ·
  /// ironclad 180/180 s · thorough 300/250 s — MASQUE/WG), and the old
  /// FIXED 120 s probe budget killed the walk WHILE THE CORE WAS STILL
  /// SCANNING for every pick deeper than verified (balanced-MASQUE,
  /// ironclad, thorough) — the walk failed, the retry restarted the scan
  /// from zero, and the user saw «متصل نمیشه» + «برنامه هی متوقف میشه»
  /// while the same core connected fine under its own defaults elsewhere.
  static Duration readyBudget(ProtocolId mode,
      {CoreSettings? core, int? scanSpeed}) {
    Duration atLeast(Duration base, int? userSecs) => userSecs == null
        ? base
        : base < Duration(seconds: userSecs + 30)
        ? Duration(seconds: userSecs + 30)
        : base;
    return switch (mode) {
      ProtocolId.torChain ||
      ProtocolId.torReverse ||
      ProtocolId.torOnly => atLeast(
        const Duration(seconds: 360),
        core?.torBridgeSecs == 360 ? null : core?.torBridgeSecs,
      ),
      ProtocolId.psiphonChain ||
      ProtocolId.psiphonReverse ||
      ProtocolId.psiphonOnly => atLeast(
        const Duration(seconds: 210),
        core?.psiphonReadySecs == 180 ? null : core?.psiphonReadySecs,
      ),
      // v1.2 «WARP over Lantern» — the WARP scan, registration and the
      // HTTP/2 handshake all ride Lantern's servers: one extra minute on
      // top of the scan-aware budget (Lantern itself was proven first).
      ProtocolId.lanternReverse =>
        scanAwarePlainBudget(scanSpeed) + const Duration(seconds: 60),
      _ => scanAwarePlainBudget(scanSpeed),
    };
  }

  /// v4.44 — the core's own scan deadlines per profile (the MAX of the
  /// MASQUE (prober.rs) and WireGuard (wg_prober.rs) strategies — evidence
  /// in each file's strategy() table) + 45 s of headroom for the WARP-API
  /// registration, the tunnel handshake and the first serve; never below
  /// the historical 120 s floor so nothing tightens.
  static Duration scanAwarePlainBudget(int? scanSpeed) {
    final deadline = switch (AetherArguments.scanProfile(scanSpeed ?? 5)) {
      'turbo' => const Duration(seconds: 45),
      'balanced' => const Duration(seconds: 120),
      'verified' => const Duration(seconds: 60),
      'thorough' => const Duration(seconds: 300),
      _ => const Duration(seconds: 180), // ironclad
    };
    const headroom = Duration(seconds: 45);
    const floor = Duration(seconds: 120);
    final budget = deadline + headroom;
    return budget < floor ? floor : budget;
  }

  final Duration _statsInterval;
  final AetherCoreApi Function()? _coreFactory;
  final StreamController<EngineEvent> _controller =
      StreamController<EngineEvent>.broadcast();

  /// v4.21 — monotonic tunnel-session stamp. Every `startVpn` carries a new
  /// id; the service echoes it on every event it emits, and Dart DROPS
  /// events from any session other than the current one (a stale service
  /// instance being torn down after a quick reconnect used to deliver a
  /// late `down/destroy` that failed the NEW walk: owner device-test
  /// «در حالت تونل … ارور tunnelStartFailed / destroy»).
  int _tunnelSession = 0;

  /// v4.26 — the tunnel session WE tore down ourselves (a user disconnect
  /// or a walk cleanup). The service's asynchronous `onDestroy` emits its
  /// `down: destroy` event whenever the system gets around to processing
  /// the stop — which can land long after [disconnect] already finished and
  /// reset `_disconnecting`. Without this stamp that late event surfaced as
  /// a spurious `failed(tunnelDown)` right after a clean disconnect (owner
  /// device-test round 4).
  int? _tornDownTunnelSession;

  /// Core Lifecycle Phase 1 — the highest tunnel-session number the NATIVE
  /// side of this process has seen (vpnStatus `sessionFloor`). A recreated
  /// isolate restarts [_tunnelSession] at 0 while the process-wide native
  /// bookkeeping keeps its numbers: its next start used to be refused as a
  /// straggler («stale tunnel start») after a disconnect of the adopted
  /// session. Every new start is stamped above this floor.
  int _nativeSessionFloor = 0;

  /// Core Lifecycle Phase 1 — the last few structured lifecycle lines
  /// (bounded; test + diagnostics seam). No addresses, no config values.
  final List<String> _lifecycleLog = <String>[];

  /// The last state this adapter emitted (the `from` of the next line).
  VpnState? _lastEmittedState;

  /// v4.26 — monotonic WALK generation. Every user action (connect or
  /// disconnect) bumps it; a walk captures the value at its start and is
  /// STALE the moment the field moves. This replaces the old boolean
  /// `_disconnecting` walk-cancellation, whose flag was reset by the
  /// disconnect's own completion and wiped again by the next connect:
  ///  * a cancelled walk kept polling for up to its full budget (120 s
  ///    listener / 360 s tor probe) and then emitted a late `failed`;
  ///  * its failure-path cleanup could STOP THE NEXT SESSION's service and
  ///    cancel its job (the «retry after cancel randomly dies» bug);
  ///  * worst of all, a cancel landing during the walk's own startup
  ///    cleanup was LOST — `_disconnecting` was already reset when the
  ///    walk resumed, so it went on to startVpn + coreStart and CONNECTED
  ///    anyway: a live tunnel with the UI showing «disconnected» that only
  ///    a force-close could end (owner: «فقط اتصال هسته اول قطع میشه و
  ///    همچنان تونل برقراره»).
  int _walkGeneration = 0;

  /// True when [gen] is no longer the live walk generation.
  bool _stale(int gen) => gen != _walkGeneration;

  /// v4.26 — re-entrancy guard for the 5 s stats ticker (a 20 s probe used
  /// to stack up to four concurrent probes on one core).
  bool _ticking = false;

  /// v4.34 — CONTINUOUS degraded-health ticks (trace failing while the
  /// SOCKS listener still answers). See [_degradedTicksBudget].
  int _degradedTicks = 0;

  /// v4.34 — Tor exit-country resolution attempts this session (the
  /// tick-driven retries; see [_exitResolveMaxTries]).
  int _exitResolveTries = 0;

  /// UI polish 12-11 — ticks since the ticker started (the trace cadence)
  /// and whether the last trace still reported a pseudo-country exit
  /// that the Onionoo/ip-api resolution has not answered yet (while it
  /// is pending, every tick traces again so the real country still lands
  /// as fast as before).
  int _tickCount = 0;
  bool _exitPseudoPending = false;
  bool _exitResolved = false;

  /// The generation the current ticker belongs to (dropped with its walk).
  int? _tickerGeneration;

  /// The config source [bind] attached (the store: always the user's LIVE
  /// settings).
  EngineConfigSource? _liveConfig;

  /// Audit D4 — the session spec: the protocol/base/transport/scope
  /// choices frozen when the user pressed Connect. Every walk, recovery,
  /// failover and learning record of that session reads them from here, so
  /// a tile/base/scope change while connected can never leak into the
  /// running session (it applies on the next Connect; the home screen says
  /// so). Locations, routing and the rest stay live by design.
  _SessionConfig? _session;

  EngineConfigSource? get _config => _session ?? _liveConfig;
  AetherCoreApi? _core;
  int? _jobId;

  /// SNI Scanner 2.1: this adapter's hold on the shared process-environment
  /// gate ([AetherProcessGate]). It is taken before
  /// `clearAetherEnvironment()` and kept while a core job may read the
  /// environment: Aether 2.5.0 settings.rs falls back to `getenv` for
  /// every key its CLI did not set, for the whole run. It is released once
  /// no job is left ([_releaseEnvLeaseIfIdle]). Taking it preempts a
  /// running SNI probe (cancelled at once; bounded wait).
  AetherGateLease? _envLease;

  /// Releases [_envLease] when no core job remains. Idempotent.
  void _releaseEnvLeaseIfIdle() {
    if (_jobId != null) return;
    final lease = _envLease;
    _envLease = null;
    lease?.release();
  }

  Timer? _ticker;
  int _probeStrikes = 0;
  bool _connecting = false;
  bool _disconnecting = false;

  /// r31 — the Windows bypass relay is up for the current session.
  bool _bypassRelayActive = false;
  Completer<bool>? _tunnelUp;

  /// v4.20 — the platform's own reason a tunnel came down during the walk
  /// ("establish-failed", "start-threw:…", zeptun rc…) — carried into the
  /// tunnelStartFailed message so the failed screen can NAME the stage
  /// (owner: the tunnel failure was previously an anonymous miss).
  String? _tunnelDownReason;

  /// v4.20 — liveness of the tunnel leg while the walk is in flight: a
  /// service that dies between 'up' and Connected must NOT be papered over
  /// by a probe that only ever tests the LOCAL SOCKS listener.
  bool _tunnelAlive = false;
  Completer<bool>? _permissionAnswer;

  /// Security Phase 1.2 × IAPE — the user's CURRENT intent to hold the VPN
  /// (one per explicit connect; an IAPE failover walk keeps the intent of
  /// the session it recovers). Android revoking the VPN — the user picked
  /// another VPN app, or disconnected AETHONE in Settings — ends the intent
  /// for good: no automatic step of it (next Auto candidate, network retry,
  /// failover) may call prepare() again, because for a pre-consented app
  /// prepare() silently TAKES THE VPN BACK (AOSP Vpn.prepare →
  /// prepareInternal). Only a new explicit user action mints a new intent.
  /// Null = no intent (idle, or the user disconnected).
  _VpnIntent? _intent;

  /// The teardown a revoke — or a tunnel lost while connected — started
  /// (core cancel + free, sidecar stop, durable job cleared, service stop).
  /// A new explicit connect waits for it so the old cleanup can never stop
  /// the new session's service or race its core for the port.
  Future<void>? _terminalTeardown;

  /// The IAPE diagnostics record of the live Auto walk / session (null for
  /// a manual one): a revocation is noted there, never on an older record.
  IapeSessionRecord? _liveDiag;

  /// The intent whose consent dialog is open (see [_ensureVpnPermission]).
  _VpnIntent? _consentIntent;

  /// The native revocation count the consent answer carried (compared with
  /// the intent's token: a larger count = revoked during the dialog).
  int? _permissionRevocations;

  /// Test seam: the intent the adapter currently acts for.
  @visibleForTesting
  ({bool revoked, int? token})? get debugIntent {
    final i = _intent;
    return i == null ? null : (revoked: i.revoked, token: i.token);
  }
  int _activePort = 1819;
  ConnectionMode _activeMode = ConnectionMode.proxy;

  /// Shadow Mode — the resolved mode the live walk runs (composite id, e.g.
  /// torChain), read by [shadowSnapshot]. Set together with [_activePort].
  ProtocolId? _activeModeId;

  /// Shadow Mode v2 — the WARP leg a combined session really runs (null for
  /// a plain mode) and its MASQUE transport, read by [shadowSnapshot].
  ProtocolId? _activeLegId;
  bool _activeH2 = false;

  /// Shadow Mode (docs/shadow-mode.md §2.6) — a READ-ONLY view of the live
  /// session: which mode really runs, on which loopback port, in which
  /// connection mode, and the stamp that changes with every walk / tunnel
  /// session. Shadow binds every probe round to [ShadowSessionSnapshot.stamp]
  /// and never writes anything back.
  ShadowSessionSnapshot shadowSnapshot() {
    final connected = _lastEmittedState == VpnState.connected &&
        _tickerGeneration != null &&
        !_stale(_tickerGeneration!);
    return ShadowSessionSnapshot(
      connected: connected,
      modeId: connected ? _activeModeId : null,
      activePort: _activePort,
      portOffset: portOffset,
      connectionMode: _activeMode,
      generation: _walkGeneration,
      tunnelSession: _tunnelSession,
      windows: _windowsRouting,
      android: !kIsWeb && Platform.isAndroid,
      recovering: _connecting || _disconnecting,
      legId: connected ? _activeLegId : null,
      h2: _activeH2,
      netKnown: _net.known,
      netValidated: _net.validated,
      netUsable: _net.usable,
      netEpoch: _net.disruptions,
    );
  }

  @override
  Stream<EngineEvent> get events => _controller.stream;

  @override
  void bind(EngineConfigSource config) {
    _liveConfig = config;
    _session = null;
    _channel.setMethodCallHandler(_onPlatformCall);
    _resyncAfterRestart();
  }

  // ---- v4.40: the desktop window/tray hooks ---------------------------------
  //
  // The native runners route the close button and the tray menu's toggle
  // entry into Dart as method calls; the DesktopWindowBridge registers
  // itself here (main()). Null on Android and in the test hosts — the
  // events simply never fire.
  static void Function()? onWindowCloseRequested;
  static void Function()? onTrayToggleConnection;

  /// v4.41 (round 17, item 12) — the Android connection notifications'
  /// «قطع اتصال» action (AethoneVpnService / CoreHoldService): the store
  /// owns the full teardown (core + TUN + hold service + state machine),
  /// exactly like the desktop tray toggle. Wired in main().
  static void Function()? onNotificationDisconnect;

  /// v2.1.0 — the quick-settings tile / home widget quick-connect poke
  /// (the activity's `quickConnect` method call on a live engine). The
  /// poke carries no request: the app shell answers it with the same
  /// [takeQuickConnect] pull as its start/resume path (wired by
  /// AethoneApp — see lib/connection/quick_connect.dart).
  static void Function()? onQuickConnect;

  // ---- v1.0.1: the phone surfaces (QS tile + home-screen widget) -------

  /// The launch-intent quick-connect ask (the widget's «اتصال» button and
  /// the QS tile launch MainActivity with the extra; the activity parks it
  /// in its companion and Dart PULLS it — the coreJobId discipline, so a
  /// handler that is not yet registered never loses the request).
  /// False on the desktop runners and test hosts (unknown method →
  /// notImplemented → the catch).
  /// The answer is read by [QuickConnectContract.parseAnswer] only (the
  /// untyped invoke never casts — a wrong shape is "no request", never a
  /// TypeError).
  static Future<bool> takeQuickConnect() async {
    try {
      final answer = await _channel.invokeMethod<Object?>(
        QuickConnectContract.takeMethod,
      );
      return QuickConnectContract.parseAnswer(answer);
    } on MissingPluginException {
      return false; // desktop runners / test hosts: no such method
    } catch (e) {
      debugPrint('quick-connect: takeQuickConnect failed ($e)');
      return false;
    }
  }

  /// The transient phases for the Android home widget: "connecting" while
  /// the walk runs, "idle" when it fails. The steady states are pushed by
  /// the holder services themselves (zeptun up / core-hold up / teardown);
  /// a failed call (desktop, tests, no engine) is silently dropped — the
  /// widget then simply keeps the services' truth.
  static Future<void> pushWidgetState(String state) async {
    try {
      await _channel.invokeMethod<void>('widgetState', {'state': state});
    } catch (_) {
      // Surface-only — never fail an engine walk over a widget.
    }
  }

  @override
  Future<void> connect() async {
    // v4.26 — a fresh user intent supersedes ANY residue: the generation
    // bump invalidates a zombie walk from an already-cancelled session
    // (the store's single-flight guard means the only walk that can still
    // be unwinding here is one the user cancelled). There is deliberately
    // NO `_connecting` early-return any more: that guard used to swallow
    // the reconnect-after-cancel SILENTLY while the store had already
    // entered `starting` — the app hung on «در حال اتصال» forever.
    final gen = ++_walkGeneration;
    _connecting = true;
    _probeStrikes = 0;
    _coreFailureDuringStart = null;
    _ahreEnd();
    _lastResolved = null;
    // Security Phase 1.2 × IAPE — an explicit connect is a NEW intent: it
    // may ask for (and, with consent already given, take) the VPN even
    // after an earlier revoke. Its native token is minted by its first
    // permission round-trip.
    _intent = _VpnIntent();
    _liveDiag = null;
    final live = _liveConfig;
    _session = live == null ? null : _SessionConfig.freeze(live);
    // v1.0.1 — the home widget rides along: the walk started, so the card
    // shows the amber «در حال اتصال…» phase until a holder service flips
    // it CONNECTED or the walk fails and [_emitFail] flips it back.
    unawaited(pushWidgetState('connecting'));
    try {
      // v4.32 — SMART AUTO (app-layer, SMART_AUTO_SPEC.md): when the user
      // opted into SMART and the committed tile is AUTO, the candidates
      // run one-by-one (scorecard-ordered) instead of the core's fixed
      // default resolution. Everything else — a manual tile (spec §7.6:
      // never rewritten), a family mode (§6.7: excluded from the
      // auto-set), AUTO without the SMART opt-in — takes the plain walk.
      unawaited(_iapeEndSession(unexpected: false));
      // A revoke's teardown still in flight finishes first (it stops the
      // old service; it must never race this session's start).
      final teardown = _terminalTeardown;
      if (teardown != null) await teardown;
      if (_stale(gen)) return;
      final config = _config;
      if (config != null && config.selectedProtocol == ProtocolId.fox) {
        // M4.4 — Fox (experimental) takes its own walk; never AHRE/SMART.
        await _foxConnect(gen, config);
      } else if (config != null &&
          AhreCoordinator.handles(
            config.selectedProtocol,
            _scopeOf(config),
            baseAuto: _baseAutoFor(config, config.selectedProtocol),
          )) {
        // AHRE M3 — behind AhreFlags.orchestrator (default OFF) and only
        // for a non-Fixed scope: Fixed is the plain manual walk below.
        await _ahreConnect(gen, config);
      } else if (config != null &&
          config.protocolModeSmart &&
          config.selectedProtocol == ProtocolId.auto) {
        await _smartConnect(gen, config);
      } else {
        await _connectManualRecorded(gen);
      }
    } on AetherFfiException catch (e) {
      if (!_stale(gen)) _emitFail(e.code, e.message);
    } catch (e) {
      if (!_stale(gen)) _emitFail('engineException', e.toString());
    } finally {
      // Only the LIVE walk may clear the flag — a stale walk's finally
      // must not clobber a newer session's marker (event filtering reads
      // it in _onPlatformCall).
      if (!_stale(gen)) _connecting = false;
    }
  }

  /// IAPE (docs/iape.md) — the Intelligent Auto walk. Replaces the v4.34
  /// tour (connect + measure every candidate, then reconnect the best):
  ///
  ///  1. THE DECISION — the engine ranks the candidates from what this
  ///     device really measured on THIS network (manual sessions count
  ///     too), blended with similar networks, exploration for the little
  ///     known, a circuit breaker for the repeatedly failing and the
  ///     UDP/TCP restriction it inferred here. Pure CPU, microseconds —
  ///     logged apart from the tunnel's own connect time.
  ///  2. THE WALK — first good wins: candidates run in plan order, each
  ///     inside its ADAPTIVE window (its own connect-time history; the
  ///     family budget when unknown). The first one whose end-to-end
  ///     probe passes IS the session — no measurement tour, no second
  ///     reconnect. Never two VPN sessions at once.
  ///  3. LEARNING — every attempt (success, failure, connect time, probe
  ///     RTT) is recorded; the session's own stability, ping, throughput
  ///     and CPU cost are recorded when it ends.
  ///  4. Exhaustion fails honestly with the last reason (§7.5).
  ///
  /// [demote] — failover: the candidate that just dropped goes behind
  /// its runner-up unless it is clearly better (hysteresis). [pinned] —
  /// the policy chose "retry the same candidate".
  Future<void> _smartConnect(
    int gen,
    EngineConfigSource config, {
    String? demote,
    IapeCandidate? pinned,
  }) async {
    final hub = _iape;
    final h2 = config.coreSettings.h2Transport;
    hub.engine.candidates = IapeCandidates.ladder(
      h2First: h2,
      allowTransportSwitch: config is! AhreSettingsSource ||
          (config as AhreSettingsSource).ahreAllowTransportSwitch,
    );
    final diag = hub.diagnostics..begin(auto: true, networkClass: 'unknown');
    _liveDiag = diag.current;
    final ctx = await hub.readContext();
    diag.setNetworkClass('${ctx.transport}/${ctx.ipFamily}');
    if (_stale(gen)) {
      diag.event('cancelled');
      return;
    }
    // Shadow Mode v2 — weak, gated evidence for THIS plan only (null unless
    // the user turned Shadow on and left «Auto may use it» on; see
    // shadow_auto_feed.dart). IAPE decides; nothing is written to its store.
    final shadowEvidence = ShadowHub.instance.autoEvidence(ctx.key);
    if (shadowEvidence != null) diag.event('shadow evidence: $shadowEvidence');
    final plan =
        hub.engine.plan(ctx, demote: demote, external: shadowEvidence);
    final budgetWatch = Stopwatch()..start();
    final entries = pinned == null
        ? plan.entries
        : [
            ...plan.entries.where((e) => e.candidate.key == pinned.key),
            ...plan.entries.where((e) => e.candidate.key != pinned.key),
          ];
    _debugLog(
      'IAPE plan (${plan.reason.name}, ${ctx.transport}/${ctx.ipFamily}, '
      'decided in ${plan.decisionTime.inMicroseconds} µs): '
      '${entries.map((e) => '${e.candidate.key}@${e.timeout.inSeconds}s').join(' → ')}',
    );
    diag.plan(plan.reason.name, [
      for (final e in entries)
        '${e.candidate.key} u=${e.score.utility.toStringAsFixed(3)} '
            'p=${e.score.successP.toStringAsFixed(2)} '
            'c=${e.score.confidence.toStringAsFixed(2)} '
            't=${e.timeout.inSeconds}s${e.score.breakerOpen ? ' breaker' : ''}',
    ]);
    var lastCode = 'smartExhausted';
    var lastMsg = 'no candidate was ever attempted';
    // Security Phase 1.1 × IAPE phase 2 — attempts that a network loss /
    // switch / captive portal interrupted are retried (not learned), at
    // most this many times per walk.
    var netRetries = 0;

    for (var i = 0; i < entries.length; i++) {
      if (_stale(gen)) return; // cancelled / superseded — silent
      final entry = entries[i];
      // Security Phase 1.1 × IAPE phase 2 — a lost network / a captive
      // portal is not a protocol failure: the walk WAITS (bounded,
      // cancellable) instead of failing every candidate in turn, and the
      // wait does not burn the overall Auto budget (the budget measures
      // connection attempts, not time without a network).
      if (!_net.usable || _net.flapping) {
        budgetWatch.stop();
        diag.event('waiting for a usable network '
            '(${_net.unusableReason ?? 'flapping'})');
        final w = await _net.waitUsable(
          budget: _networkWaitBudget,
          cancelled: () => _stale(gen),
        );
        budgetWatch.start();
        if (w == NetWaitOutcome.cancelled || _stale(gen)) return;
        if (w == NetWaitOutcome.timedOut) {
          lastCode = _net.unusableReason ?? 'networkUnavailable';
          lastMsg = 'no usable network for '
              '${_networkWaitBudget.inSeconds} s';
          break;
        }
      }
      final netEpoch = _net.disruptions;
      // Phase 2 — overall connection budget: clamp this window to what is
      // left; stop when less than a useful window (10 s) remains.
      final left = plan.budget - budgetWatch.elapsed;
      if (left < const Duration(seconds: 10)) {
        diag.event('budget exhausted before ${entry.candidate.key}');
        lastCode = 'smartBudgetExhausted';
        lastMsg = 'the overall Auto budget '
            '(${plan.budget.inSeconds} s) ran out';
        break;
      }
      final window = entry.timeout < left ? entry.timeout : left;
      final tile = IapeCandidates.tileOf(entry.candidate);
      hub
        ..livePick = entry.candidate
        ..liveReason = i == 0
            ? (pinned != null ? IapeReason.failover : plan.reason)
            : IapeReason.failover;
      _controller.add(EngineSmartAttempt(tile.tile, i + 1, entries.length));
      final settings = tile.h2 == null || tile.h2 == h2
          ? null
          : (CoreSettings.fromJson(
              (jsonDecode(jsonEncode(config.coreSettings.toJson())) as Map)
                  .cast<String, dynamic>(),
            )..h2Transport = tile.h2!);
      var failed = false;
      var probeMs = 0;
      _lastFailCode = null;
      final watch = Stopwatch()..start();
      diag.attemptStart(entry.candidate.key);
      final ok = await _connectInner(
        gen,
        legOverride: tile.tile,
        coreOverride: settings,
        attemptWindow: window,
        autoSession: true,
        onCandidateFail: (code, msg) {
          lastCode = code;
          lastMsg = msg;
          failed = true;
        },
        onProbePing: (ping) => probeMs = ping,
      );
      watch.stop();
      if (_stale(gen)) {
        diag.attemptEnd(ok: false, failCode: 'cancelled');
        return; // cancelled mid-attempt — teaches nothing
      }
      if (ok && entry.candidate.key == 'lantern') {
        diag.lantern(LanternPhase.trafficVerified);
      }
      // Security Phase 1.1 × IAPE phase 2 — the network was lost / switched
      // / turned captive DURING this attempt: its failure says nothing
      // about the candidate (no learning, no breaker), so the same
      // candidate is retried once the network is usable again (bounded).
      if (!ok && failed && _net.disruptions != netEpoch && netRetries < 2) {
        netRetries++;
        diag.attemptEnd(ok: false, failCode: 'networkChanged');
        diag.event('network changed during ${entry.candidate.key} — '
            'not learned, retrying');
        await _waitForPortFree(gen, _activePort);
        if (_stale(gen)) return;
        i--;
        continue;
      }
      diag.attemptEnd(ok: ok, failCode: ok ? null : lastCode);

      if (ok || failed) {
        hub.engine.recordAttempt(
          ctx,
          entry.candidate,
          ok: ok,
          connectMs: ok ? watch.elapsedMilliseconds : null,
          probeMs: ok && probeMs > 0 ? probeMs : null,
        );
        // The v4.32 scorecard keeps its own (coarser) standings.
        _scorecard.record(tile.tile, ok, ok && probeMs > 0 ? probeMs : null);
        unawaited(saveScorecard(_scorecard));
      }
      if (ok) {
        hub.engine.recordAutoOutcome(
          entry.candidate,
          hub.liveReason ?? plan.reason,
          firstTry: i == 0,
        );
        unawaited(hub.flushNow());
        diag.finish(success: true);
        _lastResolved = EngineSmartResolved(tile.tile);
        _controller.add(_lastResolved!);
        _writeDescriptor();
        return;
      }
      hub.touch();
      if (!failed) {
        // The walk returned without failing or connecting — a stale-path
        // return that already stayed silent; the loop stays silent too.
        return;
      }
      if (lastCode == 'vpnPermissionDenied') return; // no candidate cures it
      // The inter-attempt bind-race guard (v4.32): the failed candidate's
      // listener aborts asynchronously; the next core must not race it.
      await _waitForPortFree(gen, _activePort);
      if (_stale(gen)) return;
    }

    hub.engine.recordAutoOutcome(null, plan.reason, firstTry: false);
    unawaited(hub.flushNow());
    diag.finish(success: false);
    hub
      ..livePick = null
      ..liveReason = null;
    _emitFail(
      'smartExhausted',
      'Auto tried ${entries.length} candidates; the last failure was '
      '$lastCode — $lastMsg',
    );
  }

  /// AHRE — how far AUTO may move from the user's tile (M4 binds it to
  /// settings). Fixed = the existing manual behaviour, untouched.
  AutoScope ahreScope = AutoScope.fixed;

  /// AHRE M5 — the live AHRE route and its supervisor (null otherwise).
  RouteCandidate? _ahreRoute;

  /// The keep budget of the AHRE supervised attempt in flight (M6/M7 behind
  /// their flags); a `reconnect` cleanup inside that attempt asks native to
  /// keep the TUN instead of stopping it. Null outside such an attempt.
  Duration? _ahreAttemptKeep;
  SessionSupervisor? _ahreSup;
  final MonotoneClock _ahreClock = MonotoneClock();

  /// Supervisor stamps: jump-safe with the §16 hardening on, else v3's
  /// wall clock.
  static const bool _ahreHardened =
      FailoverIntelFlags.enabled && FailoverIntelFlags.hardening;
  int _ahreNow() => _ahreHardened
      ? _ahreClock.now()
      : DateTime.now().millisecondsSinceEpoch;
  Object? _ahreLastLoggedDecision;

  /// docs §15 — the current AHRE session's failover decisions (bounded,
  /// in memory, gone with the session; route keys + reason codes only).
  List<Map<String, Object?>> get ahreFailoverDecisions => [
    for (final d in _ahreSup?.decisions ?? const []) d.toJson(),
  ];

  void _ahreEnd({bool userStop = false}) {
    final sup = _ahreSup;
    if (sup != null && userStop) {
      sup.on(SupervisorEvent(SupervisorEventKind.userStop, _ahreNow()));
    }
    _ahreRoute = null;
    _ahreSup = null;
  }

  /// AHRE M5 — executes the supervisor's recovery plan with the EXISTING
  /// machinery: every dial is a tunnel walk whose cleanup stops the old
  /// session with reason `reconnect`, i.e. under the native Protection
  /// Hold (FAILED_CLOSED authority stays native). Same route first with
  /// backoff, then a gate-admitted failover, then an honest failure.
  Future<bool> _ahreSupervise(_IapeSession s, EngineConfigSource config) async {
    final sup = _ahreSup;
    if (sup == null) return false;
    // docs §16 (B3): jump-safe stamps (never back; sleep still counts).
    int now() => _ahreNow();
    await _iapeEndSession(unexpected: true);
    // docs §16 (B1): the supervisor gets no network events in this loop, so
    // it is told which network the device is on before every decision —
    // evidence and failure facts of another network are never used.
    sup.observeNetwork(await _ahreNetworkKey());
    if (_ahreSup != sup) return true;
    var acts = sup.on(SupervisorEvent(SupervisorEventKind.tunDown, now()));
    final h2 = config.coreSettings.h2Transport;
    for (var guard = 0; guard < 16; guard++) {
      final dial = acts.where(
        (a) =>
            a.kind == SupervisorActionKind.retrySame ||
            a.kind == SupervisorActionKind.failover,
      );
      if (dial.isEmpty) {
        _ahreEnd();
        _emitFail('tunnelDown', 'AHRE recovery exhausted');
        return true;
      }
      final d = dial.first;
      // docs §15: the auditable record (route keys + reason codes only).
      final dec = sup.lastDecision;
      if (dec != null && !identical(dec, _ahreLastLoggedDecision)) {
        _ahreLastLoggedDecision = dec;
        _debugLog('AHRE $dec');
      }
      if (d.delay > Duration.zero) await Future<void>.delayed(d.delay);
      if (_disconnecting || !_intentLive(s.intent) || _ahreSup != sup) {
        return true;
      }
      final route = d.route ?? sup.route ?? _ahreRoute!;
      final wantH2 = switch (route.transport) {
        WarpTransport.h2 => true,
        WarpTransport.h3 => false,
        _ => null,
      };
      final settings = wantH2 == null || wantH2 == h2
          ? null
          : (CoreSettings.fromJson(
              (jsonDecode(jsonEncode(config.coreSettings.toJson())) as Map)
                  .cast<String, dynamic>(),
            )..h2Transport = wantH2);
      final gen = ++_walkGeneration;
      _connecting = true;
      _probeStrikes = 0;
      _emitState(VpnState.connecting);
      var ok = false;
      final netEpoch = _net.disruptions;
      final keep = _ahreKeepBudget(d, route, config);
      // Review closure (M6/M7): the attempt's OWN failure cleanups (inside
      // _connectInner) keep the TUN too, so a failed retry no longer drops
      // the live engine into a Protection Hold before the next dial — the
      // only way a later failover can still be a native retarget. Scoped to
      // this supervised attempt; null (flags off) = the unchanged road.
      _ahreAttemptKeep = keep;
      try {
        ok = await _connectInner(
          gen,
          legOverride: route.protocol,
          baseLeg: route.isHybrid ? route.leg!.tile : null,
          coreOverride: settings,
          autoSession: true,
          onCandidateFail: (_, _) {},
          keepTunnelFor: keep,
        );
      } catch (_) {
        ok = false;
      } finally {
        _ahreAttemptKeep = null;
        if (!_stale(gen)) _connecting = false;
      }
      if (_stale(gen)) return true;
      if (ok) {
        _ahreRoute = route;
        sup.on(
          SupervisorEvent(SupervisorEventKind.recoveryOk, now(), route: route),
        );
        _emitResolved(route);
        return true;
      }
      // docs §16 (B9): a dial that failed while the network was disrupted
      // or unusable is inconclusive about the route.
      final inconclusive = _net.disruptions != netEpoch || !_net.usable;
      sup.observeNetwork(await _ahreNetworkKey());
      if (_disconnecting || !_intentLive(s.intent) || _ahreSup != sup) {
        return true;
      }
      acts = sup.on(
        SupervisorEvent(
          SupervisorEventKind.recoveryFailed,
          now(),
          inconclusive: inconclusive,
        ),
      );
    }
    _ahreEnd();
    _emitFail('tunnelDown', 'AHRE recovery exhausted');
    return true;
  }

  /// docs §16 (B1): the device network's key for the supervisor, or null
  /// when it cannot be identified (unknown transport / unreadable).
  Future<String?> _ahreNetworkKey() async {
    try {
      final ctx = await _iape.readContext();
      return ctx.transport == 'unknown' ? null : ctx.key;
    } catch (_) {
      return null;
    }
  }

  /// AHRE M6 — TUN level 1 (architecture §11): only a RETRY of the SAME
  /// route (same listener port, same tcpOnly / socksStrict — the shape does
  /// not change) may keep the live TUN, and only behind
  /// [AhreFlags.tunReuse]. A failover to another route, or the flag off,
  /// returns null: the unchanged reconnect stop road. The budget is the
  /// manual worst case of that route (listener + its readyBudget, §8 — no
  /// new number); native clamps and enforces it with its own watchdog.
  ///
  /// Audit fix (M7 integration): TUN level 2 needs the live engine to
  /// SURVIVE until the next start — a retarget only happens when zeptun is
  /// still up and the start names another port. Before this, every failover
  /// stopped the tunnel first, so `zeptun_retarget` was unreachable from
  /// Dart. With [nativeRetarget] every dial of a non-Tor recovery (the
  /// retries before a failover too) keeps the TUN; native then reuses it
  /// (same target), retargets (other port), or — on any refusal — takes the
  /// unchanged hold-then-restart road, so fail-closed holds.
  @visibleForTesting
  static Duration? ahreKeepBudgetFor({
    required bool tunReuse,
    required bool tunnelMode,
    required bool sameRoute,
    required Duration routeWorstCase,
    bool nativeRetarget = false,
    bool torInvolved = true,
  }) {
    if (!tunnelMode) return null;
    final level1 = tunReuse && sameRoute;
    // Level 2 preserves the TUN across any non-Tor dial of the recovery —
    // the retries before a failover too, or the failover would find the
    // engine already stopped under a hold (review closure).
    final level2 = nativeRetarget && !torInvolved;
    if (!level1 && !level2) return null;
    return routeWorstCase;
  }

  /// AHRE M7 — TUN level 2 (architecture §11): a start asks native for a
  /// live zeptun retarget only behind [AhreFlags.nativeRetarget] (default
  /// OFF, stays OFF) and never for Tor (the effective mode or its overlay).
  /// Native also refuses to retarget an engine whose own start did not ask
  /// (a Tor start, the flag off), so Tor is excluded on both sides. With the
  /// flag off the startVpn arguments are byte-identical to before (the key
  /// is absent).
  @visibleForTesting
  static bool ahreNativeRetargetFor({
    required bool nativeRetarget,
    required ProtocolId mode,
    ProtocolId? overlay,
  }) =>
      nativeRetarget && !mode.isTor && !(overlay?.isTor ?? false);

  Duration? _ahreKeepBudget(
    SupervisorAction d,
    RouteCandidate route,
    EngineConfigSource config,
  ) =>
      ahreKeepBudgetFor(
        tunReuse: AhreFlags.tunReuse,
        tunnelMode: config.connectionMode == ConnectionMode.tunnel,
        sameRoute: d.kind == SupervisorActionKind.retrySame &&
            _ahreRoute != null &&
            route.key == _ahreRoute!.key,
        nativeRetarget: AhreFlags.nativeRetarget,
        torInvolved: route.protocol.isTor ||
            (_ahreRoute?.protocol.isTor ?? true) ||
            config.selectedProtocol.isTor,
        routeWorstCase: _listenerBudget +
            readyBudget(
              route.protocol,
              core: config.coreSettings,
              scanSpeed: config.scanSpeed,
            ),
      );

  /// The last «this session runs …» event, re-sent after a transient
  /// recovery (audit D5). Cleared by every new connect.
  EngineSmartResolved? _lastResolved;

  void _emitResolved(RouteCandidate r) {
    final e = EngineSmartResolved(
      r.protocol,
      leg: r.isHybrid ? r.leg!.tile : null,
    );
    _lastResolved = e;
    _controller.add(e);
    _writeDescriptor();
  }

  /// The per-family base choice (Manual leg / Auto) the AHRE gate reads.
  /// Auto is honored only where the orchestrator is compiled in; anywhere
  /// else the manual leg runs (the UI shows no Auto there either).
  @visibleForTesting
  static Map<RouteFamily, BaseChoice> baseChoicesOf(CoreSettings c) {
    BaseChoice of(LegMode mode, AetherLegProtocol leg) {
      final l = WarpLeg.ofTile(AetherArguments.legProtocolId(leg))!;
      return mode == LegMode.auto && AhreFlags.orchestrator
          ? BaseChoice.auto(leg: l)
          : BaseChoice.manual(l);
    }

    return {
      RouteFamily.tor: of(c.torLegMode, c.torLegProtocol),
      RouteFamily.psiphon: of(c.psiphonLegMode, c.psiphonLegProtocol),
      RouteFamily.lantern: of(c.lanternLegMode, c.lanternLegProtocol),
    };
  }

  static bool _baseAutoFor(EngineConfigSource c, ProtocolId tile) {
    final f = RouteTiles.legFamilyOf(tile);
    return f != null && baseChoicesOf(c.coreSettings)[f]!.auto;
  }

  AutoScope _scopeOf(EngineConfigSource c) =>
      c is _SessionConfig && !c.hasAhreSettings
      ? ahreScope
      : c is AhreSettingsSource
      ? (c as AhreSettingsSource).ahreAutoScope
      : ahreScope;

  /// AHRE M3 — a family AUTO walk through the orchestrator. Each attempt
  /// is the existing [_connectInner] (generation/cancel, Protection Hold,
  /// Kill Switch, the end-to-end probe as the only path to Connected);
  /// the orchestrator only decides which admitted route runs next, under
  /// one hard deadline, and learns per stage.
  Future<void> _ahreConnect(int gen, EngineConfigSource config) async {
    final h2 = config.coreSettings.h2Transport;
    final bases = baseChoicesOf(config.coreSettings);
    final tileFamily = RouteTiles.legFamilyOf(config.selectedProtocol);
    final anchor = AhreCoordinator.anchorOf(
      config.selectedProtocol,
      h2: h2,
      leg: tileFamily == null ? null : bases[tileFamily]!.leg,
    )!;
    final ahre = AhreCoordinator.instance;
    await ahre.load(v1: _iape.store);
    final ctx = await _iape.readContext();
    if (_stale(gen)) return;
    // The Policy Gate keeps the power state it always had here (no
    // battery-saver exclusion is wired); only the M8 preflight reads the
    // real one, and only while its flag is on (unreadable = no preflight).
    const power = PowerState();
    var walkPower = power;
    if (AhreFlags.preflight) {
      final p = await _iape.readPower();
      if (_stale(gen)) return;
      walkPower = p == null
          ? const PowerState.unknown()
          : PowerState(batterySaver: p.saver, charging: p.charging);
    }
    final intent = ahre.intent(
      anchor: anchor,
      scope: _scopeOf(config),
      h2: h2,
      allowTransportSwitch: config is! AhreSettingsSource ||
          (config as AhreSettingsSource).ahreAllowTransportSwitch,
      power: power,
      metered: ctx.metered,
      bases: bases,
    );
    var attemptNo = 0;
    var lastMsg = '';
    final res = await ahre.walk(
      intent: intent,
      context: ctx,
      power: walkPower,
      // Shadow Mode v2 — weak, gated evidence for this walk only.
      shadow: ShadowHub.instance.autoEvidence(ctx.key),
      cancelled: () => _stale(gen),
      // M8: a preflight sends nothing while the device has no usable network.
      networkUsable: () => _net.usable && !_net.flapping,
      // Audit D3: each attempt gets its OWN manual worst case (Tor's
      // bootstrap budget is minutes), bounded by the one walk deadline.
      windowFor: (r) =>
          _listenerBudget +
          readyBudget(
            r.protocol,
            core: config.coreSettings,
            scanSpeed: config.scanSpeed,
          ),
      // Architecture §8: the hard deadline is the manual worst case of the
      // anchor today (listener budget + its readyBudget) — no new number.
      manualDeadline: _listenerBudget +
          readyBudget(
            anchor.protocol,
            core: config.coreSettings,
            scanSpeed: config.scanSpeed,
          ),
      // Same rule as the IAPE walk: no usable network / a captive portal is
      // not a route failure. The wait is bounded by the base 120 s budget
      // AND by what is left of the walk's one absolute deadline.
      awaitNetwork: (left) async {
        if (_net.usable && !_net.flapping) return NetGate.usable;
        final w = await _net.waitUsable(
          budget: left < _networkWaitBudget ? left : _networkWaitBudget,
          cancelled: () => _stale(gen),
        );
        if (w == NetWaitOutcome.cancelled || _stale(gen)) {
          return NetGate.cancelled;
        }
        return w == NetWaitOutcome.timedOut
            ? NetGate.unavailable
            : NetGate.usable;
      },
      run: (r, window) async {
        if (attemptNo > 0) await _waitForPortFree(gen, _activePort);
        if (_stale(gen)) {
          return const AttemptOutcome(ok: false, cancelled: true);
        }
        attemptNo++;
        _controller.add(
          EngineSmartAttempt(r.protocol, attemptNo, RoutePolicy.maxAttempts),
        );
        final wantH2 = switch (r.transport) {
          WarpTransport.h2 => true,
          WarpTransport.h3 => false,
          _ => null,
        };
        final settings = wantH2 == null || wantH2 == h2
            ? null
            : (CoreSettings.fromJson(
                (jsonDecode(jsonEncode(config.coreSettings.toJson())) as Map)
                    .cast<String, dynamic>(),
              )..h2Transport = wantH2);
        String? code;
        _lastFailCode = null;
        final netEpoch = _net.disruptions;
        final ok = await _connectInner(
          gen,
          legOverride: r.protocol,
          baseLeg: r.isHybrid ? r.leg!.tile : null,
          coreOverride: settings,
          attemptWindow: window,
          autoSession: true,
          onCandidateFail: (c, m) {
            code = c;
            lastMsg = m;
          },
        );
        return AttemptOutcome(
          ok: ok,
          // _connectInner returns true only after its end-to-end probe.
          dataPathProven: ok,
          // A permission denial bypasses onCandidateFail (it emits itself).
          failCode: code ?? _lastFailCode,
          networkChanged: _net.disruptions != netEpoch,
          cancelled: _stale(gen),
        );
      },
    );
    if (_stale(gen)) return;
    switch (res.end) {
      case WalkEnd.connected:
        _ahreRoute = res.connected;
        final supNet = ctx.key;
        _ahreSup = SessionSupervisor(
          // docs §15: Shadow-informed, bounded failover ranking (kill
          // switch AETHONE_AHRE_FAILOVER_INTEL). Evidence is read fresh at
          // decision time and only for the network this session started on
          // (the hub returns null for any other; the supervisor stops
          // asking after a network change inside the session).
          intel: FailoverIntelFlags.enabled,
          hardening: FailoverIntelFlags.hardening,
          evidence: () => ShadowHub.instance.autoEvidence(supNet),
          pinnedKey: intent.preferAnchor ? anchor.key : null,
          // Failover targets: exactly what the Policy Gate admitted for
          // this intent (never anything else) — the SAME structure lock and
          // base choice as the walk, so recovery can never turn a combined
          // mode into another structure. Audit D13: in the scorer's
          // evidence order (breaker-open routes last), not catalog order.
          failoverRoutes: ahre.scorer
              .order(
                ahre.intelligence.profile(ctx, power).scoreContext,
                RoutePolicy.evaluate(ahre.catalog, intent).allowed,
                ahre.now(),
                anchor: intent.preferAnchor ? anchor : null,
              )
              .map((s) => s.route)
              .toList(),
        )
          ..observeNetwork(ctx.transport == 'unknown' ? null : ctx.key)
          ..on(
            SupervisorEvent(
              SupervisorEventKind.connected,
              _ahreHardened ? _ahreClock.now() : ahre.now(),
              route: res.connected,
            ),
          );
        _emitResolved(res.connected!);
      case WalkEnd.cancelled:
        return;
      case WalkEnd.terminal:
        if (res.lastCode == 'vpnPermissionDenied') return; // already emitted
        _emitFail(res.lastCode!, lastMsg);
      case WalkEnd.networkUnavailable:
        _emitFail(
          _net.unusableReason ?? 'networkUnavailable',
          'no usable network',
        );
      case WalkEnd.exhausted:
      case WalkEnd.deadline:
      case WalkEnd.policyBlocked:
        _emitFail(
          'smartExhausted',
          'AHRE ${res.end.name} after ${res.attempts.length} attempt(s); '
          'last: ${res.lastCode}',
        );
    }
  }

  /// A MANUAL connect, recorded: the engine learns from the user's own
  /// picks exactly like from Auto (docs/iape.md §3). A permission/bridge
  /// failure or a cancel teaches nothing about the protocol.
  Future<void> _connectManualRecorded(int gen) async {
    final config = _config;
    final ctxFuture = _iape.readContext();
    var probeMs = 0;
    _lastFailCode = null;
    final watch = Stopwatch()..start();
    final ok = await _connectInner(gen, onProbePing: (p) => probeMs = p);
    watch.stop();
    if (_stale(gen) || config == null) return;
    const notTheProtocol = {
      'vpnPermissionDenied',
      'notBound',
      'platformBridgeMissing',
      'engineNotWired',
    };
    if (!ok && (_lastFailCode == null || notTheProtocol.contains(_lastFailCode))) {
      return;
    }
    final cand = IapeCandidates.ofTile(
      config.selectedProtocol,
      h2: config.coreSettings.h2Transport,
    );
    if (cand == null) return;
    final ctx = await ctxFuture;
    _iape.engine.recordAttempt(
      ctx,
      cand,
      ok: ok,
      connectMs: ok ? watch.elapsedMilliseconds : null,
      probeMs: ok && probeMs > 0 ? probeMs : null,
    );
    _iape.touch();
  }

  /// A session reached Connected: start learning from it.
  void _iapeBeginSession(
    IapeCandidate? cand, {
    required bool auto,
    int? probePingMs,
  }) {
    if (cand == null) return;
    final s = _IapeSession(
      cand,
      _iape.lastContext,
      auto: auto,
      tunnel: _activeMode == ConnectionMode.tunnel,
      intent: _intent,
      diag: _liveDiag,
    );
    if (probePingMs != null && probePingMs > 0) s.onPing(probePingMs);
    _iapeSession = s;
    if (!auto) {
      _iape
        ..livePick = null
        ..liveReason = null;
    }
    // CPU baseline (one channel call per session — never per tick).
    if (cand.key != 'lantern') {
      unawaited(_iape.processCpuMs().then((v) => s.cpuStartMs = v));
    }
  }

  /// The session ended (user disconnect, a new connect, or a drop that the
  /// failover replaced): record what was really observed. One write.
  Future<void> _iapeEndSession({
    required bool unexpected,
    bool revoked = false,
  }) async {
    final s = _iapeSession;
    if (s == null) return;
    _iapeSession = null;
    final up = s.uptime;
    // Phase 1.2 × IAPE finalization (decision 3) — a session that ended by
    // a VPN revocation (whatever road ends it: the revoke teardown, or a
    // failover / connect racing it after the intent was marked) teaches
    // NOTHING: no length, drops, ping, throughput, CPU or recovery sample
    // reaches the learning store. What it measured is kept in the
    // diagnostics only.
    if (revoked || (s.intent?.revoked ?? false)) {
      _iape.diagnostics.revokedSession(
        IapeRevokedSession(
          candidate: s.cand.key,
          connectedMs: up.inMilliseconds,
          drops: s.drops,
          avgPingMs: s.avgPing,
          peakDownKbps: s.tunnel ? s.peakDownKbps : null,
          peakUpKbps: s.tunnel ? s.peakUpKbps : null,
          recoveryMs: s.recoveryMs,
          tunnel: s.tunnel,
        ),
        record: s.diag,
        auto: s.auto,
        networkClass: '${s.ctx.transport}/${s.ctx.ipFamily}',
        reason: _tunnelDownReason ?? 'revoked',
      );
      return;
    }
    double? cpuPerMin;
    final start = s.cpuStartMs;
    if (start != null && up >= const Duration(minutes: 2)) {
      final end = await _iape.processCpuMs();
      if (end != null && end >= start) {
        cpuPerMin = (end - start) / (up.inMilliseconds / 60000);
      }
    }
    _iape.engine.recordSession(
      s.ctx,
      s.cand,
      connected: up,
      drops: s.drops,
      avgPingMs: s.avgPing,
      peakDownKbps: s.tunnel ? s.peakDownKbps : null,
      peakUpKbps: s.tunnel ? s.peakUpKbps : null,
      cpuMsPerMin: cpuPerMin,
      recoveryMs: s.recoveryMs,
    );
    await _iape.flushNow();
  }

  /// The ticker declared the session unhealthy: the store shows
  /// «reconnecting» at once (unchanged), and IAPE watches for a transient
  /// recovery before any failover.
  void _onHealthFailed() {
    _emit(const EngineHealthProbeFailed());
    final s = _iapeSession;
    if (s == null || s.recovering) return;
    s
      ..drops += 1
      ..recovering = true
      ..dropAt = DateTime.now();
    unawaited(_iapeRecover(s));
  }

  /// Transient grace: up to two cheap probes inside [_recoveryGrace]. A
  /// probe that passes puts the session back (connecting → connected:
  /// the session clock keeps its start, the UI never claims a fake
  /// success — the probe really passed). Otherwise the failover policy.
  Future<void> _iapeRecover(_IapeSession s) async {
    bool gone() => _disconnecting || _connecting || !identical(_iapeSession, s);
    // Security Phase 1 (E): no physical network / a captive portal is not
    // a protocol failure — wait (bounded, cancellable) for a usable network
    // before probing, instead of failing over to candidates that are fine.
    if (!_net.usable || _net.flapping) {
      _debugLog('IAPE: network not usable (present=${_net.present} '
          'captive=${_net.captive} flapping=${_net.flapping}) — waiting');
      final w = await _net.waitUsable(
        budget: _networkWaitBudget,
        cancelled: gone,
      );
      if (w == NetWaitOutcome.cancelled || gone()) return;
    }
    final deadline = DateTime.now().add(_recoveryGrace);
    for (final wait in const [Duration(seconds: 4), Duration(seconds: 10)]) {
      // A usable network change (switch, portal signed in) probes at once.
      await _net.waitForChange(wait);
      if (_disconnecting || _connecting || !identical(_iapeSession, s)) return;
      if (!DateTime.now().isBefore(deadline)) break;
      try {
        final r = await TunnelProbe().trace(
          port: _activePort,
          timeout: const Duration(seconds: 6),
        );
        if (_disconnecting || _connecting || !identical(_iapeSession, s)) return;
        if (r.pingMs >= 0) {
          s
            ..recovering = false
            ..recoveryMs = DateTime.now().difference(s.dropAt!).inMilliseconds
            ..onPing(r.pingMs);
          _probeStrikes = 0;
          _degradedTicks = 0;
          _debugLog('IAPE: ${s.cand.key} recovered on its own '
              'in ${s.recoveryMs} ms (transient)');
          _emitState(VpnState.connecting);
          _emitState(VpnState.connected);
          // Audit D5: connecting→connected cleared the store's resolved
          // route; the session still runs it — say so again.
          final resolved = _lastResolved;
          if (resolved != null) _controller.add(resolved);
          // 2026-12-22 — the same edge cleared the store's details; the
          // session is the same one, so its details are re-sent quietly
          // (no «show on connect» sheet) with the fresh ping.
          _reemitConnectionDetails(pingMs: r.pingMs);
          return;
        }
      } catch (_) {
        // still down — keep watching until the grace ends
      }
    }
    if (_disconnecting || _connecting || !identical(_iapeSession, s)) return;
    await _iapeFailover(s, coreDied: false);
  }

  /// Runs the failover policy for a session that did not recover. Returns
  /// true when a recovery walk ran (it owns the outcome), false when the
  /// policy declined (the caller keeps its own honest end state).
  ///  * Auto: the engine decides retry-same / switch-next / give-up
  ///    (hysteresis, minimum stable time, a switch budget per window);
  ///  * Manual: the user's protocol is NEVER changed or restarted behind
  ///    their back — the drop is recorded, the state stays honest.
  /// Every user setting (exit country, Family Shield, DNS, routing) is the
  /// same [EngineConfigSource] the first walk used.
  Future<bool> _iapeFailover(_IapeSession s, {required bool coreDied}) async {
    final config = _config;
    if (config == null) return false;
    // A MANUAL pick is never changed or silently restarted: the user's
    // session keeps its honest end state (reconnecting / failed) and the
    // drop is only LEARNED. Auto gets the engine's policy.
    // Security Phase 1.2 × IAPE — a failover is an AUTOMATIC step of the
    // session's intent: once Android revoked the VPN (or the user started
    // something else) it must not run — its walk would call prepare() and
    // take the VPN back from the app the user chose.
    if (!_intentLive(s.intent)) return false;
    // AHRE M5 — a session an AHRE walk produced is supervised by AHRE's
    // own state machine (behind AhreFlags.supervisor); without that flag
    // it is treated like a manual pick: never changed behind the user.
    if (_ahreRoute != null) {
      if (!AhreFlags.supervisor) {
        await _iapeEndSession(unexpected: true);
        return false;
      }
      return _ahreSupervise(s, config);
    }
    final action = s.auto
        ? _iape.engine.onDegraded(s.ctx, s.cand,
            uptime: s.uptime,
            // Shadow v2: a fresh network-wide verdict → retry, not switch.
            external: ShadowHub.instance.autoEvidence(s.ctx.key))
        : FailoverAction.giveUp;
    _debugLog('IAPE failover: ${s.cand.key} → ${action.name} '
        '(auto=${s.auto}, up ${s.uptime.inSeconds}s, coreDied=$coreDied)');
    if (action == FailoverAction.giveUp) {
      await _iapeEndSession(unexpected: true);
      return false;
    }
    await _iapeEndSession(unexpected: true);
    if (!_intentLive(s.intent)) return false; // revoked while recording
    final gen = ++_walkGeneration;
    _connecting = true;
    _probeStrikes = 0;
    _emitState(VpnState.connecting);
    try {
      // Audit D4 — an Auto session's failover is Auto's own walk; it never
      // reads the live tile (the session's choices are frozen in [_config]).
      if (s.auto) {
        await _smartConnect(
          gen,
          config,
          demote: action == FailoverAction.switchNext ? s.cand.key : null,
          pinned: action == FailoverAction.retrySame ? s.cand : null,
        );
      } else {
        await _connectManualRecorded(gen);
      }
    } on AetherFfiException catch (e) {
      if (!_stale(gen)) _emitFail(e.code, e.message);
    } catch (e) {
      if (!_stale(gen)) _emitFail('engineException', e.toString());
    } finally {
      if (!_stale(gen)) _connecting = false;
    }
    return true;
  }

  /// Runs ONE connect attempt. v4.32: returns whether the walk REACHED
  /// Connected (every other path is a failure or a silent stale return).
  /// [legOverride] pins the protocol tile (the SMART candidates);
  /// v4.34 adds:
  ///  * [coreOverride] — the SMART plan's per-variant core settings (the
  ///    masque HTTP/2 vs HTTP/3 tour); null = the user's own settings;
  ///  * [attemptWindow] — the SMART tour's SHORT per-candidate budget
  ///    (listener wait + end-to-end probe share it via a common deadline);
  ///    null = the full walk budgets;
  ///  * [smartMeasure] — the tour's measurement attempts: the walk returns
  ///    true right after the probe WITHOUT emitting Connected, starting
  ///    the ticker or resolving the exit country (the tour owns the
  ///    teardown; the user sees ONE Connected — the winner's);
  /// [onCandidateFail] reroutes the failure emissions to the SMART loop
  /// (which tries the next candidate instead of failing the session) —
  /// EXCEPT permission denials, which no candidate can cure. [onProbePing]
  /// hands the successful walk's probe latency to the scorecard.
  Future<bool> _connectInner(
    int gen, {
    ProtocolId? legOverride,
    ProtocolId? baseLeg,
    CoreSettings? coreOverride,
    Duration? attemptWindow,
    bool smartMeasure = false,
    void Function(String code, String message)? onCandidateFail,
    void Function(int pingMs)? onProbePing,
    bool autoSession = false,
    Duration? keepTunnelFor,
  }) async {
    final config = _config;
    if (config == null) {
      _emitFail('notBound', 'the adapter was never bound to a config source');
      return false;
    }

    /// The failure seam: the SMART loop swallows per-candidate failures
    /// (it owns the terminal exhaustion event); everything else emits.
    void fail(String code, String msg) {
      _lastFailCode = code;
      // v4.26 rule, made total (Security Phase 1.2 × IAPE): a superseded
      // walk — cancelled, or ended by a revoke whose teardown owns the
      // terminal state — reports nothing, even from a path that awaited a
      // cleanup between its last staleness check and here.
      if (_stale(gen)) return;
      if (onCandidateFail != null && code != 'vpnPermissionDenied') {
        onCandidateFail(code, msg);
      } else {
        _emitFail(code, msg);
      }
    }

    // Stale-state hygiene: never start a second core over a live one.
    // v4.21: this also WAITS for the previous session's listener port to
    // come free (bind-race guard) — a freed-but-still-aborting job used to
    // hold 127.0.0.1:1819 for a few scheduler turns and the fresh core
    // died instantly on "address already in use".
    final hadPreviousSession = _jobId != null;
    // Security Phase 1 (B): a tunnel walk replaces the session under a
    // protection hold (no gap); a PROXY walk ends the tunnel for good — a
    // hold would block the device while the user is in proxy mode.
    await _hardCleanup(
      stopReason: config.connectionMode == ConnectionMode.tunnel
          ? 'reconnect'
          : 'user',
      // AHRE M6: only a same-route recovery passes this (tunReuse, OFF).
      keepTunnelFor: config.connectionMode == ConnectionMode.tunnel
          ? keepTunnelFor
          : null,
      source: keepTunnelFor != null ? 'ahre-recovery' : 'cleanup',
    );
    // v4.26 — THE LOST-CANCEL FIX: a cancel that lands while this walk is
    // parked in the cleanup above (or in the permission round-trip below)
    // has already bumped the generation; the walk dies HERE, before any
    // startVpn/coreStart — the old boolean flag was already reset by then
    // and the walk went on to establish a tunnel nobody owned.
    if (_stale(gen)) return false;

    // v4.21 — the v4.20 chain/leg split is REVERTED to the single-knob
    // selection (owner decree). The adapter still builds the core args in
    // leg+overlay form; the dedicated family-leg option the v4.21 decree
    // promised LANDED in v4.31 (see the leg line below).
    // Audit D1/D2 (connection-model redesign): the tile that RUNS is the
    // pinned one ([legOverride] — a SMART/IAPE candidate or an AHRE route)
    // or else the user's selection, and EVERY mode decision below (overlay,
    // Lantern two-process bring-up, leg, port, policy, args) derives from
    // that one value. Before, overlay and the Lantern hybrid were read from
    // the selection while the leg came from the override, so an AHRE route
    // never ran as itself (a family route from a WARP tile ran plain WARP;
    // every route under a combined tile ran that tile).
    final selection = legOverride ?? config.selectedProtocol;
    final overlay = selection.isTor || selection.isPsiphon ? selection : null;
    // v1.2 — the Lantern ⇄ WARP hybrids: two processes (the Aether core
    // and the Lantern sidecar) in a fixed order, see [_bringUpWarpForLantern]
    // and [_bringUpLanternCarrier].
    final lanternHybrid = selection.isLanternHybrid ? selection : null;
    // The WARP leg: a combined mode runs [baseLeg] when the caller pinned
    // one (AHRE base Auto / an AHRE combined route), else the family's own
    // manual pick (v4.31c tor/psiphon, v1.2 Lantern settings); a plain tile
    // is its own leg. protocolArgs still maps the UDP legs to MASQUE on the
    // TCP-only reverse modes.
    final leg = lanternHybrid != null
        ? (baseLeg ??
              AetherArguments.legProtocolId(
                config.coreSettings.lanternLegProtocol,
              ))
        : overlay == null
        ? selection
        : (baseLeg ??
              AetherArguments.legProtocolId(
                overlay.isTor
                    ? config.coreSettings.torLegProtocol
                    : config.coreSettings.psiphonLegProtocol,
              ));
    final modeId = lanternHybrid ?? AetherArguments.effectiveMode(leg, overlay);
    final mode = TransportModes.byId(modeId);
    final tunnel = config.connectionMode == ConnectionMode.tunnel;
    final lantern = leg == ProtocolId.lantern;
    _activeMode = config.connectionMode;
    _proxyOverheadBase = null;
    _lanternHybridSession = lanternHybrid;
    _activePort = mode.socksEndpoint.port + portOffset;
    _activeModeId = modeId;
    _activeLegId = (overlay != null || lanternHybrid != null) ? leg : null;
    _activeH2 = (coreOverride ?? config.coreSettings).h2Transport;

    // v4.36 — the `-only` family modes (tor-only / psiphon-only) dial the
    // internet DIRECTLY, and zeptun's Windows routing cannot exempt the
    // app's own sockets from the TUN default route (Android exempts the app
    // uid, Linux the exclude_uid rule) — v4.36..r30 refused them up-front
    // (platformLimit). r31 — the exemption exists now: the runner's BYPASS
    // RELAY (desktop_shared/windows_net.cpp) is a loopback SOCKS5 server
    // whose sockets are pinned to the physical uplink (IP_UNICAST_IF), and
    // the core dials through it as its upstream proxy (arti's channel
    // proxy / psiphon's UpstreamProxyURL) — loopback never enters the TUN.
    // r32 (Tor round) — the reverse family joins the relay; `_windowsRouting`
    // is Platform.isWindows outside tests (the same seam the routing area
    // uses), so the walk tests can prove the relay reaches the core args.
    final bypassRelay = AetherArguments.needsWindowsBypassRelay(
      windows: _windowsRouting,
      tunnel: tunnel,
      overlay: overlay,
    );
    // «Tor over WARP» on Windows: aether = WARP leg only, tor.exe on top
    // (Se7en-Pro pattern; see tor_exe.dart). 1820 stays the session port
    // (_activePort above), now served by tor.exe — the system proxy, zeptun
    // and the hybrid policy are handed exactly the ports they had before.
    final externalTor = AetherArguments.usesExternalTor(
      windows: _windowsRouting,
      overlay: overlay,
    );

    // Lantern ships as the Android sidecar (liblantern.so in jniLibs) and,
    // since round 32, as lantern.exe beside aethone.exe on Windows (the
    // runner's lanternStart/Stop/Status/Control). Linux has no Lantern
    // build yet — fail honestly there.
    if (lantern && !LanternPlatform.supported) {
      fail(
        'platformLimit',
        'Lantern is built for Android and Windows only in this version',
      );
      return false;
    }
    // v1.2 — the Lantern hybrids: Android only (LanternPlatform
    // .hybridSupported). Refused BEFORE any engine work — never a fake mode.
    if (lanternHybrid != null && !LanternPlatform.hybridSupported) {
      fail(
        'platformLimit',
        'the Lantern combined modes are built for Android only in this '
        'version',
      );
      return false;
    }

    // v4.21 — bind-race guard: after a previous session, wait until its
    // SOCKS port actually refuses connections before the new coreStart
    // (the old job's abort is asynchronous on the Rust runtime).
    if (hadPreviousSession) {
      await _waitForPortFree(gen, _activePort);
      if (_stale(gen)) return false;
      // v1.2 — a Lantern hybrid binds BOTH listeners: the other one must be
      // free too (a stale sidecar or job still holding it would serve the
      // new chain from the old session).
      if (lanternHybrid != null) {
        final other = _lanternHybridOtherPort(lanternHybrid);
        await _waitForPortFree(gen, other);
        if (_stale(gen)) return false;
      }
    }

    // --- 1. VPN permission (tunnel mode only) — asked BEFORE any core work
    // so a denial wastes no registration. The store is in `starting`.
    if (tunnel && !await _ensureVpnPermission(gen)) {
      if (_stale(gen)) return false; // cancelled mid-dialog — cancel owns the end
      if (!_disconnecting) {
        fail('vpnPermissionDenied', 'the VPN permission was not granted');
      } else {
        _emitState(VpnState.disconnected);
      }
      return false;
    }
    if (_stale(gen)) return false;

    // v4.34 — the SMART tour's SHORT window: the clock starts AFTER the
    // permission round-trip (a user dialog is not the candidate's fault)
    // and bounds the tunnel-up + listener wait + end-to-end probe alike.
    final DateTime? windowEnd = attemptWindow == null
        ? null
        : DateTime.now().add(attemptWindow);

    // --- 1a. Family Shield 2.1 — arm (or disarm) the loopback gate ONCE for
    // this session, BEFORE the VpnService starts. zeptun's SOCKS5 client
    // reads its RFC 1929 credentials (LoopbackSession.current) when startVpn
    // builds its TOML, and the cores (Psiphon's LocalProxyPassword, the
    // Lantern sidecar's --socks-auth-file) read the secret FILE when they
    // start. Arming after startVpn (the old order: 1b, then the arm in 2L /
    // the core section) rotated the secret UNDER a running zeptun: it kept
    // presenting the PREVIOUS session's secret (or none on the first
    // connect), Psiphon and Lantern answered every flow's auth with failure
    // and no traffic passed, while Aether/Tor listeners — which admit zeptun
    // as their own process whatever it presents — kept working. Device log
    // 0ee47b644975: «zeptun up … loopback-gate=armed» always preceded
    // «AethoneGate: loopback gate armed (session secret rotated)».
    final gateFile = await _armLoopbackGate(tunnel);
    if (_stale(gen)) return false;

    // --- 1b. v4.20 (tunnel mode): the VpnService comes up FIRST, before the
    // core work. A foreground-service start is only legal while the app is
    // visible — the old order (core → up-to-120 s listener wait → startVpn)
    // raced the user backgrounding/locking the screen mid-walk and died
    // with ForegroundServiceStartNotAllowedException (owner: «اپ هنوز هم در
    // حالت تونل مشکل داره و وصل نمیشه»). zeptun tolerates a not-yet-serving
    // SOCKS target exactly like the core tolerates early clients (the
    // greeting is held), so bringing the TUN up early is safe — it is the
    // standard "connecting…" state every VPN app shows.
    if (tunnel) {
      // v4.26 — the walk holds its completer in a LOCAL: a concurrent
      // disconnect completes/nulls the FIELD, and the old `_tunnelUp!`
      // re-read crashed the walk with a null-check TypeError that raced
      // the cancel's terminal state.
      final tunnelUp = Completer<bool>();
      _tunnelUp = tunnelUp;
      _tunnelDownReason = null;
      _tunnelAlive = false;
      // v4.21 — events from older sessions are dropped. Core Lifecycle
      // Phase 1: the stamp is also the native ownership key of every stop
      // of this session, and it stays above the process-wide floor.
      _tunnelSession =
          (_tunnelSession > _nativeSessionFloor
              ? _tunnelSession
              : _nativeSessionFloor) +
          1;
      _tornDownTunnelSession = null; // v4.26 — this session is live
      // r32 (item 13) — Windows: the routing area reaches the native side
      // (TUN excludes for the [direct] ranges, PAC/bypass for its names).
      final directRoutes = _windowsRouting
          ? await composeDirectRoutes(config)
          : null;
      if (_stale(gen)) return false;
      // Windows Kill Switch stage 2 — the child cores this session runs
      // (the guard permits exactly their images); null off Windows, so the
      // Android startVpn arguments stay byte-identical.
      final List<String>? guardCores;
      if (_windowsRouting) {
        // The same core layer [AetherArguments.build] receives below.
        final guardCore = lanternHybrid != null
            ? AetherArguments.lanternHybridCore(
                coreOverride ?? config.coreSettings, lanternHybrid)
            : (coreOverride ?? config.coreSettings);
        final via =
            AetherArguments.handshakeViaValue(guardCore, leg, overlay);
        guardCores = AetherArguments.windowsGuardCores(
          overlay: overlay,
          externalTor: externalTor,
          lantern: lantern,
          lanternHybrid: lanternHybrid,
          psiphonHandshake:
              via != null && RegExp(r'^[A-Z]{2}$').hasMatch(via),
        );
      } else {
        guardCores = null;
      }
      try {
        await _channel.invokeMethod<void>('startVpn', {
          'directRoutes': ?directRoutes,
          'guardCores': ?guardCores,
          'port': _activePort,
          'session': _tunnelSession,
          // Security Phase 1.2 × IAPE — the intent this start belongs to:
          // native refuses (no prepare, no establish) when Android revoked
          // the VPN after it, even if that revoke has not reached Dart yet.
          'intent': ?_intent?.token,
          // v4.31 — the mode's UDP capability: every tor/psiphon family
          // mode is TCP-only (the core's socks listener ACCEPTS the UDP
          // ASSOCIATE and then silently drops every non-DNS datagram), so
          // zeptun is configured with `udp = "disabled"` — it then
          // answers the device's UDP flows with ICMP port-unreachable
          // (apps fall back to TCP immediately) instead of blackholing
          // them (owner round 7: the psiphon tunnel «به مقدار دیتا رد و
          // بدل میشه و بعد دویاره دیتایی رد نمیشه» while the same port's
          // proxy worked).
          // Lantern — the user's UDP switch (settings › Lantern › Tunnel).
          'tcpOnly': mode.tcpOnly ||
              ((lantern || lanternHybrid == ProtocolId.lanternChain) &&
                  !config.coreSettings.lanternUdp),
          // v4.41 (round 17, item 4) — the per-app tunneling pick:
          // 'all' | 'allow' | 'disallow' + the selected packages. The
          // service applies them to the VpnService Builder (allow-list /
          // disallow-list); a mode change restarts the TUN exactly like a
          // port change (see AethoneVpnService).
          // v1.1.0 — hybrid per-tunnel routing: for a hybrid protocol the
          // policy (both real listeners + the user's rules for THIS
          // profile) rides the start; the patched zeptun asks the native
          // engine per flow. null for every single-tunnel protocol, which
          // keeps the unchanged single-upstream tunnel.
          if (HybridRouting.isHybrid(modeId))
            'hybridRouting': HybridRouting.policyJson(
              modeId,
              config.hybridRulesFor(modeId),
              portOffset: portOffset,
            ),
          // Traffic Analytics — the profile this tunnel's usage is booked
          // under (the effective mode's protocol id; a hybrid policy also
          // carries it). Routes of a single-tunnel mode = this id.
          'analyticsProfile': modeId.name,
          'appTunnelMode': config.appTunnelMode.name,
          'appTunnelApps':
              config.appTunnelApps.toList(growable: false),
          // v4.38 — the psiphon TUNNEL data-path root cause (owner round
          // 13 addendum: proxy works, tunnel shows Connected but exchanges
          // no data, in every version). The psiphon family's SOCKS target
          // (1821 relay → psiphon's local proxy, or 1819 handed to psiphon
          // in -only mode) is goptlib — psiphon/common/goptlib/socks.go
          // `socksFlushReadBuffer` treats ANY byte buffered after a SOCKS
          // message as a fatal error and closes the connection. zeptun's
          // desktop/mobile defaults pipeline the handshake (greeting+
          // request in one write; pooled connections always) and attach
          // optimistic data to the request — every TCP flow of the tunnel
          // died right there, while the walk's own probe speaks strictly
          // sequential SOCKS5 and passed. The fix: `pipeline = false` +
          // `optimistic_data = false` in the zeptun TOML for exactly the
          // modes whose listener terminates on goptlib (psiphonChain +
          // psiphonOnly). The tor family (1820/1819 served by aether's own
          // sequential socks.rs) and every plain WARP leg are untouched —
          // evidence: scripts/psiphon_socks_pipeline_check.py (byte-level
          // replay of both sides) + LINUX_RUNTIME_AND_TUNNEL_FIX_REPORT.md.
          // Lantern joins them when its compatible-handshake switch is on
          // (default): Telegram stalled on the TUN while its own
          // sequential SOCKS client on 1822 connected at once.
          // v1.2 — both Lantern hybrids reach 1822 on one of their routes
          // (zeptun shares one handshake setting across its route servers);
          // the sequential handshake is harmless toward Aether's 1819.
          // AHRE M7 — absent unless AhreFlags.nativeRetarget is on and
          // neither the mode nor its overlay is Tor.
          if (ahreNativeRetargetFor(
            nativeRetarget: AhreFlags.nativeRetarget,
            mode: modeId,
            overlay: overlay,
          ))
            'nativeRetarget': true,
          'socksStrict':
              overlay == ProtocolId.psiphonChain ||
              overlay == ProtocolId.psiphonOnly ||
              ((lantern || lanternHybrid != null) &&
                  config.coreSettings.lanternStrictSocks),
        });
      } on PlatformException catch (e) {
        if (!_stale(gen)) {
          await _hardCleanup();
          fail('vpnStartFailed', '${e.code}: ${e.message}');
        }
        return false;
      } on MissingPluginException {
        if (!_stale(gen)) {
          await _hardCleanup();
          fail(
            'platformBridgeMissing',
            'the aethone/engine platform channel is not available in this build',
          );
        }
        return false;
      }
      if (_stale(gen)) return false; // cancelled mid-start — straggler-safe (Kotlin gate)
      final up = await tunnelUp.future.timeout(_tunnelUpWaitBudget, onTimeout: () {
        return false;
      });
      _tunnelUp = null;
      _tunnelAlive = up;
      if (!up) {
        if (_stale(gen)) return false; // cancelled mid-tunnel (#3)
        await _hardCleanup();
        fail(
          'tunnelStartFailed',
          _tunnelDownReason ?? 'zeptun did not come up',
        );
        return false;
      }
      if (_stale(gen)) return false;
    }

    // --- 2L. LANTERN (feature/lantern-core): a standalone core, NOT an
    // Aether mode. The sidecar (jniLibs/liblantern.so, native/lanternbridge)
    // is spawned by the platform side with --autoconnect; its loopback
    // SOCKS listener on 1822 only comes up once Radiance has connected to
    // Lantern's public servers, so the shared listener wait + end-to-end
    // probe below gate Connected exactly like every Aether mode. The walk
    // FOLLOWS the sidecar: a sidecar that exits fails the walk with its own
    // exit status (see [_pollCoreOnce]).
    if (lantern) {
      if (_stale(gen)) return false;
      _emitState(VpnState.connecting);
      final paths = await _paths();
      if (_stale(gen)) return false;
      // the loopback gate was armed for this session in step 1a (before
      // startVpn): the sidecar reads the same secret file zeptun's
      // credentials came from — never rotate it here.
      final started = await _startLantern(
        paths.filesDir,
        socksAuthFile: gateFile,
      );
      if (_stale(gen)) {
        await _stopLantern();
        return false;
      }
      if (started != null) {
        await _hardCleanup();
        fail('lanternStartFailed', started);
        return false;
      }
      _iape.diagnostics.lantern(LanternPhase.sidecarStarted);
      if (!tunnel) {
        try {
          await _channel.invokeMethod<void>(
            'startCoreHold',
            {'port': _activePort},
          );
        } on PlatformException {
          // proxy still works while the app is foregrounded
        } on MissingPluginException {
          // no platform (tests)
        }
        if (_stale(gen)) return false;
        _emitProxyEndpoint(modeId, mode.tcpOnly);
      }
    } else {
      // --- 2. Aether in-process (embedded core, architecture B+).
      if (_stale(gen)) return false; // a cancel must never hear `connecting`
      _emitState(VpnState.connecting);

      // --- 2W. v1.2 «WARP over Lantern»: the Lantern sidecar comes up
      // FIRST and must carry real traffic (listener + an end-to-end probe
      // through 1822) before the Aether core is pointed at it. A Lantern
      // that fails here fails the walk — the core is never started, so
      // WARP can never fall back to dialling Cloudflare directly.
      if (lanternHybrid == ProtocolId.lanternReverse) {
        final carrier = await _bringUpLanternCarrier(
          gen,
          gateFile: gateFile,
          windowEnd: windowEnd,
        );
        if (_stale(gen)) return false;
        if (carrier != null) {
          await _hardCleanup();
          fail(carrier.$1, carrier.$2);
          return false;
        }
      }

      // v4.21 — PROCESS-ENVIRONMENT HYGIENE (the engineClosed fix). The
      // in-process core's CLI parser only ever SETS `AETHER_*` variables
      // (cli.rs), so without this cleanup session N+1 inherited session N's
      // mode — e.g. the core's own reverse-mode leftovers AETHER_UPSTREAM +
      // AETHER_MASQUE_HTTP2 pointing at a dead carrier — and died during
      // startup (owner: «بعد از خروج از اپ … دیگه اپ وصل نمیشه … ارورش هم
      // اینه: engineClosed»). Clear the whole inventory first; the fresh
      // argument list re-sets exactly what this mode needs.
      // SNI Scanner 2.1: own the process environment before touching it.
      // A running SNI probe is preempted (its FFI job cancelled) and the
      // walk waits for it to restore its plants; the wait is bounded
      // (AetherProcessGate.coreWaitBudget), so a connect never hangs here.
      final held = _envLease;
      if (held == null || !held.isCurrent) {
        _envLease = await AetherProcessGate.instance.acquireForCore();
      }
      if (_stale(gen)) {
        _releaseEnvLeaseIfIdle();
        return false;
      }
      clearAetherEnvironment();

      // v1.2 «WARP over Lantern» — every dial the core makes (the WARP API,
      // its DNS, the MASQUE carrier) goes through the sidecar's loopback
      // inbound, never around it (upstream.rs: a configured upstream has
      // no direct fallback). ENV only: the session secret never enters the
      // argument list; it leaves the environment again in [_hardCleanup].
      if (lanternHybrid == ProtocolId.lanternReverse) {
        setAetherEnvVar(
          'AETHER_UPSTREAM',
          AetherArguments.lanternUpstreamUrl(
            port: _lanternPort,
            credentials: TunnelProbe.sessionCredentials,
          ),
        );
      }

      // v4.22 — the tor family's log verbosity is ENV-ONLY in the pinned
      // core (AETHER_TOR_LOG, cli.rs L432): injected AFTER the inventory
      // cleanup above, exactly like the fresh arg list re-sets its selects.
      if (overlay != null &&
          overlay.isTor &&
          !externalTor &&
          config.coreSettings.torLog != TorLogLevel.info) {
        setAetherEnvVar('AETHER_TOR_LOG', config.coreSettings.torLog.name);
      }
      // v4.31 — the family TIMEOUTS are env-only too (cli.rs L423-428):
      //  * tor: the plain-direct budget (AETHER_TOR_DIRECT_SECS, default
      //    75) and the per-bridge budget (AETHER_TOR_BRIDGE_SECS, 360) —
      //    owner round 7's «تنظیمات بیشتر»;
      //  * psiphon: the ready budget (AETHER_PSIPHON_READY_SECS, 180) — the
      //    walk's own budget widens with it (see readyBudget) so the app
      //    never fails a psiphon the core itself is still given time to
      //    bring up.
      if (overlay != null && overlay.isTor && !externalTor) {
        if (config.coreSettings.torDirectSecs != 75) {
          setAetherEnvVar(
            'AETHER_TOR_DIRECT_SECS',
            '${config.coreSettings.torDirectSecs}',
          );
        }
        if (config.coreSettings.torBridgeSecs != 360) {
          setAetherEnvVar(
            'AETHER_TOR_BRIDGE_SECS',
            '${config.coreSettings.torBridgeSecs}',
          );
        }
        // Pro mode — the tor family's other env-only tunables.
        for (final e in config.coreSettings.pro.torEnv.entries) {
          setAetherEnvVar(e.key, e.value);
        }
      }
      if (overlay != null && overlay.isPsiphon) {
        if (config.coreSettings.psiphonReadySecs != 180) {
          setAetherEnvVar(
            'AETHER_PSIPHON_READY_SECS',
            '${config.coreSettings.psiphonReadySecs}',
          );
        }
      }
      // Pro mode — the env-only core tunables (only what differs from the
      // core's defaults; the cleanup above removed any earlier session's).
      for (final e in AetherArguments.proEnv(
        coreOverride ?? config.coreSettings,
      ).entries) {
        setAetherEnvVar(e.key, e.value);
      }

      final core = _core =
          _coreFactory == null ? AetherCore.open() : _coreFactory();
      final paths = await _paths();
      // Connection details — where THIS session's core output begins (the
      // capture's size now) and when, so the post-connect harvest reads
      // only this session's lines and lastconn files.
      await _markConnectionDetailsStart(gen, paths.filesDir);
      if (_stale(gen)) return false;
      // Family Shield 2.1 — the loopback gate was armed (or disarmed) for
      // this session in step 1a, before startVpn handed its credentials to
      // zeptun; [gateFile] is that answer. Never re-arm here: a rotation now
      // would leave zeptun on a stale secret.
      // v4.41 (owner round 17, item 3) — the routing-area profile reaches the
      // engine at last: the selected country's rules file is (re)written into
      // the engine dir and planted as AETHER_ROUTES_FILE; the pinned core's
      // RuleSet::from_env APPENDS its [direct]/[block] sections to the CLI
      // rule lists (the user's own expert fields keep flowing through
      // --route-block/--route-direct, untouched). A 'none' pick sets nothing
      // — the pre-v4.41 behavior. Best-effort by design: a missing/unreadable
      // profile must never kill a connect walk (the core only warns and runs
      // with the user's own lists).
      // Round 32 routing (Iran profile) — on a Windows TUNNEL the core gets
      // no [direct] rules (see [coreDialsDirect]); the native front dials
      // those targets over the physical uplink instead.
      final coreDirect = coreDialsDirect(
        isWindows: _windowsRouting,
        tunnel: tunnel,
      );
      if (hasCountryRouteProfile(config.routingRegion)) {
        try {
          final routesPath = await materializeCountryRoutes(
            filesDir: paths.filesDir,
            region: config.routingRegion!,
            withDirect: coreDirect,
          );
          if (routesPath != null) {
            setAetherEnvVar('AETHER_ROUTES_FILE', routesPath);
          }
        } catch (error) {
          debugPrint('country routes profile skipped: $error');
        }
      }
      // r31 — the Windows bypass relay for the `-only` families, r32 also
      // for the reverse family (see needsWindowsBypassRelay): started
      // BEFORE the synchronous coreStart block.
      int? relayPort;
      if (bypassRelay) {
        try {
          final reply = await _channel.invokeMethod<Map<Object?, Object?>>(
            'startBypassRelay',
          );
          relayPort = (reply?['port'] as num?)?.toInt();
        } on PlatformException catch (e) {
          fail(
            'platformLimit',
            'the direct leg for this family could not be exempted from the '
            'tunnel: ${e.message ?? e.code}',
          );
          return false;
        } on MissingPluginException {
          relayPort = null; // a test host — the core keeps its own dial
        }
        _bypassRelayActive = relayPort != null;
        if (_stale(gen)) return false;
      }
      // v4.34 — the SMART tour's variant settings (masque HTTP/2 vs HTTP/3)
      // replace the user's own for THIS attempt only.
      final effectiveCore = coreOverride ?? config.coreSettings;
      for (final line in AetherArguments.proPortNotices(effectiveCore, overlay)) {
        _debugLog(line);
      }
      // v4.26 — CRITICAL ordering: everything from here to coreStart below
      // is SYNCHRONOUS (no await), so a cancel can never land between this
      // staleness check and the job spawn — a walk that goes stale after the
      // check but before coreStart would start a core that no cleanup ever
      // cancels (the job id lands in the field only AFTER the spawn).
      if (_stale(gen)) return false;
      _jobId = core.coreStart(
        AetherArguments.build(
          protocol: leg,
          chain: overlay,
          countryCode: _resolveCountryPick(modeId, config),
          scanSpeed: config.scanSpeed,
          core: effectiveCore,
          filesDir: paths.filesDir,
          nativeLibraryDir: paths.nativeLibraryDir,
          lyrebirdPath: paths.lyrebirdPath,
          psiphonPath: paths.psiphonPath,
          loopbackGateFile: gateFile,
          routeDirectInCore: coreDirect,
          externalTor: externalTor,
          lanternHybrid: lanternHybrid,
        ).let(
          (args) => relayPort == null
              ? args
              : (AetherArguments.withoutUpstream(args)
                  ..addAll(AetherArguments.bypassRelayArgs(relayPort))),
        ),
      );
      // v4.26 — record the job id on the PROCESS side (Kotlin companion):
      // the Rust registry is process-scoped, so a RECREATED isolate can adopt
      // this id on resync and actually cancel the core on disconnect (the
      // orphaned-core bug: «باید اپ رو کلا بندی تا اتصال تونل قطع بشه»).
      await _recordCoreJob();
      if (_stale(gen)) return false;

      // --- 2b. v4.19 (#7): proxy mode has no VpnService to hold the process,
      // so swiping the app away used to kill the in-process core. A tiny
      // foreground service (CoreHoldService) pins the process for the session
      // and is torn down on disconnect. The tunnel mode already has
      // AethoneVpnService in the foreground.
      if (!tunnel) {
        try {
          await _channel.invokeMethod<void>(
            'startCoreHold',
            {'port': _activePort},
          );
        } on PlatformException {
          // Hold failed — proxy still works while the app is foregrounded;
          // the honest resync on the next start reports the truth.
        } on MissingPluginException {
          // no platform (tests) — nothing to hold
        }
        if (_stale(gen)) return false;
        _emitProxyEndpoint(modeId, mode.tcpOnly);
      }

      // --- 2T. Windows «Tor over WARP»: WARP leg ready on 1819 (listener +
      // SOCKS5 greeting + a real egress probe), THEN tor.exe over it until
      // «Bootstrapped 100%». The shared listener wait + end-to-end probe
      // below then gate Connected on 1820 exactly like every other mode.
      if (externalTor) {
        final torFailure = await _bringUpExternalTor(
          gen,
          leg: leg,
          config: config,
          filesDir: paths.filesDir,
          torPath: paths.torPath,
          windowEnd: windowEnd,
        );
        if (_stale(gen)) return false;
        if (torFailure != null) {
          await _hardCleanup();
          fail(torFailure.$1, torFailure.$2);
          return false;
        }
      }

      // --- 2L-W. v1.2 «Lantern over WARP»: WARP must be serving 1819 and
      // carry real traffic (listener + end-to-end probe) BEFORE the sidecar
      // starts with `--upstream-socks 127.0.0.1:1819`. The shared listener
      // wait + probe below then gate Connected on Lantern's 1822 while
      // following BOTH processes ([_pollCoreOnce]).
      if (lanternHybrid == ProtocolId.lanternChain) {
        final low = await _bringUpWarpForLantern(
          gen,
          leg: leg,
          config: config,
          filesDir: paths.filesDir,
          gateFile: gateFile,
          windowEnd: windowEnd,
        );
        if (_stale(gen)) return false;
        if (low != null) {
          await _hardCleanup();
          fail(low.$1, low.$2);
          return false;
        }
      }
    }

    // --- 3. Wait for the SOCKS listener of the SELECTED mode (no fallback,
    // no guessing — prompt §12-الحاقیه). v4.19 (#2): while waiting, the
    // walk FOLLOWS the core — a job that exits on its own fails the walk
    // immediately with the core's own error (the core is the authority,
    // owner: «اپ باید تابع هسته ایتر باشه و ناموفق بودن اتصال رو از هسته
    // ایتر بگیره و منتظر اتصال هسته ایتر باشه»), and a user cancel aborts
    // the wait right away (#3).
    final ready = await _waitForListenerFollowingCore(
      gen,
      _activePort,
      timeout:
          _remainingUntil(windowEnd) ??
          (lantern || lanternHybrid == ProtocolId.lanternChain
              ? _lanternListenerBudget
              : _listenerBudget),
    );
    // v4.26 — a stale walk (cancelled or superseded by a newer connect)
    // stays SILENT from here on: the cancel owns the terminal state, and a
    // newer walk owns every success/failure of the CURRENT engines. The
    // zombie used to keep polling, "succeed" against the NEXT session's
    // listener, emit a premature Connected, and on its own timeout run a
    // _hardCleanup that KILLED the next session's service and job.
    if (_stale(gen)) return false;
    if (!ready) {
      await _hardCleanup();
      if (_coreFailureDuringStart != null) {
        fail('coreExited', _coreFailureDuringStart!);
      } else {
        fail(
          'engineStartTimeout',
          'the core did not serve 127.0.0.1:$_activePort within '
          '$_listenerBudget'
          '${_probeLastErrorKind == null ? '' : ' — last attempt: $_probeLastErrorKind'}',
        );
      }
      return false;
    }
    _coreFailureDuringStart = null;
    // Phase 2 diagnostics: the core's listener is up (and the TUN, started
    // in step 1b, already carries it). Neither counts as success — only
    // the end-to-end probe below (Traffic Verified) does.
    _iape.diagnostics.mark(IapeMilestone.coreStarted);
    if (tunnel) _iape.diagnostics.mark(IapeMilestone.tunnelEstablished);
    if (lantern) {
      _iape.diagnostics
        ..lantern(LanternPhase.coreReady)
        ..lantern(tunnel ? LanternPhase.tunnelEstablished : LanternPhase.coreReady);
    }

    // --- 4. End-to-end probe with RETRIES — the ONLY path to Connected
    // (§6.6). v4.20: a single 20 s attempt failed every mode whose inner
    // protocol legitimately bootstraps slower than that (Psiphon up to 180 s,
    // Tor 75 s direct + up to 360 s over bridges) because aether binds the
    // listeners BEFORE the data path exists. The loop retries the probe
    // within the mode's own budget while still FOLLOWING the core — a core
    // that dies fails the walk immediately with its own error.
    final probe = await _probeUntilReadyFollowingCore(
      gen,
      _activePort,
      budget: _remainingUntil(windowEnd) ??
          readyBudget(modeId,
              core: config.coreSettings, scanSpeed: config.scanSpeed),
      deadline: windowEnd,
    );
    if (_stale(gen)) return false; // cancelled during the probe (#3)
    if (probe == null) {
      await _hardCleanup();
      if (_coreFailureDuringStart != null) {
        fail('coreExited', _coreFailureDuringStart!);
      } else {
        fail(
          'endToEndProbeFailed',
          'the ${mode.label} data path did not answer through '
          '127.0.0.1:$_activePort within '
          '${readyBudget(modeId, scanSpeed: config.scanSpeed).inSeconds} s '
          '(the chained protocol can legitimately take tens of seconds to '
          'bootstrap)'
          '${_probeLastErrorKind == null ? '' : ' — last attempt: $_probeLastErrorKind'}',
        );
      }
      return false;
    }
    // v4.20 — the probe only ever tests the LOCAL SOCKS listener; a tunnel
    // leg that died between 'up' and here must never be papered over with
    // a fake Connected.
    if (tunnel && !_tunnelAlive) {
      await _hardCleanup();
      fail(
        'tunnelDiedDuringWalk',
        _tunnelDownReason ?? 'the VPN service went down mid-connection',
      );
      return false;
    }

    // v4.37 — requirement D («فقط پس از عبور موفق ترافیک واقعی از مسیر
    // مورد انتظار، وضعیت Connected اعلام شود»): on the Linux desktop the
    // tunnel is helper-backed, and the helper can prove the DATA PATH
    // itself — it runs as uid 0, which the uid-exclusion rule does NOT
    // cover, so its probe genuinely traverses TUN → zeptun → SOCKS5 → the
    // aether core → the internet. A tunnel whose rules are wrong, whose
    // zeptun relay is dead or whose DNS delegation broke fails HERE,
    // honestly, instead of showing «Connected» over a black hole (the
    // owner's «با اینکه متصله ولی دیتا رد و بدل نمیکنه»).
    // The SMART tour's measurement walks are exempt (they tear down after
    // their probe; the WINNER's own full walk runs this gate — and the
    // candidate window must not absorb a data-path round trip).
    if (tunnel && !smartMeasure && _isLinuxDesktopEngine) {
      try {
        final verdict = await _channel
            .invokeMethod<Map<Object?, Object?>>('verifyTunnelPath')
            .timeout(const Duration(seconds: 45));
        final attempted = verdict?['attempted'] == true;
        final verified = verdict?['verified'] == true;
        final detail = (verdict?['detail'] as String?) ?? '';
        if (!attempted) {
          // The tunnel came up through the direct (root) path — the local
          // SOCKS probe remains the gate there (the app's own uid is
          // excluded from the TUN, an in-process probe could never pass).
          _debugLog('tunnel path verify skipped: $detail');
        } else if (!verified) {
          await _hardCleanup();
          fail(
            'tunnelDataPathFailed',
            'the tunnel was established but real traffic did not pass '
            'through it — $detail',
          );
          return false;
        } else {
          _debugLog('tunnel path verified through the TUN ($detail)');
        }
      } on MissingPluginException {
        // An older runner without the method — the walk degrades to the
        // local-probe gate (never silently: logged for the diagnostics).
        _debugLog('tunnel path verify unavailable on this runner');
      } catch (e) {
        _debugLog('tunnel path verify errored: $e');
      }
    }
    _emit(statsEvent(probe));
    _emitExitLocation(probe);

    // v4.34 — the SMART tour's measurement attempt stops HERE: the walk
    // proved the candidate connects inside its window and measured its
    // ping; the tour tears the session down and moves on. No Connected
    // emission, no ticker — the user sees ONE Connected (the winner's).
    if (onProbePing != null) {
      onProbePing(probe.pingMs);
    }
    if (smartMeasure) {
      return true;
    }
    // Windows parity — the System Proxy mode: only after the core proved
    // its data path does the OS proxy move, and it points at the routing
    // FRONT (never the raw core port), whose policy is this session's
    // hybrid routes + per-app pick + routing area. A refusal is an honest
    // failure — never a Connected that proxies nothing.
    if (!tunnel && config.coreSettings.systemProxy && _windowsRouting) {
      final err = await _enableWindowsSystemProxy(config, modeId);
      if (_stale(gen)) return false;
      if (err != null) {
        await _hardCleanup();
        fail('systemProxyFailed', err);
        return false;
      }
    }
    _emitState(VpnState.connected);
    // IAPE battery audit — the 1 s Lantern liveness poll exists for the
    // connect walk only (the listener wait follows it); once connected
    // the steady ticker's own 1L check (every tick) watches the sidecar.
    // It used to keep firing a platform-channel call EVERY SECOND for the
    // whole Lantern session.
    _lanternWatch?.cancel();
    _lanternWatch = null;
    _iapeBeginSession(
      IapeCandidates.ofTile(
        lanternHybrid ?? overlay ?? leg,
        h2: (coreOverride ?? config.coreSettings).h2Transport,
      ),
      auto: autoSession,
      probePingMs: probe.pingMs,
    );

    // v4.34 — the session-scoped retry counters start clean.
    _exitResolveTries = 0;
    _degradedTicks = 0;
    _exitPseudoPending = false;
    _exitResolved = false;

    // v4.31 — a pseudo-country exit (loc=T1 — the Tor network, no flag,
    // no name; owner round 7 «اسمش رو هم T1 نوشته بود»): resolve the REAL
    // country from the exit relay's own directory record (Onionoo, by the
    // exit IP, fetched through the live tunnel) once the session is up.
    // Unresolved stays honestly unknown — never a fake flag.
    if (probe.countryIsPseudo && probe.exitIp != null) {
      unawaited(_resolveExitCountry(gen, _activePort, probe.exitIp!));
    }

    // v4.28 — harvest the psiphon egress regions the core reported during
    // the walk (the network's own `AvailableEgressRegions` notice lands in
    // the captured core log). Fire-and-forget both times: the wheel gets
    // the fresh set whenever the read completes, walk or no walk.
    unawaited(_harvestPsiphonEgressRegions());

    // Connection details — the gateway, port and SNI this session really
    // uses (core log + lastconn), next to the exit the probe measured.
    unawaited(_harvestConnectionDetails(gen, probe));

    // Lantern — read the live server list (the location pickers' only
    // honest source) and apply the user's Lantern location pick.
    if (_lanternActive) unawaited(_lanternAfterConnect(gen));

    // --- 5. Steady state: stats + health (§6 health probe ⇒ reconnecting).
    _startTicker(gen);
    return true;
  }

  /// v4.19 (#2) — the core's last words when it died during the listener
  /// wait ("connection failure comes FROM the core").
  String? _coreFailureDuringStart;

  /// v4.37 — the classified last error of the end-to-end probe attempts
  /// (requirement 2.5: the raw `SocketException: Connection reset by peer,
  /// address = 127.0.0.1` the owner saw must become a DIAGNOSTIC line, not
  /// a swallowed mystery). Set by the probe loops, read by the walk's
  /// failure screens.
  String? _probeLastErrorKind;

  /// The classifier for [TunnelProbe] failures: keeps the OS wording but
  /// names WHAT it means for the walk — a reset on 127.0.0.1 is the core
  /// (or a previous session's listener) closing the socket mid-handshake.
  static String classifyProbeError(Object error) {
    if (error is SocketException) {
      final msg = error.osError?.message ?? error.message;
      if (msg.contains('Connection reset by peer')) {
        return 'the local connection to the core (127.0.0.1) was RESET '
            'mid-handshake — the core exited or closed its listener just as '
            'the probe arrived (the core’s own exit reason, when it has '
            'one, is quoted separately)';
      }
      if (msg.contains('Connection refused')) {
        return 'the core is not accepting connections on 127.0.0.1 yet '
            '(connection refused)';
      }
      return 'local socket error: $msg';
    }
    if (error is TimeoutException) {
      return 'the core accepted the connection but never answered the '
          'probe within the attempt timeout';
    }
    return error.toString();
  }

  /// The walk's diagnostics channel (flutter run console + release logs via
  /// the platform capture when the platform chooses to forward it).
  void _debugLog(String line) => debugPrint('aethone/engine: $line');

  /// v4.21 — the honest reason a done job ended: a NORMAL stop carries
  /// `result.state` ("closed"/"stopped"), a FAILED core carries
  /// `result.error` (ffi.rs `error_value` — the JSON object the old code
  /// misread as "state: null", swallowing the core's own words: owner
  /// device test «ارورش هم اینه: engineClosed / the core exited on its own
  /// (state: null)» — the REAL reason was in the very same reply).
  static String describeJobOutcome(Map<Object?, Object?> body) {
    final result = body['result'];
    if (result is Map) {
      final inner = result['state'];
      if (inner is String) {
        return inner == 'stopped'
            ? 'the core was stopped (state: $inner)'
            : 'the core exited on its own (state: $inner)';
      }
      final error = result['error'];
      if (error is String && error.isNotEmpty) {
        return 'the core failed: $error';
      }
    }
    return 'the core exited on its own (state: null)';
  }

  /// v4.21 — bind-race guard: waits until [port] no longer accepts SOCKS
  /// connections (the previous job's abort releasing its listener),
  /// bounded to [_portFreeBudget]. A refusal/error means the port is free.
  /// v4.26 — generation-aware: a superseded walk stops waiting.
  Future<void> _waitForPortFree(int gen, int port) async {
    final deadline = DateTime.now().add(_portFreeBudget);
    while (DateTime.now().isBefore(deadline)) {
      if (_stale(gen)) return;
      try {
        if (!await TunnelProbe.isListenerReady(port)) return;
      } catch (_) {
        return; // refused — already free
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  /// v4.21 — per-family location pick (owner device-test round 3:
  /// «اپ باید انتخاب لوکیشن سایفون و تور رو یادش بمونه» + «برای سایفون
  /// و تور به انتخاب خودکار هم باید بزاریم»):
  ///  * psiphon family → the psiphon pick ('auto' = the core's own
  ///    egress choice — no flag); psiphon-exit modes map to
  ///    --psiphon-region, psiphonReverse to --exit-loc (warp exit);
  ///  * tor family → the tor pick for torReverse (--exit-loc — the exit
  ///    IS a WARP colo); torOnly/torChain get NO pin — the pinned arti
  ///    has no exit-country control (CLI_REFERENCE: AETHER_TOR_COUNTRY is
  ///    the BridgeDB request country, not an exit pin). The pick stays a
  ///    remembered display anchor there;
  ///  * everything else → the plain wheel pick (null = no pin).
  String? _resolveCountryPick(ProtocolId modeId, EngineConfigSource config) {
    switch (modeId) {
      case ProtocolId.psiphonChain:
      case ProtocolId.psiphonOnly:
      case ProtocolId.psiphonReverse:
        return _nonAuto(config.psiphonLocation);
      case ProtocolId.torReverse:
        return _nonAuto(config.torLocation);
      case ProtocolId.torChain:
      case ProtocolId.torOnly:
        return null; // no core pin exists — never a fake flag
      // v1.2.1 — the Lantern hybrids never pin WARP's country. Under «WARP
      // over Lantern» WARP reaches Cloudflare THROUGH the Lantern server,
      // so its exit is that server's region (the Lantern location picks
      // it); the stale WARP wheel pick (e.g. IR) went out as `--exit-loc`
      // and the core dropped every validated tunnel («exit location DE
      // does not satisfy the requested policy» — owner device log,
      // 2026-12-16). Under «Lantern over WARP» the exit is Lantern.
      case ProtocolId.lanternChain:
      case ProtocolId.lanternReverse:
        return null;
      default:
        return config.selectedCountryCode;
    }
  }

  static String? _nonAuto(String pick) =>
      pick == LocationWheelPolicy.autoCode ? null : pick;

  /// v4.34 — the time left until the SMART window's deadline (null when
  /// no window is set, or a floor of 1 s so a nearly-spent window still
  /// gives the stage one honest poll instead of a zero-duration timeout).
  Duration? _remainingUntil(DateTime? deadline) {
    if (deadline == null) return null;
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) return const Duration(seconds: 1);
    return left;
  }

  /// v4.20 — one core-liveness poll. Returns the core's own error when the
  /// job has ended (done/failed/poll-threw), null while it runs. Shared by
  /// the listener wait and the probe-retry loop.
  String? _pollCoreOnce() {
    if (_lanternActive && _lanternFailure != null) return _lanternFailure;
    // Windows «Tor over WARP»: tor.exe is half of the session — its exit
    // after bootstrap fails the walk / session like a core exit.
    final torFailure = _torExe?.exitFailure;
    if (torFailure != null) return torFailure;
    return _pollAetherJobOnce();
  }

  /// The aether job's own liveness (the WARP leg under an external tor.exe
  /// is followed through this alone).
  String? _pollAetherJobOnce() {
    final jobId = _jobId;
    final core = _core;
    if (core == null || jobId == null) return null;
    try {
      final poll = core.jobPoll(jobId);
      if (poll.body['state'] == 'done') {
        return poll.error ?? describeJobOutcome(poll.body);
      }
      if (!poll.ok) {
        return poll.error;
      }
    } on AetherFfiException catch (e) {
      return e.message ?? e.code;
    }
    return null;
  }

  /// The listener wait of the v4.19 walk: polls the listener AND the core's
  /// job liveness. Returns true when the listener is up; when the core
  /// exits first, records its own error in [_coreFailureDuringStart] and
  /// returns false. Aborts on cancel (#3) — v4.26: via the generation, so
  /// the abort is permanent (the old flag reset let the walk resume).
  Future<bool> _waitForListenerFollowingCore(
    int gen,
    int port, {
    required Duration timeout,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (_stale(gen)) return false;
      if (await TunnelProbe.isListenerReady(port)) return !_stale(gen);
      // Core liveness — the core owns the truth about its own failure.
      final failure = _pollCoreOnce();
      if (failure != null) {
        _coreFailureDuringStart = failure;
        return false;
      }
      await Future<void>.delayed(_coreHealthInterval);
    }
    return false;
  }

  /// v4.31 — the shared probe→stats mapping: a GeoIP PSEUDO-country
  /// (loc=T1 — the Tor network; A1/A2/O1) is stripped to null instead of
  /// reaching the store, where it would show as the raw name «T1» with no
  /// flag (owner round 7). The real country for a tor exit is resolved
  /// afterwards from the exit relay's directory data (Onionoo by IP —
  /// [_resolveExitCountry]) and lands as [EngineExitCountryResolved].
  static EngineStatsUpdated statsEvent(
    TunnelProbeResult result, {
    int? downBytes,
    int? upBytes,
  }) => EngineStatsUpdated(
    pingMs: result.pingMs,
    downBytes: downBytes ?? 0,
    upBytes: upBytes ?? 0,
    exitCountryCode: result.countryIsPseudo ? null : result.exitCountryCode,
  );

  /// Home Look 2 map — the exit's data-centre coordinates from the same
  /// trace: Cloudflare's `colo=` looked up in its public data-centre
  /// list. Null (no event) when the colo is missing/unknown, or when it
  /// sits in a DIFFERENT country than the trace's own real `loc=` (the
  /// map then falls back to the honest country-level view). Never a
  /// fabricated point.
  static EngineExitLocationResolved? exitLocationEvent(
    TunnelProbeResult result,
  ) {
    final loc = ExitLocation.fromCloudflareColo(result.colo);
    if (loc == null) return null;
    if (!result.countryIsPseudo && loc.countryCode != result.exitCountryCode) {
      return null;
    }
    return EngineExitLocationResolved(loc);
  }

  void _emitExitLocation(TunnelProbeResult result) {
    final e = exitLocationEvent(result);
    if (e != null) _emit(e);
  }

  /// v4.31 — resolves the REAL country behind a pseudo-country exit: the
  /// trace only says `T1` (the Tor network), but its `ip=` names the exit
  /// relay, and Onionoo — the Tor network's own metrics API — answers
  /// `search=<ip>` with the relay's `country`. The fetch rides the live
  /// tunnel's own SOCKS listener (a direct fetch is blocked in exactly
  /// the markets this app serves). Fire-and-forget by design: unresolved
  /// ⇒ no event, and a walk superseded meanwhile (gen moved) stays silent.
  Future<void> _resolveExitCountry(int gen, int port, String exitIp) async {
    final code = await EgressLocations.resolveTorExitCountry(
      socksPort: port,
      exitIp: exitIp,
    );
    if (code == null || _stale(gen)) return;
    _exitResolved = true;
    _exitPseudoPending = false;
    _emit(EngineExitCountryResolved(code));
  }

  /// v4.20 — the end-to-end probe RETRY loop (the single-shot probe failed
  /// every slow-bootstrapping mode: chain listeners are bound before their
  /// inner protocol exists, so the first SOCKS greeting simply hangs until
  /// the 20 s probe timeout). Retries within [budget] while following the
  /// core: a job that dies fails the walk immediately with the core's own
  /// error; a cancel aborts at the next checkpoint. Returns the successful
  /// probe's raw result, or null (budget exhausted / core died / cancelled).
  /// v4.26 — a probe success that belongs to a NEWER session (this walk was
  /// superseded mid-probe and the new core's listener answered) is NOT this
  /// walk's success: return null and let the staleness check silence it.
  Future<TunnelProbeResult?> _probeUntilReadyFollowingCore(
    int gen,
    int port, {
    required Duration budget,
    DateTime? deadline,
  }) async {
    final hardEnd = deadline ?? DateTime.now().add(budget);
    while (true) {
      if (_stale(gen)) return null;
      // v4.34 — the SMART window bounds each ATTEMPT too: a 20 s probe
      // timeout inside a 3 s remainder would blow the whole window on one
      // hung connect.
      final left = hardEnd.difference(DateTime.now());
      final attemptTimeout = deadline == null || left > _probeTimeout
          ? _probeTimeout
          : (left <= Duration.zero
                ? const Duration(milliseconds: 200)
                : left);
      try {
        final result = await TunnelProbe().trace(
          port: port,
          timeout: attemptTimeout,
        );
        if (_stale(gen)) return null;
        return result;
      } catch (e) {
        // v4.37 — keep the classified error for the failure screen: a
        // reset/refused on 127.0.0.1 names itself instead of surfacing as
        // an anonymous timeout after the budget runs out (the owner's
        // SocketException report).
        _probeLastErrorKind = classifyProbeError(e);
        // Probe failed — the core may have died; it owns the failure truth.
        final failure = _pollCoreOnce();
        if (failure != null) {
          _coreFailureDuringStart = failure;
          return null;
        }
        if (DateTime.now().isBefore(hardEnd)) {
          await Future<void>.delayed(_probeRetryInterval);
          continue;
        }
        return null; // budget exhausted — honest timeout, not a fake exit
      }
    }
  }

  @override
  Future<void> disconnect() async {
    if (_disconnecting) return;
    _disconnecting = true;
    // v4.26 — the generation bump comes FIRST: every in-flight walk (and
    // the resume) is stale from this line on, permanently. The cancel owns
    // the terminal state; nothing the aborted walk does afterwards can
    // start/stop engines or emit progress. The old flag-based design reset
    // `_disconnecting` when THIS method finished — right when the walk's
    // next poll was due — so a cancelled walk RESUMED and kept running.
    ++_walkGeneration;
    _connecting = false; // no live walk remains after a cancel
    _intent = null; // the user ended the intent: later revokes are moot
    _session = null; // the next session freezes the user's settings anew
    _ahreEnd(userStop: true);
    unawaited(_iapeEndSession(unexpected: false));
    // Release anyone still waiting on connect-phase events.
    if (_tunnelUp != null && !_tunnelUp!.isCompleted) {
      _tunnelUp!.complete(false);
    }
    if (_permissionAnswer != null && !_permissionAnswer!.isCompleted) {
      _permissionAnswer!.complete(false);
    }
    // Security Phase 1 (B): the user's own disconnect is the one stop that
    // always tears the tunnel (and any protection hold) down completely.
    _lifecycle('terminal', source: 'user-disconnect');
    await _hardCleanup(stopReason: 'user', source: 'user-disconnect');
    if (!_controller.isClosed) {
      _emitState(VpnState.disconnected);
    }
    _disconnecting = false;
  }

  // ---- helpers -------------------------------------------------------------

  /// r33 (owner, item 5) — PROXY mode: the local address the session
  /// serves (127.0.0.1:[_activePort] — 1819 for the plain WARP modes, 1820
  /// for Tor over WARP, 1821 psiphon, …), reported as soon as it is fixed
  /// so the home screen can show and copy it while connecting/connected.
  void _emitProxyEndpoint(ProtocolId modeId, bool tcpOnly) {
    _emit(EngineEndpointChanged(ProxyEndpoint(
      modeId: modeId,
      host: '127.0.0.1',
      port: _activePort,
      supportsUdp: !tcpOnly,
      isReady: false,
    )));
  }

  void _emit(EngineEvent event) {
    if (event is EngineStateChanged) {
      _lifecycle('state',
          from: _lastEmittedState?.name,
          to: event.state.name,
          reason: event.errorCode);
      _lastEmittedState = event.state;
      // Shadow Mode: a state change may end/replace the session whose
      // listeners a shadow round is probing — it re-checks its stamp.
      ShadowHub.instance.onSessionChanged();
    }
    if (!_controller.isClosed) _controller.add(event);
  }

  /// Core Lifecycle Phase 1 — one structured, session-aware lifecycle line:
  /// tunnel session, walk generation, event, source, state transition,
  /// cleanup result, stale-ignore flag and terminal reason. Never carries
  /// addresses, config values or user data.
  void _lifecycle(
    String event, {
    String? source,
    String? from,
    String? to,
    String? result,
    bool stale = false,
    String? reason,
  }) {
    final b = StringBuffer('session=$_tunnelSession gen=$_walkGeneration '
        'event=$event');
    if (source != null) b.write(' source=$source');
    if (from != null || to != null) b.write(' state=${from ?? '-'}->${to ?? '-'}');
    if (result != null) b.write(' cleanup=$result');
    if (stale) b.write(' ignored=stale');
    if (reason != null) b.write(' reason=$reason');
    final line = b.toString();
    _lifecycleLog.add(line);
    if (_lifecycleLog.length > 200) _lifecycleLog.removeAt(0);
    debugPrint('aethone/lifecycle: $line');
  }

  /// Test seam: the structured lifecycle lines (newest last).
  @visibleForTesting
  List<String> get debugLifecycleLog => List.unmodifiable(_lifecycleLog);

  /// Core Lifecycle Phase 1 — process recreation: adopts the native side's
  /// session numbering (see [_nativeSessionFloor]). A live service's own
  /// stamp becomes the current one (its events match, its stop is owned);
  /// every later start is stamped above the floor. Older native halves
  /// send neither key: nothing changes.
  void _seedSessionFrom(Map<Object?, Object?> status) {
    final floor = (status['sessionFloor'] as num?)?.toInt();
    final live = (status['session'] as num?)?.toInt();
    if (floor != null && floor > _nativeSessionFloor) {
      _nativeSessionFloor = floor;
    }
    if (status['running'] == true && live != null && live > _tunnelSession) {
      _tunnelSession = live;
    }
    if (floor != null || live != null) {
      _lifecycle('resync', source: 'vpnStatus',
          reason: 'floor=${floor ?? '-'} live=${live ?? '-'}');
    }
  }

  /// Test seam: the live walk generation.
  @visibleForTesting
  int get debugWalkGeneration => _walkGeneration;

  /// Test seam: an engine-death report observed by generation [gen] (a late
  /// callback of an older session when [gen] is stale).
  @visibleForTesting
  Future<void> debugEngineDied(String code, {int? gen}) =>
      _onEngineDied(code, 'test: engine died', gen: gen);

  /// Test seam: the current tunnel-session stamp.
  @visibleForTesting
  int get debugTunnelSession => _tunnelSession;

  void _emitState(VpnState state) {
    _emit(EngineStateChanged(state));
    if (state == VpnState.connected) {
      _onConnectedClearStaleRevokeNotice();
      _writeDescriptor();
    } else if (state == VpnState.disconnected) {
      _clearDescriptor();
    }
  }

  /// Audit D5 — where the active-session descriptor lives (tests swap in a
  /// memory store).
  @visibleForTesting
  IapeKv sessionKv = PrefsSessionKv();

  /// Audit D5 — the descriptor of the session THIS process started (an
  /// adopted session has no [_session] and writes nothing).
  void _writeDescriptor() {
    final spec = _session;
    final port = _activePort;
    final mode = _activeMode;
    if (spec == null) return;
    final resolved = _lastResolved;
    final d = SessionDescriptor(
      tile: spec.selectedProtocol,
      resolved: resolved?.protocol,
      leg: resolved?.leg,
      lanternHybrid: _lanternHybridSession,
      owner: _ahreRoute != null
          ? 'ahre'
          : spec.selectedProtocol == ProtocolId.auto
          ? 'iape'
          : 'manual',
      port: port,
      mode: mode,
      session: mode == ConnectionMode.tunnel ? _tunnelSession : null,
    );
    unawaited(_kvSafe(() => sessionKv.write(d.encode())));
  }

  void _clearDescriptor() => unawaited(_kvSafe(sessionKv.clear));

  static Future<void> _kvSafe(Future<void> Function() op) async {
    try {
      await op();
    } catch (_) {
      // Storage is a convenience for the label after a reopen, never a
      // reason to fail a session.
    }
  }

  /// Audit D5 — on resume, the descriptor of the adopted service, only when
  /// it matches port, mode and native session id; else null.
  Future<SessionDescriptor?> _adoptedDescriptor(
    int port,
    ConnectionMode mode,
  ) async {
    try {
      final d = SessionDescriptor.decode(await sessionKv.read());
      if (d == null) return null;
      return d.matches(port: port, mode: mode, session: _tunnelSession)
          ? d
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Revoke lifecycle cleanup (2026-12-16) — a session that really
  /// CONNECTED makes the revoke notification of an EARLIER session stale
  /// (Redmi S4 → S5: the old notice outlived a successful manual
  /// reconnect). Only for the live, un-revoked intent (a revoked session
  /// keeps its own notice; Starting / Connecting / permission waits and
  /// failed attempts never reach Connected); the native side cancels id 3
  /// only while that session owns the VPN. Fire-and-forget.
  void _onConnectedClearStaleRevokeNotice() {
    final intent = _intent;
    if (intent == null || !_intentLive(intent) || _disconnecting) return;
    unawaited(_revokeNotice.clearStale(intent));
  }

  void _emitFail(String code, String? message) {
    _lastFailCode = code;
    // SNI Scanner 2.1: a failed walk with no core job left gives the
    // environment gate back.
    _releaseEnvLeaseIfIdle();
    // v1.0.1 — a failed walk leaves the home widget's amber phase stuck;
    // every failure road runs through here, so the card goes back to the
    // idle truth (the services push their own steady states on top).
    unawaited(pushWidgetState('idle'));
    // v4.28 — even a failed psiphon walk may have already received the
    // network's egress-region notice (it fires before establishment); a
    // failed connect must not lose the freshest real list we have.
    unawaited(_harvestPsiphonEgressRegions());
    // Security Phase 1 (B): the single terminal-failure seam tells the VPN
    // service; a reconnect hold becomes the kill-switch block (kill switch
    // / lockdown on) or is released (off) — never a silent 60 s block.
    unawaited(_notifyTerminalFailure());
    _emit(EngineStateChanged(VpnState.failed, errorCode: code, message: message));
  }

  /// `stopVpn` arguments (the desktop runners ignore them).
  /// Core Lifecycle Phase 1: [session] is the tunnel session the stop
  /// belongs to — native ignores a stop of an older session than its
  /// latest noted start (StopGate), so a late cleanup can never stop a
  /// newer session. Older native halves ignore the extra key.
  static Map<String, Object?> _stopArgs(String reason, {int? session}) =>
      <String, Object?>{'reason': reason, 'session': ?session};

  Future<void> _notifyTerminalFailure() async {
    if (!ProtectionChannel.supported) return;
    try {
      await _channel.invokeMethod<void>('vpnTerminalFailure');
    } on PlatformException {
      // service already gone
    } on MissingPluginException {
      // older native half / no platform
    }
  }

  /// v4.28 — reads the captured core log and extracts the LAST
  /// `[*] psiphon can leave from: …` line (the pinned core's rendering of
  /// the Psiphon network's `AvailableEgressRegions` notice — one per
  /// session, psiphon.rs note()). Found ⇒ emit [EngineEgressRegions] +
  /// cache it. Never throws: a missing bridge/parse miss is a no-op (the
  /// wheel keeps the seed / the last cached set).
  Future<void> _harvestPsiphonEgressRegions() async {
    if (_egressHarvestBusy) return; // one read in flight is enough
    _egressHarvestBusy = true;
    try {
      final snapshot = await _coreLog.read(tailBytes: 96 * 1024);
      // The native reader keeps the last egress line in memory, so the
      // regions are found with core-log capture off as well.
      final regions = EgressLocations.parsePsiphonEgressRegions(
        '${snapshot.text}\n${snapshot.egress ?? ''}',
      );
      if (regions == null || regions.isEmpty) return;
      await EgressLocations.savePsiphonEgress(regions);
      _emit(EngineEgressRegions(regions));
    } catch (_) {
      // no platform bridge (tests) / read failure — nothing to harvest
    } finally {
      _egressHarvestBusy = false;
    }
  }

  /// Guards [_harvestPsiphonEgressRegions] against overlapping reads
  /// (connected-emission + a failed-walk emission can race).
  bool _egressHarvestBusy = false;

  /// v4.28 — the captured-core-log reader the egress harvest tails.
  final CoreLogReader _coreLog = CoreLogReader();

  /// Connection details — the walk generation the marks below belong to,
  /// the capture's size and the time when that walk started the core, and
  /// the app's files dir (the core's `aether/*lastconn.toml` live there).
  int? _detailsGen;
  int? _detailsLogStart;
  DateTime? _detailsStartedAt;
  String? _detailsFilesDir;

  Future<void> _markConnectionDetailsStart(int gen, String filesDir) async {
    _detailsGen = gen;
    _lastDetails = null;
    _detailsStartedAt = DateTime.now();
    _detailsFilesDir = filesDir;
    _detailsLogStart = null;
    try {
      final snapshot = await _coreLog.read(tailBytes: 1024);
      if (_detailsGen == gen) _detailsLogStart = snapshot.totalBytes;
    } catch (_) {
      // no bridge — the harvest falls back to the whole tail
    }
  }

  /// Reads the entry hops of the session [gen] started, and emits them with
  /// the exit [probe] measured. The core logs its `[connection]` line when
  /// the hop's data plane answers — before the probe — but the Android
  /// capture thread may lag behind, so one miss is retried shortly after.
  /// A session without any entry source (Lantern, a core without the
  /// patch and without the stock lines) still gets its exit details.
  Future<void> _harvestConnectionDetails(
    int gen,
    TunnelProbeResult probe,
  ) async {
    ConnectionDetails? found;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 2));
      if (_stale(gen)) return;
      try {
        found = await _readConnectionDetails(gen);
      } catch (_) {
        found = null;
      }
      if (_stale(gen)) return;
      if (found != null) break;
    }
    final details = (found ??
            const ConnectionDetails(hops: <ConnectionHop>[], source: null))
        .withExit(
      exitIp: probe.exitIp,
      exitColo: probe.colo,
      exitCountryCode: probe.countryIsPseudo ? null : probe.exitCountryCode,
      pingMs: probe.pingMs,
    );
    _lastDetails = details;
    _emit(EngineConnectionDetails(details));
  }

  /// The details last sent for the live session (re-sent when a transient
  /// recovery re-lands the same session).
  ConnectionDetails? _lastDetails;

  void _reemitConnectionDetails({int? pingMs}) {
    final d = _lastDetails;
    if (d == null) return;
    final next = (pingMs != null && pingMs >= 0) ? d.withExit(pingMs: pingMs) : d;
    _lastDetails = next;
    _emit(EngineConnectionDetails(next, announce: false));
  }

  /// A session adopted after the isolate restarted: no walk marks exist,
  /// so read the newest session slice of the capture and the newest
  /// lastconn, then emit quietly (the user did not just connect).
  Future<void> _harvestResumedConnectionDetails(
    int gen,
    TunnelProbeResult probe,
  ) async {
    ConnectionDetails? found;
    try {
      if (_detailsFilesDir == null || _detailsFilesDir!.isEmpty) {
        _detailsFilesDir = (await _paths()).filesDir;
      }
      if (_stale(gen)) return;
      _detailsGen = gen;
      _detailsLogStart = null;
      _detailsStartedAt = null;
      found = await _readConnectionDetails(gen, resumed: true);
    } catch (_) {
      found = null;
    }
    if (_stale(gen)) return;
    final details = (found ??
            const ConnectionDetails(hops: <ConnectionHop>[], source: null))
        .withExit(
      exitIp: probe.exitIp,
      exitColo: probe.colo,
      exitCountryCode: probe.countryIsPseudo ? null : probe.exitCountryCode,
      pingMs: probe.pingMs,
    );
    _lastDetails = details;
    _emit(EngineConnectionDetails(details, announce: false));
  }

  Future<ConnectionDetails?> _readConnectionDetails(
    int gen, {
    bool resumed = false,
  }) async {
    // Marks from another walk (a Lantern session never starts the core)
    // say nothing about this one.
    if (_detailsGen != gen) return null;
    final snapshot = await _coreLog.read(tailBytes: 256 * 1024);
    final sessionLog = ConnectionDetailsParser.sessionSlice(
      snapshot.text,
      _detailsLogStart,
      snapshot.totalBytes,
    );
    return ConnectionDetailsParser.resolve(
      sessionLog: sessionLog,
      lastconnToml: await _freshLastconn(resumed: resumed),
    );
  }

  /// The newest `*lastconn.toml` the core wrote since this walk started
  /// (the name varies: `warp-masque-lastconn.toml`, `warp-lastconn.toml`,
  /// `warp-team-<team>-lastconn.toml`…); null when none was written.
  Future<String?> _freshLastconn({bool resumed = false}) async {
    final filesDir = _detailsFilesDir;
    final startedAt = _detailsStartedAt;
    if (filesDir == null || filesDir.isEmpty) return null;
    if (startedAt == null && !resumed) return null;
    final dir = Directory('$filesDir/aether');
    if (!await dir.exists()) return null;
    // A little slack for file-system timestamp granularity. A resumed
    // session has no start mark: the newest file is the live one's.
    final since = startedAt?.subtract(const Duration(seconds: 2));
    File? newest;
    DateTime? newestAt;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.endsWith('lastconn.toml')) continue;
      final at = await entity.lastModified();
      if (since != null && at.isBefore(since)) continue;
      if (newestAt == null || at.isAfter(newestAt)) {
        newest = entity;
        newestAt = at;
      }
    }
    return newest?.readAsString();
  }

  Future<_PlatformPaths> _paths() async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>('paths');
    if (raw == null) {
      throw const AetherFfiException('pathsMissing', 'paths returned null');
    }
    return _PlatformPaths(
      filesDir: raw['filesDir'] as String? ?? '',
      nativeLibraryDir: raw['nativeLibraryDir'] as String? ?? '',
      lyrebirdPath: raw['lyrebirdPath'] as String?,
      psiphonPath: raw['psiphonPath'] as String?,
      torPath: raw['torPath'] as String?,
    );
  }

  /// Asks the platform whether the VPN consent is needed; when it is, waits
  /// for the user's answer (surfaced as `waitingForPermissions` first).
  /// v4.26 — generation-aware: a cancel during the dialog aborts the wait,
  /// and a walk that was superseded reports nothing.
  Future<bool> _ensureVpnPermission(int gen) async {
    // 2.5.0 permission fix — the answer slot is armed BEFORE the platform
    // call. The older Android bridge held the `prepareVpn` reply until the
    // consent dialog closed and emitted the `permission` event FIRST, so
    // the event landed while no completer existed and the walk then waited
    // on a fresh one that nothing would ever complete (the UI stuck on
    // «waiting for permission» until the 180 s budget ran out). An early
    // answer now completes this slot and is consumed below.
    // Security Phase 1.2 × IAPE — prepare() is a takeover for a
    // pre-consented app: an intent Android already revoked never calls it.
    final intent = _intent;
    if (intent != null && intent.revoked) return false;
    final permissionAnswer = Completer<bool>();
    _permissionAnswer = permissionAnswer;
    _permissionRevocations = null;
    final Map<Object?, Object?> answer;
    try {
      answer =
          await _channel.invokeMethod<Map<Object?, Object?>>(
            'prepareVpn',
            // The intent's native token (absent on its FIRST round-trip =
            // the explicit request: native mints the token and answers it).
            intent?.token == null ? null : {'intent': intent!.token},
          ) ??
          const {};
    } on MissingPluginException {
      if (identical(_permissionAnswer, permissionAnswer)) {
        _permissionAnswer = null;
      }
      if (!_stale(gen)) {
        _emitFail(
          'platformBridgeMissing',
          'the aethone/engine platform channel is not available in this build',
        );
      }
      return false;
    }
    if (identical(intent, _intent) && intent != null) {
      final minted = (answer['revocations'] as num?)?.toInt();
      if (minted != null && intent.token == null) intent.token = minted;
      // Native refused: Android revoked the VPN after this intent (the
      // revoke event may still be on its way to Dart) — nothing was
      // prepared; the revoke is terminal for this intent.
      if (answer['revoked'] == true) {
        if (identical(_permissionAnswer, permissionAnswer)) {
          _permissionAnswer = null;
        }
        _onOwnershipLost(intent, code: 'tunnelRevoked', reason: 'revoked');
        return false;
      }
    }
    if (_stale(gen) || answer['needsPermission'] != true) {
      if (identical(_permissionAnswer, permissionAnswer)) {
        _permissionAnswer = null;
      }
      return !_stale(gen) && answer['needsPermission'] != true;
    }

    // A bridge that resolves the reply with the user's answer itself.
    final inline = answer['granted'];
    if (inline is bool && !permissionAnswer.isCompleted) {
      permissionAnswer.complete(inline);
    }

    if (!permissionAnswer.isCompleted) {
      _emitState(VpnState.waitingForPermissions);
    }
    // Phase 1.2 × IAPE finalization (decision 1) — a revoke while OUR
    // consent dialog is up is TERMINAL for the intent at once, like
    // anywhere else (see _onOwnershipLost: the walk ends, the dialog is
    // dismissed natively). The dialog's answer can never revive it: a late
    // grant or denial lands on a superseded generation / dead intent.
    _consentIntent = intent;
    bool granted;
    try {
      granted = await permissionAnswer.future.timeout(
        _permissionBudget,
        onTimeout: () => false,
      );
    } finally {
      if (identical(_consentIntent, intent)) _consentIntent = null;
    }
    if (identical(_permissionAnswer, permissionAnswer)) {
      _permissionAnswer = null;
    }
    if (intent != null) {
      if (!identical(intent, _intent) || intent.revoked) {
        granted = false; // the intent ended while the dialog was up
      } else if (granted) {
        // The grant carries the native revocation count. A count past the
        // intent's token = Android revoked us DURING the dialog and that
        // revoke event has not reached Dart yet: the same terminal end
        // (never a re-mint — the grant is not a new intent).
        final seen = _permissionRevocations;
        final token = intent.token;
        if (seen != null && token != null && seen > token) {
          _onOwnershipLost(intent, code: 'tunnelRevoked', reason: 'revoked');
          return false;
        }
      }
    }
    return granted && !_stale(gen);
  }

  /// r33 — while the desktop window is in the background the end-to-end
  /// trace runs every Nth tick (5 s × 3 = 15 s in production).
  static const int _backgroundTraceEvery = 3;

  /// 2.5.0 battery round — the MOBILE background cadence: while the app is
  /// in the background (screen off, another app in front) the end-to-end
  /// trace — a TLS request through the tunnel every 5 s, all day long —
  /// runs every 6th tick (30 s). The core liveness poll and the loopback
  /// listener check still run every tick.
  static const int _mobileBackgroundTraceEvery = 6;
  DateTime? _lastTraceAt;
  int _lastTraceEvery = 1;

  /// IAPE battery audit — the backgrounded-phone loopback check cadence.
  static const int _mobileBackgroundLocalEvery = 3;
  int _backgroundLocalTick = 0;

  /// Whether this tick runs the full end-to-end trace (always in the
  /// foreground; every [_backgroundTraceEvery] ticks on a desktop whose
  /// window is hidden or unfocused, every [_mobileBackgroundTraceEvery]
  /// ticks on a phone whose UI is in the background).
  bool _traceDue() {
    final desktop = AppActivity.isDesktop;
    final background = desktop
        ? !AppActivity.foreground.value
        : !AppActivity.mobileVisible.value;
    final every = desktop ? _backgroundTraceEvery : _mobileBackgroundTraceEvery;
    final last = _lastTraceAt;
    final due = !background ||
        last == null ||
        DateTime.now().difference(last) >=
            _statsInterval * every - const Duration(milliseconds: 250);
    if (due) {
      _lastTraceEvery = background && last != null ? every : 1;
    }
    return due;
  }

  void _startTicker(int gen) {
    _ticker?.cancel();
    if (_lanternActive && _lanternWatch != null) _watchLantern(every: _statsInterval);
    _tickerGeneration = gen;
    _tickCount = 0;
    _lastTraceAt = null;
    _ticker = Timer.periodic(_statsInterval, (_) => _tick());
  }

  /// UI polish 12-11 — [EnginePingProbe]: ONE end-to-end round trip
  /// through the live tunnel (the same Cloudflare trace the health probe
  /// uses), on demand only. Null when no session is up or the trace
  /// fails — the UI keeps its honest state, never a guessed value.
  @override
  Future<int?> measurePing() async {
    final gen = _tickerGeneration;
    if (gen == null || _stale(gen) || _disconnecting || _connecting) {
      return null;
    }
    try {
      final result = await TunnelProbe().trace(
        port: _activePort,
        timeout: _pingProbeTimeout,
      );
      if (_stale(gen)) return null;
      return result.pingMs >= 0 ? result.pingMs : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _tick() async {
    // v4.26 — the tick belongs to its walk's generation (a cancelled or
    // superseded session's ticker dies with it) and never re-enters (a
    // 20 s probe inside a 5 s interval used to stack up to four
    // concurrent probes on one core).
    final gen = _tickerGeneration;
    if (gen == null || _stale(gen) || _disconnecting || _ticking) return;
    _ticking = true;
    try {
      await _tickInner();
    } finally {
      _ticking = false;
    }
  }

  Future<void> _tickInner() async {
    final core = _core;
    final jobId = _jobId;
    // Core Lifecycle Phase 1: every death this tick reports belongs to the
    // ticker's own generation — a late answer can never end a newer session.
    final tickGen = _tickerGeneration;

    // 1. Core liveness (when a job id is known — spawned this lifetime OR
    //    adopted from the process-durable store after an isolate restart,
    //    v4.26: a resumed session now watches its core too).
    if (core != null && jobId != null) {
      try {
        final poll = core.jobPoll(jobId);
        final state = poll.body['state'];
        if (state == 'done') {
          final result = poll.body['result'];
          final inner = result is Map ? result['state'] : null;
          final normal = inner is String;
          await _onEngineDied(
            normal && inner == 'stopped' ? 'engineStopped' : 'engineClosed',
            normal
                ? 'the core exited on its own (state: $inner)'
                : describeJobOutcome(poll.body),
            gen: tickGen,
          );
          return;
        }
        if (!poll.ok) {
          await _onEngineDied('engineFailed', poll.error, gen: tickGen);
          return;
        }
      } on AetherFfiException {
        await _onEngineDied('enginePollFailed', 'job poll threw',
            gen: tickGen);
        return;
      }
    }

    // 1T. Windows «Tor over WARP» — tor.exe liveness.
    final torFailure = _torExe?.exitFailure;
    if (torFailure != null) {
      await _onEngineDied('engineClosed', torFailure, gen: tickGen);
      return;
    }

    // 1L. Lantern sidecar liveness (no Aether job in a Lantern session).
    if (_lanternActive) {
      final failure = _lanternFailure ?? await _lanternExitReason();
      if (failure != null) {
        await _onEngineDied('engineClosed', failure, gen: tickGen);
        return;
      }
    }

    // r33 — the background cadence (desktop only, see AppActivity): while
    // the window is hidden/unfocused nobody reads the ping/byte stats, so
    // the end-to-end trace (a TLS request through the tunnel — and through
    // a Tor circuit in the Tor modes) runs every [_backgroundTraceEvery]
    // ticks instead of every tick. The core/tor.exe/Lantern liveness above
    // still runs every tick, and a cheap loopback connect keeps the
    // refused-listener rule on its original 2-tick clock.
    if (!_traceDue()) {
      // IAPE battery audit — on a phone whose UI is backgrounded the
      // loopback listener check (a TCP connect every 5 s, all day) runs
      // every 3rd tick; the core-liveness poll above still runs every
      // tick, and a refused listener is still caught (2 strikes ≈ 30 s).
      if (!AppActivity.isDesktop &&
          !AppActivity.mobileVisible.value &&
          _probeStrikes == 0 &&
          (_backgroundLocalTick++ % _mobileBackgroundLocalEvery) != 0) {
        return;
      }
      var alive = false;
      try {
        alive = await TunnelProbe.isListenerReady(_activePort);
      } catch (_) {
        alive = false;
      }
      if (!alive) {
        _probeStrikes++;
        _degradedTicks = 0;
        if (_probeStrikes >= 2) {
          _probeStrikes = 0;
          _onHealthFailed();
        }
      } else {
        _probeStrikes = 0;
      }
      return;
    }
    final traceWeight = _lastTraceEvery;
    _lastTraceAt = DateTime.now();

    // 2. Real stats: zeptun counters (tunnel mode) + a fresh end-to-end
    //    probe for ping/exit-country.
    int? rxBytes;
    int? txBytes;
    if (_activeMode == ConnectionMode.tunnel) {
      try {
        final counters =
            await _channel.invokeMethod<Map<Object?, Object?>>(
              'zeptunCounters',
            ) ??
            const {};
        rxBytes = (counters['rxBytes'] as num?)?.toInt();
        txBytes = (counters['txBytes'] as num?)?.toInt();
      } on PlatformException {
        // The service may be mid-stop; stats are best-effort, the health
        // probe below is the authority.
      }
    } else if (_windowsRouting) {
      // S3.10 (item 2) — the proxy modes (no TUN) on Windows: the zeptun
      // counters do not exist there, so the home counters read the
      // MEASURED proxy figures instead (never an estimate; none -> 0).
      final c = await _readProxyCounters();
      if (c != null) {
        rxBytes = c.up;
        txBytes = c.down;
      }
    }
    final downBytes = (txBytes ?? 0) < 0 ? 0 : txBytes ?? 0;
    final upBytes = (rxBytes ?? 0) < 0 ? 0 : rxBytes ?? 0;
    // IAPE — passive throughput: the real traffic's own counters (no
    // test traffic, no extra channel call — the tick already read them).
    if (rxBytes != null || txBytes != null) {
      _iapeSession?.onCounters(downBytes, upBytes);
    }
    // A session that is already DEGRADED (a failed trace, a refused
    // listener) traces on EVERY tick again until it recovers — the v4.34
    // graded-health budgets run exactly as before; only a healthy steady
    // state is thinned.
    final traceTick = _tickCount % _traceEveryTicks == 0 ||
        _degradedTicks > 0 ||
        _probeStrikes > 0 ||
        (_exitPseudoPending &&
            !_exitResolved &&
            _exitResolveTries < _exitResolveMaxTries);
    _tickCount++;
    if (!traceTick) {
      // A LOCAL tick: counters + listener liveness, no tunnel bytes.
      var listenerAlive = false;
      try {
        listenerAlive = await TunnelProbe.isListenerReady(_activePort);
      } catch (_) {
        listenerAlive = false;
      }
      if (listenerAlive) {
        _probeStrikes = 0;
        _emit(EngineStatsUpdated(downBytes: downBytes, upBytes: upBytes));
      } else {
        _probeStrikes++;
        _degradedTicks = 0;
        if (_probeStrikes >= 2) {
          _probeStrikes = 0;
          _onHealthFailed();
        }
      }
      return;
    }
    try {
      final result = await TunnelProbe().trace(
        port: _activePort,
        timeout: _probeTimeout,
      );
      _probeStrikes = 0;
      _degradedTicks = 0;
      _iapeSession?.onPing(result.pingMs);
      // Shadow Mode — dedupe: the health trace IS an active-route sample.
      ShadowHub.instance.recordActiveTrace(
        port: _activePort,
        ok: true,
        latencyMs: result.pingMs,
        warp: result.warp,
      );
      _exitPseudoPending = result.countryIsPseudo && !_exitResolved;
      // v4.31 — the tick strips pseudo-countries (loc=T1) to null so it
      // can never overwrite the resolved real exit with the raw «T1».
      _emit(
        statsEvent(
          result,
          downBytes: downBytes, // TUN tx = into the device = download
          upBytes: upBytes, // TUN rx = upload
        ),
      );
      _emitExitLocation(result);
      // v4.34 — the walk-time Tor exit-country fetch races the circuit
      // build and often loses («تور مکان اتصال رو … انتخاب خودکار نشون
      // میده در صورتی که لوکیشن هلند هست»): every pseudo-country report
      // is one more retry, spread a tick apart, until the real country
      // lands (EngineExitCountryResolved) or the budget runs out.
      if (result.countryIsPseudo &&
          result.exitIp != null &&
          _exitResolveTries < _exitResolveMaxTries) {
        _exitResolveTries++;
        unawaited(
          _resolveExitCountry(_tickerGeneration!, _activePort, result.exitIp!),
        );
      }
    } catch (_) {
      // v4.34 — GRADED health (owner round 10: «روی حالت تور اپ میره روی
      // اتصال مجدد ولی اتصال برقراره و دیتا داره جا به جا میشه»): a tor
      // circuit can simply be slower than the 20 s trace while REAL
      // traffic flows, so a trace failure alone must not flip the app to
      // «در حال اتصال مجدد»:
      //  * the SOCKS listener REFUSES → the tunnel is truly down — the
      //    old 2-strike rule (fast, decisive);
      //  * the listener still ANSWERS → DEGRADED, not dead: the strike
      //    counters reset (no reconnecting flap) and a separate
      //    minute-long continuous-degradation budget decides instead.
      var listenerAlive = false;
      try {
        listenerAlive = await TunnelProbe.isListenerReady(_activePort);
      } catch (_) {
        listenerAlive = false;
      }
      ShadowHub.instance.recordActiveTrace(
        port: _activePort,
        ok: false,
        listenerAlive: listenerAlive,
      );
      if (!listenerAlive) {
        _probeStrikes++;
        _degradedTicks = 0;
        if (_probeStrikes >= 2) {
          _probeStrikes = 0;
          _onHealthFailed();
        }
      } else {
        _probeStrikes = 0;
        // r33 — a background trace stands for the ticks it skipped, so the
        // degraded budget keeps its ~60 s meaning at the slower cadence.
        _degradedTicks += traceWeight;
        if (_degradedTicks >= _degradedTicksBudget) {
          _degradedTicks = 0;
          _onHealthFailed();
        }
      }
    }
  }

  /// The core died while we believed we were connected: stop faking, tear
  /// everything down, report failed (any → failed is legal, §8).
  ///
  /// Core Lifecycle Phase 1 — the death belongs to the generation that
  /// observed it ([gen], the ticker's): a late death report of an older
  /// session is ignored as stale (it used to null the NEW session's job id,
  /// stop its service and fail its walk). A terminal death now runs the
  /// SAME single teardown as every other terminal road (generation bump,
  /// IAPE session closed, `_hardCleanup('failure')` = core cancel + poll +
  /// free, Lantern sidecar stop, env lease, durable job, tor.exe / relay /
  /// child-core reap, service stop) registered as [_terminalTeardown] so a
  /// new connect waits for it. Before, this road only nulled `_jobId`: the
  /// registry entry leaked, a job whose POLL threw (still alive, listeners
  /// bound) was orphaned, the Lantern sidecar kept running and a manual
  /// IAPE session stayed open. The failure is surfaced right after the
  /// service stop (the kill-switch hold decision happens first, exactly as
  /// before), never twice, and never after a user action superseded it.
  Future<void> _onEngineDied(String code, String? message, {int? gen}) async {
    final observed = gen ?? _tickerGeneration ?? _walkGeneration;
    // v4.26 — a disconnect already in flight owns the terminal state (and
    // its own cleanup); a concurrent death probe must not flip the UI to
    // `failed` right after the user asked to disconnect.
    if (_disconnecting) {
      _lifecycle('engine-died', source: code, stale: true,
          reason: 'disconnect-owns-terminal');
      return;
    }
    if (_stale(observed)) {
      _lifecycle('engine-died', source: code, stale: true);
      return;
    }
    // IAPE — a live session whose core died gets the failover policy (no
    // transient grace: the core is gone) before it fails honestly.
    final session = _iapeSession;
    if (session != null && session.auto && !session.recovering) {
      session
        ..drops += 1
        ..recovering = true
        ..dropAt = DateTime.now();
      _ticker?.cancel();
      _ticker = null;
      _tickerGeneration = null;
      _emit(const EngineHealthProbeFailed());
      // Security Phase 1 (E): a core that died with the network gone /
      // behind a portal would only fail every candidate in turn.
      if (!_net.usable) {
        final w = await _net.waitUsable(
          budget: _networkWaitBudget,
          cancelled: () =>
              _disconnecting ||
              _stale(observed) ||
              !identical(_iapeSession, session),
        );
        // The canceller (disconnect / new connect / ownership loss) owns
        // the terminal state; its own cleanup (or the new walk's) reaps
        // this core — never two terminal outcomes.
        if (w == NetWaitOutcome.cancelled) return;
      }
      if (_disconnecting || _stale(observed)) return;
      if (await _iapeFailover(session, coreDied: true)) return;
      if (_disconnecting || _stale(observed)) return;
    } else if (session != null) {
      session.drops += 1; // learned; the honest failure below stands
    }
    await _terminate(code, message, source: 'engine-died');
  }

  /// Core Lifecycle Phase 1 — the ONE terminal teardown of the live session
  /// for an engine death: captures the session it ends (tunnel stamp) at
  /// the decision point, supersedes every await of it (generation bump),
  /// closes the IAPE session, runs the full failure cleanup and emits ONE
  /// `failed` — right after the service stop, unless a user action
  /// superseded it. Registered as [_terminalTeardown]; a new connect waits.
  Future<void> _terminate(
    String code,
    String? message, {
    required String source,
  }) async {
    final ts = _tunnelSession;
    final g = ++_walkGeneration;
    _connecting = false;
    _ticker?.cancel();
    _ticker = null;
    _tickerGeneration = null;
    _lifecycle('terminal', source: source, reason: code);
    var reported = false;
    void report() {
      if (reported) return;
      reported = true;
      if (!_stale(g)) {
        _emitFail(code, message);
      } else {
        _lifecycle('terminal-report', source: source, stale: true, reason: code);
      }
    }

    late final Future<void> teardown;
    teardown = () async {
      try {
        await _iapeEndSession(unexpected: true);
        await _hardCleanup(
          stopReason: 'failure',
          tunnelSession: ts,
          afterServiceStop: report,
          source: source,
        );
      } finally {
        if (identical(_terminalTeardown, teardown)) _terminalTeardown = null;
        report();
      }
    }();
    _terminalTeardown = teardown;
    await teardown;
  }

  /// AHRE M6 — asks native to keep the live session TUN through a
  /// same-route core restart (see android …/net/RecoveryKeep.kt). True only
  /// on native's explicit `kept`; every other answer is a refusal.
  Future<bool> _keepTunnelForRecovery(
    int session,
    Duration budget,
    String source,
  ) async {
    // Either TUN-preservation flag (level 1 / level 2); both default OFF.
    if ((!AhreFlags.tunReuse && !AhreFlags.nativeRetarget) || session <= 0) {
      return false;
    }
    try {
      final out = await _channel.invokeMethod<Object?>(
        'keepTunnelForRecovery',
        {'session': session, 'budgetMs': budget.inMilliseconds},
      );
      final outcome = out is Map ? out['outcome'] : null;
      final kept = outcome == 'kept';
      _lifecycle(
        'keep',
        source: source,
        reason: kept
            ? 'tun kept for recovery'
            : 'refused: ${out is Map ? out['reason'] : 'no answer'}',
      );
      return kept;
    } catch (_) {
      // no platform half (desktop / tests) or a throw: the unchanged road
      return false;
    }
  }

  /// Full teardown: zeptun (via the service) + the core-hold service (proxy)
  /// + aether job. Safe to call in any state, twice, or when nothing is
  /// running. v4.21: the cancel grace grew from 1 s to [_cancelGrace] — the
  /// registry entry is only freed after the job actually reached `done`
  /// (or the grace ran out), so a slow abort can no longer leak a live job
  /// with bound listeners into the "disconnected" state.
  ///
  /// Security Phase 1 (B): [stopReason] tells the VPN service WHO ends the
  /// tunnel — 'user' (full teardown), 'reconnect' (default: the walk is
  /// replacing the session, so the service keeps a blocking TUN up and
  /// there is no direct-traffic gap; bounded without the kill switch) or
  /// 'failure'. See android …/net/ProtectionPolicy.kt.
  ///
  /// Core Lifecycle Phase 1:
  ///  * [tunnelSession] — the tunnel session this cleanup ends, captured by
  ///    the terminal road at its decision point (default: the current
  ///    stamp). It rides on `stopVpn`, so a late cleanup can never stop a
  ///    NEWER session at the native boundary (StopGate);
  ///  * every release step runs even when an earlier one throws (before, a
  ///    throwing `jobPoll` during the cancel grace SKIPPED `jobFree` — a
  ///    native registry leak — and a throwing step skipped the sidecar
  ///    stop); the failed steps are logged as the cleanup result;
  ///  * [afterServiceStop] runs right after the service / hold stop (the
  ///    terminal roads report `failed` there, after the kill-switch hold
  ///    decision, before the slow core cancel grace).
  Future<void> _hardCleanup({
    String stopReason = 'reconnect',
    int? tunnelSession,
    void Function()? afterServiceStop,
    String source = 'cleanup',
    Duration? keepTunnelFor,
  }) async {
    final failed = <String>[];
    Future<void> step(String name, FutureOr<void> Function() body) async {
      try {
        await body();
      } on MissingPluginException {
        // no platform (tests) — nothing to release there
      } catch (e) {
        failed.add(name);
        _debugLog('cleanup step $name failed: ${e.runtimeType}');
      }
    }

    // Windows «Tor over WARP» — tor.exe goes down first (it rides the WARP
    // leg the job cancel below tears down).
    final tor = _torExe;
    _torExe = null;
    if (tor != null) {
      await step('tor', () async {
        await tor.stop();
        _coreLogLine('[tor.exe] stopped');
      });
    }
    // Windows parity — the System Proxy mode ends FIRST: the OS proxy goes
    // back to the user's own state before the front's upstream (the core)
    // disappears, so no proxied app is left pointing at a dead listener.
    if (_systemProxyActive) {
      _systemProxyActive = false;
      await step('system-proxy', () async {
        try {
          await _channel.invokeMethod<void>('clearSystemProxy');
        } on PlatformException {
          // restored by the next start's hygiene at worst
        }
      });
    }
    // r31 — the Windows bypass relay dies with the session it served.
    if (_bypassRelayActive) {
      _bypassRelayActive = false;
      await step('bypass-relay', () async {
        try {
          await _channel.invokeMethod<void>('stopBypassRelay');
        } on PlatformException {
          // already stopped
        }
      });
    }
    _ticker?.cancel();
    _ticker = null;
    _tickerGeneration = null;
    if (_tunnelUp != null && !_tunnelUp!.isCompleted) {
      _tunnelUp!.complete(false);
    }
    _tunnelUp = null;
    if (_permissionAnswer != null && !_permissionAnswer!.isCompleted) {
      _permissionAnswer!.complete(false);
    }
    _permissionAnswer = null;
    if (_activeMode == ConnectionMode.tunnel) {
      // v4.26 — mark the session WE are stopping: the service's
      // asynchronous onDestroy emits `down: destroy` whenever the system
      // processes the stop, and that late event must never surface as a
      // failure after a clean disconnect.
      final ts = tunnelSession ?? _tunnelSession;
      // AHRE M6 (TUN level 1, AhreFlags.tunReuse — default OFF): a
      // same-route recovery asks native to KEEP the live TUN + zeptun while
      // only the core restarts. Native grants it only for a verified live
      // session (no hold, no revoke) and bounds it with its own watchdog;
      // anything else — refused, no plugin, a throw — takes the unchanged
      // reconnect stop below (Protection Hold / Kill Switch as before).
      final keepFor = keepTunnelFor ?? _ahreAttemptKeep;
      final kept = keepFor != null &&
          stopReason == 'reconnect' &&
          await _keepTunnelForRecovery(ts, keepFor, source);
      if (!kept) {
        _tornDownTunnelSession = ts;
        await step('service', () async {
          try {
            final out = await _channel.invokeMethod<Object?>(
                'stopVpn', _stopArgs(stopReason, session: ts));
            final outcome = out is Map ? out['outcome'] : null;
            if (outcome == 'stale') {
              _lifecycle('stop', source: source, stale: true,
                  reason: 'native: session $ts is older than the live one');
            }
          } on PlatformException {
            // already stopped
          }
        });
      }
    } else {
      // v4.19 (#7): proxy mode — release the process hold so an idle app
      // costs nothing in the background.
      await step('core-hold', () async {
        try {
          await _channel.invokeMethod<void>('stopCoreHold');
        } on PlatformException {
          // already stopped
        }
      });
    }
    if (afterServiceStop != null) {
      await step('report', afterServiceStop);
    }
    // M4.4 — Fox (experimental): the TUN is down first, then the session.
    await step('fox', _foxStopIfActive);
    // v1.2 «Lantern over WARP» — the chain comes down top first: the
    // sidecar riding WARP stops before the WARP job it dials through (no
    // window in which Lantern keeps running with its upstream gone).
    if (_lanternHybridSession == ProtocolId.lanternChain) {
      await step('lantern-chain', _stopLantern);
    }
    final jobId = _jobId;
    final core = _core;
    _jobId = null;
    if (jobId != null && core != null) {
      await step('job-cancel', () async {
        try {
          core.jobCancel(jobId);
        } on AetherFfiException {
          // job already gone
        }
        // Cooperative cancel: give the runtime the grace to run the abort
        // cascade (TaskGuard drops → chain children killed → listeners
        // released), then free the registry entry either way (free cancels
        // again by contract). A poll that throws ends the wait — it never
        // skips the free below.
        final deadline = DateTime.now().add(_cancelGrace);
        while (DateTime.now().isBefore(deadline)) {
          try {
            final poll = core.jobPoll(jobId);
            if (poll.body['state'] == 'done') break;
          } on AetherFfiException {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      });
      await step('job-free', () {
        try {
          core.jobFree(jobId);
        } on AetherFfiException {
          // job already gone
        }
      });
    }
    // v1.2 «WARP over Lantern» — the upstream URL carries the session
    // secret: it leaves the process environment with the job.
    if (_lanternHybridSession == ProtocolId.lanternReverse) {
      unsetAetherEnvVar('AETHER_UPSTREAM');
    }
    // SNI Scanner 2.1: the job is cancelled/freed (or there was none), so
    // its environment reads are over; give the gate back.
    await step('env-lease', _releaseEnvLeaseIfIdle);
    // v4.26 — the durable job id dies with the session (a later isolate
    // must not adopt a cancelled core).
    await step('durable-job', _clearCoreJob);
    // Lantern: the sidecar is a separate process — stop it on every
    // cleanup road (idempotent on the platform side). «WARP over Lantern»
    // reaches here AFTER its WARP job is gone (bottom of the chain last).
    await step('lantern', _stopLantern);
    _lanternHybridSession = null;
    // r32 (item 15) — Windows: a child core (psiphon.exe / lyrebird.exe)
    // that outlived the cancel grace keeps its ports and data dir locked;
    // reap it so the NEXT connect — any protocol — starts clean.
    if (_windowsRouting) {
      await step('reap-child-cores', () async {
        try {
          await _channel.invokeMethod<Object?>('reapChildCores');
        } on PlatformException {
          // best effort
        }
      });
    }
    _lifecycle('cleanup',
        source: source,
        reason: stopReason,
        result: failed.isEmpty ? 'ok' : 'partial(${failed.join(',')})');
  }

  /// r32 — the Windows-only native extras (routing text, child reaper).
  /// Test seam: [debugWindowsRouting] forces the answer.
  @visibleForTesting
  static bool? debugWindowsRouting;
  static bool get _windowsRouting => debugWindowsRouting ?? Platform.isWindows;

  /// Windows parity — true while THIS session owns the OS proxy (the
  /// System Proxy mode); the cleanup restores it.
  bool _systemProxyActive = false;

  /// The `setSystemProxy` arguments of the System Proxy mode: the port the
  /// front forwards to by default, plus the SAME routing keys `startVpn`
  /// carries (one policy engine for both Windows data paths).
  @visibleForTesting
  static Future<Map<String, Object?>> systemProxyArgs(
    EngineConfigSource config,
    ProtocolId modeId, {
    required int port,
    int portOffset = 0,
    Future<String> Function(String asset)? loadAsset,
  }) async =>
      <String, Object?>{
        'routing': true,
        'port': port,
        'directRoutes': await composeDirectRoutes(config, loadAsset: loadAsset),
        if (HybridRouting.isHybrid(modeId))
          'hybridRouting': HybridRouting.policyJson(
            modeId,
            config.hybridRulesFor(modeId),
            portOffset: portOffset,
          ),
        'appTunnelMode': config.appTunnelMode.name,
        'appTunnelApps': config.appTunnelApps.toList(growable: false),
      };

  /// S3.10 (item 2) — the per-session baseline of the cumulative overhead
  /// counters (plain Proxy mode); null until this session's first read.
  ({int up, int down})? _proxyOverheadBase;

  /// S3.10 (item 2) — the home counters of the Windows proxy modes.
  ///  * System Proxy: the routing FRONT's own session bytes (every proxied
  ///    app's traffic passes through it — the exact figure).
  ///  * plain Proxy: apps dial the core directly, so the only measurable
  ///    figure is the core's own non-local traffic as the SDM meter sees it
  ///    (ETW; it includes the protocol overhead), relative to the first read
  ///    of this session.
  /// Null when neither source exists (the counters stay 0, never invented).
  Future<({int up, int down})?> _readProxyCounters() async {
    final Map<Object?, Object?> c;
    try {
      c = await _channel.invokeMethod<Map<Object?, Object?>>(
            'proxyCounters',
          ) ??
          const {};
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
    return proxyCountersFrom(
      c,
      systemProxy: _systemProxyActive,
      base: _proxyOverheadBase,
      onBase: (b) => _proxyOverheadBase = b,
    );
  }

  /// The pure mapping of a `proxyCounters` answer (see [_readProxyCounters]).
  @visibleForTesting
  static ({int up, int down})? proxyCountersFrom(
    Map<Object?, Object?> c, {
    required bool systemProxy,
    required ({int up, int down})? base,
    required void Function(({int up, int down}) base) onBase,
  }) {
    int n(String k) {
      final v = (c[k] as num?)?.toInt() ?? 0;
      return v < 0 ? 0 : v;
    }

    if (systemProxy && c['front'] == true) {
      return (up: n('frontUp'), down: n('frontDown'));
    }
    if (!systemProxy && c['meter'] == true) {
      final now = (up: n('overheadUp'), down: n('overheadDown'));
      final b = base;
      if (b == null || now.up < b.up || now.down < b.down) {
        // the first read of the session (or the meter restarted)
        onBase(now);
        return (up: 0, down: 0);
      }
      return (up: now.up - b.up, down: now.down - b.down);
    }
    return null;
  }

  /// Null on success, else the honest reason.
  Future<String?> _enableWindowsSystemProxy(
    EngineConfigSource config,
    ProtocolId modeId,
  ) async {
    try {
      await _channel.invokeMethod<void>(
        'setSystemProxy',
        await systemProxyArgs(config, modeId,
            port: _activePort, portOffset: portOffset),
      );
      _systemProxyActive = true;
      _coreLogLine('[system-proxy] Windows proxy -> AETHONE routing front '
          '(core 127.0.0.1:$_activePort)');
      return null;
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    } on MissingPluginException {
      return 'this runner has no system-proxy support';
    }
  }

  /// r32 (item 13) — the routing area as ONE routes text: the selected
  /// country profile ([direct]/[block] verbatim) plus the user's own
  /// expert [direct] list — the same two inputs the core combines.
  static Future<String> composeDirectRoutes(
    EngineConfigSource config, {
    Future<String> Function(String asset)? loadAsset,
  }) async {
    final region = config.routingRegion;
    final asset = region == null ? null : countryRouteAssets[region];
    String? profile;
    if (asset != null) {
      try {
        profile = await (loadAsset ?? rootBundle.loadString)(asset);
      } catch (_) {
        profile = null;
      }
    }
    return composeLanternRoutes(
          countryProfile: profile,
          routeDirect: config.coreSettings.routeDirect,
        ) ??
        '';
  }

  /// r32 (item 13) — a routing change while a Windows tunnel is up: the
  /// front's [direct] rules (round 32 routing: the front dials those
  /// targets over the physical uplink) follow at once; the TUN excludes
  /// follow at the next connect, the Android semantics.
  Future<void> applyDirectRoutesLive() async {
    final config = _config;
    if (!_windowsRouting || config == null) return;
    if (_activeMode != ConnectionMode.tunnel && !_systemProxyActive) return;
    try {
      await _channel.invokeMethod<void>('setDirectRoutes', {
        'directRoutes': await composeDirectRoutes(config),
      });
    } on PlatformException {
      // the proxy companion is best effort
    } on MissingPluginException {
      // no platform (tests)
    }
  }

  // ---- Lantern sidecar (feature/lantern-core) ------------------------------

  /// True while THIS session runs the Lantern sidecar (set by
  /// [_startLantern], or adopted on resync from `lanternStatus`).
  bool _lanternActive = false;

  /// The sidecar's exit status once it died on its own (null while alive).
  String? _lanternFailure;
  Timer? _lanternWatch;

  /// Starts the sidecar through the platform channel. Returns null on
  /// success, or the reason it could not be started.
  /// Family Shield 2.1 — asks the platform to arm the loopback gate for the
  /// session about to start (tunnel mode + shield enabled) or to disarm it.
  /// Returns the secret file the core flag points at (null = no gate) and
  /// sets the credentials the app's own SOCKS probes use. A platform that
  /// does not know the call (tests, desktop) means no gate.
  // ------------------------------------------- Windows «Tor over WARP» ----

  /// The live tor.exe supervisor of this session (Windows torChain only).
  TorExeRunner? _torExe;

  /// Test seam: how tor.exe is started (null = Process.start).
  @visibleForTesting
  static TorProcessStarter? debugTorStarter;

  /// Test seam: the tor.exe inner budget / stall guard (null = 200 s / 75 s).
  @visibleForTesting
  static Duration? debugTorBudget;
  @visibleForTesting
  static Duration? debugTorStall;

  /// One line into the core log the owner reads (Windows: the runner writes
  /// it to the captured stderr → core-log.txt), plus the structured event.
  ///
  /// r33 — on Windows the line goes ONLY through `appendCoreLog` (no
  /// debugPrint: the runner's stdout is the same capture pipe, so a
  /// release build could record the line twice). Tor's own output arrives
  /// here tagged `[tor] …` by [TorExeRunner]; the supervisor's lines are
  /// `[tor.exe] …`.
  void _coreLogLine(String line) {
    final level = TorExe.levelOf(line);
    _emit(EngineLogLine(level, line));
    if (!_windowsRouting) {
      debugPrint('aethone/engine: $line');
      return;
    }
    _channel
        .invokeMethod<void>('appendCoreLog', {'line': line})
        .catchError((Object _) {});
  }

  /// Windows «Tor over WARP» (Se7en-Pro ChainedEngine): the outer WARP leg
  /// must be serving 1819 — listener up, a raw SOCKS5 greeting answered
  /// `05 00`, and a real egress probe through it — before tor.exe starts
  /// with `Socks5Proxy 127.0.0.1:1819`; then tor.exe must reach
  /// «Bootstrapped 100%» inside its own budget (200 s, stall guard 75 s →
  /// one restart). Returns null when Tor is ready on 1820, else the
  /// (code, detail) the walk fails with. tor.exe dials loopback only, so no
  /// TUN loop exists: the WARP leg underneath keeps going to the excluded
  /// Cloudflare CIDRs exactly as in every plain mode.
  Future<(String, String)?> _bringUpExternalTor(
    int gen, {
    required ProtocolId leg,
    required EngineConfigSource config,
    required String filesDir,
    required String? torPath,
    DateTime? windowEnd,
  }) async {
    final warpPort = TransportModes.wireguard.socksEndpoint.port + portOffset;
    final torPort = _activePort;
    _coreLogLine(
      '[tor.exe] Tor over WARP (Windows): WARP leg first on '
      '127.0.0.1:$warpPort, then the official tor.exe over it on '
      '127.0.0.1:$torPort',
    );

    // 1. the outer listener (following the core: its own failure wins).
    final listening = await _waitForListenerFollowingCore(
      gen,
      warpPort,
      timeout: _remainingUntil(windowEnd) ?? _listenerBudget,
    );
    if (_stale(gen)) return null;
    if (!listening) {
      return _coreFailureDuringStart != null
          ? ('coreExited', _coreFailureDuringStart!)
          : (
              'engineStartTimeout',
              'the WARP leg did not serve 127.0.0.1:$warpPort within '
                  '$_listenerBudget',
            );
    }

    // 2. the SOCKS5 greeting gate, polled every 500 ms within the outer
    // budget (the WARP leg's own scan-aware ready budget).
    final outerBudget = _remainingUntil(windowEnd) ??
        readyBudget(leg, scanSpeed: config.scanSpeed);
    final outerEnd = DateTime.now().add(outerBudget);
    var greeted = false;
    while (DateTime.now().isBefore(outerEnd)) {
      if (_stale(gen)) return null;
      if (await TorExe.socks5GreetingOk(warpPort)) {
        greeted = true;
        break;
      }
      final failure = _pollAetherJobOnce();
      if (failure != null) return ('coreExited', failure);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (_stale(gen)) return null;
    if (!greeted) {
      return (
        'endToEndProbeFailed',
        'the WARP leg on 127.0.0.1:$warpPort never answered a SOCKS5 '
            'greeting within ${outerBudget.inSeconds} s',
      );
    }

    // 3. a real egress check through the WARP leg (cloudflare trace).
    final left = outerEnd.difference(DateTime.now());
    final warp = await _probeUntilReadyFollowingCore(
      gen,
      warpPort,
      budget: left > const Duration(seconds: 1)
          ? left
          : const Duration(seconds: 1),
      deadline: windowEnd,
    );
    if (_stale(gen)) return null;
    if (warp == null) {
      return _coreFailureDuringStart != null
          ? ('coreExited', _coreFailureDuringStart!)
          : (
              'endToEndProbeFailed',
              'the WARP leg under Tor carried no traffic through '
                  '127.0.0.1:$warpPort within ${outerBudget.inSeconds} s'
                  '${_probeLastErrorKind == null ? '' : ' — last attempt: $_probeLastErrorKind'}',
            );
    }
    _coreLogLine(
      '[tor.exe] WARP leg ready (exit ${warp.exitIp ?? '?'}, '
      '${warp.pingMs} ms) — starting tor.exe',
    );

    // 4. tor.exe + its generated torrc.
    final sep = Platform.pathSeparator;
    final exe = torPath ??
        '${File(Platform.resolvedExecutable).parent.path}${sep}tor.exe';
    if (!File(exe).existsSync()) {
      return (
        'torExeMissing',
        'tor.exe is not installed beside aethone.exe ($exe) — reinstall '
            'AETHONE',
      );
    }
    final exeDir = File(exe).parent.path;
    String? dataDir;
    try {
      final base = Platform.isWindows ? filesDir.replaceAll('/', sep) : filesDir;
      final preferred = Directory('$base${sep}aether${sep}tor-exe')
        ..createSync(recursive: true);
      dataDir = TorExe.asciiSafePath(preferred.path);
      if (dataDir == null) {
        // A non-ASCII profile path without an 8.3 alias: tor.exe's ANSI
        // file APIs cannot open it — use the machine-wide app data dir
        // (the app runs elevated, so it is writable).
        final pd = Platform.environment['ProgramData'] ?? r'C:\ProgramData';
        final fallback = Directory('$pd${sep}AETHONE${sep}tor-exe')
          ..createSync(recursive: true);
        dataDir = TorExe.asciiSafePath(fallback.path);
      }
    } catch (e) {
      return ('torExeFailed', 'the tor.exe data directory failed: $e');
    }
    if (dataDir == null) {
      return (
        'torExeFailed',
        'no ASCII-safe directory for tor.exe data (profile path has no 8.3 '
            'alias)',
      );
    }
    String? geo(String name) {
      final f = File('$exeDir${sep}tor$sep$name');
      return f.existsSync() ? TorExe.asciiSafePath(f.path) : null;
    }

    final geoip = geo('geoip');
    final geoip6 = geo('geoip6');
    final exitPick = TorRc.exitCountryCode(_nonAuto(config.torLocation));
    if (exitPick != null && geoip == null) {
      _coreLogLine(
        '[tor.exe] exit country ${exitPick.toUpperCase()} ignored: the '
        'GeoIP file is missing',
      );
    } else if (exitPick != null) {
      _coreLogLine(
        '[tor.exe] exit pinned to ${exitPick.toUpperCase()} '
        '(ExitNodes, StrictNodes 1)',
      );
    }
    if (config.coreSettings.torBridges == TorBridgePolicy.custom) {
      _coreLogLine(
        '[tor.exe] custom Tor bridges are ignored in Tor over WARP: tor.exe '
        'rides the WARP leg directly',
      );
    }
    final creds = TunnelProbe.sessionCredentials;
    final torrc = TorRc.build(TorExeSettings(
      socksPort: torPort,
      upstreamSocksPort: warpPort,
      dataDir: dataDir,
      geoipFile: geoip,
      geoip6File: geoip6,
      exitCountry: exitPick,
      upstreamUsername: creds?.username,
      upstreamPassword: creds?.password,
      logLevel: TorExe.torrcLogLevel(
        core: config.coreSettings.logLevel,
        tor: config.coreSettings.torLog,
      ),
    ));
    final torrcPath = '$dataDir${sep}torrc';
    final defaultsPath = '$dataDir${sep}torrc-defaults';
    try {
      File(torrcPath).writeAsStringSync(torrc, flush: true);
      File(defaultsPath).writeAsStringSync('', flush: true);
    } catch (e) {
      return ('torExeFailed', 'the torrc could not be written: $e');
    }
    if (_stale(gen)) return null;

    final runner = _torExe = TorExeRunner(
      executable: exe,
      arguments: TorExe.commandArgs(
        torrcPath: torrcPath,
        defaultsPath: defaultsPath,
      ),
      log: _coreLogLine,
      starter: debugTorStarter,
      stallTimeout: debugTorStall ?? const Duration(seconds: 75),
    );
    var budget = debugTorBudget ?? TorExeRunner.defaultBudget;
    final remaining = _remainingUntil(windowEnd);
    if (remaining != null && remaining < budget) budget = remaining;
    var listenerMisses = 0;
    final failure = await runner.run(
      cancelled: () => _stale(gen),
      outerFailure: () async {
        final job = _pollAetherJobOnce();
        if (job != null) return job;
        if (await TunnelProbe.isListenerReady(warpPort)) {
          listenerMisses = 0;
          return null;
        }
        return ++listenerMisses >= 2
            ? 'the WARP listener 127.0.0.1:$warpPort stopped accepting'
            : null;
      },
      budget: budget,
    );
    if (_stale(gen)) return null;
    if (failure != null) return ('torBootstrapFailed', failure);
    return null;
  }

  Future<String?> _armLoopbackGate(bool tunnel) async {
    TunnelProbe.sessionCredentials = null;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'loopbackGate',
        {'tunnel': tunnel},
      );
      if (raw == null) return null;
      final file = raw['file'];
      final user = raw['user'];
      final secret = raw['secret'];
      if (file is String && user is String && secret is String) {
        TunnelProbe.sessionCredentials = SocksCredentials(user, secret);
        return file;
      }
      // {'error': …}: the gate could not be armed — the cores start
      // unguarded and the shield status reports their listeners exposed.
      debugPrint('loopback gate not armed: ${raw['error']}');
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('loopback gate not armed: ${e.message}');
      return null;
    }
  }

  Future<String?> _startLantern(
    String filesDir, {
    String? socksAuthFile,
    int? port,
    String upstream = '',
  }) async {
    _lanternFailure = null;
    // Round 28 — the routing area reaches Lantern: the session's rules file
    // (country profile + the user's own block/direct lists) rides the start
    // and the sidecar's routed front enforces it (routefront.go). Best-effort
    // like the Aether file: a missing profile must never stop a connect.
    String? routesFile;
    try {
      final config = _config;
      routesFile = await materializeLanternRoutes(
        filesDir: filesDir,
        region: config?.routingRegion,
        routeBlock: config?.coreSettings.routeBlock ?? '',
        routeDirect: config?.coreSettings.routeDirect ?? '',
      );
    } catch (error) {
      debugPrint('lantern routes skipped: $error');
    }
    try {
      await _channel.invokeMethod<void>('lanternStart', {
        'routesFile': routesFile ?? '',
        'port': port ?? TransportModes.lantern.socksEndpoint.port,
        // v1.2 «Lantern over WARP» — the WARP listener every Radiance dial
        // is chained through (`--upstream-socks`); '' = standalone Lantern.
        'upstream': upstream,
        'dataDir': '$filesDir/lantern',
        'locale': PlatformDispatcher.instance.locale.toLanguageTag(),
        'connectTimeout': _config?.coreSettings.lanternConnectSecs ?? 180,
        // v1.0.2 — country-first connect: the sidecar starts ON the pick
        // (never AUTO first, then a switch). Empty = automatic.
        'location': _lanternPickArg(),
        // r32 — the loopback gate's secret FILE when the walk armed one
        // (Windows reads it here; Android reads LoopbackSession itself and
        // ignores the key). Empty = no session auth.
        'socksAuthFile': socksAuthFile ?? '',
      });
    } on PlatformException catch (e) {
      return '${e.code}: ${e.message}';
    } on MissingPluginException {
      return 'the aethone/engine platform channel has no lanternStart '
          'in this build';
    }
    _lanternActive = true;
    _watchLantern();
    return null;
  }

  /// Polls the sidecar's liveness once a second so the SYNCHRONOUS
  /// [_pollCoreOnce] (listener wait + probe loop) can follow it.
  ///
  /// SDM phase 2 battery audit: once the session reaches its steady state
  /// ([_startTicker]) the stats tick checks the same liveness every 5 s, so
  /// the watch drops to that cadence instead of a platform-channel call
  /// every second for the whole (often screen-off) session.
  void _watchLantern({Duration every = const Duration(seconds: 1)}) {
    _lanternWatch?.cancel();
    _lanternWatch = Timer.periodic(every, (_) async {
      if (!_lanternActive) return;
      final failure = await _lanternExitReason();
      if (failure != null) {
        _lanternFailure = failure;
        _lanternWatch?.cancel();
        _lanternWatch = null;
      }
    });
  }

  /// null while the sidecar runs; its exit description once it died.
  Future<String?> _lanternExitReason() async {
    try {
      final st =
          await _channel.invokeMethod<Map<Object?, Object?>>(
            'lanternStatus',
          ) ??
          const {};
      if (st['running'] == true) return null;
      final code = st['exitCode'];
      final tail = (st['lastLine'] as String?)?.trim() ?? '';
      return 'the Lantern core exited (code: $code)'
          '${tail.isEmpty ? '' : ' — $tail'}';
    } on PlatformException catch (e) {
      return 'lanternStatus failed: ${e.message}';
    } on MissingPluginException {
      return null;
    }
  }

  /// One request on the sidecar's token-guarded loopback control socket
  /// (the platform side owns the port + token). Returns the decoded
  /// response (`ok`, `status`, `error`, `data`), or null when the sidecar
  /// is not reachable.
  Future<Map<String, Object?>?> _lanternControl(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    try {
      final raw = await _channel.invokeMethod<String>('lanternControl', {
        'method': method,
        'path': path,
        if (body != null) 'body': jsonEncode(body),
      });
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      return decoded is Map<String, Object?> ? decoded : null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// The `/servers` snapshot's server entries (tag, country_code, ping).
  static List<Map<String, Object?>> _lanternServers(Map<String, Object?>? r) {
    final data = r?['data'];
    if (data is! Map) return const [];
    final servers = data['servers'];
    if (servers is! List) return const [];
    return [
      for (final e in servers)
        if (e is Map<String, Object?>) e,
    ];
  }

  /// The sidecar's `--location` value: the upper-case pick, or '' for AUTO.
  String _lanternPickArg() {
    final pick = _config?.lanternLocation ?? LocationWheelPolicy.autoCode;
    return pick == LocationWheelPolicy.autoCode || pick.length != 2
        ? ''
        : pick.toUpperCase();
  }

  /// v1.0.2 — every country Lantern has announced to this device (the
  /// sidecar's remembered catalog), plus the live servers' countries.
  @visibleForTesting
  static List<String> lanternCountriesOf(Map<String, Object?>? reply) {
    final out = <String>{};
    for (final srv in _lanternServers(reply)) {
      final cc = srv['country_code'];
      if (cc is String && cc.length == 2) out.add(cc.toLowerCase());
    }
    final data = reply?['data'];
    final locs = data is Map ? data['locations'] : null;
    if (locs is List) {
      for (final l in locs) {
        final cc = l is Map ? l['country_code'] : null;
        if (cc is String && cc.length == 2) out.add(cc.toLowerCase());
      }
    }
    return out.toList()..sort();
  }

  /// The country the live Lantern session actually exits through: the
  /// pinned server's (or the auto-selected one's) country, from /servers.
  static String? _lanternActiveCountry(Map<String, Object?>? reply) {
    final data = reply?['data'];
    if (data is! Map) return null;
    final selected = data['selected'];
    final current = data['current'];
    final tag = selected is String && selected.isNotEmpty
        ? selected
        : (current is String ? current : '');
    if (tag.isEmpty) return null;
    for (final srv in _lanternServers(reply)) {
      if (srv['tag'] == tag) {
        final cc = srv['country_code'];
        return cc is String && cc.length == 2 ? cc.toLowerCase() : null;
      }
    }
    return null;
  }

  /// Post-connect: publish Lantern's live country set, then honor the
  /// user's Lantern location pick (AUTO keeps Radiance's own ranking).
  Future<void> _lanternAfterConnect(int gen) async {
    final reply = await _lanternControl('GET', '/servers');
    if (_stale(gen) || !_lanternActive) return;
    final countries = lanternCountriesOf(reply);
    if (countries.isNotEmpty) _emit(EngineLanternServers(countries));
    // v1.2.1 — «WARP over Lantern»: the pick already rode `--location`
    // at start; a post-connect server switch would cut the WARP carrier,
    // and the session's exit is WARP, not this Lantern server.
    if (_lanternHybridSession == ProtocolId.lanternReverse) return;
    final pick = _config?.lanternLocation ?? LocationWheelPolicy.autoCode;
    final active = _lanternActiveCountry(reply);
    if (pick != LocationWheelPolicy.autoCode && active != pick) {
      // The sidecar connected country-first; this only runs when Lantern
      // had no server there in time (it then asks for one and switches).
      await _selectLanternLocation(pick);
    } else if (active != null) {
      _emit(EngineExitCountryResolved(active));
    }
  }

  Future<void> _selectLanternLocation(String code) async {
    // v1.0.2 — a country-level pick: the sidecar sets Lantern's preferred
    // location, asks for a server there when the current config has none,
    // then switches (the sidecar ranks the servers there).
    final r = await _lanternControl('POST', '/select-country', {
      'country': code == LocationWheelPolicy.autoCode ? '' : code.toUpperCase(),
    });
    final countries = lanternCountriesOf(r);
    if (countries.isNotEmpty) _emit(EngineLanternServers(countries));
    if (r?['ok'] != true) {
      _emit(EngineLogLine(
        'warn',
        'Lantern offers no server in "$code" right now — keeping the '
            'current server (${r?['error'] ?? 'no reply'})',
      ));
      return;
    }
    final active = _lanternActiveCountry(r);
    if (active != null) _emit(EngineExitCountryResolved(active));
  }

  /// v1.1.0 — hybrid routing: replaces the rules of the LIVE routed tunnel
  /// (HybridRouter.update). Returns the engine's applied status with `ok`
  /// / `error`; null when no platform answers.
  Future<Map<String, Object?>?> applyHybridRouting(
    ProtocolId profile,
    List<HybridRule> rules,
  ) async {
    final policy = HybridRouting.policyJson(profile, rules, portOffset: portOffset);
    if (policy == null) return null;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'hybridRoutingUpdate',
        {'policy': policy},
      );
      return raw?.map((k, v) => MapEntry(k.toString(), v));
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.code};
    } on MissingPluginException {
      return null;
    }
  }

  /// v1.1.0 — the native engine's applied routing state.
  Future<Map<String, Object?>?> hybridRoutingStatus() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>('hybridRoutingStatus');
      return raw?.map((k, v) => MapEntry(k.toString(), v));
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// v1.1.0 — an installed app's real launcher icon (PNG bytes).
  static Future<Uint8List?> appIcon(String packageName) async {
    try {
      return await _channel.invokeMethod<Uint8List>('appIcon', {'package': packageName});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Lantern — re-applies the Lantern location pick to a LIVE Lantern
  /// session (the sidecar switches servers without a reconnect).
  Future<void> applyLanternLocation(String code) async {
    if (!_lanternActive) return;
    if (_lanternHybridSession == ProtocolId.lanternReverse) return;
    await _selectLanternLocation(code);
  }

  /// v1.2 — the platform reports the sidecar RUNNING (an explicit yes;
  /// no platform / no answer is "no").
  Future<bool> _lanternRunning() async {
    try {
      final st = await _channel.invokeMethod<Map<Object?, Object?>>(
        'lanternStatus',
      );
      return st?['running'] == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  // ---- v1.2 Lantern ⇄ WARP hybrids --------------------------------------

  /// The Lantern hybrid of the session being built / running (null for
  /// every other protocol). Drives [_hardCleanup]'s chain order.
  ProtocolId? _lanternHybridSession;

  /// The sidecar's listener (1822; displaced in tests like every port).
  int get _lanternPort => TransportModes.lantern.socksEndpoint.port + portOffset;

  /// The hybrid's NON-session listener (both must be free before a new
  /// session binds): «Lantern over WARP» serves 1822, so 1819 is the other;
  /// «WARP over Lantern» serves 1819, so 1822 is.
  int _lanternHybridOtherPort(ProtocolId hybrid) =>
      hybrid == ProtocolId.lanternChain
          ? TransportModes.masque.socksEndpoint.port + portOffset
          : _lanternPort;

  /// v1.2 «Lantern over WARP», steps 2-4 of the chain (step 1, the Aether
  /// job, was started by the walk): WARP serving 1819 → a real egress probe
  /// through 1819 (the WARP data path exists) → the sidecar started with
  /// `--upstream-socks 127.0.0.1:1819`. Returns null when the sidecar is
  /// starting on a proven WARP, else the (code, detail) to fail with. A
  /// failure leaves the cleanup to the caller (both processes stop).
  Future<(String, String)?> _bringUpWarpForLantern(
    int gen, {
    required ProtocolId leg,
    required EngineConfigSource config,
    required String filesDir,
    String? gateFile,
    DateTime? windowEnd,
  }) async {
    final warpPort = TransportModes.masque.socksEndpoint.port + portOffset;
    _coreLogLine(
      '[lantern-hybrid] Lantern over WARP: WARP first on 127.0.0.1:$warpPort, '
      'then Lantern chained through it on 127.0.0.1:$_lanternPort',
    );
    final listening = await _waitForListenerFollowingCore(
      gen,
      warpPort,
      timeout: _remainingUntil(windowEnd) ?? _listenerBudget,
    );
    if (_stale(gen)) return null;
    if (!listening) {
      return _coreFailureDuringStart != null
          ? ('coreExited', _coreFailureDuringStart!)
          : (
              'engineStartTimeout',
              'the WARP leg under Lantern did not serve 127.0.0.1:$warpPort '
                  'within $_listenerBudget',
            );
    }
    final budget = _remainingUntil(windowEnd) ??
        readyBudget(leg, scanSpeed: config.scanSpeed);
    final warp = await _probeUntilReadyFollowingCore(
      gen,
      warpPort,
      budget: budget,
      deadline: windowEnd,
    );
    if (_stale(gen)) return null;
    if (warp == null) {
      return _coreFailureDuringStart != null
          ? ('coreExited', _coreFailureDuringStart!)
          : (
              'endToEndProbeFailed',
              'the WARP leg under Lantern carried no traffic through '
                  '127.0.0.1:$warpPort within ${budget.inSeconds} s'
                  '${_probeLastErrorKind == null ? '' : ' — last attempt: $_probeLastErrorKind'}',
            );
    }
    _coreLogLine(
      '[lantern-hybrid] WARP ready (exit ${warp.exitIp ?? '?'}, '
      '${warp.pingMs} ms) — starting Lantern with --upstream-socks '
      '127.0.0.1:$warpPort',
    );
    final started = await _startLantern(
      filesDir,
      socksAuthFile: gateFile,
      port: _lanternPort,
      upstream: '127.0.0.1:$warpPort',
    );
    if (_stale(gen)) {
      await _stopLantern();
      return null;
    }
    if (started != null) return ('lanternStartFailed', started);
    return null;
  }

  /// v1.2 «WARP over Lantern», step 1: the sidecar (standalone, no
  /// upstream) up and PROVEN — its 1822 listener serving and an end-to-end
  /// probe answered through it — before the Aether core is started with
  /// AETHER_UPSTREAM pointing at it. Returns null when Lantern carries
  /// traffic, else the (code, detail) to fail with.
  Future<(String, String)?> _bringUpLanternCarrier(
    int gen, {
    String? gateFile,
    DateTime? windowEnd,
  }) async {
    final port = _lanternPort;
    final paths = await _paths();
    if (_stale(gen)) return null;
    _coreLogLine(
      '[lantern-hybrid] WARP over Lantern: Lantern first on 127.0.0.1:$port, '
      'then the WARP leg dialled through it',
    );
    final started = await _startLantern(
      paths.filesDir,
      socksAuthFile: gateFile,
      port: port,
    );
    if (_stale(gen)) {
      await _stopLantern();
      return null;
    }
    if (started != null) return ('lanternStartFailed', started);
    final listening = await _waitForListenerFollowingCore(
      gen,
      port,
      timeout: _remainingUntil(windowEnd) ?? _lanternListenerBudget,
    );
    if (_stale(gen)) return null;
    if (!listening) {
      return _coreFailureDuringStart != null
          ? ('coreExited', _coreFailureDuringStart!)
          : (
              'engineStartTimeout',
              'the Lantern carrier did not serve 127.0.0.1:$port within '
                  '$_lanternListenerBudget',
            );
    }
    final budget = _remainingUntil(windowEnd) ?? const Duration(seconds: 90);
    final probe = await _probeUntilReadyFollowingCore(
      gen,
      port,
      budget: budget,
      deadline: windowEnd,
    );
    if (_stale(gen)) return null;
    if (probe == null) {
      return _coreFailureDuringStart != null
          ? ('coreExited', _coreFailureDuringStart!)
          : (
              'endToEndProbeFailed',
              'the Lantern carrier under WARP carried no traffic through '
                  '127.0.0.1:$port within ${budget.inSeconds} s'
                  '${_probeLastErrorKind == null ? '' : ' — last attempt: $_probeLastErrorKind'}',
            );
    }
    _coreLogLine(
      '[lantern-hybrid] Lantern carrier ready (exit ${probe.exitIp ?? '?'}, '
      '${probe.pingMs} ms) — starting the WARP leg through it',
    );
    return null;
  }

  Future<void> _stopLantern() async {
    _lanternWatch?.cancel();
    _lanternWatch = null;
    final wasActive = _lanternActive;
    _lanternActive = false;
    _lanternFailure = null;
    if (!wasActive && !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('lanternStop');
    } on PlatformException {
      // already stopped
    } on MissingPluginException {
      // no platform (tests)
    }
  }

  // ---- durable job id (v4.26 — isolate-restart hardening) ------------------

  /// Records the live job id on the PROCESS side (the Kotlin companion
  /// outlives the Dart isolate). Best-effort: an older platform build
  /// simply keeps none, and this lifetime's in-memory id still works.
  Future<void> _recordCoreJob() async {
    final id = _jobId;
    if (id == null) return;
    try {
      await _channel.invokeMethod<void>('setCoreJob', {'job': id});
    } on PlatformException {
      // older platform — ignore
    } on MissingPluginException {
      // no platform (tests) — ignore
    }
  }

  /// Clears the process-side job id (the job is cancelled/dead).
  Future<void> _clearCoreJob() async {
    try {
      await _channel.invokeMethod<void>('clearCoreJob');
    } on PlatformException {
      // older platform — ignore
    } on MissingPluginException {
      // no platform (tests) — ignore
    }
  }

  /// Adopts the process-side job id after an isolate restart. The Rust job
  /// registry is process-scoped: a core the DEAD isolate spawned is still
  /// running (listener bound, WARP session up) while the fresh adapter had
  /// no id — a disconnect then cancelled NOTHING, the orphan kept the SOCKS
  /// port bound and the NEXT connect died on «address already in use»
  /// until the app was force-closed (owner round 4: «باید اپ رو کلا بندی
  /// تا اتصال تونل قطع بشه»). Only called once a LIVE listener proved the
  /// core really is alive (a restarted process has an empty registry).
  Future<void> _adoptDurableJob() async {
    if (_jobId != null) return;
    try {
      final reply =
          await _channel.invokeMethod<Map<Object?, Object?>>('getCoreJob');
      final id = (reply?['job'] as num?)?.toInt();
      if (id == null || id <= 0) return;
      _jobId = id;
      // The core handle: tests inject a factory; production re-opens the
      // (process-global) library. A failure here keeps the id adopted —
      // the next connect's port-free wait still honors the live listener.
      _core ??= _coreFactory == null ? AetherCore.open() : _coreFactory();
    } on PlatformException {
      // older platform — nothing to adopt
    } on MissingPluginException {
      // no platform (tests) — nothing to adopt
    } on AetherFfiException {
      // no embedded library in this build — keep the id, drop the handle
    }
  }


  // ---- Security Phase 1.2 × IAPE: revocation-aware intent ------------------

  /// True while [i] is still the adapter's live, un-revoked intent.
  bool _intentLive(_VpnIntent? i) =>
      i != null && identical(i, _intent) && !i.revoked;

  /// A native `down` that means Android no longer lets AETHONE hold the VPN
  /// (not a protocol, network or engine failure): the start gate refused a
  /// start that predates a revoke ("revoked"), or establish() returned null
  /// ("establish-failed": not the prepared owner / consent gone — AOSP
  /// Vpn.establish; never transient, Phase 1.2 §B).
  static bool _isOwnershipLossDown(String? event, Map<Object?, Object?>? args) {
    if (event != 'down') return false;
    final r = args?['reason'];
    return r == 'revoked' || r == 'establish-failed';
  }

  /// Routes a revoke / ownership-loss event to the intent it concerns.
  /// Returns true when the event was consumed as the end of the intent.
  bool _onRevokeEvent(String event, Map<Object?, Object?>? args, int? session) {
    final intent = _intent;
    if (intent == null) return false;
    if (intent.revoked) return true; // already terminal: nothing more to do
    final count = (args?['revocations'] as num?)?.toInt();
    final bool concernsIntent;
    if (event == 'revoked' && count != null && intent.token != null) {
      // Exact: the revoke happened after the intent was minted. A late
      // revoke of an older intent (count <= token) is stale by definition:
      // the newer intent was requested after it.
      concernsIntent = count > intent.token!;
    } else {
      // Older native half (no count) / the first round-trip not done yet /
      // a `down`: the session stamp decides. The current stamp — live,
      // starting or held between two candidates — concerns this intent.
      // A session adopted after an isolate restart has its own stamp.
      concernsIntent =
          session == null || session == _tunnelSession || intent.adopted;
    }
    if (!concernsIntent) return false;
    if (event == 'revoked') {
      _onOwnershipLost(intent, code: 'tunnelRevoked', reason: 'revoked');
    } else {
      final r = args?['reason'] as String? ?? 'revoked';
      _onOwnershipLost(
        intent,
        code: r == 'revoked' ? 'tunnelRevoked' : 'vpnConsentLost',
        reason: r,
      );
    }
    return true;
  }

  /// Decision 1 — dismisses the system VPN consent dialog this app opened
  /// (MainActivity.cancelVpnConsent → finishActivity). An older native half
  /// without the method leaves the dialog up; its answer is ignored anyway.
  Future<void> _cancelVpnConsent() async {
    try {
      await _channel.invokeMethod<void>('cancelVpnConsent');
    } on PlatformException {
      // nothing to dismiss
    } on MissingPluginException {
      // older native half / no platform (tests)
    }
  }

  /// Android took the VPN away from [intent] (revoke / takeover / Settings
  /// disconnect / consent gone). TERMINAL for everything automatic that
  /// belongs to the intent:
  ///  * the active walk (any candidate, any wait: tunnel-up, permission,
  ///    network/captive, probe, port-free) is superseded at once — the
  ///    generation bump makes every await of it return silently;
  ///  * no next candidate, no network retry, no failover → no prepare();
  ///  * nothing is LEARNED (no attempt, breaker, ranking or success-p
  ///    update; the session record skips its truncated length) — the
  ///    diagnostics record it apart as a revocation;
  ///  * the core and the service are torn down (no hold: another VPN owns
  ///    the network) and the session ends `failed(tunnelRevoked)` — never
  ///    connected, never blocking.
  /// A user disconnect in flight owns the terminal state instead.
  void _onOwnershipLost(
    _VpnIntent intent, {
    required String code,
    required String reason,
  }) {
    if (intent.revoked) return;
    intent.revoked = true;
    // Audit D12: a revoke ends the AHRE session too — the supervisor must
    // never re-dial behind a VPN the user gave to another app.
    if (_ahreSup != null) {
      _ahreSup!.on(
        SupervisorEvent(
          SupervisorEventKind.revoked,
          _ahreNow(),
        ),
      );
    }
    _ahreEnd();
    if (identical(_consentIntent, intent)) {
      // Decision 1: our consent dialog is up — the revoke ends the intent
      // now; the dialog is dismissed so a later tap on it cannot take the
      // VPN from the app the user chose (best effort: a tap that wins the
      // race reaches only a dead intent).
      _consentIntent = null;
      unawaited(_cancelVpnConsent());
    }
    _tunnelAlive = false;
    _tunnelDownReason = reason;
    final walking = _connecting;
    final live = walking ||
        _iapeSession != null ||
        _jobId != null ||
        _tornDownTunnelSession != _tunnelSession;
    if (_tunnelUp != null && !_tunnelUp!.isCompleted) {
      _tunnelUp!.complete(false);
    }
    if (_permissionAnswer != null && !_permissionAnswer!.isCompleted) {
      _permissionAnswer!.complete(false);
    }
    final diag = _liveDiag;
    if (diag != null && identical(_iape.diagnostics.current, diag)) {
      _iape.diagnostics.revoked(reason);
    }
    _iape
      ..livePick = null
      ..liveReason = null;
    if (_disconnecting || !live) {
      _lifecycle('ownership-lost', source: reason, stale: true,
          reason: _disconnecting ? 'disconnect-owns-terminal' : 'no-live-session');
      return;
    }
    // Core Lifecycle Phase 1: the session this teardown ends, captured now.
    final ts = _tunnelSession;
    final gen = ++_walkGeneration;
    _lifecycle('terminal', source: 'ownership-lost', reason: code);
    _connecting = false;
    _ticker?.cancel();
    _ticker = null;
    _tickerGeneration = null;
    _debugLog('VPN ownership lost ($reason) — the ${walking ? 'walk' : 'session'} '
        'ends here; nothing automatic may re-prepare');
    late final Future<void> teardown;
    teardown = () async {
      try {
        await _iapeEndSession(unexpected: true, revoked: true);
        // A full stop: a hold is impossible (and pointless) once another
        // VPN owns the network; native stop paths never call prepare().
        await _hardCleanup(
            stopReason: 'user', tunnelSession: ts, source: 'ownership-lost');
      } finally {
        if (identical(_terminalTeardown, teardown)) _terminalTeardown = null;
        if (!_stale(gen)) {
          _emitFail(
            code,
            // decision 2: never names another app — AETHONE cannot know who
            // took the VPN (another VPN app, Settings, consent withdrawn)
            code == 'tunnelRevoked'
                ? 'Android revoked AETHONE\'s VPN (permission or ownership '
                    'changed); the automatic operation stopped'
                : 'Android no longer lets AETHONE hold the VPN ($reason); '
                    'the automatic operation stopped',
          );
        }
      }
    }();
    _terminalTeardown = teardown;
    // Decision 4 — one notice per session, only for a revoke that really
    // ended a live session of the CURRENT intent (stale / duplicate events
    // and a user disconnect returned above). Started after the teardown so
    // the cleanup never waits on it; it requests no permission and can
    // never reconnect (tapping the notification only opens the app).
    unawaited(_revokeNotice.notify(intent));
  }

  /// Phase 1.2 × IAPE finalization (§5, core after tunnel down) — the VPN
  /// service of the LIVE session went down while connected without Dart
  /// asking for it (e.g. the notification / tile / widget Disconnect whose
  /// Dart answer missed the 600 ms native fallback, the system destroying
  /// the service, a failed engine stop). Before, this branch only dropped
  /// `_jobId`: the in-process core job kept running with its SOCKS listener
  /// bound, a Lantern sidecar kept running, the durable job id survived for
  /// a later isolate to adopt, the IAPE session stayed open (an in-flight
  /// recovery could still fail over → a new walk → prepare()), and the
  /// next connect's cleanup had no job id left to cancel (two cores racing
  /// for the port). Now the session ends for real: generation bump (every
  /// await of the old session returns silently), IAPE session closed (no
  /// failover), and the same full cleanup a terminal failure runs —
  /// `_hardCleanup('failure')`: core cancel + free, sidecar stop, durable
  /// job cleared, service stop (kill switch / lockdown may keep a blocking
  /// hold). The failure is surfaced at once, as before; a new explicit
  /// connect waits for the cleanup. Not a revocation: learning is unchanged
  /// (the drop is a real session end) and no ownership state is touched.
  void _onTunnelLostWhileConnected(String reason) {
    _ticker?.cancel();
    _ticker = null;
    _tickerGeneration = null;
    // Core Lifecycle Phase 1: the session this teardown ends, captured now.
    final ts = _tunnelSession;
    ++_walkGeneration;
    _lifecycle('terminal', source: 'tunnel-lost', reason: reason);
    final session = _iapeSession;
    if (session != null) session.recovering = true; // no transient grace
    _emitFail('tunnelDown', reason);
    _debugLog('tunnel lost while connected ($reason) — the core and its '
        'sidecars are stopped; nothing automatic restarts it');
    late final Future<void> teardown;
    teardown = () async {
      try {
        await _iapeEndSession(unexpected: true);
        await _hardCleanup(
            stopReason: 'failure', tunnelSession: ts, source: 'tunnel-lost');
      } finally {
        if (identical(_terminalTeardown, teardown)) _terminalTeardown = null;
      }
    }();
    _terminalTeardown = teardown;
  }

  // ---- platform → Dart -----------------------------------------------------

  Future<void> _onPlatformCall(MethodCall call) async {
    switch (call.method) {
      case 'onTunnelEvent':
        final args = (call.arguments as Map?)?.cast<Object?, Object?>();
        // v4.21 — session filter: events from a service instance of an
        // OLDER tunnel session are dropped. A stale instance being torn
        // down after a quick reconnect used to deliver a late
        // `down/destroy` that failed the NEW walk (owner device-test
        // «در حالت تونل … tunnelStartFailed / destroy»). Events without a
        // session stamp (older platform builds) stay accepted.
        final session = args?['session'];
        final event = args?['event'] as String?;
        // Security Phase 1.2 × IAPE — a revoke is judged against the INTENT
        // (native revocation count vs the intent's token), not only the
        // session stamp: the revoke of a hold between two Auto candidates
        // or of a start still in flight carries an older/newer stamp, and
        // the v4.26 'torn down by us' rule must never swallow it.
        if (event == 'revoked' || _isOwnershipLossDown(event, args)) {
          final consumed =
              _onRevokeEvent(event!, args, session is int ? session : null);
          if (event == 'revoked' || consumed) return;
        }
        if (session is int && session != _tunnelSession) return;
        switch (event) {
          case 'up':
            _tunnelAlive = true;
            if (_tunnelUp != null && !_tunnelUp!.isCompleted) {
              _tunnelUp!.complete(true);
            }
          case 'down':
            // v4.20 — keep the platform's own reason (establish-failed,
            // start-threw:<Ex>, destroy…) for the failed screen, and track
            // the leg's liveness for the walk's post-probe honesty check.
            _tunnelAlive = false;
            _tunnelDownReason = (args?['reason'] as String?) ?? event;
            if (_tunnelUp != null && !_tunnelUp!.isCompleted) {
              _tunnelUp!.complete(false);
            }
            // v4.26 — a teardown WE initiated (user disconnect / walk
            // cleanup / engine death): the service's onDestroy fires
            // whenever the system processes the stop — often AFTER the
            // disconnect already finished. That expected event must never
            // surface as a failure; the disconnect owns the terminal state
            // (owner round 4: a clean disconnect used to flip the UI to
            // `failed(tunnelDown: destroy)` a moment later).
            if (session is int && session == _tornDownTunnelSession) {
              break;
            }
            // A tunnel that goes down while connected is surfaced
            // immediately instead of waiting for the next health probe.
            if (!_connecting && !_disconnecting) {
              _onTunnelLostWhileConnected(
                _tunnelDownReason ?? 'the VPN service went down',
              );
            }
          case 'permission':
            _permissionRevocations = (args?['revocations'] as num?)?.toInt();
            if (_permissionAnswer != null && !_permissionAnswer!.isCompleted) {
              _permissionAnswer!.complete(args?['granted'] == true);
            } else if (args?['granted'] == true &&
                (_intent?.revoked ?? false)) {
              // Decision 3 — a consent grant that lands AFTER the revoke
              // made the intent terminal (a tap that raced the dismissal).
              // It revives nothing: no answer slot is armed, the intent
              // stays revoked, its token is never re-minted, and nothing
              // here calls prepare()/startVpn()/establish(). Android may
              // still have moved VPN ownership to AETHONE when the user
              // tapped OK (the other VPN then lost its tunnel while AETHONE
              // creates none): that is recorded for Diagnostics only —
              // never an automatic retake, never giving ownership back.
              _iape.diagnostics.lateGrantAfterRevoke();
              _debugLog('late VPN consent grant after the revoke — ignored '
                  '(Android may have moved VPN ownership; no tunnel, no '
                  'retake)');
            }
        }
      default:
        // v4.40 — the desktop window/tray events (no payload; the bridge
        // owns the decision logic). Unknown methods stay an error.
        if (call.method == 'onWindowCloseRequested') {
          onWindowCloseRequested?.call();
          return;
        }
        if (call.method == 'onTrayToggleConnection') {
          onTrayToggleConnection?.call();
          return;
        }
        if (call.method == 'onNotificationDisconnect') {
          onNotificationDisconnect?.call();
          return;
        }
        // Security Phase 1 (C + E) — the VPN service's settled change of
        // the physical network (no addresses; flags + transport only).
        if (call.method == 'onNetworkEvent') {
          final args = (call.arguments as Map?)?.cast<Object?, Object?>();
          if (args != null) _net.onPlatformEvent(args);
          return;
        }
        if (call.method == QuickConnectContract.pokeMethod) {
          onQuickConnect?.call();
          return;
        }
        throw MissingPluginException(
          'unknown aethone/engine method: ${call.method}',
        );
    }
  }

  /// If the Flutter engine was restarted while a foreground service kept
  /// the session alive, resume the honest state instead of showing
  /// `disconnected` while the device is actually tunnelled/proxied.
  /// v4.19 (#7): BOTH holders are recognized — AethoneVpnService (tunnel)
  /// and CoreHoldService (proxy) — so re-entering the app after swiping it
  /// away shows the TRUE state (owner: «وقتی وارد اپ میشم مجدد میره رو حالت
  /// اتصال مجدد»). Proxy resume relies on the in-process core still
  /// listening on the held port (same process — CoreHoldService kept it
  /// alive); if the listener is gone the session is honestly dead.
  ///
  /// v4.26 hardening (owner round 4 — the «تونل فعاله» complaints after
  /// reopening the app):
  ///  * the resume runs under the WALK GENERATION — any user action
  ///    supersedes it (the old code could emit its starting/connected walk
  ///    INTO a user-initiated one and fail the machine with
  ///    illegalTransition, or stop a JUST-STARTED service mid-walk);
  ///  * `_activeMode`/`_activePort` are set BEFORE the (up to 20 s) probe —
  ///    a disconnect during the probe used to stop the WRONG holder (the
  ///    default `proxy` → stopCoreHold) and leave the TUNNEL RUNNING;
  ///  * the durable job id is adopted so the resumed session's disconnect
  ///    actually cancels the core (see [_adoptDurableJob]).
  Future<void> _resyncAfterRestart({bool force = false}) async {
    // v4.36 — a REAL desktop app (its runner sets the
    // AETHONE_DESKTOP_ENGINE=1 env flag before the engine starts) answers
    // the same `aethone/engine` surface, so the honest resume runs there
    // too. The TEST hosts never set the flag, keeping the v4.26
    // resume-window suite's semantics exactly as shipped. Android untouched.
    final desktop =
        (Platform.isLinux || Platform.isWindows) &&
        Platform.environment['AETHONE_DESKTOP_ENGINE'] == '1';
    if (!Platform.isAndroid && !desktop && !force) return;
    // v4.21 — never race a user-initiated walk: bind() can fire while an
    // activity recreation spins up a fresh engine, and a zombie probe here
    // used to stop the LIVE session's VPN service mid-walk.
    if (_connecting || _disconnecting) return;
    final gen = _walkGeneration; // v4.26 — the resume lives under this gen
    try {
      final status =
          await _channel.invokeMethod<Map<Object?, Object?>>('vpnStatus') ??
          const {};
      if (_stale(gen)) return; // a user action superseded the resync
      _seedSessionFrom(status);
      // Security Phase 1 (B): a protection hold (kill switch / Always-on
      // start) is NOT a session — no engine serves it. Say so: tunneled
      // traffic is blocked; Connect replaces the hold, Disconnect ends it.
      if (status['blocking'] == true) {
        _activeMode = ConnectionMode.tunnel;
        _emitFail(
          'killSwitchBlocking',
          'traffic is blocked by the kill switch '
              '(${status['holdReason'] ?? 'hold'}) — connect or disconnect',
        );
        return;
      }
      if (status['running'] == true) {
        final port = (status['port'] as num?)?.toInt() ?? 1819;
        // v4.26 — the holder identity is known BEFORE the probe: a
        // disconnect during the probe must stop the RIGHT service.
        _activePort = port;
        _activeMode = ConnectionMode.tunnel;
        // M4.4 — a Fox (experimental) tunnel is never adopted.
        if (port == kFoxSocksPort) {
          await _foxAbandonAfterRestart();
          return;
        }
        if (!await TunnelProbe.isListenerReady(port)) {
          if (_stale(gen)) return;
          // Service alive but the core is gone — stop the zombie service; the
          // user reconnects through the normal flow. Security Phase 1: a
          // FAILURE stop (the kill switch keeps traffic blocked and the
          // failed state says so).
          _tornDownTunnelSession = _tunnelSession;
          await _channel.invokeMethod<Object?>(
              'stopVpn', _stopArgs('failure', session: _tunnelSession));
          await _clearCoreJob();
          final after = await _channel
                  .invokeMethod<Map<Object?, Object?>>('vpnStatus') ??
              const {};
          if (!_stale(gen) && after['blocking'] == true) {
            _emitFail('killSwitchBlocking',
                'the tunnel core was gone; traffic is blocked by the kill switch');
          }
          return;
        }
        if (_stale(gen)) return;
        await _adoptDurableJob();
        await _resumeSession(gen, port, ConnectionMode.tunnel);
        return;
      }
      // Proxy mode: the core-hold service keeps the process (and the
      // in-process core) alive after the app was swiped away.
      final hold =
          await _channel.invokeMethod<Map<Object?, Object?>>('coreHoldStatus') ??
          const {};
      if (_stale(gen)) return;
      if (hold['running'] != true) return;
      final port = (hold['port'] as num?)?.toInt() ?? 1819;
      _activePort = port;
      _activeMode = ConnectionMode.proxy;
      if (!await TunnelProbe.isListenerReady(port)) {
        if (_stale(gen)) return;
        // Process alive but the core is gone — release the hold; the user
        // reconnects through the normal flow.
        await _channel.invokeMethod<void>('stopCoreHold');
        await _clearCoreJob();
        return;
      }
      if (_stale(gen)) return;
      await _adoptDurableJob();
      await _resumeSession(gen, port, ConnectionMode.proxy);
    } on PlatformException {
      // platform not ready yet — the next connect() will sort it out
    } on SocketException {
      // probe failed — treat as not connected
    }
  }

  /// The shared resume walk (legal per §8: starting → connecting →
  /// connected) once a live listener on [port] was proven. v4.26 —
  /// generation-guarded (a user action supersedes the resume) and a FAILED
  /// resume probe tears the zombie session down instead of leaving a
  /// half-alive service for the next connect to fight.
  Future<void> _resumeSession(int gen, int port, ConnectionMode mode) async {
    _activePort = port;
    _activeMode = mode;
    _proxyOverheadBase = null;
    // Security Phase 1.2 × IAPE — the adopted tunnel is the user's earlier
    // intent: a revoke of it must end it (it carries no Dart-side stamp).
    if (mode == ConnectionMode.tunnel) _intent = _VpnIntent()..adopted = true;
    // Audit D5 — what this live service was started as, if (and only if)
    // the descriptor matches it; the session stays manual-pick (no engine
    // owns a recovery for it), only its label and Lantern shape return.
    final desc = await _adoptedDescriptor(port, mode);
    if (_stale(gen)) return;
    if (desc?.lanternHybrid != null) _lanternHybridSession = desc!.lanternHybrid;
    // Lantern: a recreated isolate adopts the still-running sidecar so the
    // ticker follows it and disconnect stops it.
    // v1.2 — «WARP over Lantern» resumes on 1819 with the sidecar under
    // it: a sidecar the platform reports RUNNING is adopted on any port.
    if ((port == TransportModes.lantern.socksEndpoint.port &&
            await _lanternExitReason() == null) ||
        await _lanternRunning()) {
      _lanternActive = true;
      // Battery audit — no 1 s watch here: the connect walk that needed
      // it is long over, and the steady ticker checks the sidecar every
      // tick. A resumed Lantern session used to keep a platform-channel
      // call firing EVERY SECOND until disconnect.
    }
    try {
      final result = await TunnelProbe().trace(
        port: port,
        timeout: _probeTimeout,
      );
      if (_stale(gen)) return;
      _emitState(VpnState.starting);
      _emitState(VpnState.connecting);
      if (mode == ConnectionMode.proxy) {
        _emit(EngineEndpointChanged(ProxyEndpoint(
          modeId: ProtocolId.auto, // a resumed session: only the port is known
          host: '127.0.0.1',
          port: port,
          supportsUdp: false,
          isReady: true,
        )));
      }
      _emit(statsEvent(result));
      _emitExitLocation(result);
      _emitState(VpnState.connected);
      if (desc != null) {
        _lastResolved = EngineSmartResolved(
          desc.resolved ?? desc.tile,
          leg: desc.leg,
          tile: desc.tile,
        );
        _controller.add(_lastResolved!);
      }
      // v4.31 — same pseudo-country resolution as the fresh walk (a Tor
      // exit answers loc=T1; the real country comes from Onionoo by IP).
      if (result.countryIsPseudo && result.exitIp != null) {
        unawaited(_resolveExitCountry(gen, port, result.exitIp!));
      }
      // 2026-12-22 (owner) — a resumed session gets its details too (the
      // panel sat on «reading connection details…» forever after the app
      // was reopened: only the fresh walk harvested them). The resumed
      // isolate has no walk marks, so the harvest reads the newest
      // session of the capture and the newest lastconn.
      unawaited(_harvestResumedConnectionDetails(gen, result));
      _startTicker(gen);
    } catch (_) {
      if (_stale(gen)) return;
      // The session is a zombie (listener up, data path dead) — stop it so
      // the user's next connect starts clean instead of losing the bind
      // race against a listener nothing serves.
      await _hardCleanup();
    }
  }

  /// v4.26 — test seam for [_resyncAfterRestart] (the platform gate keeps
  /// it inert on the desktop VM; tests drive it with [force]).
  @visibleForTesting
  Future<void> debugResync() => _resyncAfterRestart(force: true);

  @visibleForTesting
  Future<void> debugTick() => _tick();

  /// Security Phase 1.2 × IAPE — test seam: the ticker declared the live
  /// session unhealthy (starts the IAPE recovery / failover path).
  @visibleForTesting
  void debugHealthFailed() => _onHealthFailed();

  /// AHRE — the route the current AHRE session runs on (tests only).
  @visibleForTesting
  RouteCandidate? get debugAhreRoute => _ahreRoute;
}

class _PlatformPaths {
  const _PlatformPaths({
    required this.filesDir,
    required this.nativeLibraryDir,
    this.lyrebirdPath,
    this.psiphonPath,
    this.torPath,
  });

  final String filesDir;
  final String nativeLibraryDir;

  /// v4.36 — optional platform-resolved child-core paths (null on Android:
  /// the Kotlin channel answers only the two legacy fields, so the Android
  /// arg strings stay exactly as before).
  final String? lyrebirdPath;
  final String? psiphonPath;

  /// Windows «Tor over WARP»: the bundled tor.exe (null elsewhere and on an
  /// older runner — the adapter then looks beside the executable).
  final String? torPath;
}


/// IAPE — one live session the engine learns from. Holds only quality
/// measurements (no traffic content, no destinations).
class _IapeSession {
  _IapeSession(
    this.cand,
    this.ctx, {
    required this.auto,
    required this.tunnel,
    this.intent,
    this.diag,
  });

  /// The diagnostics record of the walk that connected this session (null
  /// for a manual pick): a revocation's measurements are noted there.
  final IapeSessionRecord? diag;

  /// Security Phase 1.2 × IAPE — the user intent this session serves; its
  /// failover is an automatic step of that intent only.
  final _VpnIntent? intent;

  final IapeCandidate cand;
  final NetworkContext ctx;
  final bool auto;
  final bool tunnel;
  final DateTime startedAt = DateTime.now();

  int drops = 0;
  bool recovering = false;
  DateTime? dropAt;
  int? recoveryMs;
  int? cpuStartMs;

  double _pingSum = 0;
  int _pingN = 0;
  double? get avgPing => _pingN == 0 ? null : _pingSum / _pingN;

  int? _lastDown, _lastUp;
  DateTime? _lastAt;
  double peakDownKbps = 0, peakUpKbps = 0;

  Duration get uptime => DateTime.now().difference(startedAt);

  void onPing(int ms) {
    if (ms <= 0 || ms > 60000) return;
    _pingSum += ms;
    _pingN += 1;
  }

  /// Cumulative TUN byte counters → the session's peak observed rates.
  void onCounters(int down, int up) {
    final now = DateTime.now();
    final at = _lastAt;
    if (at != null && _lastDown != null && _lastUp != null) {
      final dt = now.difference(at).inMilliseconds / 1000;
      if (dt >= 1) {
        final dk = (down - _lastDown!) * 8 / 1000 / dt;
        final uk = (up - _lastUp!) * 8 / 1000 / dt;
        if (dk > peakDownKbps) peakDownKbps = dk;
        if (uk > peakUpKbps) peakUpKbps = uk;
      }
    }
    _lastDown = down;
    _lastUp = up;
    _lastAt = now;
  }
}

/// Security Phase 1.2 × IAPE — one explicit user intent to hold the VPN.
class _VpnIntent {
  /// Native revocation count when the intent was minted (its first
  /// permission round-trip); null until then / on an older native half.
  int? token;

  /// Android revoked the VPN after this intent: terminal for it.
  bool revoked = false;

  /// A tunnel session adopted by the restart resync (its service carries
  /// the stamp of the dead isolate's walk).
  bool adopted = false;
}


/// Audit D4 — the user's protocol, base (leg + LegMode), transport, scope
/// and tunnel/proxy choices as they were when Connect was pressed; every
/// other value is read live from the bound source.
class _SessionConfig implements EngineConfigSource, AhreSettingsSource {
  _SessionConfig._(
    this._live, {
    required this.selectedProtocol,
    required this.connectionMode,
    required this.protocolModeSmart,
    required this.coreSettings,
    required this.ahreAutoScope,
    required this.ahreAllowTransportSwitch,
    required this.hasAhreSettings,
  });

  factory _SessionConfig.freeze(EngineConfigSource live) {
    final ahre = live is AhreSettingsSource
        ? live as AhreSettingsSource
        : null;
    return _SessionConfig._(
      live,
      selectedProtocol: live.selectedProtocol,
      connectionMode: live.connectionMode,
      protocolModeSmart: live.protocolModeSmart,
      coreSettings: live.coreSettings,
      ahreAutoScope: ahre?.ahreAutoScope ?? AutoScope.fixed,
      // The product default (2026-12-19): switching allowed.
      ahreAllowTransportSwitch: ahre?.ahreAllowTransportSwitch ?? true,
      hasAhreSettings: ahre != null,
    );
  }

  final EngineConfigSource _live;

  /// Whether the live source carried AHRE settings at all (test fakes may
  /// not); the adapter falls back to its own scope field otherwise.
  final bool hasAhreSettings;

  @override
  final ProtocolId selectedProtocol;
  @override
  final ConnectionMode connectionMode;
  @override
  final bool protocolModeSmart;
  @override
  final CoreSettings coreSettings;
  @override
  final AutoScope ahreAutoScope;
  @override
  final bool ahreAllowTransportSwitch;

  @override
  String? get selectedCountryCode => _live.selectedCountryCode;
  @override
  String get psiphonLocation => _live.psiphonLocation;
  @override
  String get torLocation => _live.torLocation;
  @override
  String get lanternLocation => _live.lanternLocation;
  @override
  int get scanSpeed => _live.scanSpeed;
  @override
  String? get routingRegion => _live.routingRegion;
  @override
  AppTunnelMode get appTunnelMode => _live.appTunnelMode;
  @override
  Set<String> get appTunnelApps => _live.appTunnelApps;
  @override
  List<HybridRule> hybridRulesFor(ProtocolId profile) =>
      _live.hybridRulesFor(profile);
}


/// Audit D9 — why the upstream proxy is not used by a mode.
enum UpstreamGap { lantern, windowsRelay, torNeedsSocks5 }

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
