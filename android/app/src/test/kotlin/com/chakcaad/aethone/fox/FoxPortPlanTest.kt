package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.SocksAuth
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket

/// Fox cycle 2: the Fox SOCKS port is 1824 (owner decision), one constant
/// ([FoxPorts.FOX_SOCKS]) referenced everywhere, never the user HTTP proxy
/// default 1823, reserved on the Dart side, disjoint from every other engine
/// listener; a busy port at START is a clean usage refusal (no hold); start /
/// stop cycles release the port. The "core" here is a JVM fake that binds a
/// REAL loopback ServerSocket the way libfoxcore's socks5.Listen does and
/// answers in the CORE-API-2 reply shape (bind failure = E_CONFIG, §6).
class FoxPortPlanTest {
    @get:Rule val tmp = TemporaryFolder()

    // ---------------------------------------------------------------- constant

    @Test fun foxPortIs1824AndSingleSourced() {
        assertEquals(1824, FoxPorts.FOX_SOCKS)
        assertEquals(FoxPorts.FOX_SOCKS, FoxSession.FOX_SOCKS_PORT)
        assertEquals(FoxPorts.FOX_SOCKS, FoxSession.create().port)
        assertEquals(FoxPorts.FOX_SOCKS, SocksAuth.Listener.FOX.port)
        assertNotEquals(1823, FoxPorts.FOX_SOCKS)
        assertNotEquals(FoxPorts.DART_HTTP_PROXY_DEFAULT, FoxPorts.FOX_SOCKS)
        assertEquals("HTTP proxy default must stay 1823", 1823, FoxPorts.DART_HTTP_PROXY_DEFAULT)
        assertFalse(FoxPorts.FOX_SOCKS in FoxPorts.USER_CONFIGURABLE_DEFAULTS)
        assertTrue(FoxPorts.FOX_SOCKS in FoxPorts.RESERVED_LOCAL)
    }

    /// The Dart constants mirror the Kotlin plan (Dart can not import Kotlin,
    /// so the Dart source itself is read and pinned).
    @Test fun dartSourceMatchesThePlan() {
        val src = dartSettings().readText()
        fun constInt(name: String): Int {
            val m = Regex("""const\s+int\s+$name\s*=\s*(\d+)\s*;""").find(src)
            assertNotNull("const int $name not found in core_pro_settings.dart", m)
            return m!!.groupValues[1].toInt()
        }
        assertEquals(FoxPorts.FOX_SOCKS, constInt("kFoxSocksPort"))
        assertEquals(FoxPorts.DART_HTTP_PROXY_DEFAULT, constInt("kDefaultHttpProxyPort"))
        assertEquals(FoxPorts.DART_TOR_HTTP_DEFAULT, constInt("kDefaultTorHttpPort"))
        assertEquals(FoxPorts.DART_PSIPHON_HTTP_DEFAULT, constInt("kDefaultPsiphonHttpPort"))
        val reserved = Regex("""kReservedLocalPorts\s*=\s*<int>\{([^}]*)\}""").find(src)
        assertNotNull("kReservedLocalPorts literal not found", reserved)
        val items = reserved!!.groupValues[1].split(',').map { it.trim() }.filter { it.isNotEmpty() }
        val values = items.map { if (it == "kFoxSocksPort") constInt("kFoxSocksPort") else it.toInt() }.toSet()
        assertEquals(FoxPorts.RESERVED_LOCAL, values)
        for (d in FoxPorts.USER_CONFIGURABLE_DEFAULTS) assertFalse("default $d is reserved", d in values)
    }

    /// Disjoint listener sets: fixed engine SOCKS 1819–1822, HTTP proxy
    /// default 1823, Fox 1824 (+ the Psiphon/Tor HTTP front defaults).
    @Test fun listenerSetsAreDisjoint() {
        val engines = SocksAuth.Listener.entries.filter { it != SocksAuth.Listener.FOX }.map { it.port }.toSet()
        assertEquals(setOf(1819, 1820, 1821, 1822), engines)
        assertEquals(FoxPorts.ENGINE_SOCKS, engines)
        val fox = setOf(SocksAuth.Listener.FOX.port)
        val proxy = setOf(FoxPorts.DART_HTTP_PROXY_DEFAULT)
        val groups = listOf(engines, proxy, fox, setOf(FoxPorts.DART_PSIPHON_HTTP_DEFAULT), setOf(FoxPorts.DART_TOR_HTTP_DEFAULT))
        for (i in groups.indices) for (j in i + 1 until groups.size) {
            assertTrue("${groups[i]} ∩ ${groups[j]}", groups[i].intersect(groups[j]).isEmpty())
        }
        assertEquals(SocksAuth.Listener.entries.size, SocksAuth.Listener.entries.map { it.port }.toSet().size)
        assertEquals(SocksAuth.Listener.FOX, SocksAuth.Listener.byPort(1824))
        assertNull("1823 is not a SOCKS engine slot", SocksAuth.Listener.byPort(1823))
        assertEquals("fox", SocksAuth.Listener.FOX.tunnel)
        assertFalse("status trusts runtime evidence only", SocksAuth.Listener.FOX.authCapable)
    }

    // ------------------------------------------------------- busy port at START

    @Test fun busyPortAtStartIsACleanUsageRefusalWithoutHold() {
        val port = FoxPorts.FOX_SOCKS
        // Occupy 1824 ourselves; if another process already holds it, it is busy anyway.
        val blocker = runCatching { ServerSocket().apply { bind(InetSocketAddress(LOOPBACK, port)) } }.getOrNull()
        try {
            assertFalse(FoxPorts.loopbackFree(port))
            val core = FakeCore()
            val link = loadedLink()
            val health = FoxCoreHealth(File(tmp.root, "fox/health.json"), FoxCoreHealth.buildKey(1, "0.2.0"))
            repeat(FoxFailurePolicy.LOAD_FAILURES_BEFORE_HOLD + 3) {
                val o = link.begin(FoxIpc.MSG_START)!!
                val reply = core.start(port)
                link.complete(o, false, reply)
                val st = FoxCoreStatus.parse(reply)!!
                assertFalse(st.ok)
                assertEquals(FoxFailurePolicy.E_CONFIG, st.errorCode)
                assertEquals(FoxFailure.USAGE, st.failure())
                // the client lifts it to "E_CONFIG: …" (FoxCoreClient.coreError)
                val lifted = "${st.errorCode}: ${st.error}"
                assertEquals(FoxFailure.USAGE, FoxFailurePolicy.classify(lifted, false, null))
                val cls = FoxFailurePolicy.classifyReply(null, reply, false, null)
                assertEquals(FoxFailure.USAGE, cls)
                assertFalse(cls!!.countsTowardHold)
                health.report(cls)
                // no session: the port contract rejects the reply, nothing dials it
                assertTrue(FoxIpc.boundPort(port, reply) is FoxIpc.Bound.Invalid)
                assertFalse(link.isConnected())
                assertEquals(FoxLink.State.LOADED, link.state)
                assertFalse("the refused start holds no listener", core.listening)
            }
            assertFalse("a busy port never holds Fox off", health.held())
            assertFalse(File(tmp.root, "fox/health.json").exists())
            // api-1 PoC core shape (no error_code): unclassified, so no hold either
            assertNull(FoxFailurePolicy.classifyReply(null, """{"ok":false,"state":"stopped","error":"listen: address already in use"}""", false, null))
            // contrast: E_START is the app's port-contract check, not a busy port
            assertEquals(FoxFailure.LOAD_FAILED, FoxFailurePolicy.classify("E_START: core bound 41853, requested $port", false, null))
        } finally {
            blocker?.close()
        }
        if (blocker != null) assertTrue("the refused start leaked no socket", FoxPorts.loopbackFree(port))
    }

    // ------------------------------------------------------ start/stop cycles

    @Test fun startStopStartCyclesReleaseThePort() {
        // The real 1824 when it is free on this machine; otherwise a free
        // ephemeral port (same code path, the number is only a parameter).
        val port = if (FoxPorts.loopbackFree(FoxPorts.FOX_SOCKS)) FoxPorts.FOX_SOCKS else ServerSocket(0, 1, LOOPBACK).use { it.localPort }
        val core = FakeCore()
        val link = loadedLink()
        repeat(5) { i ->
            val s = FoxSession.create(port)
            val o = link.begin(FoxIpc.MSG_START)!!
            val r = core.start(port)
            link.complete(o, true, r)
            val b = FoxIpc.boundPort(s.port, r)
            assertEquals("cycle $i", FoxIpc.Bound.Port(port), b)
            assertEquals(port, s.bound(port).endpointPort())
            assertFalse("cycle $i: port held while running", FoxPorts.loopbackFree(port))
            val st = link.begin(FoxIpc.MSG_STATUS)!!
            link.complete(st, true, core.status())
            assertEquals(FoxLink.State.RUNNING, link.state)
            // a second START while running is refused by the core, not double-bound
            assertEquals(FoxFailurePolicy.E_STATE, FoxCoreStatus.parse(core.start(port))!!.errorCode)
            val so = link.begin(FoxIpc.MSG_STOP)!!
            link.complete(so, true, core.stop())
            assertEquals(FoxLink.State.LOADED, link.state)
            assertTrue("cycle $i: port released after stop", FoxPorts.loopbackFree(port))
        }
    }

    // ----------------------------------------------------------------- helpers

    private fun loadedLink(): FoxLink {
        val l = FoxLink()
        assertTrue(l.onBindRequested()); l.onConnected(7)
        val o = l.begin(FoxIpc.MSG_LOAD)!!
        l.complete(o, true, """{"ok":true,"api":2}""")
        assertEquals(FoxLink.State.LOADED, l.state)
        return l
    }

    private fun dartSettings(): File {
        var d: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (d != null) {
            File(d, "lib/connection/core_pro_settings.dart").takeIf { it.isFile }?.let { return it }
            d = d.parentFile
        }
        throw AssertionError("lib/connection/core_pro_settings.dart not found above ${System.getProperty("user.dir")}")
    }

    /// The listener half of libfoxcore in CORE-API-2 reply shapes.
    private class FakeCore {
        private var ln: ServerSocket? = null
        val listening: Boolean get() = ln?.isClosed == false

        fun start(port: Int): String {
            if (listening) return """{"ok":false,"state":"running","error":"already running","error_code":"E_STATE"}"""
            return try {
                val s = ServerSocket()
                try {
                    s.bind(InetSocketAddress(LOOPBACK, port))
                } catch (e: IOException) {
                    s.close()
                    throw e
                }
                ln = s
                """{"ok":true,"state":"running","api":2,"mode":"direct","listen":"127.0.0.1:${s.localPort}"}"""
            } catch (_: IOException) {
                """{"ok":false,"state":"stopped","error":"listen tcp4 127.0.0.1:$port: bind: address already in use","error_code":"E_CONFIG"}"""
            }
        }

        fun status(): String =
            if (listening) """{"ok":true,"state":"running","api":2,"listen":"127.0.0.1:${ln!!.localPort}"}""" else """{"ok":true,"state":"stopped","api":2}"""

        fun stop(): String {
            ln?.close(); ln = null
            return """{"ok":true,"state":"stopped","api":2}"""
        }
    }

    companion object {
        private val LOOPBACK: InetAddress = InetAddress.getByName("127.0.0.1")
    }
}
