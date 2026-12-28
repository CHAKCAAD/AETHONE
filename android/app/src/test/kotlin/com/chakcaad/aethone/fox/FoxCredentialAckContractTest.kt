package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.FoxLink.ReplyVerdict
import com.chakcaad.aethone.fox.FoxLink.State
import com.chakcaad.aethone.shield.MiniJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// Fox cycle 2 — app side of CORE-API-2 rev 2.1 §9 (durable credential
/// contract: instance + gen, TAKE/ACK, capability `credential_ack`), on
/// fox-core branch m4.2-credential (docs/CORE-API-2.md §9, commit 0777b97).
class FoxCredentialAckContractTest {
    private val inst = "9f3c2a71d04be655"
    private val status21 = """{"ok":true,"state":"running","api":2,"mode":"guardian","listen":"127.0.0.1:1824",
        "instance":"$inst","capabilities":["credential_ack"],"credential_seq":3,
        "credential":{"held":true,"gen":3,"acked_gen":2,"unacked":true,"rotation_deferred":false}}"""
    private val status20 = """{"ok":true,"state":"running","api":2,"mode":"guardian","listen":"127.0.0.1:1824","credential_seq":3}"""

    // ------------------------------------------------------------- parsing

    @Test fun status21CarriesInstanceGenAndCapability() {
        val s = FoxCoreStatus.parse(status21)!!
        assertEquals(inst, s.instance)
        assertEquals(java.lang.Long.parseUnsignedLong(inst, 16), s.instanceId())
        assertTrue(s.supportsCredentialAck)
        assertEquals(FoxCoreStatus.CredentialInfo(held = true, gen = 3, ackedGen = 2, unacked = true, rotationDeferred = false), s.credential)
        assertTrue(s.credentialUnacked)
        assertEquals(3L, s.credentialSeq)
    }

    @Test fun status20HasNoCapabilityAndNoCredentialBlock() {
        val s = FoxCoreStatus.parse(status20)!!
        assertFalse(s.supportsCredentialAck)
        assertNull(s.instance); assertNull(s.instanceId()); assertNull(s.credential)
        assertFalse(s.credentialUnacked)
    }

    @Test fun instanceMustBe16LowercaseHex() {
        for (bad in listOf("9F3C2A71D04BE655", "9f3c2a71d04be65", "9f3c2a71d04be6555", "zz3c2a71d04be655", "")) {
            assertNull(bad, FoxCoreStatus.parse("""{"ok":true,"state":"stopped","instance":"$bad"}""")!!.instance)
            assertFalse(FoxCoreStatus.validInstance(bad))
        }
        // full 64-bit range (unsigned) maps to the vault's 8-byte field
        assertEquals(-1L, FoxCoreStatus.instanceIdOf("ffffffffffffffff"))
    }

    @Test fun malformedCredentialBlockRejectsTheReply() {
        assertNull(FoxCoreStatus.parse("""{"ok":true,"state":"running","credential":{"held":"yes","gen":1,"unacked":false}}"""))
        assertNull(FoxCoreStatus.parse("""{"ok":true,"state":"running","credential":{"held":true,"gen":-1,"unacked":false}}"""))
        assertNull(FoxCoreStatus.parse("""{"ok":true,"state":"running","capabilities":[1]}"""))
        // held but not unacked: nothing due
        val s = FoxCoreStatus.parse("""{"ok":true,"state":"stopped","instance":"$inst","capabilities":["credential_ack"],"credential":{"held":true,"gen":4,"acked_gen":4,"unacked":false}}""")!!
        assertFalse(s.credentialUnacked)
        assertFalse(s.credential!!.rotationDeferred)
    }

    @Test fun takeReplyCarriesTheSnapshotAndStaysRedacted() {
        val t = FoxTakenCredential.parse("""{"ok":true,"instance":"$inst","gen":3,"seq":3,"acked":false,"refresh_token":"rt_0123456789abcdef"}""")
        assertTrue(t.ok)
        assertEquals(inst, t.instance); assertEquals(3L, t.gen); assertEquals(false, t.acked)
        assertEquals(java.lang.Long.parseUnsignedLong(inst, 16), t.instanceId())
        assertFalse(t.toString().contains("rt_0123456789abcdef"))
        // 2.0 shape still parses (no instance/gen)
        val t20 = FoxTakenCredential.parse("""{"ok":true,"seq":1,"refresh_token":"rt_0123456789abcdef"}""")
        assertTrue(t20.ok); assertNull(t20.instance); assertNull(t20.gen)
        // a half snapshot is refused (never ACK a gen of an unknown instance)
        assertFalse(FoxTakenCredential.parse("""{"ok":true,"instance":"$inst","seq":3,"refresh_token":"rt_0123456789abcdef"}""").ok)
        assertFalse(FoxTakenCredential.parse("""{"ok":true,"instance":"BAD","gen":3,"refresh_token":"rt_0123456789abcdef"}""").ok)
        assertFalse(FoxTakenCredential.parse("""{"ok":true,"instance":"$inst","gen":0,"refresh_token":"rt_0123456789abcdef"}""").ok)
        val none = FoxTakenCredential.parse("""{"ok":false,"error":"no credential held","error_code":"E_STATE","instance":"$inst","gen":0,"seq":0}""")
        assertFalse(none.ok); assertEquals(inst, none.instance); assertTrue(none.error!!.startsWith("E_STATE"))
    }

    @Test fun ackRequestAndReply() {
        assertEquals(mapOf("instance" to inst, "gen" to 3L), MiniJson.parse(FoxAckRequest(inst, 3).toJson()))
        assertEquals(mapOf("instance" to inst, "gen" to 3L, "drop" to true), MiniJson.parse(FoxAckRequest(inst, 3, drop = true).toJson()))
        assertNotNull(runCatching { FoxAckRequest("nothex", 1) }.exceptionOrNull())
        assertNotNull(runCatching { FoxAckRequest(inst, 0) }.exceptionOrNull())
        val ok = FoxAckReply.parse("""{"ok":true,"instance":"$inst","gen":3,"acked_gen":3,"unacked":false,"held":true}""")
        assertTrue(ok.ok); assertEquals(3L, ok.ackedGen); assertEquals(false, ok.unacked); assertNull(ok.errorCode)
        val mm = FoxAckReply.parse("""{"ok":false,"error":"instance mismatch","error_code":"E_STATE","detail":"instance_mismatch","instance":"0000000000000001","gen":3,"acked_gen":0,"unacked":false,"held":false}""")
        assertFalse(mm.ok); assertTrue(mm.instanceMismatch); assertEquals(FoxFailurePolicy.E_STATE, mm.errorCode)
        val gu = FoxAckReply.parse("""{"ok":false,"error":"x","error_code":"E_STATE","detail":"gen_unknown"}""")
        assertFalse(gu.instanceMismatch)
        assertEquals(FoxFailurePolicy.E_IPC, FoxAckReply.parse("nope").errorCode)
        assertEquals(FoxFailurePolicy.E_UNSUPPORTED, FoxAckReply.failed("E_UNSUPPORTED: no").errorCode)
    }

    // ------------------------------------------------------------ :fox gate

    @Test fun ipcValidatesTheAckRequestShape() {
        fun v(c: String?, keys: Set<String> = setOf(FoxIpc.KEY_REQUEST)) = FoxIpc.validate(FoxIpc.MSG_ACK_CREDENTIAL, 7, 7, true, keys, c)
        assertEquals(9, FoxIpc.MSG_ACK_CREDENTIAL)
        assertNull(v(FoxAckRequest(inst, 3).toJson()))
        assertNull(v(FoxAckRequest(inst, 3, true).toJson()))
        assertNotNull(v(null, emptySet()))
        assertNotNull(v("""{"instance":"$inst","gen":3,"refresh_token":"rt_0123456789abcdef"}"""))
        assertNotNull(v("""{"instance":"$inst","gen":0}"""))
        assertNotNull(v("""{"instance":"$inst"}"""))
        assertNotNull(v("""{"instance":"XYZ","gen":1}"""))
        assertNotNull(v("""{"instance":"$inst","gen":1,"drop":"yes"}"""))
        assertNotNull(v("""{"instance":"$inst","gen":1}""", setOf(FoxIpc.KEY_REQUEST, "path")))
        assertNotNull(v("x".repeat(FoxIpc.MAX_ACK_CHARS + 1)))
    }

    // ------------------------------------------------------------ link gate

    private fun FoxLink.roundTrip(what: Int, ok: Boolean = true, json: String? = null) {
        val o = begin(what)!!
        assertEquals(ReplyVerdict.ACCEPT, onReply(o.generation, o.id, what, 42))
        complete(o, ok, json)
    }

    private fun loaded(api: Int): FoxLink {
        val l = FoxLink()
        l.onBindRequested(); l.onConnected(42)
        l.roundTrip(FoxIpc.MSG_LOAD, json = """{"ok":true,"version":"0.2.1","api":$api}""")
        return l
    }

    @Test fun ackOnlyAfterTheCoreReportedTheCapability() {
        val l = loaded(2)
        assertNull("no status yet: capability unknown", l.begin(FoxIpc.MSG_ACK_CREDENTIAL))
        assertTrue(l.ackRefusal()!!.startsWith(FoxFailurePolicy.E_UNSUPPORTED))
        l.roundTrip(FoxIpc.MSG_STATUS, json = status20)
        assertFalse(l.credentialAck)
        assertNull("2.0 core: ACK never sent", l.begin(FoxIpc.MSG_ACK_CREDENTIAL))
        l.roundTrip(FoxIpc.MSG_STATUS, json = status21)
        assertTrue(l.credentialAck)
        assertEquals(inst, l.coreInstance)
        assertNull(l.ackRefusal())
        l.roundTrip(FoxIpc.MSG_ACK_CREDENTIAL, json = """{"ok":true,"instance":"$inst","gen":3,"acked_gen":3,"unacked":false,"held":true}""")
        assertEquals("ACK does not change the lifecycle", State.RUNNING, l.state)
    }

    @Test fun failedStartReplyStillTeachesTheCapability() {
        val l = loaded(2)
        l.roundTrip(FoxIpc.MSG_START, ok = false, json = """{"ok":false,"state":"stopped","error":"bind","error_code":"E_CONFIG","instance":"$inst","capabilities":["credential_ack"],"credential":{"held":false,"gen":0,"acked_gen":0,"unacked":false}}""")
        assertTrue(l.credentialAck)
        assertEquals(State.LOADED, l.state)
    }

    @Test fun capabilityForgottenOnNewInstanceDeathAndShutdown() {
        val l = loaded(2)
        l.roundTrip(FoxIpc.MSG_STATUS, json = status21)
        assertTrue(l.credentialAck)
        // another process answering on this binding with a 2.0 reply
        l.roundTrip(FoxIpc.MSG_STATUS, json = status20.replace("\"credential_seq\"", "\"instance\":\"0000000000000002\",\"credential_seq\""))
        assertFalse(l.credentialAck)
        l.roundTrip(FoxIpc.MSG_STATUS, json = status21)
        l.onDisconnected()
        assertFalse(l.credentialAck); assertNull(l.coreInstance)
        l.onUnbound(); l.onBindRequested(); l.onConnected(43)
        assertFalse("a new :fox instance starts without the capability", l.credentialAck)
        assertNull(l.begin(FoxIpc.MSG_ACK_CREDENTIAL))
        val l2 = loaded(2)
        l2.roundTrip(FoxIpc.MSG_STATUS, json = status21)
        l2.roundTrip(FoxIpc.MSG_SHUTDOWN, json = null)
        assertFalse(l2.credentialAck)
    }

    @Test fun ackRefusedOnApi1EvenWithACapabilityClaim() {
        val l = loaded(1)
        l.roundTrip(FoxIpc.MSG_STATUS, json = status21)
        assertFalse(l.credentialAck)
        assertNull(l.begin(FoxIpc.MSG_ACK_CREDENTIAL))
        assertTrue(l.ackRefusal()!!.startsWith(FoxFailurePolicy.E_UNSUPPORTED))
    }

    // --------------------------------------------------------- start config

    @Test fun credentialAckIsEmittedOnlyWhenSet() {
        val cred = FoxCredential.Refresh("rt_0123456789abcdef")
        assertFalse(FoxGuardianConfig(cred).toJsonMap().containsKey("credential_ack"))
        assertEquals(true, FoxGuardianConfig(cred, credentialAck = true).toJsonMap()["credential_ack"])
        val g = mapOf("credential" to mapOf("refresh_token" to "rt_0123456789abcdef"), "credential_ack" to true)
        assertNull(FoxConfigRules.guardianProblem(g))
        assertEquals("guardian.credential_ack", FoxConfigRules.guardianProblem(g + ("credential_ack" to "yes")))
        assertFalse(FoxGuardianConfig(cred, credentialAck = true).toString().contains("rt_0123456789abcdef"))
    }
}
