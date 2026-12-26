package com.chakcaad.aethone.net

/**
 * AHRE M7 — TUN preservation, level 2 (architecture §11): live retarget of
 * zeptun's SOCKS5 target through `zeptun_retarget(port, tcp_only,
 * socks_strict)` (scripts/zeptun-hybrid-routing.patch, M7 part). Pure logic
 * (JVM-tested); [com.chakcaad.aethone.AethoneVpnService] applies it only
 * when Dart's `AhreFlags.nativeRetarget` (default OFF, stays OFF) asked for
 * it on BOTH the start that created the live engine and the current start.
 *
 * What the native call guarantees: once it returns 0, every new flow dials
 * the new port with the new UDP / handshake mode, and every flow that was
 * open is closed (RST / session drop) — flows are never moved. A refusal
 * (bad port, engine not running, ABI mismatch) leaves the old target; a
 * timeout may leave the engine mixed. In every non-zero case the service
 * takes the UNCHANGED restart road (hold TUN, then a fresh engine), so a
 * failed retarget is never "kept" (fail-closed).
 *
 * Only the SOCKS target may change. Anything that an established Android
 * TUN cannot take live (per-app scope, hybrid routing servers, the shield
 * snapshot, the loopback gate credentials) needs a new TUN: refused here.
 * Tor is excluded: Dart never asks for a Tor start, and a live engine
 * started without the request (a Tor start, or the flag off) is never
 * retargeted ([Live.requested] false). No make-before-break: the old core is
 * already gone when this runs.
 */
object NativeRetarget {
    /** zeptun_retarget ABI the service was built against (ZEPTUN_RETARGET_ABI). */
    const val ABI = 1

    data class Target(
        val port: Int,
        val tcpOnly: Boolean,
        val socksStrict: Boolean,
        val appsKey: String,
        val routingKey: String,
        val shield: Boolean,
        val gateKey: String,
        /** Dart asked for a native retarget with this start (flag on, not Tor). */
        val requested: Boolean,
    )

    sealed class Decision {
        data class Retarget(val port: Int, val tcpOnly: Boolean, val socksStrict: Boolean) : Decision()

        /** Take the unchanged restart road. */
        data class Restart(val reason: String) : Decision()
    }

    fun decide(
        live: Target,
        want: Target,
        engineRunning: Boolean,
        holdActive: Boolean,
        abi: Int,
    ): Decision {
        if (!want.requested) return Decision.Restart("not-requested")
        if (!live.requested) return Decision.Restart("live-not-retargetable")
        if (abi != ABI) return Decision.Restart("abi-mismatch:$abi")
        if (!engineRunning) return Decision.Restart("no-engine")
        if (holdActive) return Decision.Restart("hold-active")
        if (want.port !in 1..65535) return Decision.Restart("bad-port")
        if (want.appsKey != live.appsKey) return Decision.Restart("tun-rebuild:apps")
        if (want.routingKey != live.routingKey) return Decision.Restart("tun-rebuild:routing")
        if (want.routingKey.isNotEmpty()) return Decision.Restart("routed")
        if (want.shield != live.shield) return Decision.Restart("tun-rebuild:shield")
        if (want.gateKey != live.gateKey) return Decision.Restart("tun-rebuild:gate")
        if (want.port == live.port && want.tcpOnly == live.tcpOnly && want.socksStrict == live.socksStrict) {
            return Decision.Restart("same-target")
        }
        return Decision.Retarget(want.port, want.tcpOnly, want.socksStrict)
    }

    /** Only an explicit 0 from zeptun_retarget is a retarget; anything else restarts. */
    fun accepted(rc: Int): Boolean = rc == 0
}
