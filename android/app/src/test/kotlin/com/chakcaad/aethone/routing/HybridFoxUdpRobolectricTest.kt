package com.chakcaad.aethone.routing

import android.content.Context
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/// M4.3 Workstream B3 (docs/FOX-NETWORK.md, rows H1..H4) — the real
/// HybridRouter.route entry, as zeptun's JNI callback calls it: in a hybrid
/// that mixes Fox (TCP-only, 1824) with a UDP-capable tunnel, exactly the
/// UDP flows the policy sends to Fox are refused (zeptun → ICMP
/// unreachable); TCP to Fox and UDP to the other tunnel are routed as before.
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class HybridFoxUdpRobolectricTest {
    private val ctx: Context get() = RuntimeEnvironment.getApplication()
    private val src = byteArrayOf(172.toByte(), 19, 0, 1)
    private val dst = byteArrayOf(198.toByte(), 18, 0, 9)
    private val tcp = 6
    private val udp = 17

    private fun cfg(vararg tunnels: Pair<String, Int>, rules: List<HybridPolicy.Rule>) = HybridRouter.Config(
        "test-hybrid",
        LinkedHashMap(tunnels.associate { it.first to "127.0.0.1:${it.second}" }),
        rules,
    )

    private fun domain(id: String, value: String, tunnel: String) =
        HybridPolicy.Rule(id = id, kind = HybridPolicy.Kind.DOMAIN, value = value, tunnel = tunnel, enabled = true)

    @After fun tearDown() {
        HybridRouter.markLive(false)
        HybridRouter.resetCounters()
    }

    @Test fun h1_foxRoute_udpRefused_tcpRouted_otherTunnelKeepsUdp() {
        HybridRouter.install(ctx, cfg("aether" to 1819, "fox" to 1824, rules = listOf(domain("r1", "video.example", "fox"))))
        HybridRouter.markLive(true)
        assertEquals(setOf(HybridRouter.ROUTE_BASE), HybridRouter.foxUdpRejectForTest())
        assertEquals(HybridRouter.ROUTE_BASE, HybridRouter.route(tcp, 4, src, 40000, dst, 443, "video.example"))
        assertEquals(HybridRouter.ROUTE_REJECT, HybridRouter.route(udp, 4, src, 40001, dst, 443, "video.example"))
        // default route (aether) keeps UDP / QUIC
        assertEquals(HybridRouter.ROUTE_DEFAULT, HybridRouter.route(udp, 4, src, 40002, dst, 443, "other.example"))
        assertEquals(1L, HybridRouter.status()["foxUdpRefused"])
    }

    @Test fun h2_foxDefault_udpToDefaultRefused_routeServerKeepsUdp() {
        HybridRouter.install(ctx, cfg("fox" to 1824, "aether" to 1819, rules = listOf(domain("r1", "game.example", "aether"))))
        HybridRouter.markLive(true)
        assertEquals(HybridRouter.ROUTE_REJECT, HybridRouter.route(udp, 4, src, 40010, dst, 443, "any.example"))
        assertEquals(HybridRouter.ROUTE_DEFAULT, HybridRouter.route(tcp, 4, src, 40011, dst, 443, "any.example"))
        assertEquals(HybridRouter.ROUTE_BASE, HybridRouter.route(udp, 4, src, 40012, dst, 443, "game.example"))
    }

    @Test fun h3_noFox_nothingChanges() {
        HybridRouter.install(ctx, cfg("aether" to 1819, "psiphon" to 1821, rules = listOf(domain("r1", "x.example", "psiphon"))))
        HybridRouter.markLive(true)
        assertTrue(HybridRouter.foxUdpRejectForTest().isEmpty())
        assertEquals(HybridRouter.ROUTE_BASE, HybridRouter.route(udp, 4, src, 40020, dst, 443, "x.example"))
        assertEquals(HybridRouter.ROUTE_DEFAULT, HybridRouter.route(udp, 4, src, 40021, dst, 443, "y.example"))
        assertEquals(0L, HybridRouter.status()["foxUdpRefused"])
    }

    @Test fun h4_tunnelDown_clearsTheFoxSet() {
        HybridRouter.install(ctx, cfg("aether" to 1819, "fox" to 1824, rules = emptyList()))
        HybridRouter.markLive(false)
        assertTrue(HybridRouter.foxUdpRejectForTest().isEmpty())
    }
}
