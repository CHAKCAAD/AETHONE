package com.chakcaad.aethone.fox

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import com.chakcaad.aethone.shield.MiniJson
import java.io.InputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException

/// Fox Milestone-1 proof-of-concept driver — DEBUG SOURCE SET ONLY.
///
/// No user-visible UI. Same three locks as shield/DeviceTestReceiver:
///  * exported only with android:permission="android.permission.DUMP"
///    (adb shell holds it; ordinary apps cannot get it);
///  * inert unless system property `debug.aethone.foxpoc` is `1`;
///  * exists only in the debug (DA) build.
///
/// adb shell setprop debug.aethone.foxpoc 1
/// adb shell am broadcast -a com.chakcaad.aethone.FOX_POC -n com.chakcaad.aethone.da/com.chakcaad.aethone.fox.FoxPocReceiver --es cmd <cmd> [extras]
///
/// cmd: enable | disable | core (bundled library: path, size, sha256, abi) |
///      migrate (M3 legacy dynamic-store migration report) |
///      load | start [--ei port 1824 (FoxSession.FOX_SOCKS_PORT, the default) | 0] | status | probe [--es host H --ei dport 80] |
///      stop | shutdown | health | state | link | guard (M4.3: FoxPortGuard record, no IPC) |
///      concurrent [--ei n 8] (n parallel status calls on one started session) |
///      clearhold (clear the crash-loop hold of this app build) |
///      [--es nonce N on any cmd: RESULT line carries n=N (P1.5 harness)] |
///      ping (receiver alive + pid/importance/standby bucket/uid_blocked, no side effects) |
///      bindinfo (component, manifest registration, caller state, :fox pids) |
///      netdiag [--es host H] (this UID's network: DNS, TCP 443, blocked/foreground state)
/// Output: logcat tag AethoneFoxPoc, one line `RESULT <cmd> <json>` per command.
class FoxPocReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION = "com.chakcaad.aethone.FOX_POC"
        private const val TAG = "AethoneFoxPoc"
        @Volatile private var client: FoxCoreClient? = null

        /// Process state the acceptance harness gates on (P1.4): importance
        /// 100 = foreground; standby bucket; this UID blocked from network.
        fun procState(app: Context): Map<String, Any?> {
            val imp = runCatching { android.app.ActivityManager.RunningAppProcessInfo().also { android.app.ActivityManager.getMyMemoryState(it) }.importance }.getOrNull()
            val bucket = if (android.os.Build.VERSION.SDK_INT >= 28) runCatching { app.getSystemService(android.app.usage.UsageStatsManager::class.java)?.appStandbyBucket }.getOrNull() else null
            return linkedMapOf(
                "pid" to android.os.Process.myPid().toLong(), "importance" to imp?.toLong(), "standby_bucket" to bucket?.toLong(),
                "uid_blocked" to FoxNetDiag.blockedNow(app.getSystemService(android.net.ConnectivityManager::class.java)),
            )
        }

        /// P1.5: optional per-broadcast nonce (`--es nonce N`, harness only).
        /// The line becomes `RESULT <cmd> n=<N> <json>`, so the harness finds
        /// ITS reply without `logcat -c` (which wiped the system_server/ROM
        /// evidence in P1.4). Without a nonce the format is unchanged (fox-poc.sh).
        private val nonce = ThreadLocal<String?>()

        fun result(cmd: String, v: Any?) {
            val n = nonce.get()
            Log.i(TAG, if (n != null) "RESULT $cmd n=$n ${MiniJson.write(v)}" else "RESULT $cmd ${MiniJson.write(v)}")
        }

        /// Accepts only a short [A-Za-z0-9_-] token (it is echoed into logcat).
        fun cleanNonce(raw: String?): String? = raw?.takeIf { it.length in 1..40 && it.all { c -> c.isLetterOrDigit() || c == '_' || c == '-' } }

        private fun enabledByProperty(): Boolean = try {
            val p = Runtime.getRuntime().exec(arrayOf("getprop", "debug.aethone.foxpoc"))
            val v = p.inputStream.bufferedReader().readText().trim()
            p.waitFor()
            v == "1"
        } catch (_: Throwable) {
            false
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION) return
        val pending = goAsync()
        val app = context.applicationContext
        val cmd = intent.getStringExtra("cmd") ?: ""
        val n = cleanNonce(intent.getStringExtra("nonce"))
        Thread({
            nonce.set(n)
            try {
                if (!enabledByProperty()) {
                    result("disabled", mapOf("cmd" to cmd, "why" to "debug.aethone.foxpoc != 1"))
                    return@Thread
                }
                run(app, cmd, intent)
            } catch (t: Throwable) {
                result(cmd, mapOf("ok" to false, "error" to "${t.javaClass.simpleName}: ${FoxRedact.json(t.message)}")) // M4.3 C3: never log a credential
            } finally {
                pending.finish()
            }
        }, "fox-poc").start()
    }

    private fun client(app: Context): FoxCoreClient = client ?: FoxCoreClient(app).also { client = it }

    /// M3.2: the receiver keeps NO session of its own; the client owns the
    /// one started session (with the port the core really bound) and drops
    /// it when :fox dies, stops or retires.
    private val session: FoxSession? get() = client?.activeSession

    /// M4.3 C1: + the Family Shield guard record of the Fox port (FoxPortGuard).
    private fun sessionMap(): Map<String, Any?> = session.let { s ->
        linkedMapOf("session_port" to s?.boundPort?.toLong(), "session_requested_port" to s?.port?.toLong(), "guard" to FoxPortGuard.snapshot().toMap())
    }

    private fun reply(r: FoxCoreClient.Reply) = linkedMapOf("ok" to r.ok, "pid" to r.pid.toLong(), "json" to FoxRedact.json(r.json), "error" to FoxRedact.json(r.error)) // M4 S2: never log a credential

    private fun run(app: Context, cmd: String, intent: Intent) {
        when (cmd) {
            "ping" -> result(cmd, linkedMapOf<String, Any?>("ok" to true) + procState(app))
            // P1.4 (A10): exact component, manifest registration, caller state, :fox pids.
            "bindinfo" -> result(cmd, linkedMapOf<String, Any?>("ok" to true, "diag" to client(app).bindDiagnostics(), "last_bind" to client(app).lastBind?.toString()) + procState(app))
            "netdiag" -> {
                val f = FoxNetDiag.collect(app, intent.getStringExtra("host") ?: "github.com")
                val v = FoxNetVerdict.of(f)
                result(cmd, linkedMapOf<String, Any?>("ok" to (v == FoxNetVerdict.OK), "verdict" to v, "hints" to FoxNetVerdict.hints(f)) + f.toMap())
            }
            "enable" -> result(cmd, mapOf("ok" to FoxFeature.setEnabled(app, true), "enabled" to FoxFeature.enabled(app)))
            "disable" -> {
                client?.let { runCatching { it.shutdown() } }
                FoxFeature.setEnabled(app, false)
                result(cmd, mapOf("ok" to true, "enabled" to FoxFeature.enabled(app)))
            }
            // M3: the bundled library as this install sees it (read in the
            // MAIN process; nothing is loaded here).
            "core" -> result(cmd, coreInfo(app))
            "migrate" -> {
                val c = client(app) // runs the once-per-process migration
                result(cmd, linkedMapOf("ok" to (c.migration != null), "report" to c.migration?.toMap(), "legacy" to legacyFiles(app)))
            }
            "health" -> {
                val c = client(app)
                val t0 = System.currentTimeMillis()
                val r = c.healthCheck()
                result(cmd, reply(r) + ("ms" to (System.currentTimeMillis() - t0)) + ("health" to healthMap(c)))
            }
            "clearhold" -> {
                val c = client(app)
                c.health.clearHold()
                result(cmd, mapOf("ok" to true, "health" to healthMap(c)))
            }
            "load" -> {
                val c = client(app)
                if (!c.bind()) return result(cmd, mapOf("ok" to false, "error" to c.bindError()))
                val r = c.load()
                result(cmd, reply(r) + ("main_pid" to android.os.Process.myPid().toLong()) + ("link" to c.state().name))
            }
            "start" -> {
                val c = client(app)
                if (!c.bind()) return result(cmd, mapOf("ok" to false, "error" to c.bindError()))
                // M3.2: start binds, loads when this :fox has not loaded the
                // core yet (fresh process), starts, and resolves the bound
                // port (port 0 = ephemeral) — no separate "load" needed.
                val r = c.start(FoxSession.create(intent.getIntExtra("port", FoxSession.FOX_SOCKS_PORT)))
                result(cmd, reply(r) + sessionMap() + ("link" to c.state().name))
            }
            "status" -> result(cmd, reply(client(app).status()) + sessionMap())
            "concurrent" -> result(cmd, concurrent(app, intent.getIntExtra("n", 8).coerceIn(2, 32)))
            "stop" -> {
                result(cmd, reply(client(app).stop()) + sessionMap())
            }
            // M4.3 C1: the guard record + the session, no IPC (e.g. after :fox was killed)
            "guard" -> result(cmd, linkedMapOf<String, Any?>("ok" to true, "link" to client(app).state().name) + sessionMap())
            "shutdown" -> {
                val c = client(app)
                val r = c.shutdown()
                // P1.5: did the retired :fox really exit (bounded wait)?
                result(cmd, reply(r) + ("retired_gone" to c.lastRetireGone) + sessionMap())
            }
            "probe" -> {
                val s = session ?: return result(cmd, mapOf("ok" to false, "error" to "no session (never started, stopped, or :fox ended); run start", "link" to client(app).state().name))
                val host = intent.getStringExtra("host") ?: "example.com"
                val dport = intent.getIntExtra("dport", 80)
                result(cmd, try {
                    probe(s, host, dport)
                } catch (e: java.io.IOException) {
                    // Refused = nothing listening; timeout on LOOPBACK = packets
                    // dropped (the listener cannot be "slow" to SYN-ACK).
                    val f = FoxNetDiag.collect(app, host)
                    linkedMapOf<String, Any?>(
                        "ok" to false,
                        "error" to "${if (e is SocketTimeoutException) "LOOPBACK_TIMEOUT" else if (e is java.net.ConnectException) "LOOPBACK_REFUSED" else "IO"}: ${e.javaClass.simpleName}: ${e.message}",
                        "net_verdict" to FoxNetVerdict.of(f), "net_hints" to FoxNetVerdict.hints(f),
                        "uid_blocked" to f.uidBlocked, "importance" to f.importance?.toLong(),
                    )
                })
            }
            "link" -> result(cmd, mapOf("state" to client(app).state().name, "connected" to client(app).isConnected()))
            "state" -> {
                val c = client(app)
                result(
                    cmd,
                    linkedMapOf(
                        "enabled" to FoxFeature.enabled(app), "debuggable" to FoxFeature.debuggable(app),
                        "release_ready" to FoxBundledCore.RELEASE_READY, "core" to coreInfo(app),
                        "health" to healthMap(c), "legacy" to legacyFiles(app), "link" to c.state().name,
                    ),
                )
            }
            else -> result(cmd, mapOf("ok" to false, "error" to "unknown cmd"))
        }
    }

    private fun coreInfo(app: Context): Map<String, Any?> = when (val l = FoxBundledCore.locate(app.applicationInfo.nativeLibraryDir)) {
        is FoxBundledCore.Located.Missing -> linkedMapOf("ok" to false, "error" to "${FoxFailurePolicy.E_NO_CORE}: ${l.detail}")
        is FoxBundledCore.Located.Present -> linkedMapOf(
            "ok" to true, "path" to l.file.absolutePath, "size" to l.file.length(),
            "sha256" to runCatching { FoxBytes.hex(java.security.MessageDigest.getInstance("SHA-256").digest(l.file.readBytes())) }.getOrNull(),
            "writable_by_app" to l.file.canWrite(), "abi" to (android.os.Build.SUPPORTED_ABIS.firstOrNull() ?: ""),
            "expected_version" to FoxBundledCore.EXPECTED_VERSION, "expected_api" to FoxBundledCore.EXPECTED_CORE_API.toLong(),
        )
    }

    private fun healthMap(c: FoxCoreClient): Map<String, Any?> = c.health.record().let {
        linkedMapOf("key" to it.key, "load_failures" to it.loadFailures.toLong(), "crashes" to it.crashes.toLong(), "held" to it.held, "healthy_checks" to it.healthyChecks.toLong())
    }

    /// The fox store dir as it is now (names + sizes, never contents).
    private fun legacyFiles(app: Context): List<String> {
        val root = FoxFeature.storeRoot(app)
        return root.walkTopDown().filter { it != root }.map { "${it.relativeTo(root).path}${if (it.isDirectory) "/" else " ${it.length()}"}" }.toList()
    }

    /// [n] status calls from [n] threads at once on the CURRENT session:
    /// FoxCoreClient serialises them (one in flight); every call must answer
    /// OK from the SAME :fox pid (no second process, no lost reply).
    private fun concurrent(app: Context, n: Int): Map<String, Any?> {
        val c = client(app)
        if (session == null) return mapOf("ok" to false, "error" to "no session; run start")
        val replies = java.util.Collections.synchronizedList(ArrayList<FoxCoreClient.Reply>())
        val gate = java.util.concurrent.CountDownLatch(1)
        val t0 = System.currentTimeMillis()
        val threads = (1..n).map { Thread({ gate.await(); replies += c.status() }, "fox-conc-$it").apply { start() } }
        gate.countDown()
        threads.forEach { it.join(30_000) }
        val pids = replies.map { it.pid }.toSet()
        val ok = replies.size == n && replies.all { it.ok } && pids.size == 1
        return linkedMapOf(
            "ok" to ok, "n" to n.toLong(), "answered" to replies.size.toLong(), "ok_count" to replies.count { it.ok }.toLong(),
            "pids" to pids.map { it.toLong() }, "errors" to replies.mapNotNull { it.error }.distinct(), "ms" to (System.currentTimeMillis() - t0),
        )
    }

    private fun readN(ins: InputStream, n: Int): ByteArray {
        val b = ByteArray(n)
        var o = 0
        while (o < n) {
            val r = ins.read(b, o, n - o)
            if (r < 0) throw java.io.EOFException("eof after $o of $n")
            o += r
        }
        return b
    }

    /// From the MAIN process through the core's listener in :fox:
    /// (1) no-auth offer must be refused, (2) UDP ASSOCIATE must get 0x07,
    /// (3) authenticated CONNECT + HTTP/1.0 GET must return a status line.
    private fun probe(s: FoxSession, host: String, dport: Int): Map<String, Any?> {
        val out = linkedMapOf<String, Any?>()
        fun sock() = Socket().apply { soTimeout = 10_000; connect(InetSocketAddress("127.0.0.1", s.endpointPort()), 3_000) }
        fun auth(k: Socket) {
            k.getOutputStream().write(byteArrayOf(5, 1, 2))
            val m = readN(k.getInputStream(), 2)
            check(m[1].toInt() == 2) { "method ${m[1]}" }
            val u = s.username.toByteArray()
            val p = s.password.toByteArray()
            k.getOutputStream().write(byteArrayOf(1, u.size.toByte()) + u + byteArrayOf(p.size.toByte()) + p)
            check(readN(k.getInputStream(), 2)[1].toInt() == 0) { "auth refused" }
        }
        sock().use { k ->
            k.getOutputStream().write(byteArrayOf(5, 1, 0))
            out["noauth_refused"] = readN(k.getInputStream(), 2)[1].toInt() and 0xFF == 0xFF
        }
        sock().use { k ->
            auth(k)
            k.getOutputStream().write(byteArrayOf(5, 3, 0, 1, 0, 0, 0, 0, 0, 0))
            out["udp_rep"] = readN(k.getInputStream(), 10)[1].toLong()
        }
        sock().use { k ->
            auth(k)
            val h = host.toByteArray()
            k.getOutputStream().write(byteArrayOf(5, 1, 0, 3, h.size.toByte()) + h + byteArrayOf((dport shr 8).toByte(), dport.toByte()))
            val rep = readN(k.getInputStream(), 10)[1].toInt()
            out["connect_rep"] = rep.toLong()
            if (rep == 0) {
                k.getOutputStream().write("GET / HTTP/1.0\r\nHost: $host\r\nUser-Agent: aethone-fox-poc\r\n\r\n".toByteArray())
                out["http_status_line"] = k.getInputStream().bufferedReader().readLine()
            }
        }
        out["port"] = s.endpointPort().toLong()
        out["ok"] = out["noauth_refused"] == true && out["udp_rep"] == 7L && (out["http_status_line"] as? String)?.startsWith("HTTP/") == true
        return out
    }
}
