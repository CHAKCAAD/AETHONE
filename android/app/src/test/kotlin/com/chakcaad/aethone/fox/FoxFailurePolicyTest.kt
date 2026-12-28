package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class FoxFailurePolicyTest {
    @get:Rule val tmp = TemporaryFolder()
    private val P = FoxFailurePolicy

    @Test fun classifyReplies() {
        assertNull(P.classify("E_DISABLED: Fox feature disabled", false, null))
        for (e in listOf("E_IPC: bind refused (bindService=false)", "E_IPC: null binding (:fox refused the bind)", "E_IPC: bind timeout after 5000 ms", "E_IPC: binder PING failed (no handshake reply within 5000 ms)")) {
            assertNull("bind failures are never the core's fault: $e", P.classify(e, false, null))
        }
        assertEquals(FoxFailure.LOAD_FAILED, P.classify("E_LOAD: UnsatisfiedLinkError: dlopen failed", false, null))
        assertEquals(FoxFailure.LOAD_FAILED, P.classify("E_API: core_api 2 != expected 1", false, null))
        assertEquals("not packaged in this APK is deterministic", FoxFailure.LOAD_FAILED, P.classify("E_NO_CORE: libfoxcore.so not packaged", false, null))
        assertEquals(FoxFailure.NETWORK_TIMEOUT, P.classify("E_NET_TIMEOUT: probe", false, null))
        assertEquals(FoxFailure.NATIVE_CRASH, P.classify("timeout", false, null))
        assertNull("IPC/usage errors are not the core's fault", P.classify("E_IPC: not bound", false, null))
        assertNull(P.classify("E_RESTART_REQUIRED: restart :fox", false, null))
        assertNull("a hold is not a new failure", P.classify("E_HELD: held", false, null))
    }

    @Test fun classifyDeathByExitReason() {
        assertEquals(FoxFailure.NATIVE_CRASH, P.classify(null, true, true))
        assertEquals("unknown cause (API < 30) counts as crash", FoxFailure.NATIVE_CRASH, P.classify(null, true, null))
        assertEquals(FoxFailure.SYSTEM_KILL, P.classify(null, true, false))
    }

    private fun health(root: File = tmp.root, key: String = FoxCoreHealth.buildKey(9, "0.1.0-poc")) = FoxCoreHealth(File(root, "fox/health.json"), key)

    @Test fun crashesHoldOnlyAfterTheLimitWithoutAHealthyCheck() {
        val h = health()
        repeat(P.CRASHES_BEFORE_HOLD - 1) { assertFalse(h.report(FoxFailure.NATIVE_CRASH).held) }
        h.markHealthy() // a healthy check in between resets the count
        repeat(P.CRASHES_BEFORE_HOLD - 1) { assertFalse(h.report(FoxFailure.NATIVE_CRASH).held) }
        assertTrue(h.report(FoxFailure.NATIVE_CRASH).held)
        assertTrue("persisted", health().held())
    }

    @Test fun loadFailuresHoldSooner() {
        val h = health()
        assertFalse(h.report(FoxFailure.LOAD_FAILED).held)
        assertTrue(h.report(FoxFailure.LOAD_FAILED).held)
    }

    @Test fun systemKillsNetworkAndAccountNeverCount() {
        val h = health()
        repeat(10) { for (f in listOf(FoxFailure.SYSTEM_KILL, FoxFailure.NETWORK_TIMEOUT, FoxFailure.CONTROL_PLANE, FoxFailure.AUTH, FoxFailure.QUOTA)) h.report(f) }
        assertEquals(FoxCoreHealth.Record(h.record().key), h.record())
        assertFalse(h.held())
    }

    @Test fun anAppUpdateStartsClean() {
        val old = health(key = FoxCoreHealth.buildKey(9, "0.1.0-poc"))
        repeat(P.LOAD_FAILURES_BEFORE_HOLD) { old.report(FoxFailure.LOAD_FAILED) }
        assertTrue(old.held())
        val updated = health(key = FoxCoreHealth.buildKey(10, "0.1.0-poc"))
        assertFalse("new APK = new record", updated.held())
        assertEquals(0, updated.record().loadFailures)
    }

    @Test fun clearHoldAndCorruptFile() {
        val h = health()
        repeat(P.LOAD_FAILURES_BEFORE_HOLD) { h.report(FoxFailure.LOAD_FAILED) }
        h.clearHold()
        assertFalse(h.held())
        File(tmp.root, "fox/health.json").writeText("{not json")
        assertFalse("a corrupt record never blocks Fox", health().held())
        assertFalse(File(tmp.root, "fox/health.json.tmp").exists())
    }
}
