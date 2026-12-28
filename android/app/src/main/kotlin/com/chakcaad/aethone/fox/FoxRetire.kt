package com.chakcaad.aethone.fox

/// P1.5: when the ":fox" process may end itself (pure JVM, unit-tested;
/// driven by [FoxCoreService]).
///
/// Before P1.5 MSG_SHUTDOWN replied and then, on a 200 ms timer, called
/// stopSelf() + Process.killProcess() — while the client's unbindService()
/// and the system's onUnbind/onDestroy for that ServiceRecord could still be
/// in flight. The process could therefore die with the system's record of
/// the service only half torn down (device P1.4: every later bindService()
/// returned false and no new ":fox" process was ever started). Whether that
/// race is what the ROM reacted to is NOT proven on a device yet; P1.5 removes
/// it regardless, so the process ends only after the system has finished the
/// service's lifecycle:
///
///  * SHUTDOWN marks the process RETIRING and arms one bounded fallback;
///  * onDestroy (the system's last callback for the instance; ActivityThread
///    reports it done to the system right after it returns) of a RETIRING
///    process exits on the next main-looper turn, i.e. after that report;
///  * the fallback exits only if onDestroy never came (a second client still
///    bound, or the client vanished) — once, never a loop;
///  * an onDestroy WITHOUT a prior SHUTDOWN (the last client simply unbound,
///    e.g. after a successful health check) keeps the process: the next bind
///    reuses it, and the system may reclaim it like any cached process.
class FoxRetire {
    enum class State { SERVING, RETIRING, EXITING }
    enum class Action { NONE, ARM_FALLBACK, EXIT_NOW }

    companion object {
        /// Upper bound between SHUTDOWN and the exit if onDestroy never arrives.
        const val FALLBACK_MS = 3_000L
    }

    var state: State = State.SERVING
        private set

    @Synchronized fun onShutdownRequested(): Action =
        if (state == State.SERVING) { state = State.RETIRING; Action.ARM_FALLBACK } else Action.NONE

    @Synchronized fun onDestroyed(): Action = exitIfRetiring()

    @Synchronized fun onFallback(): Action = exitIfRetiring()

    private fun exitIfRetiring(): Action =
        if (state == State.RETIRING) { state = State.EXITING; Action.EXIT_NOW } else Action.NONE
}
