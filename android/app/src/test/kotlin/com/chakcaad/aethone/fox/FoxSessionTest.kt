package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class FoxSessionTest {
    @Test fun perSessionRandomCredentials() {
        val a = FoxSession.create()
        val b = FoxSession.create()
        assertEquals(1823, a.port)
        assertNotEquals(a.username, b.username)
        assertNotEquals(a.password, b.password)
        assertTrue(a.username.length >= 8 && a.password.length >= 16)
    }

    @Test fun configIsLoopbackTcpOnlyAndToStringRedacted() {
        val s = FoxSession.create()
        val m = MiniJson.parse(s.configJson()) as Map<*, *>
        assertEquals("127.0.0.1", m["listen_host"])
        assertEquals(1823L, m["listen_port"])
        assertEquals(setOf("listen_host", "listen_port", "socks_username", "socks_password"), m.keys)
        assertFalse(s.toString().contains(s.password))
        assertFalse(s.toString().contains(s.username))
    }
}
