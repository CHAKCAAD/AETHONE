package com.chakcaad.aethone.shield

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.EOFException
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.net.URI
import java.util.zip.GZIPInputStream
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

/// Family Shield — the list downloader's HTTPS client (pure JVM).
///
/// Why not HttpURLConnection: AETHONE excludes its OWN uid from its VPN
/// (AethoneVpnService: `addDisallowedApplication(packageName)`, or implicitly
/// in "allow" per-app mode — route-loop prevention), so an ordinary app
/// socket leaves through the physical network, unfiltered by the user's
/// tunnel and visible to the local network. The lists must come through the
/// user's tunnel (docs/family-shield-content-sources.md), i.e. through the
/// running core's local SOCKS5 listener (127.0.0.1:<tunnel port>, the same
/// one zeptun dials). HttpURLConnection can only reach a SOCKS proxy through
/// the process-global java.net.Authenticator for RFC 1929 credentials; this
/// client speaks SOCKS5 itself (method 0x00 + 0x02, CONNECT by NAME, so DNS
/// resolution also happens at the far end of the tunnel), then TLS with SNI
/// and hostname verification, then a minimal HTTP/1.1 GET (chunked /
/// length / close-delimited bodies, gzip, conditional requests, bounded
/// https-only redirects, size cap).
object ShieldHttp {
    const val USER_AGENT = "AETHONE-FamilyShield/1 (+list-updater)"

    /// Opens a TCP path to host:port (already connected, timeouts set).
    fun interface Dialer {
        fun connect(host: String, port: Int): Socket
    }

    /// Wraps the dialed socket for https (TLS + hostname check). Injectable
    /// so the JVM tests can run the whole path against plain local servers.
    fun interface Tls {
        fun wrap(raw: Socket, host: String, port: Int): Socket
    }

    class HttpError(val code: String) : IOException(code)

    /// RFC 1928 client with optional RFC 1929 credentials (the loopback-gate
    /// session secret: Psiphon's and Lantern's listeners demand it; Aether's
    /// gate admits this process as its own and answers "no auth").
    class Socks5Dialer(
        private val proxyPort: Int,
        private val credentials: SocksAuth.Credentials?,
        private val proxyHost: String = "127.0.0.1",
        private val connectTimeoutMs: Int = 15_000,
        private val readTimeoutMs: Int = 60_000,
    ) : Dialer {
        override fun connect(host: String, port: Int): Socket {
            val s = Socket()
            try {
                s.connect(InetSocketAddress(InetAddress.getByName(proxyHost), proxyPort), connectTimeoutMs)
                s.soTimeout = readTimeoutMs
                handshake(s, host, port, credentials)
                return s
            } catch (t: Throwable) {
                try { s.close() } catch (_: Exception) {}
                throw t
            }
        }
    }

    /// The SOCKS5 greeting + CONNECT on an open socket (pure protocol).
    fun handshake(s: Socket, host: String, port: Int, credentials: SocksAuth.Credentials?) {
        val o = s.getOutputStream()
        val i = s.getInputStream()
        o.write(if (credentials != null) byteArrayOf(5, 2, 0, 2) else byteArrayOf(5, 1, 0))
        o.flush()
        val m = readN(i, 2)
        if (m[0] != 5.toByte()) throw HttpError("socks-bad-version")
        when (m[1].toInt() and 0xff) {
            0x00 -> {}
            0x02 -> {
                val c = credentials ?: throw HttpError("socks-auth-required")
                val u = c.username.toByteArray(Charsets.US_ASCII)
                val p = c.password.toByteArray(Charsets.US_ASCII)
                require(u.size in 1..255 && p.size in 1..255)
                o.write(byteArrayOf(1, u.size.toByte()) + u + byteArrayOf(p.size.toByte()) + p)
                o.flush()
                val a = readN(i, 2)
                if (a[1].toInt() != 0) throw HttpError("socks-auth-refused")
            }
            else -> throw HttpError("socks-no-acceptable-method")
        }
        val hb = host.toByteArray(Charsets.US_ASCII)
        require(hb.size in 1..255)
        o.write(byteArrayOf(5, 1, 0, 3, hb.size.toByte()) + hb + byteArrayOf((port shr 8).toByte(), port.toByte()))
        o.flush()
        val head = readN(i, 4)
        if (head[0] != 5.toByte()) throw HttpError("socks-bad-reply")
        val rep = head[1].toInt() and 0xff
        if (rep != 0) throw HttpError("socks-connect-failed:$rep")
        val skip = when (head[3].toInt()) {
            1 -> 4
            4 -> 16
            3 -> i.read().also { if (it < 0) throw EOFException() }
            else -> throw HttpError("socks-bad-reply")
        }
        readN(i, skip + 2)
    }

    /// Platform TLS: SNI from [host], endpoint identification "HTTPS" (the
    /// certificate must match [host]) plus an explicit [verifier] check
    /// (Android's default hostname verifier) when one is given.
    class PlatformTls(private val verifier: HostnameVerifier? = null) : Tls {
        override fun wrap(raw: Socket, host: String, port: Int): Socket {
            val f = SSLSocketFactory.getDefault() as SSLSocketFactory
            val ssl = f.createSocket(raw, host, port, true) as SSLSocket
            try {
                val p = ssl.sslParameters
                p.endpointIdentificationAlgorithm = "HTTPS"
                ssl.sslParameters = p
                ssl.useClientMode = true
                ssl.startHandshake()
                if (verifier != null && !verifier.verify(host, ssl.session)) throw HttpError("tls-hostname-mismatch")
                return ssl
            } catch (t: Throwable) {
                try { ssl.close() } catch (_: Exception) {}
                throw t
            }
        }
    }

    class Response(
        val status: Int,
        /// lower-case header names
        val headers: Map<String, String>,
        val body: InputStream,
        val url: String,
        private val socket: Socket,
    ) : Closeable {
        override fun close() {
            try { body.close() } catch (_: Exception) {}
            try { socket.close() } catch (_: Exception) {}
        }
    }

    /// GET [url] (https only). [headers] are added to the request (e.g.
    /// If-None-Match). Redirects (301/302/303/307/308) are followed up to
    /// [maxRedirects], https only. The decoded body is capped at [maxBytes].
    fun get(
        url: String,
        dialer: Dialer,
        tls: Tls,
        headers: Map<String, String> = emptyMap(),
        maxRedirects: Int = 3,
        maxBytes: Long = 64L shl 20,
    ): Response {
        var current = url
        repeat(maxRedirects + 1) {
            val r = once(current, dialer, tls, headers, maxBytes)
            if (r.status in setOf(301, 302, 303, 307, 308)) {
                val loc = r.headers["location"]
                r.close()
                if (loc == null) throw HttpError("redirect-without-location")
                val next = URI(current).resolve(loc.trim()).toString()
                if (!next.startsWith("https://")) throw HttpError("redirect-not-https")
                current = next
                return@repeat
            }
            return r
        }
        throw HttpError("too-many-redirects")
    }

    private fun once(url: String, dialer: Dialer, tls: Tls, headers: Map<String, String>, maxBytes: Long): Response {
        val u = URI(url)
        if (u.scheme != "https") throw HttpError("not-https")
        val host = u.host ?: throw HttpError("no-host")
        val port = if (u.port > 0) u.port else 443
        val path = (u.rawPath?.ifEmpty { "/" } ?: "/") + (u.rawQuery?.let { "?$it" } ?: "")
        val raw = dialer.connect(host, port)
        val s = try { tls.wrap(raw, host, port) } catch (t: Throwable) {
            try { raw.close() } catch (_: Exception) {}
            throw t
        }
        try {
            val req = StringBuilder()
                .append("GET ").append(path).append(" HTTP/1.1\r\n")
                .append("Host: ").append(if (port == 443) host else "$host:$port").append("\r\n")
                .append("User-Agent: ").append(USER_AGENT).append("\r\n")
                .append("Accept: */*\r\n")
                .append("Accept-Encoding: gzip\r\n")
                .append("Connection: close\r\n")
            for ((k, v) in headers) {
                require(k.none { it == '\r' || it == '\n' || it == ':' } && v.none { it == '\r' || it == '\n' })
                req.append(k).append(": ").append(v).append("\r\n")
            }
            req.append("\r\n")
            val o = s.getOutputStream()
            o.write(req.toString().toByteArray(Charsets.ISO_8859_1))
            o.flush()
            val input = BufferedInputStream(s.getInputStream(), 64 * 1024)
            val statusLine = readLine(input) ?: throw HttpError("no-status-line")
            val parts = statusLine.split(' ', limit = 3)
            if (parts.size < 2 || !parts[0].startsWith("HTTP/1.")) throw HttpError("bad-status-line")
            val status = parts[1].toIntOrNull() ?: throw HttpError("bad-status-line")
            val h = readHeaders(input)
            val body = bodyStream(input, h, maxBytes)
            return Response(status, h, body, url, s)
        } catch (t: Throwable) {
            try { s.close() } catch (_: Exception) {}
            throw t
        }
    }

    /// Pure (unit-tested): the decoded body of a response whose headers were
    /// read — chunked / content-length / until close, then gzip, capped.
    fun bodyStream(input: InputStream, h: Map<String, String>, maxBytes: Long): InputStream {
        val te = h["transfer-encoding"]?.lowercase()
        var body: InputStream = when {
            te != null && te.contains("chunked") -> ChunkedInputStream(input)
            h["content-length"] != null -> {
                val n = h["content-length"]!!.trim().toLongOrNull() ?: throw HttpError("bad-content-length")
                LimitedInputStream(input, n, exact = true)
            }
            else -> input
        }
        val ce = h["content-encoding"]?.lowercase()?.trim()
        if (ce == "gzip" || ce == "x-gzip") body = GZIPInputStream(body, 64 * 1024)
        else if (ce != null && ce.isNotEmpty() && ce != "identity") throw HttpError("unsupported-encoding:$ce")
        return CappedInputStream(body, maxBytes)
    }

    private const val MAX_LINE = 16 * 1024
    private const val MAX_HEADERS = 128

    fun readHeaders(input: InputStream): Map<String, String> {
        val h = LinkedHashMap<String, String>()
        var n = 0
        while (true) {
            val line = readLine(input) ?: throw HttpError("headers-truncated")
            if (line.isEmpty()) return h
            if (++n > MAX_HEADERS) throw HttpError("too-many-headers")
            val c = line.indexOf(':')
            if (c <= 0) continue
            val k = line.substring(0, c).trim().lowercase()
            val v = line.substring(c + 1).trim()
            h[k] = h[k]?.let { "$it, $v" } ?: v
        }
    }

    /// One CRLF (or LF) terminated ISO-8859-1 line; null at EOF before any byte.
    fun readLine(input: InputStream): String? {
        val b = ByteArrayOutputStream(128)
        while (true) {
            val c = input.read()
            if (c < 0) return if (b.size() == 0) null else b.toString("ISO-8859-1")
            if (c == '\n'.code) break
            if (b.size() >= MAX_LINE) throw HttpError("line-too-long")
            b.write(c)
        }
        val s = b.toString("ISO-8859-1")
        return if (s.endsWith("\r")) s.dropLast(1) else s
    }

    fun readN(i: InputStream, n: Int): ByteArray {
        val b = ByteArray(n)
        var o = 0
        while (o < n) {
            val r = i.read(b, o, n - o)
            if (r < 0) throw EOFException()
            o += r
        }
        return b
    }

    /// Exactly [limit] bytes; an early EOF is an error when [exact].
    class LimitedInputStream(input: InputStream, private var left: Long, private val exact: Boolean) : FilterInputStream(input) {
        override fun read(): Int {
            if (left <= 0) return -1
            val c = super.read()
            if (c < 0) { if (exact) throw HttpError("body-truncated"); return -1 }
            left--
            return c
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (left <= 0) return -1
            val n = super.read(b, off, minOf(len.toLong(), left).toInt())
            if (n < 0) { if (exact) throw HttpError("body-truncated"); return -1 }
            left -= n
            return n
        }
    }

    /// Refuses more than [max] decoded bytes (a broken or hostile source).
    class CappedInputStream(input: InputStream, private val max: Long) : FilterInputStream(input) {
        private var seen = 0L
        override fun read(): Int {
            val c = super.read()
            if (c >= 0 && ++seen > max) throw HttpError("body-too-large")
            return c
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            val n = super.read(b, off, len)
            if (n > 0) { seen += n; if (seen > max) throw HttpError("body-too-large") }
            return n
        }
    }

    /// HTTP/1.1 chunked transfer coding (trailers are read and dropped).
    class ChunkedInputStream(private val input: InputStream) : InputStream() {
        private var left = 0L
        private var done = false

        private fun next(): Boolean {
            if (done) return false
            if (left > 0) return true
            val line = readLine(input) ?: throw HttpError("chunk-truncated")
            val size = line.substringBefore(';').trim().toLongOrNull(16) ?: throw HttpError("bad-chunk-size")
            if (size < 0) throw HttpError("bad-chunk-size")
            if (size == 0L) {
                while (true) { val t = readLine(input) ?: break; if (t.isEmpty()) break }
                done = true
                return false
            }
            left = size
            return true
        }

        private fun endChunk() {
            if (left == 0L) {
                val crlf = readLine(input) ?: throw HttpError("chunk-truncated")
                if (crlf.isNotEmpty()) throw HttpError("bad-chunk-end")
            }
        }

        override fun read(): Int {
            if (!next()) return -1
            val c = input.read()
            if (c < 0) throw HttpError("chunk-truncated")
            left--
            endChunk()
            return c
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (len == 0) return 0
            if (!next()) return -1
            val n = input.read(b, off, minOf(len.toLong(), left).toInt())
            if (n < 0) throw HttpError("chunk-truncated")
            left -= n
            endChunk()
            return n
        }

        override fun close() = input.close()
    }
}
