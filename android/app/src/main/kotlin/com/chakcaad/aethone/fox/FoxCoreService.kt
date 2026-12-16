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
/// boundary is the signed manifest + hash re-check before System.load.
///
/// IPC: a bound [Messenger]. Requests carry arg1 = request id; replies echo
/// it with a Bundle {ok, json?, error?}. Only the app's own uid is served.
/// The service never accepts a file path over IPC — it loads only what
/// [FoxCoreStore.activeForLoad] (re-hashed on every call) returns.
class FoxCoreService : Service() {
    companion object {
        const val MSG_LOAD = 1
        const val MSG_START = 2
        const val MSG_STOP = 3
        const val MSG_STATUS = 4
        const val MSG_SHUTDOWN = 5
        const val MSG_PING = 6
        const val KEY_OK = "ok"
        const val KEY_JSON = "json"
        const val KEY_ERROR = "error"
        const val KEY_CONFIG = "config"
        const val KEY_PID = "pid"
        private const val TAG = "AethoneFox"
    }

    private lateinit var thread: HandlerThread
    private lateinit var messenger: Messenger

    override fun onCreate() {
        super.onCreate()
        thread = HandlerThread("fox-core").apply { start() }
        messenger = Messenger(Handler(thread.looper, ::handle))
    }

    override fun onBind(intent: Intent?): IBinder? {
        if (!FoxFeature.enabled(this)) {
            Log.w(TAG, "bind refused: Fox feature disabled")
            return null
        }
        return messenger.binder
    }

    override fun onDestroy() {
        if (FoxNative.loadedPath != null) runCatching { FoxNative.nativeStop() }
        thread.quitSafely()
        super.onDestroy()
    }

    private fun handle(msg: Message): Boolean {
        val replyTo = msg.replyTo ?: return true
        val out = Bundle()
        if (msg.sendingUid != -1 && msg.sendingUid != Process.myUid()) {
            out.putBoolean(KEY_OK, false)
            out.putString(KEY_ERROR, "caller uid refused")
            reply(replyTo, msg, out)
            return true
        }
        out.putInt(KEY_PID, Process.myPid())
        try {
            when (msg.what) {
                MSG_PING -> out.putBoolean(KEY_OK, true)
                MSG_LOAD -> load(out)
                MSG_START -> {
                    requireLoaded()
                    val cfg = msg.data?.getString(KEY_CONFIG) ?: throw IllegalArgumentException("no config")
                    json(out, FoxNative.nativeStart(cfg))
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
                    if (FoxNative.loadedPath != null) FoxNative.nativeStop()
                    out.putBoolean(KEY_OK, true)
                    reply(replyTo, msg, out)
                    // The Go runtime cannot be unloaded: end the process so the
                    // next bind starts clean (and can load another version).
                    Handler(Looper.getMainLooper()).postDelayed({
                        stopSelf()
                        Process.killProcess(Process.myPid())
                    }, 200)
                    return true
                }
                else -> throw IllegalArgumentException("unknown request ${msg.what}")
            }
        } catch (t: Throwable) {
            // UnsatisfiedLinkError here = platform refused the downloaded library.
            Log.w(TAG, "request ${msg.what} failed: ${t.javaClass.simpleName}: ${t.message}")
            out.putBoolean(KEY_OK, false)
            out.putString(KEY_ERROR, "${t.javaClass.simpleName}: ${t.message}")
        }
        reply(replyTo, msg, out)
        return true
    }

    private fun requireLoaded() = check(FoxNative.loadedPath != null) { "core not loaded" }

    private fun load(out: Bundle) {
        val store = FoxCoreStore(FoxFeature.storeRoot(this))
        val (entry, file) = store.activeForLoad()
            ?: throw IllegalStateException("no verified active core (missing or hash mismatch)")
        val loaded = FoxNative.loadedPath
        if (loaded != null && loaded != file.absolutePath) throw IllegalStateException("restart_required")
        FoxNative.load(file)
        val version = FoxNative.nativeVersion()
        val api = FoxNative.nativeApiLevel()
        if (api != entry.coreApi) throw IllegalStateException("core_api $api != manifest ${entry.coreApi}")
        if (version != entry.version) throw IllegalStateException("version $version != manifest ${entry.version}")
        out.putBoolean(KEY_OK, true)
        out.putString(
            KEY_JSON,
            com.chakcaad.aethone.shield.MiniJson.write(
                linkedMapOf("version" to version, "api" to api.toLong(), "serial" to entry.serial, "abi" to entry.abi, "sha256" to entry.sha256),
            ),
        )
    }

    private fun json(out: Bundle, s: String) {
        val ok = (com.chakcaad.aethone.shield.MiniJson.parse(s) as? Map<*, *>)?.get("ok") == true
        out.putBoolean(KEY_OK, ok)
        out.putString(KEY_JSON, s)
    }

    private fun reply(to: Messenger, req: Message, data: Bundle) {
        val r = Message.obtain(null, req.what, req.arg1, 0)
        r.data = data
        try {
            to.send(r)
        } catch (e: RemoteException) {
            Log.w(TAG, "client gone")
        }
    }
}
