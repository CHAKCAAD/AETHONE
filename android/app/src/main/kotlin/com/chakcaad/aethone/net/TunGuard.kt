package com.chakcaad.aethone.net

/**
 * Security Phase 1.1 / 1.2 — the single owner of AETHONE's TUN file
 * descriptors, as pure, JVM-testable logic.
 *
 * Two logical roles can exist:
 *  * [session] — the real tunnel's TUN, read by the zeptun engine;
 *  * [hold]    — a blocking TUN nobody reads (the protection hold / kill
 *                switch): every tunneled packet that enters it is dropped.
 *
 * Invariants (derived from the security requirement, not from an
 * implementation):
 *
 *  I1 While a hold is wanted, AETHONE never closes the last interface that
 *     owns the VPN network unless a replacement already owns it, and never
 *     holds two blocking interfaces at once.
 *  I2 A descriptor the engine may still read is never closed before the
 *     engine has stopped ([onEngineStopped]); closing it earlier risks the
 *     fd number being reused under a live reader.
 *  I3 Every descriptor has exactly one logical owner and is closed exactly
 *     once (no leak, no double close).
 *  I4 (Phase 1.2) No security state is inferred from a stale consent check
 *     or from a descriptor merely being OPEN. An open ParcelFileDescriptor
 *     is not proof of an active VPN interface: on revoke / takeover Android
 *     resets our interface while our descriptor stays open (AOSP
 *     Vpn.prepareInternal: agentDisconnect + jniReset, then a ONE-WAY
 *     onRevoke). Only two things are evidence:
 *       - a successful `Builder.establish()` (the system made THIS interface
 *         the VPN network, atomically under its Vpn lock) -> VERIFIED hold;
 *       - `establish()` returning null, which AOSP returns ONLY when we are
 *         not the prepared owner or our consent appop is gone
 *         (Vpn.establish: `callingUid != mOwnerUID` / `!isVpnServicePreConsented`)
 *         -> CONSENT_LOST, never a transient failure, never adoptable;
 *     plus [onRevoked] (the system telling us). An exception from
 *     establish() proves neither: Vpn.establish may already have
 *     disconnected the old network agent / reset the old interface before it
 *     threw. The session descriptor is then kept (closing it can only open a
 *     path) but the hold is UNVERIFIED and must be reported as unknown.
 *
 * Phase 1.1 took `consent` from `VpnService.prepare() == null` sampled
 * BEFORE establish() and adopted the session on ANY null: a revoke between
 * the two made AETHONE adopt an interface Android had already torn down and
 * report "blocking". Worse, prepare() is not a query: for a pre-consented
 * package that is not the current owner it calls prepareInternal(ourPkg),
 * i.e. it silently takes the VPN back from the app the user just switched
 * to. So this class takes no consent flag at all: establish() is the
 * authority, revocations come in through [onRevoked], and a [ticket] /
 * epoch makes any result that raced a revoke stale.
 *
 * Thread-safety: every mutation runs under [lock]; descriptors are closed
 * OUTSIDE the lock, after ownership moved; the establish callback (a binder
 * call) runs outside the lock.
 */
class TunGuard<H : Any>(private val closer: (H) -> Unit) {

    /** The typed result of one `Builder.establish()` attempt. */
    sealed class Establish<out H> {
        /** A new interface now owns the VPN network. */
        data class Ok<H>(val fd: H) : Establish<H>()

        /** establish() returned null: not prepared / consent revoked. */
        object NotPrepared : Establish<Nothing>()

        /** establish() (or building its parameters) threw. */
        data class Threw(val error: Throwable) : Establish<Nothing>()
    }

    /** How a blocking interface was secured before the engine stops. */
    enum class Cover {
        /** A fresh blocking TUN was established (verified, seamless handover). */
        NEW_HOLD,

        /** A verified blocking TUN was already in place; kept as is. */
        KEPT_HOLD,

        /** establish() threw: the still-open session descriptor is kept as
         *  the hold, but nothing proves it still owns the VPN network ->
         *  UNVERIFIED (reported as unknown, never as blocking). */
        ADOPTED_UNVERIFIED,

        /** establish() returned null, or a revoke was seen: Android has
         *  given the VPN to nobody / someone else. Nothing can be held. */
        CONSENT_LOST,

        /** establish() threw and there is no interface to keep. */
        NO_INTERFACE;

        /** Something of ours is kept in place as the block. */
        val holds: Boolean get() = this == NEW_HOLD || this == KEPT_HOLD || this == ADOPTED_UNVERIFIED
    }

    /** An atomic view for status reporting. */
    data class Snapshot(
        val session: Boolean,
        val hold: Boolean,
        val holdVerified: Boolean,
        val consentLost: Boolean,
        val awaitingEngineStop: Int,
        val adoptions: Int,
    )

    private val lock = Any()

    @Volatile var session: H? = null
        private set

    @Volatile var hold: H? = null
        private set

    /** The hold came from a successful establish() and no revoke since. */
    @Volatile var holdVerified: Boolean = false
        private set

    /** Android revoked us / gave the VPN to someone else (latched until a
     *  new session is established by an explicit start). */
    @Volatile var consentLost: Boolean = false
        private set

    /** How many times a hold could not be built and the session was kept
     *  (unverified) instead — diagnostics. */
    @Volatile var adoptions: Int = 0
        private set

    /** The descriptor the engine may be reading (set when a session is
     *  installed, cleared by [onEngineStopped]). */
    private var engineFd: H? = null

    /** Descriptors whose owner let go while the engine may still read them:
     *  closed by [onEngineStopped]. */
    private val awaitingEngineStop = ArrayList<H>()

    /** Bumped by every [onRevoked]; results obtained under an older ticket
     *  are stale. */
    private var epoch = 0L

    val anyOpen: Boolean get() = session != null || hold != null

    fun ticket(): Long = synchronized(lock) { epoch }

    fun revokedSince(ticket: Long): Boolean = synchronized(lock) { epoch != ticket }

    fun snapshot(): Snapshot = synchronized(lock) {
        Snapshot(
            session = session != null,
            hold = hold != null,
            holdVerified = hold != null && holdVerified && !consentLost,
            consentLost = consentLost,
            awaitingEngineStop = awaitingEngineStop.size,
            adoptions = adoptions,
        )
    }

    /**
     * Secure a blocking interface BEFORE the engine is stopped. Never calls
     * VpnService.prepare(); [establishHold] is the authority.
     */
    fun coverBeforeStop(establishHold: () -> Establish<H>): Cover {
        val ticket: Long
        synchronized(lock) {
            if (consentLost) return Cover.CONSENT_LOST
            if (hold != null && holdVerified) return Cover.KEPT_HOLD
            ticket = epoch
        }
        val result = try { establishHold() } catch (t: Throwable) { Establish.Threw(t) }
        val toClose = ArrayList<H>()
        val cover = synchronized(lock) {
            if (epoch != ticket || consentLost) {
                // A revoke raced this attempt: whatever it produced was (or
                // is about to be) reset by the system. Never kept as a hold.
                // The latch is NOT re-set here: the revoke set it, and a
                // newer explicit session may legitimately have cleared it
                // since — a stale callback must not undo that.
                if (result is Establish.Ok) toClose += result.fd
                Cover.CONSENT_LOST
            } else {
                when (result) {
                    is Establish.Ok -> {
                        hold?.let { retireLocked(it, toClose) } // a concurrent cover / unverified hold
                        hold = result.fd
                        holdVerified = true
                        Cover.NEW_HOLD
                    }
                    is Establish.NotPrepared -> {
                        consentLost = true
                        Cover.CONSENT_LOST
                    }
                    is Establish.Threw -> when {
                        hold != null -> if (holdVerified) Cover.KEPT_HOLD else Cover.ADOPTED_UNVERIFIED
                        session != null -> {
                            hold = session
                            session = null
                            holdVerified = false
                            adoptions++
                            Cover.ADOPTED_UNVERIFIED
                        }
                        else -> Cover.NO_INTERFACE
                    }
                }
            }
        }
        toClose.forEach { safeClose(it) }
        return cover
    }

    /**
     * A new real TUN was established (by an explicit start whose establish
     * ran under [ticket]): it now owns the VPN network, so the hold and any
     * older session are released — in that order. A revoke since [ticket]
     * keeps [consentLost] latched (the new descriptor is already dead).
     */
    fun installSession(fd: H, ticket: Long) {
        val toClose = ArrayList<H>()
        synchronized(lock) {
            hold?.let { retireLocked(it, toClose) }
            hold = null
            holdVerified = false
            session?.takeIf { it !== fd }?.let { retireLocked(it, toClose) }
            session = fd
            engineFd = fd
            if (ticket == epoch) consentLost = false
        }
        toClose.forEach { safeClose(it) }
    }

    /**
     * An explicit start's own `establish()` (run under [ticket]) returned
     * null: per AOSP we are no longer the prepared owner / our consent is
     * gone. Latched exactly like a revoke (a newer revoke already did).
     */
    fun onEstablishRefused(ticket: Long) {
        synchronized(lock) { if (ticket == epoch) consentLost = true }
    }

    /**
     * A start was abandoned AFTER its engine is gone (never existed, or was
     * stopped by the lifecycle). With [holdActive] the device must stay
     * blocked: keep / build a hold first and only then close the session —
     * or keep the session (unverified) when establish threw. Without a hold
     * the session is simply closed.
     */
    fun onStartAbandoned(holdActive: Boolean, establishHold: () -> Establish<H>): Cover {
        onEngineStopped(null)
        val (s, h, verified, lost) = synchronized(lock) { Quad(session, hold, holdVerified, consentLost) }
        if (s == null) {
            return when {
                lost -> Cover.CONSENT_LOST
                h == null -> Cover.NO_INTERFACE
                verified -> Cover.KEPT_HOLD
                else -> Cover.ADOPTED_UNVERIFIED
            }
        }
        if (!holdActive) {
            closeSession()
            return Cover.NO_INTERFACE
        }
        val cover = coverBeforeStop(establishHold)
        if (cover == Cover.NEW_HOLD || cover == Cover.KEPT_HOLD || cover == Cover.CONSENT_LOST) closeSession()
        return cover
    }

    /**
     * The engine has stopped (teardown after nativeStop, or a start that
     * never got an engine): nothing reads any descriptor now. Closes the
     * session descriptor it was serving ([fdAtStop], if still the session)
     * and everything that was waiting for the engine. A descriptor adopted
     * as the hold is never closed here — the hold owns it.
     */
    fun onEngineStopped(fdAtStop: H?) {
        val toClose = ArrayList<H>()
        synchronized(lock) {
            engineFd = null
            if (fdAtStop != null && fdAtStop === session) {
                session = null
                toClose += fdAtStop
            }
            toClose += awaitingEngineStop
            awaitingEngineStop.clear()
        }
        toClose.forEach { safeClose(it) }
    }

    /**
     * Android revoked the VPN (onRevoke: the interface is already reset by
     * the system). Latches [consentLost], makes every in-flight cover stale
     * and releases the hold. The session stays with the engine: its
     * teardown closes it once the engine has stopped (I2).
     */
    fun onRevoked() {
        val toClose = ArrayList<H>()
        synchronized(lock) {
            epoch++
            consentLost = true
            hold?.let { retireLocked(it, toClose) }
            hold = null
            holdVerified = false
        }
        toClose.forEach { safeClose(it) }
    }

    fun closeSession() {
        val toClose = ArrayList<H>()
        synchronized(lock) {
            session?.let { retireLocked(it, toClose) }
            session = null
        }
        toClose.forEach { safeClose(it) }
    }

    fun releaseHold() {
        val toClose = ArrayList<H>()
        synchronized(lock) {
            hold?.let { retireLocked(it, toClose) }
            hold = null
            holdVerified = false
        }
        toClose.forEach { safeClose(it) }
    }

    fun releaseAll() {
        val toClose = ArrayList<H>()
        synchronized(lock) {
            session?.let { retireLocked(it, toClose) }
            hold?.let { retireLocked(it, toClose) }
            session = null
            hold = null
            holdVerified = false
        }
        toClose.forEach { safeClose(it) }
    }

    /** I2: a descriptor the engine may read waits for [onEngineStopped]. */
    private fun retireLocked(h: H, toClose: MutableList<H>) {
        if (h === engineFd) {
            if (awaitingEngineStop.none { it === h }) awaitingEngineStop += h
        } else if (toClose.none { it === h }) {
            toClose += h
        }
    }

    private data class Quad<A, B, C, D>(val a: A, val b: B, val c: C, val d: D)

    private fun safeClose(h: H) {
        try { closer(h) } catch (_: Throwable) { }
    }
}
