package com.chakcaad.aethone.fox

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock

/// Main-process client of [FoxCoreService] (":fox"). Blocking calls with
/// timeouts — never call from the main thread.
///
/// Lifecycle/bookkeeping lives in the pure [FoxLink] (unit-tested):
/// requests are serialised (one in flight), stale/foreign replies are
/// dropped, binder death (linkToDeath + onServiceDisconnected) fails the
/// in-flight request, a timeout marks the link UNRESPONSIVE (restart
/// required), and "connected" is only reported after start + a status that
/// shows the loopback listener up. Nothing here touches the VPN service or
/// any other protocol.
class FoxCoreClient(context: Context) {
    data class Reply(val ok: Boolean, val json: String?, val error: String?, val pid: Int, val serviceDied: Boolean = false)

    private val app = context.applicationContext
    private val link = FoxLink()
    private val callLock = ReentrantLock(true)
    private val replyThread = HandlerThread("fox-client").apply { start() }

    private class Slot(val o: FoxLink.Outstanding) {
        val latch = CountDownLatch(1)
        @Volatile var data: Bundle? = null
        @Volatile var died = false
    }

    @Volatile private var slot: Slot? = null
    @Volatile private var service: Messenger? = null
    @Volatile private var binder: IBinder? = null
    @Volatile private var bindLatch = CountDownLatch(1)
    @Volatile private var lastFoxPid = -1

    private val replyMessenger = Messenger(Handler(replyThread.looper) { m ->
        val s = slot
        val d = m.data
        if (s != null && d != null) {
            val inst = d.getLong(FoxIpc.KEY_INSTANCE, 0)
            if (link.onReply(m.arg2, m.arg1, m.what, inst) == FoxLink.ReplyVerdict.ACCEPT) {
                s.data = d
                s.latch.countDown()
            }
        }
        true
    })

    private val death = IBinder.DeathRecipient { onDied() }

    private fun onDied() {
        service = null
        binder = null
        link.onDisconnected()
        slot?.let { it.died = true; it.latch.countDown() }
    }

    private val conn = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, b: IBinder?) {
            if (b == null) {
                bindLatch.countDown()
                return
            }
            runCatching { b.linkToDeath(death, 0) }
            binder = b
            service = Messenger(b)
            bindLatch.countDown()
        }

        override fun onServiceDisconnected(name: ComponentName?) = onDied()

        override fun onBindingDied(name: ComponentName?) {
            onDied()
            runCatching { app.unbindService(this) }
            link.onUnbound()
        }

        override fun onNullBinding(name: ComponentName?) {
            link.onBindFailed() // feature disabled: service refused the bind
            bindLatch.countDown()
        }
    }

    fun state(): FoxLink.State = link.state

    /// True only when start succeeded and status confirmed the listener.
    fun isConnected(): Boolean = link.isConnected()

    fun bind(timeoutMs: Long = 5_000): Boolean {
        check(Looper.myLooper() != Looper.getMainLooper()) { "blocking call on main thread" }
        if (link.needsRestart()) restart()
        if (service != null && link.state != FoxLink.State.UNBOUND) return true
        if (!link.onBindRequested()) return service != null
        bindLatch = CountDownLatch(1)
        if (!app.bindService(Intent(app, FoxCoreService::class.java), conn, Context.BIND_AUTO_CREATE)) {
            link.onBindFailed()
            return false
        }
        bindLatch.await(timeoutMs, TimeUnit.MILLISECONDS)
        val s = service ?: run { link.onBindFailed(); return false }
        // Learn the :fox instance nonce with a raw PING (before generation 1).
        val inst = rawPing(s, timeoutMs) ?: run { unbind(); return false }
        link.onConnected(inst)
        return true
    }

    private fun rawPing(s: Messenger, timeoutMs: Long): Long? {
        val latch = CountDownLatch(1)
        var inst: Long? = null
        val h = Handler(replyThread.looper) { m ->
            if (m.what == FoxIpc.MSG_PING && m.arg1 == 0 && m.arg2 == 0) {
                inst = m.data?.getLong(FoxIpc.KEY_INSTANCE, 0)?.takeIf { it != 0L }
                lastFoxPid = m.data?.getInt(FoxIpc.KEY_PID, -1) ?: -1
                latch.countDown()
            }
            true
        }
        val m = Message.obtain(null, FoxIpc.MSG_PING, 0, 0)
        m.replyTo = Messenger(h)
        return try {
            s.send(m)
            if (latch.await(timeoutMs, TimeUnit.MILLISECONDS)) inst else null
        } catch (_: Exception) {
            null
        }
    }

    fun unbind() {
        binder?.let { b -> runCatching { b.unlinkToDeath(death, 0) } }
        runCatching { app.unbindService(conn) }
        service = null
        binder = null
        link.onUnbound()
    }

    /// Kill a dead/unresponsive :fox and start over (next [bind]).
    fun restart() {
        val pid = lastFoxPid
        unbind()
        if (pid > 0 && pid != android.os.Process.myPid()) android.os.Process.killProcess(pid) // same uid: allowed
    }

    fun close() {
        unbind()
        replyThread.quitSafely()
    }

    fun call(what: Int, data: Bundle? = null, timeoutMs: Long = 15_000): Reply {
        check(Looper.myLooper() != Looper.getMainLooper()) { "blocking call on main thread" }
        // Serialise: one request in flight; concurrent callers wait (bounded).
        if (!callLock.tryLock(timeoutMs, TimeUnit.MILLISECONDS)) return Reply(false, null, "${FoxFailurePolicy.E_IPC}: busy", -1)
        try {
            val s = service ?: return Reply(false, null, "${FoxFailurePolicy.E_IPC}: not bound", -1)
            val o = link.begin(what) ?: return Reply(false, null, "${FoxFailurePolicy.E_IPC}: refused in state ${link.state}", -1)
            val sl = Slot(o)
            slot = sl
            val m = Message.obtain(null, what, o.id, o.generation)
            m.replyTo = replyMessenger
            if (data != null) m.data = data
            try {
                s.send(m)
            } catch (e: Exception) {
                onDied()
                return Reply(false, null, "send failed: ${e.message}", -1, serviceDied = true)
            }
            if (!sl.latch.await(timeoutMs, TimeUnit.MILLISECONDS)) {
                link.onTimeout(o)
                return Reply(false, null, "timeout", -1)
            }
            if (sl.died) return Reply(false, null, "service died", -1, serviceDied = true)
            val b = sl.data ?: return Reply(false, null, "no reply", -1)
            val ok = b.getBoolean(FoxIpc.KEY_OK)
            val json = b.getString(FoxIpc.KEY_JSON)
            link.complete(o, ok, json)
            val pid = b.getInt(FoxIpc.KEY_PID, -1)
            if (pid > 0) lastFoxPid = pid
            return Reply(ok, json, b.getString(FoxIpc.KEY_ERROR), pid)
        } finally {
            slot = null
            callLock.unlock()
        }
    }

    fun load() = call(FoxIpc.MSG_LOAD)
    fun start(session: FoxSession) = call(FoxIpc.MSG_START, Bundle().apply { putString(FoxIpc.KEY_CONFIG, session.configJson()) })
    fun stop() = call(FoxIpc.MSG_STOP)
    fun status() = call(FoxIpc.MSG_STATUS)
    fun ping() = call(FoxIpc.MSG_PING)

    /// Ends the :fox process (the only way to unload a Go core). Graceful:
    /// the service closes the listener before it exits.
    fun shutdown(): Reply {
        val r = if (service != null) call(FoxIpc.MSG_SHUTDOWN, timeoutMs = 5_000) else Reply(true, null, null, -1)
        unbind()
        return r
    }

    /// Was the last :fox exit a native/Java crash? null = unknown (API < 30).
    private fun lastExitWasCrash(): Boolean? {
        if (Build.VERSION.SDK_INT < 30) return null
        val am = app.getSystemService(ActivityManager::class.java) ?: return null
        val pid = lastFoxPid
        val info = am.getHistoricalProcessExitReasons(app.packageName, 0, 5)
            .firstOrNull { it.processName.endsWith(":fox") && (pid <= 0 || it.pid == pid) } ?: return null
        return info.reason == ApplicationExitInfo.REASON_CRASH_NATIVE || info.reason == ApplicationExitInfo.REASON_CRASH
    }

    /// Health check of the ACTIVE core in a fresh :fox process: load (all load
    /// checks + System.load + api/version match), start a listener on an
    /// ephemeral loopback port with random credentials, confirm with status,
    /// stop, shut the process down. Success marks the store healthy; a
    /// failure is classified and handed to [FoxCoreStore.reportFailure]
    /// (FoxFailurePolicy) — no blanket blacklist.
    fun healthCheck(store: FoxCoreStore): Reply {
        if (service != null) shutdown()
        Thread.sleep(400) // let the old :fox process die before re-binding
        if (!bind()) return Reply(false, null, "${FoxFailurePolicy.E_IPC}: bind failed (feature disabled?)", -1)
        val steps = listOf(
            { load() },
            { start(FoxSession.create(port = 0)) },
            { status().let { if (it.ok && !FoxIpc.statusListening(it.json)) it.copy(ok = false, error = "${FoxFailurePolicy.E_LOAD}: listener not up") else it } },
            { stop() },
        )
        var last = Reply(false, null, "no steps", -1)
        for (s in steps) {
            last = s()
            if (!last.ok) break
        }
        if (last.serviceDied) Thread.sleep(300) // let the exit reason be recorded
        shutdown()
        if (last.ok) {
            store.markHealthy()
        } else {
            val failure = FoxFailurePolicy.classify(last.error, last.serviceDied, if (last.serviceDied) lastExitWasCrash() else null)
            if (failure != null) store.reportFailure(failure)
        }
        return last
    }
}
