package com.chakcaad.aethone.shield

/// Family Shield 2.1 × Lantern hybrids — when must zeptun run TCP-only
/// because a Lantern listener sits behind it?
///
/// Under the loopback gate the Lantern sidecar's sing-box mixed inbound
/// demands the session secret for TCP, but its SOCKS UDP relay re-latches to
/// ANY loopback sender (LoopbackSession table): a foreign app could win the
/// first datagram of an association. So zeptun's UDP is forced off whenever
/// ANY route of the tunnel reaches 1822 — the default port (standalone
/// Lantern, «Lantern over WARP») or a hybrid route server («WARP over
/// Lantern»'s Lantern route). zeptun shares one socks5 handler (and one
/// `udp` setting) across its default and route servers, so the rule is per
/// tunnel, not per route. Before v1.2 only the default port was checked.
object LanternGate {
    val LANTERN_PORT: Int get() = SocksAuth.Listener.LANTERN.port

    /// [routeEndpoints]: the hybrid policy's endpoints ("127.0.0.1:port"),
    /// empty for a single-tunnel start.
    fun forcesTcpOnly(gateArmed: Boolean, port: Int, routeEndpoints: Collection<String>): Boolean {
        if (!gateArmed) return false
        if (port == LANTERN_PORT) return true
        return routeEndpoints.any { portOf(it) == LANTERN_PORT }
    }

    fun portOf(endpoint: String): Int? =
        endpoint.substringAfterLast(':', "").toIntOrNull()
}
