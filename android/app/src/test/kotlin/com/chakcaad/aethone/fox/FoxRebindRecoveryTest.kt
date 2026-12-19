package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// P1.5 regression tests: rebind after an intentional retire, after an
/// unexpected death, warm reuse after a healthy check, dead-binder drop,
/// bounded refusal handling, and the retire-after-onDestroy rule. MOCK tests
/// on [FoxBindTest.FakeSystem] (a model of the platform's binding rules) —
/// they prove the client/service logic, NOT the device behaviour.
class FoxRebindRecoveryTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun enabledFlag() = FoxFeatureFlag(File(tmp.newFolder(), FoxFeatureFlag.FILE_NAME)).apply { write(true) }
    private fun setup(lost: () -> Unit = {}): Pair<FoxBindTest.FakeSystem, FoxBinder<String>> {
        val f = enabledFlag()
        val sys = FoxBindTest.FakeSystem(f)
        return sys to FoxBinder(sys, expectEnabled = { f.read() == true }, onLost = lost)
    }

    // ------------------------------------------------------------ FoxRetire

    @Test fun retire_exitsOnlyAfterOnDestroyOfARetiringProcess() {
        val r = FoxRetire()
        assertEquals(FoxRetire.Action.ARM_FALLBACK, r.onShutdownRequested())
        assertEquals(FoxRetire.State.RETIRING, r.state)
        assertEquals(FoxRetire.Action.EXIT_NOW, r.onDestroyed())
        assertEquals("fallback after the exit is a no-op", FoxRetire.Action.NONE, r.onFallback())
    }

    @Test fun retire_onDestroyWithoutShutdownKeepsTheProcessWarm() {
        val r = FoxRetire()
        assertEquals(FoxRetire.Action.NONE, r.onDestroyed())
        assertEquals(FoxRetire.State.SERVING, r.state)
        assertEquals("no fallback was ever armed", FoxRetire.Action.NONE, r.onFallback())
    }

    @Test fun retire_fallbackFiresOnceWhenOnDestroyNeverComes() {
        val r = FoxRetire()
        r.onShutdownRequested()
        assertEquals("a second SHUTDOWN arms nothing more", FoxRetire.Action.NONE, r.onShutdownRequested())
        assertEquals(FoxRetire.Action.EXIT_NOW, r.onFallback())
        assertEquals(FoxRetire.Action.NONE, r.onFallback())
        assertEquals(FoxRetire.Action.NONE, r.onDestroyed())
    }

    @Test fun retireWaitCoversTheFallback() {
        assertTrue(FoxCoreClient.RETIRE_WAIT_MS > FoxRetire.FALLBACK_MS)
    }

    // ------------------------------------------------------------ awaitGone

    @Test fun awaitGone_trueAtOnceWhenAlreadyGone() {
        val (sys, b) = setup()
        assertTrue(b.awaitGone(1234, 5_000))
        assertTrue(sys.sleeps.isEmpty())
    }

    @Test fun awaitGone_isBoundedAndNeverKills() {
        val (sys, b) = setup()
        assertTrue(b.bind(100).ok)
        val pid = sys.proc!!.pid
        assertFalse(b.awaitGone(pid, 500, 50))
        assertEquals("500 ms / 50 ms steps", 10, sys.sleeps.size)
        assertTrue(sys.killed.isEmpty())
        assertNotNull(sys.proc)
    }

    // ---------------------------------------- rebind after intentional retire

    /// Production path P1.4 broke: link up → SHUTDOWN (retire) → unbind →
    /// process exits after onDestroy → next request binds a NEW process.
    @Test fun rebindAfterIntentionalShutdownStartsANewProcess() {
        val (sys, b) = setup()
        assertTrue(b.bind(100).ok)
        val oldPid = sys.proc!!.pid
        val oldInstance = b.bound!!.instance
        b.release() // client unbinds after the SHUTDOWN reply
        assertEquals(0, sys.liveConnections())
        sys.killSilently() // FoxRetire: exit after onDestroy (not killed by the client)
        assertTrue(b.awaitGone(oldPid, 5_000))
        val r = b.bind(100)
        assertTrue(r.toString(), r.ok)
        assertFalse("no recovery needed", r.recoveredStale)
        assertNotEquals(oldPid, sys.proc!!.pid)
        assertNotEquals(oldInstance, b.bound!!.instance)
        assertEquals("the client never killed anything", listOf(oldPid), sys.killed)
        assertEquals(1, sys.liveConnections())
    }

    /// Healthy check (P1.5): link released WITHOUT retire → the process stays
    /// warm and the next bind reuses it (no process start needed).
    @Test fun warmProcessIsReusedAfterARelease() {
        val (sys, b) = setup()
        assertTrue(b.bind(100).ok)
        val pid = sys.proc!!.pid
        b.release()
        assertNotNull("process kept (cached)", sys.proc)
        val r = b.bind(100)
        assertTrue(r.ok)
        assertEquals(pid, sys.proc!!.pid)
        assertEquals("a new service instance ran onBind", 2, sys.onBindCalls)
        assertTrue(sys.killed.isEmpty())
    }

    /// The warm process was reclaimed by the system before the next request.
    @Test fun reclaimedWarmProcessIsRecreatedOnNextBind() {
        val (sys, b) = setup()
        assertTrue(b.bind(100).ok)
        val pid = sys.proc!!.pid
        b.release()
        sys.killSilently() // low-memory / ROM kill of the cached process
        val r = b.bind(100)
        assertTrue(r.ok)
        assertNotEquals(pid, sys.proc!!.pid)
    }

    // -------------------------------------------- unexpected death recovery

    @Test fun unexpectedDeathUnderLiveLinkIsDroppedAndRebound() {
        var lost = 0
        val (sys, b) = setup { lost++ }
        assertTrue(b.bind(100).ok)
        val pid = sys.proc!!.pid
        sys.killLikeAndroid(pid) // kill -9 :fox (A9)
        assertEquals(1, lost)
        assertNull(b.bound)
        assertNull("no restart-pending connection left behind", sys.pendingRestart)
        val r = b.bind(100)
        assertTrue(r.ok)
        assertNotEquals(pid, sys.proc!!.pid)
    }

    @Test fun deadBinderIsNeverReused() {
        var lost = 0
        val (sys, b) = setup { lost++ }
        assertTrue(b.bind(100).ok)
        val dead = b.bound!!.binder
        sys.killSilently() // death notification not delivered yet
        assertTrue(b.dropIfDead())
        assertEquals(1, lost)
        assertNull(b.bound)
        assertTrue(b.bind(100).ok)
        assertNotEquals(dead, b.bound!!.binder)
        assertFalse("a live link is not dropped", b.dropIfDead())
    }

    // ----------------------------------------------- bounded refusal policy

    @Test fun persistentRefusalIsBoundedToOneDelayedRetryWithDiagnostics() {
        val (sys, b) = setup()
        sys.refuseNext = 99
        sys.diagText = "component=x fox_exits=[pid=1 reason=SIGNALED]"
        val r = b.bind(100)
        assertEquals(FoxBindStatus.REFUSED, r.status)
        assertEquals("exactly two bindService() calls", 2, b.attempts)
        assertEquals(listOf(FoxBinder.REFUSED_RETRY_DELAY_MS), sys.sleeps)
        assertTrue(sys.killed.isEmpty())
        assertTrue(r.error!!.contains("fox_exits=[pid=1 reason=SIGNALED]"))
        assertEquals("every refused attempt was unbound", 2, sys.unbinds.size)
    }

    @Test fun transientRefusalRecoversOnTheSingleRetry() {
        val (sys, b) = setup()
        sys.refuseNext = 1
        val r = b.bind(100)
        assertTrue(r.ok)
        assertTrue(r.recoveredStale)
        assertEquals(2, b.attempts)
    }

    // --------------------------------------------------- link / connected

    @Test fun connectedOnlyAfterStartAndListeningStatus_andNeverAfterDeath() {
        val l = FoxLink()
        assertTrue(l.onBindRequested())
        l.onConnected(7L)
        assertFalse(l.isConnected())
        l.complete(l.begin(FoxIpc.MSG_LOAD)!!, true, null)
        assertFalse(l.isConnected())
        l.complete(l.begin(FoxIpc.MSG_START)!!, true, """{"ok":true}""")
        assertFalse("start alone is not connected", l.isConnected())
        l.complete(l.begin(FoxIpc.MSG_STATUS)!!, true, """{"ok":true,"state":"running","listen":"127.0.0.1:1823"}""")
        assertTrue(l.isConnected())
        l.onDisconnected() // :fox died
        assertFalse(l.isConnected())
        assertTrue(l.needsRestart())
    }

    // ------------------------------------------------------- exit reasons

    @Test fun exitReasonNamesAndRestartDetection() {
        assertEquals("SIGNALED", FoxExitReason.name(2))
        assertEquals("CRASH_NATIVE", FoxExitReason.name(5))
        assertEquals("OTHER", FoxExitReason.name(13))
        assertEquals("FREEZER", FoxExitReason.name(14))
        assertEquals("REASON_99", FoxExitReason.name(99))
        assertTrue(FoxExitReason.needsRestart("${FoxFailurePolicy.E_RESTART}: restart :fox to switch cores"))
        assertFalse(FoxExitReason.needsRestart("E_IPC: not bound"))
        assertFalse(FoxExitReason.needsRestart(null))
    }
}
