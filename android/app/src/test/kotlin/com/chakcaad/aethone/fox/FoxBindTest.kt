package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// P1.2 regression tests for blocker B (device: enabled=true, health
/// "E_IPC: bind failed (feature disabled?)"). MOCK tests: [FakeSystem] is a
/// deterministic model of the Android service-binding rules that matter here,
/// not a device:
///  * a service instance is created on the first bind and its onBind result,
///    INCLUDING null, is cached and handed to every later bind while the
///    instance lives; onBind runs again only for a new instance;
///  * the instance is destroyed when its last connection unbinds; the
///    ":fox" process itself stays cached until killed;
///  * the service (like FoxCoreService) answers onBind from the flag file.
class FoxBindTest {
    @get:Rule val tmp = TemporaryFolder()

    class FakeSystem(private val flag: FoxFeatureFlag) : FoxBindPort<String> {
        inner class Proc(val pid: Int) {
            var record: Record? = null
        }
        inner class Record(val instance: Long) {
            var binderRequested = false
            var binder: String? = null
            val conns = LinkedHashSet<FoxBindCallbacks<String>>()
        }

        var proc: Proc? = null
        var nextPid = 2000
        var nextInstance = 1L
        var bindReturns = true
        /// Transient refusals: the next n bindService() calls return false.
        var refuseNext = 0
        val sleeps = ArrayList<Long>()
        var deliver = true
        var pingHangs = false
        var onBindCalls = 0
        val killed = ArrayList<Int>()
        val unbinds = ArrayList<FoxBindCallbacks<String>>()
        val allAttempts = ArrayList<FoxBindCallbacks<String>>()

        fun liveConnections(): Int = proc?.record?.conns?.size ?: 0

        override fun bind(cb: FoxBindCallbacks<String>): Boolean {
            allAttempts += cb
            if (!bindReturns) return false
            if (refuseNext > 0) { refuseNext--; return false }
            val p = proc ?: Proc(nextPid++).also { proc = it }
            val r = p.record ?: Record(nextInstance++).also { p.record = it }
            r.conns += cb
            if (!r.binderRequested) {
                r.binderRequested = true
                onBindCalls++
                r.binder = if (flag.read() == true) "binder-${r.instance}" else null // FoxCoreService.onBind
            }
            if (deliver) {
                val b = r.binder
                if (b == null) cb.onNullBinding() else cb.onConnected(b)
            }
            return true
        }

        override fun unbind(cb: FoxBindCallbacks<String>) {
            unbinds += cb
            pendingRestart?.let { pr -> pr.conns -= cb; if (pr.conns.isEmpty()) pendingRestart = null }
            val p = proc ?: return
            val r = p.record ?: return
            r.conns -= cb
            if (r.conns.isEmpty()) p.record = null // last connection gone: instance destroyed
        }

        override fun ping(binder: String, timeoutMs: Long): Long? {
            if (pingHangs) return null
            val r = proc?.record ?: return null
            return if (r.binder == binder) r.instance else null
        }

        override fun foxPids(): List<Int> = listOfNotNull(proc?.pid)

        override fun kill(pid: Int) {
            val p = proc ?: return
            if (p.pid != pid) return
            killed += pid
            val conns = p.record?.conns?.toList().orEmpty()
            proc = null
            conns.forEach { it.onBindingDied() }
        }

        override fun sleep(ms: Long) { sleeps += ms }

        var diagText = ""
        override fun diagnose(): String = diagText
        /// A binder is alive while its process and instance still exist.
        override fun isAlive(binder: String): Boolean = proc?.record?.binder == binder

        /// The process is gone but no callback has been delivered yet (the
        /// death notification is still queued on the client's main thread).
        fun killSilently() { proc?.let { killed += it.pid }; proc = null }

        /// Process death as Android reports it to a live client (kill -9 of
        /// ":fox"): onServiceDisconnected, the connection stays registered
        /// (the system would restart the service for it) until it unbinds.
        fun killLikeAndroid(pid: Int) {
            val p = proc ?: return
            if (p.pid != pid) return
            killed += pid
            val r = p.record
            proc = null
            // Connections still registered keep a restart-pending record
            // until they unbind (possibly from inside the callback).
            if (r != null && r.conns.isNotEmpty()) pendingRestart = r
            r?.conns?.toList()?.forEach { it.onDisconnected() }
        }
        var pendingRestart: Record? = null

        /// A connection that is bound but never unbound (the pre-P1.2 client).
        fun leakyBind(): FoxBindCallbacks<String> {
            val cb = object : FoxBindCallbacks<String> {
                override fun onConnected(binder: String?) = Unit
                override fun onNullBinding() = Unit
                override fun onDisconnected() = Unit
                override fun onBindingDied() = Unit
            }
            bind(cb)
            return cb
        }
    }

    private fun flag() = FoxFeatureFlag(File(tmp.newFolder(), FoxFeatureFlag.FILE_NAME))

    private fun binder(sys: FakeSystem, f: FoxFeatureFlag, lost: () -> Unit = {}) =
        FoxBinder(sys, expectEnabled = { f.read() == true }, onLost = lost)

    // ------------------------------------------------ the original failure

    /// Model check of the root cause: a connection held after onNullBinding
    /// keeps the null-binding instance alive, so enabling Fox does not help.
    @Test fun rootCause_heldNullBindingIsCachedEvenAfterEnable() {
        val f = flag().apply { write(false) }
        val sys = FakeSystem(f)
        sys.leakyBind() // POC: "disable" then "load"; old client never unbinds
        f.write(true) // POC: "enable"
        var nulls = 0
        val cb = object : FoxBindCallbacks<String> {
            override fun onConnected(binder: String?) { if (binder == null) nulls++ }
            override fun onNullBinding() { nulls++ }
            override fun onDisconnected() = Unit
            override fun onBindingDied() = Unit
        }
        sys.bind(cb)
        assertEquals("cached null binding, onBind not called again", 1, nulls)
        assertEquals(1, sys.onBindCalls)
    }

    @Test fun nullBindingIsUnboundAndLaterBindSucceeds_disableEnableBind() {
        val f = flag().apply { write(false) }
        val sys = FakeSystem(f)
        val b = binder(sys, f)
        val r1 = b.bind(1000)
        assertEquals(FoxBindStatus.NULL_BINDING, r1.status)
        assertTrue(r1.error!!.startsWith("E_IPC: null binding"))
        assertTrue(r1.error!!.contains("Fox is disabled"))
        assertEquals("disabled: final, no recovery, no kill", 1, b.attempts)
        assertTrue(sys.killed.isEmpty())
        assertEquals("null binding released", 0, sys.liveConnections())
        assertNull(b.bound)
        f.write(true)
        val r2 = b.bind(1000)
        assertTrue(r2.toString(), r2.ok)
        assertFalse(r2.recoveredStale)
        assertEquals("a fresh instance ran onBind again", 2, sys.onBindCalls)
        assertNotNull(b.bound)
        assertEquals(1, sys.liveConnections())
    }

    @Test fun staleFoxHoldingNullBindingIsRecoveredOnce() {
        val f = flag().apply { write(false) }
        val sys = FakeSystem(f)
        sys.leakyBind() // a stale :fox instance whose null binding someone still holds
        val stalePid = sys.proc!!.pid
        f.write(true)
        val b = binder(sys, f)
        val r = b.bind(1000)
        assertTrue(r.toString(), r.ok)
        assertTrue(r.recoveredStale)
        assertEquals(listOf(stalePid), sys.killed)
        assertEquals("exactly one retry", 2, b.attempts)
        assertTrue(sys.proc!!.pid != stalePid)
    }

    @Test fun recoveryIsBoundedWhenStillNull() {
        val f = flag().apply { write(true) }
        val sys = FakeSystem(f)
        // Main process says ON but :fox keeps refusing (e.g. flag file unreadable there).
        val b = FoxBinder(sys, expectEnabled = { true }, onLost = {})
        f.write(false)
        val r = b.bind(1000)
        assertEquals(FoxBindStatus.NULL_BINDING, r.status)
        assertTrue(r.detail.contains("after one stale :fox recovery"))
        assertEquals(2, b.attempts)
        assertEquals(0, sys.liveConnections())
    }

    // ----------------------------------------------- distinct diagnostics

    @Test fun bindServiceFalseWhileOffIsRefusedUnboundAndFinal() {
        val f = flag().apply { write(false) }
        val sys = FakeSystem(f).apply { bindReturns = false }
        val b = binder(sys, f)
        val r = b.bind(1000)
        assertEquals(FoxBindStatus.REFUSED, r.status)
        assertEquals("E_IPC: bind refused (bindService=false)", r.error)
        assertEquals(1, b.attempts)
        assertEquals("unbindService called even after false", 1, sys.unbinds.size)
        assertTrue(sys.killed.isEmpty())
    }

    /// P1.3: persistent refusal while ON = exactly one delayed retry, no kill.
    @Test fun bindServiceFalseWhileOnRetriesOnceThenFails() {
        val f = flag().apply { write(true) }
        val sys = FakeSystem(f).apply { bindReturns = false }
        val b = binder(sys, f)
        val r = b.bind(1000)
        assertEquals(FoxBindStatus.REFUSED, r.status)
        assertTrue(r.error!!.startsWith("E_IPC: bind refused (bindService=false) (after one delayed retry"))
        assertEquals(2, b.attempts)
        assertEquals(2, sys.unbinds.size)
        assertEquals(listOf(FoxBinder.REFUSED_RETRY_DELAY_MS), sys.sleeps)
        assertTrue("a refusal never kills processes", sys.killed.isEmpty())
    }

    /// Device A9/A10 sequence: force-kill :fox → client detects death →
    /// the dead link is unbound at once → a transient refusal is retried →
    /// bind + PING succeed (health can run). MOCK: Android framework
    /// behaviour is modelled, not proven; device run required.
    @Test fun forceKillDetectRecoverRebind() {
        val f = flag().apply { write(true) }
        val sys = FakeSystem(f)
        var lost = 0
        val b = binder(sys, f) { lost++ }
        assertTrue(b.bind(100).ok)
        val first = sys.allAttempts.last()
        sys.killLikeAndroid(sys.proc!!.pid)
        assertEquals("death detected", 1, lost)
        assertNull("no false link after death", b.bound)
        assertTrue("dead connection unbound immediately", first in sys.unbinds)
        assertNull("no restart-pending connection left behind", sys.pendingRestart)
        sys.refuseNext = 1 // first bind after the kill is refused (device A10)
        val r = b.bind(100)
        assertTrue(r.error ?: "", r.ok)
        assertTrue(r.recoveredStale)
        assertNotNull(b.bound)
        assertEquals(1, sys.liveConnections())
    }

    // ------------------------------------------------------ P1.4 (A10)

    /// Dead :fox detected from the binder itself, before any callback.
    @Test fun deadProcessDetectedWithoutCallbackThenRebinds() {
        val f = flag().apply { write(true) }
        val sys = FakeSystem(f)
        var lost = 0
        val b = binder(sys, f) { lost++ }
        assertTrue(b.bind(100).ok)
        assertFalse("live link is kept", b.dropIfDead())
        val old = sys.allAttempts.last()
        sys.killSilently()
        assertTrue(b.dropIfDead())
        assertEquals(1, lost)
        assertNull(b.bound)
        assertTrue("stale connection disposed", old in sys.unbinds)
        assertFalse("idempotent", b.dropIfDead())
        val r = b.bind(100)
        assertTrue(r.error ?: "", r.ok)
        assertFalse("fresh process, no recovery needed", r.recoveredStale)
        assertEquals(1, sys.liveConnections())
    }

    /// Callbacks of a connection disposed after death never revive the link.
    @Test fun staleConnectionCallbacksAreIgnoredAfterDeath() {
        val f = flag().apply { write(true) }
        val sys = FakeSystem(f)
        var lost = 0
        val b = binder(sys, f) { lost++ }
        assertTrue(b.bind(100).ok)
        val old = sys.allAttempts.last()
        sys.killLikeAndroid(sys.proc!!.pid)
        assertEquals(1, lost)
        old.onConnected("binder-1") // late reconnect of the abandoned connection
        old.onDisconnected()
        old.onBindingDied()
        assertNull(b.bound)
        assertEquals("death reported once", 1, lost)
        assertTrue(b.bind(100).ok)
        assertEquals(1, sys.liveConnections())
    }

    /// The final refusal names the platform facts (component, registration,
    /// caller importance) instead of a bare "bindService=false".
    @Test fun finalRefusalCarriesPlatformDiagnostics() {
        val f = flag().apply { write(true) }
        val sys = FakeSystem(f).apply { bindReturns = false; diagText = "component=pkg/.fox.FoxCoreService caller_importance=300" }
        val r = binder(sys, f).bind(100)
        assertEquals(FoxBindStatus.REFUSED, r.status)
        assertTrue(r.error!!, r.error!!.contains("(after one delayed retry"))
        assertTrue(r.error!!, r.error!!.endsWith("[component=pkg/.fox.FoxCoreService caller_importance=300]"))
        assertEquals("bounded: two attempts", 2, sys.allAttempts.size)
        val off = flag().apply { write(false) }
        val r2 = binder(FakeSystem(off).apply { bindReturns = false; diagText = "x=1" }, off).bind(100)
        assertEquals("E_IPC: bind refused (bindService=false) [x=1]", r2.error)
    }

    /// Kill → first bind refused → later bind succeeds; a diagnostic that
    /// throws never breaks the bind.
    @Test fun rejectedFirstBindThenSuccessDespiteThrowingDiagnostics() {
        val f = flag().apply { write(true) }
        val fake = FakeSystem(f)
        val throwing = object : FoxBindPort<String> by fake {
            override fun diagnose(): String = throw IllegalStateException("pm died")
        }
        val b = binder(fake, f)
        assertTrue(b.bind(100).ok)
        fake.killLikeAndroid(fake.proc!!.pid)
        fake.refuseNext = 1
        assertTrue(FoxBinder(throwing, { true }, {}).bind(100).ok)
        fake.bindReturns = false
        val r = FoxBinder(throwing, { true }, {}).bind(100)
        assertEquals(FoxBindStatus.REFUSED, r.status)
        assertFalse(r.error!!, r.error!!.contains("["))
    }

    @Test fun timeoutReleasesResources() {
        val f = flag().apply { write(true) }
        val sys = FakeSystem(f).apply { deliver = false }
        val b = binder(sys, f)
        val r = b.bind(50)
        assertEquals(FoxBindStatus.TIMEOUT, r.status)
        assertTrue(r.error!!.startsWith("E_IPC: bind timeout after 50 ms"))
        assertEquals(2, b.attempts)
        assertEquals("every timed-out attempt unbound", 2, sys.unbinds.size)
        assertEquals(0, sys.liveConnections())
        assertNull(b.bound)
        // A late callback of an abandoned attempt changes nothing.
        sys.allAttempts.first().onConnected("binder-late")
        assertNull(b.bound)
    }

    @Test fun pingFailureIsDistinguishedFromRefusal() {
        val f = flag().apply { write(true) }
        val sys = FakeSystem(f).apply { pingHangs = true }
        val b = binder(sys, f)
        val r = b.bind(50)
        assertEquals(FoxBindStatus.PING_FAILED, r.status)
        assertTrue(r.error!!.startsWith("E_IPC: binder PING failed"))
        assertEquals(0, sys.liveConnections())
        val refused = binder(FakeSystem(f).apply { bindReturns = false }, f).bind(50)
        assertTrue(r.error != refused.error)
        // Handshake works again → the next bind succeeds.
        sys.pingHangs = false
        assertTrue(b.bind(50).ok)
    }

    @Test fun lostLinkIsReportedAndRebindWorks() {
        val f = flag().apply { write(true) }
        val sys = FakeSystem(f)
        var lost = 0
        val b = binder(sys, f) { lost++ }
        assertTrue(b.bind(100).ok)
        sys.kill(sys.proc!!.pid) // :fox died / was killed
        assertEquals(1, lost)
        assertNull(b.bound)
        assertTrue(b.bind(100).ok)
    }

    @Test fun releaseUnbindsTheLiveLink() {
        val f = flag().apply { write(true) }
        val sys = FakeSystem(f)
        val b = binder(sys, f)
        assertTrue(b.bind(100).ok)
        assertEquals(1, sys.liveConnections())
        b.release()
        assertEquals(0, sys.liveConnections())
        assertNull(b.bound)
        b.release() // idempotent
    }

    // ------------------------------------------------- cross-process flag

    @Test fun flagFileIsConsistentAcrossReaders() {
        val dir = tmp.newFolder()
        val main = FoxFeatureFlag(File(dir, FoxFeatureFlag.FILE_NAME))
        val fox = FoxFeatureFlag(File(dir, FoxFeatureFlag.FILE_NAME)) // another process' view
        assertNull("no file yet: legacy migration path", fox.read())
        main.write(true)
        assertEquals(true, fox.read())
        main.write(false)
        assertEquals("no caching: the next read sees the change", false, fox.read())
        main.write(true)
        assertEquals(true, fox.read())
        assertFalse("no temp file left", File(dir, FoxFeatureFlag.FILE_NAME + ".tmp").exists())
        File(dir, FoxFeatureFlag.FILE_NAME).writeText("garbage")
        assertEquals("unexpected content fails closed", false, fox.read())
    }
}
