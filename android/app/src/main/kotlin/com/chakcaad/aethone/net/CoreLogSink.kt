package com.chakcaad.aethone.net

import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile

/**
 * Core-log capture policy (owner decision 2026-12-19, docs/core-logs.md).
 *
 * The process stdout+stderr pipe is ALWAYS drained (a full pipe would block
 * every core write); this sink decides what reaches the disk:
 *
 *  * capture OFF (default) — nothing is written; the files are deleted;
 *  * capture ON  — redacted lines into `core-log.txt`, rotated at
 *    [FILE_MAX_BYTES] into `core-log.1.txt` (one rotation: ≤ 2 MiB);
 *  * either way the LAST `psiphon can leave from` line is kept in memory
 *    (the Psiphon region list the app needs even with capture off);
 *  * every process starts with an empty capture (v4.34 decree: the log
 *    never outlives the app session); stale side logs (the Lantern/Radiance
 *    log dir) are swept by age and size.
 *
 * The switch is the [MARKER] file, readable before Flutter starts. A write
 * failure (full disk) closes the file but the reader keeps draining.
 * Pure JVM: unit-tested on a temp dir (CoreLogSinkTest).
 */
class CoreLogSink(private val dir: File, private val now: () -> Long = System::currentTimeMillis) {
    companion object {
        const val CURRENT = "core-log.txt"
        const val PREV = "core-log.1.txt"
        const val MARKER = ".capture-on"
        const val FILE_MAX_BYTES = 1L shl 20
        const val CAPTURE_MAX_BYTES = 2L shl 20

        /// The Lantern sidecar's own log dir (Radiance) — its share of the
        /// ~10 MiB aggregate budget.
        const val SIDE_LOG_MAX_BYTES = 6L shl 20
        const val MAX_AGE_MS = 7L * 24 * 3600 * 1000
        private const val MAX_LINE = 16 * 1024
        const val EGRESS_MARK = "psiphon can leave from"

        private val redactions: List<Pair<Regex, String>> = listOf(
            // user:pass@ in any URL (upstream proxies, handshake-via).
            Regex("""([a-zA-Z][a-zA-Z0-9+.-]*://)[^\s/@:]+:[^\s/@]*@""") to "$1***@",
            Regex("""(?i)(Socks5ProxyPassword|Socks5ProxyUsername)\s+\S+""") to "$1 ***",
            Regex("""(?i)\b(password|passwd|token|secret|api[_-]?key|private[_-]?key|license|auth)(["']?\s*[=:]\s*["']?)[^\s"',;&]+""") to "$1$2***",
            Regex("""(?i)\bBearer\s+[A-Za-z0-9._~+/=-]+""") to "Bearer ***",
            Regex("""-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)""") to "[private key redacted]",
        )

        /// Removes credentials from one log line (shared vectors:
        /// test/fixtures/core_log_redaction_vectors.tsv).
        fun redact(line: String): String {
            var s = line
            for ((re, rep) in redactions) s = re.replace(s, rep)
            return s
        }

        /// Deletes files in [dir] older than [maxAgeMs], then the oldest
        /// until the total is ≤ [maxBytes]. Only regular files directly in
        /// [dir] — never anything else.
        fun sweep(dir: File, maxBytes: Long, maxAgeMs: Long, nowMs: Long) {
            val files = dir.listFiles()?.filter { it.isFile } ?: return
            val live = files.filter {
                if (nowMs - it.lastModified() > maxAgeMs) {
                    it.delete(); false
                } else true
            }.sortedBy { it.lastModified() }.toMutableList()
            var total = live.sumOf { it.length() }
            while (total > maxBytes && live.isNotEmpty()) {
                val f = live.removeAt(0)
                total -= f.length()
                f.delete()
            }
        }
    }

    @Volatile
    var enabled: Boolean = false
        private set

    @Volatile
    private var clearRequested = false

    /// The last Psiphon egress line (kept with capture off as well).
    @Volatile
    var psiphonEgress: String? = null
        private set

    private var out: BufferedOutputStream? = null
    private var written = 0L
    private val pending = ByteArrayOutputStream()

    init {
        enabled = File(dir, MARKER).exists()
    }

    private val current get() = File(dir, CURRENT)
    private val prev get() = File(dir, PREV)

    /// Process start: an empty capture, the switch read from the marker.
    fun boot() {
        dir.mkdirs()
        current.delete()
        prev.delete()
        enabled = File(dir, MARKER).exists()
    }

    fun setEnabled(on: Boolean) {
        val m = File(dir, MARKER)
        if (on) {
            dir.mkdirs()
            m.createNewFile()
        } else {
            m.delete()
            clearRequested = true
            current.delete()
            prev.delete()
        }
        enabled = on
    }

    fun requestClear() {
        clearRequested = true
        current.delete()
        prev.delete()
    }

    fun totalBytes(): Long = current.length() + prev.length()

    /// Reader thread only (single writer).
    fun feed(buf: ByteArray, n: Int) {
        var start = 0
        for (i in 0 until n) {
            if (buf[i] == '\n'.code.toByte()) {
                pending.write(buf, start, i - start + 1)
                line()
                start = i + 1
            }
        }
        if (start < n) pending.write(buf, start, n - start)
        if (pending.size() > MAX_LINE) line()
        try {
            out?.flush()
        } catch (_: Throwable) {
            close()
        }
    }

    private fun line() {
        val text = pending.toString(Charsets.UTF_8.name())
        pending.reset()
        if (text.contains(EGRESS_MARK)) psiphonEgress = text.trimEnd()
        if (clearRequested) {
            clearRequested = false
            close()
        }
        if (!enabled) {
            close()
            return
        }
        try {
            if (out == null || written >= FILE_MAX_BYTES) open()
            val b = redact(text).toByteArray(Charsets.UTF_8)
            out!!.write(b)
            written += b.size
        } catch (_: Throwable) {
            close() // full disk etc.: drop, keep draining
        }
    }

    private fun open() {
        close()
        dir.mkdirs()
        if (current.length() >= FILE_MAX_BYTES) {
            prev.delete()
            current.renameTo(prev)
        }
        out = BufferedOutputStream(FileOutputStream(current, true), 16 * 1024)
        written = current.length()
        if (written == 0L) {
            // Session header for each fresh capture file (capture ON only).
            val stamp = java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss", java.util.Locale.US)
                .format(java.util.Date())
            val h = "\n=== AETHONE session $stamp ===\n".toByteArray()
            out!!.write(h)
            written += h.size
        }
    }

    private fun close() {
        try {
            out?.close()
        } catch (_: Throwable) {
        }
        out = null
    }

    /// The last [tailBytes] across both files, redacted again on read.
    fun read(tailBytes: Int): Map<String, Any?> {
        val base = mapOf("capture" to enabled, "egress" to psiphonEgress)
        return try {
            if (!current.exists()) return base + mapOf("text" to "", "totalBytes" to 0L)
            val tail = tailBytes.coerceIn(1024, 1024 * 1024).toLong()
            val total = current.length() + prev.length()
            val fromPrev = (tail - current.length()).coerceAtLeast(0).coerceAtMost(prev.length())
            val b = StringBuilder()
            if (fromPrev > 0) {
                RandomAccessFile(prev, "r").use { raf ->
                    raf.seek(prev.length() - fromPrev)
                    val bytes = ByteArray(fromPrev.toInt())
                    raf.readFully(bytes)
                    b.append(String(bytes, Charsets.UTF_8))
                }
            }
            RandomAccessFile(current, "r").use { raf ->
                val start = (current.length() - (tail - fromPrev)).coerceAtLeast(0)
                raf.seek(start)
                val bytes = ByteArray((current.length() - start).toInt())
                raf.readFully(bytes)
                b.append(String(bytes, Charsets.UTF_8))
            }
            base + mapOf("text" to b.toString(), "totalBytes" to total)
        } catch (t: Throwable) {
            base + mapOf("text" to "read failed: ${t.message}", "totalBytes" to 0L)
        }
    }
}
