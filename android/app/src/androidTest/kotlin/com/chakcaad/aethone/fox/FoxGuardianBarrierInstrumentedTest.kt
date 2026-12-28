package com.chakcaad.aethone.fox

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.chakcaad.aethone.fox.vault.AndroidKeystoreCredentialCipher
import com.chakcaad.aethone.fox.vault.AndroidVaultIo
import com.chakcaad.aethone.fox.vault.FoxVault
import com.chakcaad.aethone.fox.vault.StoredCredential
import com.chakcaad.aethone.fox.vault.VaultState
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.BeforeClass
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters
import java.io.File
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/// M4.3 — guardian-mode START of the REAL core, made safe for a CI emulator:
///
///  * NO Mozilla endpoint can be reached: the CI job puts the emulator in
///    airplane mode (wifi + data off) and passes netbarrier=1 only after it
///    verified from adb that nothing outside the device answers; this class
///    re-checks it (TCP to two public IPs must fail) and SKIPS otherwise;
///  * the config needs no FxA call at all: a refresh token WITH a fresh
///    head-start access token (the core refreshes only within 2 min of
///    expiry), `server` set (no Remote Settings / product-details fetch),
///    Guardian `endpoint` and `server` = a loopback mock in this process,
///    DoH = a dead loopback URL (no system resolver fallback);
///  * every token is synthetic (ITEST-…).
///
/// What it proves: Start in guardian mode reaches the configured endpoint
/// (the mock sees the connection), fails closed and is classified
/// E_UPSTREAM; the failed START never adopts its token (held=false);
/// nothing is left listening; the engine (FoxGuardianEngine + real
/// FoxCoreClient + real AndroidKeyStore vault) leaves the vault untouched,
/// sends no ACK, exposes credential state without a token, and sign-out
/// wipes the vault. What it cannot prove: a SUCCESSFUL guardian session,
/// FxA rotation, TAKE/ACK of a real rotated token, rotation deferral
/// (needs a trusted TLS Guardian + MASQUE proxy mock on the device).
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class FoxGuardianBarrierInstrumentedTest {
    companion object {
        lateinit var client: FoxCoreClient
        lateinit var mock: ServerSocket
        val accepted = AtomicInteger()
        const val ALIAS = "aethone_fox_engine_itest"

        @BeforeClass @JvmStatic fun setUp() {
            val ctx: Context = ApplicationProvider.getApplicationContext()
            FoxFeature.setEnabled(ctx, true)
            client = FoxCoreClient(ctx)
            runCatching { client.health.clearHold() }
            // loopback "Guardian": accepts and closes (TLS handshake fails at the core)
            mock = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
            thread(isDaemon = true) {
                while (true) {
                    val c = try { mock.accept() } catch (_: Exception) { break }
                    accepted.incrementAndGet()
                    runCatching { c.close() }
                }
            }
        }

        @AfterClass @JvmStatic fun tearDown() { runCatching { mock.close() }; runCatching { client.shutdown() } }

        fun barrierOrSkip() {
            assumeTrue("netbarrier=1 not passed (CI did not verify airplane mode)", InstrumentationRegistry.getArguments().getString("netbarrier") == "1")
            for (ip in listOf("1.1.1.1", "8.8.8.8")) {
                var reached = false
                try { Socket().use { it.connect(InetSocketAddress(ip, 443), 2500); reached = true } } catch (_: Exception) { }
                // CI verified the barrier before passing netbarrier=1: reachable now means it broke → FAIL, never skip
                if (reached) org.junit.Assert.fail("network barrier broken: $ip:443 reachable — guardian START not attempted")
            }
        }

        fun guardianCfg(c: FoxCredential.Refresh, ack: Boolean) = FoxGuardianConfig(
            FoxCredential.Refresh(c.refreshToken, "ITEST-access-0001-0123456789abcdef", System.currentTimeMillis() / 1000 + 3600),
            endpoint = "https://127.0.0.1:${mock.localPort}",
            server = "127.0.0.1:${mock.localPort}",
            dns = listOf("https://127.0.0.1:9/dns-query"),
            dnsSystemFallback = false,
            startTimeoutMs = 20_000, connectTimeoutMs = 5_000,
            credentialAck = ack,
        )
    }

    private val ctx: Context get() = ApplicationProvider.getApplicationContext()

    @Test fun g01_guardianStart_failsClosed_E_UPSTREAM_reachedOnlyTheLoopbackMock() {
        barrierOrSkip()
        assertTrue(client.bind()); assertTrue(client.load().ok)
        val st0 = FoxCoreInstrumentedTest.statusOf(client.status())
        assertTrue(client.credentialAckSupported())
        val before = accepted.get()
        val r = client.start(FoxSession.guardian(guardianCfg(FoxCredential.Refresh("ITEST-refresh-0001-0123456789abcdef"), true)))
        assertFalse("guardian START must fail against the mock: $r", r.ok)
        val st = FoxCoreInstrumentedTest.statusOf(r)
        assertEquals("classified ${st.errorCode} (${r.error})", "E_UPSTREAM", st.errorCode)
        assertEquals(FoxFailure.UPSTREAM, st.failure())
        assertTrue("the core dialled the configured Guardian endpoint (mock saw ${accepted.get() - before})", accepted.get() > before)
        val after = FoxCoreInstrumentedTest.statusOf(client.status())
        assertEquals("stopped", after.state)
        assertEquals(st0.instance, after.instance)
        assertFalse("a failed START never makes its token held (§9.3)", after.credential!!.held)
        assertEquals(null, client.activeSession)
    }

    @Test fun g02_engine_realVault_failedStart_noAck_vaultUntouched_signOutWipes() {
        barrierOrSkip()
        val dir = File(ctx.noBackupFilesDir, "fox/itest-engine-vault")
        val cipher = AndroidKeystoreCredentialCipher(ALIAS)
        val vault = FoxVault.open(dir, cipher, AndroidVaultIo.dirSync)
        try {
            vault.wipe()
            val token = "ITEST-refresh-0002-0123456789abcdef0123456789abcdef"
            vault.store(StoredCredential(StoredCredential.Kind.REFRESH, token))
            val gen = (vault.state() as VaultState.Ready).generation
            val logs = mutableListOf<String>()
            val engine = FoxGuardianEngine(FoxCoreClientEngineCore(client), vault, { c, ack -> guardianCfg(c as FoxCredential.Refresh, ack) }) { logs += it }
            val r = engine.start()
            assertTrue("$r", r is FoxGuardianEngine.Result.Failed && r.code == "E_UPSTREAM")
            assertEquals("vault untouched by a failed START", gen, (vault.state() as VaultState.Ready).generation)
            assertEquals(token, vault.read()!!.token)
            val s = engine.credentialState()
            assertEquals(true, s.capabilityAck)
            assertEquals(false, s.held)
            assertEquals(0L, s.ackedGen)
            for (t in logs + listOf(r.toString(), s.toString(), engine.toString())) assertFalse("token leaked: $t", t.contains(token))
            val tick = engine.tick()
            assertTrue("$tick", tick is FoxGuardianEngine.Result.Ok)
            val out = engine.signOut()
            assertTrue("$out", out is FoxGuardianEngine.Result.Ok)
            assertTrue(vault.state() is VaultState.Empty)
        } finally {
            runCatching { vault.wipe() }
            vault.close()
            runCatching { cipher.destroyKey() }
        }
    }
}
