package com.chakcaad.aethone.net

import java.util.concurrent.atomic.AtomicInteger

/**
 * Security Phase 1.2 — a controllable model of the AOSP VPN contract the
 * TUN code depends on, written from the platform source
 * (frameworks/base services/core/java/com/android/server/connectivity/Vpn.java,
 * core/java/android/net/VpnService.java), NOT from AETHONE's implementation:
 *
 *  * `establish()` returns null ONLY when the caller is not the prepared
 *    owner (mOwnerUID) or its consent appop is gone; otherwise it throws or
 *    returns a new interface, which becomes THE VPN interface (the old one
 *    is reset: valid fd, carries nothing).
 *  * An exception thrown EARLY leaves the old interface untouched; one
 *    thrown LATE (after startNewNetworkAgent / jniReset) leaves the old
 *    interface dead while its fd stays open.
 *  * `prepare(pkg)` is not a query: for a pre-consented package that is not
 *    the current owner (and no other always-on package) it runs
 *    prepareInternal(pkg) — the current owner's interface is reset and the
 *    owner gets a ONE-WAY onRevoke — and returns true.
 *  * prepareInternal resets our interface BEFORE the revoke is delivered;
 *    the revoke is queued and delivered when the test says so (binder).
 *  * Closing the fd of the active interface removes the VPN network (the
 *    system never falls back to an older descriptor).
 */
class AospVpnFake {
    enum class Throw { EARLY, LATE }

    inner class Fd(val id: Int) {
        @Volatile var closes = 0
        @Volatile var active = false // the system's VPN interface right now
        val open get() = closes == 0
        fun close() {
            synchronized(this@AospVpnFake) {
                closes++
                if (engineReading === this) closedWhileRead += this
                if (activeIface === this) activeIface = null // interfaceRemoved: VPN gone
                active = false
            }
        }
        override fun toString() = "fd$id"
    }

    val me = "aethone"

    @Volatile var ownerPkg: String = me
    val consented = mutableSetOf(me)
    var alwaysOnPkg: String? = null

    /** mInterface when it belongs to us (null = none of ours is active). */
    @Volatile var activeIface: Fd? = null
        private set

    /** Bound (mConnection) once we established at least once -> revokes are sent. */
    private var bound = false
    val pendingRevokes = ArrayDeque<String>()

    val all = ArrayList<Fd>()
    private val ids = AtomicInteger()

    /** Calls of prepare() by AETHONE (the guard must never need one). */
    val prepareCalls = AtomicInteger()
    val takeoversByUs = AtomicInteger()

    var throwNext: Throw? = null

    /** Forces a null although owner + consent are intact (an OEM deviation
     *  from the AOSP contract; used to prove the fail-safe reporting). */
    var forceNullNext = false

    /** Runs inside establish() before its first gate (a racing binder). */
    var beforeEstablish: (() -> Unit)? = null

    /** The fd the (modelled) native engine reads; set by the test's engine. */
    @Volatile var engineReading: Fd? = null
    val closedWhileRead = ArrayList<Fd>()

    fun establish(): Fd? {
        beforeEstablish?.let { beforeEstablish = null; it() }
        synchronized(this) {
            if (ownerPkg != me) return null
            if (me !in consented) return null
            if (forceNullNext) { forceNullNext = false; return null }
            throwNext?.let { mode ->
                throwNext = null
                if (mode == Throw.LATE) { // old agent disconnected + old iface reset, state "restored"
                    activeIface?.active = false
                }
                throw IllegalStateException("establish threw ($mode)")
            }
            val fd = Fd(ids.incrementAndGet())
            all += fd
            activeIface?.active = false // seamless handover: old one reset
            activeIface = fd
            fd.active = true
            bound = true
            return fd
        }
    }

    /** The typed result exactly as AethoneVpnService.newHoldFd builds it. */
    fun tryEstablish(): TunGuard.Establish<Fd> = try {
        establish()?.let { TunGuard.Establish.Ok(it) } ?: TunGuard.Establish.NotPrepared
    } catch (t: Throwable) {
        TunGuard.Establish.Threw(t)
    }

    /** VpnService.prepare(ctx) for [pkg] — Vpn.prepare(pkg, null). */
    @Synchronized fun prepare(pkg: String = me): Boolean {
        if (pkg == me) prepareCalls.incrementAndGet()
        if (alwaysOnPkg != null && alwaysOnPkg != pkg && ownerPkg != pkg) return false
        if (ownerPkg != pkg) {
            if (pkg in consented) {
                if (pkg == me && ownerPkg != me) takeoversByUs.incrementAndGet()
                prepareInternal(pkg); return true
            }
            return false
        }
        if (pkg !in consented) { prepareInternal(LEGACY); return false }
        return true
    }

    @Synchronized fun prepareInternal(newPkg: String) {
        if (ownerPkg == me) {
            activeIface?.active = false // agentDisconnect + jniReset
            activeIface = null
            if (bound) { pendingRevokes += "revoke"; bound = false }
        }
        ownerPkg = newPkg
    }

    /** Another app's consent dialog / its own prepare(): Vpn.prepare(null, other). */
    @Synchronized fun otherVpnTakesOver(pkg: String = OTHER): Boolean {
        if (alwaysOnPkg != null && alwaysOnPkg != pkg) return false
        consented += pkg
        prepareInternal(pkg)
        return true
    }

    /** Settings › VPN › Disconnect: prepareVpn(ourPkg, LEGACY_VPN). */
    @Synchronized fun userDisconnectsInSettings() { if (ownerPkg == me) prepareInternal(LEGACY) }

    /** Delivers queued one-way revokes to [onRevoke] (the binder thread). */
    fun deliverRevokes(onRevoke: () -> Unit): Int {
        var n = 0
        while (true) {
            synchronized(this) { if (pendingRevokes.isEmpty()) return n; pendingRevokes.removeFirst() }
            onRevoke(); n++
        }
    }

    /** Is tunneled traffic held inside an interface of ours right now? */
    val ourInterfaceUp: Boolean
        @Synchronized get() = ownerPkg == me && activeIface?.let { it.open && it.active } == true

    companion object {
        const val OTHER = "com.other.vpn"
        const val LEGACY = "[Legacy VPN]"
    }
}

/**
 * The (modelled) zeptun engine + EngineLifecycle: one engine at a time, a
 * stop may be PENDING (the native side still reads the fd) until
 * [completeStop]; teardown hands the fd it served to
 * [TunGuard.onEngineStopped] — the same call order as AethoneVpnService.
 */
class EngineModel(private val vpn: AospVpnFake, private val guard: TunGuard<AospVpnFake.Fd>) {
    @Volatile var reading: AospVpnFake.Fd? = null
        private set
    @Volatile var running = false
        private set
    @Volatile var stopPending = false
        private set
    private var stopping = false

    @Synchronized fun start(fd: AospVpnFake.Fd) {
        reading = fd; running = true; vpn.engineReading = fd
    }

    /** [async]=true leaves the stop PENDING (native still reading). */
    fun stop(async: Boolean = false) {
        synchronized(this) {
            if (stopping || stopPending) return // JOINED: another stop owns it
            if (!running) {
                // NOT_RUNNING: plain teardown (no reader)
                guard.onEngineStopped(guard.session)
                return
            }
            running = false
            if (async) { stopPending = true; return }
            stopping = true
        }
        finish()
    }

    fun completeStop() {
        synchronized(this) {
            if (!stopPending) return
            stopPending = false
            stopping = true
        }
        finish()
    }

    private fun finish() {
        synchronized(this) { reading = null; vpn.engineReading = null }
        guard.onEngineStopped(guard.session) // teardown(reason, descriptor)
        synchronized(this) { stopping = false }
    }
}
