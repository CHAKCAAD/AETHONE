package com.chakcaad.aethone.net

import com.chakcaad.aethone.RevokeNotice
import com.chakcaad.aethone.net.SessionEndLatch.Verdict
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.atomic.AtomicInteger

/**
 * Revoke lifecycle cleanup (2026-12-16) — the session-end latch the VPN
 * service runs every teardown road through, and the stale-notice gate.
 * Group A (issue 1): the first terminal cause of a session wins, the
 * teardown body runs once, a late/old callback never touches a newer
 * session. Group B (issue 2, pure part): the stale revoke notice may be
 * cleared only by a NEW session that really owns the VPN.
 */
class SessionEndLatchTest {

    // ---- Group A — issue 1 ---------------------------------------------

    @Test fun a1_normalRevoke_isTheFirstCause_andRunsTheTeardown() {
        val l = SessionEndLatch()
        l.begin(7)
        val v = l.end("revoked")
        assertEquals(Verdict.FIRST, v)
        assertTrue(l.runsTeardown(v))
        assertEquals("revoked", l.endedBy)
    }

    @Test fun a2_duplicateRevokeCallback_noSecondTeardown() {
        val l = SessionEndLatch()
        l.begin(7)
        l.end("revoked")
        val v = l.end("revoked")
        assertEquals(Verdict.DUPLICATE, v)
        assertFalse("no second destructive teardown", l.runsTeardown(v))
        assertEquals("revoked", l.endedBy)
    }

    @Test fun a3_revokeThenServiceCleanup_revokedIsKept() {
        // Redmi S6b order: onRevoke → Dart cleanup stopVpn (user-stop) → onDestroy
        val l = SessionEndLatch()
        l.begin(7)
        assertEquals(Verdict.FIRST, l.end("revoked"))
        val userStop = l.end("user-stop")
        val destroy = l.end("destroy")
        assertEquals(Verdict.DUPLICATE, userStop)
        assertEquals(Verdict.DUPLICATE, destroy)
        assertFalse(l.runsTeardown(userStop))
        assertFalse(l.runsTeardown(destroy))
        assertEquals("endedBy stays revoked", "revoked", l.endedBy)
    }

    @Test fun a4_revokeThenLateDisconnect_notOverwritten() {
        val l = SessionEndLatch()
        l.begin(3)
        l.end("revoked")
        repeat(3) { l.end("user-stop") }
        l.end("stale-start")
        assertEquals("revoked", l.endedBy)
    }

    @Test fun a5_normalManualDisconnect_recordsUserStop() {
        val l = SessionEndLatch()
        l.begin(4)
        assertEquals(Verdict.FIRST, l.end("user-stop"))
        assertEquals("user-stop", l.endedBy)
        assertEquals(Verdict.DUPLICATE, l.end("destroy"))
        assertEquals("user-stop", l.endedBy)
    }

    @Test fun a6_repeatedManualDisconnect_isIdempotent() {
        val l = SessionEndLatch()
        l.begin(4)
        val verdicts = (1..5).map { l.end("user-stop") }
        assertEquals(Verdict.FIRST, verdicts.first())
        assertTrue(verdicts.drop(1).all { it == Verdict.DUPLICATE })
        assertEquals(1, verdicts.count { l.runsTeardown(it) })
    }

    @Test fun a7_lateCallbackOfAnOldSession_leavesTheNewSessionUntouched() {
        val l = SessionEndLatch()
        l.begin(5)
        l.end("revoked")
        l.begin(6) // the user's explicit new Connect
        assertNull("a new session starts un-ended", l.endedBy)
        assertEquals(Verdict.STALE, l.end("user-stop", forSession = 5))
        assertEquals(Verdict.STALE, l.end("revoked", forSession = 5))
        assertNull("the new session is still live", l.endedBy)
        assertEquals(6, l.current)
        // its own end is still recorded as its first cause
        assertEquals(Verdict.FIRST, l.end("user-stop", forSession = 6))
        assertEquals("user-stop", l.endedBy)
    }

    @Test fun a8_holdStopIsNotAnEnd_theRevokeDuringTheHoldIs() {
        val l = SessionEndLatch()
        l.begin(9)
        val hold = l.end("reconnect", terminal = false)
        assertEquals(Verdict.NON_TERMINAL, hold)
        assertTrue("a hold stop still tears the engine down", l.runsTeardown(hold))
        assertNull(l.endedBy)
        assertEquals(Verdict.FIRST, l.end("revoked"))
        assertEquals("revoked", l.endedBy)
    }

    @Test fun a9_userStopRacingARevoke_firstCauseWins_eitherOrder() {
        val a = SessionEndLatch().apply { begin(1) }
        a.end("user-stop"); a.end("revoked")
        assertEquals("user-stop", a.endedBy)
        val b = SessionEndLatch().apply { begin(1) }
        b.end("revoked"); b.end("user-stop")
        assertEquals("revoked", b.endedBy)
    }

    @Test fun a10_idleService_keepsTheConservativeTeardown() {
        val l = SessionEndLatch()
        val v = l.end("destroy")
        assertEquals(Verdict.NO_SESSION, v)
        assertTrue(l.runsTeardown(v))
        assertNull(l.endedBy)
    }

    @Test fun a11_concurrentRoads_exactlyOneTeardown() {
        // binder-thread onRevoke vs main-thread stopFromUser vs onDestroy
        repeat(200) { round ->
            val l = SessionEndLatch()
            l.begin(round)
            val reasons = listOf("revoked", "user-stop", "destroy", "user-stop")
            val barrier = CyclicBarrier(reasons.size)
            val done = CountDownLatch(reasons.size)
            val teardowns = AtomicInteger()
            reasons.forEach { r ->
                Thread {
                    barrier.await()
                    if (l.runsTeardown(l.end(r))) teardowns.incrementAndGet()
                    done.countDown()
                }.start()
            }
            done.await()
            assertEquals(1, teardowns.get())
            assertTrue(l.endedBy in reasons)
        }
    }

    // ---- Group B — issue 2 (pure gate) ---------------------------------

    @Test fun b1_onlyARunningNewSessionOnItsOwnTun_mayClear() {
        assertTrue(RevokeNotice.mayClear(serviceAlive = true, engineRunning = true, tunSession = true, consentLost = false))
    }

    @Test fun b2_connectRequestOrStartingOrWaiting_neverClears() {
        // service not up yet (connect request / waiting for permission)
        assertFalse(RevokeNotice.mayClear(false, false, false, false))
        // starting: TUN installed, engine not RUNNING yet
        assertFalse(RevokeNotice.mayClear(true, false, true, false))
        // engine flag without an installed session (establish() not done)
        assertFalse(RevokeNotice.mayClear(true, true, false, false))
    }

    @Test fun b3_aRevokedOrRefusedSession_neverClears() {
        assertFalse("the new session itself was revoked",
            RevokeNotice.mayClear(true, true, true, consentLost = true))
        assertFalse("establish() refused / failed attempt",
            RevokeNotice.mayClear(true, false, false, consentLost = true))
    }

    // ---- source guards: the real service keeps the latched order ---------

    private fun src(rel: String): String {
        val f = listOf("src/main/kotlin/com/chakcaad/aethone/$rel",
            "app/src/main/kotlin/com/chakcaad/aethone/$rel",
            "android/app/src/main/kotlin/com/chakcaad/aethone/$rel").map(::File).firstOrNull { it.isFile }
            ?: error("$rel not found from ${File(".").absolutePath}")
        return f.readText().lines().joinToString("\n") { l ->
            if (l.trimStart().startsWith("//") || l.trimStart().startsWith("*")) "" else l
        }
    }

    @Test fun guard_teardownConsultsTheLatchBeforeTheSessionBody() {
        val s = src("AethoneVpnService.kt")
        val fn = s.indexOf("private fun teardown(")
        assertTrue(fn >= 0)
        val body = s.substring(fn, s.indexOf("\n    override fun onRevoke", fn))
        val latch = body.indexOf("endLatch.end(reason, terminal)")
        val skip = body.indexOf("return", latch)
        val log = body.indexOf("Log.i(TAG, \"tunnel down (\$reason)\")")
        assertTrue("the latch is consulted first", latch in 0 until log)
        assertTrue("a duplicate returns before the end is logged", skip in latch until log)
        assertTrue("the duplicate road still closes leftovers",
            body.substring(latch, skip).contains("tun.onEngineStopped(fdAtStop)"))
    }

    @Test fun guard_acceptedStartBeginsASession_holdAndRestartAreNotEnds() {
        val s = src("AethoneVpnService.kt")
        val start = s.indexOf("override fun onStartCommand(")
        val straggler = s.indexOf("stopTunnel(\"stale-start\")", start)
        val begin = s.indexOf("endLatch.begin(sessionId)", start)
        val preflight = s.indexOf("Zeptun.nativeVersion()", start)
        assertTrue("begin after the straggler gate, before the start", begin in straggler until preflight)
        assertTrue("a protection hold keeps the session open",
            s.contains("stopTunnel(reason, terminal = false)"))
        assertTrue("a port/mode restart keeps the session open",
            s.contains("stopTunnel(\"port-change\", terminal = false)"))
    }
}
