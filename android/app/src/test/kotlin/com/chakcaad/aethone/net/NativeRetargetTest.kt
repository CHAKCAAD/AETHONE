package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** AHRE M7 — the native retarget decision (TUN level 2). Pure JVM. */
class NativeRetargetTest {
    private fun t(
        port: Int = 1819,
        tcpOnly: Boolean = false,
        strict: Boolean = false,
        apps: String = "all||sys=1",
        routing: String = "",
        shield: Boolean = false,
        gate: String = "",
        requested: Boolean = true,
    ) = NativeRetarget.Target(port, tcpOnly, strict, apps, routing, shield, gate, requested)

    private fun decide(
        live: NativeRetarget.Target = t(),
        want: NativeRetarget.Target = t(port = 1821, tcpOnly = true, strict = true),
        engine: Boolean = true,
        hold: Boolean = false,
        abi: Int = NativeRetarget.ABI,
    ) = NativeRetarget.decide(live, want, engine, hold, abi)

    private fun restart(d: NativeRetarget.Decision) = (d as NativeRetarget.Decision.Restart).reason

    @Test fun socksOnlyChange_isRetargeted() {
        val d = decide() as NativeRetarget.Decision.Retarget
        assertEquals(1821, d.port)
        assertTrue(d.tcpOnly)
        assertTrue(d.socksStrict)
    }

    @Test fun modeOnlyChange_onSamePort_isRetargeted() {
        val d = decide(want = t(tcpOnly = true)) as NativeRetarget.Decision.Retarget
        assertEquals(1819, d.port)
        assertTrue(d.tcpOnly)
    }

    @Test fun flagOffOnThisStart_restarts() {
        assertEquals("not-requested", restart(decide(want = t(port = 1821, requested = false))))
    }

    @Test fun liveEngineNotStartedForRetarget_restarts_torStaysExcluded() {
        // a Tor start (or the flag off) never carries the request
        assertEquals("live-not-retargetable", restart(decide(live = t(requested = false))))
    }

    @Test fun abiMismatch_restarts() {
        assertEquals("abi-mismatch:2", restart(decide(abi = 2)))
    }

    @Test fun noEngineOrHold_restarts() {
        assertEquals("no-engine", restart(decide(engine = false)))
        assertEquals("hold-active", restart(decide(hold = true)))
    }

    @Test fun badPort_restarts() {
        assertEquals("bad-port", restart(decide(want = t(port = 0))))
        assertEquals("bad-port", restart(decide(want = t(port = 70_000))))
    }

    @Test fun anythingTheTunCannotTakeLive_restarts() {
        assertEquals("tun-rebuild:apps", restart(decide(want = t(port = 1821, apps = "allow|a.b|sys=1"))))
        assertEquals("tun-rebuild:routing", restart(decide(want = t(port = 1821, routing = "k"))))
        assertEquals("routed", restart(decide(live = t(routing = "k"), want = t(port = 1821, routing = "k"))))
        assertEquals("tun-rebuild:shield", restart(decide(want = t(port = 1821, shield = true))))
        assertEquals("tun-rebuild:gate", restart(decide(want = t(port = 1821, gate = "abcd1234"))))
    }

    @Test fun sameTarget_isNotARetarget() {
        assertEquals("same-target", restart(decide(want = t())))
    }

    @Test fun onlyZeroIsAccepted() {
        assertTrue(NativeRetarget.accepted(0))
        for (rc in listOf(-1, -4, -8, -15, -99, Int.MIN_VALUE)) assertFalse(NativeRetarget.accepted(rc))
    }
}
