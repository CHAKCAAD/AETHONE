package com.chakcaad.aethone.datamanager

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

/// Smart Data Manager — Data Saver resolution (pure) and the VPN-path
/// decision of [QuotaGuard] (the exact code HybridRouter.route and
/// Zeptun.revalidate call on the engine thread).
class DataSaverAndGuardTest {
    private val utc = TimeZone.getTimeZone("UTC")
    private fun at(dow: Int, h: Int, m: Int = 0) = Calendar.getInstance(utc).apply {
        clear(); set(2026, Calendar.DECEMBER, 13, h, m) // Sunday 2026-12-13
        add(Calendar.DAY_OF_MONTH, dow - Calendar.SUNDAY)
    }.timeInMillis

    @After fun reset() = QuotaGuard.setForTest(emptySet(), armed = false, tracking = false)

    @Test fun manualProfileByDefault() {
        val r = DataSaver.resolve(DataSaver.Settings(), null, at(Calendar.MONDAY, 9), utc)
        assertEquals("balanced", r.profile.id)
        assertEquals("manual", r.reason)
    }

    @Test fun scheduleWinsOverManualAndWrapsMidnight() {
        val night = DataSaver.Schedule(DataSaver.ECONOMY, days = 0b0000010 /* Monday */, fromMin = 22 * 60, toMin = 6 * 60)
        val s = DataSaver.Settings(manual = DataSaver.UNLIMITED, schedules = listOf(night))
        assertEquals("economy", DataSaver.resolve(s, null, at(Calendar.MONDAY, 23), utc).profile.id)
        assertEquals("economy", DataSaver.resolve(s, null, at(Calendar.TUESDAY, 5, 59), utc).profile.id)
        assertEquals("unlimited", DataSaver.resolve(s, null, at(Calendar.TUESDAY, 6), utc).profile.id)
        assertEquals("unlimited", DataSaver.resolve(s, null, at(Calendar.MONDAY, 5), utc).profile.id)
    }

    @Test fun autoEconomyOnlyWhenOptedIn() {
        val off = DataSaver.Settings(autoEconomy = false)
        assertEquals("balanced", DataSaver.resolve(off, 99.0, at(Calendar.MONDAY, 9), utc).profile.id)
        val on = DataSaver.Settings(autoEconomy = true, autoEconomyPct = 90, economyScalePct = 70)
        assertEquals("balanced", DataSaver.resolve(on, 89.9, at(Calendar.MONDAY, 9), utc).profile.id)
        val r = DataSaver.resolve(on, 90.0, at(Calendar.MONDAY, 9), utc)
        assertEquals("economy", r.profile.id)
        assertEquals(70, r.profile.scalePct)
        assertEquals("auto", r.reason)
    }

    @Test fun customProfile() {
        val s = DataSaver.Settings(manual = "night", customs = listOf(DataSaver.Custom("night", "Night", 50, enforce = true, earlyAlerts = false)))
        val p = DataSaver.resolve(s, null, 0, utc).profile
        assertEquals(50, p.scalePct)
        assertFalse(p.earlyAlerts)
        assertEquals("balanced", DataSaver.profileFor("missing", s).id)
    }

    // ------------------------------------------------ VPN-path decision --

    private val app = byteArrayOf(172.toByte(), 19, 0, 1)
    private val dst = byteArrayOf(198.toByte(), 18, 0, 7)
    private val tcp = 6
    private val udp = 17
    private val uidBlocked = 10_123
    private val uidOther = 10_456

    @Test fun blockedAppNewFlowsAreRefusedTcpAndUdp() {
        QuotaGuard.setForTest(setOf(uidBlocked), armed = true, tracking = true)
        assertTrue(QuotaGuard.refuseFlow(tcp, app, 40000, dst, 443, uidBlocked))
        assertTrue(QuotaGuard.refuseFlow(udp, app, 40001, dst, 443, uidBlocked))
        // phase 2: the block is keyed by the FULL uid — the same package in
        // a work profile / another user is a different identity whose usage
        // this quota never measured, so it is not refused
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 40002, dst, 443, 1_000_000 + uidBlocked))
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 40003, dst, 443, uidOther))
    }

    @Test fun ipv6FlowsAreDecidedTheSameWay() {
        QuotaGuard.setForTest(setOf(uidBlocked), armed = true, tracking = true)
        val src6 = ByteArray(16).also { it[0] = 0xfd.toByte(); it[15] = 1 }
        val dst6 = ByteArray(16).also { it[0] = 0x20; it[1] = 0x01; it[15] = 7 }
        assertTrue(QuotaGuard.refuseFlow(tcp, src6, 40010, dst6, 443, uidBlocked))
        assertFalse(QuotaGuard.refuseFlow(tcp, src6, 40011, dst6, 443, uidOther))
    }

    @Test fun unknownOwnerIsNeverRefused() {
        QuotaGuard.setForTest(setOf(uidBlocked), armed = true, tracking = true)
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 40000, dst, 443, null))
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 40000, dst, 443, -1))
    }

    @Test fun notArmedRefusesNothing() {
        QuotaGuard.setForTest(setOf(uidBlocked), armed = false, tracking = true)
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 40000, dst, 443, uidBlocked))
        QuotaGuard.setForTest(setOf(uidBlocked), armed = true, tracking = false)
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 40000, dst, 443, uidBlocked))
    }

    @Test fun openFlowsOfANewlyBlockedAppAreAborted() {
        // flows open while the app was still within quota
        QuotaGuard.setForTest(emptySet(), armed = true, tracking = true)
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 41000, dst, 443, uidBlocked))
        assertFalse(QuotaGuard.refuseFlow(udp, app, 41001, dst, 3478, uidBlocked))
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 41002, dst, 443, uidOther))
        // the app crosses its limit: same flow table, new block set
        QuotaGuard.setBlockSetForTest(BlockSet(mapOf(uidBlocked to setOf(NetScope.ANY)), Long.MAX_VALUE), armed = true)
        // a flow the table does not know is looked up; unresolved -> kept
        QuotaGuard.ownerLookupForTest = { _, _, _, _, _ -> -1 }
        try {
            assertEquals(1, QuotaGuard.revalidate(tcp, app, 41000, dst, 443))
            assertEquals(1, QuotaGuard.revalidate(udp, app, 41001, dst, 3478))
            assertEquals(0, QuotaGuard.revalidate(tcp, app, 41002, dst, 443))
            // a flow the guard never saw and cannot resolve is kept (never guessed)
            assertEquals(0, QuotaGuard.revalidate(tcp, app, 49999, dst, 443))
        } finally {
            QuotaGuard.ownerLookupForTest = null
        }
    }

    @Test fun releaseUnblocksNewFlows() {
        QuotaGuard.setForTest(setOf(uidBlocked), armed = true, tracking = true)
        assertTrue(QuotaGuard.refuseFlow(tcp, app, 42000, dst, 443, uidBlocked))
        // evaluation after a release grant leaves the block set empty
        QuotaGuard.setBlockSetForTest(BlockSet.EMPTY, armed = true)
        assertFalse(QuotaGuard.refuseFlow(tcp, app, 42001, dst, 443, uidBlocked))
    }
}
