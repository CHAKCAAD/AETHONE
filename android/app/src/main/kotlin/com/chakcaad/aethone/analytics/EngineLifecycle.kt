package com.chakcaad.aethone.analytics

import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/// Battery 2.3/2.4 — one engine at a time, one owner per engine, one stop
/// per engine, and nothing of the teardown before nativeStop has returned.
///
/// ```
/// STOPPED --reserveStart(token)--> STARTING
/// STARTING --startSucceeded, no stop asked--> RUNNING (gate OPEN)
/// STARTING --startSucceeded, stop asked-----> STOPPING (gate CLOSED, never
///          OPEN: final-read permit only) -> nativeStop -> teardown -> STOPPED
/// STARTING --startFailed(NO_ENGINE)--------> cleanup -> STOPPED
/// STARTING --startFailed(UNKNOWN)----------> nativeStop (idempotent) ->
///          cleanup -> STOPPED   (nativeStop throws -> STOP_FAILED)
/// STARTING --startFailed(FOREIGN_ENGINE)---> cleanup -> STOP_FAILED
/// RUNNING  --stop, quiesced----------------> STOPPING -> STOPPED
/// RUNNING  --stop, a read outlived the wait-> STOP_PENDING -> (stop thread)
///          STOPPING -> STOPPED
/// nativeStop throws anywhere --------------> STOP_FAILED (terminal: gate
///          shut, nothing released, no new engine; recovery = process restart)
/// ```
///
/// Battery 2.4 — a stop that arrives in STARTING is never dropped: it is
/// recorded (AFTER_START) and run by the starting thread itself once the
/// native start has resolved, so nativeStart and nativeStop for one engine
/// never overlap and no engine survives a stop/revoke/destroy that raced its
/// start. Every start owns a [StartToken]; completions for any other token
/// are STALE and change nothing.
///
/// Concurrency: one monitor; state transitions are atomic under it. No JNI
/// call and no caller-supplied callback ever runs while it is held (the gate
/// is only touched through its own non-blocking, callback-free transitions).
///
/// No Android API here: the orchestration is unit-tested with fakes.
class EngineLifecycle(
    private val gate: CounterReadGate,
    private val quiesceMs: Long,
    private val stopThread: () -> ExecutorService = {
        Executors.newSingleThreadExecutor { r -> Thread(r, "aethone-engine-stop").apply { isDaemon = true } }
    },
) {
    enum class State { STOPPED, STARTING, RUNNING, STOP_PENDING, STOPPING, STOP_FAILED }

    /// DONE: stopped and torn down now. PENDING: deferred to the stop thread.
    /// AFTER_START: recorded during STARTING; the starting thread runs it once
    /// the native start resolves. JOINED: another stop already owns it.
    /// FAILED: STOP_FAILED. NOT_RUNNING: no engine and no start in flight.
    enum class StopResult { DONE, PENDING, AFTER_START, JOINED, FAILED, NOT_RUNNING }

    /// How a native start failed. NO_ENGINE: the call returned an error and,
    /// by the bridge's contract, left no engine (zeptun_jni.c start_with
    /// destroys and NULLs context.tun on every error after create; create
    /// itself never publishes a handle on error). UNKNOWN: the call threw, its
    /// effect is not known. FOREIGN_ENGINE: ZEPTUN_ERR_ALREADY_RUNNING, an
    /// engine this lifecycle does not own exists in the process.
    enum class StartFailure { NO_ENGINE, UNKNOWN, FOREIGN_ENGINE }

    /// RUNNING: publish the engine. STOPPED: a stop asked during STARTING was
    /// carried out (or the failed start cleaned up after it). FAILED: the
    /// start failed and was cleaned up, no stop was asked. STOP_FAILED: see
    /// [State.STOP_FAILED]. STALE: the token is not the current start.
    enum class StartOutcome { RUNNING, STOPPED, FAILED, STOP_FAILED, STALE }

    /// The ownership of one start; compared by identity.
    class StartToken internal constructor(val generation: Long) {
        override fun toString() = "StartToken#$generation"
    }

    private class StopRequest(
        val snapshot: () -> Unit,
        val snapshotUnavailable: () -> Unit,
        val nativeStop: () -> Unit,
        val teardown: () -> Unit,
    )

    private val lock = Object()
    private var state = State.STOPPED
    private var generation = 0L
    private var current: StartToken? = null
    private var stopAfterStart: StopRequest? = null
    @Volatile var lastStopError: Throwable? = null
        private set

    fun state(): State = synchronized(lock) { state }

    fun generation(): Long = synchronized(lock) { generation }

    /// No start may even begin (establish a descriptor) while an old engine
    /// is being stopped or failed to stop. A cheap early exit only: the
    /// authoritative check is [reserveStart].
    fun stopBusy(): Boolean = synchronized(lock) {
        state == State.STOP_PENDING || state == State.STOPPING || state == State.STOP_FAILED
    }

    /// true while [token]'s engine is the published, running one.
    fun isRunning(token: StartToken): Boolean = synchronized(lock) {
        state == State.RUNNING && current === token
    }

    /// STOPPED -> STARTING, atomically, with a fresh token. null: another
    /// start or a stop owns the engine slot; the caller must not establish a
    /// descriptor nor call nativeStart. Everything the start creates (TUN fd,
    /// meter session) belongs to the token until [startSucceeded] or
    /// [startFailed] resolves it.
    fun reserveStart(): StartToken? = synchronized(lock) {
        if (state != State.STOPPED) return null
        generation++
        val t = StartToken(generation)
        current = t
        stopAfterStart = null
        state = State.STARTING
        t
    }

    /// Right before the native start call. false: a stop arrived first (or the
    /// token is stale) — do not call nativeStart; resolve with
    /// [startFailed] NO_ENGINE (nothing native exists yet).
    fun enterNative(token: StartToken): Boolean = synchronized(lock) {
        state == State.STARTING && current === token && stopAfterStart == null
    }

    /// The native start returned success for [token]. Without a pending stop:
    /// RUNNING and the counter gate opens (atomically with the transition, so
    /// a stop can never slip between them). With one: the gate goes straight
    /// to CLOSED with this thread's final-read permit (no periodic reader is
    /// ever admitted), and the recorded stop runs here, once: snapshot ->
    /// nativeStop -> teardown.
    fun startSucceeded(token: StartToken): StartOutcome {
        val req: StopRequest
        val permit: Boolean
        synchronized(lock) {
            if (state != State.STARTING || current !== token) return StartOutcome.STALE
            val r = stopAfterStart
            if (r == null) {
                state = State.RUNNING
                gate.open()
                return StartOutcome.RUNNING
            }
            stopAfterStart = null
            state = State.STOPPING
            req = r
            permit = gate.closeForFinalRead()
        }
        if (permit) req.snapshot() else req.snapshotUnavailable()
        return if (finish(req.nativeStop, req.teardown) == StopResult.DONE) StartOutcome.STOPPED
        else StartOutcome.STOP_FAILED
    }

    /// The start of [token] failed (or was abandoned before nativeStart).
    /// [cleanup] releases what the start created (meter session, fd) exactly
    /// once; a stop recorded meanwhile is satisfied by it. UNKNOWN first runs
    /// [nativeStop] (idempotent by bridge design: a no-op when no engine
    /// exists); if that throws the state is STOP_FAILED and nothing is
    /// released. FOREIGN_ENGINE releases only this start's own resources and
    /// ends in STOP_FAILED: an engine nobody owns must block new starts.
    fun startFailed(
        token: StartToken,
        failure: StartFailure,
        cleanup: () -> Unit,
        nativeStop: () -> Unit = {},
    ): StartOutcome {
        val stopAsked: Boolean
        synchronized(lock) {
            if (state != State.STARTING || current !== token) return StartOutcome.STALE
            stopAsked = stopAfterStart != null
            stopAfterStart = null
            // stays STARTING while cleaning: no new start, later stops JOIN
        }
        if (failure == StartFailure.UNKNOWN) {
            try {
                nativeStop()
            } catch (t: Throwable) {
                lastStopError = t
                synchronized(lock) { state = State.STOP_FAILED }
                return StartOutcome.STOP_FAILED
            }
        }
        try {
            cleanup()
        } finally {
            synchronized(lock) {
                if (failure == StartFailure.FOREIGN_ENGINE) {
                    lastStopError = IllegalStateException("native engine already running (not owned)")
                    state = State.STOP_FAILED
                } else {
                    state = State.STOPPED
                    current = null
                }
            }
        }
        return when {
            failure == StartFailure.FOREIGN_ENGINE -> StartOutcome.STOP_FAILED
            stopAsked -> StartOutcome.STOPPED
            else -> StartOutcome.FAILED
        }
    }

    /// Backwards-compatible single-owner helpers (tests): reserve, then
    /// publish the current start.
    fun tryStart(): Boolean = reserveStart() != null

    fun started(): Boolean {
        val t = synchronized(lock) { current } ?: return false
        return startSucceeded(t) == StartOutcome.RUNNING
    }

    /// The one stop of the engine. RUNNING: stopped here (or deferred, see
    /// [StopResult.PENDING]). STARTING: recorded, run by the starting thread
    /// once the native start resolves (AFTER_START). Concurrent or repeated
    /// calls get JOINED and do nothing. [snapshot] runs with the gate
    /// quiesced (final read allowed); [nativeStop] must throw on failure;
    /// [teardown] runs exactly once, only after nativeStop returned, before
    /// the state is STOPPED (so no start sees a half-released engine).
    fun stop(
        snapshot: () -> Unit,
        snapshotUnavailable: () -> Unit,
        nativeStop: () -> Unit,
        teardown: () -> Unit,
    ): StopResult {
        synchronized(lock) {
            when (state) {
                State.RUNNING -> state = State.STOPPING
                State.STARTING -> {
                    if (stopAfterStart != null) return StopResult.JOINED
                    stopAfterStart = StopRequest(snapshot, snapshotUnavailable, nativeStop, teardown)
                    return StopResult.AFTER_START
                }
                State.STOPPED -> return StopResult.NOT_RUNNING
                State.STOP_FAILED -> return StopResult.FAILED
                State.STOP_PENDING, State.STOPPING -> return StopResult.JOINED
            }
        }
        if (gate.quiesce(quiesceMs)) {
            snapshot()
            return finish(nativeStop, teardown)
        }
        synchronized(lock) { state = State.STOP_PENDING }
        snapshotUnavailable()
        val ex = stopThread()
        // The last reader only hands the job over; nativeStop (which joins
        // the engine thread) never runs on a reader thread.
        gate.whenClosed {
            ex.execute {
                synchronized(lock) { state = State.STOPPING }
                finish(nativeStop, teardown)
            }
            ex.shutdown() // the queued job still runs; the thread then exits
        }
        return StopResult.PENDING
    }

    private fun finish(nativeStop: () -> Unit, teardown: () -> Unit): StopResult {
        try {
            nativeStop()
        } catch (t: Throwable) {
            lastStopError = t
            synchronized(lock) { state = State.STOP_FAILED }
            return StopResult.FAILED
        }
        gate.markStopped()
        try {
            teardown()
        } finally {
            synchronized(lock) {
                state = State.STOPPED
                current = null
            }
        }
        return StopResult.DONE
    }
}
