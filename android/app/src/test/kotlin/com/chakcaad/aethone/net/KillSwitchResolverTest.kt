package com.chakcaad.aethone.net

import com.chakcaad.aethone.net.KillSwitchResolver.Source
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Security Phase 1.1 (CRITICAL #2) — the kill switch's ONE resolution rule
 * (native store first, then the Flutter preference of an existing user,
 * then the explicit default ON), derived from the requirements:
 *  - fresh install / no stored data -> the value the UI shows (ON);
 *  - an existing user's stored choice is NEVER overwritten by a default;
 *  - corrupt / partial data never crashes and never silently disables.
 */
class KillSwitchResolverTest {

    @Test fun freshInstall_noData_defaultOn_matchesUiDefault() {
        val r = KillSwitchResolver.resolve(null, null)
        assertTrue(r.value)
        assertEquals(Source.DEFAULT, r.source)
        assertTrue(KillSwitchResolver.DEFAULT)
    }

    @Test fun storedNativeValue_wins_bothWays() {
        assertEquals(KillSwitchResolver.Resolved(false, Source.STORED, false), KillSwitchResolver.resolve(false, true))
        assertEquals(KillSwitchResolver.Resolved(true, Source.STORED, false), KillSwitchResolver.resolve(true, false))
    }

    @Test fun upgradeFromPrePhase1_userChoseOff_isMigratedNotDefaulted() {
        val r = KillSwitchResolver.resolve(null, false)
        assertFalse("an existing OFF choice must survive the upgrade", r.value)
        assertEquals(Source.MIGRATED, r.source)
    }

    @Test fun upgrade_userChoseOn_migrated() {
        assertEquals(Source.MIGRATED, KillSwitchResolver.resolve(null, true).source)
    }

    @Test fun corruptNative_fallsBackToFlutterChoice() {
        val r = KillSwitchResolver.resolve("garbage", false)
        assertFalse(r.value); assertEquals(Source.MIGRATED, r.source); assertTrue(r.corruptNative)
    }

    @Test fun corruptEverywhere_failsClosedToDefaultOn() {
        for ((n, f) in listOf<Pair<Any?, Any?>>("x" to null, 1 to "y", null to 3L, 2.5f to "true")) {
            val r = KillSwitchResolver.resolve(n, f)
            assertTrue("$n/$f", r.value)
            assertEquals(Source.DEFAULT_AFTER_CORRUPT, r.source)
        }
    }

    @Test fun stringTrueIsNotABoolean_neverParsedLoosely() {
        // a partial write of a string "false" must not be read as ON-by-parse
        // nor as OFF: it is corrupt, the Flutter choice decides
        assertEquals(KillSwitchResolver.Resolved(true, Source.MIGRATED, true), KillSwitchResolver.resolve("false", true))
    }
}
