package com.chakcaad.aethone.analytics

/// Battery 2.2/2.3 — the only door to the engine's global counters (JNI
/// nativeCounter). zeptun_jni.c has no lock between counter() and stop()'s
/// zeptun_destroy, so a read must never overlap the destroy.
///
/// STOPPED: no engine (initial). OPEN: reads enter. QUIESCING: no read
/// enters, reads inside finish. CLOSED: none inside, none enters; the
/// engine still exists; only the thread that closed it may do final reads
/// ([finalRead]). [markStopped] (after nativeStop returned) -> STOPPED;
/// only from STOPPED may [open] run, so a gate is never reopened while an
/// old engine is pending, stopping or being read.
///
/// One monitor; the JNI call and callbacks run outside it.
class CounterReadGate {
    enum class State { STOPPED, OPEN, QUIESCING, CLOSED }

    private val lock = Object()
    private var state = State.STOPPED
    private var active = 0
    private var finalActive = false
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
                    if (state == State.QUIESCING) {
                        state = State.CLOSED
                        owner = null // deferred path: no final-read permit
                        run = onClosed; onClosed = null
                    }
                    lock.notifyAll()
                }
            }
            run?.run()
        }
    }

    /// OPEN/QUIESCING: stops new reads, waits up to [timeoutMs]. true = CLOSED
    /// now, and the calling thread holds the final-read permit. false = still
    /// QUIESCING: the engine must not be destroyed yet. Calling it again,
    /// from any thread, never moves the permit.
    fun quiesce(timeoutMs: Long): Boolean = synchronized(lock) {
        if (state == State.CLOSED || state == State.STOPPED) return true
        state = State.QUIESCING
        val deadline = System.nanoTime() + timeoutMs * 1_000_000
        while (active > 0) {
            val left = (deadline - System.nanoTime()) / 1_000_000
            if (left <= 0) return false
            try { lock.wait(left) } catch (_: InterruptedException) { Thread.currentThread().interrupt(); return false }
        }
        if (state != State.QUIESCING) return state == State.CLOSED
        state = State.CLOSED
        owner = Thread.currentThread()
        true
    }

    /// [action] once the gate is CLOSED: now (caller's thread) if it is, else
    /// on the thread whose read leaves last. [action] must only hand work off.
    fun whenClosed(action: Runnable) {
        val now = synchronized(lock) {
            if (state == State.CLOSED) true else { onClosed = action; false }
        }
        if (now) action.run()
    }

    /// A final read: only while CLOSED and only by the permit holder. While it
    /// runs, neither [markStopped] nor [open] can pass. -1 otherwise.
    fun finalRead(block: () -> Long): Long {
        synchronized(lock) {
            if (state != State.CLOSED || owner !== Thread.currentThread() || finalActive) return -1L
            finalActive = true
        }
        try {
            return block()
        } finally {
            synchronized(lock) { finalActive = false; lock.notifyAll() }
        }
    }

    /// nativeStop returned: the engine is gone. Voids the final-read permit.
    fun markStopped(): Boolean = synchronized(lock) {
        if (state != State.CLOSED || finalActive) return false
        state = State.STOPPED
        owner = null
        true
    }

    /// Battery 2.4 — a new engine exists but a stop was asked while it was
    /// starting: STOPPED -> CLOSED with the calling thread's final-read
    /// permit, without ever passing through OPEN (no periodic read is ever
    /// admitted to an engine that is about to be stopped). false (nothing
    /// changes) unless the gate is STOPPED and idle.
    fun closeForFinalRead(): Boolean = synchronized(lock) {
        if (state != State.STOPPED || active != 0 || finalActive) return false
        state = State.CLOSED
        owner = Thread.currentThread()
        onClosed = null
        true
    }

    /// A new engine exists (nativeStart returned 0). Refused unless the old
    /// engine is fully stopped.
    fun open(): Boolean = synchronized(lock) {
        if (state != State.STOPPED || active != 0 || finalActive) return false
        state = State.OPEN
        onClosed = null
        true
    }
}
