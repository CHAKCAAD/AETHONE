package com.chakcaad.aethone.fox

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.chakcaad.aethone.fox.channel.FoxChannel
import com.chakcaad.aethone.fox.vault.StoredCredential
import com.chakcaad.aethone.fox.vault.VaultState
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.BeforeClass
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/// M4.4 (docs/M4.4-FOX-ENGINE-WIRING.md §5, emulator rows F6–F9) — the
/// Kotlin half of the app path a Dart Fox connect takes:
///   `aethone/fox` MethodChannel (the REAL FoxChannel handler + Flutter's
///   StandardMethodCodec, driven through a recording BinaryMessenger exactly
///   as the Flutter engine delivers a Dart call) → FoxEngineOwner →
///   FoxEngineAdapter → FoxGuardianEngine → FoxCoreClient → :fox → the REAL
///   bundled core (attested 0.2.0-guardian.1 x86_64).
///
/// Network: the guardian START row runs ONLY behind the CI-verified airplane
/// barrier (netbarrier=1, re-checked here) and the owner's debug-only test
/// upstream points the core at a loopback mock (Guardian endpoint/server),
/// a dead loopback DoH and a synthetic head-start access token — the core
/// never needs FxA. Every token is synthetic (ITEST-…).
///
/// NOT covered here: the Dart walk itself (Flutter tests with mocked
/// channels) and the TUN (the fox-emulator APK carries no x86_64 zeptun).
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class FoxEngineWiringInstrumentedTest {
    /// A BinaryMessenger that records the handler FoxChannel registers and
    /// lets the test deliver Dart → platform calls to it.
    class RecordingMessenger : BinaryMessenger {
        val handlers = HashMap<String, BinaryMessenger.BinaryMessageHandler?>()
        override fun send(channel: String, message: ByteBuffer?) {}
        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {}
        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) { handlers[channel] = handler }

        /// One Dart call, answered on the main looper like the real embedding.
        fun call(method: String, args: Any? = null, timeoutS: Long = 90): Any? {
            val h = handlers[FoxChannel.NAME] ?: error("FoxChannel not registered")
            val msg = StandardMethodCodec.INSTANCE.encodeMethodCall(MethodCall(method, args))
            // the codec leaves the position at the end (the engine hands a
            // handler a fresh buffer at position 0): rewind like it does
            msg.rewind()
            msg.order(ByteOrder.nativeOrder())
            val latch = CountDownLatch(1)
            var out: Any? = null
            var err: String? = null
            InstrumentationRegistry.getInstrumentation().runOnMainSync {
                h.onMessage(msg) { reply ->
                    try {
                        if (reply == null) err = "notImplemented" else {
                            reply.rewind()
                            reply.order(ByteOrder.nativeOrder())
                            out = StandardMethodCodec.INSTANCE.decodeEnvelope(reply)
                        }
                    } catch (e: Exception) {
                        err = e.toString()
                    }
                    latch.countDown()
                }
            }
            assertTrue("no reply to $method within ${timeoutS}s", latch.await(timeoutS, TimeUnit.SECONDS))
            if (err != null) error("channel $method: $err")
            return out
        }
    }

    companion object {
        lateinit var messenger: RecordingMessenger
        lateinit var mock: ServerSocket
        val accepted = AtomicInteger()
        const val TOKEN = "ITEST-refresh-0444-0123456789abcdef0123456789abcdef"
        const val ACCESS = "ITEST-access-0444-0123456789abcdef"
        val ctx: Context get() = ApplicationProvider.getApplicationContext()
        val owner: FoxEngineOwner get() = FoxEngineOwner.get(ctx)

        @BeforeClass @JvmStatic fun setUp() {
            owner.resetForTest()
            messenger = RecordingMessenger()
            FoxChannel.register(ctx, messenger)
            mock = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
            thread(isDaemon = true) {
                while (true) {
                    val c = try { mock.accept() } catch (_: Exception) { break }
                    accepted.incrementAndGet()
                    runCatching { c.close() }
                }
            }
        }

        @AfterClass @JvmStatic fun tearDown() {
            runCatching { owner.vaultForTest().wipe() }
            runCatching { owner.resetForTest() }
            runCatching { owner.setTestUpstream(null) }
            runCatching { mock.close() }
            FoxFeature.setEnabled(ctx, false)
        }

        fun barrierOrSkip() {
            assumeTrue("netbarrier=1 not passed (CI did not verify airplane mode)", InstrumentationRegistry.getArguments().getString("netbarrier") == "1")
            for (ip in listOf("1.1.1.1", "8.8.8.8")) {
                var reached = false
                try { Socket().use { it.connect(InetSocketAddress(ip, 443), 2500); reached = true } } catch (_: Exception) { }
                if (reached) org.junit.Assert.fail("network barrier broken: $ip:443 reachable — guardian START not attempted")
            }
        }

        @Suppress("UNCHECKED_CAST")
        fun map(v: Any?): Map<String, Any?> = v as Map<String, Any?>

        fun assertNoSecret(where: String, v: Any?) {
            val s = v.toString()
            for (x in listOf(TOKEN, ACCESS, "ITEST-refresh", "ITEST-access")) assertFalse("$where leaks a token: $s", s.contains(x))
        }
    }

    @Test fun w01_flagOff_E_DISABLED_throughTheChannel_nothingConstructed() {
        FoxFeature.setEnabled(ctx, false)
        owner.resetForTest()
        val g = map(messenger.call("gate"))
        assertEquals(false, g["visible"])
        assertEquals("not_checked", g["vault"])
        val r = map(messenger.call("start"))
        assertEquals(false, r["ok"])
        assertEquals("E_DISABLED", r["code"])
        assertEquals("disabled", r["kind"])
        assertNull(FoxEngineOwner.tunnelCredentials(1824))
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
        val p = map(messenger.call("probe"))
        assertEquals(false, p["ok"])
        assertEquals(false, map(messenger.call("status"))["running"])
    }

    @Test fun w02_flagOn_vaultEmpty_E_NOT_SIGNED_IN_beforeAnyCoreWork() {
        assertTrue("debug build can enable Fox", FoxFeature.setEnabled(ctx, true))
        owner.resetForTest()
        owner.vaultForTest().wipe()
        assertTrue(owner.vaultForTest().state() is VaultState.Empty)
        val g = map(messenger.call("gate"))
        assertEquals(true, g["visible"])
        assertEquals(false, g["signedIn"])
        assertEquals("empty", g["vault"])
        val r = map(messenger.call("start"))
        assertEquals(false, r["ok"])
        assertEquals("E_NOT_SIGNED_IN", r["code"])
        assertEquals("notSignedIn", r["kind"])
        assertTrue("${r["message"]}", (r["message"] as String).contains("not signed in"))
        assertTrue(owner.logLines.any { it.contains("start refused: E_NOT_SIGNED_IN") })
        assertNull(FoxEngineOwner.tunnelCredentials(1824))
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
    }

    @Test fun w03_fakeCredential_loopbackMock_E_UPSTREAM_noGuard_noCreds_vaultUntouched_noToken() {
        barrierOrSkip()
        assertTrue(FoxFeature.setEnabled(ctx, true))
        owner.resetForTest()
        assertTrue("debuggable build", owner.setTestUpstream(FoxEngineOwner.TestUpstream(
            endpoint = "https://127.0.0.1:${mock.localPort}", server = "127.0.0.1:${mock.localPort}",
            accessToken = ACCESS, dns = listOf("https://127.0.0.1:9/dns-query"),
        )))
        val vault = owner.vaultForTest()
        vault.wipe()
        vault.store(StoredCredential(StoredCredential.Kind.REFRESH, TOKEN))
        val gen = (vault.state() as VaultState.Ready).generation
        val g = map(messenger.call("gate"))
        assertEquals(true, g["signedIn"])
        val before = accepted.get()
        val r = map(messenger.call("start", null, 120))
        assertEquals("$r", false, r["ok"])
        assertEquals("$r", "E_UPSTREAM", r["code"])
        assertEquals("upstream", r["kind"])
        assertTrue("the core dialled only the loopback mock (accepted ${accepted.get() - before})", accepted.get() > before)
        // fail closed: no Fox session, no TUN credentials, the 1824 guard not armed
        assertNull(FoxEngineOwner.tunnelCredentials(1824))
        assertNull(FoxEngineOwner.tunnelKey(1824))
        assertTrue("guard: ${FoxPortGuard.snapshot()}", FoxPortGuard.snapshot().armedPorts.isEmpty())
        val st = map(messenger.call("status"))
        assertEquals(false, st["running"])
        // nothing listens on 1824 after the failed START
        var listening = false
        try { Socket().use { it.connect(InetSocketAddress("127.0.0.1", 1824), 1500); listening = true } } catch (_: Exception) { }
        assertFalse("127.0.0.1:1824 must not be listening after a failed START", listening)
        // the failed START never touched the committed credential
        assertEquals(gen, (vault.state() as VaultState.Ready).generation)
        assertEquals(TOKEN, vault.read()!!.token)
        val p = map(messenger.call("probe"))
        assertEquals(false, p["ok"])
        val s = map(messenger.call("stop"))
        assertEquals(true, s["ok"])
        for ((k, v) in mapOf("gate" to g, "start" to r, "status" to st, "probe" to p, "stop" to s, "owner-log" to owner.logLines.toList())) assertNoSecret(k, v)
        assertNotNull(st["credential"])
    }

    @Test fun w04_signOutState_afterWipe_isNotSignedInAgain() {
        assertTrue(FoxFeature.setEnabled(ctx, true))
        owner.vaultForTest().wipe()
        val r = map(messenger.call("start"))
        assertEquals("E_NOT_SIGNED_IN", r["code"])
        FoxFeature.setEnabled(ctx, false)
        assertEquals("E_DISABLED", map(messenger.call("start"))["code"])
    }
}
