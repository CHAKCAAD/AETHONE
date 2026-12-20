package com.chakcaad.aethone.fox

/// M2.0: how long a healthy, unbound ":fox" may stay warm (pure JVM,
/// unit-tested; driven by [FoxCoreClient]).
///
/// P1.5 keeps ":fox" alive after a successful health check so the next real
/// request skips a process start. Device P1.5.1 (Redmi Note 13 4G, SDK 35)
/// measured that warm process at about 49–53 MB PSS and saw it cached but NOT
/// frozen 60 s later, so "warm until the system reclaims it" is an open-ended
/// memory cost. This policy bounds it: once the link is released healthy, the
/// process is retired after [TTL_MS] unless the client uses it again first.
///
/// The retire runs in the MAIN process through the proven P1.5 path
/// (bind → SHUTDOWN → exit after onDestroy → awaitGone), serialised with real
/// requests, never as a self-kill timer inside ":fox" (a timer exit could race
/// a bind the system is already delivering — the P1.4 hazard).
///
/// Every arm returns a new token; [onUse] and a newer arm make older tokens
/// stale, so a late timer never retires a process that is in use or was
/// re-armed.
class FoxWarmIdle(val ttlMs: Long = TTL_MS) {
    enum class Decision { RETIRE, NONE }

    companion object {
        /// Warm window after a healthy release (2 min).
        const val TTL_MS = 120_000L
    }

    private var token = 0L
    private var armed = false

    /// The link was released after a HEALTHY check: start the warm window.
    @Synchronized fun onHealthyRelease(): Long { token++; armed = true; return token }

    /// Any bind / request: the process is in use; pending timers are stale.
    @Synchronized fun onUse() { token++; armed = false }

    /// The process was retired or lost by other means: nothing to retire.
    @Synchronized fun onGone() { token++; armed = false }

    /// The timer for [t] fired. RETIRE at most once per arm.
    @Synchronized fun onExpired(t: Long): Decision =
        if (armed && t == token) { armed = false; Decision.RETIRE } else Decision.NONE

    @Synchronized fun isArmed(): Boolean = armed
}
