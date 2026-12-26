package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// M4 S2 — FoxCoreStatus / FoxTakenCredential against the exact JSON
/// examples of docs/CORE-API-2.md (fox-core m4-guardian-core).
class FoxCoreStatusTest {
    companion object {
        /// CORE-API-2 §4, verbatim.
        const val STATUS_V2 = """{
  "ok": true,
  "state": "running",
  "engine": "fox",
  "version": "0.2.0-m4.dev",
  "api": 2,
  "mode": "guardian",
  "listen": "127.0.0.1:41823",
  "tcp_only": true,
  "udp": false,
  "allowed_tcp_ports": [80, 443, 8080, 8443],
  "upstream": {"kind": "mozilla", "transport": "h2", "server": "de.m1.example:443", "country": "DE", "accepting": true},
  "quota": {"known": true, "unlimited": false, "limit_bytes": 53687091200, "remaining_bytes": 42949672960, "reset_at": "2027-01-05T17:33:00Z"},
  "pass": {"expires_at": "2026-12-26T18:33:00Z", "expires_in_s": 3540},
  "last_error": null,
  "credential_seq": 1,
  "stats": {"Accepted": 3, "AuthFailed": 0, "Connects": 2, "Rejected": 1}
}"""

        /// core_api-1 style reply (internal/host api 1): no api-2 fields.
        const val STATUS_V1 = """{"ok":true,"state":"running","engine":"fox","version":"0.1.0-poc","api":1,"listen":"127.0.0.1:1824","tcp_only":true,"udp":false}"""

        /// CORE-API-2 §7, verbatim except the "<secret>" placeholder (not a
        /// well-formed token) replaced by a well-formed fake one.
        const val SECRET = "rt_FAKE0123456789abcdefSECRET"
        const val TAKE_OK = """{"ok": true, "seq": 2, "refresh_token": "$SECRET"}"""
        const val TAKE_FAIL = """{"ok": false, "error": "no credential held", "error_code": "E_STATE", "seq": 2}"""
    }

    @Test fun parsesTheDocExampleCompletely() {
        val s = FoxCoreStatus.parse(STATUS_V2)!!
        assertTrue(s.ok)
        assertEquals("running", s.state)
        assertTrue(s.running)
        assertEquals("fox", s.engine)
        assertEquals("0.2.0-m4.dev", s.version)
        assertEquals(2, s.api)
        assertEquals("guardian", s.mode)
        assertTrue(s.isGuardian)
        assertEquals("127.0.0.1:41823", s.listen)
        assertEquals(41823, s.listenPort())
        assertEquals(true, s.tcpOnly)
        assertEquals(false, s.udp)
        assertEquals(listOf(80, 443, 8080, 8443), s.allowedTcpPorts)
        assertEquals(FoxCoreStatus.Upstream("mozilla", "h2", "de.m1.example:443", "DE", true), s.upstream)
        assertEquals(FoxCoreStatus.Quota(true, false, 53687091200L, 42949672960L, "2027-01-05T17:33:00Z"), s.quota)
        assertEquals(FoxCoreStatus.Pass("2026-12-26T18:33:00Z", 3540L), s.pass)
        assertNull("last_error:null", s.lastError)
        assertEquals(1L, s.credentialSeq)
        assertNull(s.error); assertNull(s.errorCode)
        assertNull(s.failure())
    }

    @Test fun api1ReplyMeansDirectAndMissingIsNullNotZero() {
        val s = FoxCoreStatus.parse(STATUS_V1)!!
        assertNull(s.mode)
        assertEquals("direct", s.effectiveMode)
        assertFalse(s.isGuardian)
        assertEquals(1824, s.listenPort())
        assertNull("missing quota is unknown, not 0", s.quota)
        assertNull(s.allowedTcpPorts); assertNull(s.upstream); assertNull(s.pass); assertNull(s.credentialSeq)
        assertFalse(s.credentialRotatedSince(null))
    }

    @Test fun directUpstreamAndUnknownQuota() {
        val s = FoxCoreStatus.parse("""{"ok":true,"state":"running","api":2,"mode":"direct","listen":"127.0.0.1:5000","upstream":{"kind":"direct","transport":"direct","accepting":true},"quota":{"known":false,"unlimited":false},"credential_seq":0}""")!!
        assertEquals("direct", s.upstream!!.kind)
        assertNull(s.upstream?.server)
        assertEquals(FoxCoreStatus.Quota(false, false, null, null, null), s.quota)
        assertFalse("seq 0 = nothing held", s.credentialRotatedSince(null))
    }

    @Test fun failedStartWithQuotaAndLastError() {
        val j = """{"ok":false,"error":"guardian: quota exhausted","error_code":"E_QUOTA","state":"stopped","engine":"fox","version":"0.2.0-m4.dev","api":2,"mode":"guardian","tcp_only":true,"udp":false,
            "quota":{"known":true,"unlimited":false,"limit_bytes":53687091200,"remaining_bytes":0,"reset_at":"2027-01-05T17:33:00Z"},
            "last_error":{"code":"E_QUOTA","detail":"quota","message":"guardian: quota exhausted","at":"2026-12-26T18:00:00Z"},"credential_seq":1}"""
        val s = FoxCoreStatus.parse(j)!!
        assertFalse(s.ok)
        assertEquals("E_QUOTA", s.errorCode)
        assertEquals(0L, s.quota?.remainingBytes)
        assertEquals("2027-01-05T17:33:00Z", s.quota?.resetAt)
        assertEquals(FoxCoreStatus.ErrorInfo("E_QUOTA", "quota", "guardian: quota exhausted", "2026-12-26T18:00:00Z"), s.lastError)
        assertEquals(FoxFailure.QUOTA, s.failure())
        assertNull(s.listenPort())
    }

    @Test fun backgroundRenewalErrorWhileRunningIsNotAFailedReply() {
        val s = FoxCoreStatus.parse("""{"ok":true,"state":"running","api":2,"mode":"guardian","listen":"127.0.0.1:1824","last_error":{"code":"E_AUTH","detail":"sign_in","message":"fxa: invalid_grant","at":"x"},"credential_seq":3}""")!!
        assertTrue(s.ok)
        assertEquals("E_AUTH", s.lastError!!.code)
        assertNull("ok reply: failure() is about this call", s.failure())
        assertTrue(s.credentialRotatedSince(2L))
        assertFalse(s.credentialRotatedSince(3L))
    }

    @Test fun strictTypesLenientKeys() {
        assertNotNull("unknown keys ignored", FoxCoreStatus.parse("""{"ok":true,"state":"stopped","future_field":{"x":[1,2]},"h3":true}"""))
        assertNull("ok required", FoxCoreStatus.parse("""{"state":"stopped"}"""))
        assertNull("state required", FoxCoreStatus.parse("""{"ok":true}"""))
        assertNull(FoxCoreStatus.parse("""{"ok":"true","state":"running"}"""))
        assertNull(FoxCoreStatus.parse("""{"ok":true,"state":"running","api":"2"}"""))
        assertNull(FoxCoreStatus.parse("""{"ok":true,"state":"running","allowed_tcp_ports":[80,"443"]}"""))
        assertNull(FoxCoreStatus.parse("""{"ok":true,"state":"running","allowed_tcp_ports":[0]}"""))
        assertNull(FoxCoreStatus.parse("""{"ok":true,"state":"running","quota":{"known":true,"limit_bytes":"5"}}"""))
        assertNull(FoxCoreStatus.parse("""{"ok":true,"state":"running","upstream":{"kind":"mozilla"}}"""))
        assertNull(FoxCoreStatus.parse("""{"ok":true,"state":"running","credential_seq":1.5}"""))
        assertNull(FoxCoreStatus.parse("[]"))
        assertNull(FoxCoreStatus.parse("{"))
        assertNull(FoxCoreStatus.parse(null))
        assertNull(FoxCoreStatus.parse("""{"ok":true,"state":"running","listen":"0.0.0.0:1824"}""")!!.listenPort())
    }

    @Test fun parsedStatusNeverCarriesASecret() {
        // a misbehaving reply with a token is reduced to the known fields
        val s = FoxCoreStatus.parse("""{"ok":true,"state":"running","refresh_token":"$SECRET","socks_password":"$SECRET"}""")!!
        assertFalse(s.toString().contains(SECRET))
    }

    @Test fun takeCredentialDocExamples() {
        val ok = FoxTakenCredential.parse(TAKE_OK)
        assertTrue(ok.ok)
        assertEquals(2L, ok.seq)
        assertEquals(SECRET, ok.refreshToken)
        assertFalse("toString redacted", ok.toString().contains(SECRET))
        assertTrue(ok.toString().contains("<redacted>"))

        val no = FoxTakenCredential.parse(TAKE_FAIL)
        assertFalse(no.ok)
        assertEquals(2L, no.seq)
        assertNull(no.refreshToken)
        assertEquals("E_STATE: no credential held", no.error)
        assertEquals(FoxFailure.USAGE, FoxFailurePolicy.classify(no.error, false, null))
    }

    @Test fun takeCredentialMalformedNeverLeaks() {
        val bad = FoxTakenCredential.parse("""{"ok":true,"seq":1,"refresh_token":"short"}""")
        assertFalse(bad.ok)
        assertNull(bad.refreshToken)
        assertFalse(bad.error!!.contains("short"))
        val echo = FoxTakenCredential.parse("""{"ok":false,"error":"boom $SECRET","error_code":"E_STATE","seq":1,"refresh_token":"$SECRET"}""")
        assertFalse("a secret echoed in the error is scrubbed", echo.error!!.contains(SECRET))
        assertFalse(echo.toString().contains(SECRET))
        assertFalse(FoxTakenCredential.parse("nope").ok)
        assertFalse(FoxTakenCredential.parse(null).ok)
    }

    @Test fun boundPortContractHoldsForApi2Replies() {
        assertEquals(FoxIpc.Bound.Port(41823), FoxIpc.boundPort(0, STATUS_V2))
        assertEquals(FoxIpc.Bound.Port(41823), FoxIpc.boundPort(41823, STATUS_V2))
        assertTrue(FoxIpc.boundPort(1824, STATUS_V2) is FoxIpc.Bound.Invalid)
        assertTrue(FoxIpc.statusListening(STATUS_V2))
        val failed = """{"ok":false,"error":"fxa: invalid_grant","error_code":"E_AUTH","state":"stopped","api":2,"mode":"guardian","tcp_only":true,"udp":false,"credential_seq":0}"""
        assertEquals(FoxIpc.Bound.Invalid("E_START: core refused start"), FoxIpc.boundPort(1824, failed))
        assertFalse(FoxIpc.statusListening(failed))
        assertFalse("starting is not listening", FoxIpc.statusListening("""{"ok":true,"state":"starting","api":2,"mode":"guardian"}"""))
    }
}
