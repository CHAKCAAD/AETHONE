package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/// M4.3 Workstream B3 — Fox's data plane is TCP-only at the TUN (test
/// matrix rows T1..T9 in docs/FOX-NETWORK.md). Pure JVM: pins which zeptun
/// `udp` setting / which per-flow refusals the service and HybridRouter
/// apply. zeptun's ICMP answer itself is native code (udp.zig), NOT TESTED
/// here.
class FoxTunGateTest {
    private fun ep(port: Int) = "127.0.0.1:$port"
    private val fox = ep(1824)
    private val aether = ep(1819)
    private val psiphon = ep(1821)
    private val lantern = ep(1822)

    @Test fun t1_foxPort_isTheReservedOne() {
        assertEquals(1824, FoxTunGate.FOX_PORT)
        assertTrue(FoxTunGate.FOX_PORT in FoxPorts.RESERVED_LOCAL)
        assertTrue(FoxTunGate.FOX_PORT !in FoxPorts.ENGINE_SOCKS)
        assertTrue(FoxTunGate.FOX_PORT !in FoxPorts.USER_CONFIGURABLE_DEFAULTS)
    }

    @Test fun t2_singleTunnelFox_udpOffForTheWholeTunnel_whateverDartSent() {
        assertTrue(FoxTunGate.tunnelUdpOff(1824, emptyList()))
        assertEquals("off", FoxTunGate.udpMode(1824, emptyList()))
    }

    @Test fun t3_otherEngines_areNeverTouched() {
        for (port in listOf(1819, 1820, 1821, 1822, 1823, 1825, 1826, 1080, 0)) {
            assertFalse("$port", FoxTunGate.tunnelUdpOff(port, emptyList()))
            assertFalse("$port", FoxTunGate.reachesFox(port, emptyList()))
            assertEquals("unchanged", FoxTunGate.udpMode(port, emptyList()))
        }
        // hybrids without Fox: unchanged, no per-flow refusals
        val noFox = listOf(aether, psiphon, lantern)
        assertFalse(FoxTunGate.tunnelUdpOff(1819, noFox))
        assertTrue(FoxTunGate.udpRejectAnswers(noFox).isEmpty())
        assertEquals("unchanged", FoxTunGate.udpMode(1819, noFox))
    }

    @Test fun t4_hybrid_foxAsRouteServer_onlyFoxRoutedUdpIsRefused() {
        val eps = listOf(aether, fox) // default aether, route 1 = fox
        assertFalse("aether keeps zeptun's UDP", FoxTunGate.tunnelUdpOff(1819, eps))
        assertEquals(setOf(FoxTunGate.ROUTE_BASE), FoxTunGate.udpRejectAnswers(eps))
        assertEquals("fox-routes-off", FoxTunGate.udpMode(1819, eps))
        val reject = FoxTunGate.udpRejectAnswers(eps)
        assertTrue(FoxTunGate.refusesUdp(17, FoxTunGate.ROUTE_BASE, reject))
        assertFalse("TCP to Fox passes", FoxTunGate.refusesUdp(6, FoxTunGate.ROUTE_BASE, reject))
        assertFalse("UDP to the default (aether) passes", FoxTunGate.refusesUdp(17, FoxTunGate.ROUTE_DEFAULT, reject))
    }

    @Test fun t5_hybrid_foxAsDefault_withAUdpRoute() {
        val eps = listOf(fox, aether, psiphon)
        assertFalse(FoxTunGate.tunnelUdpOff(1824, eps))
        val reject = FoxTunGate.udpRejectAnswers(eps)
        assertEquals(setOf(FoxTunGate.ROUTE_DEFAULT), reject)
        assertTrue(FoxTunGate.refusesUdp(17, FoxTunGate.ROUTE_DEFAULT, reject))
        assertFalse(FoxTunGate.refusesUdp(17, FoxTunGate.ROUTE_BASE, reject))
        assertFalse(FoxTunGate.refusesUdp(17, FoxTunGate.ROUTE_BASE + 1, reject))
    }

    @Test fun t6_hybrid_everyEndpointFox_isTunnelWide() {
        val eps = listOf(fox, fox)
        assertTrue(FoxTunGate.tunnelUdpOff(1824, eps))
        assertTrue("tunnel-wide covers it, no per-flow set", FoxTunGate.udpRejectAnswers(eps).isEmpty())
        assertEquals("off", FoxTunGate.udpMode(1824, eps))
    }

    @Test fun t7_routeAnswerMapping_matchesHybridRouterEncoding() {
        // default first, then route servers 1..n -> answers 16..16+n-1
        val eps = listOf(aether, psiphon, fox, lantern, fox)
        assertEquals(setOf(FoxTunGate.ROUTE_BASE + 1, FoxTunGate.ROUTE_BASE + 3), FoxTunGate.udpRejectAnswers(eps))
    }

    @Test fun t8_rejectAndDefaultConstants_mirrorTheRouter() {
        assertEquals(0, FoxTunGate.ROUTE_DEFAULT)
        assertEquals(16, FoxTunGate.ROUTE_BASE)
        assertEquals(3, FoxTunGate.ROUTE_REJECT)
        assertEquals(17, FoxTunGate.PROTO_UDP)
        // an already-rejected flow stays what it is (not double-counted)
        assertFalse(FoxTunGate.refusesUdp(17, FoxTunGate.ROUTE_REJECT, setOf(0, 16)))
    }

    @Test fun t9_malformedEndpoints_areNotFox() {
        assertFalse(FoxTunGate.isFox("127.0.0.1"))
        assertFalse(FoxTunGate.isFox("127.0.0.1:x1824"))
        assertFalse(FoxTunGate.isFox(""))
        assertTrue(FoxTunGate.isFox("[::1]:1824"))
        assertTrue(FoxTunGate.udpRejectAnswers(listOf("bad", "127.0.0.1:18240")).isEmpty())
    }
}
