package com.chakcaad.aethone.analytics

import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// Battery 2.4 — STARTING vs stop/revoke/destroy. Pure JVM, a fake native
/// engine driven by latches and barriers (no sleeps, no timing guesses).
/// The fake mirrors the service's start path (AethoneVpnService.startTunnel):
/// reserve -> establish fd -> enterNative -> nativeStart -> resolve.
class EngineLifecycleStartRaceTest {

    private val gate = CounterReadGate()
    private val events = Collections.synchronizedList(mutableListOf<String>())
    private val stopThreads = AtomicInteger()
    private val lc = EngineLifecycle(gate, 100) {
        stopThreads.incrementAndGet()
        Executors.newSingleThreadExecutor { r -> Thread(r, "aethone-engine-stop") }
    }

    // ------------------------------------------------------ fake engine --
    private val alive = AtomicBoolean(false)        // native engine exists
    private val inNativeStart = AtomicBoolean(false)
    private val overlap = AtomicInteger()            // nativeStop while nativeStart ran
    private val nativeStarts = AtomicInteger()
    private val nativeStops = AtomicInteger()
    private val establishes = AtomicInteger()
    private val fdOpen = AtomicBoolean(false)
    private val fdCloses = AtomicInteger()
    private val meterEnds = AtomicInteger()
    private val teardowns = AtomicInteger()
    private val snapshotValue = AtomicReference<Long?>(null)

    private fun fakeNativeStop() {
        if (inNativeStart.get()) overlap.incrementAndGet()
        nativeStops.incrementAndGet()
        events += "native-stop-enter"
        alive.set(false)                             // idempotent: no-op when none
        events += "native-stop-return"
        events += "last-tcp-callback"                // the join delivers the last reports
    }

    private fun closeFd() {
        if (fdOpen.compareAndSet(true, false)) fdCloses.incrementAndGet()
        events += "fd-close"
    }

    private val startCleanup: () -> Unit = {
        events += "start-cleanup"
        meterEnds.incrementAndGet(); events += "meter-end"
        closeFd()
    }

    /// The service's stopTunnel, as a fake.
    private fun requestStop(failNative: Boolean = false): EngineLifecycle.StopResult {
        events += "stop-requested"
        val r = lc.stop(
            snapshot = { snapshotValue.set(gate.finalRead { 42L }) },
            snapshotUnavailable = { snapshotValue.set(-1L) },
            nativeStop = {
                if (failNative) { events += "native-stop-throw"; throw IllegalStateException("stop") }
                fakeNativeStop()
            },
            teardown = {
                teardowns.incrementAndGet()
                meterEnds.incrementAndGet(); events += "meter-end"
                closeFd()
            },
        )
        if (r == EngineLifecycle.StopResult.AFTER_START) events += "stop-pending"
        return r
    }

    /// The service's start path; [native] plays nativeStart.
    private fun serviceStart(native: () -> Int): EngineLifecycle.StartOutcome? {
        val tok = lc.reserveStart() ?: return null
        events += "start-reserved"
        establishes.incrementAndGet(); fdOpen.set(true)
        if (!lc.enterNative(tok)) {
            return lc.startFailed(tok, EngineLifecycle.StartFailure.NO_ENGINE, startCleanup)
        }
        val rc = try {
            nativeStarts.incrementAndGet()
            inNativeStart.set(true)
            try { native() } finally { inNativeStart.set(false) }
        } catch (t: Throwable) {
            return lc.startFailed(tok, EngineLifecycle.StartFailure.UNKNOWN, startCleanup) { fakeNativeStop() }
        }
        if (rc != 0) {
            val f = if (rc == -7) EngineLifecycle.StartFailure.FOREIGN_ENGINE else EngineLifecycle.StartFailure.NO_ENGINE
            return lc.startFailed(tok, f, startCleanup)
        }
        events += "native-start-success"
        return lc.startSucceeded(tok)
    }

    /// nativeStart that blocks inside until [release]; [result] decides.
    private class HeldStart(val result: () -> Int) {
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
    }

    private fun held(h: HeldStart): () -> Int = {
        events += "native-start-enter"
        h.entered.countDown()
        check(h.release.await(5, TimeUnit.SECONDS)) { "never released" }
        h.result()
    }

    private fun startThread(h: HeldStart, out: AtomicReference<EngineLifecycle.StartOutcome?>, name: String = "main-start"): Thread =
        Thread({ out.set(serviceStart(held(h))) }, name).apply {
            start()
            assertTrue(h.entered.await(5, TimeUnit.SECONDS))
        }

    private fun assertNoOrphan() {
        assertEquals(0, overlap.get())
        assertFalse("engine left alive", alive.get())
        assertFalse("fd left open", fdOpen.get())
        assertEquals(EngineLifecycle.State.STOPPED, lc.state())
        assertEquals(CounterReadGate.State.STOPPED, gate.state())
    }

    // ------------------------------------------------------------- J1 --
    @Test fun j1_stopBeforeNativeStart() {
        val tok = lc.reserveStart()!!
        establishes.incrementAndGet(); fdOpen.set(true)
        assertEquals(EngineLifecycle.StopResult.AFTER_START, requestStop())
        assertFalse(lc.enterNative(tok))                 // native start never called
        assertEquals(EngineLifecycle.StartOutcome.STOPPED,
            lc.startFailed(tok, EngineLifecycle.StartFailure.NO_ENGINE, startCleanup))
        assertEquals(0, nativeStarts.get()); assertEquals(0, nativeStops.get())
        assertEquals(1, fdCloses.get()); assertEquals(1, meterEnds.get())
        assertEquals(0, teardowns.get())                 // satisfied by the cleanup, once
        assertNoOrphan()
        assertNotNull(lc.reserveStart())                 // the slot is free again
    }

    // ------------------------------------------------------------- J2 --
    @Test fun j2_stopDuringActiveNativeStart_success() {
        val h = HeldStart { alive.set(true); 0 }
        val out = AtomicReference<EngineLifecycle.StartOutcome?>()
        val t = startThread(h, out)
        assertEquals(EngineLifecycle.StopResult.AFTER_START, requestStop())
        // nothing moved while the native start is still inside
        assertEquals(0, nativeStops.get())
        assertEquals(CounterReadGate.State.STOPPED, gate.state())
        assertEquals(-1L, gate.read { 1L })
        assertTrue(fdOpen.get())
        assertEquals(0, meterEnds.get())
        assertNull(lc.reserveStart())                    // no second start
        assertEquals(EngineLifecycle.StopResult.JOINED,
            lc.stop({ error("joined snapshot") }, { error("joined") }, { error("joined nativeStop") }, { error("joined teardown") }))
        h.release.countDown(); t.join()
        events += if (lc.state() == EngineLifecycle.State.STOPPED) "stopped" else "not-stopped"
        assertEquals(EngineLifecycle.StartOutcome.STOPPED, out.get())
        assertEquals(
            listOf(
                "start-reserved", "native-start-enter", "stop-requested", "stop-pending",
                "native-start-success", "native-stop-enter", "native-stop-return",
                "last-tcp-callback", "meter-end", "fd-close", "stopped",
            ),
            events,
        )
        assertEquals(42L, snapshotValue.get())           // valid final read, gate never OPEN
        assertEquals(1, nativeStops.get()); assertEquals(1, teardowns.get()); assertEquals(1, fdCloses.get())
        assertEquals(0, stopThreads.get())               // ran on the starting thread
        assertNoOrphan()
    }

    // ------------------------------------------------------------- J3 --
    @Test fun j3_stopDuringNativeStart_errorCode() {
        val h = HeldStart { -16 }                        // ZEPTUN_ERR_CONFIG: no engine
        val out = AtomicReference<EngineLifecycle.StartOutcome?>()
        val t = startThread(h, out)
        assertEquals(EngineLifecycle.StopResult.AFTER_START, requestStop())
        h.release.countDown(); t.join()
        assertEquals(EngineLifecycle.StartOutcome.STOPPED, out.get())   // the stop counts as done
        assertEquals(0, nativeStops.get())               // no nativeStop on an engine that is not there
        assertEquals(1, meterEnds.get()); assertEquals(1, fdCloses.get())
        assertEquals(0, teardowns.get())
        assertNoOrphan()
        assertNotNull(lc.reserveStart())
    }

    @Test fun j3b_alreadyRunningIsForeignEngine_failClosed() {
        val h = HeldStart { -7 }                         // ZEPTUN_ERR_ALREADY_RUNNING
        val out = AtomicReference<EngineLifecycle.StartOutcome?>()
        val t = startThread(h, out)
        requestStop()
        h.release.countDown(); t.join()
        assertEquals(EngineLifecycle.StartOutcome.STOP_FAILED, out.get())
        assertEquals(EngineLifecycle.State.STOP_FAILED, lc.state())
        assertFalse(fdOpen.get())                         // only this start's own fd released
        assertEquals(0, nativeStops.get())                // the foreign engine is not touched
        assertNull(lc.reserveStart())
        assertEquals(CounterReadGate.State.STOPPED, gate.state())
    }

    // ------------------------------------------------------------- J4 --
    @Test fun j4_stopDuringNativeStart_exception() {
        val h = HeldStart { alive.set(true); throw IllegalStateException("jni") } // effect unknown
        val out = AtomicReference<EngineLifecycle.StartOutcome?>()
        val t = startThread(h, out)
        assertEquals(EngineLifecycle.StopResult.AFTER_START, requestStop())
        h.release.countDown(); t.join()
        assertEquals(EngineLifecycle.StartOutcome.STOPPED, out.get())
        assertEquals(1, nativeStops.get())               // idempotent stop clears a maybe-engine
        assertEquals(1, meterEnds.get()); assertEquals(1, fdCloses.get())
        assertEquals(CounterReadGate.State.STOPPED, gate.state())       // never OPEN
        assertNoOrphan()
        assertNotNull(lc.reserveStart())
    }

    @Test fun j4b_exceptionWithoutStop_thenStopIsNotRunning() {
        val out = serviceStart { throw IllegalStateException("jni") }
        assertEquals(EngineLifecycle.StartOutcome.FAILED, out)
        assertEquals(EngineLifecycle.State.STOPPED, lc.state())         // not stuck in STARTING
        assertEquals(EngineLifecycle.StopResult.NOT_RUNNING, requestStop())
        assertNotNull(lc.reserveStart())
    }

    // ------------------------------------------------------------- J5 --
    @Test fun j5_revokeDuringStarting() {
        val h = HeldStart { alive.set(true); 0 }
        val out = AtomicReference<EngineLifecycle.StartOutcome?>()
        val t = startThread(h, out)
        val rev = AtomicReference<EngineLifecycle.StopResult>()
        Thread({ rev.set(requestStop()) }, "Binder:revoke").apply { start(); join() }
        assertEquals(EngineLifecycle.StopResult.AFTER_START, rev.get())
        assertTrue(fdOpen.get()); assertEquals(0, nativeStops.get())
        h.release.countDown(); t.join()
        assertEquals(EngineLifecycle.StartOutcome.STOPPED, out.get())
        assertNotEquals(EngineLifecycle.State.RUNNING, lc.state())
        assertEquals(1, nativeStops.get()); assertEquals(1, teardowns.get())
        assertNoOrphan()
    }

    // ------------------------------------------------------------- J6 --
    @Test fun j6_destroyDuringStarting() {
        val h = HeldStart { alive.set(true); 0 }
        val out = AtomicReference<EngineLifecycle.StartOutcome?>()
        val t = startThread(h, out)
        assertEquals(EngineLifecycle.StopResult.AFTER_START, requestStop())   // onDestroy
        // no early teardown of anything the start still owns
        assertTrue(fdOpen.get()); assertEquals(0, meterEnds.get()); assertEquals(0, teardowns.get())
        assertEquals(EngineLifecycle.State.STARTING, lc.state())
        h.release.countDown(); t.join()
        assertEquals(EngineLifecycle.StartOutcome.STOPPED, out.get())
        assertEquals(1, teardowns.get()); assertEquals(1, nativeStops.get())
        assertEquals(0, stopThreads.get())               // no executor created, none left behind
        assertEquals(0, Thread.getAllStackTraces().keys.count { it.name == "aethone-engine-stop" && it.isAlive })
        assertNoOrphan()
    }

    // ------------------------------------------------------------- J7 --
    @Test fun j7_secondStartDuringStarting() {
        val h = HeldStart { alive.set(true); 0 }
        val out = AtomicReference<EngineLifecycle.StartOutcome?>()
        val t = startThread(h, out)
        assertNull(serviceStart { error("second native start") })      // refused before establish
        assertEquals(1, establishes.get()); assertEquals(1, nativeStarts.get())
        h.release.countDown(); t.join()
        assertEquals(EngineLifecycle.StartOutcome.RUNNING, out.get())
        assertEquals(CounterReadGate.State.OPEN, gate.state())
        assertNull(serviceStart { error("start while running") })
        assertEquals(EngineLifecycle.StopResult.DONE, requestStop())
        assertNoOrphan()
    }

    // ------------------------------------------------------------- J8 --
    @Test fun j8_concurrentStopsDuringStarting() {
        val h = HeldStart { alive.set(true); 0 }
        val out = AtomicReference<EngineLifecycle.StartOutcome?>()
        val t = startThread(h, out)
        val barrier = CyclicBarrier(3)
        val results = Collections.synchronizedList(mutableListOf<EngineLifecycle.StopResult>())
        listOf("user-stop", "Binder:revoke", "destroy").map { n ->
            Thread({ barrier.await(); results += requestStop() }, n).apply { start() }
        }.forEach { it.join() }
        assertEquals(1, results.count { it == EngineLifecycle.StopResult.AFTER_START })
        assertEquals(2, results.count { it == EngineLifecycle.StopResult.JOINED })
        h.release.countDown(); t.join()
        assertEquals(1, nativeStops.get()); assertEquals(1, teardowns.get())
        assertEquals(1, meterEnds.get()); assertEquals(1, fdCloses.get())
        assertNoOrphan()
    }

    // ------------------------------------------------------------- J9 --
    @Test fun j9_freshStartAfterRealStopHasOwnTokenAndGate() {
        val first = lc.reserveStart()!!
        assertTrue(lc.enterNative(first)); alive.set(true)
        assertEquals(EngineLifecycle.StartOutcome.RUNNING, lc.startSucceeded(first))
        fdOpen.set(true)
        assertEquals(EngineLifecycle.StopResult.DONE, requestStop())
        assertEquals(CounterReadGate.State.STOPPED, gate.state())
        val second = lc.reserveStart()!!
        assertNotEquals(first.generation, second.generation)
        // late callbacks of the first start change nothing
        assertEquals(EngineLifecycle.StartOutcome.STALE, lc.startSucceeded(first))
        assertEquals(EngineLifecycle.StartOutcome.STALE,
            lc.startFailed(first, EngineLifecycle.StartFailure.NO_ENGINE, { error("old cleanup ran") }))
        assertFalse(lc.enterNative(first))
        assertEquals(EngineLifecycle.State.STARTING, lc.state())
        assertTrue(lc.enterNative(second)); alive.set(true)
        assertEquals(EngineLifecycle.StartOutcome.RUNNING, lc.startSucceeded(second))
        assertTrue(lc.isRunning(second)); assertFalse(lc.isRunning(first))
        assertEquals(7L, gate.read { 7L })               // the new engine's own, fresh gate
        fdOpen.set(true)
        assertEquals(EngineLifecycle.StopResult.DONE, requestStop())
        assertNoOrphan()
    }

    // ------------------------------------------------------------ J10 --
    @Test fun j10_nativeStopThrowsAfterDeferredStart_failClosed() {
        val h = HeldStart { alive.set(true); 0 }
        val out = AtomicReference<EngineLifecycle.StartOutcome?>()
        val t = startThread(h, out)
        val tooLate = AtomicReference<EngineLifecycle.StopResult>()
        // the recorded stop is the failing one
        events += "stop-requested"
        assertEquals(EngineLifecycle.StopResult.AFTER_START, lc.stop(
            snapshot = {}, snapshotUnavailable = {},
            nativeStop = { throw IllegalStateException("stop") },
            teardown = { teardowns.incrementAndGet(); closeFd() },
        ))
        h.release.countDown(); t.join()
        assertEquals(EngineLifecycle.StartOutcome.STOP_FAILED, out.get())
        assertEquals(EngineLifecycle.State.STOP_FAILED, lc.state())
        assertEquals(CounterReadGate.State.CLOSED, gate.state())          // never reopened
        assertFalse(gate.open()); assertEquals(-1L, gate.read { 1L })
        assertEquals(0, teardowns.get()); assertTrue(fdOpen.get())       // nothing released
        assertNull(lc.reserveStart()); assertTrue(lc.stopBusy())
        tooLate.set(requestStop())
        assertEquals(EngineLifecycle.StopResult.FAILED, tooLate.get())
        assertEquals(0, nativeStops.get())               // no second nativeStop
        assertTrue(lc.lastStopError is IllegalStateException)
    }

    @Test fun j10b_nativeStopThrowsWhileRunning_failClosed() {
        assertEquals(EngineLifecycle.StartOutcome.RUNNING, serviceStart { alive.set(true); 0 })
        assertEquals(EngineLifecycle.StopResult.FAILED, requestStop(failNative = true))
        assertEquals(EngineLifecycle.State.STOP_FAILED, lc.state())
        assertEquals(CounterReadGate.State.CLOSED, gate.state())
        assertEquals(0, teardowns.get()); assertTrue(fdOpen.get())
        assertNull(serviceStart { error("start after STOP_FAILED") })
        assertEquals(EngineLifecycle.StopResult.FAILED, requestStop())
    }

    @Test fun j10c_unknownStartWhoseCleanupStopThrows_failClosed() {
        val out = serviceStartUnknownFailingStop()
        assertEquals(EngineLifecycle.StartOutcome.STOP_FAILED, out)
        assertEquals(EngineLifecycle.State.STOP_FAILED, lc.state())
        assertTrue(fdOpen.get())                          // unknown engine: fd kept
        assertNull(lc.reserveStart())
    }

    private fun serviceStartUnknownFailingStop(): EngineLifecycle.StartOutcome {
        val tok = lc.reserveStart()!!
        fdOpen.set(true)
        assertTrue(lc.enterNative(tok))
        return lc.startFailed(tok, EngineLifecycle.StartFailure.UNKNOWN, startCleanup) {
            throw IllegalStateException("stop")
        }
    }

    // ------------------------------------------------ interleaving sweep --
    /// Start and stop released together by a barrier, 400 times, each
    /// iteration with its own lifecycle: whatever the interleaving, native
    /// start and stop never overlap, every engine that came up is stopped
    /// exactly once, and the slot ends STOPPED.
    @Test fun j11_startStopInterleavingSweep() {
        repeat(400) { i ->
            val g = CounterReadGate()
            val l = EngineLifecycle(g, 100)
            val up = AtomicBoolean(false)
            val inStart = AtomicBoolean(false)
            val bad = AtomicInteger()
            val stops = AtomicInteger()
            val downs = AtomicInteger()
            val barrier = CyclicBarrier(2)
            val stopFn = {
                l.stop(
                    snapshot = { g.finalRead { 1L } },
                    snapshotUnavailable = {},
                    nativeStop = { if (inStart.get()) bad.incrementAndGet(); stops.incrementAndGet(); up.set(false) },
                    teardown = { downs.incrementAndGet() },
                )
            }
            val starter = Thread {
                val tok = l.reserveStart()!!
                barrier.await()
                if (!l.enterNative(tok)) {
                    l.startFailed(tok, EngineLifecycle.StartFailure.NO_ENGINE, { downs.incrementAndGet() }); return@Thread
                }
                inStart.set(true); up.set(true); inStart.set(false)
                l.startSucceeded(tok)
            }
            starter.start()
            barrier.await()
            val r = stopFn()
            starter.join()
            if (r == EngineLifecycle.StopResult.NOT_RUNNING) {
                // impossible: the reservation precedes the barrier
                throw AssertionError("iteration $i: stop saw NOT_RUNNING")
            }
            assertEquals("iteration $i overlap", 0, bad.get())
            assertFalse("iteration $i engine alive", up.get())
            assertEquals("iteration $i state", EngineLifecycle.State.STOPPED, l.state())
            assertTrue("iteration $i stops ${stops.get()}", stops.get() <= 1)
            assertEquals("iteration $i teardowns", 1, downs.get())
        }
    }
}
