package com.chakcaad.aethone.fox

import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket

/// The Fox loopback port contract (owner decision, cycle 2, 2026-12-26).
/// Pure JVM.
///
/// [FOX_SOCKS] = 1824 is the ONE Kotlin source of truth for the Fox SOCKS5
/// slot: [FoxSession.FOX_SOCKS_PORT], shield/SocksAuth.Listener.FOX and the
/// debug FoxPocReceiver default all reference it. The Dart side keeps its own
/// `kFoxSocksPort` in lib/connection/core_pro_settings.dart (Dart can not
/// read Kotlin); FoxPortPlanTest pins the two to each other by reading the
/// Dart source.
///
/// Why not 1823: 1823 is `kDefaultHttpProxyPort`, the user-configurable
/// default of aether's `--http-proxy` front (IPv6/routing audit G-5). That
/// default does NOT move. 1824 used to be the Tor HTTP front's proposed
/// default (`kDefaultTorHttpPort`); it moved to 1826 so that no
/// user-configurable default proposes Fox's port, and 1824 is in
/// `kReservedLocalPorts`, so a user proxy port can never take it.
///
/// Listener plan (disjoint): 1819–1822 fixed engine SOCKS listeners
/// (Aether/Tor/Psiphon/Lantern), 1823 default HTTP proxy (user port),
/// 1824 Fox, 1825/1826 default Psiphon/Tor HTTP fronts (user ports).
/// docs/PORT-PLAN.md is the inventory (every definition, file and owner).
///
/// A port that is busy when Fox STARTs is refused by the core with
/// E_CONFIG (CORE-API-2 §6 "bind failure (port in use)") — a usage-class
/// failure that never counts toward the crash-loop hold. E_START is only
/// the app's own port-contract check (FoxIpc.boundPort): the core reported
/// a port other than the one requested.
object FoxPorts {
    const val FOX_SOCKS = 1824

    /// Fixed SOCKS listeners of the other engines (shield/SocksAuth rows).
    val ENGINE_SOCKS: Set<Int> = setOf(1819, 1820, 1821, 1822)

    /// Mirrors of the Dart user-configurable defaults (core_pro_settings.dart);
    /// pinned to the Dart source by FoxPortPlanTest.
    const val DART_HTTP_PROXY_DEFAULT = 1823
    const val DART_PSIPHON_HTTP_DEFAULT = 1825
    const val DART_TOR_HTTP_DEFAULT = 1826

    /// The Tor HTTP front's pre-plan-2 default (Dart `kLegacyTorHttpPort`),
    /// equal to [FOX_SOCKS]. Port plan 2 (M4.3): a stored legacy 1824 is
    /// NEVER rewritten on load (provenance unknown); the Dart adapter
    /// withholds `--tor-http` while it equals Fox's port, so Tor and Fox never
    /// both bind 1824 (lib/connection/core_pro_settings.dart
    /// resolveStoredTorHttpPort, AetherArguments.proPortNotices).
    const val DART_TOR_HTTP_LEGACY_DEFAULT = 1824
    val USER_CONFIGURABLE_DEFAULTS: Set<Int> = setOf(DART_HTTP_PROXY_DEFAULT, DART_PSIPHON_HTTP_DEFAULT, DART_TOR_HTTP_DEFAULT)

    /// Ports no user-chosen local port may take (Dart `kReservedLocalPorts`).
    val RESERVED_LOCAL: Set<Int> = ENGINE_SOCKS + FOX_SOCKS

    /// Is 127.0.0.1:[port] free to bind right now? A best-effort,
    /// race-prone diagnostic (the core's own bind is authoritative).
    fun loopbackFree(port: Int): Boolean {
        require(port in 1..65535)
        return try {
            ServerSocket().use { it.bind(InetSocketAddress(InetAddress.getByName("127.0.0.1"), port)) }
            true
        } catch (_: IOException) {
            false
        }
    }
}
