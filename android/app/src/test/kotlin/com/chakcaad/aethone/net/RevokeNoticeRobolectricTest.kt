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
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * Phase 1.2 × IAPE — decision 3 (v2, 2026-12-15): the revoke notice on its
 * OWN channel `aethone_vpn_revoke` (IMPORTANCE_DEFAULT, never HIGH, no
 * full-screen / heads-up intent), against Robolectric's NotificationManager:
 *  * the channel id, its initial importance and its localized name;
 *  * the notice really posted (id 3, on that channel, auto-cancel, not
 *    ongoing, no full-screen intent);
 *  * no interference with the VPN service: its `aethone_vpn` channel keeps
 *    IMPORTANCE_LOW and its foreground notification (id 1) stays as is;
 *  * idempotent: repeated notices keep ONE channel and ONE notice;
 *  * Android 13+ without POST_NOTIFICATIONS: nothing posted, no channel,
 *    nothing requested; a channel the user switched off is respected;
 *  * Android 7.1 (no channels): posted with the DEFAULT compat priority.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class RevokeNoticeRobolectricTest {
    private lateinit var ctx: Application
    private lateinit var nm: NotificationManager

    @Before fun setUp() {
        ctx = RuntimeEnvironment.getApplication()
        nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        shadowOf(ctx).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
    }

    /// What AethoneVpnService.buildNotification() does for its foreground
    /// notification: the `aethone_vpn` channel at IMPORTANCE_LOW, id 1.
    private fun serviceNotificationUp(): Notification {
        nm.createNotificationChannel(
            NotificationChannel(
                AethoneVpnService.CHANNEL_ID,
                "AETHONE tunnel",
                NotificationManager.IMPORTANCE_LOW,
            ),
        )
        val n = NotificationCompat.Builder(ctx, AethoneVpnService.CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_warning)
            .setContentTitle("AETHONE")
            .setOngoing(true)
            .build()
        nm.notify(1, n)
        return n
    }

    @Test fun createsItsOwnChannelAtDefaultImportanceWithTheLocalizedName() {
        val r = RevokeNotice.post(
            ctx, "VPN connection stopped", "body",
            "VPN connection alerts", "Shown once when Android stops the VPN",
        )
        assertEquals(RevokeNotice.POSTED, r)
        val ch = nm.getNotificationChannel("aethone_vpn_revoke")
        assertNotNull("the revoke channel exists", ch)
        assertEquals(NotificationManager.IMPORTANCE_DEFAULT, ch!!.importance)
        assertTrue(ch.importance < NotificationManager.IMPORTANCE_HIGH)
        assertEquals("VPN connection alerts", ch.name.toString())
        assertEquals("Shown once when Android stops the VPN", ch.description)
    }

    @Test fun postsOneNoticeOnTheRevokeChannelWithoutFullScreenIntent() {
        assertEquals(RevokeNotice.POSTED, RevokeNotice.post(ctx, "t", "b", "n", "d"))
        val active = shadowOf(nm).allNotifications
        assertEquals(1, active.size)
        val n = shadowOf(nm).getNotification(RevokeNotice.NOTIFICATION_ID)
        assertNotNull(n)
        assertEquals("aethone_vpn_revoke", n!!.channelId)
        assertNull("no heads-up / full-screen intent", n.fullScreenIntent)
        assertTrue("auto-cancel", n.flags and Notification.FLAG_AUTO_CANCEL != 0)
        assertFalse("not ongoing", n.flags and Notification.FLAG_ONGOING_EVENT != 0)
        assertNotNull("tapping opens the app", n.contentIntent)
    }

    @Test fun leavesTheVpnServiceChannelAndItsForegroundNotificationUntouched() {
        val service = serviceNotificationUp()
        RevokeNotice.post(ctx, "t", "b", "n", "d")
        val svcCh = nm.getNotificationChannel(AethoneVpnService.CHANNEL_ID)
        assertEquals(NotificationManager.IMPORTANCE_LOW, svcCh!!.importance)
        assertEquals("AETHONE tunnel", svcCh.name.toString())
        assertTrue("the service notification is still the same object",
            shadowOf(nm).getNotification(1) === service)
        assertEquals(AethoneVpnService.CHANNEL_ID, shadowOf(nm).getNotification(1)!!.channelId)
        assertEquals(2, shadowOf(nm).allNotifications.size)
        assertEquals(2, nm.notificationChannels.size)
    }

    @Test fun repeatedNoticesKeepOneChannelAndOneNotice() {
        serviceNotificationUp()
        repeat(3) { RevokeNotice.post(ctx, "t$it", "b", "n", "d") }
        assertEquals(1, nm.notificationChannels.count { it.id == "aethone_vpn_revoke" })
        assertEquals(2, shadowOf(nm).allNotifications.size)
        assertEquals("t2", shadowOf(nm).getNotification(RevokeNotice.NOTIFICATION_ID)!!
            .extras.getString(Notification.EXTRA_TITLE))
    }

    @Test fun recreatingTheChannelNeverRaisesItAboveDefault() {
        RevokeNotice.post(ctx, "t", "b", "n", "d")
        // the user lowers the channel in Android settings
        val lowered = NotificationChannel("aethone_vpn_revoke", "n", NotificationManager.IMPORTANCE_LOW)
        nm.deleteNotificationChannel("aethone_vpn_revoke")
        nm.createNotificationChannel(lowered)
        RevokeNotice.ensureChannel(nm, "n", "d")
        assertTrue(nm.getNotificationChannel("aethone_vpn_revoke")!!.importance <=
            NotificationManager.IMPORTANCE_DEFAULT)
    }

    @Test fun android13WithoutPostNotificationsPostsNothingAndCreatesNoChannel() {
        shadowOf(ctx).denyPermissions(Manifest.permission.POST_NOTIFICATIONS)
        serviceNotificationUp()
        assertEquals(RevokeNotice.NOTIFICATIONS_OFF, RevokeNotice.post(ctx, "t", "b", "n", "d"))
        assertNull(nm.getNotificationChannel("aethone_vpn_revoke"))
        assertNull(shadowOf(nm).getNotification(RevokeNotice.NOTIFICATION_ID))
        assertEquals(1, shadowOf(nm).allNotifications.size)
    }

    @Test fun notificationsOffForTheAppPostsNothing() {
        shadowOf(nm).setNotificationsEnabled(false)
        assertEquals(RevokeNotice.NOTIFICATIONS_OFF, RevokeNotice.post(ctx, "t", "b", "n", "d"))
        assertTrue(shadowOf(nm).allNotifications.isEmpty())
    }

    @Test @Config(sdk = [25])
    fun beforeAndroid8ItPostsWithTheDefaultCompatPriority() {
        assertEquals(RevokeNotice.POSTED, RevokeNotice.post(ctx, "t", "b", "n", "d"))
        val n = shadowOf(nm).getNotification(RevokeNotice.NOTIFICATION_ID)
        assertNotNull(n)
        @Suppress("DEPRECATION")
        assertEquals(Notification.PRIORITY_DEFAULT, n!!.priority)
        assertNull(n.fullScreenIntent)
    }
}
