package com.chakcaad.aethone.net

/**
 * AHRE M6 — TUN preservation, level 1 (architecture §11): "hold on the same
 * target". Pure logic (JVM-tested); [com.chakcaad.aethone.AethoneVpnService]
 * applies it behind Dart's `AhreFlags.tunReuse` (default OFF).
 *
 * During a same-route recovery Dart restarts only the core. Instead of the
 * `stopVpn('reconnect')` road (blocking hold TUN, then a fresh session TUN),
 * it asks native to KEEP the live session TUN and zeptun as they are. zeptun
 * keeps relaying into the dead loopback listener: every flow is refused
 * (RST / ICMP-unreachable), the TUN stays the default route for IPv4 and
 * IPv6, DNS is fake-IP with remote resolution — nothing reaches the physical
 * network (fail-closed by construction, the same property a hold TUN has).
 * The next start of the same target re-enters the existing "already
 * serving" path; a different target takes the existing hold-then-restart
 * path. Neither path is changed here.
 *
 * A keep is granted ONLY when native itself can see a verified live session:
 *  * the request names the live session (no stamp / older stamp / a session
 *    the stop generation already covers is refused — StopGate semantics);
 *  * the engine is RUNNING over an installed TUN session;
 *  * no consent loss (revoke) is latched;
 *  * no protection hold owns the VPN network (a hold is already the
 *    fail-closed state; keeping would mean two owners).
 * Anything else is refused and Dart falls back to the unchanged
 * `stopVpn('reconnect')` road — the prior safe behavior.
 *
 * A keep is BOUNDED: the budget is clamped to [MIN_BUDGET_MS, MAX_BUDGET_MS]
 * and native arms its own watchdog. If no start of a newer session arrives
 * in time (a hung or killed Dart walk), native converts the keep into the
 * ordinary RECONNECT stop of that session — ProtectionPolicy then decides
 * hold or release exactly as it does today. Native never extends a keep.
 * When a newer start was noted but never delivered, that stop would be
 * stale by StopGate; [endAction] then ends the still-served kept session
 * directly (FORCE_STOP), so a keep can never outlive its budget.
 *
 * A user stop, any other stop, a revoke, a destroy or an accepted start ends
 * the keep at once (the service clears it in stopTunnel / onStartCommand).
 */
object RecoveryKeep {
    const val MIN_BUDGET_MS = 5_000L
    const val MAX_BUDGET_MS = 600_000L

    sealed class Decision {
        /** Keep the live TUN; the watchdog fires at [deadlineMs]. */
        data class Keep(val deadlineMs: Long, val budgetMs: Long) : Decision()

        /** Refused — Dart takes the unchanged reconnect stop road. */
        data class Refuse(val reason: String) : Decision()
    }

    fun decide(
        session: Int?,
        liveSession: Int,
        stopGeneration: Int,
        engineRunning: Boolean,
        tunSession: Boolean,
        consentLost: Boolean,
        holdActive: Boolean,
        budgetMs: Long?,
        nowMs: Long,
    ): Decision {
        if (session == null || session <= 0) return Decision.Refuse("no-session")
        if (session != liveSession || session <= stopGeneration) return Decision.Refuse("stale")
        if (consentLost) return Decision.Refuse("consent-lost")
        if (holdActive) return Decision.Refuse("hold-active")
        if (!tunSession) return Decision.Refuse("no-tun")
        if (!engineRunning) return Decision.Refuse("no-engine")
        if (budgetMs == null || budgetMs <= 0) return Decision.Refuse("bad-budget")
        val b = budgetMs.coerceIn(MIN_BUDGET_MS, MAX_BUDGET_MS)
        return Decision.Keep(deadlineMs = nowMs + b, budgetMs = b)
    }

    /** How an ending keep (watchdog / terminal failure) is carried out. */
    enum class EndAction {
        /** The ordinary session stop through StopGate (ProtectionPolicy). */
        GATED_STOP,

        /**
         * A newer start was NOTED but never accepted, so StopGate would call
         * the kept session's stop stale and leave zeptun serving a dead
         * listener with no owner. The service still serves the kept session:
         * end it through ProtectionPolicy WITHOUT advancing the stop
         * generation (the noted start, if it ever lands, stays valid).
         */
        FORCE_STOP,

        /** The service already moved on (a newer start was accepted). */
        NONE,
    }

    fun endAction(keepSession: Int, serviceSession: Int, liveSession: Int, stopGeneration: Int): EndAction {
        if (StopGate.decide(keepSession, liveSession, stopGeneration).apply) return EndAction.GATED_STOP
        return if (serviceSession == keepSession) EndAction.FORCE_STOP else EndAction.NONE
    }

    /**
     * The keep's bookkeeping. [generation] fences the watchdog: a watchdog
     * whose generation is no longer current does nothing.
     */
    class State {
        data class Active(val generation: Int, val session: Int, val deadlineMs: Long)

        @Volatile var current: Active? = null
            private set
        private var nextGeneration = 0

        @Synchronized
        fun begin(session: Int, deadlineMs: Long): Active {
            nextGeneration++
            val a = Active(nextGeneration, session, deadlineMs)
            current = a
            return a
        }

        /** Ends any keep (start accepted / stop / revoke / destroy). */
        @Synchronized
        fun clear(): Active? {
            val a = current
            current = null
            return a
        }

        /**
         * The watchdog for [generation] fired: returns the expired keep (and
         * clears it) only when it is still the current one.
         */
        @Synchronized
        fun expire(generation: Int): Active? {
            val a = current ?: return null
            if (a.generation != generation) return null
            current = null
            return a
        }
    }
}
