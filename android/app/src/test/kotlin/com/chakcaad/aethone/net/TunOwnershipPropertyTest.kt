package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Random

/**
 * Security Phase 1.2 — FD ownership (brief §5 "FD ownership") and the
 * randomised lifecycle (the Phase 1.1 300 × 40 walk, extended with revoke,
 * takeover, establish null / early & late exceptions, PENDING stops and
 * stale callbacks). Invariants are the security requirements:
 *
 *  S1 BLOCKING only while the hold is OUR active interface;
 *  S2 PROTECTED only while the session is our active interface;
 *  S3 once Android told us (revoke delivered) and another package owns the
 *     VPN, nothing claims BLOCKING / PROTECTED;
 *  S4 no takeover of another VPN except by an explicit start;
 *  S5 no descriptor closed while the engine may read it;
 *  S6 no descriptor closed twice;
 *  S7 no orphan descriptor (every open fd has a logical owner);
 *  S8 session and hold are never the same descriptor;
 *  S9 at the end, after the engine stopped and everything was released,
 *     no descriptor of ours is open.
 */
class TunOwnershipPropertyTest {

    private fun check(m: ServiceModel, expectedTakeovers: Int, where: String) {
        val v = m.vpn
        val st = m.state()
        // The one window Android leaves: the system reset our interface and
        // the ONE-WAY onRevoke has not been delivered yet — nothing in the
        // process can observe it (documented OS limit). S1/S2 hold whenever
        // no revoke is in flight.
        val revokeInFlight = v.pendingRevokes.isNotEmpty()
        if (st == ProtectionState.BLOCKING && !revokeInFlight) {
            assertTrue("S1 $where", v.ourInterfaceUp && v.activeIface === m.guard.hold)
        }
        if (st == ProtectionState.PROTECTED && !revokeInFlight) {
            assertTrue("S2 $where", v.ourInterfaceUp && v.activeIface === m.guard.session)
        }
        if (v.ownerPkg != v.me && v.pendingRevokes.isEmpty()) {
            assertTrue("S3 $where: $st", st != ProtectionState.BLOCKING && st != ProtectionState.PROTECTED)
        }
        assertEquals("S4 $where", expectedTakeovers, v.takeoversByUs.get())
        assertTrue("S5 $where: ${v.closedWhileRead}", v.closedWhileRead.isEmpty())
        v.all.forEach { assertTrue("S6 $where: $it x${it.closes}", it.closes <= 1) }
        assertTrue("S7 $where: ${m.orphans()}", m.orphans().isEmpty())
        val s = m.guard.session
        if (s != null) assertNotSame("S8 $where", s, m.guard.hold)
    }

    @Test fun randomisedLifecycle_300x40_securityInvariants() {
        val r = Random(1202)
        var steps = 0
        repeat(300) { run ->
            val m = ServiceModel()
            val v = m.vpn
            var takeovers = 0
            repeat(40) { step ->
                val async = r.nextBoolean()
                val op = r.nextInt(12)
                when (op) {
                    0 -> { // explicit start by the app (the only legit prepare)
                        val prep = r.nextBoolean()
                        if (!m.engine.running && !m.engine.stopPending) {
                            if (prep && v.ownerPkg != v.me && v.me in v.consented &&
                                (v.alwaysOnPkg == null || v.alwaysOnPkg == v.me)
                            ) takeovers++
                            m.start(prepareFirst = prep)
                        }
                    }
                    1 -> m.requestStop(async)
                    2 -> { v.throwNext = if (r.nextBoolean()) AospVpnFake.Throw.EARLY else AospVpnFake.Throw.LATE; m.requestStop(async) }
                    3 -> { v.forceNullNext = true; m.requestStop(async) }
                    4 -> v.otherVpnTakesOver()
                    5 -> m.deliverRevokes(async)
                    6 -> v.userDisconnectsInSettings()
                    7 -> m.engine.completeStop()
                    8 -> if (!m.engine.running && !m.engine.stopPending) m.startFailsAfterEstablish()
                    9 -> m.userStop(async)
                    10 -> m.enterHold(async) { // a stale callback: revoke lands mid-attempt
                        val res = v.tryEstablish()
                        v.otherVpnTakesOver(); m.deliverRevokes()
                        res
                    }
                    // a start is only reserved when no engine exists (EngineLifecycle)
                    11 -> if (!m.engine.running && !m.engine.stopPending) {
                        v.throwNext = AospVpnFake.Throw.EARLY; m.startFailsAfterEstablish()
                    }
                }
                v.throwNext = null; v.forceNullNext = false
                steps++
                check(m, takeovers, "run=$run step=$step op=$op")
            }
            m.engine.completeStop(); m.userStop(); m.engine.stop(); m.guard.releaseAll()
            assertTrue("S9 run=$run: ${v.all.filter { it.open }}", v.all.none { it.open })
            assertTrue(v.closedWhileRead.isEmpty())
        }
        assertEquals(300 * 40, steps)
    }

    // ---- FD ownership (one test per brief bullet) -------------------------

    @Test fun f1_everyFdHasExactlyOneLogicalOwner() {
        val m = ServiceModel()
        m.start()
        m.vpn.throwNext = AospVpnFake.Throw.EARLY
        m.requestStop()
        assertTrue(m.guard.session == null && m.guard.hold != null)
        assertTrue(m.orphans().isEmpty())
    }

    @Test fun f2_fdReadByTheEngineNeverClosedEarly() {
        val m = ServiceModel()
        m.start()
        val s = m.guard.session!!
        m.vpn.throwNext = AospVpnFake.Throw.EARLY
        m.enterHold(asyncStop = true)
        m.userStop(asyncStop = true) // user disconnect while the stop is PENDING
        assertTrue(s.open)
        m.engine.completeStop()
        assertFalse(s.open)
        assertTrue(m.vpn.closedWhileRead.isEmpty())
    }

    @Test fun f3_adoptedFdNotClosedByAnOldTeardown() {
        val m = ServiceModel()
        m.start()
        val s = m.guard.session!!
        m.vpn.throwNext = AospVpnFake.Throw.EARLY
        m.enterHold(asyncStop = true)
        m.engine.completeStop() // the teardown that served s
        m.guard.onEngineStopped(s) // and a duplicate with a stale snapshot
        assertTrue(s.open)
        assertEquals(s, m.guard.hold)
    }

    @Test fun f4_noDoubleClose_acrossEveryRelease() {
        val m = ServiceModel()
        m.start(); m.requestStop(); m.start()
        m.vpn.throwNext = AospVpnFake.Throw.EARLY; m.requestStop()
        m.guard.releaseHold(); m.guard.releaseHold(); m.guard.releaseAll()
        m.onRevoke(); m.userStop(); m.engine.stop()
        m.vpn.all.forEach { assertTrue("$it", it.closes == 1) }
    }

    @Test fun f5_noOrphanAfterRevokeDuringPendingStop() {
        val m = ServiceModel()
        m.start()
        m.vpn.throwNext = AospVpnFake.Throw.EARLY
        m.enterHold(asyncStop = true)
        m.vpn.otherVpnTakesOver(); m.deliverRevokes(asyncStop = true)
        assertTrue(m.orphans().isEmpty())
        assertEquals(1, m.guard.snapshot().awaitingEngineStop)
        m.engine.completeStop()
        assertTrue(m.vpn.all.none { it.open })
    }

    @Test fun f6_replacementEstablishedBeforeThePreviousIsReleased() {
        val vpn = AospVpnFake()
        val closesWithoutCover = ArrayList<String>()
        val g = TunGuard<AospVpnFake.Fd> { fd ->
            // at the moment any fd closes while a hold is wanted, another
            // interface of ours must already own the network
            if (vpn.activeIface != null && vpn.activeIface !== fd) Unit
            else if (vpn.activeIface === fd) closesWithoutCover += "$fd"
            fd.close()
        }
        val t = g.ticket(); val s = vpn.establish()!!; g.installSession(s, t)
        g.coverBeforeStop { vpn.tryEstablish() }
        g.onEngineStopped(g.session)
        val t2 = g.ticket(); val n = vpn.establish()!!; g.installSession(n, t2) // replaces the hold
        g.coverBeforeStop { vpn.tryEstablish() }
        g.onEngineStopped(g.session)
        assertTrue("closed the active interface without a replacement: $closesWithoutCover", closesWithoutCover.isEmpty())
        assertTrue(vpn.ourInterfaceUp)
    }

    @Test fun f7_afterRevokeNoFdReportedAsProtecting() {
        val m = ServiceModel()
        m.start(); m.requestStop()
        m.vpn.otherVpnTakesOver(); m.deliverRevokes()
        val snap = m.guard.snapshot()
        assertFalse(snap.holdVerified)
        assertTrue(snap.consentLost)
        assertEquals(ProtectionState.REVOKED, m.state())
    }

    @Test fun f8_tunGuardAndProtectionStateAgreeOnEveryTransition() {
        val m = ServiceModel()
        fun agree() {
            val s = m.guard.snapshot()
            when (m.state()) {
                ProtectionState.BLOCKING -> assertTrue(m.holdWanted && s.holdVerified)
                ProtectionState.UNKNOWN -> assertTrue(m.holdWanted && s.hold && !s.holdVerified)
                ProtectionState.PROTECTED -> assertTrue(s.session && !s.consentLost && m.engine.running)
                ProtectionState.REVOKED -> assertTrue(s.consentLost)
                else -> assertFalse(s.consentLost)
            }
        }
        agree(); m.start(); agree(); m.requestStop(); agree()
        m.start(); agree(); m.vpn.throwNext = AospVpnFake.Throw.LATE; m.requestStop(); agree()
        m.vpn.otherVpnTakesOver(); agree(); m.deliverRevokes(); agree()
        m.start(prepareFirst = true); agree(); m.userStop(); agree()
    }
}
