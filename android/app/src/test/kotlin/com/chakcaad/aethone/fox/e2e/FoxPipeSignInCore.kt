package com.chakcaad.aethone.fox.e2e

import com.chakcaad.aethone.fox.FoxAckReply
import com.chakcaad.aethone.fox.FoxAckRequest
import com.chakcaad.aethone.fox.FoxCoreStatus
import com.chakcaad.aethone.fox.FoxEndSessionReply
import com.chakcaad.aethone.fox.FoxEndSessionRequest
import com.chakcaad.aethone.fox.FoxExchangeReply
import com.chakcaad.aethone.fox.FoxExchangeRequest
import com.chakcaad.aethone.fox.FoxFailurePolicy
import com.chakcaad.aethone.fox.FoxSignInCore
import com.chakcaad.aethone.fox.FoxTakenCredential
import com.chakcaad.aethone.shield.MiniJson
import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread

/// M4.6.2 HOST mock end-to-end — the main-process side of the ":fox" link.
///
/// Implements [FoxSignInCore] the way FoxCoreClient + FoxCoreClientSignInCore
/// do, over a pipe to a [FoxHostFoxProcess] child JVM instead of a Messenger:
///  * status() binds (spawns the child when it is dead) and LOADs the core
///    first, like FoxCoreClientSignInCore.status();
///  * exchange/end are refused locally unless the loaded core's own Status
///    reported session_exchange + session_end + credential_ack and no session
///    runs (FoxLink.signInRefusal), so they never reach an incapable core;
///  * a call that times out marks the link unresponsive and KILLS the child
///    (FoxLink UNRESPONSIVE → :fox restart), a dead child is E_IPC — both map
///    to the same failed replies FoxCoreClient returns.
/// Timeouts are FoxCoreClient's (exchange 125 s + wait_ms, end 20 s, ack 5 s)
/// unless a test shortens [exchangeTimeoutMs] for the timeout rows.
class FoxPipeSignInCore(
    private val hostLib: File,
    private val classPath: String,
    private val childLog: File,
    var exchangeTimeoutMs: Long = 125_000,
    private val pinDirProp: String? = null,
) : FoxSignInCore, AutoCloseable {
    private class Pending(val latch: CountDownLatch = CountDownLatch(1)) { @Volatile var reply: Map<*, *>? = null }

    private var proc: Process? = null
    private var writer: OutputStreamWriter? = null
    private val pending = ConcurrentHashMap<Long, Pending>()
    private val ids = AtomicLong(1)
    @Volatile private var lastStatus: FoxCoreStatus? = null
    val calls = mutableListOf<String>() // op names only (never a request)
    var spawns = 0
        private set
    var lastLoad: Map<*, *>? = null
        private set

    /// Test hooks: run before forwarding an op (crash injection).
    var beforeOp: ((String) -> Unit)? = null

    @Synchronized
    fun alive(): Boolean = proc?.isAlive == true

    @Synchronized
    fun pid(): Long = (lastLoad?.get("pid") as? Long) ?: -1

    @Synchronized
    private fun spawn() {
        val java = File(System.getProperty("java.home"), "bin/java").path
        val cmd = mutableListOf(java, "-Xmx256m", "-Dfox.hostlib=${hostLib.absolutePath}", "-cp", classPath, "com.chakcaad.aethone.fox.e2e.FoxHostFoxProcess")
        val pb = ProcessBuilder(cmd).redirectError(ProcessBuilder.Redirect.appendTo(childLog))
        val p = pb.start()
        proc = p
        writer = OutputStreamWriter(p.outputStream, Charsets.UTF_8)
        spawns++
        val r = BufferedReader(InputStreamReader(p.inputStream, Charsets.UTF_8))
        thread(isDaemon = true, name = "fox-pipe-reader") {
            try {
                while (true) {
                    val line = r.readLine() ?: break
                    val m = try { MiniJson.parse(line, 2) as? Map<*, *> } catch (_: Exception) { null } ?: continue
                    val id = m["id"] as? Long ?: continue
                    pending.remove(id)?.let { it.reply = m; it.latch.countDown() }
                }
            } catch (_: Exception) {
            }
            // EOF: the child died — fail every waiter (E_IPC)
            for ((k, v) in pending) { pending.remove(k); v.latch.countDown() }
        }
    }

    /// Kills the :fox stand-in (SIGKILL: no cleanup runs, like an OOM kill).
    @Synchronized
    fun kill() {
        proc?.let { it.destroyForcibly(); it.waitFor(5, TimeUnit.SECONDS) }
        proc = null
        lastStatus = null
        lastLoad = null
    }

    private data class R(val ok: Boolean, val json: String?, val error: String?)

    private fun call(op: String, req: String? = null, timeoutMs: Long = 15_000, race: Boolean = false): R {
        beforeOp?.invoke(op)
        val w: OutputStreamWriter
        val p = Pending()
        val id = ids.getAndIncrement()
        synchronized(this) {
            if (!alive()) return R(false, null, "${FoxFailurePolicy.E_IPC}: :fox not bound")
            w = writer!!
            calls += op
            pending[id] = p
            try {
                w.write(MiniJson.write(linkedMapOf<String, Any?>("id" to id, "op" to op, "req" to req, "race" to race)) + "\n")
                w.flush()
            } catch (e: Exception) {
                pending.remove(id)
                return R(false, null, "${FoxFailurePolicy.E_IPC}: link write failed")
            }
        }
        if (!p.latch.await(timeoutMs, TimeUnit.MILLISECONDS)) {
            pending.remove(id)
            kill() // FoxLink: UNRESPONSIVE → the :fox process is restarted
            return R(false, null, "${FoxFailurePolicy.E_IPC}: :fox unresponsive ($op timed out after $timeoutMs ms)")
        }
        val m = p.reply ?: return R(false, null, "${FoxFailurePolicy.E_IPC}: :fox died during $op")
        return R(m["ok"] == true, m["json"] as? String, m["error"] as? String)
    }

    /// Bind + LOAD when needed, then STATUS (FoxCoreClientSignInCore.status()).
    override fun status(): FoxCoreStatus? {
        synchronized(this) {
            if (!alive()) {
                spawn()
                lastLoad = null
            }
        }
        if (lastLoad == null) {
            val l = call("load")
            if (!l.ok || l.json == null) { loadError = l.error; return null }
            lastLoad = MiniJson.parse(l.json, 3) as? Map<*, *>
        }
        val r = call("status")
        val st = if (r.json == null) null else FoxCoreStatus.parse(r.json)
        lastStatus = st
        return st
    }

    var loadError: String? = null
        private set

    private fun signInRefusal(): String? {
        val st = lastStatus ?: return "${FoxFailurePolicy.E_IPC}: core not loaded in this :fox"
        if (!st.supportsBrowserSignIn) return "${FoxFailurePolicy.E_UNSUPPORTED}: core lacks session_exchange/session_end"
        if (st.running) return "${FoxFailurePolicy.E_STATE}: a Fox session is running"
        return null
    }

    override fun exchangeSession(req: FoxExchangeRequest): FoxExchangeReply {
        signInRefusal()?.let { return FoxExchangeReply.failed(it) }
        val r = call("exchange", req.toJson(), exchangeTimeoutMs + req.waitMs)
        if (r.json == null) return FoxExchangeReply.failed(r.error ?: "${FoxFailurePolicy.E_IPC}: no reply")
        return FoxExchangeReply.parse(r.json)
    }

    override fun endSession(req: FoxEndSessionRequest): FoxEndSessionReply {
        signInRefusal()?.let { return FoxEndSessionReply.failed(it) }
        val r = call("end", req.toJson(), 20_000)
        if (r.json == null) return FoxEndSessionReply.failed(r.error ?: "${FoxFailurePolicy.E_IPC}: no reply")
        return FoxEndSessionReply.parse(r.json)
    }

    override fun takeCredential(): FoxTakenCredential {
        if (lastStatus == null) return FoxTakenCredential.failed("${FoxFailurePolicy.E_IPC}: core not loaded in this :fox")
        val r = call("take")
        if (r.json == null) return FoxTakenCredential.failed(r.error ?: "${FoxFailurePolicy.E_IPC}: no reply")
        return FoxTakenCredential.parse(r.json)
    }

    override fun ackCredential(instance: String, gen: Long, drop: Boolean): FoxAckReply {
        if (lastStatus?.supportsCredentialAck != true) return FoxAckReply.failed("${FoxFailurePolicy.E_UNSUPPORTED}: no credential_ack")
        val r = call("ack", FoxAckRequest(instance, gen, drop).toJson(), 5_000)
        if (r.json == null) return FoxAckReply.failed(r.error ?: "${FoxFailurePolicy.E_IPC}: no reply")
        return FoxAckReply.parse(r.json)
    }

    // ---- session / raw ops used by the Session and data-plane rows ----
    fun start(configJson: String, timeoutMs: Long = 45_000, race: Boolean = false): Pair<Boolean, String?> =
        call("start", configJson, timeoutMs, race).let { (it.ok && com.chakcaad.aethone.fox.FoxIpc.coreReplyOk(it.json)) to (it.json ?: it.error) }

    fun stop(race: Boolean = false): String? = call("stop", null, 15_000, race).let { it.json ?: it.error }

    /// Raw exchange JSON (core-level rows), optionally on the child's race thread.
    fun rawExchange(reqJson: String, timeoutMs: Long = 60_000, race: Boolean = false): String? = call("exchange", reqJson, timeoutMs, race).let { it.json ?: it.error }

    fun rawStatus(): String? = call("status").json

    override fun close() {
        kill()
    }
}
