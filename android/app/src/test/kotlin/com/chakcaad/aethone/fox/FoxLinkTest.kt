package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import com.chakcaad.aethone.fox.FoxLink.ReplyVerdict
import com.chakcaad.aethone.fox.FoxLink.State

class FoxLinkTest {
    private val running = """{"ok":true,"state":"running","listen":"127.0.0.1:41234","engine":"fox"}"""
    private val stopped = """{"ok":true,"state":"stopped","engine":"fox"}"""

    private fun bound(inst: Long = 42): FoxLink = FoxLink().apply { assertTrue(onBindRequested()); onConnected(inst) }

    private fun FoxLink.roundTrip(what: Int, ok: Boolean = true, json: String? = null, inst: Long = 42) {
        val o = begin(what)!!
        assertEquals(ReplyVerdict.ACCEPT, onReply(o.generation, o.id, what, inst))
        complete(o, ok, json)
    }

    @Test fun happyPathConnectedOnlyAfterStatusConfirmsListener() {
        val l = bound()
        assertFalse(l.isConnected())
        l.roundTrip(FoxIpc.MSG_LOAD)
        assertEquals(State.LOADED, l.state)
        assertFalse("load alone is not connected", l.isConnected())
        l.roundTrip(FoxIpc.MSG_START, json = running)
        assertFalse("start reply alone is not connected", l.isConnected())
        l.roundTrip(FoxIpc.MSG_STATUS, json = running)
        assertEquals(State.RUNNING, l.state)
        assertTrue(l.isConnected())
        l.roundTrip(FoxIpc.MSG_STOP)
        assertFalse(l.isConnected())
        assertEquals(State.LOADED, l.state)
    }

    @Test fun statusSayingStoppedIsNotConnected() {
        val l = bound()
        l.roundTrip(FoxIpc.MSG_LOAD); l.roundTrip(FoxIpc.MSG_START, json = running)
        l.roundTrip(FoxIpc.MSG_STATUS, json = stopped)
        assertFalse(l.isConnected())
        l.roundTrip(FoxIpc.MSG_STATUS, json = """{"ok":true,"state":"running","listen":"0.0.0.0:1823"}""")
        assertFalse("non-loopback listener is never 'connected'", l.isConnected())
        l.roundTrip(FoxIpc.MSG_STATUS, json = "not json")
        assertFalse(l.isConnected())
    }

    @Test fun failedRepliesDoNotAdvance() {
        val l = bound()
        l.roundTrip(FoxIpc.MSG_LOAD, ok = false)
        assertEquals(State.BOUND, l.state)
    }

    @Test fun requestsAreSerialised() {
        val l = bound()
        assertNotNull(l.begin(FoxIpc.MSG_PING))
        assertNull("second concurrent request refused", l.begin(FoxIpc.MSG_STATUS))
    }

    @Test fun staleRepliesDropped() {
        val l = bound()
        val o = l.begin(FoxIpc.MSG_LOAD)!!
        assertEquals(ReplyVerdict.STALE, l.onReply(o.generation, o.id + 1, FoxIpc.MSG_LOAD, 42))
        assertEquals(ReplyVerdict.STALE, l.onReply(o.generation - 1, o.id, FoxIpc.MSG_LOAD, 42))
        assertEquals(ReplyVerdict.STALE, l.onReply(o.generation, o.id, FoxIpc.MSG_START, 42))
        assertEquals(ReplyVerdict.FOREIGN_INSTANCE, l.onReply(o.generation, o.id, FoxIpc.MSG_LOAD, 7))
        assertEquals(ReplyVerdict.ACCEPT, l.onReply(o.generation, o.id, FoxIpc.MSG_LOAD, 42))
    }

    @Test fun lateReplyAfterTimeoutIsStaleAndRestartRequired() {
        val l = bound()
        val o = l.begin(FoxIpc.MSG_LOAD)!!
        l.onTimeout(o)
        assertEquals(State.UNRESPONSIVE, l.state)
        assertTrue(l.needsRestart())
        assertEquals(ReplyVerdict.STALE, l.onReply(o.generation, o.id, FoxIpc.MSG_LOAD, 42))
        assertNull("no requests to an unresponsive :fox", l.begin(FoxIpc.MSG_PING))
    }

    @Test fun deathFailsInFlightAndReconnectIsNewGeneration() {
        val l = bound()
        l.roundTrip(FoxIpc.MSG_LOAD); l.roundTrip(FoxIpc.MSG_START, json = running); l.roundTrip(FoxIpc.MSG_STATUS, json = running)
        val o = l.begin(FoxIpc.MSG_STATUS)!!
        assertEquals(o, l.onDisconnected())
        assertEquals(State.DEAD, l.state)
        assertFalse("no false Connected after process death", l.isConnected())
        assertTrue(l.needsRestart())
        assertNull(l.begin(FoxIpc.MSG_PING))
        // restart path: unbind → bind → new instance
        l.onUnbound()
        assertTrue(l.onBindRequested())
        val g = l.onConnected(99)
        assertEquals(o.generation + 1, g)
        assertEquals(ReplyVerdict.STALE, l.onReply(o.generation, o.id, FoxIpc.MSG_STATUS, 99))
        assertEquals(State.BOUND, l.state)
    }

    @Test fun replyFromOldProcessAfterRestartIsForeign() {
        val l = bound(inst = 1)
        l.onDisconnected(); l.onUnbound(); l.onBindRequested(); l.onConnected(2)
        val o = l.begin(FoxIpc.MSG_PING)!!
        assertEquals(ReplyVerdict.FOREIGN_INSTANCE, l.onReply(o.generation, o.id, FoxIpc.MSG_PING, 1))
    }

    @Test fun doubleBindRefusedAndBindFailureResets() {
        val l = FoxLink()
        assertTrue(l.onBindRequested())
        assertFalse(l.onBindRequested())
        l.onBindFailed()
        assertEquals(State.UNBOUND, l.state)
        assertNull("no requests before bind", l.begin(FoxIpc.MSG_PING))
    }

    @Test fun shutdownEndsInUnbound() {
        val l = bound()
        l.roundTrip(FoxIpc.MSG_LOAD)
        l.roundTrip(FoxIpc.MSG_SHUTDOWN)
        assertEquals(State.UNBOUND, l.state)
        assertNull("the post-shutdown death callback does not resurrect the link", l.onDisconnected())
        assertEquals(State.UNBOUND, l.state)
    }

    @Test fun unknownRequestCodeRefused() {
        assertNull(bound().begin(99))
    }
}
