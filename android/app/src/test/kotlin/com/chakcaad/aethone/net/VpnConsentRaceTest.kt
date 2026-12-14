package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * Security Phase 1.2 — the VPN consent race and revocation safety, against
 * [AospVpnFake] (the AOSP contract) through [ServiceModel] (the service's
 * call order). Expectations come from the security requirements:
 *
 *  * BLOCKING only while an interface of ours really owns the VPN network;
 *  * nothing is held / claimed after the consent is lost or revoked;
 *  * no takeover of another VPN from a stop / hold / cleanup path;
 *  * no descriptor closed while the engine may read it, none twice, none
 *    orphaned.
 *
 * Numbering follows the Phase 1.2 brief, section 5 ("race tests").
 */
class VpnConsentRaceTest {
    private val m = ServiceModel()
    private val vpn get() = m.vpn
    private val g get() = m.guard

    private fun assertNeverFalseBlocking() {
        if (m.state() == ProtectionState.BLOCKING) {
            assertTrue("BLOCKING without an active interface of ours", vpn.ourInterfaceUp)
            assertSame("BLOCKING but the hold is not the active interface", vpn.activeIface, g.hold)
        }
        if (m.state() == ProtectionState.PROTECTED) {
            assertSame(vpn.activeIface, g.session)
            assertTrue(vpn.ourInterfaceUp)
        }
    }

    private fun assertFdHygiene() {
        assertTrue("closed while the engine read it: ${vpn.closedWhileRead}", vpn.closedWhileRead.isEmpty())
        vpn.all.forEach { assertTrue("$it closed ${it.closes}x", it.closes <= 1) }
        assertTrue("orphan fds: ${m.orphans()}", m.orphans().isEmpty())
    }

    // 1
    @Test fun r01_consentValid_holdEstablished_blockingAndSeamless() {
        assertTrue(m.start())
        val s = g.session!!
        m.requestStop()
        assertEquals(TunGuard.Cover.NEW_HOLD, m.lastCover)
        assertEquals(ProtectionState.BLOCKING, m.state())
        assertTrue(vpn.ourInterfaceUp)
        assertFalse("old session closed after the new hold owns the network", s.open)
        assertNeverFalseBlocking(); assertFdHygiene()
    }

    // 2
    @Test fun r02_establishReturnsNull_isConsentLost_noAdoption_noTakeover() {
        m.start()
        val s = g.session!!
        vpn.forceNullNext = true
        m.requestStop()
        assertEquals(TunGuard.Cover.CONSENT_LOST, m.lastCover)
        assertNull("null must never be adopted as a hold", g.hold)
        assertEquals(0, g.adoptions)
        assertNotEquals(ProtectionState.BLOCKING, m.state())
        assertFalse("teardown closed the session after the engine stopped", s.open)
        assertEquals(0, vpn.prepareCalls.get())
        assertFdHygiene()
    }

    // 3
    @Test fun r03_establishThrowsEarly_sessionKeptUnverified_reportedUnknown() {
        m.start()
        val s = g.session!!
        vpn.throwNext = AospVpnFake.Throw.EARLY
        m.requestStop()
        assertEquals(TunGuard.Cover.ADOPTED_UNVERIFIED, m.lastCover)
        assertSame(s, g.hold)
        assertTrue("never closed: closing could only open a path", s.open)
        assertTrue(vpn.ourInterfaceUp) // early throw: AOSP left it untouched
        assertEquals("unproven -> UNKNOWN, never BLOCKING", ProtectionState.UNKNOWN, m.state())
        assertFdHygiene()
    }

    @Test fun r03b_establishThrowsLate_oldInterfaceDead_stillNeverBlocking() {
        m.start()
        vpn.throwNext = AospVpnFake.Throw.LATE
        m.requestStop()
        assertEquals(TunGuard.Cover.ADOPTED_UNVERIFIED, m.lastCover)
        assertFalse(vpn.ourInterfaceUp)
        assertEquals(ProtectionState.UNKNOWN, m.state())
        assertNeverFalseBlocking(); assertFdHygiene()
    }

    // 4
    @Test fun r04_consentLostBeforeEstablish_noHold_otherVpnKeepsTheNetwork() {
        m.start()
        assertTrue(vpn.otherVpnTakesOver())
        m.requestStop()
        assertEquals(TunGuard.Cover.CONSENT_LOST, m.lastCover)
        assertEquals(AospVpnFake.OTHER, vpn.ownerPkg)
        assertEquals(0, vpn.takeoversByUs.get())
        assertEquals(ProtectionState.REVOKED, m.state())
        m.deliverRevokes()
        assertEquals(ProtectionState.REVOKED, m.state())
        assertTrue(vpn.all.none { it.open })
        assertFdHygiene()
    }

    // 5 — the Phase 1.1 order: a consent check said "ok", then the consent
    // was lost, then establish() ran.
    @Test fun r05_consentLostAfterCheck_beforeEstablish_notAdopted() {
        m.start()
        val s = g.session!!
        assertTrue("the stale check", vpn.prepare()) // what Phase 1.1 sampled
        vpn.beforeEstablish = { vpn.otherVpnTakesOver() }
        m.requestStop()
        assertEquals(TunGuard.Cover.CONSENT_LOST, m.lastCover)
        assertNull(g.hold)
        assertFalse(s.open)
        assertEquals(ProtectionState.REVOKED, m.state())
        assertEquals(AospVpnFake.OTHER, vpn.ownerPkg)
        assertFdHygiene()
    }

    // 6
    @Test fun r06_revokedWhileTheHoldCallbackRuns_freshFdDropped() {
        m.start()
        var fresh: AospVpnFake.Fd? = null
        val ok = m.enterHold(establish = {
            val r = vpn.tryEstablish()
            fresh = (r as TunGuard.Establish.Ok).fd
            vpn.otherVpnTakesOver()
            m.deliverRevokes() // binder thread: onRevoke while the callback is in flight
            r
        })
        assertFalse(ok)
        assertEquals(TunGuard.Cover.CONSENT_LOST, m.lastCover)
        assertNull(g.hold)
        assertFalse("the stale fresh hold is closed", fresh!!.open)
        assertEquals(ProtectionState.REVOKED, m.state())
        assertFdHygiene()
    }

    // 7
    @Test fun r07_nullAndTheRevokeArrives_revokedNotHolding() {
        m.start()
        vpn.userDisconnectsInSettings()
        m.requestStop()
        assertEquals(TunGuard.Cover.CONSENT_LOST, m.lastCover)
        assertEquals(1, m.deliverRevokes())
        assertEquals(ProtectionState.REVOKED, m.state())
        assertFalse(g.anyOpen)
        assertEquals(AospVpnFake.LEGACY, vpn.ownerPkg) // the user's "Disconnect" stands
        assertEquals(0, vpn.prepareCalls.get())
        assertFdHygiene()
    }

    // 8 — not reachable on AOSP (null => not owner / no consent). On a ROM
    // that deviated, the guard still fails safe for the STATE: no adoption,
    // nothing claimed; the possible traffic consequence is a Redmi test.
    @Test fun r08_nullWhileConsentStillValid_failSafeReporting() {
        m.start()
        vpn.forceNullNext = true
        m.requestStop()
        assertEquals(TunGuard.Cover.CONSENT_LOST, m.lastCover)
        assertNotEquals(ProtectionState.BLOCKING, m.state())
        assertNotEquals(ProtectionState.PROTECTED, m.state())
        assertEquals(me(), vpn.ownerPkg)
        assertEquals("no takeover-capable re-check", 0, vpn.prepareCalls.get())
        assertFdHygiene()
    }

    private fun me() = vpn.me

    // 9
    @Test fun r09_onRevokeConcurrentWithHoldCreation() {
        repeat(100) {
            val mm = ServiceModel()
            mm.start()
            val inEstablish = CountDownLatch(1)
            val revoked = CountDownLatch(1)
            val t = thread {
                inEstablish.await()
                mm.vpn.otherVpnTakesOver()
                mm.deliverRevokes()
                revoked.countDown()
            }
            val ok = mm.enterHold(establish = {
                val r = mm.vpn.tryEstablish()
                inEstablish.countDown()
                revoked.await(5, TimeUnit.SECONDS)
                r
            })
            t.join()
            assertFalse(ok)
            assertNull(mm.guard.hold)
            assertEquals(ProtectionState.REVOKED, mm.state())
            mm.userStop()
            assertTrue(mm.vpn.all.none { it.open })
            mm.vpn.all.forEach { assertTrue(it.closes <= 1) }
            assertTrue(mm.vpn.closedWhileRead.isEmpty())
        }
    }

    // 10
    @Test fun r10_revokeDuringStarting_sessionClosedOnlyAfterTheEngine() {
        // STARTING: the TUN is installed, the native start has not resolved.
        val ticket = g.ticket()
        val fd = vpn.establish()!!
        g.installSession(fd, ticket)
        m.engine.start(fd) // native start in flight (reading)
        vpn.otherVpnTakesOver()
        // the revoke during STARTING is recorded; its stop runs once the
        // native start resolved (EngineLifecycle) -> modelled as PENDING
        g.onRevoked()
        m.engine.stop(async = true)
        assertTrue("engine may read: not closed yet", fd.open)
        assertEquals(ProtectionState.REVOKED, m.state())
        m.engine.completeStop()
        assertFalse(fd.open)
        assertFdHygiene()
    }

    // 11
    @Test fun r11_revokeWhileStopPending_adoptedFdWaitsForTheEngine() {
        m.start()
        val s = g.session!!
        vpn.throwNext = AospVpnFake.Throw.EARLY
        assertTrue(m.enterHold(asyncStop = true)) // adopted; stop PENDING
        assertSame(s, g.hold)
        vpn.otherVpnTakesOver()
        m.deliverRevokes(asyncStop = true) // onRevoke: stop JOINED + releaseHold
        assertTrue("I2: never closed under a live reader", s.open)
        assertNull(g.hold)
        assertEquals(1, g.snapshot().awaitingEngineStop)
        assertEquals(ProtectionState.REVOKED, m.state())
        m.engine.completeStop()
        assertFalse(s.open)
        assertFdHygiene()
    }

    @Test fun r11b_revokeWhileStopping_freshHoldClosedAtOnce() {
        m.start()
        assertTrue(m.enterHold(asyncStop = true))
        val h = g.hold!!
        vpn.otherVpnTakesOver()
        m.deliverRevokes(asyncStop = true)
        assertFalse("never read by the engine: closed now", h.open)
        m.engine.completeStop()
        assertTrue(vpn.all.none { it.open })
        assertFdHygiene()
    }

    // 12
    @Test fun r12_anotherVpnBetweenTwoChecks_neverTakenBack() {
        m.start()
        vpn.otherVpnTakesOver()
        repeat(3) { m.requestStop() } // reconnect stops racing the revoke
        m.startAbandoned()
        assertEquals(AospVpnFake.OTHER, vpn.ownerPkg)
        assertEquals(0, vpn.takeoversByUs.get())
        assertEquals(0, vpn.prepareCalls.get())
        m.deliverRevokes()
        assertEquals(ProtectionState.REVOKED, m.state())
        assertFdHygiene()
    }

    /** Why the guard must not use prepare() as a "re-check": it is a takeover. */
    @Test fun r12b_contract_prepareIsATakeoverNotAQuery() {
        m.start()
        vpn.otherVpnTakesOver()
        assertTrue(vpn.prepare()) // "consent ok" ...
        assertEquals(vpn.me, vpn.ownerPkg) // ... because it just dethroned the other VPN
        assertEquals(1, vpn.takeoversByUs.get())
        vpn.alwaysOnPkg = AospVpnFake.OTHER
        vpn.otherVpnTakesOver()
        assertFalse("an always-on owner cannot be dethroned", vpn.prepare())
    }

    // 13
    @Test fun r13_staleCallbackAfterTheSessionChanged_cannotCorruptIt() {
        m.start()
        var newSession: AospVpnFake.Fd? = null
        val ok = m.enterHold(establish = {
            // while this (old) attempt is in flight: revoke, then the user
            // explicitly reconnects (prepare + a new session)
            vpn.otherVpnTakesOver()
            m.deliverRevokes()
            assertTrue(m.start(prepareFirst = true))
            newSession = g.session
            TunGuard.Establish.Threw(IllegalStateException("old attempt"))
        })
        assertFalse(ok)
        assertSame("the new session survives the stale result", newSession, g.session)
        assertNull(g.hold)
        assertFalse("the stale result must not re-latch the revoke", g.consentLost)
        assertEquals(ProtectionState.PROTECTED, m.state())
        assertFdHygiene()
    }

    // 14
    @Test fun r14_repeatedStopsAndRevokes_idempotent() {
        m.start()
        m.requestStop(); m.requestStop()
        vpn.otherVpnTakesOver()
        m.deliverRevokes()
        m.onRevoke(); m.onRevoke()
        m.requestStop(); m.userStop(); m.userStop()
        assertFalse(g.anyOpen)
        assertTrue(vpn.all.none { it.open })
        assertEquals(ProtectionState.REVOKED, m.state())
        assertFdHygiene()
    }

    // 15
    @Test fun r15_fourThreads_holdStopRevokeCover() {
        repeat(150) { round ->
            val mm = ServiceModel()
            mm.start()
            if (round % 3 == 0) mm.vpn.throwNext = AospVpnFake.Throw.EARLY
            val barrier = CyclicBarrier(4)
            val done = CountDownLatch(4)
            val ops = listOf(
                { mm.requestStop() },
                { mm.guard.coverBeforeStop { mm.vpn.tryEstablish() } },
                { mm.vpn.otherVpnTakesOver(); mm.deliverRevokes() },
                { mm.userStop() },
            )
            ops.forEach { op -> thread { barrier.await(); try { op() } finally { done.countDown() } } }
            assertTrue(done.await(10, TimeUnit.SECONDS))
            mm.deliverRevokes()
            // after the revoke nothing may claim protection or blocking
            assertTrue(mm.state() == ProtectionState.REVOKED)
            assertTrue(mm.vpn.closedWhileRead.isEmpty())
            mm.vpn.all.forEach { assertTrue("$it closed ${it.closes}x", it.closes <= 1) }
            mm.engine.completeStop(); mm.userStop(); mm.guard.releaseAll()
            mm.engine.stop()
            assertTrue("leak: ${mm.vpn.all.filter { it.open }}", mm.vpn.all.none { it.open })
            assertEquals(AospVpnFake.OTHER, mm.vpn.ownerPkg)
        }
    }

    // 16
    @Test fun r16_unexpectedErrorInTheHoldCallback_unverifiedNeverBlocking() {
        m.start()
        val s = g.session!!
        assertTrue(m.enterHold(establish = { throw OutOfMemoryError("synthetic") }))
        assertEquals(TunGuard.Cover.ADOPTED_UNVERIFIED, m.lastCover)
        assertSame(s, g.hold)
        assertEquals(ProtectionState.UNKNOWN, m.state())
        // a later successful attempt upgrades to a verified hold and releases the adopted fd
        assertTrue(m.enterHold())
        assertEquals(TunGuard.Cover.NEW_HOLD, m.lastCover)
        assertFalse(s.open)
        assertEquals(ProtectionState.BLOCKING, m.state())
        assertFdHygiene()
    }

    @Test fun r16b_unverifiedThenNull_isConsentLost() {
        m.start()
        vpn.throwNext = AospVpnFake.Throw.EARLY
        m.requestStop()
        vpn.otherVpnTakesOver()
        m.requestStop() // no revoke yet: establish null
        assertEquals(ProtectionState.REVOKED, m.state())
        assertEquals(AospVpnFake.OTHER, vpn.ownerPkg)
        m.deliverRevokes()
        assertTrue(vpn.all.none { it.open })
        assertFdHygiene()
    }

    @Test fun startAfterRevoke_explicitConnect_clearsTheLatch() {
        m.start()
        vpn.otherVpnTakesOver(); m.deliverRevokes()
        assertEquals(ProtectionState.REVOKED, m.state())
        assertTrue(m.start(prepareFirst = true)) // the user connects again
        assertFalse(g.consentLost)
        assertEquals(ProtectionState.PROTECTED, m.state())
        m.requestStop()
        assertEquals(ProtectionState.BLOCKING, m.state())
        assertFdHygiene()
    }

    @Test fun startCleanupDuringHold_afterTakeover_noTakeBack() {
        m.start(); m.requestStop()
        assertEquals(ProtectionState.BLOCKING, m.state())
        vpn.otherVpnTakesOver() // revoke not delivered yet
        assertEquals(TunGuard.Cover.CONSENT_LOST, m.startFailsAfterEstablish())
        assertEquals(AospVpnFake.OTHER, vpn.ownerPkg)
        assertEquals(0, vpn.prepareCalls.get())
        m.deliverRevokes()
        assertEquals(ProtectionState.REVOKED, m.state())
        assertTrue(vpn.all.none { it.open })
        assertFdHygiene()
    }
}
