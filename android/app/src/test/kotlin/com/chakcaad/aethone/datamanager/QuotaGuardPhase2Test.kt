package com.chakcaad.aethone.datamanager

import com.chakcaad.aethone.datamanager.QuotaEvaluator.State
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

/// Smart Data Manager phase 2 — the VPN-path decisions (the exact code
/// HybridRouter.route, Zeptun.meter and Zeptun.revalidate call on engine
/// threads) and the measurement / evaluation rules that decide whether a
/// block may exist at all. Pure JVM.
class QuotaGuardPhase2Test {
    private val utc = TimeZone.getTimeZone("UTC")
    private fun t(y: Int, m: Int, d: Int, h: Int = 0) =
        Calendar.getInstance(utc).apply { clear(); set(y, m - 1, d, h, 0) }.timeInMillis
    private val now = t(2026, 12, 14, 12)

    private val app = byteArrayOf(172.toByte(), 19, 0, 1)
    private val dst = byteArrayOf(198.toByte(), 18, 0, 7)
    private val app6 = ByteArray(16).also { it[0] = 0xfd.toByte(); it[15] = 1 }
    private val dst6 = ByteArray(16).also { it[0] = 0x20; it[1] = 0x01; it[15] = 7 }
    private val tcp = 6
    private val udp = 17
    private val blocked = 10_123
    private val other = 10_456

    @After fun reset() {
        QuotaGuard.ownerLookupForTest = null
        QuotaGuard.nowForTest = null
        QuotaGuard.setNetForTest(null)
        QuotaGuard.setForTest(emptySet(), armed = false)
    }

    private fun block(vararg scopes: Pair<Int, NetScope>, until: Long = Long.MAX_VALUE) {
        val m = HashMap<Int, MutableSet<NetScope>>()
        for ((u, s) in scopes) m.getOrPut(u) { HashSet() } += s
        QuotaGuard.setBlockSetForTest(BlockSet(m, until), armed = true)
    }

    // ------------------------------------------ B: connections before the rule --

    @Test fun flowsOpenedBeforeTheRuleAreResolvedAndAbortedAtRevalidation() {
        // the tunnel ran with no rule: the guard was not armed, nothing recorded
        QuotaGuard.setForTest(emptySet(), armed = false)
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 50000, dst, 443, null))
        assertEquals(0, QuotaGuard.flowTableForTest.size)
        // rule created, app over its limit: the open flow is unknown to the
        // table -> resolved through the platform lookup -> aborted
        var lookups = 0
        QuotaGuard.ownerLookupForTest = { p, _, sp, _, _ -> lookups++; if (p == tcp && sp == 50000) blocked else -1 }
        block(blocked to NetScope.ANY)
        assertEquals(1, QuotaGuard.revalidate(tcp, app, 50000, dst, 443))
        assertEquals(1, lookups)
        assertEquals(1L, QuotaGuard.resolvedByLookup.get())
    }

    @Test fun flowsOpenedWhileArmedButBeforeTheBlockNeedNoLookup() {
        block() // armed, nothing blocked yet: no per-flow owner lookup asked
        assertFalse(QuotaGuard.needsUid)
        // another layer (meter / shield / hybrid) resolved the owner anyway
        assertFalse(QuotaGuard.refuseFlow(udp, app6, 50001, dst6, 3478, blocked))
        var lookups = 0
        QuotaGuard.ownerLookupForTest = { _, _, _, _, _ -> lookups++; -1 }
        block(blocked to NetScope.ANY)
        assertTrue(QuotaGuard.needsUid) // now every new flow's owner is needed
        assertEquals(1, QuotaGuard.revalidate(udp, app6, 50001, dst6, 3478))
        assertEquals(0, lookups)
    }

    @Test fun anUnresolvableOpenFlowIsKeptAndReportedAsPartial() {
        QuotaGuard.ownerLookupForTest = { _, _, _, _, _ -> -1 }
        block(blocked to NetScope.ANY)
        assertEquals(0, QuotaGuard.revalidate(tcp, app, 50002, dst, 443))
        assertEquals(1L, QuotaGuard.unresolvedOpenFlows.get())
        // cached as unresolved: a later pass neither looks it up again nor
        // guesses an owner
        QuotaGuard.ownerLookupForTest = { _, _, _, _, _ -> throw AssertionError("no second lookup") }
        assertEquals(0, QuotaGuard.revalidate(tcp, app, 50002, dst, 443))
    }

    @Test fun lookupBudgetBoundsTheEngineThreadCost() {
        var lookups = 0
        QuotaGuard.ownerLookupForTest = { _, _, _, _, _ -> lookups++; other }
        block(blocked to NetScope.ANY)
        for (p in 0 until 2000) QuotaGuard.revalidate(tcp, app, 20000 + p, dst, 443)
        assertEquals(512, lookups)
        assertEquals((2000 - 512).toLong(), QuotaGuard.unresolvedOpenFlows.get())
    }

    @Test fun newFlowsAfterTheBlockAreRefusedTcpUdpV4V6() {
        block(blocked to NetScope.ANY)
        assertTrue(QuotaGuard.refuseFlow(tcp, app, 1, dst, 443, blocked))
        assertTrue(QuotaGuard.refuseFlow(udp, app, 2, dst, 443, blocked))
        assertTrue(QuotaGuard.refuseFlow(tcp, app6, 3, dst6, 443, blocked))
        assertTrue(QuotaGuard.refuseFlow(udp, app6, 4, dst6, 443, blocked))
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 5, dst, 443, other))
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 6, dst, 443, null)) // unknown owner
    }

    @Test fun aReusedPortNeverInheritsThePreviousOwner() {
        block()
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 40000, dst, 443, blocked))
        // the flow closes without a report (UDP / hard stop) and the 5-tuple
        // is reused by a flow whose owner nobody resolved
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 40000, dst, 443, null))
        QuotaGuard.ownerLookupForTest = { _, _, _, _, _ -> other }
        block(blocked to NetScope.ANY)
        assertEquals(0, QuotaGuard.revalidate(tcp, app, 40000, dst, 443))
    }

    @Test fun aClosedTcpFlowLeavesTheTable() {
        block()
        QuotaGuard.refuseFlow(tcp, app, 40001, dst, 443, blocked)
        assertEquals(1, QuotaGuard.flowTableForTest.size)
        QuotaGuard.onFlowClosed(tcp, app, 40001, dst, 443)
        assertEquals(0, QuotaGuard.flowTableForTest.size)
    }

    @Test fun flowMapAtCapacityStillAbortsTheBlockedAppsOldFlow() {
        block()
        QuotaGuard.refuseFlow(tcp, app, 1, dst, 443, blocked) // the oldest entry
        for (p in 2..(FlowTable.DEFAULT_CAPACITY + 500)) QuotaGuard.refuseFlow(tcp, app, p, dst, 443, other)
        assertTrue(QuotaGuard.flowTableForTest.size <= FlowTable.DEFAULT_CAPACITY)
        // evicted from the cache, but resolved again — never lost, never guessed
        QuotaGuard.ownerLookupForTest = { _, _, sp, _, _ -> if (sp == 1) blocked else other }
        block(blocked to NetScope.ANY)
        assertEquals(1, QuotaGuard.revalidate(tcp, app, 1, dst, 443))
        // the most recent flows kept their cached owner (no lookup needed)
        QuotaGuard.ownerLookupForTest = { _, _, _, _, _ -> throw AssertionError("cached") }
        assertEquals(0, QuotaGuard.revalidate(tcp, app, FlowTable.DEFAULT_CAPACITY + 500, dst, 443))
    }

    // --------------------------------------------------- C: network switch --

    @Test fun networkSwitchAppliesToTheVeryNextFlow() {
        block(blocked to NetScope.MOBILE)
        QuotaGuard.setNetForTest(NetScope.WIFI)
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 1, dst, 443, blocked))
        QuotaGuard.setNetForTest(null) // between networks: fail-open
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 2, dst, 443, blocked))
        QuotaGuard.setNetForTest(NetScope.MOBILE)
        assertTrue(QuotaGuard.refuseFlow(tcp, app, 3, dst, 443, blocked))
        // the flow opened on Wi-Fi is aborted once mobile is current
        assertEquals(1, QuotaGuard.revalidate(tcp, app, 1, dst, 443))
        QuotaGuard.setNetForTest(NetScope.WIFI)
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 4, dst, 443, blocked))
    }

    @Test fun blockEndsExactlyAtTheReset() {
        val until = now + 1000
        block(blocked to NetScope.ANY, until = until)
        QuotaGuard.nowForTest = { until - 1 }
        assertTrue(QuotaGuard.refuseFlow(tcp, app, 1, dst, 443, blocked))
        QuotaGuard.nowForTest = { until }
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 2, dst, 443, blocked))
        assertEquals(0, QuotaGuard.revalidate(tcp, app, 2, dst, 443))
    }

    @Test fun notArmedTouchesNothing() {
        QuotaGuard.setForTest(setOf(blocked), armed = false)
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 1, dst, 443, blocked))
        assertEquals(0, QuotaGuard.revalidate(tcp, app, 1, dst, 443))
        assertEquals(0, QuotaGuard.flowTableForTest.size)
        assertFalse(QuotaGuard.needsUid)
    }

    // ---------------------------------------------------- A: measurement --

    private fun nb(mob: Long, wifi: Long) = UsageSource.NetBytes().apply { mobileRx = mob; wifiRx = wifi }
    private val any = QuotaRule("any", "org.app", 100, PeriodKind.DAILY, NetScope.ANY, OverAction.BLOCK)
    private val mob = QuotaRule("mob", "org.app", 100, PeriodKind.DAILY, NetScope.MOBILE, OverAction.BLOCK)

    private fun measure(
        access: Boolean,
        analytics: Boolean = true,
        netstats: Map<Int, UsageSource.NetBytes>? = mapOf(blocked to nb(70, 50)),
        tunnel: Map<String, LongArray>? = mapOf("org.app" to longArrayOf(10, 30)),
        uids: Map<String, Int?> = mapOf("org.app" to blocked),
        key: (Int) -> String = { "org.app" },
        rules: List<QuotaRule> = listOf(any, mob),
    ) = QuotaGuard.measure(rules, uids, access, now, utc, { netstats }, { analytics }, { tunnel }, key)

    @Test fun usageAccessOnUsesNetworkStatsPerNetwork() {
        val m = measure(access = true)
        assertEquals(120L, m["any"]!!.total)
        assertEquals(70L, m["mob"]!!.total)
        assertEquals("netstats", m["any"]!!.source)
        assertFalse(m["any"]!!.lowerBound)
    }

    @Test fun usageAccessOffFallsBackToTheTunnelAsALowerBoundOnlyForAnyNetwork() {
        val m = measure(access = false)
        assertEquals("tunnel", m["any"]!!.source)
        assertEquals(40L, m["any"]!!.total)
        assertTrue(m["any"]!!.lowerBound)
        assertEquals("no-usage-access", m["mob"]!!.reason)
        assertEquals("none", m["mob"]!!.source)
    }

    @Test fun trafficAnalyticsOffIsUnmeasuredNeverZero() {
        val m = measure(access = false, analytics = false)
        assertEquals("analytics-off", m["any"]!!.reason)
        assertFalse(m["any"]!!.reliable)
        // and so it can never block
        val r = QuotaEvaluator.evaluate(listOf(any), m, emptyList(), emptyMap(), { Capability(true) }, QuotaEvaluator.Profile(), NetScope.WIFI, now, utc)
        assertEquals(State.UNMEASURED, r.statuses[0].state)
        assertEquals("analytics-off", r.statuses[0].unmeasuredReason)
        assertTrue(r.blockedApps.isEmpty())
        assertTrue(r.blockScopes.isEmpty())
    }

    @Test fun networkStatsErrorAndMissingAppAreUnmeasured() {
        assertEquals("netstats-error", measure(access = true, netstats = null)["any"]!!.reason)
        assertEquals("tunnel-error", measure(access = false, tunnel = null)["any"]!!.reason)
        assertEquals("not-installed", measure(access = true, uids = mapOf("org.app" to null))["any"]!!.reason)
    }

    @Test fun noDataForAnInstalledAppIsAMeasuredZero() {
        // a valid query that has no bucket for the uid = the app used nothing
        val m = measure(access = true, netstats = emptyMap())
        assertEquals(0L, m["any"]!!.total)
        assertTrue(m["any"]!!.reliable)
    }

    @Test fun sharedUidTunnelUsageIsReadUnderTheUidsKey() {
        // TrafficMeter books a shared uid under its smallest package name
        val m = measure(access = false, tunnel = mapOf("com.a.shared" to longArrayOf(5, 5)), key = { "com.a.shared" })
        assertEquals(10L, m["any"]!!.total)
    }

    @Test fun oneNetworkStatsQueryPerDistinctWindow() {
        var queries = 0
        val rules = listOf(any, mob, any.copy(id = "any2"), QuotaRule("w", "org.app", 1, PeriodKind.WEEKLY))
        QuotaGuard.measure(rules, mapOf("org.app" to blocked), true, now, utc, { queries++; emptyMap() }, { true }, { null }, { "" })
        assertEquals(2, queries) // daily + weekly
    }

    // --------------------------------------------- evaluation, phase 2 rules --

    private fun eval(rules: List<QuotaRule>, usage: Map<String, Usage>, net: NetScope?, cap: (String) -> Capability = { Capability(true) },
                     grants: List<Grant> = emptyList(), log: Map<String, Long> = emptyMap(), at: Long = now) =
        QuotaEvaluator.evaluate(rules, usage, grants, log, cap, QuotaEvaluator.Profile(), net, at, utc)

    @Test fun overLimitNetworkRuleIsACandidateForItsOwnNetwork() {
        val r = eval(listOf(mob), mapOf("mob" to Usage(0, 100, "netstats")), NetScope.WIFI)
        assertEquals(State.OVER, r.statuses[0].state)
        assertFalse(r.statuses[0].blocking)
        assertTrue(r.statuses[0].blockCandidate)
        assertEquals(mapOf("org.app" to setOf(NetScope.MOBILE)), r.blockScopes)
        val r2 = eval(listOf(mob), mapOf("mob" to Usage(0, 100, "netstats")), NetScope.MOBILE)
        assertTrue(r2.statuses[0].blocking)
        assertFalse(r2.statuses[0].blockCandidate)
    }

    @Test fun sharedUidIsNeverAnIndependentBlock() {
        val cap = { _: String -> Capability(false, "shared-uid", listOf("com.other")) }
        val r = eval(listOf(any), mapOf("any" to Usage(0, 100, "netstats")), NetScope.WIFI, cap)
        assertEquals(State.OVER, r.statuses[0].state)
        assertEquals("shared-uid", r.statuses[0].enforcementNote)
        assertTrue(r.blockScopes.isEmpty())
        assertEquals(100, r.alerts.single().threshold) // still notifies
    }

    @Test fun multipleRulesOfOneAppMergeTheirScopes() {
        val wifi = mob.copy(id = "wifi", net = NetScope.WIFI)
        val r = eval(listOf(mob, wifi), mapOf("mob" to Usage(0, 100, "netstats"), "wifi" to Usage(0, 100, "netstats")), NetScope.WIFI)
        assertEquals(setOf(NetScope.MOBILE, NetScope.WIFI), r.blockScopes["org.app"])
    }

    @Test fun tunnelLowerBoundMayBlockAndIsFlagged() {
        val r = eval(listOf(any), mapOf("any" to Usage(50, 60, "tunnel", lowerBound = true)), NetScope.WIFI)
        assertEquals(State.BLOCKED, r.statuses[0].state)
        assertTrue(r.statuses[0].lowerBound)
    }

    @Test fun clockMovedBackLetsAThresholdAlertAgain() {
        // marked "tomorrow"; the clock was then set back to today
        val log = mapOf("any|100" to t(2026, 12, 15, 9))
        val r = eval(listOf(any.copy(action = OverAction.NOTIFY)), mapOf("any" to Usage(0, 100, "netstats")), NetScope.WIFI, log = log)
        assertEquals(100, r.alerts.single().threshold)
    }

    @Test fun aReleaseFromTheFutureIsNotHonoured() {
        val g = Grant(1, "any", "release-1h", now + 25 * 3_600_000L, createdAt = now + 24 * 3_600_000L)
        val r = eval(listOf(any), mapOf("any" to Usage(0, 100, "netstats")), NetScope.WIFI, grants = listOf(g))
        assertEquals(State.BLOCKED, r.statuses[0].state)
        val ok = Grant(2, "any", "release-1h", now + 3_600_000L, createdAt = now)
        assertEquals(State.RELEASED, eval(listOf(any), mapOf("any" to Usage(0, 100, "netstats")), NetScope.WIFI, grants = listOf(ok)).statuses[0].state)
    }

    @Test fun releaseExpiresAtItsEnd() {
        val g = Grant(1, "any", "release-15m", now + 15 * 60_000L, createdAt = now)
        assertEquals(State.RELEASED, eval(listOf(any), mapOf("any" to Usage(0, 100, "netstats")), NetScope.WIFI, grants = listOf(g), at = now + 15 * 60_000L - 1).statuses[0].state)
        assertEquals(State.BLOCKED, eval(listOf(any), mapOf("any" to Usage(0, 100, "netstats")), NetScope.WIFI, grants = listOf(g), at = now + 15 * 60_000L).statuses[0].state)
    }

    @Test fun unmeasuredStatusCarriesItsReasonAndNothingElse() {
        val r = eval(listOf(any), emptyMap(), NetScope.WIFI)
        assertEquals(State.UNMEASURED, r.statuses[0].state)
        assertEquals("unmeasured", r.statuses[0].unmeasuredReason)
        assertTrue(r.alerts.isEmpty())
        assertNull(r.blockScopes["org.app"])
    }
}
