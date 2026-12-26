package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** Core-log capture policy (docs/core-logs.md) — JVM, temp dir, no pipe. */
class CoreLogSinkTest {
    @get:Rule
    val tmp = TemporaryFolder()

    private fun sink(dir: File = tmp.newFolder("logs")) = CoreLogSink(dir)

    private fun CoreLogSink.lines(n: Int, size: Int = 200) {
        val line = ("x".repeat(size - 1) + "\n").toByteArray()
        repeat(n) { feed(line, line.size) }
    }

    @Test
    fun defaultOffWritesNothingButKeepsDrainingAndTheEgressMarker() {
        val dir = tmp.newFolder("logs")
        val s = sink(dir).apply { boot() }
        assertFalse(s.enabled)
        s.lines(1000)
        val egress = "[*] psiphon can leave from: AT, DE\n".toByteArray()
        s.feed(egress, egress.size)
        assertFalse(File(dir, CoreLogSink.CURRENT).exists())
        assertEquals(0L, s.totalBytes())
        assertEquals("[*] psiphon can leave from: AT, DE", s.psiphonEgress)
        assertEquals("[*] psiphon can leave from: AT, DE", s.read(4096)["egress"])
        assertEquals(false, s.read(4096)["capture"])
    }

    @Test
    fun onCapturesOffStopsAndDeletes() {
        val dir = tmp.newFolder("logs")
        val s = sink(dir).apply { boot() }
        s.setEnabled(true)
        assertTrue(File(dir, CoreLogSink.MARKER).exists())
        s.lines(10)
        assertTrue(s.totalBytes() > 0)
        s.setEnabled(false)
        s.lines(10)
        assertEquals(0L, s.totalBytes())
        assertFalse(File(dir, CoreLogSink.MARKER).exists())
    }

    @Test
    fun theSwitchSurvivesARestartButTheCaptureDoesNot() {
        val dir = tmp.newFolder("logs")
        sink(dir).apply {
            boot()
            setEnabled(true)
            lines(10)
        }
        val second = sink(dir)
        assertTrue("marker read before boot", second.enabled)
        second.boot()
        assertTrue(second.enabled)
        assertEquals("a new process starts empty", 0L, second.totalBytes())
    }

    @Test
    fun rotationKeepsTwoFilesAndTheCaptureCap() {
        val dir = tmp.newFolder("logs")
        val s = sink(dir).apply {
            boot()
            setEnabled(true)
        }
        // ~5 MiB through the sink.
        s.lines(26_000, size = 200)
        val cur = File(dir, CoreLogSink.CURRENT)
        val prev = File(dir, CoreLogSink.PREV)
        assertTrue(prev.exists())
        assertTrue(cur.length() <= CoreLogSink.FILE_MAX_BYTES + 200)
        assertTrue(prev.length() <= CoreLogSink.FILE_MAX_BYTES + 200)
        assertTrue(s.totalBytes() <= CoreLogSink.CAPTURE_MAX_BYTES + 400)
        assertEquals(
            setOf(CoreLogSink.CURRENT, CoreLogSink.PREV, CoreLogSink.MARKER),
            dir.list()!!.toSet(),
        )
    }

    @Test
    fun manyCoreRestartsDoNotGrowStorage() {
        val dir = tmp.newFolder("logs")
        val s = sink(dir).apply {
            boot()
            setEnabled(true)
        }
        repeat(50) {
            val stamp = "=== core restart $it ===\n".toByteArray()
            s.feed(stamp, stamp.size)
            s.lines(2_000, size = 100)
        }
        assertTrue(s.totalBytes() <= CoreLogSink.CAPTURE_MAX_BYTES + 400)
    }

    @Test
    fun linesAreRedactedOnWriteAndOnRead() {
        val dir = tmp.newFolder("logs")
        val s = sink(dir).apply {
            boot()
            setEnabled(true)
        }
        val l = "upstream socks5://alice:s3cr3t@10.0.0.9:1080 Socks5ProxyPassword hunter2\n"
            .toByteArray()
        // Split mid-secret across two chunks: the line is redacted whole.
        s.feed(l.copyOfRange(0, 30), 30)
        s.feed(l.copyOfRange(30, l.size), l.size - 30)
        val text = File(dir, CoreLogSink.CURRENT).readText()
        assertFalse(text.contains("s3cr3t"))
        assertFalse(text.contains("hunter2"))
        assertTrue(text.contains("socks5://***@10.0.0.9:1080"))
        assertTrue("session header opens a fresh capture", text.startsWith("\n=== AETHONE session "))
    }

    @Test
    fun sharedRedactionVectors() {
        var f = File("").absoluteFile
        var vectors: File? = null
        repeat(6) {
            val c = File(f, "test/fixtures/core_log_redaction_vectors.tsv")
            if (c.exists()) vectors = c
            f = f.parentFile ?: f
        }
        assertNotNull("vectors file", vectors)
        var n = 0
        for (row in vectors!!.readLines()) {
            if (row.isBlank() || row.startsWith("#")) continue
            val (input, expected) = row.split('\t', limit = 2)
            assertEquals(input, expected, CoreLogSink.redact(input))
            n++
        }
        assertTrue(n >= 10)
    }

    @Test
    fun sweepRemovesStaleThenOldestOverBudgetAndNothingElse() {
        val dir = tmp.newFolder("lantern-logs")
        val other = tmp.newFolder("keep").let { File(it, "settings.json").apply { writeText("{}") } }
        val now = 2_000_000_000_000L
        fun file(name: String, bytes: Int, ageMs: Long) = File(dir, name).apply {
            writeBytes(ByteArray(bytes))
            setLastModified(now - ageMs)
        }
        val stale = file("old.log", 10, CoreLogSink.MAX_AGE_MS + 1)
        val a = file("a.log", 4 shl 20, 3_000)
        val b = file("b.log", 3 shl 20, 2_000)
        val c = file("c.log", 2 shl 20, 1_000)
        CoreLogSink.sweep(dir, CoreLogSink.SIDE_LOG_MAX_BYTES, CoreLogSink.MAX_AGE_MS, now)
        assertFalse(stale.exists())
        assertFalse("oldest goes first", a.exists())
        assertTrue(b.exists())
        assertTrue(c.exists())
        assertTrue(other.exists())
        CoreLogSink.sweep(dir, 0L, CoreLogSink.MAX_AGE_MS, now)
        assertEquals(0, dir.listFiles()!!.size)
        assertTrue(other.exists())
    }
}
