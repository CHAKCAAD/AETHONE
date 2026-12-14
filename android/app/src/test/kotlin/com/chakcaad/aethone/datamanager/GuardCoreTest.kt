package com.chakcaad.aethone.datamanager

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

/// Smart Data Manager phase 2 — the pure building blocks of the runtime:
/// the bounded flow table (E), the network-scoped block snapshot (C), and
/// the scheduling / gating policy (battery).
class GuardCoreTest {
    private val utc = TimeZone.getTimeZone("UTC")
    private fun t(y: Int, m: Int, d: Int, h: Int = 0, min: Int = 0, tz: TimeZone = utc) =
        Calendar.getInstance(tz).apply { clear(); set(y, m - 1, d, h, min) }.timeInMillis

    // ------------------------------------------------------- FlowTable (E) --

    @Test fun flowTableIsBoundedAndEvictsOnlyTheOldest() {
        val ft = FlowTable(capacity = 100)
        for (i in 0 until 100) ft.put("f$i", 10_000 + i)
        ft.get("f0") // touch: f0 is now the most recently used
        ft.put("f100", 10_100)
        assertEquals(100, ft.size)
        assertEquals(1L, ft.evictions)
        assertEquals(10_000, ft.get("f0")) // the active flow survived
        assertNull(ft.get("f1")) // the least recently used one went
        assertEquals(10_099, ft.get("f99")) // everything else intact — no wipe
    }

    @Test fun flowTableMemoryStaysBoundedOverALongRun() {
        val ft = FlowTable(capacity = FlowTable.DEFAULT_CAPACITY)
        for (i in 0 until 200_000) {
            ft.put("k$i", i)
            if (i % 3 == 0) ft.remove("k$i") // closed TCP flows leave at once
        }
        assertTrue(ft.size <= FlowTable.DEFAULT_CAPACITY)
    }

    @Test fun flowKeySeparatesProtocolsFamiliesAndPorts() {
        val ft = FlowTable()
        val a4 = byteArrayOf(10, 0, 0, 2); val d4 = byteArrayOf(1, 1, 1, 1)
        val a6 = ByteArray(16).also { it[15] = 2 }; val d6 = ByteArray(16).also { it[15] = 1 }
        val keys = setOf(
            ft.key(6, a4, 1000, d4, 443), ft.key(17, a4, 1000, d4, 443),
            ft.key(6, a4, 1001, d4, 443), ft.key(6, a4, 1000, d4, 80),
            ft.key(6, a6, 1000, d6, 443),
        )
        assertEquals(5, keys.size)
        assertEquals(ft.key(6, a4, 1000, d4, 443), ft.key(6, a4.copyOf(), 1000, d4.copyOf(), 443))
    }

    // -------------------------------------------------------- BlockSet (C) --

    private val wifiOnly = BlockSet(mapOf(10_100 to setOf(NetScope.WIFI)), Long.MAX_VALUE)
    private val mobileOnly = BlockSet(mapOf(10_100 to setOf(NetScope.MOBILE)), Long.MAX_VALUE)

    @Test fun wifiExhaustedRuleDoesNotBlockOnMobileAndViceVersa() {
        assertTrue(wifiOnly.blocks(10_100, NetScope.WIFI, 0))
        assertFalse(wifiOnly.blocks(10_100, NetScope.MOBILE, 0))
        assertFalse(wifiOnly.blocks(10_100, NetScope.ROAMING, 0))
        assertTrue(mobileOnly.blocks(10_100, NetScope.MOBILE, 0))
        assertTrue(mobileOnly.blocks(10_100, NetScope.ROAMING, 0)) // roaming is mobile
        assertFalse(mobileOnly.blocks(10_100, NetScope.WIFI, 0))
    }

    @Test fun unknownNetworkDuringTransitionBlocksOnlyAnyScope() {
        val both = BlockSet(mapOf(1 to setOf(NetScope.WIFI), 2 to setOf(NetScope.ANY)), Long.MAX_VALUE)
        assertFalse(both.blocks(1, null, 0)) // fail-open for a network rule
        assertTrue(both.blocks(2, null, 0)) // an any-network rule still holds
    }

    @Test fun unknownUidIsNeverBlocked() {
        val any = BlockSet(mapOf(10_100 to setOf(NetScope.ANY)), Long.MAX_VALUE)
        assertFalse(any.blocks(null, NetScope.WIFI, 0))
        assertFalse(any.blocks(-1, NetScope.WIFI, 0))
        assertFalse(any.blocks(10_101, NetScope.WIFI, 0))
    }

    @Test fun aBlockNeverOutlivesItsWindow() {
        val until = t(2026, 12, 15)
        val bs = BlockSet(mapOf(10_100 to setOf(NetScope.ANY)), until)
        assertTrue(bs.blocks(10_100, NetScope.WIFI, until - 1))
        assertFalse(bs.blocks(10_100, NetScope.WIFI, until))
    }

    @Test fun networkSwitchNamesTheAppsWhoseOpenFlowsMustBeRevalidated() {
        assertEquals(setOf(10_100), mobileOnly.newlyBlockedOn(NetScope.MOBILE, NetScope.WIFI, 0))
        assertTrue(mobileOnly.newlyBlockedOn(NetScope.WIFI, NetScope.MOBILE, 0).isEmpty())
        val next = BlockSet(mapOf(10_100 to setOf(NetScope.MOBILE), 10_200 to setOf(NetScope.ANY)), Long.MAX_VALUE)
        assertEquals(setOf(10_200), next.addedSince(mobileOnly, NetScope.MOBILE, 0))
    }

    // ------------------------------------------------ GuardSchedule (battery) --

    @Test fun noLoopWithoutTunnelOrWithoutRules() {
        assertNull(GuardSchedule.cadence(tunnelUp = false, anyEnabled = true, armed = true, nearLimit = true, interactive = true))
        assertNull(GuardSchedule.cadence(tunnelUp = true, anyEnabled = false, armed = false, nearLimit = false, interactive = true))
    }

    @Test fun cadenceFollowsTheNeed() {
        assertEquals(GuardSchedule.NOTIFY_ONLY_MS, GuardSchedule.cadence(true, true, armed = false, nearLimit = false, interactive = true))
        assertEquals(GuardSchedule.FAST_MS, GuardSchedule.cadence(true, true, armed = true, nearLimit = true, interactive = false))
        assertEquals(GuardSchedule.NORMAL_MS, GuardSchedule.cadence(true, true, armed = true, nearLimit = false, interactive = true))
        assertEquals(GuardSchedule.SCREEN_OFF_MS, GuardSchedule.cadence(true, true, armed = true, nearLimit = false, interactive = false))
    }

    @Test fun idleTunnelSkipsNetworkStatsButNeverForever() {
        val gb = 1L shl 30
        // tunnel idle: nothing to re-query
        assertFalse(GuardSchedule.needsFullEvaluation(tunnelDelta = 0, headroom = gb, sinceFullMs = 60_000, armed = true))
        // moved less than a quarter of the headroom: skip
        assertFalse(GuardSchedule.needsFullEvaluation(gb / 4 - 1, gb, 60_000, true))
        // could have crossed: query
        assertTrue(GuardSchedule.needsFullEvaluation(gb / 4, gb, 60_000, true))
        // counter unreadable: never skip
        assertTrue(GuardSchedule.needsFullEvaluation(null, gb, 60_000, true))
        // counter went backwards (new engine): never skip
        assertTrue(GuardSchedule.needsFullEvaluation(-5, gb, 60_000, true))
        // staleness bound
        assertTrue(GuardSchedule.needsFullEvaluation(0, gb, GuardSchedule.MAX_STALE_MS, true))
        // clock moved back
        assertTrue(GuardSchedule.needsFullEvaluation(0, gb, -1, true))
    }

    @Test fun nextDelayIsPulledToTheExactReset() {
        val now = t(2026, 12, 14, 23, 59)
        val boundary = t(2026, 12, 15)
        assertEquals(60_000L + GuardSchedule.EDGE_SLACK_MS, GuardSchedule.nextDelay(GuardSchedule.NOTIFY_ONLY_MS, boundary, now))
        assertEquals(15_000L, GuardSchedule.nextDelay(15_000L, boundary, now))
        assertNull(GuardSchedule.nextDelay(null, null, now))
    }

    @Test fun boundariesCoverResetsGrantsPausesCustomAndSchedules() {
        val now = t(2026, 12, 14, 12)
        val daily = QuotaRule("d", "a", 1, PeriodKind.DAILY)
        assertEquals(t(2026, 12, 15), GuardSchedule.nextBoundary(listOf(daily), emptyList(), emptyList(), DataSaver.Settings(), now, utc))
        val g = Grant(1, "d", "release-15m", now + 15 * 60_000L, createdAt = now)
        assertEquals(now + 15 * 60_000L, GuardSchedule.nextBoundary(listOf(daily), emptyList(), listOf(g), DataSaver.Settings(), now, utc))
        val paused = daily.copy(pausedUntil = now + 60_000)
        assertEquals(now + 60_000, GuardSchedule.nextBoundary(listOf(paused), emptyList(), emptyList(), DataSaver.Settings(), now, utc))
        val custom = QuotaRule("c", "a", 1, PeriodKind.CUSTOM, customFrom = now + 1000, customTo = now + 5000)
        assertEquals(now + 1000, GuardSchedule.nextBoundary(listOf(custom), emptyList(), emptyList(), DataSaver.Settings(), now, utc))
        val sched = DataSaver.Settings(schedules = listOf(DataSaver.Schedule(DataSaver.ECONOMY, 0x7f, 13 * 60, 14 * 60)))
        assertEquals(t(2026, 12, 14, 13), GuardSchedule.nextBoundary(emptyList(), emptyList(), emptyList(), sched, now, utc))
        // a disabled rule and nothing else: no wake at all
        assertNull(GuardSchedule.nextBoundary(listOf(daily.copy(enabled = false)), emptyList(), emptyList(), DataSaver.Settings(), now, utc))
    }

    @Test fun scheduleEdgeAtMidnightEnd() {
        val now = t(2026, 12, 14, 23)
        val s = DataSaver.Schedule(DataSaver.ECONOMY, 0x7f, 22 * 60, 1440)
        assertEquals(t(2026, 12, 15), GuardSchedule.scheduleEdge(s, now, utc))
    }

    @Test fun boundariesOnDstAndShortMonths() {
        val berlin = TimeZone.getTimeZone("Europe/Berlin")
        // the night clocks go forward (2026-03-29): the daily reset is the
        // real local midnight, 23 h later
        val now = t(2026, 3, 29, 1, tz = berlin)
        val b = GuardSchedule.nextBoundary(listOf(QuotaRule("d", "a", 1, PeriodKind.DAILY)), emptyList(), emptyList(), DataSaver.Settings(), now, berlin)
        assertEquals(t(2026, 3, 30, tz = berlin), b)
        // billing day 31 in a leap February resets on Feb 29, then Mar 31
        val feb = t(2028, 2, 15)
        val bill = QuotaRule("b", "a", 1, PeriodKind.BILLING, startDay = 31)
        assertEquals(t(2028, 2, 29), GuardSchedule.nextBoundary(listOf(bill), emptyList(), emptyList(), DataSaver.Settings(), feb, utc))
        assertEquals(t(2028, 3, 31), GuardSchedule.nextBoundary(listOf(bill), emptyList(), emptyList(), DataSaver.Settings(), t(2028, 2, 29, 1), utc))
        assertNotNull(GuardSchedule.nextBoundary(emptyList(), listOf(Budget(NetScope.MOBILE, 1, 31)), emptyList(), DataSaver.Settings(), feb, utc))
    }
}
