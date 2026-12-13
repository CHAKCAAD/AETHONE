package com.chakcaad.aethone.analytics

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CounterReadGateTest {
    private val g = CounterReadGate().also { it.open() }
    private val jni = AtomicInteger()

    /// Starts a read that blocks inside "JNI" until [release]; waits until it is inside.
    private fun heldRead(release: CountDownLatch): Thread {
        val entered = CountDownLatch(1)
        val t = Thread { g.read { jni.incrementAndGet(); entered.countDown(); release.await(); 1L } }
        t.start(); assertTrue(entered.await(2, TimeUnit.SECONDS))
        return t
    }

    @Test fun f1_openReads() {
        repeat(5) { assertEquals(7L, g.read { jni.incrementAndGet(); 7L }) }
        assertEquals(5, jni.get()); assertEquals(0, g.activeReads())
    }

    @Test fun f2_quiesceWaitsForActiveRead() {
        val rel = CountDownLatch(1); val t = heldRead(rel)
        val done = CountDownLatch(1); var ok = false
        Thread { ok = g.quiesce(5_000); done.countDown() }.start()
        assertFalse(done.await(200, TimeUnit.MILLISECONDS))
        assertEquals(CounterReadGate.State.QUIESCING, g.state())
        rel.countDown(); assertTrue(done.await(2, TimeUnit.SECONDS)); t.join()
        assertTrue(ok); assertEquals(CounterReadGate.State.CLOSED, g.state())
    }

    @Test fun f3_noNewReadWhileQuiescing() {
        val rel = CountDownLatch(1); val t = heldRead(rel)
        Thread { g.quiesce(5_000) }.start()
        while (g.state() != CounterReadGate.State.QUIESCING) Thread.sleep(1)
        assertEquals(-1L, g.read { jni.incrementAndGet(); 9L })
        assertEquals(1, jni.get())
        rel.countDown(); t.join()
    }

    @Test fun f4_manyConcurrentReads() {
        val rel = CountDownLatch(1); val ts = (1..6).map { heldRead(rel) }
        assertEquals(6, g.activeReads())
        val done = CountDownLatch(1)
        Thread { g.quiesce(5_000); done.countDown() }.start()
        while (g.state() != CounterReadGate.State.QUIESCING) Thread.sleep(1)
        repeat(20) { assertEquals(-1L, g.read { jni.incrementAndGet(); 0L }) }
        assertFalse(done.await(100, TimeUnit.MILLISECONDS))
        rel.countDown(); ts.forEach { it.join() }
        assertTrue(done.await(2, TimeUnit.SECONDS))
        assertEquals(6, jni.get()); assertEquals(CounterReadGate.State.CLOSED, g.state())
    }

    @Test fun f5_throwingReadReleasesPermit() {
        val e = runCatching { g.read { throw IllegalStateException("x") } }.exceptionOrNull()
        assertTrue(e is IllegalStateException)
        assertEquals(0, g.activeReads())
        assertEquals(3L, g.read { 3L })
        assertTrue(g.quiesce(100))
        assertEquals(-1L, g.read { 3L })
    }

    @Test fun f6_timeoutNeverClosesUnsafely() {
        val rel = CountDownLatch(1); val t = heldRead(rel)
        assertFalse(g.quiesce(100))
        assertEquals(CounterReadGate.State.QUIESCING, g.state())
        assertEquals(-1L, g.finalRead { 1L })    // no final read while a read is inside
        val stopped = CountDownLatch(1)
        g.whenClosed { stopped.countDown() }      // deferred destroy
        assertFalse(stopped.await(100, TimeUnit.MILLISECONDS))
        rel.countDown(); t.join()
        assertTrue(stopped.await(2, TimeUnit.SECONDS))
        assertEquals(CounterReadGate.State.CLOSED, g.state())
        assertTrue(g.quiesce(10))                 // recovered
    }

    @Test fun f7_quiesceIsIdempotent() {
        repeat(4) { assertTrue(g.quiesce(50)) }
        assertEquals(CounterReadGate.State.CLOSED, g.state())
        assertEquals(5L, g.finalRead { 5L })
        val other = AtomicInteger(-2)
        Thread { other.set(g.finalRead { 5L }.toInt()) }.apply { start(); join() }
        assertEquals(-1, other.get())              // only the closing thread
    }

    @Test fun f8_reopenForNewEngine() {
        var engine = 1L
        assertEquals(1L, g.read { engine })
        assertTrue(g.quiesce(50))
        assertFalse(g.open())                      // 2.3: CLOSED is not STOPPED
        assertTrue(g.markStopped())                // old engine's nativeStop returned
        engine = 2L                                // new engine created
        assertEquals(-1L, g.read { engine })
        assertTrue(g.open())
        assertEquals(2L, g.read { engine })
        val rel = CountDownLatch(1); val t = heldRead(rel)
        assertFalse(g.quiesce(50)); assertFalse(g.open()) // not reopened under a live read
        rel.countDown(); t.join()
    }
}
