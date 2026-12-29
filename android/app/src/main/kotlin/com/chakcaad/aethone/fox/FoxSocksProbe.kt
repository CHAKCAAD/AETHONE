package com.chakcaad.aethone.fox

import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket

/// M4.4 — the end-to-end gate of a Fox session (the Dart walk's rule: only
/// real traffic through the selected listener reaches Connected). Dart's own
/// TunnelProbe cannot speak to 1824: the core demands the per-session RFC
/// 1929 credentials, which never leave the main process. This is the same
/// probe (SOCKS5 CONNECT, ATYP=domain, `www.cloudflare.com:80`, GET
/// `/cdn-cgi/trace`) with those credentials. Pure JVM.
///
/// Result carries ok, a code, the elapsed ms and the trace's `ip=`/`loc=`
/// (the exit the user sees). Never the credentials.
object FoxSocksProbe {
    const val TRACE_HOST = "www.cloudflare.com"
    const val TRACE_PORT = 80
    const val TRACE_PATH = "/cdn-cgi/trace"

    data class Result(val ok: Boolean, val code: String?, val detail: String, val ms: Long, val ip: String? = null, val loc: String? = null) {
        fun toMap(): Map<String, Any?> = linkedMapOf(
            "ok" to ok, "code" to code, "kind" to code?.let(FoxEngineAdapter::kindOf),
            "message" to detail.take(200), "pingMs" to ms, "ip" to ip, "loc" to loc,
        )
    }

    private fun readFully(i: InputStream, n: Int): ByteArray {
        val b = ByteArray(n)
        var off = 0
        while (off < n) {
            val r = i.read(b, off, n - off)
            if (r < 0) throw java.io.EOFException("socks: closed after $off/$n bytes")
            off += r
        }
        return b
    }

    /// SOCKS5 greeting (method 0x02 only) + RFC 1929 + CONNECT. Returns the
    /// REP byte (0 = success) or throws on a protocol violation.
    internal fun handshake(i: InputStream, o: OutputStream, user: String, pass: String, host: String, port: Int): Int {
        o.write(byteArrayOf(5, 1, 2)); o.flush()
        val m = readFully(i, 2)
        if (m[0].toInt() != 5 || m[1].toInt() != 2) return -1 // auth method refused
        val u = user.toByteArray(Charsets.US_ASCII)
        val p = pass.toByteArray(Charsets.US_ASCII)
        require(u.size in 1..255 && p.size in 1..255)
        o.write(byteArrayOf(1, u.size.toByte()) + u + byteArrayOf(p.size.toByte()) + p); o.flush()
        val a = readFully(i, 2)
        if (a[1].toInt() != 0) return -2 // auth failed
        val h = host.toByteArray(Charsets.US_ASCII)
        o.write(byteArrayOf(5, 1, 0, 3, h.size.toByte()) + h + byteArrayOf((port shr 8).toByte(), port.toByte())); o.flush()
        val head = readFully(i, 4)
        val rep = head[1].toInt() and 0xff
        val addrLen = when (head[3].toInt()) {
            1 -> 4
            4 -> 16
            3 -> readFully(i, 1)[0].toInt() and 0xff
            else -> 0
        }
        readFully(i, addrLen + 2)
        return rep
    }

    fun parseTrace(body: String): Pair<String?, String?> {
        var ip: String? = null
        var loc: String? = null
        for (line in body.lineSequence()) {
            if (line.startsWith("ip=")) ip = line.substring(3).trim().take(64)
            if (line.startsWith("loc=")) loc = line.substring(4).trim().take(8)
        }
        return ip to loc
    }

    fun run(port: Int, user: String, pass: String, timeoutMs: Int = 15_000, host: String = TRACE_HOST, dport: Int = TRACE_PORT, now: () -> Long = System::currentTimeMillis): Result {
        val t0 = now()
        return try {
            Socket().use { s ->
                s.soTimeout = timeoutMs
                s.connect(InetSocketAddress("127.0.0.1", port), timeoutMs)
                val i = s.getInputStream()
                val o = s.getOutputStream()
                when (val rep = handshake(i, o, user, pass, host, dport)) {
                    0 -> Unit
                    -1 -> return Result(false, FoxFailurePolicy.E_STATE, "the Fox listener refused RFC 1929", now() - t0)
                    -2 -> return Result(false, FoxFailurePolicy.E_STATE, "the Fox listener rejected the session credentials", now() - t0)
                    else -> return Result(false, FoxFailurePolicy.E_UPSTREAM, "SOCKS CONNECT through Fox failed (REP $rep)", now() - t0)
                }
                o.write("GET $TRACE_PATH HTTP/1.1\r\nHost: $host\r\nUser-Agent: aethone-probe\r\nConnection: close\r\n\r\n".toByteArray(Charsets.US_ASCII))
                o.flush()
                val body = i.readBytes().toString(Charsets.ISO_8859_1).take(8192)
                if (!body.startsWith("HTTP/")) return Result(false, FoxFailurePolicy.E_UPSTREAM, "no HTTP answer through Fox", now() - t0)
                val (ip, loc) = parseTrace(body)
                Result(true, null, body.lineSequence().first().take(64), now() - t0, ip, loc)
            }
        } catch (e: java.net.SocketTimeoutException) {
            Result(false, FoxFailurePolicy.E_NET_TIMEOUT, "probe through Fox timed out", now() - t0)
        } catch (e: java.io.IOException) {
            Result(false, FoxFailurePolicy.E_UPSTREAM, "probe through Fox: ${e.javaClass.simpleName}", now() - t0)
        }
    }
}
