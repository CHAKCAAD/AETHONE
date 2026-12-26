package com.chakcaad.aethone.datamanager

import android.content.Context
import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/// Smart Data Manager — the persisted configuration: lossless round trip,
/// versioned migration with a backup, and the fail-safe on an unreadable
/// document (kept as a backup, store starts empty, enforcement degraded).
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ConfigStoreTest {
    private lateinit var prefs: SharedPreferences

    @Before fun setUp() {
        prefs = RuntimeEnvironment.getApplication().getSharedPreferences("dm_test", Context.MODE_PRIVATE)
        prefs.edit().clear().commit()
    }

    private val rule = QuotaRule(
        "r1", "org.telegram.messenger", 1_610_612_736L, PeriodKind.BILLING, NetScope.ROAMING, OverAction.BLOCK,
        enabled = true, startDay = 31, customFrom = 5, customTo = 9, thresholds = listOf(20, 100), pausedUntil = 7,
        createdAt = 1, updatedAt = 2,
    )

    @Test fun roundTripIsLossless() {
        val s = ConfigStore(prefs)
        s.update {
            it.copy(
                rules = listOf(rule),
                budgets = listOf(Budget(NetScope.MOBILE, 10L * Bytes.GB, 5)),
                saver = DataSaver.Settings(
                    manual = DataSaver.ECONOMY, economyScalePct = 70, autoEconomy = true, autoEconomyPct = 95,
                    schedules = listOf(DataSaver.Schedule(DataSaver.ECONOMY, 0b1111111, 0, 420)),
                    customs = listOf(DataSaver.Custom("c", "Night", 50, true, false)),
                ),
                exempt = setOf("com.whatsapp"),
                grants = listOf(Grant(3, "r1", "extra", 99, 52_428_800L, 1)),
                alertLog = mapOf("r1|50" to 123L),
                strings = mapOf("alertTitle" to "{app}: {pct}%"),
                nextGrantId = 4,
                blockedRules = setOf("r1"),
                lastProfile = "economy",
            )
        }
        val back = ConfigStore(prefs).read()
        assertEquals(listOf(rule), back.rules)
        assertEquals(Budget(NetScope.MOBILE, 10L * Bytes.GB, 5), back.budgets.single())
        assertEquals(70, back.saver.economyScalePct)
        assertEquals(DataSaver.Schedule(DataSaver.ECONOMY, 0b1111111, 0, 420), back.saver.schedules.single())
        assertEquals("Night", back.saver.customs.single().name)
        assertEquals(setOf("com.whatsapp"), back.exempt)
        assertEquals(52_428_800L, back.grants.single().extraBytes)
        assertEquals(123L, back.alertLog["r1|50"])
        assertEquals("{app}: {pct}%", back.strings["alertTitle"])
        assertEquals(4L, back.nextGrantId)
        assertEquals(setOf("r1"), back.blockedRules)
        assertNull(ConfigStore(prefs).degraded)
    }

    @Test fun unreadableDocumentIsKeptAndEnforcementDegrades() {
        prefs.edit().putString("config", "{not json").commit()
        val s = ConfigStore(prefs)
        val c = s.read()
        assertTrue(c.rules.isEmpty())
        assertEquals("config-unreadable", s.degraded)
        assertTrue(prefs.all.keys.any { it.startsWith("config_bad_") })
        // saving a rule again clears the degraded state
        s.update { it.copy(rules = listOf(rule)) }
        assertNull(s.degraded)
    }

    @Test fun olderVersionIsBackedUpBeforeMigration() {
        prefs.edit().putString("config", """{"rules":[{"id":"a","app":"x","limit":5,"period":"DAILY"}]}""").commit()
        val c = ConfigStore(prefs).read()
        assertEquals("a", c.rules.single().id)
        assertEquals(NetScope.ANY, c.rules.single().net)
        assertNotNull(prefs.getString("config_prev", null))
    }

    @Test fun ruleWithUnknownEnumIsSkippedNotFatal() {
        prefs.edit().putString(
            "config",
            """{"v":1,"rules":[{"id":"a","app":"x","limit":5,"period":"FORTNIGHT"},{"id":"b","app":"y","limit":6,"period":"WEEKLY"}]}""",
        ).commit()
        val c = ConfigStore(prefs).read()
        assertEquals(listOf("b"), c.rules.map { it.id })
    }

    /// Windows SDM (S1): the Windows contract adds the networks ETHERNET and
    /// CELLULAR and a separate cost (METERED / UNMETERED). Android does not
    /// know them: a rule or budget that names one must be SKIPPED, never read
    /// as a wider scope (ANY) and never as MOBILE.
    @Test fun windowsOnlyNetworkValuesAreSkippedNeverWidened() {
        prefs.edit().putString(
            "config",
            """{"v":1,"rules":[
              {"id":"eth","app":"x","limit":5,"period":"DAILY","net":"ETHERNET","action":"BLOCK"},
              {"id":"cell","app":"x","limit":5,"period":"DAILY","net":"CELLULAR","action":"BLOCK"},
              {"id":"low","app":"x","limit":5,"period":"DAILY","net":"wifi","action":"BLOCK"},
              {"id":"ok","app":"y","limit":6,"period":"DAILY","net":"WIFI","action":"BLOCK"}],
              "budgets":[{"net":"ETHERNET","limit":7,"startDay":1},{"net":"MOBILE","limit":8,"startDay":1}]}""".trimIndent(),
        ).commit()
        val c = ConfigStore(prefs).read()
        assertEquals(listOf("ok"), c.rules.map { it.id })
        assertEquals(NetScope.WIFI, c.rules.single().net)
        assertTrue(c.rules.none { it.net == NetScope.ANY || it.net == NetScope.MOBILE })
        assertEquals(listOf(NetScope.MOBILE), c.budgets.map { it.net })
        assertEquals(listOf(8L), c.budgets.map { it.limitBytes })
    }

    // ----------------------------------------------------------- phase 2 --

    @Test fun newerVersionIsKeptIntactBeforeAnyWrite() {
        val newer = """{"v":7,"futureKey":{"x":1},"rules":[{"id":"a","app":"x","limit":5,"period":"DAILY"}]}"""
        prefs.edit().putString("config", newer).commit()
        val s = ConfigStore(prefs)
        assertEquals("a", s.read().rules.single().id)
        assertNull(s.degraded)
        s.update { it.copy(exempt = setOf("y")) }
        // the newer document survives this build's rewrite
        assertEquals(newer, prefs.getString("config_newer", null))
    }

    @Test fun corruptGrantDegradesWithoutRestrictions() {
        prefs.edit().putString("config", """{"v":1,"rules":[{"id":"a","app":"x","limit":5,"period":"DAILY","action":"BLOCK"}],"grants":[{"id":"x"}]}""").commit()
        val s = ConfigStore(prefs)
        assertTrue(s.read().rules.isEmpty()) // no rule -> nothing can block
        assertEquals("config-unreadable", s.degraded)
    }

    @Test fun migrationThenRoundTripKeepsUserSettings() {
        prefs.edit().putString("config", """{"rules":[{"id":"a","app":"x","limit":5,"period":"BILLING","startDay":31,"net":"MOBILE","action":"BLOCK"}],"exempt":["k"]}""").commit()
        val s = ConfigStore(prefs)
        s.update { it }
        val back = ConfigStore(prefs).read()
        assertEquals(31, back.rules.single().startDay)
        assertEquals(NetScope.MOBILE, back.rules.single().net)
        assertEquals(OverAction.BLOCK, back.rules.single().action)
        assertEquals(setOf("k"), back.exempt)
        assertTrue(prefs.getString("config", "")!!.contains("\"v\":1"))
    }
}
