package com.chakcaad.aethone.shield

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// v1.2 Lantern hybrids — zeptun's UDP under the loopback gate.
class LanternGateTest {
    @Test fun gateOffNeverForces() {
        assertFalse(LanternGate.forcesTcpOnly(false, 1822, emptyList()))
        assertFalse(LanternGate.forcesTcpOnly(false, 1819, listOf("127.0.0.1:1819", "127.0.0.1:1822")))
    }

    @Test fun standaloneLanternUnderGateIsTcpOnlyAsBefore() {
        assertTrue(LanternGate.forcesTcpOnly(true, 1822, emptyList()))
    }

    @Test fun lanternOverWarpDefaultRouteIsLantern() {
        // lanternChain: default 1822 (WARP → Lantern), alternate 1819 (WARP)
        assertTrue(LanternGate.forcesTcpOnly(true, 1822, listOf("127.0.0.1:1822", "127.0.0.1:1819")))
    }

    @Test fun warpOverLanternAlternateRouteReachesLantern() {
        // lanternReverse: default 1819 (Lantern → WARP), alternate 1822 (Lantern)
        assertTrue(LanternGate.forcesTcpOnly(true, 1819, listOf("127.0.0.1:1819", "127.0.0.1:1822")))
    }

    @Test fun otherHybridsUntouched() {
        assertFalse(LanternGate.forcesTcpOnly(true, 1821, listOf("127.0.0.1:1821", "127.0.0.1:1819")))
        assertFalse(LanternGate.forcesTcpOnly(true, 1819, listOf("127.0.0.1:1819", "127.0.0.1:1820")))
        assertFalse(LanternGate.forcesTcpOnly(true, 1819, emptyList()))
    }

    @Test fun portParsing() {
        assertEquals(1822, LanternGate.portOf("127.0.0.1:1822"))
        assertNull(LanternGate.portOf("garbage"))
    }
}
