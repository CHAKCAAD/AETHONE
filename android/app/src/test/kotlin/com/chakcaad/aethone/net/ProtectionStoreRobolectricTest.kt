package com.chakcaad.aethone.net

import android.content.Context
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * Security Phase 1.1 (CRITICAL #2) — the native kill-switch store on real
 * (Robolectric) SharedPreferences: the cold-start / Always-on reads the
 * VpnService does with NO Flutter engine attached.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ProtectionStoreRobolectricTest {
    private lateinit var ctx: Context

    @Before fun setUp() {
        ctx = RuntimeEnvironment.getApplication()
        ctx.getSharedPreferences("aethone_protection", Context.MODE_PRIVATE).edit().clear().commit()
        ctx.getSharedPreferences(ProtectionStore.FLUTTER_PREFS, Context.MODE_PRIVATE).edit().clear().commit()
    }

    @Test fun coldStart_freshInstall_alwaysOnReadsDefaultOn_andPersistsIt() {
        val r = ProtectionStore.resolveKillSwitch(ctx)
        assertTrue(r.value)
        assertEquals(KillSwitchResolver.Source.DEFAULT, r.source)
        // the next process (e.g. after reboot) reads the same, now STORED
        assertEquals(KillSwitchResolver.Source.STORED, ProtectionStore.resolveKillSwitch(ctx).source)
    }

    @Test fun upgrade_flutterOffChoice_migratedBeforeUiEverRuns() {
        ctx.getSharedPreferences(ProtectionStore.FLUTTER_PREFS, Context.MODE_PRIVATE).edit()
            .putBoolean(ProtectionStore.FLUTTER_KILL_SWITCH, false).commit()
        val r = ProtectionStore.resolveKillSwitch(ctx)
        assertFalse(r.value)
        assertEquals(KillSwitchResolver.Source.MIGRATED, r.source)
        assertFalse(ProtectionStore.killSwitch(ctx))
        assertEquals(KillSwitchResolver.Source.STORED, ProtectionStore.resolveKillSwitch(ctx).source)
    }

    @Test fun storedValueNeverOverwrittenByDefaultOrFlutter() {
        assertTrue(ProtectionStore.save(ctx, false, null))
        ctx.getSharedPreferences(ProtectionStore.FLUTTER_PREFS, Context.MODE_PRIVATE).edit()
            .putBoolean(ProtectionStore.FLUTTER_KILL_SWITCH, true).commit()
        assertFalse(ProtectionStore.killSwitch(ctx))
    }

    @Test fun corruptNativeValue_doesNotCrash_failsClosed() {
        ctx.getSharedPreferences("aethone_protection", Context.MODE_PRIVATE).edit()
            .putString("killSwitch", "oops").commit()
        val r = ProtectionStore.resolveKillSwitch(ctx)
        assertTrue(r.value)
        assertEquals(KillSwitchResolver.Source.DEFAULT_AFTER_CORRUPT, r.source)
        assertTrue(ProtectionStore.killSwitch(ctx)) // repaired as a Boolean
    }

    @Test fun runtimeChange_isSynchronous() {
        assertTrue(ProtectionStore.save(ctx, true, "public_wifi"))
        assertTrue(ProtectionStore.killSwitch(ctx))
        assertTrue(ProtectionStore.save(ctx, false, null))
        assertFalse(ProtectionStore.killSwitch(ctx))
        assertEquals("public_wifi", ProtectionStore.systemExclusions(ctx))
    }
}
