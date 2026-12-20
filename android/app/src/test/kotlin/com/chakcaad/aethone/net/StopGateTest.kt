package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.atomic.AtomicInteger

/**
 * Core Lifecycle Phase 1 — session ownership of `stopVpn` (StopGate) and the
 * fail-safe teardown runner (CleanupRunner). Pure JVM.
 */
class StopGateTest {
    // ---- StopGate ----------------------------------------------------------

    @Test fun legacyStop_noSession_appliesAndCoversTheLatestStart() {
        val d = StopGate.decide(null, liveSession = 5, stopGeneration = 3)
        assertTrue(d.apply)
        assertFalse(d.stale)
        assertEquals(5, d.stopGeneration)
    }

    @Test fun legacyStop_sessionZero_appliesLikeNoSession() {
        val d = StopGate.decide(0, liveSession = 7, stopGeneration = 0)
        assertTrue(d.apply)
        assertEquals(7, d.stopGeneration)
    }

    @Test fun stopOfTheLiveSession_applies() {
        val d = StopGate.decide(4, liveSession = 4, stopGeneration = 3)
        assertTrue(d.apply)
        assertFalse(d.stale)
        assertEquals(4, d.stopGeneration)
    }

    @Test fun s1_oldSessionStopAfterNewSessionStarted_isStale_newSessionUntouched() {
        // session 1's cleanup stop reaches native after session 2's start was noted
        val d = StopGate.decide(1, liveSession = 2, stopGeneration = 0)
        assertFalse("a stale stop never stops the newer session", d.apply)
        assertTrue(d.stale)
        assertEquals(
            "the generation covers only the OLD session: session 2's start is not refused",
            1, d.stopGeneration,
        )
        assertTrue("session 2 start must pass the straggler gate", 2 > d.stopGeneration)
    }

    @Test fun staleStop_stillFencesAStragglerOfTheOldSession() {
        val d = StopGate.decide(3, liveSession = 4, stopGeneration = 1)
        assertTrue("a straggler start of session 3 is refused (3 <= gen)", 3 <= d.stopGeneration)
    }

    @Test fun stopOfAStartNotYetNoted_fencesThatStart() {
        // Dart stamped session 6 and stops it before the start delivery was noted
        val d = StopGate.decide(6, liveSession = 5, stopGeneration = 5)
        assertTrue(d.apply)
        assertEquals(6, d.stopGeneration)
    }

    @Test fun stopGeneration_neverMovesBackwards() {
        assertEquals(9, StopGate.decide(2, liveSession = 3, stopGeneration = 9).stopGeneration)
        assertEquals(9, StopGate.decide(9, liveSession = 9, stopGeneration = 9).stopGeneration)
        assertEquals(9, StopGate.decide(null, liveSession = 1, stopGeneration = 9).stopGeneration)
    }

    @Test fun duplicateStops_ofOneSession_areIdempotent() {
        var gen = 0
        repeat(5) {
            val d = StopGate.decide(4, liveSession = 4, stopGeneration = gen)
            assertTrue(d.apply)
            gen = d.stopGeneration
        }
        assertEquals(4, gen)
    }

    // ---- CleanupRunner -----------------------------------------------------

    @Test fun cleanup_continuesAfterAFailingStep_andReportsIt() {
        val ran = ArrayList<String>()
        val logs = ArrayList<String>()
        val c = CleanupRunner { logs += it }
        c.step("meter") { ran += "meter" }
        c.step("family-shield") { throw IllegalStateException("boom") }
        c.step("shield-lists") { throw RuntimeException("again") }
        c.step("tun") { ran += "tun" }
        assertEquals(listOf("meter", "tun"), ran)
        assertEquals(listOf("family-shield", "shield-lists"), c.failures)
        assertEquals("partial(family-shield,shield-lists)", c.result)
        assertEquals(2, logs.size)
    }

    @Test fun cleanup_allOk() {
        val c = CleanupRunner()
        c.step("a") {}
        c.step("b") {}
        assertEquals("ok", c.result)
    }

    @Test fun cleanup_errorsAreCaughtToo() {
        val c = CleanupRunner()
        var after = false
        c.step("native") { throw UnsatisfiedLinkError("no lib") }
        c.step("tun") { after = true }
        assertTrue(after)
        assertEquals(listOf("native"), c.failures)
    }

    @Test fun stopGate_isPure_underConcurrentCallers() {
        // the service applies it under the companion lock; the decision
        // itself has no shared state — 8 threads x 500 decisions agree
        val barrier = CyclicBarrier(8)
        val wrong = AtomicInteger()
        val threads = (1..8).map { t ->
            Thread {
                barrier.await()
                repeat(500) { i ->
                    val d = StopGate.decide(i % 4, liveSession = 2, stopGeneration = t)
                    val expectStale = (i % 4) in 1..1
                    if (d.stale != expectStale) wrong.incrementAndGet()
                }
            }.apply { start() }
        }
        threads.forEach { it.join() }
        assertEquals(0, wrong.get())
    }

    // ---- source guards (the wiring the pure logic depends on) -------------

    private fun src(path: String) =
        File("src/main/kotlin/com/chakcaad/aethone/$path").readText()

    @Test fun guard_requestStopConsultsTheStopGate() {
        val s = src("AethoneVpnService.kt")
        val body = s.substringAfter("fun requestStop(").substringBefore("fun sessionFloor")
        assertTrue(body.contains("StopGate.decide(session, liveSession, stopGeneration)"))
        assertTrue("a stale stop returns before touching the instance",
            body.indexOf("if (!d.apply)") < body.indexOf("svc?.stopFromUser()"))
    }

    @Test fun guard_mainActivityPassesTheSession() {
        val s = src("MainActivity.kt")
        val body = s.substringAfter("\"stopVpn\" ->").substringBefore("\"protectionStatus\"")
        assertTrue(body.contains("call.argument<Int>(\"session\")"))
    }

    @Test fun guard_teardownRunsEveryStepThroughTheRunner() {
        val s = src("AethoneVpnService.kt")
        val body = s.substringAfter("private fun teardown(").substringBefore("override fun onRevoke")
        assertTrue(body.contains("c.step(\"tun\") { tun.onEngineStopped(fdAtStop) }"))
        assertTrue(body.contains("c.step(\"family-shield\")"))
        assertTrue(body.contains("c.step(\"shield-lists\")"))
        assertFalse("no bare release call outside the runner",
            Regex("""^\s*tun\.onEngineStopped""", RegexOption.MULTILINE).containsMatchIn(body))
    }
}
