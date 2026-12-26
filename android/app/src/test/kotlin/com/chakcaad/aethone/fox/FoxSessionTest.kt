package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

class FoxSessionTest {
    @Test fun perSessionRandomCredentials() {
        val a = FoxSession.create()
        val b = FoxSession.create()
        assertEquals(1824, a.port)
        assertNotEquals(a.username, b.username)
        assertNotEquals(a.password, b.password)
        assertTrue(a.username.length >= 8 && a.password.length >= 16)
    }

    @Test fun configIsLoopbackTcpOnlyAndToStringRedacted() {
        val s = FoxSession.create()
        val m = MiniJson.parse(s.configJson()) as Map<*, *>
        assertEquals("127.0.0.1", m["listen_host"])
        assertEquals(1824L, m["listen_port"])
        assertEquals(setOf("listen_host", "listen_port", "socks_username", "socks_password"), m.keys)
        assertFalse(s.toString().contains(s.password))
        assertFalse(s.toString().contains(s.username))
    }

    /// M4 S3: the session credentials are letters+digits only, so zeptun's
    /// `[handler.socks5]` (SocksAuth.tomlLines) can carry them, and their
    /// entropy is unchanged (64-bit username, 192-bit password).
    @Test fun credentialsAreSocksAuthCompatibleWithoutLosingEntropy() {
        val seen = HashSet<String>()
        repeat(200) {
            for (s in listOf(FoxSession.create(), FoxSession.create(0))) {
                assertTrue(s.username, FoxSession.socksAuthCompatible(s.username))
                assertTrue(FoxSession.socksAuthCompatible(s.password))
                assertTrue(Regex("fox[0-9a-f]{16}").matches(s.username))
                assertTrue(Regex("[0-9a-f]{48}").matches(s.password))
                // core_api bounds: username 8..255, password 16..255 bytes
                assertTrue(s.username.length in 8..255 && s.password.length in 16..255)
                assertTrue("usernames do not repeat", seen.add(s.username))
            }
        }
        assertFalse("the old prefix was not compatible", FoxSession.socksAuthCompatible("fox-0011223344556677"))
        assertFalse(FoxSession.socksAuthCompatible(""))
        assertFalse(FoxSession.socksAuthCompatible("fox\u00e90011"))
        assertFalse(FoxSession.socksAuthCompatible("a".repeat(256)))
    }

    /// Cross-check against the real shield/SocksAuth.tomlLines when it is on
    /// the classpath (Gradle compiles the whole app; the standalone fox
    /// runner does not, and then this test is skipped, not failed).
    @Test fun socksAuthTomlLinesAcceptsFoxCredentials() {
        val cls = try {
            Class.forName("com.chakcaad.aethone.shield.SocksAuth")
        } catch (_: ClassNotFoundException) {
            null
        }
        assumeTrue("shield.SocksAuth not on this classpath", cls != null)
        val credCls = Class.forName("com.chakcaad.aethone.shield.SocksAuth\$Credentials")
        val inst = cls!!.getField("INSTANCE").get(null)
        val toml = cls.getMethod("tomlLines", credCls)
        for (s in listOf(FoxSession.create(), FoxSession.guardian(FoxGuardianConfig(FoxCredential.Refresh("rt_" + "0123456789abcdef".repeat(2)))))) {
            val c = credCls.getConstructor(String::class.java, String::class.java).newInstance(s.username, s.password)
            val out = toml.invoke(inst, c) as String
            assertTrue(out.contains("username = \"${s.username}\""))
        }
    }
}
