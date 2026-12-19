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
import java.net.URL
import java.util.Collections

/// Real HTTP on 127.0.0.1 (FoxTestHttpServer: java.net only, so it compiles
/// against the Android unit-test classpath, where com.sun.net.httpserver is absent). The production policy is
/// https-only; these tests inject a loopback-http policy for the transport
/// mechanics and separately prove the production policy refuses http.
class FoxCoreDownloaderTest {
    @get:Rule val tmp = TemporaryFolder()

    private lateinit var server: FoxTestHttpServer
    private val body = ByteArray(300_000) { (it * 31 + 7).toByte() }
    private val sha = FoxBytes.sha256(body)
    private val ranges = Collections.synchronizedList(mutableListOf<String?>())
    @Volatile private var mode = "normal"
    @Volatile private var cutAfter = 100_000

    private val loopbackPolicy = FoxUrlPolicy { u ->
        if (u.protocol != "http" || u.host != "127.0.0.1") throw FoxDownloadException(FoxDownloadException.Kind.POLICY, "test policy: $u")
    }

    @Before fun up() {
        server = FoxTestHttpServer()
        server.createContext("/core.so") { ex -> serve(ex) }
        server.createContext("/redirect-evil") { ex ->
            ex.responseHeaders.add("Location", "http://evil.example/core.so")
            ex.sendResponseHeaders(302, -1); ex.close()
        }
        server.createContext("/redirect-ok") { ex ->
            ex.responseHeaders.add("Location", "/core.so")
            ex.sendResponseHeaders(302, -1); ex.close()
        }
        server.createContext("/small") { ex ->
            val b = "x".repeat(5000).toByteArray()
            ex.sendResponseHeaders(200, b.size.toLong()); ex.responseBody.write(b); ex.close()
        }
        server.start()
    }

    @After fun down() = server.stop()

    private fun url(p: String = "/core.so") = "http://127.0.0.1:${server.port}$p"

    private fun serve(ex: FoxTestHttpServer.Exchange) {
        val range = ex.requestHeaders.getFirst("Range")
        ranges.add(range)
        val start = range?.removePrefix("bytes=")?.removeSuffix("-")?.toIntOrNull() ?: 0
        when {
            mode == "ignore-range" || range == null -> {
                if (mode == "cut") {
                    ex.sendResponseHeaders(200, body.size.toLong())
                    ex.responseBody.write(body, 0, cutAfter); ex.responseBody.flush()
                    ex.close() // abrupt: fewer bytes than Content-Length
                    return
                }
                val payload = if (mode == "corrupt") body.copyOf().also { it[5] = (it[5] + 1).toByte() } else if (mode == "oversize") body + ByteArray(10) else body
                ex.sendResponseHeaders(200, if (mode == "oversize") 0 else payload.size.toLong())
                ex.responseBody.write(payload); ex.close()
            }
            mode == "416" -> { ex.sendResponseHeaders(416, -1); ex.close() }
            mode == "bad-content-range" -> {
                ex.responseHeaders.add("Content-Range", "bytes 0-${body.size - 1}/${body.size}")
                ex.sendResponseHeaders(206, body.size.toLong()); ex.responseBody.write(body); ex.close()
            }
            else -> {
                ex.responseHeaders.add("Content-Range", "bytes $start-${body.size - 1}/${body.size}")
                ex.sendResponseHeaders(206, (body.size - start).toLong())
                ex.responseBody.write(body, start, body.size - start); ex.close()
            }
        }
    }

    // maxAttempts = 1: these tests pin single-request transport mechanics; retries are covered in FoxNetworkTest.
    private fun dl() = FoxCoreDownloader(loopbackPolicy, 2_000, 2_000, maxAttempts = 1)

    @Test fun fullDownload() {
        val part = tmp.newFile("a.part").also { it.delete() }
        dl().download(url(), body.size.toLong(), sha, part)
        assertTrue(body.contentEquals(part.readBytes()))
        assertEquals(listOf<String?>(null), ranges.toList())
    }

    @Test fun resumesWithRange() {
        val part = tmp.newFile("b.part")
        part.writeBytes(body.copyOf(123_456))
        dl().download(url(), body.size.toLong(), sha, part)
        assertTrue(body.contentEquals(part.readBytes()))
        assertEquals(listOf<String?>("bytes=123456-"), ranges.toList())
    }

    @Test fun interruptionKeepsPartThenResumes() {
        val part = tmp.newFile("c.part").also { it.delete() }
        mode = "cut"
        try {
            dl().download(url(), body.size.toLong(), sha, part)
            fail("expected INTERRUPTED")
        } catch (e: FoxDownloadException) {
            assertEquals(FoxDownloadException.Kind.INTERRUPTED, e.kind)
        }
        assertTrue("partial bytes kept", part.length() in 1 until body.size)
        val kept = part.length()
        mode = "normal"
        dl().download(url(), body.size.toLong(), sha, part)
        assertTrue(body.contentEquals(part.readBytes()))
        assertEquals("bytes=$kept-", ranges.last())
    }

    @Test fun serverIgnoringRangeRestartsFromZero() {
        val part = tmp.newFile("d.part")
        part.writeBytes(ByteArray(50_000) { 0x55 }) // garbage prefix must not survive
        mode = "ignore-range"
        dl().download(url(), body.size.toLong(), sha, part)
        assertTrue(body.contentEquals(part.readBytes()))
    }

    @Test fun hashMismatchDeletesPart() {
        val part = tmp.newFile("e.part").also { it.delete() }
        mode = "corrupt"
        try {
            dl().download(url(), body.size.toLong(), sha, part)
            fail("expected HASH_MISMATCH")
        } catch (e: FoxDownloadException) {
            assertEquals(FoxDownloadException.Kind.HASH_MISMATCH, e.kind)
        }
        assertFalse(part.exists())
    }

    @Test fun oversizeBodyRejected() {
        val part = tmp.newFile("f.part").also { it.delete() }
        mode = "oversize"
        try {
            dl().download(url(), body.size.toLong(), sha, part)
            fail("expected OVERSIZE")
        } catch (e: FoxDownloadException) {
            assertEquals(FoxDownloadException.Kind.OVERSIZE, e.kind)
        }
        assertFalse(part.exists())
    }

    @Test fun wrongContentRangeRefused() {
        val part = tmp.newFile("g.part")
        part.writeBytes(body.copyOf(1000))
        mode = "bad-content-range"
        try {
            dl().download(url(), body.size.toLong(), sha, part)
            fail("expected HTTP")
        } catch (e: FoxDownloadException) {
            assertEquals(FoxDownloadException.Kind.HTTP, e.kind)
        }
    }

    @Test fun status416DiscardsPartAndRestarts() {
        val part = tmp.newFile("h.part")
        part.writeBytes(body.copyOf(1000))
        mode = "416"
        // 416 → part deleted → fresh request without Range → 200 full body
        dl().download(url(), body.size.toLong(), sha, part)
        assertTrue(body.contentEquals(part.readBytes()))
        assertEquals(listOf<String?>("bytes=1000-", null), ranges.toList())
    }

    @Test fun completePartOnlyRehashed() {
        val part = tmp.newFile("i.part")
        part.writeBytes(body)
        dl().download(url(), body.size.toLong(), sha, part)
        assertTrue(ranges.isEmpty())
    }

    @Test fun redirectToDisallowedHostRefused() {
        val part = tmp.newFile("j.part").also { it.delete() }
        try {
            dl().download(url("/redirect-evil"), body.size.toLong(), sha, part)
            fail("expected POLICY")
        } catch (e: FoxDownloadException) {
            assertEquals(FoxDownloadException.Kind.POLICY, e.kind)
        }
    }

    @Test fun redirectWithinPolicyFollowed() {
        val part = tmp.newFile("k.part").also { it.delete() }
        dl().download(url("/redirect-ok"), body.size.toLong(), sha, part)
        assertTrue(body.contentEquals(part.readBytes()))
    }

    @Test fun fetchSmallCapped() {
        assertEquals(5000, dl().fetchSmall(url("/small"), 5000).size)
        try {
            dl().fetchSmall(url("/small"), 4999)
            fail("expected OVERSIZE")
        } catch (e: FoxDownloadException) {
            assertEquals(FoxDownloadException.Kind.OVERSIZE, e.kind)
        }
    }

    @Test fun productionPolicyIsHttpsAndAllowListOnly() {
        val p = FoxUrlPolicy.httpsOnly(FoxUrlPolicy.GITHUB_RELEASE_HOSTS)
        p.check(URL("https://github.com/CHAKCAAD/AETHONE-fox-core/releases/download/v1/x.so"))
        p.check(URL("https://objects.githubusercontent.com/x"))
        for (bad in listOf("http://github.com/x", "https://evil.example/x", "https://github.com.evil.example/x", "https://u:p@github.com/x", "ftp://github.com/x")) {
            try {
                p.check(URL(bad))
                fail("accepted $bad")
            } catch (e: FoxDownloadException) {
                assertEquals(FoxDownloadException.Kind.POLICY, e.kind)
            }
        }
        // default constructor uses the production policy → loopback http refused before any I/O
        try {
            FoxCoreDownloader().download(url(), body.size.toLong(), sha, tmp.newFile("z.part"))
            fail("http accepted by default downloader")
        } catch (e: FoxDownloadException) {
            assertEquals(FoxDownloadException.Kind.POLICY, e.kind)
        }
        assertTrue(ranges.isEmpty())
    }
}
