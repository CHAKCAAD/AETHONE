package com.chakcaad.aethone.fox

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/// Why a bind to ":fox" did or did not produce a usable link (P1.2). Each
/// cause has its own diagnostic; before P1.2 every one of them was reported
/// as "bind failed (feature disabled?)".
enum class FoxBindStatus {
    /// Binder received and the raw PING handshake answered with an instance nonce.
    OK,
    /// bindService() returned false: the system refused to bind at all.
    REFUSED,
    /// The service answered onBind with null (FoxCoreService: Fox disabled).
    NULL_BINDING,
    /// No onServiceConnected / onNullBinding within the timeout.
    TIMEOUT,
    /// A binder arrived but the PING handshake failed or got no reply.
    PING_FAILED,
    /// onBindingDied before the handshake completed.
    DIED,
}

data class FoxBindResult(val status: FoxBindStatus, val detail: String, val recoveredStale: Boolean = false) {
    val ok: Boolean get() = status == FoxBindStatus.OK

    /// "E_IPC: <cause>" for every failure; FoxFailurePolicy.classify maps E_IPC
    /// to "not the core's fault", so no bind failure ever touches the store.
    val error: String? get() = if (ok) null else "${FoxFailurePolicy.E_IPC}: $detail"
}

/// Callbacks of ONE bind attempt (one ServiceConnection on Android). A fresh
/// object per attempt, so a late callback of an abandoned attempt can never be
/// mistaken for the current one.
interface FoxBindCallbacks<B> {
    fun onConnected(binder: B?)
    fun onNullBinding()
    fun onDisconnected()
    fun onBindingDied()
}

/// What [FoxBinder] needs from the platform. Android: [FoxCoreClient]; tests:
/// a deterministic fake of the system's service-binding rules.
interface FoxBindPort<B> {
    /// Context.bindService(BIND_AUTO_CREATE) with a connection that forwards to [cb].
    fun bind(cb: FoxBindCallbacks<B>): Boolean
    /// Context.unbindService for [cb]'s connection. Must be safe to call after
    /// bind() returned false (the platform requires it) and more than once.
    fun unbind(cb: FoxBindCallbacks<B>)
    /// Raw PING over [binder]; returns the service instance nonce, or null.
    fun ping(binder: B, timeoutMs: Long): Long?
    /// pids of this app's ":fox" processes (same uid), excluding the caller.
    fun foxPids(): List<Int>
    fun kill(pid: Int)
    fun sleep(ms: Long)
    /// P1.4: is [binder]'s remote process still alive (IBinder.isBinderAlive)?
    /// Catches a dead :fox whose onServiceDisconnected has not arrived yet.
    fun isAlive(binder: B): Boolean = true
    /// P1.4: platform facts that explain a bindService()=false, appended to
    /// the final REFUSED diagnostic: the exact component bound, its manifest
    /// registration (enabled / exported / process), this caller's
    /// importance and standby bucket, live :fox pids. Never throws.
    fun diagnose(): String = ""
}

/// Pure-JVM bind lifecycle for the main-process side of ":fox" (unit-tested).
///
/// Root cause it fixes (device: enabled=true, health "bind failed"): the
/// system caches the IBinder a service returns from onBind — INCLUDING null —
/// for as long as that service instance lives, and calls onBind again only
/// for a new instance. The pre-P1.2 client kept its connection bound after
/// onNullBinding (and after a timeout / failed PING), so the null-binding
/// FoxCoreService instance (created while Fox was OFF, e.g. the POC's final
/// "disable" + "load") was never destroyed; every later bind with the same
/// ServiceConnection got the cached null binder again without onBind running,
/// and the long-lived ":fox" process also kept its cached OFF preference.
///
/// Rules:
///  * every failed attempt (bindService=false, null binding, timeout, binder
///    death, failed PING) is unbound immediately, so the service instance
///    can be destroyed and the next bind reaches a fresh onBind;
///  * a new connection object per attempt;
///  * at most ONE recovery per [bind] call: when the failure points at a stale
///    ":fox" (null binding while the main process says Fox is ON, timeout,
///    failed PING, early death), leftover ":fox" processes of this app are
///    ended (none can hold a working link: there is no live binder) and the
///    bind is tried once more. A system refusal (bindService=false) and a null
///    binding while Fox is OFF are final. No unbounded retries.
class FoxBinder<B>(
    private val port: FoxBindPort<B>,
    /// Main-process view of the runtime flag (FoxFeature.enabled).
    private val expectEnabled: () -> Boolean,
    /// The live link was lost (onServiceDisconnected / onBindingDied after OK).
    private val onLost: () -> Unit,
) {
    companion object {
        const val RECOVERY_DELAY_MS = 400L
        /// Wait before the single retry after bindService()=false (P1.3):
        /// longer than the system's first crashed-service restart delay (1 s).
        const val REFUSED_RETRY_DELAY_MS = 1_500L
    }

    class Bound<B>(val binder: B, val instance: Long)

    private inner class Attempt : FoxBindCallbacks<B> {
        val latch = CountDownLatch(1)
        @Volatile var event: FoxBindStatus? = null
        @Volatile var binder: B? = null
        @Volatile var live = false
        @Volatile var released = false

        private fun settle(s: FoxBindStatus, b: B? = null) {
            synchronized(this) {
                if (event != null) return
                binder = b
                event = s
            }
            latch.countDown()
        }

        override fun onConnected(binder: B?) {
            if (binder == null) settle(FoxBindStatus.NULL_BINDING) else settle(FoxBindStatus.OK, binder)
        }

        override fun onNullBinding() = settle(FoxBindStatus.NULL_BINDING)

        override fun onDisconnected() {
            // P1.3: the :fox process died under a live link. Unbind at once:
            // a BIND_AUTO_CREATE connection left bound makes the system
            // schedule a background restart of the crashed service (with
            // backoff), which competes with — and on some ROMs blocks — the
            // fresh bind the client makes next (device A10:
            // "bindService=false" right after a force-kill).
            if (live) {
                onLost()
                this@FoxBinder.release(this)
            }
        }

        override fun onBindingDied() {
            if (live) {
                onLost()
                this@FoxBinder.release(this)
            } else {
                settle(FoxBindStatus.DIED)
            }
        }
    }

    @Volatile private var current: Attempt? = null
    @Volatile var bound: Bound<B>? = null
        private set
    @Volatile var attempts = 0
        private set

    /// P1.4: drops a link whose remote process is already dead but whose
    /// death callback has not been delivered (yet). Returns true if dropped.
    @Synchronized fun dropIfDead(): Boolean {
        val b = bound ?: return false
        val alive = runCatching { port.isAlive(b.binder) }.getOrDefault(false)
        if (alive) return false
        val a = current
        onLost()
        if (a != null) release(a) else bound = null
        return true
    }

    @Synchronized fun bind(timeoutMs: Long): FoxBindResult {
        release()
        val first = bindOnce(timeoutMs)
        val stale = when (first.status) {
            FoxBindStatus.NULL_BINDING -> expectEnabled()
            FoxBindStatus.TIMEOUT, FoxBindStatus.PING_FAILED, FoxBindStatus.DIED -> true
            // P1.3: a refusal right after a :fox death is usually transient
            // (service restart pending / OEM process-start throttling). One
            // delayed retry, only while Fox is ON; no process is killed.
            FoxBindStatus.REFUSED -> expectEnabled()
            FoxBindStatus.OK -> false
        }
        if (!stale) {
            return when (first.status) {
                FoxBindStatus.NULL_BINDING -> first.copy(detail = first.detail + "; Fox is disabled")
                FoxBindStatus.REFUSED -> first.copy(detail = first.detail + diag())
                else -> first
            }
        }
        if (first.status == FoxBindStatus.REFUSED) {
            port.sleep(REFUSED_RETRY_DELAY_MS)
        } else {
            port.foxPids().forEach { port.kill(it) }
            port.sleep(RECOVERY_DELAY_MS)
        }
        val second = bindOnce(timeoutMs)
        return if (second.ok) {
            second.copy(recoveredStale = true)
        } else {
            val how = if (first.status == FoxBindStatus.REFUSED) "one delayed retry" else "one stale :fox recovery"
            // A refusal is the system's answer, not a callback timeout: name
            // the platform facts that explain it (P1.4, device A10).
            val why = if (second.status == FoxBindStatus.REFUSED) diag() else ""
            second.copy(detail = "${second.detail} (after $how; first attempt: ${first.detail})$why")
        }
    }

    private fun diag(): String = runCatching { port.diagnose() }.getOrDefault("").let { if (it.isBlank()) "" else " [$it]" }

    private fun bindOnce(timeoutMs: Long): FoxBindResult {
        attempts++
        val a = Attempt()
        val accepted = try {
            port.bind(a)
        } catch (e: RuntimeException) { // SecurityException etc.
            release(a)
            return FoxBindResult(FoxBindStatus.REFUSED, "bind refused (${e.javaClass.simpleName}: ${e.message})")
        }
        if (!accepted) {
            release(a)
            return FoxBindResult(FoxBindStatus.REFUSED, "bind refused (bindService=false)")
        }
        if (!a.latch.await(timeoutMs, TimeUnit.MILLISECONDS)) {
            release(a)
            return FoxBindResult(FoxBindStatus.TIMEOUT, "bind timeout after $timeoutMs ms")
        }
        when (a.event) {
            FoxBindStatus.NULL_BINDING -> {
                release(a)
                return FoxBindResult(FoxBindStatus.NULL_BINDING, "null binding (:fox refused the bind)")
            }
            FoxBindStatus.DIED -> {
                release(a)
                return FoxBindResult(FoxBindStatus.DIED, "binding died before the handshake")
            }
            else -> Unit
        }
        val b = a.binder ?: run {
            release(a)
            return FoxBindResult(FoxBindStatus.NULL_BINDING, "null binding (:fox refused the bind)")
        }
        val inst = try {
            port.ping(b, timeoutMs)
        } catch (e: RuntimeException) {
            null
        }
        if (inst == null || inst == 0L) {
            release(a)
            return FoxBindResult(FoxBindStatus.PING_FAILED, "binder PING failed (no handshake reply within $timeoutMs ms)")
        }
        a.live = true
        current = a
        bound = Bound(b, inst)
        return FoxBindResult(FoxBindStatus.OK, "bound")
    }

    /// P1.5: waits until [pid] is no longer one of this app's ":fox" pids,
    /// polling every [stepMs], at most [timeoutMs]. Bounded; never kills.
    fun awaitGone(pid: Int, timeoutMs: Long, stepMs: Long = 50): Boolean {
        var waited = 0L
        while (true) {
            val pids = runCatching { port.foxPids() }.getOrDefault(emptyList())
            if (pid !in pids) return true
            if (waited >= timeoutMs) return false
            port.sleep(stepMs)
            waited += stepMs
        }
    }

    /// Unbinds the current link (if any).
    fun release() {
        current?.let { release(it) }
    }

    private fun release(a: Attempt) {
        synchronized(a) {
            if (a.released) return
            a.released = true
            a.live = false
        }
        if (current === a) {
            current = null
            bound = null
        }
        runCatching { port.unbind(a) }
    }
}
