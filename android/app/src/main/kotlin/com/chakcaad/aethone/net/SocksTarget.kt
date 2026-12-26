package com.chakcaad.aethone.net

/**
 * The «is this start the same tunnel?» rule of AethoneVpnService.startTunnel,
 * as pure logic (JVM-tested). A start for a RUNNING zeptun either re-enters
 * «already serving» (everything equal) or takes the restart road (hold TUN
 * first, then a fresh engine; or an M7 retarget when both starts asked).
 *
 * Audit fix (AHRE M6–M8 review): the port is compared with the port the
 * running engine really dials ([livePort]), never with the service's
 * `socksPort` field, which onStartCommand overwrites with the incoming port
 * before this comparison runs — that made a port-only change invisible.
 */
object SocksTarget {
    @Suppress("LongParameterList")
    fun differs(
        livePort: Int,
        liveTcpOnly: Boolean,
        liveStrict: Boolean,
        liveApps: String,
        liveRouting: String,
        liveShield: Boolean,
        liveGate: String,
        port: Int,
        tcpOnly: Boolean,
        strict: Boolean,
        apps: String,
        routing: String,
        shield: Boolean,
        gate: String,
    ): Boolean =
        port != livePort || tcpOnly != liveTcpOnly || strict != liveStrict ||
            apps != liveApps || routing != liveRouting || shield != liveShield ||
            gate != liveGate
}
