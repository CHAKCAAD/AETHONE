package com.chakcaad.aethone.net

import com.chakcaad.aethone.net.ProtectionPolicy.Decision
import com.chakcaad.aethone.net.ProtectionPolicy.StopKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ProtectionPolicyTest {
    private val now = 1_000_000L

    @Test fun userRevokeDestroy_alwaysTearDown() {
        for (k in listOf(StopKind.USER, StopKind.REVOKED, StopKind.DESTROY)) {
            for (ks in listOf(false, true)) for (ld in listOf(false, true)) {
                assertEquals("$k ks=$ks ld=$ld", Decision.Teardown, ProtectionPolicy.decide(k, ks, ld, now))
            }
        }
    }

    @Test fun reconnect_alwaysHolds_boundedWithoutKillSwitch() {
        assertEquals(Decision.Hold(now + ProtectionPolicy.RECONNECT_HOLD_MS),
            ProtectionPolicy.decide(StopKind.RECONNECT, false, false, now))
        assertEquals(Decision.Hold(null), ProtectionPolicy.decide(StopKind.RECONNECT, true, false, now))
        assertEquals(Decision.Hold(null), ProtectionPolicy.decide(StopKind.RECONNECT, false, true, now))
    }

    @Test fun failureAndExternal_holdOnlyWhenEnforced() {
        for (k in listOf(StopKind.FAILURE, StopKind.EXTERNAL)) {
            assertEquals(Decision.Teardown, ProtectionPolicy.decide(k, false, false, now))
            assertEquals(Decision.Hold(null), ProtectionPolicy.decide(k, true, false, now))
            assertEquals(Decision.Hold(null), ProtectionPolicy.decide(k, false, true, now))
        }
    }

    @Test fun stopKindParse_unknownIsTheBoundedReconnectHold() {
        assertEquals(StopKind.USER, StopKind.parse("user"))
        assertEquals(StopKind.FAILURE, StopKind.parse("failure"))
        assertEquals(StopKind.RECONNECT, StopKind.parse(null))
        assertEquals(StopKind.RECONNECT, StopKind.parse("bogus"))
    }

    @Test fun level_neverClaimsMoreThanIsEnforced() {
        assertEquals(ProtectionLevel.SYSTEM_LOCKDOWN, ProtectionLevel.of(false, true))
        assertEquals(ProtectionLevel.SYSTEM_LOCKDOWN, ProtectionLevel.of(true, true))
        assertEquals(ProtectionLevel.APP_KILL_SWITCH, ProtectionLevel.of(true, null))
        assertEquals(ProtectionLevel.APP_KILL_SWITCH, ProtectionLevel.of(true, false))
        assertEquals(ProtectionLevel.NONE, ProtectionLevel.of(false, null))
    }

    @Test fun holdState_expiryIsGenerationScoped() {
        val h = HoldState()
        val first = h.enter("reconnect", now, now + 100)
        assertFalse(h.isExpired(first.generation, now + 99))
        assertTrue(h.isExpired(first.generation, now + 100))
        val second = h.enter("reconnect", now + 50, now + 500)
        assertFalse("a stale timer never releases a newer hold", h.isExpired(first.generation, now + 200))
        assertEquals(now, second.sinceMs)
        assertEquals(now + 500, second.deadlineMs)
    }

    @Test fun holdState_indefiniteIsNeverShortened() {
        val h = HoldState()
        h.enter("failure", now, null)
        val later = h.enter("reconnect", now + 1, now + 100)
        assertNull(later.deadlineMs)
        assertFalse(h.isExpired(later.generation, now + 10_000))
    }

    @Test fun holdState_laterShorterDeadlineDoesNotShorten() {
        val h = HoldState()
        h.enter("a", now, now + 1000)
        assertEquals(now + 1000, h.enter("b", now, now + 10).deadlineMs)
    }

    @Test fun holdState_makeIndefinite_andRelease() {
        val h = HoldState()
        assertNull(h.makeIndefinite("x"))
        val g = h.enter("reconnect", now, now + 10)
        val ind = h.makeIndefinite("failure")!!
        assertNull(ind.deadlineMs)
        assertFalse(h.isExpired(g.generation, now + 100))
        assertFalse(h.isExpired(ind.generation, now + 100))
        assertEquals("failure", h.release()!!.reason)
        assertNull(h.current)
    }
}
