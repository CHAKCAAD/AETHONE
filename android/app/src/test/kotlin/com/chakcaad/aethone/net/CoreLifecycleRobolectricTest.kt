package com.chakcaad.aethone.net

import android.content.Context
import com.chakcaad.aethone.AethoneVpnService
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ServiceController
import org.robolectric.annotation.Config

/**
 * Core Lifecycle Phase 1 — the REAL AethoneVpnService companion around
 * session-stamped stops (Robolectric). Robolectric has no VpnManager / no
 * zeptun: this suite checks the stop routing (stale vs applied), the session
 * bookkeeping and the `vpnStatus` floor — not a real TUN (device: NOT TESTED).
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CoreLifecycleRobolectricTest {
    private lateinit var ctx: Context
    private lateinit var controller: ServiceController<AethoneVpnService>
    private lateinit var svc: AethoneVpnService

    @Before fun setUp() {
        AethoneVpnService.debugResetSessions()
        ctx = RuntimeEnvironment.getApplication()
        controller = Robolectric.buildService(AethoneVpnService::class.java)
        svc = controller.create().get()
    }

    @After fun tearDown() {
        runCatching { controller.destroy() }
        AethoneVpnService.debugResetSessions()
    }

    @Test fun staleStopOfOldSession_neverStopsTheNewSessionsService() {
        AethoneVpnService.noteStart(1)
        AethoneVpnService.noteStart(2) // the new session's start was noted
        val out = AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.FAILURE, session = 1)
        assertEquals("stale", out["outcome"])
        assertFalse("the live service was not asked to stop", shadowOf(svc).isStoppedBySelf)
        assertEquals("only the old session is fenced", 1, AethoneVpnService.debugStopGeneration())
    }

    @Test fun staleUserStopFromARevokeCleanup_isIgnoredToo() {
        AethoneVpnService.noteStart(3)
        AethoneVpnService.noteStart(4)
        val out = AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER, session = 3)
        assertEquals("stale", out["outcome"])
        assertFalse(shadowOf(svc).isStoppedBySelf)
    }

    @Test fun stopOfTheLiveSession_stopsTheService() {
        AethoneVpnService.noteStart(2)
        val out = AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER, session = 2)
        assertEquals("applied", out["outcome"])
        assertTrue(shadowOf(svc).isStoppedBySelf)
        assertEquals(2, AethoneVpnService.debugStopGeneration())
    }

    @Test fun legacyStopWithoutSession_keepsTheOldBehavior() {
        AethoneVpnService.noteStart(5)
        val out = AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER)
        assertEquals("applied", out["outcome"])
        assertTrue(shadowOf(svc).isStoppedBySelf)
        assertEquals(5, AethoneVpnService.debugStopGeneration())
    }

    @Test fun duplicateStops_areIdempotent() {
        AethoneVpnService.noteStart(2)
        repeat(3) {
            val out = AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER, session = 2)
            assertEquals("applied", out["outcome"])
        }
        assertEquals(2, AethoneVpnService.debugStopGeneration())
        assertEquals(false, AethoneVpnService.status()["running"])
    }

    @Test fun failureStopWithKillSwitch_onAnIdleService_entersNoFakeHold() {
        // no TUN in Robolectric: a FAILURE stop must never report blocking
        AethoneVpnService.noteStart(2)
        AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.FAILURE, session = 2)
        val p = AethoneVpnService.protection(ctx)
        assertTrue(p["state"] != "blocking" || p["tunHold"] == true)
    }

    @Test fun status_carriesTheSessionFloor_forARecreatedIsolate() {
        AethoneVpnService.noteStart(7)
        AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER, session = 7)
        val s = AethoneVpnService.status()
        assertEquals(7, s["sessionFloor"])
        // a fresh isolate seeds its counter from the floor: its next start
        // (floor + 1) passes the straggler gate (start > stop generation)
        assertTrue(7 + 1 > AethoneVpnService.debugStopGeneration())
    }

    @Test fun status_sessionFloor_presentWithoutAServiceInstance() {
        controller.destroy()
        AethoneVpnService.noteStart(3)
        assertEquals(3, AethoneVpnService.status()["sessionFloor"])
    }
}
