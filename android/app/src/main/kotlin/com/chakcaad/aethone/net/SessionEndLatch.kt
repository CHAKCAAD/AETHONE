package com.chakcaad.aethone.net

/**
 * Revoke lifecycle cleanup (2026-12-16) — the FIRST terminal cause of a
 * tunnel session wins, and the teardown body runs once per session.
 *
 * Why: AethoneVpnService reaches its teardown from several roads, often for
 * ONE session end. After a VPN takeover, onRevoke tears the tunnel down
 * ("revoked", binder thread); Dart then runs its terminal cleanup, whose
 * `stopVpn` lands on [com.chakcaad.aethone.AethoneVpnService.requestStop]
 * → stopFromUser → a second teardown that logged `tunnel down (user-stop)`
 * whenever it beat onDestroy (Redmi S6b, 2026-12-16 16:08:37); onDestroy
 * then logged a third `tunnel down (destroy)`. Only the first is the real
 * end; the others are lifecycle cleanup of a session that already ended
 * (service stop, foreground removal, stop generation) and must neither be
 * recorded as a new end cause nor re-run the per-session teardown.
 *
 * Rules:
 *  * [begin] — a start of session `n` was accepted: a new session, nothing
 *    ended yet;
 *  * [end] with `terminal = true` — the first call after [begin] is
 *    [Verdict.FIRST] (record the cause, run the teardown); every later one
 *    is [Verdict.DUPLICATE] (the cause stays, no teardown body);
 *  * `terminal = false` — a stop that does NOT end the session (a protection
 *    hold for a reconnect, a port/mode restart inside one start): the
 *    teardown runs as before and the session stays open for its real end;
 *  * a call carrying an OLDER session than the current one is
 *    [Verdict.STALE]: it never touches the newer session;
 *  * before any [begin] (an idle service: the system's own destroy) the
 *    verdict is [Verdict.NO_SESSION] and the caller keeps the pre-existing
 *    conservative behaviour (full idempotent teardown).
 *
 * Thread-safe: onRevoke runs on a binder thread, user stops on the main
 * thread, a deferred engine stop on its own thread.
 */
class SessionEndLatch {
    enum class Verdict { FIRST, DUPLICATE, NON_TERMINAL, STALE, NO_SESSION }

    private var session: Int? = null
    private var cause: String? = null

    /** The first terminal cause of the current session (null = not ended). */
    @get:Synchronized
    val endedBy: String? get() = cause

    /** The session the latch currently tracks (null = none began). */
    @get:Synchronized
    val current: Int? get() = session

    /** A start of [sessionId] was accepted: a fresh session. */
    @Synchronized
    fun begin(sessionId: Int) {
        session = sessionId
        cause = null
    }

    /**
     * A teardown road was taken for [reason]. [forSession] is the session
     * the caller acts for (null = the current one).
     */
    @Synchronized
    fun end(reason: String, terminal: Boolean = true, forSession: Int? = null): Verdict {
        val s = session ?: return Verdict.NO_SESSION
        if (forSession != null && forSession < s) return Verdict.STALE
        if (cause != null) return Verdict.DUPLICATE
        if (!terminal) return Verdict.NON_TERMINAL
        cause = reason
        return Verdict.FIRST
    }

    /** Whether a verdict must run the per-session teardown body. */
    fun runsTeardown(v: Verdict): Boolean =
        v == Verdict.FIRST || v == Verdict.NON_TERMINAL || v == Verdict.NO_SESSION
}
