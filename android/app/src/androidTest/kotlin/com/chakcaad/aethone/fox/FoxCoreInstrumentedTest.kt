package com.chakcaad.aethone.fox

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.chakcaad.aethone.shield.MiniJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.BeforeClass
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket
import java.security.MessageDigest

/// M4.3 — the REAL bundled libfoxcore.so (x86_64 bytes of the attested
/// 0.2.0-guardian.1 build, staged by scripts/stage-fox-core.sh) in the real
/// ":fox" process of this APK, driven through FoxCoreClient/FoxCoreService.
/// No network is needed or used by this class: loopback listeners only.
/// Guardian-mode START lives in [FoxGuardianBarrierInstrumentedTest] (needs
/// the verified network barrier).
///
/// Instrumentation args: foxsha = the lock's x86_64 sha256 (the installed
/// library must have exactly these bytes).
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class FoxCoreInstrumentedTest {
    companion object {
        lateinit var client: FoxCoreClient

        @BeforeClass @JvmStatic fun setUp() {
            val ctx: Context = ApplicationProvider.getApplicationContext()
            FoxFeature.setEnabled(ctx, true)
            client = FoxCoreClient(ctx)
            runCatching { client.health.clearHold() }
        }

        fun statusOf(r: FoxCoreClient.Reply): FoxCoreStatus = FoxCoreStatus.parse(r.json) ?: error("unparseable status: $r")

        fun loaded(): FoxCoreClient.Reply {
            assertTrue("bind: ${client.bindError()}", client.bind())
            val r = client.load()
            assertTrue("load: $r", r.ok)
            return r
        }
    }

    private val ctx: Context get() = ApplicationProvider.getApplicationContext()

    @Test fun f01_installedLibraryIsTheLockedBytes() {
        val dir = ctx.applicationInfo.nativeLibraryDir
        val f = File(dir, FoxBundledCore.FILE_NAME)
        assertTrue("$f packaged", f.isFile)
        val want = InstrumentationRegistry.getArguments().getString("foxsha")
        assumeTrue("foxsha not passed", !want.isNullOrEmpty())
        val got = MessageDigest.getInstance("SHA-256").digest(f.readBytes()).joinToString("") { "%02x".format(it) }
        assertEquals("nativeLibraryDir/libfoxcore.so == fox-core.lock x86_64", want, got)
    }

    @Test fun f02_loadContract_version_api_capability() {
        val r = loaded()
        val m = MiniJson.parse(r.json!!) as Map<*, *>
        assertEquals(FoxBundledCore.EXPECTED_VERSION, m["version"])
        assertEquals(2L, m["api"])
        assertTrue("capabilities ${m["capabilities"]}", (m["capabilities"] as List<*>).contains(FoxCoreStatus.CAP_CREDENTIAL_ACK))
        assertEquals(2, client.coreApi())
    }

    @Test fun f03_statusBeforeStart_instance_capability_nothingHeld() {
        loaded()
        val st = statusOf(client.status())
        assertEquals("stopped", st.state)
        assertTrue("instance ${st.instance}", FoxCoreStatus.validInstance(st.instance))
        assertTrue(st.supportsCredentialAck)
        assertTrue("the link learned the capability", client.credentialAckSupported())
        val c = st.credential!!
        assertFalse(c.held); assertEquals(0L, c.gen); assertEquals(0L, c.ackedGen); assertFalse(c.unacked); assertFalse(c.rotationDeferred)
    }

    @Test fun f04_takeWithNothingHeld_E_STATE_noSecret() {
        loaded(); client.status()
        val t = client.takeCredential()
        assertFalse(t.ok)
        assertTrue("${t.error}", t.error!!.startsWith("E_STATE"))
        assertEquals(null, t.refreshToken)
        assertTrue(FoxCoreStatus.validInstance(t.instance))
    }

    @Test fun f05_ackErrorPaths_instanceMismatch_genUnknown_gate() {
        loaded()
        val inst = statusOf(client.status()).instance!!
        val other = if (inst == "0123456789abcdef") "fedcba9876543210" else "0123456789abcdef"
        val a = client.ackCredential(other, 1)
        assertFalse(a.ok); assertEquals(FoxAckReply.DETAIL_INSTANCE_MISMATCH, a.detail)
        val b = client.ackCredential(inst, 1)
        assertFalse(b.ok); assertEquals(FoxAckReply.DETAIL_GEN_UNKNOWN, b.detail)
        val d = client.ackCredential(inst, 1, drop = true)
        assertFalse(d.ok)
        val st = statusOf(client.status())
        assertEquals("nothing became held/acked through refused ACKs", 0L, st.credential!!.ackedGen)
    }

    @Test fun f06_directStartStop_listenerCleanedUp() {
        loaded()
        val r = client.start(FoxSession.create(port = 0))
        assertTrue("start: $r", r.ok)
        val port = client.activeSession!!.endpointPort()
        Socket().use { it.connect(InetSocketAddress("127.0.0.1", port), 2000) }
        val st = statusOf(client.status())
        assertEquals("running", st.state)
        assertEquals("direct", st.effectiveMode)
        val s = client.stop()
        assertTrue("stop: $s", s.ok)
        assertEquals("stopped", statusOf(client.status()).state)
        var refused = false
        try { Socket().use { it.connect(InetSocketAddress("127.0.0.1", port), 2000) } } catch (_: java.io.IOException) { refused = true }
        assertTrue("listener closed after STOP", refused)
    }

    @Test fun f07_coreRejectsConfig_E_CONFIG_beforeAnyIo_nothingHeldOrRunning() {
        loaded()
        // passes the app-side validator; the core's own DNS-spec check refuses it
        // while parsing the config — before any engine start or network I/O
        val cfg = FoxGuardianConfig(
            FoxCredential.Refresh("ITEST-refresh-0001-0123456789abcdef"),
            endpoint = "https://127.0.0.1:9", server = "127.0.0.1:9", dns = listOf("not-an-ip-or-url"),
            credentialAck = client.credentialAckSupported(),
        )
        val r = client.start(FoxSession.guardian(cfg))
        assertFalse(r.ok)
        assertTrue("${r.error}", (r.error ?: "").startsWith("E_CONFIG"))
        assertEquals(FoxFailure.USAGE, FoxFailurePolicy.classifyCode("E_CONFIG"))
        val st = statusOf(client.status())
        assertEquals("stopped", st.state)
        assertFalse("a refused START never adopts its token", st.credential!!.held)
        assertEquals(null, client.activeSession)
    }

    @Test fun f08_kill9OfFox_newInstance_oldInstanceAckRefused_nothingHeld() {
        loaded()
        val st0 = statusOf(client.status())
        val pid = client.status().pid
        assertTrue(pid > 0 && pid != android.os.Process.myPid())
        android.os.Process.sendSignal(pid, 9) // SIGKILL, same uid
        val t0 = System.currentTimeMillis()
        while (File("/proc/$pid").exists() && System.currentTimeMillis() - t0 < 10_000) Thread.sleep(100)
        assertFalse(":fox pid $pid gone", File("/proc/$pid").exists())
        Thread.sleep(300)
        loaded()
        val st1 = statusOf(client.status())
        assertNotEquals("a new :fox process has a new core instance", st0.instance, st1.instance)
        assertNotEquals(pid, client.status().pid)
        assertFalse(st1.credential!!.held)
        val a = client.ackCredential(st0.instance!!, 1)
        assertEquals("an ACK for the dead instance is refused", FoxAckReply.DETAIL_INSTANCE_MISMATCH, a.detail)
    }

    @Test fun f09_shutdownRetiresTheProcess() {
        loaded()
        val pid = client.status().pid
        val r = client.shutdown()
        assertTrue("shutdown: $r", r.ok)
        assertEquals(true, client.lastRetireGone)
        assertFalse(File("/proc/$pid").exists())
        assertNotNull(client.bindDiagnostics())
    }
}
