package com.chakcaad.aethone.net

/**
 * Core Lifecycle Phase 1 — session ownership of a `stopVpn` request, as pure
 * logic (JVM-tested; [com.chakcaad.aethone.AethoneVpnService.requestStop]
 * applies it).
 *
 * Before this gate a stop carried no session at all: `requestStop` bumped the
 * stop generation to the LATEST noted start and stopped whatever service
 * instance was live. A cleanup of session N whose `stopVpn` reached native
 * after Dart had already noted the start of session N+1 therefore
 *  * stopped session N+1's live service, or
 *  * pushed the stop generation past N+1, so session N+1's start delivery
 *    refused itself as a "stale start".
 * Dart's ordering (`_terminalTeardown`, walk generations) made this unlikely,
 * but nothing at the native boundary enforced it.
 *
 * Rules (the wire key is `session`, sent by Dart's `stopVpn`):
 *  * no session / session <= 0 (older Dart half, or a stop before this
 *    isolate ever started a tunnel): the legacy behavior — applies, and the
 *    stop generation covers the latest noted start;
 *  * session >= the latest noted start: applies; the stop generation covers
 *    the stop's own session too (a start Dart stamped but whose delivery is
 *    still in flight refuses itself — the lost-cancel window);
 *  * session < the latest noted start: STALE — the live (newer) session is
 *    never touched. The stop generation still advances to the stale stop's
 *    own session, so a straggler start of that OLD session can never
 *    establish a tunnel nobody owns.
 * The stop generation never moves backwards.
 */
object StopGate {
    data class Decision(
        /** True: stop the live instance (or hold, per ProtectionPolicy). */
        val apply: Boolean,
        /** The new stop generation (monotonic). */
        val stopGeneration: Int,
        /** True: the stop targeted an older session than the live one. */
        val stale: Boolean,
    )

    fun decide(stopSession: Int?, liveSession: Int, stopGeneration: Int): Decision {
        if (stopSession == null || stopSession <= 0) {
            return Decision(true, maxOf(stopGeneration, liveSession), stale = false)
        }
        if (stopSession < liveSession) {
            return Decision(false, maxOf(stopGeneration, stopSession), stale = true)
        }
        return Decision(true, maxOf(stopGeneration, liveSession, stopSession), stale = false)
    }
}

/**
 * Core Lifecycle Phase 1 — runs a teardown's independent release steps so
 * that ONE failing step can never skip the others (before, an exception in
 * e.g. the Family Shield or shield-list release skipped the TUN descriptor
 * close that followed it: an orphaned descriptor). Every step runs once, in
 * order; failures are collected and reported, never rethrown.
 */
class CleanupRunner(private val log: (String) -> Unit = {}) {
    private val failed = ArrayList<String>()

    /** Runs [block] as the step [name]; a throw is recorded, not propagated. */
    fun step(name: String, block: () -> Unit) {
        try {
            block()
        } catch (t: Throwable) {
            failed += name
            log("cleanup step '$name' failed: ${t.javaClass.simpleName}: ${t.message}")
        }
    }

    /** The names of the steps that threw, in order. */
    val failures: List<String> get() = failed.toList()

    /** "ok" or "partial(step1,step2)" — the structured cleanup result. */
    val result: String get() = if (failed.isEmpty()) "ok" else "partial(${failed.joinToString(",")})"
}
