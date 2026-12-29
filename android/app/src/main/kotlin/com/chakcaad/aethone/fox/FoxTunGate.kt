package com.chakcaad.aethone.fox

/// M4.3 Workstream B (docs/FOX-NETWORK.md §B3) — Fox's data plane is
/// TCP-only, enforced at the TUN (zeptun), not by a UI flag. Pure JVM.
///
/// Why at the TUN: the Fox core carries TCP CONNECT only (Mozilla's proxies
/// are HTTP CONNECT; CORE-API-2 §4: `tcp_only:true, udp:false`, UDP
/// ASSOCIATE → REP 0x07). If zeptun kept UDP on for a tunnel that reaches
/// Fox, every QUIC/UDP flow would be opened, sent to the listener, refused
/// at the SOCKS layer, and the app would sit in retransmits before it falls
/// back. With UDP refused at the TUN, zeptun answers the first datagram
/// with ICMP port-unreachable (native/zeptun src/stack/udp.zig) — the
/// standard "no UDP here" every QUIC stack falls back from to TCP at once.
/// The apps' DNS keeps working: zeptun answers UDP/53 to the TUN's DNS
/// address locally (fake IP) BEFORE any UDP flow exists (udp.zig: the
/// dns.reply branch precedes the session/judge code).
///
/// The rule is keyed on the Fox SOCKS port ([FoxPorts.FOX_SOCKS], 1824,
/// reserved: no other engine and no user setting can use it — Dart
/// core_pro_settings kReservedLocalPorts / FoxPortContractTest), so it holds
/// whatever the Dart side sends as `tcpOnly`, and it never touches a tunnel
/// that does not reach Fox (Aether 1819-1821, Lantern 1822, Psiphon/Tor,
/// HTTP proxy 1823 are unaffected).
///
/// Two shapes:
///  * Fox is the only tunnel (single-tunnel start, or a hybrid whose every
///    endpoint is Fox): `udp = false` for the whole zeptun ([tunnelUdpOff]).
///  * Hybrid with Fox next to a UDP-capable tunnel: zeptun has ONE `udp`
///    switch per tunnel, so turning it off would also take UDP away from the
///    other route (e.g. Aether's WARP/MASQUE). Instead the per-flow route
///    callback refuses exactly the UDP flows that the policy sends to Fox
///    ([udpRejectAnswers] + [refusesUdp]); zeptun answers a refused UDP flow
///    with ICMP port-unreachable too (udp.zig `.reject`). The other routes
///    keep their UDP.
object FoxTunGate {
    val FOX_PORT: Int get() = FoxPorts.FOX_SOCKS

    /// zeptun route answers (HybridRouter.ROUTE_DEFAULT / ROUTE_BASE /
    /// ROUTE_REJECT), mirrored here so this file stays Android-free.
    const val ROUTE_DEFAULT = 0
    const val ROUTE_BASE = 16
    const val ROUTE_REJECT = 3
    const val PROTO_UDP = 17

    fun portOf(endpoint: String): Int? = endpoint.substringAfterLast(':', "").toIntOrNull()

    fun isFox(endpoint: String): Boolean = portOf(endpoint) == FOX_PORT

    /// Does any route of this tunnel reach Fox? [port] is the default
    /// tunnel's SOCKS port; [endpoints] the hybrid endpoints in route order
    /// (default first), empty for a single-tunnel start.
    fun reachesFox(port: Int, endpoints: Collection<String>): Boolean =
        port == FOX_PORT || endpoints.any(::isFox)

    /// zeptun-wide `udp = false`: every route of the tunnel is Fox.
    fun tunnelUdpOff(port: Int, endpoints: Collection<String>): Boolean =
        if (endpoints.isEmpty()) port == FOX_PORT else endpoints.all(::isFox)

    /// The route answers whose UDP flows must be refused: those whose
    /// endpoint is Fox, in a hybrid that also has a non-Fox endpoint (when
    /// every endpoint is Fox, [tunnelUdpOff] already covers it). [endpoints]
    /// = HybridRouter.Config.endpoints.values, default first.
    fun udpRejectAnswers(endpoints: List<String>): Set<Int> {
        if (endpoints.isEmpty() || endpoints.all(::isFox) || endpoints.none(::isFox)) return emptySet()
        val out = HashSet<Int>()
        endpoints.forEachIndexed { i, ep ->
            if (isFox(ep)) out += if (i == 0) ROUTE_DEFAULT else ROUTE_BASE + i - 1
        }
        return out
    }

    /// Per-flow: refuse a UDP flow the policy routed to Fox.
    fun refusesUdp(proto: Int, answer: Int, rejectAnswers: Set<Int>): Boolean =
        proto == PROTO_UDP && rejectAnswers.isNotEmpty() && answer in rejectAnswers

    /// M4.4: zeptun's RFC 1929 credentials come from the Fox session when
    /// the tunnel is a single tunnel to Fox (hybrids never contain Fox in
    /// this cycle: zeptun shares one handshake setting across its route
    /// servers, and Fox's per-session secret must not reach another listener).
    fun usesFoxCredentials(port: Int, endpoints: Collection<String>): Boolean =
        endpoints.isEmpty() && port == FOX_PORT

    /// The credentials zeptun presents: the live Fox session's for a Fox
    /// tunnel (null when no session runs → the core refuses every flow,
    /// never the Shield secret), else the Shield gate's, unchanged.
    fun socksCredentials(
        foxTunnel: Boolean,
        fox: Pair<String, String>?,
        gate: com.chakcaad.aethone.shield.SocksAuth.Credentials?,
    ): com.chakcaad.aethone.shield.SocksAuth.Credentials? =
        if (foxTunnel) fox?.let { com.chakcaad.aethone.shield.SocksAuth.Credentials(it.first, it.second) } else gate

    /// What the tunnel says it carries, for diagnostics/state ("udp" field):
    /// "off" (zeptun-wide), "fox-routes-off" (per-flow), "unchanged".
    fun udpMode(port: Int, endpoints: List<String>): String = when {
        tunnelUdpOff(port, endpoints) -> "off"
        udpRejectAnswers(endpoints).isNotEmpty() -> "fox-routes-off"
        else -> "unchanged"
    }
}
