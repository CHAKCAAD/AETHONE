package com.chakcaad.aethone.fox

import java.io.BufferedOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import kotlin.concurrent.thread

/// Minimal loopback HTTP/1.1 server for unit tests, built only on java.net so it
/// compiles against the Android unit-test classpath (android.jar). The JDK's
/// com.sun.net.httpserver is NOT on that classpath (AGP compiles tests with
/// -no-jdk + android.jar), which is what broke android-debug.yml run 49978289913.
/// API mirrors the subset of HttpServer/HttpExchange the Fox tests use.
/// One request per connection; every response carries `Connection: close`.
class FoxTestHttpServer {
    private val ss = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    private val contexts = LinkedHashMap<String, (Exchange) -> Unit>()
    @Volatile private var running = false

    val port: Int get() = ss.localPort

    fun createContext(path: String, handler: (Exchange) -> Unit) {
        contexts[path] = handler
    }

    fun start() {
        running = true
        thread(isDaemon = true, name = "fox-test-http") {
            while (running) {
                val s = try { ss.accept() } catch (_: SocketException) { break }
                thread(isDaemon = true) { handle(s) }
            }
        }
    }

    fun stop() {
        running = false
        try { ss.close() } catch (_: Exception) {}
    }

    private fun handle(s: Socket) {
        try {
            s.soTimeout = 10_000
            val input = s.getInputStream()
            val requestLine = readLine(input) ?: return
            val headers = Headers()
            while (true) {
                val line = readLine(input) ?: break
                if (line.isEmpty()) break
                val i = line.indexOf(':')
                if (i > 0) headers.add(line.substring(0, i).trim(), line.substring(i + 1).trim())
            }
            val target = requestLine.split(' ').getOrNull(1) ?: "/"
            val path = target.substringBefore('?')
            val ex = Exchange(s, headers)
            // HttpServer semantics: longest matching context prefix wins.
            val h = contexts.entries.filter { path.startsWith(it.key) }.maxByOrNull { it.key.length }?.value
            if (h == null) { ex.sendResponseHeaders(404, -1); ex.close(); return }
            h(ex)
            ex.close()
        } catch (_: Exception) {
            try { s.close() } catch (_: Exception) {}
        }
    }

    private fun readLine(input: InputStream): String? {
        val sb = StringBuilder()
        while (true) {
            val b = input.read()
            if (b == -1) return if (sb.isEmpty()) null else sb.toString()
            if (b == '\n'.code) return sb.toString().trimEnd('\r')
            sb.append(b.toChar())
        }
    }

    class Headers {
        private val map = LinkedHashMap<String, MutableList<String>>()
        fun add(name: String, value: String) { map.getOrPut(name.lowercase()) { mutableListOf() }.add(value) }
        fun getFirst(name: String): String? = map[name.lowercase()]?.firstOrNull()
        internal fun forEach(f: (String, String) -> Unit) = map.forEach { (k, vs) -> vs.forEach { f(k, it) } }
    }

    class Exchange internal constructor(private val socket: Socket, val requestHeaders: Headers) {
        val responseHeaders = Headers()
        private val out = BufferedOutputStream(socket.getOutputStream())
        private var sent = false
        private var closed = false

        /// Same length convention as HttpExchange: >0 fixed Content-Length,
        /// -1 no body, 0 body of unknown length (delimited here by connection close).
        fun sendResponseHeaders(code: Int, length: Long) {
            check(!sent) { "headers already sent" }
            sent = true
            val sb = StringBuilder("HTTP/1.1 $code ${reason(code)}\r\n")
            responseHeaders.forEach { k, v -> sb.append(k).append(": ").append(v).append("\r\n") }
            when {
                length > 0 -> sb.append("Content-Length: ").append(length).append("\r\n")
                length < 0 -> sb.append("Content-Length: 0\r\n")
            }
            sb.append("Connection: close\r\n\r\n")
            out.write(sb.toString().toByteArray(Charsets.ISO_8859_1))
            out.flush()
        }

        val responseBody: OutputStream get() = out

        fun close() {
            if (closed) return
            closed = true
            try { out.flush() } catch (_: Exception) {}
            try { socket.close() } catch (_: Exception) {}
        }

        private fun reason(code: Int) = when (code) {
            200 -> "OK"; 206 -> "Partial Content"; 302 -> "Found"; 404 -> "Not Found"
            416 -> "Range Not Satisfiable"; else -> "Status"
        }
    }
}
