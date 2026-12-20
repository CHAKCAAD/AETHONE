package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.atomic.AtomicInteger

/** AHRE M6 — the recovery keep (TUN level 1). Pure JVM. */
class RecoveryKeepTest {
    private fun decide(
        session: Int? = 5,
        live: Int = 5,
        stopGen: Int = 4,
        engine: Boolean = true,
        tun: Boolean = true,
        consentLost: Boolean = false,
        hold: Boolean = false,
        budget: Long? = 60_000,
        now: Long = 1_000,
    ) = RecoveryKeep.decide(session, live, stopGen, engine, tun, consentLost, hold, budget, now)

    private fun refused(d: RecoveryKeep.Decision) = (d as RecoveryKeep.Decision.Refuse).reason

    @Test fun verifiedLiveSession_isKept_withDeadline() {
        val d = decide() as RecoveryKeep.Decision.Keep
        assertEquals(61_000, d.deadlineMs)
        assertEquals(60_000, d.budgetMs)
    }

    @Test fun noOrZeroSession_refused() {
        assertEquals("no-session", refused(decide(session = null)))
        assertEquals("no-session", refused(decide(session = 0)))
    }

    @Test fun olderOrNewerThanLive_refusedAsStale() {
        assertEquals("stale", refused(decide(session = 4, live = 5)))
        assertEquals("stale", refused(decide(session = 6, live = 5)))
    }

    @Test fun sessionAlreadyCoveredByAStop_refused() {
        assertEquals("stale", refused(decide(session = 5, live = 5, stopGen = 5)))
    }

    @Test fun consentLost_refused_beforeAnythingElse() {
        assertEquals("consent-lost", refused(decide(consentLost = true, hold = true, tun = false)))
    }

    @Test fun holdActive_refused_neverTwoOwners() {
        assertEquals("hold-active", refused(decide(hold = true)))
    }

    @Test fun noTunOrNoEngine_refused() {
        assertEquals("no-tun", refused(decide(tun = false)))
        assertEquals("no-engine", refused(decide(engine = false)))
    }

    @Test fun badBudget_refused_andBudgetIsClamped() {
        assertEquals("bad-budget", refused(decide(budget = null)))
        assertEquals("bad-budget", refused(decide(budget = 0)))
        assertEquals("bad-budget", refused(decide(budget = -1)))
        val lo = decide(budget = 1) as RecoveryKeep.Decision.Keep
        assertEquals(RecoveryKeep.MIN_BUDGET_MS, lo.budgetMs)
        val hi = decide(budget = 10_000_000) as RecoveryKeep.Decision.Keep
        assertEquals(RecoveryKeep.MAX_BUDGET_MS, hi.budgetMs)
    }

    @Test fun watchdog_firesOnlyForTheCurrentKeep() {
        val s = RecoveryKeep.State()
        val a = s.begin(5, 100)
        val b = s.begin(5, 200)
        assertNull("superseded watchdog does nothing", s.expire(a.generation))
        assertNotNull(s.current)
        assertEquals(b, s.expire(b.generation))
        assertNull(s.current)
        assertNull("second fire is a no-op", s.expire(b.generation))
    }

    @Test fun clear_disarmsTheWatchdog() {
        val s = RecoveryKeep.State()
        val a = s.begin(7, 100)
        assertEquals(a, s.clear())
        assertNull(s.expire(a.generation))
        assertNull(s.clear())
    }

    @Test fun concurrentClearAndExpire_exactlyOneWins() {
        repeat(200) {
            val s = RecoveryKeep.State()
            val a = s.begin(3, 100)
            val wins = AtomicInteger()
            val barrier = CyclicBarrier(2)
            val t1 = Thread { barrier.await(); if (s.clear() != null) wins.incrementAndGet() }
            val t2 = Thread { barrier.await(); if (s.expire(a.generation) != null) wins.incrementAndGet() }
            t1.start(); t2.start(); t1.join(); t2.join()
            assertEquals(1, wins.get())
            assertNull(s.current)
        }
    }

    @Test fun generations_areMonotonic() {
        val s = RecoveryKeep.State()
        val g = (1..10).map { s.begin(1, 0).generation }
        assertTrue(g.zipWithNext().all { (x, y) -> y > x })
    }

    // ---- ending a keep (watchdog / terminal failure) ---------------------

    @Test fun end_liveSession_isTheGatedStop() {
        assertEquals(
            RecoveryKeep.EndAction.GATED_STOP,
            RecoveryKeep.endAction(keepSession = 5, serviceSession = 5, liveSession = 5, stopGeneration = 4),
        )
    }

    @Test fun end_newerStartNotedButNeverDelivered_isForced_notLeftRunning() {
        // the audit case: StopGate calls session 5's stop stale (6 noted),
        // but the service still serves 5 — it must still end.
        assertEquals(
            RecoveryKeep.EndAction.FORCE_STOP,
            RecoveryKeep.endAction(keepSession = 5, serviceSession = 5, liveSession = 6, stopGeneration = 4),
        )
    }

    @Test fun end_serviceAlreadyOnANewerAcceptedSession_isNothing() {
        assertEquals(
            RecoveryKeep.EndAction.NONE,
            RecoveryKeep.endAction(keepSession = 5, serviceSession = 6, liveSession = 6, stopGeneration = 4),
        )
    }

    @Test fun end_neverForcesAStopOfASessionTheServiceDoesNotServe() {
        for (svc in listOf(0, 4, 6, 7)) {
            val a = RecoveryKeep.endAction(keepSession = 5, serviceSession = svc, liveSession = 7, stopGeneration = 4)
            assertEquals("svc=$svc", RecoveryKeep.EndAction.NONE, a)
        }
    }
}
