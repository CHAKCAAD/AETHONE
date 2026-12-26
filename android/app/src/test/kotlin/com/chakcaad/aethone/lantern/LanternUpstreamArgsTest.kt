package com.chakcaad.aethone.lantern

import com.chakcaad.aethone.LanternSidecar
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/// v1.2 «Lantern over WARP» — the sidecar's --upstream-socks argument.
class LanternUpstreamArgsTest {
    @Test fun standaloneHasNoUpstream() {
        assertTrue(LanternSidecar.upstreamArgs("").isEmpty())
    }

    @Test fun warpListenerBecomesTheFlag() {
        assertEquals(listOf("--upstream-socks", "127.0.0.1:1819"), LanternSidecar.upstreamArgs("127.0.0.1:1819"))
    }

    @Test fun nonLoopbackOrMalformedIsRefusedNotDropped() {
        for (bad in listOf("0.0.0.0:1819", "192.168.1.2:1819", "localhost:1819", "127.0.0.1", "127.0.0.1:0", "127.0.0.1:99999", "socks5://127.0.0.1:1819")) {
            try {
                LanternSidecar.upstreamArgs(bad)
                fail("accepted $bad")
            } catch (_: IllegalArgumentException) {
            }
        }
    }

    @Test fun noSecretEverInArgv() {
        val args = LanternSidecar.upstreamArgs("127.0.0.1:1819")
        assertTrue(args.none { it.contains("@") || it.contains("aethone:") })
    }
}
