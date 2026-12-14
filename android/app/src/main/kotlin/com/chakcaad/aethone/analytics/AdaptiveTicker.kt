package com.chakcaad.aethone.analytics

import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/// Battery phase 2 — the TrafficMeter's cadence policy, free of Android
/// types so it runs under plain JUnit with a virtual-time scheduler.
///
/// Policy:
///  * 1 s ([fastMs]) while the screen is on or the tunnel moves bytes;
///  * after [idleAfter] consecutive quiet ticks with the screen off,
///    [slowMs] (15 s);
///  * Screen ON ([onScreen]) or the first metered byte ([wakeFast]) leaves
///    slow mode AT ONCE: the pending slow tick is cancelled, one tick runs
///    immediately and the 1 s cadence resumes — no polling of the screen
///    state, the receiver's event drives it;
///  * [stopOnSchedulerThread] ends the ticker for good.
///
/// Threading: every state change except the two volatile flags runs on
/// the scheduler's single thread. [generation] retires any task armed by
/// an earlier loop, so a wake never leaves two loops running.
class AdaptiveTicker(
    private val scheduler: TickScheduler,
    private val onTick: () -> Boolean,
    private val onWake: () -> Unit = {},
    val fastMs: Long = 1_000L,
    val slowMs: Long = 15_000L,
    val idleAfter: Int = 10,
) {
    @Volatile var slow = false
        private set
    @Volatile var stopped = false
        private set
    @Volatile private var screenOn = true
    @Volatile private var screenKnown = false
    private val wakeQueued = AtomicBoolean(false)

    var generation = 0
        private set
    var quietTicks = 0
        private set
    private var pending: Cancellable? = null
    /// Delay of the armed tick, -1 when none is armed (test visibility).
    var pendingDelayMs = -1L
        private set

    /// Arms the first 1 s tick. [screenOnNow] is the state read AFTER the
    /// screen receiver was registered; an event that already arrived wins.
    fun start(screenOnNow: Boolean): Boolean {
        if (!screenKnown) screenOn = screenOnNow
        return scheduler.execute {
            if (stopped) return@execute
            slow = false
            quietTicks = 0
            arm(++generation, fastMs)
        }
    }

    /// From the ACTION_SCREEN_ON / ACTION_SCREEN_OFF receiver (main
    /// thread): records the state; ON leaves slow mode at once.
    fun onScreen(on: Boolean) {
        screenKnown = true
        screenOn = on
        if (on) wakeFast()
    }

    /// Any thread. Cheap no-op unless the ticker idles; concurrent callers
    /// queue ONE wake.
    fun wakeFast() {
        if (!slow || stopped) return
        if (!wakeQueued.compareAndSet(false, true)) return
        val queued = scheduler.execute {
            wakeQueued.set(false)
            if (stopped || !slow) return@execute
            slow = false
            quietTicks = 0
            cancelPending()
            onWake()
            run(++generation)
        }
        if (!queued) wakeQueued.set(false)
    }

    /// Must run on the scheduler thread (TrafficMeter.end's final task).
    /// Idempotent.
    fun stopOnSchedulerThread() {
        stopped = true
        generation++
        cancelPending()
    }

    private fun cancelPending() {
        pending?.cancel()
        pending = null
        pendingDelayMs = -1L
    }

    private fun arm(gen: Int, delayMs: Long) {
        if (gen != generation || stopped) return
        val task = scheduler.schedule(delayMs) { run(gen) }
        pending = task
        pendingDelayMs = if (task == null) -1L else delayMs
    }

    private fun run(gen: Int) {
        if (gen != generation || stopped) return
        pending = null
        pendingDelayMs = -1L
        val traffic = try { onTick() } catch (_: Throwable) { false }
        if (traffic || screenOn) {
            quietTicks = 0
            slow = false
        } else if (++quietTicks >= idleAfter) {
            slow = true
        }
        arm(gen, if (slow) slowMs else fastMs)
    }
}

fun interface Cancellable { fun cancel() }

/// The two operations the ticker needs; null / false once refused.
interface TickScheduler {
    fun schedule(delayMs: Long, task: () -> Unit): Cancellable?
    fun execute(task: () -> Unit): Boolean
}

/// Production adapter over the meter's single-thread executor (created
/// with removeOnCancelPolicy, so a cancelled 15 s tick leaves the queue).
class ExecutorTickScheduler(private val ex: ScheduledExecutorService) : TickScheduler {
    override fun schedule(delayMs: Long, task: () -> Unit): Cancellable? = try {
        val f = ex.schedule({ task() }, delayMs, TimeUnit.MILLISECONDS)
        Cancellable { f.cancel(false) }
    } catch (_: RejectedExecutionException) {
        null
    }

    override fun execute(task: () -> Unit): Boolean = try {
        ex.execute { task() }
        true
    } catch (_: RejectedExecutionException) {
        false
    }
}
