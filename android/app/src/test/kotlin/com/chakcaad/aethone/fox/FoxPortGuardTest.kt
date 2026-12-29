package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.LoopbackSession
import com.chakcaad.aethone.shield.MiniJson
import com.chakcaad.aethone.shield.SocksAuth
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import java.io.InputStream
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/// M4.3 C1 — Family Shield guard of the Fox port (FoxPortGuard) and the
/// busy-port error. JVM only; the real-socket cases use real loopback
/// ServerSockets, and the host-core cases (skipped unless -Dfox.hostlib)
/// drive the real libfoxcore JNI + Go listener.
class FoxPortGuardTest {
    private val clientA = Any()
    private val clientB = Any()

    @Before fun reset() = FoxPortGuard.resetForTest()
    @After fun after() = FoxPortGuard.resetForTest()

    // ---------------------------------------------------------------- lifecycle

    @Test fun fox1824IsTheShieldListenerRow() {
        assertEquals(FoxPorts.FOX_SOCKS, SocksAuth.Listener.FOX.port)
        assertEquals(1824, SocksAuth.Listener.byPort(1824)!!.port)
        assertEquals("fox", SocksAuth.Listener.FOX.tunnel)
    }

    @Test fun nothingArmedBeforeAStart() {
        assertNull(FoxPortGuard.guardFor(FoxPorts.FOX_SOCKS))
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
    }

    @Test fun armedWhileRunningReleasedOnStop() {
        FoxPortGuard.arm(clientA, FoxPorts.FOX_SOCKS)
        assertEquals(FoxPortGuard.GUARD, FoxPortGuard.guardFor(1824))
        assertNull("only the bound port", FoxPortGuard.guardFor(1823))
        FoxPortGuard.release(clientA, FoxPortGuard.Release.STOP)
        assertNull(FoxPortGuard.guardFor(1824))
        val s = FoxPortGuard.snapshot()
        assertEquals(FoxPortGuard.Release.STOP, s.lastRelease)
        assertEquals(1824, s.lastReleasedPort)
        assertEquals("stop", s.toMap()["last_release"])
    }

    @Test fun everyEndOfSessionReleases() {
        for (r in FoxPortGuard.Release.entries.filter { it != FoxPortGuard.Release.REPLACED }) {
            FoxPortGuard.arm(clientA, 1824)
            FoxPortGuard.release(clientA, r)
            assertNull("$r must release", FoxPortGuard.guardFor(1824))
            assertEquals(r, FoxPortGuard.snapshot().lastRelease)
        }
    }

    @Test fun foxDeathReleases() {
        FoxPortGuard.arm(clientA, 1824)
        FoxPortGuard.release(clientA, FoxPortGuard.Release.FOX_DIED)
        assertNull(FoxPortGuard.guardFor(1824))
        assertEquals("fox-died", FoxPortGuard.snapshot().toMap()["last_release"])
    }

    @Test fun releaseIsIdempotentAndOwnerScoped() {
        FoxPortGuard.arm(clientA, 1824)
        FoxPortGuard.arm(clientB, 40001) // e.g. a health-check session of another client
        FoxPortGuard.release(clientB, FoxPortGuard.Release.STOP)
        FoxPortGuard.release(clientB, FoxPortGuard.Release.STOP)
        assertEquals(FoxPortGuard.GUARD, FoxPortGuard.guardFor(1824))
        assertNull(FoxPortGuard.guardFor(40001))
    }

    @Test fun aNewStartOfTheSameClientReplacesItsOldPort() {
        FoxPortGuard.arm(clientA, 41000)
        FoxPortGuard.arm(clientA, 1824)
        assertNull(FoxPortGuard.guardFor(41000))
        assertEquals(listOf(1824), FoxPortGuard.snapshot().armedPorts)
    }

    @Test fun invalidPortNeverArmed() {
        for (p in listOf(0, -1, 65536)) {
            try { FoxPortGuard.arm(clientA, p); throw AssertionError("armed $p") } catch (_: IllegalArgumentException) {}
        }
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
    }

    /// The guard record alone never makes a port "guarded": Family Shield
    /// also needs the foreign no-auth probe to be refused.
    @Test fun statusNeedsArmedGuardAndRefusedProbe() {
        FoxPortGuard.arm(clientA, 1824)
        val g = FoxPortGuard.guardFor(1824)
        assertTrue(LoopbackSession.guarded(true, g, LoopbackSession.Probe.AUTH_REQUIRED))
        assertFalse(LoopbackSession.guarded(true, g, LoopbackSession.Probe.ANSWERED_NO_AUTH))
        assertFalse(LoopbackSession.guarded(true, g, LoopbackSession.Probe.UNAVAILABLE))
        assertFalse(LoopbackSession.guarded(true, g, null))
        FoxPortGuard.release(clientA, FoxPortGuard.Release.STOP)
        assertFalse(LoopbackSession.guarded(true, FoxPortGuard.guardFor(1824), LoopbackSession.Probe.AUTH_REQUIRED))
    }

    /// Kill switch interplay: the guard has no kill-switch input at all — it
    /// follows the listener. With the kill switch holding the TUN after a
    /// :fox crash, the port is released (nothing armed), never left "guarded".
    @Test fun killSwitchDoesNotKeepTheGuard() {
        FoxPortGuard.arm(clientA, 1824)
        FoxPortGuard.release(clientA, FoxPortGuard.Release.FOX_DIED) // kill switch ON or OFF: same call
        assertNull(FoxPortGuard.guardFor(1824))
    }

    // ------------------------------------------------------------- real sockets

    private fun readN(ins: InputStream, n: Int) = ByteArray(n).also { b ->
        var o = 0
        while (o < n) { val r = ins.read(b, o, n - o); check(r >= 0) { "eof" }; o += r }
    }

    /// A loopback SOCKS5 greeting answerer: [method] = 0xFF like the core
    /// (auth required) or 0x00 like an open foreign proxy.
    private fun miniSocks(method: Int): ServerSocket {
        val ss = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        thread(isDaemon = true) {
            while (true) {
                val c = try { ss.accept() } catch (_: Exception) { break }
                thread(isDaemon = true) {
                    c.use { k -> runCatching { readN(k.getInputStream(), 3); k.getOutputStream().write(byteArrayOf(5, method.toByte())); k.getOutputStream().flush(); Thread.sleep(50) } }
                }
            }
        }
        return ss
    }

    /// The same no-auth greeting LoopbackSession.probe sends (in-process
    /// here: no toybox nc on the JVM), classified by the production code.
    private fun greet(port: Int): LoopbackSession.Probe {
        Socket().use { s ->
            s.soTimeout = 3000
            s.connect(InetSocketAddress("127.0.0.1", port), 2000)
            s.getOutputStream().write(byteArrayOf(5, 1, 0))
            val buf = ByteArray(16)
            var n = 0
            while (n < 2) { val r = s.getInputStream().read(buf, n, buf.size - n); if (r < 0) break; n += r }
            return LoopbackSession.classify(n, buf, 0, false)
        }
    }

    /// A closed listener may take a moment to refuse on some kernels/sandboxes.
    private fun reachSettled(port: Int): LoopbackSession.Reach {
        var r = LoopbackSession.reach(port, "127.0.0.1")
        var i = 0
        while (r != LoopbackSession.Reach.CLOSED && i++ < 40) { Thread.sleep(50); r = LoopbackSession.reach(port, "127.0.0.1") }
        return r
    }

    @Test fun realListenerArmedAndRefusingIsGuardedThenClosedAfterStop() {
        val core = miniSocks(0xFF)
        val port = core.localPort
        FoxPortGuard.arm(clientA, port)
        val reach = LoopbackSession.reach(port, "127.0.0.1")
        assertEquals(LoopbackSession.Reach.LISTENING, reach)
        val probe = greet(port)
        assertEquals(LoopbackSession.Probe.AUTH_REQUIRED, probe)
        assertTrue(LoopbackSession.guarded(true, FoxPortGuard.guardFor(port), probe))
        // stop: the core closes its listener and the client releases the guard
        core.close()
        FoxPortGuard.release(clientA, FoxPortGuard.Release.STOP)
        assertEquals(LoopbackSession.Reach.CLOSED, reachSettled(port))
        assertNull(FoxPortGuard.guardFor(port))
    }

    /// After a :fox crash another app takes the port and answers no-auth:
    /// the status must report it exposed (no stale guard).
    @Test fun foreignListenerAfterFoxDeathIsExposed() {
        val foreign = miniSocks(0x00)
        val port = foreign.localPort
        FoxPortGuard.arm(clientA, port)
        FoxPortGuard.release(clientA, FoxPortGuard.Release.FOX_DIED)
        val probe = greet(port)
        assertEquals(LoopbackSession.Probe.ANSWERED_NO_AUTH, probe)
        assertFalse(LoopbackSession.guarded(true, FoxPortGuard.guardFor(port), probe))
        foreign.close()
    }

    // ---------------------------------------------------------------- busy port

    /// Exactly what the core returns for a bind failure (host.go: errInfo(ECONFIG, err)).
    private fun goBindError(port: Int) = "listen tcp4 127.0.0.1:$port: bind: address already in use"

    @Test fun busyPortErrorIsPreciseAndStaysUsageClass() {
        val api2 = """{"ok":false,"state":"stopped","api":2,"error_code":"E_CONFIG","error":"${goBindError(1824)}"}"""
        val transport = "E_CONFIG: ${goBindError(1824)}" // FoxCoreClient.coreError lifts it like this
        val e = FoxPortGuard.busyPortError(1824, transport, api2)!!
        assertTrue(e, e.startsWith("E_CONFIG: port_busy: 127.0.0.1:1824 "))
        assertEquals(FoxFailure.USAGE, FoxFailurePolicy.classify(e, false, null))
        assertFalse(FoxFailurePolicy.classify(e, false, null)!!.countsTowardHold)
        // api-1 PoC: no error_code, message only in the JSON
        val api1 = """{"ok":false,"state":"stopped","error":"${goBindError(1824)}"}"""
        assertNotNull(FoxPortGuard.busyPortError(1824, null, api1))
        // EADDRINUSE spelled as errno
        assertNotNull(FoxPortGuard.busyPortError(1824, "E_CONFIG: bind failed (EADDRINUSE)", null))
        // ephemeral request
        assertTrue(FoxPortGuard.busyPortError(0, transport, null)!!.contains("the requested loopback port"))
    }

    @Test fun otherStartFailuresAreNotRewritten() {
        assertNull(FoxPortGuard.busyPortError(1824, "E_CONFIG: config: listen_host must be 127.0.0.1", null))
        assertNull(FoxPortGuard.busyPortError(1824, "E_IPC: not bound", null))
        assertNull(FoxPortGuard.busyPortError(1824, null, """{"ok":false,"error_code":"E_AUTH","error":"fxa: invalid_grant"}"""))
        assertNull(FoxPortGuard.busyPortError(1824, null, null))
    }

    @Test fun busyErrorNeverQuotesSecrets() {
        val s = FoxSession.create(1824)
        val e = FoxPortGuard.busyPortError(1824, "E_CONFIG: ${goBindError(1824)}", null)!!
        assertFalse(e.contains(s.password))
        assertFalse(e.contains(s.username))
    }

    @Test fun realBusyLoopbackPortIsSeen() {
        val holder = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        try {
            assertFalse(FoxPorts.loopbackFree(holder.localPort))
        } finally {
            holder.close()
        }
        assertTrue(FoxPorts.loopbackFree(holder.localPort))
    }

    // --------------------------------------------- real core (host build; optional)

    private fun nonLoopbackIpv4(): InetAddress? = NetworkInterface.getNetworkInterfaces().toList()
        .filter { it.isUp && !it.isLoopback }
        .flatMap { it.inetAddresses.toList() }
        .firstOrNull { it is Inet4Address && !it.isLoopbackAddress }

    @Test fun hostCore_bindsLoopbackOnlyRequiresAuthAndReportsBusyPort() {
        FoxNative.loadForHostTest(FoxNativeHostSmokeTest.hostLibOrSkip())
        FoxNative.nativeStop()
        // 1) busy port: the exact core error is mapped to port_busy
        val holder = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        val busy = FoxSession.create(holder.localPort)
        val json = FoxNative.nativeStart(busy.configJson())
        val st = MiniJson.parse(json) as Map<*, *>
        assertEquals(false, st["ok"])
        assertFalse("credentials must not be echoed", json.contains(busy.password))
        val mapped = FoxPortGuard.busyPortError(holder.localPort, null, json)
        assertNotNull("core error not recognised as busy: ${FoxRedact.json(json)}", mapped)
        holder.close()

        // 2) free port: 127.0.0.1 only, auth required, closed after stop
        val s = FoxSession.create(0)
        val ok = MiniJson.parse(FoxNative.nativeStart(s.configJson())) as Map<*, *>
        assertEquals(true, ok["ok"])
        val listen = ok["listen"] as String
        assertTrue(listen, listen.startsWith("127.0.0.1:"))
        val port = listen.substringAfterLast(':').toInt()
        assertEquals(FoxIpc.Bound.Port(port), FoxIpc.boundPort(0, FoxNative.nativeStatus().let { st2 ->
            // status of api-1/api-2 cores both carry ok + listen
            """{"ok":true,"listen":"${(MiniJson.parse(st2) as Map<*, *>)["listen"]}"}"""
        }))
        assertEquals(LoopbackSession.Probe.AUTH_REQUIRED, greet(port))
        nonLoopbackIpv4()?.let { ip ->
            val reached = runCatching { Socket().use { k -> k.connect(InetSocketAddress(ip, port), 1000) } }.isSuccess
            assertFalse("core listener reachable on non-loopback $ip", reached)
        }
        FoxNative.nativeStop()
        assertEquals(LoopbackSession.Reach.CLOSED, reachSettled(port))
    }

    @Test fun hostCore_refusesNonLoopbackListenHost() {
        FoxNative.loadForHostTest(FoxNativeHostSmokeTest.hostLibOrSkip())
        FoxNative.nativeStop()
        val s = FoxSession.create(0)
        val cfg = s.configJson().replace("\"listen_host\":\"127.0.0.1\"", "\"listen_host\":\"0.0.0.0\"")
        assumeTrue(cfg.contains("0.0.0.0"))
        val st = MiniJson.parse(FoxNative.nativeStart(cfg)) as Map<*, *>
        assertEquals(false, st["ok"])
        // and the app never even sends it: FoxIpc refuses the config
        assertNotNull(FoxIpc.validate(FoxIpc.MSG_START, 1, 1, true, setOf(FoxIpc.KEY_CONFIG), cfg))
    }
}
