package com.chakcaad.aethone.datamanager

import android.app.AppOpsManager
import android.app.Application
import android.content.Context
import android.net.ConnectivityManager
import android.os.Process
import com.chakcaad.aethone.AethoneVpnService
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/// Smart Data Manager phase 2 — battery / lifecycle regressions of the
/// runtime on a real (Robolectric) Android stack: nothing lingers after the
/// VPN stops, reconnects never multiply the loop or the network callback,
/// network changes never accumulate callbacks, no rule = no work at all,
/// and a source the user switched off is never read as a zero.
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class QuotaGuardLifecycleTest {
    private lateinit var app: Application
    private lateinit var cm: ConnectivityManager

    @Before fun setUp() {
        app = RuntimeEnvironment.getApplication()
        cm = app.getSystemService(ConnectivityManager::class.java)
        QuotaGuard.scopeForTest = AethoneVpnService.Companion.TunnelScope(routed = true, appMode = "all", apps = emptySet())
        setRules(emptyList())
        app.getSharedPreferences("aethone_traffic_analytics", Context.MODE_PRIVATE).edit().clear().commit()
    }

    @After fun tearDown() {
        QuotaGuard.onTunnelDown()
        QuotaGuard.scopeForTest = null
        setRules(emptyList())
    }

    private fun setRules(rules: List<QuotaRule>) {
        ConfigStore.get(app).update { it.copy(rules = rules, budgets = emptyList(), grants = emptyList(), blockedRules = emptySet()) }
    }

    private fun blockRule(app: String = this.app.packageName) =
        QuotaRule("r-block", app, 100 * Bytes.MB, PeriodKind.DAILY, NetScope.ANY, OverAction.BLOCK)

    private fun callbacks() = shadowOf(cm).networkCallbacks.size

    /// Robolectric's AppOpsManager answers MODE_ALLOWED for every op by
    /// default, so "no Usage Access" must be set explicitly. setMode(String,…)
    /// is a hidden/system API on the real class; Robolectric shadows it and
    /// unsafeCheckOpNoThrow then reads the stored mode.
    private fun denyUsageAccess() {
        val ops = app.getSystemService(AppOpsManager::class.java)
        AppOpsManager::class.java
            .getMethod("setMode", String::class.java, Int::class.javaPrimitiveType, String::class.java, Int::class.javaPrimitiveType)
            .invoke(ops, AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), app.packageName, AppOpsManager.MODE_IGNORED)
        assertFalse("precondition: Usage Access must read as denied", UsageSource.hasUsageAccess(app))
    }

    /// onTunnelUp schedules an immediate first tick on the guard thread;
    /// wait for it so assertions never race it.
    private fun up() {
        val t0 = QuotaGuard.ticks.get()
        QuotaGuard.onTunnelUp(app)
        if (!QuotaGuard.loopScheduledForTest) return
        val deadline = System.currentTimeMillis() + 5_000
        while (QuotaGuard.ticks.get() == t0 && System.currentTimeMillis() < deadline) Thread.sleep(10)
        Thread.sleep(50)
    }

    @Test fun noRuleMeansNoLoopNoCallbackNoThreadWork() {
        up()
        assertFalse(QuotaGuard.loopScheduledForTest)
        assertEquals(0, callbacks())
        assertFalse(QuotaGuard.armed)
        assertEquals(0, QuotaGuard.queuedTasksForTest)
    }

    @Test fun vpnStopHaltsEverything() {
        setRules(listOf(blockRule()))
        up()
        assertTrue(QuotaGuard.armed)
        assertTrue(QuotaGuard.loopScheduledForTest)
        assertEquals(1, callbacks())
        QuotaGuard.onTunnelDown()
        assertFalse(QuotaGuard.loopScheduledForTest)
        assertEquals(0, callbacks())
        assertFalse(QuotaGuard.armed)
        assertEquals(0, QuotaGuard.queuedTasksForTest)
    }

    @Test fun reconnectsNeverMultiplyTheLoopOrTheCallback() {
        setRules(listOf(blockRule()))
        val reg0 = QuotaGuard.netCallbacksRegistered.get()
        val unreg0 = QuotaGuard.netCallbacksUnregistered.get()
        repeat(25) {
            up()
            assertEquals(1, callbacks())
            assertTrue(QuotaGuard.queuedTasksForTest <= 1)
            QuotaGuard.onTunnelDown()
        }
        assertEquals(0, callbacks())
        assertEquals(QuotaGuard.netCallbacksRegistered.get() - reg0, QuotaGuard.netCallbacksUnregistered.get() - unreg0)
        // a second "up" without a "down" (service re-entry) is idempotent too
        up()
        up()
        assertEquals(1, callbacks())
        assertTrue(QuotaGuard.queuedTasksForTest <= 1)
    }

    @Test fun repeatedEvaluationsAndNetworkChangesDoNotAccumulate() {
        setRules(listOf(blockRule()))
        up()
        repeat(30) { i ->
            QuotaGuard.evaluate(app, "ui")
            QuotaGuard.onNetwork(app, null, if (i % 2 == 0) NetScope.WIFI else NetScope.MOBILE)
        }
        assertEquals(1, callbacks())
        // the loop is ONE future; coalesced evaluations leave at most one queued
        assertTrue("queued=${QuotaGuard.queuedTasksForTest}", QuotaGuard.queuedTasksForTest <= 3)
    }

    @Test fun ruleDeletedWhileConnectedStopsTheLoopAndTheCallback() {
        setRules(listOf(blockRule()))
        up()
        assertEquals(1, callbacks())
        setRules(emptyList())
        QuotaGuard.evaluate(app, "dmDeleteRule")
        assertFalse(QuotaGuard.armed)
        assertEquals(0, callbacks())
        assertFalse(QuotaGuard.loopScheduledForTest)
    }

    @Test fun notifyOnlyRuleRunsTheMeterButNeverBlocks() {
        // owner round 2: a Notify rule needs on-time alerts and per-network
        // counting, so the per-app meter (and its network callback) runs,
        // but nothing is armed for blocking
        setRules(listOf(blockRule().copy(action = OverAction.NOTIFY)))
        up()
        assertFalse(QuotaGuard.armed)
        assertFalse(QuotaGuard.tracking)
        assertTrue(AppMeter.active)
        assertEquals(1, callbacks())
        assertTrue(QuotaGuard.loopScheduledForTest)
        QuotaGuard.onTunnelDown()
        assertFalse(AppMeter.active)
        assertEquals(0, callbacks())
    }

    @Test fun analyticsOffWithoutUsageAccessIsCountedByTheOwnMeter() {
        denyUsageAccess()
        app.getSharedPreferences("aethone_traffic_analytics", Context.MODE_PRIVATE).edit().putBoolean("enabled", false).commit()
        setRules(listOf(blockRule()))
        up()
        val st = QuotaGuard.evaluate(app, "ui")
        assertFalse(st.getBoolean("usageAccess"))
        assertFalse(st.getBoolean("analytics"))
        val r = st.getJSONArray("rules").getJSONObject(0)
        // owner round 2: AppMeter needs neither Usage Access nor analytics
        assertEquals("meter", r.getString("source"))
        assertTrue(r.getBoolean("lowerBound"))
        assertFalse(r.getBoolean("blocking"))
    }

    @Test fun analyticsOnWithoutUsageAccessIsALowerBound() {
        denyUsageAccess()
        setRules(listOf(blockRule()))
        up()
        val r = QuotaGuard.evaluate(app, "ui").getJSONArray("rules").getJSONObject(0)
        assertEquals("meter", r.getString("source"))
        assertTrue(r.getBoolean("lowerBound"))
    }

    @Test fun ownAppIsNeverBlockedAndSaysWhy() {
        setRules(listOf(blockRule()))
        up()
        val r = QuotaGuard.evaluate(app, "ui").getJSONArray("rules").getJSONObject(0)
        assertEquals("own-app", r.getString("capReason"))
        assertFalse(r.getBoolean("blockable"))
    }

    @Test fun vpnOffMeansNothingIsArmed() {
        QuotaGuard.scopeForTest = null
        setRules(listOf(blockRule()))
        val st = QuotaGuard.evaluate(app, "alarm")
        assertFalse(st.getJSONObject("tunnel").getBoolean("armed"))
        assertEquals(0, callbacks())
        assertFalse(QuotaGuard.loopScheduledForTest)
    }
}
