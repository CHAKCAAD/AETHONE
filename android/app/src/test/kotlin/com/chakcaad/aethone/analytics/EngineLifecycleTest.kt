package com.chakcaad.aethone.analytics

import java.util.Collections
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.CountDownLatch
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/// Battery 2.3 — engine stop serialization, pure JVM, latches only.
class EngineLifecycleTest {
    /// Holds submitted jobs until the test runs them.
    private class ManualExecutor : AbstractExecutorService() {
        val jobs = Collections.synchronizedList(mutableListOf<Runnable>())
        @Volatile var down = false
        override fun execute(command: Runnable) { jobs += command }
        override fun shutdown() { down = true }
        override fun shutdownNow(): MutableList<Runnable> { down = true; return mutableListOf() }
        override fun isShutdown() = down
        override fun isTerminated() = down && jobs.isEmpty()
        override fun awaitTermination(timeout: Long, unit: TimeUnit) = isTerminated
        fun runAll() { while (jobs.isNotEmpty()) jobs.removeAt(0).run() }
    }

    private val gate = CounterReadGate()
    private val events = Collections.synchronizedList(mutableListOf<String>())
    private val jni = AtomicInteger()
    private val manual = ManualExecutor()
    private var realExec: ExecutorService? = null
    private fun lc(manualExec: Boolean = true) = EngineLifecycle(gate, 100) {
        if (manualExec) manual else Executors.newSingleThreadExecutor { r -> Thread(r, "stop-test") }.also { realExec = it }
    }

    private fun EngineLifecycle.run() { assertTrue(tryStart()); assertTrue(started()) }

    private fun heldRead(release: CountDownLatch, name: String = "reader"): Thread {
        val entered = CountDownLatch(1)
        val t = Thread({ gate.read { jni.incrementAndGet(); entered.countDown(); release.await(); 1L } }, name)
        t.start(); assertTrue(entered.await(2, TimeUnit.SECONDS))
        return t
    }

    private fun EngineLifecycle.stopWith(
        nativeStop: () -> Unit = {},
        teardownDone: CountDownLatch? = null,
    ) = stop(
        snapshot = { events += "snapshot" },
        snapshotUnavailable = { events += "pending" },
        nativeStop = { events += "native-stop@" + Thread.currentThread().name; nativeStop() },
        teardown = { events += "teardown"; teardownDone?.countDown() },
    )

    @Test fun g1_openRefusedWhileStopPending() {
        val l = lc(); l.run()
        val rel = CountDownLatch(1); val t = heldRead(rel)
        assertEquals(EngineLifecycle.StopResult.PENDING, l.stopWith())
        assertEquals(EngineLifecycle.State.STOP_PENDING, l.state())
        assertFalse(gate.open()); assertFalse(l.tryStart()); assertTrue(l.stopBusy())
        assertEquals(-1L, gate.read { jni.incrementAndGet(); 0L })
        rel.countDown(); t.join()                   // last read left: stop only scheduled
        assertEquals(1, manual.jobs.size)
        assertEquals(EngineLifecycle.State.STOP_PENDING, l.state())
        assertFalse(gate.open()); assertFalse(l.tryStart())
        assertEquals(1, jni.get())                  // no read reached "JNI" after quiesce
        manual.runAll()
        assertEquals(listOf("pending", "native-stop@main", "teardown"), events.map { it.replace(Thread.currentThread().name, "main") })
        assertEquals(EngineLifecycle.State.STOPPED, l.state())
    }

    @Test fun g2_g3_openRefusedWhileStoppingThenAllowed() {
        val l = lc(); l.run()
        val inStop = CountDownLatch(1); val rel = CountDownLatch(1)
        val t = Thread { l.stopWith(nativeStop = { inStop.countDown(); rel.await() }) }
        t.start(); assertTrue(inStop.await(2, TimeUnit.SECONDS))
        assertEquals(EngineLifecycle.State.STOPPING, l.state())
        assertFalse(gate.open()); assertFalse(l.tryStart())
        rel.countDown(); t.join()
        assertEquals(EngineLifecycle.State.STOPPED, l.state())
        assertEquals(listOf("snapshot", "native-stop@" + t.name, "teardown"), events)
        assertTrue(l.tryStart()); assertTrue(l.started())   // only now
    }

    @Test fun g4_activeFinalReadBlocksOpenAndMarkStopped() {
        gate.open()
        val entered = CountDownLatch(1); val rel = CountDownLatch(1)
        val t = Thread {
            assertTrue(gate.quiesce(100))
            gate.finalRead { entered.countDown(); rel.await(); 1L }
        }
        t.start(); assertTrue(entered.await(2, TimeUnit.SECONDS))
        assertFalse(gate.open()); assertFalse(gate.markStopped())
        rel.countDown(); t.join()
        assertTrue(gate.markStopped()); assertTrue(gate.open())
    }

    @Test fun g5_requiesceFromOtherThreadKeepsPermit() {
        gate.open()
        assertTrue(gate.quiesce(100))
        val other = AtomicInteger(0)
        Thread { assertTrue(gate.quiesce(100)); other.set(gate.finalRead { 5L }.toInt()) }.apply { start(); join() }
        assertEquals(-1, other.get())
        assertEquals(5L, gate.finalRead { 5L })
        gate.markStopped()
        assertEquals(-1L, gate.finalRead { 5L })    // permit void after stop
    }

    @Test fun g6_h4_concurrentStopsRunOnce() {
        val l = lc(); l.run()
        val barrier = CyclicBarrier(4)
        val results = Collections.synchronizedList(mutableListOf<EngineLifecycle.StopResult>())
        (1..4).map { Thread { barrier.await(); results += l.stopWith() }.apply { start() } }.forEach { it.join() }
        assertEquals(1, results.count { it == EngineLifecycle.StopResult.DONE })
        assertEquals(1, events.count { it.startsWith("native-stop") })
        assertEquals(1, events.count { it == "teardown" })
    }

    @Test fun g7_nativeStopThrows() {
        val l = lc(); l.run()
        assertEquals(EngineLifecycle.StopResult.FAILED, l.stopWith(nativeStop = { throw IllegalStateException("stop") }))
        assertEquals(EngineLifecycle.State.STOP_FAILED, l.state())
        assertEquals(CounterReadGate.State.CLOSED, gate.state())
        assertFalse(gate.open()); assertFalse(l.tryStart()); assertTrue(l.stopBusy())
        assertFalse(events.contains("teardown"))
        assertEquals(EngineLifecycle.StopResult.FAILED, l.stopWith())
        assertEquals(1, events.count { it.startsWith("native-stop") })
    }

    @Test fun g8_h6_deferredStopOnceOffReaderThread() {
        val l = lc(manualExec = false); l.run()
        val rel = CountDownLatch(1); val t = heldRead(rel, "reader")
        val done = CountDownLatch(1)
        assertEquals(EngineLifecycle.StopResult.PENDING, l.stopWith(teardownDone = done))
        // destroy/revoke while pending: joined, nothing torn down
        assertEquals(EngineLifecycle.StopResult.JOINED, l.stopWith())
        assertFalse(events.contains("teardown"))
        rel.countDown(); t.join()
        assertTrue(done.await(2, TimeUnit.SECONDS))
        assertTrue(realExec!!.awaitTermination(2, TimeUnit.SECONDS)) // no stray thread
        assertEquals(listOf("pending", "native-stop@stop-test", "teardown"), events)
        assertEquals(EngineLifecycle.State.STOPPED, l.state())
    }

    @Test fun h5_revokeWhilePendingTearsDownOnceAfterStop() {
        val l = lc(); l.run()
        val rel = CountDownLatch(1); val t = heldRead(rel)
        l.stopWith()
        repeat(3) { assertEquals(EngineLifecycle.StopResult.JOINED, l.stopWith()) }
        rel.countDown(); t.join(); manual.runAll()
        assertEquals(1, events.count { it == "teardown" })
        assertEquals(EngineLifecycle.StopResult.NOT_RUNNING, l.stopWith())
    }
}
