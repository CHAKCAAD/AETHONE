package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/// M2.0: bounded warm window after a healthy check, and the debug PoC source.
/// Pure policy tests — they do NOT prove device behaviour.
class FoxWarmIdleTest {
    @Test fun expiredWindowRetiresOnce() {
        val w = FoxWarmIdle(1_000)
        val t = w.onHealthyRelease()
        assertTrue(w.isArmed())
        assertEquals(FoxWarmIdle.Decision.RETIRE, w.onExpired(t))
        assertEquals("one retire per arm", FoxWarmIdle.Decision.NONE, w.onExpired(t))
        assertFalse(w.isArmed())
    }

    @Test fun useBeforeExpiryCancels() {
        val w = FoxWarmIdle(1_000)
        val t = w.onHealthyRelease()
        w.onUse()
        assertEquals(FoxWarmIdle.Decision.NONE, w.onExpired(t))
    }

    @Test fun rearmMakesTheOlderTimerStale() {
        val w = FoxWarmIdle(1_000)
        val t1 = w.onHealthyRelease()
        val t2 = w.onHealthyRelease()
        assertEquals("older timer must not retire", FoxWarmIdle.Decision.NONE, w.onExpired(t1))
        assertEquals(FoxWarmIdle.Decision.RETIRE, w.onExpired(t2))
    }

    @Test fun useThenRearmOnlyTheNewTimerCounts() {
        val w = FoxWarmIdle(1_000)
        val t1 = w.onHealthyRelease()
        w.onUse()
        val t2 = w.onHealthyRelease()
        assertEquals(FoxWarmIdle.Decision.NONE, w.onExpired(t1))
        assertEquals(FoxWarmIdle.Decision.RETIRE, w.onExpired(t2))
    }

    @Test fun goneDisarms() {
        val w = FoxWarmIdle(1_000)
        val t = w.onHealthyRelease()
        w.onGone()
        assertEquals(FoxWarmIdle.Decision.NONE, w.onExpired(t))
    }

    @Test fun neverArmedNeverRetires() {
        assertEquals(FoxWarmIdle.Decision.NONE, FoxWarmIdle(1_000).onExpired(0))
    }

    @Test fun defaultWindowIsBoundedAndLongerThanARetire() {
        assertEquals(120_000L, FoxWarmIdle.TTL_MS)
        assertTrue(FoxWarmIdle.TTL_MS > FoxCoreClient.RETIRE_WAIT_MS)
    }

    @Test fun debugPocBasePointsAtThePublishedRelease() {
        assertEquals("https://github.com/CHAKCAAD/AETHONE-fox-core/releases/download/v0.1.0-poc.2", FoxDebugKeys.POC_BASE)
        assertTrue(FoxDebugKeys.POC_BASE.startsWith("https://github.com/"))
    }
}
