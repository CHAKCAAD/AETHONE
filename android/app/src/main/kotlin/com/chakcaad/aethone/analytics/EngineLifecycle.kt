package com.chakcaad.aethone.analytics

import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/// Battery 2.3 — one engine at a time, one stop per engine, and nothing of
/// the teardown before nativeStop has really returned.
///
/// STOPPED -> STARTING (tryStart) -> RUNNING (started) -> STOPPING (stop,
/// gate quiesced) -> STOPPED; or RUNNING -> STOP_PENDING (a counter read
/// outlived the quiesce wait) -> STOPPING (on a dedicated stop thread once
/// the last read left) -> STOPPED. nativeStop throwing -> STOP_FAILED:
/// the gate stays shut, nothing is released, no new engine may start
/// (recovery = process restart; the engine's real state is unknown).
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
    enum class StopResult { DONE, PENDING, JOINED, FAILED, NOT_RUNNING }

    private val lock = Object()
    private var state = State.STOPPED
    @Volatile var lastStopError: Throwable? = null
        private set

    fun state(): State = synchronized(lock) { state }

    /// No start may even begin (establish a descriptor) while an old engine
    /// is being stopped or failed to stop.
    fun stopBusy(): Boolean = synchronized(lock) {
        state == State.STOP_PENDING || state == State.STOPPING || state == State.STOP_FAILED
    }

    /// STOPPED -> STARTING. false: the caller must not call nativeStart.
    fun tryStart(): Boolean = synchronized(lock) {
        if (state != State.STOPPED) return false
        state = State.STARTING
        true
    }

    /// nativeStart returned 0: RUNNING, and the counter gate opens.
    fun started(): Boolean {
        synchronized(lock) {
            if (state != State.STARTING) return false
            state = State.RUNNING
        }
        return gate.open()
    }

    fun startFailed() = synchronized(lock) { if (state == State.STARTING) state = State.STOPPED }

    /// The one stop of the RUNNING engine. Concurrent or repeated calls get
    /// JOINED and do nothing. [snapshot] runs with the gate quiesced (final
    /// read allowed, caller's thread); [nativeStop] must throw on failure;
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
                State.STOPPED, State.STARTING -> return StopResult.NOT_RUNNING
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
            synchronized(lock) { state = State.STOPPED }
        }
        return StopResult.DONE
    }
}
