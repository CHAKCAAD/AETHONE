package com.chakcaad.aethone.net

import com.chakcaad.aethone.AethoneVpnService
import android.app.NotificationManager
import androidx.core.app.NotificationCompat
import com.chakcaad.aethone.RevokeNotice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/// Phase 1.2 × IAPE decision 4 — the background revoke notice's gate:
/// it is posted only when notifications are allowed and NEVER asks for the
/// permission (there is no request path at all in RevokeNotice).
class RevokeNoticeTest {
    @Test
    fun postsWhenNotificationsAreEnabledBeforeAndroid13() {
        assertTrue(RevokeNotice.mayPost(enabled = true, sdk = 31, postGranted = false))
    }

    @Test
    fun needsTheRuntimeGrantOnAndroid13AndLater() {
        assertTrue(RevokeNotice.mayPost(enabled = true, sdk = 33, postGranted = true))
        assertFalse(RevokeNotice.mayPost(enabled = true, sdk = 33, postGranted = false))
        assertFalse(RevokeNotice.mayPost(enabled = true, sdk = 35, postGranted = false))
    }

    @Test
    fun neverPostsWhenTheUserTurnedNotificationsOff() {
        assertFalse(RevokeNotice.mayPost(enabled = false, sdk = 30, postGranted = true))
        assertFalse(RevokeNotice.mayPost(enabled = false, sdk = 34, postGranted = true))
    }

    @Test
    fun hasItsOwnIdOnTheSharedChannel() {
        // 1 = the VPN service, 2 = the core hold service
        assertEquals(3, RevokeNotice.NOTIFICATION_ID)
        assertEquals("aethone_vpn", AethoneVpnService.CHANNEL_ID)
    }

    // ---- decision 3 (v2, 2026-12-15): the revoke notice's OWN channel ----

    @Test
    fun hasItsOwnChannelApartFromTheVpnServiceChannel() {
        assertEquals("aethone_vpn_revoke", RevokeNotice.CHANNEL_ID)
        assertNotEquals(AethoneVpnService.CHANNEL_ID, RevokeNotice.CHANNEL_ID)
        // the VPN service's channel id is unchanged
        assertEquals("aethone_vpn", AethoneVpnService.CHANNEL_ID)
    }

    @Test
    fun initialImportanceIsDefaultNeverHigh() {
        assertEquals(NotificationManager.IMPORTANCE_DEFAULT, RevokeNotice.CHANNEL_IMPORTANCE)
        assertEquals(3, RevokeNotice.CHANNEL_IMPORTANCE)
        assertTrue(RevokeNotice.CHANNEL_IMPORTANCE < NotificationManager.IMPORTANCE_HIGH)
        assertTrue(RevokeNotice.CHANNEL_IMPORTANCE > NotificationManager.IMPORTANCE_LOW)
    }

    @Test
    fun olderAndroidUsesTheDefaultCompatPriority() {
        assertEquals(NotificationCompat.PRIORITY_DEFAULT, RevokeNotice.COMPAT_PRIORITY)
        assertTrue(RevokeNotice.COMPAT_PRIORITY < NotificationCompat.PRIORITY_HIGH)
    }

    @Test
    fun itsNotificationIdNeverCollidesWithTheServiceNotifications() {
        // 1 = the VPN foreground service, 2 = the core hold service
        assertNotEquals(1, RevokeNotice.NOTIFICATION_ID)
        assertNotEquals(2, RevokeNotice.NOTIFICATION_ID)
    }
}
