package com.chakcaad.aethone.fox

import android.app.Service
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.Process
import android.os.RemoteException
import android.util.Log
import java.security.SecureRandom

/// Hosts the downloaded Fox core in the dedicated ":fox" process
/// (AndroidManifest: android:process=":fox", exported=false).
///
/// Why a separate process: a Go runtime cannot be unloaded, so replacing the
/// core = kill this process; a core crash cannot take down the VPN service,
/// zeptun or libaether in the main process; no second Go runtime shares a
/// process with them.
///
/// Same UID: ":fox" is a process of the same app, so it runs under AETHONE's
/// uid, SELinux domain and private storage. It is NOT a security boundary
/// against the core — a malicious core has the app's full privileges. The
/// boundary is the signed manifest + the load checks of
/// [FoxCoreStore.verifyForLoad] (hash re-check immediately before System.load).
///
/// IPC: a bound [Messenger] whose Handler runs on ONE thread, so requests are
/// executed strictly in order. Requests carry arg1 = request id, arg2 = link
/// generation; replies echo both plus [FoxIpc.KEY_INSTANCE] (a random nonce
/// per :fox process) so the client can drop stale replies. Every request is
/// gated by [FoxIpc.validate] (caller uid == own uid, known code, bounded
/// config, no file path ever accepted).
///
/// Errors carry a class code ([FoxFailurePolicy] E_*) so the main process can
/// apply the failure policy.
class FoxCoreService : Service() {
    companion object {
        // Kept for source compatibility with the M1 PoC driver.
        const val MSG_LOAD = FoxIpc.MSG_LOAD
        const val MSG_START = FoxIpc.MSG_START
        const val MSG_STOP = FoxIpc.MSG_STOP
        const val MSG_STATUS = FoxIpc.MSG_STATUS
        const val MSG_SHUTDOWN = FoxIpc.MSG_SHUTDOWN
        const val MSG_PING = FoxIpc.MSG_PING
        const val KEY_OK = FoxIpc.KEY_OK
        const val KEY_JSON = FoxIpc.KEY_JSON
        const val KEY_ERROR = FoxIpc.KEY_ERROR
        const val KEY_CONFIG = FoxIpc.KEY_CONFIG
        const val KEY_PID = FoxIpc.KEY_PID
        private const val TAG = "AethoneFox"

        /// Per-process nonce: changes whenever :fox is restarted.
        val INSTANCE: Long = SecureRandom().nextLong().let { if (it == 0L) 1L else it }
    }

    private lateinit var thread: HandlerThread
    private lateinit var messenger: Messenger
    @Volatile private var shuttingDown = false
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    private val retire = FoxRetire()
    private val retireFallback = Runnable {
        if (retire.onFallback() == FoxRetire.Action.EXIT_NOW) {
            Log.w(TAG, "retire: onDestroy not reached within ${FoxRetire.FALLBACK_MS} ms; exiting")
            Process.killProcess(Process.myPid())
        }
    }

    override fun onCreate() {
        super.onCreate()
        thread = HandlerThread("fox-core").apply { start() }
        messenger = Messenger(Handler(thread.looper, ::handle))
    }

    override fun onBind(intent: Intent?): IBinder? {
        // Fresh cross-process read (flag file), never the per-process cached
        // SharedPreferences. The system caches what onBind returns (null too)
        // for this service instance; FoxCoreClient unbinds after a null
        // binding so the instance is destroyed and the next bind asks again.
        if (!FoxFeature.enabledFresh(this)) {
            Log.w(TAG, "bind refused: Fox feature disabled")
            return null
        }
        return messenger.binder
    }

    override fun onUnbind(intent: Intent?): Boolean {
        // Last client gone (main process died or unbound): close the listener
        // so no orphan SOCKS port outlives its session.
        stopListenerQuietly()
        return false
    }

    override fun onDestroy() {
        stopListenerQuietly()
        thread.quitSafely()
        mainHandler.removeCallbacks(retireFallback)
        super.onDestroy()
        // P1.5: a retiring process ends only now, on the next main-looper
        // turn — after ActivityThread has reported this onDestroy to the
        // system — so the service record is fully torn down before the
        // process dies. Without a prior SHUTDOWN the process stays (warm).
        if (retire.onDestroyed() == FoxRetire.Action.EXIT_NOW) {
            mainHandler.post { Process.killProcess(Process.myPid()) }
        }
    }

    private fun stopListenerQuietly() {
        if (FoxNative.loadedPath != null) runCatching { FoxNative.nativeStop() }
    }

    private fun handle(msg: Message): Boolean {
        val replyTo = msg.replyTo
        val data = msg.data
        val keys = data?.keySet()?.toSet() ?: emptySet()
        val config = if (msg.what == MSG_START) data?.getString(KEY_CONFIG) else null
        val refusal = FoxIpc.validate(msg.what, msg.sendingUid, Process.myUid(), replyTo != null, keys, config)
        if (refusal != null) {
            Log.w(TAG, "request ${msg.what} refused: $refusal")
            if (replyTo != null && msg.sendingUid == Process.myUid()) {
                reply(replyTo, msg, Bundle().apply { putBoolean(KEY_OK, false); putString(KEY_ERROR, "${FoxFailurePolicy.E_IPC}: $refusal") })
            }
            return true
        }
        val out = Bundle()
        out.putInt(KEY_PID, Process.myPid())
        if (shuttingDown) {
            out.putBoolean(KEY_OK, false)
            out.putString(KEY_ERROR, "${FoxFailurePolicy.E_IPC}: shutting down")
            reply(replyTo!!, msg, out)
            return true
        }
        // A link bound while ON must not load or start a core after Fox was
        // turned OFF (fresh read per request; STOP/STATUS/SHUTDOWN stay allowed).
        if ((msg.what == MSG_LOAD || msg.what == MSG_START) && !FoxFeature.enabledFresh(this)) {
            out.putBoolean(KEY_OK, false)
            out.putString(KEY_ERROR, "${FoxFailurePolicy.E_DISABLED}: Fox feature disabled")
            reply(replyTo!!, msg, out)
            return true
        }
        try {
            when (msg.what) {
                MSG_PING -> out.putBoolean(KEY_OK, true)
                MSG_LOAD -> load(out)
                MSG_START -> {
                    requireLoaded()
                    json(out, FoxNative.nativeStart(config!!))
                }
                MSG_STOP -> {
                    requireLoaded()
                    json(out, FoxNative.nativeStop())
                }
                MSG_STATUS -> {
                    requireLoaded()
                    json(out, FoxNative.nativeStatus())
                }
                MSG_SHUTDOWN -> {
                    shuttingDown = true
                    // Graceful: close the listener first and confirm it is closed.
                    var stopped = true
                    if (FoxNative.loadedPath != null) {
                        FoxNative.nativeStop()
                        stopped = !FoxIpc.statusListening(FoxNative.nativeStatus())
                    }
                    out.putBoolean(KEY_OK, stopped)
                    if (!stopped) out.putString(KEY_ERROR, "${FoxFailurePolicy.E_IPC}: listener still open; killing anyway")
                    reply(replyTo!!, msg, out)
                    // The Go runtime cannot be unloaded: the process ends so the
                    // next bind starts clean (and can load another version).
                    // P1.5: not on a timer racing the unbind — after onDestroy
                    // (see FoxRetire), with one bounded fallback.
                    if (retire.onShutdownRequested() == FoxRetire.Action.ARM_FALLBACK) {
                        mainHandler.postDelayed(retireFallback, FoxRetire.FALLBACK_MS)
                    }
                    return true
                }
            }
        } catch (t: UnsatisfiedLinkError) {
            // The platform/linker refused the downloaded library (deterministic
            // for these bytes: read-only rule, SELinux, missing symbol …).
            fail(out, FoxFailurePolicy.E_LOAD, t)
        } catch (t: Throwable) {
            fail(out, null, t)
        }
        reply(replyTo!!, msg, out)
        return true
    }

    private fun fail(out: Bundle, code: String?, t: Throwable) {
        val msg = t.message ?: ""
        val c = code ?: if (msg.startsWith("E_")) "" else "${FoxFailurePolicy.E_IPC}: "
        Log.w(TAG, "request failed: ${t.javaClass.simpleName}: $msg")
        out.putBoolean(KEY_OK, false)
        out.putString(KEY_ERROR, if (code != null) "$code: ${t.javaClass.simpleName}: $msg" else "$c$msg")
    }

    private fun requireLoaded() = check(FoxNative.loadedPath != null) { "${FoxFailurePolicy.E_IPC}: core not loaded" }

    private fun load(out: Bundle) {
        val store = FoxCoreStore(FoxFeature.storeRoot(this))
        val loaded = FoxNative.loadedPath
        // Every load check (path, symlink, read-only, size, SHA-256, ELF) runs
        // here, immediately before System.load.
        when (val chk = store.verifyForLoad()) {
            is FoxCoreStore.LoadCheck.Refused -> throw IllegalStateException("${chk.code}: ${chk.detail}")
            is FoxCoreStore.LoadCheck.Ok -> {
                val (entry, file) = chk
                if (loaded != null && loaded != file.absolutePath) {
                    // A different core is already mapped: never replaced in-process.
                    throw IllegalStateException("${FoxFailurePolicy.E_RESTART}: restart :fox to switch cores")
                }
                val fresh = loaded == null
                FoxNative.load(file)
                val version = FoxNative.nativeVersion()
                val api = FoxNative.nativeApiLevel()
                if (api != entry.coreApi) throw IllegalStateException("${FoxFailurePolicy.E_API}: core_api $api != manifest ${entry.coreApi}")
                if (version != entry.version) throw IllegalStateException("${FoxFailurePolicy.E_API}: version $version != manifest ${entry.version}")
                out.putBoolean(KEY_OK, true)
                out.putString(
                    KEY_JSON,
                    com.chakcaad.aethone.shield.MiniJson.write(
                        linkedMapOf("version" to version, "api" to api.toLong(), "serial" to entry.serial, "abi" to entry.abi, "sha256" to entry.sha256, "fresh_load" to fresh),
                    ),
                )
            }
        }
    }

    private fun json(out: Bundle, s: String) {
        val ok = (com.chakcaad.aethone.shield.MiniJson.parse(s) as? Map<*, *>)?.get("ok") == true
        out.putBoolean(KEY_OK, ok)
        out.putString(KEY_JSON, s)
    }

    private fun reply(to: Messenger, req: Message, data: Bundle) {
        val r = Message.obtain(null, req.what, req.arg1, req.arg2)
        data.putLong(FoxIpc.KEY_INSTANCE, INSTANCE)
        r.data = data
        try {
            to.send(r)
        } catch (e: RemoteException) {
            Log.w(TAG, "client gone")
        }
    }
}
