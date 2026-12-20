package com.chakcaad.aethone.quickconnect

import com.chakcaad.aethone.MainActivity
import com.chakcaad.aethone.QuickConnectHandoff
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The QS tile / home widget quick-connect hand-off (pure JVM): the wire
 * contract Dart parses (`QuickConnectContract` in
 * lib/connection/quick_connect.dart — test/quick_connect_contract_test.dart
 * reads the same constants from QuickConnectHandoff.kt), the arm/consume
 * lifecycle and the never-re-fire guards.
 */
class QuickConnectHandoffTest {
    @Before fun reset() = QuickConnectHandoff.resetForTest()

    @Test fun contractConstantsAreTheOnesDartReads() {
        assertEquals("com.chakcaad.aethone.QUICK_CONNECT", QuickConnectHandoff.EXTRA)
        assertEquals(QuickConnectHandoff.EXTRA, MainActivity.EXTRA_QUICK_CONNECT)
        assertEquals("takeQuickConnect", QuickConnectHandoff.METHOD_TAKE)
        assertEquals("quickConnect", QuickConnectHandoff.METHOD_POKE)
        assertEquals("connect", QuickConnectHandoff.KEY_CONNECT)
    }

    @Test fun takeAlwaysAnswersTheContractMapNeverABareBoolean() {
        val idle: Any = QuickConnectHandoff.take()
        assertTrue(idle is Map<*, *>)
        assertEquals(mapOf("connect" to false), idle)
        QuickConnectHandoff.armOnCreate(extra = true, restored = false, fromHistory = false)
        val armed: Any = QuickConnectHandoff.take()
        assertTrue(armed is Map<*, *>)
        assertEquals(mapOf("connect" to true), armed)
        assertEquals(setOf("connect"), (armed as Map<*, *>).keys)
    }

    @Test fun coldStartRequestIsConsumedExactlyOnce() {
        assertTrue(QuickConnectHandoff.armOnCreate(extra = true, restored = false, fromHistory = false))
        assertTrue(QuickConnectHandoff.isPending())
        assertEquals(true, QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT])
        assertFalse(QuickConnectHandoff.isPending())
        // The second pull (initState + the first resume, or the poke) loses.
        assertEquals(false, QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT])
    }

    @Test fun plainLaunchArmsNothingAndClearsAStaleRequest() {
        QuickConnectHandoff.armOnNewIntent(true)
        assertFalse(QuickConnectHandoff.armOnCreate(extra = false, restored = false, fromHistory = false))
        assertFalse(QuickConnectHandoff.isPending())
    }

    @Test fun restoredActivityNeverReArmsTheOldLaunchIntent() {
        assertFalse(QuickConnectHandoff.shouldArmOnCreate(extra = true, restored = true, fromHistory = false))
        assertFalse(QuickConnectHandoff.armOnCreate(extra = true, restored = true, fromHistory = false))
        assertEquals(false, QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT])
    }

    @Test fun recentsRelaunchNeverReArmsTheOldLaunchIntent() {
        assertFalse(QuickConnectHandoff.shouldArmOnCreate(extra = true, restored = false, fromHistory = true))
        assertFalse(QuickConnectHandoff.armOnCreate(extra = true, restored = false, fromHistory = true))
        assertFalse(QuickConnectHandoff.isPending())
    }

    @Test fun warmRelaunchArmsAndAPlainRelaunchNeverClears() {
        assertTrue(QuickConnectHandoff.armOnNewIntent(true))
        assertFalse(QuickConnectHandoff.armOnNewIntent(false))
        assertTrue(QuickConnectHandoff.isPending())
        assertEquals(true, QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT])
        assertEquals(false, QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT])
    }

    @Test fun repeatedTapsBeforeThePullCollapseIntoOneRequest() {
        QuickConnectHandoff.armOnNewIntent(true)
        QuickConnectHandoff.armOnNewIntent(true)
        assertEquals(true, QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT])
        assertEquals(false, QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT])
    }

    @Test fun sequentialIndependentRequestsAreEachDelivered() {
        QuickConnectHandoff.armOnCreate(extra = true, restored = false, fromHistory = false)
        assertEquals(true, QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT])
        QuickConnectHandoff.armOnNewIntent(true)
        assertEquals(true, QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT])
        assertEquals(false, QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT])
    }

    @Test fun concurrentPullsDeliverTheRequestToExactlyOne() {
        repeat(200) {
            QuickConnectHandoff.armOnNewIntent(true)
            val wins = java.util.concurrent.atomic.AtomicInteger(0)
            val threads = (1..4).map {
                Thread {
                    if (QuickConnectHandoff.take()[QuickConnectHandoff.KEY_CONNECT] == true) {
                        wins.incrementAndGet()
                    }
                }
            }
            threads.forEach { it.start() }
            threads.forEach { it.join() }
            assertEquals(1, wins.get())
        }
    }
}
