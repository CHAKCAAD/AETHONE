package com.chakcaad.aethone.datamanager

import com.chakcaad.aethone.datamanager.QuotaEvaluator.State
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

/// Smart Data Manager — the evaluation pass (pure JVM): thresholds, dedupe,
/// exact cap, multiple rules, network scope, grants, profiles, fail-safe.
class QuotaEvaluatorTest {
    private val utc = TimeZone.getTimeZone("UTC")
    private fun t(y: Int, m: Int, d: Int, h: Int = 0) =
        Calendar.getInstance(utc).apply { clear(); set(y, m - 1, d, h, 0) }.timeInMillis
    private val now = t(2026, 12, 14, 12)
    private val ok: (String) -> Capability = { Capability(true) }

    private fun eval(
        rules: List<QuotaRule>, usage: Map<String, Usage>, grants: List<Grant> = emptyList(),
        log: Map<String, Long> = emptyMap(), cap: (String) -> Capability = ok,
        profile: QuotaEvaluator.Profile = QuotaEvaluator.Profile(), net: NetScope? = NetScope.MOBILE, at: Long = now,
    ) = QuotaEvaluator.evaluate(rules, usage, grants, log, cap, profile, net, at, utc)

    private fun daily(id: String = "d", limit: Long = 100 * Bytes.MB, action: OverAction = OverAction.BLOCK, net: NetScope = NetScope.ANY) =
        QuotaRule(id, "org.telegram", limit, PeriodKind.DAILY, net, action)

    private fun u(total: Long, up: Long = total / 4) = Usage(up, total - up, "netstats")

    @Test fun belowLimitIsOk() {
        val r = eval(listOf(daily()), mapOf("d" to u(10 * Bytes.MB)))
        assertEquals(State.OK, r.statuses[0].state)
        assertTrue(r.blockedApps.isEmpty())
        assertTrue(r.alerts.isEmpty())
    }

    @Test fun exactCapBlocksOneByteLessDoesNot() {
        val lim = 100 * Bytes.MB
        assertEquals(State.NEAR, eval(listOf(daily()), mapOf("d" to u(lim - 1))).statuses[0].state)
        val r = eval(listOf(daily()), mapOf("d" to u(lim)))
        assertEquals(State.BLOCKED, r.statuses[0].state)
        assertEquals(setOf("org.telegram"), r.blockedApps)
        assertEquals(100, r.alerts.single().threshold)
        assertTrue(r.alerts.single().blocked)
    }

    @Test fun uploadAndDownloadAreSummedOnce() {
        val s = eval(listOf(daily()), mapOf("d" to Usage(30, 70, "netstats"))).statuses[0]
        assertEquals(100L, s.used)
        assertEquals(30L, s.up)
        assertEquals(70L, s.down)
    }

    @Test fun thresholdsFireOncePerPeriodHighestOnly() {
        val r1 = eval(listOf(daily()), mapOf("d" to u(80 * Bytes.MB)))
        assertEquals(75, r1.alerts.single().threshold)
        assertEquals(setOf("d|50", "d|75"), r1.marks.keys)
        // same period, same usage: nothing again
        val r2 = eval(listOf(daily()), mapOf("d" to u(80 * Bytes.MB)), log = r1.marks)
        assertTrue(r2.alerts.isEmpty())
        // next threshold
        val r3 = eval(listOf(daily()), mapOf("d" to u(91 * Bytes.MB)), log = r1.marks)
        assertEquals(90, r3.alerts.single().threshold)
        // next day: the series starts again
        val tomorrow = now + 86_400_000L
        val r4 = eval(listOf(daily()), mapOf("d" to u(60 * Bytes.MB)), log = r1.marks + r3.marks, at = tomorrow)
        assertEquals(50, r4.alerts.single().threshold)
    }

    @Test fun clockMovedBackDoesNotRefire() {
        val r1 = eval(listOf(daily()), mapOf("d" to u(60 * Bytes.MB)))
        // clock set back 3 h inside the same day
        val r2 = eval(listOf(daily()), mapOf("d" to u(60 * Bytes.MB)), log = r1.marks, at = now - 3 * 3_600_000L)
        assertTrue(r2.alerts.isEmpty())
    }

    @Test fun customThresholds() {
        val r = daily().copy(thresholds = listOf(20, 100))
        val res = eval(listOf(r), mapOf("d" to u(25 * Bytes.MB)))
        assertEquals(20, res.alerts.single().threshold)
        assertEquals(State.WARN, res.statuses[0].state)
    }

    @Test fun dailyAndMonthlyEnforcedIndependently() {
        val d = daily("d", 100 * Bytes.MB)
        val m = QuotaRule("m", "org.telegram", 2 * Bytes.GB, PeriodKind.MONTHLY, action = OverAction.BLOCK)
        // daily fine, monthly over -> blocked by the monthly rule
        val r = eval(listOf(d, m), mapOf("d" to u(10 * Bytes.MB), "m" to u(2 * Bytes.GB)))
        assertEquals(State.OK, r.statuses[0].state)
        assertEquals(State.BLOCKED, r.statuses[1].state)
        assertEquals(setOf("org.telegram"), r.blockedApps)
        // daily over, monthly fine -> blocked by the daily rule
        val r2 = eval(listOf(d, m), mapOf("d" to u(100 * Bytes.MB), "m" to u(1 * Bytes.GB)))
        assertTrue(r2.statuses[0].blocking)
        assertFalse(r2.statuses[1].blocking)
    }

    @Test fun mobileRuleBlocksOnlyOnMobile() {
        val r = daily(net = NetScope.MOBILE)
        val use = mapOf("d" to u(200 * Bytes.MB))
        assertTrue(eval(listOf(r), use, net = NetScope.MOBILE).statuses[0].blocking)
        assertTrue(eval(listOf(r), use, net = NetScope.ROAMING).statuses[0].blocking)
        val wifi = eval(listOf(r), use, net = NetScope.WIFI).statuses[0]
        assertFalse(wifi.blocking)
        assertEquals("other-network", wifi.enforcementNote)
        val unknown = eval(listOf(r), use, net = null).statuses[0]
        assertFalse(unknown.blocking)
        assertEquals("network-unknown", unknown.enforcementNote)
        // an ANY rule does not care
        assertTrue(eval(listOf(daily()), use, net = null).statuses[0].blocking)
    }

    @Test fun wifiAndMobileRulesAreIndependent() {
        val mob = QuotaRule("mob", "x", 100, PeriodKind.DAILY, NetScope.MOBILE, OverAction.BLOCK)
        val wifi = QuotaRule("wifi", "x", 1000, PeriodKind.DAILY, NetScope.WIFI, OverAction.BLOCK)
        val r = eval(listOf(mob, wifi), mapOf("mob" to u(50), "wifi" to u(1000)), net = NetScope.MOBILE)
        assertFalse(r.statuses[0].blocking)
        assertFalse(r.statuses[1].blocking) // over on Wi-Fi, but we are on mobile now
        assertEquals(State.OVER, r.statuses[1].state)
        val r2 = eval(listOf(mob, wifi), mapOf("mob" to u(50), "wifi" to u(1000)), net = NetScope.WIFI)
        assertTrue(r2.statuses[1].blocking)
    }

    @Test fun notBlockableDegradesToNotify() {
        val r = eval(listOf(daily()), mapOf("d" to u(200 * Bytes.MB)), cap = { Capability(false, "app-outside-tunnel") })
        val s = r.statuses[0]
        assertEquals(State.OVER, s.state)
        assertFalse(s.blocking)
        assertEquals("app-outside-tunnel", s.enforcementNote)
        assertTrue(r.blockedApps.isEmpty())
        assertFalse(r.alerts.single().blocked)
    }

    @Test fun unreliableOrMissingUsageNeverBlocks() {
        val r = eval(listOf(daily()), mapOf("d" to Usage(0, 999 * Bytes.MB, "tunnel", reliable = false)))
        assertFalse(r.statuses[0].blocking)
        assertEquals("usage-unreliable", r.statuses[0].enforcementNote)
        val none = eval(listOf(daily()), emptyMap())
        assertEquals(State.UNMEASURED, none.statuses[0].state)
        assertTrue(none.blockedApps.isEmpty())
        assertTrue(none.alerts.isEmpty())
    }

    @Test fun notifyRuleNeverBlocks() {
        val r = eval(listOf(daily(action = OverAction.NOTIFY)), mapOf("d" to u(999 * Bytes.MB)))
        assertEquals(State.OVER, r.statuses[0].state)
        assertTrue(r.blockedApps.isEmpty())
    }

    @Test fun releaseSuspendsBlockAndRestoresAfterExpiry() {
        val rule = daily()
        val g = Grant(1, "d", "release-15m", now + 15 * 60_000L, createdAt = now)
        val r = eval(listOf(rule), mapOf("d" to u(150 * Bytes.MB)), grants = listOf(g))
        assertEquals(State.RELEASED, r.statuses[0].state)
        assertTrue(r.blockedApps.isEmpty())
        assertEquals(g.until, r.statuses[0].releasedUntil)
        // 16 minutes later: auto-restored
        val later = eval(listOf(rule), mapOf("d" to u(150 * Bytes.MB)), grants = listOf(g), at = now + 16 * 60_000L)
        assertEquals(State.BLOCKED, later.statuses[0].state)
    }

    @Test fun releaseKindsEndWhereTheySay() {
        val rule = QuotaRule("m", "a", 1, PeriodKind.MONTHLY)
        assertEquals(now + 900_000L, QuotaEvaluator.releaseUntil("release-15m", rule, now, utc))
        assertEquals(now + 3_600_000L, QuotaEvaluator.releaseUntil("release-1h", rule, now, utc))
        assertEquals(t(2026, 12, 15), QuotaEvaluator.releaseUntil("release-day", rule, now, utc))
        assertEquals(t(2027, 1, 1), QuotaEvaluator.releaseUntil("release-reset", rule, now, utc))
        assertNull(QuotaEvaluator.releaseUntil("bogus", rule, now, utc))
    }

    @Test fun extraVolumeRaisesLimitForThisPeriodOnly() {
        val rule = daily()
        val extra = Grant(2, "d", "extra", Periods.day(now, utc).end, 50 * Bytes.MB, createdAt = now)
        val r = eval(listOf(rule), mapOf("d" to u(120 * Bytes.MB)), grants = listOf(extra))
        assertEquals(150 * Bytes.MB, r.statuses[0].effLimit)
        assertFalse(r.statuses[0].blocking)
        // an extra granted in an earlier period does not count
        val old = extra.copy(createdAt = now - 2 * 86_400_000L)
        assertTrue(eval(listOf(rule), mapOf("d" to u(120 * Bytes.MB)), grants = listOf(old)).statuses[0].blocking)
    }

    @Test fun pausedAndDisabledDoNothing() {
        val p = eval(listOf(daily().copy(pausedUntil = now + 1)), mapOf("d" to u(999 * Bytes.MB)))
        assertEquals(State.PAUSED, p.statuses[0].state)
        assertTrue(p.blockedApps.isEmpty() && p.alerts.isEmpty())
        val d = eval(listOf(daily().copy(enabled = false)), mapOf("d" to u(999 * Bytes.MB)))
        assertEquals(State.DISABLED, d.statuses[0].state)
        assertTrue(d.blockedApps.isEmpty() && d.alerts.isEmpty())
    }

    @Test fun customRangeExpires() {
        val c = QuotaRule("c", "a", 100, PeriodKind.CUSTOM, action = OverAction.BLOCK, customFrom = now - 1000, customTo = now + 1000)
        assertTrue(eval(listOf(c), mapOf("c" to u(100))).statuses[0].blocking)
        val after = eval(listOf(c), mapOf("c" to u(100)), at = now + 1000)
        assertEquals(State.EXPIRED, after.statuses[0].state)
        assertTrue(after.blockedApps.isEmpty())
    }

    @Test fun profilesScaleAndSuspend() {
        val economy = QuotaEvaluator.Profile("economy", 80, true, true)
        val r = eval(listOf(daily()), mapOf("d" to u(80 * Bytes.MB)), profile = economy)
        assertEquals(80 * Bytes.MB, r.statuses[0].effLimit)
        assertTrue(r.statuses[0].blocking)
        val unlimited = QuotaEvaluator.Profile("unlimited", 100, enforce = false, earlyAlerts = false)
        val u2 = eval(listOf(daily()), mapOf("d" to u(500 * Bytes.MB)), profile = unlimited)
        assertFalse(u2.statuses[0].blocking)
        assertEquals("profile-unlimited", u2.statuses[0].enforcementNote)
        assertEquals(100, u2.alerts.single().threshold) // only the 100 % alert
        val u3 = eval(listOf(daily()), mapOf("d" to u(60 * Bytes.MB)), profile = unlimited)
        assertTrue(u3.alerts.isEmpty())
        assertTrue(u3.marks.isNotEmpty()) // still marked: no burst when switching back
    }

    @Test fun forecastAndDepletion() {
        // 12:00, 50 MB used of 100 MB daily -> pace reaches 100 MB at 24:00
        val s = eval(listOf(daily(action = OverAction.NOTIFY)), mapOf("d" to u(50 * Bytes.MB))).statuses[0]
        assertEquals(100 * Bytes.MB, s.forecastEnd, (Bytes.MB).toDouble().toLong().toDouble())
        assertNull(s.depletionAt) // exactly at window end -> not inside
        val s2 = eval(listOf(daily(action = OverAction.NOTIFY)), mapOf("d" to u(75 * Bytes.MB))).statuses[0]
        val dep = s2.depletionAt!!
        assertEquals(now + 4 * 3_600_000L, dep, 60_000.0)
    }

    @Test fun overflowSafe() {
        val big = QuotaRule("b", "a", Long.MAX_VALUE, PeriodKind.DAILY)
        val r = eval(listOf(big), mapOf("b" to u(Long.MAX_VALUE / 2)),
            grants = listOf(Grant(1, "b", "extra", now + 1000, Long.MAX_VALUE, now)))
        assertEquals(Long.MAX_VALUE, r.statuses[0].effLimit)
        assertEquals(Long.MAX_VALUE / 100 * 80, QuotaEvaluator.scale(Long.MAX_VALUE, 80))
    }

    private fun assertEquals(expected: Long, actual: Long, delta: Double) =
        org.junit.Assert.assertEquals(expected.toDouble(), actual.toDouble(), delta)
}
