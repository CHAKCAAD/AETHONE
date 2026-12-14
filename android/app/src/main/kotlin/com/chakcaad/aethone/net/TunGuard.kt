package com.chakcaad.aethone.net

/**
 * Security Phase 1.1 (CRITICAL #1) — the single owner of AETHONE's TUN file
 * descriptors, as pure, JVM-testable logic.
 *
 * Two descriptors can exist:
 *  * [session] — the real tunnel's TUN, read by the zeptun engine;
 *  * [hold]    — a blocking TUN nobody reads (the protection hold / kill
 *                switch): every tunneled packet that enters it is dropped.
 *
 * The invariant this class enforces (derived from the security requirement,
 * not from the old implementation):
 *
 *   While AETHONE intends to keep tunneled traffic blocked, it NEVER closes
 *   the last interface that owns the VPN network unless a replacement
 *   interface already owns it — and it never holds two blocking
 *   interfaces at once.
 *
 * Phase 1 broke this in one path: when the hold TUN could not be
 * established (Builder.establish() returning null / throwing — e.g. a
 * transient system_server failure, a rejected Builder parameter), the
 * caller fell back to the full stop and closed the live session TUN with
 * no replacement — a direct-egress gap for every tunneled app.
 *
 * The fix: an established TUN whose engine has stopped IS a blocking
 * interface (zeptun's `.fd` device never closes the descriptor it is given;
 * the Java side owns it — native/zeptun/src/engine.zig `.fd` branch). So
 * when no fresh hold can be built, the still-open session descriptor is
 * ADOPTED as the hold: the engine stops, the descriptor stays open and
 * unread, and the kernel drops what enters it. Only when the VPN consent
 * itself is gone (VpnService.prepare() != null — another VPN took over or
 * the user revoked it; Android has already torn our interface down) is
 * nothing held, because nothing can be: the honest teardown.
 *
 * Thread-safety: every mutation runs under [lock]; descriptors are closed
 * OUTSIDE the lock, after ownership moved. The [establishHold] callback is
 * invoked outside the lock (it is a binder call).
 */
class TunGuard<H : Any>(private val closer: (H) -> Unit) {

    /** How a blocking interface was secured before the engine stops. */
    enum class Cover {
        /** A fresh blocking TUN was established (seamless handover). */
        NEW_HOLD,

        /** A blocking TUN was already in place; it is kept as is. */
        KEPT_HOLD,

        /** No fresh TUN could be built; the session's own (still open)
         *  descriptor became the hold. */
        ADOPTED_SESSION,

        /** Nothing can block: consent is gone, or no interface exists. */
        NONE,
    }

    private val lock = Any()

    @Volatile var session: H? = null
        private set

    @Volatile var hold: H? = null
        private set

    /** How many times a hold creation failed and the session was adopted
     *  instead (diagnostics; exposed in the protection status). */
    @Volatile var adoptions: Int = 0
        private set

    val anyOpen: Boolean get() = session != null || hold != null

    /**
     * Secure a blocking interface BEFORE the engine is stopped.
     * [consent] = VpnService.prepare(ctx) == null.
     */
    fun coverBeforeStop(consent: Boolean, establishHold: () -> H?): Cover {
        if (!consent) return Cover.NONE
        if (hold != null) return Cover.KEPT_HOLD
        val fresh = try { establishHold() } catch (_: Throwable) { null }
        var toClose: H? = null
        val cover = synchronized(lock) {
            when {
                fresh != null -> {
                    toClose = hold // a concurrent cover may have raced us
                    hold = fresh
                    Cover.NEW_HOLD
                }
                hold != null -> Cover.KEPT_HOLD
                session != null -> {
                    hold = session
                    session = null
                    adoptions++
                    Cover.ADOPTED_SESSION
                }
                else -> Cover.NONE
            }
        }
        toClose?.let { safeClose(it) }
        return cover
    }

    /**
     * A new real TUN was established: it now owns the VPN network, so the
     * hold (if any) can be closed — in that order. Any previous session
     * descriptor still registered is closed too (it can no longer carry
     * traffic once a newer interface replaced it).
     */
    fun installSession(fd: H) {
        val closing = synchronized(lock) {
            val out = listOfNotNull(hold, session?.takeIf { it !== fd })
            hold = null
            session = fd
            out
        }
        closing.forEach { safeClose(it) }
    }

    /**
     * A start was abandoned (establish ok but the engine never came up, or
     * any later start failure). With [holdActive] the device must stay
     * blocked: keep / build a hold first and only then close the session —
     * or adopt the session when no hold can be built. Without a hold the
     * session is simply closed (nothing was protected before this start).
     */
    fun onStartAbandoned(holdActive: Boolean, consent: Boolean, establishHold: () -> H?): Cover {
        if (session == null) {
            return if (hold != null) Cover.KEPT_HOLD else Cover.NONE
        }
        if (!holdActive || !consent) {
            closeSession()
            return Cover.NONE
        }
        val cover = coverBeforeStop(consent, establishHold)
        if (cover == Cover.NEW_HOLD || cover == Cover.KEPT_HOLD) closeSession()
        return cover
    }

    /**
     * The engine teardown closes the descriptor it was serving. A
     * descriptor that was ADOPTED as the hold is never closed here — the
     * hold owns it now.
     */
    fun closeSessionIf(fdAtStop: H?) {
        if (fdAtStop == null) return
        val close = synchronized(lock) {
            when {
                fdAtStop === hold -> false
                fdAtStop === session -> { session = null; true }
                else -> true // already detached: closing twice is harmless
            }
        }
        if (close) safeClose(fdAtStop)
    }

    fun closeSession() {
        val s = synchronized(lock) { session.also { session = null } }
        s?.let { safeClose(it) }
    }

    fun releaseHold() {
        val h = synchronized(lock) { hold.also { hold = null } }
        h?.let { safeClose(it) }
    }

    fun releaseAll() {
        val all = synchronized(lock) {
            listOfNotNull(session, hold).also { session = null; hold = null }
        }
        all.forEach { safeClose(it) }
    }

    private fun safeClose(h: H) {
        try { closer(h) } catch (_: Throwable) { }
    }
}
