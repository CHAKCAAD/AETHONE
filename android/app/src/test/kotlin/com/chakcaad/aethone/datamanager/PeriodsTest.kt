package com.chakcaad.aethone.datamanager

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

/// Smart Data Manager — period windows (pure JVM).
class PeriodsTest {
    private val tehran = TimeZone.getTimeZone("Asia/Tehran")
    private val ny = TimeZone.getTimeZone("America/New_York")
    private val utc = TimeZone.getTimeZone("UTC")

    private fun t(tz: TimeZone, y: Int, m: Int, d: Int, h: Int = 0, min: Int = 0): Long =
        Calendar.getInstance(tz).apply { clear(); set(y, m - 1, d, h, min) }.timeInMillis

    private fun rule(p: PeriodKind, day: Int = 1, week: Int = Calendar.SATURDAY) =
        QuotaRule("r", "a", Bytes.MB, p, startDay = day, weekStart = week)

    @Test fun dailyIsLocalMidnightToMidnight() {
        val w = Periods.window(rule(PeriodKind.DAILY), t(tehran, 2026, 12, 14, 10, 42), tehran)
        assertEquals(t(tehran, 2026, 12, 14), w.start)
        assertEquals(t(tehran, 2026, 12, 15), w.end)
    }

    @Test fun dailyAtExactMidnightBelongsToNewDay() {
        val now = t(utc, 2026, 3, 1)
        val w = Periods.window(rule(PeriodKind.DAILY), now, utc)
        assertEquals(now, w.start)
        val before = Periods.window(rule(PeriodKind.DAILY), now - 1, utc)
        assertEquals(now, before.end)
    }

    @Test fun dstDayIs23Hours() {
        // US spring forward 2026-03-08
        val w = Periods.day(t(ny, 2026, 3, 8, 12), ny)
        assertEquals(23 * 3_600_000L, w.length)
        val f = Periods.day(t(ny, 2026, 11, 1, 12), ny)
        assertEquals(25 * 3_600_000L, f.length)
    }

    @Test fun weeklyHonoursStartDay() {
        // Monday 2026-12-14
        val now = t(utc, 2026, 12, 14, 9)
        val sat = Periods.window(rule(PeriodKind.WEEKLY, week = Calendar.SATURDAY), now, utc)
        assertEquals(t(utc, 2026, 12, 12), sat.start)
        assertEquals(t(utc, 2026, 12, 19), sat.end)
        val mon = Periods.window(rule(PeriodKind.WEEKLY, week = Calendar.MONDAY), now, utc)
        assertEquals(t(utc, 2026, 12, 14), mon.start)
        val tue = Periods.window(rule(PeriodKind.WEEKLY, week = Calendar.TUESDAY), now, utc)
        assertEquals(t(utc, 2026, 12, 8), tue.start)
    }

    @Test fun monthlyIsCalendarMonth() {
        val w = Periods.window(rule(PeriodKind.MONTHLY), t(utc, 2026, 2, 28, 23, 59), utc)
        assertEquals(t(utc, 2026, 2, 1), w.start)
        assertEquals(t(utc, 2026, 3, 1), w.end)
    }

    @Test fun billingDay31ClampsToLastDay() {
        // 31 in April -> 30 Apr; cycle 31 Mar .. 30 Apr .. 31 May
        val mid = Periods.window(rule(PeriodKind.BILLING, 31), t(utc, 2026, 4, 15), utc)
        assertEquals(t(utc, 2026, 3, 31), mid.start)
        assertEquals(t(utc, 2026, 4, 30), mid.end)
        val next = Periods.window(rule(PeriodKind.BILLING, 31), t(utc, 2026, 5, 1), utc)
        assertEquals(t(utc, 2026, 4, 30), next.start)
        assertEquals(t(utc, 2026, 5, 31), next.end)
    }

    @Test fun billingDay30InFebruaryAndLeapYear() {
        val w = Periods.window(rule(PeriodKind.BILLING, 30), t(utc, 2028, 2, 29, 12), utc)
        assertEquals(t(utc, 2028, 2, 29), w.start) // leap year: last day 29
        assertEquals(t(utc, 2028, 3, 30), w.end)
        val w2 = Periods.window(rule(PeriodKind.BILLING, 30), t(utc, 2027, 2, 27), utc)
        assertEquals(t(utc, 2027, 1, 30), w2.start)
        assertEquals(t(utc, 2027, 2, 28), w2.end)
    }

    @Test fun billingYearRollover() {
        val w = Periods.window(rule(PeriodKind.BILLING, 15), t(utc, 2027, 1, 3), utc)
        assertEquals(t(utc, 2026, 12, 15), w.start)
        assertEquals(t(utc, 2027, 1, 15), w.end)
    }

    @Test fun windowsTileWithoutGapOrOverlapOverAYear() {
        for (day in listOf(1, 15, 28, 29, 30, 31)) {
            var w = Periods.cycle(t(utc, 2026, 1, 20), day, utc)
            repeat(14) {
                val next = Periods.cycle(w.end, day, utc)
                assertEquals("day $day", w.end, next.start)
                assertTrue(next.length > 0)
                w = next
            }
        }
    }

    @Test fun timezoneChangeOnlyMovesTheWindow() {
        val now = t(utc, 2026, 12, 14, 12)
        val a = Periods.day(now, tehran)
        val b = Periods.day(now, ny)
        assertTrue(now in a && now in b)
        assertEquals(24 * 3_600_000L, a.length)
    }

    @Test fun customAndPrevious() {
        val r = QuotaRule("c", "a", Bytes.MB, PeriodKind.CUSTOM, customFrom = 1_000, customTo = 5_000)
        val w = Periods.window(r, 2_000, utc)
        assertEquals(Window(1_000, 5_000), w)
        assertEquals(Window(-3_000, 1_000), Periods.previous(r, w, utc))
        val m = rule(PeriodKind.MONTHLY)
        val cur = Periods.window(m, t(utc, 2026, 3, 10), utc)
        assertEquals(Window(t(utc, 2026, 2, 1), t(utc, 2026, 3, 1)), Periods.previous(m, cur, utc))
    }

    @Test fun bytesBasisIsBinaryAndExact() {
        assertEquals(1_048_576L, Bytes.of(1.0, "MB"))
        assertEquals(1_073_741_824L, Bytes.of(1.0, "GB"))
        assertEquals(1_610_612_736L, Bytes.of(1.5, "GB"))
        assertEquals(52_428_800L, Bytes.of(50.0, "MB"))
        assertEquals(-1L, Bytes.of(-1.0, "MB"))
        assertEquals(-1L, Bytes.of(1.0, "XB"))
    }

    @Test fun ruleValidation() {
        assertEquals(null, rule(PeriodKind.BILLING, 31).problem())
        assertEquals("startDay", rule(PeriodKind.BILLING, 32).problem())
        assertEquals("limit", rule(PeriodKind.DAILY).copy(limitBytes = 0).problem())
        assertEquals("custom", QuotaRule("c", "a", 1, PeriodKind.CUSTOM, customFrom = 5, customTo = 5).problem())
        assertEquals("thresholds", rule(PeriodKind.DAILY).copy(thresholds = listOf(0)).problem())
    }
}
