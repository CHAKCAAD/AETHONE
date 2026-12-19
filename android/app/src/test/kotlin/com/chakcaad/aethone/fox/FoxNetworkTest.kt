package com.chakcaad.aethone.fox

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.ServerSocket
import java.net.SocketTimeoutException
import java.net.URL
import java.net.UnknownHostException
import java.security.cert.CertificateException
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.SSLHandshakeException

/// P1.3 downloader network behaviour (JVM, real sockets on 127.0.0.1 where
/// possible). Proves error classification, bounded retry of transient
/// failures only, and redirect-chain reporting. Not a device test: Android
/// DNS/UID blocking is covered by FoxNetVerdict (pure) and the device netdiag.
class FoxNetworkTest {
    @get:Rule val tmp = TemporaryFolder()
    private lateinit var server: FoxTestHttpServer
    private val hits = AtomicInteger()
    @Volatile private var failFirst = 0
    @Volatile private var failCode = 503
    private val sleeps = ArrayList<Long>()

    private val loopback = FoxUrlPolicy { u ->
        if (u.protocol != "http" || u.host != "127.0.0.1") throw FoxDownloadException(FoxDownloadException.Kind.POLICY, "host not allowed: ${u.host}")
    }

    @Before fun up() {
        server = FoxTestHttpServer()
        server.createContext("/m.json") { ex ->
            if (hits.incrementAndGet() <= failFirst) { ex.sendResponseHeaders(failCode, -1); ex.close(); return@createContext }
            val b = "{\"ok\":1}".toByteArray()
            ex.sendResponseHeaders(200, b.size.toLong()); ex.responseBody.write(b); ex.close()
        }
        server.createContext("/hop") { ex -> ex.responseHeaders.add("Location", "/m.json"); ex.sendResponseHeaders(302, -1); ex.close() }
        server.createContext("/evil") { ex -> ex.responseHeaders.add("Location", "https://evil.example/x"); ex.sendResponseHeaders(302, -1); ex.close() }
        server.start()
    }

    @After fun down() = server.stop()

    private fun url(p: String) = "http://127.0.0.1:${server.port}$p"
    private fun dl(attempts: Int = 3, policy: FoxUrlPolicy = loopback) =
        FoxCoreDownloader(policy, 1_000, 1_000, maxAttempts = attempts, sleeper = { sleeps += it })

    private fun kindOf(op: () -> Unit): FoxDownloadException =
        try { op(); fail("expected FoxDownloadException"); throw AssertionError() } catch (e: FoxDownloadException) { e }

    @Test fun transient5xxIsRetriedWithBackoffThenSucceeds() {
        failFirst = 2
        val d = dl()
        assertEquals("{\"ok\":1}", String(d.fetchSmall(url("/m.json"), 1024)))
        assertEquals(3, hits.get())
        assertEquals(3, d.lastAttempts)
        assertEquals(listOf(1_000L, 2_000L), sleeps)
    }

    @Test fun retriesAreBounded() {
        failFirst = 100
        val e = kindOf { dl().fetchSmall(url("/m.json"), 1024) }
        assertEquals(FoxDownloadException.Kind.HTTP, e.kind)
        assertEquals(503, e.httpStatus)
        assertTrue(e.message!!.endsWith("(attempt 3/3)"))
        assertEquals(3, hits.get())
    }

    @Test fun permanentHttpErrorIsNotRetried() {
        failFirst = 100; failCode = 404
        val e = kindOf { dl().fetchSmall(url("/m.json"), 1024) }
        assertEquals(404, e.httpStatus)
        assertFalse(e.transient)
        assertEquals(1, hits.get())
        assertTrue(sleeps.isEmpty())
    }

    @Test fun refusedConnectIsClassifiedAndRetried() {
        val port = ServerSocket(0).use { it.localPort } // closed port: RST
        val e = kindOf { dl().fetchSmall("http://127.0.0.1:$port/x", 1024) }
        assertEquals(FoxDownloadException.Kind.CONNECT_REFUSED, e.kind)
        assertEquals(2, sleeps.size)
    }

    @Test fun dnsFailureIsItsOwnKind() {
        val any = FoxUrlPolicy { }
        val e = kindOf { dl(attempts = 1, policy = any).fetchSmall("http://fox-p13-no-such-host.invalid/m.json", 1024) }
        assertEquals(FoxDownloadException.Kind.DNS, e.kind)
        assertTrue(e.message!!, e.message!!.startsWith("DNS fox-p13-no-such-host.invalid"))
    }

    @Test fun connectExceptionMapping() {
        val u = URL("https://github.com/")
        fun k(x: java.io.IOException) = FoxDownloadException.ofConnect(x, u).kind
        assertEquals(FoxDownloadException.Kind.DNS, k(UnknownHostException("Unable to resolve host \"github.com\": No address associated with hostname")))
        assertEquals(FoxDownloadException.Kind.CONNECT_TIMEOUT, k(SocketTimeoutException("failed to connect to github.com/140.82.121.4 (port 443) after 15000ms")))
        assertEquals(FoxDownloadException.Kind.CONNECT_REFUSED, k(ConnectException("failed to connect: isConnected failed: ECONNREFUSED (Connection refused)")))
        assertEquals(FoxDownloadException.Kind.NETWORK, k(ConnectException("failed to connect: ENETUNREACH (Network is unreachable)")))
        assertEquals(FoxDownloadException.Kind.NETWORK, k(NoRouteToHostException("No route to host")))
        assertEquals(FoxDownloadException.Kind.TLS, k(SSLHandshakeException("Chain validation failed")))
        assertEquals(FoxDownloadException.Kind.TLS, k(java.io.IOException("x", CertificateException("bad cert"))))
        assertFalse("TLS is never retried", FoxDownloadException.ofConnect(SSLHandshakeException("x"), u).transient)
        assertTrue(FoxDownloadException.ofConnect(UnknownHostException("x"), u).transient)
    }

    @Test fun redirectChainIsRecorded() {
        val d = dl()
        d.fetchSmall(url("/hop"), 1024)
        assertEquals(listOf("127.0.0.1", "127.0.0.1"), d.lastChain)
    }

    @Test fun redirectToDisallowedHostNamesTheHopAndIsNotRetried() {
        val e = kindOf { dl().fetchSmall(url("/evil"), 1024) }
        assertEquals(FoxDownloadException.Kind.POLICY, e.kind)
        assertTrue(e.message!!, e.message!!.contains("redirect 127.0.0.1 -> evil.example rejected"))
        assertTrue(sleeps.isEmpty())
    }

    /// The live GitHub Release chain (checked 2026-12-19): github.com 302 →
    /// release-assets.githubusercontent.com. Both hops pass the production
    /// policy; anything else (http, other hosts, userinfo) does not.
    @Test fun productionPolicyAcceptsTheRealReleaseChainOnly() {
        val p = FoxUrlPolicy.httpsOnly(FoxUrlPolicy.GITHUB_RELEASE_HOSTS)
        p.check(URL("https://github.com/CHAKCAAD/AETHONE-fox-core/releases/download/v0.1.0-poc.2/fox-manifest.json"))
        p.check(URL("https://release-assets.githubusercontent.com/github-production-release-asset/1500174149/891d7269?sp=r&sv=2018-11-09"))
        p.check(URL("https://objects.githubusercontent.com/github-production-release-asset-2e65be/1"))
        for (bad in listOf("http://github.com/x", "https://evil.githubusercontent.com/x", "https://u:p@github.com/x", "https://github.com.evil.example/x")) {
            try { p.check(URL(bad)); fail("accepted $bad") } catch (e: FoxDownloadException) { assertEquals(FoxDownloadException.Kind.POLICY, e.kind) }
        }
    }

    // ------------------------------------------------------- FoxNetVerdict

    private val healthy = FoxNetFacts(
        hasDefaultNetwork = true, transports = listOf("wifi"), hasInternet = true, validated = true, uidBlocked = false,
        importance = 100, dns = listOf("140.82.121.4"), tcp4 = "ok", https = "ok 1234 bytes",
    )

    @Test fun verdictOkWithoutAnyVpn() {
        assertEquals(FoxNetVerdict.OK, FoxNetVerdict.of(healthy))
        assertTrue(FoxNetVerdict.hints(healthy).isEmpty())
    }

    /// Device A12b: DNS "No address associated with hostname" while the UID
    /// is blocked → the verdict names the block, not DNS.
    @Test fun blockedUidWinsOverDnsLookingError() {
        val f = healthy.copy(uidBlocked = true, importance = 300, dns = emptyList(), dnsError = "UnknownHostException: Unable to resolve host \"github.com\": No address associated with hostname", tcp4 = null, https = null)
        assertEquals(FoxNetVerdict.UID_BLOCKED, FoxNetVerdict.of(f))
        assertTrue(FoxNetVerdict.hints(f).any { it.contains("not foreground") })
        assertEquals(FoxNetVerdict.UID_BLOCKED, FoxNetVerdict.of(healthy.copy(uidBlocked = null, legacyBlocked = true)))
    }

    @Test fun verdictStages() {
        assertEquals(FoxNetVerdict.NO_NETWORK, FoxNetVerdict.of(FoxNetFacts(hasDefaultNetwork = false)))
        assertEquals(FoxNetVerdict.OWN_VPN, FoxNetVerdict.of(healthy.copy(defaultIsVpn = true, defaultIsOwnVpn = true)))
        assertEquals(FoxNetVerdict.DNS, FoxNetVerdict.of(healthy.copy(dns = emptyList(), dnsError = "x")))
        assertEquals(FoxNetVerdict.TCP, FoxNetVerdict.of(healthy.copy(tcp4 = "CONNECT_TIMEOUT: x", tcp6 = null)))
        assertEquals(FoxNetVerdict.OK, FoxNetVerdict.of(healthy.copy(tcp4 = "CONNECT_TIMEOUT: x", tcp6 = "ok")))
        assertEquals(FoxNetVerdict.HTTPS, FoxNetVerdict.of(healthy.copy(https = "TLS: handshake")))
        assertTrue(FoxNetVerdict.hints(healthy.copy(defaultIsVpn = true)).any { it.contains("another app's VPN") })
        assertTrue(FoxNetVerdict.hints(healthy.copy(restrictBackground = 3)).any { it.contains("data saver") })
    }

    // ------------------------------------------- P1.4 network gate (A12b)

    private fun gated(gate: FoxNetGate, attempts: Int = 3) =
        FoxCoreDownloader(loopback, 1_000, 1_000, maxAttempts = attempts, sleeper = { sleeps += it }, netGate = gate)

    /// Background (device A12b facts): blocked UID → UID_BLOCKED before any
    /// request, not retried, not reported as DNS.
    @Test fun backgroundBlockedUidFailsFastAsUidBlocked() {
        val gate = FoxNetGate { FoxNetGate.judge(hasDefaultNetwork = false, uidBlocked = true, importance = 300, standbyBucket = 40) }
        val e = kindOf { gated(gate).fetchSmall(url("/m.json"), 1024) }
        assertEquals(FoxDownloadException.Kind.UID_BLOCKED, e.kind)
        assertFalse(e.transient)
        assertTrue(e.message!!, e.message!!.contains("importance=300") && e.message!!.contains("standby_bucket=40"))
        assertEquals("no request was made", 0, hits.get())
        assertTrue("not retried", sleeps.isEmpty())
    }

    @Test fun noDefaultNetworkIsItsOwnKind() {
        val e = kindOf { gated(FoxNetGate { FoxNetGate.judge(false, false, 100, 10) }).fetchSmall(url("/m.json"), 1024) }
        assertEquals(FoxDownloadException.Kind.NO_NETWORK, e.kind)
        assertEquals(0, hits.get())
    }

    /// Foreground (device A4n facts): the gate lets the request through and
    /// the downloader behaves exactly as before.
    @Test fun foregroundOpenGateDownloadsNormally() {
        val gate = FoxNetGate { FoxNetGate.judge(hasDefaultNetwork = true, uidBlocked = false, importance = 100, standbyBucket = 10) }
        assertEquals("{\"ok\":1}", String(gated(gate).fetchSmall(url("/m.json"), 1024)))
        assertEquals(1, hits.get())
    }

    /// The block appears while the request is in flight: the DNS/connect
    /// failure is re-labelled UID_BLOCKED (cause kept), and not retried.
    @Test fun dnsFailureDuringBlockIsRelabelledUidBlocked() {
        var calls = 0
        val gate = FoxNetGate { if (calls++ == 0) null else FoxNetGate.judge(true, true, 300, 40) }
        val d = FoxCoreDownloader(FoxUrlPolicy { throw FoxDownloadException.ofConnect(UnknownHostException("No address associated with hostname"), it) }, 1_000, 1_000, maxAttempts = 3, sleeper = { sleeps += it }, netGate = gate)
        val e2 = kindOf { d.fetchSmall(url("/m.json"), 1024) }
        assertEquals(FoxDownloadException.Kind.UID_BLOCKED, e2.kind)
        assertTrue(e2.message!!, e2.message!!.contains("request failed as DNS"))
        assertTrue(e2.cause is FoxDownloadException)
        assertTrue("not retried once blocked", sleeps.isEmpty())
    }

    /// An open gate never changes a real DNS / TCP / TLS / HTTP classification.
    @Test fun openGateKeepsDistinctKinds() {
        val open = FoxNetGate { null }
        val dns = FoxCoreDownloader(FoxUrlPolicy { throw FoxDownloadException.ofConnect(UnknownHostException("x"), it) }, 1_000, 1_000, maxAttempts = 1, netGate = open)
        assertEquals(FoxDownloadException.Kind.DNS, kindOf { dns.fetchSmall(url("/m.json"), 1024) }.kind)
        val free = ServerSocket(0).use { it.localPort }
        assertTrue(kindOf { gated(open, 1).fetchSmall("http://127.0.0.1:$free/m.json", 1024) }.kind in setOf(FoxDownloadException.Kind.CONNECT_REFUSED, FoxDownloadException.Kind.NETWORK))
        failFirst = 1; failCode = 404
        val h = kindOf { gated(open, 1).fetchSmall(url("/m.json"), 1024) }
        assertEquals(FoxDownloadException.Kind.HTTP, h.kind)
        assertEquals(404, h.httpStatus)
        val tls = FoxCoreDownloader(FoxUrlPolicy { throw FoxDownloadException.ofConnect(SSLHandshakeException("bad cert"), it) }, 1_000, 1_000, maxAttempts = 3, netGate = open)
        assertEquals(FoxDownloadException.Kind.TLS, kindOf { tls.fetchSmall(url("/m.json"), 1024) }.kind)
    }

    /// Device A12b: NO_DEFAULT_NETWORK together with uid_blocked=true is a block.
    @Test fun blockedUidWinsOverMissingDefaultNetwork() {
        val f = FoxNetFacts(hasDefaultNetwork = false, uidBlocked = true, importance = 300, standbyBucket = 40, dnsError = "UnknownHostException: x")
        assertEquals(FoxNetVerdict.UID_BLOCKED, FoxNetVerdict.of(f))
        assertTrue(FoxNetVerdict.hints(f).any { it.contains("standby bucket 40") })
        assertEquals(FoxNetVerdict.NO_NETWORK, FoxNetVerdict.of(FoxNetFacts(hasDefaultNetwork = false, uidBlocked = false)))
    }
}
