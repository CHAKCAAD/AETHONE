package com.chakcaad.aethone.analytics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/// Battery phase 2 — the meter cadence under a virtual-time, single-thread
/// scheduler (no sleeps). Asserts the REAL scheduler queue, generations and
/// tick timestamps, not mocked calls.
class AdaptiveTickerTest {

    /// Deterministic stand-in for the meter's single-thread executor.
    class FakeScheduler : TickScheduler {
        private class Task(val at: Long, val seq: Long, val body: () -> Unit) { var cancelled = false }
        private val q = mutableListOf<Task>()
        private var seq = 0L
        var now = 0L
        var shutdown = false
        var refused = 0

        override fun schedule(delayMs: Long, task: () -> Unit): Cancellable? {
            if (shutdown) { refused++; return null }
            val t = Task(now + delayMs, seq++, task)
            q += t
            return Cancellable { t.cancelled = true; q.remove(t) }
        }

        override fun execute(task: () -> Unit): Boolean = schedule(0, task) != null

        /// Live (armed, not cancelled) DELAYED ticks.
        fun armed(): Int = q.count { !it.cancelled && it.at > now }
        fun queued(): Int = q.count { !it.cancelled }

        fun advance(ms: Long) {
            val end = now + ms
            while (true) {
                val next = q.filter { it.at <= end }.minWithOrNull(compareBy({ it.at }, { it.seq })) ?: break
                q.remove(next)
                now = maxOf(now, next.at)
                if (!next.cancelled) next.body()
            }
            now = end
        }

        fun drain() = advance(0)
    }

    private lateinit var s: FakeScheduler
    private val tickTimes = mutableListOf<Long>()
    private var traffic = false
    private var wakes = 0

    private fun ticker(): AdaptiveTicker =
        AdaptiveTicker(s, onTick = { tickTimes += s.now; traffic }, onWake = { wakes++ })

    @Before fun setUp() { s = FakeScheduler(); tickTimes.clear(); traffic = false; wakes = 0 }

    private fun idleToSlow(t: AdaptiveTicker) {
        t.start(false); s.drain()
        s.advance(10_000)
        assertTrue(t.slow)
    }

    // ---- A. normal cadence
    @Test fun a1_startsFastWithScreenOn() {
        val t = ticker(); t.start(true); s.drain()
        assertEquals(1_000L, t.pendingDelayMs)
        assertEquals(1, s.armed())
    }

    @Test fun a2_ticksEverySecond() {
        val t = ticker(); t.start(true); s.drain()
        s.advance(5_000)
        assertEquals(listOf(1_000L, 2_000L, 3_000L, 4_000L, 5_000L), tickTimes)
        assertFalse(t.slow)
    }

    @Test fun a3_a4_trafficKeepsFastWithScreenOff() {
        val t = ticker(); traffic = true; t.start(false); s.drain()
        s.advance(60_000)
        assertFalse(t.slow); assertEquals(60, tickTimes.size)
    }

    @Test fun screenOnNeverSlowsEvenIdle() {
        val t = ticker(); t.start(true); s.drain()
        s.advance(60_000)
        assertFalse(t.slow); assertEquals(0, t.quietTicks)
    }

    // ---- B. entering idle
    @Test fun b5_b6_nineQuietTicksStayFast() {
        val t = ticker(); t.start(false); s.drain()
        s.advance(9_000)
        assertEquals(9, t.quietTicks); assertFalse(t.slow)
        assertEquals(1_000L, t.pendingDelayMs)
    }

    @Test fun b7_b8_tenthQuietTickGoesSlowFifteenSeconds() {
        val t = ticker(); t.start(false); s.drain()
        s.advance(10_000)
        assertTrue(t.slow); assertEquals(15_000L, t.pendingDelayMs)
        s.advance(15_000)
        assertEquals(25_000L, tickTimes.last()); assertEquals(11, tickTimes.size)
    }

    @Test fun screenOffEventAfterStartEntersIdle() {
        val t = ticker(); t.start(true); s.drain()
        s.advance(3_000); t.onScreen(false); s.advance(10_000)
        assertTrue(t.slow)
    }

    // ---- C. immediate return
    @Test fun c9_c10_screenOnInSlowTicksImmediately() {
        val t = ticker(); idleToSlow(t)
        val before = tickTimes.size
        s.advance(4_000) // mid slow interval, no tick due yet
        assertEquals(before, tickTimes.size)
        t.onScreen(true); s.drain()
        assertEquals(before + 1, tickTimes.size)
        assertEquals(s.now, tickTimes.last())
        assertFalse(t.slow); assertEquals(1_000L, t.pendingDelayMs)
        assertEquals(1, s.armed()); assertEquals(1, wakes)
    }

    @Test fun c11_c12_firstByteInSlowReturnsFast() {
        val t = ticker(); idleToSlow(t)
        traffic = true; t.wakeFast(); s.drain()
        assertFalse(t.slow); assertEquals(1_000L, t.pendingDelayMs); assertEquals(1, s.armed())
    }

    @Test fun c13_concurrentCallbacksQueueOneWake() {
        val t = ticker(); idleToSlow(t)
        val g = t.generation
        repeat(50) { t.wakeFast() }
        t.onScreen(true)
        assertEquals(1, s.queued() - s.armed()) // one immediate task queued
        s.drain()
        assertEquals(g + 1, t.generation); assertEquals(1, s.armed()); assertEquals(1, wakes)
    }

    @Test fun wakeFastWhileFastIsNoop() {
        val t = ticker(); t.start(true); s.drain()
        val g = t.generation
        t.wakeFast(); s.drain()
        assertEquals(g, t.generation); assertEquals(0, wakes)
    }

    // ---- D. lifecycle
    @Test fun d14_endInFast() {
        val t = ticker(); t.start(true); s.drain()
        s.execute { t.stopOnSchedulerThread() }; s.drain()
        assertTrue(t.stopped); assertEquals(0, s.armed())
        s.advance(60_000); assertTrue(tickTimes.isEmpty())
    }

    @Test fun d15_endInSlowRemovesFifteenSecondTick() {
        val t = ticker(); idleToSlow(t)
        val n = tickTimes.size
        s.execute { t.stopOnSchedulerThread() }; s.drain()
        assertEquals(0, s.armed()); assertEquals(-1L, t.pendingDelayMs)
        s.advance(60_000); assertEquals(n, tickTimes.size)
    }

    @Test fun d16_newSessionRightAfterEndIsIndependent() {
        val old = ticker(); idleToSlow(old)
        s.execute { old.stopOnSchedulerThread() }
        val fresh = ticker(); fresh.start(true); s.drain()
        assertEquals(1, s.armed()); assertFalse(fresh.slow)
        s.advance(3_000)
        assertEquals(3, tickTimes.count { it > 10_000 })
    }

    @Test fun d17_staleCallbackAfterEndIsIgnored() {
        val t = ticker(); idleToSlow(t)
        s.execute { t.stopOnSchedulerThread() }; s.drain()
        t.wakeFast(); t.onScreen(true); s.drain()
        assertEquals(0, s.queued()); assertEquals(0, wakes)
    }

    @Test fun d18_screenOnRacingEnd_wakeQueuedFirst() {
        val t = ticker(); idleToSlow(t)
        t.onScreen(true)                         // wake queued
        s.execute { t.stopOnSchedulerThread() }  // end queued after it
        s.drain()
        assertTrue(t.stopped); assertEquals(0, s.armed())
        s.advance(30_000); assertEquals(0, s.queued())
    }

    @Test fun d18b_screenOnRacingEnd_endFirst() {
        val t = ticker(); idleToSlow(t)
        s.execute { t.stopOnSchedulerThread() }
        t.onScreen(true)
        s.drain()
        assertEquals(0, wakes); assertEquals(0, s.armed())
    }

    @Test fun d19_screenOffRacingBegin_eventWins() {
        val t = ticker()
        t.onScreen(false)        // receiver already registered, event lands
        t.start(true)            // stale read must not override it
        s.drain(); s.advance(10_000)
        assertTrue(t.slow)
    }

    @Test fun d20_oldGenerationTickNeverRuns() {
        val t = ticker(); idleToSlow(t)
        val g = t.generation
        t.onScreen(true); s.drain()
        assertEquals(g + 1, t.generation)
        val n = tickTimes.size
        s.advance(15_000) // the cancelled slow tick's slot
        assertEquals(n + 15, tickTimes.size) // only the 1 s loop ticked
    }

    // ---- E. scheduler
    @Test fun e21_neverTwoLoops() {
        val t = ticker(); idleToSlow(t)
        repeat(5) {
            t.onScreen(true); s.drain(); s.advance(2_000)
            t.onScreen(false); s.advance(12_000)
            assertTrue(s.armed() <= 1)
        }
        assertEquals(1, s.armed())
    }

    @Test fun e22_wakeCancelsPendingSlowTick() {
        val t = ticker(); idleToSlow(t)
        assertEquals(1, s.armed()); assertEquals(15_000L, t.pendingDelayMs)
        t.onScreen(true); s.drain()
        assertEquals(1, s.armed()); assertEquals(1_000L, t.pendingDelayMs)
    }

    @Test fun e23_e24_rejectedAfterShutdown() {
        val t = ticker(); idleToSlow(t)
        s.shutdown = true
        t.wakeFast()                       // execute refused
        assertTrue(t.slow)
        s.shutdown = false
        t.wakeFast(); s.drain()            // flag was released: a later wake works
        assertFalse(t.slow)
        s.shutdown = true
        s.advance(1_000)                   // tick runs, re-arm refused
        assertEquals(-1L, t.pendingDelayMs); assertTrue(s.refused > 0)
    }

    @Test fun e25_stopIsIdempotent() {
        val t = ticker(); t.start(true); s.drain()
        s.execute { t.stopOnSchedulerThread(); t.stopOnSchedulerThread() }; s.drain()
        t.stopOnSchedulerThread()
        assertTrue(t.stopped); assertEquals(0, s.queued())
    }

    @Test fun tickThrowingKeepsLoopAlive() {
        val t = AdaptiveTicker(s, onTick = { throw IllegalStateException("x") })
        t.start(true); s.drain(); s.advance(3_000)
        assertEquals(1, s.armed())
    }
}
