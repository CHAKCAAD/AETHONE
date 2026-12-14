package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Random
import java.util.concurrent.CountDownLatch
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/**
 * Security Phase 1.1 (CRITICAL #1) — TUN ownership, derived from the
 * security requirement, not from the implementation:
 *
 *   R1 while a hold is wanted, some OPEN interface owns the VPN network;
 *   R2 never two blocking interfaces open at once;
 *   R3 every descriptor is closed exactly once by the time everything is
 *      released (no leak, no double close).
 *
 * [FakeVpn] models Android's VpnService ownership rule: the most recently
 * ESTABLISHED interface owns the VPN network (seamless handover deactivates
 * the previous one); when the owner is closed there is NO VPN network —
 * Android never falls back to an older descriptor — so traffic goes direct
 * (unless system lockdown, which this class does not rely on).
 */
class TunGuardTest {

    class Fd(val id: Int, private val vpn: FakeVpn) {
        var closes = 0
        val open get() = closes == 0
        fun close() { closes++; vpn.onClose(this) }
        override fun toString() = "fd$id"
    }

    class FakeVpn {
        var consent = true
        var failNextEstablish = 0
        var throwNextEstablish = 0
        var owner: Fd? = null
        val all = ArrayList<Fd>()
        private val ids = AtomicInteger()

        @Synchronized fun establish(): Fd? {
            if (throwNextEstablish > 0) { throwNextEstablish--; throw IllegalStateException("establish threw") }
            if (failNextEstablish > 0) { failNextEstablish--; return null }
            if (!consent) return null
            return Fd(ids.incrementAndGet(), this).also { all += it; owner = it }
        }

        @Synchronized fun onClose(fd: Fd) { if (owner === fd) owner = null }

        /** Is tunneled traffic kept off the physical network right now? */
        val vpnNetworkUp: Boolean @Synchronized get() = owner?.open == true
    }

    private val vpn = FakeVpn()
    private val g = TunGuard<Fd> { it.close() }

    /** The service's session start (establish + install). */
    private fun startSession(): Fd {
        val fd = vpn.establish()!!
        g.installSession(fd)
        return fd
    }

    /** The service's enterHold: cover FIRST, then the engine teardown,
     *  which closes the descriptor it read when it ran (tun.session). */
    private fun enterHold(): TunGuard.Cover {
        val c = g.coverBeforeStop(vpn.consent) { vpn.establish() }
        if (c != TunGuard.Cover.NONE) g.closeSessionIf(g.session) // teardown(reason, descriptor)
        return c
    }

    private fun openFds() = vpn.all.filter { it.open }

    private fun assertNoDoubleClose() = vpn.all.forEach { assertTrue("$it closed ${it.closes}x", it.closes <= 1) }

    @Test fun holdSuccess_newHoldOwnsNetwork_sessionClosed() {
        val s = startSession()
        assertEquals(TunGuard.Cover.NEW_HOLD, enterHold())
        assertFalse(s.open)
        assertTrue(vpn.vpnNetworkUp)
        assertSame(vpn.owner, g.hold)
        assertEquals(1, openFds().size)
    }

    @Test fun holdFailure_establishNull_sessionKeptAsTheBlock() {
        val s = startSession()
        vpn.failNextEstablish = 1
        assertEquals(TunGuard.Cover.ADOPTED_SESSION, enterHold())
        assertTrue("old TUN must not be released without replacement", s.open)
        assertTrue(vpn.vpnNetworkUp)
        assertSame(s, g.hold)
        assertNull(g.session)
        assertEquals(1, g.adoptions)
    }

    @Test fun holdFailure_establishThrows_sessionKeptAsTheBlock() {
        val s = startSession()
        vpn.throwNextEstablish = 1
        assertEquals(TunGuard.Cover.ADOPTED_SESSION, enterHold())
        assertTrue(s.open)
        assertTrue(vpn.vpnNetworkUp)
    }

    @Test fun staleTeardownSnapshot_neverClosesTheAdoptedHold() {
        val s = startSession()
        vpn.failNextEstablish = 1
        g.coverBeforeStop(true) { vpn.establish() }
        g.closeSessionIf(s) // a teardown that captured the fd before adoption
        assertTrue(s.open)
        assertTrue(vpn.vpnNetworkUp)
    }

    @Test fun consentRevoked_nothingCanHold_noAdoption() {
        val s = startSession()
        vpn.consent = false
        assertEquals(TunGuard.Cover.NONE, g.coverBeforeStop(false) { vpn.establish() })
        assertNull(g.hold)
        assertSame(s, g.session) // the caller's full teardown closes it
        g.releaseAll()
        assertTrue(openFds().isEmpty())
    }

    @Test fun noInterfaceAtAll_isNone() {
        vpn.failNextEstablish = 1
        assertEquals(TunGuard.Cover.NONE, g.coverBeforeStop(true) { vpn.establish() })
    }

    @Test fun handover_newSessionReplacesHold_holdClosedAfterNewTunUp() {
        startSession(); enterHold()
        val h = g.hold!!
        val n = startSession()
        assertFalse(h.open)
        assertSame(n, vpn.owner)
        assertTrue(vpn.vpnNetworkUp)
        assertNull(g.hold)
    }

    @Test fun newSessionEstablishNull_duringHold_holdUntouched() {
        startSession(); enterHold()
        val h = g.hold!!
        vpn.failNextEstablish = 1
        assertNull(vpn.establish()) // the start aborts before installSession
        assertEquals(TunGuard.Cover.KEPT_HOLD, g.onStartAbandoned(true, true) { vpn.establish() })
        assertTrue(h.open); assertTrue(vpn.vpnNetworkUp)
    }

    @Test fun engineStartFailsMidHandover_freshHoldBeforeSessionCloses() {
        startSession(); enterHold()
        val n = startSession() // hold closed by the handover
        assertEquals(TunGuard.Cover.NEW_HOLD, g.onStartAbandoned(true, true) { vpn.establish() })
        assertFalse(n.open)
        assertTrue(vpn.vpnNetworkUp)
        assertEquals(1, openFds().size)
    }

    @Test fun engineStartFailsMidHandover_andHoldFails_newSessionAdopted() {
        startSession(); enterHold()
        val n = startSession()
        vpn.failNextEstablish = 1
        assertEquals(TunGuard.Cover.ADOPTED_SESSION, g.onStartAbandoned(true, true) { vpn.establish() })
        assertTrue(n.open); assertTrue(vpn.vpnNetworkUp); assertSame(n, g.hold)
    }

    @Test fun startAbandonedWithoutHold_sessionClosed() {
        val s = startSession()
        assertEquals(TunGuard.Cover.NONE, g.onStartAbandoned(false, true) { vpn.establish() })
        assertFalse(s.open); assertTrue(openFds().isEmpty())
    }

    @Test fun startAbandoned_consentGone_sessionClosedHonestly() {
        val s = startSession()
        assertEquals(TunGuard.Cover.NONE, g.onStartAbandoned(true, false) { vpn.establish() })
        assertFalse(s.open)
    }

    @Test fun multipleConsecutiveStops_oneHoldOnly() {
        startSession()
        val calls = AtomicInteger()
        val est = { calls.incrementAndGet(); vpn.establish() }
        assertEquals(TunGuard.Cover.NEW_HOLD, g.coverBeforeStop(true, est))
        assertEquals(TunGuard.Cover.KEPT_HOLD, g.coverBeforeStop(true, est))
        assertEquals(TunGuard.Cover.KEPT_HOLD, g.coverBeforeStop(true, est))
        assertEquals(1, calls.get())
        g.closeSessionIf(g.session)
        assertEquals(1, openFds().size)
    }

    @Test fun engineDeadWhileInHold_furtherStopsKeepHold() {
        startSession(); enterHold()
        val h = g.hold
        repeat(3) { assertEquals(TunGuard.Cover.KEPT_HOLD, enterHold()) }
        assertSame(h, g.hold); assertTrue(vpn.vpnNetworkUp)
    }

    @Test fun userStopReleasesEveryFdExactlyOnce() {
        startSession(); enterHold(); startSession(); enterHold()
        startSession(); vpn.failNextEstablish = 1; enterHold() // adopted session
        g.closeSession(); g.releaseHold(); g.releaseAll() // user stop path
        assertTrue(openFds().isEmpty())
        assertNoDoubleClose()
        assertFalse(vpn.vpnNetworkUp)
    }

    @Test fun concurrentCovers_neverTwoHolds() {
        repeat(50) {
            val v = FakeVpn(); val gg = TunGuard<Fd> { it.close() }
            gg.installSession(v.establish()!!)
            val barrier = CyclicBarrier(4)
            val done = CountDownLatch(4)
            repeat(4) {
                thread {
                    barrier.await()
                    gg.coverBeforeStop(true) { Thread.sleep(1); v.establish() }
                    done.countDown()
                }
            }
            assertTrue(done.await(5, TimeUnit.SECONDS))
            gg.closeSessionIf(gg.session)
            val open = v.all.filter { it.open }
            assertEquals("exactly one blocking interface", 1, open.size)
            assertSame(open.single(), gg.hold)
            v.all.forEach { assertTrue(it.closes <= 1) }
        }
    }

    /** Randomised lifecycle: R1/R2/R3 after every step. */
    @Test fun randomisedLifecycle_invariantsHold() {
        val r = Random(11)
        repeat(300) {
            val v = FakeVpn(); val gg = TunGuard<Fd> { it.close() }
            var holdWanted = false
            repeat(40) {
                v.failNextEstablish = if (r.nextInt(3) == 0) 1 else 0
                when (r.nextInt(5)) {
                    0 -> { // start a session (replaces a hold on success)
                        val fd = v.establish()
                        if (fd != null) {
                            gg.installSession(fd)
                            if (r.nextBoolean()) { // engine start fails
                                v.failNextEstablish = if (r.nextBoolean()) 1 else 0
                                val c = gg.onStartAbandoned(holdWanted, true) { v.establish() }
                                if (!holdWanted) assertEquals(TunGuard.Cover.NONE, c)
                            } else holdWanted = false
                        } else gg.onStartAbandoned(holdWanted, true) { v.establish() }
                    }
                    1, 2 -> if (gg.anyOpen) { // reconnect / failure stop -> hold
                        val c = gg.coverBeforeStop(true) { v.establish() }
                        assertTrue(c != TunGuard.Cover.NONE)
                        gg.closeSessionIf(gg.session)
                        holdWanted = true
                    }
                    3 -> { gg.closeSession(); gg.releaseHold(); holdWanted = false } // user stop
                    4 -> Unit
                }
                if (holdWanted) assertTrue("R1 violated", v.vpnNetworkUp)
                assertTrue("R2 violated", v.all.count { it.open } <= 1 || gg.session != null)
                v.all.forEach { assertTrue("R3 double close", it.closes <= 1) }
            }
            gg.releaseAll()
            assertTrue("R3 leak", v.all.none { it.open })
        }
    }

    @Test fun installSessionClosesStaleSession() {
        val a = startSession(); val b = startSession()
        assertFalse(a.open); assertTrue(b.open); assertNotNull(g.session)
    }
}
