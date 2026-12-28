package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class FoxIpcTest {
    private val me = 10123
    private val cfg = FoxSession.create(0).configJson()

    private fun v(what: Int = FoxIpc.MSG_PING, uid: Int = me, reply: Boolean = true, keys: Set<String> = emptySet(), config: String? = null) =
        FoxIpc.validate(what, uid, me, reply, keys, config)

    @Test fun ownUidAccepted() {
        assertNull(v())
        assertNull(v(FoxIpc.MSG_START, keys = setOf(FoxIpc.KEY_CONFIG), config = cfg))
    }

    @Test fun otherOrUnknownUidRefused() {
        assertEquals("caller uid refused", v(uid = 1000))
        assertEquals("caller uid refused", v(uid = 0))
        assertEquals("caller uid refused", v(uid = -1))
    }

    @Test fun malformedRequestsRefused() {
        assertNotNull(v(reply = false))
        assertNotNull(v(what = 0)); assertNotNull(v(what = 10)); assertNotNull("ack needs its request", v(what = FoxIpc.MSG_ACK_CREDENTIAL)); assertNotNull(v(what = -5))
        assertNotNull("refresh needs its request", v(what = FoxIpc.MSG_REFRESH))
        assertNotNull("no path/extra data accepted", v(FoxIpc.MSG_LOAD, keys = setOf("path")))
        assertNotNull(v(FoxIpc.MSG_START, keys = setOf(FoxIpc.KEY_CONFIG, "path"), config = cfg))
        assertNotNull(v(FoxIpc.MSG_START, keys = setOf(FoxIpc.KEY_CONFIG), config = null))
    }

    @Test fun startConfigValidated() {
        fun s(c: String) = v(FoxIpc.MSG_START, keys = setOf(FoxIpc.KEY_CONFIG), config = c)
        assertNotNull(s("[]"))
        assertNotNull(s("{"))
        assertNotNull(s("""{"listen_host":"0.0.0.0","listen_port":1824,"socks_username":"u","socks_password":"p"}"""))
        assertNotNull(s("""{"listen_host":"127.0.0.1","listen_port":70000,"socks_username":"u","socks_password":"p"}"""))
        assertNotNull(s("""{"listen_host":"127.0.0.1","listen_port":1824,"socks_username":"","socks_password":"p"}"""))
        assertNotNull(s("""{"listen_host":"127.0.0.1","listen_port":1824,"socks_username":"u","socks_password":"p","udp":true}"""))
        assertNotNull(s("{\"listen_host\":\"127.0.0.1\",\"pad\":\"" + "x".repeat(FoxIpc.MAX_CONFIG_CHARS) + "\"}"))
        assertNull(s("""{"listen_host":"127.0.0.1","listen_port":1824,"socks_username":"u","socks_password":"p"}"""))
    }
}
