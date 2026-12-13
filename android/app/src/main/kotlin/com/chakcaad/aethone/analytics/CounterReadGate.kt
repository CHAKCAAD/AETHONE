package com.chakcaad.aethone.analytics

/// Battery 2.2 — the only door to the engine's global counters (JNI
/// nativeCounter). zeptun_jni.c has no lock between counter() and stop()'s
/// zeptun_destroy, so a read must never overlap the destroy.
///
/// OPEN: reads enter. QUIESCING: no read enters; reads already inside
/// finish. CLOSED: no read inside, none enters; only the thread that
/// quiesced may take the final read ([finalRead]) before it stops the
/// engine. [open] after a new engine exists.
///
/// One monitor, no callbacks into the engine while holding it (the JNI
/// call runs outside the monitor), so it cannot deadlock with the meter
/// thread, the service thread or native callbacks.
class CounterReadGate {
    enum class State { OPEN, QUIESCING, CLOSED }

    private val lock = Object()
    private var state = State.CLOSED
    private var active = 0
    private var owner: Thread? = null
    private var onClosed: Runnable? = null

    fun state(): State = synchronized(lock) { state }
    fun activeReads(): Int = synchronized(lock) { active }

    /// A read through the gate; -1 when not OPEN (nothing reaches [block]).
    /// The permit is released even when [block] throws.
    fun read(block: () -> Long): Long {
        synchronized(lock) {
            if (state != State.OPEN) return -1L
            active++
        }
        try {
            return block()
        } finally {
            var run: Runnable? = null
            synchronized(lock) {
                active--
                if (active == 0) {
                    if (state == State.QUIESCING) { state = State.CLOSED; run = onClosed; onClosed = null }
                    lock.notifyAll()
                }
            }
            run?.run()
        }
    }

    /// Stops new reads and waits up to [timeoutMs] for reads inside to
    /// finish. true = CLOSED (no read inside, none can enter). false =
    /// still QUIESCING: the caller must NOT destroy the engine; it may
    /// call quiesce again or hand the destroy to [whenClosed]. Idempotent.
    fun quiesce(timeoutMs: Long): Boolean = synchronized(lock) {
        if (state == State.CLOSED) { owner = Thread.currentThread(); return true }
        state = State.QUIESCING
        val deadline = System.nanoTime() + timeoutMs * 1_000_000
        while (active > 0) {
            val left = (deadline - System.nanoTime()) / 1_000_000
            if (left <= 0) return false
            try { lock.wait(left) } catch (_: InterruptedException) { Thread.currentThread().interrupt(); return false }
        }
        state = State.CLOSED
        owner = Thread.currentThread()
        true
    }

    /// Runs [action] once the gate is CLOSED: now if it is, else on the
    /// thread whose read leaves last. Used when [quiesce] timed out.
    fun whenClosed(action: Runnable) {
        val now = synchronized(lock) {
            if (state == State.CLOSED) true else { onClosed = action; false }
        }
        if (now) action.run()
    }

    /// The final snapshot read: only while CLOSED and only on the thread
    /// that closed it (that thread then stops the engine; nothing else can
    /// be inside the engine's counters meanwhile). -1 otherwise.
    fun finalRead(block: () -> Long): Long {
        synchronized(lock) {
            if (state != State.CLOSED || owner !== Thread.currentThread()) return -1L
        }
        return block()
    }

    /// A new engine exists (nativeStart returned 0).
    /// false (stays shut) while an old read is still inside: a deferred
    /// stop is pending and the new engine is not read until it is resolved.
    fun open(): Boolean = synchronized(lock) {
        if (active != 0) return false
        state = State.OPEN
        owner = null
        onClosed = null
        true
    }
}
