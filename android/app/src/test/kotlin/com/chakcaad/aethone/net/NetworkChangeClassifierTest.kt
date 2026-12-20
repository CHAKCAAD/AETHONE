package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class NetworkChangeClassifierTest {
    private fun snap(h: Long?, validated: Boolean = true, captive: Boolean = false, v4: Boolean = true, v6: Boolean = false, key: String = "k1") =
        if (h == null) NetworkSnapshot.NONE else NetworkSnapshot(h, "wifi", validated, captive, v4, v6, key)

    private fun c(a: NetworkSnapshot?, b: NetworkSnapshot) = NetworkChangeClassifier.classify(a, b)

    @Test fun firstNetwork() {
        assertEquals(NetworkChange.AVAILABLE, c(null, snap(1)))
        assertEquals(NetworkChange.AVAILABLE, c(NetworkSnapshot.NONE, snap(1)))
        assertEquals(NetworkChange.CAPTIVE, c(null, snap(1, validated = false, captive = true)))
    }

    @Test fun lossAndNoChange() {
        assertEquals(NetworkChange.LOST, c(snap(1), snap(null)))
        assertEquals(NetworkChange.NONE, c(NetworkSnapshot.NONE, snap(null)))
        assertEquals(NetworkChange.NONE, c(null, snap(null)))
        assertEquals(NetworkChange.NONE, c(snap(1), snap(1)))
    }

    @Test fun switchBetweenNetworks() {
        assertEquals(NetworkChange.SWITCHED, c(snap(1), snap(2)))
        assertEquals(NetworkChange.CAPTIVE, c(snap(1), snap(2, validated = false, captive = true)))
    }

    @Test fun captivePortalLifecycle() {
        val portal = snap(3, validated = false, captive = true)
        assertEquals(NetworkChange.CAPTIVE, c(snap(3, validated = false), portal))
        // signed in: the portal capability drops and the network validates
        assertEquals(NetworkChange.VALIDATED, c(portal, snap(3, validated = true)))
        assertEquals(NetworkChange.VALIDATED, c(snap(3, validated = false), snap(3)))
    }

    @Test fun linkChanges() {
        assertEquals(NetworkChange.LINK_CHANGED, c(snap(1, key = "a"), snap(1, key = "b")))
        assertEquals(NetworkChange.LINK_CHANGED, c(snap(1, v6 = false), snap(1, v6 = true)))
    }

    @Test fun mapCarriesNoRawNetworkMaterial() {
        val m = snap(9, key = "secretfp").toMap()
        assertFalse(m.containsKey("linkKey"))
        assertFalse(m.values.any { it == 9L || it == "secretfp" })
    }
}
