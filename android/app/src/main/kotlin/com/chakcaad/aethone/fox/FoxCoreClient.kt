package com.chakcaad.aethone.fox

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/// Main-process client of [FoxCoreService] (":fox"). Blocking calls with
/// timeouts — never call from the main thread.
class FoxCoreClient(context: Context) {
    data class Reply(val ok: Boolean, val json: String?, val error: String?, val pid: Int)

    private val app = context.applicationContext
    private val replyThread = HandlerThread("fox-client").apply { start() }
    private val pending = ConcurrentHashMap<Int, Pair<CountDownLatch, Array<Bundle?>>>()
    private val ids = AtomicInteger(1)
    private val replyMessenger = Messenger(Handler(replyThread.looper) { m ->
        pending.remove(m.arg1)?.let { (latch, slot) -> slot[0] = m.data; latch.countDown() }
        true
    })
    @Volatile private var service: Messenger? = null
    @Volatile private var connected = CountDownLatch(1)

    private val conn = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            service = Messenger(binder)
            connected.countDown()
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            // :fox died (crash, kill, or SHUTDOWN). Fail everything in flight.
            service = null
            connected = CountDownLatch(1)
            pending.values.forEach { it.second[0] = null; it.first.countDown() }
            pending.clear()
        }

        override fun onNullBinding(name: ComponentName?) {
            connected.countDown() // feature disabled: service refused the bind
        }
    }

    fun bind(timeoutMs: Long = 5_000): Boolean {
        check(Looper.myLooper() != Looper.getMainLooper()) { "blocking call on main thread" }
        if (service != null) return true
        if (!app.bindService(Intent(app, FoxCoreService::class.java), conn, Context.BIND_AUTO_CREATE)) return false
        connected.await(timeoutMs, TimeUnit.MILLISECONDS)
        return service != null
    }

    fun unbind() {
        runCatching { app.unbindService(conn) }
        service = null
        connected = CountDownLatch(1)
    }

    fun close() {
        unbind()
        replyThread.quitSafely()
    }

    fun call(what: Int, data: Bundle? = null, timeoutMs: Long = 15_000): Reply {
        check(Looper.myLooper() != Looper.getMainLooper()) { "blocking call on main thread" }
        val s = service ?: return Reply(false, null, "not bound", -1)
        val id = ids.getAndIncrement()
        val latch = CountDownLatch(1)
        val slot = arrayOfNulls<Bundle>(1)
        pending[id] = latch to slot
        val m = Message.obtain(null, what, id, 0)
        m.replyTo = replyMessenger
        if (data != null) m.data = data
        try {
            s.send(m)
        } catch (e: Exception) {
            pending.remove(id)
            return Reply(false, null, "send failed: ${e.message}", -1)
        }
        if (!latch.await(timeoutMs, TimeUnit.MILLISECONDS)) {
            pending.remove(id)
            return Reply(false, null, "timeout", -1)
        }
        val b = slot[0] ?: return Reply(false, null, "service died", -1)
        return Reply(
            b.getBoolean(FoxCoreService.KEY_OK), b.getString(FoxCoreService.KEY_JSON),
            b.getString(FoxCoreService.KEY_ERROR), b.getInt(FoxCoreService.KEY_PID, -1),
        )
    }

    fun load() = call(FoxCoreService.MSG_LOAD)
    fun start(session: FoxSession) = call(FoxCoreService.MSG_START, Bundle().apply { putString(FoxCoreService.KEY_CONFIG, session.configJson()) })
    fun stop() = call(FoxCoreService.MSG_STOP)
    fun status() = call(FoxCoreService.MSG_STATUS)
    fun ping() = call(FoxCoreService.MSG_PING)

    /// Ends the :fox process (the only way to unload a Go core).
    fun shutdown(): Reply {
        val r = call(FoxCoreService.MSG_SHUTDOWN)
        unbind()
        return r
    }

    /// Health check of the ACTIVE core in a fresh :fox process: load (hash
    /// re-check + System.load + api/version match), start a listener on an
    /// ephemeral loopback port with random credentials, read status, stop,
    /// shut the process down. Marks the store healthy, or rolls back.
    fun healthCheck(store: FoxCoreStore): Reply {
        if (service != null) shutdown()
        Thread.sleep(400) // let the old :fox process die before re-binding
        if (!bind()) return Reply(false, null, "bind failed (feature disabled?)", -1)
        val steps = listOf(
            { load() },
            { start(FoxSession.create(port = 0)) },
            { status() },
            { stop() },
        )
        var last: Reply = Reply(false, null, "no steps", -1)
        for (s in steps) {
            last = s()
            if (!last.ok) break
        }
        shutdown()
        if (last.ok) store.markHealthy() else store.rollback()
        return last
    }
}
