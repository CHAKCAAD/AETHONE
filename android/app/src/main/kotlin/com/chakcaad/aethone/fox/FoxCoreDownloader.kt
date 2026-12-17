package com.chakcaad.aethone.fox

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL

class FoxDownloadException(val kind: Kind, message: String, cause: Throwable? = null) : IOException(message, cause) {
    enum class Kind {
        /// URL refused by policy (not https, host not allowed, too many redirects).
        POLICY,
        /// Unexpected HTTP status / malformed Content-Range / Content-Length.
        HTTP,
        /// Connection dropped or body ended early; the .part file is kept and the
        /// next call resumes from its length.
        INTERRUPTED,
        /// The server sent more bytes than the signed size.
        OVERSIZE,
        /// SHA-256 of the complete file is not the signed value; .part deleted.
        HASH_MISMATCH,
        CANCELLED,
    }
}

/// Which URLs may be fetched. Production: https only, exact host allow-list,
/// checked again on every redirect hop.
fun interface FoxUrlPolicy {
    fun check(url: URL)

    companion object {
        /// GitHub Releases (the core repo's assets redirect to these hosts).
        val GITHUB_RELEASE_HOSTS = setOf(
            "github.com",
            "objects.githubusercontent.com",
            "release-assets.githubusercontent.com",
        )

        fun httpsOnly(hosts: Set<String>) = FoxUrlPolicy { u ->
            if (u.protocol != "https") throw FoxDownloadException(FoxDownloadException.Kind.POLICY, "not https: ${u.protocol}")
            if (u.host.lowercase() !in hosts) throw FoxDownloadException(FoxDownloadException.Kind.POLICY, "host not allowed: ${u.host}")
            if (u.userInfo != null) throw FoxDownloadException(FoxDownloadException.Kind.POLICY, "userinfo in url")
        }
    }
}

/// Resumable downloader for one signed artifact.
///
/// * Resume: an existing `.part` of n bytes sends `Range: bytes=n-`. A 206
///   must carry `Content-Range: bytes n-(size-1)/size` exactly, otherwise the
///   response is refused. A 200 (server ignored Range) restarts from zero.
///   416 discards the part and restarts once.
/// * Never writes past the signed size; the SHA-256 of the complete file must
///   equal the signed value or the part is deleted.
/// * Uses only HttpURLConnection (platform on Android, JDK on the JVM tests);
///   redirects are followed manually so every hop passes [policy].
/// * open (P1.2) only so pipeline tests can substitute the transport.
open class FoxCoreDownloader(
    private val policy: FoxUrlPolicy = FoxUrlPolicy.httpsOnly(FoxUrlPolicy.GITHUB_RELEASE_HOSTS),
    private val connectTimeoutMs: Int = 15_000,
    private val readTimeoutMs: Int = 30_000,
    private val maxRedirects: Int = 5,
    private val userAgent: String = "AETHONE-fox-core-downloader/1",
) {
    /// Small whole-body fetch (manifest + signature), capped at [maxBytes].
    open fun fetchSmall(url: String, maxBytes: Int): ByteArray {
        val c = open(url, null)
        try {
            if (c.responseCode != 200) throw FoxDownloadException(FoxDownloadException.Kind.HTTP, "HTTP ${c.responseCode} for $url")
            val len = c.getHeaderField("Content-Length")?.toLongOrNull()
            if (len != null && len > maxBytes) throw FoxDownloadException(FoxDownloadException.Kind.OVERSIZE, "body $len > $maxBytes")
            return c.inputStream.use { readCapped(it, maxBytes) }
        } finally {
            c.disconnect()
        }
    }

    private fun readCapped(ins: InputStream, max: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buf = ByteArray(8192)
        while (true) {
            val n = ins.read(buf)
            if (n < 0) break
            if (out.size() + n > max) throw FoxDownloadException(FoxDownloadException.Kind.OVERSIZE, "body > $max")
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    /// Downloads [url] into [part] (resuming), verifies size + SHA-256 and
    /// returns [part]. The caller moves it into the store.
    open fun download(
        url: String,
        expectedSize: Long,
        expectedSha256: String,
        part: File,
        progress: (done: Long, total: Long) -> Unit = { _, _ -> },
        cancelled: () -> Boolean = { false },
    ): File {
        require(expectedSize > 0) { "expectedSize" }
        part.parentFile?.mkdirs()
        var restartedAfter416 = false
        while (true) {
            if (part.exists() && part.length() > expectedSize) part.delete()
            val have = if (part.exists()) part.length() else 0L
            if (have == expectedSize) {
                if (FoxBytes.sha256(part) == expectedSha256) return part
                part.delete()
                continue
            }
            val c = open(url, if (have > 0) "bytes=$have-" else null)
            try {
                val code = c.responseCode
                val append: Boolean = when (code) {
                    206 -> {
                        checkContentRange(c.getHeaderField("Content-Range"), have, expectedSize)
                        true
                    }
                    200 -> {
                        val len = c.getHeaderField("Content-Length")?.toLongOrNull()
                        if (len != null && len != expectedSize) {
                            throw FoxDownloadException(FoxDownloadException.Kind.HTTP, "Content-Length $len != signed size $expectedSize")
                        }
                        false
                    }
                    416 -> {
                        part.delete()
                        if (restartedAfter416) throw FoxDownloadException(FoxDownloadException.Kind.HTTP, "416 twice")
                        restartedAfter416 = true
                        continue
                    }
                    else -> throw FoxDownloadException(FoxDownloadException.Kind.HTTP, "HTTP $code")
                }
                writeBody(c, part, append, if (append) have else 0L, expectedSize, progress, cancelled)
            } finally {
                c.disconnect()
            }
            if (part.length() < expectedSize) {
                throw FoxDownloadException(FoxDownloadException.Kind.INTERRUPTED, "body ended at ${part.length()} of $expectedSize")
            }
            val got = FoxBytes.sha256(part)
            if (got != expectedSha256) {
                part.delete()
                throw FoxDownloadException(FoxDownloadException.Kind.HASH_MISMATCH, "sha256 $got != $expectedSha256")
            }
            return part
        }
    }

    private fun checkContentRange(h: String?, start: Long, size: Long) {
        val m = Regex("^bytes (\\d+)-(\\d+)/(\\d+|\\*)$").find(h?.trim() ?: "")
            ?: throw FoxDownloadException(FoxDownloadException.Kind.HTTP, "bad Content-Range: $h")
        val s = m.groupValues[1].toLong()
        val e = m.groupValues[2].toLong()
        val total = m.groupValues[3]
        if (s != start || e != size - 1 || (total != "*" && total.toLong() != size)) {
            throw FoxDownloadException(FoxDownloadException.Kind.HTTP, "Content-Range $h does not continue at $start of $size")
        }
    }

    private fun writeBody(
        c: HttpURLConnection, part: File, append: Boolean, startAt: Long, size: Long,
        progress: (Long, Long) -> Unit, cancelled: () -> Boolean,
    ) {
        var done = startAt
        try {
            c.inputStream.use { ins ->
                FileOutputStream(part, append).use { out ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        if (cancelled()) throw FoxDownloadException(FoxDownloadException.Kind.CANCELLED, "cancelled at $done")
                        val n = ins.read(buf)
                        if (n < 0) break
                        if (done + n > size) {
                            out.flush()
                            out.fd.sync()
                            part.delete()
                            throw FoxDownloadException(FoxDownloadException.Kind.OVERSIZE, "more than signed size $size")
                        }
                        out.write(buf, 0, n)
                        done += n
                        progress(done, size)
                    }
                    out.flush()
                    out.fd.sync()
                }
            }
        } catch (e: FoxDownloadException) {
            throw e
        } catch (e: IOException) {
            // Keep what was written: the next call resumes from part.length().
            throw FoxDownloadException(FoxDownloadException.Kind.INTERRUPTED, "interrupted at $done: ${e.message}", e)
        }
    }

    private fun open(url: String, range: String?): HttpURLConnection {
        var u = URL(url)
        repeat(maxRedirects + 1) {
            policy.check(u)
            val c = u.openConnection() as HttpURLConnection
            c.instanceFollowRedirects = false
            c.connectTimeout = connectTimeoutMs
            c.readTimeout = readTimeoutMs
            c.useCaches = false
            c.setRequestProperty("User-Agent", userAgent)
            c.setRequestProperty("Accept-Encoding", "identity")
            if (range != null) c.setRequestProperty("Range", range)
            val code = try {
                c.responseCode
            } catch (e: IOException) {
                c.disconnect()
                throw FoxDownloadException(FoxDownloadException.Kind.INTERRUPTED, "connect: ${e.message}", e)
            }
            if (code in intArrayOf(301, 302, 303, 307, 308)) {
                val loc = c.getHeaderField("Location")
                c.disconnect()
                if (loc.isNullOrEmpty()) throw FoxDownloadException(FoxDownloadException.Kind.HTTP, "redirect without Location")
                u = URL(u, loc)
                return@repeat
            }
            return c
        }
        throw FoxDownloadException(FoxDownloadException.Kind.POLICY, "too many redirects")
    }
}
