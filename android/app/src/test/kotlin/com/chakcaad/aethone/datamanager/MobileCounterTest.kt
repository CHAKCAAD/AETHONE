package com.chakcaad.aethone.datamanager

import android.app.Application
import android.content.Context
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.util.TimeZone

/// The permission-free mobile counter: deltas per local day, reboots,
/// counter resets and the first sample (never a double count, never a
/// made-up past).
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class MobileCounterTest {
    private lateinit var app: Application
    private val tz = TimeZone.getTimeZone("Asia/Tehran")
    private var rx = 0L
    private var tx = 0L
    private var boot = 1_000_000L

    @Before fun setUp() {
        app = RuntimeEnvironment.getApplication()
        app.getSharedPreferences("aethone_dm_mobile_counter", Context.MODE_PRIVATE).edit().clear().commit()
        MobileCounter.readForTest = { longArrayOf(rx, tx) }
        MobileCounter.bootForTest = { boot }
    }

    @After fun tearDown() {
        MobileCounter.readForTest = null
        MobileCounter.bootForTest = null
    }

    @Test fun deltasLandOnTheirDayAndAReebootIsNotLost() {
        val day0 = Periods.day(1_765_700_000_000L, tz)
        val t0 = day0.start + 3_600_000L
        rx = 5_000; tx = 1_000
        MobileCounter.sample(app, t0, tz) // first sample: baseline only
        assertArrayEquals(longArrayOf(0, 0), MobileCounter.usage(app, day0))
        rx = 7_000; tx = 1_500
        MobileCounter.sample(app, t0 + 60_000, tz)
        assertArrayEquals(longArrayOf(2_000, 500), MobileCounter.usage(app, day0))
        // reboot: counters restart from zero, the bytes since boot count
        boot += 3_600_000L
        rx = 300; tx = 100
        MobileCounter.sample(app, t0 + 2 * 3_600_000L, tz)
        assertArrayEquals(longArrayOf(2_300, 600), MobileCounter.usage(app, day0))
        // next day
        val day1 = Periods.day(day0.end + 1, tz)
        rx = 1_300; tx = 600
        MobileCounter.sample(app, day1.start + 60_000, tz)
        assertArrayEquals(longArrayOf(1_000, 500), MobileCounter.usage(app, day1))
        assertArrayEquals(longArrayOf(3_300, 1_100), MobileCounter.usage(app, Window(day0.start, day1.end)))
    }

    @Test fun unsupportedCountersAreNotAZero() {
        MobileCounter.readForTest = { null }
        MobileCounter.sample(app, 1_765_700_000_000L, tz)
        assertEquals(null, MobileCounter.usage(app, Window(0, Long.MAX_VALUE)))
    }
}
