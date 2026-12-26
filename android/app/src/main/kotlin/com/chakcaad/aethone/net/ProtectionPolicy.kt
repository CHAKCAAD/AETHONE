package com.chakcaad.aethone.net

/**
 * Security Phase 1 (B) — the kill-switch decisions, as pure logic.
 *
 * What an app can really enforce on Android: while AETHONE's VpnService
 * holds an ESTABLISHED TUN, every tunneled app's packets go into it; with no
 * engine reading it they go nowhere (blocked). That is the in-app kill
 * switch — the "protection hold". What it can NOT enforce: anything after
 * the process dies (the TUN closes with it); only the system's Always-on VPN
 * + "Block connections without VPN" (lockdown) covers that, and only the user
 * (or a device admin) can turn it on. [ProtectionLevel] says which of the two
 * is in force, so the UI never claims more than is true.
 *
 * Stop kinds (who asked for the tunnel to go away):
 *  * USER       — the user disconnected: always a full teardown.
 *  * RECONNECT  — the app is replacing the session (failover, protocol or
 *                 mode switch, the walk's cleanup): hold the TUN so the swap
 *                 has no direct-traffic gap. Without the kill switch the
 *                 hold is BOUNDED ([RECONNECT_HOLD_MS]) so a walk that never
 *                 comes back cannot cut the user off indefinitely.
 *  * FAILURE    — the session ended in failure (core died for good, walk
 *                 exhausted): hold only with the kill switch / lockdown.
 *  * EXTERNAL   — the system started the service on its own (Always-on,
 *                 boot): there is no core without the app UI, so either hold
 *                 (kill switch / lockdown) or step aside honestly.
 *  * REVOKED    — another VPN took over / the user revoked consent: a hold is
 *                 impossible (establish() returns null) — teardown.
 *  * DESTROY    — the service itself is being destroyed — teardown.
 */
object ProtectionPolicy {
    /** Bounded reconnect hold without the kill switch. */
    const val RECONNECT_HOLD_MS = 60_000L

    enum class StopKind(val wire: String) {
        USER("user"), RECONNECT("reconnect"), FAILURE("failure"),
        EXTERNAL("external"), REVOKED("revoked"), DESTROY("destroy");

        companion object {
            /** Unknown / absent (older Dart) = RECONNECT: the bounded hold,
             *  never an unbounded block and never a gap. */
            fun parse(wire: String?): StopKind =
                entries.firstOrNull { it.wire == wire } ?: RECONNECT
        }
    }

    sealed class Decision {
        object Teardown : Decision()

        /** [deadlineMs] null = until the user reconnects or disconnects. */
        data class Hold(val deadlineMs: Long?) : Decision()
    }

    fun decide(kind: StopKind, killSwitch: Boolean, lockdown: Boolean, nowMs: Long): Decision {
        val enforce = killSwitch || lockdown
        return when (kind) {
            StopKind.USER, StopKind.REVOKED, StopKind.DESTROY -> Decision.Teardown
            StopKind.RECONNECT ->
                Decision.Hold(if (enforce) null else nowMs + RECONNECT_HOLD_MS)
            StopKind.FAILURE, StopKind.EXTERNAL ->
                if (enforce) Decision.Hold(null) else Decision.Teardown
        }
    }
}

/** What protects the device right now — the honest status line. */
enum class ProtectionLevel(val wire: String) {
    /** System Always-on + lockdown: enforced by Android even if AETHONE dies. */
    SYSTEM_LOCKDOWN("system-lockdown"),

    /** AETHONE's own hold/kill switch: enforced while its process lives. */
    APP_KILL_SWITCH("app-kill-switch"),

    /** Nothing blocks traffic when the tunnel is not up. */
    NONE("none");

    companion object {
        fun of(killSwitch: Boolean, lockdown: Boolean?): ProtectionLevel = when {
            lockdown == true -> SYSTEM_LOCKDOWN
            killSwitch -> APP_KILL_SWITCH
            else -> NONE
        }
    }
}

/**
 * The hold bookkeeping (one hold at a time, generation-tagged so a stale
 * expiry timer can never release a newer hold). Not thread-safe by itself:
 * the service calls it under its own lock / on the main thread.
 */
class HoldState {
    data class Hold(val generation: Int, val reason: String, val sinceMs: Long, val deadlineMs: Long?)

    @Volatile
    var current: Hold? = null
        private set
    private var generation = 0

    fun enter(reason: String, nowMs: Long, deadlineMs: Long?): Hold {
        val prev = current
        // An indefinite hold is never shortened by a later bounded one, and a
        // later deadline never shortens an earlier, longer one either.
        val deadline = when {
            prev == null -> deadlineMs
            prev.deadlineMs == null || deadlineMs == null -> null
            else -> maxOf(prev.deadlineMs, deadlineMs)
        }
        val h = Hold(++generation, reason, prev?.sinceMs ?: nowMs, deadline)
        current = h
        return h
    }

    /** Escalates a running hold to indefinite (e.g. the kill switch was
     *  switched on, or a terminal failure arrived with the kill switch on). */
    fun makeIndefinite(reason: String): Hold? {
        val prev = current ?: return null
        val h = prev.copy(generation = ++generation, reason = reason, deadlineMs = null)
        current = h
        return h
    }

    /** True when [generation] is still the live hold and its deadline passed. */
    fun isExpired(generation: Int, nowMs: Long): Boolean {
        val h = current ?: return false
        return h.generation == generation && h.deadlineMs != null && nowMs >= h.deadlineMs
    }

    fun release(): Hold? {
        val h = current
        current = null
        return h
    }
}
