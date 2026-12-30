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
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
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
class FoxCoreClient(context: Context, warmTtlMs: Long = FoxWarmIdle.TTL_MS) {
    data class Reply(val ok: Boolean, val json: String?, val error: String?, val pid: Int, val serviceDied: Boolean = false) {
        /// M4 S2: a reply may carry a credential (TAKE_CREDENTIAL) — never
        /// print it, whatever logs this object.
        override fun toString() = "Reply(ok=$ok, json=${FoxRedact.json(json)}, error=${FoxRedact.json(error)}, pid=$pid, serviceDied=$serviceDied)"
    }

    companion object {
        /// M4.6.1: see [exchangeSession]. 5 × (15 s + 3 s) + 15 s + margin.
        const val EXCHANGE_TIMEOUT_MS = 125_000L
        /// FoxRetire.FALLBACK_MS plus margin: the longest a retiring :fox may live.
        const val RETIRE_WAIT_MS = FoxRetire.FALLBACK_MS + 2_000L
    }

    private val app = context.applicationContext

    /// M3: the dynamic store's leftovers are migrated once per main process
    /// before Fox is used (FoxLegacyMigration; history kept, binaries freed).
    val migration: FoxLegacyMigration.Report? = FoxFeature.migrateLegacyOnce(app)

    /// Crash-loop guard for this app build (replaces quarantine/rollback).
    val health: FoxCoreHealth = FoxFeature.health(app)
    private val component = ComponentName(app.packageName, FoxCoreService::class.java.name)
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
    @Volatile private var lastFoxPid = -1
    @Volatile var lastBind: FoxBindResult? = null
        private set
    private val bindLock = Any()

    /// M2.0: bounded warm window after a healthy release (see [FoxWarmIdle]).
    private val warm = FoxWarmIdle(warmTtlMs)
    private val idleTimer: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "fox-idle").apply { isDaemon = true }
    }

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
        endSession(FoxPortGuard.Release.FOX_DIED)
        service = null
        binder = null
        link.onDisconnected()
        slot?.let { it.died = true; it.latch.countDown() }
    }

    /// Android side of [FoxBinder]: one ServiceConnection per attempt.
    private val port = object : FoxBindPort<IBinder> {
        private val conns = ConcurrentHashMap<FoxBindCallbacks<IBinder>, ServiceConnection>()

        override fun bind(cb: FoxBindCallbacks<IBinder>): Boolean {
            val c = object : ServiceConnection {
                override fun onServiceConnected(name: ComponentName?, b: IBinder?) = cb.onConnected(b)
                override fun onServiceDisconnected(name: ComponentName?) = cb.onDisconnected()
                override fun onBindingDied(name: ComponentName?) = cb.onBindingDied()
                override fun onNullBinding(name: ComponentName?) = cb.onNullBinding()
            }
            conns[cb] = c
            // Explicit component (package + class), same Intent for every attempt.
            return app.bindService(Intent().setComponent(component), c, Context.BIND_AUTO_CREATE)
        }

        override fun isAlive(binder: IBinder): Boolean = binder.isBinderAlive

        override fun diagnose(): String = bindDiagnostics()

        override fun unbind(cb: FoxBindCallbacks<IBinder>) {
            // Also required after bindService() returned false.
            conns.remove(cb)?.let { c -> runCatching { app.unbindService(c) } }
        }

        override fun ping(binder: IBinder, timeoutMs: Long): Long? = rawPing(Messenger(binder), timeoutMs)

        override fun foxPids(): List<Int> {
            val am = app.getSystemService(ActivityManager::class.java) ?: return emptyList()
            val me = android.os.Process.myPid()
            return am.runningAppProcesses.orEmpty()
                .filter { it.processName == app.packageName + ":fox" && it.pid != me && it.uid == android.os.Process.myUid() }
                .map { it.pid }
        }

        override fun kill(pid: Int) = android.os.Process.killProcess(pid) // same uid: allowed

        override fun sleep(ms: Long) = Thread.sleep(ms)
    }

    private val foxBinder = FoxBinder(port, expectEnabled = { FoxFeature.enabled(app) }, onLost = {
        onDied()
    })

    fun state(): FoxLink.State = link.state

    /// True only when start succeeded and status confirmed the listener.
    fun isConnected(): Boolean = link.isConnected()

    /// "E_IPC: <cause>" of the last failed bind (refused / null binding /
    /// timeout / PING failed / died), for diagnostics.
    fun bindError(): String = lastBind?.error ?: "${FoxFailurePolicy.E_IPC}: not bound"

    /// P1.4: why bindService() may have said no, from public APIs only.
    /// Device A10 reported only "bindService=false"; this names the exact
    /// component, whether the manifest registers it enabled / not exported /
    /// in ":fox", this caller's importance + standby bucket (a ROM may deny
    /// process starts to background callers) and the live :fox pids.
    fun bindDiagnostics(): String = buildList {
        add("component=${component.flattenToShortString()}")
        val pm = app.packageManager
        runCatching {
            val si = if (Build.VERSION.SDK_INT >= 33) {
                pm.getServiceInfo(component, android.content.pm.PackageManager.ComponentInfoFlags.of(android.content.pm.PackageManager.MATCH_DISABLED_COMPONENTS.toLong()))
            } else {
                @Suppress("DEPRECATION") pm.getServiceInfo(component, android.content.pm.PackageManager.MATCH_DISABLED_COMPONENTS)
            }
            add("registered process=${si.processName} exported=${si.exported} manifest_enabled=${si.enabled}")
        }.onFailure { add("registered=NO (${it.javaClass.simpleName})") }
        runCatching { add("enabled_setting=${pm.getComponentEnabledSetting(component)}") }
        runCatching {
            val st = ActivityManager.RunningAppProcessInfo().also { ActivityManager.getMyMemoryState(it) }
            add("caller_pid=${android.os.Process.myPid()} caller_importance=${st.importance}")
        }
        if (Build.VERSION.SDK_INT >= 28) runCatching {
            add("standby_bucket=${app.getSystemService(android.app.usage.UsageStatsManager::class.java)?.appStandbyBucket}")
        }
        runCatching { add("fox_pids=${port.foxPids()}") }
        runCatching { add("fox_exits=${foxExits()}") }
    }.joinToString(" ")

    /// P1.5: how the last ":fox" processes ended, as the system recorded it
    /// (ApplicationExitInfo, API 30+): pid, reason, status, age, description.
    /// Distinguishes our own retire (killProcess → SIGNALED 9) from a crash,
    /// a low-memory kill or an OEM/ROM kill ("OTHER"/"USER_REQUESTED" + text).
    fun foxExits(max: Int = 3): String {
        if (Build.VERSION.SDK_INT < 30) return "n/a(api<30)"
        val am = app.getSystemService(ActivityManager::class.java) ?: return "n/a"
        val now = System.currentTimeMillis()
        return am.getHistoricalProcessExitReasons(app.packageName, 0, 10)
            .filter { it.processName.endsWith(":fox") }
            .take(max)
            .joinToString(prefix = "[", postfix = "]", separator = "; ") {
                "pid=${it.pid} reason=${FoxExitReason.name(it.reason)} status=${it.status} age_ms=${now - it.timestamp} desc=${it.description ?: ""}"
            }
    }

    fun bind(timeoutMs: Long = 5_000): Boolean = synchronized(bindLock) {
        check(Looper.myLooper() != Looper.getMainLooper()) { "blocking call on main thread" }
        warm.onUse() // M2.0: a pending idle retire is now stale
        if (link.needsRestart()) restart()
        // P1.4: a link whose :fox already died (death callback still in
        // flight) is dropped before deciding we are bound.
        if (foxBinder.dropIfDead() || (binder?.isBinderAlive == false)) onDied()
        if (service != null && link.state != FoxLink.State.UNBOUND) return true
        if (!link.onBindRequested()) return service != null
        // Every failed attempt is unbound inside FoxBinder, so a null binding
        // or a stale :fox can never stick to later binds.
        val r = foxBinder.bind(timeoutMs)
        lastBind = r
        val b = foxBinder.bound
        if (!r.ok || b == null) {
            link.onBindFailed()
            return false
        }
        runCatching { b.binder.linkToDeath(death, 0) }
        binder = b.binder
        service = Messenger(b.binder)
        // The :fox instance nonce came from the raw PING handshake (before generation 1).
        link.onConnected(b.instance)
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
        endSession(FoxPortGuard.Release.UNBIND)
        binder?.let { b -> runCatching { b.unlinkToDeath(death, 0) } }
        foxBinder.release()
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
        warm.onGone()
        idleTimer.shutdownNow()
        unbind()
        replyThread.quitSafely()
    }

    /// M2.0: retire a warm, unbound :fox whose window expired. Runs on the
    /// fox-idle thread under [bindLock], so a real request waits for it and
    /// then starts a new process (the proven P1.5 rebind-after-retire path).
    /// Never starts a process just to retire it: skipped when no :fox lives.
    private fun retireIfIdle(t: Long) = synchronized(bindLock) {
        if (warm.onExpired(t) != FoxWarmIdle.Decision.RETIRE) return@synchronized
        if (service != null) return@synchronized // someone bound meanwhile
        if (runCatching { port.foxPids() }.getOrDefault(emptyList()).isEmpty()) return@synchronized // reclaimed
        if (bind(5_000)) shutdown()
        warm.onGone()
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
            return Reply(ok, json, b.getString(FoxIpc.KEY_ERROR) ?: coreError(ok, what, json), pid)
        } finally {
            slot = null
            callLock.unlock()
        }
    }

    /// M4 S2: a core reply with ok:false and no transport error carries its
    /// own `error_code` (CORE-API-2 §6); lift it to "E_X: message" so the
    /// failure policy sees it. Never for TAKE_CREDENTIAL's secret-bearing
    /// JSON beyond its code; the core already redacts messages.
    private fun coreError(ok: Boolean, what: Int, json: String?): String? {
        if (ok) return null
        if (what == FoxIpc.MSG_TAKE_CREDENTIAL) return FoxTakenCredential.parse(json).error
        if (what == FoxIpc.MSG_ACK_CREDENTIAL) return FoxAckReply.parse(json).let { a -> a.errorCode?.let { "$it: ${a.detail ?: a.error ?: "failed"}" } }
        val st = FoxCoreStatus.parse(json) ?: return null
        val code = st.errorCode?.takeIf { it.startsWith("E_") && it.length <= 32 } ?: return null
        return "$code: ${FoxRedact.json(st.error ?: "failed")!!.take(300)}"
    }

    /// Loads the bundled core in :fox. E_RESTART_REQUIRED cannot normally
    /// happen with a bundled core (an app update restarts every process); it
    /// is still handled defensively: retire once and load in a fresh process —
    /// exactly one restart, never a loop. Refused while [health] holds Fox off.
    fun load(): Reply {
        if (health.held()) return Reply(false, null, "${FoxFailurePolicy.E_HELD}: Fox is held off for this app build after repeated core failures", -1)
        val r = call(FoxIpc.MSG_LOAD)
        if (r.ok || !FoxExitReason.needsRestart(r.error)) return r
        shutdown()
        if (!bind()) return Reply(false, null, bindError(), -1)
        return call(FoxIpc.MSG_LOAD)
    }
    /// M3.2: the ONE session this client owns: set only after a START whose
    /// reply passed the port contract, cleared on stop/shutdown/unbind/death.
    /// Callers dial [FoxSession.endpointPort] of this value, never a port
    /// they asked for.
    @Volatile var activeSession: FoxSession? = null
        private set

    /// M4.3 C1: the Family Shield guard of the bound port follows the session:
    /// armed only by [armSession] (START passed the port contract), released
    /// by every path that ends it ([endSession]). Never armed for a port the
    /// core did not report as bound on 127.0.0.1.
    private fun armSession(s: FoxSession) {
        activeSession = s
        s.boundPort?.let { FoxPortGuard.arm(this, it) }
    }

    private fun endSession(reason: FoxPortGuard.Release) {
        activeSession = null
        FoxPortGuard.release(this, reason)
    }

    /// M4.3 sync: the core reported our session over without a STOP from
    /// this client (FoxGuardianEngine saw a stopped Status): forget the
    /// session and release the 1824 guard. No IPC.
    fun sessionEndedByCore() {
        if (activeSession != null) endSession(FoxPortGuard.Release.CORE_STOPPED)
    }

    /// M3.2 start contract (replaces "caller must LOAD first"):
    ///  1. bind if needed;
    ///  2. LOAD unless the link already loaded the core in THIS :fox instance
    ///     (a fresh process — system kill of an empty process, TTL retire,
    ///     crash — always reloads; LOAD is idempotent and cheap when loaded);
    ///  3. START, then resolve the port the core REALLY bound
    ///     ([FoxIpc.boundPort]); a contract violation stops the listener;
    ///  4. if :fox died during 2–3, exactly ONE fresh attempt (never a loop).
    fun start(session: FoxSession): Reply {
        var r = startOnce(session)
        if (!r.ok && r.serviceDied) {
            if (link.needsRestart()) restart()
            r = startOnce(session)
        }
        return r
    }

    private fun startOnce(session: FoxSession): Reply {
        if (!bind()) return Reply(false, null, bindError(), -1)
        if (link.state == FoxLink.State.BOUND) {
            val l = load()
            if (!l.ok) return l
        }
        // M4 S2: guardian START blocks in the core up to start_timeout_ms.
        // An api-1 core cannot run a guardian session: refuse locally.
        if (session.guardian != null) link.guardianRefusal("guardian start")?.let { return Reply(false, null, it, -1) }
        val r = call(FoxIpc.MSG_START, Bundle().apply { putString(FoxIpc.KEY_CONFIG, session.configJson()) }, session.startIpcTimeoutMs())
        // M4.3 C1: a busy port gets a precise error (still E_CONFIG = usage).
        if (!r.ok) return FoxPortGuard.busyPortError(session.port, r.error, r.json)?.let { r.copy(error = it) } ?: r
        return when (val b = FoxIpc.boundPort(session.port, r.json)) {
            is FoxIpc.Bound.Port -> {
                armSession(session.bound(b.port))
                r
            }
            is FoxIpc.Bound.Invalid -> {
                runCatching { call(FoxIpc.MSG_STOP) }
                endSession(FoxPortGuard.Release.CONTRACT)
                r.copy(ok = false, error = b.reason)
            }
        }
    }

    fun stop(): Reply {
        endSession(FoxPortGuard.Release.STOP)
        return call(FoxIpc.MSG_STOP)
    }
    fun status() = call(FoxIpc.MSG_STATUS)
    fun ping() = call(FoxIpc.MSG_PING)

    /// M4 S2 — FoxRefresh (core_api 2, guardian session; CORE-API-2 §5).
    /// Refused locally with E_UNSUPPORTED when the loaded core is api 1, or
    /// E_IPC when no core is loaded in this :fox. The request may hold a
    /// credential: it travels in the Bundle only.
    fun refresh(request: FoxRefreshRequest): Reply {
        link.guardianRefusal("refresh")?.let { return Reply(false, null, it, -1) }
        return call(FoxIpc.MSG_REFRESH, Bundle().apply { putString(FoxIpc.KEY_REQUEST, request.toJson()) }, request.ipcTimeoutMs())
    }

    /// M4 S2 — FoxTakeCredential (core_api 2): the newest refresh token the
    /// core holds, for the caller to seal into the vault. Same local refusal
    /// as [refresh]. The result's toString is redacted.
    fun takeCredential(): FoxTakenCredential {
        link.guardianRefusal("take-credential")?.let { return FoxTakenCredential.failed(it) }
        val r = call(FoxIpc.MSG_TAKE_CREDENTIAL)
        if (r.json == null) return FoxTakenCredential.failed(r.error ?: "${FoxFailurePolicy.E_IPC}: no reply")
        return FoxTakenCredential.parse(r.json)
    }

    /// CORE-API-2 rev 2.1 §9.6 — FoxAckCredential: tell the core the token of
    /// ([instance], [gen]) (from a TAKE reply) is durable in the vault. Sent
    /// ONLY after the vault commit returned, and only when the loaded core
    /// reported capability credential_ack (else refused locally with
    /// E_UNSUPPORTED, never sent). [drop] = sign-out (after STOP).
    fun ackCredential(instance: String, gen: Long, drop: Boolean = false): FoxAckReply {
        link.ackRefusal()?.let { return FoxAckReply.failed(it) }
        val req = FoxAckRequest(instance, gen, drop)
        val r = call(FoxIpc.MSG_ACK_CREDENTIAL, Bundle().apply { putString(FoxIpc.KEY_REQUEST, req.toJson()) }, 5_000)
        if (r.json == null) return FoxAckReply.failed(r.error ?: "${FoxFailurePolicy.E_IPC}: no reply")
        return FoxAckReply.parse(r.json)
    }

    /// M4.6.1 — FoxExchangeSession (rev 2.2 §10). Refused locally (never
    /// sent) unless the core in this :fox reported the sign-in capabilities
    /// and no Fox session runs. Bound: one status check + one grant with
    /// FxA's ≤5 lag retries (each ≤15 s request timeout, 3 s apart) +
    /// margin; a shorter timeout would mark the link UNRESPONSIVE and force
    /// a :fox restart that loses the exchanged token (two-phase recovers).
    fun exchangeSession(req: FoxExchangeRequest): FoxExchangeReply {
        link.signInRefusal()?.let { return FoxExchangeReply.failed(it) }
        val r = call(FoxIpc.MSG_EXCHANGE_SESSION, Bundle().apply { putString(FoxIpc.KEY_REQUEST, req.toJson()) }, EXCHANGE_TIMEOUT_MS + req.waitMs)
        if (r.json == null) return FoxExchangeReply.failed(r.error ?: "${FoxFailurePolicy.E_IPC}: no reply")
        return FoxExchangeReply.parse(r.json)
    }

    /// M4.6.1 — FoxEndSession (rev 2.3 draft §11), bounded 10 s in the core.
    fun endSession(req: FoxEndSessionRequest): FoxEndSessionReply {
        link.signInRefusal()?.let { return FoxEndSessionReply.failed(it) }
        val r = call(FoxIpc.MSG_END_SESSION, Bundle().apply { putString(FoxIpc.KEY_REQUEST, req.toJson()) }, 20_000)
        if (r.json == null) return FoxEndSessionReply.failed(r.error ?: "${FoxFailurePolicy.E_IPC}: no reply")
        return FoxEndSessionReply.parse(r.json)
    }

    /// The loaded core reported capability credential_ack (rev 2.1).
    fun credentialAckSupported(): Boolean = link.credentialAck

    /// core_api of the core loaded in the current :fox (0 = none loaded).
    fun coreApi(): Int = link.coreApi

    /// FoxIpc nonce of the bound :fox process (0 = not bound).
    fun serviceInstance(): Long = link.serviceInstance ?: 0L

    /// Ends the :fox process (the only way to unload a Go core). Graceful:
    /// the service closes the listener before it exits.
    /// P1.5: after unbinding, waits (bounded, [RETIRE_WAIT_MS]) until that
    /// process is really gone, so the next bind starts a NEW process instead
    /// of racing a dying one. Replaces the fixed 400 ms sleep.
    fun shutdown(): Reply {
        val r = if (service != null) call(FoxIpc.MSG_SHUTDOWN, timeoutMs = 5_000) else Reply(true, null, null, -1)
        val pid = if (r.pid > 0) r.pid else lastFoxPid
        unbind()
        if (pid > 0 && pid != android.os.Process.myPid()) {
            lastRetireGone = foxBinder.awaitGone(pid, RETIRE_WAIT_MS)
        }
        return r
    }

    /// Did the last [shutdown]'s process exit within [RETIRE_WAIT_MS]? null = not measured.
    @Volatile var lastRetireGone: Boolean? = null
        private set

    /// Was the last :fox exit a native/Java crash? null = unknown (API < 30).
    private fun lastExitWasCrash(): Boolean? {
        if (Build.VERSION.SDK_INT < 30) return null
        val am = app.getSystemService(ActivityManager::class.java) ?: return null
        val pid = lastFoxPid
        val info = am.getHistoricalProcessExitReasons(app.packageName, 0, 5)
            .firstOrNull { it.processName.endsWith(":fox") && (pid <= 0 || it.pid == pid) } ?: return null
        return info.reason == ApplicationExitInfo.REASON_CRASH_NATIVE || info.reason == ApplicationExitInfo.REASON_CRASH
    }

    /// Health check of the BUNDLED core in :fox: load (System.loadLibrary +
    /// core_api/version contract), start a listener on an ephemeral loopback
    /// port with random credentials, confirm with status, stop. Success
    /// releases the link and keeps the process warm for [FoxWarmIdle.TTL_MS];
    /// failure retires the process. The result is recorded in [health]
    /// (crash-loop guard); system kills and network problems never count.
    fun healthCheck(): Reply {
        if (health.held()) return Reply(false, null, "${FoxFailurePolicy.E_HELD}: Fox is held off for this app build after repeated core failures", -1)
        // M3.2: never tear down a session that is in use to run a check:
        // a RUNNING link is checked by STATUS only (no load/start/stop/retire).
        if (activeSession != null && (link.state == FoxLink.State.LOADED || link.state == FoxLink.State.RUNNING)) {
            val st = status()
            return if (st.ok && FoxIpc.statusListening(st.json)) st
            else st.copy(ok = false, error = st.error ?: "${FoxFailurePolicy.E_LOAD}: listener not up")
        }
        if (service != null) shutdown() // waits until that process is gone
        if (!bind()) return Reply(false, null, bindError(), -1)
        val steps = listOf(
            { load() },
            { start(FoxSession.create(port = 0)) }, // M3.2: bound port resolved from the reply
            { status().let { if (it.ok && !FoxIpc.statusListening(it.json)) it.copy(ok = false, error = "${FoxFailurePolicy.E_LOAD}: listener not up") else it } },
            { stop() },
        )
        var last = Reply(false, null, "no steps", -1)
        for (s in steps) {
            last = s()
            if (!last.ok) break
        }
        if (last.serviceDied) Thread.sleep(300) // let the exit reason be recorded
        // P1.5: a HEALTHY core stays loaded in a warm :fox (listener stopped,
        // link released): the next real request binds to it without a new
        // process start. Only a failed check retires the process, so a bad
        // core is never left mapped. (P1.4 retired after every check; on the
        // device every bind after that retire was refused.)
        if (last.ok) unbind() else shutdown()
        // M2.0: bound the warm window (healthy only; a failed check already retired).
        if (last.ok) {
            val t = warm.onHealthyRelease()
            runCatching { idleTimer.schedule({ runCatching { retireIfIdle(t) } }, warm.ttlMs, TimeUnit.MILLISECONDS) }
        } else {
            warm.onGone()
        }
        if (last.ok) {
            runCatching { health.markHealthy() }
        } else {
            val failure = FoxFailurePolicy.classifyReply(last.error, last.json, last.serviceDied, if (last.serviceDied) lastExitWasCrash() else null)
            if (failure != null) runCatching { health.report(failure) }
        }
        return last
    }
}

/// M4.3: [FoxGuardianEngine]'s view of the real :fox link. Every call goes
/// through [FoxCoreClient] (one request in flight, stale replies dropped by
/// FoxLink, capability/api refusals local). TAKE results stay redacted.
class FoxCoreClientEngineCore(private val client: FoxCoreClient) : FoxEngineCore {
    private fun FoxCoreClient.Reply.engine() = FoxEngineReply(ok, json, error, serviceDied)

    override fun ensureLoaded(): FoxEngineReply {
        if (!client.bind()) return FoxEngineReply(false, null, client.bindError())
        if (client.coreApi() > 0) return FoxEngineReply(true, null, null)
        return client.load().engine()
    }

    override fun status() = client.status().engine()
    override fun start(session: FoxSession) = client.start(session).engine()
    override fun stop() = client.stop().engine()
    override fun refresh(request: FoxRefreshRequest) = client.refresh(request).engine()
    override fun credentialAckSupported() = client.credentialAckSupported()
    override fun coreApi() = client.coreApi()
    override fun serviceInstance() = client.serviceInstance()
    override fun takeCredential(): FoxTakenCredential = client.takeCredential()
    override fun ackCredential(instance: String, gen: Long, drop: Boolean): FoxAckReply = client.ackCredential(instance, gen, drop)
    override fun sessionEnded() = client.sessionEndedByCore()
}

/// M4.6.1 — [FoxSignInCore] over the :fox link. status() loads the core in
/// this :fox when needed (LOAD is gated by the runtime flag in :fox).
class FoxCoreClientSignInCore(private val client: FoxCoreClient) : FoxSignInCore {
    override fun status(): FoxCoreStatus? {
        if (!client.bind()) return null
        if (client.coreApi() == 0 && !client.load().ok) return null
        val r = client.status()
        return if (r.json == null) null else FoxCoreStatus.parse(r.json)
    }

    override fun exchangeSession(req: FoxExchangeRequest) = client.exchangeSession(req)
    override fun endSession(req: FoxEndSessionRequest) = client.endSession(req)
    override fun takeCredential(): FoxTakenCredential = client.takeCredential()
    override fun ackCredential(instance: String, gen: Long, drop: Boolean): FoxAckReply = client.ackCredential(instance, gen, drop)
}
