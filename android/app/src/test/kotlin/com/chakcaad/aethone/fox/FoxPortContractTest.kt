package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.FoxLink.State
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// M3.2 (device B12): `start --ei port 0` bound 127.0.0.1:41853 but the probe
/// dialled 127.0.0.1:0 (LOOPBACK_REFUSED) because the session kept the
/// REQUESTED port. And a fresh :fox (empty process killed by the system,
/// reason OTHER / TOO MANY EMPTY PROCS) answered START with
/// "E_IPC: core not loaded".
class FoxPortContractTest {
    private fun reply(listen: String?, ok: Boolean = true) =
        """{"ok":$ok,"state":"running"${if (listen != null) ",\"listen\":\"$listen\"" else ""}}"""

    @Test fun ephemeralRequestTakesTheKernelPort() {
        assertEquals(FoxIpc.Bound.Port(41853), FoxIpc.boundPort(0, reply("127.0.0.1:41853")))
    }

    @Test fun explicitRequestMustBeHonouredExactly() {
        assertEquals(FoxIpc.Bound.Port(1824), FoxIpc.boundPort(1824, reply("127.0.0.1:1824")))
        assertTrue(FoxIpc.boundPort(1824, reply("127.0.0.1:41853")) is FoxIpc.Bound.Invalid)
    }

    @Test fun invalidRepliesAreRejectedWithEStart() {
        for (bad in listOf(
            reply("127.0.0.1:0"), reply("0.0.0.0:1824"), reply("[::1]:1824"), reply(null),
            reply("127.0.0.1:70000"), reply("127.0.0.1:x"), reply("127.0.0.1:1824", ok = false), "nope", null,
        )) {
            val b = FoxIpc.boundPort(0, bad)
            assertTrue("$bad -> $b", b is FoxIpc.Bound.Invalid)
            assertTrue((b as FoxIpc.Bound.Invalid).reason.startsWith(FoxFailurePolicy.E_START))
        }
    }

    @Test fun eStartCountsAsDeterministicLoadFailure() {
        assertEquals(FoxFailure.LOAD_FAILED, FoxFailurePolicy.classify("E_START: core bound 2, requested 1", false, null))
    }

    @Test fun sessionDialsOnlyTheBoundPort() {
        val s = FoxSession.create(0)
        assertNull(s.boundPort)
        val e = runCatching { s.endpointPort() }.exceptionOrNull()
        assertNotNull("an unstarted session must never dial :0", e)
        val b = s.bound(41853)
        assertEquals(41853, b.endpointPort())
        assertEquals(0, b.port)
        assertEquals(s.username, b.username)
        assertEquals(s.password, b.password)
        assertFalse(b.toString().contains(b.password))
        assertTrue(b.toString().contains("41853"))
    }

    @Test fun explicitSessionCannotBeRebound() {
        val s = FoxSession.create(1824)
        assertEquals(1824, s.bound(1824).endpointPort())
        assertNotNull(runCatching { s.bound(41853) }.exceptionOrNull())
        assertNotNull(runCatching { FoxSession.create(0).bound(0) }.exceptionOrNull())
    }

    @Test fun freshProcessRefusesStartUntilLoadedInThatInstance() {
        val l = FoxLink()
        assertTrue(l.onBindRequested()); l.onConnected(42)
        assertEquals(State.BOUND, l.state)
        assertNull("START before LOAD in this :fox is refused locally", l.begin(FoxIpc.MSG_START))
        assertNull(l.begin(FoxIpc.MSG_STATUS))
        assertNull(l.begin(FoxIpc.MSG_STOP))
        val o = l.begin(FoxIpc.MSG_LOAD)!!
        l.onReply(o.generation, o.id, o.what, 42); l.complete(o, true, null)
        assertEquals(State.LOADED, l.state)
        val s = l.begin(FoxIpc.MSG_START)!!
        l.complete(s, true, null)
        // The system kills the empty/warm :fox; a NEW instance is BOUND, not LOADED.
        l.onDisconnected()
        assertTrue(l.needsRestart())
        l.onUnbound()
        assertTrue(l.onBindRequested()); l.onConnected(43)
        assertEquals(State.BOUND, l.state)
        assertNull(l.begin(FoxIpc.MSG_START))
        assertNotNull(l.begin(FoxIpc.MSG_LOAD))
    }

    @Test fun pingAndShutdownStayAllowedOnAFreshProcess() {
        val l = FoxLink()
        l.onBindRequested(); l.onConnected(1)
        l.begin(FoxIpc.MSG_PING)!!.let { l.complete(it, true, null) }
        assertNotNull(l.begin(FoxIpc.MSG_SHUTDOWN))
    }
}
