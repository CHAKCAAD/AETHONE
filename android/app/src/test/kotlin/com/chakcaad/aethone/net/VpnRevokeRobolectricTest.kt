package com.chakcaad.aethone.net

import android.content.Context
import com.chakcaad.aethone.AethoneVpnService
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.android.controller.ServiceController
import org.robolectric.annotation.Config

/**
 * Security Phase 1.2 — the REAL AethoneVpnService lifecycle around a revoke
 * (Robolectric). What Robolectric can and cannot show:
 *  * it runs the service's own onCreate / onRevoke / requestStop / status /
 *    protection code paths and TunGuard on the main looper;
 *  * it has NO system VpnManager: Builder.establish() cannot produce a real
 *    interface here, and Vpn.prepare / prepareInternal / interface reset
 *    are not simulated — the AOSP contract is covered by AospVpnFake (JVM)
 *    and the device plan (Redmi Note 13 4G). This suite therefore checks
 *    what the service REPORTS and that a revoke can never leave a hold.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class VpnRevokeRobolectricTest {
    private lateinit var ctx: Context
    private lateinit var controller: ServiceController<AethoneVpnService>
    private lateinit var svc: AethoneVpnService

    @Before fun setUp() {
        ctx = RuntimeEnvironment.getApplication()
        controller = Robolectric.buildService(AethoneVpnService::class.java)
        svc = controller.create().get()
    }

    @After fun tearDown() {
        runCatching { controller.destroy() }
    }

    @Test fun freshService_reportsNoInterface_neverBlocking() {
        val p = AethoneVpnService.protection(ctx)
        assertEquals("off", p["state"])
        assertEquals(false, p["tunHold"])
        assertEquals(false, p["consentLost"])
        assertEquals(false, AethoneVpnService.status()["running"])
    }

    @Test fun onRevoke_reportsRevoked_notHolding_notProtected() {
        svc.onRevoke()
        val p = AethoneVpnService.protection(ctx)
        assertEquals("revoked", p["state"])
        assertEquals(true, p["consentLost"])
        assertEquals(false, p["tunHold"])
        assertEquals(false, p["tunSession"])
        assertNull(p["holdReason"])
        val s = AethoneVpnService.status()
        assertEquals(false, s["running"])
        assertNotEquals(true, s["blocking"])
        assertTrue(svc.tun.consentLost)
        assertFalse(svc.tun.anyOpen)
    }

    @Test fun reconnectStopAfterRevoke_neverEntersAHold() {
        svc.onRevoke()
        AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.RECONNECT)
        AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.FAILURE)
        val p = AethoneVpnService.protection(ctx)
        assertNull(p["holdReason"])
        assertNotEquals("blocking", p["state"])
        assertNotEquals("protected", p["state"])
        assertNull(svc.tun.hold)
    }

    @Test fun repeatedRevokes_thenDestroy_idempotent() {
        svc.onRevoke(); svc.onRevoke()
        controller.destroy()
        val p = AethoneVpnService.protection(ctx)
        assertEquals("off", p["state"])
        assertEquals(false, AethoneVpnService.status()["running"])
    }
}
