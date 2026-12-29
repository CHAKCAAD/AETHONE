package com.chakcaad.aethone.fox

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/// Port plan 2 (Fox M4.3, owner decision): Fox SOCKS 1824, HTTP proxy 1823
/// (unchanged), Tor HTTP front 1826 (was 1824). Every scenario binds REAL
/// loopback sockets: the Fox side is a fake core that binds/serves the way
/// libfoxcore's socks5.Listen does and answers in CORE-API-2 shapes; the
/// other listeners (Tor HTTP front, HTTP proxy) are plain accept loops, the
/// way aether binds `--tor-http` / `--http-proxy`.
///
/// Platform scope: Fox (libfoxcore.so in :fox) exists on Android only. The
/// Dart port plan (kReservedLocalPorts incl. 1824, --tor-http withheld on
/// 1824) is shared by Android and Windows; Windows has no Fox listener (see
/// docs/PORT-PLAN.md).
class FoxPortConflictTest {
    @get:Rule val tmp = TemporaryFolder()

    private val open = Collections.synchronizedList(mutableListOf<AutoCloseable>())

    @After fun closeAll() {
        for (c in open.toList()) runCatching { c.close() }
        open.clear()
    }

    // --------------------------------------------------------------- plan

    @Test fun planPortsAreTheOwnersNumbers() {
        assertEquals(1824, FoxPorts.FOX_SOCKS)
        assertEquals(1823, FoxPorts.DART_HTTP_PROXY_DEFAULT)
        assertEquals(1826, FoxPorts.DART_TOR_HTTP_DEFAULT)
        assertEquals(1825, FoxPorts.DART_PSIPHON_HTTP_DEFAULT)
        assertEquals("the legacy Tor default IS Fox's port", FoxPorts.FOX_SOCKS, FoxPorts.DART_TOR_HTTP_LEGACY_DEFAULT)
        val src = dartSettings().readText()
        val legacy = Regex("""const\s+int\s+kLegacyTorHttpPort\s*=\s*(\d+)\s*;""").find(src)
        assertNotNull(legacy)
        assertEquals(FoxPorts.DART_TOR_HTTP_LEGACY_DEFAULT, legacy!!.groupValues[1].toInt())
        // the load path must not contain the old blind rewrite any more
        assertFalse(
            "fromJson must never rewrite a stored 1824 (port plan 2)",
            Regex("""torHttpPort\s*==\s*kLegacyTorHttpPort\)\s*p\.torHttpPort\s*=""").containsMatchIn(src),
        )
        assertTrue(src.contains("resolveStoredTorHttpPort("))
    }

    // ----------------------------------------------------------- alone / pairs

    @Test fun torFrontAlone() {
        val tor = front(FoxPorts.DART_TOR_HTTP_DEFAULT)
        assertTrue(roundTrip(FoxPorts.DART_TOR_HTTP_DEFAULT))
        assertTrue("Fox's port untouched by the Tor front", FoxPorts.loopbackFree(FoxPorts.FOX_SOCKS))
        tor.close()
        assertTrue(FoxPorts.loopbackFree(FoxPorts.DART_TOR_HTTP_DEFAULT))
    }

    @Test fun foxAlone() {
        requireFree(FoxPorts.FOX_SOCKS)
        val core = FakeCore()
        val r = core.start(FoxPorts.FOX_SOCKS)
        assertEquals(FoxIpc.Bound.Port(FoxPorts.FOX_SOCKS), FoxIpc.boundPort(FoxPorts.FOX_SOCKS, r))
        assertTrue(roundTrip(FoxPorts.FOX_SOCKS))
        for (p in listOf(FoxPorts.DART_HTTP_PROXY_DEFAULT, FoxPorts.DART_TOR_HTTP_DEFAULT, FoxPorts.DART_PSIPHON_HTTP_DEFAULT)) {
            assertTrue("$p free while only Fox runs", FoxPorts.loopbackFree(p))
        }
        core.stop()
        assertTrue(FoxPorts.loopbackFree(FoxPorts.FOX_SOCKS))
    }

    @Test fun torFrontPlusFoxBindDisjointPorts() {
        requireFree(FoxPorts.FOX_SOCKS)
        val tor = front(FoxPorts.DART_TOR_HTTP_DEFAULT)
        val core = FakeCore()
        val r = core.start(FoxPorts.FOX_SOCKS)
        assertTrue(r, FoxCoreStatus.parse(r)!!.ok)
        assertTrue(roundTrip(FoxPorts.FOX_SOCKS))
        assertTrue(roundTrip(FoxPorts.DART_TOR_HTTP_DEFAULT))
        // either one stops without disturbing the other
        tor.close()
        assertTrue(roundTrip(FoxPorts.FOX_SOCKS))
        val tor2 = front(FoxPorts.DART_TOR_HTTP_DEFAULT)
        core.stop()
        assertTrue(roundTrip(FoxPorts.DART_TOR_HTTP_DEFAULT))
        tor2.close()
    }

    @Test fun httpProxyPlusFox() {
        requireFree(FoxPorts.FOX_SOCKS)
        val proxy = front(FoxPorts.DART_HTTP_PROXY_DEFAULT)
        val core = FakeCore()
        assertTrue(FoxCoreStatus.parse(core.start(FoxPorts.FOX_SOCKS))!!.ok)
        assertTrue(roundTrip(FoxPorts.DART_HTTP_PROXY_DEFAULT))
        assertTrue(roundTrip(FoxPorts.FOX_SOCKS))
        core.stop(); proxy.close()
        assertTrue(FoxPorts.loopbackFree(FoxPorts.FOX_SOCKS))
        assertTrue(FoxPorts.loopbackFree(FoxPorts.DART_HTTP_PROXY_DEFAULT))
    }

    /// All four app-proposed defaults at once (HTTP proxy 1823, Fox 1824,
    /// Psiphon front 1825, Tor front 1826): no pair collides.
    @Test fun everyDefaultAtOnce() {
        requireFree(FoxPorts.FOX_SOCKS)
        val fronts = listOf(FoxPorts.DART_HTTP_PROXY_DEFAULT, FoxPorts.DART_PSIPHON_HTTP_DEFAULT, FoxPorts.DART_TOR_HTTP_DEFAULT).map { front(it) }
        val core = FakeCore()
        assertTrue(FoxCoreStatus.parse(core.start(FoxPorts.FOX_SOCKS))!!.ok)
        for (p in listOf(1823, 1824, 1825, 1826)) assertTrue("$p", roundTrip(p))
        core.stop(); fronts.forEach { it.close() }
    }

    // ---------------------------------------------- Tor + Fox with 1824 stored

    /// The Dart adapter withholds `--tor-http` on 1824, so this can only
    /// happen with an OLDER build's settings applied by something that does
    /// not know the plan. Defined outcome, whichever binds first:
    ///  - legacy Tor front first: Fox START = E_CONFIG (usage class, no
    ///    crash-loop hold, no session, nothing dials it); the front survives;
    ///  - Fox first: the front's bind fails (the core's own bind error);
    ///    Fox keeps serving.
    /// Never both on 1824.
    @Test fun torFrontOnLegacy1824AndFoxNeverBothBind() {
        requireFree(FoxPorts.FOX_SOCKS)
        // (a) legacy Tor front holds 1824 first
        val legacyFront = front(FoxPorts.DART_TOR_HTTP_LEGACY_DEFAULT)
        val core = FakeCore()
        val link = loadedLink()
        val health = FoxCoreHealth(File(tmp.root, "fox/health.json"), FoxCoreHealth.buildKey(1, "0.2.0"))
        val o = link.begin(FoxIpc.MSG_START)!!
        val reply = core.start(FoxPorts.FOX_SOCKS)
        link.complete(o, false, reply)
        val st = FoxCoreStatus.parse(reply)!!
        assertFalse(st.ok)
        assertEquals(FoxFailurePolicy.E_CONFIG, st.errorCode)
        val cls = FoxFailurePolicy.classifyReply(null, reply, false, null)
        assertEquals(FoxFailure.USAGE, cls)
        assertFalse(cls!!.countsTowardHold)
        health.report(cls)
        assertFalse(health.held())
        assertTrue(FoxIpc.boundPort(FoxPorts.FOX_SOCKS, reply) is FoxIpc.Bound.Invalid)
        assertFalse(link.isConnected())
        assertFalse(core.listening)
        assertTrue("the legacy front is not disturbed", roundTrip(FoxPorts.DART_TOR_HTTP_LEGACY_DEFAULT))
        legacyFront.close()
        // ... and once the front moved off (the user's one-tap fix), Fox starts
        val front1826 = front(FoxPorts.DART_TOR_HTTP_DEFAULT)
        val o2 = link.begin(FoxIpc.MSG_START)!!
        val ok = core.start(FoxPorts.FOX_SOCKS)
        link.complete(o2, true, ok)
        assertEquals(FoxIpc.Bound.Port(FoxPorts.FOX_SOCKS), FoxIpc.boundPort(FoxPorts.FOX_SOCKS, ok))
        assertTrue(roundTrip(FoxPorts.FOX_SOCKS)); assertTrue(roundTrip(FoxPorts.DART_TOR_HTTP_DEFAULT))
        // (b) Fox holds 1824 first: a legacy front can not take it
        val err = runCatching { ServerSocket().apply { bind(InetSocketAddress(LOOPBACK, FoxPorts.DART_TOR_HTTP_LEGACY_DEFAULT)) } }
        err.getOrNull()?.close()
        assertTrue("the legacy front's bind is refused", err.exceptionOrNull() is IOException)
        assertTrue("Fox keeps serving", roundTrip(FoxPorts.FOX_SOCKS))
        core.stop(); front1826.close()
    }

    @Test fun portPreOccupiedByAForeignProcessIsAUsageRefusal() {
        requireFree(FoxPorts.FOX_SOCKS)
        val foreign = front(FoxPorts.FOX_SOCKS)
        val core = FakeCore()
        repeat(FoxFailurePolicy.LOAD_FAILURES_BEFORE_HOLD + 2) {
            val st = FoxCoreStatus.parse(core.start(FoxPorts.FOX_SOCKS))!!
            assertEquals(FoxFailurePolicy.E_CONFIG, st.errorCode)
            assertEquals(FoxFailure.USAGE, st.failure())
        }
        assertFalse(core.listening)
        foreign.close()
        assertTrue(FoxCoreStatus.parse(core.start(FoxPorts.FOX_SOCKS))!!.ok)
        core.stop()
    }

    // ------------------------------------------------------- start / stop

    @Test fun repeatedStartStopOfFoxAndTorFrontInterleaved() {
        requireFree(FoxPorts.FOX_SOCKS)
        val core = FakeCore()
        val link = loadedLink()
        repeat(20) { i ->
            val tor = if (i % 2 == 0) front(FoxPorts.DART_TOR_HTTP_DEFAULT) else null
            val o = link.begin(FoxIpc.MSG_START)!!
            val r = core.start(FoxPorts.FOX_SOCKS)
            link.complete(o, true, r)
            assertEquals("cycle $i", FoxIpc.Bound.Port(FoxPorts.FOX_SOCKS), FoxIpc.boundPort(FoxPorts.FOX_SOCKS, r))
            assertTrue("cycle $i", roundTrip(FoxPorts.FOX_SOCKS))
            val so = link.begin(FoxIpc.MSG_STOP)!!
            link.complete(so, true, core.stop())
            assertEquals(FoxLink.State.LOADED, link.state)
            assertTrue("cycle $i: 1824 released", FoxPorts.loopbackFree(FoxPorts.FOX_SOCKS))
            tor?.close()
            assertTrue("cycle $i: 1826 released", FoxPorts.loopbackFree(FoxPorts.DART_TOR_HTTP_DEFAULT))
        }
    }

    @Test fun stopDuringAnActiveConnection() {
        requireFree(FoxPorts.FOX_SOCKS)
        val core = FakeCore()
        assertTrue(FoxCoreStatus.parse(core.start(FoxPorts.FOX_SOCKS))!!.ok)
        val client = Socket()
        open += client
        client.connect(InetSocketAddress(LOOPBACK, FoxPorts.FOX_SOCKS), 2000)
        client.soTimeout = 3000
        client.getOutputStream().write(byteArrayOf(5, 1, 2)) // SOCKS5 greeting, user/pass
        client.getOutputStream().flush()
        assertTrue("the core accepted the client", core.awaitAccepted(3000))
        val reply = ByteArray(2)
        readFully(client.getInputStream(), reply)
        assertEquals(5, reply[0].toInt()); assertEquals(2, reply[1].toInt())
        // STOP while the connection is open
        core.stop()
        assertEquals("open connection ended by STOP", -1, readOrEof(client.getInputStream()))
        assertTrue("1824 released at once despite the live connection", FoxPorts.loopbackFree(FoxPorts.FOX_SOCKS))
        assertTrue("restart binds again", FoxCoreStatus.parse(core.start(FoxPorts.FOX_SOCKS))!!.ok)
        assertTrue(roundTrip(FoxPorts.FOX_SOCKS))
        core.stop()
    }

    // ---------------------------------------------------------- crash / restart

    /// :fox dies (binderDied) with the listener and a client connection up:
    /// the kernel frees the port with the process; the app sees DEAD and
    /// restarts; the new core binds 1824 again on the first try.
    @Test fun crashAndRestart() {
        requireFree(FoxPorts.FOX_SOCKS)
        val link = loadedLink()
        val first = FakeCore()
        val o = link.begin(FoxIpc.MSG_START)!!
        link.complete(o, true, first.start(FoxPorts.FOX_SOCKS))
        val client = Socket().also { open += it }
        client.connect(InetSocketAddress(LOOPBACK, FoxPorts.FOX_SOCKS), 2000)
        assertTrue(first.awaitAccepted(3000))
        // crash: no STOP; every socket of the process is gone
        first.crash()
        assertNull(link.onDisconnected())
        assertEquals(FoxLink.State.DEAD, link.state)
        assertTrue(link.needsRestart())
        assertTrue("the dead process holds nothing", FoxPorts.loopbackFree(FoxPorts.FOX_SOCKS))
        // restart
        assertTrue(link.onBindRequested()); link.onConnected(99)
        val lo = link.begin(FoxIpc.MSG_LOAD)!!; link.complete(lo, true, """{"ok":true,"api":2}""")
        val second = FakeCore()
        val so = link.begin(FoxIpc.MSG_START)!!
        val r = second.start(FoxPorts.FOX_SOCKS)
        link.complete(so, true, r)
        assertEquals(FoxIpc.Bound.Port(FoxPorts.FOX_SOCKS), FoxIpc.boundPort(FoxPorts.FOX_SOCKS, r))
        assertTrue(roundTrip(FoxPorts.FOX_SOCKS))
        second.stop()
    }

    // ------------------------------------------------------------------ helpers

    private fun requireFree(port: Int) = assumeTrue("127.0.0.1:$port busy on this machine", FoxPorts.loopbackFree(port))

    /// A plain loopback listener (Tor / Psiphon HTTP front, HTTP proxy, or a
    /// foreign process) that answers one byte per connection.
    private fun front(port: Int): Loop {
        requireFree(port)
        val l = Loop.bind(port) { c ->
            c.getOutputStream().write(0x2a); c.getOutputStream().flush()
            c.getInputStream().read() // until the client closes
        }
        assertNotNull("bind $port", l)
        open += l!!
        return l
    }

    /// Connects and reads the listener's first byte: a front answers 0x2a,
    /// the fake Fox core answers a SOCKS5 method reply to a greeting.
    private fun roundTrip(port: Int): Boolean = try {
        Socket().use { c ->
            c.connect(InetSocketAddress(LOOPBACK, port), 2000)
            c.soTimeout = 3000
            c.getOutputStream().write(byteArrayOf(5, 1, 2)); c.getOutputStream().flush()
            c.getInputStream().read() >= 0
        }
    } catch (_: IOException) {
        false
    }

    private fun readFully(i: InputStream, b: ByteArray) {
        var n = 0
        while (n < b.size) {
            val r = i.read(b, n, b.size - n)
            if (r < 0) throw IOException("eof after $n")
            n += r
        }
    }

    private fun readOrEof(i: InputStream): Int = try { i.read() } catch (_: SocketException) { -1 }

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

    /// A loopback accept loop whose [close] is synchronous the way Go's
    /// net.Listener.Close + the core's session drain are: the listener and
    /// every accepted connection are closed and the accept thread has EXITED
    /// before it returns (the JDK defers the real fd close while a thread is
    /// still blocked in accept, so joining it is what makes "released"
    /// deterministic).
    private class Loop private constructor(private val ln: ServerSocket, private val serve: (Socket) -> Unit) : AutoCloseable {
        private val conns = Collections.synchronizedList(mutableListOf<Socket>())
        private val workers = Collections.synchronizedList(mutableListOf<Thread>())
        val accepted = CountDownLatch(1)
        val isOpen: Boolean get() = !ln.isClosed
        private val acceptor = Thread {
            while (!ln.isClosed) {
                val c = try { ln.accept() } catch (_: IOException) { break }
                conns += c
                accepted.countDown()
                val w = Thread { runCatching { serve(c) }; runCatching { c.close() } }
                w.isDaemon = true
                workers += w
                w.start()
            }
        }.apply { isDaemon = true }

        override fun close() {
            runCatching { ln.close() }
            acceptor.join(5000)
            synchronized(conns) { conns.forEach { runCatching { it.close() } }; conns.clear() }
            synchronized(workers) { workers.forEach { it.join(5000) } }
        }

        companion object {
            /// null when [port] is busy (bind failed).
            fun bind(port: Int, serve: (Socket) -> Unit): Loop? {
                val s = ServerSocket()
                return try {
                    s.bind(InetSocketAddress(LOOPBACK, port))
                    Loop(s, serve).also { it.acceptor.start() }
                } catch (_: IOException) {
                    s.close()
                    null
                }
            }
        }
    }

    /// The listener half of libfoxcore (socks5.Listen + accept loop) in
    /// CORE-API-2 reply shapes; STOP closes the listener AND every accepted
    /// connection (the core's Stop drains its sessions).
    private inner class FakeCore {
        @Volatile private var loop: Loop? = null
        val listening: Boolean get() = loop?.isOpen == true

        fun start(port: Int): String {
            if (listening) return """{"ok":false,"state":"running","error":"already running","error_code":"E_STATE"}"""
            val l = Loop.bind(port) { c ->
                val g = ByteArray(3)
                readFully(c.getInputStream(), g)
                c.getOutputStream().write(byteArrayOf(5, 2)); c.getOutputStream().flush()
                c.getInputStream().read() // park until STOP / client close
            } ?: return """{"ok":false,"state":"stopped","error":"listen tcp4 127.0.0.1:$port: bind: address already in use","error_code":"E_CONFIG"}"""
            loop = l
            open += l
            return """{"ok":true,"state":"running","api":2,"mode":"direct","listen":"127.0.0.1:$port"}"""
        }

        fun awaitAccepted(ms: Long): Boolean = loop?.accepted?.await(ms, TimeUnit.MILLISECONDS) == true

        fun stop(): String {
            loop?.close(); loop = null
            return """{"ok":true,"state":"stopped","api":2}"""
        }

        /// Process death: the kernel closes every fd; no reply is ever sent.
        fun crash() { stop() }
    }

    companion object {
        private val LOOPBACK: InetAddress = InetAddress.getByName("127.0.0.1")
    }
}
