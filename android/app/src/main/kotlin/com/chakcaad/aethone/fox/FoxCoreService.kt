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

/// Hosts the BUNDLED Fox core (lib/<abi>/libfoxcore.so, M3) in the dedicated
/// ":fox" process (AndroidManifest: android:process=":fox", exported=false).
///
/// Why a separate process (kept in M3, see docs/fox-provider.md §M3):
///  * libaether is a Go c-shared library loaded IN the main process; a second
///    Go runtime (libfoxcore) in the same process is not a supported Go
///    configuration (two runtimes, two signal handler sets);
///  * a core crash or hang cannot take down the VPN service, zeptun or
///    libaether;
///  * a Go runtime cannot be unloaded: ending this process is the only way to
///    give its memory back when Fox is idle (FoxWarmIdle).
///
/// Same UID: ":fox" is a process of the same app (uid, SELinux domain,
/// private storage). It is NOT a security boundary against the core; the
/// boundary is the APK signature covering the bundled library.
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
        const val MSG_REFRESH = FoxIpc.MSG_REFRESH
        const val MSG_TAKE_CREDENTIAL = FoxIpc.MSG_TAKE_CREDENTIAL
        const val MSG_ACK_CREDENTIAL = FoxIpc.MSG_ACK_CREDENTIAL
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
        // START config / REFRESH request. May hold credentials: validated,
        // passed to the core, NEVER logged (refusal reasons name fields only).
        val config = when (msg.what) {
            MSG_START -> data?.getString(KEY_CONFIG)
            MSG_REFRESH, MSG_ACK_CREDENTIAL, FoxIpc.MSG_EXCHANGE_SESSION, FoxIpc.MSG_END_SESSION -> data?.getString(FoxIpc.KEY_REQUEST)
            else -> null
        }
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
        // M4 S2: REFRESH can hand the core a new credential and dial Mozilla,
        // so it is gated like START.
        // M4.6.1: an exchange dials FxA too; gated like START (END_SESSION is
        // allowed while OFF: it only ends a session the app already holds).
        if ((msg.what == MSG_LOAD || msg.what == MSG_START || msg.what == MSG_REFRESH || msg.what == FoxIpc.MSG_EXCHANGE_SESSION) && !FoxFeature.enabledFresh(this)) {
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
                // M4 S2: api-2 only. FoxNative.refresh/takeCredential refuse
                // with "E_UNSUPPORTED: ..." on a core_api-1 core without
                // touching the absent JNI symbol.
                MSG_REFRESH -> {
                    requireLoaded()
                    json(out, FoxNative.refresh(config!!))
                }
                // rev 2.1: no secret either way; allowed while Fox is OFF
                // (a sign-out drop must still reach the core).
                MSG_ACK_CREDENTIAL -> {
                    requireLoaded()
                    json(out, FoxNative.ackCredential(config!!))
                }
                // M4.6.1: blocks this handler thread for one bounded exchange
                // (wait_ms is 0 from the app: one status check + one grant
                // with ≤5 lag retries). Request holds the session token:
                // validated, passed on, never logged.
                FoxIpc.MSG_EXCHANGE_SESSION -> {
                    requireLoaded()
                    json(out, FoxNative.exchangeSession(config!!))
                }
                FoxIpc.MSG_END_SESSION -> {
                    requireLoaded()
                    json(out, FoxNative.endSession(config!!))
                }
                MSG_TAKE_CREDENTIAL -> {
                    requireLoaded()
                    // the reply holds the refresh token: into the Bundle for
                    // the (same-uid) caller only, never logged here
                    json(out, FoxNative.takeCredential())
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
                    // The Go runtime cannot be unloaded: the process ends so its
                    // memory is returned; the next bind starts a clean process.
                    // P1.5: not on a timer racing the unbind — after onDestroy
                    // (see FoxRetire), with one bounded fallback.
                    if (retire.onShutdownRequested() == FoxRetire.Action.ARM_FALLBACK) {
                        mainHandler.postDelayed(retireFallback, FoxRetire.FALLBACK_MS)
                    }
                    return true
                }
            }
        } catch (t: UnsatisfiedLinkError) {
            // The platform/linker refused the bundled library (deterministic
            // for this APK: wrong ABI packaged, missing symbol, SELinux …).
            fail(out, FoxFailurePolicy.E_LOAD, t)
        } catch (t: Throwable) {
            fail(out, null, t)
        }
        reply(replyTo!!, msg, out)
        return true
    }

    private fun fail(out: Bundle, code: String?, t: Throwable) {
        // M4 S2: scrub any credential-shaped JSON a message might quote
        val msg = FoxRedact.json(t.message) ?: ""
        val c = code ?: if (msg.startsWith("E_")) "" else "${FoxFailurePolicy.E_IPC}: "
        Log.w(TAG, "request failed: ${t.javaClass.simpleName}: $msg")
        out.putBoolean(KEY_OK, false)
        out.putString(KEY_ERROR, if (code != null) "$code: ${t.javaClass.simpleName}: $msg" else "$c$msg")
    }

    private fun requireLoaded() = check(FoxNative.loadedPath != null) { "${FoxFailurePolicy.E_IPC}: core not loaded" }

    private fun load(out: Bundle) {
        val file = when (val l = FoxBundledCore.locate(applicationInfo.nativeLibraryDir)) {
            is FoxBundledCore.Located.Missing -> throw IllegalStateException("${FoxFailurePolicy.E_NO_CORE}: ${l.detail}")
            is FoxBundledCore.Located.Present -> l.file
        }
        val fresh = FoxNative.loadedPath == null
        FoxNative.loadBundled(file)
        val version = FoxNative.nativeVersion()
        val api = FoxNative.nativeApiLevel()
        // M4.3: Status never blocks (also before START); it names the capabilities.
        val caps = if (api >= FoxBundledCore.GUARDIAN_MIN_API) FoxCoreStatus.parse(FoxNative.nativeStatus())?.capabilities else null
        val debuggable = FoxFeature.debuggable(this)
        // M4.6.2: the build-time pin decides WHICH core must be loaded (no fallback).
        FoxBundledCore.contractProblem(api, version, caps, allowHarness = debuggable, pin = FoxCoreBuildPin.PIN, debuggable = debuggable)?.let { throw IllegalStateException(it) }
        FoxNative.onContractAccepted(api)
        out.putBoolean(KEY_OK, true)
        out.putString(
            KEY_JSON,
            com.chakcaad.aethone.shield.MiniJson.write(
                linkedMapOf(
                    "version" to version, "api" to api.toLong(), "bundled" to true, "path" to file.absolutePath,
                    "abi" to (android.os.Build.SUPPORTED_ABIS.firstOrNull() ?: ""), "fresh_load" to fresh,
                    "capabilities" to caps,
                    "core_channel" to FoxCoreBuildPin.PIN.channel, "core_source" to FoxCoreBuildPin.PIN.sourceCommit,
                ),
            ),
        )
    }

    /// M4.3: a JNI entry point returns NULL when GetStringUTFChars fails
    /// (jni.c, OutOfMemoryError pending) — Kotlin's `String` return type does
    /// not check that. NULL or unparseable JSON is a failure, never success
    /// ([FoxIpc.coreReplyOk]).
    private fun json(out: Bundle, s: String?) {
        val ok = FoxIpc.coreReplyOk(s)
        out.putBoolean(KEY_OK, ok)
        if (s == null) {
            out.putString(KEY_ERROR, "${FoxFailurePolicy.E_IPC}: core returned no reply")
            return
        }
        out.putString(KEY_JSON, s)
        if (!ok && FoxIpc.coreReplyOkField(s) == null) out.putString(KEY_ERROR, "${FoxFailurePolicy.E_IPC}: core reply unparseable")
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
