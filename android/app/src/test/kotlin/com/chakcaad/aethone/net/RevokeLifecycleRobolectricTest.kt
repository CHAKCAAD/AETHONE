package com.chakcaad.aethone.net

import android.Manifest
import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import androidx.core.app.NotificationCompat
import com.chakcaad.aethone.AethoneVpnService
import com.chakcaad.aethone.RevokeNotice
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ServiceController
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLog

/**
 * Revoke lifecycle cleanup (2026-12-16) — the REAL AethoneVpnService and
 * RevokeNotice against Robolectric (service lifecycle + NotificationManager).
 *
 * Group A (issue 1, Redmi S6b): onRevoke → Dart's cleanup `stopVpn`
 * (requestStop USER → stopFromUser) → onDestroy used to log THREE session
 * ends (`tunnel down (revoked)`, `(user-stop)`, `(destroy)`); the session
 * now ends once, as `revoked`, while the lifecycle cleanup (stop generation,
 * foreground removal, stopSelf, descriptor close) still runs.
 *
 * Group B (issue 2, Redmi S4→S5): the stale revoke notice (id 3) is cleared
 * only by a NEW session that really owns the VPN; never id 1.
 *
 * Robolectric has no system VpnManager: Builder.establish() cannot produce
 * an interface and no engine runs, so an accepted start is modelled with
 * `endLatch.begin(session)` (what onStartCommand does after its straggler
 * gate) and "a new session owns the VPN" with RevokeNotice.clearStale's
 * explicit argument (the JVM gate test covers AethoneVpnService's inputs).
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class RevokeLifecycleRobolectricTest {
    private lateinit var ctx: Application
    private lateinit var nm: NotificationManager
    private lateinit var controller: ServiceController<AethoneVpnService>
    private lateinit var svc: AethoneVpnService

    @Before fun setUp() {
        ShadowLog.clear()
        ctx = org.robolectric.RuntimeEnvironment.getApplication()
        nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        shadowOf(ctx).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        controller = Robolectric.buildService(AethoneVpnService::class.java)
        svc = controller.create().get()
    }

    @After fun tearDown() {
        runCatching { controller.destroy() }
    }

    /** Every `tunnel down (…)` the service logged, in order. */
    private fun tunnelDowns(): List<String> =
        ShadowLog.getLogsForTag("AethoneVpn")
            .map { it.msg }
            .filter { it.startsWith("tunnel down (") }

    private fun serviceNotificationUp(): Notification {
        nm.createNotificationChannel(
            NotificationChannel(AethoneVpnService.CHANNEL_ID, "AETHONE tunnel", NotificationManager.IMPORTANCE_LOW),
        )
        val n = NotificationCompat.Builder(ctx, AethoneVpnService.CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_warning)
            .setContentTitle("AETHONE")
            .setOngoing(true)
            .build()
        nm.notify(1, n)
        return n
    }

    // ---- Group A — issue 1 ---------------------------------------------

    @Test fun a1_revoke_endsTheSessionAsRevoked() {
        svc.endLatch.begin(11)
        svc.onRevoke()
        assertEquals(listOf("tunnel down (revoked)"), tunnelDowns())
        assertEquals("revoked", svc.endLatch.endedBy)
        assertEquals("revoked", AethoneVpnService.protection(ctx)["state"])
    }

    @Test fun a2_duplicateRevokeCallback_noSecondTeardown() {
        svc.endLatch.begin(11)
        svc.onRevoke()
        svc.onRevoke()
        assertEquals(listOf("tunnel down (revoked)"), tunnelDowns())
        assertEquals("revoked", svc.endLatch.endedBy)
        assertFalse(svc.tun.anyOpen)
    }

    @Test fun a3_s6b_revokeThenDartCleanupStopThenDestroy_oneEnd_revokedKept() {
        svc.endLatch.begin(11)
        svc.onRevoke()
        // Dart's terminal cleanup: _hardCleanup(stopReason: 'user') → stopVpn
        AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER)
        controller.destroy()
        assertEquals("one session end, not user-stop / destroy",
            listOf("tunnel down (revoked)"), tunnelDowns())
        assertEquals("revoked", svc.endLatch.endedBy)
        // the lifecycle cleanup still happened: nothing open, no hold, idle
        assertFalse(svc.tun.anyOpen)
        assertNull(svc.tun.hold)
        assertEquals(false, AethoneVpnService.status()["running"])
        assertTrue("the duplicate road is still visible in the log",
            ShadowLog.getLogsForTag("AethoneVpn").any {
                it.msg.startsWith("teardown (user-stop) after tunnel down (revoked)")
            })
    }

    @Test fun a4_revokeThenLateDisconnects_notOverwritten_noHold() {
        svc.endLatch.begin(11)
        svc.onRevoke()
        repeat(3) { AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER) }
        AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.RECONNECT)
        assertEquals(listOf("tunnel down (revoked)"), tunnelDowns())
        assertEquals("revoked", svc.endLatch.endedBy)
        assertNull("a revoke never leaves a hold", AethoneVpnService.protection(ctx)["holdReason"])
    }

    @Test fun a5_manualDisconnect_recordsUserStop_onlyOnce() {
        svc.endLatch.begin(12)
        AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER)
        controller.destroy()
        assertEquals(listOf("tunnel down (user-stop)"), tunnelDowns())
        assertEquals("user-stop", svc.endLatch.endedBy)
    }

    @Test fun a6_repeatedManualDisconnect_isIdempotent() {
        svc.endLatch.begin(12)
        repeat(4) { AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER) }
        assertEquals(listOf("tunnel down (user-stop)"), tunnelDowns())
        assertFalse(svc.tun.anyOpen)
        assertEquals(false, AethoneVpnService.status()["running"])
    }

    @Test fun a7_oldSessionEnd_thenANewSession_endsOnItsOwnCause() {
        svc.endLatch.begin(13)
        svc.onRevoke()
        AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER)
        // the user's explicit new Connect: a new accepted start
        svc.endLatch.begin(14)
        assertNull("the new session starts un-ended", svc.endLatch.endedBy)
        AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER)
        assertEquals(listOf("tunnel down (revoked)", "tunnel down (user-stop)"), tunnelDowns())
        assertEquals("user-stop", svc.endLatch.endedBy)
    }

    @Test fun a8_noSessionNoLiveTunnel_afterRevoke() {
        svc.endLatch.begin(15)
        svc.onRevoke()
        assertFalse(AethoneVpnService.ownsLiveTunnel())
    }

    // ---- Group B — issue 2 ---------------------------------------------

    @Test fun b1_secondVpnTakeover_noticeShown_serviceNotificationRemovedByTheSystemOnly() {
        assertEquals(RevokeNotice.POSTED, RevokeNotice.post(ctx, "t", "b", "n", "d"))
        assertNotNull(shadowOf(nm).getNotification(RevokeNotice.NOTIFICATION_ID))
    }

    @Test fun b2_reconnectStarted_oldNoticeKept() {
        RevokeNotice.post(ctx, "old", "b", "n", "d")
        // Starting / Connecting / waiting for permission: nothing owns the VPN
        assertEquals(RevokeNotice.KEPT, RevokeNotice.clearStale(ctx, newSessionOwnsVpn = false))
        assertNotNull(shadowOf(nm).getNotification(RevokeNotice.NOTIFICATION_ID))
    }

    @Test fun b3_reconnectFailed_noticeKept_predictably() {
        RevokeNotice.post(ctx, "old", "b", "n", "d")
        svc.endLatch.begin(21)
        svc.onRevoke() // a failed / refused attempt latches consentLost
        assertEquals(RevokeNotice.KEPT, RevokeNotice.clearStale(ctx, AethoneVpnService.ownsLiveTunnel()))
        assertEquals("old", shadowOf(nm).getNotification(RevokeNotice.NOTIFICATION_ID)!!
            .extras.getString(Notification.EXTRA_TITLE))
    }

    @Test fun b4_reconnectSucceeded_oldNoticeCancelled_serviceNotificationUntouched() {
        val service = serviceNotificationUp()
        RevokeNotice.post(ctx, "old", "b", "n", "d")
        assertEquals(2, shadowOf(nm).allNotifications.size)
        assertEquals(RevokeNotice.CLEARED, RevokeNotice.clearStale(ctx, newSessionOwnsVpn = true))
        assertNull("id 3 cancelled", shadowOf(nm).getNotification(RevokeNotice.NOTIFICATION_ID))
        assertTrue("id 1 is the same object", shadowOf(nm).getNotification(1) === service)
        assertEquals(1, shadowOf(nm).allNotifications.size)
    }

    @Test fun b5_newSessionRevoked_itsNewNoticeIsKept() {
        RevokeNotice.post(ctx, "old", "b", "n", "d")
        RevokeNotice.clearStale(ctx, newSessionOwnsVpn = true)
        // the new session is revoked: its own notice is posted…
        RevokeNotice.post(ctx, "new", "b", "n", "d")
        // …and a late "connected" of the old/revoked session can't clear it
        svc.endLatch.begin(22)
        svc.onRevoke()
        assertEquals(RevokeNotice.KEPT, RevokeNotice.clearStale(ctx, AethoneVpnService.ownsLiveTunnel()))
        assertEquals("new", shadowOf(nm).getNotification(RevokeNotice.NOTIFICATION_ID)!!
            .extras.getString(Notification.EXTRA_TITLE))
    }

    @Test fun b6_manualDisconnect_postsNoRevokeNotice() {
        serviceNotificationUp()
        svc.endLatch.begin(23)
        AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER)
        controller.destroy()
        assertNull(shadowOf(nm).getNotification(RevokeNotice.NOTIFICATION_ID))
        assertNull(nm.getNotificationChannel(RevokeNotice.CHANNEL_ID))
    }

    @Test fun b7_notificationsDisabled_connectAndCleanupWithoutError() {
        shadowOf(nm).setNotificationsEnabled(false)
        shadowOf(ctx).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)
        assertEquals(RevokeNotice.NOTIFICATIONS_OFF, RevokeNotice.post(ctx, "t", "b", "n", "d"))
        assertEquals(RevokeNotice.CLEARED, RevokeNotice.clearStale(ctx, newSessionOwnsVpn = true))
        assertEquals(RevokeNotice.KEPT, RevokeNotice.clearStale(ctx, newSessionOwnsVpn = false))
        assertTrue(shadowOf(nm).allNotifications.isEmpty())
    }
}
