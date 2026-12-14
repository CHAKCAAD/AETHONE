package com.chakcaad.aethone.analytics

import android.app.Application
import android.content.Intent
import android.os.Looper
import android.os.PowerManager
import org.robolectric.RuntimeEnvironment
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.atomic.AtomicLong

/// Battery phase 2 — the REAL TrafficMeter (its executor, AdaptiveTicker,
/// SCREEN_ON/OFF receiver and SQLite TrafficStore) under Robolectric.
/// Cadence shortened through the test seam (fast 20 ms, slow 600 ms after
/// 3 quiet ticks); waits are bounded condition checks, never fixed sleeps
/// for correctness.
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class TrafficMeterTest {

    private lateinit var app: Application
    private val rx = AtomicLong(0)
    private val tx = AtomicLong(0)
    @Volatile private var engineAlive = true
    @Volatile private var readerThrows = false
    private val reader: (Int) -> Long = { i ->
        if (readerThrows) throw IllegalStateException("reader")
        if (!engineAlive) -1L else when (i) {
            TrafficMeter.STATS_UPSTREAM_RX -> rx.get()
            TrafficMeter.STATS_UPSTREAM_TX -> tx.get()
            else -> 0L
        }
    }
    private val src = byteArrayOf(10, 0, 0, 2)
    private val dst = byteArrayOf(10, 9, 9, 9)

    @Before fun setUp() {
        app = RuntimeEnvironment.getApplication()
        TrafficMeter.cadenceForTest = Triple(20L, 600L, 3)
        screen(true)
        engineAlive = true; readerThrows = false; rx.set(0); tx.set(0)
    }

    @After fun tearDown() {
        TrafficMeter.end()
        awaitMeterThreadGone()
        TrafficMeter.cadenceForTest = null
    }

    // ---------------------------------------------------------- helpers --

    private fun screen(on: Boolean) {
        shadowOf(app.getSystemService(PowerManager::class.java)).setIsInteractive(on)
    }

    private fun broadcast(action: String) {
        app.sendBroadcast(Intent(action))
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun screenReceivers(): Int = shadowOf(app).registeredReceivers.count {
        it.intentFilter.hasAction(Intent.ACTION_SCREEN_ON) && it.intentFilter.hasAction(Intent.ACTION_SCREEN_OFF)
    }

    private fun await(what: String, timeoutMs: Long = 5_000, cond: () -> Boolean) {
        val end = System.currentTimeMillis() + timeoutMs
        while (!cond()) {
            if (System.currentTimeMillis() > end) throw AssertionError("timed out: $what")
            Thread.sleep(5)
        }
    }

    private fun meterThreads(): Int = Thread.getAllStackTraces().keys.count { it.name == "aethone-meter" && it.isAlive }

    private fun awaitMeterThreadGone() = await("aethone-meter thread exits") { meterThreads() == 0 }

    private fun begin() {
        TrafficMeter.begin(app, "test", listOf("r0"), reader)
        await("first tick armed") { (TrafficMeter.tickerForTest?.pendingDelayMs ?: -1L) > 0 }
    }

    private fun goSlow(): AdaptiveTicker {
        val t = TrafficMeter.tickerForTest!!
        broadcast(Intent.ACTION_SCREEN_OFF)
        await("slow mode") { t.slow }
        return t
    }

    private fun tcp(up: Long, down: Long, port: Int = 40000) {
        TrafficMeter.onFlowOpen(6, src, port, dst, 443, null, 1000)
        TrafficMeter.onMeter(6, src, port, dst, 443, 0, up, down, false)
    }

    private fun endAndDrain() {
        TrafficMeter.end()
        awaitMeterThreadGone()
    }

    private fun newestSession() = TrafficStore.get(app).sessions(5).getJSONObject(0)

    // ---------------------------------------------------- A. session start --

    @Test fun a1_a4_beginRegistersOneReceiverAndTicksFast() {
        begin()
        assertEquals(1, screenReceivers())
        val t = TrafficMeter.tickerForTest!!
        assertFalse(t.slow)
        assertEquals(20L, t.pendingDelayMs)
        assertEquals(1, meterThreads())
    }

    @Test fun a5_secondBeginReplacesNotDuplicates() {
        begin()
        val first = TrafficMeter.tickerForTest!!
        val firstRx = TrafficMeter.screenReceiverForTest
        begin()
        assertEquals(1, screenReceivers())
        assertTrue(first.stopped)
        assertTrue(firstRx !== TrafficMeter.screenReceiverForTest)
        await("one meter thread") { meterThreads() == 1 }
    }

    // ----------------------------------------------------- B. screen events --

    @Test fun b6_b11_screenOffSlowThenScreenOnFastAtOnce() {
        begin()
        val t = goSlow()
        assertEquals(600L, t.pendingDelayMs)
        val gen = t.generation
        val start = System.currentTimeMillis()
        broadcast(Intent.ACTION_SCREEN_ON)
        await("fast again", 400) { !t.slow }          // well before the 600 ms slow tick
        assertTrue(System.currentTimeMillis() - start < 400)
        assertEquals(gen + 1, t.generation)           // the slow loop was retired, one new loop
        await("1 s-class re-arm") { t.pendingDelayMs == 20L }
        assertEquals(1, meterThreads())
        assertEquals(1, screenReceivers())
    }

    @Test fun beginWithScreenOffHonoursIt() {
        screen(false)
        begin()
        await("slow without any event") { TrafficMeter.tickerForTest!!.slow }
    }

    @Test fun tcpByteWakesFromSlow() {
        begin()
        val t = goSlow()
        tcp(100, 900)
        await("fast after TCP byte", 400) { !t.slow }
    }

    // --------------------------------------------------- C. lifecycle/race --

    @Test fun c12_c14_endInFastReleasesEverything() {
        begin()
        val t = TrafficMeter.tickerForTest!!
        endAndDrain()
        assertTrue(t.stopped)
        assertEquals(0, screenReceivers())
        assertNull(TrafficMeter.tickerForTest)
        assertNull(TrafficMeter.screenReceiverForTest)
    }

    @Test fun c13_c20_endInSlowReleasesEverything() {
        begin()
        val t = goSlow()
        endAndDrain()
        assertTrue(t.stopped)
        assertEquals(-1L, t.pendingDelayMs)
        assertEquals(0, screenReceivers())
        assertEquals(0, meterThreads())
    }

    @Test fun c15_endIsIdempotent() {
        begin()
        TrafficMeter.end(); TrafficMeter.end()
        awaitMeterThreadGone()
        TrafficMeter.end()
        assertEquals(0, screenReceivers())
    }

    @Test fun c16_screenOnRacingEnd() {
        begin()
        val t = goSlow()
        val r = TrafficMeter.screenReceiverForTest!!
        r.onReceive(app, Intent(Intent.ACTION_SCREEN_ON)) // queued wake
        TrafficMeter.end()                                 // end right behind it
        awaitMeterThreadGone()
        assertTrue(t.stopped)
        assertEquals(0, screenReceivers())
    }

    @Test fun c17_screenOffRacingBegin() {
        screen(true) // stale read at begin
        TrafficMeter.begin(app, "test", listOf("r0"), reader)
        TrafficMeter.screenReceiverForTest!!.onReceive(app, Intent(Intent.ACTION_SCREEN_OFF))
        await("event wins over the begin-time read") { TrafficMeter.tickerForTest!!.slow }
    }

    @Test fun c18_c19_newSessionIgnoresOldCallbacks() {
        begin()
        val oldTicker = goSlow()
        val oldRx = TrafficMeter.screenReceiverForTest!!
        endAndDrain()
        begin()
        val fresh = TrafficMeter.tickerForTest!!
        val gen = fresh.generation
        oldRx.onReceive(app, Intent(Intent.ACTION_SCREEN_ON))
        oldTicker.wakeFast()
        Thread.sleep(100)
        assertTrue(oldTicker.stopped)
        assertEquals(gen, fresh.generation)
        assertEquals(1, screenReceivers())
        assertEquals(1, meterThreads())
    }

    // ------------------------------------------------ D. store and flush --

    @Test fun d21_d24_tcpBytesSurviveFinalFlush() {
        begin()
        tcp(1_000, 5_000)
        tcp(250, 750, port = 40001)
        Thread.sleep(100)
        endAndDrain()
        val s = newestSession()
        assertEquals(1_250L, s.getLong("up"))
        assertEquals(5_750L, s.getLong("down"))
        assertFalse(s.isNull("ended"))
    }

    @Test fun d25_unmeasuredIsCountersMinusMeteredOnce() {
        begin()
        Thread.sleep(60) // baseline sample at 0
        tcp(1_000, 5_000)
        tx.set(3_000); rx.set(9_000)
        Thread.sleep(100)
        endAndDrain()
        val s = newestSession()
        assertEquals(1_000L, s.getLong("up"))
        assertEquals(5_000L, s.getLong("down"))
        assertEquals((3_000L - 1_000L) + (9_000L - 5_000L), s.getLong("unmeasured"))
    }

    @Test fun d26_oldSessionUntouchedByNewOne() {
        begin()
        tcp(100, 200)
        Thread.sleep(60)
        endAndDrain()
        val oldId = newestSession().getLong("id")
        begin()
        tcp(7_000, 8_000)
        Thread.sleep(60)
        endAndDrain()
        val rows = TrafficStore.get(app).sessions(5)
        val newRow = rows.getJSONObject(0)
        val oldRow = rows.getJSONObject(1)
        assertEquals(oldId, oldRow.getLong("id"))
        assertEquals(100L, oldRow.getLong("up")); assertEquals(200L, oldRow.getLong("down"))
        assertEquals(7_000L, newRow.getLong("up")); assertEquals(8_000L, newRow.getLong("down"))
    }

    // -------------------------------------- E. UDP via global counters only --

    @Test fun e27_e30_counterOnlyTrafficIsUnmeasuredAndSeenAtNextSlowTick() {
        begin()
        val t = goSlow()
        tx.set(400); rx.set(1_600)          // UDP-like: no onMeter at all
        Thread.sleep(100)
        assertTrue("no instant wake without a per-flow report", t.slow)
        await("seen at the next slow tick", 1_500) { !t.slow }
        endAndDrain()
        val s = newestSession()
        assertEquals(0L, s.getLong("up"))
        assertEquals(0L, s.getLong("down"))
        assertEquals(2_000L, s.getLong("unmeasured"))
        assertNotNull(s)
    }

    // ------------------ Battery 2.1: final counter snapshot (stop path) --

    /// Mirrors AethoneVpnService.stopTunnel: snapshot, nativeStop (engine
    /// gone: reader -1), end().
    private fun stopLikeService() {
        TrafficMeter.snapshotCounters()
        engineAlive = false
        endAndDrain()
    }

    @Test fun s1_udpInSlowModeStoppedBeforeNextTickIsBooked() {
        begin()
        val t = goSlow()
        tx.set(700); rx.set(4_300)              // UDP/DNS: counters only
        assertTrue(t.slow)                       // next slow tick is 600 ms away
        stopLikeService()
        val s = newestSession()
        assertEquals(true, TrafficMeter.lastFinalSnapshotOk)
        assertEquals(0L, s.getLong("up")); assertEquals(0L, s.getLong("down"))
        assertEquals(5_000L, s.getLong("unmeasured"))
        assertFalse(s.isNull("ended"))
    }

    @Test fun s2_tcpPerFlowAndUdpAggregateSplitOnce() {
        begin()
        goSlow()
        tcp(1_000, 5_000)                        // TCP, reported per flow
        tx.set(1_000 + 300); rx.set(5_000 + 2_200) // + UDP only in counters
        stopLikeService()
        val s = newestSession()
        assertEquals(1_000L, s.getLong("up")); assertEquals(5_000L, s.getLong("down"))
        assertEquals(2_500L, s.getLong("unmeasured"))
        assertEquals(1_300L + 7_200L, s.getLong("up") + s.getLong("down") + s.getLong("unmeasured"))
    }

    @Test fun s3_repeatedSnapshotAndEndBookOnce() {
        begin()
        goSlow()
        tx.set(100); rx.set(900)
        TrafficMeter.snapshotCounters(); TrafficMeter.snapshotCounters()
        engineAlive = false
        TrafficMeter.end(); TrafficMeter.end()
        awaitMeterThreadGone()
        TrafficMeter.snapshotCounters(); TrafficMeter.end()
        assertEquals(1_000L, newestSession().getLong("unmeasured"))
    }

    @Test fun s4_lastTcpReportDuringStopIsCountedOnce() {
        begin()
        goSlow()
        tx.set(400); rx.set(1_600)               // bytes already in the counters
        TrafficMeter.snapshotCounters()
        tcp(400, 1_600)                          // nativeStop's shutdown delivers the flow's last report
        engineAlive = false
        endAndDrain()
        val s = newestSession()
        assertEquals(400L, s.getLong("up")); assertEquals(1_600L, s.getLong("down"))
        assertEquals(0L, s.getLong("unmeasured"))
    }

    @Test fun s5_sessionsOnOneLiveEngineStayIndependent() {
        begin()
        tx.set(500); rx.set(1_500)
        // protocol switch on the live engine (2.2: one live read = final + base)
        assertTrue(TrafficMeter.begin(app, "test", listOf("r0"), reader, liveEngine = true))
        tx.set(500 + 30); rx.set(1_500 + 70)
        stopLikeService()
        val rows = TrafficStore.get(app).sessions(5)
        assertEquals(100L, rows.getJSONObject(0).getLong("unmeasured"))
        assertEquals(2_000L, rows.getJSONObject(1).getLong("unmeasured"))
    }

    @Test fun s6_readerFailureInventsNothing() {
        begin()
        goSlow()                                 // periodic samples at 0
        readerThrows = true
        tx.set(50); rx.set(50)                   // never readable
        assertFalse(TrafficMeter.snapshotCounters())
        assertEquals(false, TrafficMeter.lastFinalSnapshotOk)
        endAndDrain()                            // no crash
        val s = newestSession()
        assertEquals(0L, s.getLong("unmeasured")) // last valid sample only; nothing estimated
        assertFalse(s.isNull("ended"))
    }

    // ------------------ Battery 2.2: session baselines -------------------

    private fun switchLive(): Boolean =
        TrafficMeter.begin(app, "test", listOf("r0"), reader, liveEngine = true)

    @Test fun g1_freshEngineBaseZero() {
        begin()                                  // before nativeStart: base 0
        tx.set(10); rx.set(90)
        stopLikeService()
        assertEquals(100L, newestSession().getLong("unmeasured"))
    }

    @Test fun g2_liveSwitchUsesLiveBase() {
        begin()
        tcp(100, 200); tx.set(100 + 5); rx.set(200 + 15)
        assertTrue(switchLive())
        tx.set(105 + 7); rx.set(215 + 3)
        stopLikeService()
        val rows = TrafficStore.get(app).sessions(5)
        val s2 = rows.getJSONObject(0); val s1 = rows.getJSONObject(1)
        assertEquals(10L, s2.getLong("unmeasured"))
        assertEquals(0L, s2.getLong("up") + s2.getLong("down"))
        assertEquals(300L, s1.getLong("up") + s1.getLong("down"))
        assertEquals(20L, s1.getLong("unmeasured"))
    }

    @Test fun g3_liveSwitchRefusedOnMinusOne() {
        begin()
        tx.set(40); rx.set(60)
        engineAlive = false                      // reader answers -1
        assertFalse(switchLive())
        assertTrue(TrafficMeter.lastBeginRefused)
        assertTrue(TrafficMeter.running)          // session 1 continues
        engineAlive = true
        stopLikeService()
        val rows = TrafficStore.get(app).sessions(5)
        assertEquals(100L, rows.getJSONObject(0).getLong("unmeasured")) // all in session 1
    }

    @Test fun g4_liveSwitchRefusedOnException() {
        begin()
        readerThrows = true
        assertFalse(switchLive())                // no crash
        assertTrue(TrafficMeter.lastBeginRefused)
        assertTrue(TrafficMeter.running)
        readerThrows = false
        stopLikeService()
        assertFalse(newestSession().isNull("ended"))
    }

    @Test fun g5_counterBelowBaseIsDroppedNotNegative() {
        begin()
        tx.set(500); rx.set(500)
        assertTrue(switchLive())                 // base 500/500
        val before = TrafficMeter.regressions
        tx.set(100); rx.set(100)                 // below base: no wrap/reset assumed
        stopLikeService()
        assertTrue(TrafficMeter.regressions > before)
        assertEquals(0L, newestSession().getLong("unmeasured"))
    }

    @Test fun g6_repeatedLiveSwitchesStayIndependent() {
        begin()
        var r = 0L
        for (k in 1..4) {
            r += 10L * k; rx.set(r)
            assertTrue(switchLive())
        }
        r += 50; rx.set(r)
        stopLikeService()
        val rows = TrafficStore.get(app).sessions(10)
        val got = (0 until 5).map { rows.getJSONObject(it).getLong("unmeasured") }
        assertEquals(listOf(50L, 40L, 30L, 20L, 10L), got)
        assertEquals(r, got.sum())
    }

    // ------------------ Battery 2.2: stop lifecycle with a fake engine ---

    @Test fun h1_stopLifecycleOrderAndTotals() {
        val gate = CounterReadGate()
        val events = java.util.Collections.synchronizedList(mutableListOf<String>())
        val destroyed = java.util.concurrent.atomic.AtomicBoolean(false)
        val inside = java.util.concurrent.atomic.AtomicInteger(0)
        val afterQuiesce = java.util.concurrent.atomic.AtomicInteger(0)
        val quiesced = java.util.concurrent.atomic.AtomicBoolean(false)
        val native: (Int) -> Long = { i ->
            inside.incrementAndGet()
            try {
                check(!destroyed.get()) { "read after destroy" }
                if (quiesced.get() && Thread.currentThread().name == "aethone-meter") afterQuiesce.incrementAndGet()
                Thread.sleep(2)
                reader(i)
            } finally { inside.decrementAndGet() }
        }
        TrafficMeter.begin(app, "test", listOf("r0"), { i -> gate.read { native(i) } })
        events += "begin"
        gate.open(); events += "engine-start"
        tcp(300, 700)                            // wakes fast: periodic reads
        tx.set(300 + 50 + 40); rx.set(700 + 60)   // + 50 TCP not yet reported, + UDP/DNS only
        Thread.sleep(150)
        assertTrue(gate.quiesce(2_000)); quiesced.set(true); events += "quiesce"
        assertEquals(0, inside.get())
        assertTrue(TrafficMeter.snapshotCounters { i -> gate.finalRead { native(i) } }); events += "snapshot"
        Thread.sleep(100)                        // meter ticks keep trying: gate shut
        destroyed.set(true); events += "native-stop"
        tcp(50, 0, port = 40001); events += "last-tcp" // nativeStop's shutdown report
        endAndDrain(); events += "end"
        assertEquals(listOf("begin", "engine-start", "quiesce", "snapshot", "native-stop", "last-tcp", "end"), events)
        assertEquals(0, afterQuiesce.get())
        val s = newestSession()
        assertEquals(350L, s.getLong("up")); assertEquals(700L, s.getLong("down"))
        assertEquals(100L, s.getLong("unmeasured"))
        assertFalse(s.isNull("ended"))
        assertEquals(1, TrafficStore.get(app).sessions(5).let { r -> (0 until r.length()).count { r.getJSONObject(it).getLong("unmeasured") == 100L } })
    }

    // ------------------ Battery 2.3: deferred stop keeps everything alive --

    @Test fun h2_timeoutDefersWholeTeardownUntilNativeStop() {
        val gate = CounterReadGate()
        val lc = EngineLifecycle(gate, 100)
        val events = java.util.Collections.synchronizedList(mutableListOf<String>())
        val fdOpen = java.util.concurrent.atomic.AtomicBoolean(true)
        TrafficMeter.begin(app, "test", listOf("r0"), { i -> gate.read { reader(i) } })
        assertTrue(lc.tryStart()); assertTrue(lc.started()); events += "engine-start"
        tcp(300, 700)
        tx.set(300 + 50 + 40); rx.set(700 + 60)   // + 50 TCP not yet reported, + UDP/DNS
        Thread.sleep(150)                          // fast ticks sample the counters
        val entered = java.util.concurrent.CountDownLatch(1); val rel = java.util.concurrent.CountDownLatch(1)
        val held = Thread { gate.read { entered.countDown(); rel.await(); 0L } }.apply { start() }
        assertTrue(entered.await(2, java.util.concurrent.TimeUnit.SECONDS))
        val done = java.util.concurrent.CountDownLatch(1)
        val r = lc.stop(
            snapshot = { events += "snapshot" },
            snapshotUnavailable = { TrafficMeter.markSnapshotUnavailable(); events += "stop-pending" },
            nativeStop = { events += "native-stop"; tcp(50, 0, port = 40001); events += "last-tcp" },
            teardown = { endAndDrain(); events += "meter-end"; fdOpen.set(false); events += "fd-close"; done.countDown() },
        )
        assertEquals(EngineLifecycle.StopResult.PENDING, r)
        assertTrue(TrafficMeter.running)           // meter still on
        assertTrue(fdOpen.get())                   // TUN fd still open
        assertFalse(lc.tryStart())                 // no second engine
        events += "release"
        rel.countDown(); held.join()
        assertTrue(done.await(5, java.util.concurrent.TimeUnit.SECONDS))
        val until = System.currentTimeMillis() + 2_000
        while (lc.state() != EngineLifecycle.State.STOPPED && System.currentTimeMillis() < until) Thread.sleep(5)
        assertEquals(EngineLifecycle.State.STOPPED, lc.state())
        assertEquals(listOf("engine-start", "stop-pending", "release", "native-stop", "last-tcp", "meter-end", "fd-close"), events)
        assertEquals(false, TrafficMeter.lastFinalSnapshotOk)
        val s = newestSession()
        assertEquals(350L, s.getLong("up")); assertEquals(700L, s.getLong("down"))
        assertEquals(100L, s.getLong("unmeasured"))
        assertFalse(s.isNull("ended"))
    }

    // ------------- Battery 2.4: stop during STARTING with the real meter --

    @Test fun h3_stopDuringStartingRunsAfterNativeStartAndBooksOnce() {
        val gate = CounterReadGate()
        val lc = EngineLifecycle(gate, 100)
        val events = java.util.Collections.synchronizedList(mutableListOf<String>())
        val fdOpen = java.util.concurrent.atomic.AtomicBoolean(false)
        val engineReads = java.util.concurrent.atomic.AtomicInteger(0)
        val tok = lc.reserveStart()!!; events += "start-reserved"
        fdOpen.set(true)
        TrafficMeter.begin(app, "test", listOf("r0"), { i -> gate.read { engineReads.incrementAndGet(); reader(i) } })
        assertTrue(lc.enterNative(tok))
        val entered = java.util.concurrent.CountDownLatch(1); val rel = java.util.concurrent.CountDownLatch(1)
        val out = java.util.concurrent.atomic.AtomicReference<EngineLifecycle.StartOutcome>()
        val starter = Thread {
            events += "native-start-enter"; entered.countDown()
            check(rel.await(5, java.util.concurrent.TimeUnit.SECONDS))
            tcp(300, 700)                                  // the engine already carries flows
            tx.set(300 + 50 + 40); rx.set(700 + 60)        // + 50 TCP not yet reported, + UDP/DNS
            events += "native-start-success"
            out.set(lc.startSucceeded(tok))
        }.apply { start() }
        assertTrue(entered.await(2, java.util.concurrent.TimeUnit.SECONDS))
        events += "stop-requested"
        val r = lc.stop(
            snapshot = { assertTrue(TrafficMeter.snapshotCounters { i -> gate.finalRead { reader(i) } }) },
            snapshotUnavailable = { TrafficMeter.markSnapshotUnavailable(); events += "snapshot-unavailable" },
            nativeStop = {
                events += "native-stop-enter"; events += "native-stop-return"
                tcp(50, 0, port = 40001); events += "last-tcp-callback"
            },
            teardown = { endAndDrain(); events += "meter-end"; fdOpen.set(false); events += "fd-close" },
        )
        assertEquals(EngineLifecycle.StopResult.AFTER_START, r); events += "stop-pending"
        assertTrue(TrafficMeter.running); assertTrue(fdOpen.get())   // nothing torn down early
        assertFalse(lc.tryStart())
        rel.countDown(); starter.join()
        events += if (lc.state() == EngineLifecycle.State.STOPPED) "stopped" else "not-stopped"
        assertEquals(EngineLifecycle.StartOutcome.STOPPED, out.get())
        assertEquals(
            listOf(
                "start-reserved", "native-start-enter", "stop-requested", "stop-pending",
                "native-start-success", "native-stop-enter", "native-stop-return",
                "last-tcp-callback", "meter-end", "fd-close", "stopped",
            ),
            events,
        )
        assertEquals(0, engineReads.get())                 // gate never OPEN: no periodic read
        assertEquals(true, TrafficMeter.lastFinalSnapshotOk)
        val s = newestSession()
        assertEquals(350L, s.getLong("up")); assertEquals(700L, s.getLong("down"))
        assertEquals(100L, s.getLong("unmeasured"))
        assertFalse(s.isNull("ended"))
        assertEquals(CounterReadGate.State.STOPPED, gate.state())
    }

    @Test fun h4_failedStartWithPendingStopEndsSessionOnce() {
        val gate = CounterReadGate()
        val lc = EngineLifecycle(gate, 100)
        val cleanups = java.util.concurrent.atomic.AtomicInteger(0)
        val tok = lc.reserveStart()!!
        TrafficMeter.begin(app, "test", listOf("r0"), { i -> gate.read { reader(i) } })
        assertTrue(lc.enterNative(tok))
        assertEquals(EngineLifecycle.StopResult.AFTER_START, lc.stop({}, {}, { error("no engine to stop") }, { error("teardown") }))
        engineAlive = false                                 // nativeStart failed: no engine
        assertEquals(
            EngineLifecycle.StartOutcome.STOPPED,
            lc.startFailed(tok, EngineLifecycle.StartFailure.NO_ENGINE, { cleanups.incrementAndGet(); endAndDrain() }),
        )
        assertEquals(1, cleanups.get())
        assertFalse(TrafficMeter.running)
        val s = newestSession()
        assertEquals(0L, s.getLong("up")); assertEquals(0L, s.getLong("down"))
        assertEquals(0L, s.getLong("unmeasured"))
        assertFalse(s.isNull("ended"))
        assertEquals(EngineLifecycle.State.STOPPED, lc.state())
        assertEquals(CounterReadGate.State.STOPPED, gate.state())
    }
}
