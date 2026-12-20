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
import java.net.URL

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
/// cmd: enable | disable | install [--es manifest_url U --es sig_url U] |
///      load | start [--ei port 1823] | status | probe [--es host H --ei dport 80] |
///      stop | shutdown | health | rollback | state | link | remove |
///      [--es nonce N on any cmd: RESULT line carries n=N (P1.5 harness)] |
///      ping (receiver alive + pid/importance/standby bucket/uid_blocked, no side effects) |
///      bindinfo (component, manifest registration, caller state, :fox pids) |
///      netdiag [--es manifest_url U] (this UID's network: DNS, TCP 443, real
///        downloader HTTPS fetch + redirect chain, blocked/foreground state) |
///      discard (retire the local active copy like an integrity failure:
///        trust state kept, nothing rejected)
/// Output: logcat tag AethoneFoxPoc, one line `RESULT <cmd> <json>` per command.
class FoxPocReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION = "com.chakcaad.aethone.FOX_POC"
        private const val TAG = "AethoneFoxPoc"
        @Volatile private var client: FoxCoreClient? = null
        @Volatile private var session: FoxSession? = null
        private val NET_KINDS = setOf(
            FoxDownloadException.Kind.DNS, FoxDownloadException.Kind.CONNECT_REFUSED,
            FoxDownloadException.Kind.CONNECT_TIMEOUT, FoxDownloadException.Kind.NETWORK, FoxDownloadException.Kind.TLS,
            FoxDownloadException.Kind.NO_NETWORK, FoxDownloadException.Kind.UID_BLOCKED,
        )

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
                result(cmd, mapOf("ok" to false, "error" to "${t.javaClass.simpleName}: ${t.message}"))
            } finally {
                pending.finish()
            }
        }, "fox-poc").start()
    }

    private fun client(app: Context): FoxCoreClient = client ?: FoxCoreClient(app).also { client = it }

    private fun reply(r: FoxCoreClient.Reply) = linkedMapOf("ok" to r.ok, "pid" to r.pid.toLong(), "json" to r.json, "error" to r.error)

    private fun run(app: Context, cmd: String, intent: Intent) {
        val store = FoxFeature.store(app)
        when (cmd) {
            "ping" -> result(cmd, linkedMapOf<String, Any?>("ok" to true) + procState(app))
            // P1.4 (A10): exact component, manifest registration, caller state, :fox pids.
            "bindinfo" -> result(cmd, linkedMapOf<String, Any?>("ok" to true, "diag" to client(app).bindDiagnostics(), "last_bind" to client(app).lastBind?.toString()) + procState(app))
            "netdiag" -> {
                val mUrl = intent.getStringExtra("manifest_url") ?: "${FoxDebugKeys.POC_BASE}/fox-manifest.json"
                val f = FoxNetDiag.collect(app, URL(mUrl).host, mUrl)
                val v = FoxNetVerdict.of(f)
                result(cmd, linkedMapOf<String, Any?>("ok" to (v == FoxNetVerdict.OK), "verdict" to v, "hints" to FoxNetVerdict.hints(f)) + f.toMap())
            }
            "discard" -> result(cmd, mapOf("ok" to store.discardLocalCopy(), "active" to store.active()?.toMap(), "trust" to store.trustState().toString()))
            "enable" -> result(cmd, mapOf("ok" to FoxFeature.setEnabled(app, true), "enabled" to FoxFeature.enabled(app)))
            "disable" -> {
                client?.let { runCatching { it.shutdown() } }
                FoxFeature.setEnabled(app, false)
                result(cmd, mapOf("ok" to true, "enabled" to FoxFeature.enabled(app)))
            }
            "install" -> {
                if (!FoxFeature.enabled(app)) return result(cmd, mapOf("ok" to false, "error" to "feature disabled"))
                val mUrl = intent.getStringExtra("manifest_url") ?: "${FoxDebugKeys.POC_BASE}/fox-manifest.json"
                val sUrl = intent.getStringExtra("sig_url") ?: "${FoxDebugKeys.POC_BASE}/fox-manifest.json.sig"
                val verifier = FoxManifestVerifier(FoxDebugKeys.TEST, FoxPinnedKeys.REVOKED, FoxPinnedKeys.SUPPORTED_CORE_API)
                val pipeline = FoxCorePipeline(store, verifier, FoxCoreDownloader(netGate = FoxNetGate.android(app)))
                val before = procState(app)
                val device = FoxFeature.device(app)
                val connected = session != null
                val t0 = System.currentTimeMillis()
                val out = try {
                    pipeline.run(mUrl, sUrl, device, { connected })
                } catch (e: FoxDownloadException) {
                    // Distinct cause (DNS / refused / timeout / TLS / HTTP / policy /
                    // hash) plus what this UID's network looks like right now.
                    val f = if (e.kind in NET_KINDS) FoxNetDiag.collect(app, URL(mUrl).host) else null
                    return result(cmd, linkedMapOf<String, Any?>(
                        "ok" to false, "error" to "FoxDownloadException(${e.kind}): ${e.message}", "proc_before" to before,
                        "net_verdict" to f?.let { FoxNetVerdict.of(it) }, "net_hints" to f?.let { FoxNetVerdict.hints(it) },
                        "net" to f?.toMap(),
                    ))
                }
                result(cmd, linkedMapOf("ok" to true, "outcome" to out.toString(), "ms" to (System.currentTimeMillis() - t0), "device" to device.toString(), "proc_before" to before))
            }
            "health" -> result(cmd, reply(client(app).healthCheck(store)) + ("store_active" to store.active()?.toMap()))
            "load" -> {
                val c = client(app)
                if (!c.bind()) return result(cmd, mapOf("ok" to false, "error" to c.bindError()))
                val r = c.load()
                result(cmd, reply(r) + ("main_pid" to android.os.Process.myPid().toLong()) + ("link" to c.state().name))
            }
            "start" -> {
                val c = client(app)
                if (!c.bind()) return result(cmd, mapOf("ok" to false, "error" to c.bindError()))
                val s = FoxSession.create(intent.getIntExtra("port", FoxSession.FOX_SOCKS_PORT))
                val r = c.start(s)
                if (r.ok) session = s
                result(cmd, reply(r))
            }
            "status" -> result(cmd, reply(client(app).status()))
            "stop" -> {
                val r = client(app).stop()
                session = null
                result(cmd, reply(r))
            }
            "shutdown" -> {
                val c = client(app)
                val r = c.shutdown()
                session = null
                // P1.5: did the retired :fox really exit (bounded wait)?
                result(cmd, reply(r) + ("retired_gone" to c.lastRetireGone))
            }
            "probe" -> {
                val s = session ?: return result(cmd, mapOf("ok" to false, "error" to "no session; run start"))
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
            "rollback" -> result(cmd, mapOf("ok" to true, "restored" to store.rollback()?.toMap(), "staged_again" to store.pending()?.toMap()))
            // Device acceptance: drop every downloaded core but KEEP the trust
            // state (max_serial floor, revoked keys, rejections). M2.0b: before,
            // this deleted the whole store root and reset max_serial to 0.
            "remove" -> {
                client?.let { runCatching { it.shutdown() } }
                session = null
                val ok = runCatching { store.removeAllCores() }.isSuccess
                result(
                    cmd,
                    linkedMapOf(
                        "ok" to ok, "store_exists" to FoxFeature.storeRoot(app).exists(), "cores_present" to store.coresPresent(),
                        "active" to store.active()?.toMap(), "trust" to store.trustState().toString(),
                    ),
                )
            }
            "link" -> result(cmd, mapOf("state" to client(app).state().name, "connected" to client(app).isConnected()))
            "state" -> result(
                cmd,
                linkedMapOf(
                    "enabled" to FoxFeature.enabled(app), "active" to store.active()?.toMap(), "previous" to store.previous()?.toMap(),
                    "pending" to store.pending()?.toMap(), "trust" to store.trustState().toString(),
                    "active_verifies" to (store.activeForLoad() != null),
                    "load_check" to store.verifyForLoad().toString(),
                    "active_read_only" to store.active()?.let { !store.fileOf(it).canWrite() },
                ),
            )
            else -> result(cmd, mapOf("ok" to false, "error" to "unknown cmd"))
        }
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
        fun sock() = Socket().apply { soTimeout = 10_000; connect(InetSocketAddress("127.0.0.1", s.port), 3_000) }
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
        out["ok"] = out["noauth_refused"] == true && out["udp_rep"] == 7L && (out["http_status_line"] as? String)?.startsWith("HTTP/") == true
        return out
    }
}
