package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/// M4 S2 — api-2 START config / REFRESH validation in FoxIpc (":fox" side),
/// the guardian session builder, and credential redaction everywhere.
class FoxGuardianTest {
    private val me = 10123
    private val rt = "rt_" + "A1b2C3d4".repeat(4)               // 35 chars, well-formed
    private val st = "st" + "0123456789abcdef".repeat(4)          // 66 hex-ish
    private val at = "at." + "x".repeat(40)

    private fun start(c: String) = FoxIpc.validate(FoxIpc.MSG_START, me, me, true, setOf(FoxIpc.KEY_CONFIG), c)
    private fun refresh(c: String?) = FoxIpc.validate(FoxIpc.MSG_REFRESH, me, me, true, setOf(FoxIpc.KEY_REQUEST), c)

    private fun cfg(extra: String = "", guardian: String? = """{"credential":{"refresh_token":"$rt"}}""", mode: String? = "\"guardian\"") =
        "{\"listen_host\":\"127.0.0.1\",\"listen_port\":1823,\"socks_username\":\"fox-0011223344556677\",\"socks_password\":\"${"ab".repeat(24)}\"" +
            (if (mode != null) ",\"mode\":$mode" else "") + (if (guardian != null) ",\"guardian\":$guardian" else "") + extra + "}"

    @Test fun docExampleConfigIsAccepted() {
        // CORE-API-2 §3 example with its placeholders filled by well-formed values
        val doc = """{
  "listen_host": "127.0.0.1",
  "listen_port": 1823,
  "socks_username": "fox0011223344556677",
  "socks_password": "${"ab".repeat(24)}",
  "mode": "guardian",
  "guardian": {
    "credential": { "refresh_token": "$rt" },
    "endpoint": "https://vpn.mozilla.org",
    "server": "",
    "country": "",
    "transports": ["h2", "h1"],
    "dns": ["https://1.1.1.1/dns-query", "https://8.8.8.8/dns-query", "https://9.9.9.9/dns-query"],
    "dns_system_fallback": false,
    "doubled_path_retry": false,
    "start_timeout_ms": 60000,
    "connect_timeout_ms": 12000
  }
}"""
        assertNull(start(doc))
    }

    @Test fun modes() {
        assertNull("api-1 config (no mode) still valid", start(cfg(guardian = null, mode = null)))
        assertNull(start(cfg(guardian = null, mode = "\"direct\"")))
        assertNotNull("guardian object forbidden in direct", start(cfg(mode = "\"direct\"")))
        assertNotNull("guardian object forbidden without mode", start(cfg(mode = null)))
        assertNotNull("guardian mode needs the object", start(cfg(guardian = null)))
        assertNotNull(start(cfg(mode = "\"masque\"")))
        assertNotNull(start(cfg(mode = "1")))
        assertNotNull(start(cfg(guardian = "[]")))
        assertNull(start(cfg()))
        assertNull(start(cfg(guardian = """{"credential":{"session_token":"$st"}}""")))
    }

    @Test fun credentialShape() {
        fun g(c: String) = start(cfg(guardian = """{"credential":$c}"""))
        assertNotNull("none", g("{}"))
        assertNotNull("both", g("""{"refresh_token":"$rt","session_token":"$st"}"""))
        assertNotNull("missing credential", start(cfg(guardian = "{}")))
        assertNotNull("too short", g("""{"refresh_token":"short"}"""))
        assertNull("4096 ok", g("""{"refresh_token":"${"a".repeat(4096)}"}"""))
        assertNotNull("4097 too long", g("""{"refresh_token":"${"a".repeat(4097)}"}"""))
        assertNotNull("space", g("""{"refresh_token":"${"a".repeat(20)} b"}"""))
        assertNotNull("non-ascii", g("""{"refresh_token":"${"a".repeat(20)}é"}"""))
        assertNotNull("not a string", g("""{"refresh_token":12345678901234567}"""))
        assertNull("head-start access token", g("""{"refresh_token":"$rt","access_token":"$at","access_expires_at":1798000000}"""))
        assertNotNull("access token needs expiry", g("""{"refresh_token":"$rt","access_token":"$at"}"""))
        assertNotNull("expiry needs access token", g("""{"refresh_token":"$rt","access_expires_at":1798000000}"""))
        assertNotNull("access only with refresh", g("""{"session_token":"$st","access_token":"$at","access_expires_at":1798000000}"""))
        assertNotNull("unknown credential key", g("""{"refresh_token":"$rt","password":"x"}"""))
    }

    @Test fun optionalFieldBounds() {
        fun g(f: String) = start(cfg(guardian = """{"credential":{"refresh_token":"$rt"},$f}"""))
        assertNull(g("\"endpoint\":\"https://vpn.mozilla.org\""))
        assertNull(g("\"endpoint\":\"\""))
        assertNotNull(g("\"endpoint\":\"http://vpn.mozilla.org\""))
        assertNull(g("\"server\":\"de.m1.example:443\""))
        assertNull(g("\"server\":\"[2001:db8::1]:443\""))
        assertNotNull(g("\"server\":\"de.m1.example\""))
        assertNotNull(g("\"server\":\"de.m1.example:0\""))
        assertNotNull(g("\"server\":\"2001:db8::1\""))
        assertNull(g("\"country\":\"DE\""))
        assertNull(g("\"country\":\"de\""))
        assertNotNull(g("\"country\":\"DEU\""))
        assertNull(g("\"transports\":[\"h1\"]"))
        assertNull(g("\"transports\":[]"))
        assertNotNull("h3 rejected in api 2", g("\"transports\":[\"h3\"]"))
        assertNotNull(g("\"transports\":[\"h2\",\"h2\"]"))
        assertNull("[] = system resolver", g("\"dns\":[]"))
        assertNotNull(g("\"dns\":[\"\"]"))
        assertNotNull(g("\"dns\":\"1.1.1.1\""))
        assertNotNull(g("\"dns\":[" + (1..17).joinToString(",") { "\"https://$it.example/dns\"" } + "]"))
        assertNull(g("\"dns_system_fallback\":true,\"doubled_path_retry\":true"))
        assertNotNull(g("\"doubled_path_retry\":\"yes\""))
        assertNull(g("\"start_timeout_ms\":0"))
        assertNull(g("\"start_timeout_ms\":180000"))
        assertNotNull(g("\"start_timeout_ms\":180001"))
        assertNotNull(g("\"start_timeout_ms\":-1"))
        assertNotNull(g("\"start_timeout_ms\":1.5"))
        assertNull(g("\"connect_timeout_ms\":60000"))
        assertNotNull(g("\"connect_timeout_ms\":60001"))
        assertNotNull("unknown guardian key", g("\"udp\":true"))
        assertNotNull("unknown top key", start(cfg(extra = ",\"udp\":true")))
    }

    @Test fun configSizeBound() {
        assertTrue("tokens up to 4096 fit", FoxIpc.MAX_CONFIG_CHARS >= 2 * 4096 + 1024)
        val big = cfg(guardian = """{"credential":{"refresh_token":"${"a".repeat(4096)}","access_token":"${"b".repeat(4096)}","access_expires_at":1798000000}}""")
        assertTrue(big.length > 8192)
        assertNull(start(big))
        assertNotNull(start(cfg(extra = ",\"pad\":\"" + "x".repeat(FoxIpc.MAX_CONFIG_CHARS) + "\"")))
    }

    @Test fun refreshRequests() {
        // CORE-API-2 §5 examples (token placeholder filled)
        assertNull(refresh("""{"credential": {"refresh_token": "$rt"}}"""))
        assertNull(refresh("""{"renew": true}"""))
        assertNull(refresh("""{"network_changed": true}"""))
        assertNull(refresh("""{"network_changed": true, "renew": true}"""))
        assertNotNull("nothing to do", refresh("{}"))
        assertNotNull(refresh("""{"renew": false}"""))
        assertNotNull(refresh("""{"renew": "yes"}"""))
        assertNotNull(refresh("""{"credential": {"refresh_token": "short"}}"""))
        assertNotNull(refresh("""{"credential": {}}"""))
        assertNotNull(refresh("""{"reconnect": true}"""))
        assertNotNull(refresh(null))
        assertNotNull(refresh("[]"))
        assertNotNull(refresh("{\"renew\":true,\"pad\":\"" + "x".repeat(FoxIpc.MAX_REQUEST_CHARS) + "\"}"))
        assertNotNull("refresh carries only request", FoxIpc.validate(FoxIpc.MSG_REFRESH, me, me, true, setOf(FoxIpc.KEY_CONFIG), """{"renew":true}"""))
        assertNotNull("start carries no request", FoxIpc.validate(FoxIpc.MSG_START, me, me, true, setOf(FoxIpc.KEY_REQUEST), cfg()))
        assertNull("take-credential carries nothing", FoxIpc.validate(FoxIpc.MSG_TAKE_CREDENTIAL, me, me, true, emptySet(), null))
        assertNotNull(FoxIpc.validate(FoxIpc.MSG_TAKE_CREDENTIAL, me, me, true, setOf(FoxIpc.KEY_REQUEST), null))
        assertNotNull("foreign uid", FoxIpc.validate(FoxIpc.MSG_REFRESH, 1000, me, true, setOf(FoxIpc.KEY_REQUEST), """{"renew":true}"""))
    }

    @Test fun validationReasonsNeverQuoteASecret() {
        val bad = listOf(
            cfg(guardian = """{"credential":{"refresh_token":"$rt","session_token":"$st"}}"""),
            cfg(guardian = """{"credential":{"refresh_token":"$rt x"}}"""),
            cfg(guardian = """{"credential":{"refresh_token":"$rt","access_token":"$at"}}"""),
            cfg(guardian = """{"credential":{"refresh_token":"$rt"},"server":"$rt"}"""),
        )
        for (c in bad) {
            val r = start(c)!!
            for (secret in listOf(rt, st, at, "ab".repeat(24))) assertFalse(r, r.contains(secret))
        }
    }

    @Test fun guardianSessionBuilder() {
        val g = FoxGuardianConfig(FoxCredential.Refresh(rt), country = "DE", transports = listOf("h2", "h1"), startTimeoutMs = 30_000)
        val s = FoxSession.guardian(g, port = 0)
        assertEquals("guardian", s.mode)
        assertNull("the builder's JSON passes the :fox validator", start(s.configJson()))
        val m = MiniJson.parse(s.configJson()) as Map<*, *>
        assertEquals("guardian", m["mode"])
        assertEquals(rt, ((m["guardian"] as Map<*, *>)["credential"] as Map<*, *>)["refresh_token"])
        assertEquals(30_000L + 15_000L, s.startIpcTimeoutMs())
        val b = s.bound(41823)
        assertEquals("bound() keeps the guardian config", g, b.guardian)
        assertEquals(41823, b.endpointPort())

        val direct = FoxSession.create()
        assertNull(direct.guardian)
        assertEquals("direct", direct.mode)
        assertEquals(15_000L, direct.startIpcTimeoutMs())
        assertEquals("direct config stays the exact api-1 shape", setOf("listen_host", "listen_port", "socks_username", "socks_password"), (MiniJson.parse(direct.configJson()) as Map<*, *>).keys)

        val sess = FoxSession.guardian(FoxGuardianConfig(FoxCredential.Session(st)))
        assertEquals(60_000L + 15_000L, sess.startIpcTimeoutMs())
        assertNull(start(sess.configJson()))
    }

    @Test fun builderRejectsBadShapesWithoutQuotingThem() {
        fun bad(f: () -> Any) {
            try {
                f(); fail("accepted")
            } catch (e: IllegalArgumentException) {
                assertFalse(e.message ?: "", (e.message ?: "").contains("short-token"))
            }
        }
        bad { FoxCredential.Refresh("short-token") }
        bad { FoxCredential.Session("short-token") }
        bad { FoxCredential.Refresh(rt, accessToken = at) }
        bad { FoxCredential.Refresh(rt, accessToken = "short-token", accessExpiresAt = 5) }
        bad { FoxGuardianConfig(FoxCredential.Refresh(rt), transports = listOf("h3")) }
        bad { FoxGuardianConfig(FoxCredential.Refresh(rt), startTimeoutMs = 180_001) }
        bad { FoxGuardianConfig(FoxCredential.Refresh(rt), endpoint = "http://short-token") }
        bad { FoxRefreshRequest() }
    }

    @Test fun nothingPrintsACredential() {
        val acc = FoxCredential.Refresh(rt, accessToken = at, accessExpiresAt = 1798000000)
        val g = FoxGuardianConfig(acc, server = "de.m1.example:443")
        val s = FoxSession.guardian(g)
        val r = FoxRefreshRequest(credential = FoxCredential.Session(st), networkChanged = true)
        val reply = FoxCoreClient.Reply(true, """{"ok":true,"seq":2,"refresh_token":"$rt"}""", "E_X: {\"access_token\":\"$at\"}", 1)
        for (text in listOf(acc.toString(), g.toString(), s.toString(), s.bound(1823).toString(), r.toString(), FoxCredential.Session(st).toString(), reply.toString())) {
            for (secret in listOf(rt, st, at, s.password, s.username)) assertFalse("$text leaks", text.contains(secret))
        }
        assertTrue(r.toJson().contains(st)) // the payload itself must carry it
        assertEquals(st, ((MiniJson.parse(r.toJson()) as Map<*, *>)["credential"] as Map<*, *>)["session_token"])
    }

    @Test fun redactHelper() {
        val j = """{"ok":true,"refresh_token":"$rt","session_token" : "$st","access_token":"a\"b$at","socks_password":"pw123456","x":"keep"}"""
        val out = FoxRedact.json(j)!!
        for (secret in listOf(rt, st, at, "pw123456")) assertFalse(out, out.contains(secret))
        assertTrue(out.contains("\"x\":\"keep\""))
        assertNotNull("still JSON", MiniJson.parse(out))
        assertEquals("a <redacted> b", FoxRedact.text("a $rt b", listOf(rt, null, "")))
        assertNull(FoxRedact.json(null))
    }
}
