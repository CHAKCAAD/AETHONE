package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.FoxGuardianEngine.Result
import com.chakcaad.aethone.fox.vault.RecoveryReason
import com.chakcaad.aethone.fox.vault.StoredCredential
import com.chakcaad.aethone.fox.vault.VaultState
import com.chakcaad.aethone.shield.SocksAuth
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import kotlin.concurrent.thread

/// M4.4 — FoxEngineAdapter (the `aethone/fox` channel's logic): the gate and
/// the not-signed-in refusal come BEFORE any engine/core work, the error
/// mapping is total and typed, the session's SOCKS secret reaches only the
/// TUN of a Fox tunnel, and no reply carries a token or the secret.
class FoxEngineAdapterTest {
    private val token = "ITEST-refresh-0444-0123456789abcdef0123"

    private class Gate(var on: Boolean, val debug: Boolean = true) : FoxEngineAdapter.Gate {
        override fun enabled() = on
        override fun debuggable() = debug
    }

    private class FakeDriver(var startResult: () -> Result) : FoxEngineDriver {
        var starts = 0
        var stops = mutableListOf<Boolean>()
        var ticks = 0
        var tickResult: () -> Result = { Result.Ok(FoxCoreStatus(ok = true, state = "running", mode = "guardian")) }
        var stopResult: (Boolean) -> Result = { Result.Ok(FoxCoreStatus(ok = true, state = "stopped")) }
        override fun start(): Result { starts++; return startResult() }
        override fun stop(force: Boolean): Result { stops += force; return stopResult(force) }
        override fun tick(): Result { ticks++; return tickResult() }
        override fun credentialState() = FoxCredentialState(true, "0123456789abcdef", false, 1, 1, false, false, 3, "ready", "none")
    }

    private fun boundSession(port: Int = 1824): FoxSession =
        FoxSession.guardian(FoxGuardianConfig(FoxCredential.Refresh(token))).bound(port)

    private class Rig(
        val gate: Gate = Gate(true),
        var vault: () -> VaultState = { VaultState.Ready(3, StoredCredential.Kind.REFRESH, 0, 0) },
        val driver: FakeDriver = FakeDriver { Result.Ok(FoxCoreStatus(ok = true, state = "running", mode = "guardian")) },
    ) {
        var session: FoxSession? = null
        var engineBuilt = 0
        var vaultReads = 0
        val logs = mutableListOf<String>()
        val adapter = FoxEngineAdapter(
            gate,
            vaultState = { vaultReads++; vault() },
            engine = { engineBuilt++; driver },
            session = { session },
            log = { logs += it },
        )
    }

    private fun assertNoSecret(m: Any?, vararg secrets: String) {
        val s = m.toString()
        for (x in secrets) assertFalse("secret in $s", s.contains(x))
        assertFalse(s.contains(token))
    }

    @Test fun a01_gateOff_refusesBeforeAnything_noVaultNoEngine() {
        val r = Rig(gate = Gate(false))
        val g = r.adapter.gate()
        assertEquals(false, g["visible"])
        assertEquals("not_checked", g["vault"])
        val s = r.adapter.start()
        assertEquals(false, s["ok"])
        assertEquals("E_DISABLED", s["code"])
        assertEquals("disabled", s["kind"])
        assertEquals(0, r.vaultReads)
        assertEquals(0, r.engineBuilt)
        assertEquals(0, r.driver.starts)
        assertNull(r.adapter.tunnelCredentials(1824))
    }

    @Test fun a02_notSignedIn_emptyVault_refusedBeforeTheEngine() {
        val r = Rig(vault = { VaultState.Empty(0) })
        assertEquals(false, r.adapter.gate()["signedIn"])
        assertEquals("empty", r.adapter.gate()["vault"])
        val s = r.adapter.start()
        assertEquals("E_NOT_SIGNED_IN", s["code"])
        assertEquals("notSignedIn", s["kind"])
        assertTrue((s["message"] as String).contains("not signed in"))
        assertEquals(0, r.engineBuilt)
        assertEquals(0, r.driver.starts)
    }

    @Test fun a03_vaultRecoveryOrUnavailableOrThrowing_isE_VAULT_beforeTheEngine() {
        for (v in listOf<() -> VaultState>({ VaultState.RecoveryRequired(RecoveryReason.CORRUPT) }, { VaultState.Unavailable }, { throw IllegalStateException("busy") })) {
            val r = Rig(vault = v)
            val s = r.adapter.start()
            assertEquals("E_VAULT", s["code"])
            assertEquals("vault", s["kind"])
            assertEquals(0, r.engineBuilt)
        }
    }

    @Test fun a04_engineNoCredentialRace_mapsToNotSignedIn() {
        val r = Rig()
        r.driver.startResult = { Result.Failed("E_AUTH", "no committed credential in the vault: sign in") }
        val s = r.adapter.start()
        assertEquals("E_NOT_SIGNED_IN", s["code"])
        assertFalse(r.adapter.sessionUp)
    }

    @Test fun a05_coreFailures_mapTyped_andNoTunCredentials() {
        val cases = mapOf(
            Result.Failed("E_UPSTREAM", "dial 127.0.0.1:443: tls") to "upstream",
            Result.Failed("E_AUTH", "guardian 401") to "auth",
            Result.Failed("E_NET_TIMEOUT", "t") to "timeout",
            Result.Failed("E_QUOTA", "q") to "quota",
            Result.Failed("E_REGION", "r") to "region",
            Result.Failed("E_CONFIG", "E_CONFIG: port_busy: 127.0.0.1:1824 is already in use") to "portBusy",
            Result.Failed("E_CONFIG", "bad dns") to "config",
            Result.Failed("E_HELD", "held") to "held",
            Result.Failed("E_UNSUPPORTED", "api1") to "unsupported",
            Result.Failed("E_STATE", "running") to "state",
            Result.Failed("E_IPC", "not bound") to "ipc",
            Result.Failed("E_WHATEVER", "x") to "unknown",
        )
        for ((res, kind) in cases) {
            val r = Rig()
            r.driver.startResult = { res }
            val s = r.adapter.start()
            assertEquals("$res", false, s["ok"])
            assertEquals("$res", kind, s["kind"])
            assertFalse(r.adapter.sessionUp)
            assertNull(r.adapter.tunnelCredentials(1824))
        }
        assertEquals("E_PORT_BUSY", Rig().adapter.codeFor(Result.Failed("E_CONFIG", "E_CONFIG: port_busy: x")))
    }

    @Test fun a06_kindTable_isTotal() {
        for (c in listOf("E_DISABLED", "E_NOT_SIGNED_IN", "E_VAULT", "E_AUTH", "E_UPSTREAM", "E_NET_TIMEOUT", "E_QUOTA", "E_REGION", "E_PORT_BUSY", "E_CONFIG", "E_HELD", "E_UNSUPPORTED", "E_API", "E_LOAD", "E_NO_CORE", "E_START", "E_STATE", "E_IPC", "E_RESTART_REQUIRED", "E_FOX_DIED")) {
            assertFalse(c, FoxEngineAdapter.kindOf(c) == "unknown")
        }
        assertEquals("unknown", FoxEngineAdapter.kindOf(null))
        assertEquals("unknown", FoxEngineAdapter.kindOf("E_NEW"))
    }

    @Test fun a07_success_on1824_givesTunCredentials_onlyForFoxPort_andNoSecretInReplies() {
        val r = Rig()
        r.driver.startResult = { r.session = boundSession(); Result.Ok(FoxCoreStatus(ok = true, state = "running", mode = "guardian")) }
        val s = r.adapter.start()
        assertEquals(true, s["ok"])
        assertEquals(1824L, s["port"])
        assertEquals(true, s["tcpOnly"])
        val c = r.adapter.tunnelCredentials(1824)!!
        assertEquals(r.session!!.username, c.first)
        assertEquals(r.session!!.password, c.second)
        for (p in listOf(1819, 1820, 1821, 1822, 1823, 1826)) assertNull("$p", r.adapter.tunnelCredentials(p))
        for (m in listOf(s, r.adapter.status(), r.adapter.gate(), r.logs)) assertNoSecret(m, c.first, c.second)
        assertEquals(true, r.adapter.status()["running"])
    }

    @Test fun a08_success_butWrongBoundPort_isStoppedAndRefused() {
        val r = Rig()
        r.driver.startResult = { r.session = null; Result.Ok(FoxCoreStatus(ok = true, state = "running")) }
        val s = r.adapter.start()
        assertEquals(false, s["ok"])
        assertEquals("E_START", s["code"])
        assertEquals(listOf(true), r.driver.stops)
        assertFalse(r.adapter.sessionUp)
    }

    @Test fun a09_stop_endsSession_forcesWhenPersistRefused() {
        val r = Rig()
        r.driver.startResult = { r.session = boundSession(); Result.Ok(FoxCoreStatus(ok = true, state = "running")) }
        r.adapter.start()
        r.driver.stopResult = { force -> if (!force) Result.Failed("E_VAULT", "vault io") else { r.session = null; Result.Ok(null) } }
        val s = r.adapter.stop()
        assertEquals(true, s["ok"])
        assertEquals(listOf(false, true), r.driver.stops)
        assertFalse(r.adapter.sessionUp)
        assertNull(r.adapter.tunnelCredentials(1824))
    }

    @Test fun a10_stopWithoutEngine_isNoOp() {
        val r = Rig(gate = Gate(false))
        assertEquals(true, r.adapter.stop()["ok"])
        assertEquals(0, r.engineBuilt)
    }

    @Test fun a11_watch_foxDied_endsSession_withE_FOX_DIED_andDropsCredentials() {
        val r = Rig()
        r.driver.startResult = { r.session = boundSession(); Result.Ok(FoxCoreStatus(ok = true, state = "running")) }
        r.adapter.start()
        r.driver.tickResult = { r.session = null; Result.Failed("E_IPC", "fox died") }
        val st = r.adapter.tick()
        assertEquals(false, st["running"])
        assertEquals("E_FOX_DIED", st["code"])
        assertEquals("foxDied", st["kind"])
        assertNull(r.adapter.tunnelCredentials(1824))
        // a later status keeps the reason for the Dart watch
        assertEquals("E_FOX_DIED", r.adapter.status()["code"])
    }

    @Test fun a12_watch_coreEndedSession_reportsItsCode() {
        val r = Rig()
        r.driver.startResult = { r.session = boundSession(); Result.Ok(FoxCoreStatus(ok = true, state = "running")) }
        r.adapter.start()
        r.driver.tickResult = { r.session = null; Result.Ok(FoxCoreStatus(ok = false, state = "stopped", errorCode = "E_UPSTREAM")) }
        val st = r.adapter.tick()
        assertEquals(false, st["running"])
        assertEquals("E_UPSTREAM", st["code"])
        assertEquals("upstream", st["kind"])
    }

    @Test fun a13_watch_healthyTick_keepsSession() {
        val r = Rig()
        r.driver.startResult = { r.session = boundSession(); Result.Ok(FoxCoreStatus(ok = true, state = "running")) }
        r.adapter.start()
        val st = r.adapter.tick()
        assertEquals(true, st["running"])
        assertNull(st["code"])
        assertEquals(1, r.driver.ticks)
        val cred = st["credential"] as Map<*, *>
        assertEquals("ready", cred["vault"])
    }

    @Test fun a14_newStart_clearsPreviousEnd() {
        val r = Rig()
        r.driver.startResult = { r.session = boundSession(); Result.Ok(FoxCoreStatus(ok = true, state = "running")) }
        r.adapter.start()
        r.driver.tickResult = { r.session = null; Result.Failed("E_IPC", "died") }
        r.adapter.tick()
        r.adapter.start()
        assertNull(r.adapter.status()["code"])
        assertEquals(true, r.adapter.status()["running"])
    }

    // ---- the TUN credential selector (AethoneVpnService) ----

    @Test fun t01_tunCredentials_foxTunnelUsesFoxSession_othersKeepShield() {
        val shield = SocksAuth.Credentials("aeabc", "secret123")
        assertTrue(FoxTunGate.usesFoxCredentials(1824, emptyList()))
        assertFalse(FoxTunGate.usesFoxCredentials(1824, listOf("127.0.0.1:1824", "127.0.0.1:1819")))
        for (p in listOf(1819, 1820, 1821, 1822, 1823)) assertFalse(FoxTunGate.usesFoxCredentials(p, emptyList()))
        assertEquals(SocksAuth.Credentials("foxu", "foxp"), FoxTunGate.socksCredentials(true, "foxu" to "foxp", shield))
        // no Fox session: NO credentials (the core refuses) — never the Shield secret
        assertNull(FoxTunGate.socksCredentials(true, null, shield))
        assertEquals(shield, FoxTunGate.socksCredentials(false, "foxu" to "foxp", shield))
        assertNull(FoxTunGate.socksCredentials(false, null, null))
    }

    // ---- the end-to-end probe (SOCKS5 + RFC 1929 through 1824) ----

    @Test fun p01_handshake_bytes_andRep() {
        val reply = byteArrayOf(5, 2, 1, 0, 5, 0, 0, 1, 1, 2, 3, 4, 0, 80)
        val out = ByteArrayOutputStream()
        val rep = FoxSocksProbe.handshake(ByteArrayInputStream(reply), out, "foxuser1", "passpasspasspass", "www.cloudflare.com", 80)
        assertEquals(0, rep)
        val b = out.toByteArray()
        assertEquals(listOf<Byte>(5, 1, 2), b.take(3))
        assertEquals(1.toByte(), b[3])
        assertEquals(listOf<Byte>(5, 1, 0, 3), b.drop(3 + 2 + 8 + 1 + 16).take(4))
        assertEquals(-1, FoxSocksProbe.handshake(ByteArrayInputStream(byteArrayOf(5, 0xFF.toByte())), ByteArrayOutputStream(), "u", "p", "h", 80))
        assertEquals(-2, FoxSocksProbe.handshake(ByteArrayInputStream(byteArrayOf(5, 2, 1, 1)), ByteArrayOutputStream(), "u", "p", "h", 80))
    }

    @Test fun p02_traceParse() {
        assertEquals("203.0.113.9" to "DE", FoxSocksProbe.parseTrace("HTTP/1.1 200 OK\r\n\r\nfl=1\nip=203.0.113.9\nloc=DE\n"))
    }

    @Test fun p03_againstALoopbackSocksServer_okAndRefusals() {
        val srv = ServerSocket(0, 5, InetAddress.getByName("127.0.0.1"))
        thread(isDaemon = true) {
            repeat(2) {
                val c = runCatching { srv.accept() }.getOrNull() ?: return@thread
                c.use {
                    val i = it.getInputStream(); val o = it.getOutputStream()
                    i.readNBytes(3); o.write(byteArrayOf(5, 2))
                    i.read(); val ul = i.read(); val u = String(i.readNBytes(ul)); val pl = i.read(); val p = String(i.readNBytes(pl))
                    if (u != "foxgood" || p != "passwordpassword") { o.write(byteArrayOf(1, 1)); return@use }
                    o.write(byteArrayOf(1, 0))
                    i.readNBytes(4); val hl = i.read(); i.readNBytes(hl + 2)
                    o.write(byteArrayOf(5, 0, 0, 1, 127, 0, 0, 1, 0, 80))
                    val req = ByteArray(512); i.read(req)
                    o.write("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n\r\nip=198.51.100.7\nloc=NL\n".toByteArray())
                }
            }
        }
        val ok = FoxSocksProbe.run(srv.localPort, "foxgood", "passwordpassword", 5000)
        assertTrue("$ok", ok.ok)
        assertEquals("198.51.100.7", ok.ip)
        assertEquals("NL", ok.loc)
        val bad = FoxSocksProbe.run(srv.localPort, "foxbad", "passwordpassword", 5000)
        assertFalse(bad.ok)
        assertEquals("E_STATE", bad.code)
        assertNoSecret(bad.toMap(), "passwordpassword")
        srv.close()
        val closed = FoxSocksProbe.run(srv.localPort, "foxgood", "passwordpassword", 2000)
        assertFalse(closed.ok)
    }
}
