package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.FoxLink.ReplyVerdict
import com.chakcaad.aethone.fox.FoxLink.State
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// M4 S2 — MSG_REFRESH / MSG_TAKE_CREDENTIAL in the link state machine
/// (only LOADED/RUNNING, only when the core loaded in THIS :fox reported
/// core_api >= 2) and the failure policy for the core_api-2 error codes.
class FoxApi2LinkPolicyTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun load(api: Int) = """{"version":"0.1.0-poc","api":$api,"bundled":true,"fresh_load":true}"""
    private val running = """{"ok":true,"state":"running","api":2,"mode":"guardian","listen":"127.0.0.1:1824"}"""

    private fun bound(): FoxLink = FoxLink().apply { assertTrue(onBindRequested()); onConnected(42) }

    private fun FoxLink.roundTrip(what: Int, ok: Boolean = true, json: String? = null) {
        val o = begin(what)!!
        assertEquals(ReplyVerdict.ACCEPT, onReply(o.generation, o.id, what, 42))
        complete(o, ok, json)
    }

    @Test fun newRequestCodesAreKnownAndDistinct() {
        assertEquals(7, FoxIpc.MSG_REFRESH)
        assertEquals(8, FoxIpc.MSG_TAKE_CREDENTIAL)
        assertTrue(FoxIpc.isKnownRequest(FoxIpc.MSG_REFRESH))
        assertTrue(FoxIpc.isKnownRequest(FoxIpc.MSG_TAKE_CREDENTIAL))
        assertTrue(FoxIpc.isKnownRequest(FoxIpc.MSG_ACK_CREDENTIAL))
        assertTrue(FoxIpc.isKnownRequest(FoxIpc.MSG_EXCHANGE_SESSION)) // M4.6.1
        assertTrue(FoxIpc.isKnownRequest(FoxIpc.MSG_END_SESSION))
        assertFalse(FoxIpc.isKnownRequest(12))
        assertEquals(FoxIpc.MSG_REFRESH, FoxCoreService.MSG_REFRESH)
        assertEquals(FoxIpc.MSG_TAKE_CREDENTIAL, FoxCoreService.MSG_TAKE_CREDENTIAL)
    }

    @Test fun refusedOnApi1Core() {
        val l = bound()
        l.roundTrip(FoxIpc.MSG_LOAD, json = load(1))
        assertEquals(1, l.coreApi)
        assertNull(l.begin(FoxIpc.MSG_REFRESH))
        assertNull(l.begin(FoxIpc.MSG_TAKE_CREDENTIAL))
        assertTrue(l.guardianRefusal("refresh")!!.startsWith(FoxFailurePolicy.E_UNSUPPORTED))
        // api-1 traffic unaffected
        l.roundTrip(FoxIpc.MSG_START, json = running)
        l.roundTrip(FoxIpc.MSG_STATUS, json = running)
        assertTrue(l.isConnected())
        assertNull("still refused while running on api 1", l.begin(FoxIpc.MSG_REFRESH))
    }

    @Test fun refusedBeforeLoadInThisInstance() {
        val l = bound()
        assertNull(l.begin(FoxIpc.MSG_REFRESH))
        assertNull(l.begin(FoxIpc.MSG_TAKE_CREDENTIAL))
        assertTrue(l.guardianRefusal("refresh")!!.startsWith(FoxFailurePolicy.E_IPC))
    }

    @Test fun allowedOnApi2LoadedAndRunning() {
        val l = bound()
        l.roundTrip(FoxIpc.MSG_LOAD, json = load(2))
        assertEquals(2, l.coreApi)
        assertNull(l.guardianRefusal("refresh"))
        l.roundTrip(FoxIpc.MSG_TAKE_CREDENTIAL, json = """{"ok":false,"error":"no credential held","error_code":"E_STATE","seq":0}""", ok = false)
        assertEquals(State.LOADED, l.state)
        l.roundTrip(FoxIpc.MSG_START, json = running)
        l.roundTrip(FoxIpc.MSG_REFRESH, json = running)
        assertEquals("a successful refresh reply is a running Status", State.RUNNING, l.state)
        assertTrue(l.isConnected())
        l.roundTrip(FoxIpc.MSG_TAKE_CREDENTIAL, json = """{"ok":true,"seq":1,"refresh_token":"rt_0123456789abcdef"}""")
        assertEquals("take-credential does not change the lifecycle", State.RUNNING, l.state)
        assertTrue(l.isConnected())
    }

    @Test fun apiForgottenOnNewInstanceDeathAndShutdown() {
        val l = bound()
        l.roundTrip(FoxIpc.MSG_LOAD, json = load(2))
        l.onDisconnected()
        assertEquals(0, l.coreApi)
        assertTrue(l.onBindRequested()); l.onConnected(43)
        assertEquals(0, l.coreApi)
        assertNull("fresh :fox: reload first", l.begin(FoxIpc.MSG_REFRESH))
        val o = l.begin(FoxIpc.MSG_LOAD)!!
        l.onReply(o.generation, o.id, o.what, 43); l.complete(o, true, load(2))
        assertNotNull(l.begin(FoxIpc.MSG_REFRESH))
    }

    @Test fun loadedApiParsing() {
        assertEquals(2, FoxIpc.loadedApi(load(2)))
        assertEquals(1, FoxIpc.loadedApi(load(1)))
        assertEquals(0, FoxIpc.loadedApi("""{"api":"2"}"""))
        assertEquals(0, FoxIpc.loadedApi(null))
        assertEquals(0, FoxIpc.loadedApi("nope"))
    }

    @Test fun api2CodesAreNotCoreFaults() {
        val P = FoxFailurePolicy
        assertEquals(FoxFailure.AUTH, P.classify("E_AUTH: fxa: invalid_grant", false, null))
        assertEquals(FoxFailure.QUOTA, P.classify("E_QUOTA: quota exhausted", false, null))
        assertEquals(FoxFailure.REGION, P.classify("E_REGION: unavailable_in_region", false, null))
        assertEquals(FoxFailure.UPSTREAM, P.classify("E_UPSTREAM: dial tcp: timeout", false, null))
        assertEquals(FoxFailure.USAGE, P.classify("E_CONFIG: config: mode", false, null))
        assertEquals("E_STATE is not E_START", FoxFailure.USAGE, P.classify("E_STATE: refresh needs a running guardian session", false, null))
        assertEquals(FoxFailure.LOAD_FAILED, P.classify("E_START: core bound 1, requested 2", false, null))
        assertEquals(FoxFailure.USAGE, P.classify("E_UNSUPPORTED: refresh needs core_api >= 2, loaded core_api 1", false, null))
        for (f in listOf(FoxFailure.AUTH, FoxFailure.QUOTA, FoxFailure.REGION, FoxFailure.UPSTREAM, FoxFailure.USAGE, FoxFailure.CONTROL_PLANE, FoxFailure.SYSTEM_KILL, FoxFailure.NETWORK_TIMEOUT)) {
            assertFalse("$f never counts", f.countsTowardHold)
        }
        assertTrue(FoxFailure.LOAD_FAILED.countsTowardHold)
        assertTrue(FoxFailure.NATIVE_CRASH.countsTowardHold)
    }

    @Test fun classifyReplyReadsTheCoresOwnErrorCode() {
        val P = FoxFailurePolicy
        val authFail = """{"ok":false,"error":"fxa: invalid_grant","error_code":"E_AUTH","state":"stopped","api":2,"mode":"guardian"}"""
        assertEquals(FoxFailure.AUTH, P.classifyReply(null, authFail, false, null))
        assertEquals(FoxFailure.USAGE, P.classifyReply(null, """{"ok":false,"error":"x","error_code":"E_CONFIG","state":"stopped"}""", false, null))
        assertNull(P.classifyReply(null, running, false, null))
        assertEquals("transport error wins", FoxFailure.NATIVE_CRASH, P.classifyReply("timeout", authFail, false, null))
        assertEquals("death wins", FoxFailure.NATIVE_CRASH, P.classifyReply(null, authFail, true, true))
        assertNull(P.classifyReply(null, "garbage", false, null))
    }

    @Test fun manyAccountAndUpstreamFailuresNeverHold() {
        val h = FoxCoreHealth(File(tmp.root, "fox/health.json"), FoxCoreHealth.buildKey(9, "0.2.0"))
        repeat(10) {
            for (f in listOf(FoxFailure.AUTH, FoxFailure.QUOTA, FoxFailure.REGION, FoxFailure.UPSTREAM, FoxFailure.USAGE)) h.report(f)
        }
        val r = h.record()
        assertFalse(r.held)
        assertEquals(0, r.crashes)
        assertEquals(0, r.loadFailures)
        assertFalse("nothing was even written", File(tmp.root, "fox/health.json").exists())
        // the real faults still hold
        repeat(FoxFailurePolicy.CRASHES_BEFORE_HOLD) { h.report(FoxFailure.NATIVE_CRASH) }
        assertTrue(h.held())
    }
}
