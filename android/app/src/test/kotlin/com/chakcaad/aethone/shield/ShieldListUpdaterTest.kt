package com.chakcaad.aethone.shield

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.zip.GZIPOutputStream

/// Family Shield phase 2 — the category-list updater (cache load, failure
/// keeps the previous version, DB assignment, rollback, budget) and its
/// SOCKS5 / HTTP client.
class ShieldListUpdaterTest {
    private lateinit var dir: File
    private var now = 1_000_000L

    // small-minEntries registry sources (hagezi-social ≥100, stevenblack-social ≥10, ut1-weapons ≥1)
    private val plan = listOf(
        ShieldListUpdater.Planned("hagezi-social", 200),
        ShieldListUpdater.Planned("stevenblack-social", 50),
        ShieldListUpdater.Planned("ut1-weapons", 5),
    )

    @Before fun setUp() {
        dir = java.nio.file.Files.createTempDirectory("shield-lists").toFile()
    }

    @After fun tearDown() {
        dir.deleteRecursively()
    }

    private fun social(n: Int, prefix: String = "s") = (0 until n).joinToString("\n", prefix = "# HaGeZi social\n") { "$prefix$it.social.example" } + "\n"
    private fun hosts(vararg names: String) = "# hosts\n127.0.0.1 localhost\n" + names.joinToString("\n") { "0.0.0.0 $it" } + "\n"

    /// A fake network: id → body (null = failure), records validators.
    private class FakeNet(val bodies: MutableMap<String, String?>) : ShieldListUpdater.Fetcher {
        val asked = HashMap<String, ShieldListUpdater.Validators?>()
        var notModified = setOf<String>()
        override fun fetch(source: ContentSources.Source, validators: ShieldListUpdater.Validators?): ShieldListUpdater.Fetched {
            asked[source.id] = validators
            if (source.id in notModified) return ShieldListUpdater.Fetched.NotModified
            val b = bodies[source.id] ?: return ShieldListUpdater.Fetched.Failed("http-503")
            return ShieldListUpdater.Fetched.Body(ByteArrayInputStream(b.toByteArray()), "\"etag-${source.id}\"", "Wed, 09 Dec 2026 08:00:00 GMT")
        }
    }

    /// Stands in for FamilyShield: the live database + an optional refusal.
    private class Live : ShieldListUpdater.Installer {
        var db = ShieldCompiler.CategoryDatabase()
        var refuseNext: String? = null
        var installs = 0
        override fun install(db: ShieldCompiler.CategoryDatabase): String? {
            installs++
            refuseNext?.let { refuseNext = null; this.db = db; return it }
            this.db = db
            return null
        }
    }

    private fun updater(net: ShieldListUpdater.Fetcher, budget: Int = 1_000_000, logs: MutableList<String>? = null) =
        ShieldListUpdater(dir, net, budget, plan, clock = { now }, log = { logs?.add(it) })

    private fun sizes() = dir.listFiles()!!.filter { it.name.endsWith(".list.gz") }.associate { it.name to it.readBytes().contentHashCode() }

    @Test fun firstUpdateCachesListsAndInstallsAUsableDatabase() {
        val net = FakeNet(mutableMapOf(
            "hagezi-social" to social(150),
            "stevenblack-social" to hosts(*(0 until 20).map { "h$it.example" }.toTypedArray(), "www.s1.social.example"),
            "ut1-weapons" to "guns.example\n",
        ))
        val live = Live()
        val logs = ArrayList<String>()
        val r = updater(net, logs = logs).update(live)
        assertNull(r.error)
        assertTrue(r.changed)
        // root list → domains, hosts list → exact; the exact name under a root of the same category is deduped
        assertEquals(151, live.db.domains.size)
        assertEquals(ShieldCategory.SOCIAL.mask, live.db.domains["s1.social.example"])
        assertEquals(ShieldCategory.WEAPONS.mask, live.db.domains["guns.example"])
        assertEquals(20, live.db.exactDomains.size)
        assertFalse(live.db.exactDomains.containsKey("www.s1.social.example"))
        assertEquals(r.version, live.db.version)
        // the regression: a child profile now compiles WITH list domains (was domains=0)
        val child = AgePresets.build("c", "child", AgePreset.CHILD, 0)
        val compiled = ShieldCompiler.compile(child, emptyList(), live.db, 5)
        assertEquals(171, compiled.domains)
        val reader = ShieldSnapshot.Reader.parse(compiled.bytes)
        assertTrue(reader.checkName("cdn.s7.social.example").block)
        assertTrue(reader.checkName("h3.example").block)
        assertFalse(reader.checkName("sub.h3.example").block) // hosts = exact
        // caches, manifest + attribution on disk; counts logged per source
        assertTrue(File(dir, "hagezi-social.list.gz").isFile)
        val m = updater(net).manifest()
        assertEquals(r.version, m.version)
        assertEquals(150, m.sources["hagezi-social"]!!.entries)
        assertEquals("ok", m.sources["ut1-weapons"]!!.status)
        assertEquals(64, m.sources["hagezi-social"]!!.sha256.length)
        val attr = File(dir, ShieldListUpdater.ATTRIBUTION).readText()
        assertTrue(attr.contains("HaGeZi") && attr.contains("CC BY-SA 4.0") && attr.contains("StevenBlack"))
        assertTrue(logs.any { it.startsWith("lists updated:") && it.contains("hagezi-social=150/150:ok") })
    }

    @Test fun aRunThatReachesNoHostIsNotASuccessAndStaysStale() {
        val good = FakeNet(mutableMapOf("hagezi-social" to social(120), "stevenblack-social" to hosts(*(0 until 12).map { "h$it.example" }.toTypedArray()), "ut1-weapons" to "guns.example\n"))
        val live = Live()
        assertFalse(updater(good).update(live).nothingReached)
        val okAt = updater(good).manifest().updatedAt
        assertEquals(now, okAt)
        // a day later, through a dead tunnel: every fetch fails
        now += 25 * 3_600_000L
        val dead = FakeNet(mutableMapOf())
        val r = updater(dead).update(live)
        assertTrue(r.nothingReached)
        // the last REAL success stays the reference: still stale, retried soon
        assertEquals(okAt, updater(dead).manifest().updatedAt)
        assertTrue(updater(dead).stale(24 * 3_600_000L))
        // the cached lists stay installed
        assertEquals(121, live.db.domains.size)
        // a 304 counts as reaching the host
        good.notModified = setOf("hagezi-social", "stevenblack-social", "ut1-weapons")
        val r2 = updater(good).update(live)
        assertFalse(r2.nothingReached)
        assertEquals(now, updater(good).manifest().updatedAt)
        assertFalse(updater(good).stale(24 * 3_600_000L))
    }

    @Test fun cachedDatabaseLoadsWithoutNetwork() {
        val net = FakeNet(mutableMapOf("hagezi-social" to social(120), "stevenblack-social" to hosts(*(0 until 12).map { "h$it.example" }.toTypedArray()), "ut1-weapons" to "guns.example\n"))
        val live = Live()
        val r = updater(net).update(live)
        // app restart: a fresh updater, a network that would fail everything
        val offline = FakeNet(mutableMapOf())
        val b = updater(offline).loadCached()
        assertEquals(r.version, b.version)
        assertEquals(live.db.domains, b.db.domains)
        assertEquals(live.db.exactDomains, b.db.exactDomains)
        assertTrue(offline.asked.isEmpty())
        // nothing cached → an empty, valid database
        dir.deleteRecursively()
        val empty = updater(offline).loadCached()
        assertTrue(empty.empty)
        assertEquals("none", empty.version)
    }

    @Test fun failedTruncatedOrShrunkDownloadsKeepThePreviousVersion() {
        val net = FakeNet(mutableMapOf("hagezi-social" to social(300), "stevenblack-social" to hosts(*(0 until 30).map { "h$it.example" }.toTypedArray()), "ut1-weapons" to "guns.example\n"))
        val live = Live()
        val first = updater(net).update(live)
        val cachesBefore = sizes()
        now += 86_400_000L
        net.bodies["hagezi-social"] = social(120, "x")          // 300 → 120: shrunk by more than half
        net.bodies["stevenblack-social"] = hosts("only.example") // below minEntries (10)
        net.bodies["ut1-weapons"] = null                         // network failure
        val r = updater(net).update(live)
        assertNull(r.error)
        assertTrue(r.perSource["hagezi-social"]!!.status.startsWith("rejected:shrunk:300->120"))
        assertTrue(r.perSource["stevenblack-social"]!!.status.startsWith("rejected:too-few-entries"))
        assertEquals("failed:http-503", r.perSource["ut1-weapons"]!!.status)
        // the live database and the caches are the previous ones
        assertEquals(first.version, live.db.version)
        assertTrue(live.db.domains.containsKey("s299.social.example"))
        assertFalse(live.db.domains.containsKey("x1.social.example"))
        assertTrue(live.db.domains.containsKey("guns.example"))
        assertEquals(cachesBefore, sizes())
        assertTrue(dir.listFiles()!!.none { it.name.endsWith(".new.gz") })
        // conditional request with the stored validators
        assertEquals("\"etag-ut1-weapons\"", net.asked["ut1-weapons"]!!.etag)
    }

    @Test fun refusedInstallRollsBackToThePreviousDatabase() {
        val net = FakeNet(mutableMapOf("hagezi-social" to social(150), "stevenblack-social" to hosts(*(0 until 12).map { "h$it.example" }.toTypedArray()), "ut1-weapons" to "guns.example\n"))
        val live = Live()
        val first = updater(net).update(live)
        val cachesBefore = sizes()
        net.bodies["hagezi-social"] = social(160, "n")
        live.refuseNext = "snapshot-rejected:rc=-3"
        val r = updater(net).update(live)
        assertEquals("snapshot-rejected:rc=-3", r.error)
        // refused once, then the previous caches installed again
        assertEquals(first.version, live.db.version)
        assertTrue(live.db.domains.containsKey("s1.social.example"))
        assertFalse(live.db.domains.containsKey("n1.social.example"))
        assertEquals(cachesBefore, sizes())
        assertEquals(first.version, updater(net).manifest().version)
    }

    @Test fun notModifiedKeepsTheCacheAndNothingIsReinstalled() {
        val net = FakeNet(mutableMapOf("hagezi-social" to social(150), "stevenblack-social" to hosts(*(0 until 12).map { "h$it.example" }.toTypedArray()), "ut1-weapons" to "guns.example\n"))
        val live = Live()
        val first = updater(net).update(live)
        net.notModified = setOf("hagezi-social", "stevenblack-social", "ut1-weapons")
        val installs = live.installs
        val r = updater(net).update(live)
        assertNull(r.error)
        assertFalse(r.changed)
        assertEquals(installs, live.installs)
        assertEquals(first.version, r.version)
        assertEquals("not-modified", r.perSource["hagezi-social"]!!.status)
        assertNotNull(net.asked["hagezi-social"])
    }

    @Test fun budgetDropsLowerPrioritySources() {
        val net = FakeNet(mutableMapOf("hagezi-social" to social(150), "stevenblack-social" to hosts(*(0 until 40).map { "h$it.example" }.toTypedArray()), "ut1-weapons" to "guns.example\n"))
        val live = Live()
        // download stage: the plan estimates (200 + 50) exceed 160 × 1.3 → the hosts list is not even fetched
        val r = updater(net, budget = 160).update(live)
        assertEquals("not-fetched:over-budget", r.perSource["stevenblack-social"]!!.status)
        assertFalse(net.asked.containsKey("stevenblack-social"))
        // build stage: everything fetched (tiny estimates), the real counts decide —
        // 150 fit, the 40 hosts would exceed 160, the single weapons name still fits
        dir.deleteRecursively()
        val tiny = plan.map { it.copy(estimate = 1) }
        val r2 = ShieldListUpdater(dir, net, 160, tiny, clock = { now }).update(live)
        assertEquals(151, live.db.domains.size)
        assertTrue(live.db.exactDomains.isEmpty())
        assertEquals("over-budget", r2.perSource["stevenblack-social"]!!.status)
        assertEquals(0, r2.perSource["stevenblack-social"]!!.inDb)
        assertEquals(1, r2.perSource["ut1-weapons"]!!.inDb)
        // the over-budget list is still cached: a bigger budget uses it without a download
        assertEquals(191, ShieldListUpdater(dir, FakeNet(mutableMapOf()), 1000, tiny).loadCached().entries)
        assertEquals(ShieldListUpdater.budgetFor(256L shl 20), 447_392)
        assertEquals(150_000, ShieldListUpdater.budgetFor(16L shl 20))
    }

    @Test fun rollbackRestoresThePreviousLists() {
        val net = FakeNet(mutableMapOf("hagezi-social" to social(150), "stevenblack-social" to hosts(*(0 until 12).map { "h$it.example" }.toTypedArray()), "ut1-weapons" to "guns.example\n"))
        val live = Live()
        val u = updater(net)
        assertFalse(u.rollback(live)) // nothing to roll back to yet
        val first = u.update(live)
        net.bodies["hagezi-social"] = social(150, "v")
        val second = u.update(live)
        assertTrue(live.db.domains.containsKey("v1.social.example"))
        assertTrue(u.rollback(live))
        assertEquals(first.version, live.db.version)
        assertTrue(live.db.domains.containsKey("s1.social.example"))
        assertEquals(first.version, u.manifest().version)
        assertTrue(second.version != first.version)
    }

    @Test fun parseLineMatchesTheWholeTextParser() {
        val text = "# c\n0.0.0.0 ads.example\n127.0.0.1 localhost\n0.0.0.0 Bad..x\nplain.example\n0.0.0.0 a b c\n"
        val whole = ContentSources.parse(ContentSources.Format.HOSTS_EXACT, text)
        val streamed = text.lineSequence().mapNotNull { ContentSources.parseLine(ContentSources.Format.HOSTS_EXACT, it) }.toList()
        assertEquals(whole.names, streamed.filter { it != ContentSources.SKIPPED }.toSet())
        assertEquals(whole.skipped, streamed.count { it == ContentSources.SKIPPED })
        assertEquals("x.example", ContentSources.parseLine(ContentSources.Format.DOMAINS_ROOT, "*.X.Example"))
    }

    // ------------------------------------------------------------ transport

    private fun gzip(s: String): ByteArray = ByteArrayOutputStream().also { o -> GZIPOutputStream(o).use { it.write(s.toByteArray()) } }.toByteArray()

    /// SOCKS5 server demanding RFC 1929 credentials, serving HTTP itself.
    private class FakeSocks(val user: String, val pass: String, val http: (String, Socket) -> Unit) {
        val server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        val connects = ArrayList<String>()
        val thread = Thread {
            while (!server.isClosed) {
                val s = try { server.accept() } catch (_: Exception) { break }
                try { serve(s) } catch (_: Exception) {} finally { s.close() }
            }
        }.apply { isDaemon = true; start() }

        private fun serve(s: Socket) {
            val i = s.getInputStream()
            val o = s.getOutputStream()
            val g = ShieldHttp.readN(i, 2)
            val methods = ShieldHttp.readN(i, g[1].toInt())
            if (!methods.contains(2)) { o.write(byteArrayOf(5, 0xff.toByte())); return }
            o.write(byteArrayOf(5, 2))
            val h = ShieldHttp.readN(i, 2)
            val u = String(ShieldHttp.readN(i, h[1].toInt()))
            val p = String(ShieldHttp.readN(i, i.read()))
            if (u != user || p != pass) { o.write(byteArrayOf(1, 1)); return }
            o.write(byteArrayOf(1, 0))
            val req = ShieldHttp.readN(i, 4)
            require(req[1].toInt() == 1 && req[3].toInt() == 3)
            val host = String(ShieldHttp.readN(i, i.read()))
            val port = ShieldHttp.readN(i, 2).let { ((it[0].toInt() and 0xff) shl 8) or (it[1].toInt() and 0xff) }
            synchronized(connects) { connects += "$host:$port" }
            o.write(byteArrayOf(5, 0, 0, 1, 127, 0, 0, 1, 0, 80))
            val line = ShieldHttp.readLine(i)!!
            val headers = ShieldHttp.readHeaders(i)
            http(line + "\n" + headers.entries.joinToString("\n") { "${it.key}: ${it.value}" }, s)
        }
    }

    @Test fun downloadsGoThroughTheAuthenticatedSocksListener() {
        val body = social(5)
        val requests = ArrayList<String>()
        val socks = FakeSocks("aethone", "s3cret") { req, s ->
            synchronized(requests) { requests += req }
            val o = s.getOutputStream()
            when {
                req.startsWith("GET /moved ") -> o.write("HTTP/1.1 301 Moved\r\nLocation: https://lists.example/list.txt\r\nContent-Length: 0\r\n\r\n".toByteArray())
                req.contains("if-none-match: \"v1\"") -> o.write("HTTP/1.1 304 Not Modified\r\n\r\n".toByteArray())
                else -> {
                    val gz = gzip(body)
                    // chunked + gzip, split into two chunks
                    val a = gz.copyOfRange(0, 10)
                    val b = gz.copyOfRange(10, gz.size)
                    o.write("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Encoding: gzip\r\nETag: \"v1\"\r\n\r\n".toByteArray())
                    o.write("${Integer.toHexString(a.size)}\r\n".toByteArray()); o.write(a); o.write("\r\n".toByteArray())
                    o.write("${Integer.toHexString(b.size)};ext=1\r\n".toByteArray()); o.write(b); o.write("\r\n0\r\n\r\n".toByteArray())
                }
            }
            o.flush()
        }
        try {
            val dialer = ShieldHttp.Socks5Dialer(socks.server.localPort, SocksAuth.Credentials("aethone", "s3cret"))
            val plain = ShieldHttp.Tls { raw, _, _ -> raw }
            ShieldHttp.get("https://lists.example/moved", dialer, plain).use { r ->
                assertEquals(200, r.status)
                assertEquals("\"v1\"", r.headers["etag"])
                assertEquals(body, r.body.readBytes().toString(Charsets.UTF_8))
            }
            // name resolution at the far end: CONNECT by name, port 443
            assertEquals(listOf("lists.example:443", "lists.example:443"), socks.connects)
            assertTrue(requests[1].startsWith("GET /list.txt HTTP/1.1") && requests[1].contains("accept-encoding: gzip"))
            ShieldHttp.get("https://lists.example/list.txt", dialer, plain, mapOf("If-None-Match" to "\"v1\"")).use { r ->
                assertEquals(304, r.status)
            }
            // wrong secret → refused by the listener
            val bad = ShieldHttp.Socks5Dialer(socks.server.localPort, SocksAuth.Credentials("aethone", "nope"))
            val e = runCatching { ShieldHttp.get("https://lists.example/list.txt", bad, plain) }.exceptionOrNull()
            assertEquals("socks-auth-refused", (e as ShieldHttp.HttpError).code)
            // never plain http
            assertEquals("not-https", (runCatching { ShieldHttp.get("http://lists.example/x", dialer, plain) }.exceptionOrNull() as ShieldHttp.HttpError).code)
        } finally {
            socks.server.close()
        }
    }

    @Test fun bodyDecodingIsBounded() {
        val h = mapOf("content-length" to "100")
        val e = runCatching { ShieldHttp.bodyStream(ByteArrayInputStream(ByteArray(10)), h, 1000).readBytes() }.exceptionOrNull()
        assertEquals("body-truncated", (e as ShieldHttp.HttpError).code)
        val big = runCatching { ShieldHttp.bodyStream(ByteArrayInputStream(ByteArray(2000)), emptyMap(), 1000).readBytes() }.exceptionOrNull()
        assertEquals("body-too-large", (big as ShieldHttp.HttpError).code)
    }
}
